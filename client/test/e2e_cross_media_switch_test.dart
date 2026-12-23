import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/player/test_player.dart';
import 'loopback_server.dart';

void main() {
  final book = ComicMedia.fromJson({
    'media_type': 'comic',
    'repo_url': 'local://custom',
    'plugin_id': 'mock_comic_demo',
    'media_id': 'river',
    'chapter_id': 'river:2',
    'page_index': 1,
    'viewport_ratio': .42,
  });

  for (final mode in [SessionMode.duoPrivate, SessionMode.partyRoom]) {
    test(
        '$mode keeps both sockets across media and restores the last checkpoint',
        () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('cadence-switch-');
      addTearDown(() => dir.delete(recursive: true));
      final binary = '${dir.path}/relay${Platform.isWindows ? ".exe" : ""}';
      final build = await Process.run(
          'go', ['build', '-o', binary, './cmd/cadence-server'],
          workingDirectory: '../server');
      expect(build.exitCode, 0, reason: build.stderr.toString());
      final reservation =
          await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = reservation.port;
      await reservation.close();
      final address = '127.0.0.1:$port';
      final base = 'http://$address';

      Future<Process> launch() async {
        final process =
            await Process.start(binary, ['-addr', address, '-data', dir.path]);
        addTearDown(() async {
          process.kill();
          await process.exitCode;
        });
        await until('loopback server listening', () async {
          try {
            final socket = await Socket.connect('127.0.0.1', port);
            socket.destroy();
            return true;
          } on SocketException {
            return false;
          }
        });
        return process;
      }

      final server = await launch();
      final api = SpaceApiClient(supportsComics: true);
      final party = mode == SessionMode.partyRoom;
      final owner = await api.createSpace(
          serverBaseUrl: base,
          mode: mode,
          deviceId: 'host',
          nickname: '甲',
          spaceName: '放映室',
          description: '周末',
          controlMode: party ? 'HOST_ONLY' : 'CO_CONTROL');
      final member = await api.joinSpaceByCode(
          serverBaseUrl: base,
          code: owner.inviteCode!,
          deviceId: 'guest',
          nickname: '乙');
      final snapshots = <String>[];
      const store = SpaceCredentialsStore();

      Future<SyncSessionController> connect(
          SpaceCredentials credentials) async {
        final player = Player(platformPlayer: TestPlayer());
        await player.setVolume(38);
        final local = LocalPlayerController(
            player: player, resolveStream: (_) async => source);
        final reader = LocalComicController(
            store: LocalComicStore(),
            loadPages: (_) async => [
                  for (var i = 0; i < 2; i++)
                    ComicPageSource(
                        index: i,
                        url: 'https://example.test/$i',
                        httpHeaders: const {})
                ],
            loadImage: (_) => Future.error(const FormatException()));
        final session = SyncSessionController(
            localPlayer: local,
            localComic: reader,
            credentialsStore: credentials == owner ? store : null,
            createClient: (creds) {
              final ws = WsClient.forSpace(creds);
              ws.messages
                  .where((e) => e.type == 'ROOM_SNAPSHOT')
                  .listen((_) => snapshots.add(creds.deviceId));
              return ws;
            });
        addTearDown(() async {
          session.dispose();
          reader.dispose();
          local.dispose();
          await player.dispose();
        });
        session.attachSpace(credentials);
        await until('snapshot', () => session.hasRoomSnapshot);
        return session;
      }

      final host = await connect(owner);
      final original = host.localPlayer.player;
      expect(host.activeMediaKind, ActiveRoomMediaKind.none);
      await host.switchToVideo(episode);
      await until('playing video', () => host.localPlayer.isPlaying);
      final legacy = await WebSocket.connect(AppConfig.toWebSocketUrl(
          httpBaseUrl: base,
          spaceId: member.spaceId,
          deviceId: member.deviceId,
          token: member.token));
      addTearDown(legacy.close);
      await until('legacy joined',
          () => host.members.where((m) => m.isOnline).length == 2);
      await host.switchToComic(book);
      await until('capability rejection',
          () => host.latestNotice?.contains('旧版') == true);
      expect(host.activeCredentials, same(owner));
      expect(host.localPlayer.isPlaying, isTrue);
      expect(original.state.volume, 38);
      expect(host.members.where((m) => m.isOnline), hasLength(2));
      await legacy.close();

      final guest = await connect(member);
      await until('guest playing', () => guest.localPlayer.isPlaying);
      if (party) {
        await guest.switchToComic(book);
        expect(guest.latestNotice, contains('主持人'));
        expect(guest.activeMediaKind, ActiveRoomMediaKind.video);
        host.transferPresenter('guest');
        await until('presenter transfer',
            () => guest.isPresenter && host.presenterId == 'guest');
      }
      await guest.switchToComic(book);
      final peers = [host, guest];
      await until(
          'both readers',
          () => peers.every((s) =>
              s.comic.active &&
              s.localComic!.current?.position.pageIndex == 1 &&
              !s.localPlayer.isPlaying));
      for (final peer in peers) {
        expect(peer.isDetached, isFalse);
        expect(peer.localPlayer.player.state.volume, 0);
        expect(peer.comic.anchor?.viewportRatio, .42);
        expect(peer.roomName, '放映室');
        expect(peer.roomDescription, '周末');
        expect(peer.ownerId, 'host');
        expect(peer.presenterId, party ? 'guest' : '');
        expect(peer.controlMode, party ? 'HOST_ONLY' : 'CO_CONTROL');
      }
      Future<SavedSpace?> saved() =>
          store.load(serverBaseUrl: base, spaceId: owner.spaceId);
      expect((await saved())?.lastMedia, isNull);
      expect((await saved())?.lastComic?.position.pageIndex, 1);
      await host.switchToVideo(episode.copyWith(startPositionMs: 12345));
      await until('video barrier released',
          () => peers.every((s) => s.localPlayer.isPlaying));
      expect(snapshots, ['host', 'guest']);
      expect(host.localPlayer.player, same(original));
      for (final peer in peers) {
        expect(peer.localPlayer.player.state.volume, 38);
        expect(peer.localPlayer.currentPositionMs, 12345);
        expect(peer.comic.active, isFalse);
        expect(peer.comic.members, isEmpty);
        expect(peer.comic.leaderId, isEmpty);
        expect(peer.members.where((m) => m.isOnline), hasLength(2));
      }
      expect((await saved())?.lastComic, isNull);
      expect((await saved())?.lastMedia?.startPositionMs, 12345);

      server.kill();
      await server.exitCode;
      await launch();
      await until(
          'both clients reconnected',
          () =>
              snapshots.length >= 4 &&
              peers.every(
                  (s) => !s.localPlayer.isPlaying && !s.isWaitingRoomReady));
      for (final peer in peers) {
        expect(peer.activeMediaKind, ActiveRoomMediaKind.video);
        expect(peer.localPlayer.currentPositionMs, 12345);
        expect(peer.roomMedia?.epId, 'ep1');
        expect(peer.isDetached, isFalse);
      }
    });
  }
}
