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
  static final Expando<_HistoryPersistDirtyState> _dirtyByPrefs =
      Expando<_HistoryPersistDirtyState>('cadence_solo_recent_history_dirty');

  final LocalHistoryStore historyStore;
  final RecentActivityStore activityStore;

  const SoloHistoryController({
    required this.historyStore,
    this.activityStore = const RecentActivityStore(),
  });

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
    final stored = _decodeStoredList(prefs.getString(_recentListKey));

    if (latestRecord == null) {
      await activityStore.flushPendingPersist();
      final dirtyState = _dirtyByPrefs[prefs];
      if (dirtyState != null) {
        final raw = prefs.getString(_recentListKey);
        final payload = (raw != null && raw.isNotEmpty)
            ? raw
            : dirtyState.pendingPayload;
        await _writeRawList(prefs, payload);
      }
      return stored;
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
    if (changed || _dirtyByPrefs[prefs] != null) {
      await _writeStoredList(mergedList);
    }

    return mergedList;
  }

  Future<List<SoloHistoryEntry>> recordWatch(
    SharedMediaDescriptor media, {
    int? durationMs,
    bool? isAdult,
  }) async {
    final stored = await _readStoredList();
    final existingIdx = stored.indexWhere(
      (entry) => entry.descriptor.sameEpisode(media),
    );
    final existing = existingIdx >= 0 ? stored[existingIdx] : null;
    final titleHasAdultHistory = stored.any(
      (entry) => entry.descriptor.sameTitle(media) && entry.isAdult == true,
    );
    final resolvedDuration = durationMs ??
        existing?.estimatedDurationMs ??
        LocalCatalogItem.estimatedDurationFor(media.mediaId)?.inMilliseconds ??
        0;
    final resolvedAdult =
        (isAdult == true || existing?.isAdult == true || titleHasAdultHistory)
            ? true
            : (isAdult ?? existing?.isAdult);
    final recordedTs = await activityStore.record(
      RecentActivityStore.videoKey(media),
      RecentActivityStore.videoSignature(media),
    );

    final updated = [
      SoloHistoryEntry(
        descriptor: media,
        estimatedDurationMs: resolvedDuration,
        updatedAtMs: recordedTs,
        isAdult: resolvedAdult,
      ),
      ...stored.where((entry) => !entry.descriptor.sameEpisode(media)),
    ].take(_maxEntries).toList();

    await _writeStoredList(updated);
    return updated;
  }

  Future<void> persistEntries(List<SoloHistoryEntry> entries) =>
      _writeStoredList(entries.take(_maxEntries).toList());

  Future<List<SoloHistoryEntry>> _readStoredList() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeStoredList(prefs.getString(_recentListKey));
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

  Future<void> _writeStoredList(List<SoloHistoryEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode(entries.map((e) => e.toJson()).toList());
    await _writeRawList(prefs, payload);
  }

  Future<void> _writeRawList(SharedPreferences prefs, String payload) async {
    try {
      final ok = await prefs.setString(_recentListKey, payload);
      if (ok) {
        _dirtyByPrefs[prefs] = null;
      } else {
        _dirtyByPrefs[prefs] = _HistoryPersistDirtyState(payload);
        debugPrint(
          'Cadence: failed to persist $_recentListKey (returned false)',
        );
      }
    } on Object catch (error) {
      _dirtyByPrefs[prefs] = _HistoryPersistDirtyState(payload);
      debugPrint(
        'Cadence: failed to persist $_recentListKey (${error.runtimeType})',
      );
    }
  }
}

class _HistoryPersistDirtyState {
  final String pendingPayload;

  const _HistoryPersistDirtyState(this.pendingPayload);
}
