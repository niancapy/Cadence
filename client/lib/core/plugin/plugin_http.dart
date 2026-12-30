import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'plugin_cookie_jar.dart';
import 'plugin_crypto.dart' show cryptoFieldBytes;
import 'plugin_rate_limiter.dart';
import 'plugin_image_transform.dart' show maxPluginImageBytes;
import 'plugin_models.dart';
import 'plugin_ssrf_guard.dart';

const _maxBytes = 8 * 1024 * 1024;

enum PluginFailure {
  dns('站点域名解析失败，该扩展源可能已更换域名或停服'),
  tls('与站点建立安全连接失败，请检查站点地址或网络'),
  connect('无法连接到站点服务器，请检查网络或代理设置'),
  timeout('连接站点超时，请检查网络或代理设置'),
  http403('站点拒绝访问（HTTP 403），可能需要更换网络或站点开启了防爬'),
  http404('站点页面不存在（HTTP 404），扩展源可能已改版'),
  rateLimited('请求过于频繁，请稍后重试'),
  http429('请求过于频繁被站点限流（HTTP 429），请稍后重试'),
  http5xx('站点服务器暂时异常（HTTP 5xx），请稍后重试'),
  decode('站点页面解析失败，该扩展源可能已改版'),
  selector('站点页面解析失败，该扩展源可能已改版'),
  script('站点页面解析失败，该扩展源可能已改版'),
  guoappLoginRequired('该影视源需要登录站点账号，当前版本暂不支持账号登录模块'),
  guoappEncryptedStream('该剧集使用站点私有加密流（CENC/HLS-Key），当前版本暂不支持播放'),
  challengeRequired('站点需要安全验证，请在内置浏览器中完成验证'),
  loginRequired('请先登录站点账号'),
  lockedChapter('该章节需要付费或权限解锁'),
  emptyCatalog('当前列表暂无内容'),
  networkError('站点网络连接失败'),
  parseError('站点内容解析失败'),
  guoappHostDenied('该影视源尝试访问未声明或受限的网络地址，已被安全策略拦截');

  const PluginFailure(this.message);
  final String message;
  PluginFailure get category => switch (this) {
        dns || tls || connect || timeout => networkError,
        decode || selector || script => parseError,
        http429 => rateLimited,
        _ => this,
      };

  static PluginFailure? httpStatus(int? status) => switch (status) {
        401 => loginRequired,
        403 => http403,
        404 => http404,
        429 => http429,
        final int code when code >= 500 && code < 600 => http5xx,
        _ => null,
      };

  static PluginFailure httpError(Exception error) {
    final dio = error is DioException ? error : null;
    final cause = dio?.error ?? error;
    if (cause is TlsException || dio?.type == DioExceptionType.badCertificate) {
      return tls;
    }
    if (cause is TimeoutException ||
        dio?.type == DioExceptionType.cancel && cause == 'HTTP timeout' ||
        const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
        }.contains(dio?.type)) {
      return timeout;
    }
    if (cause is SocketException &&
        (cause.message.startsWith('Failed host lookup') ||
            const {11001, 11002, 11004}.contains(cause.osError?.errorCode))) {
      return dns;
    }
    if (cause is FormatException) return decode;
    return httpStatus(dio?.response?.statusCode) ?? connect;
  }
}

