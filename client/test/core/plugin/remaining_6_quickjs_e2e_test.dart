import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_crypto.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'image_fixture.dart';
import 'test_runtime.dart';

const _picaApiKey = 'C69BAF41DA5ABD1FFEDC6D2FEA56B';
const _picaHmacKey =
    r'~d}$Q7$eIni=V)9\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn';
const _jmDiscoverySecret = 'diosfjckwpqpdfjkvnqQjsik';
const _jmTokenSecret = '185Hcomic3PAPP7R';

const _b4Files = <String, String>{
  'picacomic': 'b4-picacomic.js',
  'jinmantiantang': 'b4-jinmantiantang.js',
  'mangamillion-tw': 'b4-mangamillion-tw.js',
  'mangamillion-cn': 'b4-mangamillion-cn.js',
  'mangamillion-hk': 'b4-mangamillion-hk.js',
  'pandachaika': 'b4-pandachaika.js',
};

Future<Map<String, String>> _compileRealB4Sources() async {
  const loader = r'''
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
const dir = process.argv[1];
const files = JSON.parse(process.argv[2]);
const out = {};
for (const [key, name] of Object.entries(files)) {
  const mod = await import(pathToFileURL(join(dir, name)).href);
  out[key] = 'globalThis.manifest = ' + JSON.stringify(mod.manifest) + ';\n(' + mod.install.toString() + ')();\n';
}
process.stdout.write(JSON.stringify(out));
''';
  final sourcesDir =
      Directory('../tools/zh-manga-sources/sources').absolute.path;
  final result = await Process.run(
    'node',
    [
      '--input-type=module',
      '-e',
      loader,
      sourcesDir,
      jsonEncode(_b4Files),
    ],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  expect(result.exitCode, 0,
      reason: 'Compile b4 sources failed: ${result.stderr}');
  final decoded = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  return decoded.map((k, v) => MapEntry(k, v as String));
}

class _LoopbackProxyAdapter implements HttpClientAdapter {
  _LoopbackProxyAdapter(this.port, {this.allowedHosts});

  final int port;
  final List<String>? allowedHosts;
  final _inner = IOHttpClientAdapter();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final uri = options.uri;
    if (allowedHosts != null) {
      expect(uri.host, isIn(allowedHosts),
          reason: 'Unexpected host ${uri.host} for ${options.path}');
    }
    final forwarded = options.copyWith(
      path: options.path.replaceFirst(uri.origin, 'http://127.0.0.1:$port'),
      headers: {...options.headers, 'x-orig-host': uri.host},
    );
    return _inner.fetch(forwarded, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}

Dio _loopbackDio(int port, {List<String>? allowedHosts}) {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
  ));
  dio.httpClientAdapter =
      _LoopbackProxyAdapter(port, allowedHosts: allowedHosts);
  return dio;
}

String _aes256EcbEncryptWrapped(String plaintext, String keyUtf8) {
  final b64 = pluginCrypto('crypto.aesEncrypt', {
    'cipher': 'ECB',
    'key': keyUtf8,
    'keyEncoding': 'utf8',
    'padding': 'pkcs7',
    'plaintext': plaintext,
    'inputEncoding': 'utf8',
    'outputEncoding': 'base64',
  });
  final chunks = <String>[];
  for (var i = 0; i < b64.length; i += 20) {
    chunks.add(b64.substring(i, i + 20 > b64.length ? b64.length : i + 20));
  }
  return '  ${chunks.join('\r\n  ')}\n';
}

Uint8List _aesCbcEncryptRaw(Uint8List plaintext, String keyHex, String ivHex) {
  final b64 = pluginCrypto('crypto.aesEncrypt', {
    'cipher': 'CBC',
    'key': keyHex,
    'keyEncoding': 'hex',
    'iv': ivHex,
    'ivEncoding': 'hex',
    'padding': 'pkcs7',
    'plaintext': base64Encode(plaintext),
    'inputEncoding': 'base64',
    'outputEncoding': 'base64',
  });
  return base64Decode(b64);
}

List<int> _scrambleVerticalStripYs(int h, int count) {
  final base = h ~/ count;
  final rem = h % count;
  final ys = List<int>.filled(h, 0);
  for (var i = 0; i < count; i++) {
    final srcStart = base * (count - 1 - i);
    final dstStart = i == 0 ? 0 : base * i + rem;
    final len = i == 0 ? base + rem : base;
    for (var k = 0; k < len; k++) {
      ys[srcStart + k] = dstStart + k;
    }
  }
  return ys;
}

