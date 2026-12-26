import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/main.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/test_player.dart';
import '../../core/plugin/test_runtime.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

const _v2RepoUrl = 'https://store.cadence.test/index.v2.json';

class _PartialDeleteStorage extends MemoryStorage {
  final Set<String> failures = <String>{};

  @override
  Future<void> remove(String key) async {
    if (failures.contains('script') && key.startsWith('plugin.script:')) {
      throw StateError('disk busy');
    }
    await super.remove(key);
  }
}

Map<String, dynamic> _v2PluginEntry({
  required String id,
  required String name,
  required String mediaType,
  required String lang,
  String version = '1.0.0',
  bool nsfw = false,
  String sha = '',
  List<String>? capabilities,
  String scriptUrl = './script.js',
  String description = '',
}) {
  return {
    'schemaVersion': 2,
    'id': id,
    'name': name,
    'version': version,
    'mediaType': mediaType,
    'lang': lang,
    'nsfw': nsfw,
    'contentWarning': nsfw ? 'nsfw' : 'safe',
    'capabilities': capabilities ??
        [
          'popular',
          'latest',
          'search',
          'detail',
          mediaType == 'comic' ? 'pages' : 'streams',
        ],
    'scriptUrl': scriptUrl,
    'sha256': sha.isEmpty ? '0' * 64 : sha,
    if (description.isNotEmpty) 'description': description,
  };
}

List<int> _buildV2ComicScript({
  required String id,
  required String name,
  String version = '1.0.0',
  String lang = 'zh-Hans',
}) {
  final meta = {
    'schemaVersion': 2,
    'id': id,
    'name': name,
    'version': version,
    'mediaType': 'comic',
    'lang': lang,
    'nsfw': false,
    'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
  };
  return utf8.encode('''
globalThis.manifest = ${jsonEncode(meta)};
globalThis.getPopular = async (page = 1) => ({
  items: page === 1
    ? [{ mediaId: 'k1:cG9wMQ', title: '热门国漫第一话', cover: 'https://cdn.cadence.test/pop1.jpg', remark: '更新至120话', coverHeaders: { Referer: 'https://comic.cadence.test/', 'X-Cover-Token': 'p1' } }]
    : [{ mediaId: 'k1:cG9wMg', title: '热门国漫第二页', cover: 'https://cdn.cadence.test/pop2.jpg', remark: '连载中', coverHeaders: { Referer: 'https://comic.cadence.test/' } }],
  hasNextPage: page === 1
});
globalThis.getLatest = async (page = 1) => ({
  items: [{ mediaId: 'k1:bGF0ZXN0MQ', title: '最新连载漫作', cover: 'https://cdn.cadence.test/latest1.jpg', remark: '刚刚更新', coverHeaders: { Referer: 'https://latest.cadence.test/' } }],
  hasNextPage: false
});
globalThis.search = async (keyword) => ({
  items: [{ mediaId: 'k1:c2VhcmNoMQ', title: '星际迷航漫话 ' + keyword, cover: '', remark: '第12话' }],
  hasNextPage: false
});
globalThis.getDetail = async (mediaId) => ({
  title: '热门国漫第一话',
  cover: '',
  desc: '精彩奇幻冒险故事',
  author: '青禾',
  status: '连载中',
  tags: ['奇幻', '冒险'],
  chapters: [
    { chapter_id: 'k1:Y2gx', title: '第1话 启程', index: 0 },
    { chapter_id: 'k1:Y2gy', title: '第2话 远航', index: 1 }
  ]
});
globalThis.getChapterPages = async (comicId, chapterId) => ({
  pages: [{ index: 0, url: 'https://cdn.cadence.test/page0.jpg', httpHeaders: { Referer: 'https://comic.cadence.test/' } }]
});
''');
}

