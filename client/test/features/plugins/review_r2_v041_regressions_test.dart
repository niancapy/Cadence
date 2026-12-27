import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/platform/external_url_launcher.dart';
import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

const _fullRawUrl = DefaultExtensionRepos.fullCatalogUrl;
const _fullMirrorUrl =
    'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/index.v2.json';
const _healthyRepoUrl = 'https://healthy.example/index.v2.json';

const _demoScript =
    'globalThis.manifest={schemaVersion:2,id:"kei.zh.demo",name:"演示漫源",version:"1.0.0",mediaType:"comic",lang:"zh-Hans",nsfw:false,capabilities:["search","detail","pages"]};'
    'async function search(){return{items:[],hasNextPage:false};}'
    'async function getDetail(){return{title:"",cover:"",chapters:[]};}'
    'async function getChapterPages(){return{pages:[]};}';

String _sha256Text(String value) => sha256.convert(utf8.encode(value)).toString();

Map<String, dynamic> _officialPayload() => {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-official',
        'name': 'Cadence Official',
      },
      'plugins': [
        {
          'schemaVersion': 2,
          'id': 'kei.zh.demo',
          'name': '演示漫源',
          'version': '1.0.0',
          'mediaType': 'comic',
          'lang': 'zh-Hans',
          'nsfw': false,
          'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
          'scriptUrl': './plugins/kei.zh.demo.js',
          'sha256': _sha256Text(_demoScript),
        },
        {
          'schemaVersion': 2,
          'id': 'vod.zh.demo',
          'name': '演示影源',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['popular', 'search', 'detail', 'streams'],
          'scriptUrl': './plugins/vod.zh.demo.js',
          'sha256': _sha256Text('// vod'),
        },
      ],
    };

Map<String, dynamic> _healthyRepoPayload() => {
      'schemaVersion': 2,
      'repo': {'id': 'healthy', 'name': 'Healthy'},
      'plugins': [
        {
          'schemaVersion': 2,
          'id': 'healthy.comic.a',
          'name': '健康漫源 A',
          'version': '1.0.0',
          'mediaType': 'comic',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['search', 'detail', 'pages'],
          'scriptUrl': './plugins/a.js',
          'sha256': _sha256Text('// a'),
        },
        {
          'schemaVersion': 2,
          'id': 'healthy.vod.b',
          'name': '健康影源 B',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['search', 'detail', 'streams'],
          'scriptUrl': './plugins/b.js',
          'sha256': _sha256Text('// b'),
        },
      ],
    };

/// SharedPreferences wrapper that forces `setStringList` on a specific key
/// to return `false` while delegating all other operations to [inner].
class _FailingSetStringListPrefs extends Fake implements SharedPreferences {
  final SharedPreferences inner;
  final String failingKey;

  _FailingSetStringListPrefs(this.inner, {required this.failingKey});

  @override
  Object? get(String key) => inner.get(key);

  @override
  String? getString(String key) => inner.getString(key);

  @override
  List<String>? getStringList(String key) => inner.getStringList(key);

  @override
  bool containsKey(String key) => inner.containsKey(key);

  @override
  Set<String> getKeys() => inner.getKeys();

