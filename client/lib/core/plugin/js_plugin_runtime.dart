import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:isolate';
import 'dart:typed_data';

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
import 'plugin_archive_service.dart';
import 'plugin_ssrf_guard.dart';
import 'plugin_zip_core.dart';
import 'plugin_cookie_jar.dart';
import 'plugin_rate_limiter.dart';
import 'plugin_source_settings_store.dart';
import 'plugin_crypto.dart';
import 'plugin_html.dart';
import 'plugin_http.dart';
import 'plugin_models.dart';

// Fetchers are shared across sources. Keep each operation's identity and
// cancellation local to its async chain, even for concurrent page ranges.
typedef _ArchiveRequest = ({PluginManifest plugin, CancelToken token});

class PluginArchiveHost {
  late final PluginArchiveService service;

  PluginArchiveHost(Dio dio, PluginCookieJar jar, PluginHostRateLimiter limiter,
      {PluginArchiveService? service,
      String? userAgentOverride,
      @visibleForTesting bool allowLoopbackForTest = false,
      GuoappHostLookup? hostLookup}) {
    this.service = service ??
        PluginArchiveService(rangeFetcher: (
            {required uri,
            required rangeHeader,
            required headers,
            required maxBytes,
            required timeout}) async {
          final (:plugin, :token) =
              Zone.current[_ArchiveRequest] as _ArchiveRequest;
          final response = await pluginRangeBytes(dio, plugin, uri.toString(),
              rangeHeader: rangeHeader,
              maxBytes: maxBytes,
              headers: headers,
              cookieJar: jar,
              sourceScope: jsonEncode([plugin.repoUrl, plugin.id]),
              rateLimiter: limiter,
              userAgentOverride: userAgentOverride,
              cancelToken: token,
              // Forwarded only from the test constructor.
              // ignore: invalid_use_of_visible_for_testing_member
              allowLoopbackForTest: allowLoopbackForTest,
              hostLookup: hostLookup);
          return ArchiveRangeResult(
              statusCode: response.statusCode,
              bytes: response.bytes,
              contentRange: response.contentRange,
              totalLength: response.totalLength,
              truncated: response.truncated);
        }, streamFetcher: (
            {required uri,
            required headers,
            required maxBytes,
            required timeout,
            required onChunk}) {
          final (:plugin, :token) =
              Zone.current[_ArchiveRequest] as _ArchiveRequest;
          return pluginStreamPublicBytes(dio, plugin, uri.toString(),
              onChunk: onChunk,
              maxBytes: maxBytes,
              headers: headers,
              cookieJar: jar,
              sourceScope: jsonEncode([plugin.repoUrl, plugin.id]),
              rateLimiter: limiter,
              userAgentOverride: userAgentOverride,
              cancelToken: token,
              // Forwarded only from the test constructor.
              // ignore: invalid_use_of_visible_for_testing_member
              allowLoopbackForTest: allowLoopbackForTest,
              hostLookup: hostLookup);
        });
  }

  Future<T> _run<T>(PluginManifest plugin, CancelToken? parent,
      Duration timeout, Future<T> Function() action) async {
    if (parent?.isCancelled == true) throw parent!.cancelError!;
    final token = CancelToken();
    final cancellation =
        parent?.whenCancel.asStream().listen((_) => token.cancel());
    final timer = Timer(timeout, () => token.cancel('HTTP timeout'));
    try {
      // DNS lookup may still be pending when Dio receives cancellation.
      return await Future.any<T>([
        runZoned(action,
            zoneValues: {_ArchiveRequest: (plugin: plugin, token: token)}),
        token.whenCancel.then<T>((error) => throw error),
      ]);
    } catch (_) {
      token.cancel();
      rethrow;
    } finally {
      timer.cancel();
      await cancellation?.cancel();
    }
  }

  Future<List<PluginZipEntry>> list(PluginManifest plugin, Uri uri,
          Map<String, String> headers, Duration timeout, CancelToken? token) =>
      _run(
          plugin,
          token,
          timeout,
          () => service.listRemoteEntries(
              repoUrl: plugin.repoUrl,
              pluginId: plugin.id,
              uri: uri,
              headers: headers,
              timeout: timeout));

