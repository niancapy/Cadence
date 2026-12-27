import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/comic/comic_models.dart';
import '../../core/player/local_history_store.dart';
import '../../core/protocol/ws_models.dart';

/// Synchronous call-order ticket captured BEFORE any `await` so overlapping
/// callers preserve exact invocation order while deferring final timestamp
/// resolution until the target [SharedPreferences] instance hydrates its
/// persisted clock floor.
typedef ActivityCallTicket = ({int wallMs, int seq});

/// Shared feature-layer monotonic millisecond activity clock persisted in
/// [SharedPreferences] so video and comic recency timestamps remain directly
/// comparable across cold restarts, plugin catalog reloads, clock rollbacks,
/// and interleaved watch/read sessions.
class RecentActivityStore {
  static const String _prefsKey = 'cadence_recent_activity_v1';
  static const String _soloRecentListKey = 'cadence_solo_recent_history_v1';
  static const int _maxCacheHealAttempts = 3;

  static final Expando<_ActivityStoreState> _stateByPrefs =
      Expando<_ActivityStoreState>('cadence_recent_activity_state');
  static final Expando<_PrefsClockState> _clockByPrefs =
      Expando<_PrefsClockState>('cadence_prefs_clock_floor');

  static int _globalCallSeq = 0;
  static int _lastCallWallMs = 0;

  const RecentActivityStore();

