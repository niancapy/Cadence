import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../plugin/plugin_models.dart';
import '../plugin/plugin_repository_service.dart';
import '../protocol/ws_models.dart';
import 'local_history_store.dart';
import 'video_preferences.dart';

typedef ResolveStreamCallback = Future<PlayStreamSource> Function(
  SharedMediaDescriptor descriptor,
);

/// Local-First playback foundation (`SessionMode.solo` works 100% standalone without any server).
/// Exposes user-driven event hooks so `SyncSessionController` can optionally attach/detach at runtime
/// without ever recreating the underlying `media_kit` `Player`!
class LocalPlayerController extends ChangeNotifier {
  final Player player;
  final ResolveStreamCallback resolveStream;

  static const Duration _guardCooldown = Duration(milliseconds: 350);
  final LocalHistoryStore historyStore;
  final VideoPreferencesController? videoPreferences;
  bool syncActive = false;
  double _defaultSpeed = 1.0;

  SharedMediaDescriptor? currentMedia;
  double baseSpeed = 1.0;
  double? temporarySpeed;
  double get effectiveSpeed => temporarySpeed ?? baseSpeed;

  int _remoteActions = 0;
  Timer? _cooldown;
  bool _disposed = false;
  int _openId = 0;
  int _playbackCycle = 0;
  int get playbackCycle => _playbackCycle;
  Completer<void>? _waitingForDuration;
  double? _volumeBeforeComic;
  Future<void>? _suspension;

  /// Optional callback wired when a sync session (`DUO_PRIVATE` or `PARTY_ROOM`) is attached.
  void Function(bool isPlaying)? onUserPlayPause;
  void Function(int positionMs)? onUserSeek;
  void Function(double speed)? onUserSpeedChange;

  StreamSubscription? _playingSub;
  StreamSubscription<PlayerLog>? _gpuErrors;
  NativePlayer? _fallbackPlayer;
  Duration? Function()? _outputSeek;
  Timer? _historySaveTimer;

  LocalPlayerController({
    required this.player,
    required this.resolveStream,
    this.historyStore = const LocalHistoryStore(),
    this.videoPreferences,
  }) {
    baseSpeed = _defaultSpeed = videoPreferences?.value.defaultSpeed ?? 1.0;
    videoPreferences?.addListener(_preferencesChanged);
    final native = player.platform;
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        native is NativePlayer) {
      _gpuErrors = player.stream.log
          .where((log) =>
              log.prefix.startsWith('vo/gpu') &&
              (log.text.contains('EGL_BAD_ATTRIBUTE') ||
                  log.text.contains('Could not create EGL context') ||
                  log.text.contains(
                      'Failed initializing any suitable GPU context')))
          .take(1)
          .listen((_) => _useMediaCodec(native));
    }

    _playingSub = player.stream.playing.listen((playing) {
      if (!inRemoteGuard) onUserPlayPause?.call(playing);
      _persistLocalProgress();
    });

