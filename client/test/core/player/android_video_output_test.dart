import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync/test_socket.dart';
import 'test_player.dart';

class _Streams extends Fake implements PlayerStream {
  @override
  Stream<Duration> get buffer => const Stream.empty();
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  Stream<double> get bufferingPercentage => const Stream.empty();
  final logs = StreamController<PlayerLog>.broadcast();
  final playback = StreamController<bool>.broadcast();
  final completions = StreamController<bool>.broadcast();

  @override
  Stream<bool> get completed => completions.stream.distinct();

  @override
  Stream<PlayerLog> get log => logs.stream;

  @override
  Stream<bool> get playing => playback.stream;
}

class _AndroidPlayer extends Fake implements NativePlayer {
  @override
  final _Streams stream = _Streams();
  @override
  PlayerState state = const PlayerState();
  final writes = <String>[];
  final bufferWrites = <String>[];
  final properties = {'vo': 'gpu', 'hwdec': 'no', 'vid': 'no'};
  Future<void> Function(String)? onOutput;
  Future<void> Function(String)? onConfigured;
  Completer<void>? seekReply;
  bool reportPosition = true;

  void log(String text, {String prefix = 'vo/gpu'}) {
    stream.logs.add(PlayerLog(prefix: prefix, level: 'error', text: text));
  }

  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    writes.add('seek=${duration.inMilliseconds}');
    await seekReply?.future;
    if (reportPosition) state = state.copyWith(position: duration);
    stream.completions.add(false);
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    state = state.copyWith(rate: rate);
  }

  @override
  Future<void> play({bool synchronized = true}) async {
    state = state.copyWith(playing: true);
    stream.playback.add(true);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    state = state.copyWith(playing: false);
    stream.playback.add(false);
  }

  @override
  Future<void> observeProperty(
      String property, Future<void> Function(String) fn,
      {bool waitForInitialization = true}) async {
    if (property == 'vo-configured') {
      onConfigured = fn;
      await fn('no');
      return;
    }
    expectSync(property, 'vo');
    expectSync(onOutput, isNull);
    onOutput = fn;
    // libmpv sends the current value when observation starts.
    await fn(properties[property]!);
  }

  @override
  Future<void> unobserveProperty(String property,
      {bool waitForInitialization = true}) async {
    if (property == 'vo-configured') {
      onConfigured = null;
      return;
    }
    expect(property, 'vo');
    onOutput = null;
  }

  @override
  Future<void> setProperty(String property, String value,
      {bool waitForInitialization = true}) async {
    final target =
        const {'vo', 'vid', 'hwdec'}.contains(property) ? writes : bufferWrites;
    target.add('$property=$value');
    properties[property] = value;
    if (property == 'vo') await onOutput!(value);
  }
}

