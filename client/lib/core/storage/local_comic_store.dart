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

  bool _loaded = false;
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

  void _restore(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final String? raw;
    if (coord.comicInFlight.hasNewerInFlight) {
      raw = coord.comicInFlight.latestInFlight;
    } else if ((preferAuthoritative || coord.comicInFlight.hasInFlight) &&
        coord.hasConfirmedComic) {
      raw = coord.lastConfirmedComicRaw;
    } else {
      raw = prefs.getString(_key);
    }
    if (!preferAuthoritative && !coord.comicInFlight.hasInFlight) {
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
        _entries = const {};
        _settings = ComicPreferences(
            showCornerPageBadge: prefs.getBool(_legacyBadge) ?? true);
        return;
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
      _entries = books;
      _settings = settings;
    } on TypeError {
      throw const FormatException('漫画书架数据损坏');
    } on ArgumentError {
      throw const FormatException('漫画偏好数据损坏');
    } on FormatException {
      throw const FormatException('漫画书架数据损坏');
    }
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
        var needsCacheHeal = false;
        var needsOverlapHeal = false;
        try {
          if (prefs.containsKey(_legacyBadge) &&
              !await prefs.remove(_legacyBadge)) {
            throw StateError('漫画角标偏好重置失败');
          }
          if (!await prefs.remove(_key)) throw StateError('漫画书架重置失败');
          resetOk = true;
          if (coord.comicInFlight.markCommitted(token)) {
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
          if (!resetOk) await coord.reloadAfterKeyFailure(prefs);
        }
        if ((needsCacheHeal ||
                (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
            await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
          await coord.syncWithBackend(prefs);
        }
        _entries = const {};
        _settings = const ComicPreferences();
        _loaded = true;
        return;
      }
      if (!_loaded) {
        var preferAuthoritative =
            coord.cacheDriftedByExhaustedReload || coord.needsPostWriteCacheSync;
        if (preferAuthoritative && coord.activeInFlightWrites == 0) {
          final outcome = await coord.syncWithBackend(prefs);
          preferAuthoritative =
              outcome == BackendSyncOutcome.deferredToInFlight;
        }
        _restore(prefs, preferAuthoritative: preferAuthoritative);
        _loaded = true;
      }
      if (media == null && settings == null) return;
      if (!coord.hasConfirmedComic) {
        final preRaw = prefs.getString(_key);
        coord.hasConfirmedComic = true;
        coord.lastConfirmedComicRaw = preRaw;
        if (preRaw != null && preRaw.isNotEmpty) {
          coord.comicHadNonNull = true;
        }
      }
      final books = {..._entries};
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
      final next = settings ?? _settings;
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
      var needsCacheHeal = false;
      var needsOverlapHeal = false;
      try {
        saved = await prefs.setString(_key, data);
        if (!saved) throw StateError('漫画书架保存失败，请重试');
        if (coord.comicInFlight.markCommitted(token)) {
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
        if (!saved) await coord.reloadAfterKeyFailure(prefs);
      }
      if ((needsCacheHeal ||
              (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
          await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        await coord.syncWithBackend(prefs);
      }
      _entries = books;
      _settings = next;
    } finally {
      done.complete();
    }
  }
}
