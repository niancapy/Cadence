import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/parser.dart' as html_parser;
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import '../comic/comic_models.dart' as comic;
import 'guoapp_isolate_engine.dart';
import 'guoapp_models.dart';
import 'guoapp_network_guard.dart';
import 'plugin_crypto.dart';
import 'plugin_html.dart';
import 'plugin_http.dart';
import 'plugin_models.dart';

class PluginCallError extends StateError {
  final PluginFailure failure;
  PluginCallError(this.failure, {String? legacyMethod})
      : super(legacyMethod == null ? failure.message : '$legacyMethod failed');
}

class PluginResultError extends FormatException {
  PluginResultError() : super(PluginFailure.decode.message);
}

class JsPluginRuntime {
  final Dio _dio;
  final bool _ownsDio;
  final SharedPreferencesAsync _storage;
  QuickJsRuntime2? _js;
  GuoappIsolateEngine? _guoappEngine;
  PluginHtml? _html;
  final bool Function()? isAuthorized;
  final GuoappHostLookup? _guoappHostLookup;
  final bool _allowGuoappLoopbackForTest;
  final Duration _guoappCallTimeout;
  PluginManifest? _manifest;
  final _calls = <Object, PluginCallError?>{};
  late List<String> _storageScope;

  PluginManifest? get manifest => _manifest;

  @visibleForTesting
  GuoappIsolateEngine? get debugGuoappEngine => _guoappEngine;

