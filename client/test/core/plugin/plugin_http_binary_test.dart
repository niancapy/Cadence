import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_ssrf_guard.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'plugin_cookie_jar_test.dart' show initCookieStorage;

void main() {
  const plugin = PluginManifest(
      id: 'p', name: 'test', version: '1', type: 'comic', repoUrl: 'r');
  late Dio dio;
  setUp(() {
    dio = Dio();
    addTearDown(() => dio.close(force: true));
  });

  test(
      'public guard rejects invalid authorities and non-public hosts before DNS',
      () async {
    for (final url in [
      'file:///x',
      'http://user@cdn.example.com',
      'https://cdn%2F.example.com',
      'http://127.0.0.1',
      'http://[::1]',
      'http://[::ffff:10.0.0.1]',
      'http://10.0.0.1',
      'http://169.254.169.254',
      'http://100.64.0.1',
      'http://localhost',
      'http://a.localhost',
      'http://a.local',
      'http://a.internal',
      'http://0.0.0.0',
      'http://224.0.0.1',
      'http://[::]',
      'http://[fe80::1]',
    ]) {
      await expectLater(
          PluginSsrfGuard.verifyPublicUri(Uri.parse(url),
              hostLookup: (_) => fail('unexpected DNS for $url')),
          throwsFormatException,
          reason: url);
    }
    await PluginSsrfGuard.verifyPublicUri(Uri.parse('https://cdn.example.com'),
        hostLookup: (_) async => [InternetAddress('8.8.8.8')]);
  });

  test('binary request, range and download reject loopback by default',
      () async {
    const url = 'http://127.0.0.1/x';
    await expectLater(
        pluginRequest(dio, plugin, {'url': url}, responseType: 'base64'),
        throwsFormatException);
    await expectLater(
        pluginRequest(dio, plugin,
            {'url': url, 'body': 'AA==', 'bodyEncoding': 'base64'}),
        throwsFormatException);
    await expectLater(
        pluginRangeBytes(dio, plugin, url,
            rangeHeader: 'bytes=0-1', maxBytes: 2),
        throwsFormatException);
    await expectLater(
        pluginStreamPublicBytes(dio, plugin, url,
            onChunk: (_) async => fail('unexpected bytes')),
        throwsFormatException);
    await expectLater(
        pluginRequest(dio, plugin,
            {'url': 'https://%63dn.example.com', 'responseType': 'base64'},
            hostLookup: (_) => fail('encoded host reached DNS')),
        throwsFormatException);
  });

  test(
      'public redirects reject private addresses, encoded hosts and DNS changes before a second send',
      () async {
    var sends = 0;
    late String location;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      sends++;
      handler.resolve(Response(
          requestOptions: request,
          statusCode: 302,
          headers: Headers.fromMap({
            'location': [location]
          })));
    }));
    for (location in [
      'http://127.0.0.1',
      '//10.0.0.1',
      '//%63dn.example.com',
      '/next'
    ]) {
      var lookups = 0;
      sends = 0;
      await expectLater(
          pluginRequest(dio, plugin,
              {'url': 'https://cdn.example.com', 'responseType': 'base64'},
              hostLookup: (_) async => [
                    InternetAddress('8.8.8.8'),
                    if (++lookups > 1) InternetAddress('192.168.1.1')
                  ]),
          throwsFormatException,
          reason: location);
      expect(sends, 1);
      expect(lookups, location == '/next' ? 2 : 1);
    }
  });

  test(
      'invalid options and non-canonical or oversized Base64 never reach transport',
      () async {
    const url = 'https://cdn.example.com/x';
    for (final key in ['responseType', 'bodyEncoding']) {
      await expectLater(pluginRequest(dio, plugin, {'url': url, key: 'raw'}),
          throwsArgumentError);
    }
    for (final body in [
      'AA',
      'AA==\n',
      '-_8=',
      'AA%3D%3D',
      'AB==',
      {},
      base64Encode(Uint8List(2097153))
    ]) {
      await expectLater(
          pluginRequest(
              dio, plugin, {'url': url, 'method': 'POST', 'body': body},
              bodyEncoding: 'base64',
              hostLookup: (_) => fail('invalid body reached DNS')),
          throwsFormatException);
    }
  });

  test('Base64 response rejects the byte after 8 MiB', () async {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      handler.resolve(Response(
          requestOptions: request,
          statusCode: 200,
          data: ResponseBody(
              Stream.fromIterable([Uint8List(8388608), Uint8List(1)]), 200)));
    }));
    await expectLater(
        pluginRequest(dio, plugin, {'url': 'https://8.8.8.8/x'},
            responseType: 'base64'),
        throwsFormatException);
  });

  group('loopback transport', () {
    late String base;
    late List<HttpRequest> seen;
    setUp(() async {
      initCookieStorage();
      final a = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final b = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${a.port}';
      seen = [];
      for (final server in [a, b]) {
        addTearDown(() => server.close(force: true));
        server.listen((req) async {
          seen.add(req);
          final res = req.response;
          switch (req.uri.path) {
            case '/echo':
              res.headers.set('Set-Cookie', 'sid=fixture; HttpOnly');
              res.headers.set('Set-Cookie2', 'hidden=value');
              res.headers.set('X-Server', 'fixture');
              await res.addStream(req);
            case '/length':
              res.write(await req.fold<int>(0, (n, bytes) => n + bytes.length));
            case '/redirect':
              res.statusCode = 307;
              res.headers.set('location', 'http://127.0.0.1:${b.port}/partial');
            case '/loop':
              res.statusCode = 302;
              res.headers.set('location', '/loop');
            case '/challenge':
              res.headers.set('cf-mitigated', 'challenge');
              res.write('challenge');
            case '/partial':
              res.statusCode = 206;
              res.headers.set('Content-Range', 'bytes 2-4/100');
              res.add([2, 3, 4]);
            default:
              res.contentLength = 5;
              res.add([0, 1, 2, 3, 4]);
          }
          await res.close();
        });
      }
    });

    test(
        'protobuf bytes survive Base64 POST and response with cookie isolation',
        () async {
      final jar = PluginCookieJar();
      final response = await pluginRequest(
          dio,
          plugin,
          {
            'url': '$base/echo',
            'method': 'POST',
            'body': 'CgMAgP8=',
            'headers': {'Content-Type': 'application/x-protobuf'},
            'responseType': 'base64',
            'bodyEncoding': 'base64',
          },
          cookieJar: jar,
          allowLoopbackForTest: true);
      expect(base64Decode(response['body'] as String), [10, 3, 0, 128, 255]);
      expect(response['bodyEncoding'], 'base64');
      expect(response['byteLength'], 5);
      expect(response['headers'], containsPair('x-server', 'fixture'));
      expect(response['headers'], isNot(contains('set-cookie')));
      expect(response['headers'], isNot(contains('set-cookie2')));
      expect(seen.single.headers.value('user-agent'), startsWith('Mozilla/'));
      expect(seen.single.headers.value('accept'), contains('text/html'));
      await pluginRangeBytes(dio, plugin, '$base/partial',
          rangeHeader: 'bytes=2-4',
          maxBytes: 3,
          cookieJar: jar,
          allowLoopbackForTest: true);
      expect(seen.last.headers.value('cookie'), 'sid=fixture');
    });

    test('2 MiB binary POST is allowed with a text response', () async {
      final response = await pluginRequest(
          dio,
          plugin,
          {
            'url': '$base/length',
            'method': 'POST',
            'body': base64Encode(Uint8List(2097152))
          },
          bodyEncoding: 'base64',
          allowLoopbackForTest: true);
      expect(response['body'], '2097152');
      expect(response, isNot(contains('bodyEncoding')));
      expect(response, isNot(contains('byteLength')));
    });

    test(
        'cross-origin binary and Range hops strip credentials but retain the controlled range',
        () async {
      const headers = {
        'Authorization': 'fixture',
        'Cookie': 'key=value',
        'X-Api-Key': 'fixture'
      };
      dio.options.headers['X-Auth-Token'] = 'fixture';
      final response = await pluginRequest(
          dio, plugin, {'url': '$base/redirect', 'headers': headers},
          responseType: 'base64', allowLoopbackForTest: true);
      expect(response['body'], 'AgME');
      final part = await pluginRangeBytes(dio, plugin, '$base/redirect',
          headers: headers,
          rangeHeader: 'bytes=2-4',
          maxBytes: 3,
          allowLoopbackForTest: true);
      expect(seen.length, 4);
      for (final name in [...headers.keys, 'X-Auth-Token']) {
        expect(seen.first.headers.value(name), isNotNull);
        expect(seen[1].headers.value(name), isNull);
        expect(seen.last.headers.value(name), isNull);
      }
      expect(seen.last.headers.value('range'), 'bytes=2-4');
      expect(part.statusCode, 206);
      expect(part.bytes, [2, 3, 4]);
      expect(part.contentRange, 'bytes 2-4/100');
      expect(part.totalLength, 100);
      expect(part.rangeUnsupported, isFalse);
      expect(part.truncated, isFalse);
    });

    test('five redirects maximum and oversized 206 fails', () async {
      await expectLater(
          pluginRangeBytes(dio, plugin, '$base/loop',
              rangeHeader: 'bytes=2-4',
              maxBytes: 3,
              allowLoopbackForTest: true),
          throwsStateError);
      expect(seen.length, 6);
      await expectLater(
          pluginRangeBytes(dio, plugin, '$base/partial',
              rangeHeader: 'bytes=2-4',
              maxBytes: 2,
              allowLoopbackForTest: true),
          throwsFormatException);
    });

    test('ignored range returns only a complete bounded 200', () async {
      for (final limit in [4, 5]) {
        final result = await pluginRangeBytes(dio, plugin, '$base/full',
            rangeHeader: 'bytes=0-3',
            maxBytes: limit,
            allowLoopbackForTest: true);
        expect(result.statusCode, 200);
        expect(result.rangeUnsupported, isTrue);
        expect(result.truncated, limit == 4);
        expect(result.bytes, limit == 4 ? <int>[] : [0, 1, 2, 3, 4]);
        expect(result.totalLength, 5);
      }
    });

    test(
        'download rejects partial, challenge and oversized responses before writing',
        () async {
      final writes = <int>[];
      for (final path in ['partial', 'challenge', 'full']) {
        await expectLater(
            pluginStreamPublicBytes(dio, plugin, '$base/$path',
                allowLoopbackForTest: true,
                maxBytes: path == 'full' ? 4 : 16,
                onChunk: (bytes) async => writes.addAll(bytes)),
            path == 'full' ? throwsFormatException : throwsStateError);
        expect(writes, isEmpty, reason: path);
      }
    });
  });

  for (final knownSize in [true, false]) {
    test('oversized ignored range cancels open stream (known size $knownSize)',
        () async {
      final stream = StreamController<Uint8List>();
      addTearDown(stream.close);
      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        handler.resolve(Response(
            requestOptions: request,
            statusCode: 200,
            headers: Headers.fromMap({
              if (knownSize) 'content-length': ['2000000000']
            }),
            data: ResponseBody(stream.stream, 200)));
      }));
      if (!knownSize) {
        stream.add(Uint8List(2));
        stream.add(Uint8List(1));
      }
      final result = await pluginRangeBytes(dio, plugin, 'https://8.8.8.8/x',
          rangeHeader: 'bytes=0-1', maxBytes: 2);
      expect(result.truncated, isTrue);
      expect(result.rangeUnsupported, isTrue);
      expect(result.bytes, isEmpty);
      expect(stream.hasListener, isFalse);
    });
  }

  test(
      'download awaits each write and rejects overflow before forwarding the chunk',
      () async {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      handler.resolve(Response(
          requestOptions: request,
          statusCode: 200,
          data: ResponseBody(
              Stream.fromIterable([
                Uint8List.fromList([1, 2]),
                Uint8List.fromList([3])
              ]),
              200)));
    }));
    final chunks = <List<int>>[];
    Future<int> download(int maxBytes) =>
        pluginStreamPublicBytes(dio, plugin, 'https://8.8.8.8/x',
            maxBytes: maxBytes, onChunk: (chunk) async {
          await Future<void>.delayed(Duration.zero);
          chunks.add(chunk);
        });
    expect(await download(3), 3);
    expect(chunks, [
      [1, 2],
      [3]
    ]);
    chunks.clear();
    await expectLater(download(2), throwsFormatException);
    expect(chunks, [
      [1, 2]
    ]);
  });
}
