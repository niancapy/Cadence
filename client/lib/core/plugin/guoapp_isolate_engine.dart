import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../comic/comic_models.dart' show comicId;
import 'guoapp_host_bridge.dart';
import 'guoapp_models.dart';
import 'guoapp_network_guard.dart';
import 'js_plugin_runtime.dart' show PluginCallError, PluginResultError;
import 'plugin_crypto.dart';
import 'plugin_html.dart';
import 'plugin_http.dart';
import 'plugin_image_transform.dart';
import 'plugin_models.dart';

const _detailCacheMaxEntries = 16;
const _detailCacheTtl = Duration(minutes: 10);
const _maxGunzipBytes = 4 * 1024 * 1024;
const _maxWorkerCacheEntries = 256;
const _maxWorkerCacheTotalBytes = 8 * 1024 * 1024;
const _maxRandomBytes = 65536;

class _CachedChapter {
  const _CachedChapter({
    required this.rawChapter,
    required this.index,
    required this.total,
  });

  final Map<String, dynamic> rawChapter;
  final int index;
  final int total;
}

class _CachedDetail {
  const _CachedDetail({
    required this.dramaId,
    required this.dramaTitle,
    required this.chaptersByEpId,
    required this.cachedAt,
  });

  final String dramaId;
  final String dramaTitle;
  final Map<String, _CachedChapter> chaptersByEpId;
  final DateTime cachedAt;
}

class _WorkerHandle {
  _WorkerHandle({
    required this.workerId,
    required this.isolate,
    required this.commandPort,
    required this.exitPort,
    required this.errorPort,
  });

  final int workerId;
  final Isolate isolate;
  final SendPort commandPort;
  final ReceivePort exitPort;
  final ReceivePort errorPort;
  final Completer<void> exited = Completer<void>();
  bool dead = false;
  bool _portsClosed = false;

  void markExited() {
    if (!exited.isCompleted) exited.complete();
  }

  void closePorts() {
    if (_portsClosed) return;
    _portsClosed = true;
    try {
      exitPort.close();
    } catch (_) {}
    try {
      errorPort.close();
    } catch (_) {}
  }
}

/// Dedicated Dart worker [Isolate] running `QuickJsRuntime2(64 MiB)` for
/// synchronous CommonJS `guoapp` video source modules (`api: 1` & `api: 2`).
class GuoappIsolateEngine {
  static Future<void>? _testSpawnQueue;

  GuoappIsolateEngine({
    required Dio dio,
    required SharedPreferencesAsync storage,
    required PluginManifest registration,
    required GuoappModuleBundle bundle,
    bool Function()? isAuthorized,
    GuoappHostLookup? hostLookup,
    bool isStandalone = false,
    @visibleForTesting bool allowLoopbackForTest = false,
    @visibleForTesting Duration callTimeout = const Duration(seconds: 30),
  })  : _registration = registration,
        _bundle = bundle,
        _isAuthorized = isAuthorized,
        _callTimeout = callTimeout,
        _bridge = GuoappHostBridge(
          dio: dio,
          storage: storage,
          manifest: bundle.manifest,
          storageScope: isStandalone
              ? ['standalone', registration.repoUrl, registration.id]
              : [registration.repoUrl, registration.id],
          isAuthorized: isAuthorized,
          hostLookup: hostLookup,
          // Forwarded strictly from test-only constructors (defaults to false).
          // ignore: invalid_use_of_visible_for_testing_member
          allowLoopbackForTest: allowLoopbackForTest,
        );

  final PluginManifest _registration;
  final GuoappModuleBundle _bundle;
  final bool Function()? _isAuthorized;
  final Duration _callTimeout;
  final GuoappHostBridge _bridge;

  final LinkedHashMap<String, _CachedDetail> _detailCache =
      LinkedHashMap<String, _CachedDetail>();

  _WorkerHandle? _worker;
  Future<void>? _lastWorkerExited;
  int _nextWorkerId = 0;
  Completer<void>? _serialLock;
  bool _disposed = false;

  @visibleForTesting
  int? get debugBridgePort => _bridge.isRunning ? _bridge.port : null;

  @visibleForTesting
  String get debugSessionToken => _bridge.sessionToken;

  @visibleForTesting
  GuoappHostBridge get debugBridge => _bridge;

  @visibleForTesting
  Future<void>? get debugLastWorkerExited =>
      _worker?.exited.future ?? _lastWorkerExited;