List<int> _buildV2VideoScript({
  required String id,
  required String name,
  String version = '1.0.0',
  String lang = 'zh',
}) {
  final meta = {
    'schemaVersion': 2,
    'id': id,
    'name': name,
    'version': version,
    'mediaType': 'video',
    'lang': lang,
    'nsfw': false,
    'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
  };
  return utf8.encode('''
globalThis.manifest = ${jsonEncode(meta)};
globalThis.getPopular = async (page = 1) => ({
  items: [{ mediaId: 'k1:dmlkMQ', title: '热门剧集影院', cover: 'https://cdn.cadence.test/vid1.jpg', remark: '更新至08集',
    coverHeaders: { Referer: 'https://video.cadence.test/' },
    coverTransform: { type: 'reverseVerticalStrips', count: 2 } }],
  hasNextPage: false
});
globalThis.getLatest = async (page = 1) => ({
  items: [{ mediaId: 'k1:dmlkMg', title: '最新上线剧集', cover: '', remark: 'HD' }],
  hasNextPage: false
});
globalThis.search = async (keyword) => ({
  items: [{ mediaId: 'k1:dmlkMQ', title: '热门剧集影院 ' + keyword, cover: '', remark: '1080P' }],
  hasNextPage: false
});
globalThis.getDetail = async (mediaId) => ({
  title: '热门剧集影院',
  cover: 'https://cdn.cadence.test/vid1.jpg',
  desc: '高分科幻剧集简介',
  lines: [{ name: '超清线路', episodes: [{ epId: 'k1:ZXAx', title: '第01集' }] }]
});
globalThis.getStream = async (mediaId, epId) => ({
  url: 'https://cdn.cadence.test/stream.m3u8',
  format: 'hls',
  httpHeaders: { Referer: 'https://video.cadence.test/' }
});
''');
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxTries = 80,
}) async {
  for (var i = 0; i < maxTries; i++) {
    await tester.pump();
    if (predicate()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  await tester.pump();
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'ext_v2_ui_quickjs'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Spec v2 Extension Store UI (250+ virtual list, filters, NSFW)', () {
    testWidgets(
        'search-only video sources open search from installed and update rows',
        (tester) async {
      const demo = demoVideo;
      PluginManifest video(String version) => PluginManifest(
            id: 'search_vod',
            name: '仅搜索影视源',
            version: version,
            type: 'video',
            repoUrl: _v2RepoUrl,
            schemaVersion: 2,
            lang: 'ja',
            nsfw: true,
            capabilities: const ['search', 'detail', 'streams'],
          );
      final current = video('1.0');
      final latest = video('2.0');
      final hub = PluginHubController(
        onListCatalogPlugins: () async => [current],
        onListInstalledPlugins: () async => [current],
        onCheckUpdates: (_) async => PluginUpdateCheckResult(updates: [
          PluginUpdateItem(
              repoUrl: _v2RepoUrl, current: current, latest: latest),
        ]),
        onSearchPluginPage: (plugin, keyword,
                {int page = 1, cancelToken}) async =>
            MediaPageResult(
          items: [
            MediaSearchItem(
                mediaId: 'v1', title: '${plugin.id} $keyword', cover: ''),
          ],
          hasNextPage: false,
        ),
      );
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();
      await installDemoVideo(hub);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: Scaffold(
          body: PluginHubPanel(pluginHub: hub, onPlayEpisode: (_, __) {}),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      expect(
          find.byKey(
              const ValueKey('ext_badge_lang_local://custom::mock_vod_demo')),
          findsOneWidget);
      expect(find.text('多语言'), findsOneWidget);
      expect(find.text(current.name), findsNothing);

      Future<void> search(PluginManifest plugin, String button) async {
        final browse =
            find.byKey(ValueKey('${button}_${plugin.repoUrl}_${plugin.id}'));
        await tester.ensureVisible(browse);
        await tester.tap(browse);
        await tester.pumpAndSettle();
        final page = tester
            .widget<ExtensionBrowsePage>(find.byType(ExtensionBrowsePage));
        expect(page.initialMode, ExtensionBrowseMode.search);
        expect(page.plugin.version, plugin.version);
        await tester.enterText(
          find.byKey(const ValueKey('extension_browse_search_input')),
          '星空',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('${plugin.id} 星空'), findsOneWidget);
        await tester
            .tap(find.byKey(const ValueKey('extension_browse_back_btn')));
        await tester.pumpAndSettle();
      }

      await search(demo, 'plugin_browse_btn');
      hub.showNsfw = true;
      await tester.pumpAndSettle();
      expect(find.text('日本語'), findsOneWidget);
      expect(
          find.byKey(
              const ValueKey('ext_badge_18plus_$_v2RepoUrl::search_vod')),
          findsOneWidget);
      await search(current, 'plugin_browse_btn');
      await hub.setPluginEnabled(current, false);
      await tester.pumpAndSettle();
      expect(
          find.byKey(
              const ValueKey('plugin_browse_btn_${_v2RepoUrl}_search_vod')),
          findsNothing);
      await hub.setPluginEnabled(current, true);
      await hub.checkForUpdates();
      await tester.pumpAndSettle();
      expect(
          find.byKey(
              const ValueKey('store_update_btn_${_v2RepoUrl}_search_vod')),
          findsOneWidget);
      expect(find.text('18+'), findsOneWidget);
      await search(current, 'store_browse_btn');
      hub.showNsfw = false;
      await tester.pump();
      expect(find.text(current.name), findsNothing);
      expect(find.text('18+'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
          'store badges and filters survive warm-up and resizing ($mode)',
          (tester) async {
        const source = PluginManifest(
          id: 'guo_vod',
          name: '小果影视源测试长标题',
          version: '1.0',
          type: 'video',
          engine: 'guoapp',
          repoUrl: _v2RepoUrl,
          schemaVersion: 2,
          lang: 'en',
          nsfw: true,
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await installDemoVideo(hub);
        hub.showNsfw = true;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.view.physicalSize = Size.zero;
        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          darkTheme: buildCadenceDarkTheme(SessionMode.solo),
          themeMode: mode,
          home: Scaffold(
            body: PluginHubPanel(pluginHub: hub, onPlayEpisode: (_, __) {}),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(10, 10);
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final size in const [
          Size(390, 844),
          Size(844, 390),
          Size(768, 1024),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          if (size.width == 390) {
            await tester
                .tap(find.byKey(const ValueKey('plugin_tab_extensions')));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('store_show_nsfw_toggle')),
              findsNothing,
            );
            final adultOnlyChip =
                find.byKey(const ValueKey('store_nsfw_filter_adultOnly'));
            await tester.ensureVisible(adultOnlyChip);
            await tester.tap(adultOnlyChip);
            await tester.pumpAndSettle();
          }
          expect(find.text('English'), findsOneWidget);
          expect(find.text('18+'), findsOneWidget);
          expect(find.text('小果源'), findsOneWidget);
          expect(find.text('1 / 2'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        hub.showNsfw = false;
        await tester.pump();
        expect(find.text(source.name), findsNothing);
        expect(find.text('共 1 个'), findsOneWidget);
      });
    }

    testWidgets(
        'subscribing 260-entry Spec v2 repo fetches 0 scripts, renders virtually, hides NSFW by default, and filters locally without triggering remote search',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final requests = <String>[];
      final catalogEntries = <Map<String, dynamic>>[
        _v2PluginEntry(
          id: 'kei.zh.manhuawu',
          name: '漫画屋中文站',
          mediaType: 'comic',
          lang: 'zh-Hans',
          scriptUrl: './manhuawu.js',
        ),
        _v2PluginEntry(
          id: 'kei.zh.twcomic',
          name: '繁中漫画精选',
          mediaType: 'comic',
          lang: 'zh-Hant',
          scriptUrl: './twcomic.js',
        ),
        _v2PluginEntry(
          id: 'kei.zh.cine',
          name: '极光中文影视',
          mediaType: 'video',
          lang: 'zh',
          scriptUrl: './cine.js',
        ),
        _v2PluginEntry(
          id: 'kei.en.mangadex',
          name: 'English Reader Hub',
          mediaType: 'comic',
          lang: 'en',
          scriptUrl: './en.js',
        ),
        _v2PluginEntry(
          id: 'kei.ja.raws',
          name: '日文原版漫库',
          mediaType: 'comic',
          lang: 'ja',
          scriptUrl: './ja.js',
        ),
        _v2PluginEntry(
          id: 'kei.ko.toon',
          name: '韩漫精选',
          mediaType: 'comic',
          lang: 'ko',
          scriptUrl: './ko.js',
        ),
        _v2PluginEntry(
          id: 'kei.zh.nsfw_secret',
          name: '成人限定漫画',
          mediaType: 'comic',
          lang: 'zh',
          nsfw: true,
          scriptUrl: './nsfw.js',
        ),
        for (var i = 0; i < 253; i++)
          _v2PluginEntry(
            id: 'kei.en.bulk_$i',
            name: 'Bulk Source #$i',
            mediaType: i.isEven ? 'comic' : 'video',
            lang: i % 5 == 0 ? 'ja' : 'en',
            nsfw: i == 10,
            scriptUrl: './bulk_$i.js',
          ),
      ];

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
                  'repo': {'id': 'kei-demo', 'name': 'Keiyoushi Demo'},
                  'plugins': catalogEntries,
                }),
              ),
            );
          },
        ),
      );
      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      var remoteSearchCalls = 0;
      final hub = PluginHubController(
        repositoryService: repoService,
        onListCatalogPlugins: repoService.listCatalogPlugins,
        onListInstalledPlugins: repoService.listInstalledPlugins,
        onInstallPlugin: (p) =>
            repoService.installPlugin(repoUrl: p.repoUrl, pluginId: p.id),
        onUninstallPlugin: (p) =>
            repoService.uninstallPlugin(repoUrl: p.repoUrl, pluginId: p.id),
        onSearchPlugin: (p, q) async {
          remoteSearchCalls++;
          return const [];
        },
      );
      await installDemoVideo(hub);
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
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Subscribe v2 repository via dialog -> auto-switches to 扩展商店
      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        _v2RepoUrl,
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();

      // Zero script downloads on subscribe; 260 catalog items, 0 v2 installed
      expect(requests, ['/index.v2.json']);
      expect(hub.catalogPlugins.length, 260);
      expect(await repoService.listInstalledPlugins(), isEmpty);

      // Virtualized rendering: only a small visible slice is materialized (not 260!)
      expect(
        find.byKey(const ValueKey('extension_store_sliver_list')),
        findsOneWidget,
      );
      final builtTiles = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('store_ext_tile_'),
      );
      expect(builtTiles.evaluate().length, lessThan(40));

      // Default hides the 2 NSFW entries (denominator strictly excludes hidden NSFW!)
      // and applies default common languages {zh, all, en, ja}, hiding the 1 'ko' entry.
      // 258 visible v2 + 1 fixture demo = 259 total visible; 257 matched v2 + 1 fixture = 258.
      expect(find.byKey(const ValueKey('store_filtered_count')), findsOneWidget);
      expect(find.text('258 / 259'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsNothing);
      expect(find.text('韩漫精选'), findsNothing);

      // Chinese sources are prioritized at the top of the available catalog
      expect(find.text('漫画屋中文站'), findsOneWidget);
      expect(find.text('繁中漫画精选'), findsOneWidget);
      expect(find.text('极光中文影视'), findsOneWidget);
      // Zero banned legacy copy
      expect(find.textContaining('片源'), findsNothing);
      expect(find.textContaining('同看'), findsNothing);

      // Persistent multi-select Language Filter: 仅中文 -> shows zh, zh-Hans, zh-Hant (3 safe v2 + 1 fixture installed)
      await tester.tap(find.byKey(const ValueKey('store_lang_filter_sheet_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('language_preset_zh_only')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('4 / 259'), findsOneWidget);
      expect(find.text('漫画屋中文站'), findsOneWidget);
      expect(find.text('繁中漫画精选'), findsOneWidget);
      expect(find.text('极光中文影视'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsNothing);

      // Top-level 显示 18+ toggle must NOT exist; enabling showNsfw via hub reveals hidden Chinese NSFW extension
      // (denominator now includes the 2 NSFW items -> 261)
      expect(find.byKey(const ValueKey('store_show_nsfw_toggle')), findsNothing);
      expect(find.textContaining('显示 18+'), findsNothing);
      hub.showNsfw = true;
      await tester.pumpAndSettle();
      expect(find.text('5 / 261'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsOneWidget);
      expect(find.text('18+'), findsOneWidget);
      expect(
          find.byKey(const ValueKey(
              'ext_badge_18plus_$_v2RepoUrl::kei.zh.nsfw_secret')),
          findsOneWidget);
      expect(find.textContaining('显示 18+'), findsNothing);
      expect(hub.showNsfw, isTrue);
      final adultOnly =
          find.byKey(const ValueKey('store_nsfw_filter_adultOnly'));
      final safeOnly = find.byKey(const ValueKey('store_nsfw_filter_safeOnly'));
      final all = find.byKey(const ValueKey('store_nsfw_filter_all'));
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      await tester.tap(safeOnly);
      await tester.pumpAndSettle();
      expect(find.text('4 / 261'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsNothing);
      await tester.tap(adultOnly);
      await tester.pumpAndSettle();
      expect(find.text('1 / 261'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsOneWidget);
      expect(find.text('漫画屋中文站'), findsNothing);
      expect(find.text(demoVideo.name), findsNothing);
      hub.showNsfw = false;
      await tester.pump();
      expect(adultOnly, findsNothing);
      expect(safeOnly, findsNothing);
      expect(all, findsNothing);
      expect(find.text('4 / 259'), findsOneWidget);
      hub.showNsfw = true;
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      expect(find.text('5 / 261'), findsOneWidget);

      // Toggle NSFW back OFF -> hidden NSFW immediately removed from list & denominator
      hub.showNsfw = false;
      await tester.pumpAndSettle();
      expect(hub.showNsfw, isFalse);
      expect(all, findsNothing);
      expect(find.text('4 / 259'), findsOneWidget);
      expect(find.text('成人限定漫画'), findsNothing);

      // Media filter: 影视 + 仅中文 -> 极光中文影视 + fixture demo video
      await tester.tap(find.byKey(const ValueKey('store_media_filter_video')));
      await tester.pumpAndSettle();
      expect(find.text('2 / 259'), findsOneWidget);
      expect(find.text('极光中文影视'), findsOneWidget);
      expect(find.text('漫画屋中文站'), findsNothing);

      // Reset media filter to 全部, enable 全部语言 -> reveals 韩漫精选 ('ko')
      await tester.tap(find.byKey(const ValueKey('store_media_filter_all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('store_lang_filter_sheet_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('language_preset_all')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('共 259 个'), findsOneWidget);

      // Local name filter input (200ms debounce) filters catalog without EVER invoking remote search
      await tester.enterText(
        find.byKey(const ValueKey('extension_store_filter_input')),
        '韩漫精选',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('1 / 259'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('store_ext_tile_$_v2RepoUrl::kei.ko.toon')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('extension_store_filter_clear_btn')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('extension_store_filter_input')),
        'Bulk Source #240',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('1 / 259'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('store_ext_tile_$_v2RepoUrl::kei.en.bulk_240')),
        findsOneWidget,
      );
      expect(remoteSearchCalls, 0);
    });
  });

  group('On-demand install, SHA-256 rejection, update, uninstall & revocation',
      () {
    testWidgets(
        'installs on demand with progress, blocks SHA-256 tampering without dirty state, reconciles cleanly after uninstall',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const goodId = 'kei.zh.good_comic';
      const badId = 'kei.zh.bad_sha';
      var goodVersion = '1.0.0';
      var goodBytes = _buildV2ComicScript(
        id: goodId,
        name: '可信国漫源',
        version: goodVersion,
      );
      final badBytes = _buildV2ComicScript(id: badId, name: '被篡改源');
      final installGate = Completer<void>();
      var gateNextGoodDownload = true;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final path = options.uri.path;
            if (path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'sec', 'name': 'Security Repo'},
                    'plugins': [
                      _v2PluginEntry(
                        id: goodId,
                        name: '可信国漫源',
                        mediaType: 'comic',
                        lang: 'zh-Hans',
                        version: goodVersion,
                        sha: sha256.convert(goodBytes).toString(),
                        scriptUrl: './good.js',
                      ),
                      _v2PluginEntry(
                        id: badId,
                        name: '被篡改源',
                        mediaType: 'comic',
                        lang: 'zh-Hans',
                        sha: 'a' * 64, // Deliberately mismatched SHA-256
                        scriptUrl: './bad.js',
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            if (path.endsWith('/good.js')) {
              if (gateNextGoodDownload) {
                gateNextGoodDownload = false;
                await installGate.future;
              }
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: goodBytes,
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: badBytes,
              ),
            );
          },
        ),
      );

      final storage = _PartialDeleteStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_v2RepoUrl);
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

      // Switch to Extensions tab
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();

      // 1. Tampered SHA-256 extension fails cleanly with friendly message & 0 dirty state
      await tester.tap(
        find.byKey(const ValueKey('store_install_btn_${_v2RepoUrl}_$badId')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_repo_error_banner')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin_repo_error_banner')),
          matching: find.textContaining('SHA-256'),
        ),
        findsOneWidget,
      );
      expect(await repoService.isPluginInstalled(_v2RepoUrl, badId), isFalse);
      expect(
        hub.installedPlugins.any((p) => p.id == badId),
        isFalse,
      );

      // 2. Valid extension shows lightweight installing spinner while downloading
      await tester.tap(
        find.byKey(const ValueKey('store_install_btn_${_v2RepoUrl}_$goodId')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('store_installing_${_v2RepoUrl}_$goodId')),
        findsOneWidget,
      );

      // Release download -> installs cleanly in core and UI
      installGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(await repoService.isPluginInstalled(_v2RepoUrl, goodId), isTrue);
      expect(hub.enabledComicPlugins.map((p) => p.id), contains(goodId));

      // 3. Publish v2.0.0 -> Check updates -> Single-plugin update inside Extensions Updates section
      goodVersion = '2.0.0';
      goodBytes = _buildV2ComicScript(
        id: goodId,
        name: '可信国漫源',
        version: goodVersion,
      );
      await tester.runAsync(() => hub.checkForUpdates());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('store_update_btn_${_v2RepoUrl}_$goodId')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('store_update_btn_${_v2RepoUrl}_$goodId')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('v2.0.0'), findsOneWidget);
      expect((await repoService.listInstalledPlugins()).single.version, '2.0.0');

      // 4. Uninstall even when cache file removal fails -> core & UI both revoke (zero ghost source)
      storage.failures.add('script');
      final revBeforeUninstall = hub.catalogRevision;
      await tester.tap(
        find.byKey(const ValueKey('plugin_uninstall_btn_${_v2RepoUrl}_$goodId')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_uninstall_confirm_btn')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(hub.catalogRevision, greaterThan(revBeforeUninstall));
      expect(await repoService.isPluginInstalled(_v2RepoUrl, goodId), isFalse);
      expect(hub.enabledComicPlugins.any((p) => p.id == goodId), isFalse);

      // Fresh hub rehydration confirms zero ghost sources
      final reopenedHub = createPluginHub(repoService);
      addTearDown(reopenedHub.dispose);
      await tester.runAsync(() => reopenedHub.loadSavedRepositories());
      expect(reopenedHub.installedPlugins.any((p) => p.id == goodId), isFalse);
      expect(reopenedHub.catalogPlugins.any((p) => p.id == goodId), isTrue);
    });

    testWidgets(
        'uninstalling a v2 extension immediately clears Explore search hits and blocks room LOAD_MEDIA',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const comicId = 'kei.zh.revoke_comic';
      const videoId = 'kei.zh.revoke_video';
      final comicBytes = _buildV2ComicScript(id: comicId, name: '撤权漫画源');
      final videoBytes = _buildV2VideoScript(id: videoId, name: '撤权影视源');

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final path = options.uri.path;
            if (path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'rev', 'name': 'Revoke Repo'},
                    'plugins': [
                      _v2PluginEntry(
                        id: comicId,
                        name: '撤权漫画源',
                        mediaType: 'comic',
                        lang: 'zh',
                        sha: sha256.convert(comicBytes).toString(),
                        scriptUrl: './comic.js',
                      ),
                      _v2PluginEntry(
                        id: videoId,
                        name: '撤权影视源',
                        mediaType: 'video',
                        lang: 'zh',
                        sha: sha256.convert(videoBytes).toString(),
                        scriptUrl: './video.js',
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: path.endsWith('/comic.js') ? comicBytes : videoBytes,
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(repoService);
      final localComic = createLocalComic(repoService);
      final comicHub = createComicHub(repoService, localComic);
      final player = Player(platformPlayer: TestPlayer());
      final localPlayer = LocalPlayerController(
        player: player,
        resolveStream: hub.resolveStream,
      );
      final syncSession = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        pluginRepository: repoService,
        videoCatalog: hub,
      );

      addTearDown(() async {
        syncSession.dispose();
        comicHub.dispose();
        localComic.dispose();
        localPlayer.dispose();
        await player.dispose();
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_v2RepoUrl);
        await hub.installPlugin(
          hub.catalogPlugins.firstWhere((p) => p.id == comicId),
        );
        await hub.installPlugin(
          hub.catalogPlugins.firstWhere((p) => p.id == videoId),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: hub,
              comicHub: comicHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Global Search -> search '星河'
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星河',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey(
                    'global_search_card_$_v2RepoUrl::$videoId::k1:dmlkMQ'))
                .evaluate()
                .isNotEmpty &&
            find
                .byKey(const ValueKey(
                    'global_search_card_$_v2RepoUrl::$comicId::k1:c2VhcmNoMQ'))
                .evaluate()
                .isNotEmpty,
      );

      expect(
        find.byKey(const ValueKey(
            'global_search_card_$_v2RepoUrl::$videoId::k1:dmlkMQ')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey(
            'global_search_card_$_v2RepoUrl::$comicId::k1:c2VhcmNoMQ')),
        findsOneWidget,
      );

      // Uninstall both extensions -> hits vanish & room authorization immediately rejects LOAD_MEDIA
      await tester.runAsync(() async {
        await hub.uninstallPlugin(
          hub.installedPlugins.firstWhere((p) => p.id == videoId),
        );
        await hub.uninstallPlugin(
          hub.installedPlugins.firstWhere((p) => p.id == comicId),
        );
      });
      await _pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey(
                'global_search_card_$_v2RepoUrl::$videoId::k1:dmlkMQ'))
            .evaluate()
            .isEmpty,
      );

      expect(
        find.byKey(const ValueKey(
            'global_search_card_$_v2RepoUrl::$videoId::k1:dmlkMQ')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey(
            'global_search_card_$_v2RepoUrl::$comicId::k1:c2VhcmNoMQ')),
        findsNothing,
      );

      const videoDescriptor = SharedMediaDescriptor(
        pluginId: videoId,
        repoUrl: _v2RepoUrl,
        mediaId: 'k1:dmlkMQ',
        lineIndex: 0,
        epId: 'k1:ZXAx',
        title: '热门剧集影院',
      );
      await expectLater(
        repoService.checkPlaybackAuthorization(videoDescriptor),
        throwsStateError,
      );
      await expectLater(
        repoService.checkComicAuthorization(
          repoUrl: _v2RepoUrl,
          pluginId: comicId,
        ),
        throwsStateError,
      );
      await expectLater(
        repoService.resolve(videoDescriptor),
        throwsStateError,
      );
    });
  });

  group('Popular / Latest browse pagination, coverHeaders & detail routing',
      () {
    for (final (replacement, inherits) in [
      ('https://cdn.cadence.test/detail.jpg', true),
      ('https://other.cadence.test/detail.jpg', false),
    ]) {
      testWidgets('video cover replacement on mobile: $replacement',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const plugin = PluginManifest(
          id: 'kei.zh.video',
          name: '浏览影源',
          version: '1.0.0',
          type: 'video',
          repoUrl: _v2RepoUrl,
          schemaVersion: 2,
          capabilities: ['popular', 'detail', 'streams'],
        );
        final item = MediaSearchItem.fromJson({
          'mediaId': 'k1:dmlkMQ',
          'title': '热门剧集影院',
          'cover': 'https://cdn.cadence.test/vid1.jpg',
          'coverTransform': {'type': 'reverseVerticalStrips', 'count': 2},
        });
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [plugin],
          onListInstalledPlugins: () async => [plugin],
          onBrowsePopular: (_, {int page = 1, cancelToken}) async =>
              MediaPageResult(items: [item], hasNextPage: false),
          onGetDetail: (_, __) async => MediaDetail(
            title: item.title,
            cover: replacement,
            desc: '',
            lines: const [
              PlayLine(name: '线路', episodes: [
                EpisodeItem(epId: 'k1:ZXAx', title: '第01集'),
              ]),
            ],
          ),
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ExtensionBrowsePage(
            plugin: plugin,
            pluginHub: hub,
            onPlayEpisode: (_, __) {},
          ),
        ));
        await tester.pumpAndSettle();
        final poster = find.byType(VideoPosterArtwork);
        expect(tester.widget<VideoPosterArtwork>(poster).coverTransform,
            item.coverTransform);
        await tester.tap(poster);
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage), findsOneWidget);
        final detail = tester.widget<VideoPosterArtwork>(poster);
        expect(detail.coverUrl, replacement);
        expect(detail.coverTransform, inherits ? item.coverTransform : null);
      });
    }

    testWidgets(
        'browses popular with pagination, switches to latest, passes coverHeaders, routes to ComicDetailPage and VideoDetailPage, and clears on revocation',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const comicId = 'kei.zh.browse_comic';
      const videoId = 'kei.zh.browse_video';
      final comicBytes = _buildV2ComicScript(id: comicId, name: '浏览漫源');
      final videoBytes = _buildV2VideoScript(id: videoId, name: '浏览影源');

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final path = options.uri.path;
            if (path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'br', 'name': 'Browse Repo'},
                    'plugins': [
                      _v2PluginEntry(
                        id: comicId,
                        name: '浏览漫源',
                        mediaType: 'comic',
                        lang: 'zh-Hans',
                        sha: sha256.convert(comicBytes).toString(),
                        scriptUrl: './comic.js',
                      ),
                      _v2PluginEntry(
                        id: videoId,
                        name: '浏览影源',
                        mediaType: 'video',
                        lang: 'zh',
                        sha: sha256.convert(videoBytes).toString(),
                        scriptUrl: './video.js',
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: path.endsWith('/comic.js') ? comicBytes : videoBytes,
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(repoService);
      final localComic = createLocalComic(repoService);
      final comicHub = createComicHub(repoService, localComic);
      final player = Player(platformPlayer: TestPlayer());
      final localPlayer = LocalPlayerController(
        player: player,
        resolveStream: hub.resolveStream,
      );
      final syncSession = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        pluginRepository: repoService,
        videoCatalog: hub,
      );

      addTearDown(() async {
        syncSession.dispose();
        comicHub.dispose();
        localComic.dispose();
        localPlayer.dispose();
        await player.dispose();
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_v2RepoUrl);
        await hub.installPlugin(
          hub.catalogPlugins.firstWhere((p) => p.id == comicId),
        );
        await hub.installPlugin(
          hub.catalogPlugins.firstWhere((p) => p.id == videoId),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_test',
            pluginHub: hub,
            comicHub: comicHub,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open「扩展」tab -> tap Browse on 浏览漫源
      await tester.tap(find.text('扩展'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin_browse_btn_${_v2RepoUrl}_$comicId')),
      );
      await _pumpUntil(
        tester,
        () => find.text('热门国漫第一话').evaluate().isNotEmpty,
      );

      expect(find.byKey(const ValueKey('extension_browse_page')), findsOneWidget);
      expect(find.text('热门国漫第一话'), findsOneWidget);

      // Verify the cover provider receives the per-item headers (Red Line 6).
      final comicImg = tester.widget<Image>(find.byType(Image).first);
      final netImg = comicImg.image as NetworkImage;
      expect(netImg.headers, {
        'Referer': 'https://comic.cadence.test/',
        'X-Cover-Token': 'p1',
      });

      // Pagination: tap 加载更多 -> loads page 2
      await tester.tap(
        find.byKey(const ValueKey('extension_browse_load_more_btn')),
      );
      await _pumpUntil(
        tester,
        () => find.text('热门国漫第二页').evaluate().isNotEmpty,
      );
      expect(find.text('热门国漫第二页'), findsOneWidget);
      expect(find.text('已显示全部内容'), findsOneWidget);

      // Tap comic card -> opens ComicDetailPage directly
      await tester.tap(
        find.byKey(
          const ValueKey('extension_browse_item_$_v2RepoUrl::$comicId::k1:cG9wMQ'),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(ComicDetailPage).evaluate().isNotEmpty,
      );
      expect(find.byType(ComicDetailPage), findsOneWidget);
      expect(find.text('第1话 启程'), findsOneWidget);

      // Back to browse page -> switch to 最新 tab
      await tester.tap(find.byKey(const ValueKey('comic_detail_back_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('extension_browse_tab_latest')),
      );
      await _pumpUntil(
        tester,
        () => find.text('最新连载漫作').evaluate().isNotEmpty,
      );
      expect(find.text('最新连载漫作'), findsOneWidget);

      // Disabling extension while BrowsePage is open immediately clears items and shows revoked notice
      await tester.runAsync(() async {
        await hub.setPluginEnabled(
          hub.installedPlugins.firstWhere((p) => p.id == comicId),
          false,
        );
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('extension_browse_revoked_notice')),
        findsOneWidget,
      );
      expect(find.text('最新连载漫作'), findsNothing);

      // Go back -> open Video extension browse -> tap video card -> VideoDetailPage
      await tester.tap(find.byKey(const ValueKey('extension_browse_back_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin_browse_btn_${_v2RepoUrl}_$videoId')),
      );
      await _pumpUntil(
        tester,
        () => find.text('热门剧集影院').evaluate().isNotEmpty,
      );
      expect(find.text('热门剧集影院'), findsOneWidget);
      final poster = find.byType(VideoPosterArtwork);
      final listCover = tester.widget<VideoPosterArtwork>(poster);
      expect(listCover.coverTransform?.type, 'reverseVerticalStrips');

      await tester.tap(
        find.byKey(
          const ValueKey('extension_browse_item_$_v2RepoUrl::$videoId::k1:dmlkMQ'),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.byType(VideoDetailPage).evaluate().isNotEmpty,
      );
      expect(find.byType(VideoDetailPage), findsOneWidget);
      expect(find.text('第01集'), findsOneWidget);
      // The final detail frame starts a cover request through Dio.
      await tester.pumpAndSettle();
      final detailCover = tester.widget<VideoPosterArtwork>(poster);
      expect(detailCover.coverUrl, listCover.coverUrl);
      expect(detailCover.coverTransform, listCover.coverTransform);
    });
  });

  group('4-viewport responsive & Android 48dp nav bar safe area + tiny guard',
      () {
    final viewports = <({String label, Size size, double bottomViewPadding, double bottomPadding})>[
      (label: '1280x800 desktop', size: const Size(1280, 800), bottomViewPadding: 0, bottomPadding: 0),
      (label: '390x844 mobile portrait (48dp 3-button nav, padding=48)', size: const Size(390, 844), bottomViewPadding: 48, bottomPadding: 48),
      (label: '390x844 mobile portrait (48dp 3-button nav, padding=0)', size: const Size(390, 844), bottomViewPadding: 48, bottomPadding: 0),
      (label: '844x390 mobile landscape', size: const Size(844, 390), bottomViewPadding: 24, bottomPadding: 24),
      (label: '320x700 ultra-narrow', size: const Size(320, 700), bottomViewPadding: 48, bottomPadding: 0),
    ];

    for (final vp in viewports) {
      testWidgets('PluginHubPanel & ExtensionBrowsePage zero overflow at ${vp.label}',
          (tester) async {
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final samplePlugin = const PluginManifest(
          id: 'kei.zh.resp_demo',
          name: '超长名称中文漫画与影视综合扩展源',
          version: '1.6.12',
          type: 'comic',
          repoUrl: _v2RepoUrl,
          schemaVersion: 2,
          lang: 'zh-Hans',
          nsfw: false,
          capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
        );
        final extraCatalog = [
          samplePlugin,
          for (var i = 0; i < 60; i++)
            PluginManifest(
              id: 'kei.en.src_$i',
              name: 'Extension $i',
              version: '1.0.$i',
              type: i.isEven ? 'comic' : 'video',
              repoUrl: _v2RepoUrl,
              schemaVersion: 2,
              lang: i % 3 == 0 ? 'zh' : 'en',
              nsfw: false,
              capabilities: [
                'popular',
                'latest',
                'search',
                'detail',
                i.isEven ? 'pages' : 'streams',
              ],
            ),
        ];

        final hub = PluginHubController(
          onListCatalogPlugins: () async => extraCatalog,
          onListInstalledPlugins: () async => [samplePlugin],
          onBrowsePopular: (_, {int page = 1, cancelToken}) async => const MediaPageResult(
            items: [
              MediaSearchItem(
                mediaId: 'k1:bTE',
                title: '响应式测试作品标题',
                cover: '',
                remark: '第10话',
              ),
            ],
            hasNextPage: true,
          ),
          onBrowseLatest: (_, {int page = 1, cancelToken}) async =>
              const MediaPageResult(items: [], hasNextPage: false),
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details);
        };
        addTearDown(() => FlutterError.onError = prevOnError);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: MediaQuery(
              data: MediaQueryData(
                size: vp.size,
                viewPadding: EdgeInsets.only(bottom: vp.bottomViewPadding),
                padding: EdgeInsets.only(bottom: vp.bottomPadding),
              ),
              child: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Check Sources tab -> Extensions tab -> Global Search -> Browse page
        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin_tab_sources')));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
        await tester.pumpAndSettle();

        // Push ExtensionBrowsePage and check zero overflow there too
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: MediaQuery(
              data: MediaQueryData(
                size: vp.size,
                viewPadding: EdgeInsets.only(bottom: vp.bottomViewPadding),
                padding: EdgeInsets.only(bottom: vp.bottomPadding),
              ),
              child: ExtensionBrowsePage(
                plugin: samplePlugin,
                pluginHub: hub,
                onPlayEpisode: (_, __) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(errors, isEmpty, reason: 'Errors at ${vp.label}: $errors');
      });
    }

    testWidgets('tiny Android warm-up viewport (<260x120) renders safely without overflow',
        (tester) async {
      const tiny = Size(200, 100);
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final hub = PluginHubController();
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
    });

    testWidgets(
        'ExtensionBrowsePage renders non-empty comic titles inside card bounds in light/dark themes with and without cover across 4 viewports + 10x10 warm-up recovery',
        (tester) async {
      const plugin = PluginManifest(
        id: 'kei.zh.zerobyw',
        name: 'zero搬运网',
        version: '1.6.2',
        type: 'comic',
        repoUrl: _v2RepoUrl,
        schemaVersion: 2,
        lang: 'zh',
        capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
      );
      const items = [
        MediaSearchItem(
          mediaId: 'k1:cover1',
          title: '离去者日渐疏远',
          cover: 'https://img.example/cover1.jpg',
        ),
        MediaSearchItem(
          mediaId: 'k1:nocover2',
          title: '描绘直至生命尽头',
          cover: '',
        ),
      ];
      final hub = PluginHubController(
        onListCatalogPlugins: () async => [plugin],
        onListInstalledPlugins: () async => [plugin],
        onBrowsePopular: (_, {int page = 1, cancelToken}) async =>
            const MediaPageResult(items: items, hasNextPage: false),
        onBrowseLatest: (_, {int page = 1, cancelToken}) async =>
            const MediaPageResult(items: items, hasNextPage: false),
      );
      addTearDown(() {
        hub.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await hub.loadSavedRepositories();

      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = oldHandler);

      for (final isDark in [false, true]) {
        for (final size in const [
          Size(10, 10),
          Size(390, 844),
          Size(844, 390),
          Size(768, 1024),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MaterialApp(
              theme: isDark
                  ? buildCadenceDarkTheme(SessionMode.solo)
                  : buildCadenceLightTheme(SessionMode.solo),
              home: ExtensionBrowsePage(
                plugin: plugin,
                pluginHub: hub,
                onPlayEpisode: (_, __) {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (size.width >= 260 && size.height >= 120) {
            for (final item in items) {
              final cardFinder = find.byKey(
                ValueKey(
                  'extension_browse_item_${plugin.repoUrl}::${plugin.id}::${item.mediaId}',
                ),
              );
              final titleFinder = find.descendant(
                of: cardFinder,
                matching: find.text(item.title),
              );
              expect(cardFinder, findsOneWidget);
              expect(titleFinder, findsOneWidget);
              final cardRect = tester.getRect(cardFinder);
              final titleRect = tester.getRect(titleFinder);
              expect(titleRect.width, greaterThan(0));
              expect(titleRect.height, greaterThan(0));
              expect(titleRect.left, greaterThanOrEqualTo(cardRect.left));
              expect(titleRect.right, lessThanOrEqualTo(cardRect.right + 0.5));
              expect(titleRect.top, greaterThanOrEqualTo(cardRect.top));
              expect(titleRect.bottom, lessThanOrEqualTo(cardRect.bottom + 0.5));
            }
          }
        }
      }
      expect(errors, isEmpty, reason: 'Unexpected layout errors: $errors');
    });
  });
}
