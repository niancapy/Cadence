import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../player/local_history_store.dart';
import '../player/video_buffer_config.dart';
export '../player/video_buffer_config.dart' show VideoBufferProfile;

class VideoPreferences {
  static const List<double> supportedSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static const List<int> supportedSeekSteps = [5, 10, 15, 30];

  final double defaultSpeed;
  final bool autoPlayNextEpisode;
  final bool rememberSoloProgress;
  final int seekStepSeconds;
  final bool autoHideHud;
  final VideoBufferProfile bufferProfile;
  final bool preloadNextEpisode;

  const VideoPreferences({
    this.defaultSpeed = 1.0,
    this.autoPlayNextEpisode = true,
    this.rememberSoloProgress = true,
    this.seekStepSeconds = 10,
    this.autoHideHud = true,
    this.bufferProfile = VideoBufferProfile.standard,
    this.preloadNextEpisode = true,
  });

  VideoPreferences copyWith({
    double? defaultSpeed,
    bool? autoPlayNextEpisode,
    bool? rememberSoloProgress,
    int? seekStepSeconds,
    bool? autoHideHud,
    VideoBufferProfile? bufferProfile,
    bool? preloadNextEpisode,
  }) =>
      VideoPreferences(
        defaultSpeed: defaultSpeed ?? this.defaultSpeed,
        autoPlayNextEpisode: autoPlayNextEpisode ?? this.autoPlayNextEpisode,
        rememberSoloProgress: rememberSoloProgress ?? this.rememberSoloProgress,
        seekStepSeconds: seekStepSeconds ?? this.seekStepSeconds,
        autoHideHud: autoHideHud ?? this.autoHideHud,
        bufferProfile: bufferProfile ?? this.bufferProfile,
        preloadNextEpisode: preloadNextEpisode ?? this.preloadNextEpisode,
      );

  void _validate() {
    if (!supportedSpeeds.contains(defaultSpeed) ||
        !supportedSeekSteps.contains(seekStepSeconds)) {
      throw const FormatException('无效的播放倍速或快进步长');
    }
  }
}

class VideoPreferencesStore {
  static const _key = 'cadence_video_preferences_v1';
  final SharedPreferences? preferences;
  const VideoPreferencesStore({this.preferences});

  VideoPreferences _decodeRaw(String? raw) {
    if (raw == null) return const VideoPreferences();
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return VideoPreferences(
        defaultSpeed: (data['default_speed'] as num?)?.toDouble() ?? 1.0,
        autoPlayNextEpisode: data['auto_play_next_episode'] as bool? ?? true,
        rememberSoloProgress: data['remember_solo_progress'] as bool? ?? true,
        seekStepSeconds: data['seek_step_seconds'] as int? ?? 10,
        autoHideHud: data['auto_hide_hud'] as bool? ?? true,
        bufferProfile:
            VideoBufferProfile.fromStorageValue(data['buffer_profile']),
        preloadNextEpisode: data['preload_next_episode'] as bool? ?? true,
      ).._validate();
    } on TypeError {
      throw const FormatException('视频偏好数据损坏');
    }
  }

  /// Synchronously decodes the current effective [VideoPreferences] from
  /// [prefs] and its [SharedPrefsSyncCoord] without issuing any platform I/O.
  VideoPreferences readSyncedFromPrefs(SharedPreferences prefs) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final preferAuthoritative = coord.cacheDriftedByExhaustedReload ||
        coord.needsPostWriteCacheSync ||
        coord.activeStaleReloadRetries > 0 ||
        coord.activeVideoPrefsFailureRecoveries > 0;
    final String? raw;
    if (coord.videoPrefsInFlight.hasNewerInFlight) {
      raw = coord.videoPrefsInFlight.latestInFlight;
    } else if ((preferAuthoritative || coord.videoPrefsInFlight.hasInFlight) &&
        coord.hasConfirmedVideoPrefs) {
      raw = coord.lastConfirmedVideoPrefsRaw;
    } else {
      raw = prefs.getString(_key);
    }
    return _decodeRaw(raw);
  }

  Future<VideoPreferences> load() async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final needsCacheSync =
        coord.cacheDriftedByExhaustedReload || coord.needsPostWriteCacheSync;
    var preferAuthoritative = needsCacheSync ||
        coord.activeStaleReloadRetries > 0 ||
        coord.activeVideoPrefsFailureRecoveries > 0;
    if (needsCacheSync &&
        coord.activeInFlightWrites == 0 &&
        coord.activeStaleReloadRetries == 0 &&
        coord.activeVideoPrefsFailureRecoveries == 0) {
      final outcome = await coord.syncWithBackend(prefs);
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final String? raw;
    if (coord.videoPrefsInFlight.hasNewerInFlight) {
      raw = coord.videoPrefsInFlight.latestInFlight;
    } else if ((preferAuthoritative || coord.videoPrefsInFlight.hasInFlight) &&
        coord.hasConfirmedVideoPrefs) {
      raw = coord.lastConfirmedVideoPrefsRaw;
    } else {
      raw = prefs.getString(_key);
    }
    if (!preferAuthoritative && !coord.videoPrefsInFlight.hasInFlight) {
      if (raw != null && raw.isNotEmpty) {
        coord.hasConfirmedVideoPrefs = true;
        coord.videoPrefsHadNonNull = true;
        coord.lastConfirmedVideoPrefsRaw = raw;
      } else if (!coord.hasConfirmedVideoPrefs) {
        coord.hasConfirmedVideoPrefs = true;
        coord.lastConfirmedVideoPrefsRaw = null;
      }
    }
    return _decodeRaw(raw);
  }

  Future<void> save(VideoPreferences value) async {
    value._validate();
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    if (!coord.hasConfirmedVideoPrefs) {
      final preRaw = prefs.getString(_key);
      coord.hasConfirmedVideoPrefs = true;
      coord.lastConfirmedVideoPrefsRaw = preRaw;
      if (preRaw != null && preRaw.isNotEmpty) {
        coord.videoPrefsHadNonNull = true;
      }
    }
    final data = jsonEncode({
      'default_speed': value.defaultSpeed,
      'auto_play_next_episode': value.autoPlayNextEpisode,
      'remember_solo_progress': value.rememberSoloProgress,
      'seek_step_seconds': value.seekStepSeconds,
      'auto_hide_hud': value.autoHideHud,
      'buffer_profile': value.bufferProfile.storageValue,
      'preload_next_episode': value.preloadNextEpisode,
    });
    final token = coord.videoPrefsInFlight.begin(data);
    coord.beginOtherStoreWrite();
    var saved = false;
    var needsCacheHeal = false;
    var needsOverlapHeal = false;
    try {
      saved = await prefs.setString(_key, data);
      if (!saved) throw StateError('视频偏好保存失败');
      if (coord.videoPrefsInFlight.markCommitted(token)) {
        coord.hasConfirmedVideoPrefs = true;
        coord.videoPrefsHadNonNull = true;
        coord.lastConfirmedVideoPrefsRaw = data;
      }
    } finally {
      needsOverlapHeal = coord.videoPrefsInFlight.end(token, committed: saved);
      needsCacheHeal = coord.endOtherStoreWrite(committed: saved);
      if (needsOverlapHeal && coord.activeInFlightWrites > 0) {
        coord.needsPostWriteCacheSync = true;
      }
      if (!saved) {
        await coord.reloadAfterKeyFailure(prefs, isVideoPrefs: true);
      }
    }
    if ((needsCacheHeal ||
            (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
        await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
      await coord.syncWithBackend(prefs);
    }
  }
}
