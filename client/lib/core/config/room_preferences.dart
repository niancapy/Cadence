import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/room_preferences_store.dart';
export '../storage/room_preferences_store.dart';

class RoomPreferencesController extends ChangeNotifier {
  final RoomPreferencesStore _store;
  RoomPreferences _value = const RoomPreferences();
  RoomPreferences get value => _value;

  RoomPreferencesController({SharedPreferences? preferences})
      : _store = RoomPreferencesStore(preferences: preferences);

  Future<void> load() async {
    _value = await _store.load();
    notifyListeners();
  }

  Future<void> update(RoomPreferences next) async {
    _value = await _store.save(next);
    notifyListeners();
  }

  Future<void> reset() => update(const RoomPreferences());
}
