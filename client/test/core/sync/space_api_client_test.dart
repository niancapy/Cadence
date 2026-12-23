import 'dart:convert';

import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/test_player.dart';

void main() {
  const server = 'https://relay.test';
  const store = SpaceCredentialsStore();
  late SpaceApiClient api;
  late RequestOptions request;
  late Map<String, dynamic> response;
  late List<RequestOptions> requests;
  int? failure;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = [];
    failure = null;
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    response = {'space_id': 'party', 'kind': 'PARTY_ROOM', 'token': 'fixture'};
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      request = options;
      requests.add(options);
      if (failure != null) {
        handler.reject(DioException(
            requestOptions: options,
            type: failure == 0
                ? DioExceptionType.connectionError
                : DioExceptionType.badResponse,
            response: failure == 0
                ? null
                : Response(requestOptions: options, statusCode: failure)));
        return;
      }
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: response));
    }));
    api = SpaceApiClient(dio: dio, credentialsStore: store);
  });

  const base = '$server/cadence';
  SpaceCredentials member(String id, {String url = base}) => SpaceCredentials(
      serverBaseUrl: url,
      spaceId: id,
      spaceName: '影院',
      mode: SessionMode.partyRoom,
      deviceId: 'me',
      nickname: '甲',
      token: 'fixture-$id');

  test('credentials and requests exclude unsafe display names', () async {
    final created = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.partyRoom,
        deviceId: 'me',
        nickname: 'X-Api-Key: example');
    expect(request.data['nickname'], '伙伴');
    expect(created.nickname, '伙伴');
    await api.joinSpaceByCode(
        serverBaseUrl: base,
        code: '123456',
        deviceId: 'me',
        nickname: '片名：Authorization: test');
    expect(request.data['nickname'], '伙伴');
    await expectLater(
        api.createSpace(
            serverBaseUrl: base,
            mode: SessionMode.partyRoom,
            deviceId: 'me',
            nickname: '甲',
            name: 'X-Amz-Signature=example'),
        throwsFormatException);
    expect(requests, hasLength(2));
  });

  test('create and join persist room settings and support legacy owner fields',
      () async {
    response.addAll({'owner_id': 'me', 'max_members': 12});
    final created = await api.createSpace(
        serverBaseUrl: '$base/',
        mode: SessionMode.partyRoom,
        deviceId: 'me',
        nickname: '甲',
        name: ' 周五 ',
        description: ' 连看 ',
        maxMembers: 12);
    expect(request.path, '$base/api/v1/space/create');
    expect(request.data['space_name'], '周五');
    expect(request.data['description'], '连看');
    expect(created.description, '连看');
    expect((await store.loadLatestParty())!.maxMembers, 12);
    response.remove('owner_id');
    response.addAll({
      'host_device_id': 'owner',
      'description': '周末',
      'is_locked': true,
      'member_count': 3
    });
    await api.joinSpaceByCode(
        serverBaseUrl: base, code: '123456', deviceId: 'me', nickname: '甲');
    final saved = (await store.loadLatestParty())!;
    expect(saved.credentials.ownerId, 'owner');
    expect(saved.credentials.description, '周末');
    expect(saved.memberCount, 3);
    expect(saved.isLocked, isTrue);
    await expectLater(
        api.createSpace(
            serverBaseUrl: base,
            mode: SessionMode.partyRoom,
            deviceId: 'me',
            nickname: '甲',
            description: 'https://private.test'),
        throwsFormatException);
    expect(requests, hasLength(2));
  });

  test(
      'summaries batch by 32 under the exact relay and isolate unauthorized details',
      () async {
    response = {
      'items': [
        {
          'space_id': '0',
          'status': 'ok',
          'kind': 'PARTY_ROOM',
          'space_name': '连看',
          'description': '周五',
          'control_mode': 'HOST_ONLY',
          'owner_id': 'o',
          'presenter_id': 'me',
          'presenter_nickname': '甲',
          'online_count': 2,
          'member_count': 4,
          'max_members': 8,
          'pause_reason': 'ALL_OFFLINE',
          'last_media': episode.toJson(),
          'last_pos_ms': 124000,
          'last_updated_ts': 999
        },
        {'space_id': '1', 'status': 'unauthorized', 'description': '隐藏'},
        {'space_id': '2', 'status': 'not_found'},
        {
          'space_id': '32',
          'status': 'ok',
          'kind': 'DUO_PRIVATE',
          'last_media': {
            'media_type': 'comic',
            'repo_url': 'local://custom',
            'plugin_id': 'demo',
            'media_id': 'river',
            'chapter_id': 'river:2',
            'page_index': 3
          }
        },
      ]
    };
    final items = await api.fetchRoomSummaries(
        serverBaseUrl: '$base///',
        spaces: [
          for (var i = 0; i < 33; i++) member('$i'),
          member('private', url: server)
        ]);
    expect(requests.map((r) => (r.data['spaces'] as List).length), [32, 1]);
    expect(request.path, '$base/api/v1/space/summaries');
    expect(request.method, 'POST');
    expect(request.data['spaces'].single,
        {'space_id': '32', 'device_id': 'me', 'token': 'fixture-32'});
    final item = items['0']!;
    expect((item.ownerId, item.presenterId, item.presenterNickname),
        ('o', 'me', '甲'));
    expect((item.onlineCount, item.memberCount, item.maxMembers), (2, 4, 8));
    expect(item.lastMedia!.startPositionMs, 124000);
    expect(item.pauseReason, 'ALL_OFFLINE');
    expect(item.lastUpdatedTs, 999);
    expect(items['1']!.status, RoomSummaryStatus.unauthorized);
    expect(items['1']!.description, '');
    expect(items['2']!.status, RoomSummaryStatus.notFound);
    expect(items['32']!.lastComic!.position.pageIndex, 3);
    expect(items['32']!.lastMedia, isNull);
  });

  test('leave requires a confirmed result and propagates relay failures',
      () async {
    final room = member('a', url: '$base/');
    response = {'ok': true, 'removed': true};
    expect(await api.leaveSpace(room), isTrue);
    expect(request.path, '$base/api/v1/space/leave');
    expect(request.data,
        {'space_id': 'a', 'device_id': 'me', 'token': 'fixture-a'});
    response['removed'] = false;
    expect(await api.leaveSpace(room), isFalse);
    response['ok'] = false;
    await expectLater(api.leaveSpace(room), throwsA(isA<FormatException>()));
    response = {'ok': true};
    await expectLater(api.leaveSpace(room), throwsA(isA<FormatException>()));
    for (final status in [404, 405, 0]) {
      failure = status;
      expect(await api.fetchSpaceSummaries(serverBaseUrl: base, spaces: [room]),
          isEmpty);
      await expectLater(api.leaveSpace(room), throwsA(isA<DioException>()));
    }
    failure = 403;
    await expectLater(api.leaveSpace(room), throwsA(isA<DioException>()));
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
