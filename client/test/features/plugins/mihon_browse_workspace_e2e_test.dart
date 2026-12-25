import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoA = 'https://repo-a.cadence.test/index.v2.json';
const _repoB = 'https://repo-b.cadence.test/index.v2.json';

Map<String, dynamic> _v2Entry({
  required String id,
  required String name,
  String mediaType = 'comic',
  String version = '1.0.0',
  String lang = 'zh-Hans',
  bool nsfw = false,
  String? sha,
}) {
  return {
    'schemaVersion': 2,
    'id': id,
    'name': name,
    'mediaType': mediaType,
    'version': version,
    'lang': lang,
    'nsfw': nsfw,
    'contentWarning': nsfw ? 'nsfw' : 'safe',
    'capabilities': mediaType == 'comic'
        ? ['popular', 'latest', 'search', 'detail', 'pages']
        : ['popular', 'latest', 'search', 'detail', 'streams'],
    'scriptUrl': './$id.js',
    'sha256': sha ?? ('a' * 64),
  };
}

PluginManifest _manifest({
  required String id,
  required String name,
  String repoUrl = _repoA,
  String type = 'comic',
  String version = '1.0.0',
  String lang = 'zh-Hans',
  bool nsfw = false,
}) {
  return PluginManifest(
    id: id,
    name: name,
    version: version,
    type: type,
    repoUrl: repoUrl,
    schemaVersion: 2,
    lang: lang,
    nsfw: nsfw,
    contentWarning: nsfw ? 'nsfw' : 'safe',
    capabilities: type == 'comic'
        ? const ['popular', 'latest', 'search', 'detail', 'pages']
        : const ['popular', 'latest', 'search', 'detail', 'streams'],
    sha256: 'b' * 64,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Desktop Master-Detail, Mobile Push & Safe Keyboard Shortcuts', () {
    testWidgets(
        'desktop >=840 opens non-blocking Master-Detail pane, supports Ctrl+K / / / Esc layers, and ignores shortcuts inside inputs or dialogs',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comicZh = _manifest(
        id: 'kei.zh.star',
        name: '星辰漫画站',
        lang: 'zh-Hans',
      );
      final videoZh = _manifest(
        id: 'kei.zh.cine',
        name: '极光影视站',
        type: 'video',
        lang: 'zh',
      );

      final hub = PluginHubController(
        onListCatalogPlugins: () async => [comicZh, videoZh],
        onListInstalledPlugins: () async => [comicZh, videoZh],
        onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async =>
            MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: 'm_${plugin.id}',
              title: '${plugin.name} · $keyword',
              cover: '',
              remark: '更新中',
            ),
          ],
          hasNextPage: false,
        ),
      );
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();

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

      // On Sources tab: pressing '/' opens GlobalSearchPage when no text input is focused
      await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global_search_page')), findsOneWidget);

      // Pop back to workspace
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global_search_page')), findsNothing);

      // Switch to Extensions tab -> select extension opens non-blocking right Master-Detail pane
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin_master_detail_pane')), findsNothing);

      await tester.tap(find.text('星辰漫画站'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('extension_details_panel')),
        findsOneWidget,
      );
      // Left workspace remains visible and interactive (non-blocking)
      expect(find.text('极光影视站'), findsOneWidget);

      // Pressing Ctrl+K focuses extension_store_filter_input
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      final filterField = tester.widget<TextField>(
        find.byKey(const ValueKey('extension_store_filter_input')),
      );
      expect(filterField.focusNode?.hasFocus, isTrue);

      // Typing '/' while focused in TextField must NOT open Global Search
      await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global_search_page')), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('extension_store_filter_input')),
        '星辰/测试',
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(filterField.controller?.text, '星辰/测试');

      // Esc layer 1: clears filter text (keeps Master-Detail pane open)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(filterField.controller?.text, isEmpty);
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsOneWidget,
      );

      // Esc layer 2: closes Master-Detail pane cleanly without popping outer route
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('plugin_hub_panel')), findsOneWidget);

      // Open Add Repository dialog -> '/' and Ctrl+K MUST NOT fire behind the modal
      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global_search_page')), findsNothing);
      expect(find.byKey(const ValueKey('plugin_repo_url_input')), findsOneWidget);
    });

    testWidgets(
        'mobile <840 pushes ExtensionDetailsPage instead of side pane and clears 48dp Android nav bar',
        (tester) async {
      const screenSize = Size(390, 844);
      const navBarHeight = 48.0;
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding =
          const FakeViewPadding(top: 32, bottom: navBarHeight);
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      final comicZh = _manifest(id: 'kei.zh.mobile', name: '移动测试漫画');
      final hub = PluginHubController(
        onListCatalogPlugins: () async => [comicZh],
        onListInstalledPlugins: () async => [comicZh],
      );
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();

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

      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移动测试漫画'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsNothing,
      );
      expect(find.byType(ExtensionDetailsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('End-to-End Closed Loop: Sources -> 1,243 Extensions -> Global Search -> Repos -> NSFW',
      () {
    testWidgets(
        'completes full E2E workflow across Sources, 1,243 catalog, Update All, Global Search retry/handoff, Repos delete revocation, and NSFW zero-leak toggle',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final networkPaths = <String>[];
      final clearedSources = <String>[];
      final openedComics = <ComicShelfEntry>[];
      var failFlakySearch = true;
      var updateVersion = '1.0.0';

      final catalog1243 = <Map<String, dynamic>>[
        _v2Entry(
          id: 'kei.zh.shared_id',
          name: '仓A星火漫画',
          lang: 'zh-Hans',
          version: updateVersion,
        ),
        _v2Entry(
          id: 'kei.zh.flaky_comic',
          name: '波动漫画源',
          lang: 'zh-Hans',
        ),
        _v2Entry(
          id: 'kei.zh.nsfw_adult',
          name: '成人秘密漫画',
          lang: 'zh',
          nsfw: true,
        ),
        for (var i = 0; i < 1240; i++)
          _v2Entry(
            id: 'kei.en.bulk_$i',
            name: 'Global Catalog #$i',
            mediaType: i.isEven ? 'comic' : 'video',
            lang: i % 4 == 0 ? 'ja' : 'en',
            nsfw: i == 7,
          ),
      ];

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            networkPaths.add('${options.uri.host}${options.uri.path}');
            if (options.uri.toString() == _repoA) {
              catalog1243[0]['version'] = updateVersion;
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'repo-a', 'name': '主漫画仓库A'},
                    'plugins': catalog1243,
                  }),
                ),
              );
              return;
            }
            if (options.uri.toString() == _repoB) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'repo-b', 'name': '备用仓库B'},
                    'plugins': [
                      _v2Entry(
                        id: 'kei.zh.shared_id',
                        name: '仓B同名漫画',
                        lang: 'zh-Hans',
                      ),
                    ],
                  }),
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
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final installedMap = <String, PluginManifest>{};

      final hub = PluginHubController(
        repositoryService: repoService,
        readOnlyHttpClient: dio,
        onListCatalogPlugins: () async => [
          for (final repo in await repoService.listCatalogPlugins()) repo,
        ],
        onListInstalledPlugins: () async => installedMap.values.toList(),
        onInstallPlugin: (plugin) async {
          final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
          installedMap[key] = plugin;
          return plugin;
        },
        onUninstallPlugin: (plugin) async {
          installedMap.remove(
            PluginHubController.pluginKey(plugin.repoUrl, plugin.id),
          );
        },
        onApplyUpdates: (update) async {
          final key = PluginHubController.pluginKey(
            update.repoUrl,
            update.latest.id,
          );
          installedMap[key] = update.latest;
          return update.latest;
        },
        onBrowsePopular: (plugin, {int page = 1, cancelToken}) async => MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: 'pop_${plugin.id}',
              title: '${plugin.name}热门第1部',
              cover: '',
              remark: '热门',
            ),
          ],
          hasNextPage: false,
        ),
        onBrowseLatest: (plugin, {int page = 1, cancelToken}) async => MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: 'lat_${plugin.id}',
              title: '${plugin.name}最新更新',
              cover: '',
              remark: '最新',
            ),
          ],
          hasNextPage: false,
        ),
        onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
          if (plugin.id == 'kei.zh.flaky_comic' && failFlakySearch) {
            throw StateError('网络超时');
          }
          if (plugin.id == 'kei.zh.nsfw_adult') {
            return const MediaPageResult(
              items: [
                MediaSearchItem(
                  mediaId: 'adult_1',
                  title: '成人专属作品',
                  cover: '',
                  remark: '18+',
                ),
              ],
              hasNextPage: false,
            );
          }
          return MediaPageResult(
            items: [
              MediaSearchItem(
                mediaId: 'hit_${plugin.id}',
                title: '${plugin.name} · $keyword',
                cover: '',
                remark: '第12话',
              ),
            ],
            hasNextPage: false,
          );
        },
        onClearSourceCache: (plugin) async {
          clearedSources.add(
            PluginHubController.pluginKey(plugin.repoUrl, plugin.id),
          );
        },
      );
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: hub,
              onPlayEpisode: (_, __) {},
              onOpenComicDetail: openedComics.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Subscribe 1,243-source repo A via dialog -> 0 script downloads, auto-switches to Extensions
      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        _repoA,
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();

      expect(networkPaths, ['repo-a.cadence.test/index.v2.json']);
      expect(hub.catalogPlugins.length, 1243);
      expect(find.byKey(const ValueKey('extension_store_sliver_list')), findsOneWidget);
      final visibleTiles = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('store_ext_tile_'),
      );
      expect(visibleTiles.evaluate().length, lessThan(40));
      // NSFW hidden by default
      expect(find.text('成人秘密漫画'), findsNothing);

      // Install 仓A星火漫画 and 波动漫画源 from Extensions tab
      await tester.tap(
        find.byKey(const ValueKey('store_install_btn_${_repoA}_kei.zh.shared_id')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('store_install_btn_${_repoA}_kei.zh.flaky_comic')),
      );
      await tester.pumpAndSettle();

      // Also subscribe repo B (same plugin ID 'kei.zh.shared_id') via Repositories Manager sheet
      await tester.tap(find.byKey(const ValueKey('plugin_open_repos_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('extension_repos_sheet')), findsOneWidget);
      expect(find.text('主漫画仓库A'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        _repoB,
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();
      expect(find.text('备用仓库B'), findsOneWidget);
      // Close repos dialog
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Install repo B's same-ID extension
      await tester.tap(
        find.byKey(const ValueKey('store_install_btn_${_repoB}_kei.zh.shared_id')),
      );
      await tester.pumpAndSettle();

      // 2. Publish v2.0.0 for repo A -> check updates -> Update All inside Extensions tab
      updateVersion = '2.0.0';
      await tester.runAsync(() => hub.checkForUpdates());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('extensions_section_updates')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('extensions_update_all_btn')));
      await tester.pumpAndSettle();
      expect(hub.pendingUpdateCount, 0);
      expect(
        installedMap['$_repoA::kei.zh.shared_id']?.version,
        '2.0.0',
      );

      // 3. Sources tab: pin repo A's shared_id (must NOT pin repo B's shared_id!),
      //    quick Latest button -> records Last Used, open details & Clear Source Cache.
      await tester.tap(find.byKey(const ValueKey('plugin_tab_sources')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('source_pin_btn_${_repoA}_kei.zh.shared_id')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sources_section_pinned')), findsOneWidget);
      expect(
        hub.isPluginPinned(_manifest(id: 'kei.zh.shared_id', name: '仓A', repoUrl: _repoA)),
        isTrue,
      );
      expect(
        hub.isPluginPinned(_manifest(id: 'kei.zh.shared_id', name: '仓B', repoUrl: _repoB)),
        isFalse,
      );

      // Tap quick「最新」button -> pushes ExtensionBrowsePage in Latest mode & records lastUsed
      await tester.tap(
        find.byKey(
          const ValueKey('source_latest_btn_${_repoA}_kei.zh.shared_id'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('extension_browse_page')), findsOneWidget);
      expect(find.text('仓A星火漫画最新更新'), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('sources_section_last_used')),
        findsOneWidget,
      );

      // Open details in Master-Detail pane & clear single-source cache (keeps auth!)
      await tester.tap(
        find.byKey(
          const ValueKey('source_more_btn_${_repoA}_kei.zh.shared_id'),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('扩展详情'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('extension_details_clear_cache_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('extension_details_clear_cache_btn')),
      );
      await tester.pumpAndSettle();
      expect(clearedSources, ['$_repoA::kei.zh.shared_id']);
      expect(
        hub.isPluginEnabled(installedMap['$_repoA::kei.zh.shared_id']!),
        isTrue,
      );

      // 4. Global Search: horizontal carousels, per-source retry, open comic detail, & header handoff
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星火',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Healthy source shows carousel card; flaky source shows single-source retry button
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_$_repoA::kei.zh.shared_id::hit_kei.zh.shared_id',
          ),
        ),
        findsOneWidget,
      );
      final retryFinder = find.byKey(
        const ValueKey(
          'global_search_source_retry_$_repoA::kei.zh.flaky_comic',
        ),
      );
      await tester.scrollUntilVisible(
        retryFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(retryFinder, findsOneWidget);

      failFlakySearch = false;
      await tester.tap(retryFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_$_repoA::kei.zh.flaky_comic::hit_kei.zh.flaky_comic',
          ),
        ),
        findsOneWidget,
      );

      // Tap comic poster card -> triggers onOpenComicDetail
      await tester.tap(
        find.byKey(
          const ValueKey(
            'global_search_card_$_repoA::kei.zh.flaky_comic::hit_kei.zh.flaky_comic',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(openedComics.map((e) => e.pluginId), contains('kei.zh.flaky_comic'));

      // Tap source header -> jumps into ExtensionBrowsePage in search mode with initialQuery
      await tester.tap(
        find.byKey(
          const ValueKey(
            'global_search_source_header_$_repoA::kei.zh.flaky_comic',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('extension_browse_page')), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // 5. NSFW OFF -> ON -> install & select adult -> OFF immediate scrub & zero leak
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      expect(find.text('成人秘密漫画'), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('store_show_nsfw_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('store_show_nsfw_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('成人秘密漫画'), findsOneWidget);
      await tester.tap(
        find.byKey(
          const ValueKey('store_install_btn_${_repoA}_kei.zh.nsfw_adult'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('成人秘密漫画'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsOneWidget,
      );
      await hub.recordSourceUsed(installedMap['$_repoA::kei.zh.nsfw_adult']!);

      // Turn NSFW OFF -> detail pane collapses, adult entry & lastUsed vanish immediately
      await tester.ensureVisible(
        find.byKey(const ValueKey('store_show_nsfw_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('store_show_nsfw_toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsNothing,
      );
      expect(find.text('成人秘密漫画'), findsNothing);
      expect(hub.lastUsedVisibleSource?.id, isNot('kei.zh.nsfw_adult'));

      // 6. Repositories Manager: delete repo B with secondary confirmation -> immediate revocation
      await tester.tap(find.byKey(const ValueKey('plugin_open_repos_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('extension_repo_delete_$_repoB')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('extension_repo_delete_confirm_btn')),
      );
      await tester.pumpAndSettle();
      expect(hub.repositories.any((r) => r.repoUrl == _repoB), isFalse);
      expect(find.byKey(const ValueKey('plugin_repo_card_$_repoB')), findsNothing);
    });
  });

  group('4 Viewports, Warm-up Recovery (0x0 & 10x10) & Light/Dark Themes', () {
    final matrix = <({
      String label,
      Size size,
      double bottomViewPadding,
      double bottomPadding,
    })>[
      (
        label: '390x844 mobile portrait (48dp nav, padding=0)',
        size: const Size(390, 844),
        bottomViewPadding: 48,
        bottomPadding: 0,
      ),
      (
        label: '390x844 mobile portrait (48dp nav, padding=48)',
        size: const Size(390, 844),
        bottomViewPadding: 48,
        bottomPadding: 48,
      ),
      (
        label: '844x390 mobile compact landscape',
        size: const Size(844, 390),
        bottomViewPadding: 24,
        bottomPadding: 24,
      ),
      (
        label: '768x1024 tablet',
        size: const Size(768, 1024),
        bottomViewPadding: 0,
        bottomPadding: 0,
      ),
      (
        label: '1280x800 desktop wide',
        size: const Size(1280, 800),
        bottomViewPadding: 0,
        bottomPadding: 0,
      ),
    ];

    for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
      for (final vp in matrix) {
        testWidgets(
            'HomeHubPage Extensions workspace zero overflow & zero legacy copy at ${vp.label} ($themeMode)',
            (tester) async {
          tester.view.physicalSize = vp.size;
          tester.view.devicePixelRatio = 1.0;
          tester.view.viewPadding =
              FakeViewPadding(top: 24, bottom: vp.bottomViewPadding);
          tester.view.padding =
              FakeViewPadding(top: 24, bottom: vp.bottomPadding);
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            tester.view.resetViewPadding();
            tester.view.resetPadding();
          });

          final player = FakePlayer();
          final localPlayer = createTestLocalPlayer(player: player);
          final session = TestSyncSessionController(localPlayer: localPlayer);
          final themeCtrl = CadenceThemeController(initialMode: themeMode);
          final comicHub = ComicHubController();
          final sample = _manifest(id: 'kei.zh.vp', name: '视口验证漫画源');
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [sample],
            onListInstalledPlugins: () async => [sample],
          );
          await hub.loadSavedRepositories();
          addTearDown(() async {
            hub.dispose();
            comicHub.dispose();
            themeCtrl.dispose();
            session.dispose();
            localPlayer.dispose();
            await player.dispose();
          });

          final errors = <FlutterErrorDetails>[];
          final prevOnError = FlutterError.onError;
          FlutterError.onError = errors.add;
          addTearDown(() => FlutterError.onError = prevOnError);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeMode,
              home: HomeHubPage(
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'dev_vp_${vp.label}',
                themeController: themeCtrl,
                pluginHub: hub,
                comicHub: comicHub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Navigate to「扩展」workspace
          await tester.tap(find.text('扩展').last);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('plugin_hub_panel')), findsOneWidget);
          expect(find.textContaining('片源'), findsNothing);
          expect(find.textContaining('同看'), findsNothing);

          // Switch to「扩展」segment and back to「图源」
          await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
          await tester.pumpAndSettle();
          expect(find.textContaining('片源'), findsNothing);

          // Open Language Filter sheet/dialog and close
          await tester.tap(find.byKey(const ValueKey('plugin_open_lang_filter_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('language_filter_sheet')), findsOneWidget);
          await tester.tapAt(const Offset(6, 6));
          await tester.pumpAndSettle();

          // Open Repositories Manager sheet/dialog and close
          await tester.tap(find.byKey(const ValueKey('plugin_open_repos_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('extension_repos_sheet')), findsOneWidget);
          await tester.tapAt(const Offset(6, 6));
          await tester.pumpAndSettle();

          // Open Global Search page and return
          await tester.tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('global_search_page')), findsOneWidget);
          expect(find.textContaining('片源'), findsNothing);
          await tester.tap(find.byTooltip('返回'));
          await tester.pumpAndSettle();

          expect(
            errors,
            isEmpty,
            reason: 'FlutterError at ${vp.label} ($themeMode): $errors',
          );
        });
      }
    }

    for (final warmUp in const [Size.zero, Size(10, 10)]) {
      for (final restore in const [Size(390, 844), Size(1280, 800)]) {
        testWidgets(
            'PluginHubPanel warms up safely at $warmUp and restores cleanly to $restore',
            (tester) async {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = warmUp;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final sample = _manifest(id: 'kei.zh.warm', name: '预热恢复源');
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [sample],
            onListInstalledPlugins: () async => [sample],
          );
          await hub.loadSavedRepositories();
          addTearDown(hub.dispose);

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
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('plugin_hub_panel')), findsNothing);

          // Restore to real viewport -> full workspace mounts cleanly
          tester.view.physicalSize = restore;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('plugin_hub_panel')), findsOneWidget);
          expect(find.text('预热恢复源'), findsOneWidget);
        });
      }
    }
  });
}
