import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../plugin/js_plugin_runtime.dart' show PluginCallError;
import '../plugin/plugin_cookie_jar.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_rate_limiter.dart';
import '../plugin/plugin_http.dart';
import '../plugin/plugin_image_transform.dart';
import 'comic_disk_image_cache.dart';
import 'comic_models.dart';

typedef ComicImageLoader = Future<ui.Image> Function(ComicPageSource page);

PluginFailure? comicFailure(Object error) => switch (error) {
      PluginStructuredError e => PluginFailure.values.byName(e.code.name),
      PluginCallError e => e.failure,
      PluginImageFailure e => e.failure,
      DioException e when e.response != null =>
        PluginFailure.httpStatus(e.response!.statusCode) ??
            PluginFailure.decode,
      DioException e => PluginFailure.httpError(e),
      TimeoutException() => PluginFailure.timeout,
      SocketException() || HttpException() => PluginFailure.connect,
      _ => null,
    };

String comicFailureMessage(PluginFailure failure) => switch (failure) {
      PluginFailure.lockedChapter => '该章节需站点付费或权限解锁',
      PluginFailure.challengeRequired => '站点触发安全验证，请在内置浏览器中完成验证',
      PluginFailure.loginRequired => '请前往源设置或内置浏览器登录',
      _ => failure.message,
    };

class _PageError extends ComicPageLoadState {
  final PluginFailure kind;
  _PageError(this.kind, int attempt)
      : super(
            phase: ComicPageLoadPhase.error,
            attempt: attempt,
            errorMessage: comicFailureMessage(kind));
}

extension ComicPageFailure on ComicPageLoadState {
  PluginFailure? get failure =>
      switch (this) { _PageError e => e.kind, _ => null };
}

ComicPageSource comicPageSource(ComicPage page) => ComicPageSource(
    index: page.index,
    url: page.url,
    isLazy: page.isLazy,
    pageToken: page.pageToken,
    requestMethod: page.requestMethod,
    requestBody: page.requestBody,
    httpHeaders: page.httpHeaders,
    imageTransform: page.imageTransform,
    archiveEntry: page.archiveEntry,
    width: page.width,
    height: page.height);

typedef ArchivePageExtractor = Future<Uint8List> Function(
    String repoUrl,
    String pluginId,
    Uri uri,
    PluginArchiveEntry entry,
    Map<String, String> headers,
    CancelToken token);

class ComicImagePreloader extends ChangeNotifier {
  ComicImagePreloader(
      {this.pageUrlResolver,
      this.extractArchivePage,
      this.resolverForChapter,
      this.repoUrl,
      this.pluginId,
      this.cookieJar,
      this.rateLimiter,
      ComicImageLoader? load,
      ComicDiskImageCache? disk})
      : _load = load,
        _disk = disk ?? ComicDiskImageCache();

  ArchivePageExtractor? extractArchivePage;
  final PageUrlResolver? pageUrlResolver;
  final PageUrlResolver Function(ComicMedia)? resolverForChapter;
  final String? repoUrl, pluginId;
  final PluginCookieJar? cookieJar;
  final PluginHostRateLimiter? rateLimiter;
  // Page identity separates the current and prefetched chapters at equal indices.
  final _resolvedPages = <ComicPageSource, ComicPageSource>{};
  final _refreshed = <ComicPageSource>{};
  int _resolving = 0;
  final ComicImageLoader? _load;
  final ComicDiskImageCache _disk;
  static const _png = 'data:image/png;base64,';
  static const _mib = 1024 * 1024;
  static final _mobile = Platform.isAndroid || Platform.isIOS;
  int _maxDecoded = (_mobile ? 64 : 160) * _mib;
  int _maxEncoded = (_mobile ? 32 : 64) * _mib;
  int _ahead = 4;
  int _decodedBytes = 0;
  int _encodedBytes = 0;
  final _encoded = <ComicImageKey, Uint8List>{};
  final _images = <ComicPageSource, ui.Image>{};
  final _animations = <ComicPageSource, VoidCallback>{};
  final _errors = <ComicPageSource, Type>{};
  final _states = <ComicPageSource, ComicPageLoadState>{};
  final _active = <ComicPageSource, CancelToken>{};
  final _backoff = <ComicPageSource, Timer>{};
  final _forced = <ComicPageSource>{};
  final _visible = <ComicPageSource>{};
  final _window = <ComicPageSource>{};
  final _next = <ComicPageSource>{};
  ComicMedia? _chapter;
  ComicMedia? _nextChapter;
  int? _registration;
  bool _spread = false;

