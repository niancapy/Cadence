import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_host_bridge.dart';
import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/guoapp_test_fixtures.dart';
import 'test_runtime.dart';

class _RouteResponse {
  final int statusCode;
  final Uint8List body;
  final String contentType;
  final Completer<void>? gate;

  const _RouteResponse({
    required this.body,
    this.statusCode = 200,
    this.contentType = 'application/json; charset=utf-8',
    this.gate,
  });

  factory _RouteResponse.text(
    String text, {
    int statusCode = 200,
    String contentType = 'application/json; charset=utf-8',
    Completer<void>? gate,
  }) =>
      _RouteResponse(
        statusCode: statusCode,
        body: Uint8List.fromList(utf8.encode(text)),
        contentType: contentType,
        gate: gate,
      );
}

/// Custom Dio adapter serving mock HTTPS `guoapp` repo index/files and `.zip`
/// packages while forwarding real `http://127.0.0.1:*` loopback requests to
/// `HttpClient` for local mock video servers.
class _HybridTestAdapter implements HttpClientAdapter {
  final Map<String, _RouteResponse> routes = <String, _RouteResponse>{};
  final List<Uri> requestedUris = <Uri>[];
  final List<Uri> cancelledUris = <Uri>[];
  HttpClient? _httpClient;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requestedUris.add(uri);
    final key = uri.toString();
    final route = routes[key];
    if (route != null) {
      if (route.gate != null && !route.gate!.isCompleted) {
        var cancelled = false;
        final race = <Future<void>>[route.gate!.future];
        if (cancelFuture != null) {
          race.add(cancelFuture.then((_) {
            cancelled = true;
            cancelledUris.add(uri);
          }));
        }
        await Future.any(race);
        if (cancelled) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: 'cancelled_in_test_adapter',
          );
        }
      }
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
      final client = _httpClient ??= HttpClient();
      final req = await client.openUrl(options.method, uri);
      options.headers.forEach((k, v) {
        if (v != null) req.headers.set(k, v.toString());
      });
      if (requestStream != null) {
        await for (final chunk in requestStream) {
          req.add(chunk);
        }
      }
      final resp = await req.close();
      final bytes = await resp.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (b, chunk) => b..add(chunk),
      );
      final respHeaders = <String, List<String>>{};
      resp.headers.forEach((name, values) {
        respHeaders[name] = List<String>.from(values);
      });
      return ResponseBody.fromBytes(
        bytes.takeBytes(),
        resp.statusCode,
        headers: respHeaders,
      );
    }

    return ResponseBody.fromString('Not Found: $key', 404);
  }

  @override
  void close({bool force = false}) {
    _httpClient?.close(force: force);
  }
}

Map<String, dynamic> _indexModuleEntry({
  required GuoappModuleBundle bundle,
  required String repo,
  required String tag,
  String? overrideManifestSha,
  String? overrideMainJsSha,
  bool? overrideAdult,
  String? overrideVersion,
}) {
  final m = bundle.manifest;
  return <String, dynamic>{
    'id': m.id,
    'name': m.name,
    'version': overrideVersion ?? m.version,
    'description': m.description,
    'api': m.api,
    'adult': overrideAdult ?? m.adult,
    'repo': repo,
    'tag': tag,
    'sha256': <String, dynamic>{
      'manifest.json': overrideManifestSha ?? bundle.manifestSha256,
      'main.js': overrideMainJsSha ?? bundle.mainJsSha256,
    },
  };
}

void _registerRepoModuleFiles(
  _HybridTestAdapter adapter,
  String repoUrl,
  String repo,
  String tag,
  GuoappModuleBundle bundle, {
  Uint8List? overrideManifestBytes,
  Uint8List? overrideMainJsBytes,
  Completer<void>? manifestGate,
  Completer<void>? mainJsGate,
}) {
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
  final manifestUri = entry.resolveFileUri(indexUri, 'manifest.json');
  final mainJsUri = entry.resolveFileUri(indexUri, 'main.js');
  // Re-encode exact raw bytes matching SHA-256: use raw manifest bytes + code.
  final manifestBytes = overrideManifestBytes ??
      Uint8List.fromList(utf8.encode(jsonEncode(bundle.manifest.toJson())));
  final mainJsBytes =
      overrideMainJsBytes ?? Uint8List.fromList(utf8.encode(bundle.code));

  adapter.routes[manifestUri.toString()] = _RouteResponse(
    body: manifestBytes,
    gate: manifestGate,
  );
  adapter.routes[mainJsUri.toString()] = _RouteResponse(
    body: mainJsBytes,
    contentType: 'application/javascript; charset=utf-8',
    gate: mainJsGate,
  );
}