// A null result means the server ignored Range and the full body is too large.
Future<Uint8List?> _body(Object? data, int maxBytes, CancelToken token,
    {ProgressCallback? onProgress,
    int total = -1,
    bool ignoredRange = false,
    bool discard = false,
    Future<void> Function(List<int>)? onChunk}) async {
  final bytes = BytesBuilder(copy: false);
  final stream = data is ResponseBody
      ? data.stream
      : Stream<List<int>>.fromIterable([
          if (data != null)
            data is String ? utf8.encode(data) : data as List<int>
        ]);
  if ((ignoredRange || onChunk != null) && total > maxBytes) {
    token.cancel('HTTP response too large');
    await stream.listen(null).cancel();
    if (ignoredRange) return null;
    throw const FormatException('HTTP response too large');
  }
  var count = 0;
  await for (final chunk in stream) {
    count += chunk.length;
    if (count > maxBytes) {
      token.cancel('HTTP response too large');
      if (ignoredRange) return null;
      throw const FormatException('HTTP response too large');
    }
    if (discard) continue;
    if (onChunk == null) {
      bytes.add(chunk);
    } else {
      await onChunk(chunk);
    }
    onProgress?.call(count, total);
  }
  return bytes.takeBytes();
}

Map<String, String> _responseHeaders(Headers headers) => {
      for (final h in headers.map.entries)
        if (!const {'set-cookie', 'set-cookie2'}.contains(h.key.toLowerCase()))
          h.key.toLowerCase(): h.value.join(',')
    };

Future<Map<String, Object?>> pluginRequest(
    Dio dio, PluginManifest plugin, Map<String, dynamic> params,
    {PluginCookieJar? cookieJar,
    String? sourceScope,
    PluginHostRateLimiter? rateLimiter,
    String? userAgentOverride,
    void Function(Uri)? challengeDetectedCallback,
    CancelToken? cancelToken,
    String responseType = 'text',
    String bodyEncoding = 'utf8',
    @visibleForTesting bool allowLoopbackForTest = false,
    Future<List<InternetAddress>> Function(String host)? hostLookup}) async {
  // QuickJS supplies options in params. Test-only controls stay Dart-only.
  final type = params.containsKey('responseType')
      ? params['responseType']
      : responseType;
  final encoding = params.containsKey('bodyEncoding')
      ? params['bodyEncoding']
      : bodyEncoding;
  if (type != 'text' && type != 'base64') {
    throw ArgumentError('Invalid responseType');
  }
  if (encoding != 'utf8' && encoding != 'base64') {
    throw ArgumentError('Invalid bodyEncoding');
  }
  final binary = type == 'base64' || encoding == 'base64';
  var uri = pluginHttpUri(params['url']);
  if (binary) PluginSsrfGuard.rejectRawAuthority(params['url'] as String);
  Object? body = params['body'];
  if (encoding == 'base64') {
    final decoded = cryptoFieldBytes(
        {'body': body, 'bodyEncoding': 'base64'}, 'body', 2 * 1024 * 1024);
    if (base64Encode(decoded) != body) {
      throw const FormatException('Invalid Base64 body');
    }
    body = decoded;
  }
  final query = params['query'] as Map<String, dynamic>?;
  if (query != null && query.isNotEmpty) {
    uri = uri.replace(queryParameters: {
      ...uri.queryParameters,
      for (final e in query.entries) e.key: e.value.toString()
    });
  }
  final method = (params['method'] as String? ?? 'GET').toUpperCase();
  if (plugin.schemaVersion == 2 &&
      !const ['GET', 'POST', 'HEAD'].contains(method)) {
    throw const FormatException('Unsupported HTTP method');
  }
  final timeout = params['timeoutMs'] as int? ?? 15000;
  if (timeout <= 0) throw const FormatException('Invalid timeout');
  final duration = Duration(milliseconds: timeout.clamp(1, 15000));
  final follow = params['followRedirects'] as bool? ?? true;
  final headers = <String, String>{...pluginHeaders(params['headers'])};
  final names = headers.keys.map((name) => name.toLowerCase()).toSet();
  if (!names.contains('referer') &&
      plugin.baseUrl.isNotEmpty &&
      pluginHttpUri(plugin.baseUrl).origin == uri.origin) {
    headers['Referer'] = '${plugin.baseUrl.replaceFirst(RegExp(r'/+$'), '')}/';
  }
  final (response, bytes, failure, _) = await _send(dio, uri, headers,
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      cookieJar: cookieJar,
      sourceScope: sourceScope,
      rateLimiter: rateLimiter,
      userAgentOverride: userAgentOverride,
      challengeDetectedCallback: challengeDetectedCallback,
      cancelToken: cancelToken,
      method: method,
      body: body,
      publicOnly: binary,
      allowLoopbackForTest: allowLoopbackForTest,
      hostLookup: hostLookup,
      duration: duration,
      follow: follow);
  final status = response.statusCode;
  return {
    'status': status,
    if (failure != null) 'failure': failure.name,
    'url': response.requestOptions.uri.toString(),
    if (type == 'base64') ...{
      'body': base64Encode(bytes),
      'bodyEncoding': 'base64',
      'byteLength': bytes.length,
    } else
      'body': utf8.decode(bytes,
          allowMalformed: status != null && (status < 200 || status >= 300)),
    'headers': _responseHeaders(response.headers),
  };
}

