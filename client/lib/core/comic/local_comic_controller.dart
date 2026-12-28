import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import '../plugin/plugin_cookie_jar.dart';
import '../plugin/plugin_models.dart' show PageUrlResolver;
import '../plugin/plugin_rate_limiter.dart';
import '../storage/local_comic_store.dart';
import 'comic_disk_image_cache.dart';
import 'comic_image_preloader.dart';
import 'comic_models.dart';

typedef ComicViewportRequest = ({int generation, ComicPosition position});
typedef _CancelableLoader = Future<List<ComicPageSource>>
    Function(ComicMedia media, {CancelToken? cancelToken});

enum ComicPositioning { target, relayout, applied }

/// Owned by the reader. A room borrows its gesture and positioning callbacks.
class LocalComicController extends ChangeNotifier {
  final LocalComicStore store;
  final ComicChapterPagesLoader loadPages;

  /// Plugin bridges recheck authorization and version before reusing a page table.
  final Future<bool> Function(ComicMedia media)? canReuse;
  final ComicImagePreloader images;
  final Listenable? registrations;
  final int Function(ComicBookKey book)? registrationGeneration;
  int? _pageGeneration;
  VoidCallback? onRevoked;

  LocalComicController(
      {required this.store,
      required this.loadPages,
      this.canReuse,
      this.registrations,
      this.registrationGeneration,
      PageUrlResolver Function(ComicMedia)? resolverForChapter,
      PluginCookieJar? cookieJar,
      PluginHostRateLimiter? rateLimiter,
      ComicImageLoader? loadImage,
      ComicDiskImageCache? disk})
      : images = ComicImagePreloader(
            resolverForChapter: resolverForChapter,
            cookieJar: cookieJar,
            rateLimiter: rateLimiter,
            load: loadImage,
            disk: disk) {
    images.onStateChanged = notifyListeners;
    images.addListener(_checkPrefetch);
    registrations?.addListener(_checkRegistration);
  }

  void _checkRegistration() {
    final pending = _resolving;
    if (pending != null &&
        pending.registration != registrationGeneration?.call(pending.book)) {
      pending.token.cancel();
    }
    final media = _current;
    if (media == null ||
        _pages.isEmpty ||
        _pageGeneration == registrationGeneration?.call(media.book)) {
      return;
    }
    _pages = const [];
    _request = null;
    _clearPrefetch();
    images.invalidate();
    _error = '漫画源不可用或已变更，请检查授权并重新加载';
    onRevoked?.call();
    notifyListeners();
  }

  ComicMedia? _current;
  ComicMedia? _visible;
  ComicMedia? get current => _current;
  ComicMedia? get visibleMedia => _visible;
  List<ComicPageSource> _pages = const [];
  List<ComicPageSource> get pages => _pages;
  ComicPreferences get settings => store.settings;
  ComicPageLoadState pageState(int index) => index >= 0 && index < _pages.length
      ? images.stateOf(_pages[index])
      : const ComicPageLoadState();
  bool spreadVisible = true;
  List<int> get visiblePages {
    if (_pages.isEmpty) return const [];
    final index = _current!.position.pageIndex;
    return spreadVisible
        ? settings.visiblePages(index, _pages.length)
        : [index];
  }

  ValueChanged<ComicEntry>? onProgressSaved;
  String? _error;
  String? get error => _error;
  bool _loading = false;
  bool get loading => _loading;
  int _loadGeneration = 0;
  int _viewportGeneration = 0;
  ComicViewportRequest? _request;
  ComicViewportRequest? get viewportRequest => _request;
  bool _moved = false;
  bool _reading = false;
  bool _closed = false;
  Timer? _saveTimer;
  int _saveGeneration = 0;
  bool _reachedEnd = false;

  ValueChanged<ComicViewportRequest>? _onViewportRequested;
  ValueChanged<ComicViewportRequest>? get onViewportRequested =>
      _onViewportRequested;
  set onViewportRequested(ValueChanged<ComicViewportRequest>? callback) {
    _onViewportRequested = callback;
    _reading = callback != null;
  }

  ValueChanged<ComicPosition>? onGesture;
  ValueChanged<ComicPositioning>? onPositioning;

