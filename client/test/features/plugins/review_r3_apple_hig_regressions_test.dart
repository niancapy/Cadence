import 'dart:convert';

import 'package:cadence_client/core/platform/desktop_window_chrome_controller.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/main.dart' show CadenceApp, createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/desktop_window_frame.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _r3Repo = 'https://r3-review.cadence.test/index.v2.json';

class _FailFirstListCatalogRepoService extends PluginRepositoryService {
  bool _failedOnce = false;

  _FailFirstListCatalogRepoService({
    required super.dio,
    required super.storage,
  });

  @override
  Future<List<PluginManifest>> listCatalogPlugins() async {
    if (!_failedOnce) {
      _failedOnce = true;
      throw StateError('transient catalog storage read failure');
    }
    return super.listCatalogPlugins();
  }
}

class _V2VideoRepoFixture {
  final Dio dio = Dio();
  final MemoryStorage storage = MemoryStorage();
  final String filmTitle;
  bool isAdult;

  _V2VideoRepoFixture({
    required this.filmTitle,
    required this.isAdult,
  }) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final scriptBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'$filmTitle',cover:'https://cover.test/p.jpg',remark:'HD'}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'$filmTitle',desc:'剧情介绍',cover:'https://cover.test/p.jpg',lines:[{name:'主线路',episodes:[{epId:'e1',title:'第1集'}]}]});
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
          final manifest = {
            'schemaVersion': 2,
            'id': 'film',
            'name': '测试影院',
            'version': '1.0',
            'mediaType': 'video',
            'lang': 'zh-Hans',
            'nsfw': isAdult,
            'contentWarning': isAdult ? 'nsfw' : 'safe',
            'capabilities': ['search', 'detail', 'streams'],
          };
          final bytes = utf8.encode(
            'globalThis.manifest=${jsonEncode(manifest)};\n$scriptBody',
          );
          final index = {
            'schemaVersion': 2,
            'repo': {'id': 'r3demo', 'name': 'R3Demo'},
            'plugins': [
              {
                ...manifest,
                'scriptUrl': './film.js',
                'sha256': sha256.convert(bytes).toString(),
              },
            ],
          };
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: options.uri.path.endsWith('.json')
                  ? jsonEncode(index)
                  : bytes,
            ),
          );
        },
      ),
    );
  }

  Future<void> subscribeInstallAndCache() async {
    final repo = PluginRepositoryService(dio: dio, storage: storage);
    repo.showNsfw = true;
    await repo.subscribe(_r3Repo);
    await repo.installPlugin(repoUrl: _r3Repo, pluginId: 'film');
    final hub = createPluginHub(repo);
    await hub.loadSavedRepositories();
    hub.dispose();
    repo.dispose();
  }

  void dispose() {
    dio.close(force: true);
  }
}

Future<void> _sendWindowStateChanged(
  TestDefaultBinaryMessenger messenger, {
  required bool isMaximized,
  required bool isFullscreen,
}) async {
  const codec = StandardMethodCodec();
  final message = codec.encodeMethodCall(
    MethodCall('windowStateChanged', {
      'isMaximized': isMaximized,
      'isFullscreen': isFullscreen,
    }),
  );
  await messenger.handlePlatformMessage(
    'cadence/window_chrome',
    message,
    (_) {},
  );
}