  // Original image listeners expect a frame or a terminal error on notification.
  VoidCallback? onStateChanged;

  ui.Image? image(ComicPageSource page) => _images[page];
  Type? error(ComicPageSource page) => _errors[page];
  ComicPageLoadState stateOf(ComicPageSource page) =>
      _states[page] ?? const ComicPageLoadState();

  void configure(
      {int? preloadAheadPages, int? maxDecodedBytes, int? maxEncodedBytes}) {
    if (preloadAheadPages != null) {
      if (!ComicPreferences.supportedPreloadAheadPages
          .contains(preloadAheadPages)) {
        throw ArgumentError.value(preloadAheadPages);
      }
      _ahead = preloadAheadPages;
    }
    if (maxDecodedBytes != null) {
      _maxDecoded = maxDecodedBytes.clamp(0, (_mobile ? 64 : 160) * _mib);
    }
    if (maxEncodedBytes != null) {
      _maxEncoded = maxEncodedBytes.clamp(0, (_mobile ? 32 : 64) * _mib);
    }
    _trimEncoded();
    while (_decodedBytes > _maxDecoded && _images.isNotEmpty) {
      _dropImage(_oldestUnpinned() ?? _images.keys.first);
    }
  }

  void setChapter(ComicMedia chapter, int? registration,
      {required bool spread}) {
    if (_chapter != null &&
        (_chapter!.book.repoUrl != chapter.book.repoUrl ||
            _chapter!.book.pluginId != chapter.book.pluginId ||
            registration != _registration)) {
      invalidate();
    }
    if (_chapter != null && !_chapter!.sameChapter(chapter)) {
      for (final page
          in _window.where((p) => p.isLazy && _active.containsKey(p))) {
        _forget(page);
      }
    }
    _chapter = chapter;
    _registration = registration;
    _spread = spread;
  }

  ComicImageKey _key(ComicPageSource page) => comicImageKey(
      _next.contains(page) ? _nextChapter : _chapter, _registration, page);

  void show(List<ComicPageSource> pages, List<int> visible) {
    _visible
      ..clear()
      ..addAll(visible.map((i) => pages[i]));
    final window = {
      ..._visible,
      for (var i = 1; i <= _ahead && visible.last + i < pages.length; i++)
        pages[visible.last + i],
      if (visible.first > 0 && pages[visible.first - 1].archiveEntry == null)
        pages[visible.first - 1],
      if ((_spread || visible.length == 2) &&
          visible.first > 1 &&
          pages[visible.first - 2].archiveEntry == null)
        pages[visible.first - 2],
    };
    for (final page in _window.difference(window)) {
      _forget(page);
    }
    for (final page in _visible.where(_active.containsKey).skip(2).toList()) {
      _cancel(page);
    }
    _window
      ..clear()
      ..addAll(window);
    for (final page in _visible) {
      final hit = _images.remove(page);
      if (hit != null) _images[page] = hit;
      if (stateOf(page).phase == ComicPageLoadPhase.idle) _states.remove(page);
    }
    _queue(window);
    _pump();
  }

  void warmNext(ComicMedia media, List<ComicPageSource> pages) {
    _nextChapter = media;
    _next.addAll(pages.take(2).where((p) => p.archiveEntry == null));
    _queue(_next);
    _pump();
  }

  void clearNext({bool promote = false}) {
    for (final page in _next) {
      if (!promote) {
        _removeEncoded(_key(page));
        _forget(page);
      } else {
        _window.add(page);
      }
    }
    _next.clear();
    _nextChapter = null;
  }

  void _queue(Iterable<ComicPageSource> pages) {
    for (final page in pages) {
      _states.putIfAbsent(page,
          () => const ComicPageLoadState(phase: ComicPageLoadPhase.queued));
    }
  }

  void _cancel(ComicPageSource page) {
    _active.remove(page)?.cancel();
    _animations.remove(page)?.call();
    _backoff.remove(page)?.cancel();
    _forced.remove(page);
    _states.remove(page);
  }

