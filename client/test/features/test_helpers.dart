import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:media_kit/media_kit.dart';

/// Headless in-memory `Player` double for Flutter Widget tests (avoids native libmpv).
class FakePlayerStream implements PlayerStream {
  final StreamController<bool> playingCtrl = StreamController<bool>.broadcast();
  final StreamController<Duration> positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> durationCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<double> volumeCtrl =
      StreamController<double>.broadcast();
  final StreamController<double> rateCtrl =
      StreamController<double>.broadcast();
  final StreamController<bool> completedCtrl =
      StreamController<bool>.broadcast();

  @override
  Stream<bool> get playing => playingCtrl.stream;

  @override
  Stream<Duration> get position => positionCtrl.stream;

  @override
  Stream<Duration> get duration => durationCtrl.stream;

  @override
  Stream<double> get volume => volumeCtrl.stream;

  @override
  Stream<double> get rate => rateCtrl.stream;

  @override
  Stream<bool> get completed => completedCtrl.stream;

  Future<void> close() async {
    await playingCtrl.close();
    await positionCtrl.close();
    await durationCtrl.close();
    await volumeCtrl.close();
    await rateCtrl.close();
    await completedCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => const Stream<dynamic>.empty();
}

class FakePlayer implements Player {
  PlayerState _state;
  int openCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int seekCalls = 0;
  final volumeChanges = <double>[];
  final FakePlayerStream _stream = FakePlayerStream();

  FakePlayer({
    bool playing = false,
    Duration position = const Duration(minutes: 1, seconds: 12),
    Duration duration = const Duration(minutes: 9, seconds: 56),
    double volume = 100.0,
    double rate = 1.0,
  }) : _state = PlayerState(
          playing: playing,
          position: position,
          duration: duration,
          volume: volume,
          rate: rate,
        );

  @override
  PlayerState get state => _state;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    openCalls++;
    _state = _state.copyWith(
      playing: play,
      duration: _state.duration == Duration.zero
          ? const Duration(minutes: 9, seconds: 56)
          : _state.duration,
    );
    _stream.durationCtrl.add(_state.duration);
    _stream.playingCtrl.add(play);
  }

  @override
  Future<void> play() async {
    playCalls++;
    _state = _state.copyWith(playing: true);
    _stream.playingCtrl.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _state = _state.copyWith(playing: false);
    _stream.playingCtrl.add(false);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _state = PlayerState(volume: _state.volume, rate: _state.rate);
    _stream.playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls++;
    _state = _state.copyWith(position: position);
    _stream.positionCtrl.add(position);
  }

  @override
  Future<void> setRate(double rate) async {
    _state = _state.copyWith(rate: rate);
    _stream.rateCtrl.add(rate);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeChanges.add(volume);
    _state = _state.copyWith(volume: volume);
    _stream.volumeCtrl.add(volume);
  }

