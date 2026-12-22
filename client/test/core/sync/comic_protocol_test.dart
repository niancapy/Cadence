import 'dart:io';
import 'dart:ui';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/comic_protocol.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/test_player.dart';

const descriptor = <String, dynamic>{
  'media_type': 'comic',
  'plugin_id': 'mock_comic_demo',
  'repo_url': 'local://custom',
  'media_id': 'river',
  'chapter_id': 'river:2',
  'page_index': 3,
  'viewport_ratio': .42,
  'title': '沿河',
  'chapter_title': '渡口'
};
const pin = <String, dynamic>{
  'chapter_id': 'river:2',
  'page_index': 3,
  'media_seq': 5,
  'norm_x': .1532,
  'norm_y': .8521,
  'text': '这里',
  'sender_id': 'partner',
  'sender_name': '甲'
};

void main() {
  test('live loopback WS upgrade carries the capability and encoded identity',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final port = server.port;
    final client = WsClient.forSpace(SpaceCredentials(
        serverBaseUrl: 'http://127.0.0.1:$port/cadence/',
        spaceId: 'duo',
        spaceName: '书房',
        mode: SessionMode.duoPrivate,
        deviceId: 'me',
        nickname: '甲',
        token: 'a+/='));
    addTearDown(client.dispose);
    client.connect();
    final request = await server.first;
    expect(request.uri.path, '/cadence/ws');
    expect(request.uri.queryParameters,
        {'space_id': 'duo', 'device_id': 'me', 'token': 'a+/=', 'comic': '1'});
    final peer = await WebSocketTransformer.upgrade(request);
    expect(WsEnvelope.fromJsonString(await peer.first as String).type, 'PING');
    await peer.close();
  });

  test('REST capability rejection gives a readable error and saves no identity',
      () async {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.reject(DioException(
          requestOptions: options,
          response: Response(
              requestOptions: options,
              statusCode: 400,
              data: 'COMIC_CAPABILITY_REQUIRED: 漫画共读需要升级客户端')));
    }));
    const store = SpaceCredentialsStore();
    final api = SpaceApiClient(dio: dio, credentialsStore: store);
    await expectLater(
        api.joinSpaceByCode(
            serverBaseUrl: 'https://relay.test/cadence',
            code: '012345',
            deviceId: 'me',
            nickname: '甲'),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', contains('升级客户端'))));
    expect(await store.loadLatestDuo(), isNull);
  });

  test(
      'REST and actual WS handshake negotiate comic=1 under /cadence and save mutually exclusive previews',
      () async {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    late Uri endpoint;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      endpoint = options.uri;
      handler.resolve(Response(requestOptions: options, data: <String, dynamic>{
        'space_id': 'duo',
        'kind': 'DUO_PRIVATE',
        'token': 'fixture+/=',
        'last_media': descriptor
      }));
    }));
    const store = SpaceCredentialsStore();
    final api =
        SpaceApiClient(dio: dio, credentialsStore: store, supportsComics: true);
    final creds = await api.joinSpaceByCode(
        serverBaseUrl: ' https://relay.test/cadence/// ',
        code: '001122',
        deviceId: 'me',
        nickname: '甲');
    expect(endpoint.toString(),
        'https://relay.test/cadence/api/v1/space/join?comic=1');
    final socket = WsClient.forSpace(creds);
    addTearDown(socket.dispose);
    expect(socket.connectionUri.toString(),
        'wss://relay.test/cadence/ws?space_id=duo&device_id=me&token=fixture%2B%2F%3D&comic=1');
    final saved =
        await store.loadLatestDuo(serverBaseUrl: 'https://relay.test/cadence');
    expect(saved!.lastComic!.toJson(), descriptor);
    expect(saved.lastMedia, isNull);
    await store.save(creds, lastMedia: episode);
    expect((await store.loadLatestDuo())!.lastComic, isNull);
    await store.save(creds, lastComic: ComicMedia.fromJson(descriptor));
    expect((await store.loadLatestDuo())!.lastMedia, isNull);
    await store.save(creds, clearLastMedia: true);
    expect((await store.loadLatestDuo())!.lastComic, isNull);
  });

  test(
      'logical comic media accepts alias, defaults omitted coordinates and rejects mixed fields, secrets and invalid numbers',
      () {
    expect(ComicMedia.fromJson(descriptor).toJson(), descriptor);
    final abbreviated = {...descriptor, 'comic_id': 'river'}
      ..remove('media_id')
      ..remove('page_index')
      ..remove('viewport_ratio');
    expect(ComicMedia.fromJson(abbreviated).toJson(),
        {...abbreviated, 'page_index': 0, 'viewport_ratio': 0.0});
    for (final invalid in [
      {'media_type': 'audio'},
      {'media_type': null},
      {'comic_id': 'river'},
      {'chapter_id': null},
      {'chapter_id': 'page.jpg'},
      {'plugin_id': 'data:image'},
      {'title': 'picture.png'},
      {'media_id': 'https://private.test/'},
      {'repo_url': 'https://user:pass@relay.test/index.json'},
      {'repo_url': 'https://relay.test/cover.jpg'},
      {'title': '?token=private'},
      {'ep_id': 'video'},
      {'line_index': 1},
      {'start_position_ms': 0},
      {'headers': {}},
      {'page_index': -1},
      {'page_index': 1.5},
      {'viewport_ratio': double.nan},
      {'viewport_ratio': 1.01},
    ]) {
      expect(() => ComicMedia.fromJson({...descriptor, ...invalid}),
          throwsFormatException);
    }
  });

  test('room and member modes, tracks, anchors and snapshot pins round trip',
      () {
    const data = <String, dynamic>{
      'mode': 'VIEWPORT_FOLLOW',
      'media_seq': 5,
      'leader_id': 'partner',
      'anchor': {
        'chapter_id': 'river:2',
        'page_index': 3,
        'viewport_ratio': .42
      },
      'members': [
        {
          'device_id': 'partner',
          'mode': 'FOLLOWING',
          'chapter_id': 'river:2',
          'page_index': 3,
          'viewport_ratio': .42
        },
        {
          'device_id': 'me',
          'mode': 'FREE_READ',
          'chapter_id': 'river:2',
          'page_index': 1,
          'viewport_ratio': 0.0
        },
        {
          'device_id': 'away',
          'mode': 'DETACHED',
          'chapter_id': 'river:2',
          'page_index': 2,
          'viewport_ratio': .6
        },
      ],
      'pins': [pin]
    };
    expect(ComicSyncState.fromJson(data).toJson(), data);
    for (final mode in ['FOLLOWING', 'FREE_READ', 'DETACHED']) {
      final value = {'mode': mode, 'leader_id': 'partner', 'media_seq': 5};
      expect(ComicFollow.fromJson(value).toJson(), value);
    }
    expect(
        () => ComicSyncState.fromJson({
              ...data,
              'pins': [
                {...pin, 'media_seq': 4}
              ]
            }),
        throwsFormatException);
  });

  test(
      'pins preserve image coordinates across zoom and reject letterbox taps and invalid text',
      () {
    final parsed = ComicPinBubble.fromJson(pin);
    expect(parsed.toJson(), pin);
    const rect = Rect.fromLTWH(50, 100, 100, 200);
    expect(parsed.project(rect).dx, closeTo(65.32, 1e-10));
    expect(parsed.project(rect).dy, closeTo(270.42, 1e-10));
    expect(ComicPinBubble.normalize(rect, const Offset(49, 101)), isNull);
    expect(ComicPinBubble.normalize(rect, const Offset(150, 300)),
        const Offset(1, 1));
    expect(
        ComicPinBubble.fromJson({...pin, 'text': '🙂' * 120}).text.runes.length,
        120);
    for (final invalid in [
      {'norm_x': double.infinity},
      {'norm_x': -0.1},
      {'norm_y': 1.2},
      {'text': ' '},
      {'text': '🙂' * 121},
      {'text': 'https://host/image.png'}
    ]) {
      expect(() => ComicPinBubble.fromJson({...pin, ...invalid}),
          throwsFormatException);
    }
  });
}
