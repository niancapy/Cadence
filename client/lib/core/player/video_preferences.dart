import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/video_preferences_store.dart';
import 'local_history_store.dart';
export '../storage/video_preferences_store.dart';

class VideoPreferencesController extends ChangeNotifier {
  final VideoPreferencesStore _store;
  VideoPreferences _value = const VideoPreferences();
  int _updateSeq = 0;
  int _pendingUpdates = 0;
  bool _hadOverlapInBatch = false;
  bool _disposed = false;
  SharedPreferences? _boundPrefs;

  VideoPreferences get value => _value;

  VideoPreferencesController({SharedPreferences? preferences})
      : _store = VideoPreferencesStore(preferences: preferences);

  static bool _sameValue(VideoPreferences a, VideoPreferences b) =>
      a.defaultSpeed == b.defaultSpeed &&
      a.autoPlayNextEpisode == b.autoPlayNextEpisode &&
      a.rememberSoloProgress == b.rememberSoloProgress &&
      a.seekStepSeconds == b.seekStepSeconds &&
      a.autoHideHud == b.autoHideHud &&
      a.bufferProfile == b.bufferProfile &&
      a.preloadNextEpisode == b.preloadNextEpisode;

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

  Future<void> update(VideoPreferences next) async {
    final seq = ++_updateSeq;
    if (_pendingUpdates > 0) {
      _hadOverlapInBatch = true;
    }
    _pendingUpdates++;
    var succeeded = false;
    var drainedAfterOverlap = false;
    try {
      final prefs = _store.preferences ?? await SharedPreferences.getInstance();
      if (!_disposed) {
        _bindCoord(prefs);
      }
      await _store.save(next);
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
      _value = next;
      notifyListeners();
    }
  }

  Future<void> reset() => update(const VideoPreferences());
}
