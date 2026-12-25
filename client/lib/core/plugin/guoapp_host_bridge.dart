import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, min;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'guoapp_models.dart';
import 'guoapp_network_guard.dart';
import 'plugin_http.dart';
import 'plugin_models.dart';

const _defaultUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

final _stateNameControlChars = RegExp(r'[\x00-\x1f\x7f]');

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String _generateSessionToken() {
  final random = Random.secure();
  final bytes = Uint8List(32);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = random.nextInt(256);
  }
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Loopback-only (`127.0.0.1:0`) synchronous-RPC host bridge for `guoapp`
/// QuickJS worker isolates.
///
/// Protocol framing:
/// - Request:  `[4-byte big-endian length][UTF-8 JSON]` (max 4 MiB)
///   `{"token":"<64-hex>","op":"<op>","params":{...}}`
/// - Response: `[4-byte big-endian length][UTF-8 JSON]` (max 8 MiB)
///   `{"ok":true,"value":...}` or `{"ok":false,"errorCode":"...","failure":"..."}`
///
/// Missing/invalid session tokens or oversized frames cause immediate socket
/// teardown with zero response bytes.
class GuoappHostBridge {
  static const int maxRequestBytes = 4 * 1024 * 1024;
  static const int maxResponseBytes = 8 * 1024 * 1024;
  static const int maxHttpBodyBytes = 4 * 1024 * 1024;
  static const int maxStateValueBytes = 1024 * 1024;
  static const int maxStateKeysPerModule = 64;
  static const int maxSleepMs = 30000;
  static const String stateKeyPrefix = 'guoapp.state:';
  static const String dynamicHostsKeyPrefix = 'guoapp.dynhosts:';

  GuoappHostBridge({
    required Dio dio,
    required SharedPreferencesAsync storage,
    required GuoappManifest manifest,
    required List<String> storageScope,
    bool Function()? isAuthorized,
    GuoappHostLookup? hostLookup,
    @visibleForTesting bool allowLoopbackForTest = false,
  })  : _dio = dio,
        _storage = storage,
        _manifest = manifest,
        _storageScope = List.unmodifiable(storageScope),
        _isAuthorized = isAuthorized,
        _guard = GuoappNetworkGuard(
          manifest: manifest,
          hostLookup: hostLookup,
          // Forwarded strictly from test-only constructors (defaults to false).
          // ignore: invalid_use_of_visible_for_testing_member
          allowLoopbackForTest: allowLoopbackForTest,
        ),
        _sessionToken = _generateSessionToken();

  final Dio _dio;
  final SharedPreferencesAsync _storage;
  final GuoappManifest _manifest;
  final List<String> _storageScope;
  final bool Function()? _isAuthorized;
  final GuoappNetworkGuard _guard;
  final String _sessionToken;

  ServerSocket? _server;
  StreamSubscription<Socket>? _serverSub;
  final Set<Socket> _activeSockets = <Socket>{};
  final Set<CancelToken> _inFlightDioTokens = <CancelToken>{};
  final Set<Completer<void>> _activeSleepAbortSignals = <Completer<void>>{};

  CancelToken? _activeCallCancelToken;
  StreamSubscription<DioException>? _callCancelSub;
  bool _allowNetwork = true;
  bool _callAborted = false;
  int _activeWorkerId = 0;
  bool _disposed = false;
  List<String>? _cachedDynamicHosts;

  bool get isDisposed => _disposed;
  bool get isRunning => _server != null && !_disposed;
  int get port {
    final server = _server;
    if (server == null) {
      throw StateError('GuoappHostBridge has not been started');
    }
    return server.port;
  }

  String get sessionToken => _sessionToken;
  GuoappNetworkGuard get networkGuard => _guard;

  /// Clears all persisted `guoapp.state:*` and `guoapp.dynhosts:*` entries for
  /// the given `(repoUrl, pluginId)` scope.
  static Future<void> clearPersistedData(
    SharedPreferencesAsync storage, {
    required String repoUrl,
    required String pluginId,
  }) async {
    final scopePrefix =
        '$stateKeyPrefix[${jsonEncode(repoUrl)},${jsonEncode(pluginId)},';
    final dynHostKey =
        '$dynamicHostsKeyPrefix${jsonEncode([repoUrl, pluginId])}';
    final keys = await storage.getKeys();
    for (final key in keys) {
      if (key == dynHostKey || key.startsWith(scopePrefix)) {
        await storage.remove(key);
      }
    }
  }