  /// Verifies bundle syntax & required CommonJS exports in isolated QuickJS
  /// without issuing any network requests.
  Future<void> verifyExports({CancelToken? cancelToken}) async {
    _ensureUsable(cancelToken);
    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'verifyExports',
      args: const <String, dynamic>{},
      cancelToken: cancelToken,
      allowNetwork: false,
    );
    if (res['ok'] != true) {
      throw const FormatException('Missing or invalid guoapp module exports');
    }
  }

  Future<MediaPageResult> getPopular({
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (page < 1) throw const FormatException('Invalid page');
    _ensureUsable(cancelToken);
    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'getPopular',
      args: {'page': page},
      cancelToken: cancelToken,
    );
    return _parsePageResult(res);
  }

  Future<MediaPageResult> getLatest({
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (page < 1) throw const FormatException('Invalid page');
    _ensureUsable(cancelToken);
    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'getLatest',
      args: {'page': page},
      cancelToken: cancelToken,
    );
    return _parsePageResult(res);
  }

  Future<MediaPageResult> searchPage(
    String keyword, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (page < 1) throw const FormatException('Invalid page');
    _ensureUsable(cancelToken);
    if (!_bundle.manifest.supportsSearch) {
      return const MediaPageResult(items: [], hasNextPage: false);
    }
    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'search',
      args: {'keyword': keyword, 'page': page},
      cancelToken: cancelToken,
    );
    return _parsePageResult(res);
  }

  Future<MediaDetail> getDetail(
    String mediaId, {
    CancelToken? cancelToken,
  }) async {
    _ensureUsable(cancelToken);
    final String sourceId;
    try {
      sourceId = GuoappKeyCodec.decode(mediaId);
    } on FormatException {
      throw PluginResultError();
    }
    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'getDetail',
      args: {'sourceId': sourceId},
      cancelToken: cancelToken,
    );
    return _parseAndCacheDetail(
      mediaId: mediaId,
      sourceId: sourceId,
      data: _requireDataMap(res),
    );
  }

  Future<PlayStreamSource> getStream(
    String mediaId,
    String epId, {
    CancelToken? cancelToken,
  }) async {
    _ensureUsable(cancelToken);
    final String sourceId;
    try {
      sourceId = GuoappKeyCodec.decode(mediaId);
      GuoappKeyCodec.decode(epId);
    } on FormatException {
      throw PluginResultError();
    }

    var cached = _lookupCachedDetail(mediaId);
    if (cached == null || !cached.chaptersByEpId.containsKey(epId)) {
      // Cold room LOAD_MEDIA recovery: hydrate detail & chapter map locally.
      await getDetail(mediaId, cancelToken: cancelToken);
      cached = _lookupCachedDetail(mediaId);
    }
    final chapterEntry = cached?.chaptersByEpId[epId];
    if (cached == null || chapterEntry == null) {
      throw PluginResultError();
    }

    final task = <String, dynamic>{
      'dramaId': cached.dramaId,
      'sourceId': sourceId,
      'dramaTitle': cached.dramaTitle,
      'chapter': chapterEntry.rawChapter,
      'index': chapterEntry.index,
      'total': chapterEntry.total,
      'outPath': '',
    };

    final res = await _runSerialized<Map<String, dynamic>>(
      action: 'resolveMedia',
      args: {'task': task},
      cancelToken: cancelToken,
    );
    return _parsePlayStream(_requireDataMap(res));
  }

  /// Immediately aborts in-flight Dio/RPC calls, closes 127.0.0.1 ServerSocket,
  /// and kills the worker Isolate.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _detailCache.clear();
    _killWorker();
    _bridge.dispose();
  }

  void _ensureUsable(CancelToken? cancelToken) {
    if (_disposed) {
      throw StateError('Plugin not loaded');
    }
    if (_isAuthorized?.call() == false) {
      _bridge.abortActiveCalls();
      _killWorker();
      throw StateError('Plugin revoked');
    }
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
  }

  Future<T> _runSerialized<T>({
    required String action,
    required Map<String, dynamic> args,
    CancelToken? cancelToken,
    bool allowNetwork = true,
  }) async {
    while (_serialLock != null) {
      final previous = _serialLock!;
      if (cancelToken == null) {
        await previous.future;
      } else {
        await Future.any<void>([
          previous.future,
          cancelToken.whenCancel.then((_) {}),
        ]);
      }
      _ensureUsable(cancelToken);
    }

    final lock = Completer<void>();
    _serialLock = lock;
    try {
      _ensureUsable(cancelToken);
      final result = await _invokeWorker(
        action: action,
        args: args,
        cancelToken: cancelToken,
        allowNetwork: allowNetwork,
      );
      return result as T;
    } finally {
      if (identical(_serialLock, lock)) {
        _serialLock = null;
      }
      if (!lock.isCompleted) {
        lock.complete();
      }
    }
  }

  Future<_WorkerHandle> _ensureWorker({required bool allowNetwork}) async {
    final existing = _worker;
    if (existing != null && !existing.dead) {
      return existing;
    }
    _killWorker();
    await _bridge.start();
    final workerId = ++_nextWorkerId;
    _bridge.beginCall(allowNetwork: allowNetwork, workerId: workerId);

    return _spawnWorkerWithTestLibSupport(workerId);
  }

  Future<_WorkerHandle> _spawnWorkerWithTestLibSupport(int workerId) async {
    // On Windows, LoadLibrary in worker isolates resolves the already-loaded
    // `quickjs_c_bridge_plugin.dll` in-process without switching cwd (avoiding
    // cross-test DLL locks). On POSIX under `flutter test`, serialize a brief
    // cwd switch when LIBQUICKJSC_TEST_PATH is unset so `_openTestLib()` finds
    // the built shared library cleanly.
    final needsTestCwd = !Platform.isWindows &&
        Platform.environment['FLUTTER_TEST'] == 'true' &&
        (Platform.environment['LIBQUICKJSC_TEST_PATH']?.isEmpty ?? true);
    if (!needsTestCwd) {
      return _spawnWorkerRaw(workerId);
    }

    // Serialize worker isolate spawn under `flutter test` only when needed so
    // `quickjs_engine`'s `_openTestLib()` resolves the built shared library on
    // Linux/macOS/Windows without racing on process-global `Directory.current`.
    final prev = _testSpawnQueue;
    final gate = Completer<void>();
    _testSpawnQueue = gate.future;
    if (prev != null) await prev;
    try {
      final libRoot = _findTestQuickJsBuildRoot();
      if (libRoot == null) {
        return await _spawnWorkerRaw(workerId);
      }
      final originalCwd = Directory.current;
      try {
        Directory.current = libRoot;
        return await _spawnWorkerRaw(workerId);
      } finally {
        Directory.current = originalCwd;
      }
    } finally {
      // A completed Future can still schedule runAsync listeners in a paused FakeAsync zone.
      if (identical(_testSpawnQueue, gate.future)) _testSpawnQueue = null;
      gate.complete();
    }
  }

  static Directory? _findTestQuickJsBuildRoot() {
    final libName = Platform.isWindows
        ? 'quickjs_c_bridge_plugin.dll'
        : Platform.isMacOS
            ? 'libquickjs_c_bridge_plugin.dylib'
            : 'libquickjs_c_bridge_plugin.so';
    // Already discoverable from current working directory?
    for (final rel in [
      'packages/quickjs_engine/native/build/$libName',
      '../packages/quickjs_engine/native/build/$libName',
      'native/build/$libName',
    ]) {
      if (File(rel).existsSync()) return null;
    }
    final dartTool = Directory('.dart_tool');
    if (!dartTool.existsSync()) return null;
    for (final entity in dartTool.listSync(followLinks: false)) {
      if (entity is Directory) {
        final candidate = File('${entity.path}/native/build/$libName');
        if (candidate.existsSync()) {
          return entity;
        }
      }
    }
    return null;
  }

  Future<_WorkerHandle> _spawnWorkerRaw(int workerId) async {
    final initPort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    Isolate? isolate;

    try {
      isolate = await Isolate.spawn(
        _guoappWorkerMain,
        initPort.sendPort,
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
        errorsAreFatal: true,
      );

      final initCompleter = Completer<Map<String, dynamic>>();
      late final StreamSubscription<dynamic> initSub;
      _WorkerHandle? activeHandle;

      void failInit(Object err) {
        if (!initCompleter.isCompleted) {
          initCompleter.completeError(err);
        }
      }

      SendPort? commandPort;
      initSub = initPort.listen((msg) {
        if (msg is SendPort) {
          commandPort = msg;
          msg.send({
            'type': 'init',
            'workerId': workerId,
            'port': _bridge.port,
            'token': _bridge.sessionToken,
            'manifest': _bundle.manifest.toJson(),
            'code': _bundle.code,
            'timeoutMs': _callTimeout.inMilliseconds,
          });
        } else if (msg is Map) {
          if (!initCompleter.isCompleted) {
            initCompleter.complete(Map<String, dynamic>.from(msg));
          }
        }
      });

      exitPort.listen((_) {
        if (activeHandle != null) {
          activeHandle.dead = true;
          activeHandle.markExited();
        } else {
          failInit(StateError('Guoapp worker exited during initialization'));
        }
      });
      errorPort.listen((_) {
        if (activeHandle != null) {
          activeHandle.dead = true;
        } else {
          failInit(StateError('Guoapp worker errored during initialization'));
        }
      });

      final initResult = await initCompleter.future.timeout(_callTimeout);
      await initSub.cancel();
      initPort.close();

      if (commandPort == null || initResult['ok'] != true) {
        isolate.kill(priority: Isolate.immediate);
        exitPort.close();
        errorPort.close();
        final errCode = initResult['errorCode'] as String?;
        if (errCode == 'host_denied') {
          throw PluginCallError(PluginFailure.guoappHostDenied);
        }
        if (errCode == 'timeout') {
          throw PluginCallError(PluginFailure.timeout);
        }
        throw const FormatException('Guoapp module initialization failed');
      }

      final handle = _WorkerHandle(
        workerId: workerId,
        isolate: isolate,
        commandPort: commandPort!,
        exitPort: exitPort,
        errorPort: errorPort,
      );
      activeHandle = handle;
      _worker = handle;
      return handle;
    } catch (e) {
      initPort.close();
      exitPort.close();
      errorPort.close();
      isolate?.kill(priority: Isolate.immediate);
      if (e is TimeoutException) {
        throw PluginCallError(PluginFailure.timeout);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _invokeWorker({
    required String action,
    required Map<String, dynamic> args,
    CancelToken? cancelToken,
    bool allowNetwork = true,
  }) async {
    _WorkerHandle handle;
    try {
      handle = await _ensureWorker(allowNetwork: allowNetwork);
    } finally {
      _bridge.endCall();
    }

    _ensureUsable(cancelToken);
    _bridge.beginCall(
      cancelToken: cancelToken,
      allowNetwork: allowNetwork,
      workerId: handle.workerId,
    );

    final replyPort = ReceivePort();
    final completer = Completer<Map<String, dynamic>>();
    StreamSubscription<dynamic>? replySub;
    StreamSubscription<DioException>? cancelSub;
    Timer? timeoutTimer;
    var killOnCleanup = false;

    void abortWith(Object error, {required bool killWorker}) {
      if (killWorker) killOnCleanup = true;
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    replySub = replyPort.listen((message) {
      if (message is Map) {
        if (!completer.isCompleted) {
          completer.complete(Map<String, dynamic>.from(message));
        }
      } else {
        abortWith(PluginResultError(), killWorker: false);
      }
    });

    if (cancelToken != null) {
      cancelSub = cancelToken.whenCancel.asStream().listen((_) {
        _bridge.abortActiveCalls();
        _killWorker();
        abortWith(StateError('Plugin call cancelled'), killWorker: true);
      });
    }

    timeoutTimer = Timer(_callTimeout, () {
      _bridge.abortActiveCalls();
      _killWorker();
      abortWith(PluginCallError(PluginFailure.timeout), killWorker: true);
    });

    try {
      handle.commandPort.send({
        'type': 'call',
        'action': action,
        'args': args,
        'timeoutMs': _callTimeout.inMilliseconds,
        'replyTo': replyPort.sendPort,
      });

      final response = await completer.future;

      if (_disposed || _isAuthorized?.call() == false) {
        _bridge.abortActiveCalls();
        _killWorker();
        throw StateError('Plugin revoked');
      }
      if (cancelToken?.isCancelled == true) {
        _bridge.abortActiveCalls();
        _killWorker();
        throw StateError('Plugin call cancelled');
      }

      if (response['ok'] == true) {
        return response;
      }

      final errCode = response['errorCode'] as String?;
      if (errCode == 'timeout' ||
          errCode == 'cancelled' ||
          errCode == 'revoked') {
        killOnCleanup = true;
      }

      if (action == 'verifyExports') {
        return response;
      }

      throw _mapWorkerError(response);
    } finally {
      timeoutTimer.cancel();
      unawaited(cancelSub?.cancel());
      unawaited(replySub.cancel());
      replyPort.close();
      _bridge.endCall();
      if (killOnCleanup) {
        _bridge.abortActiveCalls();
        _killWorker();
      }
    }
  }

  Object _mapWorkerError(Map<String, dynamic> response) {
    final code = response['errorCode'] as String?;
    switch (code) {
      case 'login_required':
        return PluginCallError(PluginFailure.guoappLoginRequired);
      case 'encrypted_stream':
        return PluginCallError(PluginFailure.guoappEncryptedStream);
      case 'host_denied':
        return PluginCallError(PluginFailure.guoappHostDenied);
      case 'cancelled':
        return StateError('Plugin call cancelled');
      case 'revoked':
        return StateError('Plugin revoked');
      case 'timeout':
        return PluginCallError(PluginFailure.timeout);
      case 'host_failure':
        final name = response['failure'] as String?;
        final matched = _failureByName(name);
        return PluginCallError(matched ?? PluginFailure.script);
      default:
        return PluginCallError(PluginFailure.script);
    }
  }

  static PluginFailure? _failureByName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final failure in PluginFailure.values) {
      if (failure.name == name) return failure;
    }
    return null;
  }

  void _killWorker() {
    final handle = _worker;
    _worker = null;
    if (handle == null) return;
    _lastWorkerExited = handle.exited.future;
    handle.dead = true;
    // Ask the worker to unwind cleanly first (safe when returning from an FFI
    // callback after `_bridge.abortActiveCalls()`), then force-kill if it is
    // stuck in pure JS (e.g. `while (true) {}`).
    try {
      handle.commandPort.send(const {'type': 'dispose'});
    } catch (_) {}

    if (handle.exited.isCompleted) {
      handle.closePorts();
      return;
    }

    final killTimer =
        Zone.root.createTimer(const Duration(milliseconds: 250), () {
      if (!handle.exited.isCompleted) {
        try {
          handle.isolate.kill(priority: Isolate.immediate);
        } catch (_) {}
      }
    });

    final portCleanupTimer =
        Zone.root.createTimer(const Duration(seconds: 5), () {
      handle.closePorts();
    });

    unawaited(handle.exited.future.then((_) {
      killTimer.cancel();
      portCleanupTimer.cancel();
      handle.closePorts();
    }));
  }

  Map<String, dynamic> _requireDataMap(Map<String, dynamic> res) {
    final data = res['data'];
    if (data is! Map) {
      throw PluginResultError();
    }
    return Map<String, dynamic>.from(data);
  }

  MediaPageResult _parsePageResult(Map<String, dynamic> res) {
    final data = _requireDataMap(res);
    final rawItems = data['items'];
    if (rawItems is! List) {
      throw PluginResultError();
    }
    final hasMore = data['hasMore'] == true;
    final items = <MediaSearchItem>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final sourceId = _extractRawSourceId(item);
      if (sourceId == null || sourceId.isEmpty) continue;

      final String mediaId;
      try {
        mediaId = GuoappKeyCodec.encode(sourceId);
        comicId(mediaId);
      } on FormatException {
        continue;
      }

      final title = _firstNonEmptyString([
            item['title'],
            item['name'],
          ]) ??
          sourceId;
      final cover = _sanitizeOptionalHttpUrl(
        _firstNonEmptyString([item['cover'], item['poster'], item['pic']]),
      );
      final remark = _firstNonEmptyString([
            item['remark'],
            item['subtitle'],
            item['badge'],
            item['status'],
            item['latestChapter'],
            item['year'],
          ]) ??
          '';

      Map<String, String> coverHeaders = const {};
      final rawCoverHeaders = item['coverHeaders'];
      if (rawCoverHeaders is Map) {
        try {
          coverHeaders = pluginHeaders(
            Map<String, dynamic>.from(rawCoverHeaders),
          );
        } on FormatException {
          coverHeaders = const {};
        }
      } else {
        final ref = _firstNonEmptyString([item['coverReferer'], item['referer']]);
        if (ref != null) {
          try {
            coverHeaders = pluginHeaders({'Referer': ref});
          } on FormatException {
            coverHeaders = const {};
          }
        }
      }

      PluginImageTransform? coverTransform;
      if (cover.isNotEmpty) {
        final rawTransform = item['coverTransform'];
        if (rawTransform is Map) {
          try {
            coverTransform = PluginImageTransform.fromJson(
              Map<String, dynamic>.from(rawTransform),
            );
          } on FormatException {
            coverTransform = null;
          }
        }
      }

      items.add(
        MediaSearchItem(
          mediaId: mediaId,
          title: title,
          cover: cover,
          remark: remark,
          coverHeaders: Map.unmodifiable(coverHeaders),
          coverTransform: coverTransform,
        ),
      );
    }
    return MediaPageResult(items: List.unmodifiable(items), hasNextPage: hasMore);
  }

  String? _extractRawSourceId(Map<String, dynamic> drama) {
    final explicit = _stringifyId(drama['sourceId']);
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final id = _stringifyId(drama['id']);
    if (id == null || id.isEmpty) return null;
    final prefix = '${_bundle.manifest.id}:';
    if (id.startsWith(prefix) && id.length > prefix.length) {
      return id.substring(prefix.length);
    }
    return id;
  }

  MediaDetail _parseAndCacheDetail({
    required String mediaId,
    required String sourceId,
    required Map<String, dynamic> data,
  }) {
    final rawDrama = data['drama'];
    final drama = rawDrama is Map
        ? Map<String, dynamic>.from(rawDrama)
        : const <String, dynamic>{};

    final title = _firstNonEmptyString([
          drama['title'],
          drama['name'],
          data['title'],
        ]) ??
        sourceId;
    final cover = _sanitizeOptionalHttpUrl(
      _firstNonEmptyString([
        drama['cover'],
        drama['poster'],
        drama['pic'],
        data['cover'],
      ]),
    );
    final desc = _firstNonEmptyString([
          drama['description'],
          drama['desc'],
          drama['summary'],
          drama['intro'],
          data['description'],
          data['desc'],
        ]) ??
        '';
    final dramaId = _stringifyId(drama['id']) ??
        '${_bundle.manifest.id}:$sourceId';

    final lineGroups = <String, List<({EpisodeItem episode, Map<String, dynamic> raw})>>{};
    final usedRawChapterKeys = <String>{};
    var globalIndex = 0;

    void addChapter(String lineName, Map<String, dynamic> chapter) {
      final rawBase = _firstNonEmptyString([
            _stringifyId(chapter['id']),
            _stringifyId(chapter['sourceId']),
            _stringifyId(chapter['url']),
          ]) ??
          '${globalIndex + 1}';

      var uniqueRawKey = rawBase;
      if (!usedRawChapterKeys.add(uniqueRawKey)) {
        uniqueRawKey = '$rawBase#$globalIndex';
        var suffix = globalIndex;
        while (!usedRawChapterKeys.add(uniqueRawKey)) {
          suffix++;
          uniqueRawKey = '$rawBase#$suffix';
        }
      }

      final epId = GuoappKeyCodec.encode(uniqueRawKey);
      comicId(epId);
      final epTitle = _firstNonEmptyString([
            chapter['title'],
            chapter['name'],
          ]) ??
          '第 ${globalIndex + 1} 集';

      lineGroups.putIfAbsent(lineName, () => []).add((
        episode: EpisodeItem(epId: epId, title: epTitle),
        raw: chapter,
      ));
      globalIndex++;
    }

    final rawLines = data['lines'];
    if (rawLines is List && rawLines.isNotEmpty) {
      for (var lineIdx = 0; lineIdx < rawLines.length; lineIdx++) {
        final rawLine = rawLines[lineIdx];
        if (rawLine is! Map) continue;
        final lineMap = Map<String, dynamic>.from(rawLine);
        final lineName = _firstNonEmptyString([
              lineMap['name'],
              lineMap['title'],
            ]) ??
            '线路 ${lineIdx + 1}';
        final rawEps = lineMap['chapters'] ?? lineMap['episodes'];
        if (rawEps is! List) continue;
        for (final rawEp in rawEps) {
          if (rawEp is! Map) continue;
          addChapter(lineName, Map<String, dynamic>.from(rawEp));
        }
      }
    }

    if (lineGroups.isEmpty) {
      final rawChapters = data['chapters'];
      if (rawChapters is List) {
        for (final rawCh in rawChapters) {
          if (rawCh is! Map) continue;
          final chapter = Map<String, dynamic>.from(rawCh);
          final lineName = _firstNonEmptyString([
                chapter['line'],
                chapter['lineName'],
                chapter['group'],
                chapter['route'],
              ]) ??
              _registration.name;
          addChapter(lineName, chapter);
        }
      }
    }

    final totalChapters = globalIndex;
    final chaptersByEpId = <String, _CachedChapter>{};
    final playLines = <PlayLine>[];
    var flatIndex = 0;

    for (final entry in lineGroups.entries) {
      final episodes = <EpisodeItem>[];
      for (final item in entry.value) {
        episodes.add(item.episode);
        chaptersByEpId[item.episode.epId] = _CachedChapter(
          rawChapter: item.raw,
          index: flatIndex,
          total: totalChapters,
        );
        flatIndex++;
      }
      playLines.add(
        PlayLine(name: entry.key, episodes: List.unmodifiable(episodes)),
      );
    }

    _putCachedDetail(
      mediaId,
      _CachedDetail(
        dramaId: dramaId,
        dramaTitle: title,
        chaptersByEpId: Map.unmodifiable(chaptersByEpId),
        cachedAt: DateTime.now(),
      ),
    );

    Map<String, String> coverHeaders = const {};
    final rawCoverHeaders = drama['coverHeaders'] ?? data['coverHeaders'];
    if (rawCoverHeaders is Map) {
      try {
        coverHeaders = pluginHeaders(
          Map<String, dynamic>.from(rawCoverHeaders),
        );
      } on FormatException {
        coverHeaders = const {};
      }
    }
    final coverReferer = _firstNonEmptyString([
      drama['coverReferer'],
      data['coverReferer'],
      drama['referer'],
      data['referer'],
    ]);
    if (coverReferer != null &&
        !coverHeaders.keys.any((k) => k.toLowerCase() == 'referer')) {
      try {
        coverHeaders = pluginHeaders({
          ...coverHeaders,
          'Referer': coverReferer,
        });
      } on FormatException {
        // Keep previously validated coverHeaders if referer is malformed.
      }
    }

    PluginImageTransform? coverTransform;
    if (cover.isNotEmpty) {
      final rawTransform = drama['coverTransform'] ?? data['coverTransform'];
      if (rawTransform is Map) {
        try {
          coverTransform = PluginImageTransform.fromJson(
            Map<String, dynamic>.from(rawTransform),
          );
        } on FormatException {
          coverTransform = null;
        }
      }
    }

    final rawYear = _sanitizeOptionalMetaText(
      _firstNonEmptyString([
        drama['year'],
        data['year'],
        drama['releaseYear'],
        data['releaseYear'],
      ]),
      maxRunes: 32,
    );
    final year = rawYear == '0' ? '' : rawYear;
    final tags = _extractOptionalMetaTags(
      drama['tags'] ?? data['tags'] ?? drama['genres'] ?? data['genres'],
    );
    final rawStatus = _sanitizeOptionalMetaText(
      _firstNonEmptyString([
        drama['status'],
        data['status'],
        drama['remark'],
        data['remark'],
        drama['updateStatus'],
        data['updateStatus'],
      ]),
      maxRunes: 64,
    );

    return MediaDetail(
      title: title,
      cover: cover,
      desc: desc,
      lines: List.unmodifiable(playLines),
      coverHeaders: Map.unmodifiable(coverHeaders),
      coverTransform: coverTransform,
      year: year,
      tags: List.unmodifiable(tags),
      status: rawStatus.isEmpty ? null : rawStatus,
    );
  }

  _CachedDetail? _lookupCachedDetail(String mediaId) {
    final entry = _detailCache.remove(mediaId);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _detailCacheTtl) {
      return null;
    }
    // Re-insert at tail to keep LRU order.
    _detailCache[mediaId] = entry;
    return entry;
  }

  void _putCachedDetail(String mediaId, _CachedDetail detail) {
    _detailCache.remove(mediaId);
    _detailCache[mediaId] = detail;
    while (_detailCache.length > _detailCacheMaxEntries) {
      _detailCache.remove(_detailCache.keys.first);
    }
  }

  Future<PlayStreamSource> _parsePlayStream(Map<String, dynamic> media) async {
    final topUrl = _firstNonEmptyString([media['url']]);
    final hasTopEncryption = _hasStreamEncryption(media);

    if (topUrl != null && topUrl.isNotEmpty) {
      if (hasTopEncryption) {
        throw PluginCallError(PluginFailure.guoappEncryptedStream);
      }
      final validatedUrl = await _validateFinalStreamUrl(topUrl);
      final headers = _extractStreamHeaders(media);
      final format = _inferStreamFormat(media, validatedUrl);
      return PlayStreamSource(
        url: validatedUrl,
        format: format,
        headers: Map.unmodifiable(headers),
      );
    }

    final rawVariants = media['variants'];
    if (rawVariants is List && rawVariants.isNotEmpty) {
      final candidates = <Map<String, dynamic>>[];
      for (final item in rawVariants) {
        if (item is Map) {
          candidates.add(Map<String, dynamic>.from(item));
        }
      }
      candidates.sort(
        (a, b) => _qualityScore(b['quality']).compareTo(
          _qualityScore(a['quality']),
        ),
      );

      var sawEncrypted = hasTopEncryption;
      var sawHostDenied = false;

      for (final variant in candidates) {
        if (_hasStreamEncryption(variant) || hasTopEncryption) {
          sawEncrypted = true;
          continue;
        }
        final url = _firstNonEmptyString([variant['url']]);
        if (url == null || url.isEmpty) continue;
        try {
          final validatedUrl = await _bridge.validateStreamUrl(url);
          final merged = <String, dynamic>{
            ...media,
            ...variant,
          };
          final headers = _extractStreamHeaders(merged);
          final format = _inferStreamFormat(merged, validatedUrl);
          return PlayStreamSource(
            url: validatedUrl,
            format: format,
            headers: Map.unmodifiable(headers),
          );
        } on FormatException {
          sawHostDenied = true;
        }
      }

      if (sawEncrypted) {
        throw PluginCallError(PluginFailure.guoappEncryptedStream);
      }
      if (sawHostDenied) {
        throw PluginCallError(PluginFailure.guoappHostDenied);
      }
    }

    if (hasTopEncryption) {
      throw PluginCallError(PluginFailure.guoappEncryptedStream);
    }
    throw PluginResultError();
  }

  Future<String> _validateFinalStreamUrl(String rawUrl) async {
    try {
      return await _bridge.validateStreamUrl(rawUrl);
    } on FormatException {
      throw PluginCallError(PluginFailure.guoappHostDenied);
    }
  }

  static bool _hasStreamEncryption(Map<String, dynamic> media) {
    bool nonEmpty(Object? val) {
      if (val == null || val == false) return false;
      if (val is String) return val.trim().isNotEmpty;
      if (val is List) return val.isNotEmpty;
      if (val is Map) return val.isNotEmpty;
      return true;
    }

    return nonEmpty(media['cencKey']) ||
        nonEmpty(media['hlsKey']) ||
        nonEmpty(media['cenc']) ||
        nonEmpty(media['drm']);
  }

  static int _qualityScore(Object? quality) {
    if (quality is num) return quality.toInt();
    if (quality is! String) return 0;
    final lower = quality.toLowerCase();
    if (lower.contains('4k') || lower.contains('2160')) return 2160;
    if (lower.contains('2k') || lower.contains('1440')) return 1440;
    final match = RegExp(r'(\d{3,4})').firstMatch(lower);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 0;
    }
    if (lower.contains('uhd')) return 2160;
    if (lower.contains('fhd') || lower.contains('超清') || lower.contains('蓝光')) {
      return 1080;
    }
    if (lower.contains('hd') || lower.contains('高清')) return 720;
    if (lower.contains('sd') || lower.contains('标清')) return 480;
    return 0;
  }

  static Map<String, String> _extractStreamHeaders(Map<String, dynamic> media) {
    final merged = <String, String>{};
    final lowerToKey = <String, String>{};

    void put(String key, String value) {
      final k = key.trim();
      final v = value.trim();
      if (k.isEmpty || v.isEmpty) return;
      final lower = k.toLowerCase();
      final existingKey = lowerToKey[lower];
      if (existingKey != null && existingKey != k) {
        merged.remove(existingKey);
      }
      lowerToKey[lower] = k;
      merged[k] = v;
    }

    final rawHeaders = media['httpHeaders'] ?? media['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          put(entry.key as String, entry.value as String);
        }
      }
    }

    final referer = _firstNonEmptyString([media['referer']]);
    if (referer != null) {
      put('Referer', referer);
    }

    final rawCreds = media['credentials'];
    if (rawCreds is Map) {
      final creds = Map<String, dynamic>.from(rawCreds);
      final credUa = _firstNonEmptyString([creds['userAgent'], creds['ua']]);
      final credRef = _firstNonEmptyString([creds['referer']]);
      final credOrigin = _firstNonEmptyString([creds['origin']]);
      final credCookie = _firstNonEmptyString([creds['cookie']]);
      if (credUa != null) put('User-Agent', credUa);
      if (credRef != null) put('Referer', credRef);
      if (credOrigin != null) put('Origin', credOrigin);
      if (credCookie != null) put('Cookie', credCookie);
    }

    return pluginHeaders(merged);
  }

  static String _inferStreamFormat(
    Map<String, dynamic> media,
    String streamUrl,
  ) {
    final explicit = _firstNonEmptyString([media['format'], media['mimeType']]);
    if (explicit != null) {
      final lower = explicit.toLowerCase();
      if (lower.contains('hls') || lower.contains('mpegurl') || lower == 'm3u8') {
        return 'hls';
      }
      if (lower.contains('mp4')) return 'mp4';
      if (lower.contains('dash') || lower.contains('mpd')) return 'dash';
    }
    if (media['playlist'] is String &&
        (media['playlist'] as String).trim().isNotEmpty) {
      return 'hls';
    }
    final path = Uri.tryParse(streamUrl)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mp4') ||
        path.endsWith('.m4v') ||
        path.endsWith('.webm') ||
        path.endsWith('.mkv')) {
      return 'mp4';
    }
    if (path.endsWith('.mpd')) return 'dash';
    return 'hls';
  }

  static String? _stringifyId(Object? value) {
    if (value == null) return null;
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is int || value is BigInt) {
      return value.toString();
    }
    if (value is double && value % 1 == 0) {
      return value.toInt().toString();
    }
    return null;
  }

  static String? _firstNonEmptyString(List<Object?> candidates) {
    for (final candidate in candidates) {
      if (candidate is String) {
        final trimmed = candidate.trim();
        if (trimmed.isNotEmpty) return trimmed;
      } else if (candidate is int) {
        return candidate.toString();
      }
    }
    return null;
  }

  static String _sanitizeOptionalHttpUrl(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    try {
      return pluginHttpUri(raw, trim: true).toString();
    } on FormatException {
      return '';
    }
  }

  static final RegExp _metaControlChars = RegExp(r'[\x00-\x1f\x7f]');

  static String _sanitizeOptionalMetaText(
    String? raw, {
    required int maxRunes,
  }) {
    if (raw == null || raw.isEmpty || _metaControlChars.hasMatch(raw)) {
      return '';
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.runes.length <= maxRunes) return trimmed;
    return String.fromCharCodes(trimmed.runes.take(maxRunes));
  }

  static List<String> _extractOptionalMetaTags(Object? raw) {
    final result = <String>[];
    final seen = <String>{};
    void addCandidate(Object? entry) {
      if (result.length >= 24 || entry is! String) return;
      final cleaned = _sanitizeOptionalMetaText(entry, maxRunes: 32);
      if (cleaned.isNotEmpty && seen.add(cleaned)) {
        result.add(cleaned);
      }
    }

    if (raw is List) {
      for (final entry in raw) {
        addCandidate(entry);
      }
    } else if (raw is String && !_metaControlChars.hasMatch(raw)) {
      for (final part in raw.split(RegExp(r'[,，/、|]'))) {
        addCandidate(part);
      }
    }
    return result;
  }
}

