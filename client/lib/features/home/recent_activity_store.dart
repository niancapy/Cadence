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
  static final Expando<_ActivityPersistDirtyState> _dirtyByPrefs =
      Expando<_ActivityPersistDirtyState>('cadence_recent_activity_dirty');

  const RecentActivityStore();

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
  /// pending writes on this same [prefs] instance so a same-instance
  /// `prefs.reload()` can never revert unpersisted activity updates.
  Map<String, _ActivityRecord> _reconcileMap(SharedPreferences prefs) {
    final map = _decodeAll(prefs.getString(_prefsKey));
    final dirtyState = _dirtyByPrefs[prefs];
    if (dirtyState == null) return map;
    for (final entry in dirtyState.pendingOverrides.entries) {
      final existing = map[entry.key];
      if (existing == null || entry.value.ts >= existing.ts) {
        map[entry.key] = entry.value;
      }
    }
    return map;
  }

  Future<void> _writeAll(
    SharedPreferences prefs,
    Map<String, _ActivityRecord> map, {
    Map<String, _ActivityRecord> mutatedOverrides = const {},
  }) async {
    final existingDirty = _dirtyByPrefs[prefs];
    final mergedOverrides = <String, _ActivityRecord>{
      ...?existingDirty?.pendingOverrides,
      ...mutatedOverrides,
    };
    final rev = (existingDirty?.revision ?? 0) + 1;
    _dirtyByPrefs[prefs] = _ActivityPersistDirtyState(
      revision: rev,
      pendingOverrides: mergedOverrides,
    );

    final payload = {
      for (final e in map.entries)
        e.key: {'ts': e.value.ts, 'sig': e.value.sig},
    };
    final encoded = jsonEncode(payload);
    try {
      final ok = await prefs.setString(_prefsKey, encoded);
      if (ok) {
        final current = _dirtyByPrefs[prefs];
        if (current != null && current.revision == rev) {
          _dirtyByPrefs[prefs] = null;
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
    final dirtyState = _dirtyByPrefs[prefs];
    if (dirtyState == null) return;
    final reconciled = _reconcileMap(prefs);
    await _writeAll(
      prefs,
      reconciled,
      mutatedOverrides: dirtyState.pendingOverrides,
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
    final map = _reconcileMap(prefs);
    final existing = map[key];
    if (existing != null && existing.sig == signature && existing.ts > 0) {
      if (_dirtyByPrefs[prefs] != null) {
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
    if (mutated.isNotEmpty || _dirtyByPrefs[prefs] != null) {
      await _writeAll(prefs, map, mutatedOverrides: mutated);
    }
    return {
      for (final item in mostRecentFirst) item.key: map[item.key]?.ts ?? 0,
    };
  }
}

class _ActivityPersistDirtyState {
  final int revision;
  final Map<String, _ActivityRecord> pendingOverrides;

  const _ActivityPersistDirtyState({
    required this.revision,
    required this.pendingOverrides,
  });
}

class _ActivityRecord {
  final int ts;
  final String sig;

  const _ActivityRecord({required this.ts, required this.sig});
}
