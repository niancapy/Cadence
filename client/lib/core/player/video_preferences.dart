import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/video_preferences_store.dart';
export '../storage/video_preferences_store.dart';

class VideoPreferencesController extends ChangeNotifier {
  final VideoPreferencesStore _store;
  VideoPreferences _value = const VideoPreferences();
  int _updateSeq = 0;
  int _pendingUpdates = 0;
  bool _disposed = false;

  VideoPreferences get value => _value;

  VideoPreferencesController({SharedPreferences? preferences})
      : _store = VideoPreferencesStore(preferences: preferences);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loaded = await _store.load();
    if (_disposed) return;
    _value = loaded;
    notifyListeners();
  }

  Future<void> update(VideoPreferences next) async {
    final seq = ++_updateSeq;
    _pendingUpdates++;
    try {
      await _store.save(next);
    } finally {
      _pendingUpdates--;
    }
    if (_disposed) return;
    if (seq == _updateSeq) {
      _value = next;
      notifyListeners();
      return;
    }
    // Stale older receipt: never publish stale `next`; once all overlapping
    // updates settle, converge `_value` from the authoritative store baseline.
    if (_pendingUpdates == 0) {
      final seqAtLoad = _updateSeq;
      final converged = await _store.load();
      if (!_disposed && _pendingUpdates == 0 && _updateSeq == seqAtLoad) {
        _value = converged;
        notifyListeners();
      }
    }
  }

  Future<void> reset() => update(const VideoPreferences());
}
