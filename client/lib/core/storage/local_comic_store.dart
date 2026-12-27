import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../comic/comic_models.dart';
import '../player/local_history_store.dart';

class ComicEntry {
  final ComicMedia media;
  final bool favorite;
  final bool started;
  final Set<String> readChapterIds;
  final Map<String, String> chapters;

  ComicEntry(this.media,
      {this.favorite = false,
      this.started = false,
      Set<String> readChapterIds = const {},
      Map<String, String> chapters = const {}})
      : readChapterIds = Set.unmodifiable(readChapterIds),
        chapters = Map.unmodifiable(chapters);

  int get unreadCount =>
      chapters.keys.where((id) => !readChapterIds.contains(id)).length;

  factory ComicEntry.fromJson(Map<String, dynamic> data) => ComicEntry(
        ComicMedia.fromStorage(data['media']),
        favorite: data['favorite'] as bool,
        started: data['started'] as bool,
        readChapterIds:
            ((data['read_chapter_ids'] as List?) ?? []).map(comicId).toSet(),
        chapters: (data['chapters'] as Map<String, dynamic>).map(
            (id, title) => MapEntry(comicId(id), storedDisplayText(title))),
      );

  Map<String, dynamic> toJson() => {
        'media': media.toJson(),
        'favorite': favorite,
        'started': started,
        'read_chapter_ids': readChapterIds.toList(),
        'chapters': chapters,
      };
}

/// Only logical coordinates and the offline chapter directory survive restart.
class LocalComicStore {
  static const _key = 'cadence_comic_library';
  static const _legacyBadge = 'cadence_default_corner_badge_v1';
  static const int _maxProbeRecheckAttempts = 16;
  final SharedPreferences? preferences;
  LocalComicStore({this.preferences});

  Map<ComicBookKey, ComicEntry> _entries = const {};
  ComicPreferences _settings = const ComicPreferences();
  ComicPreferences get settings => _settings;
  Iterable<ComicEntry> get favorites =>
      _entries.values.where((e) => e.favorite);
  Iterable<ComicEntry> get history =>
      _entries.values.toList().reversed.where((e) => e.started);
  ComicEntry? operator [](ComicBookKey book) => _entries[book];

  Future<void> _tail = Future.value();

  Future<void> load() => _commit();
  Future<void> reset() => _commit(reset: true);
  Future<void> setPreferences(ComicPreferences settings) async {
    _validateAhead(settings.preloadAheadPages);
    await _commit(settings: settings);
  }

  static int _validateAhead(Object? value) {
    if (value is! int ||
        !ComicPreferences.supportedPreloadAheadPages.contains(value)) {
      throw const FormatException('漫画预加载页数无效');
    }
    return value;
  }

  Future<void> setFavorite(ComicMedia media, bool favorite) =>
      _commit(media: media, favorite: favorite);
  Future<void> cacheBook(
          ComicMedia media, Map<String, String> chapters) =>
      _commit(
          media: media,
          chapters: chapters
              .map((id, title) => MapEntry(comicId(id), comicText(title))));
  Future<void> markRead(ComicMedia media) => _commit(media: media, read: true);
  Future<void> saveProgress(ComicMedia media, {bool reachedEnd = false}) =>
      _commit(media: media, progress: true, read: reachedEnd);

