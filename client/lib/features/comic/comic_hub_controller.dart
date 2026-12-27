import 'dart:async';

import '../../theme/material_compat.dart';
import '../home/recent_activity_store.dart';
import 'comic_ui_models.dart';

/// Structured comic search result preserving partial extension failures
/// alongside healthy hits without leaking raw script exception text.
@immutable
class ComicSearchResult {
  final List<ComicShelfEntry> items;
  final int failureCount;
  final String? errorMessage;

  const ComicSearchResult({
    this.items = const [],
    this.failureCount = 0,
    this.errorMessage,
  });

  bool get hasFailures => failureCount > 0;
}

typedef ComicSearchCallback = Future<List<ComicShelfEntry>> Function(
  String query,
);
typedef ComicDetailedSearchCallback = Future<ComicSearchResult> Function(
  String query,
);
typedef ComicDetailLoaderCallback = Future<ComicShelfEntry> Function(
  ComicShelfEntry comic,
);
typedef ComicFavoriteToggleCallback = Future<void> Function(
  ComicShelfEntry comic,
  bool favorited,
);
typedef ComicProgressSaveCallback = Future<void> Function({
  required ComicShelfEntry comic,
  required String chapterId,
  required int pageIndex,
  required int pageTotal,
  required double viewportRatio,
  required bool markChapterRead,
});

/// Decoupled controller managing the Discovery comic bookshelf, continue
/// reading strip, search, favorites, and chapter read-state updates.
class ComicHubController extends ChangeNotifier {
  final ComicSearchCallback? onSearchComics;
  final ComicDetailedSearchCallback? onSearchComicsDetailed;
  final ComicDetailLoaderCallback? onLoadComicDetail;
  final ComicFavoriteToggleCallback? onToggleFavorite;
  final ComicProgressSaveCallback? onRecordReadProgress;

  List<ComicShelfEntry> _comics;
  bool _searching = false;
  String? _searchError;
  int _searchFailureCount = 0;
  List<ComicShelfEntry> _remoteSearchResults = const [];
  String _lastRemoteQuery = '';
  int _searchGeneration = 0;
  int _lastRecencyMs = 0;

  int _nextRecencyMs() {
    final now = DateTime.now().millisecondsSinceEpoch;
    _lastRecencyMs = now > _lastRecencyMs ? now : _lastRecencyMs + 1;
    return _lastRecencyMs;
  }

  ComicHubController({
    List<ComicShelfEntry> initialComics = const [],
    this.onSearchComics,
    this.onSearchComicsDetailed,
    this.onLoadComicDetail,
    this.onToggleFavorite,
    this.onRecordReadProgress,
  }) : _comics = List<ComicShelfEntry>.unmodifiable(initialComics);

  List<ComicShelfEntry> get allComics => _comics;

  List<ComicShelfEntry> get shelfComics =>
      _comics.where((c) => c.isFavorited).toList(growable: false);

  List<ComicShelfEntry> get continueReadingComics {
    final list = _comics.where((c) => c.hasProgress).toList();
    list.sort((a, b) => b.lastReadAtMs.compareTo(a.lastReadAtMs));
    return List<ComicShelfEntry>.unmodifiable(list);
  }

  bool get isSearching => _searching;
  String? get searchError => _searchError;
  int get searchFailureCount => _searchFailureCount;
  bool get hasSearchFailures => _searchFailureCount > 0;
  bool get hasRemoteSearchCallback =>
      onSearchComicsDetailed != null || onSearchComics != null;
  String get lastRemoteQuery => _lastRemoteQuery;
  String? libraryError;

  void reportError(String message) {
    libraryError = message;
    notifyListeners();
  }

  ComicShelfEntry? findBook(ComicShelfEntry book) =>
      _comics.where((c) => c.bookKey == book.bookKey).firstOrNull;

  ComicShelfEntry? findByMediaId(String mediaId) {
    for (final comic in _comics) {
      if (comic.mediaId == mediaId) return comic;
    }
    return null;
  }

  /// Replaces the local bookshelf list (e.g., when Track C's
  /// `LocalComicHistoryStore` emits a fresh bookshelf snapshot) without
  /// cancelling or invalidating an active remote search generation.
  void replaceComics(List<ComicShelfEntry> comics) {
    libraryError = null;
    for (final c in comics) {
      if (c.lastReadAtMs > _lastRecencyMs) {
        _lastRecencyMs = c.lastReadAtMs;
      }
    }
    _comics = List<ComicShelfEntry>.unmodifiable(comics);
    notifyListeners();
  }

  /// Filters cached remote search hits against current extension authorization
  /// without cancelling or invalidating an in-flight search generation.
  void pruneRemoteResults(bool Function(ComicShelfEntry entry) keep) {
    if (_remoteSearchResults.isEmpty) return;
    final filtered = _remoteSearchResults.where(keep).toList(growable: false);
    if (filtered.length == _remoteSearchResults.length) return;
    _remoteSearchResults = List<ComicShelfEntry>.unmodifiable(filtered);
    notifyListeners();
  }

