import 'dart:async';
import 'dart:io';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../loopback_server.dart';
import '../player/test_player.dart';
import '../player/video_buffer_and_prefetch_test.dart' show BufferPlayer;
import 'sync_session_controller_test.dart' show credentials;
import 'test_socket.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
  late BufferPlayer platform;
  late TestSocket socket;
  late LocalPlayerController local;
  late SyncSessionController session;

  void start({bool prebuffer = false, ResolveStreamCallback? resolve}) {
    SharedPreferences.setMockInitialValues({});
    platform = BufferPlayer();
    socket = TestSocket();
    local = LocalPlayerController(
      player: Player(platformPlayer: platform),
      resolveStream: resolve ?? (_) async => source,
      prebufferForSync: prebuffer,
    );
    session =
        SyncSessionController(localPlayer: local, createClient: (_) => socket);
    session.attachSpace(credentials(SessionMode.partyRoom));
  }

  Future<void> finish() async {
    session.dispose();
    local.dispose();
    await local.player.dispose();
  }

  Future<void> playing(WidgetTester tester,
      {ResolveStreamCallback? resolve}) async {
    start(resolve: resolve);
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 3);
    await tester.pump();
    expect(socket.sent.single.$1, 'CLIENT_READY');
    socket.receive('PLAY_AT', {'position_ms': 0, 'target_server_ts': 10350},
        seq: 4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(local.isPlaying, isTrue);
    socket.sent.clear();
  }

  Future<void> tick(WidgetTester tester, int position) async {
    socket.receive(
        'SYNC_TICK',
        {
          'anchor_server_ts': 10000,
          'position_ms': position,
          'timekeeper_id': 'other',
          'speed': 1.0
        },
        seq: 5);
    await tester.pump();
  }

  testWidgets(
      'barrier waits for start + 1500 ms and only PLAY_AT starts the player',
      (tester) async {
    start(prebuffer: true);
    socket.receive(
        'LOAD_MEDIA', episode.copyWith(startPositionMs: 5000).toJson(),
        seq: 8);
    await tester.pump();
    platform.bufferTo(const Duration(milliseconds: 6499));
    platform.buffering(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2999));
    expect(socket.sent, isEmpty);
    platform.bufferTo(const Duration(milliseconds: 6500));
    await tester.pump();
    expect(socket.sent.single.$1, 'CLIENT_READY');
    expect(socket.sent.single.$2,
        {'media_seq': 8, 'ep_id': 'ep1', 'position_ms': 5000});
    expect(local.isPlaying, isFalse);
    socket.receive('PLAY_AT', {'position_ms': 5000, 'target_server_ts': 10350},
        seq: 9);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 349));
    expect(local.isPlaying, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.isPlaying, isTrue);
    expect(socket.sent, hasLength(1));
    await finish();
  });

  testWidgets('repeat readiness only until PLAY_AT arrives in background',
      (tester) async {
    start();
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 8);
    await tester.pump();
    final ready = socket.sent.single.$2;
    expect(ready['media_seq'], 8);
    for (var i = 0; i < 3; i++) {
      socket.sent.clear();
      session.notifyAppLifecycle(inBackground: true);
      session.notifyAppLifecycle(inBackground: false);
      expect(socket.sent.map((m) => m.$2['state'] ?? m.$1),
          ['BACKGROUND', 'ONLINE', 'CLIENT_READY']);
      expect(socket.sent.last.$2, ready);
      expect(session.isWaitingRoomReady, isTrue);
    }
    socket.sent.clear();
    session.notifyAppLifecycle(inBackground: true);
    socket.receive('PLAY_AT',
        {'ep_id': episode.epId, 'position_ms': 5000, 'target_server_ts': 10350},
        seq: 9);
    await tester.pump();
    session.notifyAppLifecycle(inBackground: false);
    expect(local.isPlaying, isFalse);
    await tester.pump(const Duration(milliseconds: 350));
    expect(local.isPlaying, isTrue);
    expect(session.isWaitingRoomReady, isFalse);
    session.notifyAppLifecycle(inBackground: true);
    session.notifyAppLifecycle(inBackground: false);
    expect(socket.sent.where((m) => m.$1 == 'CLIENT_READY'), isEmpty);
    await finish();
  });

  testWidgets('a stale PLAY_AT cannot consume the newer pending start',
      (tester) async {
    start();
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 4);
    await tester.pump();
    socket.receive(
        'LOAD_MEDIA', episode.copyWith(startPositionMs: 8000).toJson(),
        seq: 8);
    await tester.pump();
    socket.sent.clear();
    session.notifyAppLifecycle(inBackground: true);
    const play = {'position_ms': 0, 'target_server_ts': 10000};
    socket.receive('PLAY_AT', {...play, 'ep_id': episode.epId}, seq: 5);
    socket.receive('PLAY_AT', {...play, 'ep_id': 'other'}, seq: 9);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.isPlaying, isFalse);
    session.notifyAppLifecycle(inBackground: false);
    expect(socket.sent.last.$2,
        {'media_seq': 8, 'ep_id': 'ep1', 'position_ms': 8000});
    await finish();
  });

  testWidgets(
      'three-second cap is cancelled on replacement and cannot ready a stale sequence',
      (tester) async {
    start(prebuffer: true);
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 10);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    socket.receive(
        'LOAD_MEDIA', episode.copyWith(startPositionMs: 4500).toJson(),
        seq: 11);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2999));
    expect(socket.sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(socket.sent.single.$2['media_seq'], 11);
    expect(local.isPlaying, isFalse);
    await finish();
  });

  testWidgets(
      'slow resolution spends the preparation budget before the server timeout',
      (tester) async {
    final release = Completer<void>();
    start(
        prebuffer: true,
        resolve: (_) async {
          await release.future;
          return source;
        });
    socket.receive('LOAD_MEDIA', episode.toJson());
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    release.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(socket.sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(socket.sent.single.$1, 'CLIENT_READY');
    await finish();
  });

  testWidgets(
      'timekeeper drops frozen ticks, debounces transient stalls and never sends PAUSE',
      (tester) async {
    await playing(tester);
    socket.receive('ROSTER_UPDATE', {'timekeeper_id': 'me'});
    await tester.pump(const Duration(milliseconds: 3000));
    platform.buffering(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1199));
    platform.buffering(false);
    await tester.pump();
    expect(socket.sent, isEmpty);
    platform.buffering(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(socket.sent.single.$1, 'PEER_STATUS');
    expect(socket.sent.single.$2, {'state': 'BUFFERING'});
    await tester.pump(const Duration(seconds: 5));
    expect(socket.sent, hasLength(1));
    platform.buffering(false);
    await tester.pump();
    expect(socket.sent.last.$2, {'state': 'ONLINE'});
    await tester.pump(const Duration(seconds: 2));
    expect(socket.sent.map((e) => e.$1),
        ['PEER_STATUS', 'PEER_STATUS', 'PROGRESS_TICK']);
    await finish();
  });

  testWidgets(
      'grace defers hard seeks, 3s of sustained lag triggers one correction',
      (tester) async {
    await playing(tester);
    platform.buffering(true);
    await tester.pump();
    await tick(tester, 5000);
    expect(local.currentPositionMs, 0);
    platform.buffering(false);
    await tester.pump();
    await tick(tester, 2500);
    expect(platform.state.rate, 1.08);
    await tester.pump(const Duration(milliseconds: 1499));
    await tick(tester, 5000);
    expect(local.currentPositionMs, 0);
    await tester.pump(const Duration(milliseconds: 1));
    await tick(tester, 5000);
    expect(local.currentPositionMs, 5000);
    expect(platform.state.rate, 1);
    await tick(tester, 7500);
    await tester.pump(const Duration(milliseconds: 2999));
    await tick(tester, 7500);
    expect(local.currentPositionMs, 5000);
    expect(platform.state.rate, 1.08);
    await tester.pump(const Duration(milliseconds: 1));
    await tick(tester, 7500);
    expect(local.currentPositionMs, 7500);
    expect(platform.state.rate, 1);
    expect(socket.sent, isEmpty);
    await finish();
  });

  testWidgets(
      'continuous stall allows one emergency jump and gives explicit seek and pause priority',
      (tester) async {
    await playing(tester);
    platform.buffering(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await tick(tester, 6000);
    expect(local.currentPositionMs, 0);
    await tick(tester, 6001);
    expect(local.currentPositionMs, 6001);
    await tick(tester, 13000);
    expect(local.currentPositionMs, 6001);
    socket.receive('PLAY_STATE',
        {'action': 'SEEK', 'position_ms': 300, 'is_playing': true},
        seq: 6);
    await tester.pump();
    expect(local.currentPositionMs, 300);
    socket.receive('PLAY_STATE',
        {'action': 'PAUSE', 'position_ms': 300, 'is_playing': false},
        seq: 7);
    await tester.pump();
    expect(local.isPlaying, isFalse);
    session.notifyAppLifecycle(inBackground: true);
    platform.buffering(false);
    await tester.pump();
    expect(socket.sent.map((e) => e.$2['state']), ['BUFFERING', 'BACKGROUND']);
    await finish();
  });

  testWidgets('explicit resync accepts a same-sequence start only once',
      (tester) async {
    await playing(tester);
    socket.receive('ROOM_MODE', {'control_mode': 'HOST_ONLY'});
    await tester.pump();
    await local.pauseByUser();
    expect(session.isDetached, isTrue);
    session.resyncToRoom();
    expect(socket.sent.last.$1, 'RESYNC_ME');
    socket.receive('PLAY_AT', {'position_ms': 5000, 'target_server_ts': 10250},
        seq: 3);
    socket.receive('PLAY_AT', {'position_ms': 8000, 'target_server_ts': 10250},
        seq: 4);
    socket.receive('PLAY_AT', {'position_ms': 8500, 'target_server_ts': 10350},
        seq: 4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(local.isPlaying, isTrue);
    expect(local.currentPositionMs, 8000);
    socket.receive('PLAY_AT', {'position_ms': 9000, 'target_server_ts': 10250},
        seq: 4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(local.currentPositionMs, 8000);
    await finish();
  });

  for (final action in [
    'local pause',
    'local seek',
    'remote pause',
    'scheduled pause'
  ]) {
    testWidgets('$action supersedes explicit resync', (tester) async {
      await playing(tester);
      session.resyncToRoom();
      void reply() => socket.receive(
          'PLAY_AT', {'position_ms': 9000, 'target_server_ts': 10250},
          seq: 4);
      if (action == 'scheduled pause') {
        reply();
        await tester.pump();
      }
      if (action == 'remote pause') {
        socket.receive('PLAY_STATE',
            {'action': 'PAUSE', 'position_ms': 0, 'is_playing': false},
            seq: 5);
        await tester.pump();
      } else if (action == 'local seek') {
        await local.seekByUser(const Duration(seconds: 2));
      } else {
        await local.pauseByUser();
      }
      if (action != 'scheduled pause') reply();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(local.isPlaying, action == 'local seek');
      expect(local.currentPositionMs, action == 'local seek' ? 2000 : 0);
      await finish();
    });
  }

  testWidgets('a background follower stays out of a new video barrier',
      (tester) async {
    await playing(tester);
    socket.receive('ROOM_MODE', {'control_mode': 'HOST_ONLY'});
    await tester.pump();
    await local.seekByUser(const Duration(seconds: 8));
    expect(session.isDetached, isTrue);
    session.notifyAppLifecycle(inBackground: true);
    socket.receive('LOAD_MEDIA', {...episode.toJson(), 'ep_id': 'ep2'}, seq: 5);
    await tester.pump();
    expect(socket.sent.map((m) => m.$2['state']), ['DETACHED', 'BACKGROUND']);
    expect(local.currentMedia?.epId, 'ep2');
    expect(session.isWaitingRoomReady, isFalse);
    // Replacing the same episode supersedes the earlier deferred readiness.
    socket.receive('LOAD_MEDIA',
        {...episode.toJson(), 'ep_id': 'ep2', 'start_position_ms': 8000},
        seq: 6);
    await tester.pump();
    expect(socket.sent, hasLength(2));
    session.notifyAppLifecycle(inBackground: false);
    expect(session.isDetached, isTrue);
    session.resyncToRoom();
    session.resyncToRoom();
    expect(
        socket.sent.skip(2).map((m) => m.$1), ['PEER_STATUS', 'CLIENT_READY']);
    expect(socket.sent[2].$2, {'state': 'ONLINE'});
    expect(socket.sent.last.$2,
        {'media_seq': 6, 'ep_id': 'ep2', 'position_ms': 8000});
    expect(session.isWaitingRoomReady, isTrue);
    socket.receive('PLAY_AT', {'position_ms': 9000, 'target_server_ts': 10000},
        seq: 7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.isPlaying, isTrue);
    expect(session.isDetached, isFalse);
    expect(session.isWaitingRoomReady, isFalse);
    await finish();
  });

  testWidgets('explicit room seek supersedes an in-flight stream retry',
      (tester) async {
    final resolving = Completer<void>();
    var calls = 0;
    await playing(tester, resolve: (_) async {
      if (++calls == 2) await resolving.future;
      return source;
    });
    final retry = local.retryCurrentStream();
    await tester.pump();
    expect(calls, 2);
    socket.receive('PLAY_STATE',
        {'action': 'SEEK', 'position_ms': 4567, 'is_playing': true},
        seq: 5);
    await tester.pump();
    resolving.complete();
    await retry;
    expect(local.currentPositionMs, 4567);
    expect(platform.opened, hasLength(1));
    expect(socket.sent, isEmpty);
    await finish();
  });

  testWidgets('leaving the room clears its next episode and pending stall',
      (tester) async {
    await playing(tester);
    await platform.seek(const Duration(minutes: 59));
    await local.prefetchNextEpisode(
        SharedMediaDescriptor.fromJson({...episode.toJson(), 'ep_id': 'next'}));
    expect(local.hasPrefetchedNextEpisode, isTrue);
    platform.buffering(true);
    await tester.pump();
    session.detachToSoloMode();
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(socket.sent, isEmpty);
    expect(local.isPlaying, isTrue);
    await finish();
  });

  test(
      'Go loopback transfers the clock on stall and restores the host without a pause',
      () => HttpOverrides.runWithHttpOverrides(() async {
            SharedPreferences.setMockInitialValues({});
            final base = await startServer();
            final api = SpaceApiClient();
            final host = await api.createSpace(
                serverBaseUrl: base,
                mode: SessionMode.duoPrivate,
                deviceId: 'host',
                nickname: 'Host');
            final guest = await api.joinSpaceByCode(
                serverBaseUrl: base,
                code: host.inviteCode!,
                deviceId: 'guest',
                nickname: 'Guest');
            final sessions = <SyncSessionController>[];
            final frames = <WsEnvelope>[];
            for (final identity in [host, guest]) {
              final player = LocalPlayerController(
                  player: Player(platformPlayer: BufferPlayer()),
                  resolveStream: (_) async => source);
              final room = SyncSessionController(
                  localPlayer: player,
                  createClient: (creds) {
                    final ws = WsClient.forSpace(creds);
                    ws.messages.listen(frames.add);
                    return ws;
                  });
              addTearDown(() async {
                room.dispose();
                player.dispose();
                await player.player.dispose();
              });
              room.attachSpace(identity);
              sessions.add(room);
            }
            await until(
                'snapshots',
                () => sessions
                    .every((s) => s.hasRoomSnapshot && s.members.length == 2));
            await sessions.first.loadMedia(episode);
            await until(
                'barrier start',
                () => sessions.every((s) =>
                    s.localPlayer.isPlaying && s.timekeeperId == 'host'));
            final hostPlayer =
                sessions.first.localPlayer.player.platform! as BufferPlayer;
            hostPlayer.buffering(true);
            await until('transfer',
                () => sessions.every((s) => s.timekeeperId == 'guest'));
            expect(
                sessions.last.members
                    .singleWhere((m) => m.deviceId == 'host')
                    .state,
                'BUFFERING');
            hostPlayer.buffering(false);
            await until('restore',
                () => sessions.every((s) => s.timekeeperId == 'host'));
            expect(sessions.every((s) => s.localPlayer.isPlaying), isTrue);
            expect(
                frames.where((f) =>
                    f.type == 'PLAY_STATE' && f.payload['action'] == 'PAUSE'),
                isEmpty);
          }, _LoopbackHttp()));
}
