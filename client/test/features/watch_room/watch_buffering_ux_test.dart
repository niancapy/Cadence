import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/test_player.dart';
import '../../core/sync/sync_session_controller_test.dart' show credentials;
import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';

class _UxBufferPlayer extends TestPlayer {
  Duration defaultDuration;

  _UxBufferPlayer({this.defaultDuration = const Duration(seconds: 200)});

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add(playable as Media);
    state = PlayerState(
      playing: play,
      volume: state.volume,
      rate: state.rate,
      duration: hasDuration ? defaultDuration : Duration.zero,
    );
    durationController.add(state.duration);
    positionController.add(Duration.zero);
    playingController.add(play);
  }

  @override
  Future<void> seek(Duration duration) async {
    state = state.copyWith(position: duration);
    positionController.add(duration);
  }

  void bufferTo(Duration value) {
    state = state.copyWith(buffer: value);
    bufferController.add(value);
  }

  void setBuffering(bool value) {
    state = state.copyWith(buffering: value);
    bufferingController.add(value);
  }

  void setBufferingPercentage(double value) {
    state = state.copyWith(bufferingPercentage: value);
    bufferingPercentageController.add(value);
  }
}

class _TrackedVideoSurface extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _TrackedVideoSurface({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_TrackedVideoSurface> createState() => _TrackedVideoSurfaceState();
}

class _TrackedVideoSurfaceState extends State<_TrackedVideoSurface> {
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
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF10131A));
}

class _RealLoadSyncSession extends TestSyncSessionController {
  _RealLoadSyncSession({required super.localPlayer});

  @override
  Future<void> loadMedia(
    SharedMediaDescriptor descriptor, {
    bool allowAutoResume = true,
  }) =>
      localPlayer.openAndPlaySolo(
        descriptor,
        allowAutoResume: allowAutoResume,
      );
}

