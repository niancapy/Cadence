import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/test_helpers.dart';
import 'test_player.dart';

class _BufferingPlayer extends TestPlayer {
  void reportDuration(Duration value) => durationController.add(value);
  void startBuffering() => bufferingController.add(true);
}

class _DelayedPlayer extends FakePlayer {
  final release = Completer<void>();
  final opening = Completer<void>();

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    expect(play, isFalse);
    await super.open(playable, play: play);
    if (opening.isCompleted) return;
    opening.complete();
    await release.future;
  }
}

class _LateNativeOpen extends FakePlayer {
  final opening = Completer<void>();
  final release = Completer<void>();
  bool loaded = false;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opening.complete();
    await release.future;
    await super.open(playable, play: play);
    loaded = true;
  }

  @override
  Future<void> stop() async {
    await super.stop();
    loaded = false;
  }
}

class _DelayedMute extends FakePlayer {
  _DelayedMute() : super(playing: true, volume: 72);

  final muting = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> setVolume(double volume) async {
    if (volume == 0 && !muting.isCompleted) {
      muting.complete();
      await release.future;
    }
    await super.setVolume(volume);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  LocalPlayerController start(Player player, {ResolveStreamCallback? resolve}) {
    final local = LocalPlayerController(
        player: player, resolveStream: resolve ?? (_) async => source);
    addTearDown(() async {
      local.dispose();
      await player.dispose();
    });
    return local;
  }

  test('stop saves progress before clearing mpv and blocks stale controls',
      () async {
    final player = FakePlayer(playing: true, volume: 37);
    final local = start(player)..currentMedia = episode;
    await local.setTemporarySpeed(2);
    final stopping = local.stopPlayback();
    expect(local.isPlaying, isFalse);
    expect(player.pauseCalls, 1);
    await Future.wait([stopping, local.stopPlayback()]);
    expect(player.volumeChanges, [0, 37]);
    expect(player.stopCalls, 1);
    expect(player.state.position, Duration.zero);
    expect((await local.loadSavedSoloProgress())?.startPositionMs, 72000);
    expect(local.temporarySpeed, isNull);
    expect(await local.play(), isFalse);
    await local.seekByUser(const Duration(seconds: 2));
    await local.retryCurrentStream();
    expect([player.seekCalls, player.openCalls, player.playCalls], [0, 0, 0]);
  });

  test('in-flight seek and pause cannot publish user actions after exit',
      () async {
    final player = FakePlayer(playing: true);
    final local = start(player)..currentMedia = episode;
    final events = <Object>[];
    local.onUserSeek = events.add;
    local.onUserPlayPause = events.add;
    final seek = local.seekByUser(const Duration(seconds: 5));
    final pause = local.pauseByUser();
    await Future.wait([seek, pause, local.stopPlayback()]);
    expect(events, isEmpty);
    expect(player.stopCalls, 1);
  });

  for (final retry in [false, true]) {
    test('exit cancels pending ${retry ? 'retry' : 'resolve'} before open',
        () async {
      final resolving = Completer<void>();
      final result = Completer<PlayStreamSource>();
      final player = FakePlayer(playing: retry);
      final local = start(player, resolve: (_) {
        resolving.complete();
        return result.future;
      });
      if (retry) local.currentMedia = episode;
      final pending =
          retry ? local.retryCurrentStream() : local.openAndPlaySolo(episode);
      await resolving.future;
      await local.stopPlayback();
      await pending;
      result.complete(source);
      await pumpEventQueue();
      expect([player.openCalls, player.playCalls, player.stopCalls], [0, 0, 1]);
    });
  }

  test('native open finishing after exit never seeks or starts', () async {
    final player = _DelayedPlayer();
    final local = start(player);
    final pending =
        local.openAndPlaySolo(episode.copyWith(startPositionMs: 123));
    await player.opening.future;
    await local.stopPlayback();
    player.release.complete();
    await pending;
    expect([player.openCalls, player.playCalls, player.seekCalls], [1, 0, 0]);
    expect(player.stopCalls, 2);
    expect(player.state.playing, isFalse);
  });

  test('late open completion cannot stop a newer watch', () async {
    final player = _DelayedPlayer();
    final local = start(player);
    final pending = local.openAndPlaySolo(episode);
    await player.opening.future;
    await local.stopPlayback();
    await local.openAndPlaySolo(episode);
    player.release.complete();
    await pending;
    expect([player.openCalls, player.playCalls, player.stopCalls], [2, 1, 1]);
    expect(local.isPlaying, isTrue);
  });

  testWidgets('exit releases a pending duration wait before its timeout',
      (tester) async {
    final platform = _BufferingPlayer()..hasDuration = false;
    final local = start(Player(platformPlayer: platform));
    final pending =
        local.openAndPlaySolo(episode.copyWith(startPositionMs: 3000));
    await tester.pump();
    expect(platform.opened, hasLength(1));
    await local.stopPlayback();
    await pending;
    platform.reportDuration(const Duration(minutes: 3));
    await tester.pump();
    expect(platform.stops, 1);
    expect(platform.state.playing, isFalse);
    expect(platform.state.position, Duration.zero);
  });

  testWidgets('stop releases a pending room buffer wait and cancels the stall',
      (tester) async {
    final platform = _BufferingPlayer();
    final local = start(Player(platformPlayer: platform));
    await local.openAndPlaySolo(episode);
    platform.startBuffering();
    await tester.pump();
    expect(local.isBuffering, isTrue);
    final waiting = expectLater(
        local.waitForSyncBuffer(0, Completer<void>().future), throwsStateError);
    await local.stopPlayback();
    await waiting;
    await tester.pump(const Duration(seconds: 6));
    expect(local.isStalled, isFalse);
    expect(platform.stops, 1);
    expect(platform.state.playing, isFalse);
  });

  test('rapid re-entry waits for stop and restores the original volume',
      () async {
    final player = DelayedStopPlayer();
    await player.setVolume(41);
    final local = start(player)..currentMedia = episode;
    final stop = local.stopPlayback();
    await player.stopping.future;
    expect(player.state.volume, 0);
    final next = local.openAndPlaySolo(episode);
    await pumpEventQueue();
    expect(player.openCalls, 0);
    player.release.complete();
    await Future.wait([stop, next]);
    expect(player.state.volume, 41);
    expect(player.state.playing, isTrue);
    expect([player.openCalls, player.playCalls, player.stopCalls], [1, 1, 1]);
  });

  test('exit from a suspended video restores its pre-comic volume', () async {
    final player = FakePlayer(playing: true, volume: 23);
    final local = start(player)..currentMedia = episode;
    await local.suspendForCrossMedia();
    expect(player.state.volume, 0);
    await local.stopPlayback();
    expect(player.state.volume, 23);
    expect(player.stopCalls, 1);
  });

  test('P1-4 a late comic mute cannot overwrite the restored volume', () async {
    final player = _DelayedMute();
    final local = start(player)..currentMedia = episode;
    final switching = local.suspendForCrossMedia();
    await player.muting.future;
    final secondSwitch = local.suspendForCrossMedia();
    final stopping = local.stopPlayback();
    await pumpEventQueue();
    expect(player.stopCalls, 1);
    player.release.complete();
    await Future.wait([switching, secondSwitch, stopping]);
    expect(player.state.volume, 72);
    await local.openAndPlaySolo(episode);
    expect(player.state.volume, 72);
    expect(player.state.playing, isTrue);
  });

  test('P1-6 unload media accepted by native open after stop completed',
      () async {
    final player = _LateNativeOpen();
    final local = start(player);
    final opening = local.openAndPlaySolo(episode);
    await player.opening.future;
    await local.stopPlayback();
    expect(player.stopCalls, 1);
    player.release.complete();
    await opening;
    expect(player.loaded, isFalse);
    expect([player.playCalls, player.seekCalls, player.stopCalls], [0, 0, 2]);
    expect(local.currentMedia, isNull);
  });
}
