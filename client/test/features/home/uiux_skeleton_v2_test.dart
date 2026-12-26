import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';
import '../../fixtures/demo_comic_fixtures.dart';
import '../../fixtures/comic_demo_fixture.dart';

class _FailingListWritePrefs extends Fake implements SharedPreferences {
  final Map<String, Object> _store = <String, Object>{};
  bool failSetStringList = false;

  @override
  String? getString(String key) => _store[key] as String?;

  @override
  List<String>? getStringList(String key) =>
      (_store[key] as List<String>?)?.toList();

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    if (failSetStringList) return false;
    _store[key] = List<String>.from(value);
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _store.remove(key);
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Cadence UI/UX Skeleton v2 regressions', () {
    testWidgets(
        'Navigation uses「扩展」across desktop & mobile with zero「片源」copy leakage',
        (tester) async {
      for (final size in const [Size(1280, 800), Size(390, 844)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            darkTheme: buildCadenceDarkTheme(SessionMode.solo),
            themeMode: themeCtrl.themeMode,
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_v2_nav',
              themeController: themeCtrl,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('片源'), findsNothing, reason: 'size=$size');
        expect(find.text('扩展'), findsWidgets, reason: 'size=$size');

        for (final tab in const ['发现', '房间', '扩展', '设置']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Exception on $tab @ $size',
          );
          expect(
            find.textContaining('片源'),
            findsNothing,
            reason: 'Residual 片源 copy on $tab @ $size',
          );
        }

        // Also verify Extensions -> 扩展 & 全局搜索 have zero 片源 copy
        await tester.tap(find.text('扩展').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();
        expect(find.textContaining('片源'), findsNothing, reason: 'size=$size');
        await tester
            .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('片源'), findsNothing, reason: 'size=$size');

        await tester.pumpWidget(const SizedBox());
        themeCtrl.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets(
        'Desktop wide NavigationRail expands/collapses cleanly and pins a single global theme control in the rail',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);
      addTearDown(() async {
        themeCtrl.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeCtrl,
          builder: (context, _) => MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            darkTheme: buildCadenceDarkTheme(SessionMode.solo),
            themeMode: themeCtrl.themeMode,
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_v2_rail',
              themeController: themeCtrl,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default wide desktop rail is expanded with pinned single theme button
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.extended, isTrue);
      expect(
        find.byKey(const ValueKey('home_theme_toggle_btn')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byKey(const ValueKey('home_theme_toggle_btn')),
        ),
        findsOneWidget,
      );

      // Theme toggle button stays unique across all 4 tabs and switches theme live
      for (final tab in const ['房间', '扩展', '设置', '发现']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('home_theme_toggle_btn')),
          findsOneWidget,
        );
      }

      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeCtrl.themeMode, ThemeMode.system);