  void _forget(ComicPageSource page) {
    _cancel(page);
    _resolvedPages.remove(page);
    _refreshed.remove(page);
    _errors.remove(page);
    _dropImage(page);
  }

  void stopRequests() {
    for (final page in {..._active.keys, ..._backoff.keys}) {
      _cancel(page);
    }
    _states.removeWhere((_, state) => state.isLoading);
  }

  void retry(ComicPageSource page) {
    if (!_window.contains(page)) return;
    _forget(page);
    final key = _key(page);
    _removeEncoded(key);
    unawaited(_disk.remove(key));
    _forced.add(page);
    _queue([page]);
    _pump();
    onStateChanged?.call();
  }

  void _pump() {
    for (final page in _window.followedBy(_next)) {
      if (stateOf(page).phase != ComicPageLoadPhase.queued ||
          _backoff.containsKey(page)) {
        continue;
      }
      if (page.isLazy && !_resolvedPages.containsKey(page) && _resolving >= 2) {
        continue;
      }
      if (_visible.contains(page)) {
        if (_active.keys.where(_visible.contains).length >= 2) return;
        if (_active.length == 3) {
          final victim = _window.followedBy(_next).lastWhere(
              (p) => !_visible.contains(p) && _active.containsKey(p));
          _cancel(victim);
          _queue([victim]);
        }
      }
      if (_active.length >= 3) return;
      final token = CancelToken();
      _active[page] = token;
      unawaited(_fetch(page, token));
    }
  }

  void _phase(ComicPageSource page, ComicPageLoadPhase phase,
      {double? progress}) {
    _states[page] = ComicPageLoadState(
        phase: phase, attempt: stateOf(page).attempt, progress: progress);
  }

  ComicMedia? _media(ComicPageSource page) =>
      _next.contains(page) ? _nextChapter : _chapter;

  Future<ComicPageSource> _resolve(
      ComicPageSource page, CancelToken token) async {
    _resolving++;
    try {
      final resolver =
          resolverForChapter?.call(_media(page)!) ?? pageUrlResolver;
      if (resolver == null) throw PluginImageFailure(PluginFailure.parseError);
      final result = await resolver(
          ComicPage(
              index: page.index,
              url: page.url,
              isLazy: true,
              pageToken: page.pageToken,
              requestMethod: page.requestMethod,
              requestBody: page.requestBody,
              httpHeaders: page.httpHeaders,
              imageTransform: page.imageTransform,
              width: page.width,
              height: page.height),
          cancelToken: token);
      if (token.isCancelled) throw token.cancelError!;
      if (result.isLazy) throw PluginImageFailure(PluginFailure.parseError);
      return _resolvedPages[page] = comicPageSource(result);
    } finally {
      _resolving--;
      scheduleMicrotask(_pump);
    }
  }

  Future<void> _fetch(ComicPageSource page, CancelToken token) async {
    final key = _key(page);
    final attempt = stateOf(page).attempt;
    _phase(page, ComicPageLoadPhase.downloading);
    try {
      final request = page.isLazy
          ? _resolvedPages[page] ?? await _resolve(page, token)
          : page;
      if (token.isCancelled) return;
      final image =
          await (_load?.call(request) ?? _decode(page, request, key, token));
      if (token.isCancelled) {
        image.dispose();
        return;
      }
      if (_insert(page, image)) _phase(page, ComicPageLoadPhase.ready);
    } on Exception catch (error) {
      if (!token.isCancelled) _failed(page, key, error, attempt);
    } on StateError catch (error) {
      if (!token.isCancelled) _failed(page, key, error, attempt);
    } finally {
      if (!token.isCancelled) {
        _active.remove(page);
        if (!_backoff.containsKey(page)) _forced.remove(page);
        _pump();
        notifyListeners();
      }
    }
  }

