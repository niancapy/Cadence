import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/plugin/test_runtime.dart';
import '../core/sync/test_socket.dart';
import 'test_helpers.dart';
import '../fixtures/demo_catalog_fixtures.dart';

const _duo = SpaceCredentials(
  serverBaseUrl: 'https://relay.test',
  spaceId: 'room',
  spaceName: '双人放映室',
  mode: SessionMode.duoPrivate,
  deviceId: 'saved-device',
  nickname: '甲',
  token: 'fixture',
);

void main() {
  setUpAll(() => buildQuickJs(directory: 'playback_fixture_quickjs'));
  const store = SpaceCredentialsStore();
  late SyncSessionController session;
  late TestSocket socket;
  late PluginHubController hub;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final player = FakePlayer();
    final repository = PluginRepositoryService(storage: MemoryStorage());
    hub = PluginHubController(
      repositoryService: repository,
      onImportLocalPlugin: ({required id, required name, required code}) =>
          repository.importLocalPlugin(
              id: id, name: name, version: demoVideo.version, sourceCode: code),
      onResolveStream: (media) async => media.pluginId == demoVideo.id
          ? demoStreams[media.epId]!
          : repository.resolve(media),
    );
    await installDemoVideo(hub);
    final local =
        LocalPlayerController(player: player, resolveStream: hub.resolveStream);
    session = SyncSessionController(
      localPlayer: local,
      credentialsStore: store,
      pluginRepository: repository,
      videoCatalog: hub,
      createClient: (_) => socket = TestSocket(),
    );
    addTearDown(() async {
      session.dispose();
      local.dispose();
      hub.dispose();
      repository.dispose();
      await player.dispose();
    });
  });

  test('reusing an episode without a repository URL respects the hub switch',
      () async {
    final media = legacyDemoVideo;
    session.attachSpace(_duo);
    expect(await socket.exchange('LOAD_MEDIA', media.toJson()), 'CLIENT_READY');
    await hub.setPluginEnabled(demoVideo, false);
    expect(await socket.exchange('LOAD_MEDIA', media.toJson()), 'PEER_STATUS');
    expect(session.mediaError?.cause, PluginDisabledError);
  });

  testWidgets(
      'Duo card on Together tab restores the saved episode and reconnects as the original device',
      (tester) async {
    await store.save(
      _duo,
      lastMedia: const SharedMediaDescriptor(
        pluginId: 'movie',
        repoUrl: 'https://plugins.test/index.json',
        mediaId: 'series',
        lineIndex: 0,
        epId: 'ep2',
        title: '昨日影院',
        episodeTitle: '第二集',
        startPositionMs: 83000,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: HomeHubPage(
          localPlayer: session.localPlayer,
          syncSession: session,
          deviceId: 'new-device',
          initialServerUrl: 'https://relay.test',
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to Rooms tab
    await tester.tap(find.text('房间'));
    await tester.pumpAndSettle();

    expect(find.text('昨日影院'), findsOneWidget);
    expect(find.text('第二集'), findsOneWidget);
    expect(find.text('01:23'), findsOneWidget);
    final resume = find.byKey(const ValueKey('room_card_enter_room'));
    await tester.ensureVisible(resume);
    await tester.tap(resume);
    await tester.idle();
    expect(session.myDeviceId, 'saved-device');
    expect(session.activeCredentials?.spaceId, 'room');
    expect(socket.connected, isTrue);
    expect(session.localPlayer.currentMedia, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    session.detachToSoloMode();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'remote plugin failure retries the snapshot without changing room media',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.duoPrivate),
        home: WatchPage(
          localPlayer: session.localPlayer,
          syncSession: session,
          deviceId: 'saved-device',
          pluginHub: hub,
          pendingMedia: legacyDemoVideo,
          availableLines: demoCatalog.first.lines,
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session.localPlayer.currentMedia?.epId, 'bbb_hls_1080p');
    expect(session.localPlayer.isPlaying, isTrue);
    await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('episode_item_bbb_hls_720p')));
    await tester.pumpAndSettle();
    expect(session.localPlayer.currentMedia?.epId, 'bbb_hls_720p');
    session.attachSpace(_duo);
    final firstSocket = socket;
    socket.receive('LOAD_MEDIA', {
      'plugin_id': 'missing_video',
      'repo_url': 'https://plugins.test/index.json',
      'media_id': 'series',
      'line_index': 0,
      'ep_id': 'ep2',
      'title': '昨日影院',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('missing_video'), findsOneWidget);
    expect(find.textContaining('尚未订阅'), findsOneWidget);
    expect(session.isDetached, isTrue);
    await tester.tap(find.byKey(const ValueKey('watch_media_retry_btn')));
    await tester.pump();
    expect(firstSocket.sent.map((event) => event.$1), ['PEER_STATUS']);
    expect(socket.connected, isTrue);
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'DUO_PRIVATE',
      'position_ms': 17000,
      'media': {
        'plugin_id': 'mock_vod_demo',
        'repo_url': '',
        'media_id': 'bbb_demo',
        'line_index': 0,
        'ep_id': 'bbb_hls_1080p',
        'title': 'Big Buck Bunny',
      },
    });
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('watch_media_error_overlay')),
      findsNothing,
    );
    expect(session.localPlayer.currentMedia?.epId, 'bbb_hls_1080p');
    expect(session.localPlayer.currentPositionMs, 17000);
    expect(session.localPlayer.isPlaying, isFalse);
    expect(socket.sent, isEmpty);
    session.detachToSoloMode();
    await tester.pump(const Duration(seconds: 3));
  });
}
