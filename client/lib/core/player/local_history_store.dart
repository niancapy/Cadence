import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';

class LocalHistoryStore {
  const LocalHistoryStore();

  static const _key = 'cadence_solo_last_media';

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

  Future<void> save(SharedMediaDescriptor media) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, jsonEncode(media.toJson()))) {
      throw StateError('Failed to save local progress');
    }
  }
}
