import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/space_cards.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/rooms/widgets/room_media_switcher_sheet.dart';
import 'package:cadence_client/features/rooms/widgets/room_modals.dart';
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
import '../../fixtures/comic_demo_fixture.dart';

class _FakeFullscreenAdapter extends PlayerFullscreenAdapter {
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

class _StubRoomApiClient extends SpaceApiClient {
  @override
  Future<Map<String, RoomSummaryItem>> fetchRoomSummaries({
    required String serverBaseUrl,
    required List<SpaceCredentials> spaces,
  }) async =>
      const {};
}

class _LifecycleProbe extends StatefulWidget {
  final ValueKey<String> probeKey;
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _LifecycleProbe({
    required this.probeKey,
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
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
  Widget build(BuildContext context) => ColoredBox(
        key: widget.probeKey,
        color: const Color(0xFF10131A),
      );
}

ComicShelfEntry _sampleComic() => const ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'ferry_comic',
      title: '沿河渡口',
      sourceLabel: '离线漫画演示源',
      chapters: [
        ComicChapterItem(
          chapterId: 'ch_01',
          title: '第 1 话 · 雾中渡船',
          index: 0,
          pageCount: 3,
        ),
        ComicChapterItem(
          chapterId: 'ch_02',
          title: '第 2 话 · 河岸灯火',
          index: 1,
          pageCount: 3,
        ),
      ],
    );

LocalComicController _createFakeLocalComic() {
  return LocalComicController(
    store: LocalComicStore(),
    loadPages: (media) async => [
      ComicPageSource(index: 0, url: 'https://example.test/p0.png'),
      ComicPageSource(index: 1, url: 'https://example.test/p1.png'),
    ],
  );
}

Future<PluginHubController> _comicPlugins() async {
  final plugins = PluginHubController(
    onSearchPlugin: (_, query) async => searchDemo(query),
    onGetDetail: (_, id) async => demoDetail(id)!,
  );
  await installDemoVideo(plugins);
  await plugins.importLocalPlugin(
    id: 'mock_comic_demo',
    name: '离线漫画演示源',
    code: comicDemoSource,
  );
  return plugins;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Cross-media room switching UI (Empty <-> Video <-> Comic)', () {
    testWidgets(
        'Empty Duo room offers both Video and Comic choices and switches into Comic without leaving room',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comic = _sampleComic();
      final comicHub = ComicHubController(initialComics: [comic]);
      final localComic = _createFakeLocalComic();
      final player = FakePlayer(playing: false, duration: Duration.zero);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      final socket = TestSocket();
      const credsStore = SpaceCredentialsStore();
      const duoCreds = SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '我们的空房',
        mode: SessionMode.duoPrivate,
        deviceId: 'dev_me',
        nickname: '念念',
        token: 'tok_duo',
        ownerId: 'dev_me',
      );
      await credsStore.save(duoCreds);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        credentialsStore: credsStore,
        createClient: (_) => socket,
      );
      final pluginHub = await _comicPlugins();
      addTearDown(() async {
        session.dispose();
        localComic.dispose();
        comicHub.dispose();
        pluginHub.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            apiClient: _StubRoomApiClient(),
            pluginHub: pluginHub,
            comicHub: comicHub,
            initialServerUrl: 'https://relay.test',
            videoSurfaceBuilder: (_) =>
                const SizedBox.expand(key: ValueKey('probe_video_empty')),
            comicCanvasBuilder: (_) =>
                const SizedBox.expand(key: ValueKey('probe_comic_empty')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Rooms tab and enter the saved Duo room
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入房间'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(socket.connected, isTrue);

      // Server confirms empty Duo room with comic capability
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'space_name': '我们的空房',
        'host_device_id': 'dev_me',
        'comic': true,
        'members': [
          {
            'device_id': 'dev_me',
            'nickname': '念念',
            'role': 'HOST',
            'state': 'ONLINE',
            'is_online': true,
          },
        ],
      }, seq: 1);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('watch_empty_media_guide')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('watch_empty_open_episodes_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('watch_empty_open_comic_btn')),
        findsOneWidget,
      );

      // Tap "选择漫画" -> opens RoomMediaSwitcherSheet on comic tab
      await tester.tap(find.byKey(const ValueKey('watch_empty_open_comic_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('room_media_switcher_sheet')),
        findsOneWidget,
      );

      // Select comic -> select chapter 1
      await tester.tap(find.byKey(ValueKey('switcher_comic_${comic.bookKey}')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('switcher_comic_chapter_${comic.bookKey}_ch_01')),
      );
      await tester.pumpAndSettle();

      final loadMsg = socket.sent.lastWhere((m) => m.$1 == 'LOAD_MEDIA');
      expect(loadMsg.$2['media_type'], 'comic');
      final sentComic = ComicMedia.fromJson(loadMsg.$2);
      expect(sentComic.book.mediaId, 'ferry_comic');
      expect(sentComic.position.chapterId, 'ch_01');

      // Server broadcasts comic LOAD_MEDIA + COMIC_SYNC_STATE
      final comicMedia = comic.mediaFor(comic.chapters.first);
      socket.receive('LOAD_MEDIA', comicMedia.toJson(), seq: 2);
      socket.receive('COMIC_SYNC_STATE', {
        'media_seq': 2,
        'mode': 'VIEWPORT_FOLLOW',
        'leader_id': 'dev_me',
        'anchor': {
          'chapter_id': 'ch_01',
          'page_index': 0,
          'viewport_ratio': 0.0,
        },
        'members': const [],
        'pins': const [],
      }, seq: 3);
      await tester.pumpAndSettle();

      expect(session.isSolo, isFalse);
      expect(session.activeMediaKind, ActiveRoomMediaKind.comic);
      expect(find.byKey(const ValueKey('comic_reader_page')), findsOneWidget);
      expect(find.byKey(const ValueKey('probe_comic_empty')), findsOneWidget);
    });

    testWidgets(
        'In-room bidirectional Video <-> Comic switching exits fullscreen on comic entry, silences video, restores on return, and preserves Red Line 1 on same-media switches',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comic = _sampleComic();
      final comicHub = ComicHubController(initialComics: [comic]);
      final localComic = _createFakeLocalComic();
      final player = FakePlayer(playing: true, volume: 80.0);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      final socket = TestSocket();
      final fullscreen = _FakeFullscreenAdapter();
      const credsStore = SpaceCredentialsStore();
      const partyCreds = SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '跨媒体放映厅',
        mode: SessionMode.partyRoom,
        deviceId: 'dev_host',
        nickname: '念念',
        token: 'tok_party',
        ownerId: 'dev_host',
        controlMode: 'CO_CONTROL',
      );
      await credsStore.save(partyCreds);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        credentialsStore: credsStore,
        createClient: (_) => socket,
      );
      final pluginHub = await _comicPlugins();
      var videoInitCount = 0;
      var videoDisposeCount = 0;
      var comicInitCount = 0;
      var comicDisposeCount = 0;
      addTearDown(() async {
        session.dispose();
        localComic.dispose();
        comicHub.dispose();
        pluginHub.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.partyRoom),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_host',
            apiClient: _StubRoomApiClient(),
            pluginHub: pluginHub,
            comicHub: comicHub,
            initialServerUrl: 'https://relay.test',
            fullscreenAdapter: fullscreen,
            videoSurfaceBuilder: (_) => _LifecycleProbe(
              probeKey: const ValueKey('probe_video_surface'),
              onInit: () => videoInitCount++,
              onDispose: () => videoDisposeCount++,
            ),
            comicCanvasBuilder: (_) => _LifecycleProbe(
              probeKey: const ValueKey('probe_comic_canvas'),
              onInit: () => comicInitCount++,
              onDispose: () => comicDisposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入房间'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(socket.connected, isTrue);

      // 1. Enter room playing a video
      const initialVideo = SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'bbb_demo',
        lineIndex: 0,
        epId: 'bbb_hls_1080p',
        title: 'Big Buck Bunny 开源测试片',
        episodeTitle: '第01集 · 1080P 正片',
      );
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '跨媒体放映厅',
        'host_device_id': 'dev_host',
        'presenter_id': 'dev_host',
        'control_mode': 'CO_CONTROL',
        'comic': true,
        'media': initialVideo.toJson(),
        'position_ms': 0,
        'is_playing': false,
        'members': [
          {
            'device_id': 'dev_host',
            'nickname': '念念',
            'role': 'HOST',
            'state': 'ONLINE',
            'is_online': true,
          },
        ],
      }, seq: 1);
      await tester.pumpAndSettle();