// ============================================================================
// Worker Isolate Entrypoint & Synchronous Local/RPC Host Runtime
// ============================================================================

void _guoappWorkerMain(SendPort mainPort) {
  final commandPort = ReceivePort();
  mainPort.send(commandPort.sendPort);

  QuickJsRuntime2? runtime;
  final workerHtml = PluginHtml();
  final workerCache = _WorkerMemoryCache();
  int bridgePort = 0;
  String sessionToken = '';

  void disposeRuntime() {
    final rt = runtime;
    runtime = null;
    if (rt != null) {
      JavascriptRuntime.channelFunctionsRegistered
          .remove(rt.getEngineInstanceId());
      rt.dispose();
    }
  }

  commandPort.listen((dynamic message) {
    if (message is! Map) return;
    final type = message['type'];

    if (type == 'init') {
      final workerId = (message['workerId'] as int?) ?? 1;
      bridgePort = message['port'] as int;
      sessionToken = message['token'] as String;
      final manifestMap = Map<String, dynamic>.from(message['manifest'] as Map);
      final rawCode = message['code'] as String;
      final timeoutMs = (message['timeoutMs'] as int?) ?? 30000;

      try {
        final tickFnName = _generateGuardTickIdentifier();
        final instrumentedCode = _instrumentGuoappJs(rawCode, tickFnName);

        final js = QuickJsRuntime2(
          memoryLimit: 64 * 1024 * 1024,
          stackSize: 128 * 1024,
          hostPromiseRejectionHandler: (_) {},
        );
        runtime = js;

        js.onMessage('guoapp_sync', (dynamic rawArgs) {
          return _handleWorkerSyncChannel(
            rawArgs,
            bridgePort: bridgePort,
            sessionToken: sessionToken,
            html: workerHtml,
            cache: workerCache,
          );
        });

        final bootstrapRes = js.evaluate(_guoappHostBootstrapJs);
        if (bootstrapRes.isError) {
          disposeRuntime();
          commandPort.close();
          mainPort.send({'ok': false, 'errorCode': 'bootstrap_error'});
          return;
        }

        final initCall = js.evaluate(
          '__guoappInit(${jsonEncode(manifestMap)}, ${jsonEncode(instrumentedCode)}, ${jsonEncode(tickFnName)}, $workerId, $timeoutMs)',
        );
        if (initCall.isError) {
          disposeRuntime();
          commandPort.close();
          mainPort.send({'ok': false, 'errorCode': 'init_error'});
          return;
        }

        final initDecoded = jsonDecode(initCall.stringResult);
        if (initDecoded is Map<String, dynamic>) {
          if (initDecoded['ok'] != true) {
            disposeRuntime();
            commandPort.close();
          }
          mainPort.send(initDecoded);
        } else {
          disposeRuntime();
          commandPort.close();
          mainPort.send({'ok': false, 'errorCode': 'init_error'});
        }
      } catch (_) {
        disposeRuntime();
        commandPort.close();
        mainPort.send({'ok': false, 'errorCode': 'init_error'});
      }
      return;
    }

    if (type == 'call') {
      final replyTo = message['replyTo'] as SendPort;
      final action = message['action'] as String;
      final args = message['args'];
      final timeoutMs = (message['timeoutMs'] as int?) ?? 30000;
      final js = runtime;
      if (js == null) {
        replyTo.send({'ok': false, 'errorCode': 'script_error'});
        return;
      }

      try {
        final evalRes = js.evaluate(
          '__guoappInvoke(${jsonEncode(action)}, ${jsonEncode(args)}, $timeoutMs)',
        );
        if (evalRes.isError) {
          replyTo.send({'ok': false, 'errorCode': 'script_error'});
          return;
        }
        final decoded = jsonDecode(evalRes.stringResult);
        if (decoded is Map<String, dynamic>) {
          final errCode = decoded['errorCode'] as String?;
          replyTo.send(decoded);
          if (errCode == 'timeout' ||
              errCode == 'cancelled' ||
              errCode == 'revoked') {
            disposeRuntime();
            commandPort.close();
          }
        } else {
          replyTo.send({'ok': false, 'errorCode': 'script_error'});
        }
      } catch (_) {
        replyTo.send({'ok': false, 'errorCode': 'script_error'});
      }
      return;
    }

    if (type == 'dispose') {
      disposeRuntime();
      commandPort.close();
    }
  });
}

String _handleWorkerSyncChannel(
  dynamic rawArgs, {
  required int bridgePort,
  required String sessionToken,
  required PluginHtml html,
  required _WorkerMemoryCache cache,
}) {
  if (rawArgs is! Map) {
    return jsonEncode({'ok': false, 'errorCode': 'invalid_argument'});
  }
  final args = Map<String, dynamic>.from(rawArgs);
  final op = args['op'];
  final rawParams = args['params'];
  final params = rawParams is Map
      ? Map<String, dynamic>.from(rawParams)
      : const <String, dynamic>{};

  if (op is! String || op.isEmpty) {
    return jsonEncode({'ok': false, 'errorCode': 'invalid_argument'});
  }

  try {
    if (op.startsWith('local.')) {
      final value = _executeLocalOp(op, params, html: html, cache: cache);
      return jsonEncode({'ok': true, 'value': value});
    }
    final rpcResult = _syncRpcCall(bridgePort, sessionToken, op, params);
    return jsonEncode(rpcResult);
  } on FormatException {
    return jsonEncode({
      'ok': false,
      'errorCode': 'invalid_argument',
      'failure': PluginFailure.decode.name,
    });
  } on SocketException {
    return jsonEncode({
      'ok': false,
      'errorCode': 'cancelled',
    });
  } catch (_) {
    return jsonEncode({
      'ok': false,
      'errorCode': 'script_error',
      'failure': PluginFailure.script.name,
    });
  }
}