  JsPluginRuntime({
    Dio? dio,
    SharedPreferencesAsync? storage,
    this.isAuthorized,
    GuoappHostLookup? guoappHostLookup,
    @visibleForTesting bool allowGuoappLoopbackForTest = false,
    @visibleForTesting Duration guoappCallTimeout = const Duration(seconds: 30),
  })  : _storage = storage ?? SharedPreferencesAsync(),
        _ownsDio = dio == null,
        _guoappHostLookup = guoappHostLookup,
        _allowGuoappLoopbackForTest = allowGuoappLoopbackForTest,
        _guoappCallTimeout = guoappCallTimeout,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ));

  Future<PluginManifest> loadPluginScript(
    String jsCode, {
    String repoUrl = '',
    PluginManifest? registration,
    CancelToken? cancelToken,
  }) async {
    _closeScript();
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    if (registration != null &&
        !const ['video', 'comic'].contains(registration.type)) {
      throw const FormatException('Reserved extension type');
    }
    if (registration?.isGuoapp == true ||
        GuoappModuleBundle.isEncodedBundle(jsCode)) {
      return _loadGuoappBundle(
        jsCode,
        repoUrl: repoUrl,
        registration: registration,
        cancelToken: cancelToken,
      );
    }
    final js = QuickJsRuntime2(
      memoryLimit: 64 * 1024 * 1024,
      // The engine's default logger prints arbitrary plugin data, including URLs.
      hostPromiseRejectionHandler: (error) =>
          developer.log('Plugin promise rejected (${error.runtimeType})'),
    );
    _js = js;
    // QuickJS posts both evaluation and async bridge completions to this port.
    js.port.listen((_) => js.executePendingJob());
    try {
      js.onMessage('cadence_host', (args) {
        unawaited(_reply(js, args));
      });
      _evaluate(_sdk);
      final raw = _evaluate('''
        $jsCode
        JSON.stringify(globalThis.manifest);
      ''');
      final data = jsonDecode(raw.stringResult);
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Invalid plugin manifest');
      }
      final declared = PluginManifest.validated(data,
          repoUrl: registration?.repoUrl ?? repoUrl);
      if (!const ['video', 'comic'].contains(declared.type)) {
        throw const FormatException('Reserved extension type');
      }
      if (registration != null &&
          (declared.schemaVersion != registration.schemaVersion ||
              declared.id != registration.id ||
              declared.name != registration.name ||
              declared.version != registration.version ||
              (declared.schemaVersion == 2 &&
                  declared.nsfw != registration.nsfw) ||
              declared.type != registration.type)) {
        throw const FormatException('Plugin manifest differs from index');
      }
      final capabilities = {
        ...declared.capabilities,
        ...?registration?.capabilities
      };
      const methods = {
        'popular': 'getPopular',
        'latest': 'getLatest',
        'search': 'search',
        'detail': 'getDetail',
        'pages': 'getChapterPages',
        'streams': 'getStream'
      };
      for (final capability in capabilities) {
        final method = methods[capability]!;
        final fallback = capability == 'streams'
            ? "&& typeof globalThis.getPlayUrl !== 'function'"
            : '';
        _evaluate(
            "if (typeof globalThis.$method !== 'function' $fallback) throw Error('Missing plugin export')");
      }
      _html = PluginHtml();
      // Standalone callers have no trusted registration and cannot share its keys.
      _storageScope = registration == null
          ? ['standalone', repoUrl, declared.id]
          : [registration.repoUrl, registration.id];
      return _manifest = registration ?? declared;
    } finally {
      if (_manifest == null) _closeScript();
    }
  }

  Future<PluginManifest> _loadGuoappBundle(
    String encodedBundle, {
    required String repoUrl,
    PluginManifest? registration,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final bundle = GuoappModuleBundle.decode(encodedBundle);
    final effectiveRepoUrl = registration?.repoUrl ?? repoUrl;
    final declared = bundle.manifest.toPluginManifest(
      repoUrl: effectiveRepoUrl,
      mainJsSha256: bundle.mainJsSha256,
    );
    if (registration != null) {
      if (!registration.isGuoapp ||
          registration.type != 'video' ||
          registration.schemaVersion != 2 ||
          declared.id != registration.id ||
          declared.version != registration.version ||
          declared.nsfw != registration.nsfw ||
          (declared.name != registration.name &&
              bundle.manifest.name != registration.name) ||
          (registration.sha256.isNotEmpty &&
              registration.sha256 != bundle.mainJsSha256)) {
        throw const FormatException('Plugin manifest differs from index');
      }
    }
    final effectiveManifest = registration ?? declared;
    final engine = GuoappIsolateEngine(
      dio: _dio,
      storage: _storage,
      registration: effectiveManifest,
      bundle: bundle,
      isAuthorized: isAuthorized,
      hostLookup: _guoappHostLookup,
      isStandalone: registration == null,
      // Forwarded strictly from test-only constructors (safe production defaults).
      // ignore: invalid_use_of_visible_for_testing_member
      allowLoopbackForTest: _allowGuoappLoopbackForTest,
      // ignore: invalid_use_of_visible_for_testing_member
      callTimeout: _guoappCallTimeout,
    );
    try {
      await engine.verifyExports(cancelToken: cancelToken);
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      _guoappEngine = engine;
      _manifest = effectiveManifest;
      return effectiveManifest;
    } catch (_) {
      engine.dispose();
      rethrow;
    }
  }

  JsEvalResult _evaluate(String code) {
    final result = _js!.evaluate(code);
    if (result.isError) {
      throw const FormatException('Plugin script evaluation failed');
    }
    return result;
  }

  // A late response after switching plugins must never enter the new context.
  Future<void> _reply(QuickJsRuntime2 js, Map<String, dynamic> args) async {
    final method = args['method'] as String;
    final id = args['id'] as int;
    // The bridge has request IDs but no caller ID. Never guess across overlapping calls.
    final call = _calls.length == 1 ? _calls.keys.single : null;
    void record(PluginFailure? failure) {
      if (_js != js || !_calls.containsKey(call)) return;
      _calls[call!] = failure == null
          ? null
          : PluginCallError(failure,
              legacyMethod: _v2 || _manifest?.type == 'comic' ? null : method);
    }

    String reply;
    try {
      if (_js != js || _manifest == null || isAuthorized?.call() == false) {
        throw StateError('Plugin not loaded');
      }
      final value = await _handle(method, args['params'],
          cancelToken: call is CancelToken ? call : null);
      if (isAuthorized?.call() == false) throw StateError('Plugin revoked');
      if (method == 'http.request') {
        record(PluginFailure.httpStatus((value as Map)['status'] as int?));
      }
      reply = jsonEncode({'value': value});
    } on Exception catch (error) {
      record(switch (method) {
        'http.request' => PluginFailure.httpError(error),
        'html.query' || 'html.xpath' => PluginFailure.selector,
        _ => PluginFailure.script,
      });
      reply = jsonEncode({'error': '$method failed (${error.runtimeType})'});
    } on TypeError {
      reply = jsonEncode({'error': 'Invalid $method parameters'});
    } on ArgumentError {
      reply = jsonEncode({'error': 'Invalid $method arguments'});
    } on StateError {
      reply = jsonEncode({'error': '$method failed (StateError)'});
    }
    if (_js == js) _evaluate('__reply($id, $reply)');
  }

  Future<Object> _handle(String method, Map<String, dynamic> params,
      {CancelToken? cancelToken}) async {
    switch (method) {
      case 'http.request':
        return pluginRequest(_dio, _manifest!, params,
            cancelToken: cancelToken);
      case 'html.parse':
        return _html!.parse(params);
      case 'html.query':
        return _html!.query(params);
      case 'html.xpath':
        final doc = html_parser.parse(params['html'] as String);
        final result = HtmlXPath.node(doc).query(params['expr'] as String);
        return result.attrs.map((e) => e ?? '').toList();
      case 'crypto.sha1':
      case 'crypto.hmacSha1':
      case 'crypto.hexEncode':
      case 'crypto.hexDecode':
      case 'crypto.xorBytes':
      case 'crypto.gunzip':
        return pluginCrypto(method, params);
      case 'crypto.aesEncrypt':
      case 'crypto.aesDecrypt':
      case 'crypto.pbkdf2':
        return Isolate.run(() => pluginCrypto(method, params));
      case 'crypto.md5':
        return md5.convert(utf8.encode(params['text'] as String)).toString();
      case 'crypto.sha256':
        return sha256.convert(utf8.encode(params['text'] as String)).toString();
      case 'crypto.hmacSha256':
        return Hmac(sha256, utf8.encode(params['key'] as String))
            .convert(utf8.encode(params['text'] as String))
            .toString();
      case 'crypto.base64UrlEncode':
        return base64Url
            .encode(utf8.encode(params['text'] as String))
            .replaceAll('=', '');
      case 'crypto.base64UrlDecode':
        return utf8.decode(
            base64Url.decode(base64Url.normalize(params['text'] as String)));
      case 'crypto.base64Decode':
        return utf8.decode(base64Decode(params['text'] as String));
      case 'crypto.base64Encode':
        return base64Encode(utf8.encode(params['text'] as String));
      case 'storage.remove':
      case 'storage.get':
      case 'storage.set':
        final key = jsonEncode([..._storageScope, params['key'] as String]);
        if (method == 'storage.get') return await _storage.getString(key) ?? '';
        if (method == 'storage.remove') {
          await _storage.remove(key);
        } else {
          await _storage.setString(key, params['value'] as String);
        }
        return 'ok';
      default:
        throw UnsupportedError('Unknown SDK method');
    }
  }

  bool get _v2 => _manifest?.schemaVersion == 2;

  Future<List<MediaSearchItem>> search(String keyword,
          {int page = 1, CancelToken? cancelToken}) async =>
      (await searchPage(keyword, page: page, cancelToken: cancelToken)).items;

  Future<MediaPageResult> searchPage(String keyword,
      {int page = 1,
      Map<String, Object?> filters = const {},
      CancelToken? cancelToken}) {
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      return guoapp.searchPage(keyword, page: page, cancelToken: cancelToken);
    }
    return _page('search', page, [keyword, page, if (_v2) filters],
        cancelToken: cancelToken);
  }

  Future<MediaPageResult> getPopular(
      {int page = 1, CancelToken? cancelToken}) {
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      return guoapp.getPopular(page: page, cancelToken: cancelToken);
    }
    return _page('getPopular', page, [page], cancelToken: cancelToken);
  }

  Future<MediaPageResult> getLatest({int page = 1, CancelToken? cancelToken}) {
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      return guoapp.getLatest(page: page, cancelToken: cancelToken);
    }
    return _page('getLatest', page, [page], cancelToken: cancelToken);
  }

  Future<MediaPageResult> _page(
      String method, int page, List<Object> args,
      {CancelToken? cancelToken}) async {
    if (page < 1) throw const FormatException('Invalid page');
    if ((method == 'getPopular' && _manifest?.supportsPopular != true) ||
        (method == 'getLatest' && _manifest?.supportsLatest != true)) {
      throw StateError('Undeclared plugin capability');
    }
    return _call(method, args, (data) {
      final legacy = !_v2 && data is List;
      if (!legacy && data is! Map) {
        throw const FormatException('Invalid media page');
      }
      final rows = legacy ? data : data['items'] as List;
      final items = <MediaSearchItem>[];
      for (final row in rows) {
        final hit = MediaSearchItem.fromJson(row);
        if (_v2) {
          comic.comicId(row['mediaId']);
        } else if (_manifest?.type == 'comic') {
          logicalComicId(hit.mediaId);
        }
        items.add(hit);
      }
      return MediaPageResult(
          items: items,
          hasNextPage: legacy ? false : data['hasNextPage'] as bool);
    }, cancelToken: cancelToken);
  }

  Future<ComicDetail> getComicDetail(String comicId) async {
    if (_manifest?.type != 'comic') throw StateError('Expected comic plugin');
    return _call(
        'getDetail', [_v2 ? comic.comicId(comicId) : logicalComicId(comicId)],
        (data) {
      final detail = ComicDetail.fromJson(data);
      if (_v2) {
        for (final chapter in detail.chapters) {
          comic.comicId(chapter.chapterId);
        }
      }
      return detail;
    });
  }

  Future<List<ComicPage>> getChapterPages(String comicId, String chapterId,
      {CancelToken? cancelToken}) async {
    final plugin = _manifest;
    if (plugin == null || plugin.type != 'comic') {
      throw StateError('Expected comic plugin');
    }
    final validate = _v2 ? comic.comicId : logicalComicId;
    final ids = [validate(comicId), validate(chapterId)];
    // A one-argument SDK export uses a globally unique chapter ID.
    final chapterOnly = !_v2 &&
        _evaluate('globalThis.getChapterPages.length').stringResult == '1';
    return _call('getChapterPages', chapterOnly ? [chapterId] : ids,
        (data) => ComicPage.parsePages(data, pluginId: plugin.id),
        cancelToken: cancelToken);
  }

  Future<MediaDetail> getDetail(String mediaId,
      {CancelToken? cancelToken}) async {
    if (_manifest?.type == 'comic') throw StateError('Expected video plugin');
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      return guoapp.getDetail(mediaId, cancelToken: cancelToken);
    }
    return _call('getDetail', [_v2 ? comic.comicId(mediaId) : mediaId], (data) {
      final detail = MediaDetail.fromJson(data);
      if (_v2) {
        for (final line in detail.lines) {
          for (final episode in line.episodes) {
            comic.comicId(episode.epId);
          }
        }
      }
      return detail;
    }, cancelToken: cancelToken);
  }

  Future<PlayStreamSource> getStream(String mediaId, String epId,
          {CancelToken? cancelToken}) =>
      getPlayUrl(epId, mediaId: mediaId, cancelToken: cancelToken);

  Future<PlayStreamSource> getPlayUrl(String epId,
      {String? mediaId, CancelToken? cancelToken}) async {
    if (_manifest?.type == 'comic') throw StateError('Expected video plugin');
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      if (mediaId == null || mediaId.isEmpty) {
        throw const FormatException('Missing mediaId for guoapp stream');
      }
      return guoapp.getStream(mediaId, epId, cancelToken: cancelToken);
    }
    if (_v2) {
      comic.comicId(epId);
      if (mediaId != null) comic.comicId(mediaId);
    }
    if (_manifest != null &&
        _evaluate("typeof globalThis.getStream").stringResult == 'function') {
      return _call('getStream', [comic.comicId(mediaId), epId],
          (data) => PlayStreamSource.fromJson(data),
          cancelToken: cancelToken);
    }
    return _call('getPlayUrl', [logicalEpisodeId(epId)],
        (data) => PlayStreamSource.fromJson(data),
        cancelToken: cancelToken);
  }

  Future<T> _call<T>(
      String method, List<Object> args, T Function(dynamic) parse,
      {CancelToken? cancelToken}) async {
    if (_manifest == null ||
        isAuthorized?.call() == false ||
        cancelToken?.isCancelled == true) {
      throw StateError('Plugin not loaded');
    }
    final context = _js;
    final call = cancelToken ?? Object();
    _calls[call] = null;
    try {
      // Rejections may contain arbitrary JS values. Only serialized results cross the bridge.
      final result = _evaluate('''
        (async () => {
          try { return JSON.stringify(await globalThis.$method(...${jsonEncode(args)})); }
          catch { return false; }
        })()
      ''');
      final evalFuture =
          (result.rawResult as Future).timeout(const Duration(seconds: 30));
      final dynamic raw;
      if (cancelToken == null) {
        raw = await evalFuture;
      } else {
        unawaited(evalFuture.then<void>((_) {}, onError: (_, __) {}));
        raw = await Future.any<dynamic>([
          evalFuture,
          cancelToken.whenCancel.then<dynamic>((_) {
            throw StateError('Plugin call cancelled');
          }),
        ]);
      }
      if (_js != context ||
          isAuthorized?.call() == false ||
          cancelToken?.isCancelled == true) {
        throw StateError('Plugin revoked');
      }
      if (raw == false) {
        throw _calls[call] ?? PluginCallError(PluginFailure.script);
      }
      return parse(jsonDecode(raw as String));
    } on TypeError {
      throw PluginResultError();
    } on FormatException {
      // Parser diagnostics can include source bytes or signed image URLs.
      throw PluginResultError();
    } on JSError {
      throw PluginCallError(PluginFailure.script);
    } finally {
      _calls.remove(call);
    }
  }

  void _closeScript() {
    final guoapp = _guoappEngine;
    if (guoapp != null) {
      _guoappEngine = null;
      _manifest = null;
      guoapp.dispose();
    }
    final js = _js;
    if (js == null) return;
    _manifest = null;
    _html = null;
    _js = null;
    JavascriptRuntime.channelFunctionsRegistered
        .remove(js.getEngineInstanceId());
    js.dispose();
  }

  void dispose() {
    _closeScript();
    if (_ownsDio) _dio.close(force: true);
  }
}

