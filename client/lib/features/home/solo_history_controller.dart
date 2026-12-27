import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/local_history_store.dart';
import '../../core/protocol/ws_models.dart';
import 'recent_activity_store.dart';
import 'widgets/solo_hero_section.dart';

/// Enriched recent local watch entry rendered in HomeHub's Solo Resume list.
@immutable
class SoloHistoryEntry {
  final SharedMediaDescriptor descriptor;
  final int estimatedDurationMs;
  final int updatedAtMs;
  final bool? isAdult;

  const SoloHistoryEntry({
    required this.descriptor,
    this.estimatedDurationMs = 0,
    this.updatedAtMs = 0,
    this.isAdult,
  });

  SoloHistoryEntry copyWith({
    SharedMediaDescriptor? descriptor,
    int? estimatedDurationMs,
    int? updatedAtMs,
    bool? isAdult,
  }) =>
      SoloHistoryEntry(
        descriptor: descriptor ?? this.descriptor,
        estimatedDurationMs: estimatedDurationMs ?? this.estimatedDurationMs,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
        isAdult: isAdult ?? this.isAdult,
      );

  double get progressFraction {
    if (descriptor.startPositionMs <= 0) return 0.0;
    if (estimatedDurationMs > 0) {
      return (descriptor.startPositionMs / estimatedDurationMs).clamp(0.03, 0.99);
    }
    // Fallback visual progress when total duration was not recorded yet
    return (descriptor.startPositionMs / const Duration(minutes: 45).inMilliseconds)
        .clamp(0.05, 0.92);
  }

  factory SoloHistoryEntry.fromJson(Map<String, dynamic> json) {
    final mediaRaw = json['media'];
    if (mediaRaw is! Map) {
      throw const FormatException('Missing media in history entry');
    }
    return SoloHistoryEntry(
      descriptor: SharedMediaDescriptor.fromJson(
        Map<String, dynamic>.from(mediaRaw),
      ),
      estimatedDurationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updated_at_ms'] as num?)?.toInt() ?? 0,
      isAdult: json['is_adult'] is bool ? json['is_adult'] as bool : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'media': descriptor.toJson(),
        'duration_ms': estimatedDurationMs,
        'updated_at_ms': updatedAtMs,
        if (isAdult != null) 'is_adult': isAdult,
      };
}

/// Reads the authoritative latest progress from [LocalHistoryStore] and
/// maintains a clean recent-watch list for HomeHub's Solo Resume section.
class SoloHistoryController {
  static const String _recentListKey = 'cadence_solo_recent_history_v1';
  static const int _maxEntries = 10;
  static const int _maxCacheHealAttempts = 3;
  static final Expando<_HistoryStoreState> _stateByPrefs =
      Expando<_HistoryStoreState>('cadence_solo_recent_history_state');

  final LocalHistoryStore historyStore;
  final RecentActivityStore activityStore;

  const SoloHistoryController({
    required this.historyStore,
    this.activityStore = const RecentActivityStore(),
  });

