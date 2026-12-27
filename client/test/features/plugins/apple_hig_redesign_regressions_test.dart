import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/platform/desktop_window_chrome_controller.dart';
import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show CadenceApp;
import 'package:cadence_client/theme/cadence_theme.dart';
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

const _repoOfficial = 'https://extensions.cadence.test/index.v2.json';

class _TestVideoRepoService extends PluginRepositoryService {
  _TestVideoRepoService({super.dio, super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    await checkPlaybackAuthorization(descriptor);
    return source;
  }
}

PluginManifest _safeSource() => const PluginManifest(
      id: 'ext.zh.safe_vod',
      name: '清风影视',
      version: '1.2.0',
      type: 'video',
      repoUrl: _repoOfficial,
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: false,
      capabilities: ['popular', 'latest', 'search', 'detail', 'streams'],
    );

PluginManifest _adultSource() => const PluginManifest(
      id: 'ext.ja.adult_vod',
      name: '深夜限定源',
      version: '1.0.0',
      type: 'video',
      repoUrl: _repoOfficial,
      schemaVersion: 2,
      lang: 'ja',
      nsfw: true,
      contentWarning: 'nsfw',
      capabilities: ['popular', 'search', 'detail', 'streams'],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('4 Extensions UX Issues — Complete Apple HIG Closure', () {
    testWidgets(
      'Issues 1, 2, 3, 4 on mobile portrait (390x844 & 320x700) and desktop (1280x800)',
      (tester) async {
        for (final size in const [
          Size(390, 844),
          Size(320, 700),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final safe = _safeSource();
          final adult = _adultSource();
          final catalog = [safe, adult];
          final installed = <PluginManifest>[safe, adult];

          final hub = PluginHubController(
            onListCatalogPlugins: () async => catalog,
            onListInstalledPlugins: () async => installed,
            onListRepoMetadata: () async => [
              const RepoMetadata(
                repoUrl: _repoOfficial,
                id: 'official',
                name: '官方扩展库',
                pluginCount: 2,
              ),
            ],
            onCheckUpdates: (_) async => const PluginUpdateCheckResult(),
          );
          await hub.loadSavedRepositories();

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('hig_ext_issues_$size'),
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
          expect(tester.takeException(), isNull, reason: 'size=$size');

          // Issue 1: Zero local-import UI entry
          expect(
            find.byKey(const ValueKey('plugin_open_local_import_btn')),
            findsNothing,
            reason: 'size=$size',
          );
          expect(find.textContaining('导入本地'), findsNothing, reason: 'size=$size');

          // Issue 3: Unified cross-media labels「内容源 | 扩展库」and zero「图源」「片源」
          expect(find.byKey(const ValueKey('plugin_tab_sources')), findsOneWidget);
          expect(find.text('内容源'), findsOneWidget);
          expect(find.byKey(const ValueKey('plugin_tab_extensions')), findsOneWidget);
          expect(find.text('扩展库'), findsOneWidget);
          expect(find.textContaining('图源'), findsNothing, reason: 'size=$size');
          expect(find.textContaining('片源'), findsNothing, reason: 'size=$size');

          // Issue 2: `+` (plugin_open_subscribe_btn) is strictly rightmost on the
          // SAME row as the title (zero dangling 3rd row) and repos uses bookmarks_outlined
          final titleRect = tester.getRect(find.text('扩展').first);
          final reposFinder = find.byKey(const ValueKey('plugin_open_repos_btn'));
          final updatesFinder =
              find.byKey(const ValueKey('plugin_check_updates_btn'));
          final addBtnFinder =
              find.byKey(const ValueKey('plugin_open_subscribe_btn'));
          final segRect = tester.getRect(
            find.byKey(const ValueKey('plugin_hub_section_segmented')),
          );

          final reposRect = tester.getRect(reposFinder);
          final updatesRect = tester.getRect(updatesFinder);
          final addBtnRect = tester.getRect(addBtnFinder);

          expect(
            addBtnRect.right,
            greaterThan(updatesRect.right),
            reason: '+ button must be rightmost on $size',
          );
          expect(
            updatesRect.right,
            greaterThan(reposRect.right),
            reason: 'check updates must be right of repos on $size',
          );
          expect(
            (addBtnRect.center.dy - titleRect.center.dy).abs(),
            lessThan(24),
            reason: '+ button must share the top title row (no 3rd row) on $size',
          );
          if (size.width < 720) {
            expect(
              addBtnRect.bottom,
              lessThanOrEqualTo(segRect.top + 4),
              reason: 'Mobile + button must stay above segmented control on $size',
            );
          }
          expect(find.byIcon(Icons.bookmarks_outlined), findsOneWidget);
          expect(find.byIcon(Icons.source_outlined), findsNothing);

          // Issue 4: Zero top-bar 18+ toggle or 18+ text on cold start
          expect(
            find.byKey(const ValueKey('sources_show_nsfw_toggle')),
            findsNothing,
          );
          expect(find.text('显示 18+'), findsNothing);
          expect(find.text('18+'), findsNothing);
          expect(find.text('深夜限定源'), findsNothing);

          // Switch to 扩展库 -> still zero top-bar 18+ toggle or adult leakage
          await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('store_show_nsfw_toggle')),
            findsNothing,
          );
          expect(find.text('显示 18+'), findsNothing);
          expect(find.text('18+'), findsNothing);
          expect(find.text('深夜限定源'), findsNothing);
          expect(find.textContaining('图源'), findsNothing);

          // Open ExtensionReposSheet -> zero guoapp local import button
          await tester.tap(reposFinder);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('extension_repos_sheet')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('extension_repos_import_guoapp_btn')),
            findsNothing,
          );
          expect(find.textContaining('导入本地'), findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
          hub.dispose();
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );

    testWidgets(
      'Deep Settings -> Content Safety is the sole 18+ switch: cold-start OFF, zero persistence, instant revoke & playback stop on OFF',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final dio = Dio();
        const scriptCode =
            'globalThis.manifest={id:"ext.ja.adult_vod",name:"深夜限定源",version:"1.0.0",type:"video"};'
            'async function search(){return[];}'
            'async function getDetail(){return{title:"",cover:"",desc:"",lines:[]};}'
            'async function getPlayUrl(){return{url:"https://example.test/a.m3u8",format:"hls"};}';
        dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          final url = options.uri.toString();
          if (url == _repoOfficial) {
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'plugins': [
                  {
                    'id': 'ext.zh.safe_vod',
                    'name': '清风影视',
                    'version': '1.2.0',
                    'type': 'video',
                    'lang': 'zh-Hans',
                    'nsfw': false,
                    'script_url': './safe.js',
                  },
                  {
                    'id': 'ext.ja.adult_vod',
                    'name': '深夜限定源',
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
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: scriptCode,
          ));
        }));

        final repository =
            _TestVideoRepoService(dio: dio, storage: MemoryStorage());
        final hub = PluginHubController(
          repositoryService: repository,
          onListCatalogPlugins: repository.listCatalogPlugins,
          onListInstalledPlugins: repository.listInstalledPlugins,
          onResolveStream: (_) async => source,
        );
        await tester.runAsync(() async {
          await hub.loadSavedRepositories();
          await hub.subscribeRepository(_repoOfficial);
        });

        final player = FakePlayer();
        final localPlayer = LocalPlayerController(
          player: player,
          resolveStream: (_) async => source,
          videoCatalog: hub,
        );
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
              deviceId: 'dev_nsfw_safety',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cold start: showNsfw == false, zero persistence
        expect(hub.showNsfw, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );

        // Open Settings -> top-level sidebar subtitle leaks ZERO "18+"
        await tester.tap(find.text('设置').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('18+'), findsNothing);
        expect(
          find.byKey(const ValueKey('settings_show_nsfw_switch')),
          findsNothing,
        );

        // Enter deep「扩展与内容安全」category -> toggle ON
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        final nsfwSwitch =
            find.byKey(const ValueKey('settings_show_nsfw_switch'));
        expect(nsfwSwitch, findsOneWidget);
        await tester.tap(nsfwSwitch);
        await tester.pumpAndSettle();
        expect(hub.showNsfw, isTrue);
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );

        // Start playback of adult media bound to real repository authorization while 18+ is ON
        await localPlayer.playResolvedMedia(
          const SharedMediaDescriptor(
            pluginId: 'ext.ja.adult_vod',
            repoUrl: _repoOfficial,
            mediaId: 'adult_ep_1',
            lineIndex: 0,
            epId: 'ep1',
            title: '深夜限定片',
            episodeTitle: '第1集',
          ),
          repository: repository,
        );
        expect(player.state.playing, isTrue);
        final stopsBefore = player.stopCalls;

        // Verify Extensions shows adult source when ON, still zero top-bar toggle
        await tester.tap(find.text('扩展').first);
        await tester.pumpAndSettle();
        expect(find.text('深夜限定源'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('sources_show_nsfw_toggle')),
          findsNothing,
        );

        // Turn OFF in deep Settings -> immediate revocation AND playback stops!
        await tester.tap(find.text('设置').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        await tester.tap(nsfwSwitch);
        await tester.pumpAndSettle();

        expect(hub.showNsfw, isFalse);
        expect(player.stopCalls, greaterThan(stopsBefore));
        expect(player.state.playing, isFalse);
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );

        await tester.tap(find.text('扩展').first);
        await tester.pumpAndSettle();
        expect(find.text('深夜限定源'), findsNothing);
        expect(find.text('18+'), findsNothing);
      },
    );
  });

  group('Desktop Frameless Title Bar Mounting & Fullscreen Sync (CadenceApp)', () {
    const chromeChannel = MethodChannel('cadence/window_chrome');
    const mediaKitChannel = MethodChannel('com.alexmercerind/media_kit_video');

    testWidgets(
      'CadenceApp mounts 38dp DesktopWindowFrame on Windows, stops playback on close, and syncs fullscreen without rebuilding Navigator',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        final chromeCalls = <MethodCall>[];
        final mediaKitCalls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(chromeChannel, (call) async {
          chromeCalls.add(call);
          return switch (call.method) {
            'isMaximized' => false,
            'toggleMaximize' => true,
            _ => null,
          };
        });
        messenger.setMockMethodCallHandler(mediaKitChannel, (call) async {
          mediaKitCalls.add(call.method);
          return null;
        });

        final player = FakePlayer(playing: true);
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'schemaVersion': 2,
                'repo': {'id': 'official', 'name': 'Cadence'},
                'plugins': const [],
              }),
            ),
          );
        }));

        addTearDown(() async {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          messenger.setMockMethodCallHandler(chromeChannel, null);
          messenger.setMockMethodCallHandler(mediaKitChannel, null);
          dio.close(force: true);
        });

        await tester.pumpWidget(
          CadenceApp(
            enableDefaultRepoSeeding: true,
            player: player,
            pluginRepository: PluginRepositoryService(
              dio: dio,
              storage: MemoryStorage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify official full-catalog repo seeded with 0 scripts installed
        final home = tester.widget<HomeHubPage>(find.byType(HomeHubPage));
        expect(
          home.pluginHub!.repositories.map((r) => r.repoUrl),
          unorderedEquals(DefaultExtensionRepos.urls),
        );
        expect(home.pluginHub!.repositories, hasLength(1));
        expect(
          home.pluginHub!
              .metadataForRepo(DefaultExtensionRepos.fullCatalogUrl)
              .displayName,
          'Cadence 官方扩展仓',
        );
        expect(home.pluginHub!.installedPlugins, isEmpty);
        expect(home.pluginHub!.showNsfw, isFalse);

        // Verify 38dp desktop frameless title bar mounted
        final bar = find.byKey(const ValueKey('desktop_title_bar'));
        expect(find.byKey(const ValueKey('desktop_window_frame')), findsOneWidget);
        expect(tester.getSize(bar), const Size(1280, 38));
        expect(
          find.byKey(const ValueKey('desktop_window_minimize_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_window_maximize_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_window_close_btn')),
          findsOneWidget,
        );

        // Fullscreen adapter hides/restores title bar without rebuilding Navigator
        final navState = tester.state(find.byType(Navigator));
        final adapter = MediaKitFullscreenAdapter();
        await adapter.enterFullscreen();
        await tester.pump();
        expect(bar, findsNothing);
        expect(DesktopWindowChromeController.shared.isFullscreen, isTrue);
        expect(tester.state(find.byType(Navigator)), same(navState));
        expect(
          chromeCalls.any(
            (c) =>
                c.method == 'setFullscreenFlag' &&
                (c.arguments as Map)['fullscreen'] == true,
          ),
          isTrue,
        );

        await adapter.exitFullscreen();
        await tester.pump();
        expect(bar, findsOneWidget);
        expect(DesktopWindowChromeController.shared.isFullscreen, isFalse);
        expect(tester.state(find.byType(Navigator)), same(navState));
        expect(
          mediaKitCalls,
          ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen'],
        );

        // Close button stops playback cleanly BEFORE invoking native close
        final stopsBefore = player.stopCalls;
        await tester.tap(find.byKey(const ValueKey('desktop_window_close_btn')));
        await tester.pumpAndSettle();
        expect(player.stopCalls, greaterThan(stopsBefore));
        expect(chromeCalls.last.method, 'close');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'CadenceApp renders zero desktop title bar on Android',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          CadenceApp(
            enableDefaultRepoSeeding: false,
            player: FakePlayer(),
            pluginRepository: PluginRepositoryService(storage: MemoryStorage()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('desktop_window_frame')), findsNothing);
        expect(find.byKey(const ValueKey('desktop_title_bar')), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  group('4 Viewports + 48dp Android Nav Bar + 0x0/10x10 Warm-up + Light & OLED Dark', () {
    final viewports = <({
      String name,
      Size size,
      double viewPaddingBottom,
      double paddingBottom,
    })>[
      (
        name: 'mobile_portrait_48dp_pad48',
        size: const Size(390, 844),
        viewPaddingBottom: 48,
        paddingBottom: 48,
      ),
      (
        name: 'mobile_portrait_48dp_pad0',
        size: const Size(390, 844),
        viewPaddingBottom: 48,
        paddingBottom: 0,
      ),
      (
        name: 'mobile_landscape',
        size: const Size(844, 390),
        viewPaddingBottom: 0,
        paddingBottom: 0,
      ),
      (
        name: 'tablet',
        size: const Size(768, 1024),
        viewPaddingBottom: 0,
        paddingBottom: 0,
      ),
      (
        name: 'desktop_wide',
        size: const Size(1280, 800),
        viewPaddingBottom: 0,
        paddingBottom: 0,
      ),
    ];

    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final vp in viewports) {
        testWidgets(
          '0x0 & 10x10 warm-up recover cleanly across all 4 tabs @ ${vp.name} ($brightness)',
          (tester) async {
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final hub = PluginHubController(
              onListCatalogPlugins: () async => [_safeSource()],
              onListInstalledPlugins: () async => [_safeSource()],
            );
            await hub.loadSavedRepositories();
            final player = FakePlayer();
            final localPlayer = createTestLocalPlayer(player: player);
            final session = TestSyncSessionController(localPlayer: localPlayer);
            final themeCtrl = CadenceThemeController(
              initialMode: brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light,
            );
            addTearDown(() async {
              themeCtrl.dispose();
              hub.dispose();
              session.dispose();
              localPlayer.dispose();
              await player.dispose();
            });

            Widget buildAt(Size size, {double vpBottom = 0, double pBottom = 0}) {
              return MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: themeCtrl.themeMode,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    viewPadding: EdgeInsets.only(bottom: vpBottom),
                    padding: EdgeInsets.only(bottom: pBottom),
                  ),
                  child: HomeHubPage(
                    localPlayer: localPlayer,
                    syncSession: session,
                    deviceId: 'dev_hig_${vp.name}',
                    pluginHub: hub,
                    themeController: themeCtrl,
                    videoSurfaceBuilder: (_) => const SizedBox.expand(),
                  ),
                ),
              );
            }

            // Warm-up frames: 0x0 and 10x10 produce zero layout exceptions
            for (final warmup in const [Size.zero, Size(10, 10)]) {
              tester.view.physicalSize = warmup;
              await tester.pumpWidget(buildAt(warmup));
              await tester.pump();
              expect(
                tester.takeException(),
                isNull,
                reason: 'warmup=$warmup @ ${vp.name} ($brightness)',
              );
            }

            // Recover to target viewport
            tester.view.physicalSize = vp.size;
            await tester.pumpWidget(
              buildAt(
                vp.size,
                vpBottom: vp.viewPaddingBottom,
                pBottom: vp.paddingBottom,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // Verify Apple HIG Light (#F2F2F7) / OLED Dark (#000000) surface
            final surfaceColor = Theme.of(
              tester.element(find.byType(HomeHubPage)),
            ).colorScheme.surface;
            expect(
              surfaceColor,
              brightness == Brightness.dark
                  ? const Color(0xFF000000)
                  : const Color(0xFFF2F2F7),
            );

            // Verify 48dp Android 3-button nav clearance on mobile portrait
            if (vp.viewPaddingBottom > 0) {
              final navBarRect = tester.getRect(find.byType(NavigationBar));
              expect(
                navBarRect.bottom,
                lessThanOrEqualTo(vp.size.height - vp.viewPaddingBottom),
                reason: 'NavigationBar must clear 48dp Android nav @ ${vp.name}',
              );
            }

            // Visit all 4 primary tabs cleanly
            for (final tab in const ['房间', '扩展', '设置', '发现']) {
              await tester.tap(find.text(tab).last);
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: 'tab=$tab @ ${vp.name} ($brightness)',
              );
            }
          },
        );
      }
    }
  });
}
