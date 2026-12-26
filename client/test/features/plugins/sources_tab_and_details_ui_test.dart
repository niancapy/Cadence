import 'dart:async';

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/features/plugins/widgets/language_filter_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/sources_tab_view.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repoA = 'https://repo-a.example/index.v2.json';
const _repoB = 'https://repo-b.example/index.v2.json';
const _sampleSha =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

PluginManifest _makePlugin({
  required String id,
  required String name,
  String repoUrl = _repoA,
  String type = 'comic',
  String lang = 'zh-Hans',
  String version = '1.2.0',
  int schemaVersion = 2,
  bool nsfw = false,
  List<String>? capabilities,
  String sha256 = _sampleSha,
  String description = '',
  Map<String, Object?>? origin,
  String engine = 'cadence',
}) {
  return PluginManifest(
    id: id,
    name: name,
    version: version,
    type: type,
    repoUrl: repoUrl,
    schemaVersion: schemaVersion,
    lang: lang,
    nsfw: nsfw,
    contentWarning: nsfw ? 'nsfw' : 'safe',
    capabilities: capabilities ??
        (type == 'comic'
            ? const ['popular', 'latest', 'search', 'detail', 'pages']
            : const ['popular', 'latest', 'search', 'detail', 'streams']),
    sha256: sha256,
    description: description,
    origin: origin,
    engine: engine,
  );
}

MediaSearchItem _makeItem(String id, String title) => MediaSearchItem(
      mediaId: id,
      title: title,
      cover: '',
      remark: '第 1 话',
    );

