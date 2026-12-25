import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'plugin_image_transform.dart' show maxPluginImageBytes;
import 'plugin_models.dart';

const _maxBytes = 8 * 1024 * 1024;

enum PluginFailure {
  dns('站点域名解析失败，该扩展源可能已更换域名或停服'),
  tls('与站点建立安全连接失败，请检查站点地址或网络'),
  connect('无法连接到站点服务器，请检查网络或代理设置'),
  timeout('连接站点超时，请检查网络或代理设置'),
  http403('站点拒绝访问（HTTP 403），可能需要更换网络或站点开启了防爬'),
  http404('站点页面不存在（HTTP 404），扩展源可能已改版'),
  http429('请求过于频繁被站点限流（HTTP 429），请稍后重试'),
  http5xx('站点服务器暂时异常（HTTP 5xx），请稍后重试'),
  decode('站点页面解析失败，该扩展源可能已改版'),
  selector('站点页面解析失败，该扩展源可能已改版'),
  script('站点页面解析失败，该扩展源可能已改版'),
  guoappLoginRequired('该影视源需要登录站点账号，当前版本暂不支持账号登录模块'),
  guoappEncryptedStream('该剧集使用站点私有加密流（CENC/HLS-Key），当前版本暂不支持播放'),
  guoappHostDenied('该影视源尝试访问未声明或受限的网络地址，已被安全策略拦截');

  const PluginFailure(this.message);
  final String message;

  static PluginFailure? httpStatus(int? status) => switch (status) {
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

Future<Uint8List> _body(Object? data, int maxBytes,
    {ProgressCallback? onProgress, int total = -1}) async {
  final bytes = BytesBuilder(copy: false);
  if (data is ResponseBody) {
    await for (final chunk in data.stream) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('HTTP response too large');
      }
      onProgress?.call(bytes.length, total);
    }
  } else if (data != null) {
    bytes.add(data is String ? utf8.encode(data) : data as List<int>);
    if (bytes.length > maxBytes) {
      throw const FormatException('HTTP response too large');
    }
    onProgress?.call(bytes.length, total);
  }
  return bytes.takeBytes();
}

Future<Map<String, Object?>> pluginRequest(
    Dio dio, PluginManifest plugin, Map<String, dynamic> params,
    {CancelToken? cancelToken}) async {
  var uri = pluginHttpUri(params['url']);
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
  if (!names.contains('user-agent')) {
    headers['User-Agent'] =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  }
  if (!names.contains('referer') &&
      plugin.baseUrl.isNotEmpty &&
      pluginHttpUri(plugin.baseUrl).origin == uri.origin) {
    headers['Referer'] = '${plugin.baseUrl.replaceFirst(RegExp(r'/+$'), '')}/';
  }
  final (response, bytes) = await _send(dio, uri, headers,
      cancelToken: cancelToken,
      method: method,
      body: params['body'],
      duration: duration,
      follow: follow);
  final status = response.statusCode;
  return {
    'status': status,
    'url': response.requestOptions.uri.toString(),
    'body': utf8.decode(bytes,
        allowMalformed: status != null && (status < 200 || status >= 300)),
    'headers': {
      for (final h in response.headers.map.entries)
        h.key.toLowerCase(): h.value.join(',')
    },
  };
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

Future<Uint8List> pluginImageBytes(String url, Map<String, String> headers,
    {CancelToken? cancelToken,
    ProgressCallback? onProgress,
    void Function()? onUncacheable}) async {
  try {
    final (response, bytes) = await _send(
        _imageClient, pluginHttpUri(url), pluginHeaders(headers),
        onProgress: onProgress,
        onUncacheable: onUncacheable,
        maxBytes: maxPluginImageBytes,
        cancelToken: cancelToken);
    if (response.statusCode != 200) {
      final failure = PluginFailure.httpStatus(response.statusCode);
      if (failure != null) throw PluginImageFailure(failure);
      throw StateError('Image HTTP ${response.statusCode}');
    }
    return bytes;
  } on DioException catch (error) {
    throw PluginImageFailure(PluginFailure.httpError(error));
  }
}

Future<(Response<dynamic>, Uint8List)> _send(
    Dio dio, Uri uri, Map<String, String> headers,
    {String method = 'GET',
    Object? body,
    Duration duration = const Duration(seconds: 15),
    int maxBytes = _maxBytes,
    CancelToken? cancelToken,
    ProgressCallback? onProgress,
    void Function()? onUncacheable,
    bool follow = true}) async {
  var crossedOrigin = false;
  if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
  final token = CancelToken();
  // A single request timeout must not cancel the entire preload window.
  final cancellation =
      cancelToken?.whenCancel.asStream().listen((_) => token.cancel());
  final timer = Timer(duration, () => token.cancel('HTTP timeout'));
  try {
    for (var hop = 0;; hop++) {
      final request = Options(
        method: method,
        headers: headers,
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
      final response = await dio.fetch<dynamic>(request);
      final status = response.statusCode;
      final location = response.headers.value('location');
      final current = response.requestOptions.uri;
      if (onUncacheable != null &&
          (response.headers['set-cookie'] != null ||
              (response.headers['cache-control'] ?? const []).any((value) =>
                  RegExp(r'\b(no-store|private)\b', caseSensitive: false)
                      .hasMatch(value)))) {
        onUncacheable();
      }
      final bytes = await _body(response.data, maxBytes,
          onProgress: status == 200 ? onProgress : null,
          total: int.tryParse(response.headers.value('content-length') ?? '') ??
              -1);
      if (!follow ||
          location == null ||
          !const [301, 302, 303, 307, 308].contains(status)) {
        return (response, bytes);
      }
      if (hop == 5) throw StateError('Too many redirects');
      uri = pluginHttpUri(location, base: current);
      if (uri.origin != current.origin) {
        crossedOrigin = true;
        if (hasPrivateImageHeaders(headers)) onUncacheable?.call();
      }
      if ((status == 303 && method != 'HEAD') ||
          ((status == 301 || status == 302) && method == 'POST')) {
        method = 'GET';
        body = null;
        headers
            .removeWhere((key, _) => key.toLowerCase().startsWith('content-'));
      }
    }
  } finally {
    timer.cancel();
    unawaited(cancellation?.cancel());
  }
}
