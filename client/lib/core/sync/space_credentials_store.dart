import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../comic/comic_models.dart';
import '../config/app_config.dart';
import '../protocol/ws_models.dart';

class SavedSpace {
  final SpaceCredentials credentials;
  final int updatedAtMs;
  final SharedMediaDescriptor? lastMedia;
  final ComicMedia? lastComic;

  SavedSpace(this.credentials, this.updatedAtMs, this.lastMedia,
      {this.lastComic}) {
    final server = Uri.tryParse(credentials.serverBaseUrl);
    if (server == null ||
        !['http', 'https'].contains(server.scheme) ||
        server.host.isEmpty ||
        credentials.mode == SessionMode.solo ||
        credentials.spaceId.trim().isEmpty ||
        credentials.deviceId.trim().isEmpty ||
        credentials.token.isEmpty) {
      throw const FormatException('Invalid space credentials');
    }
    if (lastMedia != null && (!lastMedia!.hasLogicalIds || lastComic != null)) {
      throw const FormatException('Invalid saved media identifiers');
    }
  }

  bool _matchesServer(String serverBaseUrl) =>
      credentials.serverBaseUrl ==
      AppConfig.normalizeServerBaseUrl(serverBaseUrl);

  bool _matches(String serverBaseUrl, String spaceId) =>
      credentials.spaceId == spaceId && _matchesServer(serverBaseUrl);

  Map<String, dynamic> toJson() => {
        'serverBaseUrl':
            AppConfig.normalizeServerBaseUrl(credentials.serverBaseUrl),
        'spaceId': credentials.spaceId,
        'spaceName': credentials.spaceName,
        'deviceId': credentials.deviceId,
        'nickname': credentials.nickname,
        'token': credentials.token,
        'kind': credentials.mode.toSpaceKindString(),
        'controlMode': credentials.controlMode,
        'inviteCode': credentials.inviteCode,
        'updatedAtMs': updatedAtMs,
        'lastMedia': lastMedia?.toJson(),
        if (lastComic != null) 'lastComic': lastComic!.toJson(),
      };

  factory SavedSpace.fromJson(Map<String, dynamic> data) {
    final kind = data['kind'];
    if (kind != 'DUO_PRIVATE' && kind != 'PARTY_ROOM') {
      throw const FormatException('Unknown space kind');
    }
    final media = data['lastMedia'];
    return SavedSpace(
      SpaceCredentials(
        serverBaseUrl:
            AppConfig.normalizeServerBaseUrl(data['serverBaseUrl'] as String),
        spaceId: data['spaceId'] as String,
        spaceName: data['spaceName'] as String,
        deviceId: data['deviceId'] as String,
        nickname: data['nickname'] as String,
        token: data['token'] as String,
        mode: SessionMode.fromSpaceKind(kind as String),
        controlMode: data['controlMode'] as String? ?? 'CO_CONTROL',
        inviteCode: data['inviteCode'] as String?,
      ),
      data['updatedAtMs'] as int,
      media == null ? null : SharedMediaDescriptor.fromJson(media),
      lastComic: data['lastComic'] == null
          ? null
          : ComicMedia.fromJson(data['lastComic']),
    );
  }
}

class SpaceCredentialsStore {
  static const _key = 'cadence_space_credentials';
  final SharedPreferences? preferences;

  const SpaceCredentialsStore({this.preferences});

  Future<SharedPreferences> get _prefs async =>
      preferences ?? await SharedPreferences.getInstance();

  // Most recent first, including multiple updates in the same millisecond.
  List<SavedSpace> _read(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      // Older records can differ only by trailing slashes. Keep the newest.
      final seen = <(String, String)>{};
      return (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map(SavedSpace.fromJson)
          .where((s) =>
              seen.add((s.credentials.serverBaseUrl, s.credentials.spaceId)))
          .toList();
    } on FormatException {
      throw const FormatException('Invalid saved space data');
    } on TypeError {
      throw const FormatException('Invalid saved space fields');
    }
  }

  Future<void> _write(SharedPreferences prefs, List<SavedSpace> spaces) async {
    final ok = spaces.isEmpty
        ? await prefs.remove(_key)
        : await prefs.setString(_key, jsonEncode(spaces));
    if (!ok) throw StateError('Failed to persist space credentials');
  }

  Future<void> save(SpaceCredentials credentials,
      {SharedMediaDescriptor? lastMedia,
      ComicMedia? lastComic,
      bool clearLastMedia = false}) async {
    final prefs = await _prefs;
    final spaces = _read(prefs);
    final index = spaces.indexWhere(
        (s) => s._matches(credentials.serverBaseUrl, credentials.spaceId));
    if (index >= 0) {
      final previous = spaces.removeAt(index);
      if (!clearLastMedia && lastMedia == null && lastComic == null) {
        lastMedia = previous.lastMedia;
        lastComic = previous.lastComic;
      }
    }
    spaces.insert(
        0,
        SavedSpace(
            credentials, DateTime.now().millisecondsSinceEpoch, lastMedia,
            lastComic: lastComic));
    await _write(prefs, spaces);
  }

  Future<SavedSpace?> load(
          {required String serverBaseUrl, required String spaceId}) async =>
      _read(await _prefs)
          .where((s) => s._matches(serverBaseUrl, spaceId))
          .firstOrNull;

  Future<SavedSpace?> loadLatestDuo({String? serverBaseUrl}) async =>
      _latest(SessionMode.duoPrivate, serverBaseUrl);

  Future<SavedSpace?> loadLatestParty({String? serverBaseUrl}) =>
      _latest(SessionMode.partyRoom, serverBaseUrl);

  Future<SavedSpace?> _latest(SessionMode mode, String? serverBaseUrl) async =>
      _read(await _prefs)
          .where((s) =>
              s.credentials.mode == mode &&
              (serverBaseUrl == null || s._matchesServer(serverBaseUrl)))
          .firstOrNull;

  Future<void> delete(
      {required String serverBaseUrl, required String spaceId}) async {
    final prefs = await _prefs;
    final spaces = _read(prefs)
      ..removeWhere((s) => s._matches(serverBaseUrl, spaceId));
    await _write(prefs, spaces);
  }
}