Object? _executeLocalOp(
  String op,
  Map<String, dynamic> params, {
  required PluginHtml html,
  required _WorkerMemoryCache cache,
}) {
  switch (op) {
    case 'local.parseUrl':
      return _parseUrlOp(params['url'] as String? ?? '');
    case 'local.resolveUrl':
      final base = params['base'] as String? ?? '';
      final rel = params['rel'] as String? ?? '';
      return Uri.parse(base).resolve(rel).toString();
    case 'local.html.parse':
      return html.parse({
        'html': params['html'] as String? ?? '',
        'baseUrl': params['baseUrl'] as String? ?? '',
      });
    case 'local.html.query':
      return html.query(params);
    case 'local.crypto.utf8Encode':
      return base64Encode(utf8.encode(params['text'] as String? ?? ''));
    case 'local.crypto.utf8Decode':
      return utf8.decode(
        _decodeBase64StrictOrLoose(params['b64'] as String? ?? ''),
        allowMalformed: true,
      );
    case 'local.crypto.base64Decode':
      return base64Encode(
        _decodeBase64StrictOrLoose(params['text'] as String? ?? ''),
      );
    case 'local.crypto.hexEncode':
      return _bytesToHex(
        _decodeBase64StrictOrLoose(params['b64'] as String? ?? ''),
      );
    case 'local.crypto.hexDecode':
      return base64Encode(_hexToBytes(params['hex'] as String? ?? ''));
    case 'local.crypto.randomBytes':
      final rawLen = params['length'];
      final len = rawLen is num ? rawLen.toInt() : 0;
      if (len < 0 || len > _maxRandomBytes) {
        throw const FormatException('Invalid randomBytes length');
      }
      final rng = Random.secure();
      final out = Uint8List(len);
      for (var i = 0; i < len; i++) {
        out[i] = rng.nextInt(256);
      }
      return base64Encode(out);
    case 'local.crypto.md5':
      return md5
          .convert(_decodeBase64StrictOrLoose(params['b64'] as String? ?? ''))
          .toString();
    case 'local.crypto.sha1':
      return sha1
          .convert(_decodeBase64StrictOrLoose(params['b64'] as String? ?? ''))
          .toString();
    case 'local.crypto.sha256':
      return sha256
          .convert(_decodeBase64StrictOrLoose(params['b64'] as String? ?? ''))
          .toString();
    case 'local.crypto.hmacSha1':
      return Hmac(
        sha1,
        _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
      )
          .convert(_decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''))
          .toString();
    case 'local.crypto.hmacSha256':
      return Hmac(
        sha256,
        _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
      )
          .convert(_decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''))
          .toString();
    case 'local.crypto.aesCbcEncrypt':
      return base64Encode(
        aesCbcEncryptRawBytes(
          _decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''),
          key: _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
          iv: _decodeBase64StrictOrLoose(params['ivB64'] as String? ?? ''),
          padded: params['padded'] != false,
        ),
      );
    case 'local.crypto.aesCbcDecrypt':
      return base64Encode(
        aesCbcDecryptRawBytes(
          _decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''),
          key: _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
          iv: _decodeBase64StrictOrLoose(params['ivB64'] as String? ?? ''),
          padded: params['padded'] != false,
        ),
      );
    case 'local.crypto.aesGcmEncrypt':
      final aadB64 = params['aadB64'] as String?;
      return base64Encode(
        aesGcmEncryptRawBytes(
          _decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''),
          key: _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
          iv: _decodeBase64StrictOrLoose(params['ivB64'] as String? ?? ''),
          aad: aadB64 == null || aadB64.isEmpty
              ? null
              : _decodeBase64StrictOrLoose(aadB64),
        ),
      );
    case 'local.crypto.aesGcmDecrypt':
      final aadB64 = params['aadB64'] as String?;
      final tagB64 = params['tagB64'] as String?;
      return base64Encode(
        aesGcmDecryptRawBytes(
          _decodeBase64StrictOrLoose(params['dataB64'] as String? ?? ''),
          key: _decodeBase64StrictOrLoose(params['keyB64'] as String? ?? ''),
          iv: _decodeBase64StrictOrLoose(params['ivB64'] as String? ?? ''),
          aad: aadB64 == null || aadB64.isEmpty
              ? null
              : _decodeBase64StrictOrLoose(aadB64),
          tag: tagB64 == null || tagB64.isEmpty
              ? null
              : _decodeBase64StrictOrLoose(tagB64),
        ),
      );
    case 'local.crypto.gzip':
      final input = _decodeBase64StrictOrLoose(params['b64'] as String? ?? '');
      if (input.length > _maxGunzipBytes) {
        throw const FormatException('Gzip input too large');
      }
      return base64Encode(ZLibEncoder(gzip: true).convert(input));
    case 'local.crypto.gunzip':
      final input = _decodeBase64StrictOrLoose(params['b64'] as String? ?? '');
      return base64Encode(_boundedGunzip(input));
    case 'local.preserveIntegers':
      return _preserveJsonIntegers(params['json'] as String? ?? '');
    case 'local.cache.get':
      return cache.get(params['key'] as String? ?? '');
    case 'local.cache.set':
      final ttlMs = params['ttlMs'] is num ? (params['ttlMs'] as num).toInt() : null;
      cache.set(
        params['key'] as String? ?? '',
        params['value'] as String? ?? '',
        ttlMs: ttlMs,
      );
      return true;
    case 'local.cache.delete':
      cache.delete(params['key'] as String? ?? '');
      return true;
    default:
      throw const FormatException('Unknown local op');
  }
}

Map<String, Object?> _parseUrlOp(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null) {
    throw const FormatException('Invalid URL');
  }
  final origin =
      (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty
          ? uri.origin
          : '';
  return {
    'scheme': uri.scheme,
    'protocol': uri.scheme.isEmpty ? '' : '${uri.scheme}:',
    'host': uri.hasPort ? '${uri.host}:${uri.port}' : uri.host,
    'hostname': uri.host,
    'port': uri.hasPort ? uri.port.toString() : '',
    'path': uri.path,
    'pathname': uri.path,
    'query': uri.query,
    'search': uri.query.isEmpty ? '' : '?${uri.query}',
    'fragment': uri.fragment,
    'hash': uri.fragment.isEmpty ? '' : '#${uri.fragment}',
    'origin': origin,
    'href': uri.toString(),
    'params': uri.queryParameters,
  };
}

Uint8List _decodeBase64StrictOrLoose(String raw) {
  var cleaned = raw.trim().replaceAll(RegExp(r'\s+'), '');
  if (cleaned.isEmpty) return Uint8List(0);
  if (cleaned.contains('-') || cleaned.contains('_')) {
    cleaned = cleaned.replaceAll('-', '+').replaceAll('_', '/');
  }
  final mod = cleaned.length % 4;
  if (mod == 1) throw const FormatException('Invalid base64 length');
  if (mod > 0) {
    cleaned = cleaned.padRight(cleaned.length + (4 - mod), '=');
  }
  return base64Decode(cleaned);
}

String _bytesToHex(Uint8List bytes) {
  const digits = '0123456789abcdef';
  final out = Uint8List(bytes.length * 2);
  for (var i = 0; i < bytes.length; i++) {
    out[i * 2] = digits.codeUnitAt(bytes[i] >> 4);
    out[i * 2 + 1] = digits.codeUnitAt(bytes[i] & 0x0f);
  }
  return String.fromCharCodes(out);
}

Uint8List _hexToBytes(String raw) {
  final cleaned = raw.trim();
  if (cleaned.length.isOdd) throw const FormatException('Invalid hex length');
  final out = Uint8List(cleaned.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final hi = _hexDigit(cleaned.codeUnitAt(i * 2));
    final lo = _hexDigit(cleaned.codeUnitAt(i * 2 + 1));
    out[i] = (hi << 4) | lo;
  }
  return out;
}

int _hexDigit(int code) {
  if (code >= 48 && code <= 57) return code - 48;
  final lower = code | 32;
  if (lower >= 97 && lower <= 102) return lower - 87;
  throw const FormatException('Invalid hex character');
}

class _BoundedGunzipSink implements Sink<List<int>> {
  final BytesBuilder builder = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (builder.length + data.length > _maxGunzipBytes) {
      throw const FormatException('Gunzipped payload exceeds 4 MiB limit');
    }
    builder.add(data);
  }

  @override
  void close() {}
}

Uint8List _boundedGunzip(Uint8List data) {
  if (data.length < 18 || data[0] != 31 || data[1] != 139) {
    throw const FormatException('Invalid gzip header');
  }
  final sink = _BoundedGunzipSink();
  final decoder = ZLibDecoder(gzip: true).startChunkedConversion(sink);
  const chunkSize = 16 * 1024;
  for (var offset = 0; offset < data.length; offset += chunkSize) {
    final end = (offset + chunkSize).clamp(0, data.length);
    decoder.add(Uint8List.sublistView(data, offset, end));
  }
  decoder.close();
  return sink.builder.takeBytes();
}

/// Wraps bare 16+ digit JSON integers in double quotes so `JSON.parse` does
/// not lose precision above `Number.MAX_SAFE_INTEGER`.
String _preserveJsonIntegers(String input) {
  final out = StringBuffer();
  final len = input.length;
  var i = 0;
  var inString = false;
  var escaped = false;

  bool isDigit(int c) => c >= 48 && c <= 57;

  while (i < len) {
    final ch = input.codeUnitAt(i);
    if (inString) {
      out.writeCharCode(ch);
      if (escaped) {
        escaped = false;
      } else if (ch == 92) {
        escaped = true;
      } else if (ch == 34) {
        inString = false;
      }
      i++;
      continue;
    }

    if (ch == 34) {
      inString = true;
      out.writeCharCode(ch);
      i++;
      continue;
    }

    final isStartOfNumber =
        isDigit(ch) || (ch == 45 && i + 1 < len && isDigit(input.codeUnitAt(i + 1)));
    if (isStartOfNumber) {
      final start = i;
      var cursor = ch == 45 ? i + 1 : i;
      while (cursor < len && isDigit(input.codeUnitAt(cursor))) {
        cursor++;
      }
      final digitCount = cursor - (ch == 45 ? start + 1 : start);
      final next = cursor < len ? input.codeUnitAt(cursor) : -1;
      final isFloatOrExp = next == 46 || next == 101 || next == 69;
      if (!isFloatOrExp && digitCount >= 16) {
        out.write('"');
        out.write(input.substring(start, cursor));
        out.write('"');
        i = cursor;
        continue;
      }
      // Consume rest of number token unchanged.
      while (cursor < len) {
        final c = input.codeUnitAt(cursor);
        if (isDigit(c) || c == 46 || c == 101 || c == 69 || c == 43 || c == 45) {
          cursor++;
        } else {
          break;
        }
      }
      out.write(input.substring(start, cursor));
      i = cursor;
      continue;
    }

    out.writeCharCode(ch);
    i++;
  }
  return out.toString();
}

class _WorkerCacheEntry {
  _WorkerCacheEntry(this.value, this.bytes, this.expiresAt);

  final String value;
  final int bytes;
  final DateTime? expiresAt;

  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);
}

class _WorkerMemoryCache {
  final LinkedHashMap<String, _WorkerCacheEntry> _entries =
      LinkedHashMap<String, _WorkerCacheEntry>();
  int _totalBytes = 0;

  String? get(String key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    if (entry.isExpired) {
      _totalBytes -= entry.bytes;
      return null;
    }
    _entries[key] = entry;
    return entry.value;
  }

  void set(String key, String value, {int? ttlMs}) {
    final bytes = utf8.encode(value).length;
    if (bytes > _maxWorkerCacheTotalBytes) return;
    final old = _entries.remove(key);
    if (old != null) _totalBytes -= old.bytes;
    final expiresAt = ttlMs != null && ttlMs > 0
        ? DateTime.now().add(Duration(milliseconds: ttlMs))
        : null;
    _entries[key] = _WorkerCacheEntry(value, bytes, expiresAt);
    _totalBytes += bytes;
    while (_entries.length > _maxWorkerCacheEntries ||
        _totalBytes > _maxWorkerCacheTotalBytes) {
      final firstKey = _entries.keys.first;
      final removed = _entries.remove(firstKey)!;
      _totalBytes -= removed.bytes;
    }
  }

  void delete(String key) {
    final old = _entries.remove(key);
    if (old != null) _totalBytes -= old.bytes;
  }
}

Map<String, dynamic> _syncRpcCall(
  int port,
  String token,
  String op,
  Map<String, dynamic> params,
) {
  final socket = RawSynchronousSocket.connectSync(
    InternetAddress.loopbackIPv4,
    port,
  );
  try {
    final payloadBytes = Uint8List.fromList(
      utf8.encode(jsonEncode({'token': token, 'op': op, 'params': params})),
    );
    if (payloadBytes.length > GuoappHostBridge.maxRequestBytes) {
      throw const FormatException('RPC request exceeds 4 MiB limit');
    }
    final header = ByteData(4)..setUint32(0, payloadBytes.length, Endian.big);
    socket.writeFromSync(header.buffer.asUint8List());
    socket.writeFromSync(payloadBytes);

    final respHeader = _readExactSync(socket, 4);
    final respLen =
        ByteData.sublistView(respHeader, 0, 4).getUint32(0, Endian.big);
    if (respLen == 0 || respLen > GuoappHostBridge.maxResponseBytes) {
      throw const FormatException('Invalid RPC response frame length');
    }
    final respBody = _readExactSync(socket, respLen);
    final decoded = jsonDecode(utf8.decode(respBody));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid RPC response JSON');
    }
    return decoded;
  } finally {
    try {
      socket.closeSync();
    } catch (_) {}
  }
}

Uint8List _readExactSync(RawSynchronousSocket socket, int count) {
  final out = Uint8List(count);
  var offset = 0;
  while (offset < count) {
    final n = socket.readIntoSync(out, offset, count);
    if (n <= 0) {
      throw const SocketException('Unexpected EOF on loopback RPC');
    }
    offset += n;
  }
  return out;
}

// ============================================================================
// JS Loop & Function Entry Execution-Budget Instrumentation (Anti-Hang Guard)
// ============================================================================

