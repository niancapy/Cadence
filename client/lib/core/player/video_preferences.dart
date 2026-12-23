import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/video_preferences_store.dart';
export '../storage/video_preferences_store.dart';

class VideoPreferencesController extends ChangeNotifier {
  final VideoPreferencesStore _store;
  VideoPreferences _value = const VideoPreferences();
  VideoPreferences get value => _value;

  VideoPreferencesController({SharedPreferences? preferences})
      : _store = VideoPreferencesStore(preferences: preferences);

  Future<void> load() async {
    _value = await _store.load();
    notifyListeners();
  }

  Future<void> update(VideoPreferences next) async {
    await _store.save(next);
    _value = next;
    notifyListeners();
  }

  Future<void> reset() => update(const VideoPreferences());
}