  @override
  Future<bool> setString(String key, String value) =>
      inner.setString(key, value);

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    if (key == failingKey) return false;
    return inner.setStringList(key, value);
  }

  @override
  Future<bool> remove(String key) => inner.remove(key);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Review R2 v0.4.1 regressions (P1-1 through P1-4)', () {
    testWidgets(
      'P1-1: ExtensionReposPanel subscribe button preserves raw URL dot segments and never falls back to jsDelivr',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const dotRepoUrls = <String>[
          'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/sub/../index.v2.json',
          'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/sub/%2E%2e/index.v2.json',
        ];

        for (final rawInput in dotRepoUrls) {
          SharedPreferences.setMockInitialValues({});
          final requestedUrls = <String>[];
          final dio = Dio();
          dio.interceptors.add(InterceptorsWrapper(
            onRequest: (options, handler) {
              requestedUrls.add(options.uri.toString());
              handler.reject(DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                error: 'offline',
              ));
            },
          ));

          final service =
              PluginRepositoryService(dio: dio, storage: MemoryStorage());
          final hub = createPluginHub(service);

          try {
            await tester.pumpWidget(MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: ExtensionReposPanel(pluginHub: hub),
              ),
            ));
            await tester.pumpAndSettle();

            await tester.enterText(
              find.byKey(const ValueKey('plugin_repo_url_input')),
              rawInput,
            );
            await tester.tap(
              find.byKey(const ValueKey('plugin_repo_subscribe_btn')),
            );
            await tester.pumpAndSettle();

            expect(
              requestedUrls,
              [_fullRawUrl],
              reason:
                  'UI subscribe for "$rawInput" must request raw only once (never jsDelivr)',
            );
            expect(
              requestedUrls.any((u) => u.contains('cdn.jsdelivr.net')),
              isFalse,
              reason: 'UI subscribe for "$rawInput" leaked to jsDelivr',
            );

            // Direct service entry also preserves raw dot rejection.
            requestedUrls.clear();
            await tester.runAsync(() async {
              await expectLater(
                service.subscribe(rawInput),
                throwsA(isA<DioException>()),
              );
            });
            expect(requestedUrls, [_fullRawUrl]);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            hub.dispose();
            service.dispose();
            dio.close(force: true);
          }
        }

        // Control: valid `./plugins/kei.zh.demo.js` still retains dual candidates.
        final controlRequested = <String>[];
        const rawScriptUrl =
            'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/plugins/kei.zh.demo.js';
        const mirrorScriptUrl =
            'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/plugins/kei.zh.demo.js';
        final controlDio = Dio();
        controlDio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            controlRequested.add(url);
            if (url == _fullRawUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_officialPayload()),
              ));
              return;
            }
            if (url == mirrorScriptUrl) {
              handler.resolve(Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: utf8.encode(_demoScript),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.connectionTimeout,
            ));
          },
        ));
        final controlService =
            PluginRepositoryService(dio: controlDio, storage: MemoryStorage());
        addTearDown(() {
          controlService.dispose();
          controlDio.close(force: true);
        });
        await tester.runAsync(() async {
          await controlService.subscribe(_fullRawUrl);
          controlRequested.clear();
          final script = await controlService.downloadPluginScriptForTest(
            repoUrl: _fullRawUrl,
            pluginId: 'kei.zh.demo',
          );
          expect(script, _demoScript);
          expect(controlRequested, [rawScriptUrl, mirrorScriptUrl]);
        });
      },
    );

    test(
      'P1-2: corrupted active enablement values ([], null, 1, string, invalid map, truncated JSON) throw FormatException consistently in both batch read and single read while isolating unrelated IDs',
      () async {
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == _healthyRepoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_healthyRepoPayload()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response:
                  Response<String>(requestOptions: options, statusCode: 404),
            ));
          },
        ));
        addTearDown(() => dio.close(force: true));

        const corruptedValues = <String>[
          '[]',
          'null',
          '1',
          '"true"',
          '{"$_healthyRepoUrl": "not-bool"}',
          '{',
        ];

        for (final badJson in corruptedValues) {
          SharedPreferences.setMockInitialValues({});
          final storage = MemoryStorage();
          // Seed unrelated corrupted key too — must stay isolated.
          await storage.setString('plugin.enabled:unrelated.deleted', badJson);

          final seedService =
              PluginRepositoryService(dio: dio, storage: storage);
          final seedHub = createPluginHub(seedService);
          await seedHub.loadSavedRepositories();
          await seedHub.subscribeRepository(_healthyRepoUrl);
          seedHub.dispose();
          seedService.dispose();

          // Inject corrupted value on an ACTIVE plugin ID with no prior UI disable.
          await storage.setString('plugin.enabled:healthy.comic.a', badJson);

          final reopenedService =
              PluginRepositoryService(dio: dio, storage: storage);
          final reopenedHub = createPluginHub(reopenedService);
          try {
            await expectLater(
              reopenedHub.loadSavedRepositories(),
              throwsA(isA<FormatException>()),
              reason: 'batch loadSavedRepositories must throw FormatException for $badJson',
            );
            await expectLater(
              reopenedService.isPluginEnabled(
                'healthy.comic.a',
                repoUrl: _healthyRepoUrl,
              ),
              throwsA(isA<FormatException>()),
              reason: 'single isPluginEnabled must throw FormatException for $badJson',
            );
          } finally {
            reopenedHub.dispose();
            reopenedService.dispose();
          }
        }

        // Control: valid bool, empty map, and per-repo override stay consistent
        // even with unrelated corrupted keys present.
        for (final entry in <String, bool>{
          'true': true,
          'false': false,
          '{}': true,
          '{"$_healthyRepoUrl": false}': false,
          '{"https://other.example/index.v2.json": false}': true,
        }.entries) {
          SharedPreferences.setMockInitialValues({});
          final storage = MemoryStorage();
          await storage.setString('plugin.enabled:unrelated.deleted', '[]');
          final seedService =
              PluginRepositoryService(dio: dio, storage: storage);
          final seedHub = createPluginHub(seedService);
          await seedHub.loadSavedRepositories();
          await seedHub.subscribeRepository(_healthyRepoUrl);
          seedHub.dispose();
          seedService.dispose();

          await storage.setString('plugin.enabled:healthy.comic.a', entry.key);
          final reopenedService =
              PluginRepositoryService(dio: dio, storage: storage);
          final reopenedHub = createPluginHub(reopenedService);
          try {
            await reopenedHub.loadSavedRepositories();
            final comicA = reopenedHub.allPlugins
                .firstWhere((p) => p.id == 'healthy.comic.a');
            expect(
              reopenedHub.isPluginEnabled(comicA),
              entry.value,
              reason: 'batch value mismatch for ${entry.key}',
            );
            expect(
              await reopenedService.isPluginEnabled(
                'healthy.comic.a',
                repoUrl: _healthyRepoUrl,
              ),
              entry.value,
              reason: 'single value mismatch for ${entry.key}',
            );
          } finally {
            reopenedHub.dispose();
            reopenedService.dispose();
          }
        }
      },
    );

    testWidgets(
      'P1-3a: corrupted String seed marker is overwritten on delete so next cold start does not resurrect official repo, while explicit restore still works',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // Pre-populate corrupted non-list String marker.
        SharedPreferences.setMockInitialValues({
          DefaultExtensionRepos.seededUrlsStorageKey: 'corrupted-not-a-list',
        });

        var online = false;
        final requestedUrls = <String>[];
        Dio buildDio() {
          final dio = Dio();
          dio.interceptors.add(InterceptorsWrapper(
            onRequest: (options, handler) {
              final url = options.uri.toString();
              requestedUrls.add(url);
              if (online && (url == _fullRawUrl || url == _fullMirrorUrl)) {
                handler.resolve(Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode(_officialPayload()),
                ));
                return;
              }
              handler.reject(DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                error: 'offline',
              ));
            },
          ));
          return dio;
        }

        final storage = MemoryStorage();
        final dio1 = buildDio();
        final service1 = PluginRepositoryService(dio: dio1, storage: storage);
        final hub1 = createPluginHub(service1);

        try {
          // 1. Offline first start -> seeding fails.
          await tester.runAsync(() async {
            await hub1.loadSavedRepositories();
            final report1 = await hub1.runDefaultRepoSeeding();
            expect(report1.hasFailures, isTrue);
          });

          // 2. Network returns; user adds official repo via ExtensionReposPanel,
          // then deletes it in the same session.
          online = true;
          await tester.pumpWidget(MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(body: ExtensionReposPanel(pluginHub: hub1)),
          ));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const ValueKey('plugin_repo_url_input')),
            _fullRawUrl,
          );
          await tester.tap(
            find.byKey(const ValueKey('plugin_repo_subscribe_btn')),
          );
          await tester.pumpAndSettle();
          expect(hub1.isOfficialRepoSubscribed, isTrue);

          await tester.runAsync(() => hub1.removeRepository(_fullRawUrl));
          await tester.pumpAndSettle();
          expect(hub1.isOfficialRepoSubscribed, isFalse);

          // Marker must now be a valid List<String> containing fullCatalogUrl.
          final prefs = await SharedPreferences.getInstance();
          expect(
            prefs.get(DefaultExtensionRepos.seededUrlsStorageKey),
            isA<List<Object?>>(),
          );
          expect(
            prefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
            [_fullRawUrl],
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          hub1.dispose();
          service1.dispose();
          dio1.close(force: true);
        }

        // 3. Cold restart with fresh service & hub -> 0 requests, stays deleted!
        final dio2 = buildDio();
        final service2 = PluginRepositoryService(dio: dio2, storage: storage);
        final hub2 = createPluginHub(service2);
        addTearDown(() {
          hub2.dispose();
          service2.dispose();
          dio2.close(force: true);
        });

        await tester.runAsync(() async {
          requestedUrls.clear();
          await hub2.loadSavedRepositories();
          expect(hub2.repositories, isEmpty);
          final report2 = await hub2.runDefaultRepoSeeding();
          expect(report2.hasFailures, isFalse);
          expect(requestedUrls, isEmpty);
          expect(hub2.isOfficialRepoSubscribed, isFalse);

          // 4. Explicit one-click restore still works cleanly.
          await hub2.restoreOfficialRepository();
          expect(hub2.isOfficialRepoSubscribed, isTrue);
          expect(requestedUrls, isNotEmpty);
        });
      },
    );

    test(
      'P1-3b: removeRepository explicitly reports failure when setStringList returns false for official seed marker',
      () async {
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == _fullRawUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_officialPayload()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response:
                  Response<String>(requestOptions: options, statusCode: 404),
            ));
          },
        ));
        final innerPrefs = await SharedPreferences.getInstance();
        final failingPrefs = _FailingSetStringListPrefs(
          innerPrefs,
          failingKey: DefaultExtensionRepos.seededUrlsStorageKey,
        );
        final storage = MemoryStorage();
        final service = PluginRepositoryService(dio: dio, storage: storage);
        final hub = PluginHubController(
          repositoryService: service,
          prefsProvider: () async => failingPrefs,
          onUnsubscribeRepo: service.unsubscribe,
          onListCatalogPlugins: service.listCatalogPlugins,
          onListInstalledPlugins: service.listInstalledPlugins,
          onListRepoMetadata: service.listRepositoryMetadata,
        );
        addTearDown(() {
          hub.dispose();
          service.dispose();
          dio.close(force: true);
        });

        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_fullRawUrl);
        expect(hub.isOfficialRepoSubscribed, isTrue);

        await expectLater(
          hub.removeRepository(_fullRawUrl),
          throwsA(
            isA<PluginHubException>().having(
              (e) => e.message,
              'message',
              contains('官方扩展仓删除记录'),
            ),
          ),
        );
        // Core unsubscribe still succeeded locally.
        expect(hub.isOfficialRepoSubscribed, isFalse);
      },
    );

    test(
      'P1-4: Dart ExternalUrlLauncher, Android MainActivity.kt, and Windows flutter_window.cpp enforce the exact aligned rejection table including embedded U+0000 and U+FEFF',
      () {
        // 2 valid HTTPS controls
        for (final valid in const [
          'https://github.com/niancapy/Cadence/releases/latest',
          'https://objects.githubusercontent.com/github-production-release-asset-2e65be/cadence-v0.5.0-android-universal.apk',
        ]) {
          expect(ExternalUrlLauncher.isHttpsUrl(valid), isTrue, reason: valid);
        }

        // Complete aligned rejection samples:
        // - all 32 C0 controls (U+0000..U+001F), including embedded NUL
        // - DEL (U+007F)
        // - all 32 C1 controls (U+0080..U+009F)
        // - all Unicode whitespace code points including U+FEFF
        // - double quote & backslash
        // - all case-insensitive percent-encoded C0/DEL/C1 controls
        // - protocol / empty host / userinfo / percent-in-authority
        final rejected = <String>[
          'http://github.com/niancapy/Cadence',
          'file:///etc/passwd',
          'intent://host/#Intent;end',
          'javascript:alert(1)',
          'https://',
          'https:///path',
          'https://:443/path',
          'https://user:pass@github.com/a',
          'https://@github.com/a',
          'https://github%2ecom/a',
          'https://github.com/a"b',
          r'https://github.com/a\b',
          // C0 (0x00..0x1F)
          for (var c = 0x00; c <= 0x1F; c++)
            'https://github.com/a${String.fromCharCode(c)}b',
          // DEL
          'https://github.com/a${String.fromCharCode(0x7F)}b',
          // C1 (0x80..0x9F)
          for (var c = 0x80; c <= 0x9F; c++)
            'https://github.com/a${String.fromCharCode(c)}b',
          // All ECMAScript / Unicode whitespace code points including U+FEFF
          for (final ws in const [
            0x0020,
            0x00A0,
            0x1680,
            0x2000,
            0x2001,
            0x2002,
            0x2003,
            0x2004,
            0x2005,
            0x2006,
            0x2007,
            0x2008,
            0x2009,
            0x200A,
            0x2028,
            0x2029,
            0x202F,
            0x205F,
            0x3000,
            0xFEFF,
          ])
            'https://github.com/a${String.fromCharCode(ws)}b',
          // Percent-encoded C0 (lower + upper)
          for (var c = 0x00; c <= 0x1F; c++) ...[
            'https://github.com/a%${c.toRadixString(16).padLeft(2, '0')}b',
            'https://github.com/a%${c.toRadixString(16).padLeft(2, '0').toUpperCase()}b',
          ],
          // Percent-encoded DEL
          'https://github.com/a%7fb',
          'https://github.com/a%7Fb',
          // Percent-encoded C1 (%c2%80..%c2%9f, lower + upper)
          for (var c = 0x80; c <= 0x9F; c++) ...[
            'https://github.com/a%c2%${c.toRadixString(16)}b',
            'https://github.com/a%C2%${c.toRadixString(16).toUpperCase()}b',
          ],
        ];

        for (final bad in rejected) {
          expect(
            ExternalUrlLauncher.isHttpsUrl(bad),
            isFalse,
            reason: 'Dart must reject codeUnits=${bad.codeUnits}',
          );
        }

        // Android MainActivity.kt strict alignment checks (including U+FEFF).
        final androidKt = File(
          'android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt',
        ).readAsStringSync();
        expect(androidKt, contains('0xFEFF'));
        expect(androidKt, contains('0x00A0'));
        expect(androidKt, contains('0x2000..0x200A'));
        expect(androidKt, contains('0x00..0x1F'));
        expect(androidKt, contains('0x7F'));
        expect(androidKt, contains('0x80..0x9F'));
        expect(androidKt, contains('c2%[89][0-9a-f]'));

        // Windows flutter_window.cpp strict alignment checks:
        // must explicitly reject embedded NUL and pass explicit byte length
        // (never `-1`) to MultiByteToWideChar.
        final windowsCpp =
            File('windows/runner/flutter_window.cpp').readAsStringSync();
        expect(windowsCpp, contains(r"url.find('\0')"));
        expect(windowsCpp, contains('0xFEFF'));
        expect(windowsCpp, contains('0x0080'));
        expect(windowsCpp, contains('0x009F'));
        expect(
          RegExp(r'MultiByteToWideChar\([^;]*-1\b').hasMatch(windowsCpp),
          isFalse,
          reason:
              'MultiByteToWideChar must use explicit url.size() length, never -1',
        );
      },
    );
  });
}
