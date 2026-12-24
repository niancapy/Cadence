import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'plugin_image_transform.dart' show maxPluginImageBytes;
import 'plugin_models.dart';

const _maxBytes = 8 * 1024 * 1024;

Future<Uint8List> _body(Object? data, int maxBytes) async {
  final bytes = BytesBuilder(copy: false);
  if (data is ResponseBody) {
    await for (final chunk in data.stream) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('HTTP response too large');
      }
    }
  } else if (data != null) {
    bytes.add(data is String ? utf8.encode(data) : data as List<int>);
    if (bytes.length > maxBytes) {
      throw const FormatException('HTTP response too large');
    }
  }
  return bytes.takeBytes();
}

Future<Map<String, Object?>> pluginRequest(
    Dio dio, PluginManifest plugin, Map<String, dynamic> params) async {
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
      method: method, body: params['body'], duration: duration, follow: follow);
  return {
    'status': response.statusCode,
    'url': response.requestOptions.uri.toString(),
    'body': utf8.decode(bytes),
    'headers': {
      for (final h in response.headers.map.entries)
        h.key.toLowerCase(): h.value.join(',')
    },
  };
}

Future<Uint8List> pluginImageBytes(String url, Map<String, String> headers,
    {CancelToken? cancelToken}) async {
  final dio = Dio();
  try {
    final (response, bytes) = await _send(
        dio, pluginHttpUri(url), pluginHeaders(headers),
        maxBytes: maxPluginImageBytes, cancelToken: cancelToken);
    if (response.statusCode != 200) {
      throw StateError('Image HTTP ${response.statusCode}');
    }
    return bytes;
  } on DioException {
    throw const FormatException('Image request failed');
  } finally {
    dio.close();
  }
}

Future<(Response<dynamic>, Uint8List)> _send(
    Dio dio, Uri uri, Map<String, String> headers,
    {String method = 'GET',
    Object? body,
    Duration duration = const Duration(seconds: 15),
    int maxBytes = _maxBytes,
    CancelToken? cancelToken,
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
        request.headers.removeWhere((name, _) => !const {
              'accept',
              'accept-language',
              'user-agent',
              'content-type'
            }.contains(name.toLowerCase()));
        request.queryParameters.clear();
      }
      final response = await dio.fetch<dynamic>(request);
      final status = response.statusCode;
      final location = response.headers.value('location');
      final current = response.requestOptions.uri;
      final bytes = await _body(response.data, maxBytes);
      if (!follow ||
          location == null ||
          !const [301, 302, 303, 307, 308].contains(status)) {
        return (response, bytes);
      }
      if (hop == 5) throw StateError('Too many redirects');
      uri = pluginHttpUri(location, base: current);
      if (uri.origin != current.origin) crossedOrigin = true;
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
