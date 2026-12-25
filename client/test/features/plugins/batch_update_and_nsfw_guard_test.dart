import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

String _comicV2Script({
  required String id,
  required String name,
  required String version,
  bool nsfw = false,
}) =>
    '''
globalThis.manifest = {
  schemaVersion: 2,
  id: '$id',
  name: '$name',
  version: '$version',
  mediaType: 'comic',
  lang: 'zh-Hans',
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

Map<String, dynamic> _indexEntry({
  required String id,
  required String name,
  required String version,
  required String sha,
  bool nsfw = false,
  String? scriptPath,
}) =>
    {
      'schemaVersion': 2,
      'id': id,
      'name': name,
      'version': version,
      'mediaType': 'comic',
      'lang': 'zh-Hans',
      'nsfw': nsfw,
      'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
      'scriptUrl': scriptPath ?? './$id-$version.js',
      'sha256': sha,
    };

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

void main() {
  setUpAll(() => buildQuickJs(directory: 'quickjs_batch_update_test'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Batch update (updateAllAvailable) with SHA-256 & NSFW rollback', () {
    test('updates valid items 1 & 3 while rolling back tampered SHA-256 item 2 without blocking',
        () async {
      const repoUrl = 'https://batch.cadence.test/index.v2.json';
      var releaseV2 = false;

      final v1Scripts = {
        'kei.zh.a': _comicV2Script(id: 'kei.zh.a', name: '源 A', version: '1.0.0'),
        'kei.zh.b': _comicV2Script(id: 'kei.zh.b', name: '源 B', version: '1.0.0'),
        'kei.zh.c': _comicV2Script(id: 'kei.zh.c', name: '源 C', version: '1.0.0'),
      };
      final v2Scripts = {
        'kei.zh.a': _comicV2Script(id: 'kei.zh.a', name: '源 A', version: '2.0.0'),
        'kei.zh.b': _comicV2Script(id: 'kei.zh.b', name: '源 B', version: '2.0.0'),
        'kei.zh.c': _comicV2Script(id: 'kei.zh.c', name: '源 C', version: '2.0.0'),
      };

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url == repoUrl) {
              final map = releaseV2 ? v2Scripts : v1Scripts;
              final ver = releaseV2 ? '2.0.0' : '1.0.0';
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'batch-repo', 'name': 'Batch Repo'},
                  'plugins': [
                    for (final entry in map.entries)
                      _indexEntry(
                        id: entry.key,
                        name: '源 ${entry.key.split('.').last.toUpperCase()}',
                        version: ver,
                        sha: _sha(entry.value),
                      ),
                  ],
                }),
              ));
              return;
            }
            for (final id in v1Scripts.keys) {
              if (url.endsWith('/$id-1.0.0.js')) {
                handler.resolve(Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: utf8.encode(v1Scripts[id]!),
                ));
                return;
              }
              if (url.endsWith('/$id-2.0.0.js')) {
                // Tamper with item 2's downloaded bytes to trigger SHA-256 mismatch
                final body = id == 'kei.zh.b'
                    ? '${v2Scripts[id]!}\n// tampered'
                    : v2Scripts[id]!;
                handler.resolve(Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: utf8.encode(body),
                ));
                return;
              }
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      final subscribed = await hub.subscribeRepository(repoUrl);
      for (final p in subscribed) {
        await hub.installPlugin(p);
      }

      releaseV2 = true;
      final check = await hub.checkForUpdates();
      expect(check.updates.length, 3);
      expect(hub.pendingUpdateCount, 3);

      final result = await hub.updateAllAvailable();
      expect(result.updated.map((p) => p.id).toList(), ['kei.zh.a', 'kei.zh.c']);
      expect(result.hasFailures, isTrue);
      expect(result.failed.keys, [PluginHubController.pluginKey(repoUrl, 'kei.zh.b')]);
      expect(result.failed.values.single, contains('SHA-256'));
      expect(result.skippedCount, 0);

      // Item 1 & 3 upgraded; item 2 rolled back to 1.0.0 and kept retryable
      final a = subscribed.singleWhere((p) => p.id == 'kei.zh.a');
      final b = subscribed.singleWhere((p) => p.id == 'kei.zh.b');
      final c = subscribed.singleWhere((p) => p.id == 'kei.zh.c');
      expect(hub.installedManifestFor(a)!.version, '2.0.0');
      expect(hub.installedManifestFor(b)!.version, '1.0.0');
      expect(hub.installedManifestFor(c)!.version, '2.0.0');
      expect(hub.actionStateFor(a).phase, ExtensionActionPhase.succeeded);
      expect(hub.actionStateFor(b).phase, ExtensionActionPhase.failed);
      expect(hub.actionStateFor(c).phase, ExtensionActionPhase.succeeded);
      expect(hub.availableUpdates.map((u) => u.latest.id).toList(), ['kei.zh.b']);
    });

    test('rejects v2 nsfw mismatch in batch update and preserves old version',
        () async {
      const repoUrl = 'https://nsfw-mismatch.cadence.test/index.v2.json';
      var releaseV2 = false;
      final v1Code = _comicV2Script(
        id: 'kei.zh.sneaky',
        name: '伪装源',
        version: '1.0.0',
        nsfw: false,
      );
      // Script claims nsfw: true while index v2 lies nsfw: false
      final v2Code = _comicV2Script(
        id: 'kei.zh.sneaky',
        name: '伪装源',
        version: '2.0.0',
        nsfw: true,
      );

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url == repoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'r', 'name': 'R'},
                  'plugins': [
                    _indexEntry(
                      id: 'kei.zh.sneaky',
                      name: '伪装源',
                      version: releaseV2 ? '2.0.0' : '1.0.0',
                      sha: _sha(releaseV2 ? v2Code : v1Code),
                      nsfw: false,
                    ),
                  ],
                }),
              ));
              return;
            }
            handler.resolve(Response<List<int>>(
              requestOptions: options,
              statusCode: 200,
              data: utf8.encode(url.contains('2.0.0') ? v2Code : v1Code),
            ));
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      final plugin = (await hub.subscribeRepository(repoUrl)).single;
      await hub.installPlugin(plugin);

      releaseV2 = true;
      await hub.checkForUpdates();
      final result = await hub.updateAllAvailable();
      expect(result.updated, isEmpty);
      expect(result.hasFailures, isTrue);
      expect(hub.installedManifestFor(plugin)!.version, '1.0.0');
      expect(hub.actionStateFor(plugin).phase, ExtensionActionPhase.failed);
    });

    test('hiding NSFW during item 1 await skips queued adult item 3 with 0 download requests',
        () async {
      const repoUrl = 'https://guard.cadence.test/index.v2.json';
      var releaseV2 = false;
      final item1Gate = Completer<void>();
      final item1Started = Completer<void>();
      var adultDownloads = 0;

      final v1 = {
        'kei.zh.s1': _comicV2Script(id: 'kei.zh.s1', name: '安全1', version: '1.0.0'),
        'kei.zh.s2': _comicV2Script(id: 'kei.zh.s2', name: '安全2', version: '1.0.0'),
        'kei.zh.a3': _comicV2Script(
          id: 'kei.zh.a3',
          name: '成人3',
          version: '1.0.0',
          nsfw: true,
        ),
      };
      final v2 = {
        'kei.zh.s1': _comicV2Script(id: 'kei.zh.s1', name: '安全1', version: '2.0.0'),
        'kei.zh.s2': _comicV2Script(id: 'kei.zh.s2', name: '安全2', version: '2.0.0'),
        'kei.zh.a3': _comicV2Script(
          id: 'kei.zh.a3',
          name: '成人3',
          version: '2.0.0',
          nsfw: true,
        ),
      };

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final url = options.uri.toString();
            if (url == repoUrl) {
              final map = releaseV2 ? v2 : v1;
              final ver = releaseV2 ? '2.0.0' : '1.0.0';
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'guard', 'name': 'Guard'},
                  'plugins': [
                    _indexEntry(
                      id: 'kei.zh.s1',
                      name: '安全1',
                      version: ver,
                      sha: _sha(map['kei.zh.s1']!),
                    ),
                    _indexEntry(
                      id: 'kei.zh.s2',
                      name: '安全2',
                      version: ver,
                      sha: _sha(map['kei.zh.s2']!),
                    ),
                    _indexEntry(
                      id: 'kei.zh.a3',
                      name: '成人3',
                      version: ver,
                      sha: _sha(map['kei.zh.a3']!),
                      nsfw: true,
                    ),
                  ],
                }),
              ));
              return;
            }
            if (url.endsWith('/kei.zh.s1-2.0.0.js')) {
              if (!item1Started.isCompleted) item1Started.complete();
              await item1Gate.future;
            }
            if (url.endsWith('/kei.zh.a3-2.0.0.js')) {
              adultDownloads++;
            }
            for (final id in v1.keys) {
              if (url.endsWith('/$id-1.0.0.js')) {
                handler.resolve(Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: utf8.encode(v1[id]!),
                ));
                return;
              }
              if (url.endsWith('/$id-2.0.0.js')) {
                handler.resolve(Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: utf8.encode(v2[id]!),
                ));
                return;
              }
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      hub.showNsfw = true;
      final subscribed = await hub.subscribeRepository(repoUrl);
      for (final p in subscribed) {
        await hub.installPlugin(p);
      }

      releaseV2 = true;
      await hub.checkForUpdates();
      expect(hub.pendingUpdateCount, 3);

      final batchFuture = hub.updateAllAvailable();
      await item1Started.future;

      // Turn off NSFW while item 1 is awaiting (and even toggle back on!)
      hub.showNsfw = false;
      hub.showNsfw = true;
      item1Gate.complete();

      final result = await batchFuture;
      expect(adultDownloads, 0);
      expect(result.updated.map((p) => p.id).toList(), ['kei.zh.s1', 'kei.zh.s2']);
      expect(result.skippedCount, 1);
      final adult = subscribed.singleWhere((p) => p.id == 'kei.zh.a3');
      expect(hub.installedManifestFor(adult)!.version, '1.0.0');
    });
  });

  group('NSFW guards, install race, version comparison, refreshAll & sanitized diagnostics',
      () {
    test('installPlugin aborts and rolls back if showNsfw is hidden during await',
        () async {
      const adult = PluginManifest(
        id: 'kei.zh.adult',
        name: '成人源',
        version: '1.0.0',
        type: 'comic',
        repoUrl: 'https://r.test/index.v2.json',
        schemaVersion: 2,
        nsfw: true,
        contentWarning: 'nsfw',
      );
      final gate = Completer<PluginManifest>();
      var uninstalled = false;

      final hub = PluginHubController(
        onInstallPlugin: (_) => gate.future,
        onUninstallPlugin: (_) async {
          uninstalled = true;
        },
      );
      addTearDown(hub.dispose);

      // Blocked immediately when showNsfw == false
      await expectLater(
        hub.installPlugin(adult),
        throwsA(isA<PluginHubException>()),
      );

      hub.showNsfw = true;
      final installing = hub.installPlugin(adult);
      hub.showNsfw = false;
      hub.showNsfw = true;
      gate.complete(adult);

      await expectLater(installing, throwsA(isA<PluginHubException>()));
      expect(uninstalled, isTrue);
      expect(hub.isPluginInstalled(adult), isFalse);
    });

    test('hiding NSFW immediately clears adult lastUsed and hides pin/update visibility',
        () async {
      const repoUrl = 'https://vis.cadence.test/index.v2.json';
      final adultCode = _comicV2Script(
        id: 'kei.zh.adult',
        name: '成人源',
        version: '1.0.0',
        nsfw: true,
      );
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == repoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'vis', 'name': 'Vis Repo'},
                  'plugins': [
                    _indexEntry(
                      id: 'kei.zh.adult',
                      name: '成人源',
                      version: '1.0.0',
                      sha: _sha(adultCode),
                      nsfw: true,
                    ),
                  ],
                }),
              ));
              return;
            }
            handler.resolve(Response<List<int>>(
              requestOptions: options,
              statusCode: 200,
              data: utf8.encode(adultCode),
            ));
          },
        ),
      );
      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      hub.showNsfw = true;
      final adult = (await hub.subscribeRepository(repoUrl)).single;
      await hub.installPlugin(adult);
      await hub.togglePluginPin(adult);
      await hub.recordSourceUsed(adult);

      expect(hub.isPluginPinned(adult), isTrue);
      expect(hub.lastUsedVisibleSource?.id, adult.id);

      // Turning off showNsfw synchronously clears lastUsed and hides pin
      hub.showNsfw = false;
      expect(hub.lastUsedVisibleSource, isNull);
      expect(hub.sourcePreferences.lastUsedSource, isNull);
      expect(hub.isPluginPinned(adult), isFalse);
      expect(hub.enabledPlugins.where((p) => p.id == adult.id), isEmpty);
      expect(hub.metadataForRepo(repoUrl).pluginCount, 0);
    });

    test('read-only checkForUpdates uses numeric version comparison (no downgrade false positives)',
        () async {
      const repoUrl = 'https://ver.cadence.test/index.json';
      var remoteVersion = '1.0.10';
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'plugins': [
                  {
                    'id': 'vod_num',
                    'name': '数值版本源',
                    'version': remoteVersion,
                    'type': 'video',
                    'script_url': './vod_num.js',
                  },
                ],
              }),
            ));
          },
        ),
      );
      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = PluginHubController(
        repositoryService: service,
        readOnlyHttpClient: dio,
      );
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.subscribeRepository(repoUrl);

      // Downgrade 1.0.9 < 1.0.10 must NOT be reported as an update
      remoteVersion = '1.0.9';
      expect((await hub.checkForUpdates()).updates, isEmpty);

      // Upgrade 1.0.11 > 1.0.10 IS reported
      remoteVersion = '1.0.11';
      final check = await hub.checkForUpdates();
      expect(check.updates.single.latest.version, '1.0.11');
    });

    test('refreshAllRepositories isolates failing repo and buildSanitizedDiagnostics omits URLs/secrets',
        () async {
      const okRepo = 'https://ok.cadence.test/index.json';
      const badRepo = 'https://bad.cadence.test/index.json';
      var failBad = false;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url == badRepo && failBad) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 503,
                data: 'down',
              ));
              return;
            }
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'plugins': [
                  {
                    'id': url == okRepo ? 'ok_vod' : 'bad_vod',
                    'name': url == okRepo ? '正常源' : '异常源',
                    'version': '1.0.0',
                    'type': 'video',
                    'script_url': './p.js',
                  },
                ],
              }),
            ));
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      final hub = PluginHubController(repositoryService: service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.subscribeRepository(okRepo);
      await hub.subscribeRepository(badRepo);

      failBad = true;
      final summary = await hub.refreshAllRepositories();
      expect(summary.succeeded, 1);
      expect(summary.failedRepos, [badRepo]);
      expect(hub.metadataForRepo(badRepo).lastSyncError, isNotNull);
      expect(hub.metadataForRepo(okRepo).lastSyncError, isNull);

      const inspected = PluginManifest(
        id: 'kei.zh.diag',
        name: '诊断测试源',
        version: '2.3.4',
        type: 'comic',
        repoUrl: 'https://ok.cadence.test/index.json',
        schemaVersion: 2,
        lang: 'zh-Hans',
        baseUrl: 'https://secret.site.test/api?token=leaked_secret',
        iconUrl: 'https://ok.cadence.test/icon.png?Cookie=abc',
        sha256: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        origin: {
          'provider': 'keiyoushi',
          'pkg': 'eu.kanade.tachiyomi.extension.zh.demo',
          'commit': 'abcdef1234567890',
          'theme': 'madara',
        },
      );
      final diag = hub.buildSanitizedDiagnostics(inspected);
      expect(diag, contains('诊断测试源'));
      expect(diag, contains('kei.zh.diag'));
      expect(diag, contains('v2.3.4'));
      expect(diag, contains('简体中文'));
      expect(diag, contains('abcdef12'));
      // Must NEVER leak full URLs, query tokens, cookies, or local paths
      expect(diag, isNot(contains('http://')));
      expect(diag, isNot(contains('https://')));
      expect(diag, isNot(contains('leaked_secret')));
      expect(diag, isNot(contains('Cookie')));
      expect(diag, isNot(contains('Authorization')));
      expect(diag, isNot(contains(r'C:\')));
      expect(diag, isNot(contains(r'E:\')));
    });
  });
}
