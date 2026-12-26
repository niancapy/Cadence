import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/main.dart' show CadenceApp;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/player/test_player.dart' show episode, source;
import 'core/plugin/test_runtime.dart';
import 'core/sync/test_socket.dart';
import 'features/test_helpers.dart';

class _OfflineRooms extends SpaceApiClient {
  @override
  Future<Map<String, RoomSummaryItem>> fetchRoomSummaries({
    required String serverBaseUrl,
    required List<SpaceCredentials> spaces,
  }) async =>
      {};
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
      'home room exit stops before animation and retains unsaved credentials',
      (tester) async {
    const store = SpaceCredentialsStore();
    const credentials = SpaceCredentials(
      serverBaseUrl: 'https://relay.test',
      spaceId: 'room',
      spaceName: '放映厅',
      mode: SessionMode.partyRoom,
      deviceId: 'me',
      nickname: '我',
      token: 'fixture',
    );
    await store.save(credentials);
    final player = FakePlayer(volume: 42);
    final local = LocalPlayerController(
        player: player, resolveStream: (_) async => source);
    final socket = TestSocket();
    final session = SyncSessionController(
      localPlayer: local,
      credentialsStore: store,
      createClient: (_) => socket,
    );
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildCadenceLightTheme(SessionMode.solo),
      home: HomeHubPage(
        localPlayer: local,
        syncSession: session,
        deviceId: credentials.deviceId,
        initialServerUrl: credentials.serverBaseUrl,
        apiClient: _OfflineRooms(),
        videoSurfaceBuilder: (_) => const SizedBox.expand(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('房间'));
    await tester.pumpAndSettle();
    final enter = find.byKey(const ValueKey('room_card_enter_room'));
    await tester.tap(enter);
    await tester.pumpAndSettle();
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 2);
    await tester.pump();
    expect(socket.sent.last.$1, 'CLIENT_READY');
    socket.receive('PLAY_AT', {'position_ms': 10, 'target_server_ts': 10000},
        seq: 3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(player.state.playing, isTrue);
    expect([player.openCalls, player.playCalls], [1, 1]);
    socket.receive('PLAY_AT', {'position_ms': 50, 'target_server_ts': 10500},
        seq: 4);
    await tester.pump();
    await store.clearAll();
    session.credentialsSaveError = StateError;
    final pauses = player.pauseCalls;
    await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
    await tester.idle();
    expect(find.byType(WatchPage), findsOneWidget);
    expect(player.pauseCalls, pauses + 1);
    expect(player.stopCalls, 1);
    expect(player.state.playing, isFalse);
    expect(player.volumeChanges, [0, 42]);
    expect(socket.connected, isFalse);
    expect(session.isSolo, isTrue);
    expect(session.latestNotice, isNull);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(WatchPage), findsNothing);
    expect(await store.listAll(), isEmpty);
    expect(enter, findsOneWidget);
    expect([player.openCalls, player.playCalls, player.stopCalls], [1, 1, 1]);
  });

  testWidgets('offline app startup leaves both subscriptions unseeded',
      (tester) async {
    final requests = <Uri>[];
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options.uri);
      handler.reject(DioException(requestOptions: options));
    }));
    await tester.pumpWidget(CadenceApp(
      enableDefaultRepoSeeding: false,
      player: FakePlayer(),
      pluginRepository:
          PluginRepositoryService(dio: dio, storage: MemoryStorage()),
    ));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.containsKey(DefaultExtensionRepos.seededUrlsStorageKey), isFalse);
  });

  for (final removed in DefaultExtensionRepos.urls) {
    testWidgets(
        'cold start seeds indexes only and respects deletion of $removed',
        (tester) async {
      final storage = MemoryStorage();
      final requests = <String>[];
      final releaseIndex = Completer<void>();
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.interceptors
          .add(InterceptorsWrapper(onRequest: (options, handler) async {
        requests.add('${options.method} ${options.uri}');
        await releaseIndex.future;
        handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data: jsonEncode({
            'schemaVersion': 2,
            'repo': {'id': 'official', 'name': 'Cadence'},
            'plugins': [
              for (final id in ['vod.safe', 'vod.adult'])
                {
                  'schemaVersion': 2,
                  'id': id,
                  'name': id,
                  'version': '1.0.0',
                  'mediaType': 'video',
                  'lang': 'zh',
                  'nsfw': id == 'vod.adult',
                  'capabilities': [
                    'popular',
                    'latest',
                    'search',
                    'detail',
                    'streams'
                  ],
                  'scriptUrl': './plugins/$id.js',
                  'sha256': 'a' * 64,
                },
            ],
          }),
        ));
      }));

      Future<HomeHubPage> launch() async {
        await tester.pumpWidget(CadenceApp(
          player: FakePlayer(),
          pluginRepository: PluginRepositoryService(dio: dio, storage: storage),
        ));
        await tester.pumpAndSettle();
        return tester.widget<HomeHubPage>(find.byType(HomeHubPage));
      }

      final home = await launch();
      final hub = home.pluginHub!;
      expect(requests, ['GET ${DefaultExtensionRepos.fullCatalogUrl}']);
      expect(home.localCatalog, isEmpty);
      expect(home.comicHub!.allComics, isEmpty);
      expect(hub.allPlugins, isEmpty);
      releaseIndex.complete();
      await tester.pumpAndSettle();
      final urls = DefaultExtensionRepos.urls;
      expect(requests, [for (final url in urls) 'GET $url']);
      expect(hub.repositories.map((r) => r.repoUrl), unorderedEquals(urls));
      expect(hub.installedPlugins, isEmpty);
      expect(hub.showNsfw, isFalse);
      expect(hub.allPlugins.where(hub.isVisible).map((p) => p.id),
          ['vod.safe', 'vod.safe']);
      expect(urls.map((url) => hub.metadataForRepo(url).displayName),
          ['Cadence（全量）', 'Cadence（纯视频）']);
      expect(urls.map((url) => hub.metadataForRepo(url).pluginCount), [1, 1]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
          unorderedEquals(urls));
      await hub.removeRepository(removed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      requests.clear();
      final restarted = (await launch()).pluginHub!;
      expect(requests, isEmpty);
      final remaining = urls.singleWhere((url) => url != removed);
      expect(restarted.repositories.single.repoUrl, remaining);
      expect(restarted.metadataForRepo(remaining).displayName, 'Cadence');
      expect(restarted.showNsfw, isFalse);
      expect(restarted.installedPlugins, isEmpty);
    });
  }
}
