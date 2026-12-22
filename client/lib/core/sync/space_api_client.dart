import 'package:dio/dio.dart';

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

  SpaceApiClient({Dio? dio, this.credentialsStore})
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
    String? controlMode,
  }) async {
    final base = AppConfig.normalizeServerBaseUrl(serverBaseUrl);
    final resp = await _dio.post<Map<String, dynamic>>(
      '$base/api/v1/space/create',
      data: {
        'kind': mode.toSpaceKindString(),
        'device_id': deviceId,
        'nickname': nickname,
        'space_name': spaceName,
        'max_members': mode == SessionMode.duoPrivate ? 2 : maxMembers,
        if (controlMode != null) 'control_mode': controlMode,
      },
    );
    final data = resp.data!;
    return _save(SpaceCredentials(
      serverBaseUrl: base,
      spaceId: data['space_id'] as String,
      spaceName: data['space_name'] as String? ?? spaceName,
      mode: SessionMode.fromSpaceKind(data['kind'] as String?),
      controlMode: data['control_mode'] as String? ?? 'CO_CONTROL',
      deviceId: deviceId,
      nickname: nickname,
      token: data['token'] as String,
      inviteCode: data['code'] as String?,
    ));
  }

  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    final base = AppConfig.normalizeServerBaseUrl(serverBaseUrl);
    final resp = await _dio.post<Map<String, dynamic>>(
      '$base/api/v1/space/join',
      data: {
        'code': code.trim(),
        'device_id': deviceId,
        'nickname': nickname,
      },
    );
    final data = resp.data!;
    final credentials = SpaceCredentials(
      serverBaseUrl: base,
      spaceId: data['space_id'] as String,
      spaceName: data['space_name'] as String? ?? '同步空间',
      mode: SessionMode.fromSpaceKind(data['kind'] as String?),
      controlMode: data['control_mode'] as String? ?? 'CO_CONTROL',
      deviceId: deviceId,
      nickname: nickname,
      token: data['token'] as String,
      inviteCode: code.trim(),
    );
    return _save(credentials, data);
  }

  Future<SpaceCredentials> _save(SpaceCredentials credentials,
      [Map<String, dynamic>? response]) async {
    final store = credentialsStore;
    if (store == null) return credentials;
    try {
      final media = response?['last_media'];
      await store.save(credentials,
          lastMedia: media == null
              ? null
              : SharedMediaDescriptor.fromJson(media).copyWith(
                  startPositionMs:
                      (response!['last_pos_ms'] as num?)?.toInt() ?? 0),
          clearLastMedia: media == null);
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
