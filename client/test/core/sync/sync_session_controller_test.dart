import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/clock_sync.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/test_player.dart';

class TestSocket extends WsClient {
  TestSocket()
      : super(
          wsUrl: 'ws://localhost',
          spaceId: 'room',
          deviceId: 'me',
          clockSync:
              ClockSync(now: () => DateTime.fromMillisecondsSinceEpoch(10000)),
        );

  final incoming = StreamController<WsEnvelope>();
  final sent = <(String, Map<String, dynamic>)>[];
  bool connected = false;

  @override
  Stream<WsEnvelope> get messages => incoming.stream;

  @override
  void connect() => connected = true;

  @override
  void send(String type, Map<String, dynamic> payload, {int seq = 0}) {
    sent.add((type, payload));
  }

  void receive(String type, Map<String, dynamic> payload) {
    incoming.add(WsEnvelope(
        type: type,
        spaceId: 'room',
        senderId: 'other',
        seq: 1,
        serverTs: 10000,
        payload: payload));
  }

  @override
  void dispose() {
    connected = false;
    incoming.close();
    super.dispose();
  }
}

SpaceCredentials credentials(SessionMode mode) => SpaceCredentials(
      serverBaseUrl: 'http://localhost',
      spaceId: 'room',
      spaceName: 'Test',
      mode: mode,
      deviceId: 'me',
      nickname: '我',
      token: '',
    );

