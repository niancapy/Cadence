import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';

class LocalHistoryStore {
  const LocalHistoryStore();

  static const _key = 'cadence_solo_last_media';
  static const _adultKey = 'cadence_solo_last_media_adult';
  static const _recentListKey = 'cadence_solo_recent_history_v1';

  Future<SharedMediaDescriptor?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return SharedMediaDescriptor.fromJson(
          jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      debugPrint('Cadence: invalid JSON in local playback history');
    } on TypeError {
      debugPrint('Cadence: invalid fields in local playback history');
    }
    return null;
  }

  static Future<bool> isLastMediaMarkedAdultFor(
    SharedMediaDescriptor media,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_adultKey) != true) return false;
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return false;
    try {
      final stored = SharedMediaDescriptor.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      return stored.sameTitle(media);
    } on Object {
      return false;
    }
  }

  /// Saves [media] alongside its monotonic adult marker so subsequent
  /// safe-version reloads cannot auto-seek to restricted progress while
  /// `showNsfw == false`.
  static Future<void> saveWithAdult(
    SharedMediaDescriptor media, {
    required bool isAdult,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await const LocalHistoryStore().load();
    final existingAdult = prefs.getBool(_adultKey) == true;
    final sameTitleAdult =
        existing != null && existing.sameTitle(media) && existingAdult;
    final resolvedAdult = isAdult ||
        sameTitleAdult ||
        await isMarkedAdultInRecentHistory(media);
    if (!await prefs.setString(_key, jsonEncode(media.toJson()))) {
      throw StateError('Failed to save local progress');
    }
    if (resolvedAdult) {
      await prefs.setBool(_adultKey, true);
    } else {
      await prefs.remove(_adultKey);
    }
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
