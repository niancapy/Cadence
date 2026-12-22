import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import 'plugin_models.dart';

class JsPluginRuntime {
  final Dio _dio;
  final bool _ownsDio;
  final SharedPreferencesAsync _storage;
  QuickJsRuntime2? _js;
  PluginManifest? _manifest;
  late List<String> _storageScope;

  PluginManifest? get manifest => _manifest;

  JsPluginRuntime({Dio? dio, SharedPreferencesAsync? storage})
      : _storage = storage ?? SharedPreferencesAsync(),
        _ownsDio = dio == null,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ));

  Future<PluginManifest> loadPluginScript(String jsCode,
      {String repoUrl = '', PluginManifest? registration}) async {
    _closeScript();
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
      if (registration != null &&
          (declared.id != registration.id ||
              declared.name != registration.name ||
              declared.version != registration.version ||
              declared.type != registration.type)) {
        throw const FormatException('Plugin manifest differs from index');
      }
      final resolver =
          declared.type == 'comic' ? 'getChapterPages' : 'getPlayUrl';
      _evaluate('''
        if (typeof globalThis.search !== 'function' ||
            typeof globalThis.getDetail !== 'function' ||
            typeof globalThis.$resolver !== 'function') throw Error('Missing plugin exports');
      ''');
      // Standalone callers have no trusted registration and cannot share its keys.
      _storageScope = registration == null
          ? ['standalone', repoUrl, declared.id]
          : [registration.repoUrl, registration.id];
      return _manifest = registration ?? declared;
    } finally {
      if (_manifest == null) _closeScript();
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
    String reply;
    try {
      if (_js != js || _manifest == null) throw StateError('Plugin not loaded');
      final value = await _handle(method, args['params']);
      reply = jsonEncode({'value': value});
    } on Exception catch (error) {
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

  Future<Object> _handle(String method, Map<String, dynamic> params) async {
    switch (method) {
      case 'http.request':
        final url = pluginHttpUri(params['url']);
        final resp = await _dio.request<String>(
          url.toString(),
          data: params['body'],
          queryParameters: params['query'] as Map<String, dynamic>?,
          options: Options(
            method: (params['method'] as String? ?? 'GET').toUpperCase(),
            headers: pluginHeaders(params['headers']),
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        return {
          'status': resp.statusCode,
          'body': resp.data ?? '',
          'headers': resp.headers.map.map((k, v) => MapEntry(k, v.join(','))),
        };
      case 'html.xpath':
        final doc = html_parser.parse(params['html'] as String);
        final result = HtmlXPath.node(doc).query(params['expr'] as String);
        return result.attrs.map((e) => e ?? '').toList();
      case 'crypto.md5':
        return md5.convert(utf8.encode(params['text'] as String)).toString();
      case 'crypto.base64Encode':
        return base64Encode(utf8.encode(params['text'] as String));
      case 'crypto.base64Decode':
        return utf8.decode(base64Decode(params['text'] as String));
      case 'storage.get':
      case 'storage.set':
        final key = jsonEncode([..._storageScope, params['key'] as String]);
        if (method == 'storage.get') return await _storage.getString(key) ?? '';
        await _storage.setString(key, params['value'] as String);
        return 'ok';
      default:
        throw UnsupportedError('Unknown SDK method');
    }
  }

  Future<List<MediaSearchItem>> search(String keyword, {int page = 1}) async {
    final comic = _manifest?.type == 'comic';
    if (comic && page < 1) throw const FormatException('Invalid search page');
    return _call('search', [keyword, page], (data) {
      return (data as List).map((item) {
        final hit = MediaSearchItem.fromJson(item);
        if (comic) logicalComicId(hit.mediaId);
        return hit;
      }).toList();
    });
  }

  Future<ComicDetail> getComicDetail(String comicId) async {
    if (_manifest?.type != 'comic') throw StateError('Expected comic plugin');
    return _call('getDetail', [logicalComicId(comicId)],
        (data) => ComicDetail.fromJson(data));
  }

  Future<List<ComicPage>> getChapterPages(
      String comicId, String chapterId) async {
    final plugin = _manifest;
    if (plugin == null || plugin.type != 'comic') {
      throw StateError('Expected comic plugin');
    }
    final ids = [logicalComicId(comicId), logicalComicId(chapterId)];
    // A one-argument SDK export uses a globally unique chapter ID.
    final chapterOnly =
        _evaluate('globalThis.getChapterPages.length').stringResult == '1';
    return _call('getChapterPages', chapterOnly ? [chapterId] : ids,
        (data) => ComicPage.parsePages(data, pluginId: plugin.id));
  }

  Future<MediaDetail> getDetail(String mediaId) async {
    if (_manifest?.type == 'comic') throw StateError('Expected video plugin');
    return _call('getDetail', [mediaId], (data) => MediaDetail.fromJson(data));
  }

  Future<PlayStreamSource> getPlayUrl(String epId) async {
    if (_manifest?.type == 'comic') throw StateError('Expected video plugin');
    return _call('getPlayUrl', [logicalEpisodeId(epId)],
        (data) => PlayStreamSource.fromJson(data));
  }

  Future<T> _call<T>(
      String method, List<Object> args, T Function(dynamic) parse) async {
    if (_manifest == null) throw StateError('Plugin not loaded');
    final result = _evaluate('''
      (async () => JSON.stringify(await globalThis.$method(...${jsonEncode(args)})))()
    ''');
    try {
      final raw = await (result.rawResult as Future)
          .timeout(const Duration(seconds: 30));
      return parse(jsonDecode(raw as String));
    } on TypeError {
      throw FormatException('Invalid $method result');
    } on FormatException catch (error) {
      // Parser diagnostics can include source bytes or signed image URLs.
      if (_manifest?.type == 'comic' && error.source != null) {
        throw FormatException('Invalid $method result');
      }
      rethrow;
    } on JSError catch (error) {
      if (_manifest?.type == 'comic') throw StateError('$method failed');
      throw StateError('$method failed: ${error.message}');
    }
  }

  void _closeScript() {
    final js = _js;
    if (js == null) return;
    _manifest = null;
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
    delete globalThis.console;
    delete globalThis.setTimeout;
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
    globalThis.sdk = {
      http: {
        request: opts => call('http.request', opts),
        get: (url, headers = {}) => call('http.request', {url, method: 'GET', headers}),
        post: (url, body, headers = {}) => call('http.request', {url, method: 'POST', body, headers})
      },
      html: {xpath: (html, expr) => call('html.xpath', {html, expr})},
      crypto: {
        md5: text => call('crypto.md5', {text}),
        base64Encode: text => call('crypto.base64Encode', {text}),
        base64Decode: text => call('crypto.base64Decode', {text})
      },
      storage: {
        get: key => call('storage.get', {key}),
        set: (key, value) => call('storage.set', {key, value})
      }
    };
  })(sendMessage);
''';