  /// Synchronously reserves [count] consecutive strictly monotonic call
  /// tickets BEFORE any `await` so concurrent, overlapping, or batch callers
  /// preserve exact invocation order with linear (+1 per ticket) progression.
  static List<ActivityCallTicket> reserveCallTickets(int count) {
    if (count <= 0) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now > _lastCallWallMs) _lastCallWallMs = now;
    final wallMs = _lastCallWallMs;
    return [
      for (var i = 0; i < count; i++) (wallMs: wallMs, seq: ++_globalCallSeq),
    ];
  }

  /// Synchronously allocates a single strictly monotonic call ticket BEFORE
  /// any `await`.
  static ActivityCallTicket allocateCallTicket() =>
      reserveCallTickets(1).single;

  /// Synchronously hydrates the persisted clock floor for [prefs] by scanning
  /// both `cadence_recent_activity_v1` and `cadence_solo_recent_history_v1`
  /// before the first write ticket is resolved on this [prefs] instance.
  static int ensureClockFloorHydrated(SharedPreferences prefs) {
    var clock = _clockByPrefs[prefs];
    if (clock == null) {
      clock = _PrefsClockState();
      _clockByPrefs[prefs] = clock;
    }
    if (!clock.hasIssuedTicket) {
      final scanned = _scanPersistedMaxTs(prefs);
      if (scanned > clock.persistedFloorMs) {
        clock.persistedFloorMs = scanned;
      }
    }
    return clock.persistedFloorMs;
  }

  /// Resolves a pre-captured [ticket] against [prefs]'s hydrated persisted
  /// clock floor using the single unified formula shared across `recordWatch`,
  /// `record`, `syncSingle`, and `syncBatchOrdered`:
  /// `max(ticket.wallMs, persistedFloorMs, minTimestampMs) + ticket.seq`.
  ///
  /// Because `persistedFloorMs` is frozen once the first ticket is resolved on
  /// [prefs] and never fed back from this instance's own generated timestamps,
  /// `resolve(A) < resolve(B)` holds unconditionally for all calls `A` entered
  /// before `B`, batch sync stays linear (`+1ms` per item), and every new call
  /// strictly exceeds all pre-existing persisted timestamps even under device
  /// clock rollbacks.
  static int resolveCallTicketTs(
    SharedPreferences prefs,
    ActivityCallTicket ticket, {
    int minTimestampMs = 0,
  }) {
    final persistedFloor = ensureClockFloorHydrated(prefs);
    _clockByPrefs[prefs]!.hasIssuedTicket = true;
    var base = ticket.wallMs;
    if (persistedFloor > base) base = persistedFloor;
    if (minTimestampMs > base) base = minTimestampMs;
    return base + ticket.seq;
  }

  static int _scanPersistedMaxTs(SharedPreferences prefs) {
    var maxTs = 0;
    final actRaw = prefs.getString(_prefsKey);
    if (actRaw != null && actRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(actRaw);
        if (decoded is Map) {
          for (final val in decoded.values) {
            if (val is Map) {
              final ts = (val['ts'] as num?)?.toInt() ?? 0;
              if (ts > maxTs) maxTs = ts;
            }
          }
        }
      } on FormatException {
        // Ignore malformed activity payload safely.
      } on TypeError {
        // Ignore malformed activity payload safely.
      }
    }
    final listRaw = prefs.getString(_soloRecentListKey);
    if (listRaw != null && listRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(listRaw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final ts = (item['updated_at_ms'] as num?)?.toInt() ?? 0;
              if (ts > maxTs) maxTs = ts;
            }
          }
        }
      } on FormatException {
        // Ignore malformed history list payload safely.
      } on TypeError {
        // Ignore malformed history list payload safely.
      }
    }
    return maxTs;
  }

  static _ActivityStoreState _stateFor(SharedPreferences prefs) {
    SharedPrefsSyncCoord.registerReconciler(reconcileFromSyncedPrefs);
    SharedPrefsSyncCoord.registerAmbiguousNullHistoryChecker(
      hasAmbiguousNullCache,
    );
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _ActivityStoreState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  /// Marks this key as confirmed-empty after a successful coordinated deletion
  /// (`clearHistory`), so deferred authoritative reads never fall back to a
  /// stale pre-clear `_preferenceCache` snapshot rolled back by a suspended
  /// `prefs.reload()`.
  static void markConfirmedEmptyFor(SharedPreferences prefs) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    coord.recentActivityHadNonNull = false;
    final state = _stateFor(prefs);
    state.hasConfirmed = true;
    state.lastConfirmedEncoded = null;
    state.hadNonNullOnBackend = false;
    state.isDirty = false;
    state.needsOverlapRewrite = false;
    state.latestDesiredMap = <String, _ActivityRecord>{};
    state.dirtyOverrides.clear();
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
    return prefs.getString(_prefsKey) != null;
  }

  static bool hasAmbiguousNullCache(SharedPreferences prefs) {
    final state = _stateByPrefs[prefs];
    if (state == null || state.inFlightWriteIds.isNotEmpty) return false;
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    if (!state.hadNonNullOnBackend && !coord.recentActivityHadNonNull) {
      return false;
    }
    final raw = prefs.getString(_prefsKey);
    return raw == null || raw.isEmpty;
  }

  static void reconcileFromSyncedPrefs(
    SharedPreferences prefs,
    bool pairedHistoryCleared,
  ) {
    final state = _stateByPrefs[prefs];
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      if (state != null &&
          (state.hadNonNullOnBackend || pairedHistoryCleared)) {
        // Key (or its paired history key) previously existed on real backend
        // and both are now absent: proves an explicit external `prefs.clear()`
        // or per-key `prefs.remove()`. Evict all confirmed and dirty state
        // with 0 writes and record confirmed-empty state.
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = null;
        state.hadNonNullOnBackend = false;
        state.isDirty = false;
        state.needsOverlapRewrite = false;
        state.latestDesiredMap = <String, _ActivityRecord>{};
        state.dirtyOverrides.clear();
        coord.recentActivityHadNonNull = false;
      } else if (state != null &&
          !state.isDirty &&
          state.inFlightWriteIds.isEmpty) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = null;
      }
      return;
    }
    final target = state ?? _stateFor(prefs);
    target.hadNonNullOnBackend = true;
    coord.recentActivityHadNonNull = true;
    if (!target.isDirty && target.inFlightWriteIds.isEmpty) {
      target.hasConfirmed = true;
      target.lastConfirmedEncoded = raw;
      target.latestDesiredMap = _decodeAllStatic(raw);
    }
  }

  static String videoKey(SharedMediaDescriptor descriptor) =>
      'v:${descriptor.pluginId}|${descriptor.repoUrl}|${descriptor.mediaId}';

  static String videoSignature(SharedMediaDescriptor descriptor) =>
      '${descriptor.lineIndex}|${descriptor.epId}|${descriptor.startPositionMs}';

  static String comicKey(ComicBookKey book) =>
      'c:${book.pluginId}|${book.repoUrl}|${book.mediaId}';

  static String comicSignature({
    required String chapterId,
    required int pageIndex,
    required double viewportRatio,
    required int readCount,
  }) =>
      '$chapterId|$pageIndex|${viewportRatio.toStringAsFixed(4)}|$readCount';

  static Map<String, _ActivityRecord> _decodeAllStatic(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, _ActivityRecord>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final val = entry.value;
        if (key is! String || val is! Map) continue;
        final ts = (val['ts'] as num?)?.toInt() ?? 0;
        final sig = val['sig'] as String? ?? '';
        if (ts > 0) {
          out[key] = _ActivityRecord(ts: ts, sig: sig);
        }
      }
      return out;
    } on FormatException {
      return {};
    } on TypeError {
      return {};
    }
  }

  /// Reconciles the current [SharedPreferences] snapshot with any dirty or
  /// in-flight writes tracked on this [prefs] instance.
  ///
  /// When [preferAuthoritative] is `true` (e.g. `syncWithBackend` deferred to
  /// another key's in-flight write or hit its retry cap), starts from this
  /// instance's last confirmed in-memory payload instead of stale cache data.
  Map<String, _ActivityRecord> _reconcileMap(
    SharedPreferences prefs, {
    bool preferAuthoritative = false,
  }) {
    ensureClockFloorHydrated(prefs);
    final existingState = _stateByPrefs[prefs];
    final String? raw;
    if (preferAuthoritative &&
        existingState != null &&
        existingState.hasConfirmed) {
      raw = existingState.lastConfirmedEncoded;
    } else {
      raw = prefs.getString(_prefsKey);
    }
    final map = _decodeAllStatic(raw);
    if (!preferAuthoritative && raw != null && raw.isNotEmpty) {
      final target = _stateFor(prefs);
      target.hadNonNullOnBackend = true;
      SharedPrefsSyncCoord.forPrefs(prefs).recentActivityHadNonNull = true;
      if (!target.hasConfirmed &&
          !target.isDirty &&
          target.inFlightWriteIds.isEmpty) {
        target.hasConfirmed = true;
        target.lastConfirmedEncoded = raw;
        target.latestDesiredMap = Map<String, _ActivityRecord>.from(map);
      }
    }
    final state = _stateByPrefs[prefs];
    if (state == null) return map;

    if (state.isDirty || state.inFlightWriteIds.isNotEmpty) {
      for (final entry in state.dirtyOverrides.entries) {
        final existing = map[entry.key];
        if (existing == null || entry.value.ts >= existing.ts) {
          map[entry.key] = entry.value;
        }
      }
      for (final entry in state.latestDesiredMap.entries) {
        final existing = map[entry.key];
        if (existing == null || entry.value.ts > existing.ts) {
          map[entry.key] = entry.value;
        }
      }
    }
    return map;
  }

  /// Zero-await synchronous state registration followed by a single platform
  /// write, overlap-convergence protocol, and in-flight `reload()` cache-drift
  /// self-healing.
  Future<void> _dispatchWrite(
    SharedPreferences prefs,
    Map<String, _ActivityRecord> map, {
    Map<String, _ActivityRecord> mutatedOverrides = const {},
    int cacheHealAttempts = 0,
  }) async {
    final state = _stateFor(prefs);
    final mergedMap = <String, _ActivityRecord>{...map};
    // When concurrent/dirty writes exist, ensure newer entries recorded on
    // this prefs instance cannot be downgraded by an older caller.
    if (state.isDirty || state.inFlightWriteIds.isNotEmpty) {
      for (final entry in state.latestDesiredMap.entries) {
        final incoming = mergedMap[entry.key];
        if (incoming == null || entry.value.ts > incoming.ts) {
          mergedMap[entry.key] = entry.value;
        }
      }
    }
    for (final entry in mutatedOverrides.entries) {
      final current = mergedMap[entry.key];
      if (current == null || entry.value.ts >= current.ts) {
        mergedMap[entry.key] = entry.value;
      }
    }

    final myWriteId = ++state.writeSeq;
    state.latestWriteId = myWriteId;
    state.latestDesiredMap = Map<String, _ActivityRecord>.from(mergedMap);
    for (final entry in mutatedOverrides.entries) {
      final prev = state.dirtyOverrides[entry.key];
      if (prev == null || entry.value.ts >= prev.ts) {
        state.dirtyOverrides[entry.key] = entry.value;
      }
    }
    state.isDirty = true;
    state.needsOverlapRewrite = false;
    state.inFlightWriteIds.add(myWriteId);

    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    coord.beginHistoryWrite();
    final payload = {
      for (final e in mergedMap.entries)
        e.key: {'ts': e.value.ts, 'sig': e.value.sig},
    };
    final encoded = jsonEncode(payload);
    var committed = false;
    var ok = false;
    var needsCacheHeal = false;
    try {
      ok = await prefs.setString(_prefsKey, encoded);
      committed = ok;
    } on Object catch (error) {
      debugPrint(
        'Cadence: failed to persist $_prefsKey (${error.runtimeType})',
      );
    } finally {
      state.inFlightWriteIds.remove(myWriteId);
      needsCacheHeal = coord.endHistoryWrite(committed: committed);
    }
    if (ok) {
      if (myWriteId == state.latestWriteId) {
        state.hasConfirmed = true;
        state.lastConfirmedEncoded = encoded;
        state.hadNonNullOnBackend = true;
        coord.recentActivityHadNonNull = true;
        if (state.needsOverlapRewrite) {
          // An older write committed while this latest write was in flight:
          // keep dirty and issue a convergence confirmation write.
          await _convergeIfNeeded(prefs);
        } else if (prefs.getString(_prefsKey) != encoded) {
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
          state.dirtyOverrides.clear();
          if (needsCacheHeal) {
            await coord.syncWithBackend(prefs);
          }
        }
      } else if (myWriteId < state.latestWriteId) {
        state.hadNonNullOnBackend = true;
        coord.recentActivityHadNonNull = true;
        if (state.inFlightWriteIds.contains(state.latestWriteId)) {
          // Latest write is still in flight; require it to confirm when done.
          state.needsOverlapRewrite = true;
        } else if (!state.isDirty) {
          // Latest write already succeeded before this stale write landed:
          // immediately self-heal the backend to latestDesiredMap.
          state.needsOverlapRewrite = true;
          await _convergeIfNeeded(prefs);
        }
        // Otherwise latest write failed and state.isDirty is already true:
        // leave it dirty for the next refresh retry without clearing it.
      }
    } else {
      debugPrint('Cadence: failed to persist $_prefsKey (returned false)');
      if (needsCacheHeal) {
        await coord.drainPostWriteCacheSync(prefs);
      }
    }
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
      Map<String, _ActivityRecord>.from(state.latestDesiredMap),
      cacheHealAttempts: cacheHealAttempts,
    );
  }

  /// Retries persisting any previously failed activity map write and verifies
  /// backend state without resurrecting explicitly cleared data.
  Future<void> flushPendingPersist({
    SharedPreferences? expectedPrefs,
    bool skipInitialSync = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (expectedPrefs != null && !identical(prefs, expectedPrefs)) {
      return;
    }
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (!skipInitialSync && needsBackendSync(prefs)) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return;
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    ensureClockFloorHydrated(prefs);
    final state = _stateByPrefs[prefs];
    if (state == null ||
        (!state.hasFailedPendingWrite && !state.needsOverlapRewrite)) {
      return;
    }
    if (state.inFlightWriteIds.contains(state.latestWriteId)) {
      state.needsOverlapRewrite = true;
      return;
    }
    final reconciled =
        _reconcileMap(prefs, preferAuthoritative: preferAuthoritative);
    await _dispatchWrite(
      prefs,
      reconciled,
      mutatedOverrides: Map<String, _ActivityRecord>.from(state.dirtyOverrides),
    );
  }

  /// Atomically records one or more pre-ticketed entries onto an already-synced
  /// and identity-verified [prefs] instance in a single `setString` write.
  Future<void> recordExplicitBatchOnSyncedPrefs(
    SharedPreferences prefs,
    List<({String key, String signature, int ts})> items, {
    bool preferAuthoritative = false,
  }) async {
    if (items.isEmpty) return;
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs, preferAuthoritative: preferAuthoritative);
    final mutated = <String, _ActivityRecord>{};
    for (final item in items) {
      final existing = map[item.key];
      if (existing != null && existing.ts > item.ts) {
        continue;
      }
      final updated = _ActivityRecord(ts: item.ts, sig: item.signature);
      map[item.key] = updated;
      mutated[item.key] = updated;
    }
    if (mutated.isEmpty) {
      if (state != null &&
          (state.hasFailedPendingWrite || state.needsOverlapRewrite)) {
        await _convergeIfNeeded(prefs);
      }
      return;
    }
    await _dispatchWrite(prefs, map, mutatedOverrides: mutated);
  }

  /// Explicitly records a brand-new watch/read interaction at the current
  /// monotonic millisecond clock (or a caller-preallocated [explicitTs]) and
  /// persists it. When [expectedPrefs] is supplied and no longer matches the
  /// active [SharedPreferences] singleton, aborts with 0 writes.
  Future<int> record(
    String key,
    String signature, {
    int? minTimestampMs,
    int? explicitTs,
    SharedPreferences? expectedPrefs,
    bool skipInitialSync = false,
  }) async {
    final ticket = explicitTs == null ? allocateCallTicket() : null;
    final prefs = await SharedPreferences.getInstance();
    if (expectedPrefs != null && !identical(prefs, expectedPrefs)) {
      return explicitTs ?? 0;
    }
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (!skipInitialSync &&
        (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0)) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) {
        return explicitTs ?? 0;
      }
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs, preferAuthoritative: preferAuthoritative);
    final existing = map[key];
    if (explicitTs != null) {
      if (existing != null && existing.ts > explicitTs) {
        if (state != null &&
            (state.hasFailedPendingWrite || state.needsOverlapRewrite)) {
          await _convergeIfNeeded(prefs);
        }
        return existing.ts;
      }
      final updated = _ActivityRecord(ts: explicitTs, sig: signature);
      map[key] = updated;
      await _dispatchWrite(prefs, map, mutatedOverrides: {key: updated});
      return explicitTs;
    }
    final ts = resolveCallTicketTs(
      prefs,
      ticket!,
      minTimestampMs: minTimestampMs ?? 0,
    );
    if (existing != null && existing.ts > ts) {
      if (state != null &&
          (state.hasFailedPendingWrite || state.needsOverlapRewrite)) {
        await _convergeIfNeeded(prefs);
      }
      return existing.ts;
    }
    final updated = _ActivityRecord(ts: ts, sig: signature);
    map[key] = updated;
    await _dispatchWrite(prefs, map, mutatedOverrides: {key: updated});
    return ts;
  }

  /// Synchronizes a single item loaded from storage:
  /// - If [key] is already recorded with the same [signature], preserves its
  ///   exact persisted timestamp (idempotent across reloads & cold restarts),
  ///   and still flushes if a previous persist failed.
  /// - If [key] is newly seen or [signature] changed, records a fresh monotonic
  ///   timestamp (or preserves legacy [fallbackTimestampMs] when provided and
  ///   [key] had no prior entry) and persists it.
  Future<int> syncSingle(
    String key,
    String signature, {
    int fallbackTimestampMs = 0,
    SharedPreferences? expectedPrefs,
    bool skipInitialSync = false,
    bool preferAuthoritative = false,
  }) async {
    final ticket = allocateCallTicket();
    final prefs = await SharedPreferences.getInstance();
    if (expectedPrefs != null && !identical(prefs, expectedPrefs)) {
      return 0;
    }
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var useAuth = preferAuthoritative;
    if (!skipInitialSync &&
        (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0)) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return 0;
      useAuth = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs, preferAuthoritative: useAuth);
    final existing = map[key];
    if (existing != null && existing.sig == signature && existing.ts > 0) {
      if (state != null &&
          (state.hasFailedPendingWrite || state.needsOverlapRewrite)) {
        await _convergeIfNeeded(prefs);
      }
      return existing.ts;
    }
    final ts = (existing == null && fallbackTimestampMs > 0)
        ? fallbackTimestampMs
        : resolveCallTicketTs(prefs, ticket);
    final updated = _ActivityRecord(ts: ts, sig: signature);
    map[key] = updated;
    await _dispatchWrite(prefs, map, mutatedOverrides: {key: updated});
    return ts;
  }

  /// Batch-synchronizes ordered items (most-recent-first, e.g. `store.history`)
  /// so newly discovered entries preserve their relative recency order with
  /// linear (+1ms per item) timestamps and stay stable across future reloads
  /// and cold restarts.
  Future<Map<String, int>> syncBatchOrdered(
    List<({String key, String signature})> mostRecentFirst,
  ) async {
    if (mostRecentFirst.isEmpty) {
      await flushPendingPersist();
      return const {};
    }
    final tickets = reserveCallTickets(mostRecentFirst.length);
    final prefs = await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    var preferAuthoritative = false;
    if (needsBackendSync(prefs) || coord.anyStoreCommitEpoch > 0) {
      final outcome = await coord.syncWithBackend(prefs);
      if (outcome == BackendSyncOutcome.detached) return const {};
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs, preferAuthoritative: preferAuthoritative);
    final mutated = <String, _ActivityRecord>{};
    var ticketIdx = 0;
    for (var i = mostRecentFirst.length - 1; i >= 0; i--) {
      final item = mostRecentFirst[i];
      final existing = map[item.key];
      if (existing != null &&
          existing.sig == item.signature &&
          existing.ts > 0) {
        continue;
      }
      final ts = resolveCallTicketTs(prefs, tickets[ticketIdx++]);
      final updated = _ActivityRecord(ts: ts, sig: item.signature);
      map[item.key] = updated;
      mutated[item.key] = updated;
    }
    if (mutated.isNotEmpty ||
        (state != null &&
            (state.hasFailedPendingWrite || state.needsOverlapRewrite))) {
      await _dispatchWrite(prefs, map, mutatedOverrides: mutated);
    }
    return {
      for (final item in mostRecentFirst) item.key: map[item.key]?.ts ?? 0,
    };
  }
}

class _PrefsClockState {
  int persistedFloorMs = 0;
  bool hasIssuedTicket = false;
}

class _ActivityStoreState {
  int writeSeq = 0;
  int latestWriteId = 0;
  bool isDirty = false;
  bool needsOverlapRewrite = false;
  bool hasConfirmed = false;
  bool hadNonNullOnBackend = false;
  String? lastConfirmedEncoded;
  final Set<int> inFlightWriteIds = <int>{};
  Map<String, _ActivityRecord> latestDesiredMap = <String, _ActivityRecord>{};
  final Map<String, _ActivityRecord> dirtyOverrides =
      <String, _ActivityRecord>{};

  bool get hasFailedPendingWrite =>
      isDirty && !inFlightWriteIds.contains(latestWriteId);
}

class _ActivityRecord {
  final int ts;
  final String sig;

  const _ActivityRecord({required this.ts, required this.sig});
}