      expect(session.activeMediaKind, ActiveRoomMediaKind.video);
      expect(videoInitCount, 1);
      expect(videoDisposeCount, 0);

      // Same-type video -> video switch MUST preserve Video surface (Red Line 1)
      const secondVideo = SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'bbb_demo',
        lineIndex: 0,
        epId: 'bbb_hls_720p',
        title: 'Big Buck Bunny 开源测试片',
        episodeTitle: '第02集 · 导演剪辑版',
      );
      socket.receive('LOAD_MEDIA', secondVideo.toJson(), seq: 2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      socket.receive('PLAY_AT', {
        'target_server_ts': 10000,
        'position_ms': 0,
        'speed': 1.0,
      }, seq: 3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(videoInitCount, 1);
      expect(videoDisposeCount, 0);

      // Enter native fullscreen before switching to comic
      await tester.tap(find.byKey(const ValueKey('watch_fullscreen_btn')));
      await tester.pump();
      expect(fullscreen.isFullscreen, isTrue);

      // 2. Open WatchPage content switcher -> pick comic chapter 1
      await tester.tap(find.byKey(const ValueKey('watch_switch_content_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room_media_tab_comic')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('switcher_comic_${comic.bookKey}')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('switcher_comic_chapter_${comic.bookKey}_ch_01')),
      );
      await tester.pumpAndSettle();

      // Server confirms video -> comic switch
      final ch1 = comic.mediaFor(comic.chapters[0]);
      socket.receive('LOAD_MEDIA', ch1.toJson(), seq: 4);
      socket.receive('COMIC_SYNC_STATE', {
        'media_seq': 4,
        'mode': 'FREE_READ',
        'leader_id': 'dev_host',
        'anchor': {
          'chapter_id': 'ch_01',
          'page_index': 0,
          'viewport_ratio': 0.0,
        },
        'members': const [],
        'pins': const [],
      }, seq: 5);
      await tester.pumpAndSettle();

      // Verify: fullscreen exited automatically, video silenced & paused, comic mounted
      expect(fullscreen.isFullscreen, isFalse);
      expect(fullscreen.exitCount, greaterThanOrEqualTo(1));
      expect(player.state.volume, 0.0);
      expect(player.state.playing, isFalse);
      expect(session.activeMediaKind, ActiveRoomMediaKind.comic);
      expect(find.byKey(const ValueKey('comic_reader_page')), findsOneWidget);
      expect(comicInitCount, 1);
      expect(comicDisposeCount, 0);

      // Same-type comic -> comic switch MUST preserve comic canvas (Red Line 1)
      final ch2 = comic.mediaFor(comic.chapters[1]);
      socket.receive('LOAD_MEDIA', ch2.toJson(), seq: 6);
      socket.receive('COMIC_SYNC_STATE', {
        'media_seq': 6,
        'mode': 'FREE_READ',
        'leader_id': 'dev_host',
        'anchor': {
          'chapter_id': 'ch_02',
          'page_index': 0,
          'viewport_ratio': 0.0,
        },
        'members': const [],
        'pins': const [],
      }, seq: 7);
      await tester.pumpAndSettle();
      expect(comicInitCount, 1);
      expect(comicDisposeCount, 0);

      // 3. Open ComicReaderPage content switcher -> pick video (Sintel)
      await tester.tap(find.byKey(const ValueKey('comic_switch_content_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room_media_tab_video')));
      await tester.pumpAndSettle();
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

      final videoLoad = socket.sent.lastWhere((m) => m.$1 == 'LOAD_MEDIA');
      expect(videoLoad.$2['media_id'], 'sintel_demo');
      expect(videoLoad.$2['ep_id'], 'sintel_ep01');

      // Server broadcasts comic -> video switch
      socket.receive(
        'LOAD_MEDIA',
        Map<String, dynamic>.from(videoLoad.$2),
        seq: 8,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      socket.receive('PLAY_AT', {
        'target_server_ts': 10000,
        'position_ms': 0,
        'speed': 1.0,
      }, seq: 9);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(session.isSolo, isFalse);
      expect(session.activeMediaKind, ActiveRoomMediaKind.video);
      expect(player.state.volume, 80.0);
      expect(find.byKey(const ValueKey('watch_fullscreen_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_reader_page')), findsNothing);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'HOST_ONLY non-controller sees read-only notice in switcher, and COMIC_CAPABILITY_REQUIRED keeps user in original video room',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comic = _sampleComic();
      final comicHub = ComicHubController(initialComics: [comic]);
      final localComic = _createFakeLocalComic();
      final player = FakePlayer(playing: true);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: null,
      );
      late TestSocket socket;
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        createClient: (_) => socket = TestSocket(),
      );
      addTearDown(() async {
        session.dispose();
        localComic.dispose();
        comicHub.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      // Attach as HOST_ONLY member (non-controller)
      session.attachSpace(const SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '主持人专场',
        mode: SessionMode.partyRoom,
        deviceId: 'dev_guest',
        nickname: '小葵',
        token: 'tok',
        ownerId: 'dev_host',
        controlMode: 'HOST_ONLY',
      ));
      const videoMedia = SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'bbb_demo',
        lineIndex: 0,
        epId: 'bbb_hls_1080p',
        title: 'Big Buck Bunny 开源测试片',
        episodeTitle: '第01集 · 1080P 正片',
      );
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '主持人专场',
        'host_device_id': 'dev_host',
        'presenter_id': 'dev_host',
        'control_mode': 'HOST_ONLY',
        'comic': true,
        'media': videoMedia.toJson(),
        'members': [
          {
            'device_id': 'dev_host',
            'nickname': '房主阿明',
            'role': 'HOST',
            'state': 'ONLINE',
            'is_online': true,
          },
          {
            'device_id': 'dev_guest',
            'nickname': '小葵',
            'role': 'MEMBER',
            'state': 'ONLINE',
            'is_online': true,
          },
        ],
      }, seq: 1);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.partyRoom),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_guest',
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('watch_switch_content_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('room_media_switcher_readonly_notice')),
        findsOneWidget,
      );
      expect(find.text('当前为主持人模式，由 房主阿明 控制切换内容'), findsOneWidget);

      // Reserved slots (audio / novel) are not exposed as dead buttons yet
      expect(RoomMediaKind.values, containsAll([RoomMediaKind.audio, RoomMediaKind.novel]));
      expect(find.text('音频'), findsNothing);
      expect(find.text('小说'), findsNothing);

      // Close switcher
      await tester.tap(find.byKey(const ValueKey('room_media_switcher_close_btn')));
      await tester.pumpAndSettle();

      // Now simulate host attempting comic switch in mixed-version room rejected by server
      session.attachSpace(const SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '混版房',
        mode: SessionMode.partyRoom,
        deviceId: 'dev_host',
        nickname: '房主阿明',
        token: 'tok',
        ownerId: 'dev_host',
        controlMode: 'CO_CONTROL',
      ));
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '混版房',
        'host_device_id': 'dev_host',
        'presenter_id': 'dev_host',
        'control_mode': 'CO_CONTROL',
        'comic': true,
        'media': videoMedia.toJson(),
      }, seq: 1);
      await tester.pumpAndSettle();

      await session.switchToComic(comic.mediaFor(comic.chapters.first));
      socket.receive('ERROR', {
        'code': 'COMIC_CAPABILITY_REQUIRED',
        'message': '房间内有旧版客户端，请全员升级后再共读',
      }, seq: 2);
      await tester.pump();
      await tester.pump();

      // Must remain in original video room (never detach/leave)
      expect(session.isSolo, isFalse);
      expect(session.activeMediaKind, ActiveRoomMediaKind.video);
      expect(session.latestNotice, '房间内有旧版客户端，请全员升级后再共读');
      expect(find.text('房间内有旧版客户端，请全员升级后再共读'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Cold-entering a comic room never flashes old solo video surface',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comic = _sampleComic();
      final comicHub = ComicHubController(initialComics: [comic]);
      final localComic = _createFakeLocalComic();
      final player = FakePlayer(playing: true);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: const SharedMediaDescriptor(
          pluginId: 'mock_vod_demo',
          repoUrl: '',
          mediaId: 'bbb_demo',
          lineIndex: 0,
          epId: 'bbb_hls_1080p',
          title: '旧独看视频',
          episodeTitle: '第01集',
        ),
      );
      final socket = TestSocket();
      const credsStore = SpaceCredentialsStore();
      const duoCreds = SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '漫画情侣房',
        mode: SessionMode.duoPrivate,
        deviceId: 'dev_me',
        nickname: '念念',
        token: 'tok',
        ownerId: 'dev_me',
      );
      await credsStore.save(duoCreds);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        credentialsStore: credsStore,
        createClient: (_) => socket,
      );
      var videoInitCount = 0;
      addTearDown(() async {
        session.dispose();
        localComic.dispose();
        comicHub.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_me',
            apiClient: _StubRoomApiClient(),
            comicHub: comicHub,
            initialServerUrl: 'https://relay.test',
            videoSurfaceBuilder: (_) => _LifecycleProbe(
              probeKey: const ValueKey('cold_video_should_not_mount'),
              onInit: () => videoInitCount++,
              onDispose: () {},
            ),
            comicCanvasBuilder: (_) =>
                const SizedBox.expand(key: ValueKey('cold_comic_canvas')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入房间'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(socket.connected, isTrue);

      // Waiting for snapshot -> neutral loading page, video surface NOT mounted
      expect(videoInitCount, 0);
      expect(
        find.byKey(const ValueKey('cold_video_should_not_mount')),
        findsNothing,
      );

      final comicMedia = comic.mediaFor(comic.chapters.first);
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'space_name': '漫画情侣房',
        'host_device_id': 'dev_me',
        'comic': true,
        'media': comicMedia.toJson(),
        'comic_state': {
          'media_seq': 1,
          'mode': 'VIEWPORT_FOLLOW',
          'leader_id': 'dev_me',
          'anchor': {
            'chapter_id': 'ch_01',
            'page_index': 0,
            'viewport_ratio': 0.0,
          },
          'members': const [],
          'pins': const [],
        },
      }, seq: 1);
      await tester.pumpAndSettle();

      expect(videoInitCount, 0);
      expect(find.byKey(const ValueKey('cold_comic_canvas')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_reader_page')), findsOneWidget);
    });
  });

  group('Room route and playback regressions', () {
    final comic = _sampleComic();
    late FakePlayer player;
    late TestSocket socket;
    late SyncSessionController session;
    late PluginHubController plugins;
    late int videoDisposals;
    Finder key(String name) => find.byKey(ValueKey(name));
    Future<void> tap(WidgetTester tester, String name) async {
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }

    Future<void> enter(
      WidgetTester tester, {
      PluginHubController? pluginHub,
      Size size = const Size(1280, 800),
      bool empty = false,
      bool host = false,
      bool hostOnly = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      if (size.width < 1000) {
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      }
      addTearDown(tester.view.reset);
      player = FakePlayer(volume: 60, position: Duration.zero);
      final local = createTestLocalPlayer(player: player, initialMedia: null);
      final reader = _createFakeLocalComic();
      final shelf = ComicHubController(initialComics: [comic]);
      plugins = pluginHub ?? await _comicPlugins();
      socket = TestSocket();
      const store = SpaceCredentialsStore();
      final mode = empty ? SessionMode.duoPrivate : SessionMode.partyRoom;
      final owner = host || empty ? 'me' : 'host';
      await store.save(SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '放映厅',
        mode: mode,
        deviceId: 'me',
        nickname: '念念',
        token: 'tok',
        ownerId: owner,
      ));
      session = SyncSessionController(
          localPlayer: local,
          localComic: reader,
          credentialsStore: store,
          createClient: (_) => socket);
      videoDisposals = 0;
      addTearDown(() async {
        session.dispose();
        reader.dispose();
        shelf.dispose();
        plugins.dispose();
        local.dispose();
        await player.dispose();
      });
      await tester.pumpWidget(MaterialApp(
          theme: buildCadenceDarkTheme(mode),
          home: HomeHubPage(
            localPlayer: local,
            syncSession: session,
            deviceId: 'me',
            apiClient: _StubRoomApiClient(),
            pluginHub: plugins,
            comicHub: shelf,
            initialServerUrl: 'https://relay.test',
            videoSurfaceBuilder: (_) => _LifecycleProbe(
                probeKey: const ValueKey('surface'),
                onInit: () {},
                onDispose: () => videoDisposals++),
            comicCanvasBuilder: (_) => const SizedBox.expand(),
          )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入房间'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': empty ? 'DUO_PRIVATE' : 'PARTY_ROOM',
        'comic': true,
        'host_device_id': owner,
        'presenter_id': owner,
        'control_mode': hostOnly ? 'HOST_ONLY' : 'CO_CONTROL',
        if (!empty) ...{
          'media': {
            'plugin_id': 'mock_vod_demo',
            'repo_url': '',
            'media_id': 'bbb_demo',
            'line_index': 0,
            'ep_id': 'bbb_hls_1080p',
            'title': 'Big Buck Bunny'
          },
          'is_playing': true,
          'speed': 1.5,
          'media_seq': 1,
        },
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      if (!empty) {
        socket.receive('PLAY_AT',
            {'position_ms': 0, 'speed': 1.5, 'target_server_ts': 10000},
            seq: 2);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(player.state.playing, isTrue);
      }
    }

    testWidgets('Rejected comic switch preserves detached video position',
        (tester) async {
      await enter(tester, hostOnly: true);
      await session.localPlayer.seekByUser(const Duration(seconds: 88));
      expect(session.isDetached, isTrue);
      socket.receive('ROOM_MODE', {'control_mode': 'CO_CONTROL'}, seq: 3);
      await tester.pump();
      await session.switchToComic(comic.mediaFor(comic.chapters.first));
      expect(socket.sent.last.$1, 'LOAD_MEDIA');
      socket.receive('ERROR', {'code': 'COMIC_CAPABILITY_REQUIRED'}, seq: 3);
      socket.receive('PLAY_STATE',
          {'action': 'SEEK', 'position_ms': 3000, 'is_playing': false},
          seq: 4);
      await tester.pump();
      expect(session.isDetached, isTrue);
      expect(player.state.position, const Duration(seconds: 88));
      expect(
          socket.sent
              .where((m) => m.$1 == 'PEER_STATUS')
              .map((m) => m.$2['state']),
          ['DETACHED']);
    });

    for (final video in [true, false]) {
      testWidgets(
          'Revocation invalidates ${video ? "video" : "comic"} details and cached rows',
          (tester) async {
        await enter(tester);
        await tap(tester, 'watch_switch_content_btn');
        if (!video) await tap(tester, 'room_media_tab_comic');
        if (video) await searchSintel(tester);
        final row = video
            ? 'switcher_video_local://custom_mock_vod_demo_sintel_demo'
            : 'switcher_comic_${comic.bookKey}';
        final detail = video
            ? 'switcher_video_ep_sintel_demo_0_sintel_ep01'
            : 'switcher_comic_chapter_${comic.bookKey}_ch_01';
        await tap(tester, row);
        final submit = tester.widget<ListTile>(key(detail)).onTap!;
        await plugins.setPluginEnabled(
            video ? demoVideo : plugins.enabledComicPlugins.single, false);
        await tester.pumpAndSettle();
        submit();
        await tester.pumpAndSettle();
        expect(socket.sent.where((m) => m.$1 == 'LOAD_MEDIA'), isEmpty);
        expect(key(detail), findsNothing);
        expect(key(row), findsNothing);
        expect(key('room_media_switcher_sheet'), findsOneWidget);
      });
    }

    testWidgets(
        'Host-only transition restores 1.5x during a hold without a second SPEED',
        (tester) async {
      await enter(tester);
      final hold = await tester
          .startGesture(tester.getCenter(key('watch_gesture_layer')));
      await tester.pump(const Duration(milliseconds: 650));
      expect(player.state.rate, 2);
      socket.receive('ROOM_MODE', {'control_mode': 'HOST_ONLY'}, seq: 4);
      await tester.pump();
      final beforeRelease = player.state.rate;
      await hold.up();
      await tester.pump();
      expect([beforeRelease, player.state.rate, session.localPlayer.baseSpeed],
          [1.5, 1.5, 1.5]);
      final speed =
          socket.sent.where((m) => m.$2['action'] == 'SPEED').single.$2;
      expect(speed['speed'], 2);
      expect(speed['temporary'], true);
      expect(speed['media_seq'], 1);
    });

    for (final trigger in ['button', 'F']) {
      testWidgets('Back during native $trigger entry and exit preserves the watch route',
          (tester) async {
        const channel = MethodChannel('com.alexmercerind/media_kit_video');
        final entering = Completer<void>();
        final exiting = Completer<void>();
        final calls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
            (call) async {
          calls.add(call.method);
          if (call.method == 'Utils.EnterNativeFullscreen') await entering.future;
          if (call.method == 'Utils.ExitNativeFullscreen') await exiting.future;
          return null;
        });
        await enter(tester);
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        if (trigger == 'F') {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        } else {
          await tester.tap(key('watch_fullscreen_btn'));
        }
        await nav.maybePop();
        expect(calls, ['Utils.EnterNativeFullscreen']);
        await tester.pump();
        entering.complete();
        await tester.pump();
        await nav.maybePop();
        exiting.complete();
        await tester.pumpAndSettle();
        expect(
            calls, ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
        expect(videoDisposals, 0);
        expect(nav.canPop(), isTrue);
      });
    }

    testWidgets('Desktop wheel changes volume only while unlocked',
        (tester) async {
      await enter(tester);
      Future<void> wheel(Offset point) async {
        await tester.sendEventToBinding(PointerScrollEvent(
            position: point,
            kind: PointerDeviceKind.mouse,
            scrollDelta: const Offset(0, 40)));
        await tester.pump();
      }

      for (final x in [200.0, 640.0, 1050.0]) {
        await player.setVolume(60);
        await wheel(Offset(x, 400));
        expect(player.state.volume, 55);
      }
      await tap(tester, 'watch_lock_btn');
      await wheel(const Offset(640, 400));
      expect(player.state.volume, 55);
    });

    for (final size in const [Size(390, 844), Size(844, 390)]) {
      testWidgets('Room form stays actionable above system insets at $size',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: const Scaffold(body: SizedBox.expand()),
        ));
        final result = showCadenceFormModal<CreateRoomConfig>(
          context: tester.element(find.byType(Scaffold)),
          builder: (_) => const CreateRoomDialog(initialNickname: '阿明'),
        );
        await tester.pumpAndSettle();
        expect(key('create_room_desc_input'), findsNothing);
        await tap(tester, 'create_room_mode_party');
        expect(key('create_room_desc_input'), findsOneWidget);
        final submit = key('create_room_submit_btn');
        expect(
          tester.getRect(submit).bottom,
          lessThanOrEqualTo(size.height - 48),
        );
        await tester.enterText(key('create_room_name_input'), '共读小组');
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(submit).bottom,
          lessThanOrEqualTo(size.height - 180),
        );
        expect(submit.hitTestable(), findsOneWidget);
        await tap(tester, 'create_room_submit_btn');
        final config = await result;
        expect(config?.mode, SessionMode.partyRoom);
        expect(config?.spaceName, '共读小组');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Picker delays layout per axis and restores the same search',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.duoPrivate),
        home: const RoomMediaSwitcherSheet(canControl: true),
      ));
      final input = key('room_media_switcher_search_input');
      await tester.enterText(input, 'Sintel');
      await tester.pump();
      for (final size in const [
        Size.zero,
        Size(10, 10),
        Size(259, 844),
        Size(390, 119),
      ]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(key('room_media_switcher_sheet'), findsNothing, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(input).controller!.text, 'Sintel');
      }
      await tester.tap(find.byTooltip('清空'));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    });

    testWidgets('Landscape search and first result clear keyboard',
        (tester) async {
      await enter(tester, size: const Size(844, 390));
      await tap(tester, 'watch_switch_content_btn');
      final search = key('room_media_switcher_search_input');
      await tester.enterText(search, 'Sintel');
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tap(tester, 'room_media_switcher_search_btn');
      for (final item in [
        search,
        key('switcher_video_local://custom_mock_vod_demo_sintel_demo')
      ]) {
        final bounds = tester.getRect(item);
        expect(bounds.top, greaterThanOrEqualTo(0));
        expect(bounds.bottom, lessThanOrEqualTo(210));
        expect(item.hitTestable(), findsOneWidget);
      }
    });

    testWidgets(
        'Switching to comic cancels a held speed without sending a stale restore',
        (tester) async {
      await enter(tester);
      final hold = await tester
          .startGesture(tester.getCenter(key('watch_gesture_layer')));
      await tester.pump(const Duration(milliseconds: 650));
      expect(player.state.rate, 2);
      socket.receive(
          'LOAD_MEDIA', comic.mediaFor(comic.chapters.first).toJson(),
          seq: 4);
      await tester.pumpAndSettle();
      await hold.up();
      await tester.pump();
      expect(player.state.playing, isFalse);
      expect(player.state.volume, 0);
      expect(player.state.rate, 1);
      expect(socket.sent.where((m) => m.$2['action'] == 'SPEED'), hasLength(1));
    });

    testWidgets(
        'Party picker retains plugin episodes for autoplay only for the selected title',
        (tester) async {
      final hub = PluginHubController(
        onSearchPlugin: (_, __) async => const [
          MediaSearchItem(
              mediaId: 'series', title: 'Series', cover: '', remark: 'HD'),
        ],
        onGetDetail: (_, __) async => MediaDetail(
          title: 'Series',
          cover: '',
          desc: '',
          lines: const [
            PlayLine(name: 'main', episodes: [
              EpisodeItem(epId: 'ep1', title: 'first'),
              EpisodeItem(epId: 'ep2', title: 'second'),
            ]),
          ],
        ),
      );
      await hub.importLocalPlugin(
        id: 'alt_video',
        name: 'Alt',
        code: '''
          globalThis.manifest = { id: "alt_video", name: "Alt", version: "1.0.0" };
          function search() { return []; }
          function getDetail() { return {}; }
          function getPlayUrl() { return {}; }
        ''',
      );
      await enter(tester, host: true, pluginHub: hub);
      await tap(tester, 'watch_switch_content_btn');
      await tester.enterText(key('room_media_switcher_search_input'), 'Series');
      await tap(tester, 'room_media_switcher_search_btn');
      await tap(tester, 'switcher_video_local://custom_alt_video_series');
      await tap(tester, 'switcher_video_ep_series_0_ep1');
      final loads = socket.sent.where((frame) => frame.$1 == 'LOAD_MEDIA');
      final selected = loads.single.$2;
      expect(selected['ep_id'], 'ep1');

      Future<void> complete(Map<String, dynamic> media, int seq) async {
        socket.receive('LOAD_MEDIA', media, seq: seq);
        await tester.pump();
        socket.receive('PLAY_AT',
            {'position_ms': 0, 'speed': 1.5, 'target_server_ts': 10000},
            seq: seq + 1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(session.canControlRoom, isTrue);
        expect(player.state.playing, isTrue);
        (player.stream as FakePlayerStream).completedCtrl.add(true);
        await tester.pump();
      }

      await complete(selected, 3);
      expect(loads.map((frame) => frame.$2['ep_id']), ['ep1', 'ep2']);
      await complete({...selected, 'repo_url': 'local://elsewhere'}, 5);
      await complete(selected, 7);
      expect(loads, hasLength(2));
      expect(videoDisposals, 0);
    });

    testWidgets('Picker can still submit after remote switch to comic',
        (tester) async {
      await enter(tester);
      await tap(tester, 'watch_switch_content_btn');
      socket.receive(
          'LOAD_MEDIA', comic.mediaFor(comic.chapters.first).toJson(),
          seq: 3);
      await tester.pumpAndSettle();
      expect(videoDisposals, 1);
      await searchSintel(tester);
      await tap(
          tester, 'switcher_video_local://custom_mock_vod_demo_sintel_demo');
      await tap(tester, 'switcher_video_ep_sintel_demo_0_sintel_ep01');
      expect(socket.sent.where((m) => m.$1 == 'LOAD_MEDIA').single.$2['ep_id'],
          'sintel_ep01');
    });

    for (final size in const [
      Size(1280, 800),
      Size(768, 1024),
      Size(390, 844),
      Size(844, 390),
      Size(320, 700)
    ]) {
      testWidgets('Both empty room entries select their tab at $size',
          (tester) async {
        await enter(tester, size: size, empty: true);
        for (final kind in RoomMediaKind.availableKinds) {
          await tap(
              tester,
              kind == RoomMediaKind.video
                  ? 'watch_empty_open_episodes_btn'
                  : 'watch_empty_open_comic_btn');
          expect(
              tester
                  .widget<RoomMediaSwitcherSheet>(
                      find.byType(RoomMediaSwitcherSheet))
                  .initialKind,
              kind);
          expect(key('watch_episode_selector_panel'), findsNothing);
          final sheet = key('room_media_switcher_sheet');
          for (final type in [AppleSheetHeader, AppleSearchField]) {
            expect(
              find.descendant(of: sheet, matching: find.byType(type)),
              findsOneWidget,
            );
          }
          final selector =
              tester.widget<AppleSlidingSegmentedControl<RoomMediaKind>>(
            key('room_media_switcher_segmented'),
          );
          expect(selector.groupValue, kind);
          final search = key('room_media_switcher_search_input');
          expect(search.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(search).bottom,
            lessThanOrEqualTo(size.height - tester.view.viewPadding.bottom),
          );
          expect(tester.takeException(), isNull);
          await tap(tester, 'room_media_switcher_close_btn');
        }
      });
      if (size.width < size.height) {
        testWidgets('Aspect touch target at $size', (tester) async {
          await enter(tester, size: size);
          final button = tester.getSize(key('watch_aspect_mode_btn'));
          expect(button.width, greaterThanOrEqualTo(48));
          expect(button.height, greaterThanOrEqualTo(48));
        });
      }
    }

    testWidgets('Closing room settings with X restarts HUD timeout',
        (tester) async {
      await enter(tester, host: true);
      await tap(tester, 'watch_party_settings_btn');
      await tap(tester, 'party_manage_close_btn');
      expect(key('party_room_management_panel'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(
          tester
              .widget<AnimatedOpacity>(key('watch_bottom_hud_opacity'))
              .opacity,
          0);
    });

    testWidgets(
        'Losing control while choosing an episode shows read-only status',
        (tester) async {
      await enter(tester);
      await tap(tester, 'watch_switch_content_btn');
      await searchSintel(tester);
      await tap(
          tester, 'switcher_video_local://custom_mock_vod_demo_sintel_demo');
      socket.receive('ROOM_MODE', {'control_mode': 'HOST_ONLY'}, seq: 4);
      await tester.pumpAndSettle();
      expect(key('room_media_switcher_readonly_notice'), findsOneWidget);
      expect(
          tester
              .widget<ListTile>(
                  key('switcher_video_ep_sintel_demo_0_sintel_ep01'))
              .enabled,
          isFalse);
      expect(socket.sent.where((m) => m.$1 == 'LOAD_MEDIA'), isEmpty);
    });

    testWidgets('Normal release restores the base speed for both peers',
        (tester) async {
      await enter(tester);
      final hold = await tester
          .startGesture(tester.getCenter(key('watch_gesture_layer')));
      await tester.pump(const Duration(milliseconds: 650));
      expect(player.state.rate, 2);
      expect(session.localPlayer.baseSpeed, 1.5);
      await hold.up();
      await tester.pump();
      expect(player.state.rate, 1.5);
      expect(
          socket.sent
              .where((m) => m.$2['action'] == 'SPEED')
              .map((m) => m.$2['speed']),
          [2, 1.5]);
    });

    testWidgets('Closing episodes with X restarts HUD timeout', (tester) async {
      await enter(tester);
      await tap(tester, 'watch_episodes_btn');
      final drawer = key('watch_episode_selector_panel');
      await tester.tap(find.descendant(
          of: drawer, matching: find.byIcon(Icons.close_rounded)));
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(
          tester
              .widget<AnimatedOpacity>(key('watch_bottom_hud_opacity'))
              .opacity,
          0);
    });

    testWidgets('Canceled second tap never seeks or sends room control',
        (tester) async {
      await enter(tester);
      const point = Offset(1030, 400);
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 100));
      final second = await tester.startGesture(point);
      await tester.pump(const Duration(milliseconds: 50));
      await second.moveBy(const Offset(-100, 0));
      await second.cancel();
      await tester.pumpAndSettle();
      expect(socket.sent.where((m) => m.$1 == 'PLAY_STATE'), isEmpty);
      expect(player.state.position, Duration.zero);
    });
  });
}
