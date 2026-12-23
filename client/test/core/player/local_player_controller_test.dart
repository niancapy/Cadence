import 'dart:async';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_player.dart';
import '../sync/test_socket.dart';

class MemoryHistory implements LocalHistoryStore {
  SharedMediaDescriptor? saved;

  @override
  Future<SharedMediaDescriptor?> load() async => saved;

  @override
  Future<void> save(SharedMediaDescriptor media) async => saved = media;
}

void main() {
  testWidgets('suspension cancels pending playback and restores volume once',
      (tester) async {
    final platform = TestPlayer();
    final player = Player(platformPlayer: platform);
    final history = MemoryHistory();
    final pending = Completer<void>();
    final local = LocalPlayerController(
        player: player,
        historyStore: history,
        resolveStream: (desc) async {
          if (desc.mediaId == 'slow') await pending.future;
          return source;
        });
    addTearDown(() async {
      local.dispose();
      await player.dispose();
    });
    await local.openAndPlaySolo(episode);
    await player.setVolume(37);
    await player.seek(const Duration(seconds: 9));
    final opening = local.openAndPlaySolo(SharedMediaDescriptor.fromJson(
        {...episode.toJson(), 'media_id': 'slow'}));
    await tester.pump();
    await local.suspendForCrossMedia();
    pending.complete();
    await opening;
    await local.suspendForCrossMedia();
    expect(platform.opened, hasLength(1));
    expect(player.state.playing, isFalse);
    expect(player.state.volume, 0);
    expect(history.saved?.startPositionMs, 9000);
    await local.prepareForSyncBarrier(episode);
    expect(player.state.volume, 37);
    expect(player.state.playing, isFalse);
    expect(platform.opened, hasLength(1));
    await player.setVolume(0);
    await local.suspendForCrossMedia();
    await local.openAndPlaySolo(episode);
    expect(player.state.playing, isTrue);
    expect(player.state.volume, 0);
  });

  testWidgets(
      'solo speed follows changes without overriding room playback or an explicit seek',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = VideoPreferencesController();
    await preferences.update(
        const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false));
    final player = Player(platformPlayer: TestPlayer());
    final local = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
      videoPreferences: preferences,
      historyStore: MemoryHistory()
        ..saved = episode.copyWith(startPositionMs: 7300),
    );
    final socket = TestSocket();
    final session =
        SyncSessionController(localPlayer: local, createClient: (_) => socket);
    await session.loadMedia(episode);
    expect(local.currentPositionMs, 0);
    expect(player.state.rate, 1.5);
    await local.setTemporarySpeed(2);
    expect(player.state.rate, 2);
    expect(local.baseSpeed, 1.5);
    expect(preferences.value.defaultSpeed, 1.5);
    await local.clearTemporarySpeed();
    expect(player.state.rate, 1.5);
    await preferences.update(preferences.value.copyWith(defaultSpeed: 1.25));
    expect(player.state.rate, 1.25);
    await session.loadMedia(episode.copyWith(startPositionMs: 123));
    expect(local.currentPositionMs, 123);
    session.attachSpace(const SpaceCredentials(
        serverBaseUrl: 'https://relay.test',
        spaceId: 'room',
        spaceName: '影院',
        mode: SessionMode.partyRoom,
        deviceId: 'me',
        nickname: '甲',
        token: 'fixture'));
    socket.receive('ROOM_SNAPSHOT',
        {'space_kind': 'PARTY_ROOM', 'media': episode.toJson(), 'speed': 0.75});
    await tester.pump();
    await preferences.update(preferences.value.copyWith(defaultSpeed: 2));
    expect(local.baseSpeed, 0.75);
    expect(player.state.rate, 0.75);
    expect(socket.sent, isEmpty);
    session.detachToSoloMode();
    await session.loadMedia(episode);
    expect(player.state.rate, 2);
    session.dispose();
    local.dispose();
    preferences.dispose();
    await player.dispose();
  });
  testWidgets('guard lasts until 350 ms after the last overlapping action',
      (tester) async {
    final player = Player(platformPlayer: TestPlayer());
    final local = LocalPlayerController(
        player: player, resolveStream: (_) async => source);
    final events = <bool>[];
    local.onUserPlayPause = events.add;
    final pending = Completer<void>();
    final first = local.runRemoteAction(() => pending.future);
    await local.runRemoteAction(player.play);
    await tester.pump(const Duration(seconds: 1));
    await player.pause();
    await tester.pump();
    expect(local.inRemoteGuard, isTrue);
    pending.complete();
    await first;
    await tester.pump(const Duration(milliseconds: 349));
    await player.play();
    await tester.pump();
    expect(events, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await player.pause();
    await tester.pump();
    expect(events, [false]);
    local.dispose();
    await player.dispose();
  });

  testWidgets(
      'offline MP4 passes headers, saves at 8 s and resumes only the same source',
      (tester) async {
    final platform = TestPlayer();
    final player = Player(platformPlayer: platform);
    final history = MemoryHistory();
    final local = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
      historyStore: history,
    );
    await local.openAndPlaySolo(episode);
    expect(platform.opened.single.uri, contains('episode.mp4'));
    expect(platform.opened.single.httpHeaders,
        {'Referer': 'https://example.org/', 'X-Custom': 'One Two'});
    expect(player.state.playing, isTrue);
    await local.setSpeedByUser(1.5);
    expect(player.state.rate, 1.5);
    await player.seek(const Duration(milliseconds: 754000));
    await tester.pump(const Duration(milliseconds: 7999));
    expect(history.saved, isNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect((await local.loadSavedSoloProgress())?.startPositionMs, 754000);
    local.dispose();

    final next = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
      historyStore: history,
    );
    await next.openAndPlaySolo(episode);
    expect(player.state.position, const Duration(milliseconds: 754000));
    await next.openAndPlaySolo(episode.copyWith(startPositionMs: 123));
    expect(player.state.position, const Duration(milliseconds: 123));
    await next.seekByUser(Duration.zero);
    expect(history.saved?.startPositionMs, 0);
    await next.seekByUser(const Duration(seconds: 10));
    expect(history.saved?.startPositionMs, 10000);
    await next.openAndPlaySolo(
        SharedMediaDescriptor.fromJson({...episode.toJson(), 'line_index': 2}));
    expect(player.state.position, Duration.zero);
    next.dispose();
    await player.dispose();
  });

  test('malformed local JSON cannot block a fresh Solo stream', () async {
    SharedPreferences.setMockInitialValues({'cadence_solo_last_media': '{'});
    final player = Player(platformPlayer: TestPlayer()..hasDuration = false);
    final local = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
    );
    await local.openAndPlaySolo(episode);
    expect(player.state.playing, isTrue);
    expect(local.currentPositionMs, 0);
    local.dispose();
    await player.dispose();
  });

  test('preferences retain the legacy key and logical coordinates only',
      () async {
    SharedPreferences.setMockInitialValues({
      'cadence_solo_last_media':
          '{"plugin_id":"p","media_id":"m","ep_id":"1","start_position_ms":345}',
    });
    const store = LocalHistoryStore();
    expect((await store.load())?.startPositionMs, 345);
    await store.save(episode.copyWith(startPositionMs: 678));
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getString('cadence_solo_last_media'), isNot(contains('Referer')));
    expect((await store.load())?.startPositionMs, 678);
    expect((await store.load())?.episodeTitle, '第一集');
  });
}