// --- Minimal Protobuf Wire Encoder for Manga Million loopback server ---
List<int> _pbVarint(int value) {
  var v = BigInt.from(value);
  final out = <int>[];
  do {
    var byte = (v & BigInt.from(0x7f)).toInt();
    v >>= 7;
    if (v != BigInt.zero) byte |= 0x80;
    out.add(byte);
  } while (v != BigInt.zero);
  return out;
}

List<int> _pbVarintBig(BigInt value) {
  var v = value;
  final out = <int>[];
  do {
    var byte = (v & BigInt.from(0x7f)).toInt();
    v >>= 7;
    if (v != BigInt.zero) byte |= 0x80;
    out.add(byte);
  } while (v != BigInt.zero);
  return out;
}

List<int> _pbFieldVarint(int field, int value) =>
    [..._pbVarint((field << 3) | 0), ..._pbVarint(value)];

List<int> _pbFieldBigInt(int field, BigInt value) =>
    [..._pbVarint((field << 3) | 0), ..._pbVarintBig(value)];

List<int> _pbFieldBytes(int field, List<int> data) => [
      ..._pbVarint((field << 3) | 2),
      ..._pbVarint(data.length),
      ...data,
    ];

List<int> _pbFieldString(int field, String value) =>
    _pbFieldBytes(field, utf8.encode(value));

// --- Minimal ZIP Builder with IEEE 802.3 CRC-32 for PandaChaika ---
int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xedb88320 : (crc >>> 1);
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

Uint8List _buildZip(List<({String name, Uint8List data, bool deflate})> entries) {
  final body = BytesBuilder();
  final cd = BytesBuilder();
  for (final entry in entries) {
    final nameBytes = utf8.encode(entry.name);
    final method = entry.deflate ? 8 : 0;
    final payload = entry.deflate
        ? Uint8List.fromList(ZLibEncoder(raw: true).convert(entry.data))
        : entry.data;
    final crc = _crc32(entry.data);
    final offset = body.length;

    final lfh = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, entry.data.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    body
      ..add(lfh.buffer.asUint8List())
      ..add(nameBytes)
      ..add(payload);

    final cfh = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, entry.data.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint32(42, offset, Endian.little);
    cd
      ..add(cfh.buffer.asUint8List())
      ..add(nameBytes);
  }
  final cdOffset = body.length;
  final cdBytes = cd.takeBytes();
  body.add(cdBytes);

  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little)
    ..setUint16(20, 0, Endian.little);
  body.add(eocd.buffer.asUint8List());
  return body.takeBytes();
}