void main() {
  const lines = [
    PlayLine(
      name: '线路 1',
      episodes: [
        EpisodeItem(epId: 'ep1', title: '第 1 集'),
        EpisodeItem(epId: 'ep2', title: '第 2 集'),
        EpisodeItem(epId: 'ep3', title: '第 3 集'),
      ],
    ),
    PlayLine(
      name: '线路 2',
      episodes: [
        EpisodeItem(epId: 'ep1', title: '第 1 集'),
        EpisodeItem(epId: 'ep2', title: '第 2 集'),
      ],
    ),
  ];

  const ep1 = SharedMediaDescriptor(
    pluginId: 'mock_vod_demo',
    repoUrl: '',
    mediaId: 'series_ux',
    lineIndex: 0,
    epId: 'ep1',
    title: '海风剧场',
    episodeTitle: '第 1 集',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('buffering playback actions', () {
    late _UxBufferPlayer platform;
    late LocalPlayerController local;
    late TestSocket socket;
    late SyncSessionController session;
    late List<String> calls;

    Future<void> mount(WidgetTester tester,
        {String? mode, Completer<void>? retry}) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      platform = _UxBufferPlayer();
      calls = [];
      local = LocalPlayerController(
          player: Player(platformPlayer: platform),
          resolveStream: (media) async {
            calls.add(media.epId);
            if (calls.length > 1 && retry != null) await retry.future;
            return source;
          });
      socket = TestSocket();
      session = SyncSessionController(
          localPlayer: local, createClient: (_) => socket);
      if (mode == null) {
        await session.loadMedia(ep1);
      } else {
        session.attachSpace(credentials(SessionMode.partyRoom));
        socket.receive('ROOM_SNAPSHOT', {
          'space_kind': 'PARTY_ROOM',
          'control_mode': mode,
          'host_device_id': 'other'
        });
        await tester.pump();
        socket.receive('LOAD_MEDIA', ep1.toJson(), seq: 2);
        await tester.pump();
        socket.receive('PLAY_AT', {'position_ms': 0, 'target_server_ts': 10000},
            seq: 3);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(local.inRemoteGuard, isFalse);
        socket.sent.clear();
      }
      expect(local.isPlaying, isTrue);
      await tester.pumpWidget(MaterialApp(
          theme: buildCadenceDarkTheme(session.mode),
          home: WatchPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'me',
              availableLines: lines,
              videoSurfaceBuilder: (_) => const SizedBox.expand())));
      await tester.pumpAndSettle();
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      local.dispose();
      await local.player.dispose();
    }

    testWidgets('hidden lifecycle transitions only rejoin on resumed',
        (tester) async {
      await mount(tester, mode: 'CO_CONTROL');
      socket.receive('LOAD_MEDIA', {...ep1.toJson(), 'ep_id': 'ep2'}, seq: 4);
      await tester.pump();
      expect(socket.sent.single.$1, 'CLIENT_READY');
      socket.sent.clear();
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(socket.sent.map((m) => m.$2['state'] ?? m.$1),
          ['BACKGROUND', 'ONLINE', 'CLIENT_READY']);
      expect(socket.sent.last.$2['media_seq'], 4);
      await finish(tester);
    });

    for (final mode in ['CO_CONTROL', 'HOST_ONLY']) {
      testWidgets('explicit pause during buffering in $mode', (tester) async {
        await mount(tester, mode: mode);
        platform.setBuffering(true);
        await tester.pump();
        await platform.pause();
        await tester.pump();
        await platform.play();
        await tester.pump();
        expect(socket.sent, isEmpty);
        expect(session.isDetached, isFalse);
        if (mode == 'CO_CONTROL') {
          await tester.tap(find.byKey(const ValueKey('watch_play_pause_btn')));
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
        }
        await tester.pump();
        platform.setBuffering(false);
        await tester.pump();
        expect(local.isPlaying, isFalse);
        final detached = session.isDetached;
        final sent = List.of(socket.sent);
        await finish(tester);
        if (mode == 'CO_CONTROL') {
          expect(sent.map((m) => m.$2['action']), ['PAUSE']);
        } else {
          expect(detached, isTrue);
          expect(sent.single.$2['state'], 'DETACHED');
        }
      });
    }

    testWidgets('locked stalled indicator stays read-only until unlock',
        (tester) async {
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('watch_lock_btn')));
      await tester.pump(const Duration(milliseconds: 400));
      platform.setBuffering(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      final retry = find.byKey(const ValueKey('watch_buffering_retry_btn'));
      final unlock = find.byKey(const ValueKey('watch_unlock_btn'));
      final pill = find.byKey(const ValueKey('watch_buffering_indicator'));
      expect(find.textContaining('缓冲较慢'), findsOneWidget);
      await tester
          .tapAt(tester.getCenter(retry.evaluate().isEmpty ? pill : retry));
      await tester.pump(const Duration(milliseconds: 400));
      expect(platform.opened, hasLength(1));
      expect(retry, findsNothing);
      expect(unlock, findsOneWidget);
      await tester.tap(unlock);
      await tester.pump(const Duration(milliseconds: 750));
      await tester.tap(retry);
      await tester.pump();
      expect(platform.opened, hasLength(2));
      await finish(tester);
    });

    testWidgets('leaving WatchPage cancels a pending 60s retry',
        (tester) async {
      final retry = Completer<void>();
      await mount(tester, retry: retry);
      await platform.seek(const Duration(seconds: 60));
      platform.setBuffering(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.byKey(const ValueKey('watch_buffering_retry_btn')));
      await tester.pump();
      expect(calls, ['ep1', 'ep1']);
      await tester.pumpWidget(const SizedBox());
      platform.setBuffering(false);
      await platform.seek(const Duration(seconds: 73));
      retry.complete();
      await tester.pump();
      final position = local.currentPositionMs;
      await finish(tester);
      expect([platform.opened.length, position], [1, 73000]);
    });

    testWidgets('sending a different title clears ep2 before LOAD_MEDIA echo',
        (tester) async {
      await mount(tester, mode: 'CO_CONTROL');
      await platform.seek(const Duration(seconds: 145));
      await tester.pumpAndSettle();
      expect(local.hasPrefetchedNextEpisode, isTrue);
      await session.switchToVideo(SharedMediaDescriptor.fromJson(
          {...ep1.toJson(), 'media_id': 'another'}));
      expect(socket.sent.last.$1, 'LOAD_MEDIA');
      final retained = local.hasPrefetchedNextEpisode;
      await finish(tester);
      expect(retained, isFalse);
    });

    testWidgets('initiator retains ep2 until LOAD_MEDIA echo', (tester) async {
      await mount(tester, mode: 'CO_CONTROL');
      await platform.seek(const Duration(seconds: 145));
      await tester.pumpAndSettle();
      expect(local.hasPrefetchedNextEpisode, isTrue);
      await tester
          .tap(find.byKey(const ValueKey('watch_next_episode_play_btn')));
      await tester.pumpAndSettle();
      final request = socket.sent.singleWhere((m) => m.$1 == 'LOAD_MEDIA');
      final retained = local.hasPrefetchedNextEpisode;
      socket.receive('LOAD_MEDIA', request.$2, seq: 4);
      await tester.pump();
      expect(local.currentMedia?.epId, 'ep2');
      expect(local.hasPrefetchedNextEpisode, isFalse);
      await finish(tester);
      expect(calls, ['ep1', 'ep2']);
      expect(retained, isTrue);
    });
  });

  testWidgets(
      'WatchPage shows dual buffered slider track, buffering percentage, and stalled in-place retry without rebuilding Video or unmounting HotPromotePanel',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final platform = _UxBufferPlayer(
      defaultDuration: const Duration(minutes: 10),
    );
    final videoPrefs = VideoPreferencesController();
    final resolveCalls = <String>[];
    final localPlayer = LocalPlayerController(
      player: Player(platformPlayer: platform),
      videoPreferences: videoPrefs,
      resolveStream: (media) async {
        resolveCalls.add(media.epId);
        return PlayStreamSource(
          url: 'https://cdn.example.invalid/${media.epId}.m3u8',
          format: 'hls',
        );
      },
    );
    final session = _RealLoadSyncSession(localPlayer: localPlayer);

    var videoInitCount = 0;
    var videoDisposeCount = 0;

    await localPlayer.openAndPlaySolo(ep1);
    await platform.seek(const Duration(minutes: 1));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceDarkTheme(SessionMode.solo),
        home: WatchPage(
          localPlayer: localPlayer,
          syncSession: session,
          deviceId: 'dev_buf_ux',
          availableLines: lines,
          videoPreferences: videoPrefs,
          autoOpenHotPromote: true,
          videoSurfaceBuilder: (_) => _TrackedVideoSurface(
            onInit: () => videoInitCount++,
            onDispose: () => videoDisposeCount++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(videoInitCount, 1);
    expect(videoDisposeCount, 0);
    expect(
      find.byKey(const ValueKey('watch_hot_promote_panel')),
      findsOneWidget,
    );

    // Fill HotPromotePanel form to assert its State/Element survives buffering & retry.
    await tester.enterText(
      find.byKey(const ValueKey('hot_promote_name_input')),
      '周末一起看',
    );
    await tester.pump();
    final hotPromoteElementBefore =
        tester.element(find.byKey(const ValueKey('watch_hot_promote_panel')));

    // Emit buffered position & active buffering with percentage.
    platform.bufferTo(const Duration(minutes: 4));
    platform.setBufferingPercentage(42.0);
    platform.setBuffering(true);
    await tester.pump();

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.secondaryTrackValue, 240000.0);
    expect(
      find.byKey(const ValueKey('watch_buffering_indicator')),
      findsOneWidget,
    );
    expect(find.text('缓冲中 42%'), findsOneWidget);
    final indicator = find.byKey(const ValueKey('watch_buffering_indicator'));
    expect(
      find.descendant(of: indicator, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    final ring = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: indicator,
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(ring.value, 0.42);
    expect(
      find.byKey(const ValueKey('watch_buffering_retry_btn')),
      findsNothing,
    );

    // Wait 5 seconds for stall threshold -> in-place retry button appears.
    await tester.pump(const Duration(seconds: 5));
    expect(localPlayer.isStalled, isTrue);
    expect(find.text('缓冲较慢 42%'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('watch_buffering_retry_btn')),
      findsOneWidget,
    );

    // Tap in-place retry -> reloads current stream at current position without recreating Video or HotPromotePanel.
    await tester.tap(find.byKey(const ValueKey('watch_buffering_retry_btn')));
    await tester.pumpAndSettle();

    expect(platform.opened, hasLength(2));
    expect(resolveCalls, ['ep1', 'ep1']);
    expect(localPlayer.currentPositionMs, 60000);
    expect(videoInitCount, 1);
    expect(videoDisposeCount, 0);
    expect(
      tester.element(find.byKey(const ValueKey('watch_hot_promote_panel'))),
      same(hotPromoteElementBefore),
    );
    expect(find.text('周末一起看'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    session.dispose();
    localPlayer.dispose();
    videoPrefs.dispose();
    await localPlayer.player.dispose();
  });

  testWidgets(
      'VideoBufferingIndicator is mutually exclusive with PartyBarrierHud and clears subtitle safe zone',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final platform = _UxBufferPlayer(
      defaultDuration: const Duration(minutes: 10),
    );
    final localPlayer = LocalPlayerController(
      player: Player(platformPlayer: platform),
      resolveStream: (_) async => const PlayStreamSource(
        url: 'https://cdn.example.invalid/party.m3u8',
        format: 'hls',
      ),
    );
    final session = TestSyncSessionController(localPlayer: localPlayer);
    await localPlayer.openAndPlaySolo(ep1);
    session.applyState(
      mode: SessionMode.partyRoom,
      isWaitingRoomReady: true,
      barrierProgress: const BarrierProgress(
        readyCount: 1,
        targetCount: 2,
        waitingNicknames: ['小葵'],
      ),
      members: const [
        RoomMemberPresence(
          deviceId: 'dev_me',
          nickname: '念念',
          colorHex: '#9ACBE0',
          isOnline: true,
          state: 'ONLINE',
          role: 'HOST',
        ),
        RoomMemberPresence(
          deviceId: 'dev_p2',
          nickname: '小葵',
          colorHex: '#EBA8B7',
          isOnline: true,
          state: 'BUFFERING',
          role: 'MEMBER',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceDarkTheme(SessionMode.partyRoom),
        home: WatchPage(
          localPlayer: localPlayer,
          syncSession: session,
          deviceId: 'dev_me',
          availableLines: lines,
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();

    platform.setBuffering(true);
    platform.setBufferingPercentage(35);
    await tester.pump();

    // Mutually exclusive with PartyBarrierHud.
    expect(find.byKey(const ValueKey('watch_party_barrier_hud')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('watch_buffering_indicator')),
      findsNothing,
    );

    // Once barrier clears, buffering pill appears above bottom 22% subtitle safe zone.
    session.applyState(isWaitingRoomReady: false, barrierProgress: null);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('watch_buffering_indicator')),
      findsOneWidget,
    );
    final pillRect = tester.getRect(
      find.byKey(const ValueKey('watch_buffering_indicator')),
    );
    expect(pillRect.bottom, lessThanOrEqualTo(800 * 0.78));

    await tester.pumpWidget(const SizedBox());
    session.dispose();
    localPlayer.dispose();
    await localPlayer.player.dispose();
  });

  testWidgets(
      'WatchPage triggers same-line prefetchNextEpisode at <=60s / >=85%, offers one-tap handoff, and clears prefetch on episode switch, cross-media switch, and dispose',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final platform = _UxBufferPlayer(
      defaultDuration: const Duration(seconds: 200),
    );
    final videoPrefs = VideoPreferencesController();
    final resolveCalls = <String>[];
    final localPlayer = LocalPlayerController(
      player: Player(platformPlayer: platform),
      videoPreferences: videoPrefs,
      resolveStream: (media) async {
        resolveCalls.add('${media.lineIndex}:${media.epId}');
        return PlayStreamSource(
          url: 'https://cdn.example.invalid/${media.lineIndex}_${media.epId}.m3u8',
          format: 'hls',
        );
      },
    );
    final session = _RealLoadSyncSession(localPlayer: localPlayer);
    await localPlayer.openAndPlaySolo(ep1);
    expect(resolveCalls, ['0:ep1']);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceDarkTheme(SessionMode.solo),
        home: WatchPage(
          localPlayer: localPlayer,
          syncSession: session,
          deviceId: 'dev_prefetch',
          availableLines: lines,
          videoPreferences: videoPrefs,
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // At 100s / 200s (50%, 100s remaining): should NOT prefetch yet.
    await platform.seek(const Duration(seconds: 100));
    await tester.pump();
    expect(resolveCalls, ['0:ep1']);
    expect(localPlayer.hasPrefetchedNextEpisode, isFalse);
    expect(
      find.byKey(const ValueKey('watch_next_episode_ready_pill')),
      findsNothing,
    );

    // At 145s / 200s (remaining 55s <= 60s): triggers same-line ep2 prefetch.
    await platform.seek(const Duration(seconds: 145));
    await tester.pumpAndSettle();
    expect(resolveCalls, ['0:ep1', '0:ep2']);
    expect(localPlayer.hasPrefetchedNextEpisode, isTrue);
    final next = find.byKey(const ValueKey('watch_next_episode_ready_pill'));
    final dock = find.byKey(const ValueKey('watch_bottom_hud_opacity'));
    expect(next, findsOneWidget);
    expect(tester.getBottomLeft(next).dy, lessThan(tester.getTopLeft(dock).dy));

    // One-tap handoff consumes prefetched stream with ZERO redundant resolve call.
    await tester.tap(find.byKey(const ValueKey('watch_next_episode_play_btn')));
    await tester.pumpAndSettle();
    expect(localPlayer.currentMedia?.epId, 'ep2');
    expect(resolveCalls, ['0:ep1', '0:ep2']);
    expect(localPlayer.hasPrefetchedNextEpisode, isFalse);

    // On ep2 at 175s / 200s (87.5% >= 85%): triggers ep3 prefetch.
    await platform.seek(const Duration(seconds: 175));
    await tester.pumpAndSettle();
    expect(resolveCalls, ['0:ep1', '0:ep2', '0:ep3']);
    expect(localPlayer.hasPrefetchedNextEpisode, isTrue);

    // Switching manually to ep1 clears the ep3 prefetch slot.
    await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 集').last);
    await tester.pumpAndSettle();
    expect(localPlayer.currentMedia?.epId, 'ep1');
    expect(localPlayer.hasPrefetchedNextEpisode, isFalse);

    // Prefetch ep2 again, then dispose WatchPage -> clearPrefetch runs.
    await platform.seek(const Duration(seconds: 175));
    await tester.pumpAndSettle();
    expect(localPlayer.hasPrefetchedNextEpisode, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(localPlayer.hasPrefetchedNextEpisode, isFalse);

    session.dispose();
    localPlayer.dispose();
    videoPrefs.dispose();
    await localPlayer.player.dispose();
  });

  testWidgets(
      'WatchPage buffering UX renders cleanly across 4 viewports (incl. 48dp Android nav) and 0x0/10x10 warm-up recovery without rebuilding Video',
      (tester) async {
    const sizes = [
      Size(390, 844),
      Size(844, 390),
      Size(768, 1024),
      Size(1280, 800),
    ];

    final platform = _UxBufferPlayer(
      defaultDuration: const Duration(seconds: 200),
    );
    final videoPrefs = VideoPreferencesController();
    final localPlayer = LocalPlayerController(
      player: Player(platformPlayer: platform),
      videoPreferences: videoPrefs,
      resolveStream: (media) async => PlayStreamSource(
        url: 'https://cdn.example.invalid/${media.epId}.m3u8',
        format: 'hls',
      ),
    );
    final session = _RealLoadSyncSession(localPlayer: localPlayer);
    await localPlayer.openAndPlaySolo(ep1);
    await platform.seek(const Duration(seconds: 150));

    var videoInitCount = 0;
    var videoDisposeCount = 0;

    final app = MaterialApp(
      theme: buildCadenceDarkTheme(SessionMode.solo),
      home: WatchPage(
        localPlayer: localPlayer,
        syncSession: session,
        deviceId: 'dev_vp',
        availableLines: lines,
        videoPreferences: videoPrefs,
        videoSurfaceBuilder: (_) => _TrackedVideoSurface(
          onInit: () => videoInitCount++,
          onDispose: () => videoDisposeCount++,
        ),
      ),
    );

    for (final tiny in const [
      Size.zero,
      Size(10, 10),
      Size(259, 844),
      Size(844, 119),
    ]) {
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(app);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'tiny=$tiny');
      expect(find.byKey(const ValueKey('watch_top_hud')), findsNothing);
    }

    // Trigger buffering + stalled + next-episode prefetched state.
    platform.bufferTo(const Duration(seconds: 170));
    platform.setBufferingPercentage(68);
    platform.setBuffering(true);
    await tester.pump(const Duration(seconds: 5));

    for (final size in sizes) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      if (size.width == 390 && size.height == 844) {
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
      } else {
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      }
      await tester.pumpWidget(app);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'size=$size');
      expect(
        find.byKey(const ValueKey('watch_buffering_indicator')),
        findsOneWidget,
        reason: 'size=$size',
      );
      if (size.width == 390 && size.height == 844) {
        final controlsRect = tester.getRect(
          find.byKey(const ValueKey('watch_bottom_hud_opacity')),
        );
        expect(controlsRect.bottom, lessThanOrEqualTo(size.height - 48));
      }
    }

    expect(videoInitCount, 1);
    expect(videoDisposeCount, 0);

    await tester.pumpWidget(const SizedBox());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewPadding();
    tester.view.resetPadding();
    session.dispose();
    localPlayer.dispose();
    videoPrefs.dispose();
    await localPlayer.player.dispose();
  });
}
