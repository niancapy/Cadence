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
    SharedPrefsSyncCoord.registerReconciler(reconcileFromSyncedPrefs);
    SharedPrefsSyncCoord.registerAmbiguousNullHistoryChecker(
      hasAmbiguousNullCache,
    );
    SharedPrefsSyncCoord.registerPendingAdultTitleChecker(hasLiveAdultTitle);
    SharedPrefsSyncCoord.registerRecentListAuthoritativeRawReader(
      _readAuthoritativeRawFor,
    );
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _HistoryStoreState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  static String? _readAuthoritativeRawFor(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state == null || !state.hasConfirmed) {
      return SharedPrefsSyncCoord.unconfirmedSentinel;
    }
    return state.lastConfirmedEncoded;
  }

  static void _markConfirmedEmptyFor(SharedPreferences prefs) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    coord.recentListHadNonNull = false;
    final state = _stateFor(prefs);
    state.commitEpoch++;
    state.hasConfirmed = true;
    state.lastConfirmedEncoded = null;
    state.hadNonNullOnBackend = false;
    state.isDirty = false;
    state.needsOverlapRewrite = false;
    state.latestDesiredEntries = const [];
    state.confirmedAdultTitleKeys.clear();
  }

  /// Coordinated clear of solo history (`cadence_solo_last_media`,
  /// `cadence_solo_recent_history_v1`, `cadence_recent_activity_v1`).
  ///
  /// - Verifies [SharedPrefsSyncCoord.isBoundPrefsActive] before every
  ///   `prefs.remove` so a platform swap + `resetStatic()` mid-clear immediately
  ///   aborts with 0 deletions on the new backend.
  /// - Marks each successfully removed key as confirmed-empty (`hasConfirmed =
  ///   true`, `lastConfirmedEncoded = null`) so a suspended older `getAll()`
  ///   resuming during an auxiliary store write can never resurrect deleted
  ///   history.
  /// - If any `prefs.remove` returns `false`, preserves unremoved keys' memory
  ///   state, heals `_preferenceCache` via `reloadAfterKeyFailure`, and throws
  ///   [StateError].
  static Future<void> clearHistory({SharedPreferences? preferences}) async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) return;
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    coord.beginHistoryWrite();
    var anyCommitted = false;
    var anyFailed = false;
    var detached = false;
    var needsCacheHeal = false;
    try {
      final okLast = await prefs.remove('cadence_solo_last_media');
      if (okLast) {
        anyCommitted = true;
        LocalHistoryStore.markConfirmedEmptyFor(prefs);
      } else {
        anyFailed = true;
      }

      if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        detached = true;
        return;
      }
      final okList = await prefs.remove(_recentListKey);
      if (okList) {
        anyCommitted = true;
        _markConfirmedEmptyFor(prefs);
      } else {
        anyFailed = true;
      }

      if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        detached = true;
        return;
      }
      final okAct = await prefs.remove('cadence_recent_activity_v1');
      if (okAct) {
        anyCommitted = true;
        RecentActivityStore.markConfirmedEmptyFor(prefs);
      } else {
        anyFailed = true;
      }
    } finally {
      needsCacheHeal = coord.endHistoryWrite(committed: anyCommitted);
      if (anyFailed &&
          !detached &&
          await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        await coord.reloadAfterKeyFailure(prefs);
        needsCacheHeal = false;
      } else if (needsCacheHeal && !detached) {
        await coord.drainPostWriteCacheSync(prefs);
        needsCacheHeal = false;
      }
    }
    if (anyFailed) {
      throw StateError('Failed to clear local playback history');
    }
    if (needsCacheHeal &&
        await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
      await coord.syncWithBackend(prefs);
    }
  }

  static String _titleKey(SharedMediaDescriptor d) =>
      '${d.repoUrl}\u001f${d.pluginId}\u001f${d.mediaId}';

  /// Returns `true` when this [prefs] instance currently holds a confirmed or
  /// pending/in-flight adult rating for [media]'s logical title (until cleared).
  static bool hasLiveAdultTitle(
    SharedPreferences prefs,
    SharedMediaDescriptor media,
  ) {
    final state = _stateByPrefs[prefs];
    if (state == null) return false;
    final key = _titleKey(media);
    if (state.confirmedAdultTitleKeys.contains(key)) return true;
    if (state.isDirty || state.inFlightWriteIds.isNotEmpty) {
      for (final e in state.latestDesiredEntries) {
        if (e.isAdult == true && e.descriptor.sameTitle(media)) return true;
      }
    }
    return false;
  }

  static bool needsBackendSync(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state != null &&
        (state.hadNonNullOnBackend ||
            state.hasConfirmed ||
            state.isDirty ||
            state.needsOverlapRewrite)) {
      return true;
    }
    return prefs.getString(_recentListKey) != null;
  }

  static bool hasAmbiguousNullCache(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state == null || state.inFlightWriteIds.isNotEmpty) return false;
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    if (!state.hadNonNullOnBackend && !coord.recentListHadNonNull) {
      return false;
    }
    final raw = prefs.getString(_recentListKey);
    return raw == null || raw.isEmpty;
  }

  static void reconcileFromSyncedPrefs(
    SharedPreferences prefs,
    bool pairedHistoryCleared,
  ) {
    final state = _stateByPrefs[prefs];
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final raw = prefs.getString(_recentListKey);
    if (raw == null || raw.isEmpty) {
      if (state != null &&
          (state.hadNonNullOnBackend || pairedHistoryCleared)) {
        // Key (or its paired activity key) previously existed on real backend
        // and both are now absent: proves an explicit external `prefs.clear()`
        // or per-key `prefs.remove()`. Evict all confirmed, dirty, and adult
        // state with 0 writes and record confirmed-empty state.
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = null;
        state.hadNonNullOnBackend = false;
        state.isDirty = false;
        state.needsOverlapRewrite = false;
        state.latestDesiredEntries = const [];
        state.confirmedAdultTitleKeys.clear();
        coord.recentListHadNonNull = false;
      } else if (state != null &&
          !state.isDirty &&
          state.inFlightWriteIds.isEmpty) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = null;
      }
      // If `!hadNonNullOnBackend && !pairedHistoryCleared && isDirty`, the
      // backend was initially empty and the first write failed (R10 P1-1):
      // preserve dirty state to retry.
      return;
    }
    final target = state ?? _stateFor(prefs);
    target.hadNonNullOnBackend = true;
    coord.recentListHadNonNull = true;
    if (!target.isDirty && target.inFlightWriteIds.isEmpty) {
      target.hasConfirmed = true;
      target.lastConfirmedEncoded = raw;
      if (raw == '[]') {
        target.latestDesiredEntries = const [];
        target.confirmedAdultTitleKeys.clear();
      }
    }
  }

  /// Reconciles the current [SharedPreferences] list snapshot with any
  /// unconfirmed pending/in-flight entries and monotonically confirmed adult
  /// titles on this [prefs] instance so pending/in-flight writes never drop
  /// progress, sibling episodes, or confirmed adult ratings.
  ///
  /// When [preferAuthoritative] is `true` (e.g. `syncWithBackend` deferred to
  /// another key's in-flight write or hit its retry cap), starts from this
  /// instance's last confirmed in-memory payload instead of stale cache data.
  List<SoloHistoryEntry> _reconcileBaseEntries(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    RecentActivityStore.ensureClockFloorHydrated(prefs);
    final existingState = _stateByPrefs[prefs];
    final String? raw;
    if (preferAuthoritative &&
        existingState != null &&
        existingState.hasConfirmed) {
      raw = existingState.lastConfirmedEncoded;
    } else {
      raw = prefs.getString(_recentListKey);
    }
    final diskEntries = _decodeStoredList(raw);
    if (!preferAuthoritative && raw != null && raw.isNotEmpty) {
      final target = _stateFor(prefs);
      target.hadNonNullOnBackend = true;
      SharedPrefsSyncCoord.forPrefs(prefs).recentListHadNonNull = true;
      if (!target.hasConfirmed &&
          !target.isDirty &&
          target.inFlightWriteIds.isEmpty) {
        target.hasConfirmed = true;
        target.lastConfirmedEncoded = raw;
      }
    }
    final state = _stateByPrefs[prefs];
    if (state == null) return diskEntries;

    for (final e in diskEntries) {
      if (e.isAdult == true) {
        state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
      }
    }
    if (state.isDirty || state.inFlightWriteIds.isNotEmpty) {
      for (final e in state.latestDesiredEntries) {
        if (e.isAdult == true) {
          state.confirmedAdultTitleKeys.add(_titleKey(e.descriptor));
        }
      }
    }

    final useInMemory = (state.isDirty || state.inFlightWriteIds.isNotEmpty) &&
        state.latestDesiredEntries.isNotEmpty;
    final base = useInMemory ? state.latestDesiredEntries : diskEntries;
    return base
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
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final ({SharedMediaDescriptor media, bool isAdult})? latestRecord;
    var preferAuthoritative = false;
    if (historyStore.runtimeType == LocalHistoryStore) {
      if (needsBackendSync(prefs) ||
          LocalHistoryStore.needsBackendSync(prefs) ||
          RecentActivityStore.needsBackendSync(prefs) ||
          coord.anyStoreCommitEpoch > 0) {
        final outcome = await coord.syncWithBackend(prefs);
        if (outcome == BackendSyncOutcome.detached) return const [];
        preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
      }
      latestRecord = LocalHistoryStore.decodeRecordSync(
        prefs,
        preferAuthoritative: preferAuthoritative,
      );
    } else {
      final loaded = await historyStore.load();
      latestRecord = loaded == null ? null : (media: loaded, isAdult: false);
      if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        return const [];
      }
      if (needsBackendSync(prefs) ||
          RecentActivityStore.needsBackendSync(prefs) ||
          coord.anyStoreCommitEpoch > 0) {
        final outcome = await coord.syncWithBackend(prefs);
        if (outcome == BackendSyncOutcome.detached) return const [];
        preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
      }
    }

    final state = _stateFor(prefs);
    final startListEpoch = state.commitEpoch;
    final startLastMediaEpoch = LocalHistoryStore.commitEpochFor(prefs);
    final stored = _reconcileBaseEntries(
      prefs,
      preferAuthoritative: preferAuthoritative,
    );

    if (latestRecord == null) {
      await activityStore.flushPendingPersist(
        expectedPrefs: prefs,
        skipInitialSync: true,
      );
      if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
        return const [];
      }
      final reconciled = _reconcileBaseEntries(
        prefs,
        preferAuthoritative: preferAuthoritative,
      );
      if (state.hasFailedPendingWrite || state.needsOverlapRewrite) {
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
      expectedPrefs: prefs,
      skipInitialSync: true,
      preferAuthoritative: preferAuthoritative,
    );

    if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) return const [];

    // If newer writes committed on this same SharedPreferences instance while
    // we awaited `activityStore.syncSingle`, do NOT write our stale pre-await
    // snapshot over them; return/flush the current reconciled baseline instead.
    if (state.commitEpoch != startListEpoch ||
        LocalHistoryStore.commitEpochFor(prefs) != startLastMediaEpoch) {
      final fresh = _reconcileBaseEntries(
        prefs,
        preferAuthoritative: preferAuthoritative,
      );
      if (state.hasFailedPendingWrite || state.needsOverlapRewrite) {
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
    if (changed || state.hasFailedPendingWrite || state.needsOverlapRewrite) {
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
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) ||
        RecentActivityStore.needsBackendSync(prefs) ||
        coord.anyStoreCommitEpoch > 0) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return const [];
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final int? prevOrderTs = prevTicket != null
        ? RecentActivityStore.resolveCallTicketTs(prefs, prevTicket)
        : null;
    final int currOrderTs =
        RecentActivityStore.resolveCallTicketTs(prefs, currTicket);

    await activityStore.recordExplicitBatchOnSyncedPrefs(
      prefs,
      [
        if (hasPrevious && prevOrderTs != null)
          (
            key: RecentActivityStore.videoKey(previousMedia),
            signature: RecentActivityStore.videoSignature(previousMedia),
            ts: prevOrderTs,
          ),
        (
          key: RecentActivityStore.videoKey(media),
          signature: RecentActivityStore.videoSignature(media),
          ts: currOrderTs,
        ),
      ],
      preferAuthoritative: preferAuthoritative,
    );

    if (!await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) return const [];
    final postState = _stateByPrefs[prefs];
    if (postState != null &&
        !postState.isDirty &&
        postState.inFlightWriteIds.isEmpty &&
        postState.hasConfirmed &&
        prefs.getString(_recentListKey) != postState.lastConfirmedEncoded) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return const [];
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }

    // Zero-await synchronous critical section: read authoritative entries,
    // incrementally merge this call's episodes while preserving all sibling
    // episodes from concurrent calls, stable-sort newest-first, truncate to 10,
    // and register the new desired snapshot + writeId before touching storage.
    final state = _stateFor(prefs);
    var working = _reconcileBaseEntries(
      prefs,
      preferAuthoritative: preferAuthoritative,
    );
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
    if (!mutated && !state.hasFailedPendingWrite && !state.needsOverlapRewrite) {
      return sorted;
    }
    return _dispatchWrite(prefs, sorted);
  }

  Future<void> persistEntries(List<SoloHistoryEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    if (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return;
    }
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
    if (entries.isEmpty) {
      state.confirmedAdultTitleKeys.clear();
    } else {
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

    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    coord.beginHistoryWrite();
    final payload = jsonEncode(normalized.map((e) => e.toJson()).toList());
    var committed = false;
    var ok = false;
    var needsCacheHeal = false;
    try {
      ok = await prefs.setString(_recentListKey, payload);
      committed = ok;
    } on Object catch (error) {
      debugPrint(
        'Cadence: failed to persist $_recentListKey (${error.runtimeType})',
      );
    } finally {
      state.inFlightWriteIds.remove(myWriteId);
      needsCacheHeal = coord.endHistoryWrite(committed: committed);
    }
    if (ok) {
      if (myWriteId == state.latestWriteId) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = payload;
        state.hadNonNullOnBackend = true;
        coord.recentListHadNonNull = true;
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
          if (needsCacheHeal) {
            await coord.syncWithBackend(prefs);
          }
        }
      } else if (myWriteId < state.latestWriteId) {
        state.hadNonNullOnBackend = true;
        coord.recentListHadNonNull = true;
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
      if (needsCacheHeal) {
        await coord.drainPostWriteCacheSync(prefs);
      }
    }
    return normalized;
  }

  Future<void> _convergeIfNeeded(
    SharedPreferences boundPrefs, {
    int cacheHealAttempts = 0,
  }) async {
    if (!await SharedPrefsSyncCoord.isBoundPrefsActive(boundPrefs)) return;
    final state = _stateByPrefs[boundPrefs];
    if (state == null) return;
    if (state.inFlightWriteIds.contains(state.latestWriteId)) {
      state.needsOverlapRewrite = true;
      return;
    }
    if (!state.isDirty && !state.needsOverlapRewrite) return;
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
  bool hasConfirmed = false;
  bool hadNonNullOnBackend = false;
  String? lastConfirmedEncoded;
  final Set<int> inFlightWriteIds = <int>{};
  List<SoloHistoryEntry> latestDesiredEntries = const [];
  final Set<String> confirmedAdultTitleKeys = <String>{};

  bool get hasFailedPendingWrite =>
      isDirty && !inFlightWriteIds.contains(latestWriteId);
}