  ({Map<ComicBookKey, ComicEntry> entries, ComicPreferences settings})
      _decodeBaseline(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
    bool useOverrideRaw = false,
    String? overrideRaw,
  }) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final String? raw;
    if (useOverrideRaw) {
      raw = overrideRaw;
    } else if (coord.activeComicFailureRecoveries > 0 &&
        coord.hasConfirmedComic) {
      raw = coord.lastConfirmedComicRaw;
    } else if (coord.comicInFlight.hasNewerInFlight) {
      raw = coord.comicInFlight.latestInFlight;
    } else if ((preferAuthoritative || coord.comicInFlight.hasInFlight) &&
        coord.hasConfirmedComic) {
      raw = coord.lastConfirmedComicRaw;
    } else {
      raw = prefs.getString(_key);
    }
    if (!useOverrideRaw &&
        !preferAuthoritative &&
        coord.activeComicFailureRecoveries == 0 &&
        !coord.comicInFlight.hasInFlight) {
      if (raw != null && raw.isNotEmpty) {
        coord.hasConfirmedComic = true;
        coord.comicHadNonNull = true;
        coord.lastConfirmedComicRaw = raw;
      } else if (!coord.hasConfirmedComic) {
        coord.hasConfirmedComic = true;
        coord.lastConfirmedComicRaw = null;
      }
    }
    try {
      if (raw == null) {
        return (
          entries: const <ComicBookKey, ComicEntry>{},
          settings: ComicPreferences(
            showCornerPageBadge: prefs.getBool(_legacyBadge) ?? true,
          ),
        );
      }
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final entries = (data['books'] as List)
          .cast<Map<String, dynamic>>()
          .map(ComicEntry.fromJson);
      final books = {for (final entry in entries) entry.media.book: entry};
      final settings = ComicPreferences(
        layout: ComicLayout.values.byName(data['layout']),
        fit: ComicFit.values.byName(data['fit']),
        singleCover: data['single_cover'] as bool,
        showCornerPageBadge: data['show_corner_page_badge'] as bool? ??
            prefs.getBool(_legacyBadge) ??
            true,
        paperTheme: ComicPaperPreset.values
            .byName(data['paper_theme'] ?? 'followTheme'),
        preloadAheadPages: data.containsKey('preload_ahead_pages')
            ? _validateAhead(data['preload_ahead_pages'])
            : 4,
        prefetchNextChapter: data.containsKey('prefetch_next_chapter')
            ? data['prefetch_next_chapter'] as bool
            : true,
      );
      return (entries: books, settings: settings);
    } on TypeError {
      throw const FormatException('漫画书架数据损坏');
    } on ArgumentError {
      throw const FormatException('漫画偏好数据损坏');
    } on FormatException {
      throw const FormatException('漫画书架数据损坏');
    }
  }

  void _restore(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    final baseline =
        _decodeBaseline(prefs, preferAuthoritative: preferAuthoritative);
    _entries = baseline.entries;
    _settings = baseline.settings;
  }

  Future<void> _commit(
      {ComicMedia? media,
      bool progress = false,
      bool read = false,
      bool? favorite,
      Map<String, String>? chapters,
      ComicPreferences? settings,
      bool reset = false}) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      await previous;
      final prefs = preferences ?? await SharedPreferences.getInstance();
      final coord = SharedPrefsSyncCoord.forPrefs(prefs);
      if (reset) {
        if (!coord.hasConfirmedComic) {
          final preRaw = prefs.getString(_key);
          coord.hasConfirmedComic = true;
          coord.lastConfirmedComicRaw = preRaw;
          if (preRaw != null && preRaw.isNotEmpty) {
            coord.comicHadNonNull = true;
          }
        }
        final token = coord.comicInFlight.begin(null);
        coord.beginOtherStoreWrite();
        var resetOk = false;
        var isLatestCommit = false;
        var needsCacheHeal = false;
        var needsOverlapHeal = false;
        try {
          if (prefs.containsKey(_legacyBadge) &&
              !await prefs.remove(_legacyBadge)) {
            throw StateError('漫画角标偏好重置失败');
          }
          if (!await prefs.remove(_key)) throw StateError('漫画书架重置失败');
          resetOk = true;
          isLatestCommit = coord.comicInFlight.markCommitted(token);
          if (isLatestCommit) {
            coord.hasConfirmedComic = true;
            coord.comicHadNonNull = false;
            coord.lastConfirmedComicRaw = null;
          }
        } finally {
          needsOverlapHeal = coord.comicInFlight.end(token, committed: resetOk);
          needsCacheHeal = coord.endOtherStoreWrite(committed: resetOk);
          if (needsOverlapHeal && coord.activeInFlightWrites > 0) {
            coord.needsPostWriteCacheSync = true;
          }
          if (!resetOk) {
            await coord.reloadAfterKeyFailure(prefs, isComic: true);
          }
        }
        if ((needsCacheHeal ||
                (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
            await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
          await coord.syncWithBackend(prefs);
        }
        if (isLatestCommit && !needsOverlapHeal) {
          _entries = const {};
          _settings = const ComicPreferences();
        } else {
          _restore(
            prefs,
            preferAuthoritative: coord.cacheDriftedByExhaustedReload ||
                coord.needsPostWriteCacheSync,
          );
        }
        return;
      }
      late ({Map<ComicBookKey, ComicEntry> entries, ComicPreferences settings})
          baseline;
      for (var attempt = 0; attempt < _maxProbeRecheckAttempts; attempt++) {
        final needsCacheSync = coord.cacheDriftedByExhaustedReload ||
            coord.needsPostWriteCacheSync;
        var preferAuthoritative = needsCacheSync ||
            coord.activeStaleReloadRetries > 0 ||
            coord.activeComicFailureRecoveries > 0;
        String? probedRaw;
        var hasProbedRaw = false;
        final startedBefore = coord.comicInFlight.latestStartedToken;
        final committedBefore = coord.comicInFlight.latestCommittedToken;
        if (coord.comicInFlight.hasNewerInFlight) {
          final probed = await coord.probeComicBackendRaw(prefs);
          if (probed.detached) return;
          if ((media != null || settings != null) &&
              attempt + 1 < _maxProbeRecheckAttempts &&
              (coord.comicInFlight.latestStartedToken != startedBefore ||
                  coord.comicInFlight.latestCommittedToken !=
                      committedBefore)) {
            continue;
          }
          probedRaw = probed.raw;
          hasProbedRaw = true;
        } else if (needsCacheSync &&
            coord.activeInFlightWrites == 0 &&
            coord.activeStaleReloadRetries == 0 &&
            coord.activeComicFailureRecoveries == 0) {
          final outcome = await coord.syncWithBackend(prefs);
          if (outcome == BackendSyncOutcome.detached) return;
          preferAuthoritative =
              outcome == BackendSyncOutcome.deferredToInFlight;
          if ((media != null || settings != null) &&
              attempt + 1 < _maxProbeRecheckAttempts &&
              (coord.comicInFlight.latestStartedToken != startedBefore ||
                  coord.comicInFlight.latestCommittedToken !=
                      committedBefore)) {
            continue;
          }
        }
        baseline = _decodeBaseline(
          prefs,
          preferAuthoritative: preferAuthoritative,
          useOverrideRaw: hasProbedRaw,
          overrideRaw: probedRaw,
        );
        break;
      }
      if (media == null && settings == null) {
        _entries = baseline.entries;
        _settings = baseline.settings;
        return;
      }
      if (!coord.hasConfirmedComic) {
        final preRaw = prefs.getString(_key);
        coord.hasConfirmedComic = true;
        coord.lastConfirmedComicRaw = preRaw;
        if (preRaw != null && preRaw.isNotEmpty) {
          coord.comicHadNonNull = true;
        }
      }
      final books = {...baseline.entries};
      if (media != null) {
        final old = books[media.book] ?? ComicEntry(media);
        final updated = ComicEntry(progress || !old.started ? media : old.media,
            favorite: favorite ?? old.favorite,
            started: progress || old.started,
            readChapterIds: {
              ...old.readChapterIds,
              if (read) media.position.chapterId
            },
            chapters: chapters ?? old.chapters);
        if (progress) books.remove(media.book);
        books[media.book] = updated;
      }
      final next = settings ?? baseline.settings;
      final data = jsonEncode({
        'books': books.values.map((e) => e.toJson()).toList(),
        'layout': next.layout.name,
        'fit': next.fit.name,
        'single_cover': next.singleCover,
        'show_corner_page_badge': next.showCornerPageBadge,
        'paper_theme': next.paperTheme.name,
        'preload_ahead_pages': next.preloadAheadPages,
        'prefetch_next_chapter': next.prefetchNextChapter,
      });
      // SharedPreferences updates its own cache before the platform write completes.
      final token = coord.comicInFlight.begin(data);
      coord.beginOtherStoreWrite();
      var saved = false;
      var isLatestCommit = false;
      var needsCacheHeal = false;
      var needsOverlapHeal = false;
      try {
        saved = await prefs.setString(_key, data);
        if (!saved) throw StateError('漫画书架保存失败，请重试');
        isLatestCommit = coord.comicInFlight.markCommitted(token);
        if (isLatestCommit) {
          coord.hasConfirmedComic = true;
          coord.comicHadNonNull = true;
          coord.lastConfirmedComicRaw = data;
        }
      } finally {
        needsOverlapHeal = coord.comicInFlight.end(token, committed: saved);
        needsCacheHeal = coord.endOtherStoreWrite(committed: saved);
        if (needsOverlapHeal && coord.activeInFlightWrites > 0) {
          coord.needsPostWriteCacheSync = true;
        }
        if (!saved) {
          await coord.reloadAfterKeyFailure(prefs, isComic: true);
        }
      }
      if ((needsCacheHeal ||
              (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
          await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        await coord.syncWithBackend(prefs);
      }
      if (isLatestCommit && !needsOverlapHeal) {
        _entries = books;
        _settings = next;
      } else {
        _restore(
          prefs,
          preferAuthoritative: coord.cacheDriftedByExhaustedReload ||
              coord.needsPostWriteCacheSync,
        );
      }
    } finally {
      done.complete();
    }
  }
}
