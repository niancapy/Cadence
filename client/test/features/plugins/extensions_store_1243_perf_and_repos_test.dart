import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/extension_store_widgets.dart';
import 'package:cadence_client/features/plugins/widgets/extensions_tab_view.dart';
import 'package:cadence_client/features/plugins/widgets/plugin_network_image.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

const _repoAUrl = 'https://repo-a.cadence.test/index.v2.json';
const _repoBUrl = 'https://repo-b.cadence.test/index.v2.json';

Map<String, dynamic> _v2Entry({
  required String id,
  required String name,
  String version = '1.0.0',
  String mediaType = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
  String? sha,
  String? scriptUrl,
  String? iconUrl,
}) =>
    {
      'schemaVersion': 2,
      'id': id,
      'name': name,
      'version': version,
      'mediaType': mediaType,
      'lang': lang,
      'nsfw': nsfw,
      'capabilities': mediaType == 'comic'
          ? ['popular', 'latest', 'search', 'detail', 'pages']
          : ['popular', 'latest', 'search', 'detail', 'streams'],
      'scriptUrl': scriptUrl ?? './$id.js',
      'sha256': sha ?? ('0' * 64),
      if (iconUrl != null) 'iconUrl': iconUrl,
    };

String _sha256Text(String text) => sha256.convert(utf8.encode(text)).toString();

String _v2ComicScript({
  required String id,
  required String name,
  String version = '1.0.0',
  String lang = 'zh-Hans',
  bool nsfw = false,
}) =>
    '''
globalThis.manifest = {
  schemaVersion: 2,
  id: '$id',
  name: '$name',
  version: '$version',
  mediaType: 'comic',
  lang: '$lang',
  nsfw: $nsfw,
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages']
};
globalThis.getPopular = async () => ({ items: [], hasNextPage: false });
globalThis.getLatest = async () => ({ items: [], hasNextPage: false });
globalThis.search = async () => ({ items: [], hasNextPage: false });
globalThis.getDetail = async () => ({
  title: '$name',
  cover: '',
  desc: '',
  chapters: [{ chapter_id: 'c1', title: '1', index: 0 }]
});
globalThis.getChapterPages = async () => ({
  pages: [{ index: 0, url: 'https://img.test/0.png' }]
});
''';

List<Map<String, dynamic>> _build1243Entries() {
  final entries = <Map<String, dynamic>>[
    _v2Entry(
      id: 'kei.zh.alpha',
      name: '国漫旗舰站',
      lang: 'zh-Hans',
      mediaType: 'comic',
      iconUrl: 'https://repo-a.cadence.test/icons/alpha.png',
    ),
    _v2Entry(
      id: 'kei.zh.tw',
      name: '繁中漫画馆',
      lang: 'zh-Hant',
      mediaType: 'comic',
    ),
    _v2Entry(
      id: 'kei.zh.video',
      name: '极光中文影视',
      lang: 'zh',
      mediaType: 'video',
    ),
    _v2Entry(
      id: 'kei.ko.unique',
      name: '首尔韩漫专属站',
      lang: 'ko',
      mediaType: 'comic',
    ),
    _v2Entry(
      id: 'kei.fr.unique',
      name: '巴黎法漫馆',
      lang: 'fr',
      mediaType: 'comic',
    ),
    // 5 NSFW entries (must be completely hidden & excluded from counts when showNsfw == false)
    for (var i = 0; i < 5; i++)
      _v2Entry(
        id: 'kei.nsfw.secret_$i',
        name: '成人隐藏源_$i',
        lang: i == 0 ? 'ko' : 'zh-Hans',
        mediaType: 'comic',
        nsfw: true,
      ),
  ];

  // Fill to exactly 1,243 total entries across zh-Hans, en, ja, all, es, pt-BR
  const bulkLangs = ['en', 'ja', 'es', 'pt-BR', 'zh-Hans', 'all'];
  var idx = 0;
  while (entries.length < 1243) {
    final lang = bulkLangs[idx % bulkLangs.length];
    entries.add(
      _v2Entry(
        id: 'kei.bulk.ext_$idx',
        name: 'Catalog Ext #$idx',
        lang: lang,
        mediaType: idx.isEven ? 'comic' : 'video',
      ),
    );
    idx++;
  }
  return entries;
}

