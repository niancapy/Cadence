import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';

/// Outcome of a linearizable `prefs.reload()` check against the platform backend.
enum BackendSyncOutcome {
  /// `prefs` is still the active singleton, no store write was in flight or
  /// committed across the `prefs.reload()` round-trip, and `_preferenceCache`
  /// is linearized with the real platform backend across all three keys.
  synced,

  /// `prefs` is still the active singleton, but a store write is currently in
  /// flight (`activeInFlightWrites > 0`) or kept mutating across max attempts.
  /// Callers MUST NOT treat `_preferenceCache` as a clean backend snapshot
  /// (do not overwrite `lastConfirmedEncoded` or declare an external clear).
  deferredToInFlight,

  /// `SharedPreferences.getInstance()` was replaced (e.g. `resetStatic()`).
  /// Callers MUST abort immediately with 0 writes to the new platform backend.
  detached,
}

/// Lightweight per-`SharedPreferences` coordinator shared across
/// [LocalHistoryStore], `SoloHistoryController`, and `RecentActivityStore`.
///
/// Guarantees:
/// 1. Any write across all three keys brackets its `setString` with
///    [beginWrite] / [endWrite], tracking [activeInFlightWrites] and advancing
///    [anyStoreCommitEpoch].
/// 2. [syncWithBackend] refuses to issue `prefs.reload()` while any write is in
///    flight, verifies singleton identity BEFORE and AFTER every
///    `await prefs.reload()`, and retries if [anyStoreCommitEpoch] changed
///    during the suspended `reload()` so a stale snapshot can never roll back
///    `_preferenceCache` or overwrite newer commits across any of the three
///    keys.
/// 3. Once linearized, invokes all registered store reconcilers in unison so
///    external `prefs.clear()` / `prefs.remove()` and newer commits are
///    observed atomically across all three stores.
class SharedPrefsSyncCoord {
  static const int maxReloadAttempts = 6;
  static const String _recentListKey = 'cadence_solo_recent_history_v1';
  static const String _recentActivityKey = 'cadence_recent_activity_v1';
  static const String _comicLibraryKey = 'cadence_comic_library';
  static const String _videoPrefsKey = 'cadence_video_preferences_v1';
  static final Expando<SharedPrefsSyncCoord> _byPrefs =
      Expando<SharedPrefsSyncCoord>('cadence_shared_prefs_sync_coord');
  static final List<void Function(SharedPreferences, bool)> _reconcilers =
      <void Function(SharedPreferences, bool)>[];
  static final List<void Function(SharedPreferences, bool)>
      _deferredClearReconcilers = <void Function(SharedPreferences, bool)>[];
  static bool Function(SharedPreferences, SharedMediaDescriptor)?
      _pendingAdultTitleChecker;

  SharedPrefsSyncCoord._();

  int anyStoreCommitEpoch = 0;
  int activeInFlightWrites = 0;
  bool recentListHadNonNull = false;
  bool recentActivityHadNonNull = false;
  bool needsPostWriteCacheSync = false;
  bool cacheDriftedByExhaustedReload = false;

  bool hasConfirmedComic = false;
  bool comicHadNonNull = false;
  String? lastConfirmedComicRaw;

  bool hasConfirmedVideoPrefs = false;
  bool videoPrefsHadNonNull = false;
  String? lastConfirmedVideoPrefsRaw;

  static SharedPrefsSyncCoord forPrefs(SharedPreferences prefs) {
    var coord = _byPrefs[prefs];
    if (coord == null) {
      coord = SharedPrefsSyncCoord._();
      _byPrefs[prefs] = coord;
    }
    return coord;
  }

  static void registerReconciler(
    void Function(SharedPreferences, bool pairedHistoryCleared) reconciler,
  ) {
    if (!_reconcilers.contains(reconciler)) {
      _reconcilers.add(reconciler);
    }
  }

  static void registerDeferredClearReconciler(
    void Function(SharedPreferences, bool pairedHistoryCleared) reconciler,
  ) {
    if (!_deferredClearReconcilers.contains(reconciler)) {
      _deferredClearReconcilers.add(reconciler);
    }
  }

  static void registerPendingAdultTitleChecker(
    bool Function(SharedPreferences, SharedMediaDescriptor) checker,
  ) {
    _pendingAdultTitleChecker = checker;
  }

  static bool hasPendingAdultTitle(
    SharedPreferences prefs,
    SharedMediaDescriptor media,
  ) =>
      _pendingAdultTitleChecker?.call(prefs, media) ?? false;

  static Future<bool> isBoundPrefsActive(SharedPreferences boundPrefs) async {
    final activePrefs = await SharedPreferences.getInstance();
    return identical(activePrefs, boundPrefs);
  }

  void beginWrite() {
    activeInFlightWrites++;
    anyStoreCommitEpoch++;
  }