const _sdk = r'''
  ((send) => {
    delete globalThis.sendMessage;
    // QuickJS declares these as non-configurable globals.
    globalThis.console = undefined;
    globalThis.setTimeout = undefined;
    let id = 0;
    const pending = new Map();
    const stringify = JSON.stringify;
    Object.defineProperty(globalThis, '__reply', {value: (key, result) => {
      if (!pending.has(key)) return;
      const {resolve, reject} = pending.get(key);
      pending.delete(key);
      if (result.error) reject(new Error(result.error));
      else resolve(result.value);
    }});
    function call(method, params) {
      return new Promise((resolve, reject) => {
        pending.set(++id, {resolve, reject});
        send('cadence_host', stringify({id, method, params}));
      });
    }
    // Keep queued data inside the QuickJS heap limit. Only one request crosses at a time.
    let cryptoReady;
    async function cryptoCall(method, params) {
      const previous = cryptoReady;
      let release;
      cryptoReady = new Promise(resolve => { release = resolve; });
      await previous;
      try {
        return await call(method, params);
      } finally {
        release();
      }
    }
    function selectors(doc, node) {
      const query = (css, options) => call('html.query', {doc, node, css, ...options});
      function element(e) {
        const key = name => String(name).toLowerCase();
        return {
          ...selectors(doc, e.node),
          tag: e.tag, text: () => e.text, ownText: () => e.own,
          html: () => e.html, outerHtml: () => e.outer, data: () => e.data,
          attr: name => Object.hasOwn(e.attrs,key(name)) ? e.attrs[key(name)] : '',
          hasAttr: name => Object.hasOwn(e.attrs,key(name)),
          absUrl: name => Object.hasOwn(e.urls,key(name)) ? e.urls[key(name)] : ''
        };
      }
      return {
        select: async css => (await query(css)).map(element),
        selectFirst: async css => {
          const [e] = await query(css,{first:true});
          return e ? element(e) : null;
        },
        extract: (css, fields) => query(css,{fields})
      };
    }
    globalThis.sdk = {
      http: {
        request: opts => call('http.request', opts),
        get: (url, headers = {}) => call('http.request', {url, method: 'GET', headers}),
        post: (url, body, headers = {}) => call('http.request', {url, method: 'POST', body, headers})
      },
      html: {
        xpath: (html, expr) => call('html.xpath', {html, expr}),
        parse: async (html, baseUrl) => selectors(await call('html.parse',{html,baseUrl}))
      },
      crypto: {
        sha1: text => cryptoCall('crypto.sha1', {text}),
        hmacSha1: (key,text) => cryptoCall('crypto.hmacSha1', {key,text}),
        hexEncode: text => cryptoCall('crypto.hexEncode', {text}),
        hexDecode: hex => cryptoCall('crypto.hexDecode', {hex}),
        aesEncrypt: opts => cryptoCall('crypto.aesEncrypt', {...opts}),
        aesDecrypt: opts => cryptoCall('crypto.aesDecrypt', {...opts}),
        pbkdf2: opts => cryptoCall('crypto.pbkdf2', {...opts}),
        xorBytes: opts => cryptoCall('crypto.xorBytes', {...opts}),
        gunzip: opts => cryptoCall('crypto.gunzip', {...opts}),
        sha256: text => call('crypto.sha256', {text}),
        hmacSha256: (key,text) => call('crypto.hmacSha256', {key,text}),
        base64UrlEncode: text => call('crypto.base64UrlEncode', {text}),
        base64UrlDecode: text => call('crypto.base64UrlDecode', {text}),
        md5: text => call('crypto.md5', {text}),
        base64Encode: text => call('crypto.base64Encode', {text}),
        base64Decode: text => call('crypto.base64Decode', {text})
      },
      storage: {
        remove: key => call('storage.remove', {key}),
        get: key => call('storage.get', {key}),
        set: (key, value) => call('storage.set', {key, value})
      }
    };
    globalThis.cadence = {
      ...sdk,
      http: {
        request: sdk.http.request,
        get: (url, options) => call('http.request', {...options,url,method:'GET'}),
        post(url, body, options) {
          // Legacy options envelopes must contain an explicit payload and only option keys.
          if (arguments.length === 2 && body && Object.hasOwn(body,'body') && Object.keys(body).length > 1 &&
              Object.keys(body).every(k => ['body','headers','query','timeoutMs','followRedirects'].includes(k))) {
            options = body;
            body = options.body;
          }
          return call('http.request', {...options,url,body,method:'POST'});
        }
      }
    };
  })(sendMessage);
''';
