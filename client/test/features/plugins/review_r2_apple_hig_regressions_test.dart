import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/platform/desktop_window_chrome_controller.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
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

const _repoV2 = 'https://r2-review.cadence.test/index.v2.json';

class _DelayedKeysMemoryStorage extends MemoryStorage {
  final MemoryStorage inner;
  final Future<void> getKeysGate;

  _DelayedKeysMemoryStorage(this.inner, {required this.getKeysGate});

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    await getKeysGate;
    return inner.getKeys(allowList: allowList);
  }

  @override
  Future<String?> getString(String key) => inner.getString(key);

  @override
  Future<void> remove(String key) => inner.remove(key);

  @override
  Future<void> setString(String key, String value) =>
      inner.setString(key, value);
}

class _MutableV2RepoFixture {
  final Dio dio = Dio();
  final MemoryStorage storage = MemoryStorage();
  bool isAdult = true;

  _MutableV2RepoFixture() {
    const scriptBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'ReviewPrivate',cover:'https://cover.test/p.jpg',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'ReviewPrivate',desc:'desc',cover:'https://cover.test/p.jpg',lines:[{name:'line',episodes:[{epId:'e1',title:'ep1'}]}]});
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final manifest = {
            'schemaVersion': 2,
            'id': 'film',
            'name': '影院',
            'version': isAdult ? '1.0' : '2.0',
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
            'repo': {'id': 'demo', 'name': 'Demo'},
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

  /// Subscribes adult v1.0, installs it, then refreshes catalog to safe v2.0
  /// and writes normal cached prefs via `createPluginHub(...).loadSavedRepositories()`.
  Future<void> seedAdultInstalledSafeCatalogCache() async {
    isAdult = true;
    final setupRepo = PluginRepositoryService(dio: dio, storage: storage);
    setupRepo.showNsfw = true;
    await setupRepo.subscribe(_repoV2);
    await setupRepo.installPlugin(repoUrl: _repoV2, pluginId: 'film');
    isAdult = false;
    await setupRepo.subscribe(_repoV2);
    final installed = await setupRepo.listInstalledPlugins();
    expect(installed.single.nsfw, isTrue);
    final setupHub = createPluginHub(setupRepo);
    await setupHub.loadSavedRepositories();
    setupHub.dispose();
    setupRepo.dispose();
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

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r2_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R2 P0-1: Adult installed vs safe catalog history isolation', () {
    testWidgets(
      'injected hub hides cached safe-catalog history while loadSavedRepositories is still in flight',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fixture = _MutableV2RepoFixture();
        await tester.runAsync(fixture.seedAdultInstalledSafeCatalogCache);

        const historyStore = LocalHistoryStore();
        await historyStore.save(
          const SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _repoV2,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'ReviewPrivate',
            episodeTitle: 'ep1',
            startPositionMs: 12000,
          ),
        );

        final repo = PluginRepositoryService(
          dio: fixture.dio,
          storage: fixture.storage,
        );
        final catalogGate = Completer<void>();
        final hub = PluginHubController(
          repositoryService: repo,
          onListCatalogPlugins: () async {
            await catalogGate.future;
            return repo.listCatalogPlugins();
          },
          onListInstalledPlugins: () async {
            await catalogGate.future;
            return repo.listInstalledPlugins();
          },
        );
        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          if (!catalogGate.isCompleted) catalogGate.complete();
          hub.dispose();
          session.dispose();
          localPlayer.dispose();
          repo.dispose();
          fixture.dispose();
          await player.dispose();
        });

        final loadFuture = hub.loadSavedRepositories();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_r2_p0_1a',
              historyStore: historyStore,
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final counts = <int>[];
        // 1. Loading (prefs populated cached safe catalog, installed pending)
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 2. Ready (catalog & installed reconciled, showNsfw == false)
        catalogGate.complete();
        await tester.runAsync(() => loadFuture);
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 3. Enabled
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 4. Disabled
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 5. Unsubscribed
        await tester.runAsync(() => hub.removeRepository(_repoV2));
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        expect(counts, [0, 0, 1, 0, 0]);
      },
    );

    testWidgets(
      'CadenceApp cold start with delayed storage getKeys never leaks adult history while safe catalog is cached',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fixture = _MutableV2RepoFixture();
        await tester.runAsync(fixture.seedAdultInstalledSafeCatalogCache);

        const historyStore = LocalHistoryStore();
        await historyStore.save(
          const SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _repoV2,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'ReviewPrivate',
            episodeTitle: 'ep1',
            startPositionMs: 12000,
          ),
        );

        final keysGate = Completer<void>();
        final delayedStorage = _DelayedKeysMemoryStorage(
          fixture.storage,
          getKeysGate: keysGate.future,
        );
        final delayedRepo = PluginRepositoryService(
          dio: fixture.dio,
          storage: delayedStorage,
        );
        final player = FakePlayer();
        addTearDown(() {
          if (!keysGate.isCompleted) keysGate.complete();
          fixture.dispose();
        });

        await tester.pumpWidget(
          CadenceApp(
            player: player,
            pluginRepository: delayedRepo,
            enableDefaultRepoSeeding: false,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final home = tester.widget<HomeHubPage>(find.byType(HomeHubPage));
        final hub = home.pluginHub!;

        final counts = <int>[];
        // 1. Loading
        expect(hub.isLoaded, isFalse);
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 2. Still loading after 1s
        await tester.pump(const Duration(seconds: 1));
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 3. Release storage getKeys -> loaded & showNsfw == false
        keysGate.complete();
        await tester.pumpAndSettle();
        expect(hub.isLoaded, isTrue);
        expect(hub.installedPlugins.length, 1);
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 4. Enable showNsfw -> visible
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 5. Disable showNsfw -> hidden
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        expect(counts, [0, 0, 0, 1, 0]);
      },
    );

    testWidgets(
      'CadenceApp hides adult history immediately on uninstall and monotonically latches adult rating across safe v2.0 install',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fixture = _MutableV2RepoFixture();
        await tester.runAsync(fixture.seedAdultInstalledSafeCatalogCache);

        const historyStore = LocalHistoryStore();
        await historyStore.save(
          const SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _repoV2,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'ReviewPrivate',
            episodeTitle: 'ep1',
            startPositionMs: 12000,
          ),
        );

        final repo = PluginRepositoryService(
          dio: fixture.dio,
          storage: fixture.storage,
        );
        final player = FakePlayer();
        addTearDown(() {
          fixture.dispose();
        });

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
        expect(hub.isLoaded, isTrue);

        final counts = <int>[];
        // 1. showNsfw == false
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 2. showNsfw == true
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 3. Uninstall installed adult v1.0 while safe v2.0 catalog remains
        await tester.runAsync(
          () => hub.uninstallPlugin(hub.installedPlugins.single),
        );
        await tester.pumpAndSettle();
        counts.add(find.text('ReviewPrivate').evaluate().length);

        // 4. Turn showNsfw OFF and wait 3s -> MUST remain hidden
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));
        counts.add(find.text('ReviewPrivate').evaluate().length);

        expect(counts, [0, 1, 0, 0]);

        // 5. Even if user now installs safe v2.0, the previously adult-latched
        //    history title MUST stay hidden while showNsfw == false.
        await tester.runAsync(() => hub.installPlugin(hub.allPlugins.single));
        await tester.pumpAndSettle();
        expect(hub.installedPlugins.single.nsfw, isFalse);
        expect(find.text('ReviewPrivate'), findsNothing);
      },
    );
  });

  group('R2 P1-1: Native exit chrome failure & MissingPluginException handling',
      () {
    const chromeChannel = MethodChannel('cadence/window_chrome');
    const mediaKitChannel = MethodChannel('com.alexmercerind/media_kit_video');

    testWidgets(
      'native exit success keeps exited state even when setFullscreenFlag, isMaximized, or interleaved windowStateChanged fail',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var nativeFullscreen = false;
        var failExitFlag = false;
        var failIsMaximized = false;
        var sendHostExitInsideFlag = false;

        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          if (call.method == 'Utils.EnterNativeFullscreen') {
            nativeFullscreen = true;
          } else if (call.method == 'Utils.ExitNativeFullscreen') {
            nativeFullscreen = false;
          }
          return null;
        });
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          if (call.method == 'setFullscreenFlag') {
            final args = call.arguments as Map;
            final enabled = args['fullscreen'] as bool;
            if (!enabled && sendHostExitInsideFlag) {
              await _sendWindowStateChanged(
                messenger,
                isMaximized: false,
                isFullscreen: false,
              );
            }
            if (!enabled && failExitFlag) {
              throw PlatformException(code: 'flag_exit_failed');
            }
            return null;
          }
          if (call.method == 'isMaximized') {
            if (failIsMaximized) {
              throw PlatformException(code: 'is_maximized_failed');
            }
            return false;
          }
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

        List<bool> snapshot() => [
              adapter.isFullscreen,
              chrome.isFullscreen,
              find
                  .byKey(const ValueKey('desktop_title_bar'))
                  .evaluate()
                  .isNotEmpty,
            ];

        // Case 1: exit succeeds, setFullscreenFlag(false) throws PlatformException
        await adapter.enterFullscreen();
        await tester.pump();
        expect(snapshot(), [true, true, false]);

        failExitFlag = true;
        await adapter.exitFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(snapshot(), [false, false, true]);

        // Case 2: exit succeeds, setFullscreenFlag(false) succeeds, isMaximized throws
        failExitFlag = false;
        await adapter.enterFullscreen();
        await tester.pump();
        expect(snapshot(), [true, true, false]);

        failIsMaximized = true;
        await adapter.exitFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(snapshot(), [false, false, true]);

        // Case 3: inside setFullscreenFlag(false), host sends windowStateChanged(false),
        // then setFullscreenFlag(false) throws PlatformException
        failIsMaximized = false;
        await adapter.enterFullscreen();
        await tester.pump();
        expect(snapshot(), [true, true, false]);

        sendHostExitInsideFlag = true;
        failExitFlag = true;
        await adapter.exitFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(snapshot(), [false, false, true]);

        // Subsequent enter still works cleanly
        sendHostExitInsideFlag = false;
        failExitFlag = false;
        await adapter.enterFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isTrue);
        expect(snapshot(), [true, true, false]);
      },
    );

    testWidgets(
      'MissingPluginException on media_kit channel preserves last confirmed state and never hides title bar',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          mediaKitChannel,
          (call) async => throw MissingPluginException(call.method),
        );
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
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
        expect(adapter.isFullscreen, isFalse);
        expect(chrome.isFullscreen, isFalse);
        expect(find.byKey(const ValueKey('desktop_title_bar')), findsOneWidget);
      },
    );
  });

  group('R2 P1-2: Host exit event arriving during in-flight enter is preserved',
      () {
    const chromeChannel = MethodChannel('cadence/window_chrome');
    const mediaKitChannel = MethodChannel('com.alexmercerind/media_kit_video');

    testWidgets(
      'macOS in-flight EnterNativeFullscreen receiving windowStateChanged(true) then (false) preserves false, restores title bar, unblocks Back, and lets next F re-enter',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final mediaCalls = <String>[];
        Completer<void>? firstEnterGate = Completer<void>();

        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          mediaCalls.add(call.method);
          if (call.method == 'Utils.EnterNativeFullscreen' &&
              firstEnterGate != null) {
            final gate = firstEnterGate!;
            firstEnterGate = null;
            await gate.future;
          }
          return null;
        });
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          if (call.method == 'isMaximized') return false;
          return null;
        });

        final chrome = DesktopWindowChromeController();
        chrome.attach();
        final adapter = MediaKitFullscreenAdapter(chrome: chrome);
        final player = FakePlayer(playing: true);
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          adapter.dispose();
          chrome.detach();
          chrome.dispose();
          session.dispose();
          localPlayer.dispose();
          await player.dispose();
          messenger.setMockMethodCallHandler(chromeChannel, null);
          messenger.setMockMethodCallHandler(mediaKitChannel, null);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceDarkTheme(SessionMode.solo),
            builder: (context, child) => DesktopWindowFrame(
              controller: chrome,
              child: child!,
            ),
            home: WatchPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_r2_p1_2',
              fullscreenAdapter: adapter,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bar = find.byKey(const ValueKey('desktop_title_bar'));
        expect(bar, findsOneWidget);

        // Press F -> EnterNativeFullscreen starts and is awaiting firstEnterGate
        final gate = firstEnterGate!;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(mediaCalls, ['Utils.EnterNativeFullscreen']);

        // Before EnterNativeFullscreen resolves, macOS emits willEnter(true)
        // followed by didFailToEnter/didExit(false).
        await _sendWindowStateChanged(
          messenger,
          isMaximized: false,
          isFullscreen: true,
        );
        await _sendWindowStateChanged(
          messenger,
          isMaximized: false,
          isFullscreen: false,
        );
        await tester.pump();

        // Now EnterNativeFullscreen returns success -> MUST NOT overwrite false with true!
        gate.complete();
        await tester.pumpAndSettle();

        expect(adapter.isFullscreen, isFalse);
        expect(chrome.isFullscreen, isFalse);
        expect(bar, findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byType(WatchPage)))!.popDisposition,
          RoutePopDisposition.bubble,
        );

        // Next F MUST send a second EnterNativeFullscreen (not ExitNativeFullscreen)
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        expect(
          mediaCalls,
          ['Utils.EnterNativeFullscreen', 'Utils.EnterNativeFullscreen'],
        );
        expect(adapter.isFullscreen, isTrue);
        expect(chrome.isFullscreen, isTrue);
        expect(bar, findsNothing);
        expect(
          ModalRoute.of(tester.element(find.byType(WatchPage)))!.popDisposition,
          RoutePopDisposition.doNotPop,
        );
      },
    );
  });
}
