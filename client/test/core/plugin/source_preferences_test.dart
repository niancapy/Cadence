import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ExtensionLanguageCatalog', () {
    test('normalizes BCP-47 tags and maps 30+ languages to Chinese display names',
        () {
      expect(ExtensionLanguageCatalog.normalizeTag(''), 'all');
      expect(ExtensionLanguageCatalog.normalizeTag('ALL'), 'all');
      expect(ExtensionLanguageCatalog.normalizeTag('zh-hans'), 'zh-Hans');
      expect(ExtensionLanguageCatalog.normalizeTag('zh_CN'), 'zh-Hans');
      expect(ExtensionLanguageCatalog.normalizeTag('zh-hant'), 'zh-Hant');
      expect(ExtensionLanguageCatalog.normalizeTag('zh-TW'), 'zh-Hant');
      expect(ExtensionLanguageCatalog.normalizeTag('en-US'), 'en');
      expect(ExtensionLanguageCatalog.normalizeTag('jp'), 'ja');
      expect(ExtensionLanguageCatalog.normalizeTag('pt_br'), 'pt-BR');
      expect(ExtensionLanguageCatalog.normalizeTag('es_419'), 'es-419');

      expect(ExtensionLanguageCatalog.broadGroupKey('zh-Hans'), 'zh');
      expect(ExtensionLanguageCatalog.broadGroupKey('zh-Hant'), 'zh');
      expect(ExtensionLanguageCatalog.broadGroupKey('pt-BR'), 'pt');
      expect(ExtensionLanguageCatalog.broadGroupKey('en-GB'), 'en');

      final expectedLabels = <String, String>{
        'all': '多语言',
        'zh': '中文',
        'zh-Hans': '简体中文',
        'zh-Hant': '繁体中文',
        'en': '英语',
        'ja': '日语',
        'ko': '韩语',
        'fr': '法语',
        'es': '西班牙语',
        'es-419': '拉美西班牙语',
        'pt': '葡萄牙语',
        'pt-BR': '巴西葡萄牙语',
        'de': '德语',
        'it': '意大利语',
        'ru': '俄语',
        'ar': '阿拉伯语',
        'id': '印尼语',
        'th': '泰语',
        'vi': '越南语',
        'tr': '土耳其语',
        'pl': '波兰语',
        'uk': '乌克兰语',
        'nl': '荷兰语',
        'cs': '捷克语',
        'ro': '罗马尼亚语',
        'hu': '匈牙利语',
        'el': '希腊语',
        'he': '希伯来语',
        'hi': '印地语',
        'ms': '马来语',
        'fil': '菲律宾语',
        'fa': '波斯语',
      };
      expect(expectedLabels.length, greaterThanOrEqualTo(30));
      for (final entry in expectedLabels.entries) {
        expect(
          ExtensionLanguageCatalog.displayName(entry.key),
          entry.value,
          reason: entry.key,
        );
      }

      expect(ExtensionLanguageCatalog.shortBadgeLabel('zh'), '中文');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('zh-Hans'), '简中');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('zh-Hant'), '繁中');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('all'), '多语言');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('en'), 'EN');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('ja'), 'JA');
      expect(ExtensionLanguageCatalog.shortBadgeLabel('ko'), 'KO');
    });

    test('mihonBadgeLabel provides unified Mihon badge labels without raw BCP-47',
        () {
      expect(ExtensionLanguageCatalog.mihonBadgeLabel(''), '多语言');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('all'), '多语言');
      expect(
        ExtensionLanguageCatalog.mihonBadgeLabel(
          ExtensionLanguageCatalog.allLanguagesSentinel,
        ),
        '多语言',
      );
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('zh'), '中文');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('zh-Hans'), '简中');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('zh_CN'), '简中');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('zh-Hant'), '繁中');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('zh_TW'), '繁中');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('ja'), '日本語');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('jp'), '日本語');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('en'), 'English');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('en-US'), 'English');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('ko'), '한국어');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('ko-KR'), '한국어');
      // 30+ other languages delegate to readable Chinese displayName
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('fr'), '法语');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('ru'), '俄语');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('th'), '泰语');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('pt-BR'), '巴西葡萄牙语');
      expect(ExtensionLanguageCatalog.mihonBadgeLabel('es-419'), '拉美西班牙语');
    });

    test('tryNormalizeOptionalTag validates optional tags and rejects malformed inputs',
        () {
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag(null), isNull);
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag(''), isNull);
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag('   '), isNull);
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag('ja'), 'ja');
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag('en-US'), 'en');
      expect(
        ExtensionLanguageCatalog.tryNormalizeOptionalTag('zh_TW'),
        'zh-Hant',
      );
      expect(
        ExtensionLanguageCatalog.tryNormalizeOptionalTag('zh-cn'),
        'zh-Hans',
      );
      expect(ExtensionLanguageCatalog.tryNormalizeOptionalTag('multi'), 'all');
      expect(
        ExtensionLanguageCatalog.tryNormalizeOptionalTag('pt_BR'),
        'pt-BR',
      );

      for (final invalid in <Object>[
        123,
        true,
        ['zh'],
        {'lang': 'zh'},
        'zh\n',
        'en\r\nX-Inject: 1',
        'zh\x00',
        'zh\t',
        'zh\u00A0',
        'zh\u200B',
        '__all__',
        'zh/Hans',
        'a',
        '123',
        'en us',
        '中文',
        'en-${'a' * 40}',
      ]) {
        expect(
          () => ExtensionLanguageCatalog.tryNormalizeOptionalTag(invalid),
          throwsFormatException,
          reason: 'Should reject invalid tag: $invalid',
        );
      }
    });

    test('ranks Chinese, multi, EN, JA, KO ahead of other languages', () {
      final tags = ['vi', 'ko', 'en', 'zh-Hant', 'all', 'de', 'ja', 'zh-Hans', 'zh'];
      tags.sort(ExtensionLanguageCatalog.compareLangs);
      expect(
        tags,
        ['zh', 'zh-Hans', 'zh-Hant', 'all', 'en', 'ja', 'ko', 'de', 'vi'],
      );
    });

    test('matchesSelection supports sentinel, broad zh, and exact zh-Hans', () {
      expect(
        ExtensionLanguageCatalog.matchesSelection(
          'ko',
          const {ExtensionLanguageCatalog.allLanguagesSentinel},
        ),
        isTrue,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection(
          'zh-Hans',
          ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
        ),
        isTrue,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection(
          'zh-Hant',
          ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
        ),
        isTrue,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection(
          'ko',
          ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
        ),
        isFalse,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection('zh-Hans', const {'zh-Hans'}),
        isTrue,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection('zh-Hant', const {'zh-Hans'}),
        isFalse,
      );
      expect(
        ExtensionLanguageCatalog.matchesSelection('zh', const {'zh-Hans'}),
        isFalse,
      );
    });
  });

  group('SourcePreferencesController', () {
    test('loads safe defaults when empty and persists across restarts',
        () async {
      var now = 1700000000000;
      final first = SourcePreferencesController(nowMs: () => now);
      addTearDown(first.dispose);

      expect(first.isLoaded, isFalse);
      await first.load();
      expect(first.isLoaded, isTrue);
      expect(first.pinnedSourceKeys, isEmpty);
      expect(first.lastUsedSource, isNull);
      expect(
        first.enabledLanguageKeys,
        ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
      );
      expect(first.isAllLanguagesEnabled, isFalse);
      expect(first.globalSearchScope, GlobalSearchScope.all);
      expect(first.globalSearchOnlyHasResults, isFalse);

      await first.togglePin('https://repo-a.test/index.v2.json', 'kei.zh.demo');
      now += 1000;
      await first.recordLastUsed(
        'https://repo-a.test/index.v2.json',
        'kei.zh.demo',
      );
      await first.setEnabledLanguageKeys(const {'zh-Hans', 'ko'});
      await first.setGlobalSearchScope(GlobalSearchScope.pinnedOnly);
      await first.setGlobalSearchOnlyHasResults(true);

      final reopened = SourcePreferencesController();
      addTearDown(reopened.dispose);
      await reopened.load();

      expect(
        reopened.isPinned('https://repo-a.test/index.v2.json', 'kei.zh.demo'),
        isTrue,
      );
      expect(
        reopened.lastUsedSource,
        const LastUsedSourceRecord(
          repoUrl: 'https://repo-a.test/index.v2.json',
          pluginId: 'kei.zh.demo',
          usedAtMs: 1700000001000,
        ),
      );
      expect(reopened.enabledLanguageKeys, const {'zh-Hans', 'ko'});
      expect(reopened.globalSearchScope, GlobalSearchScope.pinnedOnly);
      expect(reopened.globalSearchOnlyHasResults, isTrue);

      // Verify exact SharedPreferences key names frozen in contract
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(SourcePreferencesController.pinnedStorageKey),
        ['https://repo-a.test/index.v2.json::kei.zh.demo'],
      );
      expect(
        prefs.getString(SourcePreferencesController.lastUsedStorageKey),
        contains('kei.zh.demo'),
      );
      expect(
        prefs.getStringList(
          SourcePreferencesController.enabledLanguagesStorageKey,
        ),
        ['zh-Hans', 'ko'],
      );
      expect(
        prefs.getString(
          SourcePreferencesController.globalSearchPrefsStorageKey,
        ),
        contains('pinnedOnly'),
      );
      // Security invariant: showNsfw is NEVER persisted in preferences.
      expect(
        prefs.getKeys().any((k) => k.toLowerCase().contains('nsfw')),
        isFalse,
      );
    });

    test('isolates pins and last-used strictly by (repoUrl, pluginId)',
        () async {
      const repoA = 'https://repo-a.test/index.v2.json';
      const repoB = 'https://repo-b.test/index.v2.json';
      const sameId = 'kei.zh.shared';

      final controller = SourcePreferencesController();
      addTearDown(controller.dispose);
      await controller.load();

      await controller.setPinned(repoA, sameId, true);
      expect(controller.isPinned(repoA, sameId), isTrue);
      expect(controller.isPinned(repoB, sameId), isFalse);

      await controller.setPinned(repoB, sameId, true);
      await controller.recordLastUsed(repoA, sameId);

      // Removing repoA must not affect repoB's same-ID pin
      await controller.removeByRepo(repoA);
      expect(controller.isPinned(repoA, sameId), isFalse);
      expect(controller.isPinned(repoB, sameId), isTrue);
      expect(controller.lastUsedSource, isNull);

      // Removing a specific source only clears that (repoUrl, pluginId)
      await controller.setPinned(repoA, sameId, true);
      await controller.recordLastUsed(repoB, sameId);
      await controller.removeBySource(repoB, sameId);
      expect(controller.isPinned(repoA, sameId), isTrue);
      expect(controller.isPinned(repoB, sameId), isFalse);
      expect(controller.lastUsedSource, isNull);
    });

    test('toggles language keys cleanly from all, broad zh, and custom sets',
        () async {
      final controller = SourcePreferencesController();
      addTearDown(controller.dispose);
      await controller.load();

      final available = ['zh-Hans', 'zh-Hant', 'en', 'ja', 'ko'];

      // Broad 'zh' is enabled by default; toggling off 'zh-Hans' splits 'zh'
      // into remaining Chinese variant 'zh-Hant' while keeping other languages.
      await controller.toggleLanguageKey(
        'zh-Hans',
        allAvailableKeys: available,
      );
      expect(controller.enabledLanguageKeys.contains('zh-Hans'), isFalse);
      expect(controller.enabledLanguageKeys.contains('zh-Hant'), isTrue);
      expect(controller.enabledLanguageKeys.contains('en'), isTrue);

      // Select all, then toggle off 'ko' expands available minus 'ko'.
      await controller.selectAllLanguages();
      expect(controller.isAllLanguagesEnabled, isTrue);

      await controller.toggleLanguageKey('ko', allAvailableKeys: available);
      expect(controller.isAllLanguagesEnabled, isFalse);
      expect(controller.enabledLanguageKeys, {'zh-Hans', 'zh-Hant', 'en', 'ja'});

      await controller.resetLanguagesToDefault();
      expect(
        controller.enabledLanguageKeys,
        ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
      );
    });

    test('degrades safely to defaults on corrupted stored JSON', () async {
      SharedPreferences.setMockInitialValues({
        SourcePreferencesController.lastUsedStorageKey: '{corrupted json',
        SourcePreferencesController.globalSearchPrefsStorageKey: 'not-json',
        SourcePreferencesController.pinnedStorageKey: ['invalid_without_sep'],
      });
      final controller = SourcePreferencesController();
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.isLoaded, isTrue);
      expect(controller.lastUsedSource, isNull);
      expect(controller.pinnedSourceKeys, isEmpty);
      expect(controller.globalSearchScope, GlobalSearchScope.all);
      expect(controller.globalSearchOnlyHasResults, isFalse);
    });
  });
}