class PluginRangeResponse {
  const PluginRangeResponse({
    required this.statusCode,
    required this.bytes,
    required this.headers,
    required this.contentRange,
    required this.totalLength,
    required this.truncated,
  });

  final int statusCode;
  final Uint8List bytes;
  final Map<String, String> headers;
  final String? contentRange;
  final int? totalLength;
  bool get rangeUnsupported => statusCode == 200;
  final bool truncated;
}

Future<PluginRangeResponse> pluginRangeBytes(
  Dio dio,
  PluginManifest plugin,
  String url, {
  required String rangeHeader,
  required int maxBytes,
  Map<String, String> headers = const {},
  PluginCookieJar? cookieJar,
  String? sourceScope,
  PluginHostRateLimiter? rateLimiter,
  String? userAgentOverride,
  CancelToken? cancelToken,
  @visibleForTesting bool allowLoopbackForTest = false,
  Future<List<InternetAddress>> Function(String host)? hostLookup,
}) async {
  PluginSsrfGuard.rejectRawAuthority(url);
  final (response, bytes, _, truncated) = await _send(
      dio, pluginHttpUri(url), headers,
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      cookieJar: cookieJar,
      sourceScope: sourceScope,
      rateLimiter: rateLimiter,
      userAgentOverride: userAgentOverride,
      maxBytes: maxBytes,
      cancelToken: cancelToken,
      rangeHeader: rangeHeader,
      publicOnly: true,
      allowLoopbackForTest: allowLoopbackForTest,
      hostLookup: hostLookup);
  final fields = _responseHeaders(response.headers);
  final range = fields['content-range'];
  final total = RegExp(r'^bytes (?:\d+-\d+|\*)/(\d+)$', caseSensitive: false)
      .firstMatch(range ?? '')
      ?.group(1);
  return PluginRangeResponse(
      statusCode: response.statusCode!,
      bytes: bytes,
      headers: fields,
      contentRange: range,
      totalLength: response.statusCode == 200
          ? int.tryParse(fields['content-length'] ?? '') ??
              (truncated ? null : bytes.length)
          : int.tryParse(total ?? ''),
      truncated: truncated);
}

/// Only a complete HTTP 200 is a successful download. Discard partial writes on error.
Future<int> pluginStreamPublicBytes(
  Dio dio,
  PluginManifest plugin,
  String url, {
  required Future<void> Function(List<int> chunk) onChunk,
  int maxBytes = 128 * 1024 * 1024,
  Map<String, String> headers = const {},
  PluginCookieJar? cookieJar,
  String? sourceScope,
  PluginHostRateLimiter? rateLimiter,
  String? userAgentOverride,
  CancelToken? cancelToken,
  @visibleForTesting bool allowLoopbackForTest = false,
  Future<List<InternetAddress>> Function(String host)? hostLookup,
}) async {
  PluginSsrfGuard.rejectRawAuthority(url);
  var count = 0;
  await _send(dio, pluginHttpUri(url), headers,
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      cookieJar: cookieJar,
      sourceScope: sourceScope,
      rateLimiter: rateLimiter,
      userAgentOverride: userAgentOverride,
      maxBytes: maxBytes,
      cancelToken: cancelToken,
      publicOnly: true,
      allowLoopbackForTest: allowLoopbackForTest,
      hostLookup: hostLookup,
      onChunk: onChunk,
      onProgress: (received, _) => count = received);
  return count;
}

