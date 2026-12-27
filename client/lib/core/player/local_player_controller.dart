import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../plugin/plugin_models.dart';
import '../plugin/plugin_repository_service.dart';
import '../protocol/ws_models.dart';
import 'local_history_store.dart';
import 'video_buffer_config.dart';
import 'video_preferences.dart';
import 'video_stream_prefetcher.dart';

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
  final LegacyVideoCatalog? videoCatalog;
  final bool prebufferForSync;
  final _platform = defaultTargetPlatform;
  late VideoBufferProfile _profile;
  bool _suspended = false;
  Future<void>? _configuration;
  final _bufferSubscriptions = <StreamSubscription>[];
  Duration _bufferedPosition = Duration.zero;
  Duration get bufferedPosition => _bufferedPosition;
  bool _buffering = false;
  bool get isBuffering => _buffering;
  double _percentage = 0;
  double get bufferingPercentage => _percentage;
  Timer? _stallTimer;
  bool get isStalled => _stallTimer != null && !_stallTimer!.isActive;
  VideoStreamPrefetcher? _prefetch;
  bool get hasPrefetchedNextEpisode => _prefetch?.source != null;
  PluginRepositoryService? _currentRepository;
  VideoSourceAuthorization? _currentAuthorization;
  bool _currentMediaAdult = false;
  bool _unloaded = false;
  // An externally supplied player can already hold media before our first open.
  bool get currentStreamAuthorized =>
      !_disposed &&
      !_unloaded &&
      (_currentAuthorization?.current ?? currentMedia != null);
  bool _opening = false;
  bool _retrying = false;
  int? _remoteRetryId;
  bool syncActive = false;
  // Routes overlap during replacement. Only the latest page owns exit cleanup.
  Object? watchOwner;
  double _defaultSpeed = 1.0;

  SharedMediaDescriptor? currentMedia;
  double baseSpeed = 1.0;
  double? temporarySpeed;
  double get effectiveSpeed => temporarySpeed ?? baseSpeed;

  int _remoteActions = 0;
  Timer? _cooldown;
  bool _disposed = false;
  int _openId = 0;
  CancelToken? _resolveToken;
  int _playbackCycle = 0;
  int get playbackCycle => _playbackCycle;
  Completer<void>? _waiting;
  double? _volumeBeforeComic;
  Future<void>? _suspension;
  Future<void>? _stopping;
  double? _volumeBeforeStop;
  double get effectiveVolume =>
      _volumeBeforeStop ?? _volumeBeforeComic ?? player.state.volume;

  /// Optional callback wired when a sync session (`DUO_PRIVATE` or `PARTY_ROOM`) is attached.
  void Function(bool isPlaying)? onUserPlayPause;
  void Function(SharedMediaDescriptor media)? onStreamRevoked;
  void Function(int positionMs)? onUserSeek;
  void Function(double speed)? onUserSpeedChange;
  void Function(
    SharedMediaDescriptor descriptor,
    bool isAdult, {
    SharedMediaDescriptor? previousMedia,
    bool previousIsAdult,
  })? onSoloMediaOpened;

  StreamSubscription? _playingSub;
  StreamSubscription<PlayerLog>? _gpuErrors;
  NativePlayer? _fallbackPlayer;
  Duration? Function()? _outputSeek;
  Timer? _historySaveTimer;
  Future<void>? _historyPersistQueue;
  ({SharedMediaDescriptor media, bool isAdult})? _pendingPreviousSolo;
  final Set<String> _confirmedAdultTitleKeys = <String>{};

  static String _titleKey(SharedMediaDescriptor media) =>
      '${media.repoUrl}\u001f${media.pluginId}\u001f${media.mediaId}';

  /// Monotonically records that [media]'s title is known to be adult-rated so
  /// subsequent local progress writes inherit `is_adult: true` even while
  /// background recent-history persistence is still settling.
  void markMediaAdult(SharedMediaDescriptor media) {
    _confirmedAdultTitleKeys.add(_titleKey(media));
  }

  LocalPlayerController({
    required this.player,
    required this.resolveStream,
    this.historyStore = const LocalHistoryStore(),
    this.videoPreferences,
    this.videoCatalog,
    bool? prebufferForSync,
  }) : prebufferForSync = prebufferForSync ?? player.platform is NativePlayer {
    baseSpeed = _defaultSpeed = videoPreferences?.value.defaultSpeed ?? 1.0;
    videoPreferences?.addListener(_preferencesChanged);
    final native = player.platform;
    _profile =
        videoPreferences?.value.bufferProfile ?? VideoBufferProfile.standard;
    unawaited(_configureBuffer());
    if (native != null) {
      _bufferSubscriptions.addAll([
        player.stream.buffer.listen((value) {
          _bufferedPosition = value.isNegative ? Duration.zero : value;
          notifyListeners();
        }),
        player.stream.buffering.listen((value) {
          _buffering = value;
          _updateStall();
          notifyListeners();
        }),
        player.stream.bufferingPercentage.listen((value) {
          _percentage = value.isFinite ? value.clamp(0.0, 100.0) : 0;
          notifyListeners();
        }),
      ]);
    }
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
      // Native play() can emit true even with an empty playlist after stop().
      if (_unloaded || (_suspended && playing)) {
        if (playing) unawaited(_runGuarded(player.pause));
        return;
      }
      if (playing && _currentAuthorization?.current == false) {
        unawaited(_unload());
        return;
      }
      _updateStall();
      if (!_suspended && !inRemoteGuard && !isBuffering) {
        onUserPlayPause?.call(playing);
      }
      if (isBuffering) notifyListeners();
      _persistLocalProgress();
    });

    // Periodically save local watch progress every 8s for offline solo resume
    _historySaveTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _persistLocalProgress(),
    );
  }

  void _updateStall() {
    if (isPlaying && isBuffering) {
      _stallTimer ??= Timer(const Duration(seconds: 5), notifyListeners);
    } else {
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  Future<void> _configureBuffer() {
    final native = player.platform;
    if (native is! NativePlayer) return Future.value();
    final properties = VideoBufferConfig(_profile, _platform)
        .properties(suspended: _suspended);
    return _configuration =
        (_configuration ?? Future<void>.value()).then((_) async {
      for (final entry in properties.entries) {
        if (_disposed) return;
        await native.setProperty(entry.key, entry.value);
      }
    });
  }

  Future<void> setBackgroundPrefetchSuspended(bool suspended) {
    if (_suspended == suspended) return _configuration ?? Future.value();
    _suspended = suspended;
    if (suspended) clearPrefetch();
    return _configureBuffer();
  }

  void _preferencesChanged() {
    final preferences = videoPreferences!.value;
    if (!preferences.preloadNextEpisode) clearPrefetch();
    if (_profile != preferences.bufferProfile) {
      _profile = preferences.bufferProfile;
      unawaited(_configureBuffer());
    }
    final speed = preferences.defaultSpeed;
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
      if (_disposed || _unloaded || openId != _openId || resumeMs == 0) return;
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
  bool get isPlaying => !_unloaded && player.state.playing;

  Future<bool> play({bool byUser = false}) async {
    if (_suspended) return false;
    final authorization = _currentAuthorization;
    if (!currentStreamAuthorized) {
      if (authorization != null) await _unload();
      return false;
    }
    await _runGuarded(player.play);
    if (_currentAuthorization != authorization || !currentStreamAuthorized) {
      return false;
    }
    if (byUser) onUserPlayPause?.call(true);
    return true;
  }

  Future<void> pauseByUser() async {
    cancelPendingRetry();
    final id = _openId;
    await _runGuarded(player.pause);
    if (id == _openId) onUserPlayPause?.call(false);
  }

  Future<void> pauseForAppBackground() async {
    if (_disposed) return;
    cancelPendingRetry();
    if (!isPlaying) return;
    final boosted = temporarySpeed != null;
    temporarySpeed = null;
    unawaited(_persistLocalProgress());
    await _runGuarded(() async {
      await player.pause();
      if (boosted && !_disposed && !_unloaded) await player.setRate(baseSpeed);
    });
  }

  Future<void> stopPlayback({String reason = 'exit'}) {
    if (_disposed) return Future.value();
    unawaited(setBackgroundPrefetchSuspended(false));
    if (currentMedia == null && _pendingPreviousSolo != null) {
      final pending = _pendingPreviousSolo!;
      _pendingPreviousSolo = null;
      unawaited(
        _persistLocalProgress(
          positionMs: pending.media.startPositionMs,
          mediaOverride: pending.media,
          isAdultOverride: pending.isAdult,
        ),
      );
    }
    if (!_opening && _unloaded && _volumeBeforeComic == null) {
      return _stopping ?? Future.value();
    }
    unawaited(_persistLocalProgress());
    cancelPendingOpen();
    _outputSeek = null;
    temporarySpeed = null;
    _currentAuthorization?.changes.removeListener(_authorizationChanged);
    _currentAuthorization = null;
    _currentRepository = null;
    _currentMediaAdult = false;
    _pendingPreviousSolo = null;
    currentMedia = null;
    _unloaded = true;
    _cooldown?.cancel();
    _cooldown = null;
    _updateStall();

    final id = _openId;
    _volumeBeforeStop = effectiveVolume;
    _volumeBeforeComic = null;
    final suspension = _suspension;
    _suspension = null;
    return _stopping ??= _runGuarded(() async {
      try {
        await player.pause();
        if (!_disposed) await player.setVolume(0);
      } finally {
        if (!_disposed) await player.stop();
      }
      // The comic mute may still land after the native stop.
      if (suspension != null) await suspension;
      if (!_disposed && id == _openId) await _restoreStoppedVolume(id);
    }).whenComplete(() => _stopping = null);
  }

  Future<void> _restoreStoppedVolume(int id) async {
    await player.setVolume(_volumeBeforeStop!);
    if (id == _openId) _volumeBeforeStop = null;
  }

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
      if (_remoteActions == 0 && !_disposed && !_unloaded) {
        _cooldown?.cancel();
        _cooldown = Timer(_guardCooldown, () => _cooldown = null);
      }
    }
  }

  Future<void> openAndPlaySolo(
    SharedMediaDescriptor descriptor, {
    bool allowAutoResume = true,
  }) =>
      _open(descriptor, solo: true, allowAutoResume: allowAutoResume);

  Future<void> playResolvedMedia(
    SharedMediaDescriptor descriptor, {
    required PluginRepositoryService repository,
    bool forSync = false,
    bool allowAutoResume = true,
  }) =>
      _open(
        descriptor,
        solo: !forSync,
        repository: repository,
        allowAutoResume: allowAutoResume,
      );

  Future<void> prepareForSyncBarrier(SharedMediaDescriptor descriptor) =>
      _open(descriptor, solo: false);

  Future<void> prefetchNextEpisode(SharedMediaDescriptor descriptor,
      {PluginRepositoryService? repository}) async {
    final current = currentMedia;
    if (_disposed ||
        _opening ||
        _suspended ||
        _volumeBeforeComic != null ||
        !(videoPreferences?.value.preloadNextEpisode ?? true) ||
        current == null ||
        !descriptor.hasLogicalIds ||
        !current.sameTitle(descriptor) ||
        current.lineIndex != descriptor.lineIndex ||
        current.epId == descriptor.epId) {
      return;
    }
    final duration = player.state.duration.inMilliseconds;
    if (duration < 60000 ||
        (duration - currentPositionMs > 60000 &&
            currentPositionMs * 100 < duration * 85)) {
      return;
    }
    repository ??= _currentRepository;
    if (_prefetch?.matches(descriptor, repository) == true) return;
    clearPrefetch();
    final VideoSourceAuthorization authorization;
    try {
      logicalEpisodeId(descriptor.epId);
      authorization =
          VideoSourceAuthorization(descriptor, repository, videoCatalog);
    } on FormatException {
      return;
    }
    final next =
        _prefetch = VideoStreamPrefetcher(authorization, clearPrefetch);
    await next.start(resolveStream);
    if (_prefetch == next && next.source != null) notifyListeners();
  }

  void clearPrefetch({SharedMediaDescriptor? keep}) {
    final next = _prefetch;
    if (next == null) return;
    if (keep != null && next.media.sameEpisode(keep) && next.current) return;
    _prefetch = null;
    next.cancel();
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> retryCurrentStream({PluginRepositoryService? repository}) async {
    final media = currentMedia;
    if (_disposed ||
        _opening ||
        media == null ||
        _volumeBeforeComic != null ||
        (syncActive && !isPlaying)) {
      return;
    }
    await _open(media.copyWith(startPositionMs: currentPositionMs),
        solo: !syncActive,
        repository: repository ?? _currentRepository,
        retry: true);
  }

  void cancelPendingRetry({bool takeOver = false}) {
    if (_retrying) _cancelOpen(takeOverRetry: takeOver);
  }

  void cancelPendingOpen() {
    clearPrefetch();
    _cancelOpen();
  }

  void _cancelOpen({bool takeOverRetry = false}) {
    _remoteRetryId = takeOverRetry ? _openId : null;
    _openId++;
    _resolveToken?.cancel();
    _resolveToken = null;
    _opening = _retrying = false;
    _finishWaiting();
  }

  void _finishWaiting() {
    final pending = _waiting;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  void _authorizationChanged() {
    if (!currentStreamAuthorized) unawaited(_unload());
  }

  Future<void> _unload() {
    final revoked =
        _currentAuthorization?.current == false ? currentMedia : null;
    _currentAuthorization?.changes.removeListener(_authorizationChanged);
    _currentAuthorization = null;
    _currentMediaAdult = false;
    _unloaded = true;
    _updateStall();
    _finishWaiting();
    final stopped = _runGuarded(player.stop);
    if (revoked != null) onStreamRevoked?.call(revoked);
    return stopped;
  }

  Future<void> suspendForCrossMedia() async {
    cancelPendingOpen();
    _volumeBeforeComic ??= effectiveVolume;
    baseSpeed = 1;
    final previous = _suspension;
    // Issue the commands immediately, even if play state or disk I/O lags.
    final silence = _suspension = runRemoteAction(() async {
      await Future.wait([
        if (previous != null) previous,
        player.setVolume(0),
        player.pause(),
        player.setRate(1),
      ]);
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

  Future<void> _open(
    SharedMediaDescriptor descriptor, {
    required bool solo,
    PluginRepositoryService? repository,
    bool retry = false,
    bool allowAutoResume = true,
  }) async {
    if (_disposed) return;
    _cancelOpen();
    if (_prefetch?.matches(descriptor, repository) != true ||
        !hasPrefetchedNextEpisode) {
      clearPrefetch();
    }
    final id = _openId;
    // Empty repository coordinates belong to the resolver when there is no catalog.
    final service =
        descriptor.repoUrl.isEmpty && videoCatalog == null ? null : repository;
    final authorization = VideoSourceAuthorization(descriptor,
        hasPrefetchedNextEpisode ? repository : service, videoCatalog);
    _opening = true;
    _retrying = retry;
    try {
      // A new route can open while the previous route is still stopping mpv.
      if (_stopping != null) {
        await _stopping;
        if (id != _openId) return;
      }
      if (_volumeBeforeStop != null) {
        await _restoreStoppedVolume(id);
        if (id != _openId) return;
      }
      if (_volumeBeforeComic != null) {
        await restoreAfterCrossMedia();
        if (id != _openId) return;
      }
      await _persistLocalProgress();
      if (_historyPersistQueue != null) await _historyPersistQueue;
      if (id != _openId) return;
      final wasAdultSameTitle =
          _currentMediaAdult && currentMedia?.sameTitle(descriptor) == true;
      if (solo && !retry) {
        final ({SharedMediaDescriptor media, bool isAdult})? savedRecord;
        if (historyStore.runtimeType == LocalHistoryStore) {
          savedRecord = await LocalHistoryStore.loadRecord();
        } else if (allowAutoResume &&
            descriptor.startPositionMs == 0 &&
            (videoPreferences?.value.rememberSoloProgress ?? true)) {
          final loaded = await historyStore.load();
          savedRecord =
              loaded == null ? null : (media: loaded, isAdult: false);
        } else {
          savedRecord = null;
        }
        bool showNsfw;
        try {
          showNsfw = repository?.showNsfw ?? videoCatalog?.showNsfw ?? false;
        } on UnimplementedError {
          showNsfw = videoCatalog?.showNsfw ?? false;
        }
        final checkAdultPrefs =
            !showNsfw && historyStore.runtimeType == LocalHistoryStore;
        final hiddenAdult = checkAdultPrefs &&
            ((savedRecord != null &&
                    descriptor.sameTitle(savedRecord.media) &&
                    savedRecord.isAdult) ||
                await LocalHistoryStore.isMarkedAdultInRecentHistory(
                  descriptor,
                ));
        if (hiddenAdult) {
          if (descriptor.startPositionMs > 0) {
            descriptor = descriptor.copyWith(startPositionMs: 0);
          }
        } else if (allowAutoResume &&
            descriptor.startPositionMs == 0 &&
            (videoPreferences?.value.rememberSoloProgress ?? true) &&
            savedRecord != null &&
            descriptor.sameEpisode(savedRecord.media)) {
          descriptor = descriptor.copyWith(
            startPositionMs: savedRecord.media.startPositionMs,
          );
        }
      }
      if (id != _openId) return;
      final reuse = !solo &&
          !retry &&
          currentMedia?.sameEpisode(descriptor) == true &&
          currentStreamAuthorized;
      // Only the hub can resolve legacy coordinates with no repository URL.
      final sourceRepository = descriptor.repoUrl.isEmpty ? null : repository;
      await _configuration;
      if (id != _openId) return;
      if (!authorization.current) throw StateError('Video source changed');
      if (authorization.repository != null &&
          (reuse || hasPrefetchedNextEpisode || retry)) {
        await authorization.check();
        if (id != _openId) return;
        if (!authorization.current) throw StateError('Video source changed');
      }
      final cached = _prefetch?.source;
      clearPrefetch();
      PlayStreamSource? source = reuse ? null : cached;
      if (reuse ? sourceRepository == null : cached == null) {
        final token = _resolveToken = CancelToken();
        final resolved = await Future.any<PlayStreamSource?>([
          sourceRepository?.resolve(descriptor, cancelToken: token) ??
              resolveStream(descriptor),
          token.whenCancel.then((_) => null),
        ]);
        if (!reuse) source = resolved;
      }
      if (id != _openId) return;
      if (!authorization.current) throw StateError('Video source changed');
      ({SharedMediaDescriptor media, bool isAdult})? previousSolo;
      final play = retry ? isPlaying : solo;
      await runRemoteAction(() async {
        // Capture the outgoing solo episode's live position at the exact moment
        // it yields the player (after slow stream resolution settles), faithfully
        // preserving both forward playback/seeks and backward seeks.
        if (solo && !retry) {
          previousSolo = (currentMedia != null && !_unloaded)
              ? (
                  media: currentMedia!.copyWith(
                    startPositionMs: currentPositionMs,
                  ),
                  isAdult: _isMediaAdult(
                    currentMedia!,
                    repository: _currentRepository,
                    forceAdult: _currentMediaAdult,
                  ),
                )
              : _pendingPreviousSolo;
          if (previousSolo != null) {
            _pendingPreviousSolo = previousSolo;
          }
        }
        _currentAuthorization?.changes.removeListener(_authorizationChanged);
        _currentAuthorization = authorization;
        authorization.changes.addListener(_authorizationChanged);
        _unloaded = false;
        bool stillOpening() {
          if (id != _openId) return false;
          if (!currentStreamAuthorized) {
            throw StateError('Video source changed');
          }
          return true;
        }

        if (source != null) {
          // Never attribute an old position to a new or failed stream.
          if (!retry) currentMedia = null;
          _bufferedPosition = Duration.zero;
          _percentage = 0;
          _buffering = false;
          _updateStall();
          try {
            await player.open(Media(source.url, httpHeaders: source.headers),
                play: false);
          } finally {
            // A late native load can repopulate the playlist after route exit.
            if (!_disposed && _unloaded && id != _openId) await player.stop();
          }
          if (!stillOpening()) return;
        }
        if ((!solo || descriptor.startPositionMs > 0) &&
            player.state.duration <= Duration.zero) {
          await _waitForDuration();
          if (!stillOpening()) return;
        }
        if (reuse ||
            descriptor.startPositionMs > 0 ||
            (!allowAutoResume && player.state.position > Duration.zero)) {
          await player.seek(Duration(milliseconds: descriptor.startPositionMs));
          if (!stillOpening()) return;
        }
        if (solo && !retry && videoPreferences != null) {
          baseSpeed = _defaultSpeed;
        }
        await player.setRate(effectiveSpeed);
        if (!stillOpening()) return;
        if (play && !_suspended) {
          await player.play();
        } else {
          await player.pause();
        }
        if (!stillOpening()) return;
        currentMedia = descriptor;
        _currentRepository = repository;
        _currentMediaAdult = _isMediaAdult(
          descriptor,
          repository: repository,
          forceAdult: wasAdultSameTitle,
        );
        _playbackCycle = id;
        notifyListeners();
      });
      // The room now owns position and play state on the reopened episode.
      if (id == _remoteRetryId &&
          _currentAuthorization == authorization &&
          currentStreamAuthorized) {
        _playbackCycle = id;
        notifyListeners();
      }
      if (solo && id == _openId) {
        if (!retry) {
          _pendingPreviousSolo = null;
          onSoloMediaOpened?.call(
            descriptor,
            _currentMediaAdult,
            previousMedia: previousSolo?.media,
            previousIsAdult: previousSolo?.isAdult ?? false,
          );
        }
        await _persistLocalProgress(
          positionMs: repository == null && allowAutoResume
              ? null
              : descriptor.startPositionMs,
        );
      }
    } finally {
      if (id == _openId) {
        _opening = _retrying = false;
        _resolveToken = null;
      }
      if (_currentAuthorization == authorization && _playbackCycle != id) {
        await _unload();
      }
    }
  }

  Future<void> _waitForDuration() async {
    final ready = _waiting = Completer<void>();
    final sub = player.stream.duration.listen((duration) {
      if (duration > Duration.zero && !ready.isCompleted) ready.complete();
    });
    try {
      await ready.future.timeout(const Duration(seconds: 15));
    } finally {
      if (_waiting == ready) _waiting = null;
      unawaited(sub.cancel());
    }
  }

  Future<void> waitForSyncBuffer(int startMs, Future<void> deadline) async {
    final target = Duration(milliseconds: startMs + 1500);
    if (bufferedPosition >= target) return;
    final ready = _waiting = Completer<void>();
    final sub = player.stream.buffer.listen((position) {
      if (position >= target && !ready.isCompleted) ready.complete();
    });
    try {
      await Future.any([ready.future, deadline])
          .timeout(const Duration(seconds: 3), onTimeout: () {});
      if (!currentStreamAuthorized) {
        throw StateError('Video source changed');
      }
    } finally {
      if (_waiting == ready) _waiting = null;
      unawaited(sub.cancel());
    }
  }

  Future<void> seekTo(Duration target) {
    if (_unloaded || _disposed) return Future.value();
    if (_outputSeek != null) _outputSeek = () => target;
    return player.seek(target);
  }

  Future<void> seekByUser(Duration target) async {
    if (_unloaded || _disposed) return;
    cancelPendingRetry();
    final id = _openId;
    await _runGuarded(() => seekTo(target));
    if (id != _openId) return;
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

  bool get hasPendingHistoryPersist => _historyPersistQueue != null;

  /// Waits for any queued local progress writes (such as the final position
  /// persisted on `stopPlayback`) to settle before callers read back
  /// [LocalHistoryStore].
  Future<void> flushPendingHistoryPersist() async {
    while (_historyPersistQueue != null) {
      final pending = _historyPersistQueue!;
      await pending;
      if (_historyPersistQueue == pending) break;
    }
  }

  bool _isMediaAdult(
    SharedMediaDescriptor media, {
    PluginRepositoryService? repository,
    bool forceAdult = false,
  }) {
    if (forceAdult || _confirmedAdultTitleKeys.contains(_titleKey(media))) {
      return true;
    }
    if (repository != null) {
      try {
        if (repository.isKnownAdultSource(media.repoUrl, media.pluginId)) {
          return true;
        }
      } on UnimplementedError {
        // Test Fake implements PluginRepositoryService without stubbing this method.
      }
    }
    if (videoCatalog != null &&
        videoCatalog!.isVideoSourceAdult(media.repoUrl, media.pluginId)) {
      return true;
    }
    return false;
  }

  Future<void> _persistLocalProgress({
    int? positionMs,
    SharedMediaDescriptor? mediaOverride,
    bool? isAdultOverride,
  }) {
    final media = mediaOverride ?? currentMedia;
    if (media == null) return Future<void>.value();
    final pos = positionMs ??
        (mediaOverride != null
            ? mediaOverride.startPositionMs
            : currentPositionMs);
    if (pos <= 0 && positionMs != 0) return Future<void>.value();
    final isAdult = isAdultOverride ??
        _isMediaAdult(
          media,
          repository: _currentRepository,
          forceAdult: _currentMediaAdult,
        );
    final updated = media.copyWith(startPositionMs: pos);
    Future<void> write() async {
      try {
        if (historyStore.runtimeType == LocalHistoryStore) {
          await LocalHistoryStore.saveWithAdult(updated, isAdult: isAdult);
        } else {
          await historyStore.save(updated);
        }
      } on StateError catch (error) {
        debugPrint('Cadence: failed to persist local progress ($error)');
      }
    }

    final previous = _historyPersistQueue;
    final next = previous == null
        ? write()
        : previous.catchError((Object _) {}).then((_) => write());
    late final Future<void> tracked;
    tracked = next.catchError((Object _) {}).whenComplete(() {
      if (_historyPersistQueue == tracked) {
        _historyPersistQueue = null;
      }
    });
    _historyPersistQueue = tracked;
    return next;
  }

  @override
  void dispose() {
    videoPreferences?.removeListener(_preferencesChanged);
    _currentAuthorization?.changes.removeListener(_authorizationChanged);
    _currentAuthorization = null;
    _disposed = true;
    cancelPendingOpen();
    _unloaded = true;
    unawaited(_persistLocalProgress());
    unawaited(player.stop().catchError((Object error) {
      debugPrint(
          'Cadence: stop during player disposal failed (${error.runtimeType})');
    }));
    _cooldown?.cancel();
    _stallTimer?.cancel();
    for (final sub in _bufferSubscriptions) {
      unawaited(sub.cancel());
    }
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