Widget _wrapApp(
  Widget child, {
  Brightness brightness = Brightness.light,
}) {
  return MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    darkTheme: buildCadenceDarkTheme(SessionMode.solo),
    themeMode:
        brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    home: child,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SourcesTabView', () {
    testWidgets(
      'groups last used, pinned, and languages (Chinese first) with multi-repo pin isolation and quick actions',
      (tester) async {
        final zhComic = _makePlugin(
          id: 'shared.source',
          name: '中文漫画甲',
          repoUrl: _repoA,
          type: 'comic',
          lang: 'zh-Hans',
        );
        final repoBSameId = _makePlugin(
          id: 'shared.source',
          name: '仓库乙同名源',
          repoUrl: _repoB,
          type: 'comic',
          lang: 'zh-Hans',
        );
        final enVideo = _makePlugin(
          id: 'en.vod',
          name: 'English Cinema',
          repoUrl: _repoA,
          type: 'video',
          lang: 'en',
        );
        final koComic = _makePlugin(
          id: 'ko.comic',
          name: '韩漫精选',
          repoUrl: _repoA,
          type: 'comic',
          lang: 'ko',
        );

        final clearedKeys = <String>[];
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [
            zhComic,
            repoBSameId,
            enVideo,
            koComic,
          ],
          onListInstalledPlugins: () async => [
            zhComic,
            repoBSameId,
            enVideo,
            koComic,
          ],
          onListRepoMetadata: () async => const [
            RepoMetadata(
              repoUrl: _repoA,
              schemaVersion: 2,
              name: '甲号扩展仓',
              pluginCount: 3,
            ),
            RepoMetadata(
              repoUrl: _repoB,
              schemaVersion: 2,
              name: '乙号扩展仓',
              pluginCount: 1,
            ),
          ],
          onClearSourceCache: (p) async {
            clearedKeys.add(PluginHubController.pluginKey(p.repoUrl, p.id));
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.recordSourceUsed(enVideo);

        PluginManifest? popularTarget;
        PluginManifest? latestTarget;
        PluginManifest? detailTarget;
        String? lastFeedback;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SourcesTabView(
                pluginHub: hub,
                sidePad: 16,
                onBrowsePopular: (p) => popularTarget = p,
                onBrowseLatest: (p) => latestTarget = p,
                onOpenDetails: (p) => detailTarget = p,
                onOpenLanguageFilter: () {},
                onOpenExtensionsTab: () {},
                onClearCacheFeedback: ({required message, required isError}) {
                  lastFeedback = message;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Last used section is visible; ko is hidden by default languages {zh, all, en, ja}.
        expect(
          find.byKey(const ValueKey('sources_section_last_used')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sources_section_lang_zh-Hans')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sources_section_lang_en')),
          findsOneWidget,
        );
        expect(find.text('韩漫精选'), findsNothing);
        expect(
          find.byKey(const ValueKey('sources_hidden_lang_banner')),
          findsOneWidget,
        );

        // Chinese section appears before English section vertically.
        final zhHeaderY = tester
            .getTopLeft(
              find.byKey(const ValueKey('sources_section_lang_zh-Hans')),
            )
            .dy;
        final enHeaderY = tester
            .getTopLeft(find.byKey(const ValueKey('sources_section_lang_en')))
            .dy;
        expect(zhHeaderY, lessThan(enHeaderY));

        // Clicking primary row opens Popular; clicking 最新 opens Latest.
        await tester.tap(
          find.byKey(ValueKey('source_row_$_repoA::${zhComic.id}')),
        );
        await tester.pump();
        expect(popularTarget?.repoUrl, _repoA);
        expect(popularTarget?.id, zhComic.id);

        await tester.tap(
          find.byKey(ValueKey('source_latest_btn_${_repoA}_${zhComic.id}')),
        );
        await tester.pump();
        expect(latestTarget?.repoUrl, _repoA);
        expect(latestTarget?.id, zhComic.id);

        // Pin (repoA, shared.source) -> does NOT pin (repoB, shared.source).
        await tester.tap(
          find.byKey(ValueKey('source_pin_btn_${_repoA}_${zhComic.id}')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('sources_section_pinned')),
          findsOneWidget,
        );
        expect(hub.isPluginPinned(zhComic), isTrue);
        expect(hub.isPluginPinned(repoBSameId), isFalse);

        // Overflow menu: Details -> Clear Cache -> Disable.
        await tester.tap(
          find.byKey(ValueKey('source_more_btn_${_repoA}_${zhComic.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('扩展详情'));
        await tester.pumpAndSettle();
        expect(detailTarget?.id, zhComic.id);

        await tester.tap(
          find.byKey(ValueKey('source_more_btn_${_repoA}_${zhComic.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('清除单源缓存'));
        await tester.pumpAndSettle();
        expect(clearedKeys, [PluginHubController.pluginKey(_repoA, zhComic.id)]);
        expect(lastFeedback, contains('已清除'));
        expect(hub.isPluginEnabled(zhComic), isTrue);

        await tester.tap(
          find.byKey(ValueKey('source_more_btn_${_repoA}_${zhComic.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('停用此内容源'));
        await tester.pumpAndSettle();
        expect(hub.isPluginEnabled(zhComic), isFalse);
        expect(find.text('中文漫画甲'), findsNothing);
        // Repo B with identical ID remains unaffected and enabled.
        expect(hub.isPluginEnabled(repoBSameId), isTrue);
        expect(find.text('仓库乙同名源'), findsOneWidget);

        // Ensure zero forbidden wording ("片源" / "同看" / "图源").
        expect(find.textContaining('片源'), findsNothing);
        expect(find.textContaining('同看'), findsNothing);
        expect(find.textContaining('图源'), findsNothing);
      },
    );

    testWidgets('hides adult sources everywhere when showNsfw is false', (
      tester,
    ) async {
      final safe = _makePlugin(
        id: 'safe.zh',
        name: '常规漫画源',
        lang: 'zh-Hans',
      );
      final adult = _makePlugin(
        id: 'adult.zh',
        name: '隐藏成人源',
        lang: 'zh-Hans',
        nsfw: true,
      );
      final hub = PluginHubController(
        onListCatalogPlugins: () async => [safe, adult],
        onListInstalledPlugins: () async => [safe, adult],
      );
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();

      hub.showNsfw = true;
      await hub.togglePluginPin(adult);
      await hub.recordSourceUsed(adult);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SourcesTabView(
              pluginHub: hub,
              sidePad: 16,
              onBrowsePopular: (_) {},
              onBrowseLatest: (_) {},
              onOpenDetails: (_) {},
              onOpenLanguageFilter: () {},
              onOpenExtensionsTab: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏成人源'), findsWidgets);

      // Turning off NSFW immediately removes adult source from lastUsed, pinned, and lang groups.
      hub.showNsfw = false;
      await tester.pumpAndSettle();
      expect(find.text('隐藏成人源'), findsNothing);
      expect(
        find.byKey(const ValueKey('sources_section_last_used')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('sources_section_pinned')),
        findsNothing,
      );
      expect(find.text('常规漫画源'), findsOneWidget);
    });

    testWidgets(
      'V1: routes search-only video sources directly to onBrowseSearch and renders Mihon language badges',
      (tester) async {
        final searchOnlyV2 = _makePlugin(
          id: 'vod.search_only',
          name: '纯搜索影视源',
          repoUrl: _repoA,
          type: 'video',
          lang: 'ja',
          capabilities: const ['search', 'detail', 'streams'],
        );
        final searchOnlyV1 = _makePlugin(
          id: 'vod.v1_multi',
          name: '经典多语影视源',
          repoUrl: _repoA,
          type: 'video',
          schemaVersion: 1,
          lang: 'all',
          capabilities: const ['search', 'detail', 'streams'],
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [searchOnlyV2, searchOnlyV1],
          onListInstalledPlugins: () async => [searchOnlyV2, searchOnlyV1],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        final searchTargets = <PluginManifest>[];
        final detailTargets = <PluginManifest>[];

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SourcesTabView(
                pluginHub: hub,
                sidePad: 16,
                onBrowsePopular: (_) {},
                onBrowseLatest: (_) {},
                onBrowseSearch: searchTargets.add,
                onOpenDetails: detailTargets.add,
                onOpenLanguageFilter: () {},
                onOpenExtensionsTab: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final v2Key =
            PluginHubController.pluginKey(_repoA, searchOnlyV2.id);
        final v1Key =
            PluginHubController.pluginKey(_repoA, searchOnlyV1.id);
        expect(find.byKey(ValueKey('ext_badge_lang_$v2Key')), findsOneWidget);
        expect(find.byKey(ValueKey('ext_badge_lang_$v1Key')), findsOneWidget);
        expect(find.text('日本語'), findsOneWidget);
        expect(find.text('多语言'), findsWidgets);
        // Never expose raw BCP-47 tags or old short codes.
        expect(find.text('JA'), findsNothing);
        expect(find.text('ja'), findsNothing);
        expect(find.text('all'), findsNothing);

        // Primary row tap routes to onBrowseSearch instead of onOpenDetails.
        await tester.tap(
          find.byKey(ValueKey('source_row_$_repoA::${searchOnlyV2.id}')),
        );
        await tester.pump();
        expect(searchTargets.map((p) => p.id), [searchOnlyV2.id]);
        expect(detailTargets, isEmpty);

        // Quick search button also routes to onBrowseSearch.
        await tester.tap(
          find.byKey(
            ValueKey('source_search_btn_${_repoA}_${searchOnlyV1.id}'),
          ),
        );
        await tester.pump();
        expect(
          searchTargets.map((p) => p.id),
          [searchOnlyV2.id, searchOnlyV1.id],
        );
        expect(detailTargets, isEmpty);
      },
    );

    testWidgets(
      'never exposes top-level 显示 18+ toggle and syncs ExtensionNsfwFilter with session showNsfw & scrubs long-press sheet on close',
      (tester) async {
        final safe = _makePlugin(
          id: 'safe.vod',
          name: '常规影视源',
          type: 'video',
          lang: 'zh',
        );
        final adult = _makePlugin(
          id: 'adult.vod',
          name: '夜间限制影视源',
          type: 'video',
          lang: 'ja',
          nsfw: true,
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safe, adult],
          onListInstalledPlugins: () async => [safe, adult],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SourcesTabView(
                pluginHub: hub,
                sidePad: 16,
                onBrowsePopular: (_) {},
                onBrowseLatest: (_) {},
                onBrowseSearch: (_) {},
                onOpenDetails: (_) {},
                onOpenLanguageFilter: () {},
                onOpenExtensionsTab: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final adultKey = PluginHubController.pluginKey(_repoA, adult.id);

        // Cold start: showNsfw is false, top-level 18+ toggle is ABSENT, sub-filter & adult source hidden.
        expect(hub.showNsfw, isFalse);
        expect(
          find.byKey(const ValueKey('sources_show_nsfw_toggle')),
          findsNothing,
        );
        expect(find.textContaining('显示 18+'), findsNothing);
        expect(find.textContaining('18+'), findsNothing);
        expect(
          find.byKey(const ValueKey('sources_nsfw_filter_all')),
          findsNothing,
        );
        expect(find.text('夜间限制影视源'), findsNothing);
        expect(find.byKey(ValueKey('ext_badge_18plus_$adultKey')), findsNothing);

        // Enable session showNsfw (controlled from Settings -> 扩展与内容安全).
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(hub.showNsfw, isTrue);
        expect(
          find.byKey(const ValueKey('sources_show_nsfw_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('sources_nsfw_filter_all')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sources_nsfw_filter_safeOnly')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sources_nsfw_filter_adultOnly')),
          findsOneWidget,
        );
        expect(find.text('常规影视源'), findsOneWidget);
        expect(find.text('夜间限制影视源'), findsOneWidget);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_$adultKey')),
          findsOneWidget,
        );
        expect(find.text('18+'), findsOneWidget);
        expect(find.text('NSFW'), findsNothing);

        // Filter: 常规 -> hides adult source.
        await tester.ensureVisible(
          find.byKey(const ValueKey('sources_nsfw_filter_safeOnly')),
        );
        await tester.tap(
          find.byKey(const ValueKey('sources_nsfw_filter_safeOnly')),
        );
        await tester.pumpAndSettle();
        expect(find.text('常规影视源'), findsOneWidget);
        expect(find.text('夜间限制影视源'), findsNothing);

        // Filter: 仅 18+ -> shows only adult source.
        await tester.ensureVisible(
          find.byKey(const ValueKey('sources_nsfw_filter_adultOnly')),
        );
        await tester.tap(
          find.byKey(const ValueKey('sources_nsfw_filter_adultOnly')),
        );
        await tester.pumpAndSettle();
        expect(find.text('常规影视源'), findsNothing);
        expect(find.text('夜间限制影视源'), findsOneWidget);

        // Long-press adult source shows badges in bottom sheet header & scrubs if showNsfw flips off.
        await tester.longPress(
          find.byKey(ValueKey('source_row_$_repoA::${adult.id}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('ext_badge_18plus_menu_$adultKey')),
          findsOneWidget,
        );
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.text('该内容源当前不可见'), findsOneWidget);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_menu_$adultKey')),
          findsNothing,
        );
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        // Filter chips vanished and filter reset to all; turning back on shows both safe & adult.
        expect(
          find.byKey(const ValueKey('sources_nsfw_filter_adultOnly')),
          findsNothing,
        );
        expect(find.text('夜间限制影视源'), findsNothing);
        expect(find.text('常规影视源'), findsOneWidget);

        hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(find.text('常规影视源'), findsOneWidget);
        expect(find.text('夜间限制影视源'), findsOneWidget);

        // Verify zero NSFW keys persisted in SharedPreferences.
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );
      },
    );
  });

  group('LanguageFilterSheet', () {
    testWidgets(
      'persists multi-select languages, excludes hidden NSFW from counts, and toggles per-source enablement',
      (tester) async {
        final zhSafe = _makePlugin(
          id: 'zh.safe',
          name: '国漫一号',
          lang: 'zh-Hans',
        );
        final zhAdult = _makePlugin(
          id: 'zh.adult',
          name: '隐藏成人一号',
          lang: 'zh-Hans',
          nsfw: true,
        );
        final frAdultOnly = _makePlugin(
          id: 'fr.adult',
          name: '隐藏法语成人',
          lang: 'fr',
          nsfw: true,
        );
        final koSafe = _makePlugin(
          id: 'ko.safe',
          name: '韩漫一号',
          lang: 'ko',
        );

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [
            zhSafe,
            zhAdult,
            frAdultOnly,
            koSafe,
          ],
          onListInstalledPlugins: () async => [
            zhSafe,
            zhAdult,
            frAdultOnly,
            koSafe,
          ],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    key: const ValueKey('open_lang_sheet'),
                    onPressed: () => showLanguageFilterSheet(
                      ctx,
                      pluginHub: hub,
                      mode: LanguageFilterMode.sources,
                    ),
                    child: const Text('打开语言筛选'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_lang_sheet')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('language_filter_sheet')),
          findsOneWidget,
        );
        expect(find.text('内容源语言筛选'), findsOneWidget);
        expect(find.text('常用语言'), findsOneWidget);
        expect(find.textContaining('图源'), findsNothing);
        // NSFW-only language `fr` must NOT appear; zh-Hans count must be 1 (excluding adult).
        expect(find.byKey(const ValueKey('language_toggle_fr')), findsNothing);
        expect(find.text('简中 · 1 个'), findsOneWidget);
        expect(find.text('한국어 · 1 个'), findsOneWidget);
        expect(find.textContaining('zh-Hans'), findsNothing);
        expect(find.textContaining('ko ·'), findsNothing);

        // Enable Korean via toggle and verify persistence.
        await tester.tap(find.byKey(const ValueKey('language_toggle_ko')));
        await tester.pumpAndSettle();
        expect(
          ExtensionLanguageCatalog.matchesSelection(
            'ko',
            hub.sourcePreferences.enabledLanguageKeys,
          ),
          isTrue,
        );

        // Presets: 仅中文 -> 全部语言 -> 常用
        await tester.tap(
          find.byKey(const ValueKey('language_preset_zh_only')),
        );
        await tester.pumpAndSettle();
        expect(hub.sourcePreferences.enabledLanguageKeys, const {'zh'});

        await tester.tap(find.byKey(const ValueKey('language_preset_all')));
        await tester.pumpAndSettle();
        expect(hub.sourcePreferences.isAllLanguagesEnabled, isTrue);

        // Expand zh-Hans in sources mode and toggle individual source checkbox.
        await tester.tap(find.byKey(const ValueKey('language_expand_zh-Hans')));
        await tester.pumpAndSettle();
        expect(find.text('国漫一号'), findsOneWidget);
        expect(find.text('隐藏成人一号'), findsNothing);

        // Turn on showNsfw live -> adult source appears with 18+ badge and updates count.
        final adultScopeKey =
            PluginHubController.pluginKey(_repoA, zhAdult.id);
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(find.text('简中 · 2 个'), findsOneWidget);
        expect(find.text('隐藏成人一号'), findsOneWidget);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_langsheet_$adultScopeKey')),
          findsOneWidget,
        );

        // Turn off showNsfw -> immediately hides adult source and restores count.
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.text('简中 · 1 个'), findsOneWidget);
        expect(find.text('隐藏成人一号'), findsNothing);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_langsheet_$adultScopeKey')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(
            ValueKey('language_source_toggle_${_repoA}_${zhSafe.id}'),
          ),
        );
        await tester.pumpAndSettle();
        expect(hub.isPluginEnabled(zhSafe), isFalse);

        // Verify persistence across a fresh SourcePreferencesController instance.
        final reloaded = SourcePreferencesController();
        addTearDown(reloaded.dispose);
        await reloaded.load();
        expect(reloaded.isAllLanguagesEnabled, isTrue);
      },
    );
  });

  group('ExtensionDetailsPanel & ExtensionDetailsPage', () {
    testWidgets(
      'displays metadata, clears single-source cache without disabling, copies sanitized diagnostics, and scrubs NSFW immediately',
      (tester) async {
        final clipboardHistory = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map;
              clipboardHistory.add(args['text'] as String);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final comic = _makePlugin(
          id: 'zh.details',
          name: '详情漫画源',
          lang: 'zh-Hans',
          description: '支持热门、最新与高清漫图',
          origin: const {
            'provider': 'keiyoushi',
            'pkg': 'eu.kanade.tachiyomi.extension.zh.demo',
            'commit': 'abcdef1234567890',
          },
        );
        final cleared = <String>[];
        var uninstalled = false;
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [comic],
          onListInstalledPlugins: () async => [comic],
          onClearSourceCache: (p) async => cleared.add(p.id),
          onUninstallPlugin: (_) async => uninstalled = true,
          onListRepoMetadata: () async => const [
            RepoMetadata(
              repoUrl: _repoA,
              schemaVersion: 2,
              name: '测试漫画仓库',
              pluginCount: 1,
            ),
          ],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        var popularOpened = false;
        var latestOpened = false;
        var closed = false;
        final feedbacks = <String>[];

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ExtensionDetailsPanel(
                plugin: comic,
                pluginHub: hub,
                isSidePane: true,
                onClose: () => closed = true,
                onBrowsePopular: (_) => popularOpened = true,
                onBrowseLatest: (_) => latestOpened = true,
                onStatusFeedback: ({required message, required isError}) {
                  feedbacks.add(message);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('详情漫画源'), findsOneWidget);
        expect(find.text('zh.details'), findsOneWidget);
        expect(find.text('v1.2.0'), findsOneWidget);
        expect(find.text('简体中文'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('extension_details_browse_popular_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_browse_latest_btn')),
        );
        expect(popularOpened, isTrue);
        expect(latestOpened, isTrue);

        // Pin switch
        await tester.tap(
          find.byKey(const ValueKey('extension_details_pin_switch')),
        );
        await tester.pumpAndSettle();
        expect(hub.isPluginPinned(comic), isTrue);

        // Clear single-source cache preserves installation and enablement.
        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_details_clear_cache_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_clear_cache_btn')),
        );
        await tester.pumpAndSettle();
        expect(cleared, ['zh.details']);
        expect(hub.isPluginInstalled(comic), isTrue);
        expect(hub.isPluginEnabled(comic), isTrue);

        // Copy SHA-256 and sanitized diagnostics (no raw URLs or credentials).
        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_details_copy_sha_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_copy_sha_btn')),
        );
        await tester.pump();
        expect(clipboardHistory.last, _sampleSha);

        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_details_copy_diag_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_copy_diag_btn')),
        );
        await tester.pump();
        final diag = clipboardHistory.last;
        expect(diag, contains('zh.details'));
        expect(diag, isNot(contains('https://')));
        expect(diag, isNot(contains('http://')));
        expect(diag, isNot(contains('Cookie')));
        expect(feedbacks, contains('已复制脱敏诊断信息'));

        // Side pane close button
        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_details_close_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_close_btn')),
        );
        expect(closed, isTrue);

        // Uninstall with confirmation dialog
        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_details_uninstall_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_uninstall_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plugin_uninstall_confirm_btn')),
        );
        await tester.pumpAndSettle();
        expect(uninstalled, isTrue);
      },
    );

    testWidgets(
      'immediately scrubs adult metadata when showNsfw turns off in details page',
      (tester) async {
        final adult = _makePlugin(
          id: 'adult.secret',
          name: '绝密成人扩展',
          nsfw: true,
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adult],
          onListInstalledPlugins: () async => [adult],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        await tester.pumpWidget(
          _wrapApp(
            ExtensionDetailsPage(
              plugin: adult,
              pluginHub: hub,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('绝密成人扩展'), findsWidgets);
        expect(find.text('adult.secret'), findsOneWidget);

        hub.showNsfw = false;
        await tester.pumpAndSettle();

        expect(find.text('绝密成人扩展'), findsNothing);
        expect(find.text('adult.secret'), findsNothing);
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extension_details_clear_cache_btn')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'V1 & B2: details panel renders 18+ badge/metric and exposes 源内搜索 for search-only video sources',
      (tester) async {
        final adultSearchOnly = _makePlugin(
          id: 'vod.adult_search',
          name: '纯搜索成人影视源',
          type: 'video',
          lang: 'en',
          nsfw: true,
          capabilities: const ['search', 'detail', 'streams'],
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adultSearchOnly],
          onListInstalledPlugins: () async => [adultSearchOnly],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        PluginManifest? searched;
        await tester.pumpWidget(
          _wrapApp(
            ExtensionDetailsPage(
              plugin: adultSearchOnly,
              pluginHub: hub,
              onBrowseSearch: (p) => searched = p,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scopeKey =
            PluginHubController.pluginKey(_repoA, adultSearchOnly.id);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_detail_$scopeKey')),
          findsOneWidget,
        );
        expect(find.text('English'), findsOneWidget);
        // Header badge + 3-column rating metric both show `18+` (never `NSFW`).
        expect(find.text('18+'), findsNWidgets(2));
        expect(find.text('NSFW'), findsNothing);

        expect(
          find.byKey(const ValueKey('extension_details_browse_popular_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('extension_details_browse_latest_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('extension_details_browse_search_btn')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('extension_details_browse_search_btn')),
        );
        await tester.pump();
        expect(searched?.id, adultSearchOnly.id);
      },
    );

    testWidgets(
      'V5: guoapp source without search capability displays clear Chinese notice in details panel',
      (tester) async {
        final guoappNoSearch = _makePlugin(
          id: 'guo.no_search',
          name: '无搜索小果源',
          type: 'video',
          lang: 'zh',
          engine: 'guoapp',
          capabilities: const ['popular', 'latest', 'search', 'detail', 'streams'],
        );
        const manifest = GuoappManifest(
          id: 'guo_no_search',
          name: '无搜索小果源',
          version: '1.0.0',
          api: 2,
          adult: false,
          lang: 'zh',
          hosts: ['vod.example.com'],
          capabilities: [],
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [guoappNoSearch],
          onListInstalledPlugins: () async => [guoappNoSearch],
          onReadGuoappManifest: (_) async => manifest,
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ExtensionDetailsPanel(
                plugin: guoappNoSearch,
                pluginHub: hub,
                isSidePane: true,
                onBrowsePopular: (_) {},
                onBrowseLatest: (_) {},
                onBrowseSearch: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('extension_details_guoapp_no_search_notice')),
          findsOneWidget,
        );
        expect(
          find.text('该小果源未声明搜索能力，建议浏览热门或最新'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extension_details_browse_search_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('extension_details_browse_popular_btn')),
          findsOneWidget,
        );
      },
    );
  });

  group('ExtensionBrowsePage (search mode, initialQuery, lastUsed, CancelToken)',
      () {
    testWidgets(
      'supports initialQuery search handoff, records lastUsed, pagination, and cancels in-flight token on revocation',
      (tester) async {
        final comic = _makePlugin(
          id: 'zh.browse',
          name: '探索漫源',
          lang: 'zh-Hans',
        );
        final observedQueries = <String>[];
        final observedPages = <int>[];
        final capturedTokens = <CancelToken>[];
        final pendingSecondSearch = Completer<MediaPageResult>();

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [comic],
          onListInstalledPlugins: () async => [comic],
          onBrowsePopular: (p, {int page = 1, cancelToken}) async => MediaPageResult(
            items: [_makeItem('pop_1', '热门第一作')],
            hasNextPage: false,
          ),
          onBrowseLatest: (p, {int page = 1, cancelToken}) async => MediaPageResult(
            items: [_makeItem('lat_1', '最新第一作')],
            hasNextPage: false,
          ),
          onSearchPluginPage: (p, keyword, {int page = 1, CancelToken? cancelToken}) {
            observedQueries.add(keyword);
            observedPages.add(page);
            if (cancelToken != null) capturedTokens.add(cancelToken);
            if (keyword == '阻塞词') {
              return pendingSecondSearch.future;
            }
            if (page == 1) {
              return Future.value(
                MediaPageResult(
                  items: [_makeItem('s1', '$keyword·第一卷')],
                  hasNextPage: true,
                ),
              );
            }
            return Future.value(
              MediaPageResult(
                items: [_makeItem('s2', '$keyword·第二卷')],
                hasNextPage: false,
              ),
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: comic,
              pluginHub: hub,
              initialQuery: '冒险',
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Automatically opened in search mode, ran query, and recorded lastUsed.
        expect(observedQueries, ['冒险']);
        expect(observedPages, [1]);
        expect(find.text('冒险·第一卷'), findsOneWidget);
        expect(hub.lastUsedVisibleSource?.id, comic.id);

        // Load next page of search results.
        await tester.ensureVisible(
          find.byKey(const ValueKey('extension_browse_load_more_btn')),
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_browse_load_more_btn')),
        );
        await tester.pumpAndSettle();
        expect(observedPages, [1, 2]);
        expect(find.text('冒险·第二卷'), findsOneWidget);

        // Switch to Popular and Latest segments.
        await tester.tap(
          find.byKey(const ValueKey('extension_browse_tab_popular')),
        );
        await tester.pumpAndSettle();
        expect(find.text('热门第一作'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('extension_browse_tab_latest')),
        );
        await tester.pumpAndSettle();
        expect(find.text('最新第一作'), findsOneWidget);

        // Switch back to Search, submit a blocking query, then revoke plugin -> CancelToken must cancel!
        await tester.tap(
          find.byKey(const ValueKey('extension_browse_tab_search')),
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('extension_browse_search_input')),
          '阻塞词',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();

        expect(capturedTokens.last.isCancelled, isFalse);

        await hub.setPluginEnabled(comic, false);
        await tester.pumpAndSettle();

        expect(capturedTokens.last.isCancelled, isTrue);
        expect(
          find.byKey(const ValueKey('extension_browse_revoked_notice')),
          findsOneWidget,
        );

        // Completing the late response must NOT render stale items.
        pendingSecondSearch.complete(
          MediaPageResult(
            items: [_makeItem('late', '迟到幽灵结果')],
            hasNextPage: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('迟到幽灵结果'), findsNothing);
      },
    );

    testWidgets(
      'never records lastUsed when opening an adult source with showNsfw false',
      (tester) async {
        final adult = _makePlugin(
          id: 'adult.browse',
          name: '禁止记录成人源',
          nsfw: true,
        );
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adult],
          onListInstalledPlugins: () async => [adult],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: adult,
              pluginHub: hub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(hub.sourcePreferences.lastUsedSource, isNull);
        expect(find.text('禁止记录成人源'), findsNothing);
        expect(
          find.byKey(const ValueKey('extension_browse_revoked_notice')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('ext_badge_lang_browse')), findsNothing);
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_browse')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'B2 & V2: browse AppBar shows Mihon language/18+ badges, scrubs on NSFW off, and forwards detail metadata to VideoDetailPage',
      (tester) async {
        final adultVideo = _makePlugin(
          id: 'vod.ja_adult',
          name: '日剧成人影视源',
          type: 'video',
          lang: 'ja',
          nsfw: true,
        );
        const detailHeaders = {'Referer': 'https://cdn.example/detail'};
        final detailTransform = PluginImageTransform.fromJson(const {
          'type': 'xorBytes',
          'key': 'ab',
          'keyEncoding': 'hex',
        });
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adultVideo],
          onListInstalledPlugins: () async => [adultVideo],
          onBrowsePopular: (p, {int page = 1, cancelToken}) async =>
              MediaPageResult(
            items: [
              const MediaSearchItem(
                mediaId: 'vid_1',
                title: '星海漫游',
                cover: 'https://list.example/cover.jpg',
                remark: '全 12 集',
              ),
            ],
            hasNextPage: false,
          ),
          onGetDetail: (p, mediaId) async => MediaDetail(
            title: '星海漫游',
            cover: 'https://cdn.example/poster.jpg',
            desc: '跨越银河的旅程',
            year: '2024',
            tags: const ['科幻', '冒险'],
            coverHeaders: detailHeaders,
            coverTransform: detailTransform,
            lines: const [
              PlayLine(
                name: '主线',
                episodes: [
                  EpisodeItem(epId: 'ep_1', title: '第 1 集'),
                ],
              ),
            ],
          ),
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: adultVideo,
              pluginHub: hub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ext_badge_lang_browse')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_browse')),
          findsOneWidget,
        );
        expect(find.text('日本語'), findsOneWidget);
        expect(find.text('18+'), findsOneWidget);

        // Tap item -> pushes VideoDetailPage with forwarded detail metadata & coverHeaders.
        await tester.tap(
          find.byKey(
            ValueKey('extension_browse_item_$_repoA::${adultVideo.id}::vid_1'),
          ),
        );
        await tester.pumpAndSettle();

        final detailPage = tester.widget<VideoDetailPage>(
          find.byType(VideoDetailPage),
        );
        expect(detailPage.item.year, '2024');
        expect(detailPage.item.tags, ['科幻', '冒险']);
        expect(detailPage.item.coverHeaders, detailHeaders);
        expect(detailPage.item.coverTransform, detailTransform);
        expect(detailPage.item.sourceLang, 'ja');
        expect(detailPage.item.sourceIsAdult, isTrue);

        // Pop back to browse page and turn off showNsfw -> AppBar badges scrubbed immediately.
        Navigator.of(tester.element(find.byType(VideoDetailPage))).pop();
        await tester.pumpAndSettle();

        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('ext_badge_lang_browse')), findsNothing);
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_browse')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('extension_browse_revoked_notice')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'V5: guoapp source lacking search capability shows Chinese guidance in search mode and lets user jump to popular',
      (tester) async {
        final guoappNoSearch = _makePlugin(
          id: 'guo.browse_no_search',
          name: '纯目录小果源',
          type: 'video',
          lang: 'zh',
          engine: 'guoapp',
          capabilities: const ['popular', 'latest', 'search', 'detail', 'streams'],
        );
        const manifest = GuoappManifest(
          id: 'guo_browse_no_search',
          name: '纯目录小果源',
          version: '1.0.0',
          api: 2,
          adult: false,
          lang: 'zh',
          hosts: ['vod.example.com'],
          capabilities: [],
        );
        var searchCalls = 0;
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [guoappNoSearch],
          onListInstalledPlugins: () async => [guoappNoSearch],
          onReadGuoappManifest: (_) async => manifest,
          onBrowsePopular: (p, {int page = 1, cancelToken}) async =>
              MediaPageResult(
            items: [_makeItem('pop_g1', '小果热门第一部')],
            hasNextPage: false,
          ),
          onSearchPluginPage: (p, q, {int page = 1, cancelToken}) async {
            searchCalls++;
            return const MediaPageResult(items: [], hasNextPage: false);
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: guoappNoSearch,
              pluginHub: hub,
              initialMode: ExtensionBrowseMode.search,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('extension_browse_guoapp_no_search_notice')),
          findsOneWidget,
        );
        expect(
          find.text('该小果源未声明搜索能力，建议浏览热门或最新'),
          findsOneWidget,
        );
        expect(searchCalls, 0);

        await tester.tap(
          find.byKey(
            const ValueKey('extension_browse_no_search_go_popular_btn'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('小果热门第一部'), findsOneWidget);
      },
    );
  });

  group('Multi-viewport, Light/Dark themes & Warm-up safety', () {
    final viewports = <({String label, Size size, double viewPaddingBottom})>[
      (label: 'mobile_portrait_390x844_nav48', size: const Size(390, 844), viewPaddingBottom: 48),
      (label: 'mobile_landscape_844x390', size: const Size(844, 390), viewPaddingBottom: 0),
      (label: 'tablet_768x1024', size: const Size(768, 1024), viewPaddingBottom: 0),
      (label: 'desktop_1280x800', size: const Size(1280, 800), viewPaddingBottom: 0),
    ];

    for (final brightness in Brightness.values) {
      for (final vp in viewports) {
        testWidgets(
          'renders SourcesTabView, LanguageFilterSheet, ExtensionDetailsPage & ExtensionBrowsePage cleanly at ${vp.label} (${brightness.name})',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = vp.size;
            tester.view.viewPadding = FakeViewPadding(
              bottom: vp.viewPaddingBottom,
            );
            tester.view.padding = const FakeViewPadding(bottom: 0);
            addTearDown(() {
              tester.view.resetDevicePixelRatio();
              tester.view.resetPhysicalSize();
              tester.view.resetViewPadding();
              tester.view.resetPadding();
            });

            final comic = _makePlugin(
              id: 'vp.comic',
              name: '超长名称漫画扩展测试条目用于验证窄屏省略与零溢出表现',
              lang: 'zh-Hans',
              nsfw: true,
              description: '测试多端布局安全区',
            );
            final video = _makePlugin(
              id: 'vp.video',
              name: '影视测试源',
              type: 'video',
              lang: 'en',
            );
            final hub = PluginHubController(
              onListCatalogPlugins: () async => [comic, video],
              onListInstalledPlugins: () async => [comic, video],
              onBrowsePopular: (p, {int page = 1, cancelToken}) async => MediaPageResult(
                items: [_makeItem('m1', '测试作品')],
                hasNextPage: false,
              ),
            );
            addTearDown(hub.dispose);
            await hub.loadSavedRepositories();
            hub.showNsfw = true;
            await hub.recordSourceUsed(comic);
            await hub.togglePluginPin(video);

            // 1. SourcesTabView + LanguageFilterSheet
            await tester.pumpWidget(
              _wrapApp(
                brightness: brightness,
                Scaffold(
                  body: Builder(
                    builder: (ctx) => SourcesTabView(
                      pluginHub: hub,
                      sidePad: vp.size.width >= 900 ? 24 : 12,
                      onBrowsePopular: (_) {},
                      onBrowseLatest: (_) {},
                      onOpenDetails: (_) {},
                      onOpenLanguageFilter: () => showLanguageFilterSheet(
                        ctx,
                        pluginHub: hub,
                        mode: LanguageFilterMode.sources,
                      ),
                      onOpenExtensionsTab: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            await tester.tap(
              find.byKey(const ValueKey('sources_lang_filter_chip')),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byKey(const ValueKey('language_filter_sheet')),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(const ValueKey('language_filter_close_btn')),
            );
            await tester.pumpAndSettle();

            // 2. ExtensionDetailsPage
            await tester.pumpWidget(
              _wrapApp(
                brightness: brightness,
                ExtensionDetailsPage(
                  plugin: comic,
                  pluginHub: hub,
                  onBrowsePopular: (_) {},
                  onBrowseLatest: (_) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 3. ExtensionBrowsePage (search open)
            await tester.pumpWidget(
              _wrapApp(
                brightness: brightness,
                ExtensionBrowsePage(
                  plugin: comic,
                  pluginHub: hub,
                  initialMode: ExtensionBrowseMode.search,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    for (final warmSize in [Size.zero, const Size(10, 10)]) {
      testWidgets(
        'ExtensionDetailsPage survives $warmSize warm-up and restores to 390x844',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = warmSize;
          addTearDown(() {
            tester.view.resetDevicePixelRatio();
            tester.view.resetPhysicalSize();
          });

          final comic = _makePlugin(id: 'warm.comic', name: '预热恢复漫画源');
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [comic],
            onListInstalledPlugins: () async => [comic],
          );
          addTearDown(hub.dispose);
          await hub.loadSavedRepositories();

          await tester.pumpWidget(
            _wrapApp(
              ExtensionDetailsPage(plugin: comic, pluginHub: hub),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('extension_details_page')),
            findsNothing,
          );

          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('extension_details_page')),
            findsOneWidget,
          );
          expect(find.text('预热恢复漫画源'), findsWidgets);
        },
      );
    }
  });
}
