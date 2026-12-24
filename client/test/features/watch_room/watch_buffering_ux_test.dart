import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/test_player.dart';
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
  Future<void> loadMedia(SharedMediaDescriptor descriptor) =>
      localPlayer.openAndPlaySolo(descriptor);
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
    expect(
      find.byKey(const ValueKey('watch_next_episode_ready_pill')),
      findsOneWidget,
    );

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

    // Warm-up tiny viewports 0x0 and 10x10 first.
    for (final tiny in const [Size.zero, Size(10, 10)]) {
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(app);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'tiny=$tiny');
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
