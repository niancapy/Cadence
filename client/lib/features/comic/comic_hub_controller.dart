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
///
/// Ships with clean offline built-in demo comics so the UI runs standalone and
/// in headless Widget tests, while exposing optional callbacks so Wave 5/6
/// integration can bind Track B's comic plugin service and Track C's
/// `LocalComicHistoryStore` directly without altering widgets.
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
    List<ComicShelfEntry>? initialComics,
    this.onSearchComics,
    this.onSearchComicsDetailed,
    this.onLoadComicDetail,
    this.onToggleFavorite,
    this.onRecordReadProgress,
  }) : _comics = List<ComicShelfEntry>.unmodifiable(
          initialComics ?? builtInDemoComics,
        );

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
        minTimestampMs: ts,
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

  void _syncPersistedRecency(
    ComicShelfEntry target,
    Future<int> timestampFuture,
  ) {
    unawaited(
      timestampFuture.then((persistedTs) {
        if (_disposed || persistedTs <= 0) return;
        if (persistedTs > _lastRecencyMs) {
          _lastRecencyMs = persistedTs;
        }
        final latest = findBook(target);
        if (latest == null) return;
        if (latest.lastReadAtMs < persistedTs) {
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
        const RecentActivityStore().record(key, sig, minTimestampMs: ts),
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

  /// Offline demo bookshelf aligned with `docs/design/comic-ux.md` and
  /// `mock_comic_demo.js` (`river` with 2 chapters: one with `updatedAtMs`,
  /// one without `updatedAtMs` to verify graceful omission).
  static final List<ComicShelfEntry> builtInDemoComics = [
    ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'clocktower',
      title: '白昼钟楼',
      author: '林屿',
      statusText: '连载中',
      description: '停摆一年的老城钟楼在某个起风的午后再次响起，两位旧友在修缮笔记里重新拼起那年夏天的约定。',
      tags: const ['日常', '治愈', '微悬疑'],
      coverSeed: 0,
      defaultMode: ComicReadingMode.webtoon,
      lastChapterId: 'clocktower:3',
      lastPageIndex: 1,
      lastPageTotal: 4,
      lastViewportRatio: 0.35,
      lastReadAtMs: 1766275200000,
      readChapterIds: const {'clocktower:1', 'clocktower:2'},
      chapters: [
        ComicChapterItem(
          chapterId: 'clocktower:5',
          title: '第 05 话 · 写给明天的明信片',
          index: 4,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'clocktower:4',
          title: '第 04 话 · 响在午后的钟声',
          index: 3,
          pageCount: 4,
          // Intentionally omitted updatedAtMs to verify clean UI hiding
          updatedAtMs: null,
        ),
        ComicChapterItem(
          chapterId: 'clocktower:3',
          title: '第 03 话 · 钟楼之约',
          index: 2,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 12).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'clocktower:2',
          title: '第 02 话 · 旧楼梯与风信子',
          index: 1,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 5).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'clocktower:1',
          title: '第 01 话 · 停摆前的三分钟',
          index: 0,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 11, 28).millisecondsSinceEpoch,
        ),
      ],
    ),
    ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'river',
      title: '沿河渡口',
      author: '沈秋',
      statusText: '已完结',
      description: '沿着旧运河一路向南的短篇水墨漫游，记录渡船、桥洞与两岸灯光。',
      tags: const ['短篇', '公路', '清雅'],
      coverSeed: 1,
      defaultMode: ComicReadingMode.singlePage,
      lastChapterId: 'river:2',
      lastPageIndex: 0,
      lastPageTotal: 4,
      lastReadAtMs: 1766188800000,
      readChapterIds: const {'river:1'},
      chapters: [
        ComicChapterItem(
          chapterId: 'river:2',
          title: '第 02 话 · 渡口',
          index: 1,
          pageCount: 4,
          updatedAtMs: null,
        ),
        ComicChapterItem(
          chapterId: 'river:1',
          title: '第 01 话 · 晨雾行舟',
          index: 0,
          pageCount: 2,
          updatedAtMs: DateTime(2026, 12, 18).millisecondsSinceEpoch,
        ),
      ],
    ),
    ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'fog_postman',
      title: '雾海邮差',
      author: '周遥',
      statusText: '连载中',
      description: '海雾弥漫的群岛之间，年轻邮差驾驶浅绿小艇派送迟到十年的漂流信件。',
      tags: const ['海岛', '奇幻', '温和'],
      coverSeed: 2,
      defaultMode: ComicReadingMode.singlePage,
      readChapterIds: const {},
      chapters: [
        ComicChapterItem(
          chapterId: 'fog_postman:3',
          title: '第 03 话 · 灯塔回信',
          index: 2,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 15).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'fog_postman:2',
          title: '第 02 话 · 潮汐时刻表',
          index: 1,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 8).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'fog_postman:1',
          title: '第 01 话 · 迷雾邮袋',
          index: 0,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 1).millisecondsSinceEpoch,
        ),
      ],
    ),
    ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'moss_store',
      title: '青苔便利店',
      author: '温澜',
      statusText: '已完结',
      description: '深夜十一点才亮灯的街角便利店，用一杯热可可换一段旅人故事。',
      tags: const ['深夜', '群像'],
      coverSeed: 3,
      defaultMode: ComicReadingMode.webtoon,
      // All chapters read -> unreadCount == 0 -> top-left unread badge hidden
      readChapterIds: const {'moss_store:1', 'moss_store:2'},
      chapters: [
        ComicChapterItem(
          chapterId: 'moss_store:2',
          title: '第 02 话 · 雨夜热可可',
          index: 1,
          pageCount: 3,
          updatedAtMs: DateTime(2026, 11, 20).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'moss_store:1',
          title: '第 01 话 · 欢迎光临',
          index: 0,
          pageCount: 3,
          updatedAtMs: DateTime(2026, 11, 14).millisecondsSinceEpoch,
        ),
      ],
    ),
    ComicShelfEntry(
      pluginId: 'mock_comic_demo',
      repoUrl: 'local://custom',
      mediaId: 'silent_orbit',
      title: '静默轨道',
      author: '许砚',
      statusText: '连载中',
      description: '近地轨道观测站里两位值守员透过舷窗画下每天变化的云层与极光。',
      tags: const ['科幻', '静谧'],
      coverSeed: 4,
      defaultMode: ComicReadingMode.doublePage,
      readChapterIds: const {'silent_orbit:1'},
      chapters: [
        ComicChapterItem(
          chapterId: 'silent_orbit:4',
          title: '第 04 话 · 极光窗口',
          index: 3,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 21).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'silent_orbit:3',
          title: '第 03 话 · 失重茶杯',
          index: 2,
          pageCount: 4,
          updatedAtMs: null,
        ),
        ComicChapterItem(
          chapterId: 'silent_orbit:2',
          title: '第 02 话 · 无线电静默',
          index: 1,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 10).millisecondsSinceEpoch,
        ),
        ComicChapterItem(
          chapterId: 'silent_orbit:1',
          title: '第 01 话 · 舷窗速写',
          index: 0,
          pageCount: 4,
          updatedAtMs: DateTime(2026, 12, 2).millisecondsSinceEpoch,
        ),
      ],
    ),
  ];
}
