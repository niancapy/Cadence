import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const server = 'https://relay.test';
  const store = SpaceCredentialsStore();
  late SpaceApiClient api;
  late RequestOptions request;
  late Map<String, dynamic> response;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    response = {'space_id': 'party', 'kind': 'PARTY_ROOM', 'token': 'fixture'};
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      request = options;
      handler.resolve(Response(requestOptions: options, data: response));
    }));
    api = SpaceApiClient(dio: dio, credentialsStore: store);
  });

  test('create sends control_mode and saves the server mode', () async {
    response['control_mode'] = 'HOST_ONLY';
    final created = await api.createSpace(
      serverBaseUrl: server,
      mode: SessionMode.partyRoom,
      deviceId: 'host',
      nickname: '房主',
      controlMode: 'HOST_ONLY',
    );
    expect(request.method, 'POST');
    expect(request.uri.toString(), '$server/api/v1/space/create');
    expect(request.data, {
      'kind': 'PARTY_ROOM',
      'device_id': 'host',
      'nickname': '房主',
      'space_name': '',
      'max_members': 8,
      'control_mode': 'HOST_ONLY',
    });
    expect(created.controlMode, 'HOST_ONLY');
    final saved = await store.load(serverBaseUrl: server, spaceId: 'party');
    expect(saved?.credentials.controlMode, 'HOST_ONLY');
  });

  test('omitted mode stays absent and older servers default to co-control',
      () async {
    final created = await api.createSpace(
      serverBaseUrl: server,
      mode: SessionMode.partyRoom,
      deviceId: 'host',
      nickname: '房主',
    );
    expect(request.data, isNot(contains('control_mode')));
    expect(created.controlMode, 'CO_CONTROL');
  });

  test('joining a host-only party retains its mode', () async {
    response['control_mode'] = 'HOST_ONLY';
    final joined = await api.joinSpaceByCode(
      serverBaseUrl: server,
      code: '123456',
      deviceId: 'guest',
      nickname: '成员',
    );
    expect(joined.controlMode, 'HOST_ONLY');
  });
}