void main() {
  const gpuFailure = 'Failed initializing any suitable GPU context!';
  const recovery = ['vo=mediacodec_embed', 'hwdec=mediacodec', 'vid=1'];
  late _AndroidPlayer native;
  late Player player;
  late LocalPlayerController local;

  void start(TargetPlatform platform,
      {VideoPreferencesController? preferences}) {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = platform;
    native = _AndroidPlayer();
    player = Player(platformPlayer: native);
    local = LocalPlayerController(
        player: player,
        videoPreferences: preferences,
        resolveStream: (_) async => source);
    debugDefaultTargetPlatformOverride = null;
    addTearDown(() async {
      await native.stream.logs.close();
      await native.stream.playback.close();
      await native.stream.completions.close();
    });
  }

  test('Android serializes pure-memory cache, reconnect, suspend and resume',
      () async {
    final preferences = VideoPreferencesController();
    addTearDown(preferences.dispose);
    start(TargetPlatform.android, preferences: preferences);
    addTearDown(local.dispose);
    final pause = local.setBackgroundPrefetchSuspended(true);
    final resume = local.setBackgroundPrefetchSuspended(false);
    await Future.wait([pause, resume]);
    List<String> expected(bool suspended) => [
          'cache-on-disk=no',
          'cache=yes',
          'demuxer-donate-buffer=yes',
          'force-seekable=yes',
          'network-timeout=15',
          'stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,reconnect_on_network_error=1',
          'demuxer-max-bytes=33554432',
          'demuxer-max-back-bytes=16777216',
          'cache-secs=${suspended ? 0 : 30}',
          'demuxer-readahead-secs=${suspended ? 0 : 15}',
          'demuxer-hysteresis-secs=20',
        ];
    expect(native.bufferWrites,
        [...expected(false), ...expected(true), ...expected(false)]);
    await local.setBackgroundPrefetchSuspended(true);
    await preferences.update(
        preferences.value.copyWith(bufferProfile: VideoBufferProfile.high));
    await local.setBackgroundPrefetchSuspended(true);
    expect(native.properties['demuxer-max-bytes'], '67108864');
    expect(native.properties['demuxer-max-back-bytes'], '25165824');
    expect(native.properties['cache-secs'], '0');
    expect(native.properties['demuxer-readahead-secs'], '0');
    await local.setBackgroundPrefetchSuspended(false);
    expect(native.properties['cache-secs'], '60');
    expect(native.properties['demuxer-readahead-secs'], '30');
    expect(local.player.platform, same(native));
    expect(native.writes, isEmpty);
  });

  for (final message in [
    'eglCreateContext: EGL_BAD_ATTRIBUTE',
    'Could not create EGL context for GLES 2.x +!',
    gpuFailure,
  ]) {
    test('Android recovers once on the original player for $message', () async {
      start(TargetPlatform.android);
      native.log('Could not create a GL context.');
      native.log(gpuFailure, prefix: 'ffmpeg');
      await pumpEventQueue();
      expect(native.writes, isEmpty);
      native.log(message, prefix: 'vo/gpu/opengl');
      native.log(message, prefix: 'vo/gpu/opengl');
      await pumpEventQueue();
      expect(native.writes, recovery);
      native.log(gpuFailure);
      await pumpEventQueue();
      expect(local.player, same(player));
      expect(local.player.platform, same(native));
      expect(native.writes, recovery);
      expect(native.properties['vid'], '1');
      local.dispose();
      expect(native.onOutput, isNull);
    });
  }

  test('Android leaves a detached Surface alone and restores a new GPU output',
      () async {
    start(TargetPlatform.android);
    native.log(gpuFailure);
    await pumpEventQueue();
    await native.onOutput!('null');
    expect(native.writes, recovery);
    await native.onOutput!('gpu');
    expect(native.writes, [...recovery, ...recovery]);
    local.dispose();
  });

  test('a lost barrier seek is restored once, even if the Surface reattaches',
      () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10250);
    native.log(gpuFailure);
    await pumpEventQueue();
    expect(native.writes, recovery);
    await native.onConfigured!('yes');
    expect(native.onConfigured, isNull);
    const restored = [...recovery, 'seek=10250'];
    expect(native.writes, restored);
    await native.onOutput!('null');
    await native.onOutput!('gpu');
    expect(native.writes, [...restored, ...recovery]);
    local.dispose();
  });

  test('the most recent position wins over an earlier resume point', () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.state = const PlayerState(position: Duration(seconds: 20));
    native.log(gpuFailure);
    await pumpEventQueue();
    await native.onConfigured!('yes');
    expect(native.writes, [...recovery, 'seek=20000']);
    native.state = const PlayerState();
    local.dispose();
  });

  test('same-episode user seeks replace the lost seek, including zero',
      () async {
    start(TargetPlatform.android);
    final seeks = <int>[];
    local.onUserSeek = seeks.add;
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    await local.seekByUser(const Duration(seconds: 25));
    await local.seekByUser(Duration.zero);
    await player.play();
    await native.onConfigured!('yes');
    await pumpEventQueue();
    expect(native.writes, [...recovery, 'seek=25000', 'seek=0', 'seek=0']);
    expect(local.currentPositionMs, 0);
    expect(local.isPlaying, isTrue);
    expect(seeks, [25000, 0]);
    local.dispose();
  });

  test('explicit remote SEEK at zero replaces the pending EGL resume target',
      () async {
    start(TargetPlatform.android);
    addTearDown(local.dispose);
    final socket = TestSocket();
    final session =
        SyncSessionController(localPlayer: local, createClient: (_) => socket);
    addTearDown(session.dispose);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    session.attachSpace(const SpaceCredentials(
      serverBaseUrl: 'https://relay.test',
      spaceId: 'room',
      spaceName: 'Test',
      mode: SessionMode.duoPrivate,
      deviceId: 'me',
      nickname: '我',
      token: '',
    ));
    native.state = native.state.copyWith(duration: const Duration(hours: 1));
    socket.receive('ROOM_SNAPSHOT', {
      'media': episode.toJson(),
      'position_ms': 10000,
    });
    await pumpEventQueue();
    expect(native.writes, ['seek=10000']);
    native.writes.clear();
    native.log(gpuFailure);
    await pumpEventQueue();
    socket.receive('PLAY_STATE',
        {'action': 'SEEK', 'position_ms': 0, 'is_playing': false});
    await pumpEventQueue();
    await native.onConfigured!('yes');
    await pumpEventQueue();
    expect(native.writes, [...recovery, 'seek=0', 'seek=0']);
    expect(local.currentPositionMs, 0);
    expect(socket.sent, isEmpty);
  });

  test('a remote seek and pause supersede the pending user position', () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    await player.play();
    await local.seekByUser(const Duration(seconds: 25));
    await local.runRemoteAction(() async {
      await local.player.seek(const Duration(seconds: 42));
      await local.player.pause();
    });
    // Losing the video track resets time-pos before the output is ready.
    native.state = native.state.copyWith(position: Duration.zero);
    await native.onConfigured!('yes');
    await pumpEventQueue();
    expect(
        native.writes, [...recovery, 'seek=25000', 'seek=42000', 'seek=42000']);
    expect(local.currentPositionMs, 42000);
    expect(local.isPlaying, isFalse);
    local.dispose();
  });

  test('output readiness cannot queue an old seek behind a pending remote seek',
      () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    native.seekReply = Completer<void>();
    final remote = local
        .runRemoteAction(() => local.player.seek(const Duration(seconds: 42)));
    await native.onConfigured!('yes');
    native.seekReply!.complete();
    await remote;
    expect(native.writes, [...recovery, 'seek=42000']);
    expect(local.currentPositionMs, 42000);
    local.dispose();
  });

  test('a remote pause alone keeps the pending seek and stays paused',
      () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    await player.play();
    native.log(gpuFailure);
    await pumpEventQueue();
    await local.runRemoteAction(player.pause);
    await native.onConfigured!('yes');
    await pumpEventQueue();
    expect(local.currentPositionMs, 10000);
    expect(local.isPlaying, isFalse);
    local.dispose();
  });

  test('a remote seek reply can precede the position notification', () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    native.reportPosition = false;
    await local
        .runRemoteAction(() => local.player.seek(const Duration(seconds: 42)));
    native.state = const PlayerState(position: Duration(seconds: 42));
    await native.onConfigured!('yes');
    expect(native.writes, [...recovery, 'seek=42000', 'seek=42000']);
    local.dispose();
  });

  testWidgets('recovery suppresses callbacks through seek reply and 350 ms',
      (tester) async {
    start(TargetPlatform.android);
    final seeks = <int>[];
    final playback = <bool>[];
    local.onUserSeek = seeks.add;
    local.onUserPlayPause = playback.add;
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await tester.pump();
    native.seekReply = Completer<void>();
    await native.onConfigured!('yes');
    expect(native.writes, [...recovery, 'seek=10000']);
    await tester.pump(const Duration(seconds: 1));
    expect(local.inRemoteGuard, isTrue);
    native.stream.playback.add(true);
    await tester.pump();
    native.seekReply!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 349));
    native.stream.playback.add(false);
    await tester.pump();
    expect(local.inRemoteGuard, isTrue);
    expect(playback, isEmpty);
    expect(seeks, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.inRemoteGuard, isFalse);
    await player.play();
    await tester.pump();
    expect(playback, [true]);
    local.dispose();
  });

  test('disposing before an EGL error cancels Android recovery', () async {
    start(TargetPlatform.android);
    local.dispose();
    native.log(gpuFailure);
    await pumpEventQueue();
    expect(native.writes, isEmpty);
    expect(native.stream.logs.hasListener, isFalse);
  });

  test('a cancelled open cannot replay its seek on the next output', () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    local.cancelPendingOpen();
    await native.onConfigured!('yes');
    expect(native.writes, recovery);
    expect(native.onConfigured, isNull);
    local.dispose();
  });

  test('dispose unregisters both pending output observers', () async {
    start(TargetPlatform.android);
    local.currentMedia = episode.copyWith(startPositionMs: 10000);
    native.log(gpuFailure);
    await pumpEventQueue();
    expect(native.writes, recovery);
    local.dispose();
    expect(native.onConfigured, isNull);
    expect(native.onOutput, isNull);
  });

  for (final platform
      in TargetPlatform.values.where((p) => p != TargetPlatform.android)) {
    test('$platform keeps its native renderer on GPU errors', () async {
      start(platform);
      native.log(gpuFailure);
      await pumpEventQueue();
      expect(native.stream.logs.hasListener, isFalse);
      expect(native.writes, isEmpty);
      local.dispose();
    });
  }
}
