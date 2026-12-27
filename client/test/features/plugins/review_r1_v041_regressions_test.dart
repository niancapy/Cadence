import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/platform/external_url_launcher.dart';
import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/extensions_tab_view.dart';
import 'package:cadence_client/main.dart' show CadenceApp, createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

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

Map<String, dynamic> _officialCatalogPayload({
  String scriptUrl = './plugins/kei.zh.demo.js',
  String? scriptSha,
}) =>
    {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-official',
        'name': 'Cadence Keiyoushi Converted Repo',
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
          'scriptUrl': scriptUrl,
          'sha256': scriptSha ?? _sha256Text(_demoScript),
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

Map<String, dynamic> _healthyThirdPartyPayload() => {
      'schemaVersion': 2,
      'repo': {
        'id': 'healthy-repo',
        'name': 'Healthy Repo',
      },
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Review R1 v0.4.1 regressions (P1-1 through P1-7)', () {
    testWidgets(
      'P1-1: retry after failed restoreOfficialRepository replays restore from both ExtensionReposPanel and ExtensionsTabView',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final entryPoint in ['repos_panel', 'extensions_tab']) {
          SharedPreferences.setMockInitialValues({});
          var online = true;
          final requestedUrls = <String>[];
          final dio = Dio();
          dio.interceptors.add(InterceptorsWrapper(
            onRequest: (options, handler) {
              final url = options.uri.toString();
              requestedUrls.add(url);
              if (online && (url == _fullRawUrl || url == _fullMirrorUrl)) {
                handler.resolve(Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode(_officialCatalogPayload()),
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

          final storage = MemoryStorage();
          final service = PluginRepositoryService(dio: dio, storage: storage);
          final hub = createPluginHub(service);
          final filterCtrl = TextEditingController();
          final filterFocus = FocusNode();

          try {
            await tester.runAsync(() async {
              await hub.loadSavedRepositories();
              final initial = await hub.runDefaultRepoSeeding();
              expect(initial.hasFailures, isFalse);
              expect(hub.isOfficialRepoSubscribed, isTrue);

              // User manually deletes official repo (leaving seeded marker set).
              await hub.removeRepository(_fullRawUrl);
              expect(hub.isOfficialRepoSubscribed, isFalse);
            });

            // Go offline and trigger explicit restore -> must enter failed state.
            online = false;
            requestedUrls.clear();
            await tester.runAsync(() async {
              await expectLater(
                hub.restoreOfficialRepository(),
                throwsA(isA<PluginHubException>()),
              );
            });
            expect(hub.defaultRepoSeedState.isFailed, isTrue);
            expect(hub.isOfficialRepoSubscribed, isFalse);

            // Render target UI surface with failure banner visible.
            if (entryPoint == 'repos_panel') {
              await tester.pumpWidget(MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: Scaffold(
                  body: ExtensionReposPanel(
                    pluginHub: hub,
                  ),
                ),
              ));
            } else {
              await tester.pumpWidget(MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: Scaffold(
                  body: ExtensionsTabView(
                    pluginHub: hub,
                    sidePad: 16,
                    filterController: filterCtrl,
                    filterFocusNode: filterFocus,
                    onSelectExtension: (_) {},
                    onBrowseExtension: (_) {},
                    onOpenAddSubscription: () {},
                    onOpenRepos: () {},
                    onOpenLanguageFilter: () {},
                  ),
                ),
              ));
            }
            await tester.pumpAndSettle();

            final retryKey = entryPoint == 'repos_panel'
                ? const ValueKey('extension_repos_seed_retry_btn')
                : const ValueKey('extensions_seed_retry_btn');
            expect(find.byKey(retryKey), findsOneWidget, reason: entryPoint);

            // Reconnect and tap "立即重试" -> MUST actually request & restore!
            online = true;
            requestedUrls.clear();
            await tester.tap(find.byKey(retryKey));
            await tester.pumpAndSettle();

            expect(
              requestedUrls,
              isNotEmpty,
              reason: '$entryPoint retry must issue network request',
            );
            expect(
              hub.isOfficialRepoSubscribed,
              isTrue,
              reason: '$entryPoint retry must restore official repo',
            );
            expect(
              hub.defaultRepoSeedState,
              DefaultRepoSeedState.ready,
              reason: '$entryPoint retry must reach ready state',
            );

            // Confirm normal cold-start seeding still respects deletion marker.
            await tester.runAsync(() async {
              await hub.removeRepository(_fullRawUrl);
              requestedUrls.clear();
              final coldReport = await hub.runDefaultRepoSeeding();
              expect(coldReport.skippedAlreadySeededUrls, [_fullRawUrl]);
              expect(requestedUrls, isEmpty);
              expect(hub.isOfficialRepoSubscribed, isFalse);
            });
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            filterCtrl.dispose();
            filterFocus.dispose();
            hub.dispose();
            service.dispose();
            dio.close(force: true);
          }
        }
      },
    );

    test(
      'P1-2: offline first launch -> manual add official repo -> delete in same session -> next cold start does not resurrect official repo',
      () async {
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
                  data: jsonEncode(_officialCatalogPayload()),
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
        addTearDown(() {
          dio1.close(force: true);
        });

        // 1. Offline first start -> seeding fails, no marker yet.
        await hub1.loadSavedRepositories();
        final seed1 = await hub1.runDefaultRepoSeeding();
        expect(seed1.hasFailures, isTrue);
        expect(hub1.isOfficialRepoSubscribed, isFalse);

        // 2. Network returns; user manually adds official repo via normal
        // subscribeRepository, then explicitly deletes it in the same session.
        online = true;
        await hub1.subscribeRepository(_fullRawUrl);
        expect(hub1.isOfficialRepoSubscribed, isTrue);
        await hub1.removeRepository(_fullRawUrl);
        expect(hub1.isOfficialRepoSubscribed, isFalse);
        hub1.dispose();
        service1.dispose();

        // 3. Cold restart with fresh service & controller -> 0 requests, stays empty.
        final dio2 = buildDio();
        final service2 = PluginRepositoryService(dio: dio2, storage: storage);
        final hub2 = createPluginHub(service2);
        addTearDown(() {
          hub2.dispose();
          service2.dispose();
          dio2.close(force: true);
        });

        requestedUrls.clear();
        await hub2.loadSavedRepositories();
        expect(hub2.repositories, isEmpty);
        final seed2 = await hub2.runDefaultRepoSeeding();
        expect(seed2.hasFailures, isFalse);
        expect(seed2.skippedAlreadySeededUrls, [_fullRawUrl]);
        expect(requestedUrls, isEmpty);
        expect(hub2.isOfficialRepoSubscribed, isFalse);

        // 4. Explicit one-click restore still works on demand.
        await hub2.restoreOfficialRepository();
        expect(hub2.isOfficialRepoSubscribed, isTrue);
        expect(requestedUrls, isNotEmpty);
      },
    );

    test(
      'P1-3: corrupted unrelated/deleted/uninstalled plugin.enabled key does not block healthy repo subscribe or loadSavedRepositories, while active plugin corruption still fails clearly',
      () async {
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == _healthyRepoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_healthyThirdPartyPayload()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<String>(requestOptions: options, statusCode: 404),
            ));
          },
        ));
        addTearDown(() => dio.close(force: true));

        // Scenario A: Corrupted legacy/unrelated/deleted enablement keys present BEFORE first subscribe.
        final storageA = MemoryStorage();
        await storageA.setString('plugin.enabled:unrelated.old', '{');
        await storageA.setString('plugin.enabled:deleted.legacy', 'not-json');
        final serviceA = PluginRepositoryService(dio: dio, storage: storageA);
        final hubA = createPluginHub(serviceA);
        addTearDown(() {
          hubA.dispose();
          serviceA.dispose();
        });

        await hubA.loadSavedRepositories();
        final subscribed = await hubA.subscribeRepository(_healthyRepoUrl);
        expect(subscribed, hasLength(2));
        expect(hubA.repositories.single.repoUrl, _healthyRepoUrl);

        // Scenario B: Cold restart loadSavedRepositories() with unrelated corrupted keys still succeeds.
        final serviceB = PluginRepositoryService(dio: dio, storage: storageA);
        final hubB = createPluginHub(serviceB);
        addTearDown(() {
          hubB.dispose();
          serviceB.dispose();
        });
        await hubB.loadSavedRepositories();
        expect(hubB.repositories.single.repoUrl, _healthyRepoUrl);
        expect(hubB.allPlugins, hasLength(2));

        // Scenario C: Corrupted key belonging to an ACTIVE plugin in the catalog still throws clearly.
        await storageA.setString('plugin.enabled:healthy.comic.a', '{');
        final serviceC = PluginRepositoryService(dio: dio, storage: storageA);
        final hubC = createPluginHub(serviceC);
        addTearDown(() {
          hubC.dispose();
          serviceC.dispose();
        });
        await expectLater(
          hubC.loadSavedRepositories(),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'P1-4: failing prefsProvider produces zero unhandled Zone errors, sets failed state (never stuck in seeding), and allows subsequent retry once storage recovers',
      () async {
        var failPrefs = true;
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url == _fullRawUrl || url == _fullMirrorUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_officialCatalogPayload()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<String>(requestOptions: options, statusCode: 404),
            ));
          },
        ));
        final storage = MemoryStorage();
        final service = PluginRepositoryService(dio: dio, storage: storage);
        final hub = PluginHubController(
          repositoryService: service,
          onListCatalogPlugins: service.listCatalogPlugins,
          onListInstalledPlugins: service.listInstalledPlugins,
          onListRepoMetadata: service.listRepositoryMetadata,
          prefsProvider: () async {
            if (failPrefs) {
              throw StateError('simulated prefs disk I/O failure');
            }
            return SharedPreferences.getInstance();
          },
        );
        addTearDown(() {
          hub.dispose();
          service.dispose();
          dio.close(force: true);
        });

        final unhandledZoneErrors = <Object>[];
        DefaultRepoSeedReport? report;

        await runZonedGuarded(() async {
          try {
            report = await hub.runDefaultRepoSeeding();
          } on Object {
            // Even if an error were thrown, no duplicate unhandled error may leak.
          }
          await Future<void>.delayed(Duration.zero);
        }, (error, stack) {
          unhandledZoneErrors.add(error);
        });

        expect(unhandledZoneErrors, isEmpty);
        expect(hub.defaultRepoSeedState.isFailed, isTrue);
        expect(hub.defaultRepoSeedState.isSeeding, isFalse);
        expect(report?.hasFailures, isTrue);

        // Once preferences recover, retrying succeeds cleanly.
        failPrefs = false;
        final retryReport = await hub.retryDefaultRepoSeeding();
        expect(retryReport.hasFailures, isFalse);
        expect(hub.defaultRepoSeedState, DefaultRepoSeedState.ready);
        expect(hub.isOfficialRepoSubscribed, isTrue);
      },
    );

    testWidgets(
      'P1-5a: unmounting CadenceApp while initial seed index request is in-flight commits zero storage entries and raises zero framework errors when late 200 arrives',
      (tester) async {
        final storage = MemoryStorage();
        final requestStarted = Completer<void>();
        final releaseResponse = Completer<void>();
        var requestCount = 0;

        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) async {
            requestCount++;
            if (!requestStarted.isCompleted) requestStarted.complete();
            await releaseResponse.future;
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode(_officialCatalogPayload()),
            ));
          },
        ));

        await tester.pumpWidget(CadenceApp(
          enableDefaultRepoSeeding: true,
          player: FakePlayer(),
          pluginRepository: PluginRepositoryService(dio: dio, storage: storage),
        ));
        await tester.pumpAndSettle();
        expect(requestStarted.isCompleted, isTrue);
        expect(requestCount, 1);

        // Unmount root CadenceApp while request is still in-flight.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        // Late 200 arrives after dispose.
        releaseResponse.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 50));

        final indexKeys = (await storage.getKeys())
            .where((k) => k.startsWith('plugin.index:'))
            .toList();
        expect(indexKeys, isEmpty, reason: 'disposed seed must commit 0 index keys');
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'P1-5b: disposing PluginHubController & PluginRepositoryService during in-flight seed commits zero storage entries and never reports disposed ChangeNotifier error',
      () async {
        final storage = MemoryStorage();
        final requestStarted = Completer<void>();
        final releaseResponse = Completer<void>();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) async {
            if (!requestStarted.isCompleted) requestStarted.complete();
            await releaseResponse.future;
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode(_officialCatalogPayload()),
            ));
          },
        ));

        final service = PluginRepositoryService(dio: dio, storage: storage);
        final hub = createPluginHub(service);
        await hub.loadSavedRepositories();

        final seedingFuture = hub.runDefaultRepoSeeding();
        await requestStarted.future;

        hub.dispose();
        service.dispose();
        releaseResponse.complete();

        final report = await seedingFuture;
        final errorStrings =
            report.failedUrls.values.map((e) => e.toString()).join('\n');
        expect(
          errorStrings,
          isNot(contains('was used after being disposed')),
        );
        final indexKeys = (await storage.getKeys())
            .where((k) => k.startsWith('plugin.index:'))
            .toList();
        expect(indexKeys, isEmpty);
      },
    );

    test(
      'P1-6: raw scriptUrl or repo URL containing dot segments or percent-encoded dot segments never falls back to jsDelivr mirror even when normalized URI stays inside official prefix',
      () async {
        const dotCases = <String>[
          'plugins/../plugins/kei.zh.demo.js',
          'plugins/%2e%2e/plugins/kei.zh.demo.js',
          'plugins/.%2E/plugins/kei.zh.demo.js',
          'plugins/./kei.zh.demo.js',
          '%2e/plugins/kei.zh.demo.js',
          '././plugins/kei.zh.demo.js',
          './plugins/../plugins/kei.zh.demo.js',
        ];

        for (final rawScriptPath in dotCases) {
          final requestedUrls = <String>[];
          final dio = Dio();
          dio.interceptors.add(InterceptorsWrapper(
            onRequest: (options, handler) {
              final url = options.uri.toString();
              requestedUrls.add(url);
              if (url == _fullRawUrl) {
                handler.resolve(Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode(
                    _officialCatalogPayload(scriptUrl: rawScriptPath),
                  ),
                ));
                return;
              }
              handler.reject(DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
                error: 'timeout',
              ));
            },
          ));

          final service =
              PluginRepositoryService(dio: dio, storage: MemoryStorage());
          try {
            await service.subscribe(_fullRawUrl);
            requestedUrls.clear();
            await expectLater(
              service.downloadPluginScriptForTest(
                repoUrl: _fullRawUrl,
                pluginId: 'kei.zh.demo',
              ),
              throwsA(isA<DioException>()),
            );
            expect(
              requestedUrls.any((u) => u.contains('cdn.jsdelivr.net')),
              isFalse,
              reason: 'rawScriptPath="$rawScriptPath" must never hit jsDelivr',
            );
            expect(requestedUrls, hasLength(1), reason: rawScriptPath);
          } finally {
            service.dispose();
            dio.close(force: true);
          }
        }

        // Also verify raw repo URL with interior parent segment never falls back to jsDelivr.
        const rawDotRepoUrl =
            'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/sub/../index.v2.json';
        final requestedRepoUrls = <String>[];
        final repoDio = Dio();
        repoDio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedRepoUrls.add(options.uri.toString());
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.connectionTimeout,
            ));
          },
        ));
        final repoService =
            PluginRepositoryService(dio: repoDio, storage: MemoryStorage());
        try {
          await expectLater(
            repoService.subscribe(rawDotRepoUrl),
            throwsA(isA<DioException>()),
          );
          expect(
            requestedRepoUrls.any((u) => u.contains('cdn.jsdelivr.net')),
            isFalse,
          );
          expect(requestedRepoUrls, hasLength(1));
        } finally {
          repoService.dispose();
          repoDio.close(force: true);
        }
      },
    );

    test(
      'P1-7: Dart ExternalUrlLauncher, Android MainActivity.kt, and Windows flutter_window.cpp enforce the exact aligned unsafe character & percent-encoded control rejection table',
      () {
        const rejectedUrls = <String>[
          'http://github.com/niancapy/Cadence',
          'file:///etc/passwd',
          'intent://scan/#Intent;end',
          'javascript:alert(1)',
          'https:///missing-host',
          'https://:443/missing-host',
          'https://user:pass@github.com/a',
          'https://@github.com/a',
          'https://github.com/a"b',
          r'https://github.com/a\b',
          'https://github.com/a b',
          'https://github.com/a\tb',
          'https://github.com/a\u00A0b',
          'https://github.com/a\x00b',
          'https://github.com/a\x1fb',
          'https://github.com/a\x7fb',
          'https://github.com/a\u0080b',
          'https://github.com/a\u009fb',
          'https://github.com/a%00b',
          'https://github.com/a%0ab',
          'https://github.com/a%0Db',
          'https://github.com/a%1fb',
          'https://github.com/a%7Fb',
          'https://github.com/a%c2%80b',
          'https://github.com/a%C2%85b',
          'https://github.com/a%c2%9Fb',
        ];
        for (final bad in rejectedUrls) {
          expect(
            ExternalUrlLauncher.isHttpsUrl(bad),
            isFalse,
            reason: 'Dart must reject: $bad',
          );
        }
        expect(
          ExternalUrlLauncher.isHttpsUrl(
            'https://github.com/niancapy/Cadence/releases/download/v0.5.0/cadence-v0.5.0-android-universal.apk',
          ),
          isTrue,
        );

        // Static alignment check against Android MainActivity.kt and Windows flutter_window.cpp.
        final androidKt = File(
          'android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt',
        ).readAsStringSync();
        expect(androidKt, contains('https://'));
        expect(androidKt, contains('0x80..0x9F'));
        expect(androidKt, contains('0x7F'));
        expect(androidKt, contains(r'''ch == '"' '''));
        expect(androidKt, contains(r'''ch == '\\' '''));
        expect(androidKt, contains('c2%[89][0-9a-f]'));
        expect(androidKt, contains('0[0-9a-f]|1[0-9a-f]|7f'));

        final windowsCpp = File('windows/runner/flutter_window.cpp')
            .readAsStringSync();
        expect(windowsCpp, contains('"https://"'));
        expect(windowsCpp, contains('0x0080'));
        expect(windowsCpp, contains('0x009F'));
        expect(windowsCpp, contains('0x007F'));
        expect(windowsCpp, contains("L'\"'"));
        expect(windowsCpp, contains(r"L'\\'"));
        expect(windowsCpp, contains('MultiByteToWideChar'));
        expect(windowsCpp, contains('HasPercentEncodedControl'));
      },
    );
  });
}
