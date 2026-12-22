import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

class _LifecycleTrackingVideoSurface extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _LifecycleTrackingVideoSurface({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_LifecycleTrackingVideoSurface> createState() =>
      _LifecycleTrackingVideoSurfaceState();
}

class _LifecycleTrackingVideoSurfaceState
    extends State<_LifecycleTrackingVideoSurface> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      key: ValueKey('tracked_video_canvas'),
      color: Color(0xFF000000),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const sampleMedia = SharedMediaDescriptor(
    pluginId: 'mock_vod_demo',
    repoUrl: '',
    mediaId: 'bbb_demo',
    lineIndex: 0,
    epId: 'bbb_hls_1080p',
    title: 'Big Buck Bunny 开源测试片',
    episodeTitle: '第01集 · 1080P 正片',
  );

  const sampleLines = [
    PlayLine(
      name: '超清 HLS 线路',
      episodes: [
        EpisodeItem(epId: 'bbb_hls_1080p', title: '第01集 · 1080P 正片'),
        EpisodeItem(epId: 'bbb_hls_720p', title: '第02集 · 导演剪辑版'),
      ],
    ),
    PlayLine(
      name: '备用流畅线路',
      episodes: [
        EpisodeItem(epId: 'bbb_backup_720p', title: '第01集 · 720P 流畅'),
      ],
    ),
  ];

  group('WatchPage three-mode HUD, episode drawer, and Red Line 1 invariance',
      () {
    testWidgets(
        'RED LINE 1: preserves persistent video surface across Solo -> Duo -> Party -> Solo switches',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int initCount = 0;
      int disposeCount = 0;

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            videoSurfaceBuilder: (_) => _LifecycleTrackingVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Hot-promote Solo -> Private Duo
      session.applyState(
        mode: SessionMode.duoPrivate,
        spaceName: '我们的二人影院',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'duo_1',
          spaceName: '我们的二人影院',
          mode: SessionMode.duoPrivate,
          deviceId: 'dev_me',
          nickname: '念念',
          token: 'tok',
          inviteCode: '482910',
        ),
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Switch to Party Room
      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '周末开黑看番房',
        hostDeviceId: 'dev_me',
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Hot-detach back to Solo
      session.detachToSoloMode();
      await tester.pump(const Duration(milliseconds: 400));
      expect(initCount, 1);
      expect(disposeCount, 0);
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);
    });

    testWidgets(
        'Solo HUD shows Hot-Promote sheet and switches episodes/lines cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo shows Hot-Promote CTA and does NOT show bubble input
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_bubble_input')), findsNothing);

      // Open Hot-Promote panel
      await tester.tap(find.byKey(const ValueKey('watch_hot_promote_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('watch_hot_promote_panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('hot_promote_duo_option')), findsOneWidget);
      expect(find.byKey(const ValueKey('hot_promote_party_option')), findsOneWidget);

      // Close Hot-Promote panel, then open Episode & PlayLine selector panel
      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('watch_hot_promote_panel')),
        matching: find.byIcon(Icons.close_rounded),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('watch_hot_promote_panel')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_episode_selector_panel')),
        findsOneWidget,
      );
      expect(find.text('第02集 · 导演剪辑版'), findsOneWidget);

      // Switch to backup line and pick episode
      await tester.tap(find.byKey(const ValueKey('episode_line_chip_1')));
      await tester.pumpAndSettle();
      expect(find.text('第01集 · 720P 流畅'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('episode_item_bbb_backup_720p')));
      await tester.pump();
      expect(session.loadedDescriptors.length, 1);
      expect(session.loadedDescriptors.first.epId, 'bbb_backup_720p');
      expect(session.loadedDescriptors.first.lineIndex, 1);

      // Drain transient toast timer
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
        'Private Duo HUD displays lock badge, partner status, POKE ripple & cooldown, and detach',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.duoPrivate,
        spaceName: '我们的二人影院',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'duo_1',
          spaceName: '我们的二人影院',
          mode: SessionMode.duoPrivate,
          deviceId: 'dev_me',
          nickname: '念念',
          token: 'tok',
        ),
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_me',
            nickname: '念念',
            colorHex: '#E08A7B',
            role: 'HOST',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'dev_partner',
            nickname: '小葵',
            colorHex: '#F4B8A8',
            role: 'MEMBER',
            state: 'BUFFERING',
            isOnline: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.duoPrivate),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('watch_duo_lock_badge')), findsOneWidget);
      expect(find.text('小葵 · 缓冲中…'), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_bubble_input')), findsOneWidget);

      // Tap POKE -> triggers ripple, toast, and 3s cooldown
      await tester.tap(find.byKey(const ValueKey('watch_duo_poke_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(session.pokeCount, 1);
      expect(find.byKey(const ValueKey('watch_duo_poke_ripple')), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_duo_poke_toast')), findsOneWidget);
      expect(find.text('戳一戳 (3s)'), findsOneWidget);

      // Detach to Solo
      await tester.tap(find.byKey(const ValueKey('watch_detach_solo_btn')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(session.isSolo, isTrue);
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);

      // Drain remaining timers cleanly
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Party Room HUD shows avatar cluster overflow, barrier roll-call, detached catch-up pill, and subtitle-safe bubbles',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '周末开黑看番房',
        controlMode: 'HOST_ONLY',
        hostDeviceId: 'dev_me',
        timekeeperId: 'dev_me',
        isRoomLocked: false,
        isWaitingRoomReady: true,
        isDetached: true,
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_1',
          spaceName: '周末开黑看番房',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_me',
          nickname: '念念',
          token: 'tok',
          inviteCode: '482910',
        ),
        barrierProgress: const BarrierProgress(
          readyCount: 2,
          targetCount: 4,
          waitingNicknames: ['阿强', '小林'],
        ),
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_me',
            nickname: '念念',
            colorHex: '#6CC4B2',
            role: 'HOST',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'm2',
            nickname: '小葵',
            colorHex: '#E39C7E',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'm3',
            nickname: '阿强',
            colorHex: '#7FAEE8',
            role: 'MEMBER',
            state: 'BUFFERING',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'm4',
            nickname: '小林',
            colorHex: '#D8B86A',
            role: 'MEMBER',
            state: 'BUFFERING',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'm5',
            nickname: '小美',
            colorHex: '#B89BE0',
            role: 'MEMBER',
            state: 'BACKGROUND',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'm6',
            nickname: '老周',
            colorHex: '#8CC98A',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.partyRoom),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pump();

      // Avatar cluster overflow (+1 for 6 online members) & copyable room code
      expect(find.byKey(const ValueKey('watch_party_avatar_overflow')), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('码 482 910'), findsOneWidget);
      expect(find.text('房主控场'), findsOneWidget);
      expect(find.text('锁房'), findsOneWidget);

      // Barrier roll-call HUD + Force Start button
      expect(find.byKey(const ValueKey('watch_party_barrier_hud')), findsOneWidget);
      expect(find.text('等待就绪 (2/4)'), findsOneWidget);
      expect(find.text('正在缓冲：阿强、小林'), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_barrier_force_start_btn')), findsOneWidget);

      // Detached catch-up pill
      expect(find.byKey(const ValueKey('watch_detached_catchup_pill')), findsOneWidget);
      expect(find.textContaining('点击一键追上大部队'), findsOneWidget);

      // Emit a light danmaku bubble and assert it stays inside top-right safe zone
      // well above the bottom 22% subtitle zone (720 * 0.78 = 561.6)
      session.emitIncomingBubble(
        const FloatingBubbleItem(
          id: 'b1',
          senderNickname: '阿强',
          colorHex: '#7FAEE8',
          content: '这段运镜太帅了',
        ),
      );
      await tester.pump();
      final bubbleFinder = find.byKey(const ValueKey('watch_floating_bubbles_zone'));
      expect(bubbleFinder, findsOneWidget);
      final bubbleRect = tester.getRect(bubbleFinder);
      expect(bubbleRect.right, greaterThan(900));
      expect(bubbleRect.bottom, lessThan(720 * 0.78));

      // Tap Force Start and Resync
      await tester.tap(find.byKey(const ValueKey('watch_barrier_force_start_btn')));
      await tester.tap(find.byKey(const ValueKey('watch_detached_catchup_pill')));
      await tester.pump();
      expect(session.forceStartCount, 1);
      expect(session.resyncCount, 1);

      // Drain bubble expiry timer cleanly
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
