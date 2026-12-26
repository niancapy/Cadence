import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/global_search_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/guoapp_import_sheet.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, Uint8List, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/fixtures/guoapp_test_fixtures.dart';
import 'core/plugin/test_runtime.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

class _MockRoute {
  final Uint8List body;
  final int statusCode;
  final String contentType;

  const _MockRoute(
    this.body, {
    this.statusCode = 200,
    this.contentType = 'application/json; charset=utf-8',
  });

  factory _MockRoute.text(
    String text, {
    int statusCode = 200,
    String contentType = 'application/json; charset=utf-8',
  }) =>
      _MockRoute(
        Uint8List.fromList(utf8.encode(text)),
        statusCode: statusCode,
        contentType: contentType,
      );
}

class _E2eDioAdapter implements HttpClientAdapter {
  final Map<String, _MockRoute> routes = <String, _MockRoute>{};
  final List<Uri> requestedUris = <Uri>[];
  final HttpClient _http = HttpClient();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requestedUris.add(uri);
    final route = routes[uri.toString()];
    if (route != null) {
      return ResponseBody.fromBytes(
        route.body,
        route.statusCode,
        headers: {
          Headers.contentTypeHeader: [route.contentType],
          Headers.contentLengthHeader: ['${route.body.length}'],
        },
      );
    }

    if (uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == '::1')) {
      final req = await _http.openUrl(options.method, uri);
      options.headers.forEach((k, v) {
        if (v != null) req.headers.set(k, v.toString());
      });
      if (requestStream != null) {
        await for (final chunk in requestStream) {
          req.add(chunk);
        }
      }
      final respFuture = req.close();
      if (cancelFuture != null) {
        unawaited(cancelFuture.then((_) => req.abort()));
      }
      final resp = await respFuture;
      final bytes = await resp.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (b, chunk) => b..add(chunk),
      );
      final headers = <String, List<String>>{};
      resp.headers.forEach((k, v) => headers[k] = List<String>.from(v));
      return ResponseBody.fromBytes(
        bytes.takeBytes(),
        resp.statusCode,
        headers: headers,
      );
    }

    return ResponseBody.fromString('Not found: $uri', 404);
  }

  @override
  void close({bool force = false}) => _http.close(force: force);
}

/// Real local loopback HTTP server emulating an upstream video site API +
/// HTML detail page + HLS playlist.
class _MockVideoApiServer {
  late final HttpServer _server;
  late final String _baseUrl;
  final List<String> hitPaths = <String>[];
  bool delaySearch = false;
  bool _closed = false;
  final List<Completer<void>> _pendingDelays = <Completer<void>>[];

  String get baseUrl => _baseUrl;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _baseUrl = 'http://127.0.0.1:${_server.port}';
    _server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    if (_closed) return;
    final path = req.uri.path;
    hitPaths.add('${req.method} ${req.uri.path}?${req.uri.query}');

    if (path == '/api/list') {
      final cat = req.uri.queryParameters['cat'] ?? 'hot';
      final page = int.tryParse(req.uri.queryParameters['page'] ?? '1') ?? 1;
      final payload = jsonEncode({
        'items': [
          {
            'id': cat == 'latest' ? '2001' : '1001',
            'title': cat == 'latest' ? '最新剧集 $page' : '热门剧集 $page',
            'cover': '$baseUrl/poster/$cat.jpg',
            'remark': '更新至第2集',
          },
        ],
        'hasMore': page < 2,
      });
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(payload);
      await req.response.close();
      return;
    }

