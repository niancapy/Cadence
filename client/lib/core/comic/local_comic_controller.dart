import 'dart:async';

import 'package:flutter/foundation.dart';

import '../storage/local_comic_store.dart';
import 'comic_image_preloader.dart';
import 'comic_models.dart';

typedef ComicViewportRequest = ({int generation, ComicPosition position});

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
      ComicImageLoader? loadImage})
      : images = ComicImagePreloader(load: loadImage) {
    registrations?.addListener(_checkRegistration);
  }

  void _checkRegistration() {
    final media = _current;
    if (media == null ||
        _pages.isEmpty ||
        _pageGeneration == registrationGeneration?.call(media.book)) {
      return;
    }
    _pages = const [];
    _request = null;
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
  bool _closed = false;
  Timer? _saveTimer;
  int _saveGeneration = 0;
  bool _reachedEnd = false;

  ValueChanged<ComicViewportRequest>? onViewportRequested;
  ValueChanged<ComicPosition>? onGesture;
  ValueChanged<ComicPositioning>? onPositioning;

  Future<bool> openChapter(ComicMedia media,
      {bool resume = false,
      bool refresh = false,
      ComicPosition Function()? latestPosition}) async {
    final generation = ++_loadGeneration;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await store.load();
      if (generation != _loadGeneration) return false;
      final saved = store[media.book];
      if (resume && saved != null && saved.started) media = saved.media;
      final registration = registrationGeneration?.call(media.book);
      final reuse = !refresh &&
          _pages.isNotEmpty &&
          registration == _pageGeneration &&
          _current?.sameChapter(media) == true &&
          (canReuse == null || await canReuse!(media));
      if (generation != _loadGeneration) return false;
      final pages = reuse
          ? _pages
          : List<ComicPageSource>.unmodifiable(await loadPages(media));
      if (generation != _loadGeneration) return false;
      if (pages.isEmpty ||
          pages.asMap().entries.any((e) =>
              e.key != e.value.index ||
              (e.value.url.startsWith('data:') &&
                  media.book.pluginId != 'mock_comic_demo'))) {
        throw const FormatException('漫画页表无效');
      }
      if (!reuse && _current != null) {
        await flush();
        if (generation != _loadGeneration) return false;
        if (_error == _saveError) {
          _loading = false;
          notifyListeners();
          return false;
        }
      }
      if (latestPosition != null) media = media.at(latestPosition());
      if (media.position.pageIndex >= pages.length) {
        throw const FormatException('漫画页码超出范围');
      }
      if (registration != registrationGeneration?.call(media.book)) {
        throw StateError('漫画源已变更');
      }
      if (!reuse) _visible = null;
      _pageGeneration = registration;
      _pages = pages;
      _current = media;
      _loading = false;
      positionAt(media.position);
      return true;
    } on Exception catch (error) {
      if (generation == _loadGeneration) _fail(error);
    } on StateError catch (error) {
      if (generation == _loadGeneration) _fail(error);
    }
    return false;
  }

  void _fail(Object error) {
    _loading = false;
    _error =
        error is FormatException ? '请检查漫画目录、页码或本地记录' : '漫画加载失败，请检查订阅或本地源后重试';
    notifyListeners();
  }

  void cancelPending() {
    _loadGeneration++;
    _loading = false;
    if (_request != null && _visible != null) _show(_visible!.position);
    _request = null;
    if (!_closed) notifyListeners();
  }

  void _show(ComicPosition position) {
    RangeError.checkValidIndex(position.pageIndex, _pages);
    _current = _current!.at(position);
    images.show(_pages, visiblePages);
  }

  void positionAt(ComicPosition position) =>
      _requestViewport(position, ComicPositioning.target);

  void relayout() {
    if (_current == null) {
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
    await store.setPreferences(preferences);
    if (_closed) return;
    relayout();
  }

  void retryPage(int index) {
    if (index >= 0 && index < _pages.length) images.retry(_pages[index]);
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
