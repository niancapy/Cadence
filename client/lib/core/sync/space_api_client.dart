import 'package:dio/dio.dart';

import '../comic/comic_models.dart';
import '../config/app_config.dart';
import '../protocol/ws_models.dart';
import 'space_credentials_store.dart';

/// The server already granted membership. Retry saving, never repeat the join.
class SpaceSaveException implements Exception {
  final SpaceCredentials credentials;
  final Object cause;

  const SpaceSaveException(this.credentials, this.cause);
}

/// REST client for creating or joining Private Duo Spaces (`DUO_PRIVATE`) and Party Rooms (`PARTY_ROOM`).
class SpaceApiClient {
  final Dio _dio;
  final SpaceCredentialsStore? credentialsStore;
  final bool supportsComics;

  SpaceApiClient({Dio? dio, this.credentialsStore, this.supportsComics = false})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
            ));

  Future<SpaceCredentials> createSpace({
    required String serverBaseUrl,
    required SessionMode mode,
    required String deviceId,
    required String nickname,
    String spaceName = '',
    String? name,
    String description = '',
    int maxMembers = 8,
    String? controlMode,
  }) async {
    final base = AppConfig.normalizeServerBaseUrl(serverBaseUrl);
    nickname = comicDisplayName(nickname);
    final title = roomText(name ?? spaceName, 40);
    final detail = roomText(description, 160);
    if (title == null || detail == null) {
      throw const FormatException('房间名称或描述无效');
    }
    if (mode == SessionMode.duoPrivate && controlMode == 'HOST_ONLY') {
      throw const FormatException('情侣房仅支持共同操作');
    }
    final resp = await _dio.post<Map<String, dynamic>>(
      '$base/api/v1/space/create',
      data: {
        'kind': mode.toSpaceKindString(),
        'device_id': deviceId,
        'nickname': nickname,
        'space_name': title,
        if (detail.isNotEmpty) 'description': detail,
        'max_members': mode == SessionMode.duoPrivate ? 2 : maxMembers,
        if (controlMode != null) 'control_mode': controlMode,
      },
    );
    final data = resp.data!;
    return _save(
        SpaceCredentials(
          serverBaseUrl: base,
          spaceId: data['space_id'] as String,
          spaceName: roomText(data['space_name'], 40) ?? title,
          description: roomText(data['description'], 160) ?? detail,
          ownerId: data['owner_id'] ?? data['host_device_id'] ?? deviceId,
          mode: SessionMode.fromSpaceKind(data['kind'] as String?),
          controlMode: data['control_mode'] as String? ?? 'CO_CONTROL',
          deviceId: deviceId,
          nickname: nickname,
          token: data['token'] as String,
          inviteCode: data['code'] as String?,
        ),
        data);
  }

  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    final base = AppConfig.normalizeServerBaseUrl(serverBaseUrl);
    nickname = comicDisplayName(nickname);
    final Response<Map<String, dynamic>> resp;
    try {
      resp = await _dio.post<Map<String, dynamic>>(
        '$base/api/v1/space/join',
        queryParameters: supportsComics ? {'comic': '1'} : null,
        data: {
          'code': code.trim(),
          'device_id': deviceId,
          'nickname': nickname,
        },
      );
    } on DioException catch (error) {
      final detail = error.response?.data;
      if (error.response?.statusCode == 400 &&
          detail is String &&
          detail.startsWith('COMIC_CAPABILITY_REQUIRED')) {
        throw StateError('该房间正在共读漫画，请升级客户端后再加入');
      }
      rethrow;
    }
    final data = resp.data!;
    final credentials = SpaceCredentials(
      serverBaseUrl: base,
      spaceId: data['space_id'] as String,
      spaceName: roomText(data['space_name'], 40) ?? '同步空间',
      description: roomText(data['description'], 160) ?? '',
      ownerId: data['owner_id'] ?? data['host_device_id'] ?? '',
      mode: SessionMode.fromSpaceKind(data['kind'] as String?),
      controlMode: data['control_mode'] as String? ?? 'CO_CONTROL',
      deviceId: deviceId,
      nickname: nickname,
      token: data['token'] as String,
      inviteCode: code.trim(),
    );
    return _save(credentials, data);
  }

  Map<String, String> _membership(SpaceCredentials credentials) => {
        'space_id': credentials.spaceId,
        'device_id': credentials.deviceId,
        'token': credentials.token,
      };

  bool _unavailable(DioException error) =>
      error.response?.statusCode == 404 ||
      error.response?.statusCode == 405 ||
      const {
        DioExceptionType.connectionError,
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout
      }.contains(error.type);

  Future<Map<String, RoomSummaryItem>> fetchSpaceSummaries({
    required String serverBaseUrl,
    required List<SpaceCredentials> spaces,
  }) =>
      fetchRoomSummaries(serverBaseUrl: serverBaseUrl, spaces: spaces);

  Future<Map<String, RoomSummaryItem>> fetchRoomSummaries({
    required String serverBaseUrl,
    required List<SpaceCredentials> spaces,
  }) async {
    final base = AppConfig.normalizeServerBaseUrl(serverBaseUrl);
    final results = <String, RoomSummaryItem>{};
    final local = spaces
        .where((space) =>
            AppConfig.normalizeServerBaseUrl(space.serverBaseUrl) == base)
        .toList();
    for (var i = 0; i < local.length; i += 32) {
      final batch = {
        for (final space in local.skip(i).take(32)) space.spaceId: space
      };
      try {
        final response = await _dio.post<Map<String, dynamic>>(
          '$base/api/v1/space/summaries',
          data: {'spaces': batch.values.map(_membership).toList()},
        );
        for (final item in response.data!['items'] as List) {
          final saved = batch[item['space_id']];
          if (saved != null) {
            results[saved.spaceId] =
                RoomSummaryItem.fromJson(base, saved, item);
          }
        }
      } on DioException catch (error) {
        if (_unavailable(error)) return {};
        rethrow;
      }
    }
    return results;
  }

  /// True only when the relay removed the membership, not just the socket.
  Future<bool> leaveSpace(SpaceCredentials credentials) async {
    final base = AppConfig.normalizeServerBaseUrl(credentials.serverBaseUrl);
    final response = await _dio.post<Object>(
      '$base/api/v1/space/leave',
      data: _membership(credentials),
    );
    if ((response.statusCode, response.data)
        case (200, {'ok': true, 'removed': final bool removed})) {
      return removed;
    }
    throw const FormatException('服务器未确认退出房间');
  }

  Future<SpaceCredentials> _save(
      SpaceCredentials credentials, Map<String, dynamic> response) async {
    final store = credentialsStore;
    if (store == null) return credentials;
    try {
      final media = parseLastMedia(response);
      await store.save(credentials,
          isLocked: response['is_locked'],
          memberCount: response['member_count'],
          maxMembers: response['max_members'],
          lastComic: media.comic,
          lastMedia: media.video,
          clearLastMedia: response['last_media'] == null);
    } on Exception catch (error) {
      throw SpaceSaveException(credentials, error);
    } on StateError catch (error) {
      throw SpaceSaveException(credentials, error);
    } on TypeError catch (error) {
      throw SpaceSaveException(credentials, error);
    }
    return credentials;
  }
}
