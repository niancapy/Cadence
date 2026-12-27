import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../player/local_history_store.dart';

class RoomPreferences {
  final String serverBaseUrl;
  final String nickname;
  final bool duoIntimateEffectsEnabled;

  const RoomPreferences({
    this.serverBaseUrl = AppConfig.defaultServerUrl,
    this.nickname = '念念',
    this.duoIntimateEffectsEnabled = true,
  });

  RoomPreferences copyWith({
    String? serverBaseUrl,
    String? nickname,
    bool? duoIntimateEffectsEnabled,
  }) =>
      RoomPreferences(
        serverBaseUrl: serverBaseUrl ?? this.serverBaseUrl,
        nickname: nickname ?? this.nickname,
        duoIntimateEffectsEnabled:
            duoIntimateEffectsEnabled ?? this.duoIntimateEffectsEnabled,
      );

  static String? validateServerUrl(String raw) {
    final address = raw.trim();
    if (RegExp(r'\s').hasMatch(address)) {
      return '服务器地址不能包含空格，请输入以 http:// 或 https:// 开头的有效地址';
    }
    const invalid = '请输入有效的 HTTP(S) 中转服务器地址';
    final Uri uri;
    try {
      uri = Uri.parse(address);
    } on RangeError {
      // An overfull compressed IPv6 host can overflow Dart's address buffer.
      return invalid;
    } on FormatException {
      return invalid;
    }
    if (address.isNotEmpty &&
        (!['http', 'https'].contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.hasQuery ||
            uri.hasFragment ||
            uri.port > 65535)) {
      return invalid;
    }
    return null;
  }

  RoomPreferences _normalized() {
    final address = serverBaseUrl.trim();
    final error = validateServerUrl(address);
    if (error != null) throw FormatException(error);
    return copyWith(
      serverBaseUrl: AppConfig.normalizeServerBaseUrl(address),
      nickname: nickname.trim().isEmpty ? '念念' : nickname.trim(),
    );
  }
}

class RoomPreferencesStore {
  static const _server = 'cadence_sync_server_url_v1';
  static const _nickname = 'cadence_sync_nickname_v1';
  static const _effects = 'cadence_duo_intimate_effects_v1';
  final SharedPreferences? preferences;
  const RoomPreferencesStore({this.preferences});

  ({String? server, String? nickname, bool? effects}) _readEffectiveRaw(
    SharedPreferences prefs,
    SharedPrefsSyncCoord coord, {
    required bool preferAuthoritative,
  }) {
    if (coord.roomPrefsInFlight.hasNewerInFlight) {
      final latest = coord.roomPrefsInFlight.latestInFlight;
      return (
        server: latest.server,
        nickname: latest.nickname,
        effects: latest.effects,
      );
    }
    if ((preferAuthoritative || coord.roomPrefsInFlight.hasInFlight) &&
        coord.hasConfirmedRoomPrefs) {
      return (
        server: coord.lastConfirmedRoomServer,
        nickname: coord.lastConfirmedRoomNickname,
        effects: coord.lastConfirmedRoomEffects,
      );
    }
    return (
      server: prefs.getString(_server),
      nickname: prefs.getString(_nickname),
      effects: prefs.getBool(_effects),
    );
  }

  /// Synchronously decodes the current effective [RoomPreferences] from
  /// [prefs] and its [SharedPrefsSyncCoord] without issuing any platform I/O.
  RoomPreferences readSyncedFromPrefs(SharedPreferences prefs) {
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final raw = _readEffectiveRaw(
      prefs,
      coord,
      preferAuthoritative: coord.cacheDriftedByExhaustedReload ||
          coord.needsPostWriteCacheSync ||
          coord.activeStaleReloadRetries > 0 ||
          coord.activeRoomPrefsFailureRecoveries > 0,
    );
    return RoomPreferences(
      serverBaseUrl: raw.server ?? AppConfig.defaultServerUrl,
      nickname: raw.nickname ?? '念念',
      duoIntimateEffectsEnabled: raw.effects ?? true,
    )._normalized();
  }

