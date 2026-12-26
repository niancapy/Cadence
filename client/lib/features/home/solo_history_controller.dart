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

  static String _titleKey(SharedMediaDescriptor d) =>
      '${d.repoUrl}\u001f${d.pluginId}\u001f${d.mediaId}';

  /// Reconciles the current [SharedPreferences] list snapshot with any
  /// unconfirmed pending entries on this same [prefs] instance so a
  /// same-instance `prefs.reload()` never drops pending progress or
  /// monotonically confirmed adult ratings.
  List<SoloHistoryEntry> _reconcileBaseEntries(SharedPreferences prefs) {
    final diskEntries = _decodeStoredList(prefs.getString(_recentListKey));
    final dirtyState = _dirtyByPrefs[prefs];
    if (dirtyState == null) return diskEntries;

    final adultTitles = <String>{...dirtyState.confirmedAdultTitleKeys};
    for (final e in dirtyState.pendingEntries) {
      if (e.isAdult == true) adultTitles.add(_titleKey(e.descriptor));
    }
    for (final e in diskEntries) {
      if (e.isAdult == true) adultTitles.add(_titleKey(e.descriptor));
    }

    final base = dirtyState.pendingEntries.isNotEmpty
        ? dirtyState.pendingEntries
        : diskEntries;
    return base
        .map(
          (e) => adultTitles.contains(_titleKey(e.descriptor))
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
    final stored = _reconcileBaseEntries(prefs);

    if (latestRecord == null) {
      await activityStore.flushPendingPersist();
      if (_dirtyByPrefs[prefs] != null) {
        return _writeStoredList(stored);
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
      return _writeStoredList(mergedList);
    }

    return mergedList;
  }

  Future<List<SoloHistoryEntry>> recordWatch(
    SharedMediaDescriptor media, {
    int? durationMs,
    bool? isAdult,
    SharedMediaDescriptor? previousMedia,
    bool? previousIsAdult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    var working = _reconcileBaseEntries(prefs);

    if (previousMedia != null && !previousMedia.sameEpisode(media)) {
      final prevIdx = working.indexWhere(
        (entry) => entry.descriptor.sameEpisode(previousMedia),
      );
      final prevExisting = prevIdx >= 0 ? working[prevIdx] : null;
      final prevTitleAdult = working.any(
        (entry) =>
            entry.descriptor.sameTitle(previousMedia) && entry.isAdult == true,
      );
      final prevDuration = prevExisting != null &&
              prevExisting.estimatedDurationMs > 0
          ? prevExisting.estimatedDurationMs
          : LocalCatalogItem.estimatedDurationFor(previousMedia.mediaId)
                  ?.inMilliseconds ??
              0;
      final prevAdult = (previousIsAdult == true ||
              prevExisting?.isAdult == true ||
              prevTitleAdult)
          ? true
          : (previousIsAdult ?? prevExisting?.isAdult);
      final prevTs = await activityStore.record(
        RecentActivityStore.videoKey(previousMedia),
        RecentActivityStore.videoSignature(previousMedia),
      );
      working = [
        SoloHistoryEntry(
          descriptor: previousMedia,
          estimatedDurationMs: prevDuration,
          updatedAtMs: prevTs,
          isAdult: prevAdult,
        ),
        ...working.where((entry) => !entry.descriptor.sameEpisode(previousMedia)),
      ].take(_maxEntries).toList();
    }

    final existingIdx = working.indexWhere(
      (entry) => entry.descriptor.sameEpisode(media),
    );
    final existing = existingIdx >= 0 ? working[existingIdx] : null;
    final titleHasAdultHistory = working.any(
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
      ...working.where((entry) => !entry.descriptor.sameEpisode(media)),
    ].take(_maxEntries).toList();

    return _writeStoredList(updated);
  }

  Future<void> persistEntries(List<SoloHistoryEntry> entries) async {
    await _writeStoredList(entries.take(_maxEntries).toList());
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

  Future<List<SoloHistoryEntry>> _writeStoredList(
    List<SoloHistoryEntry> entries,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final existingDirty = _dirtyByPrefs[prefs];
    final adultTitles = <String>{
      ...?existingDirty?.confirmedAdultTitleKeys,
    };
    if (existingDirty != null) {
      for (final e in existingDirty.pendingEntries) {
        if (e.isAdult == true) adultTitles.add(_titleKey(e.descriptor));
      }
    }
    for (final e in entries) {
      if (e.isAdult == true) adultTitles.add(_titleKey(e.descriptor));
    }
    final normalized = entries
        .map(
          (e) => adultTitles.contains(_titleKey(e.descriptor))
              ? e.copyWith(isAdult: true)
              : e,
        )
        .take(_maxEntries)
        .toList();

    final rev = (existingDirty?.revision ?? 0) + 1;
    _dirtyByPrefs[prefs] = _HistoryPersistDirtyState(
      revision: rev,
      pendingEntries: normalized,
      confirmedAdultTitleKeys: adultTitles,
    );

    final payload = jsonEncode(normalized.map((e) => e.toJson()).toList());
    try {
      final ok = await prefs.setString(_recentListKey, payload);
      if (ok) {
        final current = _dirtyByPrefs[prefs];
        if (current != null && current.revision == rev) {
          _dirtyByPrefs[prefs] = null;
        }
      } else {
        debugPrint(
          'Cadence: failed to persist $_recentListKey (returned false)',
        );
      }
    } on Object catch (error) {
      debugPrint(
        'Cadence: failed to persist $_recentListKey (${error.runtimeType})',
      );
    }
    return normalized;
  }
}

class _HistoryPersistDirtyState {
  final int revision;
  final List<SoloHistoryEntry> pendingEntries;
  final Set<String> confirmedAdultTitleKeys;

  const _HistoryPersistDirtyState({
    required this.revision,
    required this.pendingEntries,
    required this.confirmedAdultTitleKeys,
  });
}