    // Periodically save local watch progress every 8s for offline solo resume
    _historySaveTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _persistLocalProgress(),
    );
  }

  void _preferencesChanged() {
    final speed = videoPreferences!.value.defaultSpeed;
    if (speed == _defaultSpeed) return;
    _defaultSpeed = speed;
    if (syncActive) return;
    baseSpeed = speed;
    if (currentMedia != null) unawaited(player.setRate(speed));
    notifyListeners();
  }

  Future<void> _useMediaCodec(NativePlayer native) async {
    _fallbackPlayer = native;
    final openId = _openId;
    var resumeMs = currentMedia?.startPositionMs ?? 0;
    // mpv reports the current vo first. media_kit_video restores gpu on Surface reattachment.
    await native.observeProperty('vo', (output) async {
      if (_disposed || output != 'gpu') return;
      await native.setProperty('vo', 'mediacodec_embed');
      if (_disposed) return;
      await native.setProperty('hwdec', 'mediacodec');
      if (_disposed) return;
      // A failed GPU context leaves the video track disabled even after changing vo.
      await native.setProperty('vid', '1');
      if (_disposed || openId != _openId || resumeMs == 0) return;
      // EGL failure resets a pending seek. Seeking before the new output is ready can skip to the next keyframe.
      final position = currentPositionMs == 0
          ? Duration(milliseconds: resumeMs)
          : player.state.position;
      resumeMs = 0;
      _outputSeek = () => position;
      await native.observeProperty('vo-configured', (configured) async {
        if (_disposed || configured != 'yes') return;
        final target = _outputSeek?.call();
        _outputSeek = null;
        if (openId == _openId && target != null) {
          // The seek reply is delivered by the same mpv event loop.
          unawaited(runRemoteAction(() => player.seek(target)));
        }
        await native.unobserveProperty('vo-configured',
            waitForInitialization: false);
      }, waitForInitialization: false);
    }, waitForInitialization: false);
  }

  bool get inRemoteGuard => _remoteActions > 0 || _cooldown != null;

  int get currentPositionMs => player.state.position.inMilliseconds;
  bool get isPlaying => player.state.playing;

  /// Executes an operation driven by remote WebSocket signaling without firing local user callbacks.
  Future<void> runRemoteAction(Future<void> Function() action) async {
    final previous = _outputSeek;
    if (previous == null) return _runGuarded(action);

    // NativePlayer.seek emits completed=false even when time-pos lags.
    // A pause or rate change alone must retain the previous target.
    var sought = false;
    final subscription = player.stream.completed.listen((completed) {
      if (!completed) sought = true;
    });
    final before = player.state.position;
    Duration? target;
    _outputSeek = () {
      if (target != null) return target;
      final current = player.state.position;
      return _remoteActions > 0 || current == before ? null : current;
    };
    try {
      await _runGuarded(action);
      // Let the asynchronous completed stream deliver the seek notification.
      await Future<void>.value();
      if (player.state.position != before) {
        target = player.state.position;
      } else if (!sought) {
        target = previous();
      }
    } finally {
      await subscription.cancel();
    }
  }

  Future<void> _runGuarded(Future<void> Function() action) async {
    _remoteActions++;
    try {
      await action();
    } finally {
      _remoteActions--;
      if (_remoteActions == 0 && !_disposed) {
        _cooldown?.cancel();
        _cooldown = Timer(_guardCooldown, () => _cooldown = null);
      }
    }
  }

  Future<void> openAndPlaySolo(SharedMediaDescriptor descriptor) =>
      _open(descriptor, solo: true);

  Future<void> playResolvedMedia(SharedMediaDescriptor descriptor,
          {required PluginRepositoryService repository,
          bool forSync = false}) =>
      _open(descriptor, solo: !forSync, repository: repository);

  Future<void> prepareForSyncBarrier(SharedMediaDescriptor descriptor) =>
      _open(descriptor, solo: false);

  void cancelPendingOpen() {
    _openId++;
    final pending = _waitingForDuration;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> suspendForCrossMedia() async {
    cancelPendingOpen();
    _volumeBeforeComic ??= player.state.volume;
    baseSpeed = 1;
    // Issue the commands immediately, even if play state or disk I/O lags.
    final silence = _suspension = runRemoteAction(() async {
      await Future.wait(
          [player.setVolume(0), player.pause(), player.setRate(1)]);
    });
    await Future.wait([silence, _persistLocalProgress()]);
  }

  Future<void> restoreAfterCrossMedia() async {
    final volume = _volumeBeforeComic;
    if (volume == null) return;
    final suspension = _suspension;
    await suspension;
    if (_disposed || suspension != _suspension) return;
    await runRemoteAction(() => player.setVolume(volume));
    if (suspension == _suspension) {
      _volumeBeforeComic = null;
      _suspension = null;
    }
  }

  Future<void> _open(SharedMediaDescriptor descriptor,
      {required bool solo, PluginRepositoryService? repository}) async {
    cancelPendingOpen();
    final id = _openId;
    if (_volumeBeforeComic != null) {
      await restoreAfterCrossMedia();
      if (id != _openId) return;
    }
    await _persistLocalProgress();
    if (solo &&
        descriptor.startPositionMs == 0 &&
        (videoPreferences?.value.rememberSoloProgress ?? true)) {
      final saved = await historyStore.load();
      if (saved != null && descriptor.sameEpisode(saved)) {
        descriptor =
            descriptor.copyWith(startPositionMs: saved.startPositionMs);
      }
    }
    if (id != _openId) return;
    final reuse = !solo && currentMedia?.sameEpisode(descriptor) == true;
    // Only the hub can resolve legacy coordinates with no repository URL.
    final sourceRepository = descriptor.repoUrl.isEmpty ? null : repository;
    final resolve = sourceRepository?.resolve ?? resolveStream;
    if (reuse) {
      if (sourceRepository != null) {
        await sourceRepository.checkPlaybackAuthorization(descriptor);
      } else {
        await resolve(descriptor);
      }
    }
    final source = reuse ? null : await resolve(descriptor);
    if (id != _openId) return;
    await runRemoteAction(() async {
      if (source != null) {
        // Never attribute an old position to a new or failed stream.
        currentMedia = null;
        await player.open(Media(source.url, httpHeaders: source.headers),
            play: false);
        if (id != _openId) return;
      }
      if ((!solo || descriptor.startPositionMs > 0) &&
          player.state.duration <= Duration.zero) {
        await _waitForDuration();
        if (id != _openId) return;
      }
      if (reuse || descriptor.startPositionMs > 0) {
        await player.seek(Duration(milliseconds: descriptor.startPositionMs));
        if (id != _openId) return;
      }
      if (solo && videoPreferences != null) baseSpeed = _defaultSpeed;
      await player.setRate(baseSpeed);
      if (id != _openId) return;
      if (solo) {
        await player.play();
      } else {
        await player.pause();
      }
      if (id != _openId) return;
      currentMedia = descriptor;
      _playbackCycle = id;
      notifyListeners();
    });
    if (solo && id == _openId) {
      await _persistLocalProgress(
          positionMs: repository == null ? null : descriptor.startPositionMs);
    }
  }

  Future<void> _waitForDuration() async {
    final ready = _waitingForDuration = Completer<void>();
    final sub = player.stream.duration.listen((duration) {
      if (duration > Duration.zero && !ready.isCompleted) ready.complete();
    });
    try {
      await ready.future.timeout(const Duration(seconds: 15));
    } finally {
      if (_waitingForDuration == ready) _waitingForDuration = null;
      unawaited(sub.cancel());
    }
  }

  Future<void> seekTo(Duration target) {
    if (_outputSeek != null) _outputSeek = () => target;
    return player.seek(target);
  }

  Future<void> seekByUser(Duration target) async {
    await _runGuarded(() => seekTo(target));
    onUserSeek?.call(target.inMilliseconds);
    await _persistLocalProgress(positionMs: target.inMilliseconds);
  }

  Future<void> setTemporarySpeed(double speed) =>
      _setSpeed(speed, temporary: true);

  Future<void> clearTemporarySpeed() {
    if (temporarySpeed == null) return Future.value();
    temporarySpeed = null;
    onUserSpeedChange?.call(baseSpeed);
    return _runGuarded(() => player.setRate(baseSpeed));
  }

  Future<void> setSpeedByUser(double speed) =>
      _setSpeed(speed, temporary: false);

  Future<void> _setSpeed(double speed, {required bool temporary}) async {
    if (!speed.isFinite || speed <= 0) {
      throw ArgumentError.value(speed, 'speed');
    }
    temporarySpeed = temporary ? speed : null;
    await _runGuarded(() => player.setRate(speed));
    if (temporary && temporarySpeed != speed) return;
    if (!temporary) {
      baseSpeed = speed;
      notifyListeners();
    }
    onUserSpeedChange?.call(speed);
  }

  Future<SharedMediaDescriptor?> loadSavedSoloProgress() => historyStore.load();

  Future<void> _persistLocalProgress({int? positionMs}) async {
    final media = currentMedia;
    if (media == null) return;
    final pos = positionMs ?? currentPositionMs;
    if (pos > 0 || positionMs == 0) {
      await historyStore.save(media.copyWith(startPositionMs: pos));
    }
  }

  @override
  void dispose() {
    videoPreferences?.removeListener(_preferencesChanged);
    _disposed = true;
    cancelPendingOpen();
    unawaited(_persistLocalProgress());
    _cooldown?.cancel();
    _historySaveTimer?.cancel();
    _playingSub?.cancel();
    _gpuErrors?.cancel();
    if (_outputSeek != null) {
      unawaited(_fallbackPlayer!
          .unobserveProperty('vo-configured', waitForInitialization: false));
    }
    unawaited(
        _fallbackPlayer?.unobserveProperty('vo', waitForInitialization: false));
    super.dispose();
  }
}
