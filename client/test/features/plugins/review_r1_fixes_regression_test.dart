import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

const _repoUrl = 'https://review-r1.cadence.test/index.v2.json';

List<int> _buildV2Script({
  required String id,
  required String name,
  required String version,
  bool nsfw = false,
  String extraBody = '',
}) {
  final source = '''
globalThis.manifest = {
  schemaVersion: 2,
  id: '$id',
  name: '$name',
  mediaType: 'comic',
  version: '$version',
  lang: 'zh-Hans',
  nsfw: $nsfw,
  contentWarning: '${nsfw ? 'nsfw' : 'safe'}',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages']
};
globalThis.getPopular = async (page) => {
  $extraBody
  return { items: [], hasNextPage: false };
};
globalThis.getLatest = async (page) => {
  $extraBody
  return { items: [], hasNextPage: false };
};
globalThis.search = async (q, page) => ({ items: [], hasNextPage: false });
globalThis.getDetail = async (id) => ({ title: id, cover: '', desc: '', chapters: [] });
globalThis.getChapterPages = async (c, ch) => ({ pages: [] });
''';
  return utf8.encode(source);
}

Map<String, dynamic> _v2IndexEntry({
  required String id,
  required String name,
  required String version,
  required List<int> bytes,
  bool nsfw = false,
}) {
  return {
    'schemaVersion': 2,
    'id': id,
    'name': name,
    'mediaType': 'comic',
    'version': version,
    'lang': 'zh-Hans',
    'nsfw': nsfw,
    'contentWarning': nsfw ? 'nsfw' : 'safe',
    'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
    'scriptUrl': './$id-$version.js',
    'sha256': sha256.convert(bytes).toString(),
  };
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'quickjs_review_r1_test'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P0-1: PluginRepositoryService atomic showNsfw & visibilityRevision guard',
      () {
    test(
        'direct installPlugin, ensureInstalled, checkForUpdates, and updatePlugin reject adult source when showNsfw == false',
        () async {
      const adultId = 'kei.zh.adult_direct';
      var version = '1.0.0';
      var scriptBytes = _buildV2Script(
        id: adultId,
        name: '成人直调源',
        version: version,
        nsfw: true,
      );

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'r1', 'name': 'R1 Repo'},
                    'plugins': [
                      _v2IndexEntry(
                        id: adultId,
                        name: '成人直调源',
                        version: version,
                        bytes: scriptBytes,
                        nsfw: true,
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
                data: scriptBytes,
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      addTearDown(() {
        service.dispose();
        dio.close(force: true);
      });

      await service.subscribe(_repoUrl);

      // 1. showNsfw == false: direct installPlugin & ensureInstalled must throw PluginDisabledError
      expect(service.showNsfw, isFalse);
      await expectLater(
        service.installPlugin(repoUrl: _repoUrl, pluginId: adultId),
        throwsA(isA<PluginDisabledError>()),
      );
      expect(await service.listInstalledPlugins(), isEmpty);

      // 2. Enable showNsfw -> install v1.0.0 -> disable showNsfw -> ensureInstalled, checkForUpdates, updatePlugin must all reject/hide
      service.showNsfw = true;
      await service.installPlugin(repoUrl: _repoUrl, pluginId: adultId);
      expect((await service.listInstalledPlugins()).single.version, '1.0.0');

      version = '2.0.0';
      scriptBytes = _buildV2Script(
        id: adultId,
        name: '成人直调源',
        version: version,
        nsfw: true,
      );
      service.showNsfw = false;

      await expectLater(
        service.ensureInstalled(repoUrl: _repoUrl, pluginId: adultId),
        throwsA(isA<PluginDisabledError>()),
      );
      expect(await service.checkForUpdates(), isEmpty);
      await expectLater(
        service.updatePlugin(adultId, repoUrl: _repoUrl),
        throwsA(isA<PluginDisabledError>()),
      );
      expect((await service.listInstalledPlugins()).single.version, '1.0.0');
    });

    test(
        'closing showNsfw during suspended updatePlugin download cancels & prevents adult v2.0.0 disk write',
        () async {
      const adultId = 'kei.zh.adult_single_upd';
      final v1Bytes = _buildV2Script(
        id: adultId,
        name: '成人单项升级源',
        version: '1.0.0',
        nsfw: true,
      );
      final v2Bytes = _buildV2Script(
        id: adultId,
        name: '成人单项升级源',
        version: '2.0.0',
        nsfw: true,
      );

      var publishV2 = false;
      final downloadStarted = Completer<void>();
      final releaseDownload = Completer<void>();
      var sawCancel = false;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            if (options.uri.path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'r1', 'name': 'R1 Repo'},
                    'plugins': [
                      _v2IndexEntry(
                        id: adultId,
                        name: '成人单项升级源',
                        version: publishV2 ? '2.0.0' : '1.0.0',
                        bytes: publishV2 ? v2Bytes : v1Bytes,
                        nsfw: true,
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('2.0.0.js')) {
              if (!downloadStarted.isCompleted) downloadStarted.complete();
              final token = options.cancelToken;
              if (token != null) {
                unawaited(token.whenCancel.then((err) {
                  sawCancel = true;
                  if (!releaseDownload.isCompleted) releaseDownload.complete();
                }));
              }
              await releaseDownload.future;
              if (token?.isCancelled == true) {
                handler.reject(
                  DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'nsfw_closed',
                  ),
                );
                return;
              }
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: v2Bytes,
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: v1Bytes,
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      hub.showNsfw = true;
      await hub.subscribeRepository(_repoUrl);
      final adult = hub.catalogPlugins.single;
      await hub.installPlugin(adult);
      expect((await service.listInstalledPlugins()).single.version, '1.0.0');

      publishV2 = true;
      await hub.checkForUpdates();

      final updateFuture = hub.updatePlugin(adult);
      await downloadStarted.future;

      // Close NSFW mid-download -> cancels in-flight download & refuses disk write!
      hub.showNsfw = false;
      if (!releaseDownload.isCompleted) releaseDownload.complete();

      await expectLater(updateFuture, throwsA(isA<PluginHubException>()));
      expect(sawCancel, isTrue);
      expect((await service.listInstalledPlugins()).single.version, '1.0.0');
    });

    test(
        'closing showNsfw during suspended updateAllAvailable download prevents adult v2.0.0 disk write',
        () async {
      const adultId = 'kei.zh.adult_batch_upd';
      final v1Bytes = _buildV2Script(
        id: adultId,
        name: '成人批量升级源',
        version: '1.0.0',
        nsfw: true,
      );
      final v2Bytes = _buildV2Script(
        id: adultId,
        name: '成人批量升级源',
        version: '2.0.0',
        nsfw: true,
      );

      var publishV2 = false;
      final downloadStarted = Completer<void>();
      final releaseDownload = Completer<void>();

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            if (options.uri.path.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'r1', 'name': 'R1 Repo'},
                    'plugins': [
                      _v2IndexEntry(
                        id: adultId,
                        name: '成人批量升级源',
                        version: publishV2 ? '2.0.0' : '1.0.0',
                        bytes: publishV2 ? v2Bytes : v1Bytes,
                        nsfw: true,
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('2.0.0.js')) {
              if (!downloadStarted.isCompleted) downloadStarted.complete();
              final token = options.cancelToken;
              if (token != null) {
                unawaited(token.whenCancel.then((_) {
                  if (!releaseDownload.isCompleted) releaseDownload.complete();
                }));
              }
              await releaseDownload.future;
              if (token?.isCancelled == true) {
                handler.reject(
                  DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'nsfw_closed',
                  ),
                );
                return;
              }
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: v2Bytes,
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: v1Bytes,
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      hub.showNsfw = true;
      await hub.subscribeRepository(_repoUrl);
      await hub.installPlugin(hub.catalogPlugins.single);

      publishV2 = true;
      await hub.checkForUpdates();
      expect(hub.availableUpdates.length, 1);

      final batchFuture = hub.updateAllAvailable();
      await downloadStarted.future;

      hub.showNsfw = false;
      if (!releaseDownload.isCompleted) releaseDownload.complete();

      final result = await batchFuture;
      expect(result.updated, isEmpty);
      expect((await service.listInstalledPlugins()).single.version, '1.0.0');
    });
  });

  group('P1-1: Details revocation on repo deletion & local plugin removal', () {
    testWidgets(
        'mobile ExtensionDetailsPage hides stale metadata and install CTA immediately when repo is removed',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final bytes = _buildV2Script(
        id: 'kei.zh.mob_del',
        name: '待删除仓库源',
        version: '1.0.0',
      );
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'mob', 'name': 'Mobile Repo'},
                  'plugins': [
                    _v2IndexEntry(
                      id: 'kei.zh.mob_del',
                      name: '待删除仓库源',
                      version: '1.0.0',
                      bytes: bytes,
                    ),
                  ],
                }),
              ),
            );
          },
        ),
      );
      final service = PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_repoUrl);
      });
      final target = hub.catalogPlugins.single;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ExtensionDetailsPage(
            plugin: target,
            pluginHub: hub,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('extension_details_install_btn')),
        findsOneWidget,
      );

      await tester.runAsync(() => hub.removeRepository(_repoUrl));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('extension_details_install_btn')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('extension_details_hidden_notice')),
        findsOneWidget,
      );
    });

    testWidgets(
        'desktop Master-Detail pane collapses immediately when selected local plugin is removed',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final hub = PluginHubController();
      addTearDown(hub.dispose);

      await hub.importLocalPlugin(
        id: 'local_del_test',
        name: '本地待删扩展',
        code:
            "globalThis.manifest = { id: 'local_del_test', name: '本地待删扩展', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );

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

      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地待删扩展'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsOneWidget,
      );

      await hub.removeLocalPlugin('local_del_test');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin_master_detail_pane')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('extension_details_install_btn')),
        findsNothing,
      );
    });
  });

  group('P1-2: Top-bar Add Subscription dialog hides NSFW count when showNsfw == false',
      () {
    testWidgets(
        'subscribing 2 safe + 3 NSFW v2 repo reports 2 visible extensions instead of 5',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final safeBytes = _buildV2Script(id: 'kei.zh.s1', name: '安全1', version: '1.0.0');
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'mix', 'name': 'Mixed Repo'},
                  'plugins': [
                    _v2IndexEntry(
                        id: 'kei.zh.s1', name: '安全1', version: '1.0.0', bytes: safeBytes),
                    _v2IndexEntry(
                        id: 'kei.zh.s2', name: '安全2', version: '1.0.0', bytes: safeBytes),
                    _v2IndexEntry(
                        id: 'kei.zh.n1',
                        name: '成人1',
                        version: '1.0.0',
                        bytes: safeBytes,
                        nsfw: true),
                    _v2IndexEntry(
                        id: 'kei.zh.n2',
                        name: '成人2',
                        version: '1.0.0',
                        bytes: safeBytes,
                        nsfw: true),
                    _v2IndexEntry(
                        id: 'kei.zh.n3',
                        name: '成人3',
                        version: '1.0.0',
                        bytes: safeBytes,
                        nsfw: true),
                  ],
                }),
              ),
            );
          },
        ),
      );

      final service = PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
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

      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        _repoUrl,
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('已加载 2 个扩展'), findsOneWidget);
      expect(find.textContaining('已加载 5 个扩展'), findsNothing);
    });
  });

  group('P1-3: createPluginHub propagates CancelToken in browsePopular & browseLatest',
      () {
    for (final latest in const [false, true]) {
      test(
          'createPluginHub ${latest ? 'browseLatest' : 'browsePopular'} aborts underlying Dio HTTP immediately on cancel',
          () async {
        const pluginId = 'kei.zh.cancel_browse';
        final scriptBytes = _buildV2Script(
          id: pluginId,
          name: '取消浏览测试源',
          version: '1.0.0',
          extraBody:
              "await cadence.http.get('https://slow.cadence.test/hang');",
        );

        final httpStarted = Completer<void>();
        CancelToken? seenDioToken;
        var dioCancelled = false;

        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final uri = options.uri.toString();
              if (uri == _repoUrl) {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: jsonEncode({
                      'schemaVersion': 2,
                      'repo': {'id': 'c1', 'name': 'Cancel Repo'},
                      'plugins': [
                        _v2IndexEntry(
                          id: pluginId,
                          name: '取消浏览测试源',
                          version: '1.0.0',
                          bytes: scriptBytes,
                        ),
                      ],
                    }),
                  ),
                );
                return;
              }
              if (uri.endsWith('.js')) {
                handler.resolve(
                  Response<List<int>>(
                    requestOptions: options,
                    statusCode: 200,
                    data: scriptBytes,
                  ),
                );
                return;
              }
              if (uri == 'https://slow.cadence.test/hang') {
                seenDioToken = options.cancelToken;
                if (!httpStarted.isCompleted) httpStarted.complete();
                final token = options.cancelToken;
                if (token != null) {
                  await token.whenCancel;
                  dioCancelled = true;
                  handler.reject(
                    DioException.requestCancelled(
                      requestOptions: options,
                      reason: 'aborted',
                    ),
                  );
                }
                return;
              }
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 404,
                  data: 'not found',
                ),
              );
            },
          ),
        );

        final service =
            PluginRepositoryService(dio: dio, storage: MemoryStorage());
        final hub = createPluginHub(service);
        addTearDown(() {
          hub.dispose();
          service.dispose();
          dio.close(force: true);
        });

        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_repoUrl);
        final installed = await hub.installPlugin(hub.catalogPlugins.single);

        final token = CancelToken();
        final callFuture = latest
            ? hub.browseLatest(installed, cancelToken: token)
            : hub.browsePopular(installed, cancelToken: token);

        await httpStarted.future;
        token.cancel('user_left');

        await expectLater(
          callFuture.timeout(const Duration(seconds: 2)),
          throwsA(isA<StateError>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(seenDioToken, isNotNull);
        expect(seenDioToken!.isCancelled, isTrue);
        expect(dioCancelled, isTrue);
      });
    }
  });

  group('P1-4: cancelBatchUpdate maintains strict disk & memory consistency',
      () {
    test(
        'createPluginHub cancelBatchUpdate aborts in-flight Dio download so disk and memory both stay at v1.0.0',
        () async {
      const idA = 'kei.zh.batch_a';
      const idB = 'kei.zh.batch_b';
      final a1 = _buildV2Script(id: idA, name: '批量A', version: '1.0.0');
      final a2 = _buildV2Script(id: idA, name: '批量A', version: '2.0.0');
      final b1 = _buildV2Script(id: idB, name: '批量B', version: '1.0.0');
      final b2 = _buildV2Script(id: idB, name: '批量B', version: '2.0.0');

      var publishV2 = false;
      final a2Started = Completer<void>();
      final releaseA2 = Completer<void>();
      var b2Requested = false;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final p = options.uri.path;
            if (p.endsWith('.json')) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {'id': 'bat', 'name': 'Batch Repo'},
                    'plugins': [
                      _v2IndexEntry(
                        id: idA,
                        name: '批量A',
                        version: publishV2 ? '2.0.0' : '1.0.0',
                        bytes: publishV2 ? a2 : a1,
                      ),
                      _v2IndexEntry(
                        id: idB,
                        name: '批量B',
                        version: publishV2 ? '2.0.0' : '1.0.0',
                        bytes: publishV2 ? b2 : b1,
                      ),
                    ],
                  }),
                ),
              );
              return;
            }
            if (p.endsWith('$idA-2.0.0.js')) {
              if (!a2Started.isCompleted) a2Started.complete();
              final token = options.cancelToken;
              if (token != null) {
                unawaited(token.whenCancel.then((_) {
                  if (!releaseA2.isCompleted) releaseA2.complete();
                }));
              }
              await releaseA2.future;
              if (token?.isCancelled == true) {
                handler.reject(
                  DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'batch_cancelled',
                  ),
                );
                return;
              }
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: a2,
                ),
              );
              return;
            }
            if (p.endsWith('$idB-2.0.0.js')) {
              b2Requested = true;
              handler.resolve(
                Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: b2,
                ),
              );
              return;
            }
            handler.resolve(
              Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: p.contains(idA) ? a1 : b1,
              ),
            );
          },
        ),
      );

      final service = PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      await hub.subscribeRepository(_repoUrl);
      final pluginA = hub.catalogPlugins.firstWhere((p) => p.id == idA);
      final pluginB = hub.catalogPlugins.firstWhere((p) => p.id == idB);
      await hub.installPlugin(pluginA);
      await hub.installPlugin(pluginB);

      publishV2 = true;
      await hub.checkForUpdates();
      expect(hub.availableUpdates.length, 2);

      final batchFuture = hub.updateAllAvailable();
      await a2Started.future;

      hub.cancelBatchUpdate();
      if (!releaseA2.isCompleted) releaseA2.complete();

      final result = await batchFuture;
      final diskA =
          (await service.listInstalledPlugins()).firstWhere((p) => p.id == idA);
      final memA = hub.installedManifestFor(pluginA)!;

      // Disk and memory must match 100% (no tear!) and item B must never start
      expect(diskA.version, memA.version);
      expect(diskA.version, '1.0.0');
      expect(result.updated, isEmpty);
      expect(result.failed, isEmpty);
      expect(result.skippedCount, 2);
      expect(b2Requested, isFalse);
    });

    test(
        'when custom onApplyUpdates without CancelToken finishes writing v2.0.0 after cancelBatchUpdate, hub commits memory to match disk and skips remaining items',
        () async {
      const idA = 'kei.zh.custom_a';
      const idB = 'kei.zh.custom_b';
      const pluginA1 = PluginManifest(
        id: idA,
        name: '自定义A',
        version: '1.0.0',
        type: 'comic',
        repoUrl: _repoUrl,
        schemaVersion: 2,
      );
      const pluginA2 = PluginManifest(
        id: idA,
        name: '自定义A',
        version: '2.0.0',
        type: 'comic',
        repoUrl: _repoUrl,
        schemaVersion: 2,
      );
      const pluginB1 = PluginManifest(
        id: idB,
        name: '自定义B',
        version: '1.0.0',
        type: 'comic',
        repoUrl: _repoUrl,
        schemaVersion: 2,
      );
      const pluginB2 = PluginManifest(
        id: idB,
        name: '自定义B',
        version: '2.0.0',
        type: 'comic',
        repoUrl: _repoUrl,
        schemaVersion: 2,
      );

      final gateA = Completer<void>();
      final startedA = Completer<void>();
      var startedB = false;
      final diskVersions = <String, String>{idA: '1.0.0', idB: '1.0.0'};

      final hub = PluginHubController(
        onListCatalogPlugins: () async => const [pluginA1, pluginB1],
        onListInstalledPlugins: () async => const [pluginA1, pluginB1],
        onCheckUpdates: (_) async => const PluginUpdateCheckResult(
          updates: [
            PluginUpdateItem(repoUrl: _repoUrl, current: pluginA1, latest: pluginA2),
            PluginUpdateItem(repoUrl: _repoUrl, current: pluginB1, latest: pluginB2),
          ],
        ),
        onApplyUpdates: (item) async {
          if (item.latest.id == idA) {
            startedA.complete();
            await gateA.future;
            diskVersions[idA] = '2.0.0';
            return pluginA2;
          }
          startedB = true;
          diskVersions[idB] = '2.0.0';
          return pluginB2;
        },
      );
      addTearDown(hub.dispose);

      await hub.loadSavedRepositories();
      await hub.checkForUpdates();

      final batchFuture = hub.updateAllAvailable();
      await startedA.future;
      hub.cancelBatchUpdate();
      gateA.complete();

      final result = await batchFuture;
      expect(diskVersions[idA], '2.0.0');
      expect(hub.installedManifestFor(pluginA1)!.version, '2.0.0');
      expect(result.updated.map((p) => p.id), [idA]);
      expect(result.skippedCount, 1);
      expect(startedB, isFalse);
      expect(hub.availableUpdates.map((u) => u.latest.id), [idB]);
    });
  });
}