String _generateGuardTickIdentifier() {
  final rng = Random.secure();
  final buf = StringBuffer('__gt_');
  for (var i = 0; i < 8; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

enum _JsTokKind { ident, number, string, regex, template, punct }

class _JsTok {
  const _JsTok(this.kind, this.text, this.start, this.end);
  final _JsTokKind kind;
  final String text;
  final int start;
  final int end;
}

const _regexBeforeKeywords = <String>{
  'return',
  'case',
  'throw',
  'in',
  'of',
  'typeof',
  'void',
  'delete',
  'new',
  'else',
  'do',
  'yield',
  'await',
  'instanceof',
};

const _controlParenKeywords = <String>{'if', 'while', 'for', 'with'};

const _nonMethodKeywords = <String>{
  'if',
  'for',
  'while',
  'switch',
  'catch',
  'with',
  'function',
  'return',
  'throw',
  'typeof',
  'void',
  'delete',
  'new',
  'in',
  'of',
  'instanceof',
  'yield',
  'await',
};

bool _isIdentStart(int c) =>
    (c >= 0x41 && c <= 0x5a) || // A-Z
    (c >= 0x61 && c <= 0x7a) || // a-z
    c == 0x5f || // _
    c == 0x24 || // $
    c >= 0x80;

bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 0x30 && c <= 0x39);

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

bool _isWs(int c) =>
    c == 0x20 ||
    c == 0x09 ||
    c == 0x0a ||
    c == 0x0d ||
    c == 0x0c ||
    c == 0x0b ||
    c == 0xfeff;

List<_JsTok> _tokenizeJs(String src) {
  final tokens = <_JsTok>[];
  final len = src.length;
  var i = 0;
  final parenControlStack = <bool>[];
  var lastCloseParenWasControl = false;
  final templateBraceStack = <int>[];
  var braceDepth = 0;

  bool canStartRegex() {
    if (tokens.isEmpty) return true;
    final prev = tokens.last;
    switch (prev.kind) {
      case _JsTokKind.number:
      case _JsTokKind.string:
      case _JsTokKind.regex:
      case _JsTokKind.template:
        return false;
      case _JsTokKind.ident:
        return _regexBeforeKeywords.contains(prev.text);
      case _JsTokKind.punct:
        if (prev.text == ')') return lastCloseParenWasControl;
        if (prev.text == ']' || prev.text == '++' || prev.text == '--') {
          return false;
        }
        return true;
    }
  }

  void scanTemplateSegment(int startPos) {
    while (i < len) {
      final c = src.codeUnitAt(i);
      if (c == 0x5c) {
        i += (i + 1 < len) ? 2 : 1;
        continue;
      }
      if (c == 0x60) {
        i++;
        tokens.add(
          _JsTok(_JsTokKind.template, src.substring(startPos, i), startPos, i),
        );
        return;
      }
      if (c == 0x24 && i + 1 < len && src.codeUnitAt(i + 1) == 0x7b) {
        i += 2;
        tokens.add(_JsTok(_JsTokKind.punct, r'${', i - 2, i));
        braceDepth++;
        templateBraceStack.add(braceDepth);
        return;
      }
      i++;
    }
    tokens.add(
      _JsTok(_JsTokKind.template, src.substring(startPos, i), startPos, i),
    );
  }

  while (i < len) {
    final c = src.codeUnitAt(i);
    if (_isWs(c)) {
      i++;
      continue;
    }

    if (c == 0x2f && i + 1 < len) {
      final next = src.codeUnitAt(i + 1);
      if (next == 0x2f) {
        i += 2;
        while (i < len &&
            src.codeUnitAt(i) != 0x0a &&
            src.codeUnitAt(i) != 0x0d) {
          i++;
        }
        continue;
      }
      if (next == 0x2a) {
        i += 2;
        while (i + 1 < len &&
            !(src.codeUnitAt(i) == 0x2a && src.codeUnitAt(i + 1) == 0x2f)) {
          i++;
        }
        i = (i + 1 < len) ? i + 2 : len;
        continue;
      }
    }

    if (c == 0x2f && canStartRegex()) {
      final start = i++;
      var inClass = false;
      while (i < len) {
        final ch = src.codeUnitAt(i);
        if (ch == 0x5c) {
          i += (i + 1 < len) ? 2 : 1;
          continue;
        }
        if (ch == 0x5b) {
          inClass = true;
          i++;
          continue;
        }
        if (ch == 0x5d) {
          inClass = false;
          i++;
          continue;
        }
        if (ch == 0x2f && !inClass) {
          i++;
          while (i < len && _isIdentPart(src.codeUnitAt(i))) {
            i++;
          }
          break;
        }
        if (ch == 0x0a || ch == 0x0d) break;
        i++;
      }
      tokens.add(_JsTok(_JsTokKind.regex, src.substring(start, i), start, i));
      continue;
    }

    if (c == 0x27 || c == 0x22) {
      final quote = c;
      final start = i++;
      while (i < len) {
        final ch = src.codeUnitAt(i);
        if (ch == 0x5c) {
          i += (i + 1 < len) ? 2 : 1;
          continue;
        }
        i++;
        if (ch == quote) break;
      }
      tokens.add(_JsTok(_JsTokKind.string, src.substring(start, i), start, i));
      continue;
    }

    if (c == 0x60) {
      final start = i++;
      scanTemplateSegment(start);
      continue;
    }

    if (_isDigit(c) ||
        (c == 0x2e && i + 1 < len && _isDigit(src.codeUnitAt(i + 1)))) {
      final start = i++;
      while (i < len) {
        final ch = src.codeUnitAt(i);
        if (_isIdentPart(ch) || ch == 0x2e) {
          if ((ch == 0x65 || ch == 0x45) &&
              i + 1 < len &&
              (src.codeUnitAt(i + 1) == 0x2b ||
                  src.codeUnitAt(i + 1) == 0x2d)) {
            i += 2;
            continue;
          }
          i++;
          continue;
        }
        break;
      }
      tokens.add(_JsTok(_JsTokKind.number, src.substring(start, i), start, i));
      continue;
    }

    if (_isIdentStart(c)) {
      final start = i++;
      while (i < len && _isIdentPart(src.codeUnitAt(i))) {
        i++;
      }
      tokens.add(_JsTok(_JsTokKind.ident, src.substring(start, i), start, i));
      continue;
    }

    if (c == 0x3d && i + 1 < len && src.codeUnitAt(i + 1) == 0x3e) {
      tokens.add(_JsTok(_JsTokKind.punct, '=>', i, i + 2));
      i += 2;
      continue;
    }
    if ((c == 0x2b || c == 0x2d) &&
        i + 1 < len &&
        src.codeUnitAt(i + 1) == c) {
      final p = c == 0x2b ? '++' : '--';
      tokens.add(_JsTok(_JsTokKind.punct, p, i, i + 2));
      i += 2;
      continue;
    }

    final chStr = String.fromCharCode(c);
    if (c == 0x28) {
      var isControl = false;
      if (tokens.isNotEmpty) {
        final prev = tokens.last;
        if (prev.kind == _JsTokKind.ident &&
            _controlParenKeywords.contains(prev.text)) {
          isControl = true;
        } else if (prev.kind == _JsTokKind.ident &&
            prev.text == 'await' &&
            tokens.length >= 2 &&
            tokens[tokens.length - 2].kind == _JsTokKind.ident &&
            tokens[tokens.length - 2].text == 'for') {
          isControl = true;
        }
      }
      parenControlStack.add(isControl);
      tokens.add(_JsTok(_JsTokKind.punct, '(', i, i + 1));
      i++;
      continue;
    }
    if (c == 0x29) {
      lastCloseParenWasControl =
          parenControlStack.isNotEmpty ? parenControlStack.removeLast() : false;
      tokens.add(_JsTok(_JsTokKind.punct, ')', i, i + 1));
      i++;
      continue;
    }
    if (c == 0x7b) {
      braceDepth++;
      tokens.add(_JsTok(_JsTokKind.punct, '{', i, i + 1));
      i++;
      continue;
    }
    if (c == 0x7d) {
      if (templateBraceStack.isNotEmpty &&
          templateBraceStack.last == braceDepth) {
        templateBraceStack.removeLast();
        braceDepth--;
        tokens.add(_JsTok(_JsTokKind.punct, '}', i, i + 1));
        final segStart = i++;
        scanTemplateSegment(segStart);
        continue;
      }
      if (braceDepth > 0) braceDepth--;
      tokens.add(_JsTok(_JsTokKind.punct, '}', i, i + 1));
      i++;
      continue;
    }

    tokens.add(_JsTok(_JsTokKind.punct, chStr, i, i + 1));
    i++;
  }

  return tokens;
}

int _findMatchingTok(
  List<_JsTok> tokens,
  int openIdx,
  String open,
  String close,
) {
  var depth = 0;
  for (var i = openIdx; i < tokens.length; i++) {
    final t = tokens[i];
    if (t.kind == _JsTokKind.punct) {
      if (t.text == open) {
        depth++;
      } else if (t.text == close) {
        depth--;
        if (depth == 0) return i;
      }
    }
  }
  return -1;
}

int _findMatchingOpenTok(
  List<_JsTok> tokens,
  int closeIdx,
  String open,
  String close,
) {
  var depth = 0;
  for (var i = closeIdx; i >= 0; i--) {
    final t = tokens[i];
    if (t.kind == _JsTokKind.punct) {
      if (t.text == close) {
        depth++;
      } else if (t.text == open) {
        depth--;
        if (depth == 0) return i;
      }
    }
  }
  return -1;
}

int _insertPosAfterBlockOpen(List<_JsTok> tokens, int braceIdx) {
  if (braceIdx + 1 < tokens.length &&
      tokens[braceIdx + 1].kind == _JsTokKind.string) {
    final lit = tokens[braceIdx + 1].text;
    if (lit == "'use strict'" || lit == '"use strict"') {
      if (braceIdx + 2 < tokens.length &&
          tokens[braceIdx + 2].kind == _JsTokKind.punct &&
          tokens[braceIdx + 2].text == ';') {
        return tokens[braceIdx + 2].end;
      }
      return tokens[braceIdx + 1].end;
    }
  }
  return tokens[braceIdx].end;
}

const _exprPrevContinuesPunct = <String>{
  '+',
  '-',
  '*',
  '/',
  '%',
  '=',
  '!',
  '~',
  '&',
  '|',
  '^',
  '<',
  '>',
  '?',
  ':',
  '.',
  '=>',
};

const _exprPrevContinuesKeywords = <String>{
  'typeof',
  'void',
  'delete',
  'new',
  'in',
  'instanceof',
  'await',
  'yield',
  'return',
  'throw',
  'else',
  'case',
};

const _exprCurrContinuesPunct = <String>{
  '.',
  '?',
  ':',
  '=',
  '&',
  '|',
  '^',
  '*',
  '/',
  '%',
  '<',
  '>',
  '=>',
  '+',
  '-',
  '(',
  '[',
  r'${',
};

const _exprCurrContinuesKeywords = <String>{'in', 'instanceof'};

class _JsEdit {
  const _JsEdit(this.start, this.end, this.priority, this.text);
  final int start;
  final int end;
  final int priority;
  final String text;
}

bool _hasNewlineBetween(String source, _JsTok prev, _JsTok curr) {
  final start = prev.end;
  final end = curr.start;
  if (start >= end) return false;
  for (var idx = start; idx < end; idx++) {
    final c = source.codeUnitAt(idx);
    if (c == 0x0a || c == 0x0d) return true;
  }
  return false;
}

bool _isTernaryQuestion(List<_JsTok> tokens, int idx) {
  final tok = tokens[idx];
  // Optional chaining `?.`
  if (idx + 1 < tokens.length &&
      tokens[idx + 1].kind == _JsTokKind.punct &&
      tokens[idx + 1].text == '.' &&
      tok.end == tokens[idx + 1].start) {
    return false;
  }
  // Nullish coalescing `??` / `??=` (either `?` of the pair)
  if (idx + 1 < tokens.length &&
      tokens[idx + 1].kind == _JsTokKind.punct &&
      tokens[idx + 1].text == '?' &&
      tok.end == tokens[idx + 1].start) {
    return false;
  }
  if (idx > 0 &&
      tokens[idx - 1].kind == _JsTokKind.punct &&
      tokens[idx - 1].text == '?' &&
      tokens[idx - 1].end == tok.start) {
    return false;
  }
  return true;
}

int _findArrowExprEnd(String source, List<_JsTok> tokens, int exprStart) {
  var depth = 0;
  var ternaryDepth = 0;
  for (var j = exprStart; j < tokens.length; j++) {
    final curr = tokens[j];
    if (depth == 0) {
      if (curr.kind == _JsTokKind.punct) {
        if (curr.text == ',' ||
            curr.text == ';' ||
            curr.text == ')' ||
            curr.text == ']' ||
            curr.text == '}') {
          return j - 1;
        }
        if (curr.text == ':' && ternaryDepth == 0) {
          return j - 1;
        }
      }
      if (j > exprStart) {
        final prev = tokens[j - 1];
        final isProp =
            prev.kind == _JsTokKind.punct && prev.text == '.';
        if (!isProp &&
            curr.kind == _JsTokKind.ident &&
            curr.text == 'else') {
          return j - 1;
        }
        if (_hasNewlineBetween(source, prev, curr)) {
          final prevContinues = (prev.kind == _JsTokKind.punct &&
                  _exprPrevContinuesPunct.contains(prev.text)) ||
              (prev.kind == _JsTokKind.ident &&
                  _exprPrevContinuesKeywords.contains(prev.text));
          if (!prevContinues) {
            final isTemplateCont = curr.kind == _JsTokKind.template ||
                (curr.kind == _JsTokKind.punct && curr.text == r'${');
            final isNotEq = curr.kind == _JsTokKind.punct &&
                curr.text == '!' &&
                j + 1 < tokens.length &&
                tokens[j + 1].kind == _JsTokKind.punct &&
                tokens[j + 1].text == '=' &&
                curr.end == tokens[j + 1].start;
            final currContinues = isTemplateCont ||
                isNotEq ||
                (curr.kind == _JsTokKind.punct &&
                    _exprCurrContinuesPunct.contains(curr.text)) ||
                (curr.kind == _JsTokKind.ident &&
                    _exprCurrContinuesKeywords.contains(curr.text));
            if (!currContinues) {
              return j - 1;
            }
          }
        }
      }
    }

    if (curr.kind == _JsTokKind.punct) {
      if (curr.text == '(' ||
          curr.text == '[' ||
          curr.text == '{' ||
          curr.text == r'${') {
        depth++;
      } else if (curr.text == ')' || curr.text == ']' || curr.text == '}') {
        if (depth > 0) depth--;
      } else if (depth == 0 && curr.text == '?') {
        if (_isTernaryQuestion(tokens, j)) {
          ternaryDepth++;
        }
      } else if (depth == 0 && curr.text == ':' && ternaryDepth > 0) {
        ternaryDepth--;
      }
    }
  }
  return tokens.length - 1;
}

/// Instruments every JS loop (`while`, `do..while`, `for`, `for..in`, `for..of`,
/// `for await..of`) and function/arrow/method entry with a lightweight
/// execution-budget tick call so infinite loops, unbraced iterators, and
/// recursive `try/catch` traps reliably unwind out of QuickJS `JS_Eval` and
/// allow the worker Isolate to exit cleanly.
String _instrumentGuoappJs(String source, String tickFnName) {
  if (source.contains(tickFnName)) {
    throw const FormatException('Reserved guard identifier in guoapp script');
  }
  final tokens = _tokenizeJs(source);
  final edits = <_JsEdit>[];
  final instrumentedBraces = <int>{};

  void guardBlockOpen(int braceIdx) {
    if (!instrumentedBraces.add(braceIdx)) return;
    final pos = _insertPosAfterBlockOpen(tokens, braceIdx);
    edits.add(_JsEdit(pos, pos, 0, ' $tickFnName();'));
  }

  bool isPropertyAccess(int idx) =>
      idx > 0 &&
      tokens[idx - 1].kind == _JsTokKind.punct &&
      tokens[idx - 1].text == '.';

  for (var i = 0; i < tokens.length; i++) {
    final tok = tokens[i];

    // 1. `while (cond)` and `do ... while (cond)`
    if (tok.kind == _JsTokKind.ident &&
        tok.text == 'while' &&
        !isPropertyAccess(i) &&
        i + 1 < tokens.length &&
        tokens[i + 1].kind == _JsTokKind.punct &&
        tokens[i + 1].text == '(') {
      final openIdx = i + 1;
      final closeIdx = _findMatchingTok(tokens, openIdx, '(', ')');
      if (closeIdx > openIdx + 1) {
        final openPos = tokens[openIdx].end;
        final closePos = tokens[closeIdx].start;
        edits.add(_JsEdit(openPos, openPos, 1 + openPos, '($tickFnName(), ('));
        edits.add(_JsEdit(closePos, closePos, -openPos, '))'));
      }
      continue;
    }

    // 2. `for (...)` (C-style, `for..in`, `for..of`, `for await..of`)
    if (tok.kind == _JsTokKind.ident &&
        tok.text == 'for' &&
        !isPropertyAccess(i)) {
      var openIdx = i + 1;
      if (openIdx < tokens.length &&
          tokens[openIdx].kind == _JsTokKind.ident &&
          tokens[openIdx].text == 'await') {
        openIdx++;
      }
      if (openIdx < tokens.length &&
          tokens[openIdx].kind == _JsTokKind.punct &&
          tokens[openIdx].text == '(') {
        final closeIdx = _findMatchingTok(tokens, openIdx, '(', ')');
        if (closeIdx > openIdx) {
          final semis = <int>[];
          int? ofIdx;
          int? inIdx;
          var depth = 0;
          for (var j = openIdx + 1; j < closeIdx; j++) {
            final inner = tokens[j];
            if (inner.kind == _JsTokKind.punct) {
              if (inner.text == '(' ||
                  inner.text == '[' ||
                  inner.text == '{' ||
                  inner.text == r'${') {
                depth++;
              } else if (inner.text == ')' ||
                  inner.text == ']' ||
                  inner.text == '}') {
                if (depth > 0) depth--;
              } else if (inner.text == ';' && depth == 0) {
                semis.add(j);
              }
            } else if (depth == 0 &&
                inner.kind == _JsTokKind.ident &&
                !isPropertyAccess(j)) {
              if (inner.text == 'of') {
                ofIdx = j;
              } else if (inner.text == 'in' && inIdx == null) {
                inIdx = j;
              }
            }
          }
          if (semis.length == 2) {
            final s1 = semis[0];
            final s2 = semis[1];
            if (s2 == s1 + 1) {
              final pos = tokens[s1].end;
              edits.add(_JsEdit(pos, pos, 0, ' ($tickFnName(), true)'));
            } else {
              final openPos = tokens[s1].end;
              final closePos = tokens[s2].start;
              edits.add(
                _JsEdit(openPos, openPos, 1 + openPos, ' ($tickFnName(), ('),
              );
              edits.add(_JsEdit(closePos, closePos, -openPos, '))'));
            }
          } else {
            // Guard the iterable/object in the header for both braced and
            // unbraced single-statement `for..of` / `for await..of` / `for..in`.
            final sepIdx = ofIdx ?? inIdx;
            if (sepIdx != null && sepIdx + 1 < closeIdx) {
              final wrapFn =
                  ofIdx != null ? '${tickFnName}_i' : '${tickFnName}_n';
              final openPos = tokens[sepIdx].end;
              final closePos = tokens[closeIdx].start;
              edits.add(
                _JsEdit(openPos, openPos, 1 + openPos, ' $wrapFn(('),
              );
              edits.add(_JsEdit(closePos, closePos, -openPos, '))'));
            }
            if (closeIdx + 1 < tokens.length) {
              final bodyStart = tokens[closeIdx + 1];
              if (bodyStart.kind == _JsTokKind.punct && bodyStart.text == '{') {
                guardBlockOpen(closeIdx + 1);
              } else if (bodyStart.kind == _JsTokKind.punct &&
                  bodyStart.text == ';') {
                edits.add(
                  _JsEdit(bodyStart.start, bodyStart.end, 0, '{$tickFnName();}'),
                );
              }
            }
          }
        }
      }
      continue;
    }

    // 3. `function [* ] [name] (...) {`
    if (tok.kind == _JsTokKind.ident &&
        tok.text == 'function' &&
        !isPropertyAccess(i)) {
      var cursor = i + 1;
      if (cursor < tokens.length &&
          tokens[cursor].kind == _JsTokKind.punct &&
          tokens[cursor].text == '*') {
        cursor++;
      }
      if (cursor < tokens.length && tokens[cursor].kind == _JsTokKind.ident) {
        cursor++;
      }
      if (cursor < tokens.length &&
          tokens[cursor].kind == _JsTokKind.punct &&
          tokens[cursor].text == '(') {
        final closeIdx = _findMatchingTok(tokens, cursor, '(', ')');
        if (closeIdx > cursor &&
            closeIdx + 1 < tokens.length &&
            tokens[closeIdx + 1].kind == _JsTokKind.punct &&
            tokens[closeIdx + 1].text == '{') {
          guardBlockOpen(closeIdx + 1);
        }
      }
      continue;
    }

    // 4. Arrow function block body `=> {` AND expression body `=> <expr>`
    if (tok.kind == _JsTokKind.punct &&
        tok.text == '=>' &&
        i + 1 < tokens.length) {
      if (tokens[i + 1].kind == _JsTokKind.punct &&
          tokens[i + 1].text == '{') {
        guardBlockOpen(i + 1);
      } else {
        final exprStart = i + 1;
        final exprEndIdx = _findArrowExprEnd(source, tokens, exprStart);
        if (exprEndIdx >= exprStart) {
          final openPos = tok.end;
          final closePos = tokens[exprEndIdx].end;
          edits.add(
            _JsEdit(openPos, openPos, 1 + openPos, ' ($tickFnName(), ('),
          );
          edits.add(_JsEdit(closePos, closePos, -openPos, '))'));
        }
      }
      continue;
    }

    // 5. Object/class shorthand methods: `foo(...) {`, `'foo'(...) {`, `0(...) {`, or `[expr](...) {`
    if (tok.kind == _JsTokKind.punct && tok.text == '(' && i > 0) {
      final closeIdx = _findMatchingTok(tokens, i, '(', ')');
      if (closeIdx > i &&
          closeIdx + 1 < tokens.length &&
          tokens[closeIdx + 1].kind == _JsTokKind.punct &&
          tokens[closeIdx + 1].text == '{') {
        final prev = tokens[i - 1];
        int? nameStartIdx;
        if (prev.kind == _JsTokKind.ident &&
            !_nonMethodKeywords.contains(prev.text)) {
          nameStartIdx = i - 1;
        } else if (prev.kind == _JsTokKind.string ||
            prev.kind == _JsTokKind.number) {
          nameStartIdx = i - 1;
        } else if (prev.kind == _JsTokKind.punct && prev.text == ']') {
          final openBracket = _findMatchingOpenTok(tokens, i - 1, '[', ']');
          if (openBracket >= 0) nameStartIdx = openBracket;
        }
        if (nameStartIdx != null && nameStartIdx > 0) {
          final beforeName = tokens[nameStartIdx - 1];
          final isMethodContext = (beforeName.kind == _JsTokKind.punct &&
                  const {'{', ',', ';', '}', '*', '#'}
                      .contains(beforeName.text)) ||
              (beforeName.kind == _JsTokKind.ident &&
                  const {'static', 'get', 'set', 'async'}
                      .contains(beforeName.text));
          if (isMethodContext) {
            guardBlockOpen(closeIdx + 1);
          }
        }
      }
    }
  }

  if (edits.isEmpty) return source;
  edits.sort((a, b) {
    final cmp = a.start.compareTo(b.start);
    if (cmp != 0) return cmp;
    final pCmp = a.priority.compareTo(b.priority);
    if (pCmp != 0) return pCmp;
    return a.end.compareTo(b.end);
  });

  final out = StringBuffer();
  var cursor = 0;
  for (final e in edits) {
    if (e.start < cursor) continue;
    out.write(source.substring(cursor, e.start));
    out.write(e.text);
    cursor = e.end;
  }
  out.write(source.substring(cursor));
  return out.toString();
}

// ============================================================================
// QuickJS Synchronous CommonJS + `host.*` Bootstrap Script
// ============================================================================

const String _guoappHostBootstrapJs = r'''
((__send) => {
  const __RawFunction = Function;
  const __Error = Error;
  const __dateNow = Date.now;
  const __jsonStringify = JSON.stringify;
  const __jsonParse = JSON.parse;
  const __Object = Object;
  const __defineProperty = Object.defineProperty;
  const __getPrototypeOf = Object.getPrototypeOf;
  const __Proxy = Proxy;
  const __ReflectApply = Reflect.apply;
  const __ReflectOwnKeys = Reflect.ownKeys;
  const __ReflectGetOwnPropertyDescriptor = Reflect.getOwnPropertyDescriptor;
  const __ReflectGetPrototypeOf = Reflect.getPrototypeOf;
  const __ReflectIsExtensible = Reflect.isExtensible;
  const __SymbolIterator = Symbol.iterator;
  const __SymbolAsyncIterator = Symbol.asyncIterator;

  const __disabledCodeGen = function() {
    throw new __Error('Dynamic code execution is disabled in guoapp sandbox');
  };
  delete globalThis.sendMessage;
  globalThis.console = undefined;
  globalThis.setTimeout = undefined;

  // Freeze all native function prototype constructors BEFORE overwriting
  // globalThis.Function so __RawFunction.prototype is the real native prototype.
  try {
    const fnProtos = [];
    try { fnProtos.push(__RawFunction.prototype); } catch (_) {}
    try { fnProtos.push(__getPrototypeOf(function() {})); } catch (_) {}
    try { fnProtos.push(__getPrototypeOf(() => {})); } catch (_) {}
    try { fnProtos.push(__getPrototypeOf(async function() {})); } catch (_) {}
    try { fnProtos.push(__getPrototypeOf(function*() {})); } catch (_) {}
    try { fnProtos.push(__getPrototypeOf(async function*() {})); } catch (_) {}
    for (let i = 0; i < fnProtos.length; i++) {
      const proto = fnProtos[i];
      if (proto) {
        try {
          __defineProperty(proto, 'constructor', {
            value: __disabledCodeGen,
            writable: false,
            configurable: false,
          });
        } catch (_) {}
      }
    }
  } catch (_) {}

  try {
    __defineProperty(globalThis, 'eval', {
      value: __disabledCodeGen,
      writable: false,
      configurable: false,
    });
  } catch (_) {}
  try {
    __defineProperty(globalThis, 'Function', {
      value: __disabledCodeGen,
      writable: false,
      configurable: false,
    });
  } catch (_) {}

  const __MAX_TICK_STEPS = 200000000;
  let __workerId = 0;
  let __tickSteps = 0;
  let __tickDeadline = 0;
  let __tickLastProbe = 0;
  let __tickAborted = false;
  let __tickAbortReason = null;

  function __beginBudget(timeoutMs) {
    const now = __dateNow();
    const ms = (typeof timeoutMs === 'number' && timeoutMs > 0) ? timeoutMs : 30000;
    __tickSteps = 0;
    __tickDeadline = now + ms;
    __tickLastProbe = now;
    __tickAborted = false;
    __tickAbortReason = null;
  }

  function __makeAbortError(reason) {
    const err = new __Error('Execution aborted: ' + reason);
    err.__guoappAbort = true;
    err.__guoappAbortReason = reason;
    if (reason === 'cancelled') err.__guoappCancelled = true;
    if (reason === 'revoked') err.__guoappRevoked = true;
    return err;
  }

  function __pingHost() {
    const raw = __send('guoapp_sync', '{"op":"util.ping","params":{"workerId":' + __workerId + '}}');
    const res = __jsonParse(raw);
    if (res && res.ok) return;
    const code = res && res.errorCode ? res.errorCode : 'timeout';
    const reason = code === 'revoked'
      ? 'revoked'
      : (code === 'cancelled' ? 'cancelled' : 'timeout');
    __tickAborted = true;
    __tickAbortReason = reason;
    throw __makeAbortError(reason);
  }

  function __guardTick() {
    if (__tickAborted) {
      throw __makeAbortError(__tickAbortReason || 'timeout');
    }
    const steps = ++__tickSteps;
    if ((steps & 1023) !== 0) return;
    const now = __dateNow();
    if (now >= __tickDeadline || steps >= __MAX_TICK_STEPS) {
      __tickAborted = true;
      __tickAbortReason = 'timeout';
      throw __makeAbortError('timeout');
    }
    if (now - __tickLastProbe >= 40 || now < __tickLastProbe || (steps & 131071) === 0) {
      __tickLastProbe = now;
      __pingHost();
    }
  }

  function __wrapIter(iterable) {
    __guardTick();
    if (iterable == null) return iterable;
    const syncIt = iterable[__SymbolIterator];
    const asyncIt = iterable[__SymbolAsyncIterator];
    if (typeof syncIt !== 'function' && typeof asyncIt !== 'function') {
      return iterable;
    }
    function wrapFactory(method) {
      return function() {
        __guardTick();
        const inner = __ReflectApply(method, iterable, []);
        if (!inner || typeof inner.next !== 'function') return inner;
        const innerNext = inner.next;
        const wrapped = {
          next(v) {
            __guardTick();
            return arguments.length
              ? __ReflectApply(innerNext, inner, [v])
              : __ReflectApply(innerNext, inner, []);
          },
        };
        if (typeof inner.return === 'function') {
          const innerReturn = inner.return;
          wrapped.return = function(v) {
            __guardTick();
            return arguments.length
              ? __ReflectApply(innerReturn, inner, [v])
              : __ReflectApply(innerReturn, inner, []);
          };
        }
        if (typeof inner.throw === 'function') {
          const innerThrow = inner.throw;
          wrapped.throw = function(e) {
            __guardTick();
            return __ReflectApply(innerThrow, inner, [e]);
          };
        }
        return wrapped;
      };
    }
    const out = {};
    if (typeof syncIt === 'function') {
      out[__SymbolIterator] = wrapFactory(syncIt);
    }
    if (typeof asyncIt === 'function') {
      out[__SymbolAsyncIterator] = wrapFactory(asyncIt);
    }
    return out;
  }

  function __wrapIn(target) {
    __guardTick();
    if (target == null) return target;
    const obj = (typeof target === 'object' || typeof target === 'function')
      ? target
      : __Object(target);
    return new __Proxy(obj, {
      ownKeys(t) {
        __guardTick();
        return __ReflectOwnKeys(t);
      },
      getOwnPropertyDescriptor(t, prop) {
        __guardTick();
        return __ReflectGetOwnPropertyDescriptor(t, prop);
      },
      getPrototypeOf(t) {
        __guardTick();
        const proto = __ReflectGetPrototypeOf(t);
        if (proto == null) return null;
        return __ReflectIsExtensible(t) ? __wrapIn(proto) : proto;
      },
    });
  }

  function __encodeErrorJson(errObj) {
    let out = '{"ok":false,"errorCode":' + __jsonStringify(errObj.errorCode || 'script_error');
    if (typeof errObj.failure === 'string') {
      out += ',"failure":' + __jsonStringify(errObj.failure);
    }
    if (typeof errObj.missing === 'string') {
      out += ',"missing":' + __jsonStringify(errObj.missing);
    }
    return out + '}';
  }

  const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const B64_LUT = new Int16Array(128).fill(-1);
  for (let i = 0; i < B64_CHARS.length; i++) B64_LUT[B64_CHARS.charCodeAt(i)] = i;
  B64_LUT[45] = 62; // '-'
  B64_LUT[95] = 63; // '_'

  function bytesToB64(input) {
    const bytes = toUint8Array(input);
    let out = '';
    const len = bytes.length;
    for (let i = 0; i < len; i += 3) {
      const a = bytes[i];
      const b = i + 1 < len ? bytes[i + 1] : 0;
      const c = i + 2 < len ? bytes[i + 2] : 0;
      const n = (a << 16) | (b << 8) | c;
      out += B64_CHARS[(n >>> 18) & 63];
      out += B64_CHARS[(n >>> 12) & 63];
      out += i + 1 < len ? B64_CHARS[(n >>> 6) & 63] : '=';
      out += i + 2 < len ? B64_CHARS[n & 63] : '=';
    }
    return out;
  }

  function b64ToBytes(str) {
    const cleaned = String(str == null ? '' : str).replace(/\s+/g, '');
    if (!cleaned.length) return new Uint8Array(0);
    let pad = 0;
    if (cleaned.endsWith('==')) pad = 2;
    else if (cleaned.endsWith('=')) pad = 1;
    const len = cleaned.length;
    const byteLen = Math.floor((len * 3) / 4) - pad;
    const out = new Uint8Array(Math.max(0, byteLen));
    let o = 0;
    for (let i = 0; i < len; i += 4) {
      const c0 = cleaned.charCodeAt(i);
      const c1 = i + 1 < len ? cleaned.charCodeAt(i + 1) : 61;
      const c2 = i + 2 < len ? cleaned.charCodeAt(i + 2) : 61;
      const c3 = i + 3 < len ? cleaned.charCodeAt(i + 3) : 61;
      const v0 = c0 < 128 ? B64_LUT[c0] : -1;
      const v1 = c1 < 128 ? B64_LUT[c1] : -1;
      const v2 = c2 === 61 ? 0 : (c2 < 128 ? B64_LUT[c2] : -1);
      const v3 = c3 === 61 ? 0 : (c3 < 128 ? B64_LUT[c3] : -1);
      if (v0 < 0 || v1 < 0 || v2 < 0 || v3 < 0) {
        throw new Error('Invalid base64 input');
      }
      const n = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3;
      if (o < out.length) out[o++] = (n >>> 16) & 0xff;
      if (o < out.length) out[o++] = (n >>> 8) & 0xff;
      if (o < out.length) out[o++] = n & 0xff;
    }
    return out;
  }

  function callSync(op, params) {
    const raw = __send('guoapp_sync', __jsonStringify({ op, params: params || {} }));
    const res = __jsonParse(raw);
    if (res && res.ok) return res.value;
    const err = new __Error(op + ' failed');
    err.__guoappErrorCode = res && res.errorCode ? res.errorCode : 'script_error';
    if (res && res.failure) err.__guoappFailure = res.failure;
    if (err.__guoappErrorCode === 'host_denied') err.__guoappHostDenied = true;
    if (err.__guoappErrorCode === 'cancelled') err.__guoappCancelled = true;
    if (err.__guoappErrorCode === 'revoked') err.__guoappRevoked = true;
    throw err;
  }

  function utf8Encode(text) {
    const b64 = callSync('local.crypto.utf8Encode', { text: String(text == null ? '' : text) });
    return b64ToBytes(b64);
  }

  function toUint8Array(input) {
    if (input instanceof Uint8Array) return input;
    if (input instanceof ArrayBuffer) return new Uint8Array(input);
    if (ArrayBuffer.isView(input)) {
      return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
    }
    if (Array.isArray(input)) return Uint8Array.from(input);
    if (typeof input === 'string') return utf8Encode(input);
    if (input == null) return new Uint8Array(0);
    return utf8Encode(String(input));
  }

  function toB64(input) {
    if (typeof input === 'string') {
      return callSync('local.crypto.utf8Encode', { text: input });
    }
    return bytesToB64(toUint8Array(input));
  }

  function httpStatusFailureName(status) {
    if (status === 403) return 'http403';
    if (status === 404) return 'http404';
    if (status === 429) return 'http429';
    if (status >= 500 && status < 600) return 'http5xx';
    return 'connect';
  }

  function assertSyncValue(val) {
    if (val != null && (typeof val === 'object' || typeof val === 'function') && typeof val.then === 'function') {
      throw new Error('Async Promise return is not supported in guoapp modules');
    }
    return val;
  }

  function buildElement(docId, snap) {
    const lowerKey = k => String(k).toLowerCase();
    const attrs = snap.attrs || {};
    const urls = snap.urls || {};
    const query = (css, first) => {
      const list = callSync('local.html.query', {
        doc: docId,
        node: snap.node,
        css: String(css),
        first: !!first,
      });
      return list.map(item => buildElement(docId, item));
    };
    return {
      tag: snap.tag || '',
      tagName: snap.tag || '',
      text: () => snap.text || '',
      ownText: () => snap.own || '',
      html: () => snap.html || '',
      outerHtml: () => snap.outer || '',
      data: () => snap.data || '',
      attr: name => {
        const k = lowerKey(name);
        return Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : '';
      },
      hasAttr: name => Object.prototype.hasOwnProperty.call(attrs, lowerKey(name)),
      attrs: () => ({ ...attrs }),
      absUrl: name => {
        const k = lowerKey(name);
        return Object.prototype.hasOwnProperty.call(urls, k) ? urls[k] : '';
      },
      select: css => query(css, false),
      find: css => query(css, false),
      querySelectorAll: css => query(css, false),
      selectFirst: css => query(css, true)[0] || null,
      findOne: css => query(css, true)[0] || null,
      querySelector: css => query(css, true)[0] || null,
    };
  }

  function buildDocument(docId) {
    const query = (css, first) => {
      const list = callSync('local.html.query', {
        doc: docId,
        css: String(css),
        first: !!first,
      });
      return list.map(item => buildElement(docId, item));
    };
    return {
      select: css => query(css, false),
      find: css => query(css, false),
      querySelectorAll: css => query(css, false),
      selectFirst: css => query(css, true)[0] || null,
      findOne: css => query(css, true)[0] || null,
      querySelector: css => query(css, true)[0] || null,
      text: () => {
        const root = query('html', true)[0] || query('body', true)[0];
        return root ? root.text() : '';
      },
      html: () => {
        const root = query('html', true)[0] || query('body', true)[0];
        return root ? root.html() : '';
      },
      outerHtml: () => {
        const root = query('html', true)[0] || query('body', true)[0];
        return root ? root.outerHtml() : '';
      },
    };
  }

  function normalizeFetchArgs(urlOrOpts, opts) {
    let url = '';
    let options = {};
    if (typeof urlOrOpts === 'string') {
      url = urlOrOpts;
      if (opts && typeof opts === 'object') options = { ...opts };
    } else if (urlOrOpts && typeof urlOrOpts === 'object') {
      options = { ...urlOrOpts };
      url = String(options.url || '');
    }

    const headers = {};
    if (options.headers && typeof options.headers === 'object') {
      for (const k of Object.keys(options.headers)) {
        if (options.headers[k] != null) headers[k] = String(options.headers[k]);
      }
    }
    if (options.referer && !Object.keys(headers).some(k => k.toLowerCase() === 'referer')) {
      headers['Referer'] = String(options.referer);
    }
    if (options.userAgent && !Object.keys(headers).some(k => k.toLowerCase() === 'user-agent')) {
      headers['User-Agent'] = String(options.userAgent);
    }
    if (options.cookie && !Object.keys(headers).some(k => k.toLowerCase() === 'cookie')) {
      headers['Cookie'] = String(options.cookie);
    }

    const params = {
      url,
      method: String(options.method || 'GET').toUpperCase(),
      headers,
      followRedirects: options.followRedirects !== false,
      rawBytes: options.binary === true || options.rawBytes === true || options.responseType === 'bytes',
    };
    if (typeof options.timeoutMs === 'number') params.timeoutMs = options.timeoutMs;
    else if (typeof options.timeout === 'number') {
      params.timeoutMs = options.timeout <= 60 ? options.timeout * 1000 : options.timeout;
    }
    if (typeof options.maxRedirects === 'number') params.maxRedirects = options.maxRedirects;

    if (options.body != null) {
      if (typeof options.body === 'string') {
        params.body = options.body;
      } else if (options.body instanceof Uint8Array || options.body instanceof ArrayBuffer || ArrayBuffer.isView(options.body)) {
        params.bodyBase64 = bytesToB64(options.body);
      } else if (typeof options.body === 'object') {
        const ctKey = Object.keys(headers).find(k => k.toLowerCase() === 'content-type');
        const ct = ctKey ? headers[ctKey].toLowerCase() : '';
        if (ct.includes('application/x-www-form-urlencoded')) {
          params.body = Object.keys(options.body)
            .map(k => encodeURIComponent(k) + '=' + encodeURIComponent(String(options.body[k] == null ? '' : options.body[k])))
            .join('&');
        } else {
          if (!ctKey) headers['Content-Type'] = 'application/json';
          params.body = JSON.stringify(options.body);
        }
      } else {
        params.body = String(options.body);
      }
    }
    return params;
  }

  function rewritePlaylistUrls(text, baseUrl) {
    if (!text || text.indexOf('#EXTM3U') === -1) return text;
    return text.split(/\r?\n/).map(line => {
      const trimmed = line.trim();
      if (!trimmed) return line;
      if (trimmed.startsWith('#')) {
        return line.replace(/URI="([^"]+)"/g, (_, uri) => {
          try {
            return 'URI="' + callSync('local.resolveUrl', { base: baseUrl, rel: uri }) + '"';
          } catch (_) {
            return 'URI="' + uri + '"';
          }
        });
      }
      try {
        return callSync('local.resolveUrl', { base: baseUrl, rel: trimmed });
      } catch (_) {
        return line;
      }
    }).join('\n');
  }

  let __manifest = null;
  let __modExports = null;
  let __hostObj = null;
  let __cachedCategories = null;
  let __initialized = false;

  function createHost(manifest) {
    const hostsList = Array.isArray(manifest.hosts) ? manifest.hosts.slice() : [];
    const host = {
      source: manifest.id,
      id: manifest.id,
      name: manifest.name,
      api: manifest.api,
      baseUrl: manifest.baseUrl || '',
      hosts: hostsList,

      dramaId(raw) {
        const s = String(raw == null ? '' : raw).trim();
        if (!s) return '';
        const prefix = manifest.id + ':';
        return s.startsWith(prefix) ? s : prefix + s;
      },

      chapterId(...parts) {
        const cleaned = parts
          .filter(p => p != null && String(p).trim() !== '')
          .map(p => String(p).trim());
        if (!cleaned.length) return '';
        if (cleaned.length === 1) {
          const prefix = manifest.id + ':';
          return cleaned[0].startsWith(prefix) ? cleaned[0] : prefix + cleaned[0];
        }
        return cleaned.join(':');
      },

      parseUrl(url) {
        return callSync('local.parseUrl', { url: String(url == null ? '' : url) });
      },

      resolveUrl(base, rel) {
        return callSync('local.resolveUrl', {
          base: String(base == null ? '' : base),
          rel: String(rel == null ? '' : rel),
        });
      },

      fetch(urlOrOpts, opts) {
        const params = normalizeFetchArgs(urlOrOpts, opts);
        const raw = callSync('http.fetch', params);
        const status = raw.status || 0;
        const headers = raw.headers || {};
        const resp = {
          status,
          ok: status >= 200 && status < 300,
          url: raw.url || params.url,
          headers,
          setCookies: raw.setCookies || [],
        };
        if (params.rawBytes) {
          const bytes = b64ToBytes(raw.bodyBase64 || '');
          resp.bodyBytes = bytes;
          resp.bytes = bytes;
          Object.defineProperty(resp, 'body', {
            enumerable: true,
            get() {
              return callSync('local.crypto.utf8Decode', { b64: raw.bodyBase64 || '' });
            },
          });
        } else {
          const text = raw.body || '';
          resp.body = text;
          resp.text = text;
          Object.defineProperty(resp, 'bodyBytes', {
            enumerable: true,
            get() {
              return utf8Encode(text);
            },
          });
        }
        return resp;
      },

      fetchText(urlOrOpts, opts) {
        const resp = host.fetch(urlOrOpts, opts);
        if (resp.status < 200 || resp.status >= 300) {
          const err = new Error('HTTP ' + resp.status);
          err.status = resp.status;
          err.__guoappFailure = httpStatusFailureName(resp.status);
          throw err;
        }
        return resp.body;
      },

      fetchJson(urlOrOpts, opts) {
        return JSON.parse(host.fetchText(urlOrOpts, opts));
      },

      fetchPlaylist(urlOrOpts, opts) {
        const resp = host.fetch(urlOrOpts, opts);
        if (resp.status < 200 || resp.status >= 300) {
          const err = new Error('HTTP ' + resp.status);
          err.status = resp.status;
          err.__guoappFailure = httpStatusFailureName(resp.status);
          throw err;
        }
        return rewritePlaylistUrls(resp.body, resp.url);
      },

      resolveRedirects(urlOrOpts, opts) {
        const params = normalizeFetchArgs(urlOrOpts, opts);
        const raw = callSync('http.resolveRedirects', {
          url: params.url,
          headers: params.headers,
          method: params.method,
          timeoutMs: params.timeoutMs,
        });
        if (opts && opts.detail === true) {
          return raw;
        }
        return raw.url || params.url;
      },

      prepareWebMedia(input, opts) {
        const options = opts && typeof opts === 'object' ? opts : {};
        const media = typeof input === 'string'
          ? { url: input }
          : (input && typeof input === 'object' ? { ...input } : {});
        if (media.url && options.resolveRedirects === true) {
          media.url = host.resolveRedirects(media.url, {
            headers: options.headers || media.headers,
            referer: options.referer || media.referer,
          });
        }
        if (options.referer && !media.referer) media.referer = String(options.referer);
        if (options.headers && typeof options.headers === 'object') {
          media.headers = { ...(media.headers || {}), ...options.headers };
        }
        if (options.credentials && typeof options.credentials === 'object') {
          media.credentials = { ...(media.credentials || {}), ...options.credentials };
        }
        if (options.quality && !media.quality) media.quality = options.quality;
        return media;
      },

      finishMedia(input, opts) {
        const media = host.prepareWebMedia(input, opts);
        return media;
      },

      preferredSite() {
        if (manifest.baseUrl) return manifest.baseUrl;
        const dyn = callSync('dynhosts.list', {});
        if (Array.isArray(dyn) && dyn.length > 0) {
          return 'https://' + dyn[0];
        }
        for (const h of hostsList) {
          if (typeof h === 'string' && !h.startsWith('*.')) {
            return 'https://' + h;
          }
        }
        return '';
      },

      dynamicHosts() {
        return callSync('dynhosts.list', {});
      },

      setDynamicHosts(hosts) {
        return callSync('dynhosts.register', { hosts: Array.isArray(hosts) ? hosts : [] });
      },

      registerDynamicHosts(hosts) {
        return callSync('dynhosts.register', { hosts: Array.isArray(hosts) ? hosts : [] });
      },

      parseHtml(html, baseUrl) {
        const docId = callSync('local.html.parse', {
          html: String(html == null ? '' : html),
          baseUrl: baseUrl == null ? '' : String(baseUrl),
        });
        return buildDocument(docId);
      },

      utf8Encode(str) {
        return utf8Encode(str);
      },

      utf8Decode(bytes) {
        if (typeof bytes === 'string') return bytes;
        return callSync('local.crypto.utf8Decode', { b64: bytesToB64(toUint8Array(bytes)) });
      },

      base64Encode(input) {
        return toB64(input);
      },

      base64Decode(str) {
        const b64 = callSync('local.crypto.base64Decode', { text: String(str == null ? '' : str) });
        return b64ToBytes(b64);
      },

      hexEncode(input) {
        return callSync('local.crypto.hexEncode', { b64: toB64(input) });
      },

      hexDecode(hex) {
        const b64 = callSync('local.crypto.hexDecode', { hex: String(hex == null ? '' : hex) });
        return b64ToBytes(b64);
      },

      randomBytes(len) {
        const b64 = callSync('local.crypto.randomBytes', { length: Number(len) || 0 });
        return b64ToBytes(b64);
      },

      md5(input) {
        return callSync('local.crypto.md5', { b64: toB64(input) });
      },

      sha1(input) {
        return callSync('local.crypto.sha1', { b64: toB64(input) });
      },

      sha256(input) {
        return callSync('local.crypto.sha256', { b64: toB64(input) });
      },

      hmacSha1(key, data) {
        return callSync('local.crypto.hmacSha1', { keyB64: toB64(key), dataB64: toB64(data) });
      },

      hmacSha256(key, data) {
        return callSync('local.crypto.hmacSha256', { keyB64: toB64(key), dataB64: toB64(data) });
      },

      aesCbcEncrypt(plaintext, key, iv, padded) {
        const b64 = callSync('local.crypto.aesCbcEncrypt', {
          dataB64: toB64(plaintext),
          keyB64: toB64(key),
          ivB64: toB64(iv),
          padded: padded !== false,
        });
        return b64ToBytes(b64);
      },

      aesCbcDecrypt(ciphertext, key, iv, padded) {
        const b64 = callSync('local.crypto.aesCbcDecrypt', {
          dataB64: toB64(ciphertext),
          keyB64: toB64(key),
          ivB64: toB64(iv),
          padded: padded !== false,
        });
        return b64ToBytes(b64);
      },

      aesGcmEncrypt(plaintext, key, iv, aad) {
        const b64 = callSync('local.crypto.aesGcmEncrypt', {
          dataB64: toB64(plaintext),
          keyB64: toB64(key),
          ivB64: toB64(iv),
          aadB64: aad == null ? '' : toB64(aad),
        });
        return b64ToBytes(b64);
      },

      aesGcmDecrypt(ciphertext, key, iv, aad, tag) {
        const b64 = callSync('local.crypto.aesGcmDecrypt', {
          dataB64: toB64(ciphertext),
          keyB64: toB64(key),
          ivB64: toB64(iv),
          aadB64: aad == null ? '' : toB64(aad),
          tagB64: tag == null ? '' : toB64(tag),
        });
        return b64ToBytes(b64);
      },

      gzip(input) {
        const b64 = callSync('local.crypto.gzip', { b64: toB64(input) });
        return b64ToBytes(b64);
      },

      gunzip(input) {
        const b64 = callSync('local.crypto.gunzip', { b64: toB64(input) });
        return b64ToBytes(b64);
      },

      preserveIntegers(rawJson) {
        return callSync('local.preserveIntegers', { json: String(rawJson == null ? '' : rawJson) });
      },

      cacheGet(key) {
        const raw = callSync('local.cache.get', { key: String(key) });
        if (raw == null) return null;
        try {
          return JSON.parse(raw);
        } catch (_) {
          return raw;
        }
      },

      cacheSet(key, value, ttl) {
        let ttlMs = null;
        if (typeof ttl === 'number' && ttl > 0) {
          // Support both seconds (typical small numbers) and milliseconds.
          ttlMs = ttl <= 86400 ? ttl * 1000 : ttl;
        }
        return callSync('local.cache.set', {
          key: String(key),
          value: JSON.stringify(value),
          ttlMs,
        });
      },

      cacheDelete(key) {
        return callSync('local.cache.delete', { key: String(key) });
      },

      loadState(name) {
        const raw = callSync('state.load', { name: String(name) });
        if (raw == null) return null;
        try {
          return JSON.parse(raw);
        } catch (_) {
          return raw;
        }
      },

      saveState(name, value) {
        if (value == null) {
          return callSync('state.remove', { name: String(name) });
        }
        return callSync('state.save', { name: String(name), value: JSON.stringify(value) });
      },

      removeState(name) {
        return callSync('state.remove', { name: String(name) });
      },

      exclusive(keyOrFn, maybeFn) {
        const fn = typeof keyOrFn === 'function' ? keyOrFn : maybeFn;
        if (typeof fn === 'function') return fn();
        return null;
      },

      reserve(keyOrFn, maybeFn) {
        const fn = typeof keyOrFn === 'function' ? keyOrFn : maybeFn;
        if (typeof fn === 'function') return fn();
        return true;
      },

      retries(fnOrOpts, optsOrFn) {
        let fn = typeof fnOrOpts === 'function' ? fnOrOpts : optsOrFn;
        let opts = typeof fnOrOpts === 'function' ? (optsOrFn || {}) : (fnOrOpts || {});
        if (typeof fn !== 'function') throw new Error('retries requires a function');
        const attempts = Math.max(1, Math.min(5, Number(opts.attempts || opts.max || opts.retries || 3)));
        const delayMs = Math.max(0, Math.min(2000, Number(opts.delayMs || opts.delay || 0)));
        let lastErr;
        for (let i = 0; i < attempts; i++) {
          try {
            return fn(i);
          } catch (err) {
            lastErr = err;
            if (err && (err.__guoappAbort || err.__guoappHostDenied || err.__guoappCancelled || err.__guoappRevoked || err.loginRequired === true)) {
              throw err;
            }
            if (i + 1 < attempts && delayMs > 0) {
              host.sleep(delayMs);
            }
          }
        }
        throw lastErr;
      },

      sleep(ms) {
        callSync('util.sleep', { ms: Number(ms) || 0 });
      },

      log() {
        callSync('util.log', {});
      },
    };
    return host;
  }

  function classifyError(err) {
    if (err && err.__guoappAbort === true) {
      return { ok: false, errorCode: err.__guoappAbortReason || 'timeout' };
    }
    if (err && (err.loginRequired === true || err.code === 'LOGIN_REQUIRED')) {
      return { ok: false, errorCode: 'login_required' };
    }
    if (err && err.__guoappHostDenied === true) {
      return { ok: false, errorCode: 'host_denied' };
    }
    if (err && err.__guoappCancelled === true) {
      return { ok: false, errorCode: 'cancelled' };
    }
    if (err && err.__guoappRevoked === true) {
      return { ok: false, errorCode: 'revoked' };
    }
    if (err && typeof err.__guoappFailure === 'string') {
      return { ok: false, errorCode: 'host_failure', failure: err.__guoappFailure };
    }
    return { ok: false, errorCode: 'script_error' };
  }

  function loadCategories() {
    if (__cachedCategories !== null) return __cachedCategories;
    if (typeof __modExports.categories !== 'function') {
      __cachedCategories = [];
      return __cachedCategories;
    }
    const raw = assertSyncValue(__modExports.categories(false));
    const list = Array.isArray(raw) ? raw : (raw && Array.isArray(raw.items) ? raw.items : []);
    __cachedCategories = list.map(item => {
      if (typeof item === 'string') return { id: item, name: item };
      if (item && typeof item === 'object') {
        const id = item.id != null ? String(item.id) : (item.value != null ? String(item.value) : '');
        const name = item.name != null ? String(item.name) : (item.title != null ? String(item.title) : id);
        return { id, name };
      }
      return null;
    }).filter(Boolean);
    return __cachedCategories;
  }

  function selectPopularCategory() {
    const cats = loadCategories();
    if (typeof __modExports.validCategory === 'function') {
      try {
        if (assertSyncValue(__modExports.validCategory('')) === true) {
          return { primary: '', fallback: cats.length ? cats[0].id : null };
        }
      } catch (_) {}
    }
    return { primary: cats.length ? cats[0].id : '', fallback: null };
  }

  function selectLatestCategory() {
    const cats = loadCategories();
    if (!cats.length) return '';
    const latestRe = /最新|最近|更新|全部|latest|recent|new|all/i;
    for (const c of cats) {
      if (latestRe.test(c.name) || latestRe.test(c.id)) return c.id;
    }
    return cats.length > 1 ? cats[1].id : cats[0].id;
  }

  function normalizeCatalogResult(raw) {
    if (Array.isArray(raw)) return { items: raw, hasMore: false };
    if (!raw || typeof raw !== 'object') throw new Error('Invalid catalog result');
    return {
      items: Array.isArray(raw.items) ? raw.items : [],
      hasMore: Boolean(raw.hasMore),
    };
  }

  __defineProperty(globalThis, '__guoappInit', {
    writable: false,
    configurable: false,
    value(manifest, code, tickFnName, workerId, timeoutMs) {
      if (__initialized) {
        return '{"ok":false,"errorCode":"already_initialized"}';
      }
      __initialized = true;
      try {
        __workerId = typeof workerId === 'number' ? workerId : 1;
        __beginBudget(timeoutMs);
        __manifest = manifest;
        __hostObj = createHost(manifest);
        __cachedCategories = null;
        const moduleObj = { exports: {} };
        const wrapIterName = tickFnName + '_i';
        const wrapInName = tickFnName + '_n';
        const p0 = tickFnName + '_p0';
        const p1 = tickFnName + '_p1';
        const p2 = tickFnName + '_p2';
        const factory = new __RawFunction(
          p0,
          p1,
          p2,
          'const ' +
            tickFnName + ' = ' + p0 + ', ' +
            wrapIterName + ' = ' + p1 + ', ' +
            wrapInName + ' = ' + p2 + ';\n' +
            'return function(module, exports, host) {\n' +
            code +
            '\n};',
        );
        const fn = factory(__guardTick, __wrapIter, __wrapIn);
        fn(moduleObj, moduleObj.exports, __hostObj);
        __modExports = moduleObj.exports;
        if (!__modExports || (typeof __modExports !== 'object' && typeof __modExports !== 'function')) {
          return '{"ok":false,"errorCode":"invalid_exports"}';
        }
        return '{"ok":true}';
      } catch (err) {
        return __encodeErrorJson(classifyError(err));
      }
    },
  });

  __defineProperty(globalThis, '__guoappInvoke', {
    writable: false,
    configurable: false,
    value(action, args, timeoutMs) {
      try {
        __beginBudget(timeoutMs);
        if (!__modExports) {
          return '{"ok":false,"errorCode":"script_error"}';
        }
        if (action === 'verifyExports') {
          const required = ['categories', 'catalogPage', 'detail', 'resolveMedia'];
          const caps = Array.isArray(__manifest.capabilities) ? __manifest.capabilities : [];
          if (caps.includes('search')) required.push('search');
          for (const name of required) {
            if (typeof __modExports[name] !== 'function') {
              return __encodeErrorJson({ errorCode: 'missing_export', missing: name });
            }
          }
          return '{"ok":true}';
        }

        if (action === 'getPopular') {
          const page = args.page || 1;
          const { primary, fallback } = selectPopularCategory();
          let res = normalizeCatalogResult(assertSyncValue(__modExports.catalogPage(page, primary)));
          if (page === 1 && res.items.length === 0 && fallback != null && fallback !== primary) {
            res = normalizeCatalogResult(assertSyncValue(__modExports.catalogPage(page, fallback)));
          }
          return __jsonStringify({ ok: true, data: res });
        }

        if (action === 'getLatest') {
          const page = args.page || 1;
          const cat = selectLatestCategory();
          const res = normalizeCatalogResult(assertSyncValue(__modExports.catalogPage(page, cat)));
          return __jsonStringify({ ok: true, data: res });
        }

        if (action === 'search') {
          const page = args.page || 1;
          const keyword = String(args.keyword == null ? '' : args.keyword);
          if (typeof __modExports.search !== 'function') {
            return '{"ok":true,"data":{"items":[],"hasMore":false}}';
          }
          const res = normalizeCatalogResult(assertSyncValue(__modExports.search(page, keyword)));
          return __jsonStringify({ ok: true, data: res });
        }

        if (action === 'getDetail') {
          const res = assertSyncValue(__modExports.detail(String(args.sourceId)));
          if (!res || typeof res !== 'object') {
            return '{"ok":false,"errorCode":"script_error"}';
          }
          return __jsonStringify({ ok: true, data: res });
        }

        if (action === 'resolveMedia') {
          const res = assertSyncValue(__modExports.resolveMedia(args.task));
          if (!res || typeof res !== 'object') {
            return '{"ok":false,"errorCode":"script_error"}';
          }
          return __jsonStringify({ ok: true, data: res });
        }

        return '{"ok":false,"errorCode":"unsupported_action"}';
      } catch (err) {
        return __encodeErrorJson(classifyError(err));
      }
    },
  });
})(sendMessage);
''';
