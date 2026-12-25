import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_host_bridge.dart';
import 'package:cadence_client/core/plugin/guoapp_isolate_engine.dart';
import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/guoapp_test_fixtures.dart';
import 'test_runtime.dart';

Future<List<int>> _sendRawFrameAndReadAll(
  int port,
  Uint8List bytes,
) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.add(bytes);
    await socket.flush();
    final received = <int>[];
    await for (final chunk in socket.timeout(const Duration(seconds: 3))) {
      received.addAll(chunk);
    }
    return received;
  } finally {
    socket.destroy();
  }
}

Uint8List _encodeRpcFrame(Map<String, Object?> payload) {
  final body = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  final header = ByteData(4)..setUint32(0, body.length, Endian.big);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'guoapp_quickjs_test'));

  group('Real QuickJS Isolate E2E with local HTTP server', () {
    late HttpServer server;
    late String baseUrl;
    late int requestCount;
    late List<String> requestedPaths;
    late MemoryStorage storage;
    late Dio dio;

    setUp(() async {
      requestCount = 0;
      requestedPaths = [];
      storage = MemoryStorage();
      dio = Dio();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';

      server.listen((HttpRequest req) async {
        requestCount++;
        requestedPaths.add(req.uri.toString());
        final path = req.uri.path;

        if (path == '/api/list') {
          final cat = req.uri.queryParameters['cat'] ?? 'hot';
          final page = int.tryParse(req.uri.queryParameters['page'] ?? '1') ?? 1;
          req.response.headers.contentType = ContentType.json;
          if (cat == 'latest') {
            req.response.write(
              '{"items":[{"id":1845678901234567891,"title":"最新剧集Alpha","cover":"$baseUrl/img/latest.jpg","remark":"更新至12集"}],"hasMore":false}',
            );
          } else if (page == 1) {
            req.response.write(
              '{"items":[{"id":1845678901234567890,"title":"星际漫游","cover":"$baseUrl/img/star.jpg","remark":"全24集"}],"hasMore":true}',
            );
          } else {
            req.response.write(
              '{"items":[{"id":9002,"title":"深空回响","cover":"$baseUrl/img/deep.jpg","remark":"完结"}],"hasMore":false}',
            );
          }
          await req.response.close();
          return;
        }

        if (path == '/api/search') {
          final q = req.uri.queryParameters['q'] ?? '';
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'items': [
              {
                'id': 'drama_search_1',
                'title': '搜索命中:$q',
                'cover': '$baseUrl/img/s.jpg',
                'remark': '高清',
              }
            ],
            'hasMore': false,
          }));
          await req.response.close();
          return;
        }

        if (path == '/drama/1845678901234567890') {
          req.response.headers.contentType = ContentType.html;
          req.response.write('''
<!doctype html>
<html><body>
  <h1 class="title">星际漫游</h1>
  <p class="desc">穿越星河的科幻长篇</p>
  <img class="poster" data-src="/img/poster.jpg" />
  <ul class="episodes">
    <li><a data-ep-id="ep_same" data-line="主线路" href="/play/hls/1">第1集</a></li>
    <li><a data-ep-id="ep_same" data-line="主线路" href="/play/hls/2">第2集</a></li>
    <li><a data-ep-id="ep_mp4" data-line="备用线路" href="/play/mp4/1">第1集 MP4</a></li>
  </ul>
</body></html>
''');
          await req.response.close();
          return;
        }

        if (path == '/play/hls/1' || path == '/play/hls/2') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'playlistUrl': '$baseUrl/media/master.m3u8',
          }));
          await req.response.close();
          return;
        }

        if (path == '/media/master.m3u8') {
          req.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXTINF:10.0,\nseg01.ts\n');
          await req.response.close();
          return;
        }

        if (path == '/play/mp4/1') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'variants': [
              {
                'url': '$baseUrl/media/480p.mp4',
                'quality': '480p',
                'format': 'mp4',
              },
              {
                'url': '$baseUrl/media/1080p.mp4',
                'quality': '1080p',
                'format': 'mp4',
              },
              {
                'url': '$baseUrl/media/720p.mp4',
                'quality': '720p',
                'format': 'mp4',
              },
            ],
          }));
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      dio.close(force: true);
    });

    test(
      'full browse/latest/search/detail/multi-line/HLS+MP4/headers + cold LOAD_MEDIA recovery',
      () async {
        final bundle = GuoappTestFixtures.standardV1Module(baseUrl: baseUrl);
        final registration = bundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );

        final runtime = JsPluginRuntime(
          dio: dio,
          storage: storage,
          allowGuoappLoopbackForTest: true,
        );
        addTearDown(runtime.dispose);

        final loaded = await runtime.loadPluginScript(
          bundle.encode(),
          registration: registration,
        );
        expect(loaded.isGuoapp, isTrue);
        expect(loaded.id, 'demo_vod');
        // verifyExports must issue zero network requests.
        expect(requestCount, 0);

        // Popular page 1 & page 2 (including 19-digit integer ID preservation).
        final pop1 = await runtime.getPopular(page: 1);
        expect(pop1.hasNextPage, isTrue);
        expect(pop1.items, hasLength(1));
        final star = pop1.items.single;
        expect(star.title, '星际漫游');
        expect(star.mediaId, startsWith('g1:'));
        expect(star.mediaId, isNot(contains('http')));
        expect(GuoappKeyCodec.decode(star.mediaId), '1845678901234567890');
        expect(star.coverHeaders['Referer'], '$baseUrl/');

        final pop2 = await runtime.getPopular(page: 2);
        expect(pop2.hasNextPage, isFalse);
        expect(pop2.items.single.title, '深空回响');

        // Latest auto-matches "最新更新" category.
        final latest = await runtime.getLatest(page: 1);
        expect(latest.items.single.title, '最新剧集Alpha');
        expect(
          GuoappKeyCodec.decode(latest.items.single.mediaId),
          '1845678901234567891',
        );

        // Search.
        final searchRes = await runtime.searchPage('星际');
        expect(searchRes.items.single.title, '搜索命中:星际');
        expect(searchRes.items.single.mediaId, startsWith('g1:'));

        // Detail: multi-line episodes + duplicate chapter ID disambiguation.
        final detail = await runtime.getDetail(star.mediaId);
        expect(detail.title, '星际漫游');
        expect(detail.desc, '穿越星河的科幻长篇');
        expect(detail.cover, '$baseUrl/img/poster.jpg');
        expect(detail.lines, hasLength(2));
        expect(detail.lines[0].name, '主线路');
        expect(detail.lines[0].episodes, hasLength(2));
        expect(detail.lines[1].name, '备用线路');
        expect(detail.lines[1].episodes, hasLength(1));

        final ep1 = detail.lines[0].episodes[0];
        final ep2 = detail.lines[0].episodes[1];
        final epMp4 = detail.lines[1].episodes[0];
        expect(ep1.epId, startsWith('g1:'));
        expect(ep2.epId, startsWith('g1:'));
        expect(ep1.epId, isNot(ep2.epId));
        expect(GuoappKeyCodec.decode(ep1.epId), 'ep_same');
        expect(GuoappKeyCodec.decode(ep2.epId), 'ep_same#1');

        // Resolve HLS stream + verify Referer/User-Agent/Origin/Cookie pass-through.
        final hlsStream = await runtime.getStream(star.mediaId, ep1.epId);
        expect(hlsStream.url, '$baseUrl/media/master.m3u8');
        expect(hlsStream.format, 'hls');
        expect(hlsStream.httpHeaders['Referer'], '$baseUrl/watch');
        expect(hlsStream.httpHeaders['User-Agent'], 'CadenceTestAgent/1.0');
        expect(hlsStream.httpHeaders['Origin'], baseUrl);
        expect(hlsStream.httpHeaders['Cookie'], 'session=demo_cookie');

        // Resolve MP4 variants: must pick highest quality (1080p).
        final mp4Stream = await runtime.getStream(star.mediaId, epMp4.epId);
        expect(mp4Stream.url, '$baseUrl/media/1080p.mp4');
        expect(mp4Stream.format, 'mp4');
        expect(mp4Stream.httpHeaders['Referer'], '$baseUrl/watch');

        // Cold instance LOAD_MEDIA simulation: do NOT call getDetail first.
        final coldRuntime = JsPluginRuntime(
          dio: dio,
          storage: storage,
          allowGuoappLoopbackForTest: true,
        );
        addTearDown(coldRuntime.dispose);
        await coldRuntime.loadPluginScript(
          bundle.encode(),
          registration: registration,
        );
        final coldStream =
            await coldRuntime.getPlayUrl(epMp4.epId, mediaId: star.mediaId);
        expect(coldStream.url, '$baseUrl/media/1080p.mp4');
        expect(coldStream.format, 'mp4');
      },
    );
  });

  group('host.* crypto, HTML, utilities, and scoped state isolation', () {
    late MemoryStorage storage;
    late Dio dio;

    setUp(() {
      storage = MemoryStorage();
      dio = Dio();
    });

    tearDown(() => dio.close(force: true));

    test('crypto, gzip, HTML, preserveIntegers, cache, retries, and sandbox globals',
        () async {
      final bundle = GuoappTestFixtures.cryptoAndUtilityModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      final page = await runtime.getPopular();
      final data = jsonDecode(page.items.single.title) as Map<String, dynamic>;

      expect(data['cbcDec'], '你好 Cadence 影视');
      expect(data['gcmDec'], '你好 Cadence 影视');
      expect(data['ungz'], '你好 Cadence 影视');
      expect(data['b64Dec'], '你好 Cadence 影视');
      expect(data['hex'], '616263');
      expect(data['hexDec'], 'abc');
      expect(data['md5Hex'], '900150983cd24fb0d6963f7d28e17f72');
      expect(data['sha1Hex'], 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(
        data['sha256Hex'],
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        data['hmac1'],
        Hmac(sha1, utf8.encode('key')).convert(utf8.encode('msg')).toString(),
      );
      expect(
        data['hmac256'],
        Hmac(sha256, utf8.encode('key')).convert(utf8.encode('msg')).toString(),
      );
      expect(data['randLen'], 16);
      expect(data['urlHost'], 'api.example.com');
      expect(data['urlPort'], '8443');
      expect(data['urlParamK'], '1');
      expect(data['resolved'], 'https://api.example.com/a/c?x=1');
      expect(data['bigId'], '1845678901234567890');
      expect(data['smallNum'], 42);
      expect(data['linkText'], '主文副文');
      expect(data['linkOwn'], '主文');
      expect(data['linkAbs'], 'https://api.example.com/v/99');
      expect(data['linkAttr'], 'ok');
      expect(data['cacheHit'], isTrue);
      expect(data['cacheAfterDelete'], isNull);
      expect(data['retryVal'], 'ok:2');
      expect(data['exVal'], 'ex_ok');
      expect(data['preferred'], 'https://api.example.com');
      expect(data['noConsole'], isTrue);
      expect(data['noSendMessage'], isTrue);
      expect(data['noSetTimeout'], isTrue);
    });

    test(
      'state storage preserves string types, isolates by (repoUrl, pluginId) and standalone, and clears cleanly',
      () async {
        final bundle = GuoappTestFixtures.cryptoAndUtilityModule(id: 'same_id');
        final regRepoA = bundle.manifest.toPluginManifest(
          repoUrl: 'https://repo-a.example.com/index.json',
          mainJsSha256: bundle.mainJsSha256,
        );
        final regRepoB = bundle.manifest.toPluginManifest(
          repoUrl: 'https://repo-b.example.com/index.json',
          mainJsSha256: bundle.mainJsSha256,
        );

        final rtA = JsPluginRuntime(dio: dio, storage: storage);
        final rtB = JsPluginRuntime(dio: dio, storage: storage);
        final rtStandalone = JsPluginRuntime(dio: dio, storage: storage);
        addTearDown(() {
          rtA.dispose();
          rtB.dispose();
          rtStandalone.dispose();
        });

        await rtA.loadPluginScript(bundle.encode(), registration: regRepoA);
        await rtB.loadPluginScript(bundle.encode(), registration: regRepoB);
        await rtStandalone.loadPluginScript(
          bundle.encode(),
          repoUrl: 'https://repo-a.example.com/index.json',
        );

        final firstA = jsonDecode((await rtA.searchPage('saved_key')).items.single.title)
            as Map<String, dynamic>;
        expect(firstA['prev'], isNull);
        expect(firstA['next']['seen'], 1);

        // Numeric string must round-trip as string (not coerced to int).
        final numStr = jsonDecode(
          (await rtA.searchPage('save_numeric_string')).items.single.title,
        ) as Map<String, dynamic>;
        expect(numStr['next'], '12345');
        expect(numStr['typeofNext'], 'string');

        // Repo B and standalone must NOT see Repo A's state.
        final firstB = jsonDecode((await rtB.searchPage('saved_key')).items.single.title)
            as Map<String, dynamic>;
        expect(firstB['prev'], isNull);

        final firstStandalone = jsonDecode(
          (await rtStandalone.searchPage('saved_key')).items.single.title,
        ) as Map<String, dynamic>;
        expect(firstStandalone['prev'], isNull);

        // Second call on Repo A sees seen == 2.
        final secondA = jsonDecode((await rtA.searchPage('saved_key')).items.single.title)
            as Map<String, dynamic>;
        expect(secondA['prev']['seen'], 1);
        expect(secondA['next']['seen'], 2);

        // Clear Repo A persisted data: Repo A resets, Repo B remains intact.
        await GuoappHostBridge.clearPersistedData(
          storage,
          repoUrl: regRepoA.repoUrl,
          pluginId: regRepoA.id,
        );
        final afterClearA = jsonDecode(
          (await rtA.searchPage('saved_key')).items.single.title,
        ) as Map<String, dynamic>;
        expect(afterClearA['prev'], isNull);

        final secondB = jsonDecode((await rtB.searchPage('saved_key')).items.single.title)
            as Map<String, dynamic>;
        expect(secondB['prev']['seen'], 1);
      },
    );
  });

  group('api:2 dynamicHosts and catalog-only modules', () {
    late MemoryStorage storage;
    late Dio dio;

    setUp(() {
      storage = MemoryStorage();
      dio = Dio();
    });

    tearDown(() => dio.close(force: true));

    test('api:2 discovered dynamicHosts extracts public host and ignores private hosts',
        () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.uri.host == 'nav.example.com') {
          handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: 200,
            headers: Headers.fromMap({
              'content-type': ['text/html'],
            }),
            data: ResponseBody.fromString(
              '<a href="https://127.0.0.1/bad">bad</a>'
              '<a href="https://mirror.example.org/home">ok</a>',
              200,
            ),
          ));
          return;
        }
        if (options.uri.host == 'mirror.example.org') {
          handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: 200,
            data: ResponseBody.fromString('{"title":"镜像站命中"}', 200),
          ));
          return;
        }
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 404,
          data: ResponseBody.fromString('not found', 404),
        ));
      }));

      final bundle = GuoappTestFixtures.api2DiscoveredDynamicHostsModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      final res = await runtime.getPopular();
      expect(res.items.single.title, '镜像站命中');
      expect(res.items.single.remark, 'mirror.example.org');
    });

    test('api:2 script dynamicHosts allows public host and rejects private host',
        () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody.fromString('{"title":"脚本注册命中"}', 200),
        ));
      }));

      final bundle = GuoappTestFixtures.api2ScriptDynamicHostsModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      final res = await runtime.getPopular();
      expect(res.items.single.title, '脚本注册命中');
      expect(res.items.single.remark, 'edge.example.org');

      await expectLater(
        runtime.searchPage('127.0.0.1'),
        throwsA(
          isA<PluginCallError>()
              .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied),
        ),
      );
      await expectLater(
        runtime.searchPage('internal.local'),
        throwsA(
          isA<PluginCallError>()
              .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied),
        ),
      );
    });

    test('catalog-only module without search safely returns empty searchPage',
        () async {
      final bundle = GuoappTestFixtures.catalogOnlyNoSearchModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(dio: dio, storage: storage);
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      final pop = await runtime.getPopular();
      expect(pop.items.single.title, '仅目录影片');

      final empty = await runtime.searchPage('任何关键词');
      expect(empty.items, isEmpty);
      expect(empty.hasNextPage, isFalse);
    });

    test('verifyExports rejects missing required exports and syntax errors with zero network calls',
        () async {
      final missingExportBundle = GuoappTestFixtures.buildBundle(
        manifestJson: {
          'id': 'bad_exports',
          'name': '缺少导出示例',
          'version': '1.0.0',
          'runtime': 'js',
          'api': 1,
          'adult': false,
          'hosts': ['api.example.com'],
          'capabilities': ['search'],
        },
        code: 'module.exports = { categories() { return []; } };',
      );
      final syntaxErrBundle = GuoappTestFixtures.buildBundle(
        manifestJson: {
          'id': 'bad_syntax',
          'name': '语法错误示例',
          'version': '1.0.0',
          'runtime': 'js',
          'api': 1,
          'adult': false,
          'hosts': ['api.example.com'],
          'capabilities': [],
        },
        code: 'function broken( { return 1; }',
      );

      final rt = JsPluginRuntime(dio: dio, storage: storage);
      addTearDown(rt.dispose);
      await expectLater(
        rt.loadPluginScript(missingExportBundle.encode()),
        throwsFormatException,
      );
      expect(rt.manifest, isNull);
      await expectLater(
        rt.loadPluginScript(syntaxErrBundle.encode()),
        throwsFormatException,
      );
      expect(rt.manifest, isNull);

      // Direct GuoappIsolateEngine instantiation test matching Plan 4.3 frozen signature.
      final validBundle = GuoappTestFixtures.catalogOnlyNoSearchModule();
      final reg = validBundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: validBundle.mainJsSha256,
      );
      final engine = GuoappIsolateEngine(
        dio: dio,
        storage: storage,
        registration: reg,
        bundle: validBundle,
      );
      addTearDown(engine.dispose);
      await engine.verifyExports();
      final pop = await engine.getPopular();
      expect(pop.items.single.title, '仅目录影片');
    });
  });

  group('Loopback RPC security: token auth, frame limits, port cleanup', () {
    test(
      'rejects missing token, invalid token, and >4MiB frames with 0 bytes, and releases port on dispose',
      () async {
        final storage = MemoryStorage();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));

        final bundle = GuoappTestFixtures.catalogOnlyNoSearchModule();
        final bridge = GuoappHostBridge(
          dio: dio,
          storage: storage,
          manifest: bundle.manifest,
          storageScope: const ['https://repo.example.com/index.json', 'demo'],
        );
        await bridge.start();
        final port = bridge.port;
        expect(bridge.sessionToken.length, 64);

        // 1. Missing token -> immediate close with 0 response bytes.
        final noTokenResp = await _sendRawFrameAndReadAll(
          port,
          _encodeRpcFrame({'op': 'dynhosts.list', 'params': {}}),
        );
        expect(noTokenResp, isEmpty);

        // 2. Wrong token -> immediate close with 0 response bytes.
        final badTokenResp = await _sendRawFrameAndReadAll(
          port,
          _encodeRpcFrame({
            'token': '0' * 64,
            'op': 'dynhosts.list',
            'params': {},
          }),
        );
        expect(badTokenResp, isEmpty);

        // 3. Oversized frame (> 4 MiB) -> immediate close with 0 response bytes.
        final oversizedHeader = ByteData(4)
          ..setUint32(0, GuoappHostBridge.maxRequestBytes + 1, Endian.big);
        final oversizedResp = await _sendRawFrameAndReadAll(
          port,
          oversizedHeader.buffer.asUint8List(),
        );
        expect(oversizedResp, isEmpty);

        // 4. Valid token works.
        final validResp = await _sendRawFrameAndReadAll(
          port,
          _encodeRpcFrame({
            'token': bridge.sessionToken,
            'op': 'dynhosts.list',
            'params': {},
          }),
        );
        expect(validResp.length, greaterThan(4));
        final respLen =
            ByteData.sublistView(Uint8List.fromList(validResp), 0, 4)
                .getUint32(0, Endian.big);
        final decoded = jsonDecode(
          utf8.decode(validResp.sublist(4, 4 + respLen)),
        ) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);

        // 5. After close/dispose, connecting to the port fails (no port leak).
        await bridge.close();
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, port),
          throwsA(isA<SocketException>()),
        );
      },
    );
  });

  group('SSRF blocking, DNS rebinding, cross-origin redirect header stripping, and stream URL checks',
      () {
    late MemoryStorage storage;
    late Dio dio;
    late int dioRequestCount;
    late Map<String, dynamic>? capturedCdnHeaders;

    setUp(() {
      storage = MemoryStorage();
      dio = Dio();
      dioRequestCount = 0;
      capturedCdnHeaders = null;
    });

    tearDown(() => dio.close(force: true));

    test('blocks undeclared hosts, loopback/private/IPv6/legacy IPs, and file:// with 0 Dio calls',
        () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        dioRequestCount++;
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody.fromString('should never reach', 200),
        ));
      }));

      final bundle = GuoappTestFixtures.networkProbeModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      const blockedUrls = [
        'https://undeclared.example.org/api',
        'http://127.0.0.1/admin',
        'http://localhost/admin',
        'http://localhost./admin',
        'http://10.0.0.1/internal',
        'http://172.16.0.1/internal',
        'http://192.168.1.1/router',
        'http://169.254.169.254/latest/meta-data/',
        'http://[::1]/admin',
        'http://[fe80::1]/link',
        'http://[fc00::1]/ula',
        'http://[::ffff:127.0.0.1]/mapped',
        'http://2130706433/decimal',
        'http://0177.0.0.1/octal',
        'file:///etc/passwd',
        'https://secret.test/blocked',
      ];

      for (final target in blockedUrls) {
        await expectLater(
          runtime.searchPage(target),
          throwsA(
            isA<PluginCallError>()
                .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied)
                .having(
                  (e) => PluginHubController.formatPluginError(e),
                  'message',
                  '该影视源尝试访问未声明或受限的网络地址，已被安全策略拦截',
                ),
          ),
          reason: 'Expected SSRF/allowlist block for $target',
        );
      }
      expect(dioRequestCount, 0);
    });

    test('blocks DNS rebinding to private IP with 0 Dio calls', () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        dioRequestCount++;
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody.fromString('nope', 200),
        ));
      }));

      final bundle = GuoappTestFixtures.networkProbeModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: (_) async => [InternetAddress('10.0.0.8')],
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      await expectLater(
        runtime.searchPage('https://api.example.com/rebind'),
        throwsA(
          isA<PluginCallError>()
              .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied),
        ),
      );
      expect(dioRequestCount, 0);
    });

    test('blocks 302 redirect to private IP and strips sensitive headers on cross-origin 302',
        () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        dioRequestCount++;
        if (options.uri.toString() == 'https://api.example.com/redir-ssrf') {
          handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: 302,
            headers: Headers.fromMap({
              'location': ['http://169.254.169.254/latest/meta-data/'],
            }),
            data: ResponseBody.fromString('', 302),
          ));
          return;
        }
        if (options.uri.toString() == 'https://api.example.com/redir-cross') {
          handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: 302,
            headers: Headers.fromMap({
              'location': ['https://cdn.example.com/final'],
            }),
            data: ResponseBody.fromString('', 302),
          ));
          return;
        }
        if (options.uri.toString() == 'https://cdn.example.com/final') {
          capturedCdnHeaders = Map<String, dynamic>.from(options.headers);
          handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: 200,
            data: ResponseBody.fromString('cross-origin-ok', 200),
          ));
          return;
        }
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 404,
          data: ResponseBody.fromString('not found', 404),
        ));
      }));

      final bundle = GuoappTestFixtures.networkProbeModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      // 302 -> private IP must be blocked before second request.
      await expectLater(
        runtime.searchPage('https://api.example.com/redir-ssrf'),
        throwsA(
          isA<PluginCallError>()
              .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied),
        ),
      );
      expect(dioRequestCount, 1);

      // Cross-origin 302 to another allowed host must strip sensitive headers.
      final res = await runtime.searchPage('https://api.example.com/redir-cross');
      expect(res.items.single.title, 'cross-origin-ok');
      expect(capturedCdnHeaders, isNotNull);
      final lowerKeys =
          capturedCdnHeaders!.keys.map((k) => k.toLowerCase()).toSet();
      expect(lowerKeys, isNot(contains('authorization')));
      expect(lowerKeys, isNot(contains('cookie')));
      expect(lowerKeys, isNot(contains('x-api-key')));
      expect(lowerKeys, isNot(contains('x-auth-token')));
      expect(capturedCdnHeaders!['X-Public-Trace'], 'public-ok');
    });

    test('blocks private/SSRF stream URLs returned by resolveMedia', () async {
      final bundle = GuoappTestFixtures.networkProbeModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      final badMediaId = GuoappKeyCodec.encode('http://127.0.0.1/secret.m3u8');
      final detail = await runtime.getDetail(badMediaId);
      final epId = detail.lines.single.episodes.single.epId;

      await expectLater(
        runtime.getStream(badMediaId, epId),
        throwsA(
          isA<PluginCallError>()
              .having((e) => e.failure, 'failure', PluginFailure.guoappHostDenied),
        ),
      );
    });
  });

  group('Sanitized Chinese errors for loginRequired, CENC/HLS-Key, and HTTP errors',
      () {
    late MemoryStorage storage;
    late Dio dio;

    setUp(() {
      storage = MemoryStorage();
      dio = Dio();
    });

    tearDown(() => dio.close(force: true));

    test('loginRequired throws sanitized guoappLoginRequired without leaking secrets',
        () async {
      final bundle = GuoappTestFixtures.loginRequiredModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(dio: dio, storage: storage);
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      try {
        await runtime.getPopular();
        fail('Expected PluginCallError');
      } on PluginCallError catch (e) {
        expect(e.failure, PluginFailure.guoappLoginRequired);
        final formatted = PluginHubController.formatPluginError(e);
        expect(formatted, '该影视源需要登录站点账号，当前版本暂不支持账号登录模块');
        expect('$e $formatted', isNot(contains('secret.example.com')));
        expect('$e $formatted', isNot(contains('private-token')));
        expect('$e $formatted', isNot(contains('Cookie')));
      }
    });

    for (final (label, useHlsKey, inVariantsOnly) in [
      ('top-level cencKey', false, false),
      ('top-level hlsKey', true, false),
      ('variants-only cencKey', false, true),
    ]) {
      test('encrypted stream ($label) throws sanitized guoappEncryptedStream',
          () async {
        final bundle = GuoappTestFixtures.encryptedStreamModule(
          useHlsKey: useHlsKey,
          inVariantsOnly: inVariantsOnly,
        );
        final reg = bundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );
        final runtime = JsPluginRuntime(
          dio: dio,
          storage: storage,
          guoappHostLookup: GuoappTestFixtures.fakePublicDns,
        );
        addTearDown(runtime.dispose);
        await runtime.loadPluginScript(bundle.encode(), registration: reg);

        final pop = await runtime.getPopular();
        final mediaId = pop.items.single.mediaId;
        final detail = await runtime.getDetail(mediaId);
        final epId = detail.lines.single.episodes.single.epId;

        await expectLater(
          runtime.getStream(mediaId, epId),
          throwsA(
            isA<PluginCallError>()
                .having(
                  (e) => e.failure,
                  'failure',
                  PluginFailure.guoappEncryptedStream,
                )
                .having(
                  (e) => PluginHubController.formatPluginError(e),
                  'formatted',
                  '该剧集使用站点私有加密流（CENC/HLS-Key），当前版本暂不支持播放',
                ),
          ),
        );
      });
    }

    test('HTTP 403/404/429/503 map cleanly without leaking response bodies',
        () async {
      var nextStatus = 403;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: nextStatus,
          data: ResponseBody.fromString(
            'PRIVATE_UPSTREAM_LEAK token=xyz',
            nextStatus,
          ),
        ));
      }));

      final bundle = GuoappTestFixtures.networkProbeModule();
      final reg = bundle.manifest.toPluginManifest(
        repoUrl: GuoappTestFixtures.defaultRepoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      final runtime = JsPluginRuntime(
        dio: dio,
        storage: storage,
        guoappHostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(runtime.dispose);
      await runtime.loadPluginScript(bundle.encode(), registration: reg);

      for (final (status, failure) in [
        (403, PluginFailure.http403),
        (404, PluginFailure.http404),
        (429, PluginFailure.http429),
        (503, PluginFailure.http5xx),
      ]) {
        nextStatus = status;
        try {
          await runtime.searchPage('https://api.example.com/status');
          fail('Expected HTTP $status failure');
        } on PluginCallError catch (e) {
          expect(e.failure, failure);
          expect(PluginHubController.formatPluginError(e), failure.message);
          expect('$e', isNot(contains('PRIVATE_UPSTREAM_LEAK')));
        }
      }
    });
  });

  group('CancelToken immediate abort, infinite-loop kill & recovery, revocation, and runtime coexistence',
      () {
    test(
      'infinite loop hits timeout, kills worker isolate, and automatically recovers on next call',
      () async {
        final storage = MemoryStorage();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));

        final bundle = GuoappTestFixtures.infiniteLoopAndRecoveryModule();
        final reg = bundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );

        final runtime = JsPluginRuntime(
          dio: dio,
          storage: storage,
          guoappCallTimeout: const Duration(milliseconds: 500),
        );
        addTearDown(runtime.dispose);
        await runtime.loadPluginScript(bundle.encode(), registration: reg);

        final sw = Stopwatch()..start();
        await expectLater(
          runtime.searchPage('hang'),
          throwsA(
            isA<PluginCallError>()
                .having((e) => e.failure, 'failure', PluginFailure.timeout),
          ),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(4000));

        // Next call must spawn a fresh worker isolate and succeed.
        final recovered = await runtime.getPopular();
        expect(recovered.items.single.title, '恢复后正常返回');
        final recoveredSearch = await runtime.searchPage('galaxy');
        expect(recoveredSearch.items.single.title, '正常搜索:galaxy');
      },
    );

    test(
      'CancelToken immediately aborts long host.sleep and hanging main-isolate Dio HTTP request',
      () async {
        final storage = MemoryStorage();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));

        // 1. Long host.sleep cancelled promptly.
        final sleepBundle = GuoappTestFixtures.infiniteLoopAndRecoveryModule();
        final sleepReg = sleepBundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: sleepBundle.mainJsSha256,
        );
        final sleepRt = JsPluginRuntime(dio: dio, storage: storage);
        addTearDown(sleepRt.dispose);
        await sleepRt.loadPluginScript(
          sleepBundle.encode(),
          registration: sleepReg,
        );

        final sleepCancel = CancelToken();
        final sleepSw = Stopwatch()..start();
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 200),
            () => sleepCancel.cancel('user_cancelled'),
          ),
        );
        await expectLater(
          sleepRt.searchPage('sleep', cancelToken: sleepCancel),
          throwsStateError,
        );
        sleepSw.stop();
        expect(sleepSw.elapsedMilliseconds, lessThan(3000));

        // 2. Hanging HTTP request cancelled immediately via CancelToken.
        final requestStarted = Completer<void>();
        final dioCancelled = Completer<void>();
        final hangingServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => hangingServer.close(force: true));

        hangingServer.listen((req) {
          if (!requestStarted.isCompleted) requestStarted.complete();
          // Intentionally never close the response to simulate a stalled server.
        });

        dio.interceptors.add(InterceptorsWrapper(
          onError: (err, handler) {
            if (err.type == DioExceptionType.cancel &&
                !dioCancelled.isCompleted) {
              dioCancelled.complete();
            }
            handler.next(err);
          },
        ));

        final probeBundle = GuoappTestFixtures.networkProbeModule(
          hosts: const ['127.0.0.1'],
        );
        final probeReg = probeBundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: probeBundle.mainJsSha256,
        );
        final probeRt = JsPluginRuntime(
          dio: dio,
          storage: storage,
          allowGuoappLoopbackForTest: true,
        );
        addTearDown(probeRt.dispose);
        await probeRt.loadPluginScript(
          probeBundle.encode(),
          registration: probeReg,
        );

        final httpCancel = CancelToken();
        final future = probeRt.searchPage(
          'http://127.0.0.1:${hangingServer.port}/slow',
          cancelToken: httpCancel,
        );
        await requestStarted.future.timeout(const Duration(seconds: 5));
        final httpSw = Stopwatch()..start();
        httpCancel.cancel('abort_now');

        await expectLater(future, throwsStateError);
        await dioCancelled.future.timeout(const Duration(seconds: 3));
        httpSw.stop();
        expect(httpSw.elapsedMilliseconds, lessThan(3000));
      },
    );

    test(
      'revocation (isAuthorized=false) and switching between Cadence Spec v2 and guoapp close bridge ports cleanly',
      () async {
        final storage = MemoryStorage();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));

        var authorized = true;
        final runtime = JsPluginRuntime(
          dio: dio,
          storage: storage,
          isAuthorized: () => authorized,
        );
        addTearDown(runtime.dispose);

        final bundle = GuoappTestFixtures.catalogOnlyNoSearchModule();
        final reg = bundle.manifest.toPluginManifest(
          repoUrl: GuoappTestFixtures.defaultRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );
        await runtime.loadPluginScript(bundle.encode(), registration: reg);
        final firstPop = await runtime.getPopular();
        expect(firstPop.items.single.title, '仅目录影片');

        final bridgePort = runtime.debugGuoappEngine!.debugBridgePort!;
        expect(bridgePort, greaterThan(0));

        // Revoking authorization immediately blocks calls.
        authorized = false;
        await expectLater(runtime.getPopular(), throwsStateError);

        // Switching the same JsPluginRuntime to a standard Cadence Spec v1 plugin
        // closes the old guoapp bridge port and runs Spec v1 cleanly.
        authorized = true;
        await runtime.loadPluginScript('''
          globalThis.manifest = {id: 'cadence_v1', name: 'CadenceV1', version: '1.0.0', type: 'video'};
          globalThis.search = async (k) => [{mediaId: 'm1', title: 'v1:' + k}];
          globalThis.getDetail = async () => ({lines: [{episodes: [{epId: 'e1', title: 'EP1'}]}]});
          globalThis.getPlayUrl = async () => ({url: 'https://cdn.example.com/a.mp4', format: 'mp4'});
        ''');
        expect(runtime.debugGuoappEngine, isNull);
        expect(runtime.manifest!.isGuoapp, isFalse);
        expect((await runtime.search('ok')).single.title, 'v1:ok');

        // Old guoapp bridge port must be closed (allow brief OS socket close).
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, bridgePort),
          throwsA(isA<SocketException>()),
        );
      },
    );
  });
}