PluginManifest _manifest({required bool nsfw, String version = '1.0'}) =>
    PluginManifest(
      id: 'film',
      repoUrl: _r3Repo,
      name: '测试影院',
      version: version,
      type: 'video',
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: nsfw,
      contentWarning: nsfw ? 'nsfw' : 'safe',
      capabilities: const ['search', 'detail', 'streams'],
      sha256: 'a' * 64,
    );

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r3_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R3 P0-1: Playing from a restricted favorite propagates adult rating to history',
      () {
    testWidgets(
      'favorite marked adult propagates is_adult=true to history when played after source turns safe, hiding title when showNsfw turns off and after remount',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final adultManifest = _manifest(nsfw: true, version: '1.0');
        final safeManifest = _manifest(nsfw: false, version: '2.0');
        var currentManifest = adultManifest;

        PluginHubController buildHub() {
          return PluginHubController(
            onListCatalogPlugins: () async => [currentManifest],
            onListInstalledPlugins: () async => [currentManifest],
            onSearchPlugin: (_, __) async => const [
              MediaSearchItem(
                mediaId: 'm1',
                title: 'ReviewFilm',
                cover: '',
                remark: 'HD',
              ),
            ],
            onGetDetail: (_, __) async => const MediaDetail(
              title: 'ReviewFilm',
              cover: '',
              desc: 'desc',
              lines: [
                PlayLine(
                  name: '主线路',
                  episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
                ),
              ],
            ),
            onResolveStream: (_) async => const PlayStreamSource(
              url: 'https://cdn.test/m1/e1.mp4',
              format: 'mp4',
            ),
          );
        }

        // 1. Mount with adult source, favorite ReviewFilm
        final hub1 = buildHub();
        await tester.runAsync(() => hub1.loadSavedRepositories());
        hub1.showNsfw = true;
        final player1 = FakePlayer();
        final local1 = createTestLocalPlayer(player: player1);
        final session1 = TestSyncSessionController(localPlayer: local1);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local1,
              syncSession: session1,
              deviceId: 'dev_r3_p0_1a',
              pluginHub: hub1,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'ReviewFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        await tester.tap(find.text('ReviewFilm').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        final favJson = prefs.getString('cadence_external_video_favorites_v1');
        expect(favJson, contains('"isAdult":true'));

        // Dispose first mount cleanly
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        hub1.dispose();
        session1.dispose();
        local1.dispose();
        await player1.dispose();

        // 2. Remount with BOTH catalog and installed marked SAFE
        currentManifest = safeManifest;
        final hub2 = buildHub();
        await tester.runAsync(() => hub2.loadSavedRepositories());
        final player2 = FakePlayer();
        final local2 = createTestLocalPlayer(player: player2);
        final session2 = TestSyncSessionController(localPlayer: local2);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r3_p0_1b',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Closed state: restricted favorite hidden
        await tester.tap(find.text('收藏'));
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);

        // Enable showNsfw -> open restricted favorite -> play -> back -> turn off via Settings switch
        hub2.showNsfw = true;
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsOneWidget);

        await tester.tap(
          find.byKey(
            const ValueKey('home_fav_ext_video_$_r3Repo::film_m1'),
          ),
        );
        await tester.pumpAndSettle();
        final detailWidget =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
        expect(detailWidget.item.sourceIsAdult, isTrue);

        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsOneWidget);

        // Pop WatchPage, then pop VideoDetailPage
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        nav.pop();
        await tester.pumpAndSettle();
        nav.pop();
        await tester.pumpAndSettle();

        // Turn OFF via actual Settings -> Content Safety switch
        await tester.tap(find.text('设置').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
        await tester.pumpAndSettle();
        expect(hub2.showNsfw, isFalse);

        // Persisted history MUST record is_adult=true
        final historyRaw = prefs.getString('cadence_solo_recent_history_v1');
        expect(historyRaw, isNotNull);
        final historyList = jsonDecode(historyRaw!) as List;
        expect((historyList.first as Map)['is_adult'], isTrue);

        // Discover -> All MUST NOT show ReviewFilm
        await tester.tap(find.text('发现').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部').first);
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);

        // Dispose second mount
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        hub2.dispose();
        session2.dispose();
        local2.dispose();
        await player2.dispose();

        // 3. Cold remount with same prefs -> ReviewFilm MUST STILL be hidden
        final hub3 = buildHub();
        await tester.runAsync(() => hub3.loadSavedRepositories());
        final player3 = FakePlayer();
        final local3 = createTestLocalPlayer(player: player3);
        final session3 = TestSyncSessionController(localPlayer: local3);
        addTearDown(() async {
          hub3.dispose();
          session3.dispose();
          local3.dispose();
          await player3.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local3,
              syncSession: session3,
              deviceId: 'dev_r3_p0_1c',
              pluginHub: hub3,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);
      },
    );
  });

  group('R3 P1-1: Recovery of safe history after transient startup catalog read failure',
      () {
    testWidgets(
      'refreshAllRepositories / subscribeRepository recovers isCatalogReady and restores safe NormalVideo history after initial listCatalogPlugins failure',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fixture = _V2VideoRepoFixture(
          filmTitle: 'NormalVideo',
          isAdult: false,
        );
        await tester.runAsync(fixture.subscribeInstallAndCache);

        const historyStore = LocalHistoryStore();
        await historyStore.save(
          const SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _r3Repo,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'NormalVideo',
            episodeTitle: '第1集',
            startPositionMs: 12000,
          ),
        );

        final repo = _FailFirstListCatalogRepoService(
          dio: fixture.dio,
          storage: fixture.storage,
        );
        final player = FakePlayer();
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          CadenceApp(
            player: player,
            pluginRepository: repo,
            enableDefaultRepoSeeding: false,
          ),
        );
        await tester.pumpAndSettle();

        final home = tester.widget<HomeHubPage>(find.byType(HomeHubPage));
        final hub = home.pluginHub!;

        // While initial catalog reconciliation failed, history stays safely hidden
        expect(hub.isCatalogReady, isFalse);
        expect(find.text('NormalVideo'), findsNothing);

        // User refreshes subscribed repositories -> recovery succeeds and safe history returns!
        final refreshResult =
            await tester.runAsync(() => hub.refreshAllRepositories());
        await tester.pumpAndSettle();

        expect(refreshResult!.succeeded, 1);
        expect(refreshResult.failedRepos, isEmpty);
        expect(hub.isLoaded, isTrue);
        expect(hub.isCatalogReady, isTrue);
        expect(hub.installedPlugins.length, 1);
        expect(find.text('NormalVideo'), findsOneWidget);
      },
    );
  });

  group('R3 P1-2: VideoDetailPage never exposes hidden adult resume progress',
      () {
    testWidgets(
      'hidden adult history (99999ms) is excluded from VideoDetailPage resume CTA and WatchPage pendingMedia.startPositionMs when showNsfw is false',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final safeManifest = _manifest(nsfw: false, version: '2.0');
        const historyStore = LocalHistoryStore();
        const historyCtrl = SoloHistoryController(historyStore: historyStore);
        await historyCtrl.recordWatch(
          const SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _r3Repo,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'SafeNowFilm',
            episodeTitle: '第1集',
            startPositionMs: 99999,
          ),
          isAdult: true,
        );

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safeManifest],
          onListInstalledPlugins: () async => [safeManifest],
          onSearchPlugin: (_, __) async => const [
            MediaSearchItem(
              mediaId: 'm1',
              title: 'SafeNowFilm',
              cover: '',
              remark: 'HD',
            ),
          ],
          onGetDetail: (_, __) async => const MediaDetail(
            title: 'SafeNowFilm',
            cover: '',
            desc: 'desc',
            lines: [
              PlayLine(
                name: '主线路',
                episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
              ),
            ],
          ),
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/m1/e1.mp4',
            format: 'mp4',
          ),
        );
        await tester.runAsync(() => hub.loadSavedRepositories());
        final player = FakePlayer();
        final local = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: local);
        addTearDown(() async {
          hub.dispose();
          session.dispose();
          local.dispose();
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'dev_r3_p1_2',
              historyStore: historyStore,
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Home hides the adult-latched history entry
        expect(find.text('SafeNowFilm'), findsNothing);

        // Search and open detail for the now-safe catalog entry
        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'SafeNowFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        await tester.tap(find.text('SafeNowFilm').last);
        await tester.pumpAndSettle();

        final detail =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
        expect(detail.lastWatchedEpId, isNull);
        expect(detail.watchedEpIds, isEmpty);
        expect(find.text('继续观看'), findsNothing);

        // Starting playback MUST NOT inherit the hidden 99999ms adult position
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();
        final watch = tester.widget<WatchPage>(find.byType(WatchPage));
        expect(watch.pendingMedia?.startPositionMs, 0);
      },
    );
  });

  group('R3 P1-3: Fullscreen compensating rollback converges to actual native state',
      () {
    const chromeChannel = MethodChannel('cadence/window_chrome');
    const mediaKitChannel = MethodChannel('com.alexmercerind/media_kit_video');

    testWidgets(
      'host windowStateChanged(true) before setFullscreenFlag(true) failure converges to [false,false,true] when compensating ExitNativeFullscreen succeeds without a second host event',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var nativeFullscreen = false;
        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          if (call.method == 'Utils.EnterNativeFullscreen') {
            nativeFullscreen = true;
            await _sendWindowStateChanged(
              messenger,
              isMaximized: false,
              isFullscreen: true,
            );
          } else if (call.method == 'Utils.ExitNativeFullscreen') {
            nativeFullscreen = false;
            // Deliberately no second windowStateChanged push from host
          }
          return null;
        });
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          if (call.method == 'setFullscreenFlag') {
            throw PlatformException(code: 'flag_failed');
          }
          if (call.method == 'isMaximized') return false;
          return null;
        });

        final chrome = DesktopWindowChromeController();
        chrome.attach();
        final adapter = MediaKitFullscreenAdapter(chrome: chrome);
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          adapter.dispose();
          chrome.detach();
          chrome.dispose();
          messenger.setMockMethodCallHandler(chromeChannel, null);
          messenger.setMockMethodCallHandler(mediaKitChannel, null);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            builder: (context, child) => DesktopWindowFrame(
              controller: chrome,
              child: child!,
            ),
            home: const SizedBox.expand(),
          ),
        );
        await tester.pumpAndSettle();

        await adapter.enterFullscreen();
        await tester.pump();

        expect(nativeFullscreen, isFalse);
        expect([
          adapter.isFullscreen,
          chrome.isFullscreen,
          find.byKey(const ValueKey('desktop_title_bar')).evaluate().isNotEmpty,
        ], [false, false, true]);
      },
    );

    testWidgets(
      'when setFullscreenFlag(true) and compensating ExitNativeFullscreen both fail, state stays [true,true,false] and subsequent explicit exitFullscreen invokes native exit',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var nativeFullscreen = false;
        var failExit = true;
        var failFlag = true;
        final mediaCalls = <String>[];

        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          mediaCalls.add(call.method);
          if (call.method == 'Utils.EnterNativeFullscreen') {
            nativeFullscreen = true;
          } else if (call.method == 'Utils.ExitNativeFullscreen') {
            if (failExit) {
              throw PlatformException(code: 'rollback_exit_failed');
            }
            nativeFullscreen = false;
          }
          return null;
        });
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          if (call.method == 'setFullscreenFlag' && failFlag) {
            throw PlatformException(code: 'flag_failed');
          }
          if (call.method == 'isMaximized') return false;
          return null;
        });

        final chrome = DesktopWindowChromeController();
        chrome.attach();
        final adapter = MediaKitFullscreenAdapter(chrome: chrome);
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          adapter.dispose();
          chrome.detach();
          chrome.dispose();
          messenger.setMockMethodCallHandler(chromeChannel, null);
          messenger.setMockMethodCallHandler(mediaKitChannel, null);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            builder: (context, child) => DesktopWindowFrame(
              controller: chrome,
              child: child!,
            ),
            home: const SizedBox.expand(),
          ),
        );
        await tester.pumpAndSettle();

        // Enter succeeds natively, flag fails, compensating exit ALSO fails -> native stays true
        await adapter.enterFullscreen();
        await tester.pump();

        expect(nativeFullscreen, isTrue);
        expect([
          adapter.isFullscreen,
          chrome.isFullscreen,
          find.byKey(const ValueKey('desktop_title_bar')).evaluate().isNotEmpty,
        ], [true, true, false]);

        // Subsequent explicit exit MUST NOT early-return and MUST exit cleanly
        failExit = false;
        failFlag = false;
        await adapter.exitFullscreen();
        await tester.pump();

        expect(nativeFullscreen, isFalse);
        expect(mediaCalls, [
          'Utils.EnterNativeFullscreen',
          'Utils.ExitNativeFullscreen',
          'Utils.ExitNativeFullscreen',
        ]);
        expect([
          adapter.isFullscreen,
          chrome.isFullscreen,
          find.byKey(const ValueKey('desktop_title_bar')).evaluate().isNotEmpty,
        ], [false, false, true]);
      },
    );
  });
}