  ({ComicBookKey book, int? registration, CancelToken token})? _resolving;
  ComicMedia? _hint;
  CancelToken? _prefetch;
  bool _disablingPrefetch = false;
  Timer? _expiry;
  List<ComicPageSource>? _nextPages;
  ComicNextChapterPrefetchState _prefetchState =
      ComicNextChapterPrefetchState.idle;
  ComicNextChapterPrefetchState get nextChapterPrefetchState => _prefetchState;
  String? get prefetchedNextChapterId =>
      _prefetchState == ComicNextChapterPrefetchState.ready
          ? _hint?.position.chapterId
          : null;

  Future<List<ComicPageSource>> _resolve(
      ComicMedia media, CancelToken token) async {
    final loader = loadPages;
    final pages = loader is _CancelableLoader
        ? await loader(media, cancelToken: token)
        : await loader(media);
    if (token.isCancelled) throw StateError('漫画加载已取消');
    if (pages.isEmpty ||
        pages.asMap().entries.any((e) =>
            e.key != e.value.index ||
            (e.value.url.startsWith('data:') &&
                media.book.pluginId != 'mock_comic_demo'))) {
      throw const FormatException('漫画页表无效');
    }
    return List.unmodifiable(pages);
  }

  void setNextChapterHint(ComicMedia? nextChapter) {
    if (_closed) return;
    if (nextChapter != null &&
        (nextChapter.book != _current?.book ||
            _current!.sameChapter(nextChapter))) {
      nextChapter = null;
    }
    if (nextChapter != null && _hint?.sameChapter(nextChapter) == true) return;
    if (_hint == null && nextChapter == null) return;
    _clearPrefetch();
    _hint = nextChapter;
    _checkPrefetch();
    notifyListeners();
  }

  void _clearPrefetch({bool promote = false, bool keepHint = false}) {
    _prefetch?.cancel();
    _prefetch = null;
    _expiry?.cancel();
    _nextPages = null;
    if (!keepHint) _hint = null;
    _prefetchState = ComicNextChapterPrefetchState.idle;
    images.clearNext(promote: promote);
  }

  void _checkPrefetch() {
    final next = _hint;
    if (!_reading ||
        _closed ||
        _loading ||
        next == null ||
        _disablingPrefetch ||
        !settings.prefetchNextChapter ||
        _pages.isEmpty) {
      return;
    }
    final visible = visiblePages;
    final read = visible.last + 1;
    final nearEnd = _pages.length <= 3
        ? read * 4 >= _pages.length * 3
        : _pages.length - read < 3;
    if (!nearEnd) {
      _clearPrefetch(keepHint: true);
      return;
    }
    if (_prefetch == null) {
      if (!visible.every((i) => pageState(i).isReady)) return;
      _prefetchState = ComicNextChapterPrefetchState.loading;
      final token = _prefetch = CancelToken();
      unawaited(_prefetchPages(next, token));
      notifyListeners();
      return;
    }
    final pages = _nextPages;
    if (pages == null) return;
    final states = pages.take(2).map(images.stateOf);
    final state = states.every((s) => s.isReady)
        ? ComicNextChapterPrefetchState.ready
        : states.any((s) => s.isError || s.phase == ComicPageLoadPhase.idle)
            ? ComicNextChapterPrefetchState.failed
            : ComicNextChapterPrefetchState.loading;
    if (_prefetchState != state) {
      _prefetchState = state;
      notifyListeners();
    }
  }

  Future<void> _prefetchPages(ComicMedia next, CancelToken token) async {
    try {
      if (canReuse != null && !await canReuse!(next)) {
        throw StateError('漫画源不可用');
      }
      if (token.isCancelled) return;
      final pages = await _resolve(next, token);
      if (token.isCancelled ||
          _pageGeneration != registrationGeneration?.call(next.book)) {
        return;
      }
      _nextPages = pages;
      _expiry = Timer(const Duration(minutes: 10), () {
        _clearPrefetch(keepHint: true);
        notifyListeners();
      });
      images.warmNext(next, pages);
      return;
    } on Exception {
      if (token.isCancelled) return;
    } on StateError {
      if (token.isCancelled) return;
    }
    _prefetchState = ComicNextChapterPrefetchState.failed;
    notifyListeners();
  }

