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
  final bool isLocked;
  final int memberCount;
  final int maxMembers;
  final String presenterId;
  final String presenterNickname;
  final int onlineCount;

  SavedSpace(this.credentials, this.updatedAtMs, this.lastMedia,
      {this.lastComic,
      this.isLocked = false,
      this.memberCount = 1,
      int? maxMembers,
      this.presenterId = '',
      this.presenterNickname = '',
      this.onlineCount = 0})
      : maxMembers =
            maxMembers ?? (credentials.mode == SessionMode.duoPrivate ? 2 : 8) {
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
        'description': credentials.description,
        'ownerId': credentials.ownerId,
        'isLocked': isLocked,
        'memberCount': memberCount,
        'maxMembers': maxMembers,
        'presenterId': presenterId,
        'presenterNickname': presenterNickname,
        'onlineCount': onlineCount,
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
        spaceName: roomText(storedDisplayText(data['spaceName']), 40) ?? '',
        description:
            roomText(storedDisplayText(data['description'] ?? ''), 160) ?? '',
        ownerId: data['ownerId'] as String? ?? '',
        deviceId: data['deviceId'] as String,
        nickname: data['nickname'] as String,
        token: data['token'] as String,
        mode: SessionMode.fromSpaceKind(kind as String),
        controlMode: data['controlMode'] as String? ?? 'CO_CONTROL',
        inviteCode: data['inviteCode'] as String?,
      ),
      data['updatedAtMs'] as int,
      media == null ? null : SharedMediaDescriptor.fromJson(media),
      isLocked: data['isLocked'] as bool? ?? false,
      memberCount: data['memberCount'] as int? ?? 1,
      maxMembers: data['maxMembers'] as int?,
      presenterId: data['presenterId'] as String? ?? '',
      presenterNickname: storedDisplayText(data['presenterNickname'] ?? ''),
      onlineCount: data['onlineCount'] as int? ?? 0,
      lastComic: data['lastComic'] == null
          ? null
          : ComicMedia.fromStorage(data['lastComic']),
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
      final records = (jsonDecode(raw) as List)
          .cast<Map<String, dynamic>>()
          .map(SavedSpace.fromJson)
          .indexed
          .toList()
        ..sort((a, b) {
          final order = b.$2.updatedAtMs.compareTo(a.$2.updatedAtMs);
          return order != 0 ? order : a.$1.compareTo(b.$1);
        });
      return records
          .map((entry) => entry.$2)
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
      bool? isLocked,
      int? memberCount,
      int? maxMembers,
      bool clearLastMedia = false}) async {
    final prefs = await _prefs;
    final spaces = _read(prefs);
    final index = spaces.indexWhere(
        (s) => s._matches(credentials.serverBaseUrl, credentials.spaceId));
    final previous = index < 0 ? null : spaces.removeAt(index);
    final keepMedia = !clearLastMedia && lastMedia == null && lastComic == null;
    spaces.insert(
        0,
        SavedSpace(
          credentials,
          DateTime.now().millisecondsSinceEpoch,
          keepMedia ? previous?.lastMedia : lastMedia,
          lastComic: keepMedia ? previous?.lastComic : lastComic,
          isLocked: isLocked ?? previous?.isLocked ?? false,
          memberCount: memberCount ?? previous?.memberCount ?? 1,
          maxMembers: maxMembers ?? previous?.maxMembers,
          presenterId: previous?.presenterId ?? '',
          presenterNickname: previous?.presenterNickname ?? '',
          onlineCount: previous?.onlineCount ?? 0,
        ));
    await _write(prefs, spaces);
  }

  Future<void> updateMetadata({
    required String serverBaseUrl,
    required String spaceId,
    bool touchActivity = true,
    String? spaceName,
    String? description,
    String? controlMode,
    bool? isLocked,
    String? ownerId,
    String? presenterId,
    String? presenterNickname,
    int? memberCount,
    int? maxMembers,
    int? onlineCount,
    SharedMediaDescriptor? lastMedia,
    ComicMedia? lastComic,
    bool clearLastMedia = false,
  }) async {
    final prefs = await _prefs;
    final spaces = _read(prefs);
    final index = spaces.indexWhere((s) => s._matches(serverBaseUrl, spaceId));
    if (index < 0) return;
    final previous = spaces.removeAt(index);
    final keepMedia = !clearLastMedia && lastMedia == null && lastComic == null;
    spaces.insert(
        touchActivity ? 0 : index,
        SavedSpace(
          previous.credentials.copyWith(
              spaceName: spaceName,
              description: description,
              controlMode: controlMode,
              ownerId: ownerId),
          touchActivity
              ? DateTime.now().millisecondsSinceEpoch
              : previous.updatedAtMs,
          keepMedia ? previous.lastMedia : lastMedia,
          lastComic: keepMedia ? previous.lastComic : lastComic,
          isLocked: isLocked ?? previous.isLocked,
          memberCount: memberCount ?? previous.memberCount,
          maxMembers: maxMembers ?? previous.maxMembers,
          presenterId: presenterId ?? previous.presenterId,
          presenterNickname: presenterNickname ??
              (presenterId == null || presenterId == previous.presenterId
                  ? previous.presenterNickname
                  : ''),
          onlineCount: onlineCount ?? previous.onlineCount,
        ));
    await _write(prefs, spaces);
  }

  Future<List<SavedSpace>> listAll(
          {String? serverBaseUrl, SessionMode? mode}) async =>
      _read(await _prefs)
          .where((space) =>
              (mode == null || space.credentials.mode == mode) &&
              (serverBaseUrl == null || space._matchesServer(serverBaseUrl)))
          .toList();

  Future<List<SavedSpace>> listSavedSpaces(
          {String? serverBaseUrl, SessionMode? mode}) =>
      listAll(serverBaseUrl: serverBaseUrl, mode: mode);

  Future<void> clearAll() async => _write(await _prefs, []);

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
      (await listAll(mode: mode, serverBaseUrl: serverBaseUrl)).firstOrNull;

  Future<void> delete(
      {required String serverBaseUrl, required String spaceId}) async {
    final prefs = await _prefs;
    final spaces = _read(prefs)
      ..removeWhere((s) => s._matches(serverBaseUrl, spaceId));
    await _write(prefs, spaces);
  }
}
