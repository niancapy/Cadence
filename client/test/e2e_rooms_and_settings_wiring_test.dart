import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/player/test_player.dart';
import 'loopback_server.dart';

void main() {
  late String base;
  final api = SpaceApiClient();

  setUpAll(() async {
    base = await startServer();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<SyncSessionController> connect(SpaceCredentials credentials,
      {List<WsEnvelope>? frames, ResolveStreamCallback? resolveStream}) async {
    final player = Player(platformPlayer: TestPlayer());
    final local = LocalPlayerController(
        player: player, resolveStream: resolveStream ?? (_) async => source);
    final session = SyncSessionController(
      localPlayer: local,
      createClient: (credentials) {
        final ws = WsClient.forSpace(credentials);
        if (frames != null) ws.messages.listen(frames.add);
        return ws;
      },
    );
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    session.attachSpace(credentials);
    await until('room snapshot', () => session.hasRoomSnapshot);
    return session;
  }

  Future<SpaceCredentials> join(SpaceCredentials owner, String id) =>
      api.joinSpaceByCode(
          serverBaseUrl: base,
          code: owner.inviteCode!,
          deviceId: id,
          nickname: '成员$id');

  Future<RoomSummaryItem> summary(SpaceCredentials credentials) async {
    final items = await api
        .fetchRoomSummaries(serverBaseUrl: base, spaces: [credentials]);
    return items[credentials.spaceId]!;
  }

  Future<void> playTogether(List<SyncSessionController> participants) async {
    await participants.first
        .loadMedia(episode.copyWith(startPositionMs: 12000));
    await until('all clients playing',
        () => participants.every((p) => p.localPlayer.player.state.playing));
  }

  Future<void> verifyOfflinePause(
      SpaceCredentials owner, List<SyncSessionController> participants) async {
    expect((await summary(owner)).isPlaying, isTrue);
    for (final session in participants) {
      session.detachToSoloMode();
    }
    await until('last socket closed',
        () async => (await summary(owner)).onlineCount == 0);
    final offline = await summary(owner);
    expect(offline.presenterId, isEmpty);
    expect(offline.isPlaying, isFalse);
    expect(offline.pauseReason, 'ALL_OFFLINE');
    final position = offline.lastMedia!.startPositionMs;
    expect(position, greaterThanOrEqualTo(12000));

    final frames = <WsEnvelope>[];
    final returning = await connect(owner, frames: frames);
    await until('paused media ready', () => !returning.isWaitingRoomReady);
    final snapshot = frames.singleWhere((e) => e.type == 'ROOM_SNAPSHOT');
    expect(snapshot.payload['pause_reason'], 'ALL_OFFLINE');
    expect(snapshot.payload['is_playing'], isFalse);
    expect(snapshot.payload['is_buffering'], isFalse);
    expect(snapshot.payload['position_ms'], position);
    expect(returning.pauseReason, 'ALL_OFFLINE');
    expect(returning.localPlayer.player.state.playing, isFalse);
    expect(returning.localPlayer.currentPositionMs, position);
    expect(returning.isDetached, isFalse);
    await until(
        'remote action cooldown', () => !returning.localPlayer.inRemoteGuard);
    final reasons = <String>[];
    returning.addListener(() => reasons.add(returning.pauseReason));
    await returning.localPlayer.player.play();
    await until('server resumed', () async => (await summary(owner)).isPlaying);
    expect(returning.pauseReason, isEmpty);
    expect(reasons, contains(''));
    expect((await summary(owner)).pauseReason, isEmpty);
  }

  for (final mode in [SessionMode.duoPrivate, SessionMode.partyRoom]) {
    Future<SpaceCredentials> createRoom() => api.createSpace(
        serverBaseUrl: base,
        mode: mode,
        deviceId: 'host',
        nickname: '房主',
        controlMode: 'CO_CONTROL');

    test('$mode pause during late join resolution settles before resume',
        () async {
      final owner = await createRoom();
      final host = await connect(owner);
      await playTogether([host]);
      final resolving = Completer<void>();
      final release = Completer<void>();
      final frames = <WsEnvelope>[];
      final guest = await connect(await join(owner, 'guest'), frames: frames,
          resolveStream: (_) async {
        if (!resolving.isCompleted) resolving.complete();
        await release.future;
        return source;
      });
      await resolving.future;
      await host.localPlayer.seekByUser(const Duration(seconds: 41));
      await until('host can pause', () => !host.localPlayer.inRemoteGuard);
      await host.localPlayer.player.pause();
      await until('pause while resolving',
          () => frames.any((e) => e.payload['action'] == 'PAUSE'));
      expect(guest.isWaitingRoomReady, isTrue);
      frames.clear();
      release.complete();
      await until('server acknowledged ready',
          () => frames.any((e) => e.type == 'ROSTER_UPDATE'));
      expect(guest.isWaitingRoomReady, isFalse);
      expect(guest.barrierProgress, isNull);
      expect(guest.localPlayer.currentPositionMs, 41000);
      expect(guest.localPlayer.isPlaying, isFalse);
      expect(frames.any((e) => e.type == 'PLAY_AT'), isFalse);
      await host.localPlayer.player.play();
      await until('guest received resume',
          () => frames.any((e) => e.payload['action'] == 'PLAY'));
      await until('resumed timekeeper tick',
          () => frames.any((e) => e.type == 'SYNC_TICK'));
      expect(guest.localPlayer.isPlaying, isTrue);
      expect(guest.isWaitingRoomReady, isFalse);
      await guest.localPlayer.seekByUser(const Duration(seconds: 66));
      await until('guest controls the resumed room',
          () => host.localPlayer.currentPositionMs == 66000);
    });

    for (final action in ['pause', 'seek']) {
      test('$mode host $action preserves guest boost until release', () async {
        final owner = await createRoom();
        final host = await connect(owner);
        final frames = <WsEnvelope>[];
        final guest = await connect(await join(owner, 'guest'), frames: frames);
        await playTogether([host, guest]);
        await host.localPlayer.setSpeedByUser(1.5);
        await until(
            'shared base speed', () => guest.localPlayer.baseSpeed == 1.5);
        await guest.localPlayer.setTemporarySpeed(2);
        await until(
            'host boosted', () => host.localPlayer.player.state.rate == 2);
        expect(host.timekeeperId, 'host');
        if (action == 'pause') {
          await until('host can pause', () => !host.localPlayer.inRemoteGuard);
          await host.localPlayer.player.pause();
          await until('guest paused', () => !guest.localPlayer.isPlaying);
        } else {
          await host.localPlayer.seekByUser(const Duration(seconds: 41));
          await until('guest received seek',
              () => guest.localPlayer.currentPositionMs == 41000);
        }
        await guest.localPlayer.clearTemporarySpeed();
        frames.clear();
        if (action == 'pause') {
          await host.localPlayer.player.play();
          await until('guest resumed', () => guest.localPlayer.isPlaying);
        }
        await until('next timekeeper tick',
            () => frames.any((frame) => frame.type == 'SYNC_TICK'));
        for (final local in [host.localPlayer, guest.localPlayer]) {
          expect(local.isPlaying, isTrue);
          expect(local.player.state.rate, 1.5);
          expect(local.baseSpeed, 1.5);
          expect(local.temporarySpeed, isNull);
        }
      });
    }

    test('$mode speed restore preserves late join scheduled start', () async {
      final owner = await createRoom();
      final host = await connect(owner);
      await playTogether([host]);
      await host.localPlayer.setSpeedByUser(1.5);
      await host.localPlayer.setTemporarySpeed(2);
      final frames = <WsEnvelope>[];
      final guest = await connect(await join(owner, 'guest'), frames: frames);
      await until('directed start',
          () => frames.any((frame) => frame.type == 'PLAY_AT'));
      expect(guest.isWaitingRoomReady, isTrue);
      expect(guest.localPlayer.temporarySpeed, 2);
      await host.localPlayer.clearTemporarySpeed();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(guest.localPlayer.isPlaying, isTrue);
      expect(guest.localPlayer.player.state.rate, 1.5);
      expect(guest.localPlayer.temporarySpeed, isNull);
      expect(guest.isWaitingRoomReady, isFalse);
      await guest.localPlayer.seekByUser(const Duration(seconds: 66));
      await until('guest can seek the room',
          () => host.localPlayer.currentPositionMs == 66000);
    });
  }

  test('cold switch to an empty room isolates the previous timeline', () async {
    final a = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.duoPrivate,
        deviceId: 'owner',
        nickname: '甲');
    final b = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.partyRoom,
        deviceId: 'owner',
        nickname: '甲');
    final frames = <WsEnvelope>[];
    final observer = await connect(await join(b, 'guest'), frames: frames);
    final senderFrames = <WsEnvelope>[];
    final client = await connect(a, frames: senderFrames);
    await playTogether([client]);
    client.attachSpace(b);
    await until('empty snapshot',
        () => client.hasRoomSnapshot && client.members.length == 2);
    await until('cooldown', () => !client.localPlayer.inRemoteGuard);
    expect(client.localPlayer.isPlaying, isFalse);
    await client.localPlayer.seekByUser(const Duration(seconds: 9));
    client.localPlayer.onUserPlayPause!(true);
    // The later settings frame fences all preceding messages on the same socket.
    client.updateRoomSettings(description: 'empty');
    await until(
        'settings broadcast',
        () =>
            observer.roomDescription == 'empty' &&
            client.roomDescription == 'empty');
    expect(senderFrames.where((e) => e.type == 'ERROR'), isEmpty);
    expect(frames.where((e) => e.type == 'PLAY_STATE' || e.type == 'ERROR'),
        isEmpty);
    expect(observer.localPlayer.currentPositionMs, 0);
    final empty = await summary(b);
    expect(empty.lastMedia, isNull);
    expect(empty.isPlaying, isFalse);
  });

  test('party settings, presenter succession, offline pause and leave',
      () async {
    final owner = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.partyRoom,
        deviceId: 'A',
        nickname: '房主',
        name: '周末影院',
        description: '周六晚八点',
        controlMode: 'HOST_ONLY');
    final a = await connect(owner);
    final member = await join(owner, 'B');
    expect(member.ownerId, 'A');
    expect(member.spaceName, '周末影院');
    expect(member.description, '周六晚八点');
    expect(member.controlMode, 'HOST_ONLY');
    final b = await connect(member);
    final c = await connect(await join(owner, 'C'));
    final initial = await summary(owner);
    expect(initial.status, RoomSummaryStatus.ok);
    expect(initial.spaceName, '周末影院');
    expect(initial.description, '周六晚八点');
    expect(initial.controlMode, 'HOST_ONLY');
    expect(initial.ownerId, 'A');
    expect(initial.ownerOnline, isTrue);
    expect(initial.presenterId, 'A');
    expect(initial.onlineCount, 3);
    expect(b.canControlRoom, isFalse);

    a.updateRoomSettings(
        spaceName: '午夜场', description: '每周五', controlMode: 'CO_CONTROL');
    await until(
        'settings broadcast',
        () => [a, b, c].every((p) =>
            p.spaceName == '午夜场' &&
            p.roomDescription == '每周五' &&
            p.controlMode == 'CO_CONTROL'));
    expect(b.canControlRoom, isTrue);
    a.updateRoomSettings(controlMode: 'HOST_ONLY');
    await until('partial settings', () => b.controlMode == 'HOST_ONLY');
    final changed = await summary(member);
    expect(changed.spaceName, '午夜场');
    expect(changed.description, '每周五');
    expect(changed.controlMode, 'HOST_ONLY');
    a.detachToSoloMode();
    await until('B succeeds A', () => b.isPresenter && c.presenterId == 'B');
    expect(b.canControlRoom, isTrue);
    expect(b.canManageRoom, isFalse);
    expect(b.ownerId, 'A');
    b.transferPresenter('C');
    await until('C takes over', () => b.presenterId == 'C' && c.isPresenter);
    expect(b.canControlRoom, isFalse);
    expect(c.canControlRoom, isTrue);
    a.attachSpace(owner);
    await until(
        'owner returns',
        () =>
            a.hasRoomSnapshot &&
            a.isPresenter &&
            b.presenterId == 'A' &&
            c.presenterId == 'A');
    expect(a.spaceName, '午夜场');
    expect(a.roomDescription, '每周五');
    await playTogether([a, b, c]);
    await verifyOfflinePause(owner, [a, b, c]);
    expect(await api.leaveSpace(member), isTrue);
    expect((await summary(member)).status, RoomSummaryStatus.unauthorized);
    expect((await summary(owner)).memberCount, 2);
    expect(await api.leaveSpace(owner), isFalse);
    expect((await summary(owner)).status, RoomSummaryStatus.ok);
  });

  test('locked duo echoes reactions at the current seq and pauses offline',
      () async {
    final owner = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.duoPrivate,
        deviceId: 'A',
        nickname: '甲');
    final left = <WsEnvelope>[];
    final right = <WsEnvelope>[];
    final a = await connect(owner, frames: left);
    final partner = await join(owner, 'B');
    final b = await connect(partner, frames: right);
    await until('paired roster',
        () => a.isRoomLocked && a.duoPartner?.isOnline == true);
    expect(b.isRoomLocked, isTrue);
    expect(a.presenterId, isEmpty);
    expect(b.presenterId, isEmpty);
    final pair = await summary(partner);
    expect(pair.presenterId, isEmpty);
    expect(pair.isLocked, isTrue);
    expect(pair.memberCount, 2);
    expect(pair.maxMembers, 2);
    await playTogether([a, b]);
    final seq = right.lastWhere((e) => e.type == 'PLAY_AT').seq;
    expect(seq, greaterThan(0));
    final whisper = '💕' * 48;
    for (final (sender, kind, text) in [
      (a, DuoReactionKind.heart, ''),
      (b, DuoReactionKind.hug, ''),
      (a, DuoReactionKind.whisper, whisper),
      (b, DuoReactionKind.whisper, '收到啦'),
    ]) {
      final echoes = Future.wait(
          [a.incomingDuoReactions.first, b.incomingDuoReactions.first]);
      sender.sendDuoReaction(kind, text: text);
      for (final event in await echoes.timeout(const Duration(seconds: 5))) {
        expect(event.kind, kind);
        expect(event.text, text);
        expect(event.senderId, sender.myDeviceId);
        expect(event.senderName, sender.myNickname);
      }
      for (final frames in [left, right]) {
        expect(frames.lastWhere((e) => e.type == 'DUO_REACTION').seq, seq);
      }
      expect(a.isDetached || b.isDetached, isFalse);
    }
    await verifyOfflinePause(owner, [a, b]);
    expect(await api.leaveSpace(partner), isFalse);
    expect((await summary(partner)).isLocked, isTrue);
  });
}