const _publicHeaders = {
  'accept',
  'accept-language',
  'user-agent',
  'content-type'
};

bool hasPrivateImageHeaders(Map<String, String> headers) =>
    headers.keys.any((name) => !_publicHeaders.contains(name.toLowerCase()));

class PluginImageFailure extends FormatException {
  final PluginFailure failure;
  PluginImageFailure(this.failure) : super(failure.message);
}

var _imageClient = Dio();

@visibleForTesting
void resetPluginImageClient([Dio? client]) {
  _imageClient.close(force: true);
  _imageClient = client ?? Dio();
}

Future<Uint8List> pluginImageBytes(
  String url,
  Map<String, String> headers, {
  CancelToken? cancelToken,
  ProgressCallback? onProgress,
  void Function()? onUncacheable,
  String? repoUrl,
  String? pluginId,
  String? requestMethod,
  Object? requestBody,
  String? method,
  Object? body,
  PluginCookieJar? cookieJar,
  String? sourceScope,
  PluginHostRateLimiter? rateLimiter,
  String? userAgentOverride,
  void Function(Uri)? challengeDetectedCallback,
}) async {
  final verb = (requestMethod ?? method ?? 'GET').toUpperCase();
  final payload = requestBody ?? body;
  if (cookieJar != null && (repoUrl == null || pluginId == null)) {
    throw ArgumentError('Missing image source');
  }
  if (verb == 'POST') {
    onUncacheable?.call();
    if (payload is! String ||
        utf8.encode(payload).length > 16384 ||
        hasPrivateImageHeaders(headers)) {
      throw const FormatException('Invalid image POST');
    }
  } else if (verb != 'GET' || payload != null) {
    throw const FormatException('Invalid image request');
  }
  try {
    final (response, bytes, failure, _) = await _send(
        _imageClient, pluginHttpUri(url), pluginHeaders(headers),
        image: true,
        method: verb,
        body: payload,
        repoUrl: repoUrl ?? '',
        pluginId: pluginId ?? '',
        cookieJar: cookieJar,
        sourceScope: sourceScope,
        rateLimiter: rateLimiter,
        userAgentOverride: userAgentOverride,
        challengeDetectedCallback: challengeDetectedCallback,
        onProgress: onProgress,
        onUncacheable: onUncacheable,
        maxBytes: maxPluginImageBytes,
        cancelToken: cancelToken);
    if (failure != null) throw PluginImageFailure(failure);
    if (response.statusCode != 200) {
      throw StateError('Image HTTP ${response.statusCode}');
    }
    return bytes;
  } on DioException catch (error) {
    throw PluginImageFailure(PluginFailure.httpError(error));
  }
}

PluginFailure? _classify(int? status, Headers headers, Uint8List bytes) {
  bool has(String name, String value) =>
      headers[name]?.any((h) => h.trim().toLowerCase() == value) ?? false;
  if (has('cf-mitigated', 'challenge') ||
      has('x-gatekeeper-challenge', 'required') ||
      has('x-amzn-waf-action', 'challenge') ||
      ((status == 403 || status == 503) &&
          (headers['content-type'] ?? [])
              .any((h) => h.toLowerCase().contains('text/html')) &&
          RegExp('Just a moment|cf-turnstile|challenge-platform',
                  caseSensitive: false)
              .hasMatch(utf8.decode(bytes.take(65536).toList(),
                  allowMalformed: true)))) {
    return PluginFailure.challengeRequired;
  }
  if (status == 429 || status == 503 && headers['retry-after'] != null) {
    return PluginFailure.rateLimited;
  }
  if (status == 403 && headers['www-authenticate'] != null) {
    return PluginFailure.loginRequired;
  }
  return PluginFailure.httpStatus(status);
}

