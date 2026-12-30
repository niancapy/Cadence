import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io'
    show File, FileSystemEntity, FileSystemException, InternetAddress;
import 'dart:math' show Random, max, min;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../comic/comic_models.dart' as comic;
import '../protocol/ws_models.dart';
import 'default_extension_repos.dart';
import 'guoapp_host_bridge.dart';
import 'guoapp_models.dart';
import 'guoapp_network_guard.dart';
import 'guoapp_zip_reader.dart';
import 'js_plugin_runtime.dart';
import 'plugin_models.dart';
import '../platform/site_webview_bridge.dart';
import '../platform/secret_box_bridge.dart';
import 'plugin_archive_service.dart';
import 'plugin_cookie_jar.dart';
import 'plugin_rate_limiter.dart';
import 'plugin_source_settings_store.dart';
import 'plugin_http.dart';

typedef _Entry = ({
  PluginManifest manifest,
  Uri script,
  String? rawScriptPath,
  String? generation,
  GuoappIndexEntry? guoappEntry,
});
typedef PluginEnablementChange = ({String? repoUrl, String id, bool enabled});

/// Parsed local `guoapp` module preview prepared prior to explicit commit.
@immutable
class GuoappPreparedImport {
  final GuoappModuleBundle bundle;
  final String sourceHint;
  final bool willOverwriteExisting;
  final String? existingVersion;

  const GuoappPreparedImport({
    required this.bundle,
    required this.sourceHint,
    this.willOverwriteExisting = false,
    this.existingVersion,
  });
}

/// The playing hub owns its source order, even when several hubs share storage.
abstract interface class LegacyVideoCatalog {
  int get catalogRevision;
  bool get showNsfw;
  bool isVideoSourceAdult(String repoUrl, String pluginId);
  ({String repoUrl, bool enabled})? legacyVideoSource(String pluginId);
}

String _cacheKey(_Entry entry) {
  final plugin = entry.manifest;
  final identity = [
    plugin.repoUrl,
    plugin.id,
    plugin.version,
    entry.script.toString(),
    if (plugin.type == 'comic') plugin.name,
    if (entry.generation != null) entry.generation,
  ];
  return 'plugin.script:${jsonEncode(identity)}';
}

bool _isNewer(String latest, String current) =>
    isNewerPluginVersion(latest, current);

class RepositoryNotSubscribedError extends StateError {
  RepositoryNotSubscribedError() : super('Repository not subscribed');
}

class PluginDisabledError extends StateError {
  PluginDisabledError(String id) : super('插件「$id」已禁用，请先在插件中心启用');
}

class ObsoletePluginUpdateError extends StateError {
  ObsoletePluginUpdateError(super.message);
}

class PluginRepositoryService extends ChangeNotifier {
  // A null key component matches every plugin in a repo, or every repo for an ID.
  static final _revisions = <(String?, String?), int>{};

  String _repoKey(String repoUrl) =>
      repoUrl.isEmpty || repoUrl == PluginManifest.localRepoUrl
          ? repoUrl
          : pluginHttpUri(repoUrl).toString();

  int registrationGeneration(String repoUrl, String id) {
    final repo = _repoKey(repoUrl);
    return [
      _revisions[(repo, id)] ?? 0,
      _revisions[(repo, null)] ?? 0,
      _revisions[(null, id)] ?? 0,
      if (repo != PluginManifest.localRepoUrl) _revisions[(null, null)] ?? 0,
    ].reduce(max);
  }

  void _changed(String? repo, String? id) {
    _revisions[(repo, id)] = ++_nextGeneration;
    if (!_disposed) notifyListeners();
  }

  static const _indexPrefix = 'plugin.index:';
  static const _localPrefix = 'plugin.local:';
  static const _enablementPrefix = 'plugin.enabled:';
  static const int maxConcurrentSearches = 4;
  static Completer<void>? _pendingChange;
  static int _nextGeneration = 0;
  static final _pendingSubscriptions = <Uri, int>{};
  final _refreshedAtMs = <String, int>{};
  bool _subscriptionsBlocked = false;
  final _roomInstalls = StreamController<PluginManifest>.broadcast(sync: true);
  Stream<PluginManifest> get roomInstalls => _roomInstalls.stream;
  final _enablementChanges =
      StreamController<PluginEnablementChange>.broadcast(sync: true);
  Stream<PluginEnablementChange> get enablementChanges =>
      _enablementChanges.stream;

  bool _showNsfw = false;
  bool _disposed = false;
  final _adultSources = <(String, String)>{};
  final _adultTransferTokens = <CancelToken>{};
  final _activeSubscribeTokens = <CancelToken>{};
  int _visibilityRevision = 0;
  bool get showNsfw => _showNsfw;
  int get visibilityRevision => _visibilityRevision;

  bool isKnownAdultSource(String repoUrl, String pluginId) {
    if (repoUrl.isEmpty) return false;
    try {
      return _adultSources.contains((_repoKey(repoUrl), pluginId));
    } on FormatException {
      return _adultSources.contains((repoUrl, pluginId));
    }
  }

  static bool _isAdultPlugin(PluginManifest plugin) =>
      plugin.nsfw || plugin.contentWarning == 'nsfw';

  Object? _lastAdultRevocationError;
  Future<void> _lastAdultRevocationFuture = Future<void>.value();

  Object? get lastAdultRevocationError => _lastAdultRevocationError;
  Future<void> get lastAdultRevocationFuture => _lastAdultRevocationFuture;

  set showNsfw(bool value) {
    if (_showNsfw != value) {
      unawaited(setShowNsfw(value).catchError((Object _, StackTrace __) {}));
    }
  }

  Future<void> setShowNsfw(bool value) async {
    if (_showNsfw == value) {
      if (!value) await _lastAdultRevocationFuture;
      return;
    }
    _showNsfw = value;
    _visibilityRevision++;
    _lastAdultRevocationError = null;
    if (!value) {
      for (final source in _adultSources) {
        _revisions[source] = ++_nextGeneration;
      }
      _adultSources.clear();
      final tokens = _adultTransferTokens.toList();
      _adultTransferTokens.clear();
      for (final token in tokens) {
        if (!token.isCancelled) {
          token.cancel('nsfw_disabled');
        }
      }
      final op = _revokeAdultSourcesSerialized();
      _lastAdultRevocationFuture = op;
      unawaited(op.then((_) {}, onError: (Object _, StackTrace __) {}));
      if (!_disposed) notifyListeners();
      await op;
      return;
    }
    _lastAdultRevocationFuture = Future<void>.value();
    if (!_disposed) notifyListeners();
  }

  Future<void> _revokeAdultSourcesSerialized() async {
    try {
      await _serialized(() async {
        final seen = <String>{};
        final sources = <PluginManifest>[];
        for (final plugin in [
          ...await listCatalogPlugins(),
          ...await listInstalledPlugins(),
        ]) {
          if (_isAdultPlugin(plugin) && seen.add(_scope(plugin))) {
            sources.add(plugin);
          }
        }
        if (sources.isEmpty) return;
        Object? firstError;
        StackTrace? firstStack;
        try {
          await settingsStore.revokeNsfw(sources);
        } catch (error, stack) {
          firstError ??= error;
          firstStack ??= stack;
        }
        for (final source in sources) {
          try {
            await _clearNetwork(source);
          } catch (error, stack) {
            firstError ??= error;
            firstStack ??= stack;
          }
        }
        if (firstError != null) {
          Error.throwWithStackTrace(firstError, firstStack!);
        }
      });
    } catch (error) {
      _lastAdultRevocationError = error;
      if (!_disposed) notifyListeners();
      rethrow;
    }
  }