  /// Synchronously invalidates any in-flight remote comic search and clears
  /// pending loading/result state (e.g. when switching into local-only Favorites
  /// or when extension catalog authorization changes).
  void cancelSearch() {
    _searchGeneration++;
    _lastRemoteQuery = '';
    _searching = false;
    _searchError = null;
    _searchFailureCount = 0;
    _remoteSearchResults = const [];
    notifyListeners();
  }

  /// Returns only remote search hits for [rawQuery] without mixing in local
  /// favorites/history entries.
  List<ComicShelfEntry> remoteResultsForQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty || _lastRemoteQuery.toLowerCase() != q) {
      return const [];
    }
    return _remoteSearchResults;
  }

  /// Filters local bookshelf comics or combines with remote plugin search hits.
  List<ComicShelfEntry> resultsForQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return shelfComics;
    final localMatches = _comics.where((c) {
      return c.title.toLowerCase().contains(q) ||
          c.author.toLowerCase().contains(q) ||
          c.description.toLowerCase().contains(q) ||
          c.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    if (_lastRemoteQuery.toLowerCase() != q || _remoteSearchResults.isEmpty) {
      return localMatches;
    }

    final seenKeys = localMatches.map((c) => c.bookKey).toSet();
    return [
      ...localMatches,
      for (final hit in _remoteSearchResults)
        if (seenKeys.add(hit.bookKey)) hit,
    ];
  }

  Future<void> search(String rawQuery) async {
    final query = rawQuery.trim();
    final generation = ++_searchGeneration;
    _lastRemoteQuery = query;
    if (query.isEmpty) {
      _searching = false;
      _searchError = null;
      _searchFailureCount = 0;
      _remoteSearchResults = const [];
      notifyListeners();
      return;
    }
    if (onSearchComicsDetailed == null && onSearchComics == null) {
      _searching = false;
      _searchError = null;
      _searchFailureCount = 0;
      _remoteSearchResults = const [];
      notifyListeners();
      return;
    }

    _searching = true;
    _remoteSearchResults = const [];
    _searchError = null;
    _searchFailureCount = 0;
    notifyListeners();
    try {
      if (onSearchComicsDetailed != null) {
        final result = await onSearchComicsDetailed!(query);
        if (generation != _searchGeneration) return;
        _searching = false;
        _remoteSearchResults = List<ComicShelfEntry>.unmodifiable(result.items);
        _searchFailureCount = result.failureCount;
        _searchError = result.items.isEmpty && result.failureCount > 0
            ? (result.errorMessage ?? '请检查漫画扩展授权与网络连接')
            : null;
        notifyListeners();
        return;
      }
      final hits = await onSearchComics!(query);
      if (generation != _searchGeneration) return;
      _searching = false;
      _remoteSearchResults = List<ComicShelfEntry>.unmodifiable(hits);
      _searchFailureCount = 0;
      notifyListeners();
    } catch (_) {
      if (generation != _searchGeneration) return;
      _searching = false;
      _remoteSearchResults = const [];
      _searchFailureCount = 1;
      _searchError = '部分漫画扩展暂不可用，请检查授权与网络连接';
      notifyListeners();
    }
  }

  Future<ComicShelfEntry> loadDetail(ComicShelfEntry comic) async {
    if (onLoadComicDetail == null) {
      return findBook(comic) ?? comic;
    }
    final detailed = await onLoadComicDetail!(comic);
    _upsertComic(detailed);
    return detailed;
  }

  Future<void> toggleFavorite(ComicShelfEntry comic) async {
    final nextFav = !comic.isFavorited;
    final updated = comic.copyWith(isFavorited: nextFav);
    _upsertComic(updated);
    if (onToggleFavorite != null) {
      try {
        await onToggleFavorite!(updated, nextFav);
      } catch (_) {
        _upsertComic(comic);
        rethrow;
      }
    }
  }

  void recordReadingProgress({
    required ComicShelfEntry comic,
    required String chapterId,
    required int pageIndex,
    required int pageTotal,
    double viewportRatio = 0.0,
    bool markChapterRead = false,
  }) {
    if (onRecordReadProgress != null) {
      unawaited(
        onRecordReadProgress!(
          comic: comic,
          chapterId: chapterId,
          pageIndex: pageIndex,
          pageTotal: pageTotal,
          viewportRatio: viewportRatio,
          markChapterRead: markChapterRead,
        ),
      );
      return;
    }
    final current = findBook(comic) ?? comic;
    final nextReadIds = Set<String>.from(current.readChapterIds);
    if (markChapterRead) {
      nextReadIds.add(chapterId);
    }
    final ts = _nextRecencyMs();
    final updated = current.copyWith(
      lastChapterId: chapterId,
      lastPageIndex: pageIndex,
      lastPageTotal: pageTotal,
      lastViewportRatio: viewportRatio,
      lastReadAtMs: ts,
      readChapterIds: Set<String>.unmodifiable(nextReadIds),
    );
    _upsertComic(updated);
    _syncPersistedRecency(
      updated,
      const RecentActivityStore().record(
        RecentActivityStore.comicKey((
          pluginId: updated.pluginId,
          repoUrl: updated.repoUrl,
          mediaId: updated.mediaId,
        )),
        RecentActivityStore.comicSignature(
          chapterId: chapterId,
          pageIndex: pageIndex,
          viewportRatio: viewportRatio,
          readCount: nextReadIds.length,
        ),
      ),
    );
  }

  bool _disposed = false;
  VoidCallback? onDispose;

  @override
  void dispose() {
    _disposed = true;
    onDispose?.call();
    super.dispose();
  }

  static bool _sameStringSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  final Map<String, int> _recencySyncRev = <String, int>{};

  void _syncPersistedRecency(
    ComicShelfEntry target,
    Future<int> timestampFuture,
  ) {
    final bookKey = target.bookKey;
    final rev = (_recencySyncRev[bookKey] ?? 0) + 1;
    _recencySyncRev[bookKey] = rev;
    unawaited(
      timestampFuture.then((persistedTs) {
        if (_disposed || persistedTs <= 0) return;
        if (_recencySyncRev[bookKey] != rev) return;
        if (persistedTs > _lastRecencyMs) {
          _lastRecencyMs = persistedTs;
        }
        final latest = findBook(target);
        if (latest == null) return;
        if (latest.lastReadAtMs != persistedTs) {
          _upsertComic(latest.copyWith(lastReadAtMs: persistedTs));
        }
      }),
    );
  }

  /// Applies saved reading progress from [LocalComicController] or [HomeHubPage].
  ///
  /// Only advances the cross-media recency timestamp when:
  /// - [touchActivity] is `true` (explicit user open/re-read of the comic), OR
  /// - the saved chapter, page, viewport ratio, or read-chapter set genuinely
  ///   changed relative to the bookshelf entry.
  ///
  /// Unchanged background lifecycle flushes (e.g. `inactive -> resumed` while
  /// watching a video) preserve the existing timestamp without bumping the comic
  /// ahead of newer video history.
  void applySavedProgress(
    ComicShelfEntry saved,
    int pageTotal, {
    bool touchActivity = false,
  }) {
    final existing = findBook(saved);
    final current = existing ?? saved;
    final progressChanged = existing == null ||
        existing.lastChapterId != saved.lastChapterId ||
        existing.lastPageIndex != saved.lastPageIndex ||
        (existing.lastViewportRatio - saved.lastViewportRatio).abs() > 1e-4 ||
        !_sameStringSet(existing.readChapterIds, saved.readChapterIds);
    final shouldBumpActivity =
        saved.hasProgress && (touchActivity || (existing != null && progressChanged));
    final ts = shouldBumpActivity ? _nextRecencyMs() : current.lastReadAtMs;
    final updated = current.copyWith(
      lastChapterId: saved.lastChapterId,
      lastPageIndex: saved.lastPageIndex,
      lastPageTotal: pageTotal,
      lastViewportRatio: saved.lastViewportRatio,
      lastReadAtMs: ts,
      readChapterIds: saved.readChapterIds,
    );
    _upsertComic(updated);
    if (!saved.hasProgress || saved.lastChapterId == null) return;

    final key = RecentActivityStore.comicKey((
      pluginId: updated.pluginId,
      repoUrl: updated.repoUrl,
      mediaId: updated.mediaId,
    ));
    final sig = RecentActivityStore.comicSignature(
      chapterId: saved.lastChapterId!,
      pageIndex: saved.lastPageIndex,
      viewportRatio: saved.lastViewportRatio,
      readCount: saved.readChapterIds.length,
    );
    if (shouldBumpActivity) {
      _syncPersistedRecency(
        updated,
        const RecentActivityStore().record(key, sig),
      );
    } else if (existing == null || existing.lastReadAtMs <= 0) {
      _syncPersistedRecency(
        updated,
        const RecentActivityStore().syncSingle(key, sig),
      );
    }
  }

  void _upsertComic(ComicShelfEntry updated) {
    final index = _comics.indexWhere((c) => c.bookKey == updated.bookKey);
    final next = List<ComicShelfEntry>.from(_comics);
    if (index >= 0) {
      next[index] = updated;
    } else {
      next.insert(0, updated);
    }
    _comics = List<ComicShelfEntry>.unmodifiable(next);
    notifyListeners();
  }
}
