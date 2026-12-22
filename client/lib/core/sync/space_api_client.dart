import 'package:dio/dio.dart';

import '../protocol/ws_models.dart';

/// REST client for creating or joining Private Duo Spaces (`DUO_PRIVATE`) and Party Rooms (`PARTY_ROOM`).
class SpaceApiClient {
  final Dio _dio;

  SpaceApiClient({Dio? dio})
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
    int maxMembers = 8,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      '$serverBaseUrl/api/v1/space/create',
      data: {
        'kind': mode.toSpaceKindString(),
        'device_id': deviceId,
        'nickname': nickname,
        'space_name': spaceName,
        'max_members': mode == SessionMode.duoPrivate ? 2 : maxMembers,
      },
    );
    final data = resp.data!;
    return SpaceCredentials(
      serverBaseUrl: serverBaseUrl,
      spaceId: data['space_id'] as String,
      spaceName: data['space_name'] as String? ?? spaceName,
      mode: SessionMode.fromSpaceKind(data['kind'] as String?),
      deviceId: deviceId,
      nickname: nickname,
      token: data['token'] as String,
      inviteCode: data['code'] as String?,
    );
  }

  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      '$serverBaseUrl/api/v1/space/join',
      data: {
        'code': code.trim(),
        'device_id': deviceId,
        'nickname': nickname,
      },
    );
    final data = resp.data!;
    return SpaceCredentials(
      serverBaseUrl: serverBaseUrl,
      spaceId: data['space_id'] as String,
      spaceName: data['space_name'] as String? ?? '同步空间',
      mode: SessionMode.fromSpaceKind(data['kind'] as String?),
      deviceId: deviceId,
      nickname: nickname,
      token: data['token'] as String,
    );
  }
}
