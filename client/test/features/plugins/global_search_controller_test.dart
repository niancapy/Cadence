import 'dart:async';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:cadence_client/features/plugins/global_search_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PluginManifest _localPlugin(
  String id, {
  String name = '',
  String type = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
  String repoUrl = PluginHubController.localPluginRepoUrl,
}) =>
    PluginManifest(
      id: id,
      name: name.isEmpty ? '源 $id' : name,
      version: '1.0.0',
      type: type,
      repoUrl: repoUrl,
      schemaVersion: 2,
      lang: lang,
      nsfw: nsfw,
      contentWarning: nsfw ? 'nsfw' : 'safe',
    );

String _dummyScript(String id, {String type = 'comic'}) => '''
globalThis.manifest = { id: '$id', name: '源 $id', version: '1.0.0', type: '$type' };
async function search(k) { return []; }
async function getDetail(id) { return {}; }
${type == 'comic' ? 'async function getChapterPages(a, b) { return { pages: [] }; }' : 'async function getPlayUrl(id) { return {}; }'}
''';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('enforces bounded concurrency <= 4 across 12 enabled sources', () async {
    var active = 0;
    var maxActive = 0;
    var calls = 0;
    final plugins = [
      for (var i = 0; i < 12; i++) _localPlugin('src_$i', name: '漫画源 $i'),
    ];

    final hub = PluginHubController(
      onImportLocalPlugin: ({required id, required name, required code}) async =>
          plugins.singleWhere((p) => p.id == id),
      onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
        calls++;
        active++;
        if (active > maxActive) maxActive = active;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        active--;
        return MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: '${plugin.id}_m1',
              title: '${plugin.name} $keyword',
              cover: '',
            ),
          ],
          hasNextPage: false,
        );
      },
    );
    addTearDown(hub.dispose);
    // Disable built-in demo so exactly 12 comic sources are enabled
    await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
    for (final p in plugins) {
      await hub.importLocalPlugin(
        name: p.name,
        id: p.id,
        code: _dummyScript(p.id),
      );
    }

    final search = GlobalSearchController(pluginHub: hub);
    addTearDown(search.dispose);

    await search.submitSearch('海贼王');
    expect(calls, 12);
    expect(maxActive, lessThanOrEqualTo(4));
    expect(search.totalCount, 12);
    expect(search.completedCount, 12);
    expect(search.isSearching, isFalse);
    expect(search.orderedResults, hasLength(12));
  });

  test('debounces rapid typing, cancels previous CancelTokens on re-query and dispose, and discards late responses',
      () async {
    final tokensByQuery = <String, List<CancelToken>>{};
    final firstCompleter = Completer<MediaPageResult>();

    final hub = PluginHubController(
      onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
        tokensByQuery.putIfAbsent(keyword, () => []).add(cancelToken!);
        if (keyword == 'first') {
          return firstCompleter.future;
        }
        return MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: 'hit_$keyword',
              title: 'Hit $keyword',
              cover: '',
            ),
          ],
          hasNextPage: false,
        );
      },
    );
    addTearDown(hub.dispose);

    final search = GlobalSearchController(
      pluginHub: hub,
      debounceDuration: const Duration(milliseconds: 40),
    );

    // Debounce collapses rapid typing into 1 execution
    search.onQueryChanged('a');
    search.onQueryChanged('ab');
    search.onQueryChanged('abc');
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(tokensByQuery.keys, ['abc']);

    // Start slow 'first', then supersede with 'second'
    final pendingFirst = search.submitSearch('first');
    await Future<void>.delayed(Duration.zero);
    expect(tokensByQuery['first']!.single.isCancelled, isFalse);

    await search.submitSearch('second');
    expect(tokensByQuery['first']!.single.isCancelled, isTrue);

    // Complete late 'first' response -> must be completely discarded
    firstCompleter.complete(
      const MediaPageResult(
        items: [MediaSearchItem(mediaId: 'stale', title: 'Stale', cover: '')],
        hasNextPage: false,
      ),
    );
    await pendingFirst;

    expect(search.orderedResults.single.items.single.mediaId, 'hit_second');

    // Leaving page (dispose) cancels any in-flight token immediately
    final hang = Completer<MediaPageResult>();
    final hub2 = PluginHubController(
      onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) {
        tokensByQuery.putIfAbsent('hang', () => []).add(cancelToken!);
        return hang.future;
      },
    );
    addTearDown(hub2.dispose);
    final search2 = GlobalSearchController(pluginHub: hub2);
    unawaited(search2.submitSearch('hang'));
    await Future<void>.delayed(Duration.zero);
    expect(tokensByQuery['hang']!.single.isCancelled, isFalse);
    search2.dispose();
    expect(tokensByQuery['hang']!.single.isCancelled, isTrue);
    search.dispose();
  });

  test('supports dynamic ranking, scope/media/lang/onlyHasResults filters, and isolated per-source retry',
      () async {
    final pPinned = _localPlugin('pin_src', name: '置顶漫', lang: 'zh-Hans');
    final pNormal = _localPlugin('norm_src', name: '普通漫', lang: 'ja');
    final pEmpty = _localPlugin('empty_src', name: '空结果漫', lang: 'zh-Hans');
    final pFlaky = _localPlugin('flaky_src', name: '波动漫', lang: 'zh-Hans');
    var flakyAttempts = 0;
    final callCounts = <String, int>{};

    final hub = PluginHubController(
      onImportLocalPlugin: ({required id, required name, required code}) async =>
          [pPinned, pNormal, pEmpty, pFlaky].singleWhere((p) => p.id == id),
      onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
        callCounts[plugin.id] = (callCounts[plugin.id] ?? 0) + 1;
        if (plugin.id == pEmpty.id) {
          return const MediaPageResult(items: [], hasNextPage: false);
        }
        if (plugin.id == pFlaky.id) {
          flakyAttempts++;
          if (flakyAttempts == 1) {
            throw StateError('源站超时');
          }
        }
        return MediaPageResult(
          items: [
            MediaSearchItem(
              mediaId: '${plugin.id}_1',
              title: '${plugin.name} $keyword',
              cover: '',
            ),
          ],
          hasNextPage: false,
        );
      },
    );
    addTearDown(hub.dispose);
    await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
    for (final p in [pPinned, pNormal, pEmpty, pFlaky]) {
      await hub.importLocalPlugin(
        name: p.name,
        id: p.id,
        code: _dummyScript(p.id),
      );
    }
    await hub.togglePluginPin(pPinned);

    final search = GlobalSearchController(pluginHub: hub);
    addTearDown(search.dispose);

    await search.submitSearch('测试');

    // Dynamic rank: pinned with results -> normal with results -> empty -> error
    expect(
      search.orderedResults.map((r) => r.plugin.id).toList(),
      [pPinned.id, pNormal.id, pEmpty.id, pFlaky.id],
    );
    expect(search.orderedResults.last.status, GlobalSearchSourceStatus.error);
    expect(search.orderedResults.last.errorMessage, isNotEmpty);

    // onlyShowHasResults hides empty & error without re-searching
    search.setOnlyShowHasResults(true);
    expect(
      search.visibleResults.map((r) => r.plugin.id).toList(),
      [pPinned.id, pNormal.id],
    );
    expect(hub.sourcePreferences.globalSearchOnlyHasResults, isTrue);

    // Per-source retry only re-runs the failed source once
    search.setOnlyShowHasResults(false);
    await search.retrySource(pFlaky);
    expect(callCounts[pPinned.id], 1);
    expect(callCounts[pNormal.id], 1);
    expect(callCounts[pEmpty.id], 1);
    expect(callCounts[pFlaky.id], 2);
    expect(
      search.orderedResults
          .singleWhere((r) => r.plugin.id == pFlaky.id)
          .status,
      GlobalSearchSourceStatus.success,
    );

    // Scope pinnedOnly filters exclusively to pinned sources
    search.setScope(GlobalSearchScope.pinnedOnly);
    await Future<void>.delayed(Duration.zero);
    expect(search.orderedResults.map((r) => r.plugin.id).toList(), [pPinned.id]);
    expect(hub.sourcePreferences.globalSearchScope, GlobalSearchScope.pinnedOnly);

    // Reset scope and filter by Japanese
    search.setScope(GlobalSearchScope.all);
    await Future<void>.delayed(Duration.zero);
    search.setLangFilter('ja');
    await Future<void>.delayed(Duration.zero);
    expect(search.orderedResults.map((r) => r.plugin.id).toList(), [pNormal.id]);

    // Filter by video excludes all comic sources
    search.setLangFilter(null);
    search.setMediaFilter(ExtensionMediaFilter.video);
    await Future<void>.delayed(Duration.zero);
    expect(search.orderedResults, isEmpty);
  });

  test('hiding NSFW or disabling a source immediately cancels tokens and strips results (even if NSFW toggled back on)',
      () async {
    final safeSrc = _localPlugin('safe_src', name: '安全漫', nsfw: false);
    final adultSrc = _localPlugin('adult_src', name: '成人漫', nsfw: true);
    final adultCompleter = Completer<MediaPageResult>();
    CancelToken? adultToken;
    var adultCalls = 0;

    final hub = PluginHubController(
      onImportLocalPlugin: ({required id, required name, required code}) async =>
          id == adultSrc.id ? adultSrc : safeSrc,
      onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
        if (plugin.id == adultSrc.id) {
          adultCalls++;
          adultToken = cancelToken;
          return adultCompleter.future;
        }
        return MediaPageResult(
          items: [
            MediaSearchItem(mediaId: 'safe_1', title: 'Safe $keyword', cover: ''),
          ],
          hasNextPage: false,
        );
      },
    );
    addTearDown(hub.dispose);
    await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
    await hub.importLocalPlugin(
      name: safeSrc.name,
      id: safeSrc.id,
      code: _dummyScript(safeSrc.id),
    );
    await hub.importLocalPlugin(
      name: adultSrc.name,
      id: adultSrc.id,
      code: _dummyScript(adultSrc.id),
    );

    final search = GlobalSearchController(pluginHub: hub);
    addTearDown(search.dispose);

    // Default showNsfw == false: adult source NEVER receives search queries
    await search.submitSearch('secret');
    expect(adultCalls, 0);
    expect(search.orderedResults.map((r) => r.plugin.id).toList(), [safeSrc.id]);

    // Enable NSFW, start search, then hide NSFW mid-flight (and quickly re-enable)
    hub.showNsfw = true;
    final inFlight = search.submitSearch('adult_query');
    await Future<void>.delayed(Duration.zero);
    expect(adultCalls, 1);
    expect(adultToken!.isCancelled, isFalse);

    hub.showNsfw = false;
    expect(adultToken!.isCancelled, isTrue);
    expect(
      search.orderedResults.where((r) => r.plugin.id == adultSrc.id),
      isEmpty,
    );

    // Even if user turns NSFW back on before late future resolves, stale hit is discarded
    hub.showNsfw = true;
    adultCompleter.complete(
      const MediaPageResult(
        items: [MediaSearchItem(mediaId: 'leak', title: 'Leak', cover: '')],
        hasNextPage: false,
      ),
    );
    await inFlight;
    expect(
      search.orderedResults.where((r) => r.plugin.id == adultSrc.id),
      isEmpty,
    );

    // Disabling safeSrc immediately removes its existing results
    await hub.setPluginEnabled(safeSrc, false);
    expect(
      search.orderedResults.where((r) => r.plugin.id == safeSrc.id),
      isEmpty,
    );
  });
}