      // Collapse and re-expand desktop rail without exceptions
      await tester.tap(find.byKey(const ValueKey('home_rail_expand_btn')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isFalse,
      );
      expect(
        find.byKey(const ValueKey('home_theme_toggle_btn')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('home_rail_expand_btn')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Discover display options sheet switches grid density, persists to SharedPreferences, and syncs bidirectionally with Settings',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localCatalog: demoCatalog,
            pluginHub: await demoVideoHub(),
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_v2_density',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder =
          find.byKey(const ValueKey('home_catalog_card_bbb_demo'));
      final comfortableWidth = tester.getSize(cardFinder).width;

      // Open Discover Display Options -> switch to 紧凑 (compact -> more cols -> narrower card)
      await tester.tap(find.byKey(const ValueKey('home_display_options_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home_display_options_sheet')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('home_density_option_compact')));
      await tester.pumpAndSettle();

      // Dismiss sheet
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      final compactWidth = tester.getSize(cardFinder).width;
      expect(compactWidth, lessThan(comfortableWidth));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_grid_density_v1'), 'compact');

      // Switch to Settings -> verify SegmentedButton reflects compact -> change to spacious
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('设置'),
        ),
      );
      await tester.pumpAndSettle();

      final settingsSeg = tester.widget<SegmentedButton<CadenceGridDensity>>(
        find.byKey(const ValueKey('settings_grid_density_segmented')),
      );
      expect(settingsSeg.selected, {CadenceGridDensity.compact});

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('settings_grid_density_segmented')),
          matching: find.text('宽松'),
        ),
      );
      await tester.pumpAndSettle();
      expect(prefs.getString('cadence_grid_density_v1'), 'spacious');

      // Return to Discover -> verify card is now wider than comfortable
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('发现'),
        ),
      );
      await tester.pumpAndSettle();
      final spaciousWidth = tester.getSize(cardFinder).width;
      expect(spaciousWidth, greaterThan(comfortableWidth));
    });

    testWidgets(
        'Extensions tab supports cross-media aggregated search (video + comic) and opens ComicDetailPage cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final comicHub = ComicHubController(initialComics: demoComics);
      final externalVideoQueries = <String>[];
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'ext_vid') {
            externalVideoQueries.add(keyword);
            return const [
              MediaSearchItem(
                mediaId: 'ext_m1',
                title: '扩展影视样例',
                cover: '',
                remark: '4K',
              ),
            ];
          }
          if (plugin.id == 'mock_comic_demo') {
            return const [
              MediaSearchItem(
                mediaId: 'river',
                title: '沿河',
                cover: '',
                remark: '更新至 2 话',
              ),
            ];
          }
          return const [];
        },
      );
      await pluginHub.importLocalPlugin(
        name: '测试视频扩展',
        id: 'ext_vid',
        code:
            "globalThis.manifest = { id: 'ext_vid', name: '测试视频扩展', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      await pluginHub.importLocalPlugin(
        name: '离线漫画演示源',
        id: 'mock_comic_demo',
        code:
            "globalThis.manifest = { id: 'mock_comic_demo', name: '离线漫画演示源', version: '1.0.0', type: 'comic' };\n"
            'async function search(){} async function getDetail(){} async function getChapterPages(){}',
      );
      addTearDown(() async {
        pluginHub.dispose();
        comicHub.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_v2_ext_search',
            pluginHub: pluginHub,
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to「扩展」-> open Global Search
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('扩展'),
        ),
      );
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();

      // Search comic title「沿河」-> renders video & comic extension carousels & opens ComicDetailPage
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('global_search_card_local://custom::ext_vid::ext_m1'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ComicDetailPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'All 4 viewport sizes (1280x800, 390x844, 844x390, 320x700) in Light & Dark render zero overflow and Display Options sheet clears Android 48dp nav bar',
        (tester) async {
      for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
        for (final size in const [
          Size(1280, 800),
          Size(390, 844),
          Size(844, 390),
          Size(320, 700),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          if (size == const Size(390, 844)) {
            tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 48);
            tester.view.padding = const FakeViewPadding(top: 32, bottom: 0);
          } else {
            tester.view.resetViewPadding();
            tester.view.resetPadding();
          }

          final player = FakePlayer();
          final localPlayer = createTestLocalPlayer(player: player);
          final session = TestSyncSessionController(localPlayer: localPlayer);
          final themeCtrl = CadenceThemeController(initialMode: themeMode);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeMode,
              home: HomeHubPage(
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'dev_v2_matrix',
                themeController: themeCtrl,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Initial overflow @ $size ($themeMode)',
          );

          for (final tab in const ['房间', '扩展', '设置', '发现']) {
            await tester.tap(find.text(tab).last);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on $tab @ $size ($themeMode)',
            );
          }

          if (size == const Size(390, 844)) {
            await tester.tap(
              find.byKey(const ValueKey('home_display_options_btn')),
            );
            await tester.pumpAndSettle();
            final densityRect = tester.getRect(
              find.byKey(const ValueKey('home_grid_density_segmented')),
            );
            expect(
              densityRect.bottom,
              lessThanOrEqualTo(size.height - 48),
              reason: 'Display sheet must clear Android 48dp nav bar',
            );
            await tester.tapAt(const Offset(10, 10));
            await tester.pumpAndSettle();
          }

          await tester.pumpWidget(const SizedBox());
          themeCtrl.dispose();
          session.dispose();
          localPlayer.dispose();
          await player.dispose();
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });
  });

  group('UI/UX v2 independent review P1 regressions (all 5 items)', () {
    setUpAll(buildQuickJs);

    Future<void> settleQuickJsSearch(
      WidgetTester tester,
      ComicHubController hub,
    ) async {
      for (var i = 0; i < 60 && hub.isSearching; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets(
        'P1-1: delayed remote comic hit renders after empty video search, works with empty local shelf, and comic-only mode does not report no enabled extensions',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comicGate = Completer<List<MediaSearchItem>>();
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'remote_comic_ext') {
            return comicGate.future;
          }
          return const [];
        },
      );
      await installDemoVideo(pluginHub);
      await pluginHub.importLocalPlugin(
        name: '远端漫画扩展',
        id: 'remote_comic_ext',
        code:
            "globalThis.manifest = { id: 'remote_comic_ext', name: '远端漫画扩展', version: '1.0.0', type: 'comic' };\n"
            'async function search(){} async function getDetail(){} async function getChapterPages(){}',
      );

      final comicHub = ComicHubController(initialComics: const []);
      addTearDown(() {
        comicHub.dispose();
        pluginHub.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              comicHub: comicHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星夜',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Video already returned empty, comic is still in-flight -> progress bar visible
      expect(
        find.byKey(const ValueKey('global_search_progress_bar')),
        findsOneWidget,
      );

      // Delayed remote comic resolves -> immediately renders hit
      comicGate.complete(
        const [
          MediaSearchItem(
            mediaId: 'star_train',
            title: '星夜列车',
            cover: '',
            remark: '连载中',
          ),
        ],
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::remote_comic_ext::star_train',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('星夜列车'), findsOneWidget);

      // Disable all video extensions leaving ONLY the comic extension enabled ->
      // MUST NOT show「暂无已启用的扩展」or「暂无已启用的图源」
      await pluginHub.setPluginEnabled(
        demoVideo,
        false,
      );
      await tester.pumpAndSettle();
      expect(find.text('暂无已启用的扩展'), findsNothing);
      expect(find.text('暂无已启用的图源'), findsNothing);
      expect(find.text('星夜列车'), findsOneWidget);
    });

    testWidgets(
        'P1-2a: unsubscribing comic repo while update check is pending invalidates stale comic search hits cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const repoUrl = 'https://comics.cadence.test/index.json';
      const scriptUrl = 'https://comics.cadence.test/star.js';
      const starScript = '''
globalThis.manifest = { id: 'star_comic', name: '星夜漫画源', version: '1.0.0', type: 'comic' };
globalThis.search = async (q) => {
  return [{ mediaId: 'star_01', title: '星夜列车', cover: '', remark: '连载中' }];
};
globalThis.getDetail = async (id) => {
  return { title: '星夜列车', cover: '', desc: '', chapters: [{ chapter_id: 'c1', title: '第1话', index: 0 }] };
};
globalThis.getChapterPages = async (c) => ({ pages: [] });
''';

      Completer<void>? updateGate;
      var indexCalls = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final url = options.uri.toString();
            if (url == repoUrl) {
              indexCalls++;
              final gate = updateGate;
              if (indexCalls == 2 && gate != null) {
                await gate.future;
              }
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'plugins': [
                      {
                        'id': 'star_comic',
                        'name': '星夜漫画源',
                        'version': indexCalls >= 2 ? '2.0.0' : '1.0.0',
                        'type': 'comic',
                        'script_url': './star.js',
                      },
                    ],
                  }),
                ),
              );
              return;
            }
            if (url == scriptUrl) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: starScript,
                ),
              );
              return;
            }
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 404,
                data: 'not found',
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final repo = PluginRepositoryService(dio: dio, storage: storage);
      final pluginHub = createPluginHub(repo);
      final localComic = createLocalComic(repo);
      final comicHub = createComicHub(repo, localComic);
      addTearDown(() {
        comicHub.dispose();
        localComic.dispose();
        pluginHub.dispose();
        repo.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await pluginHub.subscribeRepository(repoUrl);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              comicHub: comicHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search in Global Search -> finds 星夜列车
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星夜',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      for (var i = 0; i < 60 && find.text('星夜列车').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('星夜列车'), findsOneWidget);

      // Go back -> start update check (suspended) -> unsubscribe repo
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        updateGate = Completer<void>();
        final updateFuture = pluginHub.checkForUpdates();
        // Yield so checkForUpdates() reaches the suspended index request.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await pluginHub.removeRepository(repoUrl);
        updateGate!.complete();
        await updateFuture;
      });
      await restoreComicLibrary(comicHub, localComic.store, repo);
      await tester.pumpAndSettle();

      // Re-open Global Search -> stale hit MUST be 0
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星夜',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('星夜列车'), findsNothing);
      expect(
        find.byKey(
          const ValueKey('global_search_card_$repoUrl::star_comic::star_01'),
        ),
        findsNothing,
      );
    });

    testWidgets(
        'P1-2b: removing local comic, disabling comic with failing SharedPreferences write, and disabling favorited comic source all exclude hits from Extensions while keeping user Favorites',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefsStore = _FailingListWritePrefs();

      final storage = MemoryStorage();
      final repo = PluginRepositoryService(storage: storage);
      final pluginHub = PluginHubController(
        repositoryService: repo,
        prefsProvider: () async => prefsStore,
        onPluginToggle: (plugin, enabled) =>
            repo.setPluginEnabled(plugin.id, enabled),
        onUnsubscribeRepo: repo.unsubscribe,
        onImportLocalPlugin: ({required id, required name, required code}) =>
            repo.importComicDemo(),
        onRemoveLocalPlugin: (plugin) => repo.removeLocalPlugin(plugin.id),
      );
      late final localComic = createLocalComic(repo);
      late final comicHub = createComicHub(repo, localComic);
      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      late final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
      );

      await tester.runAsync(() async {
        await pluginHub.importLocalPlugin(
          id: 'mock_comic_demo',
          name: '离线漫画演示源',
          code: comicDemoSource,
        );
        // Initialize LocalComicStore in the same async zone as restoreComicLibrary.
        final riverMedia = ComicMedia(
          book: (
            pluginId: 'mock_comic_demo',
            repoUrl: 'local://custom',
            mediaId: 'river',
          ),
          position: ComicPosition('river:1', 0),
          title: '沿河',
        );
        await localComic.store.cacheBook(riverMedia, {'river:1': '第一话'});
        await localComic.store.setFavorite(riverMedia, true);
        await restoreComicLibrary(comicHub, localComic.store, repo);
      });
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        comicHub.dispose();
        localComic.dispose();
        pluginHub.dispose();
        repo.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_p1_2b',
            pluginHub: pluginHub,
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Extensions -> Global Search -> search「沿河」-> hit visible
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('扩展'),
        ),
      );
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      for (var i = 0;
          i < 60 &&
              find
                  .byKey(const ValueKey(
                    'global_search_card_local://custom::mock_comic_demo::river',
                  ))
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsOneWidget,
      );

      // 1) Disable local comic extension while SharedPreferences.setStringList returns false
      prefsStore.failSetStringList = true;
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin_switch_local://custom_mock_comic_demo')),
      );
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      prefsStore.failSetStringList = false;

      // Return to Global Search -> even though 'river' is favorited, disabled source MUST NOT appear
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // User's favorite in 发现 -> 收藏 MUST still be preserved!
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('发现'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('home_discovery_favorites_segment')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_shelf_card_river')), findsOneWidget);

      // 2) Re-enable, search again, then remove local comic extension directly -> hit cleared immediately
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('扩展'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await pluginHub.setPluginEnabled(
          pluginHub.localPlugins.single.manifest,
          true,
        );
      });
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      for (var i = 0;
          i < 60 &&
              find
                  .byKey(const ValueKey(
                    'global_search_card_local://custom::mock_comic_demo::river',
                  ))
                  .evaluate()
                  .isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await pluginHub.removeLocalPlugin('mock_comic_demo');
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsNothing,
      );
    });

    testWidgets(
        'P1-3: comic extension failure merges into partial_search_failure_banner alongside healthy video & comic hits without leaking raw script errors',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var mode = 0; // 0: broken fails; 1: healthy hits + broken fails; 2: both healthy
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == demoVideo.id &&
              plugin.repoUrl == demoVideo.repoUrl) {
            return const [
              MediaSearchItem(
                mediaId: 'bbb_demo',
                title: 'Big Buck Bunny 开源测试片',
                cover: '',
                remark: '1080P',
              ),
            ];
          }
          if (plugin.id == 'broken_comic') {
            if (mode < 2) {
              throw StateError('请检查漫画扩展授权与网络连接');
            }
            return const [
              MediaSearchItem(
                mediaId: 'broken_recovered',
                title: 'Bunny 恢复番外',
                cover: '',
                remark: '第1话',
              ),
            ];
          }
          if (plugin.id == 'healthy_comic') {
            if (mode == 0) return const [];
            return const [
              MediaSearchItem(
                mediaId: 'bunny_comic',
                title: 'Bunny 番外漫',
                cover: '',
                remark: '第2话',
              ),
            ];
          }
          return const [];
        },
      );
      await installDemoVideo(pluginHub);
      await pluginHub.importLocalPlugin(
        name: '健康漫画源',
        id: 'healthy_comic',
        code:
            "globalThis.manifest = { id: 'healthy_comic', name: '健康漫画源', version: '1.0.0', type: 'comic' };\n"
            'async function search(){} async function getDetail(){} async function getChapterPages(){}',
      );
      await pluginHub.importLocalPlugin(
        name: '故障漫画源',
        id: 'broken_comic',
        code:
            "globalThis.manifest = { id: 'broken_comic', name: '故障漫画源', version: '1.0.0', type: 'comic' };\n"
            'async function search(){} async function getDetail(){} async function getChapterPages(){}',
      );

      final comicHub = ComicHubController(initialComics: const []);
      addTearDown(() {
        comicHub.dispose();
        pluginHub.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              comicHub: comicHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();

      // Scenario A: video hits (Bunny) + comic failure -> sanitized per-source error + retry & video hit preserved
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Bunny',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::broken_comic'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
              'global_search_card_local://custom::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );

      // Scenario B: video hits + healthy comic hits + broken comic fails -> BOTH healthy results visible
      mode = 1;
      await tester.tap(find.byTooltip('立即搜索'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::broken_comic'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
              'global_search_card_local://custom::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::healthy_comic::bunny_comic',
          ),
        ),
        findsOneWidget,
      );

      // Single-source retry after recovery -> broken_comic clears error without touching healthy hits
      mode = 2;
      await tester.tap(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::broken_comic'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::broken_comic'),
        ),
        findsNothing,
      );
      expect(find.text('Bunny 番外漫'), findsOneWidget);
      expect(find.text('Bunny 恢复番外'), findsOneWidget);
    });

    testWidgets(
        'P1-4: two distinct comic extensions returning identical mediaId render both rows with unique composite keys and zero Duplicate keys exception',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final storage = MemoryStorage();
      final repo = PluginRepositoryService(storage: storage);
      final pluginHub = createPluginHub(repo);
      final localComic = createLocalComic(repo);
      final comicHub = createComicHub(repo, localComic);
      addTearDown(() {
        comicHub.dispose();
        localComic.dispose();
        pluginHub.dispose();
        repo.dispose();
      });

      final secondComicSource = comicDemoSource
          .replaceFirst("id: 'mock_comic_demo'", "id: 'mock_comic_demo_alt'")
          .replaceFirst("name: '离线漫画演示源'", "name: '离线漫画演示源 B'");

      await tester.runAsync(() async {
        await pluginHub.importLocalPlugin(
          id: 'mock_comic_demo',
          name: '离线漫画演示源',
          code: comicDemoSource,
        );
        await pluginHub.importLocalPlugin(
          id: 'mock_comic_demo_alt',
          name: '离线漫画演示源 B',
          code: secondComicSource,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              comicHub: comicHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      for (var i = 0;
          i < 60 &&
              (find
                      .byKey(const ValueKey(
                        'global_search_card_local://custom::mock_comic_demo::river',
                      ))
                      .evaluate()
                      .isEmpty ||
                  find
                      .byKey(const ValueKey(
                        'global_search_card_local://custom::mock_comic_demo_alt::river',
                      ))
                      .evaluate()
                      .isEmpty);
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo::river',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::mock_comic_demo_alt::river',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'P1-5: 390x844 bottom NavigationBar clears 48dp Android 3-button nav bar without double-padding under both padding.bottom=0 and padding.bottom=48',
        (tester) async {
      const screenSize = Size(390, 844);
      const navBarClearance = 48.0;
      final safeBottomY = screenSize.height - navBarClearance; // 796.0

      for (final reportedBottomPadding in const [0.0, 48.0]) {
        tester.view.physicalSize = screenSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewPadding = const FakeViewPadding(
          top: 32,
          bottom: navBarClearance,
        );
        tester.view.padding = FakeViewPadding(
          top: 32,
          bottom: reportedBottomPadding,
        );

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_p1_5_$reportedBottomPadding',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'padding.bottom=$reportedBottomPadding',
        );

        final navBarFinder = find.byType(NavigationBar);
        expect(navBarFinder, findsOneWidget);
        final navBarRect = tester.getRect(navBarFinder);
        expect(
          navBarRect.bottom,
          lessThanOrEqualTo(safeBottomY),
          reason: 'NavigationBar bottom must clear 48dp nav bar (padding.bottom=$reportedBottomPadding)',
        );
        // Guard against accidental double-padding (96dp instead of 48dp)
        expect(
          navBarRect.top,
          greaterThanOrEqualTo(safeBottomY - 80.0),
          reason: 'NavigationBar must not double-pad (padding.bottom=$reportedBottomPadding)',
        );

        for (final label in const ['发现', '房间', '扩展', '设置']) {
          final labelFinder = find.descendant(
            of: navBarFinder,
            matching: find.text(label),
          );
          expect(labelFinder, findsOneWidget);
          final labelRect = tester.getRect(labelFinder);
          expect(
            labelRect.bottom,
            lessThanOrEqualTo(safeBottomY),
            reason: 'Label $label occluded (padding.bottom=$reportedBottomPadding)',
          );
        }

        final iconFinders = find.descendant(
          of: navBarFinder,
          matching: find.byType(Icon),
        );
        expect(iconFinders, findsNWidgets(4));
        for (var i = 0; i < 4; i++) {
          final iconRect = tester.getRect(iconFinders.at(i));
          expect(
            iconRect.bottom,
            lessThanOrEqualTo(safeBottomY),
            reason: 'Icon #$i occluded (padding.bottom=$reportedBottomPadding)',
          );
        }

        await tester.pumpWidget(const SizedBox());
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });

    testWidgets(
        'R2 P1-1a: switching to single video extension alt_video while suspended immediately clears stale Bunny hits and renders only alt_video result',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Completer<void>? altSearchGate;
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == demoVideo.id &&
              plugin.repoUrl == demoVideo.repoUrl) {
            if (keyword.trim().toLowerCase().contains('bunny')) {
              return const [
                MediaSearchItem(
                  mediaId: 'bbb_demo',
                  title: 'Big Buck Bunny',
                  cover: '',
                  remark: '1080P',
                ),
              ];
            }
            return const [];
          }
          if (plugin.id == 'alt_video') {
            final gate = altSearchGate;
            if (gate != null && !gate.isCompleted) {
              await gate.future;
            }
            return const [
              MediaSearchItem(
                mediaId: 'alt_bunny',
                title: 'Alt Video Bunny',
                cover: '',
                remark: 'HD',
              ),
            ];
          }
          return const [];
        },
        onGetDetail: (plugin, mediaId) async => MediaDetail(
          title: 'Detail $mediaId',
          cover: '',
          desc: '',
          lines: const [],
        ),
      );
      addTearDown(pluginHub.dispose);

      await installDemoVideo(pluginHub);
      await pluginHub.importLocalPlugin(
        id: 'alt_video',
        name: '备用影视扩展',
        code:
            'globalThis.manifest = { id: "alt_video", name: "备用影视扩展", version: "1.0.0" }; function search() { return []; } function getDetail() { return {}; } function getPlayUrl() { return {}; }',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final altManifest = pluginHub.localPlugins
          .singleWhere((p) => p.manifest.id == 'alt_video')
          .manifest;
      await pluginHub.togglePluginPin(altManifest);

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Bunny',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      const fixture = demoVideo;
      final demoBunnyKey = ValueKey(
        'global_search_card_${fixture.repoUrl}::${fixture.id}::bbb_demo',
      );
      const altBunnyKey = ValueKey(
        'global_search_card_local://custom::alt_video::alt_bunny',
      );
      expect(find.byKey(demoBunnyKey), findsOneWidget);
      expect(find.byKey(altBunnyKey), findsOneWidget);

      // Switch scope to pinned-only (alt_video) while its search is suspended
      altSearchGate = Completer<void>();
      await tester.tap(
        find.byKey(const ValueKey('global_search_scope_pinned')),
      );
      await tester.pump();

      // While in-flight, stale fixture Bunny card MUST NOT be visible or clickable
      expect(find.byKey(demoBunnyKey), findsNothing);
      expect(find.byKey(altBunnyKey), findsNothing);
      expect(
        find.byKey(const ValueKey('global_search_progress_bar')),
        findsOneWidget,
      );

      // Release suspended pinned-only search -> only alt_video result renders
      altSearchGate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(demoBunnyKey), findsNothing);
      expect(find.byKey(altBunnyKey), findsOneWidget);
      expect(find.text('Alt Video Bunny'), findsOneWidget);
    });

    testWidgets(
        'R2 P1-1b: changing query from Bunny to Sintel while suspended immediately clears stale Bunny hits and renders only Sintel results',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Completer<void>? sintelGate;
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == demoVideo.id &&
              plugin.repoUrl == demoVideo.repoUrl) {
            if (keyword.trim().toLowerCase().contains('bunny')) {
              return const [
                MediaSearchItem(
                  mediaId: 'bbb_demo',
                  title: 'Big Buck Bunny',
                  cover: '',
                  remark: '1080P',
                ),
              ];
            }
            return const [];
          }
          if (plugin.id == 'alt_video') {
            if (keyword.trim().toLowerCase() == 'sintel') {
              final gate = sintelGate;
              if (gate != null && !gate.isCompleted) {
                await gate.future;
              }
              return const [
                MediaSearchItem(
                  mediaId: 'alt_sintel',
                  title: 'Alt Sintel 4K',
                  cover: '',
                  remark: '4K',
                ),
              ];
            }
            return const [];
          }
          return const [];
        },
        onGetDetail: (plugin, mediaId) async => MediaDetail(
          title: 'Detail $mediaId',
          cover: '',
          desc: '',
          lines: const [],
        ),
      );
      addTearDown(pluginHub.dispose);

      await installDemoVideo(pluginHub);
      await pluginHub.importLocalPlugin(
        id: 'alt_video',
        name: '备用影视扩展',
        code:
            'globalThis.manifest = { id: "alt_video", name: "备用影视扩展", version: "1.0.0" }; function search() { return []; } function getDetail() { return {}; } function getPlayUrl() { return {}; }',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: pluginHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Bunny',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      const fixture = demoVideo;
      final demoBunnyKey = ValueKey(
        'global_search_card_${fixture.repoUrl}::${fixture.id}::bbb_demo',
      );
      const altSintelKey = ValueKey(
        'global_search_card_local://custom::alt_video::alt_sintel',
      );
      expect(find.byKey(demoBunnyKey), findsOneWidget);

      // Change query to Sintel while alt_video search is suspended
      sintelGate = Completer<void>();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Sintel',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();

      // While in-flight, old Bunny card MUST be cleared (0 clickable hits)
      expect(find.byKey(demoBunnyKey), findsNothing);
      expect(find.byKey(altSintelKey), findsNothing);
      expect(
        find.byKey(const ValueKey('global_search_progress_bar')),
        findsOneWidget,
      );

      // Release suspended search -> only Sintel hits render
      sintelGate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(demoBunnyKey), findsNothing);
      expect(find.byKey(altSintelKey), findsOneWidget);
      expect(find.text('Alt Sintel 4K'), findsOneWidget);
    });

    testWidgets(
        'R2 P1-2a: empty bookshelf Discover comic search survives disabling unrelated fixture video extension in Extensions',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const anotherComicScript = '''
globalThis.manifest = { id: 'another_demo', name: '星夜漫画扩展', version: '1.0.0', type: 'comic' };
globalThis.search = async (q) => {
  if (!q || String(q).indexOf('星夜') !== -1) {
    return [{ mediaId: 'star_01', title: '星夜之舟', cover: '', remark: '第1话' }];
  }
  return [];
};
globalThis.getDetail = async (id) => ({
  title: '星夜之舟',
  cover: '',
  desc: '',
  chapters: [{ chapter_id: 'c1', title: '第1话', index: 0 }],
});
globalThis.getChapterPages = async (c) => ({ pages: [] });
''';

      final storage = MemoryStorage();
      final repo = PluginRepositoryService(storage: storage);
      final pluginHub = createPluginHub(repo);
      final localComic = createLocalComic(repo);
      final comicHub = createComicHub(repo, localComic);
      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
      );

      // Mirror main.dart's catalogRevision -> restoreComicLibrary listener.
      var observedRevision = -1;
      void onCatalogChanged() {
        if (observedRevision == pluginHub.catalogRevision) return;
        observedRevision = pluginHub.catalogRevision;
        unawaited(restoreComicLibrary(comicHub, localComic.store, repo));
      }

      await tester.runAsync(() async {
        await installDemoVideo(pluginHub);
        await pluginHub.importLocalPlugin(
          id: 'another_demo',
          name: '星夜漫画扩展',
          code: anotherComicScript,
        );
      });
      await restoreComicLibrary(comicHub, localComic.store, repo);
      pluginHub.addListener(onCatalogChanged);

      addTearDown(() async {
        pluginHub.removeListener(onCatalogChanged);
        session.dispose();
        localPlayer.dispose();
        comicHub.dispose();
        localComic.dispose();
        pluginHub.dispose();
        repo.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_r2_p1_2a',
            pluginHub: pluginHub,
            comicHub: comicHub,
            initialDiscoveryFilter: DiscoveryMediaFilter.comic,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search「星夜」in 发现 → 漫画 with empty local bookshelf -> 1 comic hit
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        '星夜',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await settleQuickJsSearch(tester, comicHub);
      expect(find.text('星夜之舟'), findsOneWidget);

      // Switch to 扩展 → 扩展段 and disable unrelated fixture video extension
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('扩展'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      const fixture = demoVideo;
      await tester.tap(
        find.byKey(
          ValueKey('plugin_switch_${fixture.repoUrl}_${fixture.id}'),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pumpAndSettle();

      // Return to 发现 -> search input is still「星夜」and the 1 comic hit MUST remain
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('发现'),
        ),
      );
      await tester.pump();
      await settleQuickJsSearch(tester, comicHub);

      final searchField = tester.widget<TextField>(
        find.byKey(const ValueKey('home_search_input')),
      );
      expect(searchField.controller?.text, '星夜');
      expect(find.text('星夜之舟'), findsOneWidget);
      expect(comicHub.resultsForQuery('星夜'), hasLength(1));
    });

    test(
        'R2 P1-2b: async restoreComicLibrary during an in-flight remote comic search does not cancel search and result lands cleanly',
        () async {
      final storage = MemoryStorage();
      final repo = PluginRepositoryService(storage: storage);
      final localComic = createLocalComic(repo);

      const starScript = '''
globalThis.manifest = { id: 'another_demo', name: '星夜漫画扩展', version: '1.0.0', type: 'comic' };
globalThis.search = async () => [{ mediaId: 'star_01', title: '星夜之舟', cover: '', remark: '第1话' }];
globalThis.getDetail = async () => ({ title: '星夜之舟', cover: '', desc: '', chapters: [] });
globalThis.getChapterPages = async () => ({ pages: [] });
''';

      await repo.importLocalComicPlugin(
        id: 'another_demo',
        name: '星夜漫画扩展',
        version: '1.0.0',
        sourceCode: starScript,
      );

      final searchGate = Completer<ComicSearchResult>();
      final comicHub = ComicHubController(
        onSearchComicsDetailed: (_) => searchGate.future,
      );
      addTearDown(() {
        comicHub.dispose();
        localComic.dispose();
        repo.dispose();
      });

      // Kick off a valid remote search while it stays in-flight
      final searchFuture = comicHub.search('星夜');
      expect(comicHub.isSearching, isTrue);

      // Run restoreComicLibrary asynchronously while the search is still in-flight
      await restoreComicLibrary(comicHub, localComic.store, repo);

      // Search generation MUST NOT have been cancelled by replaceComics
      expect(comicHub.isSearching, isTrue);

      searchGate.complete(
        const ComicSearchResult(
          items: [
            ComicShelfEntry(
              pluginId: 'another_demo',
              repoUrl: 'local://custom',
              mediaId: 'star_01',
              title: '星夜之舟',
              sourceLabel: '星夜漫画扩展',
              isFavorited: false,
            ),
          ],
        ),
      );
      await searchFuture;

      expect(comicHub.isSearching, isFalse);
      expect(comicHub.lastRemoteQuery, '星夜');
      final hits = comicHub.remoteResultsForQuery('星夜');
      expect(hits, hasLength(1));
      expect(hits.single.title, '星夜之舟');
    });
  });
}
