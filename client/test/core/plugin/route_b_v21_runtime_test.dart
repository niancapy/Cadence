import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/platform/site_webview_bridge.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/plugin/plugin_rate_limiter.dart';
import 'package:dio/dio.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'extension_spec_v2_runtime_test.dart' show manifest, source;
import 'test_runtime.dart';

class _Limits extends PluginHostRateLimiter {
  final configured = <(String, String), (int, int)>{};
  @override
  void configure(String sourceScope, String host, int permits, int periodMs) {
    configured[(sourceScope, host)] = (permits, periodMs);
    super.configure(sourceScope, host, permits, periodMs);
  }
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'v21_runtime'));
  late JsPluginRuntime runtime;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    runtime = JsPluginRuntime(storage: MemoryStorage());
  });
  tearDown(() => runtime.dispose());
  Future<PluginManifest> load(String extra) {
    const meta = {
      ...manifest,
      'mirrors': ['https://mirror.test']
    };
    return runtime.loadPluginScript('''
      globalThis.manifest = ${jsonEncode(meta)};
      $source
      $extra
    ''');
  }

  test('v2.1 source images use partition cookies and browser UA', () async {
    final service = PluginRepositoryService(storage: MemoryStorage());
    addTearDown(service.dispose);
    final plugin = PluginManifest.validated(manifest,
        repoUrl: 'https://repo.test/index.json');
    final uri = Uri.parse('https://demo.test/image');
    await service.cookieJar.saveFromResponseHeaders(
        plugin.repoUrl, plugin.id, uri, ['sid=demo; Secure; HttpOnly']);
    await service.cookieJar
        .saveSourceUserAgent(plugin.repoUrl, plugin.id, 'Browser/1');
    final dio = Dio();
    resetPluginImageClient(dio);
    addTearDown(() => resetPluginImageClient());
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.headers['cookie'], 'sid=demo');
      expect(options.headers['user-agent'], 'Browser/1');
      handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody.fromBytes([1, 2], 200)));
    }));
    expect(await service.loadSourceImage(plugin, uri.toString(), {}), [1, 2]);
  });

  test('v2.1 WebView accepts only source origins and returns status', () async {
    final calls = <String>[];
    final storage = MemoryStorage();
    final service = PluginRepositoryService(
        storage: storage,
        siteWebViewBridge: SiteWebViewBridge(delegate: (method, args) async {
          calls.add(method);
          return {'status': 'completed', 'cookies': 'private'};
        }));
    addTearDown(service.dispose);
    final plugin = PluginManifest.validated(manifest,
        repoUrl: 'https://repo.test/index.json');
    for (final url in [
      'http://demo.test',
      'https://other.test',
      'https://demo.test@other.test'
    ]) {
      await expectLater(
          service.openSourceInWebView(plugin, url: url), throwsFormatException);
    }
    expect((await service.openSourceInWebView(plugin)).status,
        SiteWebViewStatus.completed);
    expect(storage.values, isEmpty);
    await service.clearSourceCookies(plugin);
    expect(calls, ['openSiteSession', 'clearSiteWebViewCookies']);
  });

  test('v2.1 scopes limits and preserves overlapping HTTP failures', () async {
    runtime.dispose();
    final limits = _Limits();
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final code = int.parse(options.uri.pathSegments.single);
      handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          statusCode: code,
          headers: Headers.fromMap({
            if (code == 403) 'cf-mitigated': ['challenge']
          }),
          data: ResponseBody.fromBytes([], code)));
    }));
    runtime = JsPluginRuntime(
        storage: MemoryStorage(), dio: dio, rateLimiter: limits);
    final meta = {
      ...manifest,
      'rateLimit': {
        'permits': 5,
        'periodMs': 1000,
        'hosts': {
          'cdn.test': {'permits': 3, 'periodMs': 2000}
        }
      }
    };
    final plugin = await runtime.loadPluginScript('''
      globalThis.manifest=${jsonEncode(meta)};
      $source
      globalThis.search=async code=>{
        await cadence.http.setRateLimit({host:'image.test',permits:2,periodMs:500});
        await cadence.http.get('https://demo.test/'+code);
        throw Error('private');
      };
    ''');
    final scope = jsonEncode([plugin.repoUrl, plugin.id]);
    expect(limits.configured[(scope, 'demo.test')], (5, 1000));
    expect(limits.configured[(scope, 'cdn.test')], (3, 2000));
    await Future.wait({
      403: PluginFailure.challengeRequired,
      404: PluginFailure.http404
    }.entries.map((entry) => expectLater(
        runtime.search(entry.key.toString()),
        throwsA(isA<PluginCallError>()
            .having((e) => e.failure, 'failure', entry.value)))));
    expect(limits.configured[(scope, 'image.test')], (2, 500));
  });

  test('v2.1 structured failures survive overlapping calls', () async {
    await load('''
      globalThis.search = async code => {
        await cadence.crypto.sha256(code);
        cadence.error(code, 'private');
      };
    ''');
    await Future.wait(PluginFailureCode.values.map((code) => expectLater(
        runtime.search(code.name),
        throwsA(isA<PluginCallError>()
            .having((e) => e.failure.name, 'failure', code.name)))));
  });
  test('v2.1 mirror allowlist and resolved pages', () async {
    final lazyMeta = {
      ...manifest,
      'capabilities': ['search', 'detail', 'pages', 'lazyPages'],
      'mirrors': ['https://mirror.test']
    };
    await expectLater(
      runtime.loadPluginScript('''
        globalThis.manifest = ${jsonEncode(lazyMeta)};
        $source
      '''),
      throwsFormatException,
    );
    final plugin = await runtime.loadPluginScript('''
      globalThis.manifest = ${jsonEncode(lazyMeta)};
      $source
      globalThis.resolvePageUrl = async (book, chapter, token) => {
        if (token === 'bad') return {url: 'file:///bad'};
        if (token === 'lazy') return {lazy: true, pageToken: token};
        await cadence.prefs.set('_mirror', token);
        if ((await cadence.prefs.getAll())._mirror !== await cadence.prefs.get('_mirror')) {
          throw Error('Mirror mismatch');
        }
        return {url: cadence.source.baseUrl + '/' + book + '/' + chapter};
      };
    ''');
    Future<ComicPage> resolve(String token) =>
        runtime.resolvePageUrl(plugin, 'book', 'ch', token);
    expect((await resolve('https://mirror.test')).url,
        'https://mirror.test/book/ch');
    await expectLater(
        resolve('https://evil.test'), throwsA(isA<PluginCallError>()));
    await expectLater(resolve('lazy'), throwsA(isA<PluginResultError>()));
    await expectLater(resolve('bad'), throwsA(isA<PluginResultError>()));
  });
  test('v2.1 crypto bridges', () async {
    final key = (await Process.run('node', [
      '-e',
      "console.log(require('crypto').generateKeyPairSync('rsa',{modulusLength:1024}).publicKey.export({type:'spki',format:'der'}).toString('base64'))"
    ]))
        .stdout
        .toString()
        .trim();
    await load('''
      globalThis.search = async () => {
        const digest = await cadence.crypto.sha512('abc');
        const mac = await sdk.crypto.hmacSha512('abc', 'key');
        const encrypted = await cadence.crypto.rsaEncrypt({
          publicKeyBase64: '$key', padding: 'pkcs1', plaintext: 'abc'
        });
        return {
          items: [{mediaId: 'ok', title: digest, remark: mac + ':' + encrypted}],
          hasNextPage: false
        };
      };
    ''');
    final hit = (await runtime.search('q')).single;
    expect(hit.title, sha512.convert(utf8.encode('abc')).toString());
    expect(
        hit.remark.split(':').first,
        Hmac(sha512, utf8.encode('key'))
            .convert(utf8.encode('abc'))
            .toString());
    expect(base64Decode(hit.remark.split(':').last), hasLength(128));
  });
}