void main() {
  late Map<String, String> scripts;

  setUpAll(() async {
    await buildQuickJs(directory: 'remaining_6_quickjs_e2e');
    scripts = await _compileRealB4Sources();
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
      'picacomic: real QuickJS verifies HMAC-SHA256, 401 re-login, full flow, PNG decode, and zero-request missing password',
      () async {
    final originalPng = await imageFixture(6, 8);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    var signInCount = 0;
    var expiredOnce = false;
    final seenRequests = <String>[];

    server.listen((request) async {
      final pathAndQuery = request.uri.hasQuery
          ? '${request.uri.path}?${request.uri.query}'
          : request.uri.path;
      seenRequests.add('${request.method} $pathAndQuery');

      if (request.uri.path == '/static/pica/page1.png') {
        request.response
          ..headers.contentType = ContentType('image', 'png')
          ..add(originalPng.png);
        await request.response.close();
        return;
      }

      // Verify HMAC-SHA256 signature including query string.
      final time = request.headers.value('time');
      final nonce = request.headers.value('nonce');
      final sig = request.headers.value('signature');
      final apiKey = request.headers.value('api-key');
      expect(apiKey, _picaApiKey);
      expect(request.headers.value('app-channel'), '2');
      expect(request.headers.value('image-quality'), 'original');
      expect(request.headers.value('content-type'),
          'application/json; charset=UTF-8');
      expect(time, isNotNull);
      expect(nonce, matches(RegExp(r'^[A-Za-z0-9]{32}$')));
      final rawPath = pathAndQuery.startsWith('/')
          ? pathAndQuery.substring(1)
          : pathAndQuery;
      final raw = '$rawPath$time$nonce${request.method}$_picaApiKey'
          .toLowerCase();
      final expectedSig = Hmac(sha256, utf8.encode(_picaHmacKey))
          .convert(utf8.encode(raw))
          .toString();
      expect(sig, expectedSig,
          reason: 'HMAC mismatch for ${request.method} $pathAndQuery');

      final bodyText = await utf8.decoder.bind(request).join();
      final res = request.response;
      res.headers.contentType = ContentType.json;

      if (request.uri.path == '/auth/sign-in') {
        expect(request.headers.value('authorization'), isNull);
        final payload = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(payload['email'], 'tester@example.test');
        expect(payload['password'], 'secret-pass-123');
        signInCount++;
        res.write(jsonEncode({
          'code': 200,
          'data': {'token': 'pica-tok-$signInCount'},
        }));
        await res.close();
        return;
      }

      final auth = request.headers.value('authorization');
      if (auth == 'pica-tok-1' && !expiredOnce) {
        expiredOnce = true;
        res.statusCode = 401;
        res.write(jsonEncode({'code': 401, 'message': 'unauthorized'}));
        await res.close();
        return;
      }
      expect(auth, 'pica-tok-2');

      if (request.uri.path == '/comics' &&
          request.uri.queryParameters['s'] == 'dd') {
        res.write(jsonEncode({
          'code': 200,
          'data': {
            'comics': {
              'page': 1,
              'pages': 2,
              'docs': [
                {
                  '_id': 'pica001',
                  'title': '哔咔测试漫画',
                  'epsCount': 2,
                  'categories': ['奇幻'],
                  'thumb': {
                    'fileServer': 'https://storage1.picacomic.com',
                    'path': 'pica/cover.jpg',
                  },
                },
                {
                  '_id': 'pica_blocked',
                  'title': '屏蔽作品',
                  'categories': ['猎奇'],
                  'thumb': {
                    'fileServer': 'https://storage1.picacomic.com',
                    'path': 'pica/blocked.jpg',
                  },
                },
              ],
            },
          },
        }));
      } else if (request.uri.path == '/comics/advanced-search') {
        expect(request.method, 'POST');
        final payload = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(payload['keyword'], '龙珠');
        expect(request.uri.queryParameters['page'], '1');
        res.write(jsonEncode({
          'code': 200,
          'data': {
            'comics': {
              'page': 1,
              'pages': 1,
              'docs': [
                {
                  '_id': 'pica001',
                  'title': '哔咔测试漫画',
                  'thumb': {
                    'fileServer': 'https://storage1.picacomic.com',
                    'path': 'pica/cover.jpg',
                  },
                },
              ],
            },
          },
        }));
      } else if (request.uri.path == '/comics/pica001') {
        res.write(jsonEncode({
          'code': 200,
          'data': {
            'comic': {
              '_id': 'pica001',
              'title': '哔咔测试漫画',
              'author': '测试作者',
              'description': '完整简介',
              'finished': true,
              'categories': ['奇幻'],
              'tags': ['冒险'],
              'thumb': {
                'fileServer': 'https://storage1.picacomic.com',
                'path': 'pica/cover.jpg',
              },
            },
          },
        }));
      } else if (request.uri.path == '/comics/pica001/eps') {
        res.write(jsonEncode({
          'code': 200,
          'data': {
            'eps': {
              'page': 1,
              'pages': 1,
              'docs': [
                {'order': 1, 'title': '第一话'},
                {'order': 2, 'title': '第二话'},
              ],
            },
          },
        }));
      } else if (request.uri.path == '/comics/pica001/order/1/pages') {
        res.write(jsonEncode({
          'code': 200,
          'data': {
            'pages': {
              'page': 1,
              'pages': 1,
              'docs': [
                {
                  'media': {
                    'fileServer': 'https://storage1.picacomic.com',
                    'path': 'pica/page1.png',
                  },
                },
              ],
            },
          },
        }));
      } else {
        fail('Unexpected picacomic request: $pathAndQuery');
      }
      await res.close();
    });

    final storage = MemoryStorage();
    final prefs = await SharedPreferences.getInstance();
    final settingsStore = PluginSourceSettingsStore(
      prefs,
      storage: storage,
      encrypt: (v) async => 'enc:${base64Encode(utf8.encode(v))}',
      decrypt: (v) async => utf8.decode(base64Decode(v.substring(4))),
    );
    final dio = _loopbackDio(server.port,
        allowedHosts: ['picaapi.picacomic.com', 'storage1.picacomic.com']);
    addTearDown(() => dio.close(force: true));

    final runtime = JsPluginRuntime(
      dio: dio,
      storage: storage,
      settingsStore: settingsStore,
      allowLoopbackForTest: true,
      hostLookup: (_) async => [InternetAddress('93.184.216.34')],
    );
    addTearDown(runtime.dispose);

    final plugin = await runtime.loadPluginScript(scripts['picacomic']!);
    expect(plugin.id, 'kei.zh.picacomic');

    // 1. Missing password must fail with loginRequired and ZERO HTTP requests.
    await settingsStore.write(plugin, 'username', 'tester@example.test');
    await expectLater(
      runtime.getPopular(),
      throwsA(isA<PluginCallError>()
          .having((e) => e.failure, 'failure', PluginFailure.loginRequired)),
    );
    expect(seenRequests, isEmpty);

    // 2. Configure password + blockGenres, run full flow with 401 re-login.
    await settingsStore.write(plugin, 'password', 'secret-pass-123');
    await settingsStore.write(plugin, 'blockGenres', '猎奇');

    final popular = await runtime.getPopular(page: 1);
    expect(signInCount, 2, reason: 'Initial sign-in + 1 retry after 401');
    expect(popular.hasNextPage, isTrue);
    expect(popular.items.map((e) => e.mediaId), ['pica001']);

    final searched = await runtime.searchPage('龙珠', page: 1);
    expect(searched.items.single.mediaId, 'pica001');

    final detail = await runtime.getComicDetail('pica001');
    expect(detail.title, '哔咔测试漫画');
    expect(detail.author, '测试作者');
    expect(detail.chapters.map((c) => c.chapterId), ['ep_1', 'ep_2']);

    final pages = await runtime.getChapterPages('pica001', 'ep_1');
    expect(pages, hasLength(1));
    expect(pages.single.url, 'https://storage1.picacomic.com/static/pica/page1.png');

    // 3. Fetch real PNG via loopback and decode through host image pipeline.
    final imgResp = await dio.get<List<int>>(
      pages.single.url,
      options: Options(responseType: ResponseType.bytes),
    );
    final decoded = await decodeAndTransformPluginImage(
      Uint8List.fromList(imgResp.data!),
      transform: pages.single.imageTransform,
    );
    addTearDown(decoded.dispose);
    expect(await imageRgba(decoded), orderedEquals(originalPng.pixels));
  });

  test(
      'jinmantiantang: real QuickJS verifies MD5 Token, AES-256-ECB decryption and pixel-exact reverseVerticalStrips unscrambling',
      () async {
    const aid = 450000;
    const imgName = '00001.png';
    final md5Aid = md5.convert(utf8.encode('${aid}00001')).toString();
    final expectedRows = 2 * (md5Aid.codeUnitAt(31) % 8) + 2;
    final imgHeight = expectedRows * 3 + 2; // non-divisible to test remainderMode
    const imgWidth = 6;
    final originalImg = await imageFixture(imgWidth, imgHeight);
    final scrambledImg = await imageFixture(
      imgWidth,
      imgHeight,
      ys: _scrambleVerticalStripYs(imgHeight, expectedRows),
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    var discoveryHits = 0;
    server.listen((request) async {
      final origHost = request.headers.value('x-orig-host');
      final res = request.response;

      if (request.uri.path == '/newsvr-2025.txt') {
        discoveryHits++;
        final discKey = md5.convert(utf8.encode(_jmDiscoverySecret)).toString();
        final enc = _aes256EcbEncryptWrapped(
            jsonEncode({'Server': ['www.cdnhjk.net']}), discKey);
        res.add(utf8.encode('\uFEFF$enc'));
        await res.close();
        return;
      }

      if (request.uri.path == '/media/photos/$aid/$imgName') {
        expect(origHost, 'cdn-msp.18comic.vip');
        res.headers.contentType = ContentType('image', 'png');
        res.add(scrambledImg.png);
        await res.close();
        return;
      }

      // Verify MD5 Token & Tokenparam on every API request.
      final token = request.headers.value('token');
      final tokenParam = request.headers.value('tokenparam');
      expect(token, isNotNull);
      expect(tokenParam, isNotNull);
      final parts = tokenParam!.split(',');
      expect(parts, hasLength(2));
      expect(parts[1], '2.1.12');
      final ts = parts[0];
      final expectedToken =
          md5.convert(utf8.encode('$ts$_jmTokenSecret')).toString();
      expect(token, expectedToken);
      expect(request.uri.queryParameters['lang'], 'CN');

      late Map<String, Object?> payload;
      switch (request.uri.path) {
        case '/categories/filter':
          payload = {
            'total': 1,
            'content': [
              {
                'id': '$aid',
                'name': '禁漫测试 &amp; 标题',
                'category': {'title': '同人'},
              },
            ],
          };
        case '/search':
          expect(request.uri.queryParameters['search_query'], '测试');
          payload = {
            'total': 1,
            'content': [
              {'id': '$aid', 'name': '禁漫测试 &amp; 标题'},
            ],
          };
        case '/album':
          expect(request.uri.queryParameters['id'], '$aid');
          payload = {
            'id': '$aid',
            'name': '禁漫测试 &amp; 标题',
            'author': ['作者A'],
            'description': '简介 &lt;OK&gt;',
            'tags': ['全彩'],
            'series': [
              {'id': '$aid', 'sort': '1', 'name': '序章'},
            ],
          };
        case '/comic_read':
          expect(request.uri.queryParameters['id'], '$aid');
          payload = {
            'images': [imgName],
          };
        default:
          fail('Unexpected jinmantiantang request: ${request.uri}');
      }

      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'code': 200,
        'data': _aes256EcbEncryptWrapped(jsonEncode(payload), token!),
      }));
      await res.close();
    });

    final dio = _loopbackDio(server.port, allowedHosts: [
      'rup4a04-c02.tos-cn-hongkong.bytepluses.com',
      'www.cdnhjk.net',
      'cdn-msp.18comic.vip',
    ]);
    addTearDown(() => dio.close(force: true));

    final runtime = JsPluginRuntime(
      dio: dio,
      storage: MemoryStorage(),
      allowLoopbackForTest: true,
      hostLookup: (_) async => [InternetAddress('93.184.216.34')],
    );
    addTearDown(runtime.dispose);

    final plugin = await runtime.loadPluginScript(scripts['jinmantiantang']!);
    expect(plugin.id, 'kei.zh.jinmantiantang');

    final popular = await runtime.getPopular(page: 1);
    expect(discoveryHits, 1);
    expect(popular.items.single.mediaId, '$aid');
    expect(popular.items.single.title, '禁漫测试 & 标题');

    final searched = await runtime.searchPage('测试', page: 1);
    expect(searched.items.single.mediaId, '$aid');

    final detail = await runtime.getComicDetail('$aid');
    expect(detail.title, '禁漫测试 & 标题');
    expect(detail.desc, '简介 <OK>');
    expect(detail.chapters.single.chapterId, '$aid');

    final pages = await runtime.getChapterPages('$aid', '$aid');
    expect(pages, hasLength(1));
    final page = pages.single;
    expect(page.url, 'https://cdn-msp.18comic.vip/media/photos/$aid/$imgName');
    expect(page.imageTransform?.type, 'reverseVerticalStrips');

    final imgResp = await dio.get<List<int>>(
      page.url,
      options: Options(responseType: ResponseType.bytes),
    );
    final unscrambled = await decodeAndTransformPluginImage(
      Uint8List.fromList(imgResp.data!),
      transform: page.imageTransform,
    );
    addTearDown(unscrambled.dispose);
    expect(await imageRgba(unscrambled), orderedEquals(originalImg.pixels));
  });

  for (final variant in [
    (
      key: 'mangamillion-tw',
      id: 'kei.zh-tw.mangamillion.5892305961700928875',
      lang: 'zh-TW',
      serviceLang: 'en',
    ),
    (
      key: 'mangamillion-cn',
      id: 'kei.zh-cn.mangamillion.1593100200301948195',
      lang: 'zh-CN',
      serviceLang: 'zh-CN',
    ),
    (
      key: 'mangamillion-hk',
      id: 'kei.zh-hk.mangamillion.4931345632004567033',
      lang: 'zh-HK',
      serviceLang: 'en',
    ),
  ]) {
    test(
        'Manga Million (${variant.lang}): real QuickJS verifies service_language, Protobuf Wire, 403 refresh once, and pixel-exact AES-CBC decryption',
        () async {
      const aesKeyHex = '00112233445566778899aabbccddeeff';
      const aesIvHex = 'ffeeddccbbaa99887766554433221100';
      final originalImg = await imageFixture(8, 6);
      final encryptedImg =
          _aesCbcEncryptRaw(originalImg.png, aesKeyHex, aesIvHex);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var registerCalls = 0;
      var returned403Once = false;

      List<int> encodeSeriesEntry(
          int id, String title, BigInt views, BigInt uploadTime, String lang) {
        final series = [
          ..._pbFieldVarint(1, id),
          ..._pbFieldString(2, 'https://img.example/$id.jpg'),
          ..._pbFieldString(3, title),
          ..._pbFieldBigInt(7, views),
          ..._pbFieldBigInt(9, uploadTime),
        ];
        return [
          ..._pbFieldBytes(1, series),
          ..._pbFieldString(2, lang),
        ];
      }

      server.listen((request) async {
        final res = request.response;
        if (request.uri.path == '/cdn/page1.png') {
          res.add(encryptedImg);
          await res.close();
          return;
        }

        final q = request.uri.queryParameters;
        expect(q['service_language'], variant.serviceLang);
        expect(
          request.headers.value('accept-language'),
          'de-DE,de;q=0.9,en-US;q=0.8,en;q=0.7',
        );

        if (request.uri.path == '/api/register') {
          expect(request.method, 'POST');
          registerCalls++;
          final tok = 'mm-tok-$registerCalls';
          final wire = _pbFieldBytes(170, _pbFieldString(1, tok));
          res.add(wire);
          await res.close();
          return;
        }

        expect(q['avif_enable'], 'true');
        final token = request.headers.value('access-token');
        if (token == 'mm-tok-1' && !returned403Once) {
          returned403Once = true;
          res.statusCode = 403;
          await res.close();
          return;
        }
        expect(token, 'mm-tok-2');

        late List<int> wire;
        switch (request.uri.path) {
          case '/api/manga_list':
            final allSeries = [
              ..._pbFieldBytes(
                1,
                encodeSeriesEntry(
                  101,
                  '${variant.lang} 低热度',
                  BigInt.parse('9007199254740993'),
                  BigInt.parse('1700000001'),
                  variant.lang,
                ),
              ),
              ..._pbFieldBytes(
                1,
                encodeSeriesEntry(
                  102,
                  '${variant.lang} 高热度',
                  BigInt.parse('9007199254740995'),
                  BigInt.parse('1700000002'),
                  variant.lang,
                ),
              ),
              ..._pbFieldBytes(
                1,
                encodeSeriesEntry(
                  103,
                  'Other Lang',
                  BigInt.parse('9999999999999999'),
                  BigInt.parse('1700000003'),
                  'ja',
                ),
              ),
            ];
            wire = _pbFieldBytes(22, allSeries);
          case '/api/search':
            expect(q['translated_language'], variant.lang);
            expect(q['text'], '银河');
            final allSeries = _pbFieldBytes(
              1,
              encodeSeriesEntry(
                102,
                '${variant.lang} 高热度',
                BigInt.from(100),
                BigInt.from(200),
                variant.lang,
              ),
            );
            wire = _pbFieldBytes(20, allSeries);
          case '/api/title_detail':
            expect(q['original_title_id'], '102');
            final details = [
              ..._pbFieldString(1, 'https://img.example/102.jpg'),
              ..._pbFieldString(2, '${variant.lang} 高热度'),
              ..._pbFieldString(3, '集英社作者'),
              ..._pbFieldBytes(
                  4, [..._pbFieldVarint(1, 1), ..._pbFieldString(2, '科幻')]),
              ..._pbFieldString(7, '作品简介'),
            ];
            wire = _pbFieldBytes(50, _pbFieldBytes(1, details));
          case '/api/chapter_list':
            expect(q['original_title_id'], '102');
            expect(q['translated_language'], variant.lang);
            final ch1 = [
              ..._pbFieldString(1, '1'),
              ..._pbFieldString(2, '第一话'),
              ..._pbFieldVarint(3, 501),
            ];
            final chLocked = [
              ..._pbFieldString(1, '2'),
              ..._pbFieldString(2, '未开放'),
            ];
            final ch3 = [
              ..._pbFieldString(1, '3'),
              ..._pbFieldString(2, '第三话'),
              ..._pbFieldVarint(3, 503),
            ];
            final group = [
              ..._pbFieldBytes(2, ch3),
              ..._pbFieldBytes(2, chLocked),
              ..._pbFieldBytes(2, ch1),
            ];
            wire = _pbFieldBytes(60, _pbFieldBytes(2, group));
          case '/api/viewer':
            expect(q['translated_chapter_id'], '501');
            expect(q['quality'], 'middle');
            final pageList =
                _pbFieldString(1, 'https://cdn.mangamillion.test/cdn/page1.png');
            final viewer = [
              ..._pbFieldBytes(1, pageList),
              ..._pbFieldString(7, aesKeyHex),
              ..._pbFieldString(8, aesIvHex),
            ];
            wire = _pbFieldBytes(70, viewer);
          default:
            fail('Unexpected Manga Million request: ${request.uri}');
        }

        res.add(wire);
        await res.close();
      });

      final dio = _loopbackDio(server.port, allowedHosts: [
        'api.mangamillion.shueisha.co.jp',
        'cdn.mangamillion.test',
      ]);
      addTearDown(() => dio.close(force: true));

      final runtime = JsPluginRuntime(
        dio: dio,
        storage: MemoryStorage(),
        allowLoopbackForTest: true,
        hostLookup: (_) async => [InternetAddress('93.184.216.34')],
      );
      addTearDown(runtime.dispose);

      final plugin = await runtime.loadPluginScript(scripts[variant.key]!);
      expect(plugin.id, variant.id);
      expect(plugin.lang, variant.lang);

      final popular = await runtime.getPopular(page: 1);
      expect(registerCalls, 2, reason: 'Initial register + 1 retry on 403');
      expect(popular.items.map((e) => e.mediaId), ['102', '101']);

      final searched = await runtime.searchPage('银河', page: 1);
      expect(searched.items.single.mediaId, '102');

      final detail = await runtime.getComicDetail('102');
      expect(detail.title, '${variant.lang} 高热度');
      expect(detail.tags, ['科幻']);
      expect(detail.chapters.map((c) => c.chapterId), ['501', '503']);

      final pages = await runtime.getChapterPages('102', '501');
      expect(pages, hasLength(1));
      final page = pages.single;
      expect(page.url, 'https://cdn.mangamillion.test/cdn/page1.png');
      expect(page.url, isNot(contains('#')));
      expect(page.url, isNot(contains(aesKeyHex)));
      expect(page.url, isNot(contains(aesIvHex)));
      expect(page.imageTransform?.type, 'aesDecrypt');

      final imgResp = await dio.get<List<int>>(
        page.url,
        options: Options(responseType: ResponseType.bytes),
      );
      final decrypted = await decodeAndTransformPluginImage(
        Uint8List.fromList(imgResp.data!),
        transform: page.imageTransform,
      );
      addTearDown(decrypted.dispose);
      expect(await imageRgba(decrypted), orderedEquals(originalImg.pixels));
    });
  }

  test(
      'PandaChaika: real QuickJS lists Range 206 ZIP entries and ComicImagePreloader lazily extracts only window pages',
      () async {
    const totalImagePages = 20;
    final pageFixtures = <({Uint8List png, Uint8List pixels})>[];
    final zipEntries = <({String name, Uint8List data, bool deflate})>[
      (
        name: 'notes.txt',
        data: Uint8List.fromList(utf8.encode('ignore me')),
        deflate: false,
      ),
      (
        name: '__MACOSX/._001.png',
        data: Uint8List.fromList([1, 2, 3, 4]),
        deflate: false,
      ),
    ];
    for (var i = 0; i < totalImagePages; i++) {
      final img = await imageFixture(4, 4, xs: [i, i + 1, i + 2, i + 3]);
      pageFixtures.add(img);
      final label = (i + 1).toString().padLeft(3, '0');
      zipEntries.add((
        name: '$label.png',
        data: img.png,
        deflate: i.isOdd,
      ));
    }
    final zipBytes = _buildZip(zipEntries);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final rangeRequests = <String>[];

    server.listen((request) async {
      final res = request.response;
      if (request.uri.path == '/search/') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'has_next': false,
          'archives': [
            {
              'id': 7788,
              'title': '汉化合集测试',
              'thumbnail': 'https://panda.chaika.moe/thumb/7788.jpg',
            },
          ],
        }));
      } else if (request.uri.path == '/api' &&
          request.uri.queryParameters['archive'] == '7788') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'title': '汉化合集测试',
          'posted': 1735520000,
          'download': '/archive/7788/download/',
        }));
      } else if (request.uri.path == '/archive/7788/download/') {
        final range = request.headers.value('range');
        expect(range, isNotNull, reason: 'Expected HTTP Range request');
        rangeRequests.add(range!);
        final spec = range.substring('bytes='.length).split('-');
        final int start;
        final int end;
        if (spec[0].isEmpty) {
          final suffix = int.parse(spec[1]);
          start = (zipBytes.length - suffix).clamp(0, zipBytes.length - 1);
          end = zipBytes.length - 1;
        } else {
          start = int.parse(spec[0]);
          end = spec[1].isEmpty
              ? zipBytes.length - 1
              : int.parse(spec[1]).clamp(start, zipBytes.length - 1);
        }
        res.statusCode = 206;
        res.headers.set('content-range', 'bytes $start-$end/${zipBytes.length}');
        res.add(zipBytes.sublist(start, end + 1));
      } else {
        fail('Unexpected PandaChaika request: ${request.uri}');
      }
      await res.close();
    });

    final dio = _loopbackDio(server.port, allowedHosts: ['panda.chaika.moe']);
    addTearDown(() => dio.close(force: true));

    final runtime = JsPluginRuntime(
      dio: dio,
      storage: MemoryStorage(),
      allowLoopbackForTest: true,
      hostLookup: (_) async => [InternetAddress('93.184.216.34')],
    );
    addTearDown(runtime.dispose);

    final plugin = await runtime.loadPluginScript(scripts['pandachaika']!);
    expect(plugin.id, 'kei.zh.pandachaika.7139811400769884559');

    final popular = await runtime.getPopular(page: 1);
    expect(popular.items.single.mediaId, '7788');

    final searched = await runtime.searchPage('汉化', page: 1);
    expect(searched.items.single.mediaId, '7788');

    final detail = await runtime.getComicDetail('7788');
    expect(detail.title, '汉化合集测试');
    expect(detail.chapters, hasLength(1));
    final chapterId = detail.chapters.single.chapterId;

    final pages = await runtime.getChapterPages('7788', chapterId);
    expect(pages, hasLength(totalImagePages));
    expect(
      pages.map((p) => p.archiveEntry!.name).toList(),
      [for (var i = 1; i <= totalImagePages; i++) '${i.toString().padLeft(3, '0')}.png'],
    );
    // Initial directory read used Range tail probe.
    expect(rangeRequests, ['bytes=-65558']);

    // Wire real PluginArchiveService into real ComicImagePreloader.
    final extractedNames = <String>[];
    final preloader = ComicImagePreloader(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      extractArchivePage: (repo, id, uri, entry, headers, token) {
        extractedNames.add(entry.name);
        return runtime.archives.extract(
          plugin,
          uri,
          entry,
          headers: headers,
          cancelToken: token,
        );
      },
    );
    addTearDown(preloader.dispose);

    final sources = pages.map(comicPageSource).toList();
    final firstReady = Completer<void>();
    preloader.addListener(() {
      if (!firstReady.isCompleted && preloader.image(sources.first) != null) {
        firstReady.complete();
      }
    });

    preloader.show(sources, [0]);
    await firstReady.future.timeout(const Duration(seconds: 10));
    // Wait briefly for in-window prefetch to settle.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // Assert first page decoded pixels match exact original PNG.
    final firstImage = preloader.image(sources.first)!;
    expect(await imageRgba(firstImage), orderedEquals(pageFixtures.first.pixels));

    // Assert lazy extraction: only pages in the window (0..4) were extracted;
    // pages outside the window (6..20) were never extracted or fetched over HTTP.
    expect(extractedNames, contains('001.png'));
    expect(extractedNames.length, lessThanOrEqualTo(5));
    expect(rangeRequests.length, lessThanOrEqualTo(6));
    for (var i = 6; i <= totalImagePages; i++) {
      final outOfWindow = '${i.toString().padLeft(3, '0')}.png';
      expect(extractedNames, isNot(contains(outOfWindow)));
    }
  });
}