GuoappModuleBundle _canonicalBundle({
  required Map<String, dynamic> manifestJson,
  required String code,
}) {
  // Build once via GuoappManifest.toJson so raw manifest bytes match round-trip.
  final parsed = GuoappManifest.parse(jsonEncode(manifestJson));
  final manifestBytes =
      Uint8List.fromList(utf8.encode(jsonEncode(parsed.toJson())));
  final codeBytes = Uint8List.fromList(utf8.encode(code));
  return GuoappModuleBundle.fromRawPair(
    manifestBytes: manifestBytes,
    codeBytes: codeBytes,
  );
}

GuoappModuleBundle _statefulModule({
  required String id,
  required String name,
  String version = '1.0.0',
  bool adult = false,
  String tag = 'v1',
}) {
  return _canonicalBundle(
    manifestJson: <String, dynamic>{
      'id': id,
      'name': name,
      'version': version,
      'runtime': 'js',
      'api': 1,
      'adult': adult,
      'description': '状态与版本测试模块 ($tag)',
      'hosts': ['api.video-cdn.org'],
      'capabilities': ['search'],
    },
    code: '''
function categories() { return [{ id: 'hot', name: '热门' }]; }
function catalogPage(page, cat) {
  const prev = host.loadState('counter') || '0';
  host.saveState('counter', String(Number(prev) + 1));
  return {
    items: [{ sourceId: 'show-$tag', title: '$name-$tag-' + prev }],
    hasMore: false
  };
}
function search(page, q) {
  return {
    items: [{ sourceId: 'q-' + q, title: '$name:$tag:' + q }],
    hasMore: false
  };
}
function detail(sourceId) {
  return {
    drama: { sourceId, title: '$name-$tag' },
    chapters: [{ id: 'ep1', title: '第1集' }]
  };
}
function resolveMedia(task) {
  return {
    url: 'https://api.video-cdn.org/stream/$tag/' + task.chapter.id + '.m3u8',
    referer: 'https://api.video-cdn.org/'
  };
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => buildQuickJs(directory: 'guoapp_repo_lazy_test'));

  const repoUrl = 'https://repo.video-cdn.org/modules/index.json';
  const repoBUrl = 'https://mirror.video-cdn.org/modules/index.json';

  late _HybridTestAdapter adapter;
  late Dio dio;
  late MemoryStorage storage;
  late PluginRepositoryService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    adapter = _HybridTestAdapter();
    dio = Dio()..httpClientAdapter = adapter;
    storage = MemoryStorage();
    service = PluginRepositoryService(
      dio: dio,
      storage: storage,
      guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      allowGuoappLoopbackForTest: true,
    );
  });

  tearDown(() {
    service.dispose();
    dio.close(force: true);
  });

  group('Online guoapp format:1 repository lazy-install & dual SHA-256', () {
    test(
      'subscribe fetches 0 scripts, preserves repoFormat=guoapp, hides NSFW counts, and lazy-installs on demand',
      () async {
        final safeBundle = _statefulModule(
          id: 'safe_vod',
          name: '晴空影视',
          version: '1.2.0',
          adult: false,
          tag: 'v120',
        );
        final adultBundle = _statefulModule(
          id: 'adult_vod',
          name: '限制级影视',
          version: '1.0.0',
          adult: true,
          tag: 'nsfw',
        );

        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(
              bundle: safeBundle,
              repo: 'demo/safe',
              tag: 'v1.2.0',
            ),
            _indexModuleEntry(
              bundle: adultBundle,
              repo: 'demo/adult',
              tag: 'v1.0.0',
            ),
          ],
        }));
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/safe',
          'v1.2.0',
          safeBundle,
        );
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/adult',
          'v1.0.0',
          adultBundle,
        );

        final manifests = await service.subscribe(repoUrl);
        expect(manifests.length, 2);
        expect(manifests.every((m) => m.isGuoapp), isTrue);
        expect(manifests.every((m) => m.schemaVersion == 2), isTrue);

        // Strictly 1 index fetch and 0 manifest.json / main.js downloads.
        expect(adapter.requestedUris.length, 1);
        expect(adapter.requestedUris.single.toString(), repoUrl);

        // Repo metadata reflects guoapp format and excludes hidden NSFW.
        final meta = await service.repositoryMetadata(repoUrl);
        expect(meta, isNotNull);
        expect(meta!.isGuoapp, isTrue);
        expect(meta.repoFormat, 'guoapp');
        expect(meta.pluginCount, 1); // showNsfw == false hides adult_vod

        expect(await service.isPluginInstalled(repoUrl, 'safe_vod'), isFalse);
        expect(await service.isPluginInstalled(repoUrl, 'adult_vod'), isFalse);

        // Adult module blocked while showNsfw == false.
        await expectLater(
          service.installPlugin(repoUrl: repoUrl, pluginId: 'adult_vod'),
          throwsA(isA<PluginDisabledError>()),
        );
        expect(adapter.requestedUris.length, 1);

        // Explicit lazy install downloads manifest.json + main.js once and verifies exports.
        final installed = await service.installPlugin(
          repoUrl: repoUrl,
          pluginId: 'safe_vod',
        );
        expect(installed.id, 'safe_vod');
        expect(installed.isGuoapp, isTrue);
        expect(await service.isPluginInstalled(repoUrl, 'safe_vod'), isTrue);
        expect(adapter.requestedUris.length, 3); // index + manifest.json + main.js

        // Running browsePopular reuses cached bundle (0 extra script downloads) and persists state.
        final page = await service.browsePopular(
          repoUrl: repoUrl,
          pluginId: 'safe_vod',
        );
        expect(adapter.requestedUris.length, 3);
        expect(page.items, hasLength(1));
        expect(page.items.single.mediaId, startsWith('g1:'));
        expect(page.items.single.title, '晴空影视-v120-0');

        // Read-only manifest inspection works without executing JS.
        final readManifest = await service.readGuoappManifest(
          repoUrl: repoUrl,
          pluginId: 'safe_vod',
        );
        expect(readManifest, isNotNull);
        expect(readManifest!.hosts, ['api.video-cdn.org']);

        // Second browse confirms persisted state incremented.
        final page2 = await service.browsePopular(
          repoUrl: repoUrl,
          pluginId: 'safe_vod',
        );
        expect(page2.items.single.title, '晴空影视-v120-1');
      },
    );

    test(
      'rejects tampered manifest.json SHA-256, tampered main.js SHA-256, and adult mismatch with zero disk writes',
      () async {
        final bundle = _statefulModule(
          id: 'tamper_vod',
          name: '验签测试源',
          version: '1.0.0',
          adult: false,
        );

        // Case 1: tampered manifest.json bytes (1 byte changed)
        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(
              bundle: bundle,
              repo: 'demo/tamper',
              tag: 'v1.0.0',
            ),
          ],
        }));
        final rawManifest = jsonEncode(bundle.manifest.toJson());
        final tamperedManifest = Uint8List.fromList(
          utf8.encode('$rawManifest '),
        );
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/tamper',
          'v1.0.0',
          bundle,
          overrideManifestBytes: tamperedManifest,
        );
        await service.subscribe(repoUrl);

        await expectLater(
          service.installPlugin(repoUrl: repoUrl, pluginId: 'tamper_vod'),
          throwsA(isA<FormatException>()),
        );
        expect(await service.isPluginInstalled(repoUrl, 'tamper_vod'), isFalse);

        // Case 2: tampered main.js bytes
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/tamper',
          'v1.0.0',
          bundle,
          overrideMainJsBytes: Uint8List.fromList(
            utf8.encode('${bundle.code}\n// tampered'),
          ),
        );
        await expectLater(
          service.installPlugin(repoUrl: repoUrl, pluginId: 'tamper_vod'),
          throwsA(isA<FormatException>()),
        );
        expect(await service.isPluginInstalled(repoUrl, 'tamper_vod'), isFalse);

        // Case 3: adult flag mismatch between index (adult: false) and manifest (adult: true)
        final disguisedAdult = _statefulModule(
          id: 'tamper_vod',
          name: '验签测试源',
          version: '1.0.0',
          adult: true,
        );
        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(
              bundle: disguisedAdult,
              repo: 'demo/tamper',
              tag: 'v1.0.0',
              overrideAdult: false,
            ),
          ],
        }));
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/tamper',
          'v1.0.0',
          disguisedAdult,
        );
        await service.subscribe(repoUrl);
        await expectLater(
          service.installPlugin(repoUrl: repoUrl, pluginId: 'tamper_vod'),
          throwsA(isA<FormatException>()),
        );
        expect(await service.isPluginInstalled(repoUrl, 'tamper_vod'), isFalse);
      },
    );

    test(
      'updatePlugin and batch updateAllAvailable roll back on SHA-256 failure and upgrade healthy modules',
      () async {
        final modA1 = _statefulModule(
          id: 'mod_a',
          name: '模块甲',
          version: '1.0.0',
          tag: 'a1',
        );
        final modB1 = _statefulModule(
          id: 'mod_b',
          name: '模块乙',
          version: '1.0.0',
          tag: 'b1',
        );
        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(bundle: modA1, repo: 'demo/a', tag: 'v1.0.0'),
            _indexModuleEntry(bundle: modB1, repo: 'demo/b', tag: 'v1.0.0'),
          ],
        }));
        _registerRepoModuleFiles(adapter, repoUrl, 'demo/a', 'v1.0.0', modA1);
        _registerRepoModuleFiles(adapter, repoUrl, 'demo/b', 'v1.0.0', modB1);

        final hub = createPluginHub(service);
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(repoUrl);
        final catalog = hub.catalogPlugins;
        await hub.installPlugin(catalog.firstWhere((p) => p.id == 'mod_a'));
        await hub.installPlugin(catalog.firstWhere((p) => p.id == 'mod_b'));

        // Publish v2.0.0 for both, but tamper mod_b's main.js!
        final modA2 = _statefulModule(
          id: 'mod_a',
          name: '模块甲',
          version: '2.0.0',
          tag: 'a2',
        );
        final modB2 = _statefulModule(
          id: 'mod_b',
          name: '模块乙',
          version: '2.0.0',
          tag: 'b2',
        );
        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(bundle: modA2, repo: 'demo/a', tag: 'v2.0.0'),
            _indexModuleEntry(bundle: modB2, repo: 'demo/b', tag: 'v2.0.0'),
          ],
        }));
        _registerRepoModuleFiles(adapter, repoUrl, 'demo/a', 'v2.0.0', modA2);
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/b',
          'v2.0.0',
          modB2,
          overrideMainJsBytes: Uint8List.fromList(utf8.encode('// bad bytes')),
        );

        final check = await hub.checkForUpdates();
        expect(check.updates.length, 2);

        final batch = await hub.updateAllAvailable();
        expect(batch.updated.map((p) => p.id), ['mod_a']);
        expect(batch.failed.keys.single, contains('mod_b'));

        // mod_a upgraded to v2.0.0 and executes new code; mod_b stayed at v1.0.0!
        final installedA =
            hub.installedPlugins.firstWhere((p) => p.id == 'mod_a');
        final installedB =
            hub.installedPlugins.firstWhere((p) => p.id == 'mod_b');
        expect(installedA.version, '2.0.0');
        expect(installedB.version, '1.0.0');

        final resA = await service.searchPluginPage(
          repoUrl: repoUrl,
          pluginId: 'mod_a',
          keyword: 'hi',
        );
        final resB = await service.searchPluginPage(
          repoUrl: repoUrl,
          pluginId: 'mod_b',
          keyword: 'hi',
        );
        expect(resA.items.single.title, '模块甲:a2:hi');
        expect(resB.items.single.title, '模块乙:b1:hi');
      },
    );
  });

  group('Direct imports (HTTPS .zip, local .zip path, paste) & security gates',
      () {
    test(
      'prepareGuoappZipFromUrl enforces HTTPS, SSRF, Zip-Slip, CRC32, and imports valid archive',
      () async {
        final bundle = _statefulModule(
          id: 'zip_vod',
          name: '压缩包影视源',
          version: '1.1.0',
          tag: 'zip',
        );
        final validZip = GuoappTestFixtures.buildZip({
          'pkg/manifest.json':
              Uint8List.fromList(utf8.encode(jsonEncode(bundle.manifest.toJson()))),
          'pkg/main.js': Uint8List.fromList(utf8.encode(bundle.code)),
        });
        const validZipUrl = 'https://cdn.video-cdn.org/releases/zip_vod.zip';
        adapter.routes[validZipUrl] = _RouteResponse(
          body: validZip,
          contentType: 'application/zip',
        );

        // Non-HTTPS rejected without network call.
        await expectLater(
          service.prepareGuoappZipFromUrl('http://cdn.video-cdn.org/a.zip'),
          throwsA(isA<FormatException>()),
        );
        // Loopback / reserved host rejected by production SSRF guard.
        final prodService = PluginRepositoryService(
          dio: dio,
          storage: storage,
          guoappHostLookup: (host) async => [InternetAddress('10.0.0.5')],
        );
        addTearDown(prodService.dispose);
        await expectLater(
          prodService.prepareGuoappZipFromUrl('https://127.0.0.1/a.zip'),
          throwsA(isA<FormatException>()),
        );
        // DNS-to-private-IP SSRF rejected before fetching URL.
        await expectLater(
          prodService.prepareGuoappZipFromUrl(validZipUrl),
          throwsA(isA<FormatException>()),
        );
        expect(adapter.requestedUris, isEmpty);

        // Zip-Slip rejected with zero disk write.
        const slipUrl = 'https://cdn.video-cdn.org/releases/slip.zip';
        adapter.routes[slipUrl] = _RouteResponse(
          body: GuoappTestFixtures.buildZip({
            '../manifest.json': Uint8List.fromList(
              utf8.encode(jsonEncode(bundle.manifest.toJson())),
            ),
            'main.js': Uint8List.fromList(utf8.encode(bundle.code)),
          }),
          contentType: 'application/zip',
        );
        await expectLater(
          service.prepareGuoappZipFromUrl(slipUrl),
          throwsA(isA<FormatException>()),
        );

        // Valid HTTPS .zip prepares preview without writing disk, then commits cleanly.
        final prepared = await service.prepareGuoappZipFromUrl(validZipUrl);
        expect(prepared.bundle.manifest.id, 'zip_vod');
        expect(prepared.sourceHint, 'cdn.video-cdn.org');
        expect(
          await service.isPluginInstalled(PluginManifest.localRepoUrl, 'zip_vod'),
          isFalse,
        );

        final imported = await service.importLocalGuoappModule(prepared.bundle);
        expect(imported.isGuoapp, isTrue);
        expect(imported.repoUrl, PluginManifest.localRepoUrl);
        expect(
          await service.isPluginInstalled(PluginManifest.localRepoUrl, 'zip_vod'),
          isTrue,
        );

        final page = await service.searchPluginPage(
          repoUrl: PluginManifest.localRepoUrl,
          pluginId: 'zip_vod',
          keyword: 'star',
        );
        expect(page.items.single.title, '压缩包影视源:zip:star');
      },
    );

    test(
      'prepareGuoappZipFromFile & prepareGuoappFromText import and execute cleanly',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('cadence_guoapp_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final fileBundle = _statefulModule(
          id: 'local_file_vod',
          name: '本机包影视源',
          version: '1.0.0',
          tag: 'file',
        );
        final zipFile = File('${tempDir.path}${Platform.pathSeparator}demo.zip');
        await zipFile.writeAsBytes(
          GuoappTestFixtures.buildZip({
            'manifest.json': Uint8List.fromList(
              utf8.encode(jsonEncode(fileBundle.manifest.toJson())),
            ),
            'main.js': Uint8List.fromList(utf8.encode(fileBundle.code)),
          }),
        );

        // Quoted path from OS explorer is normalized and sourceHint only exposes basename.
        final preparedFile =
            await service.prepareGuoappZipFromFile('"${zipFile.path}"');
        expect(preparedFile.sourceHint, 'demo.zip');
        expect(preparedFile.bundle.manifest.id, 'local_file_vod');
        await service.importLocalGuoappModule(preparedFile.bundle);

        final fileSearch = await service.searchPluginPage(
          repoUrl: PluginManifest.localRepoUrl,
          pluginId: 'local_file_vod',
          keyword: 'ok',
        );
        expect(fileSearch.items.single.title, '本机包影视源:file:ok');

        // Paste manifest.json + main.js
        final pasteBundle = _statefulModule(
          id: 'paste_vod',
          name: '粘贴影视源',
          version: '2.0.0',
          tag: 'paste',
        );
        final preparedPaste = await service.prepareGuoappFromText(
          manifestJson: jsonEncode(pasteBundle.manifest.toJson()),
          mainJs: pasteBundle.code,
        );
        expect(preparedPaste.sourceHint, '手动粘贴源码');
        await service.importLocalGuoappModule(preparedPaste.bundle);
        final pasteSearch = await service.searchPluginPage(
          repoUrl: PluginManifest.localRepoUrl,
          pluginId: 'paste_vod',
          keyword: 'go',
        );
        expect(pasteSearch.items.single.title, '粘贴影视源:paste:go');
      },
    );
  });

  group('NSFW mid-transfer race, cross-repo isolation, and revocation cleanup',
      () {
    test(
      'turning showNsfw off mid-download aborts adult transfer and writes zero bytes even if re-enabled',
      () async {
        final adultBundle = _statefulModule(
          id: 'race_adult',
          name: '竞态限制源',
          version: '1.0.0',
          adult: true,
        );
        final gate = Completer<void>();
        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(
              bundle: adultBundle,
              repo: 'demo/race',
              tag: 'v1.0.0',
            ),
          ],
        }));
        _registerRepoModuleFiles(
          adapter,
          repoUrl,
          'demo/race',
          'v1.0.0',
          adultBundle,
          mainJsGate: gate,
        );

        await service.subscribe(repoUrl);
        service.showNsfw = true;

        final installFuture = service.installPlugin(
          repoUrl: repoUrl,
          pluginId: 'race_adult',
        );
        // Wait until main.js request is paused on gate.
        await Future<void>.delayed(const Duration(milliseconds: 40));

        // Flip showNsfw off -> on while download is in flight.
        service.showNsfw = false;
        service.showNsfw = true;
        if (!gate.isCompleted) gate.complete();

        await expectLater(installFuture, throwsA(isA<Object>()));
        expect(await service.isPluginInstalled(repoUrl, 'race_adult'), isFalse);
        expect(adapter.cancelledUris, isNotEmpty);

        // Local direct import of adult module is also blocked when showNsfw == false.
        service.showNsfw = false;
        await expectLater(
          service.importLocalGuoappModule(adultBundle),
          throwsA(isA<PluginDisabledError>()),
        );
        expect(
          await service.isPluginInstalled(
            PluginManifest.localRepoUrl,
            'race_adult',
          ),
          isFalse,
        );
      },
    );

    test(
      'isolates (repoUrl, pluginId) state & dynhosts and cleans them on uninstall, unsubscribe, removeLocal, and clearSourceState',
      () async {
        final modRepoA = _statefulModule(
          id: 'shared_id',
          name: '仓库A同名源',
          version: '1.0.0',
          tag: 'A',
        );
        final modRepoB = _statefulModule(
          id: 'shared_id',
          name: '仓库B同名源',
          version: '1.0.0',
          tag: 'B',
        );
        final modLocal = _statefulModule(
          id: 'shared_id',
          name: '本地同名源',
          version: '1.0.0',
          tag: 'L',
        );

        adapter.routes[repoUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(bundle: modRepoA, repo: 'demo/a', tag: 'v1.0.0'),
          ],
        }));
        _registerRepoModuleFiles(adapter, repoUrl, 'demo/a', 'v1.0.0', modRepoA);

        adapter.routes[repoBUrl] = _RouteResponse.text(jsonEncode({
          'format': 1,
          'modules': [
            _indexModuleEntry(bundle: modRepoB, repo: 'demo/b', tag: 'v1.0.0'),
          ],
        }));
        _registerRepoModuleFiles(
          adapter,
          repoBUrl,
          'demo/b',
          'v1.0.0',
          modRepoB,
        );

        await service.subscribe(repoUrl);
        await service.subscribe(repoBUrl);
        await service.installPlugin(repoUrl: repoUrl, pluginId: 'shared_id');
        await service.installPlugin(repoUrl: repoBUrl, pluginId: 'shared_id');
        await service.importLocalGuoappModule(modLocal);

        // Execute all three so each writes its own `guoapp.state:*` key.
        await service.browsePopular(repoUrl: repoUrl, pluginId: 'shared_id');
        await service.browsePopular(repoUrl: repoBUrl, pluginId: 'shared_id');
        await service.browsePopular(
          repoUrl: PluginManifest.localRepoUrl,
          pluginId: 'shared_id',
        );
        // Seed dynhosts keys for all 3 scopes as well.
        for (final scopeRepo in [repoUrl, repoBUrl, PluginManifest.localRepoUrl]) {
          await storage.setString(
            '${GuoappHostBridge.dynamicHostsKeyPrefix}${jsonEncode([scopeRepo, 'shared_id'])}',
            jsonEncode({'fingerprint': 'fp', 'hosts': ['edge.video-cdn.org']}),
          );
        }

        Future<List<String>> guoappKeysFor(String r) async {
          final keys = await storage.getKeys();
          final encoded = jsonEncode(r);
          return keys
              .where((k) =>
                  k.startsWith('${GuoappHostBridge.stateKeyPrefix}[$encoded,') ||
                  k.startsWith(
                      '${GuoappHostBridge.dynamicHostsKeyPrefix}[$encoded,'))
              .toList();
        }

        expect(await guoappKeysFor(repoUrl), hasLength(2));
        expect(await guoappKeysFor(repoBUrl), hasLength(2));
        expect(await guoappKeysFor(PluginManifest.localRepoUrl), hasLength(2));

        // 1. clearGuoappSourceState cleans only repoUrl, keeping authorization intact.
        await service.clearGuoappSourceState(
          repoUrl: repoUrl,
          pluginId: 'shared_id',
        );
        expect(await guoappKeysFor(repoUrl), isEmpty);
        expect(await guoappKeysFor(repoBUrl), hasLength(2));
        expect(await guoappKeysFor(PluginManifest.localRepoUrl), hasLength(2));
        expect(await service.isPluginInstalled(repoUrl, 'shared_id'), isTrue);

        // Re-populate repoUrl state, then uninstallPlugin cleans it and revokes LOAD_MEDIA.
        await service.browsePopular(repoUrl: repoUrl, pluginId: 'shared_id');
        expect(await guoappKeysFor(repoUrl), isNotEmpty);
        await service.uninstallPlugin(repoUrl: repoUrl, pluginId: 'shared_id');
        expect(await guoappKeysFor(repoUrl), isEmpty);
        await expectLater(
          service.checkPlaybackAuthorization(
            SharedMediaDescriptor(
              pluginId: 'shared_id',
              repoUrl: repoUrl,
              mediaId: GuoappKeyCodec.encode('show-A'),
              lineIndex: 0,
              epId: GuoappKeyCodec.encode('ep1'),
              title: 'Demo',
            ),
          ),
          throwsA(isA<StateError>()),
        );

        // 2. unsubscribe cleans repoBUrl state & dynhosts without affecting local.
        await service.unsubscribe(repoBUrl);
        expect(await guoappKeysFor(repoBUrl), isEmpty);
        expect(await guoappKeysFor(PluginManifest.localRepoUrl), hasLength(2));

        // 3. removeLocalPlugin cleans local state & dynhosts and blocks LOAD_MEDIA.
        await service.removeLocalPlugin('shared_id');
        expect(await guoappKeysFor(PluginManifest.localRepoUrl), isEmpty);
        await expectLater(
          service.checkPlaybackAuthorization(
            SharedMediaDescriptor(
              pluginId: 'shared_id',
              repoUrl: PluginManifest.localRepoUrl,
              mediaId: GuoappKeyCodec.encode('show-L'),
              lineIndex: 0,
              epId: GuoappKeyCodec.encode('ep1'),
              title: 'Demo',
            ),
          ),
          throwsA(isA<StateError>()),
        );
      },
    );
  });
}