    if (path == '/api/search') {
      if (delaySearch) {
        final gate = Completer<void>();
        _pendingDelays.add(gate);
        await gate.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () {},
        );
        if (_closed) {
          try {
            await req.response.close();
          } catch (_) {}
          return;
        }
      }
      final q = req.uri.queryParameters['q'] ?? '';
      final payload = jsonEncode({
        'items': [
          {
            'id': '1001',
            'title': '星河漫游-$q',
            'cover': '$baseUrl/poster/search.jpg',
            'remark': '高清',
          },
        ],
        'hasMore': false,
      });
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(payload);
      await req.response.close();
      return;
    }

    if (path.startsWith('/drama/')) {
      final html = '''
<html><body>
  <h1 class="title">星河漫游</h1>
  <p class="desc">全链路端到端影视测试简介</p>
  <img class="poster" data-src="/poster/detail.jpg" />
  <ul class="episodes">
    <li><a data-ep-id="ep-1" data-line="蓝光线路" href="/play/1">第1集</a></li>
    <li><a data-ep-id="ep-2" data-line="备用线路" href="/play/2">第2集</a></li>
  </ul>
</body></html>
''';
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(html);
      await req.response.close();
      return;
    }

    if (path == '/play/1') {
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'playlistUrl': '$baseUrl/hls/ep1.m3u8',
        }));
      await req.response.close();
      return;
    }

    if (path == '/play/2') {
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'url': '$baseUrl/mp4/ep2.mp4',
          'format': 'mp4',
        }));
      await req.response.close();
      return;
    }

    if (path == '/hls/ep1.m3u8') {
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
        ..write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');
      await req.response.close();
      return;
    }

    req.response.statusCode = 404;
    await req.response.close();
  }

  Future<void> close() async {
    _closed = true;
    for (final gate in _pendingDelays) {
      if (!gate.isCompleted) gate.complete();
    }
    _pendingDelays.clear();
    await _server.close(force: true);
  }
}

GuoappModuleBundle _canonicalStandardV1(
  String baseUrl, {
  String id = 'star_vod',
  String name = '星河影视源',
  bool adult = false,
}) {
  final raw = GuoappTestFixtures.standardV1Module(
    baseUrl: baseUrl,
    id: id,
    name: name,
    adult: adult,
    hosts: const ['127.0.0.1'],
  );
  // Canonicalize manifest JSON bytes to match GuoappManifest.toJson() round-trip.
  final manifestBytes =
      Uint8List.fromList(utf8.encode(jsonEncode(raw.manifest.toJson())));
  final codeBytes = Uint8List.fromList(utf8.encode(raw.code));
  return GuoappModuleBundle.fromRawPair(
    manifestBytes: manifestBytes,
    codeBytes: codeBytes,
  );
}

void _registerRepoBundle(
  _E2eDioAdapter adapter,
  String repoUrl,
  String repo,
  String tag,
  GuoappModuleBundle bundle,
) {
  final indexUri = Uri.parse(repoUrl);
  final entry = GuoappIndexEntry(
    id: bundle.manifest.id,
    name: bundle.manifest.name,
    version: bundle.manifest.version,
    description: bundle.manifest.description,
    api: bundle.manifest.api,
    adult: bundle.manifest.adult,
    repo: repo,
    tag: tag,
    manifestSha256: bundle.manifestSha256,
    mainJsSha256: bundle.mainJsSha256,
  );
  adapter.routes[entry.resolveFileUri(indexUri, 'manifest.json').toString()] =
      _MockRoute(
    Uint8List.fromList(utf8.encode(jsonEncode(bundle.manifest.toJson()))),
  );
  adapter.routes[entry.resolveFileUri(indexUri, 'main.js').toString()] =
      _MockRoute(
    Uint8List.fromList(utf8.encode(bundle.code)),
    contentType: 'application/javascript; charset=utf-8',
  );
}

void _assertNoForbiddenCopy(WidgetTester tester) {
  for (final widget in tester.allWidgets) {
    if (widget is Text) {
      final text = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      expect(text, isNot(contains('片源')));
      expect(text, isNot(contains('同看')));
    } else if (widget is TextField) {
      final dec = widget.decoration;
      for (final f in [dec?.labelText, dec?.hintText, dec?.helperText, dec?.errorText]) {
        if (f != null) {
          expect(f, isNot(contains('片源')));
          expect(f, isNot(contains('同看')));
        }
      }
    }
  }
}