Future<(Response<dynamic>, Uint8List, PluginFailure?, bool)> _send(
    Dio dio, Uri uri, Map<String, String> headers,
    {required String repoUrl,
    required String pluginId,
    bool image = false,
    PluginCookieJar? cookieJar,
    String? sourceScope,
    PluginHostRateLimiter? rateLimiter,
    String? userAgentOverride,
    void Function(Uri)? challengeDetectedCallback,
    String method = 'GET',
    Object? body,
    Duration duration = const Duration(seconds: 15),
    int maxBytes = _maxBytes,
    CancelToken? cancelToken,
    ProgressCallback? onProgress,
    void Function()? onUncacheable,
    bool publicOnly = false,
    bool allowLoopbackForTest = false,
    Future<List<InternetAddress>> Function(String host)? hostLookup,
    String? rangeHeader,
    Future<void> Function(List<int>)? onChunk,
    bool follow = true}) async {
  if (maxBytes < 0) throw ArgumentError('Invalid maxBytes');
  var crossedOrigin = false;
  final scope = sourceScope ?? jsonEncode([repoUrl, pluginId]);
  final supplied = {
    for (final e in headers.entries) e.key.toLowerCase(): e.value
  };
  const defaultUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  supplied['accept'] ??= image
      ? 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8'
      : 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
  supplied['accept-language'] ??= 'zh-CN,zh;q=0.9,en;q=0.8';
  if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
  final token = CancelToken();
  // A single request timeout must not cancel the entire preload window.
  final cancellation =
      cancelToken?.whenCancel.asStream().listen((_) => token.cancel());
  final timer = Timer(duration, () => token.cancel('HTTP timeout'));
  // Use the verified address for the socket, keeping the original TLS hostname.
  InternetAddress? address;
  Dio? pinned;
  if (publicOnly && dio.httpClientAdapter is IOHttpClientAdapter) {
    pinned = dio.clone(
        httpClientAdapter: IOHttpClientAdapter(
            createHttpClient: () => HttpClient()
              ..findProxy = ((_) => 'DIRECT')
              ..connectionFactory = (target, proxyHost, proxyPort) async {
                final task = await Socket.startConnect(address!, target.port);
                if (target.scheme == 'http') return task;
                return ConnectionTask.fromSocket(
                    task.socket
                        .then((s) => SecureSocket.secure(s, host: target.host)),
                    task.cancel);
              }));
  }
  try {
    for (var hop = 0;; hop++) {
      if (publicOnly) {
        address = InternetAddress.tryParse(
            PluginSsrfGuard.normalizeHostForCheck(uri.host));
        await PluginSsrfGuard.verifyPublicUri(uri,
            allowLoopbackForTest: allowLoopbackForTest,
            hostLookup: (host) async {
          final ips = await (hostLookup ?? InternetAddress.lookup)(host);
          address = ips.firstOrNull;
          return ips;
        }).timeout(duration);
      }
      await rateLimiter?.acquire(scope, uri.host, cancelToken: token);
      final hopHeaders = {...supplied};
      if (!crossedOrigin) {
        hopHeaders['user-agent'] = userAgentOverride ??
            await cookieJar?.loadSourceUserAgent(repoUrl, pluginId) ??
            supplied['user-agent'] ??
            defaultUA;
        final cookies =
            await cookieJar?.buildCookieHeader(repoUrl, pluginId, uri);
        if (cookies != null && cookies.isNotEmpty) {
          onUncacheable?.call();
          hopHeaders['cookie'] = [
            if (supplied.containsKey('cookie')) supplied['cookie'],
            cookies
          ].join('; ');
        }
      } else {
        hopHeaders['user-agent'] = supplied['user-agent'] ?? defaultUA;
      }
      final request = Options(
        method: method,
        headers: pluginHeaders(hopHeaders),
        receiveTimeout: duration,
        sendTimeout: duration,
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (_) => true,
      ).compose(dio.options, uri.toString(), data: body, cancelToken: token);
      if (crossedOrigin) {
        // Filter after Dio merges its defaults, including site-specific credentials.
        request.headers.removeWhere(
            (name, _) => !_publicHeaders.contains(name.toLowerCase()));
        request.queryParameters.clear();
      }
      if (rangeHeader != null || onChunk != null) {
        request.headers.remove('range');
        request.headers['accept-encoding'] = 'identity';
        if (rangeHeader != null) {
          request.headers.addAll(pluginHeaders({'range': rangeHeader}));
        }
      }
      final response = await (pinned ?? dio).fetch<dynamic>(request);
      final status = response.statusCode;
      final location = response.headers.value('location');
      final current = response.requestOptions.uri;
      final setCookies = response.headers['set-cookie'];
      if (setCookies != null) {
        await cookieJar?.saveFromResponseHeaders(
            repoUrl, pluginId, current, setCookies,
            hostOnly: crossedOrigin);
      }
      if (status == 429 || status == 503) {
        rateLimiter?.recordRetryAfter(
            scope, current.host, response.headers['retry-after']?.first);
      }
      if (onUncacheable != null &&
          (response.headers['set-cookie'] != null ||
              (response.headers['cache-control'] ?? const []).any((value) =>
                  RegExp(r'\b(no-store|private)\b', caseSensitive: false)
                      .hasMatch(value)))) {
        onUncacheable();
      }
      final redirect = follow &&
          location != null &&
          const [301, 302, 303, 307, 308].contains(status);
      if (onChunk != null && !redirect) {
        if (status != 200) throw StateError('Download HTTP $status');
        final failure = _classify(status, response.headers, Uint8List(0));
        if (failure != null) throw StateError(failure.message);
      }
      final data = await _body(response.data, maxBytes, token,
          ignoredRange: rangeHeader != null && status == 200,
          discard: redirect && (rangeHeader != null || onChunk != null),
          onChunk: status == 200 ? onChunk : null,
          onProgress: status == 200 ? onProgress : null,
          total: int.tryParse(response.headers.value('content-length') ?? '') ??
              -1);
      final bytes = data ?? Uint8List(0);
      final failure = _classify(status, response.headers, bytes);
      if (failure == PluginFailure.challengeRequired) {
        challengeDetectedCallback?.call(current);
      }
      if (failure != null || !redirect) {
        if (onChunk != null && failure != null) {
          throw StateError(failure.message);
        }
        return (response, bytes, failure, data == null);
      }
      if (hop == 5) throw StateError('Too many redirects');
      if (publicOnly) {
        if (location.startsWith('//')) {
          PluginSsrfGuard.rejectRawAuthority('${current.scheme}:$location');
        } else if (Uri.parse(location).hasScheme) {
          PluginSsrfGuard.rejectRawAuthority(location);
        }
      }
      uri = pluginHttpUri(location, base: current);
      if (uri.origin != current.origin) {
        if (image && method == 'POST') {
          throw const FormatException('Cross-origin image POST');
        }
        crossedOrigin = true;
        if (hasPrivateImageHeaders(headers)) onUncacheable?.call();
      }
      if ((status == 303 && method != 'HEAD') ||
          ((status == 301 || status == 302) && method == 'POST')) {
        method = 'GET';
        body = null;
        supplied
            .removeWhere((key, _) => key.toLowerCase().startsWith('content-'));
      }
    }
  } catch (_) {
    token.cancel();
    rethrow;
  } finally {
    pinned?.close(force: true);
    timer.cancel();
    unawaited(cancellation?.cancel());
  }
}
