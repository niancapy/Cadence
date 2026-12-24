import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/test_player.dart';
import 'test_socket.dart';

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

  void start({SpaceCredentialsStore? store}) {
    local =
        LocalPlayerController(player: player, resolveStream: (d) => resolve(d));
    session = SyncSessionController(
        localPlayer: local,
        credentialsStore: store,
        createClient: (_) => socket);
  }

  Future<void> finish() async {
    session.dispose();
    local.dispose();
    await player.dispose();
  }

  testWidgets(
      'owner and presenter both control but only the owner edits room settings',
      (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.partyRoom));
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'PARTY_ROOM',
      'space_name': '原名',
      'owner_id': 'owner',
      'host_device_id': 'me',
      'control_mode': 'HOST_ONLY',
      'presenter_id': 'other',
    });
    await tester.pump();
    expect(session.isOwner, isFalse);
    expect(session.canControlRoom, isFalse);
    session.forceStartBarrier();
    session.updateRoomSettings(name: '无权限');
    session.transferPresenter('me');
    session.sendDuoReaction(DuoReactionKind.heart);
    await session.loadMedia(episode);
    expect(socket.sent, isEmpty);
    socket.receive('TRANSFER_PRESENTER',
        {'presenter_id': 'me', 'owner_id': 'owner', 'timekeeper_id': 'me'});
    await tester.pump();
    expect(session.isPresenter, isTrue);
    expect(session.canManageRoom, isFalse);
    expect(session.canControlRoom, isTrue);
    expect(session.timekeeperId, 'me');
    session.updateRoomSettings(description: '无权限');
    session.transferPresenter('owner');
    expect(socket.sent.single.$1, 'TRANSFER_PRESENTER');
    expect(socket.sent.single.$2, {'target_device_id': 'owner'});
    await session.loadMedia(episode);
    expect(socket.sent.last.$1, 'LOAD_MEDIA');
    socket.receive('LOAD_MEDIA', episode.toJson());
    await tester.pump();
    socket.receive('PLAY_AT', {'target_server_ts': 10000, 'position_ms': 0});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await local.seekByUser(const Duration(seconds: 4));
    expect(socket.sent.last.$1, 'PLAY_STATE');
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'PARTY_ROOM',
      'host_device_id': 'me',
      'control_mode': 'HOST_ONLY'
    });
    await tester.pump();
    expect(session.isOwner && session.isHost && session.isPresenter, isTrue);
    socket
        .receive('ROSTER_UPDATE', {'presenter_id': 'other', 'owner_id': 'me'});
    await tester.pump();
    expect(session.isPresenter, isFalse);
    expect(
        session.canManageRoom &&
            session.canTransferPresenter &&
            session.canControlRoom,
        isTrue);
    socket.sent.clear();
    session.updateRoomSettings(spaceName: ' ');
    session.updateRoomSettings(description: 'a' * 161);
    session.updateRoomSettings(name: 'https://private.test');
    session.updateRoomSettings(controlMode: 'unknown');
    session.updateRoomSettings();
    expect(socket.sent, isEmpty);
    session.updateRoomSettings(
        spaceName: ' 新名 ', description: '', controlMode: 'CO_CONTROL');
    expect(socket.sent.single.$1, 'ROOM_SETTINGS_UPDATE');
    expect(socket.sent.single.$2,
        {'space_name': '新名', 'description': '', 'control_mode': 'CO_CONTROL'});
    expect(session.controlMode, 'HOST_ONLY');
    socket.receive('ROOM_SETTINGS_UPDATE', socket.sent.single.$2);
    await tester.pump();
    expect(session.roomName, '新名');
    expect(session.controlMode, 'CO_CONTROL');
    await finish();
  });

  testWidgets(
      'reconnect one saved room, restore frozen position and persist live metadata without resurrecting deletions',
      (tester) async {
    const store = SpaceCredentialsStore();
    start(store: store);
    const base = 'https://relay.test/cadence';
    await store.save(
        const SpaceCredentials(
            serverBaseUrl: base,
            spaceId: 'room',
            spaceName: '原名',
            mode: SessionMode.partyRoom,
            deviceId: 'me',
            nickname: '甲',
            token: 'fixture'),
        maxMembers: 12);
    expect(
        await session.reconnectSpace(serverBaseUrl: base, spaceId: 'missing'),
        isFalse);
    expect(
        await session.reconnectSpace(serverBaseUrl: '$base/', spaceId: 'room'),
        isTrue);
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'PARTY_ROOM',
      'space_name': '影院',
      'description': '周五',
      'owner_id': 'owner',
      'control_mode': 'HOST_ONLY',
      'presenter_id': 'me',
      'is_locked': true,
      'members': [
        {'device_id': 'me', 'nickname': '甲', 'is_online': true},
        {'device_id': 'owner', 'nickname': 123, 'role': [], 'is_online': false},
      ],
      'media': episode.toJson(),
      'is_playing': false,
      'position_ms': 124000,
      'pause_reason': 'ALL_OFFLINE',
    });
    await tester.pump();
    expect(session.isDetached, isFalse);
    expect(session.presenterMember!.nickname, '甲');
    expect(session.members.last.nickname, '伙伴');
    expect(session.pauseReason, 'ALL_OFFLINE');
    expect(session.latestNotice, contains('02:04'));
    expect(session.isWaitingRoomReady, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(player.state.playing, isFalse);
    expect(local.currentPositionMs, 124000);
    expect(socket.sent, isEmpty);
    final snapshot = (await store.listAll()).single;
    expect(snapshot.lastMedia!.startPositionMs, 124000);
    expect(snapshot.credentials.description, '周五');
    expect(snapshot.credentials.spaceName, '影院');
    expect(snapshot.credentials.ownerId, 'owner');
    expect(snapshot.credentials.controlMode, 'HOST_ONLY');
    expect(snapshot.presenterNickname, '甲');
    expect((snapshot.onlineCount, snapshot.memberCount, snapshot.maxMembers),
        (1, 2, 12));
    expect(snapshot.isLocked, isTrue);
    await player.play();
    await tester.pump();
    expect(socket.sent.single.$2['action'], 'PLAY');
    expect(session.pauseReason, isEmpty);
    socket.receive('PLAY_STATE', socket.sent.single.$2, seq: 2);
    socket.receive('ROOM_SETTINGS_UPDATE', {
      'space_name': '连看',
      'description': '周末',
      'control_mode': 'CO_CONTROL'
    });
    socket.receive('TRANSFER_PRESENTER',
        {'presenter_id': 'owner', 'presenter_nickname': '乙'});
    await tester.pump();
    expect(session.pauseReason, '');
    expect(session.members, hasLength(2));
    final updated = (await store.listAll()).single;
    expect(updated.credentials.spaceName, '连看');
    expect(updated.credentials.description, '周末');
    expect(updated.presenterId, 'owner');
    expect(updated.presenterNickname, '乙');
    expect(updated.credentials.token, 'fixture');
    expect(updated.lastMedia!.startPositionMs, 124000);
    await store.clearAll();
    socket.receive('ROSTER_UPDATE', {'is_locked': false});
    await tester.pump();
    expect(await store.listAll(), isEmpty);
    await finish();
  });

  testWidgets('rejected resume and media change restore the offline snapshot',
      (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.partyRoom));
    final snapshot = {
      'pause_reason': 'ALL_OFFLINE',
      'media': episode.toJson(),
      'position_ms': 12000,
    };
    socket.receive('ROOM_SNAPSHOT', snapshot);
    await tester.pump();
    for (final action in ['PLAY_STATE', 'LOAD_MEDIA']) {
      expect(session.pauseReason, 'ALL_OFFLINE');
      if (action == 'PLAY_STATE') {
        local.onUserPlayPause!(true);
      } else {
        await session.loadMedia(SharedMediaDescriptor.fromJson(
            {...episode.toJson(), 'ep_id': 'ep2'}));
      }
      expect(socket.sent.last.$1, action);
      expect(session.pauseReason, isEmpty);
      expect(session.latestNotice, isNull);
      socket.receive('ERROR', {'message': '已切换主持人'});
      socket.receive('ROOM_SNAPSHOT', snapshot);
      await tester.pump();
      expect(session.pauseReason, 'ALL_OFFLINE');
      expect(local.currentMedia!.epId, episode.epId);
      expect(local.isPlaying, isFalse);
    }
    await finish();
  });

  testWidgets(
      'Client seq can advance past a temporary room speed and its restore',
      (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.partyRoom));
    socket.receive(
        'ROOM_SNAPSHOT',
        {
          'media': episode.toJson(),
          'media_seq': 3,
          'speed': 1.5,
        },
        seq: 8);
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      local.onUserSeek!(i);
      expect(socket.sent.last.$2['media_seq'], 3);
    }
    socket.receive(
        'PLAY_STATE',
        {
          'action': 'SPEED',
          'position_ms': 0,
          'is_playing': true,
          'speed': 2,
          'temporary': true,
          'base_speed': 1.5,
        },
        seq: 9);
    await tester.pump();
    expect(local.baseSpeed, 1.5);
    expect(player.state.rate, 2);
    socket.receive(
        'PLAY_STATE',
        {
          'action': 'SPEED',
          'position_ms': 0,
          'is_playing': true,
          'speed': 1.5,
        },
        seq: 10);
    await tester.pump();
    expect(local.temporarySpeed, isNull);
    expect(player.state.rate, 1.5);
    expect(socket.sent, hasLength(4));
    await finish();
  });

  testWidgets('empty room ignores local and remote controls', (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.duoPrivate));
    socket.receive('ROOM_SNAPSHOT', {'space_kind': 'DUO_PRIVATE'});
    await tester.pump();
    local.onUserSeek!(9000);
    local.onUserPlayPause!(true);
    local.onUserSpeedChange!(2);
    expect(socket.sent, isEmpty);
    socket.receive('PLAY_STATE',
        {'action': 'SEEK', 'position_ms': 9000, 'is_playing': true});
    await tester.pump();
    expect(local.currentPositionMs, 0);
    expect(local.isPlaying, isFalse);
    await finish();
  });

  testWidgets(
      'duo reactions use a closed payload and malformed events never block playback',
      (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.duoPrivate));
    final events = <DuoReactionEvent>[];
    session.incomingDuoReactions.listen(events.add);
    socket.receive('ROOM_SNAPSHOT', {
      'space_kind': 'DUO_PRIVATE',
      'owner_id': 'me',
      'description': 42,
      'media': episode.toJson()
    });
    await tester.pump();
    session.updateRoomSettings(controlMode: 'HOST_ONLY');
    session.transferPresenter('other');
    session.sendDuoReaction(DuoReactionKind.whisper);
    session.sendDuoReaction(DuoReactionKind.hug, text: 'a' * 49);
    session.sendDuoReaction(DuoReactionKind.heart, text: 'clip.mp4');
    for (final text in [
      'X-Api-Key: example',
      'X-Amz-Signature=example',
      '片名：Authorization: test'
    ]) {
      session.updateRoomSettings(description: text);
      session.sendDuoReaction(DuoReactionKind.whisper, text: text);
      socket.receive('DUO_REACTION', {
        'reaction': 'WHISPER',
        'text': text,
        'sender_name': '乙',
        'sender_id': 'other',
        'color_hex': '#F472B6',
        'sent_ts': 10000
      });
    }
    expect(socket.sent, isEmpty);
    session.sendDuoReaction(DuoReactionKind.whisper, text: ' 你好 ');
    expect(socket.sent.single.$1, 'DUO_REACTION');
    expect(socket.sent.single.$2, {'reaction': 'WHISPER', 'text': '你好'});
    socket.receive(
        'DUO_REACTION', {'reaction': 'UNKNOWN', 'sender_name': false},
        seq: 999);
    socket.receive('DUO_REACTION', {
      'reaction': 'HEART',
      'sender_name': '乙',
      'sender_id': 'other',
      'color_hex': '#F472B6',
      'sent_ts': 10000
    });
    socket.receive(
        'PLAY_STATE',
        {
          'action': 'SEEK',
          'position_ms': 9000,
          'is_playing': false,
          'actor_nickname': []
        },
        seq: 2);
    await tester.pump();
    expect(events.single.kind, DuoReactionKind.heart);
    expect(events.single.senderName, '乙');
    expect(session.isDetached, isFalse);
    expect(local.currentPositionMs, 9000);
    await finish();
  });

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
      expect(socket.sent.last.$2,
          {'media_seq': 1, 'ep_id': 'ep1', 'position_ms': 754000});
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

  testWidgets(
      'paused ready snapshot and immediate resume keep the prepared stream',
      (tester) async {
    start();
    session.attachSpace(credentials(SessionMode.duoPrivate));
    final snapshot = {
      'media': episode.toJson(),
      'media_seq': 3,
      'is_buffering': false,
      'is_playing': true,
    };
    socket.receive('ROOM_SNAPSHOT', snapshot, seq: 4);
    await tester.pump();
    expect(socket.sent.single.$1, 'CLIENT_READY');
    final cycle = local.playbackCycle;
    socket.receive(
        'ROOM_SNAPSHOT',
        {
          ...snapshot,
          'is_playing': false,
          'position_ms': 41000,
        },
        seq: 5);
    socket.receive(
        'PLAY_STATE',
        {
          'action': 'PLAY',
          'is_playing': true,
          'position_ms': 41000,
          'speed': 1.5,
        },
        seq: 6);
    await tester.pump();
    expect(session.isWaitingRoomReady, isFalse);
    expect(local.isPlaying, isTrue);
    expect(local.currentPositionMs, 41000);
    expect(player.state.rate, 1.5);
    expect(local.playbackCycle, cycle);
    expect(socket.sent, hasLength(1));
    await finish();
  });

  for (final action in ['SPEED', 'PLAY', 'PAUSE', 'SEEK']) {
    testWidgets('$action before and after scheduling PLAY_AT', (tester) async {
      start();
      session.attachSpace(credentials(SessionMode.partyRoom));
      socket.receive('LOAD_MEDIA', episode.toJson());
      await tester.pump();
      socket.receive('BARRIER_STATUS', {'ready_count': 1, 'target_count': 2});
      final state = {
        'action': action,
        'position_ms': 41000,
        'is_playing': action != 'PAUSE',
        'speed': 1.5,
      };
      socket.receive('PLAY_STATE', state);
      await tester.pump();
      expect(session.isWaitingRoomReady, isTrue);
      expect(session.barrierProgress?.readyCount, 1);
      expect(player.state.playing, isFalse);
      socket.receive('PLAY_AT', {
        'target_server_ts': 10500,
        'position_ms': 6200,
        'speed': 2,
        'base_speed': 1.5,
      });
      socket.receive('PLAY_STATE', state);
      await tester.pump();
      final scheduled = action == 'SPEED';
      expect(session.isWaitingRoomReady, scheduled);
      expect(session.barrierProgress?.readyCount, scheduled ? 1 : null);
      expect(player.state.rate, 1.5);
      if (scheduled) {
        expect(player.state.playing, isFalse);
        expect(local.currentPositionMs, episode.startPositionMs);
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(session.isWaitingRoomReady, isFalse);
      expect(session.barrierProgress, isNull);
      expect(player.state.playing, action != 'PAUSE');
      expect(player.state.rate, 1.5);
      expect(local.currentPositionMs, scheduled ? 6200 : 41000);
      await finish();
    });
  }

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
    socket.receive('ROOM_SNAPSHOT', {'media': episode.toJson()});
    await tester.pump();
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
    socket.receive('ROOM_SNAPSHOT', {'media': episode.toJson()});
    await tester.pump();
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

  testWidgets(
      'SYNC_TICK starts at 300, resets at 200 and smooths lag over 2000 ms',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    session.attachSpace(credentials(SessionMode.partyRoom));
    socket.receive('ROOM_SNAPSHOT', {'media': episode.toJson()});
    await tester.pump();
    await player.play();
    await tester.pump();
    // 100 ms of transit at 2x moves the 9800 ms anchor to 10000 ms.
    for (final (position, rate, expected) in [
      (9700, 2.1, 9700),
      (9701, 2.1, 9701),
      (9799, 2.1, 9799),
      (9800, 2.0, 9800),
      (10300, 1.9, 10300),
      (10299, 1.9, 10299),
      (10201, 1.9, 10201),
      (10200, 2.0, 10200),
      (8001, 2.1, 8001),
      (8000, 2.16, 8000),
      (7999, 2.16, 7999),
      (5500, 2.16, 5500),
      (5499, 2.0, 10000),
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
