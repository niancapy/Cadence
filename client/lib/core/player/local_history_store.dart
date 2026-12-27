import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';

class LocalHistoryStore {
  const LocalHistoryStore();

  static const _key = 'cadence_solo_last_media';
  static const _legacyAdultKey = 'cadence_solo_last_media_adult';
  static const _recentListKey = 'cadence_solo_recent_history_v1';
  static final Expando<_LastMediaState> _stateByPrefs =
      Expando<_LastMediaState>('cadence_solo_last_media_state');

  static _LastMediaState _stateFor(SharedPreferences prefs) {
    var state = _stateByPrefs[prefs];
    if (state == null) {
      state = _LastMediaState();
      _stateByPrefs[prefs] = state;
    }
    return state;
  }

  Future<SharedMediaDescriptor?> load() async => (await loadRecord())?.media;

  /// Atomically reads both the latest media descriptor and its co-located
  /// `is_adult` rating from the single `cadence_solo_last_media` JSON record.
  ///
  /// When a late-returning `prefs.reload()` snapshot or external clear causes
  /// the in-memory cache to diverge from this instance's last confirmed write,
  /// verifies against the real platform backend via `prefs.reload()` (after
  /// singleton identity check) before decoding so stale cached values can
  /// never overwrite newer confirmed progress while explicit clears stay empty.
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
    final state = _stateByPrefs[prefs];
    var raw = prefs.getString(_key);
    if (state != null &&
        state.hasConfirmed &&
        raw != state.lastConfirmedEncoded) {
      final active = await SharedPreferences.getInstance();
      if (identical(active, prefs)) {
        await prefs.reload();
        raw = prefs.getString(_key);
        if (raw == null || raw.isEmpty) {
          state.hasConfirmed = false;
          state.lastConfirmedEncoded = null;
        } else {
          state.hasConfirmed = true;
          state.lastConfirmedEncoded = raw;
        }
      }
    }
    if (raw == null || raw.isEmpty) return null;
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

  /// Atomically writes [media] and its co-located `is_adult` boolean in ONE
  /// single `SharedPreferences.setString` operation on `cadence_solo_last_media`.
  ///
  /// Never writes or removes a second preference key, eliminating split-write
  /// failures and cross-title contamination by construction.
  static Future<void> saveWithAdult(
    SharedMediaDescriptor media, {
    required bool isAdult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await loadRecord();
    final sameTitleAdult = existing != null &&
        existing.media.sameTitle(media) &&
        existing.isAdult;
    final resolvedAdult = isAdult ||
        sameTitleAdult ||
        await isMarkedAdultInRecentHistory(media);
    final payload = <String, dynamic>{
      ...media.toJson(),
      'is_adult': resolvedAdult,
    };
    final encoded = jsonEncode(payload);
    if (!await prefs.setString(_key, encoded)) {
      throw StateError('Failed to save local progress');
    }
    final state = _stateFor(prefs);
    state.hasConfirmed = true;
    state.lastConfirmedEncoded = encoded;
  }

  /// Returns true when any persisted entry in `cadence_solo_recent_history_v1`
  /// for the same logical title (`repoUrl`, `pluginId`, `mediaId`) is marked
  /// `is_adult: true`.
  static Future<bool> isMarkedAdultInRecentHistory(
    SharedMediaDescriptor media,
  ) async {
    final prefs = await SharedPreferences.getInstance();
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

  Future<void> save(SharedMediaDescriptor media) =>
      saveWithAdult(media, isAdult: false);
}

class _LastMediaState {
  bool hasConfirmed = false;
  String? lastConfirmedEncoded;
}
