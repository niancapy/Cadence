import 'dart:convert';

import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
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

  for (final (input, base, socket) in const [
    (
      'http://127.0.0.1:8080',
      'http://127.0.0.1:8080',
      'ws://127.0.0.1:8080/ws'
    ),
    (
      'http://192.0.2.1/cadence',
      'http://192.0.2.1/cadence',
      'ws://192.0.2.1/cadence/ws'
    ),
    (
      'http://192.0.2.1/cadence/',
      'http://192.0.2.1/cadence',
      'ws://192.0.2.1/cadence/ws'
    ),
    (
      'https://cadence.example.com/cadence/',
      'https://cadence.example.com/cadence',
      'wss://cadence.example.com/cadence/ws'
    ),
    (
      'https://relay.test:8443/a/b///',
      'https://relay.test:8443/a/b',
      'wss://relay.test:8443/a/b/ws'
    ),
  ]) {
    test('create, join and reconnect retain the relay path for $input',
        () async {
      response['token'] = 'a+b/c=';
      final host = await api.createSpace(
        serverBaseUrl: input,
        mode: SessionMode.partyRoom,
        deviceId: 'host',
        nickname: '房主',
      );
      expect(request.path, '$base/api/v1/space/create');
      expect(host.serverBaseUrl, base);
      expect(
        AppConfig.toWebSocketUrl(
          httpBaseUrl: input,
          spaceId: host.spaceId,
          deviceId: host.deviceId,
          token: host.token,
        ),
        '$socket?space_id=party&device_id=host&token=a%2Bb%2Fc%3D',
      );
      final joined = await api.joinSpaceByCode(
        serverBaseUrl: input,
        code: '123456',
        deviceId: 'guest',
        nickname: '成员',
      );
      expect(request.path, '$base/api/v1/space/join');
      expect(joined.serverBaseUrl, base);
      final saved = await store.load(serverBaseUrl: '$base/', spaceId: 'party');
      expect(saved?.credentials.serverBaseUrl, base);
      final client = WsClient.forSpace(saved!.credentials);
      addTearDown(client.dispose);
      expect(client.wsUrl,
          '$socket?space_id=party&device_id=guest&token=a%2Bb%2Fc%3D');
    });
  }

  test('legacy duo credentials match trailing slashes but isolate prefixes',
      () async {
    SharedPreferences.setMockInitialValues({
      'cadence_space_credentials': jsonEncode([
        for (final path in ['a/b///', 'a/b', 'other'])
          {
            'serverBaseUrl': '$server/$path',
            'spaceId': 'duo',
            'spaceName': '影院',
            'kind': 'DUO_PRIVATE',
            'deviceId': 'phone',
            'nickname': path,
            'token': 'fixture',
            'updatedAtMs': 1,
          },
      ]),
    });
    final saved = await store.loadLatestDuo(serverBaseUrl: '$server/a/b');
    expect(saved?.credentials.serverBaseUrl, '$server/a/b');
    expect(saved?.credentials.nickname, 'a/b///');
    await store.save(saved!.credentials);
    final prefs = await SharedPreferences.getInstance();
    final entries =
        jsonDecode(prefs.getString('cadence_space_credentials')!) as List;
    expect(entries.map((entry) => entry['serverBaseUrl']),
        ['$server/a/b', '$server/other']);
    await store.delete(serverBaseUrl: '$server/a/b/', spaceId: 'duo');
    expect(
        await store.load(serverBaseUrl: '$server/a/b', spaceId: 'duo'), isNull);
    expect((await store.loadLatestDuo())?.credentials.serverBaseUrl,
        '$server/other');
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