  Future<bool> openChapter(ComicMedia media,
      {bool resume = false,
      bool refresh = false,
      ComicPosition Function()? latestPosition}) async {
    final generation = ++_loadGeneration;
    _resolving?.token.cancel();
    _resolving = null;
    _loading = true;
    if (refresh || resume || _current?.sameChapter(media) != true) {
      images.stopRequests();
      if (refresh ||
          _hint?.sameChapter(media) != true ||
          prefetchedNextChapterId == null) {
        _clearPrefetch();
      }
    }
    _error = null;
    notifyListeners();
    try {
      await store.load();
      if (generation != _loadGeneration) return false;
      final saved = store[media.book];
      if (resume && saved != null && saved.started) media = saved.media;
      final registration = registrationGeneration?.call(media.book);
      final same = !refresh &&
          _pages.isNotEmpty &&
          registration == _pageGeneration &&
          _current?.sameChapter(media) == true;
      final warmed = !refresh &&
          registration == _pageGeneration &&
          settings.prefetchNextChapter &&
          _hint?.sameChapter(media) == true &&
          prefetchedNextChapterId != null;
      final authorized =
          (same || warmed) && (canReuse == null || await canReuse!(media));
      if (generation != _loadGeneration) return false;
      if (registration != registrationGeneration?.call(media.book)) {
        throw StateError('漫画源已变更');
      }
      final reuse = same && authorized;
      final warmPages = warmed && authorized ? _nextPages : null;
      final token = CancelToken();
      _resolving = (book: media.book, registration: registration, token: token);
      var pages = reuse ? _pages : warmPages ?? await _resolve(media, token);
      if (generation != _loadGeneration) return false;
      if (!reuse && _current != null) {
        await flush();
        if (generation != _loadGeneration) return false;
        if (_error == _saveError) {
          _loading = false;
          if (_pages.isNotEmpty) images.show(_pages, visiblePages);
          notifyListeners();
          return false;
        }
        // The slot can expire or be cleared while saving the previous chapter.
        if (warmPages != null && !identical(warmPages, _nextPages)) {
          if (token.isCancelled) throw StateError('漫画源已变更');
          pages = await _resolve(media, token);
          if (generation != _loadGeneration) return false;
        }
      }
      if (latestPosition != null) media = media.at(latestPosition());
      if (media.position.pageIndex >= pages.length) {
        throw const FormatException('漫画页码超出范围');
      }
      if (registration != registrationGeneration?.call(media.book)) {
        throw StateError('漫画源已变更');
      }
      if (!reuse) {
        _visible = null;
        _clearPrefetch(promote: identical(pages, _nextPages));
        if (refresh) images.invalidate();
      }
      _pageGeneration = registration;
      _pages = pages;
      _current = media;
      _loading = false;
      _reading = true;
      positionAt(media.position);
      return true;
    } on Exception catch (error) {
      if (generation == _loadGeneration) _fail(error);
    } on StateError catch (error) {
      if (generation == _loadGeneration) _fail(error);
    } finally {
      if (generation == _loadGeneration) _resolving = null;
    }
    return false;
  }

  void _fail(Object error) {
    _loading = false;
    if (_pages.isNotEmpty) images.show(_pages, visiblePages);
    final failure = comicFailure(error);
    _error = failure != null
        ? comicFailureMessage(failure)
        : error is FormatException
            ? '请检查漫画目录、页码或本地记录'
            : '漫画加载失败，请检查订阅或本地源后重试';
    notifyListeners();
  }

  void cancelPending() {
    if (onViewportRequested == null) _reading = false;
    final generation = ++_loadGeneration;
    _resolving?.token.cancel();
    _resolving = null;
    _loading = false;
    if (_request != null && _visible != null) _current = _visible;
    _request = null;
    images.stopRequests();
    if (prefetchedNextChapterId == null || _closed) _clearPrefetch();
    // Room snapshots synchronously follow cancellation with openChapter.
    scheduleMicrotask(() {
      if (_closed || generation != _loadGeneration) return;
      _clearPrefetch();
      if (onViewportRequested == null) images.invalidate();
    });
    if (!_closed) notifyListeners();
  }