void main() {
  late TestPlayer platform;
  late Player player;
  late TestSocket socket;
  late LocalPlayerController local;
  late SyncSessionController session;
  late ResolveStreamCallback resolve;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    platform = TestPlayer();
    player = Player(platformPlayer: platform);
    socket = TestSocket();
    resolve = (_) async => source;
  });

  void start() {
    local =
        LocalPlayerController(player: player, resolveStream: (d) => resolve(d));
    session =
        SyncSessionController(localPlayer: local, createClient: (_) => socket);
  }

  Future<void> finish() async {
    session.dispose();
    local.dispose();
    await player.dispose();
  }

  for (final mode in [SessionMode.duoPrivate, SessionMode.partyRoom]) {
    testWidgets(
        'Solo → $mode → Solo keeps the stream and uses the live position',
        (tester) async {
      start();
      await session.loadMedia(episode);
      expect(session.isSolo, isTrue);
      expect(socket.connected, isFalse);
      session.attachSpace(credentials(mode), promoteCurrentPlayback: true);
      await player.seek(const Duration(milliseconds: 754000));
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind':
            mode == SessionMode.duoPrivate ? 'DUO_PRIVATE' : 'PARTY_ROOM',
        'host_device_id': 'me',
        'is_locked': true,
      });
      await tester.pump();
      expect(session.mode, mode);
      expect(socket.sent.single.$1, 'LOAD_MEDIA');
      expect(socket.sent.single.$2, {
        'plugin_id': 'demo',
        'repo_url': 'https://example.org/index.json',
        'media_id': 'series',
        'line_index': 1,
        'ep_id': 'ep1',
        'title': '示例',
        'episode_title': '第一集',
        'start_position_ms': 754000,
      });
      expect(player.state.playing, isTrue);
      socket.receive('LOAD_MEDIA', socket.sent.single.$2);
      await tester.pump();
      expect(player.state.playing, isFalse);
      expect(socket.sent.last.$1, 'CLIENT_READY');
      expect(socket.sent.last.$2, {'ep_id': 'ep1', 'position_ms': 754000});
      socket.receive(
          'PLAY_AT', {'target_server_ts': 10500, 'position_ms': 754000});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 499));
      expect(player.state.playing, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      expect(player.state.playing, isTrue);
      expect(socket.sent.map((m) => m.$1), ['LOAD_MEDIA', 'CLIENT_READY']);
      socket.receive('PLAY_AT', {'target_server_ts': 11000, 'position_ms': 1});
      await tester.pump();
      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 5));
      expect(socket.connected, isFalse);
      expect(session.mode, SessionMode.solo);
      expect(session.isRoomLocked, isFalse);
      expect(session.activeCredentials, isNull);
      expect(local.player, same(player));
      expect(platform.opened, hasLength(1));
      expect(player.state.position, const Duration(milliseconds: 754000));
      expect(player.state.playing, isTrue);
      await finish();
    });
  }

  testWidgets(
      'same ep_id on another source must prepare and timeout cannot report ready',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    session.attachSpace(credentials(SessionMode.partyRoom));
    platform.hasDuration = false;
    socket.receive('LOAD_MEDIA', {...episode.toJson(), 'plugin_id': 'other'});
    await tester.pump();
    expect(platform.opened, hasLength(2));
    expect(player.state.duration, Duration.zero);
    expect(local.inRemoteGuard, isTrue);
    expect(session.isWaitingRoomReady, isTrue);
    await tester.pump(const Duration(seconds: 15));
    expect(local.inRemoteGuard, isTrue);
    expect(socket.sent.map((m) => m.$1), ['PEER_STATUS']);
    expect(session.isWaitingRoomReady, isFalse);
    expect(session.latestNotice, contains('超时'));
    expect(local.currentMedia, isNull);
    await finish();
  });

  testWidgets(
      'room snapshot position overrides Solo and late join waits for PLAY_AT',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode.copyWith(startPositionMs: 7200));
    session.attachSpace(credentials(SessionMode.duoPrivate));
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'DUO_PRIVATE',
      'media': episode.toJson(),
      'position_ms': 5000,
      'is_playing': false,
    });
    await tester.pump();
    expect(local.currentPositionMs, 5000);
    expect(player.state.playing, isFalse);
    expect(session.isWaitingRoomReady, isFalse);
    expect(socket.sent, isEmpty);
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'DUO_PRIVATE',
      'media': episode.toJson(),
      'position_ms': 6100,
      'is_playing': true,
    });
    await tester.pump();
    expect(local.currentPositionMs, 6100);
    expect(session.isWaitingRoomReady, isTrue);
    expect(socket.sent.single.$1, 'CLIENT_READY');
    expect(player.state.playing, isFalse);
    socket.receive('PLAY_AT', {'target_server_ts': 10100, 'position_ms': 6200});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.state.playing, isTrue);
    expect(local.currentPositionMs, 6200);
    expect(platform.opened, hasLength(1));
    await finish();
  });

  testWidgets('leaving during resolution invalidates the old room callback',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    final delayed = Completer<PlayStreamSource>();
    resolve = (_) => delayed.future;
    session.attachSpace(credentials(SessionMode.duoPrivate));
    socket.receive('LOAD_MEDIA', {...episode.toJson(), 'media_id': 'other'});
    await tester.pump();
    expect(session.isWaitingRoomReady, isTrue);
    session.detachToSoloMode();
    delayed.complete(source);
    await tester.pump();
    expect(local.currentMedia?.mediaId, 'series');
    expect(player.state.playing, isTrue);
    expect(platform.opened, hasLength(1));
    expect(socket.sent, isEmpty);
    await finish();
  });

  testWidgets('only the active timekeeper ticks outside the remote guard',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    session.attachSpace(credentials(SessionMode.partyRoom));
    socket.receive('ROSTER_UPDATE', {'timekeeper_id': 'other'});
    await tester.pump(const Duration(seconds: 4));
    expect(socket.sent, isEmpty);
    socket.receive('ROSTER_UPDATE', {'timekeeper_id': 'me'});
    await tester.pump(const Duration(milliseconds: 3900));
    socket.receive('PLAY_STATE', {
      'action': 'SEEK',
      'position_ms': 2000,
      'is_playing': true,
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(socket.sent, isEmpty);
    await tester.pump(const Duration(seconds: 4));
    expect(socket.sent.single.$1, 'PROGRESS_TICK');
    expect(socket.sent.single.$2['position_ms'], 2000);
    await finish();
  });

  testWidgets('remote pause does not echo and a subsequent user play does',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    session.attachSpace(credentials(SessionMode.partyRoom));
    await tester.pump(const Duration(seconds: 1));
    socket.receive('PLAY_STATE', {
      'action': 'PAUSE',
      'position_ms': 1000,
      'is_playing': false,
      'speed': 1.5
    });
    await tester.pump();
    expect(player.state.playing, isFalse);
    expect(player.state.rate, 1.5);
    expect(player.state.position, const Duration(seconds: 1));
    expect(socket.sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    await player.play();
    await tester.pump();
    expect(socket.sent.single.$1, 'PLAY_STATE');
    expect(socket.sent.single.$2, {
      'action': 'PLAY',
      'position_ms': 1000,
      'is_playing': true,
      'speed': 1.5
    });
    await finish();
  });

  testWidgets('SYNC_TICK corrects both signs at 299, 300, 2000 and 2001 ms',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    session.attachSpace(credentials(SessionMode.partyRoom));
    // 100 ms of transit at 2x moves the 9800 ms anchor to 10000 ms.
    for (final (position, rate, expected) in [
      (9700, 2.1, 9700),
      (9701, 2.0, 9701),
      (10300, 1.9, 10300),
      (10299, 2.0, 10299),
      (8000, 2.1, 8000),
      (7999, 2.0, 10000),
      (12000, 1.9, 12000),
      (12001, 2.0, 10000),
    ]) {
      await player.seek(Duration(milliseconds: position));
      socket.receive('SYNC_TICK', {
        'anchor_server_ts': 9900,
        'position_ms': 9800,
        'speed': 2.0,
        'timekeeper_id': 'other',
      });
      await tester.pump();
      expect(player.state.rate, rate, reason: 'position $position');
      expect(local.currentPositionMs, expected);
    }
    socket.receive('SYNC_TICK', {
      'anchor_server_ts': 10000,
      'position_ms': 10300,
      'timekeeper_id': 'other'
    });
    await tester.pump();
    expect(player.state.rate, 2.1);
    session.detachToSoloMode();
    await tester.pump();
    expect(player.state.rate, 2.0);
    expect(socket.sent, isEmpty);
    await finish();
  });
}