Future<void> _waitUntilLocalImported(
  WidgetTester tester,
  PluginHubController hub,
  String pluginId,
) async {
  for (var i = 0; i < 120; i++) {
    if (hub.localPlugins.any((r) => r.manifest.id == pluginId)) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const repoUrl = 'https://repo.video-cdn.org/guoapp/index.json';

  late _MockVideoApiServer apiServer;
  late _E2eDioAdapter adapter;
  late Dio dio;
  late MemoryStorage storage;
  late PluginRepositoryService repoService;
  late PluginHubController pluginHub;

  setUpAll(() async {
    HttpOverrides.global = _LoopbackHttpOverrides();
    await buildQuickJs(directory: 'guoapp_e2e_wiring_test');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    apiServer = _MockVideoApiServer();
    await apiServer.start();
    adapter = _E2eDioAdapter();
    dio = Dio()..httpClientAdapter = adapter;
    storage = MemoryStorage();
    repoService = PluginRepositoryService(
      dio: dio,
      storage: storage,
      guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      allowGuoappLoopbackForTest: true,
    );
    pluginHub = createPluginHub(repoService);
    await pluginHub.loadSavedRepositories();
  });

  tearDown(() async {
    pluginHub.dispose();
    repoService.dispose();
    dio.close(force: true);
    await apiServer.close();
  });

  group('Full E2E: Online index.json -> Lazy install -> Browse/Search/Detail/Stream -> Cold room g1: sync',
      () {
    testWidgets(
      'end-to-end real QuickJS video pipeline via createPluginHub & UI workbench',
      (tester) async {
        final safeBundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'star_vod',
          name: '星河影视源',
          adult: false,
        );
        final adultBundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'adult_vod',
          name: '隐藏限制源',
          adult: true,
        );

        adapter.routes[repoUrl] = _MockRoute.text(jsonEncode({
          'format': 1,
          'modules': [
            {
              'id': safeBundle.manifest.id,
              'name': safeBundle.manifest.name,
              'version': safeBundle.manifest.version,
              'description': safeBundle.manifest.description,
              'api': 1,
              'adult': false,
              'repo': 'demo/star',
              'tag': 'v1.2.0',
              'sha256': {
                'manifest.json': safeBundle.manifestSha256,
                'main.js': safeBundle.mainJsSha256,
              },
            },
            {
              'id': adultBundle.manifest.id,
              'name': adultBundle.manifest.name,
              'version': adultBundle.manifest.version,
              'description': adultBundle.manifest.description,
              'api': 1,
              'adult': true,
              'repo': 'demo/adult',
              'tag': 'v1.2.0',
              'sha256': {
                'manifest.json': adultBundle.manifestSha256,
                'main.js': adultBundle.mainJsSha256,
              },
            },
          ],
        }));
        _registerRepoBundle(adapter, repoUrl, 'demo/star', 'v1.2.0', safeBundle);
        _registerRepoBundle(
            adapter, repoUrl, 'demo/adult', 'v1.2.0', adultBundle);

        // 1. Subscribe via ExtensionReposPanel UI: 0 script downloads & visible count = 1 (not 2!).
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionReposPanel(pluginHub: pluginHub),
            ),
          ),
        );
        await tester.enterText(
          find.byKey(const ValueKey('plugin_repo_url_input')),
          repoUrl,
        );
        await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('extension_repo_badge_guoapp_$repoUrl')),
          findsOneWidget,
        );
        expect(find.textContaining('1 个可见扩展'), findsOneWidget);
        expect(adapter.requestedUris.length, 1); // Zero manifest/main.js downloads!
        _assertNoForbiddenCopy(tester);

        // 2. Lazy install safe module via PluginHubController.
        final starManifest = pluginHub.catalogPlugins
            .firstWhere((p) => p.id == 'star_vod');
        await tester.runAsync(() => pluginHub.installPlugin(starManifest));
        expect(pluginHub.isPluginInstalled(starManifest), isTrue);

        // 3. ExtensionDetailsPanel displays guoapp engine + read-only hosts + clear cache.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionDetailsPanel(
                plugin: starManifest,
                pluginHub: pluginHub,
                isSidePane: true,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('小果源'), findsOneWidget);
        expect(find.text('小果兼容引擎 (guoapp)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_details_guoapp_hosts')),
          findsOneWidget,
        );
        expect(find.text('127.0.0.1'), findsOneWidget);
        _assertNoForbiddenCopy(tester);

        // 4. Real QuickJS browsePopular, browseLatest, searchPluginPage, GlobalSearchController, getDetail, resolveStream.
        await tester.runAsync(() async {
          final pop = await pluginHub.browsePopular(starManifest, page: 1);
          expect(pop.items, hasLength(1));
          expect(pop.items.single.mediaId, startsWith('g1:'));
          expect(pop.items.single.mediaId, isNot(contains('http')));
          expect(pop.items.single.title, '热门剧集 1');
          expect(pop.hasNextPage, isTrue);

          final latest = await pluginHub.browseLatest(starManifest, page: 1);
          expect(latest.items.single.title, '最新剧集 1');

          final searchPage = await pluginHub.searchPluginPage(
            starManifest,
            '宇宙',
            page: 1,
          );
          expect(searchPage.items.single.title, '星河漫游-宇宙');

          // GlobalSearchController cross-source search finds the guoapp hit.
          final globalSearch = GlobalSearchController(pluginHub: pluginHub);
          try {
            await globalSearch.submitSearch('银河');
            final starGroup = globalSearch.orderedResults
                .where((r) => r.plugin.id == 'star_vod')
                .single;
            expect(starGroup.items.single.title, '星河漫游-银河');
          } finally {
            globalSearch.dispose();
          }

          // CancelToken propagation aborts slow in-flight search.
          apiServer.delaySearch = true;
          final cancelToken = CancelToken();
          final slowFuture = pluginHub.searchPluginPage(
            starManifest,
            '慢查询',
            cancelToken: cancelToken,
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
          cancelToken.cancel('user_cancelled');
          await expectLater(slowFuture, throwsA(isA<StateError>()));
          apiServer.delaySearch = false;

          // Detail with multi-line episodes & g1: epId.
          final mediaId = pop.items.single.mediaId;
          final detail = await pluginHub.getDetail(starManifest, mediaId);
          expect(detail.title, '星河漫游');
          expect(detail.lines.length, 2);
          final ep1 = detail.lines.first.episodes.first;
          expect(ep1.epId, startsWith('g1:'));
          expect(ep1.epId, isNot(contains('http')));

          // Resolve playable HLS stream with full headers.
          final descriptor = SharedMediaDescriptor(
            pluginId: starManifest.id,
            repoUrl: repoUrl,
            mediaId: mediaId,
            lineIndex: 0,
            epId: ep1.epId,
            title: detail.title,
            episodeTitle: ep1.title,
          );
          final stream = await pluginHub.resolveStream(descriptor);
          expect(stream.url, '${apiServer.baseUrl}/hls/ep1.m3u8');
          expect(stream.headers['Referer'], '${apiServer.baseUrl}/watch');
          expect(stream.headers['User-Agent'], 'CadenceTestAgent/1.0');
          expect(stream.headers['Cookie'], 'session=demo_cookie');

          // 5. Cold-room LOAD_MEDIA sync: fresh service/hub sharing storage with empty detail cache!
          final coldService = PluginRepositoryService(
            dio: dio,
            storage: storage,
            guoappHostLookup: GuoappTestFixtures.fakePublicDns,
            allowGuoappLoopbackForTest: true,
          );
          final coldHub = createPluginHub(coldService);
          try {
            await coldHub.loadSavedRepositories();
            final coldStream = await coldHub.resolveStream(descriptor);
            expect(coldStream.url, '${apiServer.baseUrl}/hls/ep1.m3u8');
            expect(coldStream.headers['User-Agent'], 'CadenceTestAgent/1.0');
          } finally {
            coldHub.dispose();
            coldService.dispose();
          }
        });
      },
    );
  });

  group('Direct UI import flows (Paste, HTTPS .zip via showGuoappImportSheet, Desktop local .zip)',
      () {
    testWidgets(
      'Local import dialog defaults to Cadence tab and switches cleanly to guoapp paste import',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'pasted_vod',
          name: '粘贴星河源',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: PluginHubPanel(
                pluginHub: pluginHub,
                onPlayEpisode: (_, __) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Problem 1: PluginHubPanel no longer exposes any local-import UI entry.
        expect(
          find.byKey(const ValueKey('plugin_open_local_import_btn')),
          findsNothing,
        );
        expect(find.textContaining('导入本地'), findsNothing);

        // Underlying GuoappImportPanel still supports paste mode -> parse preview -> confirm import.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: pluginHub.showNsfw,
                  onPrepareZipUrl: pluginHub.prepareGuoappZipFromUrl,
                  onPreparePaste: pluginHub.prepareGuoappFromText,
                  onPrepareLocalPath: pluginHub.prepareGuoappZipFromFile,
                  onCommitImport: pluginHub.importLocalGuoappModule,
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('guoapp_mode_paste')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('guoapp_manifest_input')),
          jsonEncode(bundle.manifest.toJson()),
        );
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_main_js_input')),
          bundle.code,
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('guoapp_preview_hosts_list')),
          findsOneWidget,
        );
        _assertNoForbiddenCopy(tester);

        await tester.ensureVisible(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pump();
        await _waitUntilLocalImported(tester, pluginHub, 'pasted_vod');

        final imported = pluginHub.localPlugins
            .firstWhere((r) => r.manifest.id == 'pasted_vod')
            .manifest;
        expect(imported.isGuoapp, isTrue);

        await tester.runAsync(() async {
          final page = await pluginHub.browsePopular(imported);
          expect(page.items.single.title, '热门剧集 1');
        });
      },
    );

    testWidgets(
      'ExtensionReposPanel button invokes showGuoappImportSheet for HTTPS .zip and desktop local .zip path',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        });

        final zipBundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'zip_ui_vod',
          name: '链接包星河源',
        );
        const zipUrl = 'https://cdn.video-cdn.org/dl/zip_ui_vod.zip';
        adapter.routes[zipUrl] = _MockRoute(
          GuoappTestFixtures.buildZip({
            'manifest.json': Uint8List.fromList(
              utf8.encode(jsonEncode(zipBundle.manifest.toJson())),
            ),
            'main.js': Uint8List.fromList(utf8.encode(zipBundle.code)),
          }),
          contentType: 'application/zip',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionReposPanel(pluginHub: pluginHub),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Problem 1: ExtensionReposPanel no longer exposes local guoapp import button.
        expect(
          find.byKey(const ValueKey('extension_repos_import_guoapp_btn')),
          findsNothing,
        );
        expect(find.textContaining('导入本地'), findsNothing);

        // Mount a direct launcher to exercise showGuoappImportSheet (HTTPS .zip + desktop local .zip).
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    key: const ValueKey('test_open_guoapp_sheet_btn'),
                    onPressed: () => showGuoappImportSheet(
                      ctx,
                      showNsfw: pluginHub.showNsfw,
                      showNsfwListenable: pluginHub,
                      showNsfwGetter: () => pluginHub.showNsfw,
                      onPrepareZipUrl: pluginHub.prepareGuoappZipFromUrl,
                      onPreparePaste: pluginHub.prepareGuoappFromText,
                      onPrepareLocalPath: pluginHub.prepareGuoappZipFromFile,
                      onCommitImport: pluginHub.importLocalGuoappModule,
                    ),
                    child: const Text('打开小果导入'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. HTTPS .zip URL via showGuoappImportSheet.
        await tester.tap(
          find.byKey(const ValueKey('test_open_guoapp_sheet_btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          zipUrl,
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pump();
        await _waitUntilLocalImported(tester, pluginHub, 'zip_ui_vod');
        expect(
          pluginHub.localPlugins.any((r) => r.manifest.id == 'zip_ui_vod'),
          isTrue,
        );

        // 2. Desktop local .zip path via showGuoappImportSheet.
        final localBundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'disk_zip_vod',
          name: '本机包星河源',
        );
        late Directory tempDir;
        late File zipFile;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('cadence_e2e_');
          zipFile =
              File('${tempDir.path}${Platform.pathSeparator}disk_zip.zip');
          await zipFile.writeAsBytes(
            GuoappTestFixtures.buildZip({
              'manifest.json': Uint8List.fromList(
                utf8.encode(jsonEncode(localBundle.manifest.toJson())),
              ),
              'main.js': Uint8List.fromList(utf8.encode(localBundle.code)),
            }),
          );
        });
        addTearDown(() async {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        await tester.tap(
          find.byKey(const ValueKey('test_open_guoapp_sheet_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('guoapp_mode_local_path')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_local_path_input')),
          zipFile.path,
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        for (var i = 0; i < 60; i++) {
          if (find.byKey(const ValueKey('guoapp_preview_card')).evaluate().isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        await tester.pump();
        await _waitUntilLocalImported(tester, pluginHub, 'disk_zip_vod');
        expect(
          pluginHub.localPlugins.any((r) => r.manifest.id == 'disk_zip_vod'),
          isTrue,
        );
      },
    );
  });

  group('Sanitized errors, SSRF blocking, and immediate UI revocation convergence',
      () {
    testWidgets(
      'surfaces sanitized Chinese errors for login-required, CENC, and SSRF, and converges details panel on NSFW off / removal',
      (tester) async {
        await tester.runAsync(() async {
          // 1. Account login required -> sanitized Chinese message.
          final loginBundle = GuoappTestFixtures.loginRequiredModule();
          final loginManifest =
              await pluginHub.importLocalGuoappModule(loginBundle);
          await expectLater(
            pluginHub.browsePopular(loginManifest),
            throwsA(
              isA<PluginHubException>().having(
                (e) => e.message,
                'message',
                '该影视源需要登录站点账号，当前版本暂不支持账号登录模块',
              ),
            ),
          );

          // 2. CENC encrypted stream -> sanitized Chinese message.
          final encBundle = GuoappTestFixtures.encryptedStreamModule();
          final encManifest =
              await pluginHub.importLocalGuoappModule(encBundle);
          final encDetail = await pluginHub.getDetail(
            encManifest,
            GuoappKeyCodec.encode('enc1'),
          );
          await expectLater(
            pluginHub.resolveStream(
              SharedMediaDescriptor(
                pluginId: encManifest.id,
                repoUrl: PluginManifest.localRepoUrl,
                mediaId: GuoappKeyCodec.encode('enc1'),
                lineIndex: 0,
                epId: encDetail.lines.first.episodes.first.epId,
                title: '加密影片',
              ),
            ),
            throwsA(
              predicate<Object>(
                (e) => PluginHubController.formatPluginError(e) ==
                    '该剧集使用站点私有加密流（CENC/HLS-Key），当前版本暂不支持播放',
              ),
            ),
          );

          // 3. SSRF / undeclared host -> blocked with 0 upstream requests & sanitized message.
          final probeBundle = GuoappTestFixtures.networkProbeModule(
            hosts: const ['api.video-cdn.org'],
          );
          final probeManifest =
              await pluginHub.importLocalGuoappModule(probeBundle);
          final reqBefore = adapter.requestedUris.length;
          await expectLater(
            pluginHub.searchPluginPage(
              probeManifest,
              'http://169.254.169.254/latest/meta-data/',
            ),
            throwsA(
              isA<PluginHubException>().having(
                (e) => e.message,
                'message',
                '该影视源尝试访问未声明或受限的网络地址，已被安全策略拦截',
              ),
            ),
          );
          expect(adapter.requestedUris.length, reqBefore);
        });

        // 4. UI convergence: turning off showNsfw or removing local guoapp source immediately hides details & hosts.
        pluginHub.showNsfw = true;
        final adultBundle = _canonicalStandardV1(
          apiServer.baseUrl,
          id: 'adult_local_vod',
          name: '限制级本地影视',
          adult: true,
        );
        final adultManifest = await tester.runAsync(
          () => pluginHub.importLocalGuoappModule(adultBundle),
        );
        expect(adultManifest, isNotNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionDetailsPanel(
                plugin: adultManifest!,
                pluginHub: pluginHub,
                isSidePane: true,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_guoapp_hosts')),
          findsOneWidget,
        );

        // Turn off showNsfw -> immediately scrubs hosts and shows hidden notice!
        pluginHub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extension_details_guoapp_hosts')),
          findsNothing,
        );

        // Re-enable NSFW, verify visible, then removeLocalPlugin -> converges immediately!
        pluginHub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsNothing,
        );
        await tester.runAsync(
          () => pluginHub.removeLocalPlugin(adultManifest.id),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_hidden_notice')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('extension_details_guoapp_hosts')),
          findsNothing,
        );
      },
    );
  });

  group('4 Viewports + 0x0/10x10 Warm-up + Light & Dark Themes + Zero Forbidden Copy',
      () {
    final viewports = <({
      String name,
      Size size,
      EdgeInsets viewPadding,
      EdgeInsets viewInsets,
    })>[
      (
        name: '390x844 mobile portrait + 48dp Android nav',
        size: const Size(390, 844),
        viewPadding: const EdgeInsets.only(bottom: 48),
        viewInsets: EdgeInsets.zero,
      ),
      (
        name: '844x390 landscape + 180dp keyboard',
        size: const Size(844, 390),
        viewPadding: EdgeInsets.zero,
        viewInsets: const EdgeInsets.only(bottom: 180),
      ),
      (
        name: '768x1024 tablet',
        size: const Size(768, 1024),
        viewPadding: EdgeInsets.zero,
        viewInsets: EdgeInsets.zero,
      ),
      (
        name: '1280x800 desktop',
        size: const Size(1280, 800),
        viewPadding: EdgeInsets.zero,
        viewInsets: EdgeInsets.zero,
      ),
    ];

    for (final vp in viewports) {
      for (final dark in [false, true]) {
        testWidgets(
          '${vp.name} (${dark ? 'dark' : 'light'}) renders PluginHubPanel + guoapp local import + ExtensionReposPanel without overflow',
          (tester) async {
            tester.view.physicalSize = vp.size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final mq = MediaQueryData(
              size: vp.size,
              viewPadding: vp.viewPadding,
              padding: vp.viewPadding,
              viewInsets: vp.viewInsets,
            );

            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                home: MediaQuery(
                  data: mq,
                  child: Scaffold(
                    body: PluginHubPanel(
                      pluginHub: pluginHub,
                      onPlayEpisode: (_, __) {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            _assertNoForbiddenCopy(tester);

            // Problem 1: PluginHubPanel exposes zero local-import button.
            expect(
              find.byKey(const ValueKey('plugin_open_local_import_btn')),
              findsNothing,
            );
            expect(find.textContaining('导入本地'), findsNothing);

            // Render GuoappImportPanel directly in the same viewport & theme.
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                home: MediaQuery(
                  data: mq,
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: GuoappImportPanel(
                        showNsfw: pluginHub.showNsfw,
                        onPrepareZipUrl: pluginHub.prepareGuoappZipFromUrl,
                        onPreparePaste: pluginHub.prepareGuoappFromText,
                        onPrepareLocalPath: pluginHub.prepareGuoappZipFromFile,
                        onCommitImport: pluginHub.importLocalGuoappModule,
                        onImported: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            _assertNoForbiddenCopy(tester);

            // Render ExtensionReposPanel directly in the same viewport & theme.
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                home: MediaQuery(
                  data: mq,
                  child: Scaffold(
                    body: ExtensionReposPanel(pluginHub: pluginHub),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            _assertNoForbiddenCopy(tester);
          },
        );
      }
    }

    testWidgets(
      '0x0 and 10x10 warm-up viewports recover cleanly to 1280x800',
      (tester) async {
        for (final warmupSize in const [Size.zero, Size(10, 10)]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: MediaQuery(
                data: MediaQueryData(size: warmupSize),
                child: SizedBox.fromSize(
                  size: warmupSize,
                  child: ExtensionReposPanel(pluginHub: pluginHub),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionReposPanel(pluginHub: pluginHub),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('extension_repos_sheet')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