  Future<RoomPreferences> load() async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final needsCacheSync =
        coord.cacheDriftedByExhaustedReload || coord.needsPostWriteCacheSync;
    var preferAuthoritative = needsCacheSync ||
        coord.activeStaleReloadRetries > 0 ||
        coord.activeRoomPrefsFailureRecoveries > 0;
    if (needsCacheSync &&
        coord.activeInFlightWrites == 0 &&
        coord.activeStaleReloadRetries == 0 &&
        coord.activeRoomPrefsFailureRecoveries == 0) {
      final outcome = await coord.syncWithBackend(prefs);
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final raw = _readEffectiveRaw(
      prefs,
      coord,
      preferAuthoritative: preferAuthoritative,
    );
    if (!preferAuthoritative && !coord.roomPrefsInFlight.hasInFlight) {
      coord.hasConfirmedRoomPrefs = true;
      coord.lastConfirmedRoomServer = raw.server;
      coord.lastConfirmedRoomNickname = raw.nickname;
      coord.lastConfirmedRoomEffects = raw.effects;
    }
    return RoomPreferences(
      serverBaseUrl: raw.server ?? AppConfig.defaultServerUrl,
      nickname: raw.nickname ?? '念念',
      duoIntimateEffectsEnabled: raw.effects ?? true,
    )._normalized();
  }

  Future<RoomPreferences> save(RoomPreferences next) async {
    final value = next._normalized();
    final prefs = preferences ?? await SharedPreferences.getInstance();
    final coord = SharedPrefsSyncCoord.forPrefs(prefs);
    final needsCacheSync =
        coord.cacheDriftedByExhaustedReload || coord.needsPostWriteCacheSync;
    var preferAuthoritative = needsCacheSync ||
        coord.activeStaleReloadRetries > 0 ||
        coord.activeRoomPrefsFailureRecoveries > 0;
    if (needsCacheSync &&
        coord.activeInFlightWrites == 0 &&
        coord.activeStaleReloadRetries == 0 &&
        coord.activeRoomPrefsFailureRecoveries == 0) {
      final outcome = await coord.syncWithBackend(prefs);
      preferAuthoritative = outcome == BackendSyncOutcome.deferredToInFlight;
    }
    final baseline = _readEffectiveRaw(
      prefs,
      coord,
      preferAuthoritative: preferAuthoritative,
    );
    if (!coord.hasConfirmedRoomPrefs &&
        !preferAuthoritative &&
        !coord.roomPrefsInFlight.hasInFlight) {
      coord.hasConfirmedRoomPrefs = true;
      coord.lastConfirmedRoomServer = baseline.server;
      coord.lastConfirmedRoomNickname = baseline.nickname;
      coord.lastConfirmedRoomEffects = baseline.effects;
    }
    final writeServer = baseline.server != value.serverBaseUrl ||
        prefs.getString(_server) != value.serverBaseUrl;
    final writeNickname = baseline.nickname != value.nickname ||
        prefs.getString(_nickname) != value.nickname;
    final writeEffects = baseline.effects != value.duoIntimateEffectsEnabled ||
        prefs.getBool(_effects) != value.duoIntimateEffectsEnabled;
    if (!writeServer && !writeNickname && !writeEffects) {
      return value;
    }
    final token = coord.roomPrefsInFlight.begin((
      server: value.serverBaseUrl,
      nickname: value.nickname,
      effects: value.duoIntimateEffectsEnabled,
    ));
    coord.beginOtherStoreWrite();
    var saved = false;
    var needsCacheHeal = false;
    var needsOverlapHeal = false;
    try {
      final writes = await Future.wait([
        if (writeServer) prefs.setString(_server, value.serverBaseUrl),
        if (writeNickname) prefs.setString(_nickname, value.nickname),
        if (writeEffects)
          prefs.setBool(_effects, value.duoIntimateEffectsEnabled),
      ]);
      saved = !writes.contains(false);
      if (!saved) throw StateError('房间偏好保存失败');
      if (coord.roomPrefsInFlight.markCommitted(token)) {
        coord.hasConfirmedRoomPrefs = true;
        coord.lastConfirmedRoomServer = value.serverBaseUrl;
        coord.lastConfirmedRoomNickname = value.nickname;
        coord.lastConfirmedRoomEffects = value.duoIntimateEffectsEnabled;
      }
    } finally {
      needsOverlapHeal = coord.roomPrefsInFlight.end(token, committed: saved);
      needsCacheHeal = coord.endOtherStoreWrite(committed: saved);
      if (needsOverlapHeal && coord.activeInFlightWrites > 0) {
        coord.needsPostWriteCacheSync = true;
      }
      if (!saved) {
        await coord.reloadAfterKeyFailure(prefs, isRoomPrefs: true);
      }
    }
    if ((needsCacheHeal ||
            (needsOverlapHeal && coord.activeInFlightWrites == 0)) &&
        await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
      await coord.syncWithBackend(prefs);
    }
    return value;
  }
}
