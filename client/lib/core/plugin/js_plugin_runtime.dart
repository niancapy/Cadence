import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import 'plugin_models.dart';

class JsPluginRuntime {
  final Dio _dio;
  late final JavascriptRuntime _js;
  PluginManifest? _manifest;

  PluginManifest? get manifest => _manifest;

  JsPluginRuntime({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              responseType: ResponseType.plain,
            )) {
    _js = getJavascriptRuntime(xhr: false);
    _injectHostSdk();
  }

  void _injectHostSdk() {
    _js.onMessage('cadence_host', (dynamic rawArgs) async {
      final args = rawArgs is String
          ? jsonDecode(rawArgs) as Map<String, dynamic>
          : Map<String, dynamic>.from(rawArgs as Map);
      final method = args['method'] as String;
      final params = (args['params'] as Map?)?.cast<String, dynamic>() ?? {};

      switch (method) {
        case 'http.request':
          return jsonEncode(await _handleHttp(params));
        case 'html.xpath':
          return jsonEncode(_handleXPath(params));
        case 'crypto.md5':
          final input = params['text']?.toString() ?? '';
          return md5.convert(utf8.encode(input)).toString();
        case 'crypto.base64Encode':
          return base64Encode(utf8.encode(params['text']?.toString() ?? ''));
        case 'crypto.base64Decode':
          return utf8.decode(base64Decode(params['text']?.toString() ?? ''));
        case 'storage.get':
          final prefs = await SharedPreferences.getInstance();
          final ns = _manifest?.id ?? 'default';
          return prefs.getString('plugin_${ns}_${params['key']}') ?? '';
        case 'storage.set':
          final prefs = await SharedPreferences.getInstance();
          final ns = _manifest?.id ?? 'default';
          await prefs.setString(
            'plugin_${ns}_${params['key']}',
            params['value']?.toString() ?? '',
          );
          return 'ok';
        default:
          throw UnsupportedError('Unknown host SDK method: $method');
      }
    });

    _js.evaluate('''
      globalThis.__callHost = async function(method, params) {
        const res = await sendMessage("cadence_host", JSON.stringify({ method, params }));
        return res;
      };
      globalThis.sdk = {
        http: {
          async request(opts) {
            const raw = await __callHost("http.request", opts);
            return JSON.parse(raw);
          },
          async get(url, headers = {}) {
            return this.request({ url, method: "GET", headers });
          },
          async post(url, body, headers = {}) {
            return this.request({ url, method: "POST", body, headers });
          }
        },
        html: {
          async xpath(html, expr) {
            const raw = await __callHost("html.xpath", { html, expr });
            return JSON.parse(raw);
          }
        },
        crypto: {
          md5: (text) => __callHost("crypto.md5", { text }),
          base64Encode: (text) => __callHost("crypto.base64Encode", { text }),
          base64Decode: (text) => __callHost("crypto.base64Decode", { text }),
        },
        storage: {
          get: (key) => __callHost("storage.get", { key }),
          set: (key, value) => __callHost("storage.set", { key, value }),
        }
      };
    ''');
  }

  Future<Map<String, dynamic>> _handleHttp(Map<String, dynamic> params) async {
    final url = params['url'] as String;
    final method = (params['method'] as String? ?? 'GET').toUpperCase();
    final headers = ((params['headers'] as Map?) ?? const {})
        .map((k, v) => MapEntry(k.toString(), v.toString()));
    final query = (params['query'] as Map?)?.cast<String, dynamic>();
    final body = params['body'];

    final resp = await _dio.request<String>(
      url,
      data: body,
      queryParameters: query,
      options: Options(
        method: method,
        headers: headers,
        validateStatus: (_) => true,
      ),
    );
    return {
      'status': resp.statusCode ?? 0,
      'body': resp.data ?? '',
      'headers': resp.headers.map.map((k, v) => MapEntry(k, v.join(','))),
    };
  }

  List<String> _handleXPath(Map<String, dynamic> params) {
    final doc = html_parser.parse(params['html'] as String? ?? '');
    final selector = HtmlXPath.node(doc);
    final result = selector.query(params['expr'] as String);
    return result.attrs.map((e) => e ?? '').toList();
  }

  Future<PluginManifest> loadPluginScript(String jsCode, {String repoUrl = ''}) async {
    final evalRes = _js.evaluate('''
      $jsCode
      JSON.stringify(globalThis.manifest);
    ''');
    final manifestMap = jsonDecode(evalRes.stringResult) as Map<String, dynamic>;
    final loaded = PluginManifest.fromJson(manifestMap, repoUrl: repoUrl);
    _manifest = loaded;
    return loaded;
  }

  Future<List<MediaSearchItem>> search(String keyword, {int page = 1}) async {
    final jsonStr = await _evalAsync('search(${jsonEncode(keyword)}, $page)');
    final list = jsonDecode(jsonStr) as List;
    return list
        .map((e) => MediaSearchItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<MediaDetail> getDetail(String mediaId) async {
    final jsonStr = await _evalAsync('getDetail(${jsonEncode(mediaId)})');
    return MediaDetail.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
  }

  Future<PlayStreamSource> getPlayUrl(String epId) async {
    final jsonStr = await _evalAsync('getPlayUrl(${jsonEncode(epId)})');
    return PlayStreamSource.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
  }

  Future<String> _evalAsync(String callExpr) async {
    final promiseRes = await _js.evaluateAsync('''
      (async () => JSON.stringify(await globalThis.$callExpr))()
    ''');
    _js.executePendingJob();
    final resolved = await _js.handlePromise(promiseRes);
    return resolved.stringResult;
  }

  void dispose() {
    _js.dispose();
  }
}
