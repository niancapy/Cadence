import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_buffer_config.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/settings/settings_hub_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BufferStreams extends Fake implements PlayerStream {
  final _playing = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _volume = StreamController<double>.broadcast();
  final _rate = StreamController<double>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _buffer = StreamController<Duration>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _bufferingPct = StreamController<double>.broadcast();
  final _log = StreamController<PlayerLog>.broadcast();

  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<double> get volume => _volume.stream;
  @override
  Stream<double> get rate => _rate.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<Duration> get buffer => _buffer.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<double> get bufferingPercentage => _bufferingPct.stream;
  @override
  Stream<PlayerLog> get log => _log.stream;

  Future<void> close() async {
    await _playing.close();
    await _position.close();
    await _duration.close();
    await _volume.close();
    await _rate.close();
    await _completed.close();
    await _buffer.close();
    await _buffering.close();
    await _bufferingPct.close();
    await _log.close();
  }
}

class _RecordingNativePlayer extends Fake implements NativePlayer {
  @override
  final _BufferStreams stream = _BufferStreams();
  @override
  PlayerState state = const PlayerState();

  final Map<String, String> properties = {};

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    state = state.copyWith(rate: rate);
  }

  @override
  Future<void> dispose({bool synchronized = true}) async {
    await stream.close();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'SettingsHubPage provides 6 Apple HIG categories (incl. deep 扩展与内容安全), hot-applies video buffer profile & comic preload settings, and persists across cold restart',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final nativePlayer = _RecordingNativePlayer();
    final player = Player(platformPlayer: nativePlayer);
    final videoPrefs = VideoPreferencesController();
    await videoPrefs.load();
    final roomPrefs = RoomPreferencesController();
    await roomPrefs.load();
    final comicStore = LocalComicStore();
    await comicStore.load();
    final localComic = LocalComicController(
      store: comicStore,
      loadPages: (_) async => const [],
    );
    final localPlayer = LocalPlayerController(
      player: player,
      videoPreferences: videoPrefs,
      resolveStream: (_) async => const PlayStreamSource(
        url: 'https://example.invalid/stream.m3u8',
        format: 'hls',
      ),
    );
    final session = SyncSessionController(
      localPlayer: localPlayer,
      localComic: localComic,
    );
    final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        darkTheme: buildCadenceDarkTheme(SessionMode.solo),
        themeMode: themeCtrl.themeMode,
        home: HomeHubPage(
          localPlayer: localPlayer,
          syncSession: session,
          deviceId: 'dev_buf_settings',
          themeController: themeCtrl,
          videoPreferences: videoPrefs,
          roomPreferences: roomPrefs,
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to Settings -> verify 6 Apple HIG categories (incl. contentSafety).
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(SettingsCategory.values, hasLength(6));
    expect(find.byKey(const ValueKey('settings_cat_appearance')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_cat_video')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_cat_comic')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_cat_rooms')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_cat_safety')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_cat_about')), findsOneWidget);
    expect(find.textContaining('18+'), findsNothing);

    // Video playback category: select high (流畅) buffer profile & turn off preloadNextEpisode.
    await tester.tap(find.byKey(const ValueKey('settings_cat_video')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_video_buffer_high')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_video_buffer_high')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_video_preload_next_switch')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings_video_preload_next_switch')),
    );
    await tester.pumpAndSettle();

    expect(videoPrefs.value.bufferProfile, VideoBufferProfile.high);
    expect(videoPrefs.value.preloadNextEpisode, isFalse);
    final expectedHighBytes =
        VideoBufferConfig(VideoBufferProfile.high, defaultTargetPlatform)
            .bufferSize
            .toString();
    expect(nativePlayer.properties['demuxer-max-bytes'], expectedHighBytes);
    expect(nativePlayer.properties['cache-on-disk'], 'no');

    // Comic reading category: select 6 页 preload & turn off prefetchNextChapter.
    await tester.tap(find.byKey(const ValueKey('settings_cat_comic')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_comic_preload_6')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_comic_preload_6')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_comic_prefetch_next_switch')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings_comic_prefetch_next_switch')),
    );
    await tester.pumpAndSettle();

    expect(localComic.settings.preloadAheadPages, 6);
    expect(localComic.settings.prefetchNextChapter, isFalse);
    expect(find.textContaining('预载 6 页'), findsOneWidget);

    // Cold restart check: brand-new controllers/stores read persisted values.
    final coldVideoPrefs = VideoPreferencesController();
    await coldVideoPrefs.load();
    expect(coldVideoPrefs.value.bufferProfile, VideoBufferProfile.high);
    expect(coldVideoPrefs.value.preloadNextEpisode, isFalse);

    final coldComicStore = LocalComicStore();
    await coldComicStore.load();
    expect(coldComicStore.settings.preloadAheadPages, 6);
    expect(coldComicStore.settings.prefetchNextChapter, isFalse);

    // Also verify switching back to low (省流) hot-updates player immediately.
    await tester.tap(find.byKey(const ValueKey('settings_cat_video')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_video_buffer_low')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_video_buffer_low')));
    await tester.pumpAndSettle();
    expect(videoPrefs.value.bufferProfile, VideoBufferProfile.low);
    final expectedLowBytes =
        VideoBufferConfig(VideoBufferProfile.low, defaultTargetPlatform)
            .bufferSize
            .toString();
    expect(nativePlayer.properties['demuxer-max-bytes'], expectedLowBytes);

    // Reset restores defaults.
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings_video_reset_btn')),
    );
    await tester.tap(find.byKey(const ValueKey('settings_video_reset_btn')));
    await tester.pumpAndSettle();
    expect(videoPrefs.value.bufferProfile, VideoBufferProfile.standard);
    expect(videoPrefs.value.preloadNextEpisode, isTrue);

    await tester.pumpWidget(const SizedBox());
    coldVideoPrefs.dispose();
    themeCtrl.dispose();
    session.dispose();
    localComic.dispose();
    localPlayer.dispose();
    videoPrefs.dispose();
    roomPrefs.dispose();
    await player.dispose();
  });

  testWidgets(
      'SettingsHubPage video, comic buffering & content safety settings render cleanly across 4 viewports (incl. 48dp Android nav), Light/OLED Dark themes, and 0x0/10x10 warm-up recovery',
      (tester) async {
    const sizes = [
      Size(390, 844),
      Size(844, 390),
      Size(768, 1024),
      Size(1280, 800),
    ];

    final videoPrefs = VideoPreferencesController();
    final roomPrefs = RoomPreferencesController();
    var comicPrefs = const ComicPreferences();
    var showNsfw = false;

    Widget buildSettingsApp(Size size, {Brightness brightness = Brightness.light}) {
      final isDesktop = size.width >= 900;
      final isCompactLandscape =
          !isDesktop && size.width >= 600 && size.height < 500;
      return MaterialApp(
        key: ValueKey('settings_vp_${brightness}_$size'),
        theme: brightness == Brightness.dark
            ? buildCadenceDarkTheme(SessionMode.solo)
            : buildCadenceLightTheme(SessionMode.solo),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SettingsHubPage(
              isDesktop: isDesktop,
              isCompactLandscape: isCompactLandscape,
              deviceId: 'dev_settings_vp',
              gridDensity: CadenceGridDensity.comfortable,
              onGridDensityChanged: (_) {},
              videoPreferences: videoPrefs,
              comicPreferences: comicPrefs,
              onComicPreferencesChanged: (next) =>
                  setState(() => comicPrefs = next),
              onResetComicPreferences: () =>
                  setState(() => comicPrefs = const ComicPreferences()),
              roomPreferences: roomPrefs,
              effectiveServerUrl: 'https://relay.example.com',
              effectiveNickname: '念念',
              onOpenSyncConnectionDialog: () {},
              showNsfw: showNsfw,
              onShowNsfwChanged: (v) => setState(() => showNsfw = v),
            ),
          ),
        ),
      );
    }

    // 0x0 and 10x10 warm-up recovery.
    for (final tiny in const [Size.zero, Size(10, 10)]) {
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(buildSettingsApp(tiny));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'tiny=$tiny');
    }

    for (final brightness in Brightness.values) {
      for (final size in sizes) {
        showNsfw = false;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        if (size.width == 390 && size.height == 844) {
          tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
        } else {
          tester.view.resetViewPadding();
          tester.view.resetPadding();
        }
        await tester.pumpWidget(buildSettingsApp(size, brightness: brightness));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: 'root $brightness @ $size');
        expect(find.textContaining('18+'), findsNothing,
            reason: 'no 18+ text on root $brightness @ $size');

        // Open video settings panel/subpage and check buffering controls.
        await tester.tap(find.byKey(const ValueKey('settings_cat_video')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_video_buffer_profile_segmented')),
          findsOneWidget,
          reason: 'video $brightness @ $size',
        );
        expect(tester.takeException(), isNull,
            reason: 'video $brightness @ $size');

        if (size.width < 900) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        // Open comic settings panel/subpage and check preload controls.
        await tester.tap(find.byKey(const ValueKey('settings_cat_comic')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_comic_preload_ahead_segmented')),
          findsOneWidget,
          reason: 'comic $brightness @ $size',
        );
        expect(tester.takeException(), isNull,
            reason: 'comic $brightness @ $size');

        if (size.width < 900) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        // Open deep 扩展与内容安全 category, toggle 18+ switch on & off, verify zero root 18+ text.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_cat_safety')),
        );
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_show_nsfw_switch')),
          findsOneWidget,
          reason: 'safety $brightness @ $size',
        );
        await tester.tap(
          find.byKey(const ValueKey('settings_show_nsfw_switch')),
        );
        await tester.pumpAndSettle();
        expect(showNsfw, isTrue);
        if (size.width < 900) {
          await tester.pageBack();
          await tester.pumpAndSettle();
          // Even when showNsfw == true, top-level mobile Settings list never exposes "18+".
          expect(find.textContaining('18+'), findsNothing,
              reason: 'root ON $brightness @ $size');
        }
        expect(tester.takeException(), isNull,
            reason: 'safety $brightness @ $size');
      }
    }

    await tester.pumpWidget(const SizedBox());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewPadding();
    tester.view.resetPadding();
    videoPrefs.dispose();
    roomPrefs.dispose();
  });
}