  static _HistoryStoreState _stateFor(SharedPreferences prefs) {
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _HistoryStoreState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  static Future<bool> _isBoundPrefsActive(SharedPreferences boundPrefs) async {
    final activePrefs = await SharedPreferences.getInstance();
    return identical(activePrefs, boundPrefs);
  }

  static String _titleKey(SharedMediaDescriptor d) =>
      '${d.repoUrl}\u001f${d.pluginId}\u001f${d.mediaId}';

  static String _episodeKey(SharedMediaDescriptor d) =>
      '${d.repoUrl}\u001f${d.pluginId}\u001f${d.mediaId}\u001f${d.lineIndex}\u001f${d.epId}';

  static bool _cacheDivergedFromConfirmed(
    SharedPreferences prefs,
    _HistoryStoreState state,
  ) =>
      state.lastConfirmedEncoded != null &&
      prefs.getString(_recentListKey) != state.lastConfirmedEncoded;

  /// Losslessly unions a potentially stale/rolled-back [diskEntries] snapshot
  /// against this instance's [confirmedEntries] by logical episode key, keeping
  /// the strictly newer timestamp per episode, monotonically ORing `isAdult`,
  /// preserving entries missing from the stale snapshot, and stable-sorting
  /// newest-first truncated to [_maxEntries].
  static List<SoloHistoryEntry> _unionWithConfirmed(
    List<SoloHistoryEntry> diskEntries,
    List<SoloHistoryEntry> confirmedEntries,
    Set<String> confirmedAdultTitleKeys,
  ) {
    final mergedByKey = <String, SoloHistoryEntry>{};
    for (final c in confirmedEntries) {
      mergedByKey[_episodeKey(c.descriptor)] = c;
    }
    for (final d in diskEntries) {
      final key = _episodeKey(d.descriptor);
      final existing = mergedByKey[key];
      if (existing == null) {
        mergedByKey[key] = d;
      } else {
        final chosen = d.updatedAtMs > existing.updatedAtMs ? d : existing;
        final adult = (d.isAdult == true || existing.isAdult == true)
            ? true
            : chosen.isAdult;
        mergedByKey[key] =
            adult == chosen.isAdult ? chosen : chosen.copyWith(isAdult: adult);
      }
    }
    final normalized = [
      for (final e in mergedByKey.values)
        confirmedAdultTitleKeys.contains(_titleKey(e.descriptor))
            ? e.copyWith(isAdult: true)
            : e,
    ];
    return _stableSortDescAndTruncate(normalized);
  }

  /// Reconciles the current [SharedPreferences] list snapshot with any
  /// confirmed, in-flight, or pending entries and monotonically confirmed adult
  /// titles on this [prefs] instance so early or late-returning `prefs.reload()`
  /// snapshots and concurrent callers never drop committed progress, sibling
  /// episodes, or confirmed adult ratings.
  List<SoloHistoryEntry> _reconcileBaseEntries(SharedPreferences prefs) {
    RecentActivityStore.ensureClockFloorHydrated(prefs);
    final raw = prefs.getString(_recentListKey);
    final diskEntries = _decodeStoredList(raw);
    final state = _stateByPrefs[prefs];
    if (state == null) return diskEntries;

    for (final e in diskEntries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }
    for (final e in state.latestDesiredEntries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }
    for (final e in state.lastConfirmedEntries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }

    final useInMemory = (state.isDirty || state.inFlightWriteIds.isNotEmpty) &&
        state.latestDesiredEntries.isNotEmpty;
    if (useInMemory) {
      return state.latestDesiredEntries
          .map(
            (e) =>
                state.confirmedAdultTitleKeys.contains(_titleKey(e.descriptor))
                    ? e.copyWith(isAdult: true)
                    : e,
          )
          .take(_maxEntries)
          .toList();
    }

    if (state.lastConfirmedEncoded != null &&
        raw != state.lastConfirmedEncoded) {
      return _unionWithConfirmed(
        diskEntries,
        state.lastConfirmedEntries,
        state.confirmedAdultTitleKeys,
      );
    }

    return diskEntries
        .map(
          (e) => state.confirmedAdultTitleKeys.contains(_titleKey(e.descriptor))
              ? e.copyWith(isAdult: true)
              : e,
        )
        .take(_maxEntries)
        .toList();
  }

  /// Loads recent entries, merging the latest entry from [LocalHistoryStore]
  /// at index 0 while preserving its real persisted watch timestamp across
  /// reloads and cold restarts.
  Future<List<SoloHistoryEntry>> loadEntries() async {
    final ({SharedMediaDescriptor media, bool isAdult})? latestRecord;
    if (historyStore.runtimeType == LocalHistoryStore) {
      latestRecord = await LocalHistoryStore.loadRecord();
    } else {
      final loaded = await historyStore.load();
      latestRecord = loaded == null ? null : (media: loaded, isAdult: false);
    }
    final prefs = await SharedPreferences.getInstance();
    final state = _stateFor(prefs);
    final startEpoch = state.commitEpoch;
    final stored = _reconcileBaseEntries(prefs);

    if (latestRecord == null) {
      await activityStore.flushPendingPersist();
      if (!await _isBoundPrefsActive(prefs)) return const [];
      final reconciled = _reconcileBaseEntries(prefs);
      if (state.hasFailedPendingWrite ||
          state.needsOverlapRewrite ||
          _cacheDivergedFromConfirmed(prefs, state)) {
        return _dispatchWrite(prefs, reconciled);
      }
      return reconciled;
    }
    final latest = latestRecord.media;

    final existingIdx = stored.indexWhere(
      (entry) => entry.descriptor.sameEpisode(latest),
    );
    final existing = existingIdx >= 0 ? stored[existingIdx] : null;
    final titleHasAdultHistory = stored.any(
      (entry) => entry.descriptor.sameTitle(latest) && entry.isAdult == true,
    );
    final resolvedAdult = (latestRecord.isAdult ||
            existing?.isAdult == true ||
            titleHasAdultHistory)
        ? true
        : existing?.isAdult;
    final durationMs = existing != null && existing.estimatedDurationMs > 0
        ? existing.estimatedDurationMs
        : LocalCatalogItem.estimatedDurationFor(latest.mediaId)
                ?.inMilliseconds ??
            0;

    final persistedTs = await activityStore.syncSingle(
      RecentActivityStore.videoKey(latest),
      RecentActivityStore.videoSignature(latest),
      fallbackTimestampMs: existing != null && existing.updatedAtMs > 0
          ? existing.updatedAtMs
          : 0,
    );

    if (!await _isBoundPrefsActive(prefs)) return const [];

    // If newer writes committed on this same SharedPreferences instance while
    // we awaited `activityStore.syncSingle`, do NOT write our stale pre-await
    // snapshot over them; return/flush the current reconciled baseline instead.
    if (state.commitEpoch != startEpoch) {
      final fresh = _reconcileBaseEntries(prefs);
      if (state.hasFailedPendingWrite ||
          state.needsOverlapRewrite ||
          _cacheDivergedFromConfirmed(prefs, state)) {
        return _dispatchWrite(prefs, fresh);
      }
      return fresh;
    }

    final mergedTop = SoloHistoryEntry(
      descriptor: latest,
      estimatedDurationMs: durationMs,
      updatedAtMs: persistedTs,
      isAdult: resolvedAdult,
    );

    final mergedList = [
      mergedTop,
      ...stored.where((entry) => !entry.descriptor.sameEpisode(latest)),
    ].take(_maxEntries).toList();

    final changed = existing == null ||
        existing.descriptor.startPositionMs != latest.startPositionMs ||
        existing.updatedAtMs != persistedTs ||
        existing.isAdult != resolvedAdult ||
        existingIdx != 0;
    if (changed ||
        state.hasFailedPendingWrite ||
        state.needsOverlapRewrite ||
        _cacheDivergedFromConfirmed(prefs, state)) {
      return _dispatchWrite(prefs, mergedList);
    }

    return mergedList;
  }

  static ({List<SoloHistoryEntry> entries, bool mutated}) _mergeEpisode(
    List<SoloHistoryEntry> working,
    _HistoryStoreState state, {
    required SharedMediaDescriptor descriptor,
    required int orderTs,
    int? durationMs,
    bool? isAdult,
  }) {
    final existingIdx = working.indexWhere(
      (entry) => entry.descriptor.sameEpisode(descriptor),
    );
    final existing = existingIdx >= 0 ? working[existingIdx] : null;
    final titleKey = _titleKey(descriptor);
    final titleHasAdultHistory =
        state.confirmedAdultTitleKeys.contains(titleKey) ||
            working.any(
              (entry) =>
                  entry.descriptor.sameTitle(descriptor) &&
                  entry.isAdult == true,
            );
    final resolvedAdult =
        (isAdult == true || existing?.isAdult == true || titleHasAdultHistory)
            ? true
            : (isAdult ?? existing?.isAdult);
    if (resolvedAdult == true) {
      state.confirmedAdultTitleKeys.add(titleKey);
    }
    final resolvedDuration = durationMs ??
        (existing != null && existing.estimatedDurationMs > 0
            ? existing.estimatedDurationMs
            : LocalCatalogItem.estimatedDurationFor(descriptor.mediaId)
                    ?.inMilliseconds ??
                0);

    // If a strictly newer call already committed this exact episode, never roll
    // its position/timestamp back; only propagate a monotonic adult upgrade.
    if (existing != null && existing.updatedAtMs > orderTs) {
      if (resolvedAdult == true && existing.isAdult != true) {
        final upgraded = [
          for (final e in working)
            e.descriptor.sameTitle(descriptor) ? e.copyWith(isAdult: true) : e,
        ];
        return (entries: upgraded, mutated: true);
      }
      return (entries: working, mutated: false);
    }

    final nextEntry = SoloHistoryEntry(
      descriptor: descriptor,
      estimatedDurationMs: resolvedDuration,
      updatedAtMs: orderTs,
      isAdult: resolvedAdult,
    );
    final merged = [
      nextEntry,
      ...working.where((entry) => !entry.descriptor.sameEpisode(descriptor)),
    ];
    return (entries: merged, mutated: true);
  }

  static List<SoloHistoryEntry> _stableSortDescAndTruncate(
    List<SoloHistoryEntry> entries,
  ) {
    final indexed = [
      for (var i = 0; i < entries.length; i++) (idx: i, entry: entries[i]),
    ];
    indexed.sort((a, b) {
      final cmp = b.entry.updatedAtMs.compareTo(a.entry.updatedAtMs);
      return cmp != 0 ? cmp : a.idx.compareTo(b.idx);
    });
    return [
      for (final item in indexed.take(_maxEntries)) item.entry,
    ];
  }

  Future<List<SoloHistoryEntry>> recordWatch(
    SharedMediaDescriptor media, {
    int? durationMs,
    bool? isAdult,
    SharedMediaDescriptor? previousMedia,
    bool? previousIsAdult,
  }) async {
    // Synchronously capture monotonic call-order tickets BEFORE any `await` so
    // an older call suspended on `previousMedia` activity persistence can never
    // overtake subsequent calls, while resolving both timestamps against the
    // hydrated persisted clock floor once `prefs` is obtained.
    final hasPrevious =
        previousMedia != null && !previousMedia.sameEpisode(media);
    final tickets =
        RecentActivityStore.reserveCallTickets(hasPrevious ? 2 : 1);
    final ActivityCallTicket? prevTicket = hasPrevious ? tickets[0] : null;
    final ActivityCallTicket currTicket = hasPrevious ? tickets[1] : tickets[0];

    final prefs = await SharedPreferences.getInstance();
    final int? prevOrderTs = prevTicket != null
        ? RecentActivityStore.resolveCallTicketTs(prefs, prevTicket)
        : null;
    final int currOrderTs =
        RecentActivityStore.resolveCallTicketTs(prefs, currTicket);

    if (hasPrevious && prevOrderTs != null) {
      await activityStore.record(
        RecentActivityStore.videoKey(previousMedia),
        RecentActivityStore.videoSignature(previousMedia),
        explicitTs: prevOrderTs,
        expectedPrefs: prefs,
      );
    }
    await activityStore.record(
      RecentActivityStore.videoKey(media),
      RecentActivityStore.videoSignature(media),
      explicitTs: currOrderTs,
      expectedPrefs: prefs,
    );

    if (!await _isBoundPrefsActive(prefs)) return const [];

    // Zero-await synchronous critical section: read authoritative entries,
    // incrementally merge this call's episodes while preserving all sibling
    // episodes from concurrent calls, stable-sort newest-first, truncate to 10,
    // and register the new desired snapshot + writeId before touching storage.
    final state = _stateFor(prefs);
    var working = _reconcileBaseEntries(prefs);
    var mutated = false;

    if (hasPrevious && prevOrderTs != null) {
      final prevResult = _mergeEpisode(
        working,
        state,
        descriptor: previousMedia,
        orderTs: prevOrderTs,
        isAdult: previousIsAdult,
      );
      working = prevResult.entries;
      mutated = mutated || prevResult.mutated;
    }

    final currResult = _mergeEpisode(
      working,
      state,
      descriptor: media,
      orderTs: currOrderTs,
      durationMs: durationMs,
      isAdult: isAdult,
    );
    working = currResult.entries;
    mutated = mutated || currResult.mutated;

    final sorted = _stableSortDescAndTruncate(working);
    if (!mutated &&
        !state.hasFailedPendingWrite &&
        !state.needsOverlapRewrite &&
        !_cacheDivergedFromConfirmed(prefs, state)) {
      return sorted;
    }
    return _dispatchWrite(prefs, sorted);
  }

  Future<void> persistEntries(List<SoloHistoryEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    RecentActivityStore.ensureClockFloorHydrated(prefs);
    await _dispatchWrite(prefs, entries.take(_maxEntries).toList());
  }

  List<SoloHistoryEntry> _decodeStoredList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final entries = <SoloHistoryEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          try {
            entries.add(
              SoloHistoryEntry.fromJson(Map<String, dynamic>.from(item)),
            );
          } on FormatException {
            // Skip malformed item safely
          } on TypeError {
            // Skip malformed item safely
          }
        }
      }
      return entries;
    } on FormatException {
      return const [];
    }
  }

  /// Zero-await synchronous state registration followed by a single platform
  /// write, overlap-convergence protocol, and in-flight `reload()` cache-drift
  /// self-healing.
  Future<List<SoloHistoryEntry>> _dispatchWrite(
    SharedPreferences prefs,
    List<SoloHistoryEntry> entries, {
    int cacheHealAttempts = 0,
  }) async {
    final state = _stateFor(prefs);
    for (final e in state.latestDesiredEntries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }
    for (final e in entries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }
    final desiredByEpisode = state.latestDesiredEntries;
    final normalized = entries
        .map((e) {
          var resolved = e;
          for (final prev in desiredByEpisode) {
            if (prev.descriptor.sameEpisode(e.descriptor) &&
                prev.updatedAtMs > e.updatedAtMs) {
              resolved = prev;
              break;
            }
          }
          return state.confirmedAdultTitleKeys
                  .contains(_titleKey(resolved.descriptor))
              ? resolved.copyWith(isAdult: true)
              : resolved;
        })
        .take(_maxEntries)
        .toList();

    final myWriteId = ++state.writeSeq;
    state.commitEpoch++;
    state.latestWriteId = myWriteId;
    state.latestDesiredEntries = normalized;
    state.isDirty = true;
    state.needsOverlapRewrite = false;
    state.inFlightWriteIds.add(myWriteId);

    final payload = jsonEncode(normalized.map((e) => e.toJson()).toList());
    try {
      final ok = await prefs.setString(_recentListKey, payload);
      state.inFlightWriteIds.remove(myWriteId);
      if (ok) {
        if (myWriteId == state.latestWriteId) {
          state.lastConfirmedEncoded = payload;
          state.lastConfirmedEntries = normalized;
          if (state.needsOverlapRewrite) {
            // An older write landed while this latest write was in flight:
            // keep dirty and issue a convergence confirmation write.
            await _convergeIfNeeded(prefs);
          } else if (prefs.getString(_recentListKey) != payload) {
            // An in-flight `prefs.reload()` rolled back this instance's memory
            // cache while the write was pending: resync cache with the
            // committed snapshot (bounded to avoid infinite loops).
            if (cacheHealAttempts < _maxCacheHealAttempts) {
              state.needsOverlapRewrite = true;
              await _convergeIfNeeded(
                prefs,
                cacheHealAttempts: cacheHealAttempts + 1,
              );
            }
          } else {
            state.isDirty = false;
          }
        } else if (myWriteId < state.latestWriteId) {
          if (state.inFlightWriteIds.contains(state.latestWriteId)) {
            // Latest write is still in flight; require it to confirm when done.
            state.needsOverlapRewrite = true;
          } else if (!state.isDirty) {
            // Latest write already succeeded before this stale write landed:
            // immediately self-heal the backend to latestDesiredEntries.
            state.needsOverlapRewrite = true;
            await _convergeIfNeeded(prefs);
          }
          // Otherwise latest write failed and state.isDirty is already true:
          // leave it dirty for the next refresh retry without clearing it.
        }
      } else {
        debugPrint(
          'Cadence: failed to persist $_recentListKey (returned false)',
        );
      }
    } on Object catch (error) {
      state.inFlightWriteIds.remove(myWriteId);
      debugPrint(
        'Cadence: failed to persist $_recentListKey (${error.runtimeType})',
      );
    }
    return normalized;
  }

  Future<void> _convergeIfNeeded(
    SharedPreferences boundPrefs, {
    int cacheHealAttempts = 0,
  }) async {
    if (!await _isBoundPrefsActive(boundPrefs)) return;
    final state = _stateByPrefs[boundPrefs];
    if (state == null) return;
    if (state.inFlightWriteIds.contains(state.latestWriteId)) {
      state.needsOverlapRewrite = true;
      return;
    }
    if (!state.isDirty &&
        !state.needsOverlapRewrite &&
        !_cacheDivergedFromConfirmed(boundPrefs, state)) {
      return;
    }
    await _dispatchWrite(
      boundPrefs,
      state.latestDesiredEntries,
      cacheHealAttempts: cacheHealAttempts,
    );
  }
}

class _HistoryStoreState {
  int writeSeq = 0;
  int commitEpoch = 0;
  int latestWriteId = 0;
  bool isDirty = false;
  bool needsOverlapRewrite = false;
  final Set<int> inFlightWriteIds = <int>{};
  List<SoloHistoryEntry> latestDesiredEntries = const [];
  String? lastConfirmedEncoded;
  List<SoloHistoryEntry> lastConfirmedEntries = const [];
  final Set<String> confirmedAdultTitleKeys = <String>{};

  bool get hasFailedPendingWrite =>
      isDirty && !inFlightWriteIds.contains(latestWriteId);
}