  /// Starts listening on `127.0.0.1` with an OS-assigned ephemeral port.
  Future<void> start() async {
    if (_disposed) {
      throw StateError('GuoappHostBridge has been disposed');
    }
    if (_server != null) return;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    if (_disposed) {
      await server.close();
      throw StateError('GuoappHostBridge has been disposed');
    }
    _server = server;
    _serverSub = server.listen(
      (socket) => unawaited(_handleConnection(socket)),
      onError: (_) {},
      cancelOnError: false,
    );
  }

  /// Binds the active call's [CancelToken], network gate, and worker ID to this
  /// bridge.
  void beginCall({
    CancelToken? cancelToken,
    bool allowNetwork = true,
    int? workerId,
  }) {
    endCall();
    _allowNetwork = allowNetwork;
    _callAborted = false;
    if (workerId != null) {
      _activeWorkerId = workerId;
    }
    _activeCallCancelToken = cancelToken;
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        abortActiveCalls();
      } else {
        _callCancelSub = cancelToken.whenCancel.asStream().listen((_) {
          abortActiveCalls();
        });
      }
    }
  }

  /// Detaches the active call's [CancelToken].
  void endCall() {
    unawaited(_callCancelSub?.cancel());
    _callCancelSub = null;
    _activeCallCancelToken = null;
    _allowNetwork = true;
  }

  /// Immediately cancels all in-flight Dio HTTP calls, interrupts active sleeps,
  /// invalidates active worker ping checks, and tears down all open RPC client
  /// sockets.
  void abortActiveCalls() {
    _callAborted = true;
    _activeWorkerId = 0;
    final tokens = _inFlightDioTokens.toList(growable: false);
    _inFlightDioTokens.clear();
    for (final token in tokens) {
      if (!token.isCancelled) {
        token.cancel('guoapp_call_aborted');
      }
    }

    final sleeps = _activeSleepAbortSignals.toList(growable: false);
    _activeSleepAbortSignals.clear();
    for (final completer in sleeps) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    final sockets = _activeSockets.toList(growable: false);
    _activeSockets.clear();
    for (final socket in sockets) {
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  /// Synchronously triggers full teardown of active calls and the loopback
  /// [ServerSocket].
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    endCall();
    abortActiveCalls();
    final sub = _serverSub;
    _serverSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final server = _server;
    _server = null;
    if (server != null) {
      unawaited(server.close());
    }
  }

  /// Async variant of [dispose] that awaits [ServerSocket.close] completion.
  Future<void> close() async {
    if (_disposed && _server == null) return;
    _disposed = true;
    endCall();
    abortActiveCalls();
    final sub = _serverSub;
    _serverSub = null;
    if (sub != null) {
      await sub.cancel();
    }
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close();
    }
  }

  bool get _isRevokedOrCancelled =>
      _disposed ||
      _isAuthorized?.call() == false ||
      _activeCallCancelToken?.isCancelled == true;

  Future<void> _handleConnection(Socket socket) async {
    if (_disposed) {
      try {
        socket.destroy();
      } catch (_) {}
      return;
    }
    _activeSockets.add(socket);
    Timer? readGuardTimer;
    try {
      final payloadBytes = await _readFramedPayload(
        socket,
        onTimerCreated: (timer) => readGuardTimer = timer,
      );
      readGuardTimer?.cancel();
      readGuardTimer = null;

      if (payloadBytes == null || _disposed) {
        socket.destroy();
        return;
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(payloadBytes));
      } on FormatException {
        socket.destroy();
        return;
      }
      if (decoded is! Map<String, dynamic>) {
        socket.destroy();
        return;
      }

      final token = decoded['token'];
      final op = decoded['op'];
      final params = decoded['params'];
      if (token is! String ||
          !_constantTimeEquals(token, _sessionToken) ||
          op is! String ||
          op.isEmpty ||
          (params != null && params is! Map<String, dynamic>)) {
        // Unauthorized or malformed frame: drop connection silently with 0 bytes.
        socket.destroy();
        return;
      }

      final responseMap = await _executeOp(
        op,
        params is Map<String, dynamic> ? params : const <String, dynamic>{},
      );

      if (_disposed) {
        socket.destroy();
        return;
      }

      Uint8List responseBytes =
          Uint8List.fromList(utf8.encode(jsonEncode(responseMap)));
      if (responseBytes.length > maxResponseBytes) {
        responseBytes = Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'ok': false,
              'errorCode': 'response_too_large',
              'failure': PluginFailure.decode.name,
            }),
          ),
        );
      }

      final header = ByteData(4)..setUint32(0, responseBytes.length, Endian.big);
      socket.add(header.buffer.asUint8List());
      socket.add(responseBytes);
      await socket.flush();
    } catch (_) {
      // Tear down silently on socket errors/disconnects without leaking traces.
    } finally {
      readGuardTimer?.cancel();
      _activeSockets.remove(socket);
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  Future<Uint8List?> _readFramedPayload(
    Socket socket, {
    required void Function(Timer timer) onTimerCreated,
  }) {
    final completer = Completer<Uint8List?>();
    final builder = BytesBuilder(copy: false);
    int? expectedLength;
    late final StreamSubscription<Uint8List> sub;

    void finish(Uint8List? result) {
      if (completer.isCompleted) return;
      unawaited(sub.cancel());
      completer.complete(result);
    }

    final timer = Timer(const Duration(seconds: 30), () => finish(null));
    onTimerCreated(timer);

    sub = socket.listen(
      (chunk) {
        if (completer.isCompleted) return;
        builder.add(chunk);
        if (expectedLength == null && builder.length >= 4) {
          final current = builder.toBytes();
          final len = ByteData.sublistView(current, 0, 4).getUint32(0, Endian.big);
          if (len == 0 || len > maxRequestBytes) {
            finish(null);
            return;
          }
          expectedLength = len;
          if (current.length >= 4 + len) {
            finish(Uint8List.sublistView(current, 4, 4 + len));
            return;
          }
          // Re-buffer already read bytes without growing unboundedly.
          builder.clear();
          builder.add(current);
          return;
        }
        final targetLen = expectedLength;
        if (targetLen != null) {
          if (builder.length > 4 + targetLen + 65536) {
            finish(null);
            return;
          }
          if (builder.length >= 4 + targetLen) {
            final all = builder.toBytes();
            finish(Uint8List.sublistView(all, 4, 4 + targetLen));
          }
        }
      },
      onError: (_) => finish(null),
      onDone: () => finish(null),
      cancelOnError: true,
    );

    return completer.future;
  }

  Future<Map<String, Object?>> _executeOp(
    String op,
    Map<String, dynamic> params,
  ) async {
    if (_isRevokedOrCancelled) {
      return {
        'ok': false,
        'errorCode': _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
      };
    }

    try {
      switch (op) {
        case 'http.fetch':
          return await _handleHttpFetch(params);
        case 'http.resolveRedirects':
          return await _handleResolveRedirects(params);
        case 'state.load':
          return await _handleStateLoad(params);
        case 'state.save':
          return await _handleStateSave(params);
        case 'state.remove':
          return await _handleStateRemove(params);
        case 'dynhosts.list':
          final hosts = await _loadDynamicHosts();
          return {'ok': true, 'value': hosts};
        case 'dynhosts.register':
          return await _handleRegisterDynamicHosts(params);
        case 'guard.validateStreamUrl':
          return await _handleValidateStreamUrl(params);
        case 'util.ping':
          final reqWorkerId = params['workerId'];
          if (_callAborted ||
              (reqWorkerId is int &&
                  _activeWorkerId != 0 &&
                  reqWorkerId != _activeWorkerId) ||
              (reqWorkerId is int && _activeWorkerId == 0)) {
            return {
              'ok': false,
              'errorCode':
                  _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
            };
          }
          return {'ok': true, 'value': true};
        case 'util.sleep':
          return await _handleSleep(params);
        case 'util.log':
          // Never log arbitrary script strings (may contain URLs/cookies/keys).
          return {'ok': true, 'value': true};
        default:
          return {
            'ok': false,
            'errorCode': 'unsupported_op',
            'failure': PluginFailure.script.name,
          };
      }
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'invalid_argument',
        'failure': PluginFailure.decode.name,
      };
    } catch (_) {
      return {
        'ok': false,
        'errorCode': 'internal_error',
        'failure': PluginFailure.script.name,
      };
    }
  }

  Future<Map<String, Object?>> _handleHttpFetch(
    Map<String, dynamic> params,
  ) async {
    if (!_allowNetwork) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }

    final rawUrl = params['url'];
    if (rawUrl is! String || rawUrl.isEmpty) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }

    final method = ((params['method'] as String?) ?? 'GET').toUpperCase();
    if (!const {'GET', 'POST', 'PUT', 'DELETE', 'PATCH', 'HEAD', 'OPTIONS'}
        .contains(method)) {
      return {
        'ok': false,
        'errorCode': 'invalid_method',
        'failure': PluginFailure.script.name,
      };
    }

    final rawTimeout = params['timeoutMs'];
    final timeoutMs =
        rawTimeout is num ? rawTimeout.toInt().clamp(1, 30000) : 15000;
    final followRedirects =
        params['followRedirects'] is bool ? params['followRedirects'] as bool : true;
    final rawMaxRedirects = params['maxRedirects'];
    final maxRedirects = rawMaxRedirects is num
        ? rawMaxRedirects.toInt().clamp(0, GuoappNetworkGuard.maxRedirects)
        : GuoappNetworkGuard.maxRedirects;
    final rawBytes = params['rawBytes'] == true;

    Map<String, String> headers;
    try {
      headers = <String, String>{...pluginHeaders(params['headers'])};
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'invalid_headers',
        'failure': PluginFailure.script.name,
      };
    }
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _defaultUserAgent;
    }

    Object? body;
    final bodyBase64 = params['bodyBase64'];
    if (bodyBase64 is String && bodyBase64.isNotEmpty) {
      try {
        body = base64Decode(bodyBase64);
      } on FormatException {
        return {
          'ok': false,
          'errorCode': 'invalid_body',
          'failure': PluginFailure.script.name,
        };
      }
    } else if (params['body'] is String) {
      body = params['body'] as String;
    }

    return _performGuardedHttp(
      rawUrl: rawUrl,
      method: method,
      headers: headers,
      body: body,
      timeout: Duration(milliseconds: timeoutMs),
      followRedirects: followRedirects,
      maxRedirects: maxRedirects,
      rawBytes: rawBytes,
      readBody: true,
    );
  }

  Future<Map<String, Object?>> _handleResolveRedirects(
    Map<String, dynamic> params,
  ) async {
    if (!_allowNetwork) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }
    final rawUrl = params['url'];
    if (rawUrl is! String || rawUrl.isEmpty) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }
    final rawTimeout = params['timeoutMs'];
    final timeoutMs =
        rawTimeout is num ? rawTimeout.toInt().clamp(1, 30000) : 15000;
    Map<String, String> headers;
    try {
      headers = <String, String>{...pluginHeaders(params['headers'])};
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'invalid_headers',
        'failure': PluginFailure.script.name,
      };
    }
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _defaultUserAgent;
    }

    final method = ((params['method'] as String?) ?? 'GET').toUpperCase();
    final safeMethod = method == 'HEAD' ? 'HEAD' : 'GET';
    return _performGuardedHttp(
      rawUrl: rawUrl,
      method: safeMethod,
      headers: headers,
      body: null,
      timeout: Duration(milliseconds: timeoutMs),
      followRedirects: true,
      maxRedirects: GuoappNetworkGuard.maxRedirects,
      rawBytes: false,
      readBody: false,
    );
  }

  Future<Map<String, Object?>> _performGuardedHttp({
    required String rawUrl,
    required String method,
    required Map<String, String> headers,
    required Object? body,
    required Duration timeout,
    required bool followRedirects,
    required int maxRedirects,
    required bool rawBytes,
    required bool readBody,
  }) async {
    final activeDynHosts = await _loadDynamicHosts();

    final Uri startUri;
    try {
      final checked = _guard.checkAllowedUrl(
        rawUrl,
        activeDynamicHosts: activeDynHosts,
      );
      startUri = checked.uri;
      await _guard.verifyResolvedPublicIp(startUri);
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }

    if (_isRevokedOrCancelled) {
      return {
        'ok': false,
        'errorCode': _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
      };
    }

    final dioToken = CancelToken();
    _inFlightDioTokens.add(dioToken);
    final timeoutTimer = Timer(timeout, () {
      if (!dioToken.isCancelled) {
        dioToken.cancel('HTTP timeout');
      }
    });

    var currentUri = startUri;
    var currentMethod = method;
    var currentBody = body;
    var currentHeaders = Map<String, String>.from(headers);
    var crossedOrigin = false;

    try {
      for (var hop = 0;; hop++) {
        if (_isRevokedOrCancelled) {
          return {
            'ok': false,
            'errorCode':
                _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
          };
        }

        final request = Options(
          method: currentMethod,
          headers: currentHeaders,
          sendTimeout: timeout,
          receiveTimeout: timeout,
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (_) => true,
        ).compose(
          _dio.options,
          currentUri.toString(),
          data: currentBody,
          cancelToken: dioToken,
        );

        if (crossedOrigin) {
          request.headers.removeWhere(
            (key, _) => GuoappNetworkGuard.sensitiveCrossOriginHeaders
                .contains(key.toLowerCase()),
          );
          request.queryParameters.clear();
        }

        final response = await _dio.fetch<dynamic>(request);
        final status = response.statusCode ?? 0;
        final location = response.headers.value('location');
        final isRedirect = followRedirects &&
            location != null &&
            const {301, 302, 303, 307, 308}.contains(status);

        Uint8List responseBytes;
        if (!readBody || isRedirect) {
          responseBytes = await _drainOrDiscardStream(
            response.data,
            limitBytes: 64 * 1024,
            cancelToken: dioToken,
          );
        } else {
          responseBytes = await _readBoundedBody(
            response.data,
            maxBytes: maxHttpBodyBytes,
            cancelToken: dioToken,
          );
        }

        if (isRedirect) {
          if (hop >= maxRedirects) {
            return {
              'ok': false,
              'errorCode': 'too_many_redirects',
              'failure': PluginFailure.connect.name,
            };
          }
          final ({
            Uri nextUri,
            bool crossedOrigin,
            String? discoveredHost,
          }) hopResult;
          try {
            hopResult = await _guard.validateRedirectHop(
              startUri: startUri,
              currentUri: currentUri,
              locationHeader: location,
              hopIndex: hop,
              activeDynamicHosts: await _loadDynamicHosts(),
            );
          } on FormatException {
            return {
              'ok': false,
              'errorCode': 'host_denied',
              'failure': PluginFailure.guoappHostDenied.name,
            };
          }

          if (hopResult.discoveredHost != null) {
            await _mergeDiscoveredDynamicHosts([hopResult.discoveredHost!]);
          }
          if (hopResult.crossedOrigin) {
            crossedOrigin = true;
            currentHeaders =
                GuoappNetworkGuard.stripCrossOriginHeaders(currentHeaders);
          }
          if ((status == 303 && currentMethod != 'HEAD') ||
              ((status == 301 || status == 302) && currentMethod == 'POST')) {
            currentMethod = 'GET';
            currentBody = null;
            currentHeaders.removeWhere(
              (key, _) => key.toLowerCase().startsWith('content-'),
            );
          }
          currentUri = hopResult.nextUri;
          continue;
        }

        final flatHeaders = <String, String>{};
        final setCookies = <String>[];
        for (final entry in response.headers.map.entries) {
          final lowerKey = entry.key.toLowerCase();
          if (lowerKey == 'set-cookie') {
            setCookies.addAll(entry.value);
          }
          flatHeaders[lowerKey] = entry.value.join(', ');
        }

        final bodyText =
            rawBytes ? '' : utf8.decode(responseBytes, allowMalformed: true);
        if (readBody &&
            _manifest.api == 2 &&
            _manifest.dynamicHosts?.isDiscovered == true &&
            _matchesDiscoverySource(startUri, currentUri)) {
          final discoveryText = rawBytes
              ? utf8.decode(responseBytes, allowMalformed: true)
              : bodyText;
          final discovered = _guard.extractDiscoveredHosts(
            discoveryText,
            flatHeaders['content-type'] ?? '',
          );
          if (discovered.isNotEmpty) {
            await _mergeDiscoveredDynamicHosts(discovered);
          }
        }

        return {
          'ok': true,
          'value': {
            'status': status,
            'url': currentUri.toString(),
            'headers': flatHeaders,
            if (setCookies.isNotEmpty) 'setCookies': setCookies,
            if (rawBytes)
              'bodyBase64': base64Encode(responseBytes)
            else
              'body': bodyText,
          },
        };
      }
    } on DioException catch (error) {
      if (_isRevokedOrCancelled) {
        return {
          'ok': false,
          'errorCode': _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
        };
      }
      final failure = PluginFailure.httpError(error);
      return {
        'ok': false,
        'errorCode': 'http_error',
        'failure': failure.name,
      };
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'response_too_large',
        'failure': PluginFailure.decode.name,
      };
    } on Exception catch (error) {
      if (_isRevokedOrCancelled) {
        return {
          'ok': false,
          'errorCode': _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
        };
      }
      final failure = PluginFailure.httpError(error);
      return {
        'ok': false,
        'errorCode': 'http_error',
        'failure': failure.name,
      };
    } finally {
      timeoutTimer.cancel();
      _inFlightDioTokens.remove(dioToken);
    }
  }

  Future<Uint8List> _readBoundedBody(
    Object? data, {
    required int maxBytes,
    required CancelToken cancelToken,
  }) async {
    final builder = BytesBuilder(copy: false);
    if (data is ResponseBody) {
      await for (final chunk in data.stream) {
        if (cancelToken.isCancelled || _isRevokedOrCancelled) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: ''),
            reason: cancelToken.cancelError?.error ?? 'cancelled',
          );
        }
        builder.add(chunk);
        if (builder.length > maxBytes) {
          if (!cancelToken.isCancelled) {
            cancelToken.cancel('response_too_large');
          }
          throw const FormatException('HTTP response exceeds 4 MiB limit');
        }
      }
    } else if (data is List<int>) {
      if (data.length > maxBytes) {
        throw const FormatException('HTTP response exceeds 4 MiB limit');
      }
      builder.add(data);
    } else if (data is String) {
      final encoded = utf8.encode(data);
      if (encoded.length > maxBytes) {
        throw const FormatException('HTTP response exceeds 4 MiB limit');
      }
      builder.add(encoded);
    }
    return builder.takeBytes();
  }

  Future<Uint8List> _drainOrDiscardStream(
    Object? data, {
    required int limitBytes,
    required CancelToken cancelToken,
  }) async {
    if (data is ResponseBody) {
      final builder = BytesBuilder(copy: false);
      try {
        await for (final chunk in data.stream) {
          if (cancelToken.isCancelled || _isRevokedOrCancelled) break;
          final remaining = limitBytes - builder.length;
          if (remaining > 0) {
            builder.add(
              chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
            );
          }
          if (builder.length >= limitBytes) break;
        }
      } catch (_) {}
      return builder.takeBytes();
    }
    return Uint8List(0);
  }

  bool _matchesDiscoverySource(Uri startUri, Uri currentUri) {
    final policy = _manifest.dynamicHosts;
    if (_manifest.api != 2 || policy == null || !policy.isDiscovered) {
      return false;
    }
    bool matches(Uri candidate, Uri source) {
      if (candidate.origin != source.origin) return false;
      final candPath = candidate.path.isEmpty ? '/' : candidate.path;
      final srcPath = source.path.isEmpty ? '/' : source.path;
      return candPath == srcPath;
    }

    for (final rawSource in policy.sources) {
      final srcUri = Uri.tryParse(rawSource);
      if (srcUri == null) continue;
      if (matches(startUri, srcUri) || matches(currentUri, srcUri)) {
        return true;
      }
    }
    return false;
  }

  String _stateKey(String name) {
    if (name.isEmpty ||
        name.length > 128 ||
        _stateNameControlChars.hasMatch(name)) {
      throw const FormatException('Invalid state key name');
    }
    return '$stateKeyPrefix${jsonEncode([..._storageScope, name])}';
  }

  String get _stateScopePrefix {
    final encodedScope = jsonEncode(_storageScope);
    // Replace trailing ']' with ',' to match `[...scope,"name"]`.
    return '$stateKeyPrefix${encodedScope.substring(0, encodedScope.length - 1)},';
  }

  String get _dynamicHostsKey =>
      '$dynamicHostsKeyPrefix${jsonEncode(_storageScope)}';

  Future<Map<String, Object?>> _handleStateLoad(
    Map<String, dynamic> params,
  ) async {
    final name = params['name'];
    if (name is! String) {
      throw const FormatException('Missing state key name');
    }
    final value = await _storage.getString(_stateKey(name));
    return {'ok': true, 'value': value};
  }

  Future<Map<String, Object?>> _handleStateSave(
    Map<String, dynamic> params,
  ) async {
    final name = params['name'];
    if (name is! String) {
      throw const FormatException('Missing state key name');
    }
    final key = _stateKey(name);
    final rawValue = params['value'];
    if (rawValue == null) {
      await _storage.remove(key);
      return {'ok': true, 'value': true};
    }
    if (rawValue is! String) {
      throw const FormatException('State value must be a string');
    }
    if (utf8.encode(rawValue).length > maxStateValueBytes) {
      return {
        'ok': false,
        'errorCode': 'state_too_large',
        'failure': PluginFailure.script.name,
      };
    }

    final existing = await _storage.getString(key);
    if (existing == null) {
      final prefix = _stateScopePrefix;
      final existingCount = (await _storage.getKeys())
          .where((k) => k.startsWith(prefix))
          .length;
      if (existingCount >= maxStateKeysPerModule) {
        return {
          'ok': false,
          'errorCode': 'state_quota_exceeded',
          'failure': PluginFailure.script.name,
        };
      }
    }
    await _storage.setString(key, rawValue);
    return {'ok': true, 'value': true};
  }

  Future<Map<String, Object?>> _handleStateRemove(
    Map<String, dynamic> params,
  ) async {
    final name = params['name'];
    if (name is! String) {
      throw const FormatException('Missing state key name');
    }
    await _storage.remove(_stateKey(name));
    return {'ok': true, 'value': true};
  }

  Future<List<String>> _loadDynamicHosts() async {
    final policy = _manifest.dynamicHosts;
    if (_manifest.api != 2 || policy == null) {
      return const [];
    }
    final cached = _cachedDynamicHosts;
    if (cached != null) return cached;

    final raw = await _storage.getString(_dynamicHostsKey);
    if (raw == null || raw.isEmpty) {
      return _cachedDynamicHosts = const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> ||
          decoded['fingerprint'] != policy.fingerprint ||
          decoded['hosts'] is! List) {
        await _storage.remove(_dynamicHostsKey);
        return _cachedDynamicHosts = const [];
      }
      final valid = <String>[];
      final seen = <String>{};
      for (final item in decoded['hosts'] as List) {
        if (valid.length >= policy.max) break;
        if (item is! String) continue;
        try {
          final normalized = GuoappNetworkGuard.normalizePublicDynamicHost(item);
          if (seen.add(normalized)) {
            valid.add(normalized);
          }
        } on FormatException {
          continue;
        }
      }
      return _cachedDynamicHosts = List.unmodifiable(valid);
    } on FormatException {
      await _storage.remove(_dynamicHostsKey);
      return _cachedDynamicHosts = const [];
    }
  }

  Future<void> _persistDynamicHosts(List<String> hosts) async {
    final policy = _manifest.dynamicHosts;
    if (_manifest.api != 2 || policy == null) return;
    final trimmed = List<String>.unmodifiable(
      hosts.take(policy.max),
    );
    _cachedDynamicHosts = trimmed;
    await _storage.setString(
      _dynamicHostsKey,
      jsonEncode({
        'fingerprint': policy.fingerprint,
        'hosts': trimmed,
      }),
    );
  }

  Future<void> _mergeDiscoveredDynamicHosts(List<String> candidates) async {
    final policy = _manifest.dynamicHosts;
    if (_manifest.api != 2 || policy == null || !policy.isDiscovered) return;
    final existing = await _loadDynamicHosts();
    final merged = <String>[...existing];
    final seen = existing.toSet();
    var changed = false;
    for (final raw in candidates) {
      if (merged.length >= policy.max) break;
      try {
        final normalized = GuoappNetworkGuard.normalizePublicDynamicHost(raw);
        if (_manifest.matchesStaticHost(normalized)) continue;
        if (seen.add(normalized)) {
          merged.add(normalized);
          changed = true;
        }
      } on FormatException {
        continue;
      }
    }
    if (changed) {
      await _persistDynamicHosts(merged);
    }
  }

  Future<Map<String, Object?>> _handleRegisterDynamicHosts(
    Map<String, dynamic> params,
  ) async {
    final policy = _manifest.dynamicHosts;
    if (_manifest.api != 2 || policy == null || !policy.isScript) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }
    final rawHosts = params['hosts'];
    if (rawHosts is! List) {
      throw const FormatException('Invalid dynamic hosts list');
    }
    final valid = <String>[];
    final seen = <String>{};
    for (final item in rawHosts) {
      if (item is! String) {
        return {
          'ok': false,
          'errorCode': 'host_denied',
          'failure': PluginFailure.guoappHostDenied.name,
        };
      }
      final String normalized;
      try {
        normalized = GuoappNetworkGuard.normalizePublicDynamicHost(item);
      } on FormatException {
        return {
          'ok': false,
          'errorCode': 'host_denied',
          'failure': PluginFailure.guoappHostDenied.name,
        };
      }
      if (seen.add(normalized) && valid.length < policy.max) {
        valid.add(normalized);
      }
    }
    await _persistDynamicHosts(valid);
    return {'ok': true, 'value': valid};
  }

  /// Validates a final playback stream URL against [GuoappNetworkGuard]
  /// (raw authority / percent-encoding / scheme / port / userInfo / SSRF + DNS
  /// public IP resolution).
  /// Throws [FormatException] when blocked.
  Future<String> validateStreamUrl(String rawUrl) async {
    final uri = await _guard.validatePublicStreamUrl(rawUrl);
    return uri.toString();
  }

  Future<Map<String, Object?>> _handleValidateStreamUrl(
    Map<String, dynamic> params,
  ) async {
    final rawUrl = params['url'];
    if (rawUrl is! String || rawUrl.isEmpty) {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }
    try {
      final validated = await validateStreamUrl(rawUrl);
      return {'ok': true, 'value': validated};
    } on FormatException {
      return {
        'ok': false,
        'errorCode': 'host_denied',
        'failure': PluginFailure.guoappHostDenied.name,
      };
    }
  }

  Future<Map<String, Object?>> _handleSleep(
    Map<String, dynamic> params,
  ) async {
    final rawMs = params['ms'];
    final ms = rawMs is num ? min(maxSleepMs, rawMs.toInt().clamp(0, maxSleepMs)) : 0;
    if (ms <= 0) return {'ok': true, 'value': true};

    final abort = Completer<void>();
    _activeSleepAbortSignals.add(abort);
    try {
      await Future.any<void>([
        Future<void>.delayed(Duration(milliseconds: ms)),
        abort.future,
      ]);
      if (_isRevokedOrCancelled) {
        return {
          'ok': false,
          'errorCode': _isAuthorized?.call() == false ? 'revoked' : 'cancelled',
        };
      }
      return {'ok': true, 'value': true};
    } finally {
      _activeSleepAbortSignals.remove(abort);
    }
  }
}
