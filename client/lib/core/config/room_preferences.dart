import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/local_history_store.dart';
import '../storage/room_preferences_store.dart';
export '../storage/room_preferences_store.dart';

class RoomPreferencesController extends ChangeNotifier {
  final RoomPreferencesStore _store;
  RoomPreferences _value = const RoomPreferences();
  int _updateSeq = 0;
  int _pendingUpdates = 0;
  bool _hadOverlapInBatch = false;
  bool _disposed = false;
  SharedPreferences? _boundPrefs;

  RoomPreferences get value => _value;

  RoomPreferencesController({SharedPreferences? preferences})
      : _store = RoomPreferencesStore(preferences: preferences);

  static bool _sameValue(RoomPreferences a, RoomPreferences b) =>
      a.serverBaseUrl == b.serverBaseUrl &&
      a.nickname == b.nickname &&
      a.duoIntimateEffectsEnabled == b.duoIntimateEffectsEnabled;

  void _bindCoord(SharedPreferences prefs) {
    if (identical(_boundPrefs, prefs)) return;
    final prev = _boundPrefs;
    if (prev != null) {
      SharedPrefsSyncCoord.forPrefs(prev).removePostSyncListener(_onPostSync);
    }
    _boundPrefs = prefs;
    SharedPrefsSyncCoord.forPrefs(prefs).addPostSyncListener(_onPostSync);
  }

  void _onPostSync() {
    if (_disposed || _pendingUpdates > 0) return;
    final prefs = _boundPrefs;
    if (prefs == null) return;
    try {
      final synced = _store.readSyncedFromPrefs(prefs);
      if (!_sameValue(_value, synced)) {
        _value = synced;
        notifyListeners();
      }
    } on FormatException {
      // Keep current in-memory value if storage is corrupt.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final prev = _boundPrefs;
    if (prev != null) {
      SharedPrefsSyncCoord.forPrefs(prev).removePostSyncListener(_onPostSync);
      _boundPrefs = null;
    }
    super.dispose();
  }

  Future<void> load() async {
    final prefs = _store.preferences ?? await SharedPreferences.getInstance();
    if (!_disposed) {
      _bindCoord(prefs);
    }
    final loaded = await _store.load();
    if (_disposed) return;
    _value = loaded;
    notifyListeners();
  }

  Future<void> update(RoomPreferences next) async {
    final seq = ++_updateSeq;
    if (_pendingUpdates > 0) {
      _hadOverlapInBatch = true;
    }
    _pendingUpdates++;
    var succeeded = false;
    var drainedAfterOverlap = false;
    late final RoomPreferences saved;
    try {
      final prefs = _store.preferences ?? await SharedPreferences.getInstance();
      if (!_disposed) {
        _bindCoord(prefs);
      }
      saved = await _store.save(next);
      succeeded = true;
    } finally {
      _pendingUpdates--;
      final drained = _pendingUpdates == 0;
      if (drained) {
        drainedAfterOverlap = _hadOverlapInBatch;
        _hadOverlapInBatch = false;
      }
      if (!succeeded && drained && drainedAfterOverlap && !_disposed) {
        final seqAtLoad = _updateSeq;
        try {
          final converged = await _store.load();
          if (!_disposed &&
              _pendingUpdates == 0 &&
              _updateSeq == seqAtLoad &&
              !_sameValue(_value, converged)) {
            _value = converged;
            notifyListeners();
          }
        } on Object {
          // Preserve original save error.
        }
      }
    }
    if (_disposed) return;
    if (drainedAfterOverlap && _pendingUpdates == 0) {
      final seqAtLoad = _updateSeq;
      final converged = await _store.load();
      if (!_disposed && _pendingUpdates == 0 && _updateSeq == seqAtLoad) {
        _value = converged;
        notifyListeners();
      }
      return;
    }
    if (seq == _updateSeq) {
      _value = saved;
      notifyListeners();
    }
  }

  Future<void> reset() => update(const RoomPreferences());
}