  /// Completes a write bracket. Returns `true` ONLY when a concurrent
  /// `prefs.reload()` or deferred failure recovery left `_preferenceCache`
  /// needing a post-write refresh and the last in-flight write just committed.
  bool endWrite({required bool committed}) {
    if (committed) {
      anyStoreCommitEpoch++;
    }
    if (activeInFlightWrites > 0) {
      activeInFlightWrites--;
    }
    if (committed && activeInFlightWrites == 0 && needsPostWriteCacheSync) {
      needsPostWriteCacheSync = false;
      return true;
    }
    return false;
  }

  /// Coordinated failure recovery replacing bare `prefs.reload()` in
  /// `LocalComicStore` / `VideoPreferencesStore` `finally` blocks:
  /// - If another key has an in-flight write (`activeInFlightWrites > 0`),
  ///   defers full-cache reload until that write drains (`needsPostWriteCacheSync`)
  ///   so the in-flight key's cache is never rolled back while failed reads
  ///   immediately observe the failed key's pre-write authoritative snapshot.
  /// - Otherwise runs linearizable [syncWithBackend], automatically retrying if
  ///   another key commits during the suspended `reload()`.
  Future<void> reloadAfterKeyFailure(SharedPreferences prefs) async {
    if (activeInFlightWrites > 0) {
      final epochBefore = anyStoreCommitEpoch;
      await prefs.reload();
      if (!await isBoundPrefsActive(prefs)) return;
      if (activeInFlightWrites > 0) {
        needsPostWriteCacheSync = true;
        return;
      }
      if (anyStoreCommitEpoch != epochBefore) {
        await syncWithBackend(prefs);
      }
      return;
    }
    await syncWithBackend(prefs);
  }

  /// Reconciles explicit external deletions (`prefs.clear()` / `prefs.remove()`)
  /// observable in `prefs._preferenceCache` when [syncWithBackend] deferred to
  /// an unrelated key's in-flight write (and NOT because our own internal
  /// `reload()` rolled back `_preferenceCache` or exhausted retries).
  void _reconcileExternalClearWhileDeferred(SharedPreferences prefs) {
    if (needsPostWriteCacheSync || cacheDriftedByExhaustedReload) {
      return;
    }
    final listRaw = prefs.getString(_recentListKey);
    final actRaw = prefs.getString(_recentActivityKey);
    final pairedHistoryCleared = (listRaw == null || listRaw.isEmpty) &&
        (actRaw == null || actRaw.isEmpty) &&
        (recentListHadNonNull || recentActivityHadNonNull);
    for (final reconcile in _deferredClearReconcilers) {
      reconcile(prefs, pairedHistoryCleared);
    }
  }

  void _reconcileAuxiliaryFromSyncedPrefs(SharedPreferences prefs) {
    final comicRaw = prefs.getString(_comicLibraryKey);
    if (comicRaw == null || comicRaw.isEmpty) {
      if (comicHadNonNull) {
        hasConfirmedComic = false;
        comicHadNonNull = false;
        lastConfirmedComicRaw = null;
      }
    } else {
      hasConfirmedComic = true;
      comicHadNonNull = true;
      lastConfirmedComicRaw = comicRaw;
    }

    final vPrefsRaw = prefs.getString(_videoPrefsKey);
    if (vPrefsRaw == null || vPrefsRaw.isEmpty) {
      if (videoPrefsHadNonNull) {
        hasConfirmedVideoPrefs = false;
        videoPrefsHadNonNull = false;
        lastConfirmedVideoPrefsRaw = null;
      }
    } else {
      hasConfirmedVideoPrefs = true;
      videoPrefsHadNonNull = true;
      lastConfirmedVideoPrefsRaw = vPrefsRaw;
    }
  }

  Future<BackendSyncOutcome> syncWithBackend(SharedPreferences prefs) async {
    if (activeInFlightWrites > 0) {
      if (!await isBoundPrefsActive(prefs)) {
        return BackendSyncOutcome.detached;
      }
      _reconcileExternalClearWhileDeferred(prefs);
      return BackendSyncOutcome.deferredToInFlight;
    }
    for (var attempt = 0; attempt < maxReloadAttempts; attempt++) {
      if (activeInFlightWrites > 0) {
        return BackendSyncOutcome.deferredToInFlight;
      }
      final epochBefore = anyStoreCommitEpoch;
      await prefs.reload();
      if (!await isBoundPrefsActive(prefs)) {
        return BackendSyncOutcome.detached;
      }
      if (activeInFlightWrites > 0) {
        // `prefs.reload()` rolled back `_preferenceCache` while another write
        // was already in flight; schedule a post-write cache sync once all
        // active writes drain.
        needsPostWriteCacheSync = true;
        return BackendSyncOutcome.deferredToInFlight;
      }
      if (anyStoreCommitEpoch == epochBefore) {
        cacheDriftedByExhaustedReload = false;
        needsPostWriteCacheSync = false;
        _reconcileAuxiliaryFromSyncedPrefs(prefs);
        final listRaw = prefs.getString(_recentListKey);
        final actRaw = prefs.getString(_recentActivityKey);
        final pairedHistoryCleared = (listRaw == null || listRaw.isEmpty) &&
            (actRaw == null || actRaw.isEmpty) &&
            (recentListHadNonNull || recentActivityHadNonNull);
        for (final reconcile in _reconcilers) {
          reconcile(prefs, pairedHistoryCleared);
        }
        return BackendSyncOutcome.synced;
      }
    }
    cacheDriftedByExhaustedReload = true;
    return await isBoundPrefsActive(prefs)
        ? BackendSyncOutcome.deferredToInFlight
        : BackendSyncOutcome.detached;
  }
}

