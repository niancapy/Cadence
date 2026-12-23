import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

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

  Future<RoomPreferences> load() async {
    final prefs = preferences ?? await SharedPreferences.getInstance();
    return RoomPreferences(
      serverBaseUrl: prefs.getString(_server) ?? AppConfig.defaultServerUrl,
      nickname: prefs.getString(_nickname) ?? '念念',
      duoIntimateEffectsEnabled: prefs.getBool(_effects) ?? true,
    )._normalized();
  }

  Future<RoomPreferences> save(RoomPreferences next) async {
    final value = next._normalized();
    final prefs = preferences ?? await SharedPreferences.getInstance();
    var saved = false;
    try {
      final writes = await Future.wait([
        if (prefs.getString(_server) != value.serverBaseUrl)
          prefs.setString(_server, value.serverBaseUrl),
        if (prefs.getString(_nickname) != value.nickname)
          prefs.setString(_nickname, value.nickname),
        if (prefs.getBool(_effects) != value.duoIntimateEffectsEnabled)
          prefs.setBool(_effects, value.duoIntimateEffectsEnabled),
      ]);
      saved = !writes.contains(false);
      if (!saved) throw StateError('房间偏好保存失败');
      return value;
    } finally {
      if (!saved) await prefs.reload();
    }
  }
}