  void _failed(
      ComicPageSource page, ComicImageKey key, Object error, int attempt) {
    final failure = comicFailure(error) ?? PluginFailure.decode;
    // pluginImageBytes reports unmapped statuses as StateError.
    final expired = failure == PluginFailure.http403 ||
        error is StateError && error.message == 'Image HTTP 410' ||
        error is DioException && error.response?.statusCode == 410;
    if (expired && _resolvedPages.containsKey(page) && _refreshed.add(page)) {
      _resolvedPages.remove(page);
      _states[page] = ComicPageLoadState(
          phase: ComicPageLoadPhase.queued, attempt: attempt);
      return;
    }
    const transient = {
      PluginFailure.timeout,
      PluginFailure.connect,
      PluginFailure.http429,
      PluginFailure.rateLimited,
      PluginFailure.http5xx
    };
    if (attempt < 2 && transient.contains(failure)) {
      _states[page] = ComicPageLoadState(
          phase: ComicPageLoadPhase.queued, attempt: attempt + 1);
      _backoff[page] =
          Timer(Duration(milliseconds: attempt == 0 ? 400 : 1200), () {
        _backoff.remove(page);
        _pump();
        onStateChanged?.call();
      });
      return;
    }
    _removeEncoded(key);
    unawaited(_disk.remove(key));
    _errors[page] = error.runtimeType;
    _states[page] = _PageError(failure, attempt);
  }

  Future<ui.Image> _decode(ComicPageSource page, ComicPageSource request,
      ComicImageKey key, CancelToken token) async {
    Uint8List? bytes;
    final book = _media(page)?.book;
    final repo = book?.repoUrl ?? repoUrl;
    final source = book?.pluginId ?? pluginId;
    final jar = cookieJar;
    var cacheable = !page.isLazy && request.requestMethod != 'POST';
    if (cacheable && jar != null && !request.url.startsWith(_png)) {
      cacheable = repo != null &&
          source != null &&
          (await jar.buildCookieHeader(repo, source, Uri.parse(request.url)))
              .isEmpty &&
          await jar.loadSourceUserAgent(repo, source) == null;
      if (token.isCancelled) throw token.cancelError!;
    }
    var downloaded = false;
    final diskAllowed = cacheable &&
        key.diskAllowed &&
        key.transform == null &&
        !_next.contains(page);
    if (request.url.startsWith(_png)) {
      if (request.httpHeaders.isNotEmpty || request.url.length > 128 * 1024) {
        throw const FormatException('离线漫画图片无效');
      }
      bytes = base64Decode(request.url.substring(_png.length));
      cacheable = false;
    } else if (cacheable && !_forced.contains(page)) {
      bytes = _encoded.remove(key);
      if (bytes != null) {
        _encoded[key] = bytes;
      } else if (diskAllowed) {
        bytes = await _disk.read(key);
        if (token.isCancelled) throw token.cancelError!;
      }
    }
    if (bytes == null) {
      downloaded = true;
      final entry = request.archiveEntry;
      if (entry != null) {
        final extract = extractArchivePage;
        if (extract == null || repo == null || source == null) {
          throw StateError('Archive source unavailable');
        }
        bytes = await extract(repo, source, pluginHttpUri(request.url), entry,
            request.httpHeaders, token);
      } else {
        bytes = await pluginImageBytes(request.url, request.httpHeaders,
            repoUrl: repo,
            pluginId: source,
            cookieJar: cookieJar,
            rateLimiter: rateLimiter,
            requestMethod: request.requestMethod,
            requestBody: request.requestBody,
            cancelToken: token,
            onUncacheable: () => cacheable = false,
            onProgress: (received, total) {
              if (token.isCancelled || total <= 0) return;
              final progress = (received / total).clamp(0.0, 1.0);
              if (stateOf(page).progress == progress) return;
              _phase(page, ComicPageLoadPhase.downloading, progress: progress);
              onStateChanged?.call();
            });
      }
    }
    if (token.isCancelled) throw token.cancelError!;
    _phase(page, ComicPageLoadPhase.decoding);
    onStateChanged?.call();
    final ui.Image image;
    if (request.imageTransform?.skipsGif(bytes) == true) {
      final codec = await pluginImageCodec(bytes);
      if (token.isCancelled) {
        codec.dispose();
        throw token.cancelError!;
      }
      image = await _playGif(page, codec);
    } else {
      image = await decodeAndTransformPluginImage(bytes,
          transform: request.imageTransform);
    }
    if (cacheable && !token.isCancelled) {
      if (bytes.length <= _maxEncoded) {
        _removeEncoded(key);
        _encoded[key] = bytes;
        _encodedBytes += bytes.length;
        _trimEncoded();
      }
      if (downloaded && diskAllowed) {
        await _disk.write(key, bytes, current: () => !token.isCancelled);
      }
    }
    return image;
  }

