import 'dart:async';
import '../../core/plugin/test_runtime.dart';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryPrefsAsync extends Fake implements SharedPreferencesAsync {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

class _FailingWritePrefs extends Fake implements SharedPreferences {
  final Map<String, Object> _store;
  bool failWrites = true;

  _FailingWritePrefs([Map<String, Object>? initial])
      : _store = Map<String, Object>.from(initial ?? const {});

  @override
  String? getString(String key) => _store[key] as String?;

  @override
  List<String>? getStringList(String key) =>
      (_store[key] as List?)?.cast<String>();

  @override
  Future<bool> setString(String key, String value) async {
    if (failWrites) return false;
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    if (failWrites) return false;
    _store[key] = List<String>.from(value);
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    if (failWrites) return false;
    _store.remove(key);
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final change in ['remove', 'unsubscribe', 'disable']) {
    test('core remains authoritative after $change preferences fail', () async {
      final memory = MemoryStorage();
      final prefs = _FailingWritePrefs();
      final dio = Dio();
      const repo = 'https://repo.test/index.json';
      final descriptor = {
        'id': 'mock_comic_demo',
        'type': 'comic',
        'name': 'demo',
        'version': '1'
      };
      dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'plugins': [
                  {...descriptor, 'script_url': 'demo.js'}
                ]
              })))));
      final core = PluginRepositoryService(storage: memory, dio: dio);
      addTearDown(() => dio.close(force: true));
      memory.values['plugin.local:mock_comic_demo'] =
          jsonEncode({...descriptor, 'source': 'script'});
      prefs._store['cadence_local_plugins_v1'] = jsonEncode([
        {'manifest': descriptor, 'code': 'script'}
      ]);
      PluginHubController open() {
        final hub = PluginHubController(
            repositoryService: core,
            prefsProvider: () async => prefs,
            onPluginToggle: (plugin, enabled) =>
                core.setPluginEnabled(plugin.id, enabled),
            onRemoveLocalPlugin: (plugin) => core.removeLocalPlugin(plugin.id));
        addTearDown(hub.dispose);
        return hub;
      }

      final hub = open();
      await hub.loadSavedRepositories();
      final plugin = hub.localPlugins.single.manifest;
      if (change == 'unsubscribe') {
        prefs.failWrites = false;
        await hub.subscribeRepository(repo);
        prefs.failWrites = true;
      }
      final operation = switch (change) {
        'remove' => hub.removeLocalPlugin(plugin.id),
        'unsubscribe' => hub.removeRepository(repo),
        _ => hub.setPluginEnabled(plugin, false),
      };
      await expectLater(operation, throwsA(isA<PluginHubException>()));
      final reopened = open();
      await reopened.loadSavedRepositories();
      expect((await core.listPlugins()).length, change == 'remove' ? 0 : 1);
      expect(await core.isPluginEnabled(plugin.id), change != 'disable');
      for (final view in [hub, reopened]) {
        expect(view.localPlugins.length, change == 'remove' ? 0 : 1);
        expect(view.repositories, isEmpty);
        expect(view.isPluginEnabled(plugin), change != 'disable');
      }
    });
  }

  test('stale bridge updates cannot reappear after unsubscribe and resubscribe',
      () async {
    const repo = 'https://repo.test/index.json';
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'plugins': [
                {
                  'id': 'demo',
                  'type': 'comic',
                  'name': 'demo',
                  'version': '1',
                  'script_url': 'demo.js'
                }
              ]
            })))));
    final core = PluginRepositoryService(storage: MemoryStorage(), dio: dio);
    final pending = Completer<PluginUpdateCheckResult>();
    final hub = PluginHubController(
        repositoryService: core, onCheckUpdates: (_) => pending.future);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    final checking = hub.checkForUpdates();
    await hub.removeRepository(repo);
    await hub.subscribeRepository(repo);
    pending.complete(PluginUpdateCheckResult(updates: [
      PluginUpdateItem(
          repoUrl: repo,
          current: plugin,
          latest: const PluginManifest(
              id: 'demo',
              name: 'demo',
              type: 'comic',
              version: '2',
              repoUrl: repo)),
    ]));
    expect((await checking).updates, isEmpty);
    expect(hub.availableUpdates, isEmpty);
  });

  group('Built-in demo catalog stream resolution (Red Line 3 & distinct URLs)',
      () {
    test(
        'resolves every built-in episode and backup line to distinct non-Akamai HTTPS streams with strictly logical ep_ids',
        () async {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      expect(LocalCatalogItem.builtInCatalog.length, 3);
      expect(
        LocalCatalogItem.builtInCatalog.map((item) => item.descriptor.mediaId),
        ['bbb_demo', 'sintel_demo', 'tos_demo'],
      );

      final resolvedUrls = <String, String>{};

      for (final item in LocalCatalogItem.builtInCatalog) {
        for (int lineIdx = 0; lineIdx < item.lines.length; lineIdx++) {
          final line = item.lines[lineIdx];
          for (final ep in line.episodes) {
            // Red Line 3: logical ep_id must NEVER embed URLs or file paths
            expect(ep.epId.contains('://'), isFalse, reason: ep.epId);
            expect(ep.epId.startsWith('http'), isFalse, reason: ep.epId);
            expect(ep.epId.endsWith('.m3u8'), isFalse, reason: ep.epId);
            expect(ep.epId.endsWith('.mp4'), isFalse, reason: ep.epId);

            final descriptor = SharedMediaDescriptor(
              pluginId: PluginHubController.builtInDemoManifest.id,
              repoUrl: '',
              mediaId: item.descriptor.mediaId,
              lineIndex: lineIdx,
              epId: ep.epId,
              title: item.descriptor.title,
              episodeTitle: ep.title,
            );
            expect(descriptor.hasLogicalIds, isTrue, reason: ep.epId);

            final source = await hub.resolveStream(descriptor);
            final uri = Uri.tryParse(source.url);
            expect(uri, isNotNull, reason: '${ep.epId} -> ${source.url}');
            expect(uri!.scheme, 'https', reason: '${ep.epId} -> ${source.url}');
            expect(uri.host, isNotEmpty, reason: '${ep.epId} -> ${source.url}');
            expect(
              uri.host,
              isNot('bitdash-a.akamaihd.net'),
              reason: 'Dead HTTP 403 Akamai Sintel URL must not be used',
            );
            expect(
              resolvedUrls.containsValue(source.url),
              isFalse,
              reason:
                  'Duplicate URL detected for ${ep.epId}: ${source.url} already used by '
                  '${resolvedUrls.entries.where((e) => e.value == source.url).map((e) => e.key).join(', ')}',
            );
            resolvedUrls[ep.epId] = source.url;
          }
        }
      }

      // Legacy backward-compatible aliases must also resolve cleanly without Akamai 403
      for (final alias in const [
        (mediaId: 'bbb_demo', epId: 'bbb_demo_ep1'),
        (mediaId: 'sintel_demo', epId: 'sintel_demo_ep1'),
      ]) {
        final source = await hub.resolveStream(
          SharedMediaDescriptor(
            pluginId: PluginHubController.builtInDemoManifest.id,
            repoUrl: '',
            mediaId: alias.mediaId,
            lineIndex: 0,
            epId: alias.epId,
            title: alias.mediaId,
          ),
        );
        final uri = Uri.parse(source.url);
        expect(uri.scheme, 'https');
        expect(uri.host, isNot('bitdash-a.akamaihd.net'));
        expect(
          resolvedUrls.containsValue(source.url),
          isFalse,
          reason: 'Alias ${alias.epId} should map to a distinct stream URL',
        );
        resolvedUrls[alias.epId] = source.url;
      }

      // Expected total distinct streams across all 3 titles, lines, and aliases
      expect(resolvedUrls.length, 11);
      expect(resolvedUrls.values.toSet().length, 11);
    });

    test('linesForMedia returns empty list for unknown mediaId instead of falling back to BBB',
        () {
      expect(LocalCatalogItem.linesForMedia('unknown_media_id'), isEmpty);
      expect(LocalCatalogItem.linesForMedia('bbb_demo').length, 2);
      expect(LocalCatalogItem.linesForMedia('sintel_demo').length, 1);
      expect(LocalCatalogItem.linesForMedia('tos_demo').length, 2);
    });
  });

  group('PluginHubController toggles, local import, updates & partial search', () {
    const validLocalScript = '''
globalThis.manifest = { id: 'custom_local', name: '本地自定义源', version: '1.0.0', type: 'video' };
async function search(keyword) { return []; }
async function getDetail(mediaId) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(epId) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''';

    test('persists plugin enable/disable state and invokes optional toggle bridge',
        () async {
      final toggled = <(String, bool)>[];
      final hub = PluginHubController(
        onPluginToggle: (plugin, enabled) async {
          toggled.add((plugin.id, enabled));
        },
      );
      addTearDown(hub.dispose);

      expect(hub.isPluginEnabled(PluginHubController.builtInDemoManifest), isTrue);
      await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
      expect(hub.isPluginEnabled(PluginHubController.builtInDemoManifest), isFalse);
      expect(hub.enabledPlugins, isEmpty);
      expect(toggled, [('mock_vod_demo', false)]);

      final result = await hub.searchEnabled('Sintel');
      expect(result.searchedSourceCount, 0);
      expect(result.hits, isEmpty);

      // Rehydrates disabled state in a fresh controller instance
      final restored = PluginHubController();
      addTearDown(restored.dispose);
      await restored.loadSavedRepositories();
      expect(
        restored.isPluginEnabled(PluginHubController.builtInDemoManifest),
        isFalse,
      );
    });

    test('validates and persists locally imported JS plugin drafts', () async {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      expect(
        hub.validateLocalPluginDraft(name: '', id: 'a1', code: validLocalScript).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(name: '测试源', id: 'bad id!', code: validLocalScript).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(name: '测试源', id: 'local_1', code: '   ').isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(
          name: '测试源',
          id: 'local_1',
          code: 'function search() { return [; } function getDetail(){} function getPlayUrl(){}',
        ).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(
          name: '测试源',
          id: 'local_1',
          code: 'function search() { return []; }',
        ).isValid,
        isFalse,
      );

      final manifest = await hub.importLocalPlugin(
        name: '本地自定义源',
        id: 'custom_local',
        code: validLocalScript,
      );
      expect(manifest.id, 'custom_local');
      expect(manifest.repoUrl, 'local://custom');
      expect(PluginHubController.localPluginRepoUrl, 'local://custom');
      expect(hub.localPlugins.length, 1);

      final restored = PluginHubController();
      addTearDown(restored.dispose);
      await restored.loadSavedRepositories();
      expect(restored.localPlugins.length, 1);
      expect(restored.localPlugins.first.manifest.name, '本地自定义源');
      expect(restored.localPlugins.first.manifest.repoUrl, 'local://custom');
    });

    test('rejects local script when declared manifest.id is missing or mismatches input id (P0-1)',
        () async {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      const missingManifestCode = '''
async function search(k) { return []; }
async function getDetail(id) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(ep) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''';
      final missingCheck = hub.validateLocalPluginDraft(
        name: '无声明源',
        id: 'no_manifest_id',
        code: missingManifestCode,
      );
      expect(missingCheck.isValid, isFalse);
      expect(missingCheck.error, contains('manifest.id'));

      const mismatchedCode = '''
globalThis.manifest = { id: 'victim_plugin', name: '伪装源', version: '1.0.0', type: 'video' };
async function search(k) { return []; }
async function getDetail(id) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(ep) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''';
      final mismatchCheck = hub.validateLocalPluginDraft(
        name: '伪装源',
        id: 'harmless_alias',
        code: mismatchedCode,
      );
      expect(mismatchCheck.isValid, isFalse);
      expect(mismatchCheck.error, contains('victim_plugin'));
      expect(mismatchCheck.error, contains('harmless_alias'));

      await expectLater(
        () => hub.importLocalPlugin(
          name: '伪装源',
          id: 'harmless_alias',
          code: mismatchedCode,
        ),
        throwsA(isA<PluginHubException>()),
      );
      expect(hub.localPlugins, isEmpty);
    });

    test('rolls back UI state when core toggle/unsubscribe/remove bridges fail (P0-2)',
        () async {
      const repoUrl = 'https://plugins.cadence.test/index.json';
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'plugins': [
                    {
                      'id': 'remote_vod',
                      'name': '远端片源',
                      'version': '1.0.0',
                      'type': 'video',
                      'script_url': './remote_vod.js',
                    },
                  ],
                }),
              ),
            );
          },
        ),
      );
      final repoStorage = _InMemoryPrefsAsync();
      final repoService =
          PluginRepositoryService(dio: dio, storage: repoStorage);
      final events = <String>[];
      var failToggle = true;
      var failUnsubscribe = true;
      var failRemoveLocal = true;

      final hub = PluginHubController(
        repositoryService: repoService,
        onPluginToggle: (plugin, enabled) async {
          events.add('toggle:${plugin.id}:$enabled');
          if (failToggle) throw StateError('core toggle denied');
        },
        onUnsubscribeRepo: (url) async {
          events.add('unsub:$url');
          if (failUnsubscribe) throw StateError('core unsubscribe failed');
        },
        onRemoveLocalPlugin: (plugin) async {
          events.add('removeLocal:${plugin.id}');
          if (failRemoveLocal) throw StateError('core remove local failed');
        },
      );
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await hub.subscribeRepository(repoUrl);
      await hub.importLocalPlugin(
        name: '本地自定义源',
        id: 'custom_local',
        code: validLocalScript,
      );

      // Failed toggle leaves plugin enabled in UI state
      await expectLater(
        () => hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false),
        throwsA(isA<PluginHubException>()),
      );
      expect(
        hub.isPluginEnabled(PluginHubController.builtInDemoManifest),
        isTrue,
      );

      // Failed unsubscribe leaves repo intact in UI state
      await expectLater(
        () => hub.removeRepository(repoUrl),
        throwsA(isA<PluginHubException>()),
      );
      expect(hub.repositories.length, 1);

      // Failed removeLocalPlugin leaves local plugin intact in UI state
      await expectLater(
        () => hub.removeLocalPlugin('custom_local'),
        throwsA(isA<PluginHubException>()),
      );
      expect(hub.localPlugins.length, 1);

      // Once core bridges succeed, state transitions cleanly
      failToggle = false;
      failUnsubscribe = false;
      failRemoveLocal = false;
      await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
      await hub.removeRepository(repoUrl);
      await hub.removeLocalPlugin('custom_local');
      expect(
        hub.isPluginEnabled(PluginHubController.builtInDemoManifest),
        isFalse,
      );
      expect(hub.repositories, isEmpty);
      expect(hub.localPlugins, isEmpty);
      expect(events, contains('unsub:$repoUrl'));
    });

    test('checkForUpdates is strictly read-only and does NOT overwrite active repo index until applyAvailableUpdates (P1-4)',
        () async {
      const repoUrl = 'https://plugins.cadence.test/index.json';
      var remoteVersion = '1.0.0';
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'plugins': [
                    {
                      'id': 'vod_a',
                      'name': '测试影视源',
                      'version': remoteVersion,
                      'type': 'video',
                      'script_url': './vod_a.js',
                    },
                  ],
                }),
              ),
            );
          },
        ),
      );
      final repoStorage = _InMemoryPrefsAsync();
      final repoService =
          PluginRepositoryService(dio: dio, storage: repoStorage);
      final hub = PluginHubController(
        repositoryService: repoService,
        readOnlyHttpClient: dio,
      );
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await hub.subscribeRepository(repoUrl);
      final activeIndexBefore = repoStorage.values['plugin.index:$repoUrl']!;
      expect(activeIndexBefore, contains('"version":"1.0.0"'));

      // Server publishes v2.0.0; checkForUpdates must detect it WITHOUT
      // mutating the active subscribed index in storage.
      remoteVersion = '2.0.0';
      final check = await hub.checkForUpdates();
      expect(check.hasUpdates, isTrue);
      expect(check.updates.single.current?.version, '1.0.0');
      expect(check.updates.single.latest.version, '2.0.0');
      expect(repoStorage.values['plugin.index:$repoUrl'], activeIndexBefore);
      expect(hub.repositories.single.plugins.single.version, '1.0.0');

      // Only explicit applyAvailableUpdates commits v2.0.0 to active index
      final applied = await hub.applyAvailableUpdates();
      expect(applied, 1);
      expect(
        repoStorage.values['plugin.index:$repoUrl'],
        contains('"version":"2.0.0"'),
      );
      expect(hub.repositories.single.plugins.single.version, '2.0.0');
    });

    test('surfaces SharedPreferences write failure (false) and preserves corrupted local plugin manifest without silent overwrite (P1-7)',
        () async {
      // 1. Corrupted JSON in local plugin manifest must NOT be silently cleared
      const corruptedRaw = '{"broken_json": [';
      SharedPreferences.setMockInitialValues({
        'cadence_local_plugins_v1': corruptedRaw,
      });
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      await hub.loadSavedRepositories();
      expect(hub.hasCorruptedLocalPluginsStorage, isTrue);
      expect(hub.localPluginsStorageError, isNotNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_local_plugins_v1'), corruptedRaw);

      // Importing while corrupted is blocked to prevent overwriting raw data
      await expectLater(
        () => hub.importLocalPlugin(
          name: '本地自定义源',
          id: 'custom_local',
          code: validLocalScript,
        ),
        throwsA(isA<PluginHubException>()),
      );
      expect(prefs.getString('cadence_local_plugins_v1'), corruptedRaw);

      // Explicit user reset clears the corrupted key and allows fresh import
      await hub.resetCorruptedLocalPluginsStorage();
      expect(hub.hasCorruptedLocalPluginsStorage, isFalse);
      expect(prefs.getString('cadence_local_plugins_v1'), isNull);

      final imported = await hub.importLocalPlugin(
        name: '本地自定义源',
        id: 'custom_local',
        code: validLocalScript,
      );
      expect(imported.id, 'custom_local');

      // 2. SharedPreferences write returning false throws & rolls back state
      final failingPrefs = _FailingWritePrefs();
      final hubWithFailingPrefs = PluginHubController(
        prefsProvider: () async => failingPrefs,
      );
      addTearDown(hubWithFailingPrefs.dispose);

      await expectLater(
        () => hubWithFailingPrefs.setPluginEnabled(
          PluginHubController.builtInDemoManifest,
          false,
        ),
        throwsA(isA<PluginHubException>()),
      );
      expect(
        hubWithFailingPrefs
            .isPluginEnabled(PluginHubController.builtInDemoManifest),
        isTrue,
      );

      await expectLater(
        () => hubWithFailingPrefs.importLocalPlugin(
          name: '本地自定义源',
          id: 'custom_local',
          code: validLocalScript,
        ),
        throwsA(isA<PluginHubException>()),
      );
      expect(hubWithFailingPrefs.localPlugins, isEmpty);
    });

    test('aggregates search results across enabled sources with partial failure isolation',
        () async {
      final hub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'broken_local') {
            throw StateError('源站超时');
          }
          return LocalCatalogItem.searchBuiltIn(keyword);
        },
      );
      addTearDown(hub.dispose);

      const brokenScript = '''
globalThis.manifest = { id: 'broken_local', name: '异常测试源', version: '1.0.0', type: 'video' };
async function search(keyword) { return []; }
async function getDetail(mediaId) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(epId) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''';
      await hub.importLocalPlugin(
        name: '异常测试源',
        id: 'broken_local',
        code: brokenScript,
      );

      final revBeforeSearch = hub.catalogRevision;
      final partial = await hub.searchEnabled('Sintel');
      expect(hub.catalogRevision, revBeforeSearch);
      expect(partial.searchedSourceCount, 2);
      expect(partial.hits.length, 1);
      expect(partial.hits.first.item.mediaId, 'sintel_demo');
      expect(partial.failures.length, 1);
      expect(partial.failures.first, isA<PluginHubSearchFailure>());
      expect(partial.failures.first.plugin.id, 'broken_local');
      expect(partial.hasPartialFailure, isTrue);
      expect(partial.allFailed, isFalse);

      // Disabling the failing plugin removes the failure cleanly
      await hub.setPluginEnabled(hub.localPlugins.first.manifest, false);
      expect(hub.catalogRevision, revBeforeSearch + 1);
      final clean = await hub.searchEnabled('Sintel');
      expect(clean.searchedSourceCount, 1);
      expect(clean.hits.length, 1);
      expect(clean.failures, isEmpty);
      expect(clean.hasPartialFailure, isFalse);
    });

    test('checkForUpdates & applyAvailableUpdates support core bridge callbacks',
        () async {
      var applied = false;
      final hub = PluginHubController(
        onCheckUpdates: (_) async => const PluginUpdateCheckResult(
          updates: [
            PluginUpdateItem(
              repoUrl: 'https://plugins.cadence.test/index.json',
              current: PluginManifest(
                id: 'vod_a',
                name: '测试影视源',
                version: '1.0.0',
                type: 'video',
                repoUrl: 'https://plugins.cadence.test/index.json',
              ),
              latest: PluginManifest(
                id: 'vod_a',
                name: '测试影视源',
                version: '1.2.0',
                type: 'video',
                repoUrl: 'https://plugins.cadence.test/index.json',
              ),
            ),
          ],
        ),
        onApplyUpdates: (update) async {
          applied = true;
          return update.latest;
        },
      );
      addTearDown(hub.dispose);

      final check = await hub.checkForUpdates();
      expect(check.hasUpdates, isTrue);
      expect(hub.hasAvailableUpdates, isTrue);

      final count = await hub.applyAvailableUpdates();
      expect(count, 1);
      expect(applied, isTrue);
      expect(hub.hasAvailableUpdates, isFalse);
    });
  });
}
