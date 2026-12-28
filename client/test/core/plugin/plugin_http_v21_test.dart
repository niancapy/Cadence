import 'dart:convert';
import 'dart:io';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'plugin_cookie_jar_test.dart' show initCookieStorage;

void main() {
  test(
      'shared browser headers, cookie persistence, redirects, challenge and POST',
      () async {
    initCookieStorage();
    final jar = PluginCookieJar();
    final a = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final b = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dio = Dio();
    addTearDown(() async {
      dio.close(force: true);
      resetPluginImageClient();
      await a.close(force: true);
      await b.close(force: true);
    });
    final base = 'http://127.0.0.1:${a.port}';
    final plugin = PluginManifest(
        id: 'p',
        name: 'test',
        version: '1',
        type: 'comic',
        repoUrl: 'r',
        baseUrl: base);
    final seen = <HttpRequest>[];
    for (final server in [a, b]) {
      server.listen((req) async {
        seen.add(req);
        final res = req.response;
        final data = await utf8.decoder.bind(req).join();
        switch (req.uri.path) {
          case '/start':
            res.headers.add('set-cookie', 'sid=x; HttpOnly');
          case '/redirect':
            res.statusCode = 307;
            res.headers.set('location', 'http://127.0.0.1:${b.port}/end');
          case '/gate':
            res.statusCode = 403;
            res.headers.set('cf-mitigated', 'challenge');
          case '/html':
            res.statusCode = 503;
            res.headers.contentType = ContentType.html;
            res.write('Just a moment');
          case '/plain':
            res.statusCode = 403;
            res.write('Just a moment');
          case '/login':
            res.statusCode = 401;
          case '/limited':
            res.statusCode = 429;
            res.headers.set('retry-after', '2');
          case '/private':
            res.headers.set('cache-control', 'private');
            res.write('ok');
          default:
            res.write(data.isEmpty ? 'ok' : data);
        }
        await res.close();
      });
    }
    Future<Map<String, Object?>> get(String path) => pluginRequest(
        dio,
        plugin,
        {
          'url': '$base/$path',
          'headers': {
            for (final name in ['Authorization', 'X-Api-Key', 'X-Auth-Token'])
              name: 'test'
          }
        },
        cookieJar: jar);
    expect((await get('start'))['headers'], isNot(contains('set-cookie')));
    expect(seen.last.headers.value('accept'), contains('text/html'));
    var private = false;
    expect(
        utf8.decode(await pluginImageBytes('$base/img', {},
            cookieJar: jar,
            repoUrl: 'r',
            pluginId: 'p',
            method: 'POST',
            body: 'payload',
            onUncacheable: () => private = true)),
        'payload');
    expect(private, isTrue);
    expect(seen.last.method, 'POST');
    expect(seen.last.headers.value('cookie'), 'sid=x');
    expect(seen.last.headers.value('accept'), contains('image/'));
    await get('redirect');
    for (final h in [
      'cookie',
      'authorization',
      'referer',
      'x-api-key',
      'x-auth-token'
    ]) {
      expect(seen.last.headers.value(h), isNull);
    }
    for (final req in seen) {
      expect(req.headers.value('user-agent'), startsWith('Mozilla'));
      expect(req.headers.value('accept-language'), 'zh-CN,zh;q=0.9,en;q=0.8');
    }
    expect((await get('gate'))['failure'], 'challengeRequired');
    expect((await get('html'))['failure'], 'challengeRequired');
    expect((await get('plain'))['failure'], 'http403');
    expect((await get('login'))['failure'], 'loginRequired');
    expect((await get('limited'))['failure'], 'rateLimited');
    await jar.saveSourceUserAgent('r', 'p', 'WebView');
    await get('start');
    expect(seen.last.headers.value('user-agent'), 'WebView');
    private = false;
    await pluginImageBytes('$base/private', {},
        userAgentOverride: 'Override', onUncacheable: () => private = true);
    expect(private, isTrue);
    expect(seen.last.headers.value('user-agent'), 'Override');
    await expectLater(
        pluginImageBytes('$base/img', {}, method: 'POST', body: '界' * 6000),
        throwsFormatException);
    await expectLater(
        pluginImageBytes('$base/redirect', {}, method: 'POST', body: 'x'),
        throwsFormatException);
    expect(seen.last.uri.path, '/redirect');
  });
}
