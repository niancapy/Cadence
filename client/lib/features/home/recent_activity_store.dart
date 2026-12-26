import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/comic/comic_models.dart';
import '../../core/protocol/ws_models.dart';

/// Shared feature-layer monotonic millisecond activity clock persisted in
/// [SharedPreferences] so video and comic recency timestamps remain directly
/// comparable across cold restarts, plugin catalog reloads, and interleaved
/// watch/read sessions.
class RecentActivityStore {
  static const String _prefsKey = 'cadence_recent_activity_v1';
  static final Expando<_ActivityStoreState> _stateByPrefs =
      Expando<_ActivityStoreState>('cadence_recent_activity_state');

  const RecentActivityStore();

  static _ActivityStoreState _stateFor(SharedPreferences prefs) {
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _ActivityStoreState();
      _stateByPrefs[prefs] = state;
    }
    return state;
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

  Map<String, _ActivityRecord> _decodeAll(String? raw) {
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

  /// Reconciles the current [SharedPreferences] snapshot with any unconfirmed
  /// or newer writes tracked on this [prefs] instance so same-instance
  /// `prefs.reload()` or out-of-order writes can never revert newer activity.
  Map<String, _ActivityRecord> _reconcileMap(SharedPreferences prefs) {
    final map = _decodeAll(prefs.getString(_prefsKey));
    final state = _stateByPrefs[prefs];
    if (state == null) return map;
    if (state.isDirty) {
      for (final entry in state.dirtyOverrides.entries) {
        final existing = map[entry.key];
        if (existing == null || entry.value.ts >= existing.ts) {
          map[entry.key] = entry.value;
        }
      }
    }
    if (state.latestWriteId > 0) {
      for (final entry in state.latestDesiredMap.entries) {
        final existing = map[entry.key];
        if (existing == null || entry.value.ts > existing.ts) {
          map[entry.key] = entry.value;
        }
      }
    }
    return map;
  }

  Future<void> _writeAll(
    SharedPreferences prefs,
    Map<String, _ActivityRecord> map, {
    Map<String, _ActivityRecord> mutatedOverrides = const {},
  }) async {
    final state = _stateFor(prefs);
    final mergedMap = <String, _ActivityRecord>{...map};
    // Ensure newer entries already recorded on this prefs instance cannot be
    // downgraded by an older caller.
    for (final entry in state.latestDesiredMap.entries) {
      final incoming = mergedMap[entry.key];
      if (incoming == null || entry.value.ts > incoming.ts) {
        mergedMap[entry.key] = entry.value;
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
    state.dirtyOverrides.addAll(mutatedOverrides);
    state.isDirty = true;

    final payload = {
      for (final e in mergedMap.entries)
        e.key: {'ts': e.value.ts, 'sig': e.value.sig},
    };
    final encoded = jsonEncode(payload);
    try {
      final ok = await prefs.setString(_prefsKey, encoded);
      if (ok) {
        if (myWriteId == state.latestWriteId) {
          state.isDirty = false;
          state.dirtyOverrides.clear();
        } else if (myWriteId < state.latestWriteId && !state.isDirty) {
          // A strictly older write finished after newer writes had already
          // succeeded, potentially clobbering the backend with stale data:
          // immediately self-heal using the latest desired snapshot.
          await _writeAll(
            prefs,
            Map<String, _ActivityRecord>.from(state.latestDesiredMap),
          );
        }
      } else {
        debugPrint('Cadence: failed to persist $_prefsKey (returned false)');
      }
    } on Object catch (error) {
      debugPrint(
        'Cadence: failed to persist $_prefsKey (${error.runtimeType})',
      );
    }
  }

  /// Retries persisting any previously failed activity map write so the real
  /// storage backend reconciles with unconfirmed updates even after reload().
  Future<void> flushPendingPersist() async {
    final prefs = await SharedPreferences.getInstance();
    final state = _stateByPrefs[prefs];
    if (state == null || !state.isDirty) return;
    final reconciled = _reconcileMap(prefs);
    await _writeAll(
      prefs,
      reconciled,
      mutatedOverrides: Map<String, _ActivityRecord>.from(state.dirtyOverrides),
    );
  }

  static int _nextMonotonicTs(
    Map<String, _ActivityRecord> map, {
    int floor = 0,
  }) {
    var maxTs = floor;
    for (final rec in map.values) {
      if (rec.ts > maxTs) maxTs = rec.ts;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return now > maxTs ? now : maxTs + 1;
  }

  /// Explicitly records a brand-new watch/read interaction at the current
  /// monotonic millisecond clock and persists it.
  Future<int> record(
    String key,
    String signature, {
    int? minTimestampMs,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _reconcileMap(prefs);
    final ts = _nextMonotonicTs(map, floor: minTimestampMs ?? 0);
    final updated = _ActivityRecord(ts: ts, sig: signature);
    map[key] = updated;
    await _writeAll(prefs, map, mutatedOverrides: {key: updated});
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
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs);
    final existing = map[key];
    if (existing != null && existing.sig == signature && existing.ts > 0) {
      if (state != null && state.isDirty) {
        await _writeAll(prefs, map);
      }
      return existing.ts;
    }
    final ts = (existing == null && fallbackTimestampMs > 0)
        ? fallbackTimestampMs
        : _nextMonotonicTs(map);
    final updated = _ActivityRecord(ts: ts, sig: signature);
    map[key] = updated;
    await _writeAll(prefs, map, mutatedOverrides: {key: updated});
    return ts;
  }

  /// Batch-synchronizes ordered items (most-recent-first, e.g. `store.history`)
  /// so newly discovered entries preserve their relative recency order and stay
  /// stable across future reloads and cold restarts.
  Future<Map<String, int>> syncBatchOrdered(
    List<({String key, String signature})> mostRecentFirst,
  ) async {
    if (mostRecentFirst.isEmpty) {
      await flushPendingPersist();
      return const {};
    }
    final prefs = await SharedPreferences.getInstance();
    final state = _stateByPrefs[prefs];
    final map = _reconcileMap(prefs);
    final mutated = <String, _ActivityRecord>{};
    for (var i = mostRecentFirst.length - 1; i >= 0; i--) {
      final item = mostRecentFirst[i];
      final existing = map[item.key];
      if (existing != null &&
          existing.sig == item.signature &&
          existing.ts > 0) {
        continue;
      }
      final ts = _nextMonotonicTs(map);
      final updated = _ActivityRecord(ts: ts, sig: item.signature);
      map[item.key] = updated;
      mutated[item.key] = updated;
    }
    if (mutated.isNotEmpty || (state != null && state.isDirty)) {
      await _writeAll(prefs, map, mutatedOverrides: mutated);
    }
    return {
      for (final item in mostRecentFirst) item.key: map[item.key]?.ts ?? 0,
    };
  }
}

class _ActivityStoreState {
  int writeSeq = 0;
  int latestWriteId = 0;
  bool isDirty = false;
  Map<String, _ActivityRecord> latestDesiredMap = <String, _ActivityRecord>{};
  final Map<String, _ActivityRecord> dirtyOverrides =
      <String, _ActivityRecord>{};
}

class _ActivityRecord {
  final int ts;
  final String sig;

  const _ActivityRecord({required this.ts, required this.sig});
}