Future<({PluginHubController hub, PluginRepositoryService repoService, List<String> requests, Dio dio})>
    _create1243Hub() async {
  final entries = _build1243Entries();
  final requests = <String>[];
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options.uri.path);
        handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'schemaVersion': 2,
              'repo': {
                'id': 'keiyoushi-main',
                'name': 'Keiyoushi 全球源库',
                'shortName': 'Keiyoushi',
                'website': 'https://repo-a.cadence.test',
                'iconUrl': 'https://repo-a.cadence.test/repo-icon.png',
                'updatedAt': '2026-12-25T00:00:00Z',
              },
              'plugins': entries,
            }),
          ),
        );
      },
    ),
  );
  final storage = MemoryStorage();
  final repoService = PluginRepositoryService(dio: dio, storage: storage);
  final hub = PluginHubController(
    repositoryService: repoService,
    onListCatalogPlugins: repoService.listCatalogPlugins,
    onListInstalledPlugins: repoService.listInstalledPlugins,
    onListRepoMetadata: repoService.listRepositoryMetadata,
    onInstallPlugin: (p) =>
        repoService.installPlugin(repoUrl: p.repoUrl, pluginId: p.id),
    onUninstallPlugin: (p) =>
        repoService.uninstallPlugin(repoUrl: p.repoUrl, pluginId: p.id),
  );
  await hub.loadSavedRepositories();
  await installDemoVideo(hub);
  await hub.subscribeRepository(_repoAUrl);
  return (hub: hub, repoService: repoService, requests: requests, dio: dio);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ExtensionAvatar & image security', () {
    testWidgets(
      'ExtensionAvatar uses PluginNetworkImage for HTTPS icons and falls back for HTTP',
      (tester) async {
        const httpsPlugin = PluginManifest(
          id: 'icon.https',
          name: 'HTTPS 图标源',
          version: '1.0.0',
          type: 'comic',
          schemaVersion: 2,
          iconUrl: 'https://cdn.cadence.test/icon.png',
        );
        const httpPlugin = PluginManifest(
          id: 'icon.http',
          name: 'HTTP 图标源',
          version: '1.0.0',
          type: 'comic',
          schemaVersion: 2,
          iconUrl: 'http://cdn.cadence.test/icon.png',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: const Scaffold(
              body: Row(
                children: [
                  ExtensionAvatar(plugin: httpsPlugin),
                  ExtensionAvatar(plugin: httpPlugin),
                ],
              ),
            ),
          ),
        );

        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images, hasLength(1));
        expect(images.single.image, isA<PluginNetworkImage>());
        final provider = images.single.image as PluginNetworkImage;
        expect(provider.url, 'https://cdn.cadence.test/icon.png');
        expect(provider.headers, isEmpty);
        await tester.pumpAndSettle();
      },
    );
  });

  group('ExtensionsCatalogCache determinism', () {
    test(
      'caches 1,243-item partition result with 0 recomputes on identical state and excludes hidden NSFW',
      () async {
        final env = await _create1243Hub();
        addTearDown(() {
          env.hub.dispose();
          env.repoService.dispose();
          env.dio.close(force: true);
        });

        expect(env.requests, ['/index.v2.json']);
        expect(env.hub.catalogPlugins, hasLength(1243));

        final cache = ExtensionsCatalogCache();
        final first = cache.resolve(
          pluginHub: env.hub,
          mediaFilter: ExtensionMediaFilter.all,
          repoFilter: null,
          debouncedQuery: '',
        );
        expect(cache.rebuildCount, 1);
        // 1,243 catalog - 5 NSFW + 1 local fixture = 1,239 visible total
        expect(first.totalVisibleCount, 1239);

        // Identical resolve hits O(1) cache -> 0 recomputes
        final second = cache.resolve(
          pluginHub: env.hub,
          mediaFilter: ExtensionMediaFilter.all,
          repoFilter: null,
          debouncedQuery: '',
        );
        expect(cache.rebuildCount, 1);
        expect(identical(first, second), isTrue);

        // Searching for Korean item while ko is unselected reports otherLangMatchCount = 1
        // (and excludes the ko NSFW item!)
        final koSearch = cache.resolve(
          pluginHub: env.hub,
          mediaFilter: ExtensionMediaFilter.all,
          repoFilter: null,
          debouncedQuery: '首尔韩漫',
        );
        expect(cache.rebuildCount, 2);
        expect(koSearch.availableCount, 0);
        expect(koSearch.otherLangMatchCount, 1);

        final nsfwSearch = cache.resolve(
          pluginHub: env.hub,
          mediaFilter: ExtensionMediaFilter.all,
          repoFilter: null,
          debouncedQuery: '成人隐藏源',
        );
        expect(nsfwSearch.matchedCount, 0);
        expect(nsfwSearch.otherLangMatchCount, 0);
      },
    );
  });

  group('ExtensionsTabView 1,243+ virtualization, debounce, NSFW & filters', () {
    testWidgets(
      'virtualizes 1,243 extensions with 0 script downloads, debounces 5 rapid chars, and hides NSFW/unselected langs',
      (tester) async {
        final env = (await tester.runAsync(_create1243Hub))!;
        addTearDown(() {
          env.hub.dispose();
          env.repoService.dispose();
          env.dio.close(force: true);
        });

        final filterCtrl = TextEditingController();
        final filterFocus = FocusNode();
        addTearDown(() {
          filterCtrl.dispose();
          filterFocus.dispose();
        });
        var langFilterOpened = 0;

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionsTabView(
                pluginHub: env.hub,
                sidePad: 24,
                filterController: filterCtrl,
                filterFocusNode: filterFocus,
                onSelectExtension: (_) {},
                onBrowseExtension: (_) {},
                onOpenLanguageFilter: () => langFilterOpened++,
                onOpenRepos: () {},
                onOpenAddSubscription: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 0 script downloads during subscribe & mount
        expect(env.requests, ['/index.v2.json']);
        expect(
          find.byKey(const ValueKey('extension_store_sliver_list')),
          findsOneWidget,
        );

        // True virtualization: rendered tiles << 1,243
        final materializedTiles = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('store_ext_tile_'),
        );
        expect(materializedTiles.evaluate().length, lessThan(40));

        // Denominator strictly excludes 5 hidden NSFW entries (1239, NOT 1244)
        final countWidget = tester.widget<Text>(
          find.byKey(const ValueKey('store_filtered_count')),
        );
        expect(countWidget.data, endsWith('/ 1239'));
        expect(find.textContaining('成人隐藏源'), findsNothing);
        expect(find.textContaining('片源'), findsNothing);
        expect(find.textContaining('同看'), findsNothing);
        expect(find.textContaining('图源'), findsNothing);
        expect(find.byKey(const ValueKey('store_show_nsfw_toggle')), findsNothing);
        expect(find.textContaining('显示 18+'), findsNothing);

        // Installed section + Chinese sections prioritized at the top
        expect(
          find.byKey(const ValueKey('extensions_section_installed')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extensions_section_lang_zh')),
          findsOneWidget,
        );
        expect(find.text('极光中文影视'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extensions_section_lang_zh-Hans')),
          findsOneWidget,
        );

        // Scroll deeply through 1,243 virtualized list without error
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -1800),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Scroll back to top
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, 1800),
        );
        await tester.pumpAndSettle();

        // Debounce check: rapid 5-char typing within <200ms does NOT recompute early
        final beforeCountText = tester
            .widget<Text>(find.byKey(const ValueKey('store_filtered_count')))
            .data;
        for (final partial in ['首', '首尔', '首尔韩', '首尔韩漫', '首尔韩漫专']) {
          await tester.enterText(
            find.byKey(const ValueKey('extension_store_filter_input')),
            partial,
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        // Still within 200ms debounce window -> filtered count unchanged
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('store_filtered_count')))
              .data,
          beforeCountText,
        );

        // Wait past 200ms debounce -> updates ONCE and surfaces other-language match banner
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          find.byKey(const ValueKey('store_other_lang_matches_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('1 个匹配'), findsOneWidget);

        // Tapping language filter button in banner invokes callback
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('store_other_lang_matches_banner')),
            matching: find.text('语言筛选'),
          ),
        );
        await tester.pump();
        expect(langFilterOpened, 1);

        // Clear filter button resets immediately
        await tester.tap(
          find.byKey(const ValueKey('extension_store_filter_clear_btn')),
        );
        await tester.pump();
        expect(filterCtrl.text, isEmpty);

        // Enabling NSFW via controller (Settings -> 扩展与内容安全) exposes adult entries and increases visible denominator by 5 (1244)
        expect(find.byKey(const ValueKey('store_show_nsfw_toggle')), findsNothing);
        env.hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(env.hub.showNsfw, isTrue);
        final withNsfwCount = tester
            .widget<Text>(find.byKey(const ValueKey('store_filtered_count')))
            .data;
        expect(withNsfwCount, endsWith('/ 1244'));

        // Turning NSFW back off immediately hides them again
        env.hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(env.hub.showNsfw, isFalse);
        expect(find.textContaining('成人隐藏源'), findsNothing);
      },
    );

    testWidgets(
      'Update All handles partial failure with rollback, mid-batch cancel, and full success',
      (tester) async {
        const repoUrl = 'https://upd.cadence.test/index.v2.json';
        final currentA = PluginManifest(
          id: 'ext_a',
          name: '扩展甲',
          version: '1.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );
        final currentB = PluginManifest(
          id: 'ext_b',
          name: '扩展乙',
          version: '1.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );
        final currentC = PluginManifest(
          id: 'ext_c',
          name: '扩展丙',
          version: '1.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );
        final latestA = PluginManifest(
          id: 'ext_a',
          name: '扩展甲',
          version: '2.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );
        final latestB = PluginManifest(
          id: 'ext_b',
          name: '扩展乙',
          version: '2.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );
        final latestC = PluginManifest(
          id: 'ext_c',
          name: '扩展丙',
          version: '2.0.0',
          type: 'comic',
          repoUrl: repoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
        );

        var failB = true;
        Completer<PluginManifest>? gateB;
        final installed = <PluginManifest>[currentA, currentB, currentC];

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [currentA, currentB, currentC],
          onListInstalledPlugins: () async => List.of(installed),
          onCheckUpdates: (_) async => PluginUpdateCheckResult(
            updates: [
              PluginUpdateItem(repoUrl: repoUrl, current: currentA, latest: latestA),
              PluginUpdateItem(repoUrl: repoUrl, current: currentB, latest: latestB),
              PluginUpdateItem(repoUrl: repoUrl, current: currentC, latest: latestC),
            ],
          ),
          onApplyUpdatesWithCancel: (item, {cancelToken}) async {
            if (item.latest.id == 'ext_b') {
              if (gateB != null) {
                final result = await gateB.future;
                if (cancelToken?.isCancelled == true) {
                  throw StateError('Plugin call cancelled');
                }
                installed
                  ..removeWhere((p) => p.id == item.latest.id)
                  ..add(result);
                return result;
              }
              if (failB) {
                throw const PluginHubException('扩展脚本 SHA-256 校验未通过');
              }
            }
            if (cancelToken?.isCancelled == true) {
              throw StateError('Plugin call cancelled');
            }
            installed
              ..removeWhere((p) => p.id == item.latest.id)
              ..add(item.latest);
            return item.latest;
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.checkForUpdates();
        expect(hub.pendingUpdateCount, 3);

        final feedbacks = <({String message, bool isError})>[];
        final filterCtrl = TextEditingController();
        final filterFocus = FocusNode();
        addTearDown(() {
          filterCtrl.dispose();
          filterFocus.dispose();
        });

        await tester.binding.setSurfaceSize(const Size(1000, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionsTabView(
                pluginHub: hub,
                sidePad: 20,
                filterController: filterCtrl,
                filterFocusNode: filterFocus,
                onSelectExtension: (_) {},
                onBrowseExtension: (_) {},
                onOpenLanguageFilter: () {},
                onOpenRepos: () {},
                onOpenAddSubscription: () {},
                onStatusFeedback: ({required message, required isError}) {
                  feedbacks.add((message: message, isError: isError));
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('extensions_section_updates')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extensions_update_all_btn')),
          findsOneWidget,
        );

        // 1. Trigger Update All: A & C succeed, B fails & rolls back
        await tester.tap(
          find.byKey(const ValueKey('extensions_update_all_btn')),
        );
        await tester.pumpAndSettle();

        expect(hub.pendingUpdateCount, 1);
        expect(hub.installedManifestFor(currentA)?.version, '2.0.0');
        expect(hub.installedManifestFor(currentC)?.version, '2.0.0');
        expect(hub.installedManifestFor(currentB)?.version, '1.0.0');
        expect(find.textContaining('SHA-256'), findsOneWidget);
        expect(feedbacks.last.isError, isTrue);
        expect(feedbacks.last.message, contains('2 个扩展'));
        expect(feedbacks.last.message, contains('1 个失败'));

        // 2. Retry B with a gate, cancel mid-batch via same button
        failB = false;
        gateB = Completer<PluginManifest>();
        await tester.tap(
          find.byKey(const ValueKey('extensions_update_all_btn')),
        );
        await tester.pump();
        expect(find.text('取消更新'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('extensions_update_all_btn')),
        );
        await tester.pump();
        gateB.complete(latestB);
        await tester.pumpAndSettle();
        // Because cancel was triggered before await completed, B was skipped
        expect(hub.pendingUpdateCount, 1);

        // 3. Run Update All cleanly to completion
        gateB = null;
        await tester.tap(
          find.byKey(const ValueKey('extensions_update_all_btn')),
        );
        await tester.pumpAndSettle();

        expect(hub.pendingUpdateCount, 0);
        expect(
          find.byKey(const ValueKey('extensions_section_updates')),
          findsNothing,
        );
        expect(hub.installedManifestFor(currentB)?.version, '2.0.0');
        expect(feedbacks.last.isError, isFalse);
        expect(feedbacks.last.message, contains('已更新全部 1 个扩展'));
      },
    );
  });

  group('ExtensionReposSheet metadata, refresh, copy & secondary delete confirm',
      () {
    testWidgets(
      'displays RepoMetadata, rejects HTTP & duplicate, refreshes with 0 script downloads, copies URL, and confirms delete',
      (tester) async {
        final requests = <String>[];
        final scriptA = _v2ComicScript(id: 'kei.zh.r1', name: '仓一漫源');
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options.uri.toString());
              if (options.uri.toString() == _repoAUrl) {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: jsonEncode({
                      'schemaVersion': 2,
                      'repo': {
                        'id': 'repo-a',
                        'name': '星河漫库主仓',
                        'iconUrl': 'https://repo-a.cadence.test/icon.png',
                      },
                      'plugins': [
                        _v2Entry(
                          id: 'kei.zh.r1',
                          name: '仓一漫源',
                          sha: _sha256Text(scriptA),
                          scriptUrl: './r1.js',
                        ),
                        _v2Entry(
                          id: 'kei.zh.r1_nsfw',
                          name: '成人隐藏条目',
                          nsfw: true,
                          scriptUrl: './r1_nsfw.js',
                        ),
                      ],
                    }),
                  ),
                );
                return;
              }
              if (options.uri.toString() == _repoBUrl) {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: jsonEncode({
                      'schemaVersion': 2,
                      'repo': {
                        'id': 'repo-b',
                        'name': '极光社区仓库',
                      },
                      'plugins': [
                        _v2Entry(
                          id: 'kei.zh.r2',
                          name: '仓二影视源',
                          mediaType: 'video',
                        ),
                      ],
                    }),
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                ),
              );
            },
          ),
        );

        final storage = MemoryStorage();
        final repoService = PluginRepositoryService(dio: dio, storage: storage);
        final simulatedInstalled = <PluginManifest>[];
        final hub = PluginHubController(
          repositoryService: repoService,
          onListCatalogPlugins: repoService.listCatalogPlugins,
          onListInstalledPlugins: () async => List.of(simulatedInstalled),
          onListRepoMetadata: repoService.listRepositoryMetadata,
          onInstallPlugin: (p) async {
            simulatedInstalled
              ..removeWhere((e) => e.repoUrl == p.repoUrl && e.id == p.id)
              ..add(p);
            return p;
          },
          onUnsubscribeRepo: (url) async {
            simulatedInstalled.removeWhere((e) => e.repoUrl == url);
            await repoService.unsubscribe(url);
          },
        );
        addTearDown(() {
          hub.dispose();
          repoService.dispose();
          dio.close(force: true);
        });
        await tester.runAsync(() async {
          await hub.loadSavedRepositories();
          await hub.subscribeRepository(_repoAUrl);
          // Simulate installing kei.zh.r1 so delete confirmation must warn about 1 installed extension
          await hub.installPlugin(
            hub.catalogPlugins.firstWhere((p) => p.id == 'kei.zh.r1'),
          );
        });
        requests.clear();

        // Intercept clipboard calls cleanly
        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.binding.setSurfaceSize(const Size(1024, 768));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const ValueKey('open_repos_trigger'),
                    onPressed: () => showExtensionReposSheet(
                      ctx,
                      pluginHub: hub,
                    ),
                    child: const Text('打开仓库'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_repos_trigger')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('extension_repos_sheet')), findsOneWidget);
        expect(find.text('扩展仓库'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_repos_import_guoapp_btn')),
          findsNothing,
        );
        expect(find.textContaining('导入小果'), findsNothing);
        expect(find.textContaining('导入本地'), findsNothing);
        expect(find.text('星河漫库主仓'), findsOneWidget);
        // Repo count strictly excludes hidden NSFW entry (1 visible, 1 installed)
        expect(find.text('共 1 个扩展 · 已装 1 个'), findsOneWidget);

        // Repo icon uses PluginNetworkImage
        final repoImages = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(repoImages, hasLength(1));
        expect(repoImages.single.image, isA<PluginNetworkImage>());

        // Reject HTTP URL
        await tester.enterText(
          find.byKey(const ValueKey('plugin_repo_url_input')),
          'http://insecure.cadence.test/index.v2.json',
        );
        await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin_repo_error_banner')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('plugin_repo_error_banner')),
            matching: find.textContaining('HTTPS'),
          ),
          findsOneWidget,
        );

        // Reject duplicate URL
        await tester.enterText(
          find.byKey(const ValueKey('plugin_repo_url_input')),
          _repoAUrl,
        );
        await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('已存在'), findsOneWidget);

        // Add second HTTPS repo -> 0 script downloads
        await tester.enterText(
          find.byKey(const ValueKey('plugin_repo_url_input')),
          _repoBUrl,
        );
        await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
        await tester.pumpAndSettle();
        expect(find.text('极光社区仓库'), findsOneWidget);
        expect(requests, [_repoBUrl]);

        // Refresh all -> only index fetches, 0 script downloads
        requests.clear();
        await tester.tap(
          find.byKey(const ValueKey('extension_repos_refresh_all_btn')),
        );
        await tester.pumpAndSettle();
        expect(requests.toSet(), {_repoAUrl, _repoBUrl});

        // Copy URL
        await tester.tap(
          find.byKey(const ValueKey('extension_repo_copy_$_repoAUrl')),
        );
        await tester.pumpAndSettle();
        expect(copiedText, _repoAUrl);

        // Delete repo A -> must show secondary confirmation mentioning installed impact
        final revBeforeDelete = hub.catalogRevision;
        await tester.tap(
          find.byKey(const ValueKey('extension_repo_delete_$_repoAUrl')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除扩展仓库'), findsOneWidget);
        expect(find.textContaining('1 个已安装扩展'), findsOneWidget);
        expect(find.textContaining('撤销'), findsOneWidget);

        // Cancel first -> repo still present
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(hub.repositories.any((r) => r.repoUrl == _repoAUrl), isTrue);

        // Confirm delete -> repo removed & authorization revoked
        await tester.tap(
          find.byKey(const ValueKey('extension_repo_delete_$_repoAUrl')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('extension_repo_delete_confirm_btn')),
        );
        await tester.pumpAndSettle();

        expect(hub.repositories.any((r) => r.repoUrl == _repoAUrl), isFalse);
        expect(
          hub.installedPlugins.any((p) => p.repoUrl == _repoAUrl),
          isFalse,
        );
        expect(hub.catalogRevision, greaterThan(revBeforeDelete));
      },
    );
  });

  group('Multi-viewport, Light/Dark themes & <260x120 cold-start guards', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final viewport in const [
        (name: 'mobile_portrait_48dp_nav', size: Size(390, 844), navPad: 48.0, padBottom: 0.0),
        (name: 'mobile_portrait_safe_nav', size: Size(390, 844), navPad: 48.0, padBottom: 48.0),
        (name: 'mobile_landscape', size: Size(844, 390), navPad: 0.0, padBottom: 0.0),
        (name: 'tablet', size: Size(768, 1024), navPad: 0.0, padBottom: 0.0),
        (name: 'desktop_wide', size: Size(1280, 800), navPad: 0.0, padBottom: 0.0),
      ]) {
        testWidgets(
          'ExtensionsTabView & ExtensionReposPanel render with 0 overflow (${brightness.name}, ${viewport.name})',
          (tester) async {
            final env = (await tester.runAsync(_create1243Hub))!;
            addTearDown(() {
              env.hub.dispose();
              env.repoService.dispose();
              env.dio.close(force: true);
            });
            final filterCtrl = TextEditingController();
            final filterFocus = FocusNode();
            addTearDown(() {
              filterCtrl.dispose();
              filterFocus.dispose();
            });

            await tester.binding.setSurfaceSize(viewport.size);
            addTearDown(() => tester.binding.setSurfaceSize(null));

            final theme = brightness == Brightness.dark
                ? buildCadenceDarkTheme(SessionMode.solo)
                : buildCadenceLightTheme(SessionMode.solo);

            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport.size,
                    padding: EdgeInsets.only(bottom: viewport.padBottom),
                    viewPadding: EdgeInsets.only(bottom: viewport.navPad),
                  ),
                  child: Scaffold(
                    body: ExtensionsTabView(
                      pluginHub: env.hub,
                      sidePad: viewport.size.width >= 900 ? 28 : 12,
                      filterController: filterCtrl,
                      filterFocusNode: filterFocus,
                      onSelectExtension: (_) {},
                      onBrowseExtension: (_) {},
                      onOpenLanguageFilter: () {},
                      onOpenRepos: () {},
                      onOpenAddSubscription: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // Also verify ExtensionReposPanel in the same viewport & theme
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport.size,
                    padding: EdgeInsets.only(bottom: viewport.padBottom),
                    viewPadding: EdgeInsets.only(bottom: viewport.navPad),
                  ),
                  child: Scaffold(
                    body: ExtensionReposPanel(
                      pluginHub: env.hub,
                      onClose: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'survives 0x0 and 10x10 cold-start warmup and recovers cleanly at 390x844',
      (tester) async {
        final env = (await tester.runAsync(_create1243Hub))!;
        addTearDown(() {
          env.hub.dispose();
          env.repoService.dispose();
          env.dio.close(force: true);
        });
        final filterCtrl = TextEditingController();
        final filterFocus = FocusNode();
        addTearDown(() {
          filterCtrl.dispose();
          filterFocus.dispose();
        });

        for (final tiny in const [Size.zero, Size(10, 10)]) {
          await tester.binding.setSurfaceSize(tiny);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: ExtensionsTabView(
                  pluginHub: env.hub,
                  sidePad: 12,
                  filterController: filterCtrl,
                  filterFocusNode: filterFocus,
                  onSelectExtension: (_) {},
                  onBrowseExtension: (_) {},
                  onOpenLanguageFilter: () {},
                  onOpenRepos: () {},
                  onOpenAddSubscription: () {},
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('extension_store_sliver_list')),
          findsOneWidget,
        );
      },
    );
  });
}