  Future<T> _runWithTransferCancelToken<T>(
    bool isAdult,
    CancelToken? externalToken,
    Future<T> Function(CancelToken? token) action,
  ) async {
    if (externalToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    if (!isAdult) {
      return action(externalToken);
    }
    final linked = CancelToken();
    _adultTransferTokens.add(linked);
    if (externalToken != null) {
      unawaited(externalToken.whenCancel.then((_) {
        if (!linked.isCancelled) {
          linked.cancel('external_cancelled');
        }
      }));
    }
    try {
      return await action(linked);
    } finally {
      _adultTransferTokens.remove(linked);
    }
  }

  final Dio _dio;
  final SharedPreferencesAsync _storage;
  final bool _ownsDio;
  final GuoappHostLookup? _guoappHostLookup;
  final bool _allowGuoappLoopbackForTest;
  final Duration _guoappCallTimeout;

  late final PluginCookieJar cookieJar;
  late final PluginArchiveHost _archives;
  PluginArchiveService get archiveService => _archives.service;
  final PluginHostRateLimiter rateLimiter;
  late final PluginSourceSettingsStore settingsStore;
  final SiteWebViewBridge siteWebViewBridge;

  PluginRepositoryService({
    PluginCookieJar? cookieJar,
    PluginArchiveService? archiveService,
    SecretBoxBridge secretBox = const SecretBoxBridge(),
    PluginHostRateLimiter? rateLimiter,
    PluginSourceSettingsStore? settingsStore,
    this.siteWebViewBridge = const SiteWebViewBridge(),
    Dio? dio,
    SharedPreferencesAsync? storage,
    GuoappHostLookup? guoappHostLookup,
    @visibleForTesting bool allowGuoappLoopbackForTest = false,
    @visibleForTesting Duration guoappCallTimeout = const Duration(seconds: 30),
  })  : rateLimiter = rateLimiter ?? PluginHostRateLimiter(),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 25),
            )),
        _ownsDio = dio == null,
        _storage = storage ?? SharedPreferencesAsync(),
        _guoappHostLookup = guoappHostLookup,
        _allowGuoappLoopbackForTest = allowGuoappLoopbackForTest,
        _guoappCallTimeout = guoappCallTimeout {
    this.cookieJar = cookieJar ?? PluginCookieJar(_storage);
    this.settingsStore =
        settingsStore ?? _DeferredSettings(_storage, secretBox);
    _archives = PluginArchiveHost(_dio, this.cookieJar, this.rateLimiter,
        service: archiveService);
  }

  static bool _shouldFallbackToMirror(Object error, CancelToken? cancelToken) {
    if (cancelToken?.isCancelled == true) return false;
    if (error is TimeoutException) return true;
    if (error is DioException) {
      if (CancelToken.isCancel(error)) return false;
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return true;
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          return code != null && code >= 500 && code < 600;
        case DioExceptionType.unknown:
          return error.response == null;
        case DioExceptionType.badCertificate:
        case DioExceptionType.cancel:
        default:
          return false;
      }
    }
    return false;
  }

  Future<String> _fetch(
    Uri url, {
    String? rawSource,
    CancelToken? cancelToken,
  }) async {
    if (_disposed || cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final candidates = DefaultExtensionRepos.transportCandidatesFor(
      url,
      rawSource: rawSource,
    );
    Object? lastError;
    StackTrace? lastStack;
    for (var i = 0; i < candidates.length; i++) {
      if (_disposed || cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      final candidate = candidates[i];
      final hasNext = i + 1 < candidates.length;
      try {
        final response = await _dio
            .getUri<String>(candidate,
                cancelToken: cancelToken,
                options: Options(
                  responseType: ResponseType.plain,
                  followRedirects: false,
                ))
            .timeout(const Duration(seconds: 30));
        final code = response.statusCode;
        if (code == 200 && response.data != null) {
          return response.data!;
        }
        final statusError = StateError('Plugin repository HTTP $code');
        if (hasNext && code != null && code >= 500 && code < 600) {
          lastError = statusError;
          lastStack = StackTrace.current;
          continue;
        }
        throw statusError;
      } on Object catch (error, stack) {
        if (hasNext && _shouldFallbackToMirror(error, cancelToken)) {
          lastError = error;
          lastStack = stack;
          continue;
        }
        rethrow;
      }
    }
    Error.throwWithStackTrace(
      lastError ?? StateError('Plugin repository fetch failed'),
      lastStack ?? StackTrace.current,
    );
  }

  Future<Uint8List> _downloadBytes(
    Uri url, {
    required int maxBytes,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final linked = CancelToken();
    var oversized = false;
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) {
        if (!linked.isCancelled) linked.cancel('external_cancelled');
      }));
    }
    try {
      final response = await _dio
          .getUri<dynamic>(
            url,
            cancelToken: linked,
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: false,
            ),
            onReceiveProgress: (received, total) {
              if (received > maxBytes || (total > 0 && total > maxBytes)) {
                oversized = true;
                if (!linked.isCancelled) linked.cancel('size_limit_exceeded');
              }
            },
          )
          .timeout(const Duration(seconds: 30));
      final data = response.data;
      if (response.statusCode != 200 || data == null) {
        throw StateError('Plugin repository HTTP ${response.statusCode}');
      }
      final Uint8List bytes;
      if (data is Uint8List) {
        bytes = data;
      } else if (data is List<int>) {
        bytes = Uint8List.fromList(data);
      } else if (data is String) {
        bytes = Uint8List.fromList(utf8.encode(data));
      } else {
        throw const FormatException('Unexpected download payload');
      }
      if (bytes.isEmpty || bytes.length > maxBytes) {
        throw const FormatException('Downloaded file exceeds size limit');
      }
      return bytes;
    } on DioException catch (error) {
      if (oversized) {
        throw const FormatException('Downloaded file exceeds size limit');
      }
      if (CancelToken.isCancel(error) && cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      rethrow;
    }
  }

  Future<void> _verifyPublicHttpsHost(Uri uri) async {
    var host = uri.host.toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (_allowGuoappLoopbackForTest && (host == '127.0.0.1' || host == '::1')) {
      return;
    }
    if (GuoappNetworkGuard.isBlockedHostname(host)) {
      throw const FormatException('URL host blocked by SSRF policy');
    }
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      if (!GuoappNetworkGuard.isPublicIpAddress(literal)) {
        throw const FormatException('Target IP is not public');
      }
      return;
    }
    final lookup = _guoappHostLookup ?? InternetAddress.lookup;
    final addresses = await lookup(host);
    if (addresses.isEmpty) {
      throw const FormatException('DNS lookup returned no addresses');
    }
    for (final addr in addresses) {
      if (!GuoappNetworkGuard.isPublicIpAddress(addr)) {
        throw const FormatException('Host resolved to non-public IP address');
      }
    }
  }

  Future<String> _download(_Entry entry, {CancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    if (entry.manifest.isGuoapp) {
      final ge = entry.guoappEntry;
      if (ge == null) {
        throw const FormatException('Missing guoapp index metadata');
      }
      final indexUri = pluginHttpUri(entry.manifest.repoUrl);
      final manifestUri = ge.resolveFileUri(indexUri, 'manifest.json');
      final mainJsUri = ge.resolveFileUri(indexUri, 'main.js');
      final manifestBytes = await _downloadBytes(
        manifestUri,
        maxBytes: GuoappZipReader.maxManifestBytes,
        cancelToken: cancelToken,
      );
      final mainJsBytes = await _downloadBytes(
        mainJsUri,
        maxBytes: GuoappZipReader.maxMainJsBytes,
        cancelToken: cancelToken,
      );
      final bundle = GuoappModuleBundle.fromRawPair(
        manifestBytes: manifestBytes,
        codeBytes: mainJsBytes,
        expectedManifestSha256: ge.manifestSha256,
        expectedMainJsSha256: ge.mainJsSha256,
      );
      final declared = bundle.manifest.toPluginManifest(
        repoUrl: entry.manifest.repoUrl,
        mainJsSha256: bundle.mainJsSha256,
      );
      if (bundle.manifest.id != ge.id ||
          bundle.manifest.version != ge.version ||
          bundle.manifest.api != ge.api ||
          bundle.manifest.adult != ge.adult ||
          bundle.manifest.adult != entry.manifest.nsfw ||
          (declared.name != entry.manifest.name &&
              bundle.manifest.name != ge.name)) {
        throw const FormatException('Plugin manifest differs from index');
      }
      return bundle.encode();
    }
    if (entry.manifest.schemaVersion == 1) {
      return _fetch(
        entry.script,
        rawSource: entry.rawScriptPath,
        cancelToken: cancelToken,
      );
    }
    final candidates = DefaultExtensionRepos.transportCandidatesFor(
      entry.script,
      rawSource: entry.rawScriptPath,
    );
    List<int>? bytes;
    Object? lastError;
    StackTrace? lastStack;
    for (var i = 0; i < candidates.length; i++) {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      final candidate = candidates[i];
      final hasNext = i + 1 < candidates.length;
      try {
        final response = await _dio
            .getUri<dynamic>(candidate,
                cancelToken: cancelToken,
                options: Options(
                  responseType: ResponseType.bytes,
                  followRedirects: false,
                ))
            .timeout(const Duration(seconds: 30));
        final code = response.statusCode;
        final data = response.data;
        if (code == 200 && data != null) {
          bytes = data is String ? utf8.encode(data) : data as List<int>;
          break;
        }
        final statusError = StateError('Plugin repository HTTP $code');
        if (hasNext && code != null && code >= 500 && code < 600) {
          lastError = statusError;
          lastStack = StackTrace.current;
          continue;
        }
        throw statusError;
      } on Object catch (error, stack) {
        if (hasNext && _shouldFallbackToMirror(error, cancelToken)) {
          lastError = error;
          lastStack = stack;
          continue;
        }
        rethrow;
      }
    }
    if (bytes == null) {
      Error.throwWithStackTrace(
        lastError ?? StateError('Plugin script download failed'),
        lastStack ?? StackTrace.current,
      );
    }
    if (sha256.convert(bytes).toString() != entry.manifest.sha256) {
      throw const FormatException('Plugin SHA-256 mismatch');
    }
    // Preserve a leading UTF-8 BOM in the string cache for later byte checks.
    final code = utf8.decode(bytes);
    return bytes.length >= 3 &&
            bytes[0] == 0xef &&
            bytes[1] == 0xbb &&
            bytes[2] == 0xbf
        ? '\ufeff$code'
        : code;
  }

  @visibleForTesting
  Future<String> downloadPluginScriptForTest({
    required String repoUrl,
    required String pluginId,
    CancelToken? cancelToken,
  }) async {
    final repo = pluginHttpUri(repoUrl);
    final index = await _subscribedIndex(repo);
    final entry = _subscribedPlugin(repo, index, pluginId, explicit: true);
    return _download(entry, cancelToken: cancelToken);
  }

  GuoappIndexEntry _guoappEntryFromStored(Map<String, dynamic> map) {
    final id = map['id'];
    final name = map['name'];
    final version = map['version'];
    final description = map['description'] ?? '';
    final api = map['api'];
    final adult = map['adult'];
    final repo = map['repo'];
    final tag = map['tag'];
    final manifestSha256 = map['manifestSha256'];
    final mainJsSha256 = map['mainJsSha256'];
    if (id is! String ||
        name is! String ||
        version is! String ||
        description is! String ||
        api is! int ||
        adult is! bool ||
        repo is! String ||
        tag is! String ||
        manifestSha256 is! String ||
        mainJsSha256 is! String) {
      throw const FormatException('Invalid stored guoapp index entry');
    }
    return GuoappIndexEntry(
      id: id,
      name: name,
      version: version,
      description: description,
      api: api,
      adult: adult,
      repo: repo,
      tag: tag,
      manifestSha256: manifestSha256,
      mainJsSha256: mainJsSha256,
    );
  }

  Map<String, dynamic> _normalizeIndexPayload(Uri repo, String rawIndex) {
    final decoded = jsonDecode(rawIndex);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid plugin index');
    }
    if (GuoappIndexParser.isGuoappIndex(decoded)) {
      if (repo.scheme != 'https' ||
          repo.hasFragment ||
          !repo.path.endsWith('.json') ||
          repo.hasQuery) {
        throw const FormatException('Invalid extension repository');
      }
      final guoappEntries = GuoappIndexParser.parse(rawIndex);
      return <String, dynamic>{
        'schemaVersion': 2,
        'repoFormat': 'guoapp',
        'repo': <String, dynamic>{
          'id': 'guoapp.${repo.host.toLowerCase()}',
          'name': repo.host,
          'shortName': 'guoapp',
        },
        'plugins': [
          for (final ge in guoappEntries)
            <String, dynamic>{
              ...ge.toPluginManifest(repoUrl: repo.toString()).toJson(),
              'scriptUrl': ge.resolveFileUri(repo, 'main.js').toString(),
            },
        ],
        '_guoappEntries': {
          for (final ge in guoappEntries) ge.id: ge.toJson(),
        },
      };
    }
    return decoded;
  }

  _Entry _entry(
    Uri repo,
    dynamic item,
    int schema, {
    String? generation,
    GuoappIndexEntry? guoappEntry,
  }) {
    if (item is! Map<String, dynamic>) {
      throw const FormatException('Invalid plugin entry');
    }
    final manifest = PluginManifest.validated(item, repoUrl: repo.toString());
    final path = item['scriptUrl'] ?? item['script_url'];
    if (manifest.schemaVersion != schema ||
        (schema == 2 && manifest.sha256.isEmpty) ||
        path is! String ||
        path.trim().isEmpty ||
        (item.containsKey('scriptUrl') &&
            item.containsKey('script_url') &&
            item['script_url'] != item['scriptUrl']) ||
        RegExp(r'[\s\\#]|^(?:[^:/]+:)?//[^/]*@').hasMatch(path)) {
      throw const FormatException('Invalid plugin entry');
    }
    final script = pluginHttpUri(path, base: repo);
    if (script.scheme != 'https' ||
        script.origin != repo.origin ||
        script.hasFragment) {
      throw const FormatException('Invalid script URL');
    }
    return (
      manifest: manifest,
      script: script,
      rawScriptPath: path,
      generation: generation,
      guoappEntry: guoappEntry,
    );
  }

  Map<String, _Entry> _parse(Uri repo, String index,
      {bool installedOnly = false}) {
    final data = _normalizeIndexPayload(repo, index);
    if (data['plugins'] is! List) {
      throw const FormatException('Invalid plugin index');
    }
    final schema =
        data.containsKey('schemaVersion') ? data['schemaVersion'] : 1;
    if (schema is! int || (schema != 1 && schema != 2)) {
      throw const FormatException('Unsupported index version');
    }
    final storedGuoapp = <String, GuoappIndexEntry>{};
    if (data['_guoappEntries'] is Map) {
      for (final pair in (data['_guoappEntries'] as Map).entries) {
        if (pair.key is String && pair.value is Map) {
          storedGuoapp[pair.key as String] = _guoappEntryFromStored(
            Map<String, dynamic>.from(pair.value as Map),
          );
        }
      }
    }
    if (schema == 2) {
      final meta = data['repo'];
      if (meta is! Map ||
          ['id', 'name'].any((key) =>
              meta[key] is! String || (meta[key] as String).trim().isEmpty) ||
          !repo.path.endsWith('.json') ||
          repo.hasQuery) {
        throw const FormatException('Invalid extension repository');
      }
      if (installedOnly) {
        final installed = data['_installed'] as Map<String, dynamic>;
        final registrations = <String, _Entry>{};
        for (final pair in installed.entries) {
          final record = pair.value;
          if (record == null) continue;
          if (record is! Map<String, dynamic> ||
              record['id'] != pair.key ||
              record['_generation'] is! String) {
            throw const FormatException('Invalid extension registration');
          }
          GuoappIndexEntry? ge;
          if (record['_guoappEntry'] is Map) {
            ge = _guoappEntryFromStored(
              Map<String, dynamic>.from(record['_guoappEntry'] as Map),
            );
          } else {
            ge = storedGuoapp[pair.key];
          }
          registrations[pair.key] = _entry(
            repo,
            record,
            2,
            generation: record['_generation'],
            guoappEntry: ge,
          );
        }
        return registrations;
      }
    }
    final entries = <String, _Entry>{};
    for (final item in data['plugins']) {
      final id = item is Map ? item['id'] : null;
      final entry = _entry(
        repo,
        item,
        schema,
        guoappEntry: id is String ? storedGuoapp[id] : null,
      );
      if (entries.containsKey(entry.manifest.id)) {
        throw const FormatException('Duplicate plugin ID');
      }
      entries[entry.manifest.id] = entry;
    }
    return entries;
  }

  // Serialize trust changes and activation, never network requests.
  Future<T> _serialized<T>(Future<T> Function() operation) async {
    final previous = _pendingChange;
    final done = _pendingChange = Completer<void>();
    if (previous != null) await previous.future;
    try {
      return await operation();
    } finally {
      if (_pendingChange == done) _pendingChange = null;
      done.complete();
    }
  }

  Future<Iterable<String>> _scriptKeys(Uri repo) async {
    final prefix = 'plugin.script:[${jsonEncode(repo.toString())},';
    return (await _storage.getKeys()).where((key) => key.startsWith(prefix));
  }

  Future<String?> _cachedScript(String key) async {
    final source = await _storage.getString(key);
    return source == '' ? null : source;
  }

  /// Only an explicit subscription can authorize a repository for LOAD_MEDIA.
  Future<List<PluginManifest>> subscribe(
    String repoUrl, {
    String? rawSource,
    CancelToken? cancelToken,
    bool Function()? isCancelled,
  }) async {
    final repo = pluginHttpUri(repoUrl);
    if (repo.scheme != 'https' || repo.hasFragment) {
      throw const FormatException('Expected HTTPS repository index');
    }
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();

    final linked = CancelToken();
    bool isAborted() =>
        _disposed || linked.isCancelled || isCancelled?.call() == true;
    if (isAborted()) {
      throw StateError('Plugin call cancelled');
    }
    _activeSubscribeTokens.add(linked);
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) {
        if (!linked.isCancelled) linked.cancel('external_cancelled');
      }));
    }

    final generation = _pendingSubscriptions[repo] = ++_nextGeneration;
    try {
      final index = await _fetch(
        repo,
        rawSource: rawSource ?? repoUrl,
        cancelToken: linked,
      );
      if (isAborted()) throw StateError('Plugin call cancelled');
      final entries = _parse(repo, index);
      final data = _normalizeIndexPayload(repo, index);
      final v2 = data['schemaVersion'] == 2;
      final repoFormat =
          data['repoFormat'] == 'guoapp' ? 'guoapp' : 'cadence';
      final key = '$_indexPrefix$repo';
      final previous = await _storage.getString(key);
      if (isAborted()) throw StateError('Plugin call cancelled');
      final replacements = <_Entry, String>{};
      if (previous != null) {
        final prevData = jsonDecode(previous) as Map<String, dynamic>;
        final prevFormat =
            prevData['repoFormat'] == 'guoapp' ? 'guoapp' : 'cadence';
        if ((prevData['schemaVersion'] == 2) != v2 ||
            prevFormat != repoFormat) {
          throw const FormatException('Repository schema changed');
        }
        for (final old in _parse(repo, previous).values) {
          final next = entries[old.manifest.id];
          if (next == null) continue;
          if (old.manifest.type != next.manifest.type ||
              old.manifest.engine != next.manifest.engine) {
            throw const FormatException('Plugin type changed');
          }
          // Keep installed comics readable offline until the replacement validates.
          if (!v2 &&
              next.manifest.type == 'comic' &&
              _cacheKey(old) != _cacheKey(next) &&
              await isPluginEnabled(next.manifest.id,
                  repoUrl: next.manifest.repoUrl) &&
              await _cachedScript(_cacheKey(old)) != null) {
            replacements[next] = await _fetch(
              next.script,
              rawSource: next.rawScriptPath,
              cancelToken: linked,
            );
          }
        }
      }
      await _serialized(() async {
        void checkGeneration() {
          if (isAborted()) {
            throw StateError('Plugin call cancelled');
          }
          if (_subscriptionsBlocked ||
              _pendingSubscriptions[repo] != generation) {
            throw RepositoryNotSubscribedError();
          }
        }

        checkGeneration();
        final active = await _storage.getString(key);
        if (active == null) {
          // A failed unsubscribe may have left executable code under any version.
          // Erase it before granting access, even when remove() still fails.
          for (final orphan in await _scriptKeys(repo)) {
            checkGeneration();
            await _storage.setString(orphan, '');
          }
          checkGeneration();
        }
        if (replacements.isNotEmpty && active != previous) {
          throw ObsoletePluginUpdateError('刷新期间插件已变更，请重新刷新');
        }
        for (final replacement in replacements.entries) {
          final plugin = replacement.key.manifest;
          await _requireEnabled(plugin.repoUrl, plugin.id);
          checkGeneration();
          final runtime = await _load(plugin, replacement.value);
          runtime.dispose();
        }
        for (final replacement in replacements.entries) {
          checkGeneration();
          await _storage.setString(
              _cacheKey(replacement.key), replacement.value);
        }
        checkGeneration();
        if (v2) {
          // Only the host can grant an installation. A null record is an explicit uninstall.
          final installed = active == null
              ? <String, dynamic>{}
              : jsonDecode(active)['_installed'] as Map<String, dynamic>;
          installed.removeWhere(
              (id, record) => record != null && !entries.containsKey(id));
          data['_installed'] = installed;
        }
        await _storage.setString(key, v2 ? jsonEncode(data) : index);
        _refreshedAtMs[repo.toString()] = DateTime.now().millisecondsSinceEpoch;
        _changed(repo.toString(), null);
      });
      if (isAborted()) throw StateError('Plugin call cancelled');
      if (_pendingSubscriptions[repo] != generation) {
        throw RepositoryNotSubscribedError();
      }
      return entries.values.map((entry) => entry.manifest).toList();
    } finally {
      _activeSubscribeTokens.remove(linked);
      if (_pendingSubscriptions[repo] == generation) {
        _pendingSubscriptions.remove(repo);
      }
    }
  }

  Future<void> _clearGuoappRepoData(String repoUrl) async {
    final encodedRepo = jsonEncode(repoUrl);
    final statePrefix = '${GuoappHostBridge.stateKeyPrefix}[$encodedRepo,';
    final dynPrefix = '${GuoappHostBridge.dynamicHostsKeyPrefix}[$encodedRepo,';
    final keys = await _storage.getKeys();
    for (final key in keys) {
      if (key.startsWith(statePrefix) || key.startsWith(dynPrefix)) {
        await _storage.remove(key);
      }
    }
  }

  /// Clears persisted `guoapp.state:*` and `guoapp.dynhosts:*` for a single
  /// `(repoUrl, pluginId)` source without affecting authorization.
  Future<void> clearGuoappSourceState({
    required String repoUrl,
    required String pluginId,
  }) =>
      GuoappHostBridge.clearPersistedData(
        _storage,
        repoUrl: _repoKey(repoUrl),
        pluginId: pluginId,
      );

  Future<void> unsubscribe(String repoUrl) async {
    final repo = pluginHttpUri(repoUrl);
    _pendingSubscriptions.remove(repo);
    await _serialized(() async {
      final raw = await _storage.getString('$_indexPrefix$repo');
      final sources = <PluginManifest>[];
      if (raw != null) {
        try {
          sources
              .addAll(_parse(repo, raw).values.map((entry) => entry.manifest));
        } on FormatException {
          // Corrupt indexes must still be removable through repository reset.
          developer.log('Cannot enumerate corrupt extension index');
        }
      }
      await _storage.remove('$_indexPrefix$repo');
      _refreshedAtMs.remove(repo.toString());
      _changed(repo.toString(), null);
      for (final source in sources) {
        await _clearSource(source);
      }
      for (final key in await _scriptKeys(repo)) {
        await _storage.remove(key);
      }
      await _clearGuoappRepoData(repo.toString());
    });
  }

  // Keep the damaged catalog intact until the user explicitly resets it.
  void quarantineSubscriptions() {
    _subscriptionsBlocked = true;
    _changed(null, null);
  }

  Future<void> resetSubscriptions() async {
    for (final key in await _storage.getKeys()) {
      if (key.startsWith(_indexPrefix)) {
        await unsubscribe(key.substring(_indexPrefix.length));
      }
    }
    _subscriptionsBlocked = false;
  }

  Future<void> removeLocalPlugin(String pluginId) => _serialized(() async {
        final raw = await _storage.getString('$_localPrefix$pluginId');
        await _storage.remove('$_localPrefix$pluginId');
        _changed(PluginManifest.localRepoUrl, pluginId);
        if (raw != null) {
          await _clearSource(_localManifest(pluginId, jsonDecode(raw)));
        }
        await GuoappHostBridge.clearPersistedData(
          _storage,
          repoUrl: PluginManifest.localRepoUrl,
          pluginId: pluginId,
        );
      });

  /// Decodes and validates a persisted `plugin.enabled:<id>` record.
  ///
  /// Both single-plugin reads ([_enablement]) and batch reads
  /// ([readAllEnablements]) share this parser so corrupted active records
  /// (truncated JSON or any JSON type other than `bool` / `Map<String, bool>`)
  /// consistently throw [FormatException].
  static Map<String, bool> _decodeEnablementRecord(String id, String raw) {
    final value = jsonDecode(raw);
    if (value is bool) return {'*': value};
    if (value is Map) {
      final result = <String, bool>{};
      for (final entry in value.entries) {
        if (entry.key is! String || entry.value is! bool) {
          throw FormatException(
            'Invalid enablement record for "$id": expected Map<String, bool>',
          );
        }
        result[entry.key as String] = entry.value as bool;
      }
      return result;
    }
    throw FormatException(
      'Invalid enablement record for "$id": expected bool or Map<String, bool>',
    );
  }

  // Legacy booleans remain the default for every repository without an override.
  Future<Map<String, bool>> _enablement(String id) async {
    final raw = await _storage.getString('$_enablementPrefix$id');
    if (raw == null) return {};
    return _decodeEnablementRecord(id, raw);
  }

  /// Batch-reads persisted `plugin.enabled:` overrides in a single key scan,
  /// performing zero `getString` reads when no matching overrides exist.
  ///
  /// When [pluginIds] is provided, only keys whose ID is in [pluginIds] are
  /// read and decoded so corrupted legacy/deleted keys outside the active
  /// target set cannot break healthy repository loads or subscriptions.
  Future<Map<String, Map<String, bool>>> readAllEnablements({
    Set<String>? pluginIds,
  }) async {
    if (pluginIds != null && pluginIds.isEmpty) {
      return const {};
    }
    final keys = await _storage.getKeys();
    final result = <String, Map<String, bool>>{};
    for (final key in keys) {
      if (!key.startsWith(_enablementPrefix)) continue;
      final id = key.substring(_enablementPrefix.length);
      if (id.isEmpty) continue;
      if (pluginIds != null && !pluginIds.contains(id)) continue;
      final raw = await _storage.getString(key);
      if (raw == null) continue;
      result[id] = _decodeEnablementRecord(id, raw);
    }
    return result;
  }

  Future<void> _writeEnablement(String id, bool enabled, String? repo) async {
    final value = repo == null
        ? enabled.toString()
        : jsonEncode({...await _enablement(id), repo: enabled});
    await _storage.setString('$_enablementPrefix$id', value);
    _changed(repo, id);
    _enablementChanges.add((repoUrl: repo, id: id, enabled: enabled));
  }

  Future<void> setPluginEnabled(String pluginId, bool enabled,
          {String? repoUrl}) =>
      _serialized(() => _writeEnablement(
          pluginId, enabled, repoUrl == null ? null : _repoKey(repoUrl)));

  Future<bool> hasEnablementSetting(String id, {String? repoUrl}) async {
    if (repoUrl == null) return (await _enablement(id)).isNotEmpty;
    return await recordedEnablement(id, repoUrl: repoUrl) != null;
  }

  Future<bool?> recordedEnablement(String id, {required String repoUrl}) async {
    final settings = await _enablement(id);
    return settings[_repoKey(repoUrl)] ?? settings['*'];
  }

  // A concurrent explicit choice takes precedence over the old UI preference.
  Future<bool> migrateLocalDisable(String id) => _serialized(() async {
        const repo = PluginManifest.localRepoUrl;
        final recorded = await recordedEnablement(id, repoUrl: repo);
        if (recorded != null) return recorded;
        await _writeEnablement(id, false, repo);
        return false;
      });

  Future<bool> isPluginEnabled(String pluginId, {String? repoUrl}) async {
    if (repoUrl != null) {
      return await recordedEnablement(pluginId, repoUrl: repoUrl) ?? true;
    }
    final settings = await _enablement(pluginId);
    final fallback = settings['*'] ?? true;
    // An ID-only read must not report success for a partially disabled ID.
    if (settings.values.every((value) => value == fallback)) return fallback;
    final sources = [
      for (final plugin in await listCatalogPlugins())
        if (plugin.id == pluginId) plugin.repoUrl,
    ];
    return sources.isEmpty
        ? settings.values.every((value) => value)
        : sources.every((repo) => settings[repo] ?? fallback);
  }

  Future<void> _requireEnabled(String repoUrl, String pluginId) async {
    if (!await isPluginEnabled(pluginId, repoUrl: repoUrl)) {
      throw PluginDisabledError(pluginId);
    }
  }

  Future<String> _subscribedIndex(Uri repo) async {
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();
    final index = await _storage.getString('$_indexPrefix$repo');
    if (index == null) throw RepositoryNotSubscribedError();
    return index;
  }

  PluginManifest _localManifest(String id, Map<String, dynamic> data) {
    if (data['id'] != id) {
      throw const FormatException('Local plugin ID mismatch');
    }
    return PluginManifest.validated(data, repoUrl: PluginManifest.localRepoUrl);
  }

  Future<PluginManifest> importLocalPlugin({
    required String id,
    required String name,
    required String version,
    required String sourceCode,
  }) =>
      _importLocal(id, name, version, sourceCode, 'video');

  Future<PluginManifest> importLocalComicPlugin({
    required String id,
    required String name,
    required String version,
    required String sourceCode,
  }) =>
      _importLocal(id, name, version, sourceCode, 'comic');

  Future<GuoappPreparedImport> _buildPreparedGuoapp(
    GuoappModuleBundle bundle, {
    required String sourceHint,
  }) async {
    final id = bundle.manifest.id;
    var willOverwrite = false;
    String? existingVersion;
    final raw = await _storage.getString('$_localPrefix$id');
    if (raw != null) {
      final existing = _localManifest(id, jsonDecode(raw));
      if (existing.type != 'video') {
        throw const FormatException('Plugin type changed');
      }
      willOverwrite = true;
      existingVersion = existing.version;
    }
    return GuoappPreparedImport(
      bundle: bundle,
      sourceHint: sourceHint,
      willOverwriteExisting: willOverwrite,
      existingVersion: existingVersion,
    );
  }

  /// Downloads and safely unpacks a `guoapp` `.zip` module from a strict HTTPS
  /// URL for user security preview without persisting anything to disk.
  Future<GuoappPreparedImport> prepareGuoappZipFromUrl(
    String httpsUrl, {
    CancelToken? cancelToken,
  }) async {
    final uri = GuoappNetworkGuard.validateStrictHttpsUrl(
      httpsUrl.trim(),
      // Forwarded strictly from test-only constructors (defaults to false).
      // ignore: invalid_use_of_visible_for_testing_member
      allowLoopbackForTest: _allowGuoappLoopbackForTest,
    );
    await _verifyPublicHttpsHost(uri);
    final zipBytes = await _downloadBytes(
      uri,
      maxBytes: GuoappZipReader.maxArchiveBytes,
      cancelToken: cancelToken,
    );
    final extracted = GuoappZipReader.extractModule(zipBytes);
    final bundle = GuoappModuleBundle.fromRawPair(
      manifestBytes: extracted.manifestBytes,
      codeBytes: extracted.mainJsBytes,
    );
    return _buildPreparedGuoapp(bundle, sourceHint: uri.host);
  }

  /// Reads and safely unpacks a desktop local `.zip` `guoapp` module file for
  /// user security preview without persisting anything to disk.
  Future<GuoappPreparedImport> prepareGuoappZipFromFile(String filePath) async {
    var normalized = filePath.trim();
    if (normalized.length >= 2) {
      final first = normalized.codeUnitAt(0);
      final last = normalized.codeUnitAt(normalized.length - 1);
      if ((first == 0x22 && last == 0x22) ||
          (first == 0x27 && last == 0x27)) {
        normalized = normalized.substring(1, normalized.length - 1).trim();
      }
    }
    if (normalized.isEmpty || RegExp(r'[\x00-\x1f\x7f]').hasMatch(normalized)) {
      throw const FormatException('Invalid local zip path');
    }
    final lower = normalized.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        !lower.endsWith('.zip')) {
      throw const FormatException('Expected local .zip file path');
    }
    final file = File(normalized);
    if (!await file.exists() || !FileSystemEntity.isFileSync(normalized)) {
      throw FileSystemException('Local zip file not found', 'archive.zip');
    }
    final stat = await file.stat();
    if (stat.size <= 0 || stat.size > GuoappZipReader.maxArchiveBytes) {
      throw const FormatException('Zip archive exceeds 8 MiB limit');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > GuoappZipReader.maxArchiveBytes) {
      throw const FormatException('Zip archive exceeds 8 MiB limit');
    }
    final extracted = GuoappZipReader.extractModule(bytes);
    final bundle = GuoappModuleBundle.fromRawPair(
      manifestBytes: extracted.manifestBytes,
      codeBytes: extracted.mainJsBytes,
    );
    final segments = normalized.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty);
    final basename = segments.isEmpty ? 'module.zip' : segments.last;
    return _buildPreparedGuoapp(bundle, sourceHint: basename);
  }

  /// Validates pasted `manifest.json` and `main.js` source for user security
  /// preview without persisting anything to disk.
  Future<GuoappPreparedImport> prepareGuoappFromText({
    required String manifestJson,
    required String mainJs,
  }) async {
    final manifestBytes = Uint8List.fromList(utf8.encode(manifestJson));
    final codeBytes = Uint8List.fromList(utf8.encode(mainJs));
    final bundle = GuoappModuleBundle.fromRawPair(
      manifestBytes: manifestBytes,
      codeBytes: codeBytes,
    );
    return _buildPreparedGuoapp(bundle, sourceHint: '手动粘贴源码');
  }

  /// Verifies and persists a local `guoapp` video module bundle with atomic
  /// NSFW/visibility enforcement and zero-network QuickJS export verification.
  Future<PluginManifest> importLocalGuoappModule(
    GuoappModuleBundle bundle, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final visibility = _visibilityRevision;
    final manifest = bundle.manifest.toPluginManifest(
      repoUrl: PluginManifest.localRepoUrl,
      mainJsSha256: bundle.mainJsSha256,
    );
    final isAdult = _isAdultPlugin(manifest) || bundle.manifest.adult;
    if (isAdult && !showNsfw) {
      throw PluginDisabledError(manifest.id);
    }
    final encoded = bundle.encode();
    // Ensure canonical round-trip integrity before running QuickJS.
    GuoappModuleBundle.decode(encoded);

    await _runWithTransferCancelToken<void>(
      isAdult,
      cancelToken,
      (token) async {
        final runtime = JsPluginRuntime(
          dio: _dio,
          storage: _storage,
          guoappHostLookup: _guoappHostLookup,
          // Forwarded strictly from test-only constructors (defaults to false).
          // ignore: invalid_use_of_visible_for_testing_member
          allowGuoappLoopbackForTest: _allowGuoappLoopbackForTest,
          // Forwarded strictly from test-only constructors (defaults to false).
          // ignore: invalid_use_of_visible_for_testing_member
          guoappCallTimeout: _guoappCallTimeout,
        );
        try {
          final loaded = await runtime.loadPluginScript(
            encoded,
            repoUrl: PluginManifest.localRepoUrl,
            registration: manifest,
            cancelToken: token,
          );
          if (loaded.id != manifest.id ||
              loaded.version != manifest.version ||
              loaded.nsfw != manifest.nsfw ||
              !loaded.isGuoapp) {
            throw const FormatException(
              'Plugin manifest differs from local registration',
            );
          }
          if (token?.isCancelled == true) {
            throw StateError('Plugin call cancelled');
          }
          if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
            throw PluginDisabledError(manifest.id);
          }
        } finally {
          runtime.dispose();
        }
      },
    );

    await _serialized(() async {
      void ensureAllowed() {
        if (cancelToken?.isCancelled == true) {
          throw StateError('Plugin call cancelled');
        }
        if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
          throw PluginDisabledError(manifest.id);
        }
        _checkVisibility(manifest);
      }

      ensureAllowed();
      final localKey = '$_localPrefix${manifest.id}';
      final previous = await _storage.getString(localKey);
      // Re-verify atomically after async storage read before writing.
      ensureAllowed();
      if (previous != null &&
          _localManifest(manifest.id, jsonDecode(previous)).type != 'video') {
        throw const FormatException('Plugin type changed');
      }
      await _storage.setString(
        localKey,
        jsonEncode({
          ...manifest.toJson(),
          'source': encoded,
        }),
      );
      if (cancelToken?.isCancelled == true ||
          (isAdult && (!showNsfw || visibility != _visibilityRevision))) {
        try {
          if (previous == null) {
            await _storage.remove(localKey);
          } else {
            await _storage.setString(localKey, previous);
          }
        } catch (_) {}
        if (cancelToken?.isCancelled == true) {
          throw StateError('Plugin call cancelled');
        }
        throw PluginDisabledError(manifest.id);
      }
      _changed(PluginManifest.localRepoUrl, manifest.id);
    });
    return manifest;
  }

  /// Reads the parsed read-only [GuoappManifest] for an installed local or
  /// remote `guoapp` extension without executing any script. Returns `null` if
  /// not installed, not a `guoapp` module, or hidden by `showNsfw == false`.
  Future<GuoappManifest?> readGuoappManifest({
    required String repoUrl,
    required String pluginId,
  }) async {
    try {
      String? rawBundle;
      if (repoUrl == PluginManifest.localRepoUrl) {
        final raw = await _storage.getString('$_localPrefix$pluginId');
        if (raw == null) return null;
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final manifest = _localManifest(pluginId, data);
        if (!manifest.isGuoapp || (_isAdultPlugin(manifest) && !showNsfw)) {
          return null;
        }
        rawBundle = data['source'] as String?;
      } else {
        if (_subscriptionsBlocked) return null;
        final repo = pluginHttpUri(repoUrl);
        final index = await _storage.getString('$_indexPrefix$repo');
        if (index == null) return null;
        final entry = _parse(repo, index, installedOnly: true)[pluginId];
        if (entry == null ||
            !entry.manifest.isGuoapp ||
            (_isAdultPlugin(entry.manifest) && !showNsfw)) {
          return null;
        }
        rawBundle = await _cachedScript(_cacheKey(entry));
      }
      if (rawBundle == null || !GuoappModuleBundle.isEncodedBundle(rawBundle)) {
        return null;
      }
      final bundle = GuoappModuleBundle.decode(rawBundle);
      if (bundle.manifest.adult && !showNsfw) return null;
      return bundle.manifest;
    } catch (_) {
      return null;
    }
  }

  Future<PluginManifest> _importLocal(String id, String name, String version,
      String sourceCode, String type) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*$').hasMatch(id)) {
      throw const FormatException('Invalid plugin ID');
    }
    logicalEpisodeId(id);
    if (sourceCode.trim().isEmpty) throw const FormatException('Empty script');
    final fallback = PluginManifest.validated({
      'id': id,
      'name': name,
      'version': version,
      'type': type,
    }, repoUrl: PluginManifest.localRepoUrl);
    final code =
        '$sourceCode\nglobalThis.manifest ??= ${jsonEncode(fallback.toJson())};';
    final runtime = JsPluginRuntime(dio: _dio, storage: _storage);
    final PluginManifest manifest;
    try {
      manifest = await runtime.loadPluginScript(code,
          repoUrl: PluginManifest.localRepoUrl);
      if (manifest.id != id ||
          manifest.name != name ||
          manifest.version != version ||
          manifest.type != type) {
        throw const FormatException(
            'Plugin manifest differs from local registration');
      }
    } finally {
      runtime.dispose();
    }
    await _serialized(() async {
      final previous = await _storage.getString('$_localPrefix$id');
      if (previous != null &&
          _localManifest(id, jsonDecode(previous)).type != type) {
        throw const FormatException('Plugin type changed');
      }
      await _storage.setString(
          '$_localPrefix$id',
          jsonEncode({
            ...manifest.toJson(),
            'source': code,
          }));
      _changed(PluginManifest.localRepoUrl, id);
    });
    return manifest;
  }

  Future<List<PluginManifest>> listPlugins() => listInstalledPlugins();
  Future<List<PluginManifest>> listInstalledPlugins() =>
      _list(installedOnly: true);
  Future<List<PluginManifest>> listCatalogPlugins() =>
      _list(installedOnly: false);

  Future<List<PluginManifest>> listAvailableExtensions({
    String? repoUrl,
    String? mediaType,
    String? lang,
    bool includeNsfw = false,
    String? query,
  }) async {
    final term = query?.trim().toLowerCase() ?? '';
    final language = lang?.toLowerCase();
    return (await listCatalogPlugins())
        .where((p) =>
            (repoUrl == null || p.repoUrl == repoUrl) &&
            (mediaType == null || p.type == mediaType) &&
            (language == null ||
                p.lang.toLowerCase() == language ||
                p.lang.toLowerCase().startsWith('$language-')) &&
            (includeNsfw || !p.nsfw) &&
            (term.isEmpty ||
                p.name.toLowerCase().contains(term) ||
                p.id.toLowerCase().contains(term)))
        .toList();
  }

  Future<List<PluginManifest>> _list({required bool installedOnly}) async {
    final plugins = <PluginManifest>[];
    final keys = (await _storage.getKeys()).toList()..sort();
    for (final key in keys) {
      if (!_subscriptionsBlocked && key.startsWith(_indexPrefix)) {
        final repo = pluginHttpUri(key.substring(_indexPrefix.length));
        final index = await _storage.getString(key);
        if (index == null) continue;
        final entries = _parse(repo, index, installedOnly: installedOnly);
        plugins.addAll(entries.values.map((entry) => entry.manifest));
      } else if (key.startsWith(_localPrefix)) {
        final raw = await _storage.getString(key);
        if (raw == null) continue;
        plugins.add(_localManifest(
            key.substring(_localPrefix.length), jsonDecode(raw)));
      }
    }
    return plugins;
  }

  Future<Set<String>> subscribedUrls() async => {
        for (final key in await _storage.getKeys())
          if (key.startsWith(_indexPrefix)) key.substring(_indexPrefix.length),
      };

  RepoMetadata _extractMetadata(Uri repo, String index) {
    final entries = _parse(repo, index);
    final data = jsonDecode(index) as Map<String, dynamic>;
    final schema =
        data.containsKey('schemaVersion') ? data['schemaVersion'] as int : 1;
    final meta = data['repo'] is Map
        ? Map<String, dynamic>.from(data['repo'] as Map)
        : const <String, dynamic>{};
    var iconUrl = '';
    final rawIcon = meta['iconUrl'];
    if (rawIcon is String &&
        rawIcon.trim().isNotEmpty &&
        !rawIcon.startsWith('//') &&
        !RegExp(r'[\s\\]|^[^:]+://@').hasMatch(rawIcon)) {
      try {
        final uri = pluginHttpUri(rawIcon, base: repo);
        if (uri.scheme == 'https' && !uri.hasFragment) {
          iconUrl = uri.toString();
        }
      } on FormatException {
        iconUrl = '';
      }
    }
    var website = '';
    final rawWebsite = meta['website'];
    if (rawWebsite is String && rawWebsite.trim().isNotEmpty) {
      try {
        final uri = pluginHttpUri(rawWebsite, trim: true);
        if (!uri.hasFragment) website = uri.toString();
      } on FormatException {
        website = '';
      }
    }
    final visibleCount = entries.values
        .where((e) => _showNsfw || !e.manifest.nsfw)
        .length;
    return RepoMetadata(
      repoUrl: repo.toString(),
      schemaVersion: schema,
      id: meta['id'] is String ? (meta['id'] as String).trim() : '',
      name: meta['name'] is String ? (meta['name'] as String).trim() : '',
      shortName: meta['shortName'] is String
          ? (meta['shortName'] as String).trim()
          : '',
      website: website,
      iconUrl: iconUrl,
      updatedAt: meta['updatedAt'] is String
          ? (meta['updatedAt'] as String).trim()
          : '',
      pluginCount: visibleCount,
      lastRefreshedAtMs: _refreshedAtMs[repo.toString()] ?? 0,
      repoFormat: data['repoFormat'] == 'guoapp' ? 'guoapp' : 'cadence',
    );
  }

  Future<List<RepoMetadata>> listRepositoryMetadata() async {
    if (_subscriptionsBlocked) return const [];
    final results = <RepoMetadata>[];
    final keys = (await _storage.getKeys()).toList()..sort();
    for (final key in keys) {
      if (!key.startsWith(_indexPrefix)) continue;
      final repo = pluginHttpUri(key.substring(_indexPrefix.length));
      final index = await _storage.getString(key);
      if (index == null) continue;
      results.add(_extractMetadata(repo, index));
    }
    return results;
  }

  Future<RepoMetadata?> repositoryMetadata(String repoUrl) async {
    if (_subscriptionsBlocked) return null;
    final repo = pluginHttpUri(repoUrl);
    final index = await _storage.getString('$_indexPrefix$repo');
    if (index == null) return null;
    return _extractMetadata(repo, index);
  }

  Future<String> localSource(String id) async =>
      (await _localRegistration(id))['source'] as String;

  Future<Map<String, dynamic>> _localRegistration(String pluginId) async {
    final raw = await _storage.getString('$_localPrefix$pluginId');
    if (raw == null) throw StateError('请先在本机导入插件「$pluginId」');
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  _Entry _subscribedPlugin(Uri repo, String index, String pluginId,
      {bool explicit = false, bool room = false}) {
    final installed = _parse(repo, index, installedOnly: true)[pluginId];
    if (installed != null) return installed;
    if (!explicit &&
        (!room ||
            (jsonDecode(index)['_installed'] as Map?)?.containsKey(pluginId) ==
                true)) {
      throw StateError('Plugin not installed');
    }
    final entry = _parse(repo, index)[pluginId];
    if (entry == null) throw StateError('Plugin not in subscribed index');
    return entry;
  }

  /// Check without running scripts. Recheck the returned guard synchronously
  /// before sending, since the playing hub can reorder sources during storage I/O.
  Future<bool Function()> checkPlaybackAuthorization(
    SharedMediaDescriptor media, {
    LegacyVideoCatalog? videoCatalog,
  }) {
    final id = media.pluginId;
    final requestedAt = _nextGeneration;
    final catalog = media.repoUrl.isEmpty ? videoCatalog : null;
    final revision = catalog?.catalogRevision;
    return _serialized(() async {
      final String? selected;
      if (catalog != null) {
        selected = catalog.legacyVideoSource(id)?.repoUrl;
      } else if (media.repoUrl.isEmpty) {
        selected = await _catalogVideoRepo(id);
      } else {
        selected = media.repoUrl;
      }
      final repo = selected ?? (throw RepositoryNotSubscribedError());
      // Before migration the playing hub may still own the only disable.
      final useLocalSwitch = repo == PluginManifest.localRepoUrl &&
          catalog != null &&
          await recordedEnablement(id, repoUrl: repo) == null;
      await _authorizedManifest(repo, id, 'video');
      bool current() {
        final source = catalog?.legacyVideoSource(id);
        return catalog?.catalogRevision == revision &&
            (catalog == null || source?.repoUrl == repo) &&
            (!useLocalSwitch || source?.enabled != false) &&
            registrationGeneration(repo, id) <= requestedAt;
      }

      if (!current()) throw StateError('Video source changed');
      return current;
    });
  }

  Future<String?> _catalogVideoRepo(String id) async {
    final matches = (await listCatalogPlugins()).where((p) => p.id == id);
    if (matches.any((p) => p.isLocalCustom)) return PluginManifest.localRepoUrl;
    // Without the hub, never guess between subscriptions by storage key order.
    return matches.singleOrNull?.repoUrl;
  }

  Future<PluginManifest> checkComicAuthorization({
    required String repoUrl,
    required String pluginId,
  }) =>
      _authorization(repoUrl, pluginId, 'comic');

  Future<PluginManifest> _authorization(
          String repoUrl, String pluginId, String type) =>
      _serialized(() => _authorizedManifest(repoUrl, pluginId, type));

  Future<PluginManifest> _authorizedManifest(
      String repoUrl, String pluginId, String type) async {
    await _requireEnabled(repoUrl, pluginId);
    final PluginManifest plugin;
    if (repoUrl == PluginManifest.localRepoUrl) {
      plugin = _localManifest(pluginId, await _localRegistration(pluginId));
    } else {
      final repo = pluginHttpUri(repoUrl);
      plugin = _subscribedPlugin(repo, await _subscribedIndex(repo), pluginId)
          .manifest;
    }
    if (plugin.type != type) throw StateError('Expected $type plugin');
    _checkVisibility(plugin);
    return plugin;
  }

  void _checkVisibility(PluginManifest plugin) {
    final source = (_repoKey(plugin.repoUrl), plugin.id);
    if (_isAdultPlugin(plugin)) {
      if (!showNsfw) throw PluginDisabledError(plugin.id);
      _adultSources.add(source);
    } else {
      _adultSources.remove(source);
    }
  }

  Future<bool> isPluginInstalled(String repoUrl, String pluginId) async {
    if (repoUrl == PluginManifest.localRepoUrl) {
      return await _storage.getString('$_localPrefix$pluginId') != null;
    }
    if (_subscriptionsBlocked) return false;
    final repo = pluginHttpUri(repoUrl);
    final index = await _storage.getString('$_indexPrefix$repo');
    return index != null &&
        _parse(repo, index, installedOnly: true).containsKey(pluginId);
  }

  Future<bool> isExtensionInstalled(String repoUrl, String pluginId) =>
      isPluginInstalled(repoUrl, pluginId);

  Future<PluginManifest> installPlugin({
    required String repoUrl,
    required String pluginId,
    CancelToken? cancelToken,
  }) async {
    final runtime = await _install(
      repoUrl,
      pluginId,
      explicit: true,
      checkVisibility: true,
      cancelToken: cancelToken,
    );
    final plugin = runtime.manifest!;
    runtime.dispose();
    return plugin;
  }

  Future<PluginManifest> installExtension(
    String repoUrl,
    String pluginId, {
    CancelToken? cancelToken,
  }) =>
      installPlugin(
        repoUrl: repoUrl,
        pluginId: pluginId,
        cancelToken: cancelToken,
      );

  Future<void> uninstallPlugin(
      {required String repoUrl, required String pluginId}) {
    if (repoUrl == PluginManifest.localRepoUrl) {
      return removeLocalPlugin(pluginId);
    }
    final repo = pluginHttpUri(repoUrl);
    return _serialized(() async {
      final raw = await _subscribedIndex(repo);
      final entry = _parse(repo, raw)[pluginId];
      if (entry == null) throw StateError('Plugin not in subscribed index');
      if (entry.manifest.schemaVersion == 1) {
        throw StateError('Disable or unsubscribe a v1 plugin');
      }
      final index = jsonDecode(raw);
      index['_installed'][pluginId] = null;
      await _storage.setString('$_indexPrefix$repo', jsonEncode(index));
      _changed(repo.toString(), pluginId);
      await _clearSource(entry.manifest);
      final prefix =
          'plugin.script:[${jsonEncode(repo.toString())},${jsonEncode(pluginId)},';
      for (final key
          in (await _scriptKeys(repo)).where((key) => key.startsWith(prefix))) {
        await _storage.remove(key);
      }
      await GuoappHostBridge.clearPersistedData(
        _storage,
        repoUrl: repo.toString(),
        pluginId: pluginId,
      );
    });
  }

  Future<void> uninstallExtension(String repoUrl, String pluginId) =>
      uninstallPlugin(repoUrl: repoUrl, pluginId: pluginId);

  Future<PluginManifest> updateExtension(
    String repoUrl,
    String pluginId, {
    CancelToken? cancelToken,
  }) =>
      updatePlugin(pluginId, repoUrl: repoUrl, cancelToken: cancelToken);

  /// The caller owns the returned runtime and must dispose it.
  Future<JsPluginRuntime> ensureInstalled({
    required String repoUrl,
    required String pluginId,
    CancelToken? cancelToken,
  }) =>
      _install(
        repoUrl,
        pluginId,
        checkVisibility: true,
        cancelToken: cancelToken,
      );

  Future<JsPluginRuntime> _install(String repoUrl, String pluginId,
      {String? type,
      bool explicit = false,
      bool room = false,
      bool checkVisibility = true,
      CancelToken? cancelToken,
      SharedMediaDescriptor? media}) async {
    final visibility = _visibilityRevision;
    void checkType(PluginManifest plugin) {
      if (!const ['video', 'comic'].contains(plugin.type)) {
        throw const FormatException('Reserved extension type');
      }
      if (media != null && plugin.schemaVersion == 2) {
        comic.comicId(media.mediaId);
        comic.comicId(media.epId);
      }
      if (type != null && plugin.type != type) {
        throw StateError('Expected $type plugin');
      }
      if (type != null || checkVisibility) {
        _checkVisibility(plugin);
        if (_isAdultPlugin(plugin) && visibility != _visibilityRevision) {
          throw PluginDisabledError(plugin.id);
        }
      }
    }

    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }

    if (repoUrl == PluginManifest.localRepoUrl) {
      return _serialized(() async {
        if (cancelToken?.isCancelled == true) {
          throw StateError('Plugin call cancelled');
        }
        await _requireEnabled(repoUrl, pluginId);
        final data = await _localRegistration(pluginId);
        final manifest = _localManifest(pluginId, data);
        checkType(manifest);
        return _load(manifest, data['source']);
      });
    }
    final generation = registrationGeneration(repoUrl, pluginId);
    if (!explicit) await _requireEnabled(repoUrl, pluginId);
    final repo = pluginHttpUri(repoUrl);
    final index = await _subscribedIndex(repo);
    final entry = _subscribedPlugin(repo, index, pluginId,
        explicit: explicit, room: room);
    checkType(entry.manifest);
    final key = _cacheKey(entry);
    final firstInstall =
        entry.manifest.schemaVersion == 2 && entry.generation == null;
    final canRestore = explicit && firstInstall;
    if (explicit && !canRestore) await _requireEnabled(repoUrl, pluginId);
    final cached = firstInstall ? null : await _cachedScript(key);
    if (cached != null && entry.manifest.schemaVersion == 2) {
      if (entry.manifest.isGuoapp) {
        final bundle = GuoappModuleBundle.decode(cached);
        final ge = entry.guoappEntry;
        if (bundle.mainJsSha256 != entry.manifest.sha256 ||
            bundle.manifest.adult != entry.manifest.nsfw ||
            (ge != null &&
                (bundle.manifestSha256 != ge.manifestSha256 ||
                    bundle.mainJsSha256 != ge.mainJsSha256))) {
          throw const FormatException('Cached script SHA-256 mismatch');
        }
      } else if (sha256.convert(utf8.encode(cached)).toString() !=
          entry.manifest.sha256) {
        throw const FormatException('Cached script SHA-256 mismatch');
      }
    }
    final isAdult = _isAdultPlugin(entry.manifest);
    final String code = cached ??
        await _runWithTransferCancelToken<String>(
          isAdult,
          cancelToken,
          (token) => _download(entry, cancelToken: token),
        );
    return _serialized(() async {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      checkType(entry.manifest);
      if (!canRestore) await _requireEnabled(repoUrl, pluginId);
      final active = await _subscribedIndex(repo);
      if (generation != registrationGeneration(repoUrl, pluginId)) {
        throw StateError('Plugin changed during install');
      }
      if (active != index) {
        final current = _subscribedPlugin(repo, active, pluginId,
            explicit: explicit, room: room);
        checkType(current.manifest);
        if (_cacheKey(current) != key ||
            current.manifest.name != entry.manifest.name ||
            current.manifest.type != entry.manifest.type ||
            current.manifest.nsfw != entry.manifest.nsfw ||
            current.manifest.engine != entry.manifest.engine ||
            current.guoappEntry?.manifestSha256 !=
                entry.guoappEntry?.manifestSha256 ||
            current.guoappEntry?.mainJsSha256 !=
                entry.guoappEntry?.mainJsSha256) {
          throw StateError('Plugin changed during install');
        }
      }
      if (firstInstall) {
        final restore =
            canRestore && !await isPluginEnabled(pluginId, repoUrl: repoUrl);
        final runtime = await _activate(
          entry,
          code,
          jsonDecode(active),
          update: false,
          disabledIndex: restore ? active : null,
          previousIndex: active,
          visibility: visibility,
          cancelToken: cancelToken,
        );
        if (room) _roomInstalls.add(entry.manifest);
        return runtime;
      }
      return _load(
        entry.manifest,
        code,
        cacheKey: cached == null ? key : null,
        visibility: visibility,
        cancelToken: cancelToken,
      );
    });
  }

  Future<void> _rollbackScriptCache(String cacheKey) async {
    try {
      await _storage.remove(cacheKey);
    } catch (_) {
      try {
        await _storage.setString(cacheKey, '');
      } catch (_) {}
    }
  }

  // The single index write publishes a pointer to a fresh, validated cache.
  // A failed removal or interrupted update can only leave unreachable bytes.
  Future<JsPluginRuntime> _activate(
    _Entry entry,
    String code,
    Map<String, dynamic> index, {
    required bool update,
    required int visibility,
    String? disabledIndex,
    String? previousIndex,
    CancelToken? cancelToken,
  }) async {
    final plugin = entry.manifest;
    final isAdult = _isAdultPlugin(plugin);

    void ensureActiveAndVisible() {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
        throw PluginDisabledError(plugin.id);
      }
    }

    ensureActiveAndVisible();
    final random = Random.secure();
    final generation =
        base64Url.encode(List.generate(16, (_) => random.nextInt(256)));
    final key = _cacheKey((
      manifest: plugin,
      script: entry.script,
      rawScriptPath: entry.rawScriptPath,
      generation: generation,
      guoappEntry: entry.guoappEntry,
    ));
    final runtime = await _load(
      plugin,
      code,
      cacheKey: key,
      visibility: visibility,
      cancelToken: cancelToken,
    );
    try {
      // Atomically re-verify NSFW/visibility after async _load/cacheKey write
      // before committing `_installed` to the index.
      ensureActiveAndVisible();
      final record = {...plugin.toJson(), 'scriptUrl': entry.script.toString()};
      index['_installed'][plugin.id] = {
        ...record,
        '_generation': generation,
        if (entry.guoappEntry != null)
          '_guoappEntry': entry.guoappEntry!.toJson(),
      };
      if (update) {
        final entries = index['plugins'] as List;
        entries[entries.indexWhere((item) => item['id'] == plugin.id)] = record;
        if (entry.guoappEntry != null) {
          final geMap = index['_guoappEntries'] is Map
              ? Map<String, dynamic>.from(index['_guoappEntries'] as Map)
              : <String, dynamic>{};
          geMap[plugin.id] = entry.guoappEntry!.toJson();
          index['_guoappEntries'] = geMap;
        }
      }
      final indexKey = '$_indexPrefix${plugin.repoUrl}';
      await _storage.setString(indexKey, jsonEncode(index));
      if (cancelToken?.isCancelled == true ||
          (isAdult && (!showNsfw || visibility != _visibilityRevision))) {
        if (previousIndex != null) {
          try {
            await _storage.setString(indexKey, previousIndex);
          } catch (_) {}
        }
        ensureActiveAndVisible();
      }
      if (disabledIndex != null) {
        // Grant only this repository access after the verified registration is durable.
        try {
          await _writeEnablement(plugin.id, true, plugin.repoUrl);
        } catch (_) {
          await _storage.setString(indexKey, disabledIndex);
          rethrow;
        }
      }
    } catch (_) {
      runtime.dispose();
      await _rollbackScriptCache(key);
      rethrow;
    }
    if (disabledIndex != null) return runtime;
    if (update) {
      _changed(plugin.repoUrl, plugin.id);
    } else {
      // The reader captures its generation before resolving a missing room source.
      notifyListeners();
    }
    return runtime;
  }

  Future<JsPluginRuntime> _load(
    PluginManifest expected,
    String code, {
    String? cacheKey,
    int? visibility,
    CancelToken? cancelToken,
  }) async {
    final isAdult = _isAdultPlugin(expected);
    void ensureLoadVisible() {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      if (visibility != null &&
          isAdult &&
          (!showNsfw || visibility != _visibilityRevision)) {
        throw PluginDisabledError(expected.id);
      }
    }

    ensureLoadVisible();
    final generation = registrationGeneration(expected.repoUrl, expected.id);
    final runtime = JsPluginRuntime(
      dio: _dio,
      storage: _storage,
      settingsStore: settingsStore,
      archives: _archives,
      serializeStorageWrite: _serialized,
      cookieJar: cookieJar,
      rateLimiter: rateLimiter,
      isAuthorized: () =>
          registrationGeneration(expected.repoUrl, expected.id) == generation,
      guoappHostLookup: _guoappHostLookup,
      // Forwarded strictly from test-only constructors (defaults to false).
      // ignore: invalid_use_of_visible_for_testing_member
      allowGuoappLoopbackForTest: _allowGuoappLoopbackForTest,
      // Forwarded strictly from test-only constructors (defaults to false).
      // ignore: invalid_use_of_visible_for_testing_member
      guoappCallTimeout: _guoappCallTimeout,
    );
    var installed = false;
    var cacheWritten = false;
    try {
      await runtime.loadPluginScript(
        code,
        registration: expected,
        cancelToken: cancelToken,
      );
      ensureLoadVisible();
      if (cacheKey != null) {
        await _storage.setString(cacheKey, code);
        cacheWritten = true;
        ensureLoadVisible();
      }
      installed = true;
      return runtime;
    } catch (_) {
      if (cacheWritten && cacheKey != null) {
        await _rollbackScriptCache(cacheKey);
      }
      rethrow;
    } finally {
      if (!installed) runtime.dispose();
    }
  }

  Future<List<PluginUpdateInfo>> checkForUpdates() async {
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();
    final generation = _nextGeneration;
    final visibility = _visibilityRevision;
    final keys = await _storage.getKeys();
    final updates = <PluginUpdateInfo>[];
    for (final key in keys.where((key) => key.startsWith(_indexPrefix))) {
      final repo = pluginHttpUri(key.substring(_indexPrefix.length));
      final index = await _storage.getString(key);
      if (index == null) continue;
      final entries = _parse(repo, index, installedOnly: true);
      final installed = <_Entry>[
        for (final entry in entries.values)
          if ((!_isAdultPlugin(entry.manifest) || _showNsfw) &&
              (entry.manifest.schemaVersion == 2 ||
                  (keys.contains(_cacheKey(entry)) &&
                      await _cachedScript(_cacheKey(entry)) != null)) &&
              await isPluginEnabled(entry.manifest.id,
                  repoUrl: entry.manifest.repoUrl))
            entry,
      ];
      if (installed.isEmpty) continue;
      final latest = _parse(repo, await _fetch(repo));
      for (final entry in installed) {
        final current = entry.manifest;
        final next = latest[current.id]?.manifest;
        if (next != null &&
            (!_isAdultPlugin(current) && !_isAdultPlugin(next) || _showNsfw) &&
            next.type == current.type &&
            next.schemaVersion == current.schemaVersion &&
            next.engine == current.engine &&
            _isNewer(next.version, current.version)) {
          updates.add(PluginUpdateInfo(current: current, latest: next));
        }
      }
    }
    return _serialized(() async {
      final valid = <PluginUpdateInfo>[];
      for (final update in updates) {
        final plugin = update.current;
        final isAdult =
            _isAdultPlugin(plugin) || _isAdultPlugin(update.latest);
        if (isAdult && (!_showNsfw || visibility != _visibilityRevision)) {
          continue;
        }
        if (registrationGeneration(plugin.repoUrl, plugin.id) > generation ||
            !await isPluginEnabled(plugin.id, repoUrl: plugin.repoUrl)) {
          continue;
        }
        final raw = await _storage.getString('$_indexPrefix${plugin.repoUrl}');
        if (raw == null || _subscriptionsBlocked) continue;
        final current = _parse(pluginHttpUri(plugin.repoUrl), raw,
                installedOnly: true)[plugin.id]
            ?.manifest;
        if (current?.version == plugin.version &&
            current?.type == plugin.type) {
          valid.add(update);
        }
      }
      return valid;
    });
  }

  Future<PluginManifest> updatePlugin(
    String pluginId, {
    String? repoUrl,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final visibility = _visibilityRevision;
    final matches = (await listPlugins()).where((plugin) =>
        !plugin.isLocalCustom &&
        plugin.id == pluginId &&
        (repoUrl == null || plugin.repoUrl == repoUrl));
    if (matches.isEmpty) {
      throw ObsoletePluginUpdateError('Plugin not in subscribed index');
    }
    if (matches.length > 1) throw StateError('多个仓库包含该插件，请指定仓库地址');
    final current = matches.single;
    _checkVisibility(current);
    await _requireEnabled(current.repoUrl, pluginId);
    final generation = registrationGeneration(current.repoUrl, pluginId);
    final repo = pluginHttpUri(current.repoUrl);
    final rawIndex = await _runWithTransferCancelToken(
      _isAdultPlugin(current),
      cancelToken,
      (token) => _fetch(repo, cancelToken: token),
    );
    final latest = _parse(repo, rawIndex)[pluginId];
    if (latest == null) {
      throw ObsoletePluginUpdateError('远端索引已移除该插件，请重新检查更新');
    }
    if (latest.manifest.type != current.type ||
        latest.manifest.schemaVersion != current.schemaVersion ||
        latest.manifest.engine != current.engine) {
      throw const FormatException('Plugin type changed');
    }
    _checkVisibility(latest.manifest);
    final isAdult = _isAdultPlugin(current) || _isAdultPlugin(latest.manifest);
    if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
      throw PluginDisabledError(pluginId);
    }
    if (!_isNewer(latest.manifest.version, current.version)) {
      throw ObsoletePluginUpdateError(
          '远端版本 ${latest.manifest.version} 不高于已安装版本 ${current.version}，请重新检查更新');
    }
    final code = await _runWithTransferCancelToken(
      isAdult,
      cancelToken,
      (token) => _download(latest, cancelToken: token),
    );

    // Publish just the verified entry, leaving other plugins pinned.
    await _serialized(() async {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      _checkVisibility(current);
      _checkVisibility(latest.manifest);
      if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
        throw PluginDisabledError(pluginId);
      }
      await _requireEnabled(current.repoUrl, pluginId);
      final raw = await _subscribedIndex(repo);
      final index = jsonDecode(raw);
      final installed =
          _parse(repo, raw, installedOnly: true)[pluginId]?.manifest;
      final item = (index['plugins'] as List)
          .singleWhere((p) => p['id'] == pluginId, orElse: () => null);
      if (generation != registrationGeneration(current.repoUrl, pluginId) ||
          item == null ||
          installed == null ||
          installed.version != current.version ||
          installed.type != current.type ||
          installed.sha256 != current.sha256) {
        throw ObsoletePluginUpdateError('升级期间插件已变更，请重新检查更新');
      }
      _checkVisibility(installed);
      if (current.schemaVersion == 2) {
        (await _activate(
          latest,
          code,
          index,
          update: true,
          previousIndex: raw,
          visibility: visibility,
          cancelToken: cancelToken,
        ))
            .dispose();
        return;
      }
      final runtime = await _load(
        latest.manifest,
        code,
        cacheKey: _cacheKey(latest),
        visibility: visibility,
        cancelToken: cancelToken,
      );
      runtime.dispose();
      if (isAdult && (!showNsfw || visibility != _visibilityRevision)) {
        await _rollbackScriptCache(_cacheKey(latest));
        throw PluginDisabledError(pluginId);
      }
      item['name'] = latest.manifest.name;
      item['version'] = latest.manifest.version;
      item[item.containsKey('scriptUrl') ? 'scriptUrl' : 'script_url'] =
          latest.script.toString();
      await _storage.setString('$_indexPrefix$repo', jsonEncode(index));
      _changed(repo.toString(), pluginId);
    });
    return latest.manifest;
  }

  Future<T> _withPlugin<T>(
    String repoUrl,
    String pluginId,
    String? type,
    Future<T> Function(JsPluginRuntime, CancelToken?) action, {
    bool room = false,
    SharedMediaDescriptor? media,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    final generation = registrationGeneration(repoUrl, pluginId);
    final runtime = await _install(
      repoUrl,
      pluginId,
      type: type,
      room: room,
      checkVisibility: true,
      cancelToken: cancelToken,
      media: media,
    );
    final isGuoapp = runtime.manifest?.isGuoapp == true;
    final CancelToken? callToken = isGuoapp ? CancelToken() : cancelToken;
    if (isGuoapp && cancelToken != null) {
      if (cancelToken.isCancelled) {
        callToken!.cancel('external_cancelled');
      } else {
        unawaited(cancelToken.whenCancel.then((_) {
          if (!callToken!.isCancelled) callToken.cancel('external_cancelled');
        }));
      }
    }
    void onGuoappRevocation() {
      if (registrationGeneration(repoUrl, pluginId) != generation) {
        if (callToken != null && !callToken.isCancelled) {
          callToken.cancel('revoked');
        }
        runtime.dispose();
      }
    }

    if (isGuoapp) {
      addListener(onGuoappRevocation);
    }
    try {
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      if (isGuoapp && registrationGeneration(repoUrl, pluginId) != generation) {
        await _authorization(repoUrl, pluginId, runtime.manifest!.type);
        throw StateError('Plugin changed during request');
      }
      final result = await _runWithTransferCancelToken(
          _isAdultPlugin(runtime.manifest!) && !isGuoapp,
          callToken,
          (token) => action(runtime, token));
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      await _authorization(repoUrl, pluginId, runtime.manifest!.type);
      if (generation != registrationGeneration(repoUrl, pluginId)) {
        throw StateError('Plugin changed during request');
      }
      return result;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) &&
          cancelToken?.isCancelled != true &&
          generation != registrationGeneration(repoUrl, pluginId)) {
        await _authorization(repoUrl, pluginId, runtime.manifest!.type);
        throw StateError('Plugin changed during request');
      }
      rethrow;
    } on StateError {
      if (cancelToken?.isCancelled != true &&
          generation != registrationGeneration(repoUrl, pluginId)) {
        await _authorization(repoUrl, pluginId, runtime.manifest!.type);
      }
      rethrow;
    } finally {
      if (isGuoapp) {
        removeListener(onGuoappRevocation);
      }
      runtime.dispose();
    }
  }

  Future<MediaPageResult> searchPluginPage({
    required String repoUrl,
    required String pluginId,
    required String keyword,
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _withPlugin(
        repoUrl,
        pluginId,
        null,
        (runtime, token) =>
            runtime.searchPage(keyword, page: page, cancelToken: token),
        cancelToken: cancelToken,
      );

  Future<MediaPageResult> browsePopular({
    required String repoUrl,
    required String pluginId,
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _withPlugin(
        repoUrl,
        pluginId,
        null,
        (runtime, token) => runtime.getPopular(page: page, cancelToken: token),
        cancelToken: cancelToken,
      );

  Future<MediaPageResult> browseLatest({
    required String repoUrl,
    required String pluginId,
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _withPlugin(
        repoUrl,
        pluginId,
        null,
        (runtime, token) => runtime.getLatest(page: page, cancelToken: token),
        cancelToken: cancelToken,
      );

  Future<MediaDetail> getDetail({
    required String repoUrl,
    required String pluginId,
    required String mediaId,
    CancelToken? cancelToken,
  }) =>
      _withPlugin(
        repoUrl,
        pluginId,
        'video',
        (runtime, token) => runtime.getDetail(mediaId, cancelToken: token),
        cancelToken: cancelToken,
      );

  Future<MediaPageResult> getPopular(String repoUrl, String pluginId,
          {int page = 1, CancelToken? cancelToken}) =>
      browsePopular(
          repoUrl: repoUrl,
          pluginId: pluginId,
          page: page,
          cancelToken: cancelToken);

  Future<MediaPageResult> getLatest(String repoUrl, String pluginId,
          {int page = 1, CancelToken? cancelToken}) =>
      browseLatest(
          repoUrl: repoUrl,
          pluginId: pluginId,
          page: page,
          cancelToken: cancelToken);

  Future<List<MediaSearchItem>> searchComics({
    required String repoUrl,
    required String pluginId,
    required String keyword,
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _withPlugin(
        repoUrl,
        pluginId,
        'comic',
        (runtime, token) =>
            runtime.search(keyword, page: page, cancelToken: token),
        cancelToken: cancelToken,
      );

  Future<ComicDetail> getComicDetail({
    required String repoUrl,
    required String pluginId,
    required String comicId,
  }) =>
      _withPlugin(repoUrl, pluginId, 'comic',
          (runtime, _) => runtime.getComicDetail(comicId));

  String _scope(PluginManifest source) =>
      jsonEncode([source.repoUrl, source.id]);

  Future<void> _clearPluginStorage(PluginManifest source) async {
    final prefix = '[${jsonEncode(source.repoUrl)},${jsonEncode(source.id)},';
    await Future.wait([
      for (final key in await _storage.getKeys())
        if (key.startsWith(prefix)) _storage.remove(key)
    ]);
  }

  Future<void> _clearNetwork(PluginManifest source) async {
    rateLimiter.clearScope(_scope(source));
    await Future.wait([
      cookieJar.clearAllForSource(source.repoUrl, source.id),
      _clearPluginStorage(source),
      archiveService.clearSourcePartition(source.repoUrl, source.id),
    ]);
  }

  Future<void> _clearSource(PluginManifest source) async {
    await Future.wait(
        [_clearNetwork(source), settingsStore.removeSource(source)]);
  }

  Future<void> clearSourceCookies(PluginManifest manifest) async {
    await _serialized(() => _clearNetwork(manifest));
    final domains = {manifest.baseUrl, ...manifest.mirrors}
        .where(isPluginHttpsUrl)
        .map((url) => Uri.parse(url).host)
        .toList();
    if (domains.isEmpty) return;
    final result = await siteWebViewBridge.clearSiteWebViewCookies(
        domains: domains, partitionKey: _scope(manifest));
    if (result.status != SiteWebViewStatus.completed) {
      throw StateError('WebView cookie cleanup failed');
    }
  }

  Future<SiteWebViewResult> openSourceInWebView(PluginManifest manifest,
      {String? url}) async {
    final target = url ??
        (manifest.mirrors.isEmpty
            ? manifest.baseUrl
            : resolveEffectiveBaseUrl(
                manifest, await settingsStore.redactedSnapshot(manifest)));
    if (!isPluginHttpsUrl(target) ||
        !{manifest.baseUrl, ...manifest.mirrors}.where(isPluginHttpsUrl).any(
            (base) => Uri.parse(base).origin == Uri.parse(target).origin)) {
      throw const FormatException('Invalid source URL');
    }
    _checkVisibility(manifest);
    return siteWebViewBridge.openSiteSession(SiteWebViewRequest(
        url: target, title: manifest.name, partitionKey: _scope(manifest)));
  }

  Future<Uint8List> loadSourceImage(
      PluginManifest manifest, String url, Map<String, String> headers,
      {CancelToken? cancelToken,
      ProgressCallback? onProgress,
      void Function()? onUncacheable,
      String? requestMethod,
      Object? requestBody}) {
    _checkVisibility(manifest);
    final limit = manifest.rateLimit;
    if (limit != null) {
      final host = pluginHttpUri(url).host;
      final config = limit.hosts[host] ?? limit;
      rateLimiter.configure(
          _scope(manifest), host, config.permits, config.periodMs);
    }
    return _runWithTransferCancelToken(
        _isAdultPlugin(manifest),
        cancelToken,
        (token) => pluginImageBytes(url, headers,
            repoUrl: manifest.repoUrl,
            pluginId: manifest.id,
            cookieJar: cookieJar,
            rateLimiter: rateLimiter,
            cancelToken: token,
            onProgress: onProgress,
            onUncacheable: onUncacheable,
            requestMethod: requestMethod,
            requestBody: requestBody));
  }

  Future<ComicPage> resolveComicPageUrl(
      String sourceId, String comicId, String chapterId, ComicPage page,
      {CancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    comic.comicId(sourceId);
    comic.comicId(comicId);
    comic.comicId(chapterId);
    final source = (await listInstalledPlugins())
        .where((p) => p.id == sourceId && p.type == 'comic')
        .single;
    return _withPlugin(source.repoUrl, sourceId, 'comic',
        (runtime, token) async {
      if (!page.isLazy) return page;
      return runtime.resolvePageUrl(
          runtime.manifest!, comicId, chapterId, page.pageToken!,
          index: page.index, cancelToken: token);
    }, cancelToken: cancelToken);
  }

  Future<Uint8List> extractArchivePageBytes(
      PluginManifest source, Uri uri, PluginArchiveEntry entry,
      {Map<String, String> headers = const {}, CancelToken? cancelToken}) {
    _checkVisibility(source);
    final limit = source.rateLimit;
    if (limit != null) {
      final config = limit.hosts[uri.host] ?? limit;
      rateLimiter.configure(
          _scope(source), uri.host, config.permits, config.periodMs);
    }
    return _runWithTransferCancelToken(
        _isAdultPlugin(source),
        cancelToken,
        (token) => _archives.extract(source, uri, entry,
            headers: headers, cancelToken: token));
  }

  Future<List<ComicPage>> resolveComicChapterPages({
    required String repoUrl,
    required String pluginId,
    required String comicId,
    required String chapterId,
    CancelToken? cancelToken,
  }) async {
    // Reject invalid room coordinates before downloading or executing any script.
    comic.comicId(pluginId);
    comic.comicId(comicId);
    comic.comicId(chapterId);
    return _withPlugin(
        repoUrl,
        pluginId,
        'comic',
        (runtime, token) => runtime.getChapterPages(comicId, chapterId,
            cancelToken: token),
        room: true,
        cancelToken: cancelToken);
  }

  Future<PluginSearchResult> searchAcrossEnabledPlugins(String keyword) =>
      _searchEnabled(keyword, 'video', 1);

  Future<PluginSearchResult> searchComicsAcrossEnabledPlugins(String keyword,
          {int page = 1}) =>
      _searchEnabled(keyword, 'comic', page);

  Future<PluginSearchResult> _searchEnabled(
      String keyword, String type, int page) async {
    final generation = _nextGeneration;
    final visibility = _visibilityRevision;
    bool current(PluginManifest p) =>
        visibility == _visibilityRevision &&
        registrationGeneration(p.repoUrl, p.id) <= generation;
    final plugins = (await listPlugins())
        .where((plugin) =>
            plugin.type == type &&
            (_showNsfw || !plugin.nsfw) &&
            current(plugin))
        .toList();
    if (plugins.isEmpty) {
      return const PluginSearchResult(items: [], failures: []);
    }

    final results = List<PluginSearchResult?>.filled(plugins.length, null);
    final activeTokens = <int, ({PluginManifest plugin, CancelToken token})>{};
    void onRegistryChanged() {
      for (final entry in activeTokens.values) {
        if (!current(entry.plugin) && !entry.token.isCancelled) {
          entry.token.cancel('revoked');
        }
      }
    }

    addListener(onRegistryChanged);
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        if (cursor >= plugins.length) return;
        final index = cursor++;
        final plugin = plugins[index];
        if (!current(plugin)) {
          results[index] = const PluginSearchResult(items: [], failures: []);
          continue;
        }
        final token = CancelToken();
        activeTokens[index] = (plugin: plugin, token: token);
        PluginSearchResult failure(Object error) => PluginSearchResult(
            items: const [],
            failures: [PluginSearchFailure(plugin: plugin, error: error)]);
        try {
          final items = await _withPlugin(
            plugin.repoUrl,
            plugin.id,
            type,
            (runtime, linked) async => current(plugin)
                ? await runtime.search(keyword, page: page, cancelToken: linked)
                : const <MediaSearchItem>[],
            cancelToken: token,
          );
          results[index] = PluginSearchResult(
              items: [for (final item in items) (plugin: plugin, item: item)],
              failures: const []);
        } on PluginDisabledError {
          results[index] = const PluginSearchResult(items: [], failures: []);
        } on StateError catch (error) {
          results[index] = token.isCancelled || !current(plugin)
              ? const PluginSearchResult(items: [], failures: [])
              : failure(error);
        } on Exception catch (error) {
          results[index] = token.isCancelled || !current(plugin)
              ? const PluginSearchResult(items: [], failures: [])
              : failure(error);
        } finally {
          activeTokens.remove(index);
        }
      }
    }

    try {
      final concurrency = min(maxConcurrentSearches, plugins.length);
      await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    } finally {
      removeListener(onRegistryChanged);
      for (final entry in activeTokens.values) {
        if (!entry.token.isCancelled) entry.token.cancel('disposed');
      }
      activeTokens.clear();
    }

    return PluginSearchResult(
      items: results
          .whereType<PluginSearchResult>()
          .expand((result) => result.items)
          .where((hit) => current(hit.plugin))
          .toList(),
      failures: results
          .whereType<PluginSearchResult>()
          .expand((result) => result.failures)
          .where((failure) => current(failure.plugin))
          .toList(),
    );
  }

  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor media, {
    CancelToken? cancelToken,
  }) async {
    if (!media.hasLogicalIds) {
      throw const FormatException('Expected logical media identifiers');
    }
    logicalEpisodeId(media.epId);
    return _withPlugin(
      media.repoUrl,
      media.pluginId,
      'video',
      (runtime, token) => runtime.getPlayUrl(
        media.epId,
        mediaId: media.mediaId,
        cancelToken: token,
      ),
      room: true,
      media: media,
      cancelToken: cancelToken,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    final subTokens = _activeSubscribeTokens.toList();
    _activeSubscribeTokens.clear();
    for (final token in subTokens) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    final adultTokens = _adultTransferTokens.toList();
    _adultTransferTokens.clear();
    for (final token in adultTokens) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    unawaited(archiveService.dispose());
    _roomInstalls.close();
    _enablementChanges.close();
    super.dispose();
    if (_ownsDio) _dio.close(force: true);
  }
}

// Service construction is synchronous. Bind the legacy prefs coordinator on first use.
class _DeferredSettings implements PluginSourceSettingsStore {
  _DeferredSettings(this.storage, this.secretBox);
  final SecretBoxBridge secretBox;
  @override
  final SharedPreferencesAsync storage;
  @override
  late final SharedPreferences prefs;
  @override
  SecretTransform get encrypt => secretBox.seal;
  @override
  SecretTransform get decrypt => secretBox.unseal;
  Future<PluginSourceSettingsStore>? _binding;
  Future<PluginSourceSettingsStore> get _store =>
      _binding ??= SharedPreferences.getInstance().then((instance) {
        prefs = instance;
        return PluginSourceSettingsStore(instance,
            storage: storage, encrypt: encrypt, decrypt: decrypt);
      });
  @override
  Future<Map<String, dynamic>> redactedSnapshot(PluginManifest source) async =>
      (await _store).redactedSnapshot(source);
  @override
  Future<Map<String, dynamic>> readAll(PluginManifest source) async =>
      (await _store).readAll(source);
  @override
  Future<Object?> read(PluginManifest source, String key) async =>
      (await _store).read(source, key);
  @override
  Future<void> write(PluginManifest source, String key, Object value) async {
    await (await _store).write(source, key, value);
  }

  @override
  Future<void> reset(PluginManifest source) => removeSource(source);
  Future<bool> get _hasSettings async =>
      _binding != null ||
      (await storage.getKeys()).any((key) => key.startsWith('plugin.prefs:'));

  @override
  Future<void> removeSource(PluginManifest source) async {
    if (await _hasSettings) await (await _store).removeSource(source);
  }

  @override
  Future<void> revokeNsfw(Iterable<PluginManifest> sources) async {
    if (sources.isNotEmpty && await _hasSettings) {
      await (await _store).revokeNsfw(sources);
    }
  }
}