  void _show(ComicPosition position) {
    RangeError.checkValidIndex(position.pageIndex, _pages);
    _current = _current!.at(position);
    if (_loading) return;
    images.configure(preloadAheadPages: settings.preloadAheadPages);
    images.setChapter(_current!, _pageGeneration,
        spread: spreadVisible && settings.layout == ComicLayout.spread);
    images.show(_pages, visiblePages);
    _checkPrefetch();
  }

  void positionAt(ComicPosition position) =>
      _requestViewport(position, ComicPositioning.target);

  void relayout() {
    if (!_reading || _current == null) {
      notifyListeners();
      return;
    }
    _requestViewport(_current!.position, ComicPositioning.relayout);
  }

  void _requestViewport(ComicPosition position, ComicPositioning phase) {
    if (_pages.isEmpty) return;
    _show(position);
    _moved = false;
    final request = (generation: ++_viewportGeneration, position: position);
    _request = request;
    onPositioning?.call(phase);
    notifyListeners();
    final apply = onViewportRequested;
    if (apply == null) {
      onViewportApplied(request.generation, position);
    } else {
      apply(request);
    }
  }

  void onViewportApplied(int generation, ComicPosition actual) {
    if (_request?.generation != generation) return;
    if (!_moved) {
      _show(settings.layout == ComicLayout.strip ? actual : _request!.position);
    }
    _visible = _current;
    _request = null;
    onPositioning?.call(ComicPositioning.applied);
    unawaited(flush());
    notifyListeners();
  }

  /// Only real local gestures enter here, including further scrolling on one page.
  void onUserViewport(ComicPosition position) {
    if (_pages.isEmpty) return;
    _moved = true;
    if (settings.layout != ComicLayout.strip) {
      position = ComicPosition(position.chapterId, position.pageIndex);
    }
    _show(position);
    _visible = _current;
    _reachedEnd |= visiblePages.last == _pages.length - 1 &&
        !(store[_current!.book]?.readChapterIds.contains(position.chapterId) ??
            false);
    onGesture?.call(position);
    _saveTimer?.cancel();
    if (_reachedEnd || settings.layout != ComicLayout.strip) {
      unawaited(flush());
    } else {
      _saveTimer = Timer(const Duration(milliseconds: 180), flush);
    }
    notifyListeners();
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    final media = _visible;
    if (media == null) return;
    final generation = ++_saveGeneration;
    final reachedEnd = _reachedEnd;
    _reachedEnd = false;
    try {
      await store.saveProgress(media, reachedEnd: reachedEnd);
      if (_closed) return;
      onProgressSaved?.call(store[media.book]!);
      if (generation != _saveGeneration) return;
      if (_error == _saveError) _error = null;
      notifyListeners();
    } on Exception {
      _saveFailed(media, reachedEnd);
    } on StateError {
      _saveFailed(media, reachedEnd);
    }
  }

  static const _saveError = '阅读记录保存失败，请重试';

  void _saveFailed(ComicMedia media, bool reachedEnd) {
    if (_closed) return;
    if (_current?.sameChapter(media) == true) _reachedEnd |= reachedEnd;
    _error = _saveError;
    notifyListeners();
  }

  Future<void> setPreferences(ComicPreferences preferences) async {
    _disablingPrefetch = !preferences.prefetchNextChapter;
    if (_disablingPrefetch) _clearPrefetch(keepHint: true);
    try {
      await store.setPreferences(preferences);
    } finally {
      _disablingPrefetch = false;
    }
    if (_closed) return;
    relayout();
  }

  void retryPage(int index) {
    if (!_loading && index >= 0 && index < _pages.length) {
      images.retry(_pages[index]);
    }
  }

  /// Clears cached images and active prefetch belonging only to
  /// `(repoUrl, pluginId)` without touching other sources or authorization.
  Future<void> clearSourceCache(String repoUrl, String pluginId) async {
    if (_hint != null &&
        _hint!.book.repoUrl == repoUrl &&
        _hint!.book.pluginId == pluginId) {
      _clearPrefetch(keepHint: true);
    }
    await images.clearSourceCache(repoUrl, pluginId);
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    registrations?.removeListener(_checkRegistration);
    _closed = true;
    cancelPending();
    unawaited(flush());
    images.dispose();
    super.dispose();
  }
}
