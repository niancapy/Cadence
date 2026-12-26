import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/platform/desktop_window_chrome_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart'
    show CupertinoSwitch;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/desktop_window_frame.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/test_player.dart' show source;
import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoAdultA = 'https://adult-a.cadence.test/index.json';
const _repoSafeB = 'https://safe-b.cadence.test/index.json';

class _AuthorizingRepoService extends PluginRepositoryService {
  _AuthorizingRepoService({super.dio, super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    await checkPlaybackAuthorization(descriptor);
    return source;
  }
}

Dio _buildRepoDio() {
  final dio = Dio();
  const scriptCode =
      'globalThis.manifest={id:"shared_vid",name:"共享视频源",version:"1.0.0",type:"video"};'
      'async function search(){return[];}'
      'async function getDetail(){return{title:"",cover:"",desc:"",lines:[]};}'
      'async function getPlayUrl(){return{url:"https://example.test/a.m3u8",format:"hls"};}';
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    final url = options.uri.toString();
    if (url == _repoAdultA) {
      handler.resolve(Response<String>(
        requestOptions: options,
        statusCode: 200,
        data: jsonEncode({
          'plugins': [
            {
              'id': 'shared_vid',
              'name': '深夜成人源 A',
              'version': '1.0.0',
              'type': 'video',
              'lang': 'ja',
              'nsfw': true,
              'script_url': './adult.js',
            },
          ],
        }),
      ));
      return;
    }
    if (url == _repoSafeB) {
      handler.resolve(Response<String>(
        requestOptions: options,
        statusCode: 200,
        data: jsonEncode({
          'plugins': [
            {
              'id': 'shared_vid',
              'name': '清新常规源 B',
              'version': '1.0.0',
              'type': 'video',
              'lang': 'zh-Hans',
              'nsfw': false,
              'script_url': './safe.js',
            },
          ],
        }),
      ));
      return;
    }
    handler.resolve(Response<String>(
      requestOptions: options,
      statusCode: 200,
      data: scriptCode,
    ));
  }));
  return dio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P0-1: Mobile Settings Content Safety switch double-tap stays in sync & revokes/stops',
      () {
    for (final platform in const [TargetPlatform.android, TargetPlatform.iOS]) {
      for (final size in const [
        Size(390, 844),
        Size(844, 390),
        Size(768, 1024),
      ]) {
        testWidgets(
          'same subpage two taps toggle OFF->ON->OFF, revoke adult badges, and stop playback @ $platform $size',
          (tester) async {
            debugDefaultTargetPlatformOverride = platform;
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;

            final dio = _buildRepoDio();
            final repository =
                _AuthorizingRepoService(dio: dio, storage: MemoryStorage());
            final hub = PluginHubController(
              repositoryService: repository,
              onListCatalogPlugins: repository.listCatalogPlugins,
              onListInstalledPlugins: repository.listInstalledPlugins,
              onResolveStream: (_) async => source,
            );
            await tester.runAsync(() async {
              await hub.loadSavedRepositories();
              await hub.subscribeRepository(_repoAdultA);
            });

            final player = FakePlayer();
            final localPlayer = LocalPlayerController(
              player: player,
              resolveStream: (_) async => source,
              videoCatalog: hub,
            );
            final session =
                TestSyncSessionController(localPlayer: localPlayer);
            addTearDown(() async {
              debugDefaultTargetPlatformOverride = null;
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
              hub.dispose();
              session.dispose();
              localPlayer.dispose();
              repository.dispose();
              dio.close(force: true);
              await player.dispose();
            });

            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceDarkTheme(SessionMode.solo),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    viewPadding: size == const Size(390, 844)
                        ? const EdgeInsets.only(bottom: 48)
                        : EdgeInsets.zero,
                  ),
                  child: HomeHubPage(
                    localPlayer: localPlayer,
                    syncSession: session,
                    deviceId: 'dev_p0_1',
                    pluginHub: hub,
                    videoSurfaceBuilder: (_) => const SizedBox.expand(),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Enter Settings -> Content Safety pushed subpage
            await tester.tap(find.text('设置').last);
            await tester.pumpAndSettle();
            final safetyCat = find.byKey(const ValueKey('settings_cat_safety'));
            await tester.ensureVisible(safetyCat);
            await tester.pumpAndSettle();
            await tester.tap(safetyCat);
            await tester.pumpAndSettle();

            final switchFinder = find.descendant(
              of: find.byKey(const ValueKey('settings_show_nsfw_switch')),
              matching: find.byType(CupertinoSwitch),
            );
            expect(switchFinder, findsOneWidget);
            expect(tester.widget<CupertinoSwitch>(switchFinder).value, isFalse);
            expect(hub.showNsfw, isFalse);

            // Tap 1: OFF -> ON on pushed subpage
            await tester.tap(switchFinder);
            await tester.pumpAndSettle();
            expect(hub.showNsfw, isTrue);
            expect(tester.widget<CupertinoSwitch>(switchFinder).value, isTrue);

            // Start playing authorized adult stream while ON
            await localPlayer.playResolvedMedia(
              const SharedMediaDescriptor(
                pluginId: 'shared_vid',
                repoUrl: _repoAdultA,
                mediaId: 'adult_m1',
                lineIndex: 0,
                epId: 'ep1',
                title: '深夜限定片',
                episodeTitle: '第1集',
              ),
              repository: repository,
            );
            expect(player.state.playing, isTrue);
            final stopsBefore = player.stopCalls;

            // Tap 2 on the SAME subpage: ON -> OFF must revoke AND stop playback!
            await tester.tap(switchFinder);
            await tester.pumpAndSettle();
            expect(hub.showNsfw, isFalse);
            expect(tester.widget<CupertinoSwitch>(switchFinder).value, isFalse);
            expect(player.stopCalls, greaterThan(stopsBefore));
            expect(player.state.playing, isFalse);

            // Verify zero persistence in SharedPreferences
            final prefs = await SharedPreferences.getInstance();
            expect(
              prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
              isEmpty,
            );

            // Pop back and visit Extensions -> zero adult name or 18+ badge
            await tester.pageBack();
            await tester.pumpAndSettle();
            await tester.tap(find.text('扩展').last);
            await tester.pumpAndSettle();
            expect(find.text('深夜成人源 A'), findsNothing);
            expect(find.text('18+'), findsNothing);
          },
        );
      }
    }
  });

  group('P0-2: Adult/external recent history hidden before catalog loads & after unsubscribe',
      () {
    testWidgets(
      'hides unverified external history on cold start and keeps adult history hidden after removeRepository while preserving cross-repo safe same-ID history',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const historyStore = LocalHistoryStore();
        const adultMedia = SharedMediaDescriptor(
          pluginId: 'shared_vid',
          repoUrl: _repoAdultA,
          mediaId: 'm_adult',
          lineIndex: 0,
          epId: 'ep_adult',
          title: '绝密成人历史标题',
          episodeTitle: '第1集',
          startPositionMs: 12000,
        );
        const safeMedia = SharedMediaDescriptor(
          pluginId: 'shared_vid',
          repoUrl: _repoSafeB,
          mediaId: 'm_safe',
          lineIndex: 0,
          epId: 'ep_safe',
          title: '常规跨仓同ID历史标题',
          episodeTitle: '第1集',
          startPositionMs: 18000,
        );
        await historyStore.save(adultMedia);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'cadence_solo_recent_history_v1',
          jsonEncode([
            {'media': adultMedia.toJson(), 'duration_ms': 60000, 'updated_at_ms': 200},
            {'media': safeMedia.toJson(), 'duration_ms': 60000, 'updated_at_ms': 100},
          ]),
        );

        final dio = _buildRepoDio();
        final repository =
            _AuthorizingRepoService(dio: dio, storage: MemoryStorage());
        var catalogReady = false;
        final hub = PluginHubController(
          repositoryService: repository,
          onListCatalogPlugins: () async =>
              catalogReady ? repository.listCatalogPlugins() : const [],
          onListInstalledPlugins: () async =>
              catalogReady ? repository.listInstalledPlugins() : const [],
        );

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          hub.dispose();
          session.dispose();
          localPlayer.dispose();
          repository.dispose();
          dio.close(force: true);
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_p0_2',
              historyStore: historyStore,
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Before catalog loads: unverified external history MUST NOT leak!
        expect(find.text('绝密成人历史标题'), findsNothing);
        expect(find.text('常规跨仓同ID历史标题'), findsNothing);

        // 2. Catalog arrives with both subscribed repos (adult A + safe B)
        catalogReady = true;
        await tester.runAsync(() async {
          await hub.loadSavedRepositories();
          await hub.subscribeRepository(_repoAdultA);
          await hub.subscribeRepository(_repoSafeB);
        });
        await tester.pumpAndSettle();

        // showNsfw == false -> safe B visible, adult A hidden
        expect(find.text('绝密成人历史标题'), findsNothing);
        expect(find.text('常规跨仓同ID历史标题'), findsOneWidget);

        // Toggle ON -> adult A appears; toggle OFF -> adult A disappears
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(find.text('绝密成人历史标题'), findsOneWidget);
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.text('绝密成人历史标题'), findsNothing);

        // 3. Unsubscribe adult repo A -> adult history MUST STAY HIDDEN, safe B stays visible!
        await tester.runAsync(() => hub.removeRepository(_repoAdultA));
        await tester.pumpAndSettle();
        expect(hub.showNsfw, isFalse);
        expect(find.text('绝密成人历史标题'), findsNothing);
        expect(find.text('常规跨仓同ID历史标题'), findsOneWidget);
      },
    );
  });

  group('P1-1: Open Extension Updates dialog scrubs revoked adult entry & Apply button immediately',
      () {
    for (final size in const [Size(390, 800), Size(1280, 800)]) {
      testWidgets(
        'revoking showNsfw while updates dialog is open hides adult title & Apply All @ $size',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          const adultCurrent = PluginManifest(
            id: 'adult_upd',
            name: '深夜限定更新源',
            version: '1.0.0',
            type: 'video',
            repoUrl: _repoAdultA,
            nsfw: true,
          );
          const adultLatest = PluginManifest(
            id: 'adult_upd',
            name: '深夜限定更新源',
            version: '2.0.0',
            type: 'video',
            repoUrl: _repoAdultA,
            nsfw: true,
          );

          final hub = PluginHubController(
            onCheckUpdates: (_) async => const PluginUpdateCheckResult(
              updates: [
                PluginUpdateItem(
                  repoUrl: _repoAdultA,
                  current: adultCurrent,
                  latest: adultLatest,
                ),
              ],
            ),
            onApplyUpdates: (u) async => u.latest,
          );
          addTearDown(hub.dispose);
          hub.showNsfw = true;

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('plugin_check_updates_btn')));
          await tester.pumpAndSettle();
          expect(find.text('深夜限定更新源'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('plugin_apply_updates_btn')),
            findsOneWidget,
          );

          // Revoke NSFW while dialog remains open
          hub.showNsfw = false;
          await tester.pumpAndSettle();

          expect(hub.availableUpdates, isEmpty);
          expect(find.text('深夜限定更新源'), findsNothing);
          expect(
            find.byKey(const ValueKey('plugin_apply_updates_btn')),
            findsNothing,
          );
          expect(find.text('所有扩展均为最新版本'), findsOneWidget);
        },
      );
    }
  });

  group('P1-2 & P1-3: Fullscreen failure recovery & external OS fullscreen exit sync',
      () {
    const chromeChannel = MethodChannel('cadence/window_chrome');
    const mediaKitChannel = MethodChannel('com.alexmercerind/media_kit_video');

    testWidgets(
      'P1-2: enter failure, exit failure, and chrome setFullscreenFlag failure never desync title bar or poison queue',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var failEnter = true;
        var failExit = false;
        var failChromeFlag = false;
        var nativeFullscreen = false;
        final mediaCalls = <String>[];

        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          mediaCalls.add(call.method);
          if (call.method == 'Utils.EnterNativeFullscreen') {
            if (failEnter) {
              throw PlatformException(code: 'enter_failed');
            }
            nativeFullscreen = true;
          } else if (call.method == 'Utils.ExitNativeFullscreen') {
            if (failExit) {
              throw PlatformException(code: 'exit_failed');
            }
            nativeFullscreen = false;
          }
          return null;
        });
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          if (call.method == 'setFullscreenFlag' && failChromeFlag) {
            throw PlatformException(code: 'chrome_flag_failed');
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

        final bar = find.byKey(const ValueKey('desktop_title_bar'));
        expect(bar, findsOneWidget);

        // 1. Enter fails -> native=false, adapter=false, chrome=false, title bar stays visible
        await adapter.enterFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(adapter.isFullscreen, isFalse);
        expect(chrome.isFullscreen, isFalse);
        expect(bar, findsOneWidget);

        // 2. Subsequent enter succeeds
        failEnter = false;
        await adapter.enterFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isTrue);
        expect(adapter.isFullscreen, isTrue);
        expect(chrome.isFullscreen, isTrue);
        expect(bar, findsNothing);

        // 3. Exit fails -> native=true, adapter=true, chrome=true, title bar stays hidden
        failExit = true;
        await adapter.exitFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isTrue);
        expect(adapter.isFullscreen, isTrue);
        expect(chrome.isFullscreen, isTrue);
        expect(bar, findsNothing);

        // 4. Subsequent exit succeeds -> title bar restored
        failExit = false;
        await adapter.exitFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(adapter.isFullscreen, isFalse);
        expect(chrome.isFullscreen, isFalse);
        expect(bar, findsOneWidget);

        // 5. setFullscreenFlag failure on enter -> rolls back cleanly and never poisons subsequent exit/enter
        failChromeFlag = true;
        await adapter.enterFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isFalse);
        expect(adapter.isFullscreen, isFalse);
        expect(chrome.isFullscreen, isFalse);
        expect(bar, findsOneWidget);

        failChromeFlag = false;
        await adapter.exitFullscreen();
        await adapter.enterFullscreen();
        await tester.pump();
        expect(nativeFullscreen, isTrue);
        expect(adapter.isFullscreen, isTrue);
        expect(chrome.isFullscreen, isTrue);
        expect(bar, findsNothing);
      },
    );

    testWidgets(
      'P1-3: external OS fullscreen exit syncs WatchPage & adapter so next F enters fullscreen again',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final mediaCalls = <String>[];
        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          mediaCalls.add(call.method);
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
              deviceId: 'dev_p1_3',
              fullscreenAdapter: adapter,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bar = find.byKey(const ValueKey('desktop_title_bar'));
        expect(bar, findsOneWidget);

        // Press F to enter fullscreen
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        expect(mediaCalls, ['Utils.EnterNativeFullscreen']);
        expect(adapter.isFullscreen, isTrue);
        expect(bar, findsNothing);

        // Simulate native OS exiting fullscreen externally
        final response = await messenger.handlePlatformMessage(
          chromeChannel.name,
          chromeChannel.codec.encodeMethodCall(
            const MethodCall('windowStateChanged', {
              'isMaximized': false,
              'isFullscreen': false,
            }),
          ),
          null,
        );
        chromeChannel.codec.decodeEnvelope(response!);
        await tester.pumpAndSettle();

        // Title bar restored AND adapter synced to false
        expect(bar, findsOneWidget);
        expect(adapter.isFullscreen, isFalse);

        // Next F press MUST trigger a second EnterNativeFullscreen (not ExitNativeFullscreen!)
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        expect(
          mediaCalls,
          ['Utils.EnterNativeFullscreen', 'Utils.EnterNativeFullscreen'],
        );
        expect(adapter.isFullscreen, isTrue);
        expect(bar, findsNothing);
      },
    );
  });

  group('P1-5: Narrow-screen pushed ExtensionDetailsPage auto-pops on revocation while root page keeps fallback',
      () {
    testWidgets(
      'pushed ExtensionDetailsPage pops automatically on showNsfw=false and repo removal @ 390x844',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final dio = _buildRepoDio();
        final repository =
            _AuthorizingRepoService(dio: dio, storage: MemoryStorage());
        final hub = PluginHubController(
          repositoryService: repository,
          onListCatalogPlugins: repository.listCatalogPlugins,
          onListInstalledPlugins: repository.listInstalledPlugins,
        );
        await tester.runAsync(() async {
          await hub.loadSavedRepositories();
          await hub.subscribeRepository(_repoAdultA);
        });
        hub.showNsfw = true;
        addTearDown(() {
          hub.dispose();
          repository.dispose();
          dio.close(force: true);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: PluginHubPanel(
                pluginHub: hub,
                onPlayEpisode: (_, __) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Extensions Library -> tap adult entry -> pushes ExtensionDetailsPage
        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('深夜成人源 A'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_page')),
          findsOneWidget,
        );

        // Turn showNsfw OFF -> detail route MUST auto-pop cleanly!
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_page')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsNothing,
        );
        expect(find.text('深夜成人源 A'), findsNothing);
        expect(find.byKey(const ValueKey('plugin_hub_panel')), findsOneWidget);

        // Re-enable, open detail again, then remove repository -> MUST auto-pop too!
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        await tester.tap(find.text('深夜成人源 A'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_page')),
          findsOneWidget,
        );

        await tester.runAsync(() => hub.removeRepository(_repoAdultA));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_page')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('plugin_hub_panel')), findsOneWidget);
      },
    );

    testWidgets(
      'root-mounted ExtensionDetailsPage preserves hidden notice fallback without crashing',
      (tester) async {
        const adult = PluginManifest(
          id: 'root_adult',
          name: '根页成人扩展',
          version: '1.0.0',
          type: 'video',
          repoUrl: _repoAdultA,
          nsfw: true,
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => const [adult],
          onListInstalledPlugins: () async => const [adult],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: ExtensionDetailsPage(
              plugin: adult,
              pluginHub: hub,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('根页成人扩展'), findsWidgets);

        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.text('根页成人扩展'), findsNothing);
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsOneWidget,
        );
      },
    );
  });
}