  @override
  Future<void> dispose() async {
    await _stream.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class DelayedStopPlayer extends FakePlayer {
  final stopping = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> stop() async {
    if (!stopping.isCompleted) {
      stopping.complete();
      await release.future;
    }
    await super.stop();
  }
}

/// Real `SyncSessionController` with deterministic state injection for headless Widget tests.
class TestSyncSessionController extends SyncSessionController {
  final StreamController<FloatingBubbleItem> _testBubbleCtrl =
      StreamController<FloatingBubbleItem>.broadcast();
  final StreamController<DuoReactionEvent> _testDuoReactionCtrl =
      StreamController<DuoReactionEvent>.broadcast();

  int forceStartCount = 0;
  int resyncCount = 0;
  int pokeCount = 0;
  final List<SharedMediaDescriptor> loadedDescriptors = [];
  final List<({DuoReactionKind kind, String text})> sentDuoReactions = [];
  final List<({String? spaceName, String? description, String? controlMode})>
      roomSettingsUpdates = [];
  final List<String> transferredPresenters = [];

  String? _overrideRoomDescription;
  String? _overridePresenterId;
  String? _overridePauseReason;

  TestSyncSessionController({required super.localPlayer});

  @override
  Stream<FloatingBubbleItem> get incomingBubbles => _testBubbleCtrl.stream;

  @override
  Stream<DuoReactionEvent> get incomingDuoReactions =>
      _testDuoReactionCtrl.stream;

  @override
  String get roomDescription =>
      _overrideRoomDescription ?? super.roomDescription;

  @override
  String get presenterId => _overridePresenterId ?? super.presenterId;

  @override
  String get pauseReason => _overridePauseReason ?? super.pauseReason;

  void applyState({
    SessionMode? mode,
    SpaceCredentials? activeCredentials,
    String? spaceName,
    String? roomDescription,
    bool? isRoomLocked,
    String? controlMode,
    String? hostDeviceId,
    String? presenterId,
    String? pauseReason,
    String? timekeeperId,
    List<RoomMemberPresence>? members,
    BarrierProgress? barrierProgress,
    bool? isWaitingRoomReady,
    bool? isDetached,
    String? latestNotice,
  }) {
    if (mode != null) this.mode = mode;
    if (activeCredentials != null) this.activeCredentials = activeCredentials;
    if (spaceName != null) this.spaceName = spaceName;
    if (roomDescription != null) _overrideRoomDescription = roomDescription;
    if (isRoomLocked != null) this.isRoomLocked = isRoomLocked;
    if (controlMode != null) this.controlMode = controlMode;
    if (hostDeviceId != null) this.hostDeviceId = hostDeviceId;
    if (presenterId != null) _overridePresenterId = presenterId;
    if (pauseReason != null) _overridePauseReason = pauseReason;
    if (timekeeperId != null) this.timekeeperId = timekeeperId;
    if (members != null) this.members = members;
    if (barrierProgress != null) this.barrierProgress = barrierProgress;
    if (isWaitingRoomReady != null) {
      this.isWaitingRoomReady = isWaitingRoomReady;
    }
    if (isDetached != null) this.isDetached = isDetached;
    if (latestNotice != null) this.latestNotice = latestNotice;
    notifyListeners();
  }

  void emitIncomingBubble(FloatingBubbleItem item) {
    _testBubbleCtrl.add(item);
  }

  void emitIncomingDuoReaction(DuoReactionEvent event) {
    _testDuoReactionCtrl.add(event);
  }

  @override
  void sendDuoReaction(DuoReactionKind kind, {String text = ''}) {
    sentDuoReactions.add((kind: kind, text: text));
    super.sendDuoReaction(kind, text: text);
  }

  @override
  void updateRoomSettings({
    String? spaceName,
    String? name,
    String? description,
    String? controlMode,
  }) {
    final title = name ?? spaceName;
    roomSettingsUpdates.add((
      spaceName: title,
      description: description,
      controlMode: controlMode,
    ));
    if (title != null && title.trim().isNotEmpty) this.spaceName = title.trim();
    if (description != null) _overrideRoomDescription = description.trim();
    if (controlMode != null) this.controlMode = controlMode;
    super.updateRoomSettings(
      spaceName: spaceName,
      name: name,
      description: description,
      controlMode: controlMode,
    );
    notifyListeners();
  }

  @override
  void transferPresenter(String targetDeviceId) {
    if (!canTransferPresenter || targetDeviceId.trim().isEmpty) return;
    transferredPresenters.add(targetDeviceId);
    _overridePresenterId = targetDeviceId;
    super.transferPresenter(targetDeviceId);
    notifyListeners();
  }

  @override
  Future<void> loadMedia(
    SharedMediaDescriptor descriptor, {
    bool allowAutoResume = true,
  }) async {
    loadedDescriptors.add(descriptor);
    localPlayer.currentMedia = descriptor;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    localPlayer.notifyListeners();
    notifyListeners();
  }

  @override
  void forceStartBarrier() {
    forceStartCount++;
    isWaitingRoomReady = false;
    barrierProgress = null;
    notifyListeners();
  }

  @override
  void resyncToRoom() {
    resyncCount++;
    super.resyncToRoom();
  }

  @override
  void sendDuoPoke() {
    pokeCount++;
    super.sendDuoPoke();
  }

  @override
  void dispose() {
    _testBubbleCtrl.close();
    _testDuoReactionCtrl.close();
    super.dispose();
  }
}

LocalPlayerController createTestLocalPlayer({
  FakePlayer? player,
  SharedMediaDescriptor? initialMedia,
}) {
  final fakePlayer = player ?? FakePlayer();
  final ctrl = LocalPlayerController(
    player: fakePlayer,
    resolveStream: (_) async => const PlayStreamSource(
      url: 'https://example.invalid/stream.m3u8',
      format: 'hls',
    ),
  );
  ctrl.currentMedia = initialMedia;
  return ctrl;
}
