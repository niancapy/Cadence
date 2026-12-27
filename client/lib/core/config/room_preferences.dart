import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/room_preferences_store.dart';
export '../storage/room_preferences_store.dart';

class RoomPreferencesController extends ChangeNotifier {
  final RoomPreferencesStore _store;
  RoomPreferences _value = const RoomPreferences();
  int _updateSeq = 0;
  int _pendingUpdates = 0;
  bool _disposed = false;

  RoomPreferences get value => _value;

  RoomPreferencesController({SharedPreferences? preferences})
      : _store = RoomPreferencesStore(preferences: preferences);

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

  Future<void> update(RoomPreferences next) async {
    final seq = ++_updateSeq;
    _pendingUpdates++;
    final RoomPreferences saved;
    try {
      saved = await _store.save(next);
    } finally {
      _pendingUpdates--;
    }
    if (_disposed) return;
    if (seq == _updateSeq) {
      _value = saved;
      notifyListeners();
      return;
    }
    // Stale older receipt: never publish stale `saved`; once all overlapping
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

  Future<void> reset() => update(const RoomPreferences());
}
