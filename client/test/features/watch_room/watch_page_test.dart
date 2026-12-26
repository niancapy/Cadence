import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/player/video_aspect_mode.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

class _FakePlayerFullscreenAdapter extends PlayerFullscreenAdapter {
  bool _fullscreen = false;
  int enterCount = 0;
  int exitCount = 0;

  @override
  bool get isFullscreen => _fullscreen;

  @override
  Future<void> enterFullscreen() async {
    enterCount++;
    _fullscreen = true;
  }

  @override
  Future<void> exitFullscreen() async {
    exitCount++;
    _fullscreen = false;
  }
}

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
      name: '超清线路',
      episodes: [
        EpisodeItem(epId: 'bbb_hls_1080p', title: '第01集 · 1080P 正片'),
        EpisodeItem(epId: 'bbb_hls_720p', title: '第02集 · 导演剪辑版'),
      ],
    ),
    PlayLine(
      name: '流畅备用',
      episodes: [
        EpisodeItem(epId: 'bbb_backup_720p', title: '第01集 · 720P 流畅'),
      ],
    ),
  ];

  testWidgets('cold empty snapshot hides the old surface and blocks controls',
      (tester) async {
    final player = FakePlayer(playing: true);
    final local =
        createTestLocalPlayer(player: player, initialMedia: sampleMedia);
    final socket = TestSocket();
    final session = SyncSessionController(
      localPlayer: local,
      createClient: (_) => socket,
    );
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    const surface = ValueKey('old_room_frame');
    await tester.pumpWidget(MaterialApp(
      theme: buildCadenceDarkTheme(SessionMode.partyRoom),
      home: WatchPage(
        localPlayer: local,
        syncSession: session,
        deviceId: 'me',
        videoSurfaceBuilder: (_) => const SizedBox.expand(key: surface),
      ),
    ));
    final element = tester.element(find.byKey(surface));
    session.attachSpace(const SpaceCredentials(
      serverBaseUrl: 'https://relay.test',
      spaceId: 'room',
      spaceName: '空房',
      mode: SessionMode.partyRoom,
      deviceId: 'me',
      nickname: '我',
      token: 'token',
    ));
    socket.receive('ROOM_SNAPSHOT', {'host_device_id': 'me'});
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('watch_empty_media_guide')), findsOneWidget);
    expect(find.byKey(surface), findsNothing);
    expect(tester.element(find.byKey(surface, skipOffstage: false)),
        same(element));
    expect(
        find.byKey(const ValueKey('watch_bottom_controls_slot')), findsNothing);
    final position = player.state.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.dragFrom(const Offset(40, 200), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(player.state.playing, isFalse);
    expect(player.state.position, position);
    expect(socket.sent, isEmpty);
  });

  group('WatchPage minimal cinema HUD, drawers, and Red Line 1 invariance', () {
    testWidgets(
        'RED LINE 1: preserves persistent video surface across Solo -> Duo -> Party -> Solo switches',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
          theme: buildCadenceLightTheme(SessionMode.solo),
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
        spaceName: '周末放映厅',
        hostDeviceId: 'dev_me',
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Detach back to Solo
      session.detachToSoloMode();
      await tester.pump(const Duration(milliseconds: 400));
      expect(initCount, 1);
      expect(disposeCount, 0);
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);
    });

    testWidgets(
        'Solo HUD shows clean invite & episode drawers, switches episodes/lines, and auto-hides HUD after 3s playback',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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

      final fullscreenAdapter = _FakePlayerFullscreenAdapter();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            fullscreenAdapter: fullscreenAdapter,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo shows clean icon actions and hides bubble input
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_episodes_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_fullscreen_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_bubble_input')), findsNothing);

      // Open Invite (Hot-Promote) panel
      await tester.tap(find.byKey(const ValueKey('watch_hot_promote_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_hot_promote_panel')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('hot_promote_duo_option')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('hot_promote_party_option')),
        findsOneWidget,
      );

      // Close Invite panel, open Episode selector panel
      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('watch_hot_promote_panel')),
        matching: find.byIcon(Icons.close_rounded),
      ));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_hot_promote_panel')),
        findsNothing,
      );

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

      await tester
          .tap(find.byKey(const ValueKey('episode_item_bbb_backup_720p')));
      await tester.pump();
      expect(session.loadedDescriptors.length, 1);
      expect(session.loadedDescriptors.first.epId, 'bbb_backup_720p');
      expect(session.loadedDescriptors.first.lineIndex, 1);

      // Start playing -> HUD stays visible at 3.0s and auto-hides after 3.5s idle
      await player.play();
      await tester.pump();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        1.0,
      );
      await tester.pump(const Duration(seconds: 3));
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        1.0,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        0.0,
      );
    });

    testWidgets(
        'Private Duo HUD displays lock badge, partner status, poke ripple & cooldown, and detach',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
          theme: buildCadenceLightTheme(SessionMode.duoPrivate),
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

      // Tap poke -> triggers ripple, toast, and 3s cooldown
      await tester.tap(find.byKey(const ValueKey('watch_duo_poke_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(session.pokeCount, 1);
      expect(
        find.byKey(const ValueKey('watch_duo_poke_ripple')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('watch_duo_poke_toast')), findsOneWidget);
      expect(find.text('戳一戳 (3s)'), findsOneWidget);

      // Detach to Solo
      await tester.tap(find.byKey(const ValueKey('watch_detach_solo_btn')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(session.isSolo, isTrue);
      expect(find.byKey(const ValueKey('watch_hot_promote_btn')), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Party Room HUD shows avatar cluster overflow, barrier roll-call, detached catch-up pill, natural Chinese member roles, and subtitle-safe bubbles',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
        spaceName: '周末放映厅',
        controlMode: 'HOST_ONLY',
        hostDeviceId: 'dev_me',
        timekeeperId: 'dev_me',
        isRoomLocked: false,
        isWaitingRoomReady: true,
        isDetached: true,
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_1',
          spaceName: '周末放映厅',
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
          theme: buildCadenceLightTheme(SessionMode.partyRoom),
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

      expect(
        find.byKey(const ValueKey('watch_party_avatar_overflow')),
        findsOneWidget,
      );
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('482 910'), findsOneWidget);
      expect(find.text('主持人模式'), findsOneWidget);
      expect(find.text('锁房'), findsOneWidget);

      // Barrier roll-call HUD + Force Start button
      expect(
        find.byKey(const ValueKey('watch_party_barrier_hud')),
        findsOneWidget,
      );
      expect(find.text('等待就绪 (2/4)'), findsOneWidget);
      expect(find.text('正在缓冲：阿强、小林'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watch_barrier_force_start_btn')),
        findsOneWidget,
      );

      // Detached catch-up pill
      expect(
        find.byKey(const ValueKey('watch_detached_catchup_pill')),
        findsOneWidget,
      );
      expect(find.textContaining('点击一键追平'), findsOneWidget);

      // Subtitle-safe light danmaku bubble
      session.emitIncomingBubble(
        const FloatingBubbleItem(
          id: 'b1',
          senderNickname: '阿强',
          colorHex: '#7FAEE8',
          content: '这段运镜太帅了',
        ),
      );
      await tester.pump();
      final bubbleFinder =
          find.byKey(const ValueKey('watch_floating_bubbles_zone'));
      expect(bubbleFinder, findsOneWidget);
      final bubbleRect = tester.getRect(bubbleFinder);
      expect(bubbleRect.right, greaterThan(900));
      expect(bubbleRect.bottom, lessThan(800 * 0.78));

      // Open members panel -> verify natural Chinese labels (no "Timekeeper" jargon)
      await tester.tap(find.byKey(const ValueKey('watch_party_roster_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('时间基准'), findsOneWidget);
      expect(find.text('Timekeeper'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('party_manage_close_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Tap Force Start and Resync
      await tester
          .tap(find.byKey(const ValueKey('watch_barrier_force_start_btn')));
      await tester
          .tap(find.byKey(const ValueKey('watch_detached_catchup_pill')));
      await tester.pump();
      expect(session.forceStartCount, 1);
      expect(session.resyncCount, 1);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Desktop keyboard shortcuts control playback, seek, volume, speed, immersive HUD, and Escape dismiss',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(
        playing: false,
        position: const Duration(seconds: 72),
        duration: const Duration(minutes: 9, seconds: 56),
        volume: 80.0,
        rate: 1.0,
      );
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

      final fullscreenAdapter = _FakePlayerFullscreenAdapter();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            fullscreenAdapter: fullscreenAdapter,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 82));
      expect(
        find.byKey(const ValueKey('watch_gesture_indicator')),
        findsOneWidget,
      );
      expect(find.text('+10s'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 72));
      expect(find.text('-10s'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(player.state.volume, 75.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(player.state.volume, 80.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.pump();
      expect(localPlayer.baseSpeed, 0.75);
      expect(player.state.rate, 0.75);

      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.pump();
      expect(localPlayer.baseSpeed, 1.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.pump();
      expect(localPlayer.baseSpeed, 1.25);

      expect(fullscreenAdapter.isFullscreen, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(fullscreenAdapter.isFullscreen, isTrue);
      expect(fullscreenAdapter.enterCount, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_fullscreen_btn')),
          matching: find.byIcon(Icons.fullscreen_exit_rounded),
        ),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_episode_selector_panel')),
        findsOneWidget,
      );

      // Esc first closes open drawer while keeping fullscreen
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_episode_selector_panel')),
        findsNothing,
      );
      expect(fullscreenAdapter.isFullscreen, isTrue);

      // Next Esc exits native fullscreen
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(fullscreenAdapter.isFullscreen, isFalse);
      expect(fullscreenAdapter.exitCount, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_fullscreen_btn')),
          matching: find.byIcon(Icons.fullscreen_rounded),
        ),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
        'Desktop keyboard shortcuts do NOT steal keys while chat TextField is focused',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(
        playing: false,
        position: const Duration(seconds: 72),
        rate: 1.0,
      );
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
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.duoPrivate),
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

      await tester.tap(find.byKey(const ValueKey('watch_bubble_input')));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();

      expect(player.state.playing, isFalse);
      expect(player.state.position, const Duration(seconds: 72));
      expect(localPlayer.baseSpeed, 1.0);
      final topOpacity = tester.widget<AnimatedOpacity>(
        find.byKey(const ValueKey('watch_top_hud_opacity')),
      );
      expect(topOpacity.opacity, 1.0);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isTrue);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Mobile horizontal drag seek preview, single-tap HUD toggle, and boundary overlays preserve video surface (Red Line 1)',
        (tester) async {
      tester.view.physicalSize = const Size(900, 520);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int initCount = 0;
      int disposeCount = 0;
      SharedMediaDescriptor? retriedMedia;

      final player = FakePlayer(
        playing: false,
        position: const Duration(seconds: 100),
        duration: const Duration(seconds: 600),
      );
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final resolveNotifier =
          ValueNotifier<MediaResolveState>(MediaResolveState.idle);
      final reconnectNotifier = ValueNotifier<String?>(null);
      addTearDown(() async {
        resolveNotifier.dispose();
        reconnectNotifier.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            availableLines: sampleLines,
            mediaResolveState: resolveNotifier,
            reconnectStatus: reconnectNotifier,
            onRetryMedia: (desc) async {
              retriedMedia = desc;
              resolveNotifier.value = MediaResolveState.idle;
            },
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

      // Single tap toggles HUD without rebuilding video surface
      await tester.tapAt(const Offset(450, 260));
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        0.0,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Horizontal drag previews seek and commits seek on drag end
      final gesture = await tester.startGesture(const Offset(300, 260));
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(180, 0));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_drag_seek_preview')),
        findsOneWidget,
      );
      await gesture.up();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_drag_seek_preview')),
        findsNothing,
      );
      expect(player.state.position.inSeconds, 142);
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Missing plugin alignment loading overlay
      resolveNotifier.value = const MediaResolveState(
        phase: MediaResolvePhase.installingPlugin,
        descriptor: sampleMedia,
        message: '检测到本地缺少插件，正在从已订阅仓库自动拉取安装…',
        isMissingPluginAlignment: true,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_plugin_align_overlay')),
        findsOneWidget,
      );
      expect(find.text('正在准备所需扩展'), findsOneWidget);
      expect(find.text('2. 自动拉取安装'), findsOneWidget);

      // Parse failure overlay + Retry action
      resolveNotifier.value = const MediaResolveState(
        phase: MediaResolvePhase.error,
        descriptor: sampleMedia,
        message: '仓库源不可达，请稍后重试',
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_media_error_overlay')),
        findsOneWidget,
      );
      expect(find.text('仓库源不可达，请稍后重试'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('watch_media_retry_btn')));
      await tester.pump();
      expect(retriedMedia?.epId, sampleMedia.epId);
      expect(
        find.byKey(const ValueKey('watch_media_error_overlay')),
        findsNothing,
      );

      // Weak-network reconnect pill in Duo mode keeps video mounted
      session.applyState(mode: SessionMode.duoPrivate, spaceName: '二人影院');
      reconnectNotifier.value = '同步重连中 (第2次)…';
      await tester.pump();
      expect(find.byKey(const ValueKey('watch_reconnect_pill')), findsOneWidget);
      expect(find.text('同步重连中 (第2次)…'), findsOneWidget);
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets(
        'Empty room shows minimal WatchEmptyMediaGuide ("选择影片") without defaulting to BBB, and preserves Red Line 1',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int initCount = 0;
      int disposeCount = 0;

      final player = FakePlayer(playing: false, duration: Duration.zero);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final hub = await demoVideoHub();
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '新开空房放映厅',
        hostDeviceId: 'dev_me',
        controlMode: 'HOST_ONLY',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_empty',
          spaceName: '新开空房放映厅',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_me',
          nickname: '念念',
          token: 'tok',
          inviteCode: '123456',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.partyRoom),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            pluginHub: hub,
            videoSurfaceBuilder: (_) => _LifecycleTrackingVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(localPlayer.currentMedia, isNull);
      expect(
        find.byKey(const ValueKey('watch_empty_media_guide')),
        findsOneWidget,
      );
      expect(find.text('选择影片开始观看'), findsOneWidget);
      expect(find.text('选择影片'), findsOneWidget);
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.tap(
        find.byKey(const ValueKey('watch_empty_open_episodes_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('room_media_switcher_sheet')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('watch_episode_selector_panel')), findsNothing);
      expect(find.byKey(const ValueKey('episode_item_bbb_hls_1080p')), findsNothing);
      expect(find.byIcon(Icons.equalizer_rounded), findsNothing);
      expect(initCount, 1);
      expect(disposeCount, 0);

      expect(find.textContaining('Sintel'), findsNothing);
      expect(find.text('搜索已启用的影视源，或前往扩展页安装'), findsOneWidget);
      await searchSintel(tester);
      await tester.tap(
        find.byKey(const ValueKey(
            'switcher_video_local://custom_mock_vod_demo_sintel_demo')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('switcher_video_ep_sintel_demo_0_sintel_ep01')),
      );
      await tester.pumpAndSettle();
      expect(session.loadedDescriptors.length, 1);
      expect(session.loadedDescriptors.first.mediaId, 'sintel_demo');
      expect(session.loadedDescriptors.first.epId, 'sintel_ep01');
      expect(
        find.byKey(const ValueKey('watch_empty_media_guide')),
        findsNothing,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Reopening episode drawer highlights current episode
      await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('episode_empty_room_guide')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('episode_item_sintel_ep01')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
        'Empty HOST_ONLY Party Room shows concise read-only wait guidance for non-host members',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false, duration: Duration.zero);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '房主控场空房',
        hostDeviceId: 'dev_host',
        controlMode: 'HOST_ONLY',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_empty_guest',
          spaceName: '房主控场空房',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_guest',
          nickname: '小葵',
          token: 'tok',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.partyRoom),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_guest',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('watch_empty_media_guide')),
        findsOneWidget,
      );
      expect(find.text('等待主持人选择影片'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watch_empty_open_episodes_btn')),
        findsNothing,
      );
    });

    testWidgets(
        'WatchPage adapts across Light & Dark themes and compact mobile (390x844) without overflow while keeping pure-black canvas and Red Line 1',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int initCount = 0;
      int disposeCount = 0;

      final player = FakePlayer(playing: false, duration: Duration.zero);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final themeController = CadenceThemeController(
        initialMode: ThemeMode.light,
      );
      addTearDown(() async {
        themeController.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeController,
          builder: (context, child) {
            return MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeController.themeMode,
              home: child,
            );
          },
          child: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_theme_watch',
            videoSurfaceBuilder: (_) => _LifecycleTrackingVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(lightScaffold.backgroundColor, const Color(0xFF000000));
      final lightGuideCard = tester.widget<Card>(
        find.descendant(
          of: find.byKey(const ValueKey('watch_empty_media_guide')),
          matching: find.byType(Card),
        ),
      );
      expect(lightGuideCard.color, const Color(0xFFFFFFFF));
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Switch to Dark mode live -> video canvas remains mounted (Red Line 1), Card turns Dark
      await themeController.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(darkScaffold.backgroundColor, const Color(0xFF000000));
      final darkGuideCard = tester.widget<Card>(
        find.descendant(
          of: find.byKey(const ValueKey('watch_empty_media_guide')),
          matching: find.byType(Card),
        ),
      );
      expect(darkGuideCard.color, const Color(0xFF3A3A3C));
      expect(initCount, 1);
      expect(disposeCount, 0);
    });

    testWidgets(
        'WatchPage renders zero overflow across mobile portrait (390x844) and landscape (844x390) with notch SafeArea, >=48dp controls, drawers, and Red Line 1 invariance',
        (tester) async {
      int initCount = 0;
      int disposeCount = 0;

      final player = FakePlayer(
        playing: false,
        position: const Duration(minutes: 2, seconds: 15),
        duration: const Duration(minutes: 14, seconds: 48),
      );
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

      final mediaQueryNotifier = ValueNotifier<MediaQueryData>(
        const MediaQueryData(
          size: Size(390, 844),
          padding: EdgeInsets.fromLTRB(0, 47, 0, 34),
          viewPadding: EdgeInsets.fromLTRB(0, 47, 0, 34),
        ),
      );
      addTearDown(mediaQueryNotifier.dispose);

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          darkTheme: buildCadenceDarkTheme(SessionMode.solo),
          themeMode: ThemeMode.dark,
          home: ValueListenableBuilder<MediaQueryData>(
            valueListenable: mediaQueryNotifier,
            builder: (context, mq, child) => MediaQuery(data: mq, child: child!),
            child: WatchPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_mobile_watch',
              availableLines: sampleLines,
              videoSurfaceBuilder: (_) => _LifecycleTrackingVideoSurface(
                onInit: () => initCount++,
                onDispose: () => disposeCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Verify primary touch targets >= 48x48dp in mobile portrait
      for (final key in const [
        ValueKey('watch_back_btn'),
        ValueKey('watch_episodes_btn'),
        ValueKey('watch_play_pause_btn'),
        ValueKey('watch_speed_btn'),
        ValueKey('watch_mute_btn'),
        ValueKey('watch_fullscreen_btn'),
      ]) {
        final targetSize = tester.getSize(find.byKey(key));
        expect(
          targetSize.width,
          greaterThanOrEqualTo(48),
          reason: '$key width < 48dp',
        );
        expect(
          targetSize.height,
          greaterThanOrEqualTo(48),
          reason: '$key height < 48dp',
        );
      }

      for (final key in ['watch_top_hud', 'watch_bottom_hud_opacity']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
      }

      // Open Episode bottom drawer on portrait 390x844
      await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('watch_episode_selector_panel')),
        findsOneWidget,
      );
      final header = find.byType(AppleSheetHeader);
      expect(header, findsOneWidget);
      expect(tester.widget<AppleSheetHeader>(header).showGrabber, isTrue);

      // Rotate live to mobile landscape (844x390) with notch/home-indicator insets
      tester.view.physicalSize = const Size(844, 390);
      mediaQueryNotifier.value = const MediaQueryData(
        size: Size(844, 390),
        padding: EdgeInsets.fromLTRB(47, 0, 47, 21),
        viewPadding: EdgeInsets.fromLTRB(47, 0, 47, 21),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.widget<AppleSheetHeader>(header).showGrabber, isFalse);
      // Red Line 1: rotation NEVER rebuilds the underlying Video surface
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Close drawer, check Duo & Party HUDs on both landscape (844x390) and portrait (390x844)
      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('watch_episode_selector_panel')),
        matching: find.byIcon(Icons.close_rounded),
      ));
      await tester.pumpAndSettle();

      // Switch to Duo on landscape
      session.applyState(
        mode: SessionMode.duoPrivate,
        spaceName: '我们的二人影院',
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_mobile_watch',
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
            state: 'ONLINE',
            isOnline: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Rotate back to portrait (390x844) while in Duo mode
      tester.view.physicalSize = const Size(390, 844);
      mediaQueryNotifier.value = const MediaQueryData(
        size: Size(390, 844),
        padding: EdgeInsets.fromLTRB(0, 47, 0, 34),
        viewPadding: EdgeInsets.fromLTRB(0, 47, 0, 34),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to Party Room on portrait (390x844) and landscape (844x390)
      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '周末多人超级影院',
        hostDeviceId: 'dev_mobile_watch',
        controlMode: 'HOST_ONLY',
        isDetached: true,
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_m',
          spaceName: '周末多人超级影院',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_mobile_watch',
          nickname: '念念',
          token: 'tok',
          inviteCode: '482910',
        ),
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_mobile_watch',
            nickname: '念念',
            colorHex: '#6CC4B2',
            role: 'HOST',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'p2',
            nickname: '小葵',
            colorHex: '#E39C7E',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'p3',
            nickname: '阿强',
            colorHex: '#7FAEE8',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'p4',
            nickname: '小林',
            colorHex: '#D8B86A',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(844, 390);
      mediaQueryNotifier.value = const MediaQueryData(
        size: Size(844, 390),
        padding: EdgeInsets.fromLTRB(47, 0, 47, 21),
        viewPadding: EdgeInsets.fromLTRB(47, 0, 47, 21),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(initCount, 1);
      expect(disposeCount, 0);

      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'narrow portrait WatchPage keeps barrier, notice, reconnect pills, and bubbles strictly below wrapped WatchTopHud and clears 48dp Android 3-button nav bar',
        (tester) async {
      // Simulates 1080x2400 @ ~2.625x (411x914dp) with Android 3-button nav bar
      const screenSize = Size(411, 914);
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 48);
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 48);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      int initCount = 0;
      int disposeCount = 0;

      final player = FakePlayer(
        playing: false,
        position: const Duration(seconds: 20),
        duration: const Duration(seconds: 52),
      );
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final reconnectNotifier = ValueNotifier<String?>('网络波动，正在重连…');
      addTearDown(() async {
        reconnectNotifier.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '周末放映厅',
        hostDeviceId: 'dev_host',
        controlMode: 'CO_CONTROL',
        isWaitingRoomReady: true,
        latestNotice: '念念 调整了进度',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_android',
          spaceName: '周末放映厅',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_host',
          nickname: '念念',
          token: 'tok',
          inviteCode: '552884',
        ),
        barrierProgress: const BarrierProgress(
          readyCount: 1,
          targetCount: 2,
          waitingNicknames: ['小葵'],
        ),
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_host',
            nickname: '念念',
            colorHex: '#E08A7B',
            role: 'HOST',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'dev_p2',
            nickname: '小葵',
            colorHex: '#6CC4B2',
            role: 'MEMBER',
            state: 'BUFFERING',
            isOnline: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.partyRoom),
          darkTheme: buildCadenceDarkTheme(SessionMode.partyRoom),
          themeMode: ThemeMode.dark,
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_host',
            availableLines: sampleLines,
            reconnectStatus: reconnectNotifier,
            videoSurfaceBuilder: (_) => _LifecycleTrackingVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pump();

      session.emitIncomingBubble(
        const FloatingBubbleItem(
          id: 'b_android',
          senderNickname: '小葵',
          colorHex: '#6CC4B2',
          content: '画面很清晰',
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(initCount, 1);
      expect(disposeCount, 0);

      final topHudRect =
          tester.getRect(find.byKey(const ValueKey('watch_top_hud')));
      final barrierRect =
          tester.getRect(find.byKey(const ValueKey('watch_party_barrier_hud')));
      final noticeRect =
          tester.getRect(find.byKey(const ValueKey('watch_notice_pill')));
      final reconnectRect =
          tester.getRect(find.byKey(const ValueKey('watch_reconnect_pill')));
      final bubbleRect = tester
          .getRect(find.byKey(const ValueKey('watch_floating_bubbles_zone')));

      // Strictly below multi-row wrapped WatchTopHud (zero overlap)
      expect(barrierRect.top, greaterThanOrEqualTo(topHudRect.bottom));
      expect(noticeRect.top, greaterThanOrEqualTo(barrierRect.bottom));
      expect(noticeRect.top, greaterThanOrEqualTo(topHudRect.bottom));
      expect(reconnectRect.top, greaterThanOrEqualTo(barrierRect.bottom));
      expect(bubbleRect.top, greaterThanOrEqualTo(noticeRect.bottom));

      // Bottom controls & bubble input stay strictly above 48dp 3-button nav bar
      final bubbleInputRect =
          tester.getRect(find.byKey(const ValueKey('watch_bubble_input')));
      expect(
        bubbleInputRect.bottom,
        lessThanOrEqualTo(screenSize.height - 48.0),
      );

      // Verify Duo mode poke toast also stays strictly below wrapped Duo top HUD
      session.applyState(
        mode: SessionMode.duoPrivate,
        isWaitingRoomReady: false,
        latestNotice: null,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('watch_duo_poke_btn')));
      await tester.pump();
      final duoTopHudRect =
          tester.getRect(find.byKey(const ValueKey('watch_top_hud')));
      final pokeToastRect =
          tester.getRect(find.byKey(const ValueKey('watch_duo_poke_toast')));
      expect(pokeToastRect.top, greaterThanOrEqualTo(duoTopHudRect.bottom));

      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
      expect(initCount, 1);
      expect(disposeCount, 0);
    });

    testWidgets(
        'Native fullscreen adapter toggles via button, PopScope exits before popping route, and dispose restores cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
      final fullscreen = _FakePlayerFullscreenAdapter();
      var initCount = 0;
      var disposeCount = 0;
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  key: const ValueKey('open_watch_route_btn'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => WatchPage(
                          localPlayer: localPlayer,
                          syncSession: session,
                          deviceId: 'dev_me',
                          availableLines: sampleLines,
                          fullscreenAdapter: fullscreen,
                          videoSurfaceBuilder: (_) =>
                              _LifecycleTrackingVideoSurface(
                            onInit: () => initCount++,
                            onDispose: () => disposeCount++,
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open_watch_route_btn')));
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Tap bottom fullscreen button -> enters real fullscreen without rebuilding Video
      await tester.tap(find.byKey(const ValueKey('watch_fullscreen_btn')));
      await tester.pump();
      expect(fullscreen.isFullscreen, isTrue);
      expect(fullscreen.enterCount, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_fullscreen_btn')),
          matching: find.byIcon(Icons.fullscreen_exit_rounded),
        ),
        findsOneWidget,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // System back / Navigator.maybePop while fullscreen exits fullscreen instead of popping route
      final navState = tester.state<NavigatorState>(find.byType(Navigator));
      await navState.maybePop();
      await tester.pumpAndSettle();
      expect(navState.canPop(), isTrue);
      expect(fullscreen.isFullscreen, isFalse);
      expect(fullscreen.exitCount, 1);
      expect(find.byKey(const ValueKey('watch_fullscreen_btn')), findsOneWidget);

      // Re-enter fullscreen and unmount route directly -> dispose() restores non-fullscreen
      await tester.tap(find.byKey(const ValueKey('watch_fullscreen_btn')));
      await tester.pump();
      expect(fullscreen.isFullscreen, isTrue);
      navState.pop();
      await tester.pumpAndSettle();
      expect(fullscreen.isFullscreen, isFalse);
      expect(fullscreen.exitCount, 2);

      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
        'Long-press 2.0x boost works in Solo without mutating baseSpeed, syncs in Duo, and is blocked for HOST_ONLY non-controller',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: true, rate: 1.25);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      localPlayer.baseSpeed = 1.25;
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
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

      final center = tester.getCenter(
        find.byKey(const ValueKey('watch_gesture_layer')),
      );

      // 1. Solo mode: long press boosts rate to 2.0 without modifying baseSpeed
      final gesture1 = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 650));
      expect(player.state.rate, 2.0);
      expect(localPlayer.baseSpeed, 1.25);
      expect(
        find.byKey(const ValueKey('watch_long_press_speed_pill')),
        findsOneWidget,
      );

      await gesture1.up();
      await tester.pump();
      expect(player.state.rate, 1.25);
      expect(localPlayer.baseSpeed, 1.25);
      expect(
        find.byKey(const ValueKey('watch_long_press_speed_pill')),
        findsNothing,
      );

      // 2. Party HOST_ONLY non-controller: long press does NOT mutate playback rate
      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '主持人放映厅',
        hostDeviceId: 'dev_host',
        presenterId: 'dev_host',
        controlMode: 'HOST_ONLY',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'party_host_only',
          spaceName: '主持人放映厅',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_guest',
          nickname: '小葵',
          token: 'tok',
        ),
      );
      await tester.pump();

      final gesture2 = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 650));
      expect(player.state.rate, 1.25);
      expect(
        find.byKey(const ValueKey('watch_long_press_speed_pill')),
        findsNothing,
      );
      expect(find.text('主持人模式下暂不支持长按倍速快放'), findsOneWidget);
      await gesture2.up();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        '3-zone double-tap, left brightness & right volume vertical swipes, screen lock, 5-mode aspect ratio (zero Video rebuild), and 3.5s hover HUD',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(
        playing: true,
        position: const Duration(seconds: 120),
        duration: const Duration(minutes: 10),
        volume: 60.0,
      );
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: sampleMedia,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      var initCount = 0;
      var disposeCount = 0;
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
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
      await tester.pump();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // 1. 5-mode aspect ratio switching via bottom control preserves Video node
      await tester.tap(find.byKey(const ValueKey('watch_aspect_mode_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('watch_aspect_option_ratio4x3')));
      await tester.pump();
      final box4x3 = tester.widget<SizedBox>(
        find.byKey(const ValueKey('watch_video_aspect_box')),
      );
      final expected4x3 =
          VideoAspectMode.ratio4x3.computeViewportSize(const Size(1280, 800));
      expect(box4x3.width, closeTo(expected4x3.width, 0.5));
      expect(box4x3.height, closeTo(expected4x3.height, 0.5));
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.tap(find.byKey(const ValueKey('watch_aspect_mode_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('watch_aspect_option_contain')));
      await tester.pump();
      final boxContain = tester.widget<SizedBox>(
        find.byKey(const ValueKey('watch_video_aspect_box')),
      );
      expect(boxContain.width, 1280.0);
      expect(boxContain.height, 800.0);
      expect(initCount, 1);
      expect(disposeCount, 0);

      // 2. Left 1/3 double-tap seeks back 10s; right 1/3 seeks forward 10s
      const leftPoint = Offset(180, 400);
      await tester.tapAt(leftPoint);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(leftPoint);
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 110));

      const rightPoint = Offset(1100, 400);
      await tester.tapAt(rightPoint);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(rightPoint);
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 120));

      // 3. Right-half vertical drag up increases volume; left-half drag down dims software brightness
      await tester.dragFrom(const Offset(1000, 450), const Offset(0, -140));
      await tester.pump();
      expect(player.state.volume, greaterThan(60.0));

      await tester.dragFrom(const Offset(260, 260), const Offset(0, 180));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_brightness_overlay')),
        findsOneWidget,
      );

      // 4. Screen lock hides HUD, blocks playback gestures, unlock restores HUD
      await tester.tap(find.byKey(const ValueKey('watch_lock_btn')));
      await tester.pump();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        0.0,
      );
      expect(find.byKey(const ValueKey('watch_unlock_btn')), findsOneWidget);

      // Double tap while locked must NOT seek
      await tester.tapAt(rightPoint);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(rightPoint);
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 120));

      // Tap unlock restores HUD
      if (tester
              .widget<AnimatedOpacity>(
                find.ancestor(
                  of: find.byKey(const ValueKey('watch_unlock_btn')),
                  matching: find.byType(AnimatedOpacity),
                ),
              )
              .opacity ==
          0.0) {
        await tester.tapAt(const Offset(640, 400));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('watch_unlock_btn')));
      await tester.pump();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        1.0,
      );

      // 5. Idle 3.5s auto-hides HUD, desktop mouse hover reveals HUD again
      await tester.pump(const Duration(milliseconds: 3600));
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        0.0,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(640, 400));
      await mouse.moveTo(const Offset(660, 410));
      await tester.pump();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('watch_top_hud_opacity')),
            )
            .opacity,
        1.0,
      );
      await mouse.removePointer();

      await tester.pump(const Duration(seconds: 4));
      expect(initCount, 1);
      expect(disposeCount, 0);
    });

    testWidgets(
        'WatchPage renders zero overflow across 4 viewports (1280x800, 844x390, 390x844, 320x700 + 48dp Android bar) with aspect & fullscreen controls',
        (tester) async {
      final sizes = <({Size size, double bottomBar})>[
        (size: const Size(1280, 800), bottomBar: 0),
        (size: const Size(844, 390), bottomBar: 0),
        (size: const Size(390, 844), bottomBar: 48),
        (size: const Size(320, 700), bottomBar: 48),
      ];

      for (final spec in sizes) {
        tester.view.physicalSize = spec.size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewPadding = FakeViewPadding(bottom: spec.bottomBar);
        tester.view.padding = FakeViewPadding(bottom: spec.bottomBar);

        final player = FakePlayer(playing: false);
        final localPlayer = createTestLocalPlayer(
          player: player,
          initialMedia: sampleMedia,
        );
        final session = TestSyncSessionController(localPlayer: localPlayer);
        session.applyState(
          mode: SessionMode.duoPrivate,
          spaceName: '双人测试房',
          activeCredentials: const SpaceCredentials(
            serverBaseUrl: 'http://127.0.0.1:8080',
            spaceId: 'duo_sizes',
            spaceName: '双人测试房',
            mode: SessionMode.duoPrivate,
            deviceId: 'dev_me',
            nickname: '念念',
            token: 'tok',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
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

        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow at ${spec.size}',
        );
        expect(find.byKey(const ValueKey('watch_aspect_mode_btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('watch_fullscreen_btn')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('watch_switch_content_btn')),
          findsOneWidget,
        );

        if (spec.bottomBar > 0) {
          final fsRect =
              tester.getRect(find.byKey(const ValueKey('watch_fullscreen_btn')));
          expect(
            fsRect.bottom,
            lessThanOrEqualTo(spec.size.height - spec.bottomBar),
            reason: 'Fullscreen button overlapped 48dp bar at ${spec.size}',
          );
        }

        // Desktop 340dp right drawer avoids right controls
        if (spec.size.width >= 1200) {
          await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
          await tester.pumpAndSettle();
          final drawerRect = tester.getRect(
            find.byKey(const ValueKey('watch_episode_selector_panel')),
          );
          final fsRect = tester.getRect(
            find.byKey(const ValueKey('watch_fullscreen_btn')),
          );
          expect(fsRect.right, lessThanOrEqualTo(drawerRect.left));
        }

        await tester.pumpWidget(const SizedBox.shrink());
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });
  });
}