  void _removeEncoded(ComicImageKey key) {
    _encodedBytes -= _encoded.remove(key)?.length ?? 0;
  }

  void _trimEncoded() {
    while (_encodedBytes > _maxEncoded && _encoded.isNotEmpty) {
      _removeEncoded(_encoded.keys.first);
    }
  }

  ComicPageSource? _oldestUnpinned() =>
      _images.keys.where((page) => !_visible.contains(page)).firstOrNull;

  void _dropImage(ComicPageSource page) {
    _animations.remove(page)?.call();
    final image = _images.remove(page);
    if (image == null) return;
    _decodedBytes -= image.width * image.height * 4;
    image.dispose();
    _states.remove(page);
  }

  bool _insert(ComicPageSource page, ui.Image image) {
    final size = image.width * image.height * 4;
    while (_decodedBytes + size > _maxDecoded ||
        _images.length >= (_mobile ? 16 : 32)) {
      final victim = _oldestUnpinned();
      if (victim == null || size > _maxDecoded) {
        image.dispose();
        _animations.remove(page)?.call();
        if (!_visible.contains(page)) {
          _states[page] = const ComicPageLoadState();
          return false;
        }
        throw const FormatException('图片超出内存预算');
      }
      _dropImage(victim);
      _states[victim] = const ComicPageLoadState();
    }
    _images[page] = image;
    _decodedBytes += size;
    return true;
  }

  Future<ui.Image> _playGif(ComicPageSource page, ui.Codec codec) {
    final first = Completer<ui.Image>();
    final stream = MultiFrameImageStreamCompleter(
        codec: SynchronousFuture(codec), scale: 1);
    final listener = ImageStreamListener((info, _) {
      if (!first.isCompleted) {
        first.complete(info.image);
      } else {
        _images[page]!.dispose();
        _images[page] = info.image;
        notifyListeners();
      }
    }, onError: (error, stack) {
      _animations.remove(page)!();
      if (_images.containsKey(page)) {
        _dropImage(page);
        _failed(page, _key(page), const FormatException(), 0);
        notifyListeners();
      }
    });
    _animations[page] = () {
      stream.removeListener(listener);
      if (!first.isCompleted) {
        first.completeError(const FormatException('Image transform failed'));
      }
    };
    stream.addListener(listener);
    return first.future;
  }

  /// Clears Tier-1 decoded images, Tier-2a encoded bytes, and Tier-2b disk
  /// partition belonging to `(repoUrl, pluginId)`. Cancels active requests for
  /// that source if currently loaded; never touches other sources or auth state.
  Future<void> clearSourceCache(String repoUrl, String pluginId) async {
    final partition =
        sha256.convert(utf8.encode(jsonEncode([repoUrl, pluginId]))).toString();
    final encodedKeys =
        _encoded.keys.where((key) => key.partition == partition).toList();
    for (final key in encodedKeys) {
      _removeEncoded(key);
    }
    var touchedActive = false;
    if (_chapter != null &&
        _chapter!.book.repoUrl == repoUrl &&
        _chapter!.book.pluginId == pluginId) {
      for (final page in _window.toList()) {
        _forget(page);
      }
      touchedActive = true;
    }
    if (_nextChapter != null &&
        _nextChapter!.book.repoUrl == repoUrl &&
        _nextChapter!.book.pluginId == pluginId) {
      for (final page in _next.toList()) {
        _forget(page);
      }
      touchedActive = true;
    }
    await _disk.clearPartition(partition);
    if (touchedActive || encodedKeys.isNotEmpty) {
      onStateChanged?.call();
      notifyListeners();
    }
  }

  void invalidate() {
    stopRequests();
    for (final page in {..._window, ..._next}) {
      _forget(page);
    }
    _visible.clear();
    _window.clear();
    _next.clear();
    _chapter = _nextChapter = null;
    _encoded.clear();
    _encodedBytes = 0;
    unawaited(_disk.clear());
  }

  @override
  void dispose() {
    invalidate();
    super.dispose();
  }
}