  Future<Uint8List> extract(
          PluginManifest plugin, Uri uri, PluginArchiveEntry entry,
          {Map<String, String> headers = const {}, CancelToken? cancelToken}) =>
      _run(
          plugin,
          cancelToken,
          const Duration(seconds: 15),
          () => service.extractPageBytes(
              repoUrl: plugin.repoUrl,
              pluginId: plugin.id,
              uri: uri,
              headers: headers,
              entry: PluginZipEntry.fromJson(entry.toJson())));
}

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
  final Future<void> Function(Future<void> Function())? serializeStorageWrite;
  final bool _allowLoopbackForTest;
  final GuoappHostLookup? _hostLookup;
  final String? userAgentOverride;
  final PluginArchiveHost? _sharedArchives;
  late final archives = _sharedArchives ??
      PluginArchiveHost(_dio, cookieJar, rateLimiter,
          userAgentOverride: userAgentOverride,
          // ignore: invalid_use_of_visible_for_testing_member
          allowLoopbackForTest: _allowLoopbackForTest,
          hostLookup: _hostLookup);
  final GuoappHostLookup? _guoappHostLookup;
  final bool _allowGuoappLoopbackForTest;
  final Duration _guoappCallTimeout;
  PluginManifest? _manifest;
  final PluginCookieJar cookieJar;
  final PluginHostRateLimiter rateLimiter;
  PluginSourceSettingsStore? _settings;
  Future<PluginSourceSettingsStore> get _store async => _settings ??=
      PluginSourceSettingsStore(await SharedPreferences.getInstance(),
          storage: _storage);
  String get _scope => jsonEncode([_manifest!.repoUrl, _manifest!.id]);
  final _configuredHosts = <String>{};
  int skippedCount = 0;
  Future<void>? _tail;
  Object? _activeCall;
  CancelToken? _activeToken;
  PluginCallError? _failure;
  late List<String> _storageScope;

  PluginManifest? get manifest => _manifest;

  @visibleForTesting
  GuoappIsolateEngine? get debugGuoappEngine => _guoappEngine;

  JsPluginRuntime({
    Dio? dio,
    SharedPreferencesAsync? storage,
    this.isAuthorized,
    this.serializeStorageWrite,
    this.userAgentOverride,
    PluginArchiveHost? archives,
    @visibleForTesting bool allowLoopbackForTest = false,
    GuoappHostLookup? hostLookup,
    PluginCookieJar? cookieJar,
    PluginHostRateLimiter? rateLimiter,
    PluginSourceSettingsStore? settingsStore,
    GuoappHostLookup? guoappHostLookup,
    @visibleForTesting bool allowGuoappLoopbackForTest = false,
    @visibleForTesting Duration guoappCallTimeout = const Duration(seconds: 30),
  })  : _storage = storage ?? SharedPreferencesAsync(),
        _ownsDio = dio == null,
        _sharedArchives = archives,
        _hostLookup = hostLookup,
        _allowLoopbackForTest = allowLoopbackForTest,
        cookieJar = cookieJar ?? PluginCookieJar(storage),
        rateLimiter = rateLimiter ?? PluginHostRateLimiter(),
        _settings = settingsStore,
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
        'lazyPages': 'resolvePageUrl',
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
      final plugin = registration ?? declared;
      _configuredHosts.clear();

      final base = plugin.mirrors.isEmpty
          ? plugin.baseUrl
          : resolveEffectiveBaseUrl(
              plugin, await (await _store).redactedSnapshot(plugin));
      if (_js != js || isAuthorized?.call() == false) {
        throw StateError('Plugin revoked');
      }
      _manifest = plugin;
      _evaluate('__setBase(${jsonEncode(base)})');
      final limit = plugin.rateLimit;
      if (limit != null) {
        for (final host in {
          ...limit.hosts.keys,
          if (base.isNotEmpty) Uri.parse(base).host
        }) {
          _configureHost(host);
        }
      }
      return plugin;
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
    final owner = _activeCall;
    void record(PluginFailure? failure) {
      if (_js != js || owner != _activeCall) return;
      _failure = failure == null
          ? null
          : PluginCallError(failure,
              legacyMethod: _v2 || _manifest?.type == 'comic' ? null : method);
    }

    String reply;
    try {
      if (_js != js || _manifest == null || isAuthorized?.call() == false) {
        throw StateError('Plugin not loaded');
      }
      final value =
          await _handle(method, args['params'], cancelToken: _activeToken);
      if (isAuthorized?.call() == false) throw StateError('Plugin revoked');
      if (method == 'http.request') {
        final status = (value as Map)['status'] as int?;
        final failure = value['failure'] as String?;
        record(failure == null ||
                (status == 429 && failure == PluginFailure.rateLimited.name)
            ? PluginFailure.httpStatus(status)
            : PluginFailure.values.byName(failure));
      }
      reply = jsonEncode({'value': value});
    } on Exception catch (error) {
      record(switch (method) {
        'http.request' ||
        'archive.listZipEntries' =>
          PluginFailure.httpError(error),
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
    if (_js != js) return;
    // Settle cancelled promises too, so queued crypto calls can release their turn.
    if (owner != _activeCall) reply = '{"error":"Plugin call expired"}';
    _evaluate('__reply($id, $reply)');
  }

  void _configureHost(String host) {
    final limit = _manifest!.rateLimit;
    if (limit == null || !_configuredHosts.add(host)) return;
    final config = limit.hosts[host] ?? limit;
    rateLimiter.configure(_scope, host, config.permits, config.periodMs);
  }

  Future<Object?> _handle(String method, Map<String, dynamic> params,
      {CancelToken? cancelToken}) async {
    switch (method) {
      case 'prefs.get':
      case 'prefs.getAll':
      case 'prefs.set':
        final plugin = _manifest!;
        final store = await _store;
        if (plugin != _manifest || isAuthorized?.call() == false) {
          throw StateError('Plugin revoked');
        }
        if (method == 'prefs.getAll') return store.readAll(plugin);
        final key = params['key'] as String;
        if (method == 'prefs.get') return store.read(plugin, key);
        await store.write(plugin, key, params['value'] as Object);
        if (key == '_mirror') {
          return resolveEffectiveBaseUrl(plugin, {'_mirror': params['value']});
        }
        return null;
      case 'http.setRateLimit':
        final host = (params['host'] as String).toLowerCase();
        if (host.isEmpty || Uri.tryParse('https://$host')?.host != host) {
          throw const FormatException('Invalid host');
        }
        rateLimiter.configure(
            _scope, host, params['permits'] as int, params['periodMs'] as int);
        _configuredHosts.add(host);
        return true;
      case 'http.request':
        _configureHost(pluginHttpUri(params['url'] as String).host);
        return pluginRequest(_dio, _manifest!, params,
            cookieJar: cookieJar,
            rateLimiter: rateLimiter,
            sourceScope: _scope,
            userAgentOverride: userAgentOverride,
            // ignore: invalid_use_of_visible_for_testing_member
            allowLoopbackForTest: _allowLoopbackForTest,
            hostLookup: _hostLookup,
            cancelToken: cancelToken);
      case 'archive.listZipEntries':
        final uri = pluginHttpUri(params['url']);
        PluginSsrfGuard.rejectRawAuthority(params['url'] as String);
        final ms = params['timeoutMs'] ?? 15000;
        if (ms is! int || ms <= 0) {
          throw const FormatException('Invalid timeout');
        }
        final headers = pluginHeaders(params['headers']);
        _configureHost(uri.host);
        return archives.list(_manifest!, uri, headers,
            Duration(milliseconds: ms.clamp(1, 15000)), cancelToken);
      case 'html.parse':
        return _html!.parse(params);
      case 'html.query':
        return _html!.query(params);
      case 'html.xpath':
        final doc = html_parser.parse(params['html'] as String);
        final result = HtmlXPath.node(doc).query(params['expr'] as String);
        return result.attrs.map((e) => e ?? '').toList();
      case 'crypto.sha512':
      case 'crypto.hmacSha512':
      case 'crypto.sha1':
      case 'crypto.hmacSha1':
      case 'crypto.hexEncode':
      case 'crypto.hexDecode':
      case 'crypto.xorBytes':
      case 'crypto.gunzip':
        return pluginCrypto(method, params);
      case 'crypto.rsaEncrypt':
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
        await _writeStorage(key,
            method == 'storage.remove' ? null : params['value'] as String);
        return 'ok';
      default:
        throw UnsupportedError('Unknown SDK method');
    }
  }

  // Keep the runtime out of the closure context sent to Isolate.run in _handle.
  Future<void> _writeStorage(String key, String? value) {
    Future<void> write() {
      if (isAuthorized?.call() == false) throw StateError('Plugin revoked');
      return value == null
          ? _storage.remove(key)
          : _storage.setString(key, value);
    }

    // Revocation must enumerate keys after previously accepted writes.
    return serializeStorageWrite?.call(write) ?? write();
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
      skippedCount = 0;
      for (final row in rows) {
        try {
          final hit = MediaSearchItem.fromJson(row);
          if (_v2) {
            comic.comicId(row['mediaId']);
            if (row['title'] == null) {
              throw const FormatException('Missing title');
            }
            if (hit.cover.isNotEmpty) pluginHttpUri(hit.cover);
          } else if (_manifest?.type == 'comic') {
            logicalComicId(hit.mediaId);
          }
          items.add(hit);
        } on FormatException {
          skippedCount++;
        } on TypeError {
          skippedCount++;
        }
      }
      if (items.isEmpty && skippedCount > 0) {
        throw const FormatException('Invalid cards');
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
    return _call('getChapterPages', chapterOnly ? [chapterId] : ids, (data) {
      final pages = ComicPage.parsePages(data, pluginId: plugin.id);
      for (final page in pages) {
        if (page.archiveEntry == null) continue;
        if (page.isLazy || page.requestMethod == 'POST') {
          throw const FormatException('Invalid archive page request');
        }
        PluginSsrfGuard.rejectRawAuthority(page.url);
      }
      return pages;
    }, cancelToken: cancelToken);
  }

  Future<ComicPage> resolvePageUrl(
      PluginManifest plugin, String comicId, String chapterId, String pageToken,
      {int index = 0, CancelToken? cancelToken}) {
    if (plugin.id != _manifest?.id ||
        plugin.repoUrl != _manifest?.repoUrl ||
        _manifest?.type != 'comic') {
      throw StateError('Expected loaded comic plugin');
    }
    comic.validatePageRequest('', true, pageToken, null, null);
    return _call('resolvePageUrl',
        [comic.comicId(comicId), comic.comicId(chapterId), pageToken], (data) {
      final page = ComicPage.fromJson(
          {...data as Map<String, dynamic>, 'index': index},
          pluginId: plugin.id);
      if (page.isLazy) throw const FormatException('Expected resolved page');
      pluginHttpUri(page.url);
      return page;
    }, cancelToken: cancelToken);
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
    // QuickJS host messages carry request IDs but no async caller identity.
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      if (context != _js ||
          isAuthorized?.call() == false ||
          cancelToken?.isCancelled == true) {
        throw StateError('Plugin revoked');
      }
      _activeCall = done;
      _activeToken = cancelToken;
      _failure = null;
      // Rejections may contain arbitrary JS values. Only serialized results cross the bridge.
      final result = _evaluate('''
        (async () => {
          try { return JSON.stringify(await globalThis.$method(...${jsonEncode(args)})); }
          catch (error) { return typeof error?.cadenceCode === 'string' ? ':'+error.cadenceCode : false; }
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
        throw _failure ?? PluginCallError(PluginFailure.script);
      }
      if (raw is String && raw.startsWith(':')) {
        final code = PluginFailureCode.values
            .where((c) => c.name == raw.substring(1))
            .firstOrNull;
        throw PluginCallError(code == null
            ? PluginFailure.script
            : PluginFailure.values.byName(code.name));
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
      _activeCall = null;
      _activeToken = null;
      if (_tail == done.future) _tail = null;
      done.complete();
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
    if (_sharedArchives == null) unawaited(archives.service.dispose());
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
        sha512: text => cryptoCall('crypto.sha512',{text}),
        hmacSha512: (text,key) => cryptoCall('crypto.hmacSha512',{text,key}),
        rsaEncrypt: opts => cryptoCall('crypto.rsaEncrypt',{...opts}),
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
    let baseUrl;
    Object.defineProperty(globalThis,'__setBase',{value: value => {
      if (baseUrl === undefined) baseUrl = value;
    }});
    globalThis.cadence = {
      source: Object.freeze({get baseUrl() { return baseUrl; }}),
      prefs: {
        get: key => call('prefs.get', {key}),
        getAll: () => call('prefs.getAll', {}),
        async set(key, value) {
          const base = await call('prefs.set', {key, value});
          if (key === '_mirror') baseUrl = base;
        }
      },
      error(code, message) {
        throw Object.assign(new Error(message), {cadenceCode: code});
      },
      ...sdk,
      archive: {listZipEntries: opts => call('archive.listZipEntries',opts)},
      http: {
        setRateLimit: opts => call('http.setRateLimit', {...opts}),
        request: sdk.http.request,
        getBytes: (url, options) => call('http.request', {...options,url,method:'GET',responseType:'base64'}),
        postBytes: (url, body, options) => call('http.request', {...options,url,body,method:'POST',responseType:'base64'}),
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
