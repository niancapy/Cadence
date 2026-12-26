import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_isolate_engine.dart';
import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_meta_badges.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_runtime.dart';

String _sha(String value) => sha256.convert(utf8.encode(value)).toString();

void main() {
  setUpAll(() => buildQuickJs(directory: 'video_parity_quickjs_test'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('GuoappManifest & GuoappIndexEntry language parsing (V4)', () {
    Map<String, dynamic> baseManifest({Map<String, dynamic>? extra}) => {
          'id': 'guo_lang_demo',
          'name': '小果多语源',
          'version': '1.0.0',
          'runtime': 'js',
          'api': 1,
          'adult': false,
          'hosts': ['vod.example.com'],
          ...?extra,
        };

    test('parses lang / language / locale with default zh fallback', () {
      final defaultManifest = GuoappManifest.parse(jsonEncode(baseManifest()));
      expect(defaultManifest.lang, 'zh');
      expect(
        defaultManifest
            .toPluginManifest(
              repoUrl: 'https://repo.test/index.json',
              mainJsSha256: _sha('code'),
            )
            .lang,
        'zh',
      );
      expect(defaultManifest.toJson().containsKey('lang'), isFalse);

      final jaManifest = GuoappManifest.parse(
        jsonEncode(baseManifest(extra: {'lang': 'ja'})),
      );
      expect(jaManifest.lang, 'ja');
      expect(jaManifest.toJson()['lang'], 'ja');
      expect(
        jaManifest
            .toPluginManifest(
              repoUrl: 'https://repo.test/index.json',
              mainJsSha256: _sha('code'),
            )
            .lang,
        'ja',
      );

      final enManifest = GuoappManifest.parse(
        jsonEncode(baseManifest(extra: {'language': 'en-US'})),
      );
      expect(enManifest.lang, 'en');

      final zhTwManifest = GuoappManifest.parse(
        jsonEncode(baseManifest(extra: {'locale': 'zh_TW'})),
      );
      expect(zhTwManifest.lang, 'zh-Hant');

      // Priority order: lang > language > locale
      final priorityManifest = GuoappManifest.parse(
        jsonEncode(
          baseManifest(
            extra: {
              'lang': 'ko',
              'language': 'en-US',
              'locale': 'ja',
            },
          ),
        ),
      );
      expect(priorityManifest.lang, 'ko');

      // Bundle encode -> decode roundtrip preserves non-default lang
      final rawManifestBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(baseManifest(extra: {'lang': 'ja'}))),
      );
      final rawCodeBytes = Uint8List.fromList(
        utf8.encode('function getCatalog() { return { items: [] }; }'),
      );
      final bundle = GuoappModuleBundle.fromRawPair(
        manifestBytes: rawManifestBytes,
        codeBytes: rawCodeBytes,
      );
      final decodedBundle = GuoappModuleBundle.decode(bundle.encode());
      expect(decodedBundle.manifest.lang, 'ja');
      expect(decodedBundle, bundle);
    });

    test('GuoappIndexParser parses optional lang and zh-only filter honors it',
        () {
      final manifestSha = _sha('m');
      final mainSha = _sha('js');
      final indexJson = jsonEncode({
        'format': 1,
        'modules': [
          {
            'id': 'mod_default_zh',
            'name': '中文默认源',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'repo': 'owner/mod-zh',
            'tag': 'v1.0.0',
            'sha256': {'manifest.json': manifestSha, 'main.js': mainSha},
          },
          {
            'id': 'mod_ja',
            'name': '日剧源',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'lang': 'ja',
            'repo': 'owner/mod-ja',
            'tag': 'v1.0.0',
            'sha256': {'manifest.json': manifestSha, 'main.js': mainSha},
          },
          {
            'id': 'mod_en',
            'name': '美剧源',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'language': 'en-US',
            'repo': 'owner/mod-en',
            'tag': 'v1.0.0',
            'sha256': {'manifest.json': manifestSha, 'main.js': mainSha},
          },
          {
            'id': 'mod_tw',
            'name': '繁中源',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'locale': 'zh_TW',
            'repo': 'owner/mod-tw',
            'tag': 'v1.0.0',
            'sha256': {'manifest.json': manifestSha, 'main.js': mainSha},
          },
        ],
      });

      final entries = GuoappIndexParser.parse(indexJson);
      final byId = {for (final e in entries) e.id: e};
      expect(byId['mod_default_zh']!.lang, 'zh');
      expect(byId['mod_ja']!.lang, 'ja');
      expect(byId['mod_en']!.lang, 'en');
      expect(byId['mod_tw']!.lang, 'zh-Hant');

      final manifests = entries
          .map((e) => e.toPluginManifest(repoUrl: 'https://guo.test/index.json'))
          .toList();
      final zhOnly = manifests
          .where(
            (m) => ExtensionLanguageCatalog.matchesSelection(m.lang, {'zh'}),
          )
          .map((m) => m.id)
          .toSet();
      expect(zhOnly, {'mod_default_zh', 'mod_tw'});
    });

    test('rejects invalid control chars or non-string lang in guoapp manifests',
        () {
      for (final bad in <Object>[
        'zh\r\n',
        'ja\x00',
        123,
        'zh/cn',
        '__all__',
        'en\u00A0',
      ]) {
        expect(
          () => GuoappManifest.parse(
            jsonEncode(baseManifest(extra: {'lang': bad})),
          ),
          throwsFormatException,
          reason: 'Should reject bad guoapp lang: $bad',
        );
      }
    });
  });

  group('PluginManifest v1 optional fields (V4)', () {
    test('preserves optional lang, nsfw, description and round-trips toJson',
        () {
      final manifest = PluginManifest.fromJson({
        'id': 'v1_vod_zh',
        'name': 'v1 影视源',
        'version': '1.2.0',
        'type': 'video',
        'lang': 'zh_CN',
        'nsfw': true,
        'description': '仅支持搜索的 v1 影视源',
      }, repoUrl: 'https://v1.test/index.json');

      expect(manifest.schemaVersion, 1);
      expect(manifest.lang, 'zh-Hans');
      expect(manifest.nsfw, isTrue);
      expect(manifest.contentWarning, 'nsfw');
      expect(manifest.description, '仅支持搜索的 v1 影视源');

      final roundTripped = PluginManifest.fromJson(manifest.toJson());
      expect(roundTripped.lang, 'zh-Hans');
      expect(roundTripped.nsfw, isTrue);
      expect(roundTripped.contentWarning, 'nsfw');
      expect(roundTripped.description, '仅支持搜索的 v1 影视源');
    });

    test('rejects invalid optional v1 lang, nsfw type, or conflicting warning',
        () {
      expect(
        () => PluginManifest.fromJson({
          'id': 'v1_bad_lang',
          'name': 'Bad',
          'type': 'video',
          'lang': 'zh\n',
        }),
        throwsFormatException,
      );
      expect(
        () => PluginManifest.fromJson({
          'id': 'v1_bad_nsfw',
          'name': 'Bad',
          'type': 'video',
          'nsfw': 'yes',
        }),
        throwsFormatException,
      );
      expect(
        () => PluginManifest.fromJson({
          'id': 'v1_conflict',
          'name': 'Bad',
          'type': 'video',
          'nsfw': false,
          'contentWarning': 'nsfw',
        }),
        throwsFormatException,
      );
    });
  });

  group('MediaDetail optional metadata & cover headers/transform (V2)', () {
    const sampleTransform = {'type': 'reverseVerticalStrips', 'count': 4};

    test('parses coverHeaders, coverTransform, year, tags, status safely', () {
      final detail = MediaDetail.fromJson({
        'title': '星际剧场',
        'cover': 'https://img.cdn.test/poster.jpg',
        'desc': '科幻剧集简介',
        'coverHeaders': {
          'Referer': 'https://img.cdn.test/',
          'User-Agent': 'Cadence/1.0',
        },
        'coverTransform': sampleTransform,
        'year': 2024,
        'tags': ['科幻', '冒险', '科幻', '  '],
        'status': '连载中',
        'lines': [
          {
            'name': '主线路',
            'episodes': [
              {'epId': 'ep_1', 'title': '第1集'},
            ],
          },
        ],
      });

      expect(detail.coverHeaders, {
        'Referer': 'https://img.cdn.test/',
        'User-Agent': 'Cadence/1.0',
      });
      expect(
        detail.coverTransform,
        PluginImageTransform.fromJson(sampleTransform),
      );
      expect(detail.year, '2024');
      expect(detail.tags, ['科幻', '冒险']);
      expect(detail.status, '连载中');

      // Security Red Line 3: coverHeaders & coverTransform are NEVER serialized
      final encoded = detail.toJson();
      expect(encoded.containsKey('coverHeaders'), isFalse);
      expect(encoded.containsKey('coverTransform'), isFalse);
      expect(encoded['year'], '2024');
      expect(encoded['tags'], ['科幻', '冒险']);
      expect(encoded['status'], '连载中');
    });

    test('rejects invalid coverHeaders, orphan coverTransform, and bad meta',
        () {
      expect(
        () => MediaDetail.fromJson({
          'title': 'Bad Header',
          'coverHeaders': {'Bad Name': 'val'},
          'lines': const [],
        }),
        throwsFormatException,
      );
      expect(
        () => MediaDetail.fromJson({
          'title': 'Orphan Transform',
          'cover': '',
          'coverTransform': sampleTransform,
          'lines': const [],
        }),
        throwsFormatException,
      );
      expect(
        () => MediaDetail.fromJson({
          'title': 'Bad Year',
          'year': '2024\r\n',
          'lines': const [],
        }),
        throwsFormatException,
      );
      expect(
        () => MediaDetail.fromJson({
          'title': 'Bad Tags',
          'tags': 'not-a-list',
          'lines': const [],
        }),
        throwsFormatException,
      );
      expect(
        () => MediaDetail.fromJson({
          'title': 'Bad Status',
          'status': 'ok\x00',
          'lines': const [],
        }),
        throwsFormatException,
      );
    });

    test(
      'GuoappIsolateEngine extracts coverHeaders, coverReferer, year, tags, status in getDetail',
      () async {
        const manifestJson = '''
{
  "id": "guo_meta_vod",
  "name": "元数据测试源",
  "version": "1.0.0",
  "runtime": "js",
  "api": 1,
  "adult": false,
  "lang": "ja",
  "hosts": ["cdn.example.com"],
  "capabilities": ["search"]
}
''';
        const mainJs = '''
function categories() {
  return [{ id: "hot", name: "热门" }];
}
function catalogPage(page) {
  return { items: [], hasMore: false };
}
function search(page, keyword) {
  return { items: [], hasMore: false };
}
function detail(id) {
  return {
    drama: {
      id: "guo_meta_vod:" + id,
      title: "跨源防盗链剧集",
      cover: "https://img2.example.com/poster.jpg",
      description: "测试详情元数据透传",
      coverHeaders: { "X-Cover-Token": "tok-123" },
      coverReferer: "https://cdn.example.com/ref",
      year: 2023,
      tags: ["悬疑", "日剧", "悬疑"],
      status: "全12集"
    },
    chapters: [
      { id: "ch1", title: "第01集", line: "高清线路" }
    ]
  };
}
function resolveMedia(task) {
  return host.finishMedia({ url: "https://cdn.example.com/v.m3u8" });
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';
        final bundle = GuoappModuleBundle.fromRawPair(
          manifestBytes: Uint8List.fromList(utf8.encode(manifestJson)),
          codeBytes: Uint8List.fromList(utf8.encode(mainJs)),
        );
        final registration = bundle.manifest.toPluginManifest(
          repoUrl: PluginManifest.localRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );
        expect(registration.lang, 'ja');

        final engine = GuoappIsolateEngine(
          dio: Dio(),
          storage: MemoryStorage(),
          registration: registration,
          bundle: bundle,
          allowLoopbackForTest: true,
        );
        addTearDown(engine.dispose);

        final mediaId = GuoappKeyCodec.encode('ep-meta-1');
        final detail = await engine.getDetail(mediaId);
        expect(detail.title, '跨源防盗链剧集');
        expect(detail.cover, 'https://img2.example.com/poster.jpg');
        expect(detail.coverHeaders, {
          'X-Cover-Token': 'tok-123',
          'Referer': 'https://cdn.example.com/ref',
        });
        expect(detail.year, '2023');
        expect(detail.tags, ['悬疑', '日剧']);
        expect(detail.status, '全12集');
        expect(detail.lines.single.episodes.single.title, '第01集');
      },
    );
  });

  group('PluginHubController local import & diagnostics fixes (V5)', () {
    test('validateLocalPluginDraft mentions getStream for video scripts', () {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      final res = hub.validateLocalPluginDraft(
        name: '缺解析源',
        id: 'missing_stream',
        code: '''
globalThis.manifest = { id: 'missing_stream', name: '缺解析源', type: 'video' };
async function search() { return []; }
async function getDetail() { return { title: '', cover: '', desc: '', lines: [] }; }
''',
      );
      expect(res.isValid, isFalse);
      expect(res.error, contains('getStream'));
    });

    test('importLocalPlugin preserves full manifest fields on repoUrl normalize',
        () async {
      final hub = PluginHubController(
        onImportLocalPlugin: ({
          required String id,
          required String name,
          required String code,
        }) async {
          return PluginManifest(
            id: id,
            name: name,
            version: '2.4.0',
            type: 'video',
            repoUrl: '',
            schemaVersion: 2,
            lang: 'ja',
            nsfw: false,
            contentWarning: 'mixed',
            capabilities: const ['popular', 'search', 'detail', 'streams'],
            description: '完整保留的本地 Spec v2 影视源',
          );
        },
      );
      addTearDown(hub.dispose);

      const code = '''
globalThis.manifest = { schemaVersion: 2, id: 'local_v2_vod', name: '本地V2源', version: '2.4.0', mediaType: 'video', lang: 'ja', nsfw: false, capabilities: ['popular', 'search', 'detail', 'streams'] };
async function search() { return { items: [], hasNextPage: false }; }
async function getDetail() { return { title: '', cover: '', desc: '', lines: [] }; }
async function getStream() { return { url: 'https://cdn.test/a.m3u8', format: 'hls' }; }
''';
      final imported = await hub.importLocalPlugin(
        name: '本地V2源',
        id: 'local_v2_vod',
        code: code,
      );
      expect(imported.repoUrl, PluginManifest.localRepoUrl);
      expect(imported.schemaVersion, 2);
      expect(imported.lang, 'ja');
      expect(imported.contentWarning, 'mixed');
      expect(imported.capabilities, ['popular', 'search', 'detail', 'streams']);
      expect(imported.description, '完整保留的本地 Spec v2 影视源');
    });

    test('buildSanitizedDiagnostics renders 18+ (nsfw) for adult manifests',
        () {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      const adultPlugin = PluginManifest(
        id: 'adult_diag_vod',
        name: '成人诊断源',
        version: '1.0.0',
        type: 'video',
        repoUrl: 'https://repo.test/index.json',
        schemaVersion: 2,
        lang: 'ja',
        nsfw: true,
        contentWarning: 'nsfw',
      );
      final diag = hub.buildSanitizedDiagnostics(adultPlugin);
      expect(diag, contains('分级：18+ (nsfw)'));
    });
  });

  group('LocalCatalogItem defaults (V2 / V6)', () {
    test('defaults year to empty string instead of 2026 while preserving built-ins',
        () {
      const extItem = LocalCatalogItem(
        descriptor: SharedMediaDescriptor(
          pluginId: 'ext_vod',
          repoUrl: 'https://repo.test/index.json',
          mediaId: 'm1',
          lineIndex: 0,
          epId: 'ep1',
          title: '外部影片',
          episodeTitle: '第1集',
        ),
        sourceLabel: '外部源',
        subtitle: '简介',
        duration: Duration.zero,
        lines: [],
      );
      expect(extItem.year, isEmpty);
      expect(extItem.sourceLang, isEmpty);
      expect(extItem.sourceIsAdult, isFalse);

      expect(
        LocalCatalogItem.builtInCatalog.map((e) => e.year).toList(),
        ['2008', '2010', '2012'],
      );
      final detail = LocalCatalogItem.detailForBuiltIn('bbb_demo');
      expect(detail?.year, '2008');
      expect(detail?.tags, ['动画', '治愈', '1080P']);
    });
  });

  group('ExtensionNsfwFilter & matchesExtensionNsfwFilter', () {
    test('hard-blocks adult sources whenever showNsfw is false', () {
      for (final filter in ExtensionNsfwFilter.values) {
        expect(
          matchesExtensionNsfwFilter(
            isAdult: true,
            showNsfw: false,
            filter: filter,
          ),
          isFalse,
          reason: 'Adult must be hidden when showNsfw=false (filter=$filter)',
        );
        expect(
          matchesExtensionNsfwFilter(
            isAdult: false,
            showNsfw: false,
            filter: filter,
          ),
          isTrue,
        );
      }

      expect(
        matchesExtensionNsfwFilter(
          isAdult: true,
          showNsfw: true,
          filter: ExtensionNsfwFilter.all,
        ),
        isTrue,
      );
      expect(
        matchesExtensionNsfwFilter(
          isAdult: true,
          showNsfw: true,
          filter: ExtensionNsfwFilter.safeOnly,
        ),
        isFalse,
      );
      expect(
        matchesExtensionNsfwFilter(
          isAdult: false,
          showNsfw: true,
          filter: ExtensionNsfwFilter.safeOnly,
        ),
        isTrue,
      );
      expect(
        matchesExtensionNsfwFilter(
          isAdult: true,
          showNsfw: true,
          filter: ExtensionNsfwFilter.adultOnly,
        ),
        isTrue,
      );
      expect(
        matchesExtensionNsfwFilter(
          isAdult: false,
          showNsfw: true,
          filter: ExtensionNsfwFilter.adultOnly,
        ),
        isFalse,
      );
    });
  });

  group('ExtensionMetaBadges widget contract (light/dark, gating, order, overflow)',
      () {
    const adultGuoappManifest = PluginManifest(
      id: 'guo_adult_ja',
      name: '日语小果源',
      version: '1.0.0',
      type: 'video',
      repoUrl: 'https://guo.test/index.json',
      schemaVersion: 2,
      lang: 'ja',
      nsfw: true,
      contentWarning: 'nsfw',
      engine: 'guoapp',
    );

    const v1AllManifest = PluginManifest(
      id: 'legacy_v1_vod',
      name: '传统视频源',
      version: '1.0.0',
      type: 'video',
      repoUrl: PluginManifest.localRepoUrl,
      schemaVersion: 1,
      lang: 'all',
    );

    testWidgets(
      'enforces showNsfw dual gate and renders 18+ only when authorized or allowAdultPreview',
      (tester) async {
        const prefix = 'https://guo.test/index.json::guo_adult_ja';

        // 1. showNsfw == false -> NEVER render 18+
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionMetaBadges.fromManifest(
                adultGuoappManifest,
                showNsfw: false,
                keyPrefix: prefix,
              ),
            ),
          ),
        );
        expect(find.text('影视'), findsOneWidget);
        expect(find.text('日本語'), findsOneWidget);
        expect(find.byKey(const ValueKey('ext_badge_lang_$prefix')), findsOneWidget);
        expect(find.text('18+'), findsNothing);
        expect(find.byKey(const ValueKey('ext_badge_18plus_$prefix')), findsNothing);

        // 2. showNsfw == true -> renders 18+ with Semantics and exact ordering
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionMetaBadges.fromManifest(
                adultGuoappManifest,
                showNsfw: true,
                keyPrefix: prefix,
                trailingMeta: const Text('v1.0.0'),
              ),
            ),
          ),
        );
        expect(find.text('影视'), findsOneWidget);
        expect(find.text('日本語'), findsOneWidget);
        expect(find.text('18+'), findsOneWidget);
        expect(find.text('小果源'), findsOneWidget);
        expect(find.text('v1.0.0'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_$prefix')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('18+ 成人内容'), findsOneWidget);

        // Fixed horizontal order: 影视 -> 日本語 -> 18+ -> 小果源 -> v1.0.0
        final xType = tester.getTopLeft(find.text('影视')).dx;
        final xLang = tester.getTopLeft(find.text('日本語')).dx;
        final x18 = tester.getTopLeft(find.text('18+')).dx;
        final xGuo = tester.getTopLeft(find.text('小果源')).dx;
        final xVer = tester.getTopLeft(find.text('v1.0.0')).dx;
        expect(xType, lessThan(xLang));
        expect(xLang, lessThan(x18));
        expect(x18, lessThan(xGuo));
        expect(xGuo, lessThan(xVer));

        // 3. Strict dual gate: even with allowAdultPreview=true, showNsfw=false
        // NEVER renders the 18+ capsule (custom language badge key still renders).
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: const Scaffold(
              body: ExtensionMetaBadges(
                mediaType: 'video',
                lang: 'zh-Hant',
                isAdult: true,
                showNsfw: false,
                allowAdultPreview: true,
                adultBadgeKey: ValueKey('guoapp_preview_nsfw_badge'),
                languageBadgeKey: ValueKey('guoapp_preview_lang_badge'),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_badge')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('guoapp_preview_lang_badge')),
          findsOneWidget,
        );
        expect(find.text('繁中'), findsOneWidget);
        expect(find.text('18+'), findsNothing);
      },
    );

    testWidgets(
      'binds light & dark ColorScheme tokens and always shows v1/all language badge',
      (tester) async {
        for (final theme in [
          buildCadenceLightTheme(SessionMode.solo),
          buildCadenceDarkTheme(SessionMode.solo),
        ]) {
          final cs = theme.colorScheme;
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExtensionMetaBadges.fromManifest(
                      adultGuoappManifest,
                      showNsfw: true,
                      keyPrefix: 'theme_adult',
                    ),
                    ExtensionMetaBadges.fromManifest(
                      v1AllManifest,
                      showNsfw: false,
                      showSourceOrigin: true,
                      keyPrefix: 'theme_v1',
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final adultContainer = tester.widget<Container>(
            find.byKey(const ValueKey('ext_badge_18plus_theme_adult')),
          );
          final adultDec = adultContainer.decoration! as BoxDecoration;
          expect(adultDec.color, cs.errorContainer);
          expect(
            (adultDec.border! as Border).top.color,
            cs.error.withValues(alpha: 0.35),
          );

          final adultText = tester.widget<Text>(find.text('18+'));
          expect(adultText.style?.color, cs.onErrorContainer);

          // v1 / all language is always visible as 多语言 (never hidden or raw 'all')
          expect(
            find.byKey(const ValueKey('ext_badge_lang_theme_v1')),
            findsOneWidget,
          );
          expect(find.text('多语言'), findsOneWidget);
          expect(find.text('本地'), findsOneWidget);
          expect(find.text('all'), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'never overflows on extreme narrow viewports in both Wrap and singleLine modes',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 110,
                    child: ExtensionMetaBadges.fromManifest(
                      adultGuoappManifest,
                      showNsfw: true,
                      showSourceOrigin: true,
                      trailingMeta: const Text('超级长的仓库名称与版本号 v99.99.99'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const SizedBox(
                    width: 96,
                    child: ExtensionMetaBadges(
                      mediaType: 'video',
                      lang: 'pt-BR',
                      isAdult: true,
                      showNsfw: true,
                      singleLine: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: 240,
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '非常非常长的单源浏览页标题名称测试',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        ExtensionMetaBadges.fromManifest(
                          adultGuoappManifest,
                          showNsfw: true,
                          singleLine: true,
                          keyPrefix: 'browse',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        expect(find.byKey(const ValueKey('ext_badge_lang_browse')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_browse')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SoloHeroSection external hit thumbnails & Mihon badges', () {
    testWidgets(
      'renders 2:3 VideoPosterArtwork + ExtensionMetaBadges with showNsfw gate and zero overflow',
      (tester) async {
        const adultPlugin = PluginManifest(
          id: 'home_adult_vod',
          name: '成人日剧源',
          version: '1.0.0',
          type: 'video',
          repoUrl: 'https://home.test/index.json',
          schemaVersion: 2,
          lang: 'ja',
          nsfw: true,
          contentWarning: 'nsfw',
        );
        final hit = PluginSearchHit(
          plugin: adultPlugin,
          item: const MediaSearchItem(
            mediaId: 'vid_42',
            title: '超长测试剧集标题在320窄屏下也绝不溢出',
            cover: '',
            remark: '更新至12集',
          ),
        );
        final scopeKey = PluginHubController.pluginKey(
          adultPlugin.repoUrl,
          adultPlugin.id,
        );

        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Widget buildSection({required bool showNsfw}) => MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SoloHeroSection(
                    savedSoloMedia: null,
                    searchQuery: '测试',
                    builtInEnabled: false,
                    hasAnyEnabledSources: true,
                    externalHits: [hit],
                    showNsfw: showNsfw,
                    onPlaySolo: (_) {},
                    onClearSearch: () {},
                  ),
                ),
              ),
            );

        // showNsfw == false -> hides 18+ badge
        await tester.pumpWidget(buildSection(showNsfw: false));
        expect(
          find.byKey(const ValueKey('home_external_hit_home_adult_vod_vid_42')),
          findsOneWidget,
        );
        expect(find.byType(VideoPosterArtwork), findsOneWidget);
        expect(
          find.byKey(ValueKey('ext_badge_lang_home_$scopeKey')),
          findsOneWidget,
        );
        expect(find.text('日本語'), findsOneWidget);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_home_$scopeKey')),
          findsNothing,
        );
        expect(find.text('18+'), findsNothing);
        expect(tester.takeException(), isNull);

        // showNsfw == true -> displays 18+ badge cleanly with zero overflow
        await tester.pumpWidget(buildSection(showNsfw: true));
        expect(
          find.byKey(ValueKey('ext_badge_18plus_home_$scopeKey')),
          findsOneWidget,
        );
        expect(find.text('18+'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