class LocalHistoryStore {
  const LocalHistoryStore();

  static const _key = 'cadence_solo_last_media';
  static const _legacyAdultKey = 'cadence_solo_last_media_adult';
  static const _recentListKey = 'cadence_solo_recent_history_v1';
  static final Expando<_LastMediaState> _stateByPrefs =
      Expando<_LastMediaState>('cadence_solo_last_media_state');

  static _LastMediaState _stateFor(SharedPreferences prefs) {
    SharedPrefsSyncCoord.registerReconciler(reconcileFromSyncedPrefs);
    SharedPrefsSyncCoord.registerDeferredClearReconciler(
      reconcileExternalClearIfDeferred,
    );
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _LastMediaState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  static void clearInMemoryStateFor(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state == null) return;
    state.commitEpoch++;
    state.hasConfirmed = false;
    state.lastConfirmedEncoded = null;
    state.hadNonNullOnBackend = false;
    if (state.inFlightCount == 0) {
      state.inFlightEncoded = null;
    }
  }

  static int commitEpochFor(SharedPreferences prefs) =>
      _stateByPrefs[prefs]?.commitEpoch ?? 0;

  static bool needsBackendSync(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state != null && (state.hadNonNullOnBackend || state.hasConfirmed)) {
      return true;
    }
    return prefs.getString(_key) != null;
  }

  static void reconcileFromSyncedPrefs(
    SharedPreferences prefs,
    bool pairedHistoryCleared,
  ) {
    final state = _stateByPrefs[prefs];
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      if (state != null) {
        state.hasConfirmed = false;
        state.lastConfirmedEncoded = null;
        state.hadNonNullOnBackend = false;
      }
    } else {
      final target = state ?? _stateFor(prefs);
      target.hasConfirmed = true;
      target.lastConfirmedEncoded = raw;
      target.hadNonNullOnBackend = true;
    }
  }

  static void reconcileExternalClearIfDeferred(
    SharedPreferences prefs,
    bool pairedHistoryCleared,
  ) {
    final state = _stateByPrefs[prefs];
    if (state == null || state.inFlightCount > 0 || !state.hadNonNullOnBackend) {
      return;
    }
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      state.hasConfirmed = false;
      state.lastConfirmedEncoded = null;
      state.hadNonNullOnBackend = false;
    }
  }

  Future<SharedMediaDescriptor?> load() async => (await loadRecord())?.media;

  /// Synchronously decodes the single-key record from [prefs].
  ///
  /// When [preferAuthoritative] is `true` (e.g. `syncWithBackend` deferred to
  /// an in-flight write on another key or hit its retry cap), decodes from this
  /// instance's in-flight or last confirmed in-memory payload instead of stale
  /// cache data.
  static ({SharedMediaDescriptor media, bool isAdult})? decodeRecordSync(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    final existingState = _stateByPrefs[prefs];
    final String? raw;
    if (preferAuthoritative && existingState != null) {
      if (existingState.inFlightCount > 0 &&
          existingState.inFlightEncoded != null) {
        raw = existingState.inFlightEncoded;
      } else if (existingState.hasConfirmed) {
        raw = existingState.lastConfirmedEncoded;
      } else {
        raw = prefs.getString(_key);
      }
    } else {
      raw = prefs.getString(_key);
    }
    if (raw == null || raw.isEmpty) return null;
    if (!preferAuthoritative) {
      final state = _stateFor(prefs);
      state.hadNonNullOnBackend = true;
      if (!state.hasConfirmed) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = raw;
      }
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('Invalid JSON root');
      }
      final map = Map<String, dynamic>.from(decoded);
      final media = SharedMediaDescriptor.fromJson(map);
      final rawAdult = map['is_adult'];
      final isAdult = rawAdult is bool
          ? rawAdult
          : (prefs.getBool(_legacyAdultKey) == true);
      return (media: media, isAdult: isAdult);
    } on FormatException {
      debugPrint('Cadence: invalid JSON in local playback history');
    } on TypeError {
      debugPrint('Cadence: invalid fields in local playback history');
    }
    return null;
  }

  /// Atomically reads both the latest media descriptor and its co-located
  /// `is_adult` rating from the single `cadence_solo_last_media` JSON record.
  ///
  /// Uses [SharedPrefsSyncCoord.syncWithBackend] whenever this instance has
  /// prior state or cross-store commits so late-returning `prefs.reload()`
  /// snapshots (including snapshots byte-equal to `lastConfirmedEncoded` after
  /// external `clear()` / `remove()`) never resurrect deleted progress, while
  /// falling back to authoritative in-memory state when another key is in
  /// flight.
  ///
  /// Backward compatibility:
  /// - New records always embed `"is_adult": true | false` inside the JSON
  ///   payload, so a stale legacy `cadence_solo_last_media_adult` key can
  ///   never contaminate a newer non-adult record.
  /// - Legacy records lacking `"is_adult"` fall back to the legacy boolean
  ///   key if present.
  static Future<({SharedMediaDescriptor media, bool isAdult})?>
      loadRecord() async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return null;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    return decodeRecordSync(prefs, preferAuthoritative: preferAuthoritative);
  }

  /// Atomically writes [media] and its co-located `is_adult` boolean in ONE
  /// single `SharedPreferences.setString` operation on `cadence_solo_last_media`.
  ///
  /// Never writes or removes a second preference key, eliminating split-write
  /// failures and cross-title contamination by construction. Aborts with 0
  /// writes if the [SharedPreferences] singleton is replaced while syncing.
  static Future<void> saveWithAdult(
    SharedMediaDescriptor media, {
    required bool isAdult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) ||
        coord.anyStoreCommitEpoch > 0 ||
        prefs.getString(_recentListKey) != null) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    // Zero-await synchronous decode & monotonic adult check before writing.
    final existing =
        decodeRecordSync(prefs, preferAuthoritative: preferAuthoritative);
    final sameTitleAdult = existing != null &&
        existing.media.sameTitle(media) &&
        existing.isAdult;
    final resolvedAdult = isAdult ||
        sameTitleAdult ||
        _isMarkedAdultInRecentHistorySync(prefs, media);
    final payload = <String, dynamic>{
      ...media.toJson(),
      'is_adult': resolvedAdult,
    };
    final encoded = jsonEncode(payload);

    final state = _stateFor(prefs);
    state.inFlightCount++;
    state.inFlightEncoded = encoded;
    coord.beginWrite();
    var committed = false;
    var needsCacheHeal = false;
    try {
      if (!await prefs.setString(_key, encoded)) {
        throw StateError('Failed to save local progress');
      }
      committed = true;
      state.commitEpoch++;
      state.hasConfirmed = true;
      state.lastConfirmedEncoded = encoded;
      state.hadNonNullOnBackend = true;
    } finally {
      state.inFlightCount--;
      if (state.inFlightCount == 0) {
        state.inFlightEncoded = null;
      }
      needsCacheHeal = coord.endWrite(committed: committed);
    }
    if (needsCacheHeal) {
      await coord.syncWithBackend(prefs);
    }
  }

  static bool _isMarkedAdultInRecentHistorySync(
    SharedPreferences prefs,
    SharedMediaDescriptor media,
  ) {
    if (SharedPrefsSyncCoord.hasPendingAdultTitle(prefs, media)) {
      return true;
    }
    final raw = prefs.getString(_recentListKey);
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      for (final item in decoded) {
        if (item is! Map || item['is_adult'] != true) continue;
        final mediaRaw = item['media'];
        if (mediaRaw is! Map) continue;
        try {
          final entryMedia = SharedMediaDescriptor.fromJson(
            Map<String, dynamic>.from(mediaRaw),
          );
          if (entryMedia.sameTitle(media)) return true;
        } on Object {
          // Skip malformed item safely.
        }
      }
    } on Object {
      // Ignore malformed recent list.
    }
    return false;
  }

  /// Returns true when any persisted entry in `cadence_solo_recent_history_v1`
  /// for the same logical title (`repoUrl`, `pluginId`, `mediaId`) is marked
  /// `is_adult: true`.
  static Future<bool> isMarkedAdultInRecentHistory(
    SharedMediaDescriptor media,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    return _isMarkedAdultInRecentHistorySync(prefs, media);
  }

  Future<void> save(SharedMediaDescriptor media) =>
      saveWithAdult(media, isAdult: false);
}

class _LastMediaState {
  int commitEpoch = 0;
  int inFlightCount = 0;
  bool hasConfirmed = false;
  bool hadNonNullOnBackend = false;
  String? lastConfirmedEncoded;
  String? inFlightEncoded;
}
