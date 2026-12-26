import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/config/app_config.dart';
import '../../core/config/room_preferences.dart';
import '../../core/player/local_player_controller.dart';
import '../../core/player/player_fullscreen_adapter.dart';
import '../../core/player/video_aspect_mode.dart';
import '../../core/player/video_preferences.dart';
import '../../core/plugin/plugin_models.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/space_api_client.dart';
import '../../core/sync/sync_session_controller.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../comic/comic_hub_controller.dart';
import '../home/widgets/plugin_hub_sheet.dart';
import '../home/widgets/solo_hero_section.dart';
import '../plugins/plugin_hub_controller.dart';
import '../rooms/widgets/duo_reaction_widgets.dart';
import '../rooms/widgets/party_room_sheets.dart';
import '../rooms/widgets/room_media_switcher_sheet.dart';
import 'widgets/episode_selector_sheet.dart';
import 'widgets/hot_promote_sheet.dart';
import 'widgets/watch_bottom_controls.dart';
import 'widgets/watch_sync_overlays.dart';
import 'widgets/watch_top_hud.dart';

enum _ActiveDrawer { none, episodes, hotPromote, roomManage }

// Desktop keyboard shortcut intents (wired via Flutter Shortcuts / Actions / Focus)
class _TogglePlayPauseIntent extends Intent {
  const _TogglePlayPauseIntent();
}

class _SeekRelativeIntent extends Intent {
  final int deltaSeconds;
  const _SeekRelativeIntent(this.deltaSeconds);
}

class _AdjustVolumeIntent extends Intent {
  final double delta;
  const _AdjustVolumeIntent(this.delta);
}

class _StepSpeedIntent extends Intent {
  final int direction; // -1 slower, +1 faster
  const _StepSpeedIntent(this.direction);
}

class _ToggleFullscreenIntent extends Intent {
  const _ToggleFullscreenIntent();
}

class _ToggleMuteIntent extends Intent {
  const _ToggleMuteIntent();
}

class _TriggerPokeIntent extends Intent {
  const _TriggerPokeIntent();
}

class _ResyncIntent extends Intent {
  const _ResyncIntent();
}

class _ToggleDrawerIntent extends Intent {
  final _ActiveDrawer drawer;
  const _ToggleDrawerIntent(this.drawer);
}

class _DismissOverlayIntent extends Intent {
  const _DismissOverlayIntent();
}

/// Guarded Action that stays disabled whenever any text input has focus,
/// preventing desktop shortcuts from hijacking typing in chat/settings fields.
class _GuardedAction<T extends Intent> extends Action<T> {
  final bool Function() isAllowed;
  final void Function(T intent) onInvoke;

  _GuardedAction({
    required this.isAllowed,
    required this.onInvoke,
  });

  @override
  bool isEnabled(T intent) => isAllowed();

  @override
  Object? invoke(T intent) {
    onInvoke(intent);
    return null;
  }
}

class WatchPage extends StatefulWidget {
  final LocalPlayerController localPlayer;
  final SyncSessionController syncSession;
  final String deviceId;
  final String serverBaseUrl;
  final String nickname;
  final List<PlayLine>? availableLines;
  final SpaceApiClient? apiClient;
  final PluginHubController? pluginHub;

  /// Optional media resolution state (missing-plugin auto-align & error retry).
  final ValueListenable<MediaResolveState>? mediaResolveState;

  /// Optional descriptor targeted during initial load/retry.
  final SharedMediaDescriptor? pendingMedia;

  /// Optional initial control mode (`HOST_ONLY` / `CO_CONTROL`) chosen when
  /// creating a Party Room. Preserved immediately in the HUD and reconciled
  /// with the server via `SyncSessionController.toggleControlMode` once the
  /// host session connects.
  final String? initialControlMode;

  /// Optional weak-network reconnect status message (shown as Z4 micro pill).
  final ValueListenable<String?>? reconnectStatus;

  /// Optional custom retry callback when stream parsing fails.
  final Future<void> Function(SharedMediaDescriptor descriptor)? onRetryMedia;

  /// Optional custom video surface builder. When null, mounts `media_kit_video`'s
  /// `Video` widget once and preserves it across Solo / Duo / Party switches.
  final WidgetBuilder? videoSurfaceBuilder;

  /// When true and starting in Solo mode, automatically opens the Hot-Promote
  /// ("邀请一起看") drawer so co-watch CTAs land directly on room creation.
  final bool autoOpenHotPromote;

  /// Optional video preferences controller (seek step, auto-hide HUD, auto-play next).
  final VideoPreferencesController? videoPreferences;

  /// Optional room preferences controller (Duo intimate effects toggle).
  final RoomPreferencesController? roomPreferences;

  /// Optional direct override for Duo intimate effects toggle.
  final bool? duoIntimateEffectsEnabled;

  /// Optional native fullscreen adapter (defaults to [MediaKitFullscreenAdapter]).
  final PlayerFullscreenAdapter? fullscreenAdapter;

  /// Optional route-scoped [VideoController] reused across comic <-> video switches.
  final VideoController? sharedVideoController;

  /// Optional comic hub controller used by the in-room content switcher.
  final ComicHubController? comicHub;

  /// Optional custom content-switcher callback override.
  final Future<void> Function(RoomMediaKind)? onOpenContentSwitcher;

  const WatchPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
    this.serverBaseUrl = AppConfig.defaultServerUrl,
    this.nickname = '念念',
    this.availableLines,
    this.apiClient,
    this.pluginHub,
    this.mediaResolveState,
    this.pendingMedia,
    this.initialControlMode,
    this.reconnectStatus,
    this.onRetryMedia,
    this.videoSurfaceBuilder,
    this.autoOpenHotPromote = false,
    this.videoPreferences,
    this.roomPreferences,
    this.duoIntimateEffectsEnabled,
    this.fullscreenAdapter,
    this.sharedVideoController,
    this.comicHub,
    this.onOpenContentSwitcher,
  });

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin
    implements PopEntry<Object?> {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static const Duration _hudAutoHideDelay = Duration(milliseconds: 3500);

  VideoController? _videoController;
  final GlobalKey<VideoState> _videoKey = GlobalKey<VideoState>();
  late final PlayerFullscreenAdapter _fullscreenAdapter;
  late final Widget _persistentVideoSurface;
  late final SpaceApiClient _api;
  late final AnimationController _pokeRippleCtrl;

  final FocusNode _watchFocusNode = FocusNode(debugLabel: 'watch_page_root');
  final TextEditingController _bubbleInput = TextEditingController();
  final FocusNode _bubbleFocusNode = FocusNode(debugLabel: 'watch_bubble_input');
  final FocusNode _whisperFocusNode =
      FocusNode(debugLabel: 'watch_duo_whisper_input');
  final List<FloatingBubbleItem> _activeBubbles = [];
  final List<DuoReactionEvent> _activeDuoReactions = [];

  StreamSubscription<FloatingBubbleItem>? _bubbleSub;
  StreamSubscription<DuoReactionEvent>? _duoReactionSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<double>? _volumeSub;
  StreamSubscription<bool>? _completedSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  bool _isMuted = false;
  double _volumeBeforeMute = 100.0;

  bool _hudVisible = true;
  // PopScope updates its notifier on rebuild. Back can arrive before that frame.
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier<bool>(true);
  ModalRoute<dynamic>? _route;
  bool get _fullscreenActiveOrPending => !canPopNotifier.value;

  VideoAspectMode _aspectMode = VideoAspectMode.contain;
  double _cinemaBrightness = 1.0;
  bool _screenLocked = false;
  bool _lockButtonVisible = false;
  bool _isLongPressBoosting = false;
  double? _doubleTapRatio;
  bool _isVerticalDragging = false;
  bool _verticalDraggingRight = false;
  bool _contentSwitcherOpen = false;
  bool _bubblesHidden = false;
  bool _duoReactionsOpen = false;
  _ActiveDrawer _activeDrawer = _ActiveDrawer.none;
  PartyManageTab _roomManageInitialTab = PartyManageTab.members;
  int? _lastAutoPlayedCycle;
  bool _retryingStream = false;
  String? _dismissedNextEpisodeKey;
  ({int cycle, String epId, String nextEpId})? _lastPrefetchAttempt;
  bool _promoteBusy = false;
  String? _promoteError;
  String? _localToast;
  String? _pokeToastText;

  // Restrained cinema gesture/shortcut indicator
  IconData? _gestureIcon;
  String? _gestureLabel;
  double? _gestureProgress;
  Alignment _gestureAlignment = Alignment.center;

  // Horizontal drag seek preview state
  Duration? _dragStartPosition;
  Duration? _dragPreviewPosition;
  int _dragDeltaSeconds = 0;

  MediaResolveState _localResolve = MediaResolveState.idle;

  int _pokeCooldownSeconds = 0;
  int _barrierCountdown = 10;
  Duration _detachedDuration = Duration.zero;
  bool _wasWaitingBarrier = false;
  bool _wasDetached = false;

  Timer? _hudAutoHideTimer;
  Timer? _lockButtonHideTimer;
  Timer? _pokeCooldownTimer;
  Timer? _pokeToastTimer;
  Timer? _localToastTimer;
  Timer? _gestureHintTimer;
  Timer? _barrierTimer;
  Timer? _detachedTimer;
  final List<Timer> _bubbleExpireTimers = [];
  final List<Timer> _duoReactionExpireTimers = [];

  List<PlayLine> _episodeLines = const [];
  SharedMediaDescriptor? _episodeMedia;
  SharedMediaDescriptor? _expectedSoloMedia;
  String? _desiredInitialControlMode;
  bool _initialControlModeRequested = false;
  bool _awaitingHotPromoteSnapshot = false;
  final _owner = Object();
  bool get _exiting => widget.localPlayer.watchOwner != _owner;

  VideoPreferencesController? get _videoPrefsController =>
      widget.videoPreferences ?? widget.localPlayer.videoPreferences;

  VideoPreferences get _videoPrefs =>
      _videoPrefsController?.value ?? const VideoPreferences();

  bool get _emptyRoom =>
      widget.syncSession.hasRoomSnapshot &&
      widget.syncSession.roomMedia == null;

  SharedMediaDescriptor? get _activeMedia => widget.syncSession.hasRoomSnapshot
      ? widget.syncSession.roomMedia
      : widget.localPlayer.currentMedia ?? widget.pendingMedia;

  bool get _duoEffectsEnabled =>
      widget.duoIntimateEffectsEnabled ??
      widget.roomPreferences?.value.duoIntimateEffectsEnabled ??
      true;

  @override
  void initState() {
    super.initState();
    final local = widget.localPlayer;
    if (local.watchOwner != null &&
        widget.pendingMedia != null &&
        widget.syncSession.isSolo) {
      unawaited(local.stopPlayback(reason: 'watch_replaced'));
    }
    local.watchOwner = _owner;
    _rememberLines(
      widget.syncSession.isSolo
          ? widget.pendingMedia ?? _activeMedia
          : _activeMedia,
      widget.availableLines ?? const [],
    );
    WidgetsBinding.instance.addObserver(this);
    _api = widget.apiClient ??
        SpaceApiClient(credentialsStore: widget.syncSession.credentialsStore);
    _fullscreenAdapter =
        widget.fullscreenAdapter ?? MediaKitFullscreenAdapter();
    canPopNotifier.value = !_fullscreenAdapter.isFullscreen;

    // RED LINE 1: Build the video surface ONCE so Solo <-> Duo <-> Party mode
    // switches, HUD toggles, aspect ratio changes, and fullscreen NEVER
    // destroy or recreate the player or Video widget!
    if (widget.videoSurfaceBuilder != null) {
      _persistentVideoSurface = Builder(
        key: const ValueKey('cadence_persistent_video_surface'),
        builder: widget.videoSurfaceBuilder!,
      );
    } else {
      _videoController = widget.sharedVideoController ??
          VideoController(widget.localPlayer.player);
      _persistentVideoSurface = KeyedSubtree(
        key: const ValueKey('cadence_persistent_video_surface'),
        child: Video(
          key: _videoKey,
          controller: _videoController!,
          pauseUponEnteringBackgroundMode: false,
          controls: NoVideoControls,
          fit: _aspectMode.boxFit,
        ),
      );
    }

    _pokeRippleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );

    final playerState = widget.localPlayer.player.state;
    _position = playerState.position;
    _duration = playerState.duration;
    _isPlaying = playerState.playing;
    final volume = local.effectiveVolume;
    _volumeBeforeMute = volume > 0 ? volume : 100.0;
    _isMuted = volume == 0;
    _volumeSub = local.player.stream.volume.listen((_) {
      if (!mounted || _exiting) return;
      final volume = local.effectiveVolume;
      if (volume > 0) _volumeBeforeMute = volume;
      if (_isMuted != (volume == 0)) setState(() => _isMuted = volume == 0);
    });

    _posSub = widget.localPlayer.player.stream.position.listen((p) {
      if (!mounted) return;
      setState(() => _position = p);
      _maybePrefetchNextEpisode();
    });
    _durSub = widget.localPlayer.player.stream.duration.listen((d) {
      if (!mounted) return;
      setState(() => _duration = d);
      _maybePrefetchNextEpisode();
    });
    _playingSub = widget.localPlayer.player.stream.playing.listen((playing) {
      if (!mounted || _exiting) return;
      if (!playing && _isLongPressBoosting) {
        _onLongPressBoostEnd();
      }
      setState(() => _isPlaying = playing);
      if (playing) {
        _scheduleHudAutoHide();
      } else {
        _hudAutoHideTimer?.cancel();
      }
    });

    _completedSub =
        widget.localPlayer.player.stream.completed.listen(_onPlaybackCompleted);

    _bubbleSub = widget.syncSession.incomingBubbles.listen(_onIncomingBubble);
    _duoReactionSub =
        widget.syncSession.incomingDuoReactions.listen(_onIncomingDuoReaction);
    widget.syncSession.addListener(_onSessionChanged);
    _videoPrefsController?.addListener(_onVideoPreferencesChanged);
    _bubbleFocusNode.addListener(_onBubbleFocusChanged);
    _whisperFocusNode.addListener(_onBubbleFocusChanged);
    final requestedMode = widget.initialControlMode;
    if (widget.syncSession.isPartyRoom &&
        (requestedMode == 'HOST_ONLY' || requestedMode == 'CO_CONTROL')) {
      _desiredInitialControlMode = requestedMode;
    }
    if (widget.autoOpenHotPromote && widget.syncSession.isSolo) {
      _activeDrawer = _ActiveDrawer.hotPromote;
      _hudVisible = true;
    }
    _reconcileInitialControlMode();
    _syncOverlayTimers();
    if (_isPlaying && !_emptyRoom) {
      _scheduleHudAutoHide();
    }
    final pending = widget.pendingMedia;
    if (pending != null && widget.syncSession.isSolo) {
      _expectedSoloMedia = pending;
      _localResolve = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: pending,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_exiting && widget.syncSession.isSolo) {
          unawaited(_loadMedia(pending));
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybePrefetchNextEpisode();
      });
    }
  }

  @override
  void didUpdateWidget(WatchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldPrefs =
        oldWidget.videoPreferences ?? oldWidget.localPlayer.videoPreferences;
    final newPrefs = _videoPrefsController;
    if (oldPrefs != newPrefs) {
      oldPrefs?.removeListener(_onVideoPreferencesChanged);
      newPrefs?.addListener(_onVideoPreferencesChanged);
    }
    if (widget.availableLines != null &&
        (widget.availableLines != oldWidget.availableLines ||
            _episodeMedia?.sameTitle(_activeMedia) != true)) {
      _rememberLines(_activeMedia, widget.availableLines!);
      _maybePrefetchNextEpisode();
    }
  }

  void _rememberLines(SharedMediaDescriptor? media, List<PlayLine> lines) {
    _episodeMedia = media;
    _episodeLines = lines;
  }

  bool _hasLinesFor(SharedMediaDescriptor? media) =>
      _episodeLines.isNotEmpty && _episodeMedia?.sameTitle(media) == true;

  static bool _sameLogicalMediaAndLine(
    SharedMediaDescriptor a,
    SharedMediaDescriptor b,
  ) =>
      a.pluginId == b.pluginId &&
      a.repoUrl == b.repoUrl &&
      a.mediaId == b.mediaId &&
      a.lineIndex == b.lineIndex &&
      a.epId == b.epId;

  bool get _isTargetSoloMediaResolving {
    if (!widget.syncSession.isSolo || _expectedSoloMedia == null) {
      return false;
    }
    if (_localResolve.phase == MediaResolvePhase.resolvingStream) {
      return true;
    }
    if (_localResolve.phase == MediaResolvePhase.error) {
      return false;
    }
    final current = widget.localPlayer.currentMedia;
    return current == null ||
        !_sameLogicalMediaAndLine(current, _expectedSoloMedia!);
  }

  String? get _targetSoloMediaError {
    if (!widget.syncSession.isSolo || _expectedSoloMedia == null) {
      return null;
    }
    if (_localResolve.phase == MediaResolvePhase.error) {
      return _localResolve.message ?? '剧集解析失败，请重试';
    }
    return null;
  }

  bool _isTextInputFocused() {
    if (_bubbleFocusNode.hasFocus) return true;
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _onBubbleFocusChanged() {
    if (_bubbleFocusNode.hasFocus || _whisperFocusNode.hasFocus) {
      _hudAutoHideTimer?.cancel();
      _hudVisible = true;
    } else {
      _scheduleHudAutoHide();
    }
    if (mounted) setState(() {});
  }

  void _onVideoPreferencesChanged() {
    if (!_videoPrefs.preloadNextEpisode) {
      _lastPrefetchAttempt = null;
      widget.localPlayer.clearPrefetch();
    } else {
      _maybePrefetchNextEpisode();
    }
  }

  ({
    int lineIndex,
    EpisodeItem episode,
    SharedMediaDescriptor descriptor,
  })? _nextEpisodeCandidate(SharedMediaDescriptor? current) {
    if (current == null || !current.hasLogicalIds) return null;
    final lines = _hasLinesFor(current)
        ? _episodeLines
        : current.repoUrl.isEmpty
            ? LocalCatalogItem.linesForMedia(current.mediaId)
            : const <PlayLine>[];
    if (lines.isEmpty ||
        current.lineIndex < 0 ||
        current.lineIndex >= lines.length) {
      return null;
    }
    final episodes = lines[current.lineIndex].episodes;
    final idx = episodes.indexWhere((e) => e.epId == current.epId);
    if (idx < 0 || idx >= episodes.length - 1) return null;
    final nextEp = episodes[idx + 1];
    final nextDescriptor = SharedMediaDescriptor(
      pluginId: current.pluginId,
      repoUrl: current.repoUrl,
      mediaId: current.mediaId,
      lineIndex: current.lineIndex,
      epId: nextEp.epId,
      title: current.title,
      episodeTitle: nextEp.title,
      startPositionMs: 0,
    );
    return (
      lineIndex: current.lineIndex,
      episode: nextEp,
      descriptor: nextDescriptor,
    );
  }

  void _maybePrefetchNextEpisode() {
    if (!mounted || _exiting || _emptyRoom || !_videoPrefs.preloadNextEpisode) {
      return;
    }
    final current = _activeMedia;
    if (current == null) return;
    final durationMs = _duration.inMilliseconds;
    final positionMs = _position.inMilliseconds;
    if (durationMs < 60000) return;
    final remainingMs = durationMs - positionMs;
    if (remainingMs > 60000 && positionMs * 100 < durationMs * 85) return;
    final candidate = _nextEpisodeCandidate(current);
    if (candidate == null) return;
    final attemptKey = (
      cycle: widget.localPlayer.playbackCycle,
      epId: current.epId,
      nextEpId: candidate.episode.epId,
    );
    if (_lastPrefetchAttempt == attemptKey &&
        widget.localPlayer.hasPrefetchedNextEpisode) {
      return;
    }
    if (_lastPrefetchAttempt == attemptKey) return;
    _lastPrefetchAttempt = attemptKey;
    unawaited(
      widget.localPlayer.prefetchNextEpisode(
        candidate.descriptor,
        repository: widget.pluginHub?.repositoryService,
      ),
    );
  }

  Future<void> _retryCurrentStream() async {
    if (_exiting || _screenLocked || _retryingStream || _emptyRoom) return;
    setState(() => _retryingStream = true);
    try {
      await widget.localPlayer.retryCurrentStream(
        repository: widget.pluginHub?.repositoryService,
      );
    } on Exception catch (error) {
      if (mounted) {
        _showLocalToast(PluginHubController.formatPluginError(error));
      }
    } on StateError catch (error) {
      if (mounted) {
        _showLocalToast(PluginHubController.formatPluginError(error));
      }
    } finally {
      if (mounted) setState(() => _retryingStream = false);
    }
  }

  void _onPlaybackCompleted(bool completed) {
    if (!completed || !mounted || _exiting) return;
    if (!_videoPrefs.autoPlayNextEpisode) return;
    final session = widget.syncSession;
    if (!session.isSolo && !session.canControlRoom) return;
    final current = _activeMedia;
    final cycle = widget.localPlayer.playbackCycle;
    if (current == null || _lastAutoPlayedCycle == cycle) return;
    final candidate = _nextEpisodeCandidate(current);
    if (candidate == null) return;
    _lastAutoPlayedCycle = cycle;
    unawaited(_selectEpisode(candidate.lineIndex, candidate.episode));
  }

  void _onIncomingDuoReaction(DuoReactionEvent event) {
    if (!mounted) return;
    setState(() => _activeDuoReactions.add(event));
    late Timer timer;
    timer = Timer(const Duration(milliseconds: 3200), () {
      _duoReactionExpireTimers.remove(timer);
      if (!mounted) return;
      setState(() => _activeDuoReactions.removeWhere((e) => e.id == event.id));
    });
    _duoReactionExpireTimers.add(timer);
  }

  void _onSessionChanged() {
    if (_exiting) return;
    if (widget.syncSession.hasRoomSnapshot &&
        _episodeMedia?.sameTitle(_activeMedia) == false) {
      _rememberLines(null, const []);
      _lastPrefetchAttempt = null;
      _dismissedNextEpisodeKey = null;
      widget.localPlayer.clearPrefetch();
    }
    if (_awaitingHotPromoteSnapshot &&
        (widget.syncSession.hasRoomSnapshot || widget.syncSession.isSolo)) {
      _awaitingHotPromoteSnapshot = false;
    }
    if (widget.syncSession.isWaitingRoomReady &&
        _activeDrawer == _ActiveDrawer.episodes) {
      _closeDrawer();
    }
    if (widget.syncSession.activeMediaKind == ActiveRoomMediaKind.comic) {
      _lastPrefetchAttempt = null;
      _dismissedNextEpisodeKey = null;
      widget.localPlayer.clearPrefetch();
      if (_fullscreenActiveOrPending || _fullscreenAdapter.isFullscreen) {
        unawaited(_exitFullscreenIfActive());
      }
    }
    if (_isLongPressBoosting &&
        !widget.syncSession.isSolo &&
        !widget.syncSession.canControlRoom) {
      _onLongPressBoostEnd();
    }
    _reconcileInitialControlMode();
    _syncOverlayTimers();
  }

  void _reconcileInitialControlMode() {
    final desired = _desiredInitialControlMode;
    if (desired == null) return;
    final session = widget.syncSession;
    if (!session.isPartyRoom) {
      _desiredInitialControlMode = null;
      _initialControlModeRequested = false;
      return;
    }
    if (session.isHost && session.controlMode == desired) {
      _desiredInitialControlMode = null;
      _initialControlModeRequested = false;
      return;
    }
    if (session.isHost && !_initialControlModeRequested) {
      _initialControlModeRequested = true;
      // 旧版中转服可能忽略建房时指定的控场模式。
      session.toggleControlMode();
    }
  }

  void _handleToggleControlMode() {
    _desiredInitialControlMode = null;
    _initialControlModeRequested = false;
    widget.syncSession.toggleControlMode();
  }

  void _syncOverlayTimers() {
    final session = widget.syncSession;

    if (session.isWaitingRoomReady && !_wasWaitingBarrier) {
      _wasWaitingBarrier = true;
      _barrierCountdown = 10;
      _barrierTimer?.cancel();
      _barrierTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !widget.syncSession.isWaitingRoomReady) {
          timer.cancel();
          return;
        }
        setState(() {
          if (_barrierCountdown > 0) _barrierCountdown--;
        });
      });
    } else if (!session.isWaitingRoomReady && _wasWaitingBarrier) {
      _wasWaitingBarrier = false;
      _barrierTimer?.cancel();
    }

    if (!session.isSolo && session.isDetached && !_wasDetached) {
      _wasDetached = true;
      _detachedDuration = Duration.zero;
      _detachedTimer?.cancel();
      _detachedTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted ||
            widget.syncSession.isSolo ||
            !widget.syncSession.isDetached) {
          timer.cancel();
          return;
        }
        setState(() {
          _detachedDuration += const Duration(seconds: 1);
        });
      });
    } else if ((session.isSolo || !session.isDetached) && _wasDetached) {
      _wasDetached = false;
      _detachedTimer?.cancel();
      _detachedDuration = Duration.zero;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_exiting) return;
    final background = state != AppLifecycleState.resumed;
    if (state != AppLifecycleState.inactive) {
      unawaited(widget.localPlayer.setBackgroundPrefetchSuspended(background));
    }
    widget.syncSession.notifyAppLifecycle(
      inBackground: background,
      pauseVideo: background && state != AppLifecycleState.inactive,
    );
  }

  void _revealHud({bool autoHide = true}) {
    if (_screenLocked) return;
    if (!_hudVisible && mounted) {
      setState(() => _hudVisible = true);
    }
    if (autoHide) {
      _scheduleHudAutoHide();
    } else {
      _hudAutoHideTimer?.cancel();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route == route) return;
    _route?.unregisterPopEntry(this);
    _route = route;
    _route?.registerPopEntry(this);
    // Replacement completes popped without invoking PopEntry. Let the incoming
    // page claim the player in its first frame, before the old route disposes.
    route?.popped.then((_) {
      if (!mounted || _exiting || _route != route) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _route == route) _exitPlayback('watch_replaced');
      });
    });
  }

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      _exitPlayback('watch_pop');
    } else if (_fullscreenActiveOrPending) {
      unawaited(_exitFullscreenIfActive());
    }
  }

  void _exitPlayback(String reason) {
    // The outgoing route stays mounted while a new route can reuse the player.
    if (_exiting) return;
    widget.localPlayer.watchOwner = null;
    final session = widget.syncSession;
    if (session.comic.active || session.comic.promoting) return;
    if (session.credentialsSaveError != null && reason == 'watch_pop') {
      // Let the route owner retain the only reconnect credentials on save failure.
      final credentials = session.activeCredentials;
      scheduleMicrotask(() {
        if (session.localPlayer.watchOwner == null &&
            session.activeCredentials == credentials) {
          session.detachToSoloMode(silent: true);
        }
      });
    } else {
      session.detachToSoloMode(silent: true);
    }
    unawaited(widget.localPlayer.stopPlayback(reason: reason));
  }

  @override
  void onPopInvoked(bool didPop) => onPopInvokedWithResult(didPop, null);

  Future<void> _toggleFullscreen() async {
    if (_fullscreenActiveOrPending) {
      await _exitFullscreenIfActive();
    } else {
      setState(() => canPopNotifier.value = false);
      await _fullscreenAdapter.enterFullscreen();
    }
    if (!mounted ||
        _fullscreenActiveOrPending != _fullscreenAdapter.isFullscreen) {
      return;
    }
    final next = _fullscreenAdapter.isFullscreen;
    _showGestureIndicator(
      icon: next ? Icons.fullscreen_rounded : Icons.fullscreen_exit_rounded,
      label: next ? '已进入全屏' : '已退出全屏',
    );
    if (!_screenLocked) _revealHud();
  }

  Future<void> _exitFullscreenIfActive() async {
    if (!_fullscreenAdapter.isFullscreen) return;
    await _fullscreenAdapter.exitFullscreen();
    if (mounted) setState(() => canPopNotifier.value = true);
  }

  void _setAspectMode(VideoAspectMode mode) {
    if (_aspectMode == mode) return;
    setState(() => _aspectMode = mode);
    _videoKey.currentState?.update(fit: mode.boxFit);
    _showGestureIndicator(
      icon: Icons.aspect_ratio_rounded,
      label: '画面：${mode.label}',
    );
    _revealHud();
  }

  void _toggleScreenLock() {
    if (_screenLocked) {
      _lockButtonHideTimer?.cancel();
      setState(() {
        _screenLocked = false;
        _lockButtonVisible = false;
        _hudVisible = true;
      });
      _showGestureIndicator(
        icon: Icons.lock_open_rounded,
        label: '已解锁屏幕',
      );
      _scheduleHudAutoHide();
    } else {
      if (_isLongPressBoosting) _onLongPressBoostEnd();
      _hudAutoHideTimer?.cancel();
      setState(() {
        _screenLocked = true;
        _hudVisible = false;
        _duoReactionsOpen = false;
        _dragStartPosition = null;
        _dragPreviewPosition = null;
        _dragDeltaSeconds = 0;
        _isVerticalDragging = false;
        _lockButtonVisible = true;
      });
      if (_activeDrawer != _ActiveDrawer.none) _closeDrawer();
      _scheduleLockButtonHide();
    }
  }

  void _revealUnlockButton() {
    if (!_screenLocked || !mounted) return;
    setState(() => _lockButtonVisible = true);
    _scheduleLockButtonHide();
  }

  void _scheduleLockButtonHide() {
    _lockButtonHideTimer?.cancel();
    _lockButtonHideTimer = Timer(_hudAutoHideDelay, () {
      if (mounted && _screenLocked) {
        setState(() => _lockButtonVisible = false);
      }
    });
  }

  bool get _shouldPauseHudAutoHide =>
      !_videoPrefs.autoHideHud ||
      !_isPlaying ||
      _screenLocked ||
      _bubbleFocusNode.hasFocus ||
      _whisperFocusNode.hasFocus ||
      _isTextInputFocused() ||
      _duoReactionsOpen ||
      _contentSwitcherOpen ||
      _isLongPressBoosting ||
      _isVerticalDragging ||
      _dragPreviewPosition != null ||
      _activeDrawer != _ActiveDrawer.none;

  void _scheduleHudAutoHide() {
    _hudAutoHideTimer?.cancel();
    if (_shouldPauseHudAutoHide) {
      return;
    }
    _hudAutoHideTimer = Timer(_hudAutoHideDelay, () {
      if (!mounted || _shouldPauseHudAutoHide) {
        return;
      }
      setState(() => _hudVisible = false);
    });
  }

  void _showLocalToast(String msg) {
    if (!mounted) return;
    setState(() => _localToast = msg);
    _localToastTimer?.cancel();
    _localToastTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _localToast = null);
    });
  }

  void _showGestureIndicator({
    required IconData icon,
    required String label,
    double? progress,
    Alignment alignment = Alignment.center,
  }) {
    if (!mounted) return;
    setState(() {
      _gestureIcon = icon;
      _gestureLabel = label;
      _gestureProgress = progress;
      _gestureAlignment = alignment;
    });
    _gestureHintTimer?.cancel();
    _gestureHintTimer = Timer(const Duration(milliseconds: 750), () {
      if (mounted) {
        setState(() {
          _gestureIcon = null;
          _gestureLabel = null;
          _gestureProgress = null;
        });
      }
    });
  }

  void _onIncomingBubble(FloatingBubbleItem item) {
    if (!mounted) return;
    if (item.kind == 'POKE') {
      _playPokeRipple('${item.senderNickname} 戳了你一下');
      return;
    }
    _pushFloatingBubble(item);
  }

  void _pushFloatingBubble(FloatingBubbleItem item) {
    if (!mounted) return;
    setState(() => _activeBubbles.add(item));
    late Timer timer;
    timer = Timer(const Duration(milliseconds: 3800), () {
      _bubbleExpireTimers.remove(timer);
      if (!mounted) return;
      setState(() => _activeBubbles.removeWhere((b) => b.id == item.id));
    });
    _bubbleExpireTimers.add(timer);
  }

  void _playPokeRipple(String toastText) {
    if (_duoEffectsEnabled) {
      _pokeRippleCtrl.forward(from: 0);
      HapticFeedback.mediumImpact();
    }
    setState(() => _pokeToastText = toastText);
    _pokeToastTimer?.cancel();
    _pokeToastTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _pokeToastText = null);
    });
  }

  void _triggerDuoPoke() {
    if (!widget.syncSession.isDuoPrivate || _pokeCooldownSeconds > 0) return;
    widget.syncSession.sendDuoPoke();
    _playPokeRipple('已轻轻戳了戳对方');
    setState(() => _pokeCooldownSeconds = 3);
    _pokeCooldownTimer?.cancel();
    _pokeCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _pokeCooldownSeconds--;
        if (_pokeCooldownSeconds <= 0) {
          _pokeCooldownSeconds = 0;
          timer.cancel();
        }
      });
    });
  }

  void _sendQuickBubble(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    widget.syncSession.sendChatBubble(trimmed);
    _pushFloatingBubble(
      FloatingBubbleItem(
        id: 'local_${DateTime.now().microsecondsSinceEpoch}',
        senderNickname: widget.syncSession.myNickname,
        colorHex: widget.syncSession.isDuoPrivate ? '#E08A7B' : '#4CC9B0',
        content: trimmed,
      ),
    );
    _bubbleInput.clear();
  }

  Future<void> _togglePlayPause() async {
    if (_exiting || _emptyRoom) return;
    if (!_isPlaying && widget.syncSession.awaitingVideoResync) return;
    final player = widget.localPlayer;
    HapticFeedback.selectionClick();
    if (_isPlaying) {
      await player.pauseByUser();
      _showGestureIndicator(
        icon: Icons.pause_rounded,
        label: '已暂停',
      );
    } else {
      if (!await player.play(byUser: true)) {
        _showLocalToast('视频源不可用，请检查授权后重新选集');
        return;
      }
      _showGestureIndicator(
        icon: Icons.play_arrow_rounded,
        label: '播放中',
      );
    }
  }

  void _seekRelative(int deltaSeconds,
      {Alignment alignment = Alignment.center}) {
    if (_emptyRoom) return;
    final raw = _position + Duration(seconds: deltaSeconds);
    final clamped = raw.isNegative
        ? Duration.zero
        : (_duration > Duration.zero && raw > _duration ? _duration : raw);
    unawaited(widget.localPlayer.seekByUser(clamped));
    _showGestureIndicator(
      icon: deltaSeconds > 0 ? Icons.forward_10_rounded : Icons.replay_10_rounded,
      label: deltaSeconds > 0 ? '+${deltaSeconds}s' : '${deltaSeconds}s',
      alignment: alignment,
    );
  }

  Future<void> _adjustVolume(double delta) async {
    final current = widget.localPlayer.effectiveVolume;
    final next = (current + delta).clamp(0.0, 100.0);
    await widget.localPlayer.player.setVolume(next);
    if (!mounted) return;
    _showGestureIndicator(
      icon: next == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: '音量 ${next.round()}%',
      progress: next / 100.0,
    );
  }

  void _onLongPressBoostStart() {
    if (_screenLocked ||
        _emptyRoom ||
        _activeDrawer != _ActiveDrawer.none ||
        !_isPlaying ||
        _isLongPressBoosting) {
      return;
    }
    final session = widget.syncSession;
    if (!session.isSolo && !session.canControlRoom) {
      _showLocalToast('主持人模式下暂不支持长按倍速快放');
      return;
    }
    _hudAutoHideTimer?.cancel();
    HapticFeedback.lightImpact();
    setState(() => _isLongPressBoosting = true);
    unawaited(widget.localPlayer.setTemporarySpeed(2.0));
  }

  void _onLongPressBoostEnd() {
    if (!_isLongPressBoosting) return;
    _isLongPressBoosting = false;
    unawaited(widget.localPlayer.clearTemporarySpeed());
    if (mounted) {
      setState(() {});
      _scheduleHudAutoHide();
    }
  }

  void _onVerticalDragStart(
    DragStartDetails details,
    double viewportWidth,
  ) {
    if (_screenLocked || _emptyRoom || _activeDrawer != _ActiveDrawer.none) {
      return;
    }
    _isVerticalDragging = true;
    _verticalDraggingRight = details.localPosition.dx >= viewportWidth / 2;
    _hudAutoHideTimer?.cancel();
  }

  void _onVerticalDragUpdate(
    DragUpdateDetails details,
    double viewportHeight,
  ) {
    if (!_isVerticalDragging || viewportHeight <= 0) return;
    final span = (viewportHeight * 0.60).clamp(160.0, 420.0);
    final deltaFraction = -details.delta.dy / span;
    if (_verticalDraggingRight) {
      final current = widget.localPlayer.effectiveVolume;
      final next = (current + deltaFraction * 100.0).clamp(0.0, 100.0);
      unawaited(widget.localPlayer.player.setVolume(next));
      _showGestureIndicator(
        icon: next == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        label: '音量 ${next.round()}%',
        progress: next / 100.0,
      );
    } else {
      final next = (_cinemaBrightness + deltaFraction * 0.85).clamp(0.15, 1.0);
      setState(() => _cinemaBrightness = next);
      _showGestureIndicator(
        icon: next < 0.45
            ? Icons.brightness_low_rounded
            : Icons.brightness_high_rounded,
        label: '亮度 ${(next * 100).round()}%',
        progress: next,
      );
    }
  }

  void _onVerticalDragEnd([DragEndDetails? _]) {
    if (!_isVerticalDragging) return;
    _isVerticalDragging = false;
    _scheduleHudAutoHide();
  }

  void _onPointerScroll(PointerScrollEvent event) {
    if (_screenLocked || _emptyRoom || _activeDrawer != _ActiveDrawer.none) {
      return;
    }
    if (event.scrollDelta.dy == 0) return;
    final delta = event.scrollDelta.dy < 0 ? 5.0 : -5.0;
    unawaited(_adjustVolume(delta));
  }

  Future<void> _openContentSwitcher({
    RoomMediaKind initialKind = RoomMediaKind.video,
  }) async {
    if (_activeDrawer != _ActiveDrawer.none) {
      _closeDrawer();
    }
    final session = widget.syncSession;
    _hudAutoHideTimer?.cancel();
    setState(() {
      _contentSwitcherOpen = true;
      _hudVisible = true;
    });
    try {
      await (widget.onOpenContentSwitcher?.call(initialKind) ??
          showRoomMediaSwitcherSheet(
            context,
            initialKind: initialKind,
            session: session,
            pluginHub: widget.pluginHub,
            comicHub: widget.comicHub,
            onVideoSelected: _rememberLines,
          ));
    } finally {
      if (mounted) {
        setState(() => _contentSwitcherOpen = false);
        _scheduleHudAutoHide();
      } else {
        _contentSwitcherOpen = false;
      }
    }
  }

  Future<void> _stepSpeed(int direction) async {
    if (_emptyRoom) return;
    final current = widget.localPlayer.baseSpeed;
    var bestIdx = 0;
    var bestDiff = (current - _speedSteps.first).abs();
    for (int i = 1; i < _speedSteps.length; i++) {
      final diff = (current - _speedSteps[i]).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    final nextIdx = (bestIdx + direction).clamp(0, _speedSteps.length - 1);
    final nextSpeed = _speedSteps[nextIdx];
    HapticFeedback.selectionClick();
    await widget.localPlayer.setSpeedByUser(nextSpeed);
    _showGestureIndicator(
      icon: Icons.speed_rounded,
      label: '倍速 ${nextSpeed}x',
    );
  }

  Future<void> _toggleMute() async {
    final player = widget.localPlayer.player;
    if (_isMuted) {
      await player.setVolume(_volumeBeforeMute);
      _showGestureIndicator(
        icon: Icons.volume_up_rounded,
        label: '音量 ${_volumeBeforeMute.round()}%',
      );
    } else {
      await player.setVolume(0);
      _showGestureIndicator(
        icon: Icons.volume_off_rounded,
        label: '已静音',
      );
    }
  }

  Future<void> _copyInviteCode() async {
    final code = widget.syncSession.activeCredentials?.inviteCode;
    if (code == null || code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    _showLocalToast('已复制邀请码 ${CadenceTypography.formatRoomCode(code)}');
  }

  void _detachToSolo() {
    widget.syncSession.detachToSoloMode();
    _closeDrawer();
    setState(() {
      _activeBubbles.clear();
      _activeDuoReactions.clear();
      _duoReactionsOpen = false;
      _localResolve = MediaResolveState.idle;
      _expectedSoloMedia = widget.localPlayer.currentMedia;
    });
    _showLocalToast('已退出房间 · 当前进度已保留');
  }

  Future<void> _selectEpisode(int lineIndex, EpisodeItem ep) async {
    final current = _activeMedia;
    if (current == null) return;
    final next = SharedMediaDescriptor(
      pluginId: current.pluginId,
      repoUrl: current.repoUrl,
      mediaId: current.mediaId,
      lineIndex: lineIndex,
      epId: ep.epId,
      title: current.title,
      episodeTitle: ep.title,
      startPositionMs: 0,
    );
    _dismissedNextEpisodeKey = null;
    _closeDrawer();
    await _loadMedia(next);
    if (mounted && widget.localPlayer.currentMedia?.sameEpisode(next) == true) {
      _showLocalToast('已切换至 ${ep.title}');
    }
  }

  Future<void> _selectCatalogMedia(
    SharedMediaDescriptor descriptor,
    List<PlayLine> lines,
  ) async {
    _dismissedNextEpisodeKey = null;
    _rememberLines(descriptor, lines);
    _closeDrawer();
    await _loadMedia(descriptor);
    if (mounted &&
        widget.localPlayer.currentMedia?.sameEpisode(descriptor) == true) {
      _showLocalToast('已选片：${descriptor.title}');
    }
  }

  Future<void> _openPluginSearchSheet() async {
    final hub = widget.pluginHub;
    if (hub == null) return;
    if (!widget.syncSession.canControlRoom) {
      _showLocalToast('当前为主持人模式，仅房主或主持人可切换房间剧集与线路');
      return;
    }
    if (_activeDrawer != _ActiveDrawer.none) {
      _closeDrawer();
    }
    await showPluginHubSheet(
      context,
      pluginHub: hub,
      onPlayEpisode: (descriptor, lines) {
        if (!mounted) return;
        unawaited(_selectCatalogMedia(descriptor, lines));
      },
    );
  }

  Future<void> _loadMedia(
    SharedMediaDescriptor descriptor, {
    bool retry = false,
  }) async {
    if (!mounted || _exiting) return;
    final session = widget.syncSession;
    if (retry && session.mediaError != null) {
      session.resyncToRoom();
      return;
    }
    final customRetry = retry ? widget.onRetryMedia : null;
    if (!session.isSolo && customRetry == null) {
      return session.switchToVideo(descriptor);
    }
    if (session.isSolo) {
      _expectedSoloMedia = descriptor;
    }
    final loading = MediaResolveState(
      phase: MediaResolvePhase.resolvingStream,
      descriptor: descriptor,
    );
    setState(() => _localResolve = loading);
    try {
      await (customRetry ?? session.loadMedia)(descriptor);
      if (mounted && _localResolve == loading) {
        if (customRetry == null && session.isSolo) {
          final current = widget.localPlayer.currentMedia;
          if (current == null ||
              !_sameLogicalMediaAndLine(current, descriptor)) {
            setState(() {
              _localResolve = MediaResolveState(
                phase: MediaResolvePhase.error,
                descriptor: descriptor,
                message: '未能加载所选剧集，请重试',
              );
            });
            return;
          }
        }
        setState(() => _localResolve = MediaResolveState.idle);
      }
    } catch (e) {
      if (e is! Exception && e is! StateError) rethrow;
      if (mounted && _localResolve == loading) {
        setState(() {
          _localResolve = MediaResolveState(
            phase: MediaResolvePhase.error,
            descriptor: descriptor,
            message: PluginHubController.formatPluginError(e),
          );
        });
      }
    }
  }

  Future<void> _handleHotPromote({
    required SessionMode targetMode,
    required String serverUrl,
    required String nickname,
    required int maxMembers,
    String spaceName = '',
    String description = '',
    String? controlMode,
  }) async {
    if (_isTargetSoloMediaResolving || _targetSoloMediaError != null) {
      return;
    }
    final expected = _expectedSoloMedia;
    final loaded = widget.localPlayer.currentMedia;
    if (expected != null &&
        (loaded == null || !_sameLogicalMediaAndLine(loaded, expected))) {
      return;
    }
    setState(() {
      _promoteBusy = true;
      _promoteError = null;
    });
    try {
      final partyControlMode = targetMode == SessionMode.partyRoom
          ? (controlMode == 'HOST_ONLY' || controlMode == 'CO_CONTROL'
              ? controlMode
              : 'CO_CONTROL')
          : null;
      final resolvedName = spaceName.trim().isNotEmpty
          ? spaceName.trim()
          : (targetMode == SessionMode.duoPrivate ? '我们的情侣房' : '好友多人房');
      final creds = await _api.createSpace(
        serverBaseUrl: serverUrl.isEmpty ? widget.serverBaseUrl : serverUrl,
        mode: targetMode,
        deviceId: widget.deviceId,
        nickname: nickname,
        spaceName: resolvedName,
        description:
            targetMode == SessionMode.partyRoom ? description.trim() : '',
        maxMembers: maxMembers,
        controlMode: partyControlMode,
      ).onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted || _exiting) return;
      _desiredInitialControlMode = partyControlMode;
      _initialControlModeRequested = false;
      _awaitingHotPromoteSnapshot = true;
      widget.syncSession.attachSpace(
        creds,
        promoteCurrentPlayback: true,
      );
      if (!mounted) return;
      _closeDrawer();
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showLocalToast(
          '房间已创建 · 邀请码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _promoteError = '无法连接同步服务器（当前播放不受影响）：$e',
        );
      }
    } finally {
      if (mounted) setState(() => _promoteBusy = false);
    }
  }

  void _closeDrawer() {
    setState(() => _activeDrawer = _ActiveDrawer.none);
    _scheduleHudAutoHide();
  }

  Future<void> _openDrawer(_ActiveDrawer drawer) async {
    if (_activeDrawer == drawer) {
      _closeDrawer();
      return;
    }
    final media = _activeMedia;
    if (drawer == _ActiveDrawer.episodes && !_hasLinesFor(media)) {
      final hub = widget.pluginHub;
      if (media == null) {
        _rememberLines(null, const []);
      } else if (media.repoUrl.isEmpty) {
        _rememberLines(media, LocalCatalogItem.linesForMedia(media.mediaId));
      } else {
        final plugin = hub?.allPlugins
            .where((item) =>
                item.id == media.pluginId && item.repoUrl == media.repoUrl)
            .firstOrNull;
        if (plugin == null) {
          _showLocalToast('请先在插件中心订阅「${media.pluginId}」的仓库');
          return;
        }
        try {
          final detail = await hub!.getDetail(plugin, media.mediaId);
          if (!mounted || _activeMedia != media) return;
          _rememberLines(media, detail.lines);
        } on PluginHubException catch (error) {
          if (mounted) _showLocalToast(error.message);
          return;
        }
      }
    }
    _hudAutoHideTimer?.cancel();
    setState(() {
      _hudVisible = true;
      _promoteError = null;
      _activeDrawer = drawer;
    });
  }

  Future<void> _openRoomManagementDrawer({
    PartyManageTab initialTab = PartyManageTab.members,
  }) async {
    if (_activeDrawer == _ActiveDrawer.roomManage &&
        _roomManageInitialTab == initialTab) {
      _closeDrawer();
      return;
    }
    _hudAutoHideTimer?.cancel();
    setState(() {
      _hudVisible = true;
      _roomManageInitialTab = initialTab;
      _activeDrawer = _ActiveDrawer.roomManage;
    });
  }

  String _memberStateLabel(RoomMemberPresence m) {
    if (!m.isOnline) return '离线';
    return switch (m.state) {
      'BUFFERING' => '缓冲中…',
      'BACKGROUND' => '后台运行',
      'DETACHED' => '本地暂离',
      _ => '同步播放中',
    };
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_screenLocked || _emptyRoom) return;
    if (_activeDrawer != _ActiveDrawer.none) return;
    _hudAutoHideTimer?.cancel();
    setState(() {
      _dragStartPosition = _position;
      _dragPreviewPosition = _position;
      _dragDeltaSeconds = 0;
    });
  }

  void _onHorizontalDragUpdate(
    DragUpdateDetails details,
    double viewportWidth,
  ) {
    final start = _dragStartPosition;
    if (start == null || viewportWidth <= 0) return;

    final spanSeconds = _duration > Duration.zero
        ? (_duration.inSeconds * 0.35).clamp(60.0, 240.0)
        : 120.0;
    final step = (details.delta.dx / viewportWidth) * spanSeconds;
    final currentPreview = _dragPreviewPosition ?? start;
    final nextMs = currentPreview.inMilliseconds + (step * 1000).round();
    final maxMs = _duration > Duration.zero ? _duration.inMilliseconds : null;
    final clampedMs = maxMs != null ? nextMs.clamp(0, maxMs) : (nextMs < 0 ? 0 : nextMs);
    final nextDuration = Duration(milliseconds: clampedMs);

    setState(() {
      _dragPreviewPosition = nextDuration;
      _dragDeltaSeconds = (nextDuration - start).inSeconds;
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final preview = _dragPreviewPosition;
    final delta = _dragDeltaSeconds;
    setState(() {
      _dragStartPosition = null;
      _dragPreviewPosition = null;
      _dragDeltaSeconds = 0;
    });
    if (!_emptyRoom && preview != null && delta != 0) {
      unawaited(widget.localPlayer.seekByUser(preview));
    }
    _scheduleHudAutoHide();
  }

  void _onHorizontalDragCancel() {
    if (_dragPreviewPosition == null) return;
    setState(() {
      _dragStartPosition = null;
      _dragPreviewPosition = null;
      _dragDeltaSeconds = 0;
    });
    _scheduleHudAutoHide();
  }

  void _handleDismissOverlay() {
    if (_isTextInputFocused()) {
      FocusManager.instance.primaryFocus?.unfocus();
      _watchFocusNode.requestFocus();
      return;
    }
    if (_activeDrawer != _ActiveDrawer.none) {
      _closeDrawer();
      _watchFocusNode.requestFocus();
      return;
    }
    if (_duoReactionsOpen) {
      setState(() => _duoReactionsOpen = false);
      _watchFocusNode.requestFocus();
      _scheduleHudAutoHide();
      return;
    }
    if (_fullscreenActiveOrPending || _fullscreenAdapter.isFullscreen) {
      unawaited(_exitFullscreenIfActive());
      _watchFocusNode.requestFocus();
      return;
    }
    if (_screenLocked) {
      _revealUnlockButton();
    }
  }

  static const Map<ShortcutActivator, Intent> _shortcutMap = {
    SingleActivator(LogicalKeyboardKey.space): _TogglePlayPauseIntent(),
    SingleActivator(LogicalKeyboardKey.arrowRight): _SeekRelativeIntent(10),
    SingleActivator(LogicalKeyboardKey.arrowLeft): _SeekRelativeIntent(-10),
    SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
        _SeekRelativeIntent(30),
    SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
        _SeekRelativeIntent(-30),
    SingleActivator(LogicalKeyboardKey.arrowUp): _AdjustVolumeIntent(5),
    SingleActivator(LogicalKeyboardKey.arrowDown): _AdjustVolumeIntent(-5),
    SingleActivator(LogicalKeyboardKey.bracketLeft): _StepSpeedIntent(-1),
    SingleActivator(LogicalKeyboardKey.bracketRight): _StepSpeedIntent(1),
    SingleActivator(LogicalKeyboardKey.keyF): _ToggleFullscreenIntent(),
    SingleActivator(LogicalKeyboardKey.keyM): _ToggleMuteIntent(),
    SingleActivator(LogicalKeyboardKey.keyP): _TriggerPokeIntent(),
    SingleActivator(LogicalKeyboardKey.keyR): _ResyncIntent(),
    SingleActivator(LogicalKeyboardKey.keyU):
        _ToggleDrawerIntent(_ActiveDrawer.hotPromote),
    SingleActivator(LogicalKeyboardKey.keyE):
        _ToggleDrawerIntent(_ActiveDrawer.episodes),
    SingleActivator(LogicalKeyboardKey.escape): _DismissOverlayIntent(),
  };

  Map<Type, Action<Intent>> _buildActions(SyncSessionController session) {
    bool allowPlaybackKey() => !_isTextInputFocused() && !_screenLocked;

    return {
      _TogglePlayPauseIntent: _GuardedAction<_TogglePlayPauseIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (_) => unawaited(_togglePlayPause()),
      ),
      _SeekRelativeIntent: _GuardedAction<_SeekRelativeIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) {
          final step = intent.deltaSeconds.abs() == 10
              ? (intent.deltaSeconds > 0
                  ? _videoPrefs.seekStepSeconds
                  : -_videoPrefs.seekStepSeconds)
              : intent.deltaSeconds;
          _seekRelative(
            step,
            alignment:
                step > 0 ? Alignment.centerRight : Alignment.centerLeft,
          );
        },
      ),
      _AdjustVolumeIntent: _GuardedAction<_AdjustVolumeIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) => unawaited(_adjustVolume(intent.delta)),
      ),
      _StepSpeedIntent: _GuardedAction<_StepSpeedIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) => unawaited(_stepSpeed(intent.direction)),
      ),
      _ToggleFullscreenIntent: _GuardedAction<_ToggleFullscreenIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (_) => unawaited(_toggleFullscreen()),
      ),
      _ToggleMuteIntent: _GuardedAction<_ToggleMuteIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (_) => unawaited(_toggleMute()),
      ),
      _TriggerPokeIntent: _GuardedAction<_TriggerPokeIntent>(
        isAllowed: () => allowPlaybackKey() && session.isDuoPrivate,
        onInvoke: (_) => _triggerDuoPoke(),
      ),
      _ResyncIntent: _GuardedAction<_ResyncIntent>(
        isAllowed: () =>
            allowPlaybackKey() && !session.isSolo && session.isDetached,
        onInvoke: (_) => session.resyncToRoom(),
      ),
      _ToggleDrawerIntent: _GuardedAction<_ToggleDrawerIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) {
          if (intent.drawer == _ActiveDrawer.hotPromote && !session.isSolo) {
            return;
          }
          _openDrawer(intent.drawer);
        },
      ),
      _DismissOverlayIntent: CallbackAction<_DismissOverlayIntent>(
        onInvoke: (_) {
          _handleDismissOverlay();
          return null;
        },
      ),
    };
  }

  String? _effectiveReconnectMessage(SyncSessionController session) {
    if (session.isSolo) return null;
    if (session.credentialsSaveError != null) return '空间凭证保存失败，退出后可能无法恢复';
    final explicit = widget.reconnectStatus?.value;
    if (explicit != null && explicit.trim().isNotEmpty) return explicit.trim();
    final notice = session.latestNotice;
    if (notice != null && (notice.contains('重连') || notice.contains('断开'))) {
      return notice;
    }
    return null;
  }

  @override
  void dispose() {
    _route?.unregisterPopEntry(this);
    widget.syncSession.removeListener(_onSessionChanged);
    _exitPlayback('watch_dispose');
    canPopNotifier.dispose();
    if (_isLongPressBoosting && widget.localPlayer.watchOwner == null) {
      unawaited(widget.localPlayer.clearTemporarySpeed());
    }
    if (widget.localPlayer.watchOwner == null && _fullscreenAdapter.isFullscreen) {
      unawaited(_fullscreenAdapter.exitFullscreen());
    }
    WidgetsBinding.instance.removeObserver(this);
    _videoPrefsController?.removeListener(_onVideoPreferencesChanged);
    _bubbleFocusNode.removeListener(_onBubbleFocusChanged);
    _whisperFocusNode.removeListener(_onBubbleFocusChanged);
    _hudAutoHideTimer?.cancel();
    _lockButtonHideTimer?.cancel();
    _pokeCooldownTimer?.cancel();
    _pokeToastTimer?.cancel();
    _localToastTimer?.cancel();
    _gestureHintTimer?.cancel();
    _barrierTimer?.cancel();
    _detachedTimer?.cancel();
    for (final t in _bubbleExpireTimers) {
      t.cancel();
    }
    _bubbleExpireTimers.clear();
    for (final t in _duoReactionExpireTimers) {
      t.cancel();
    }
    _duoReactionExpireTimers.clear();
    _bubbleSub?.cancel();
    _duoReactionSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _volumeSub?.cancel();
    _completedSub?.cancel();
    _pokeRippleCtrl.dispose();
    _bubbleInput.dispose();
    _bubbleFocusNode.dispose();
    _whisperFocusNode.dispose();
    _watchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.syncSession;
    final lp = widget.localPlayer;
    final resolution = widget.mediaResolveState ?? widget.pluginHub?.resolveState;

    final videoPrefsCtrl = _videoPrefsController;
    final listenables = <Listenable>[
      session,
      lp,
      if (videoPrefsCtrl != null) videoPrefsCtrl,
      if (widget.roomPreferences != null) widget.roomPreferences!,
      if (resolution != null) resolution,
      if (widget.reconnectStatus != null) widget.reconnectStatus!,
    ];

    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      child: _persistentVideoSurface,
      builder: (context, videoChild) {
        final failure = session.mediaError;
        final pluginState = resolution?.value ?? MediaResolveState.idle;
        final resolveState = pluginState.phase == MediaResolvePhase.idle
            ? _localResolve
            : pluginState;
        final errorMessage = switch (failure?.code) {
          MediaFailure.repositoryNotSubscribed =>
            '尚未订阅插件「${failure!.media.pluginId}」的仓库，请在插件中心确认来源并订阅后重试',
          MediaFailure.resolutionFailed => '媒体解析或加载失败，请检查扩展后重试',
          MediaFailure.timeout => '媒体准备超时，请检查网络后重试',
          null => resolveState.hasError
              ? resolveState.message ?? '媒体解析失败，请重试'
              : null,
        };
        final reconnectMsg = _effectiveReconnectMessage(session);
        final activeMedia = _activeMedia;
        final showEmptyMediaGuide = activeMedia == null &&
            failure == null &&
            !resolveState.isLoading &&
            !session.isWaitingRoomReady &&
            errorMessage == null &&
            _activeDrawer == _ActiveDrawer.none;

        return CadenceModeTheme(
          mode: session.mode,
          child: Builder(
            builder: (themedContext) {
              final tokens = themedContext.cadence;
              return Shortcuts(
                shortcuts: _shortcutMap,
                child: Actions(
                  actions: _buildActions(session),
                  child: Focus(
                    focusNode: _watchFocusNode,
                    autofocus: true,
                    child: Scaffold(
                        backgroundColor: tokens.surfaceCinema,
                        body: MouseRegion(
                          onHover: (_) => _revealHud(),
                          cursor: _hudVisible || _screenLocked
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.none,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final tinyViewport =
                                  constraints.maxWidth < 260 ||
                                  constraints.maxHeight < 120;
                              final isShortLandscape =
                                  constraints.maxHeight < 480;
                              final isCompactBottom =
                                  constraints.maxWidth < 680 && !session.isSolo;
                              final showEditor =
                                  session.isDuoPrivate && _duoReactionsOpen;
                              final compactEditor =
                                  showEditor && isShortLandscape;
                              final editingWhisper = showEditor &&
                                  (isShortLandscape ||
                                      _whisperFocusNode.hasFocus ||
                                      MediaQuery.viewInsetsOf(themedContext)
                                              .bottom >
                                          0);
                              final subtitleSafeBottom =
                                  (constraints.maxHeight * 0.22).clamp(
                                isShortLandscape ? 72.0 : 96.0,
                                220.0,
                              );
                              final isWideOverlay = constraints.maxWidth >= 680;
                              final sideDrawerWidth =
                                  (constraints.maxWidth * 0.44)
                                      .clamp(300.0, 340.0);
                              final bottomDrawerHeight =
                                  (constraints.maxHeight * 0.62).clamp(
                                260.0,
                                (constraints.maxHeight * 0.78)
                                    .clamp(260.0, 480.0),
                              );
                              final topHudMargin =
                                  isShortLandscape ? 4.0 : 10.0;
                              final bottomHudMargin =
                                  isShortLandscape ? 4.0 : 10.0;
                              final sideHudMargin = constraints.maxWidth < 360
                                  ? 8.0
                                  : (isShortLandscape ? 10.0 : 14.0);
                              final hudRightInset = sideHudMargin +
                                  (isWideOverlay &&
                                          _activeDrawer != _ActiveDrawer.none
                                      ? sideDrawerWidth
                                      : 0.0);
                              final videoViewportSize = _aspectMode
                                  .computeViewportSize(constraints.biggest);
                              final brightnessOverlayAlpha =
                                  (((1.0 - _cinemaBrightness) / 0.85) * 0.72)
                                      .clamp(0.0, 0.72);
                              final canSwitchRoomMedia = !session.isSolo &&
                                  (widget.comicHub != null ||
                                      session.localComic != null ||
                                      widget.onOpenContentSwitcher != null);
                              final showBufferingIndicator = !tinyViewport &&
                                  (lp.isBuffering || _retryingStream) &&
                                  !_emptyRoom &&
                                  failure == null &&
                                  !resolveState.isLoading &&
                                  errorMessage == null &&
                                  !session.isWaitingRoomReady &&
                                  !compactEditor &&
                                  _dragPreviewPosition == null &&
                                  _gestureIcon == null;
                              final nextEpCandidate =
                                  _nextEpisodeCandidate(activeMedia);
                              final nextEpKey = activeMedia != null &&
                                      nextEpCandidate != null
                                  ? '${activeMedia.mediaId}:${activeMedia.lineIndex}:${nextEpCandidate.episode.epId}'
                                  : null;
                              final showNextEpisodeReady = !tinyViewport &&
                                  lp.hasPrefetchedNextEpisode &&
                                  nextEpCandidate != null &&
                                  nextEpKey != _dismissedNextEpisodeKey &&
                                  !_emptyRoom &&
                                  !_screenLocked &&
                                  !editingWhisper &&
                                  !session.isDetached &&
                                  (session.isSolo || session.canControlRoom) &&
                                  failure == null &&
                                  !resolveState.isLoading &&
                                  errorMessage == null &&
                                  !session.isWaitingRoomReady &&
                                  _activeDrawer == _ActiveDrawer.none;

                              return Stack(
                                children: [
                                  // Z0: Persistent Video Surface in fixed Center -> SizedBox tree
                                  // (NEVER recreated on mode/HUD/aspect/fullscreen/viewport switches!)
                                  Positioned.fill(
                                    key: const ValueKey(
                                        'cadence_video_surface_slot'),
                                    child: Offstage(
                                      offstage: _emptyRoom || tinyViewport,
                                      child: Center(
                                        child: SizedBox(
                                          key: const ValueKey(
                                              'watch_video_aspect_box'),
                                          width: videoViewportSize.width,
                                          height: videoViewportSize.height,
                                          child: videoChild!,
                                        ),
                                      ),
                                    ),
                                  ),

                                  if (!tinyViewport) ...[

                                  // Z0.5: Zero-dependency software cinema brightness dimmer
                                  if (brightnessOverlayAlpha > 0.005)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: ColoredBox(
                                          key: const ValueKey(
                                              'watch_brightness_overlay'),
                                          color: Colors.black.withValues(
                                            alpha: brightnessOverlayAlpha,
                                          ),
                                        ),
                                      ),
                                    ),

                                  // Gesture zone: single-tap HUD/unlock toggle, 3-zone double-tap,
                                  // long-press 2.0x boost, horizontal seek preview, left/right
                                  // vertical brightness/volume swipe, and desktop wheel volume.
                                  Positioned.fill(
                                    child: Listener(
                                      behavior: HitTestBehavior.translucent,
                                      onPointerSignal: (event) {
                                        if (event is PointerScrollEvent) {
                                          _onPointerScroll(event);
                                        }
                                      },
                                      child: GestureDetector(
                                        key: const ValueKey(
                                            'watch_gesture_layer'),
                                        behavior: HitTestBehavior.translucent,
                                        onTap: () {
                                          if (_screenLocked) {
                                            if (_lockButtonVisible) {
                                              _lockButtonHideTimer?.cancel();
                                              setState(() =>
                                                  _lockButtonVisible = false);
                                            } else {
                                              _revealUnlockButton();
                                            }
                                            return;
                                          }
                                          if (_activeDrawer !=
                                              _ActiveDrawer.none) {
                                            _closeDrawer();
                                            return;
                                          }
                                          setState(
                                              () => _hudVisible = !_hudVisible);
                                          if (_hudVisible) {
                                            _scheduleHudAutoHide();
                                          } else {
                                            _hudAutoHideTimer?.cancel();
                                          }
                                        },
                                        onDoubleTapDown: (details) {
                                          _doubleTapRatio =
                                              details.localPosition.dx /
                                                  constraints.maxWidth;
                                        },
                                        onDoubleTapCancel: () =>
                                            _doubleTapRatio = null,
                                        onDoubleTap: () {
                                          final ratio = _doubleTapRatio;
                                          _doubleTapRatio = null;
                                          if (ratio == null ||
                                              _screenLocked ||
                                              _emptyRoom ||
                                              _activeDrawer !=
                                                  _ActiveDrawer.none) {
                                            return;
                                          }
                                          final step =
                                              _videoPrefs.seekStepSeconds;
                                          if (ratio < 1 / 3) {
                                            _seekRelative(
                                              -step,
                                              alignment: Alignment.centerLeft,
                                            );
                                          } else if (ratio > 2 / 3) {
                                            _seekRelative(
                                              step,
                                              alignment: Alignment.centerRight,
                                            );
                                          } else {
                                            unawaited(_togglePlayPause());
                                          }
                                        },
                                        onLongPressStart: (_) =>
                                            _onLongPressBoostStart(),
                                        onLongPressEnd: (_) =>
                                            _onLongPressBoostEnd(),
                                        onLongPressCancel: _onLongPressBoostEnd,
                                        onHorizontalDragStart:
                                            _onHorizontalDragStart,
                                        onHorizontalDragUpdate: (details) =>
                                            _onHorizontalDragUpdate(
                                          details,
                                          constraints.maxWidth,
                                        ),
                                        onHorizontalDragEnd:
                                            _onHorizontalDragEnd,
                                        onHorizontalDragCancel:
                                            _onHorizontalDragCancel,
                                        onVerticalDragStart: (details) =>
                                            _onVerticalDragStart(
                                          details,
                                          constraints.maxWidth,
                                        ),
                                        onVerticalDragUpdate: (details) =>
                                            _onVerticalDragUpdate(
                                          details,
                                          constraints.maxHeight,
                                        ),
                                        onVerticalDragEnd: _onVerticalDragEnd,
                                        onVerticalDragCancel:
                                            _onVerticalDragEnd,
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ),

                                // Z1: Top & bottom protective gradient scrims
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  height: isShortLandscape ? 92 : 120,
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          CadenceTokens.modeTransitionDuration,
                                      curve: CadenceTokens.modeTransitionCurve,
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: CadenceTokens.scrimTop,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  bottom: 0,
                                  left: 0,
                                  right: 0,
                                  height: isShortLandscape ? 112 : 150,
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          CadenceTokens.modeTransitionDuration,
                                      curve: CadenceTokens.modeTransitionCurve,
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: CadenceTokens.scrimBottom,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // Z3: Empty-room media selection guide (above Z0 persistent Video surface)
                                if (showEmptyMediaGuide)
                                  Positioned.fill(
                                    child: SafeArea(
                                      child: Center(
                                        child: WatchEmptyMediaGuide(
                                          mode: session.mode,
                                          canControl: session.canControlRoom,
                                          onOpenEpisodes: () =>
                                              unawaited(_openContentSwitcher()),
                                          onOpenComicPicker: canSwitchRoomMedia
                                              ? () => unawaited(
                                                    _openContentSwitcher(
                                                      initialKind:
                                                          RoomMediaKind.comic,
                                                    ),
                                                  )
                                              : null,
                                          onOpenPluginSearch:
                                              widget.pluginHub != null
                                                  ? _openPluginSearchSheet
                                                  : null,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Z3 + Z4 + Z5: Unified top cinema layout flow inside SafeArea so
                                // wrapped multi-row WatchTopHud NEVER overlaps PartyBarrierHud,
                                // notice/reconnect pills, duo poke toast, or floating bubbles.
                                Positioned(
                                  top: topHudMargin,
                                  left: sideHudMargin,
                                  right: hudRightInset,
                                  bottom:
                                      editingWhisper ? 0 : subtitleSafeBottom,
                                  child: SafeArea(
                                    bottom: editingWhisper,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (!compactEditor)
                                          AnimatedOpacity(
                                            key: const ValueKey(
                                                'watch_top_hud_opacity'),
                                            opacity: _hudVisible ? 1 : 0,
                                            duration: CadenceTokens
                                                .modeTransitionDuration,
                                            curve: CadenceTokens
                                                .modeTransitionCurve,
                                            child: IgnorePointer(
                                              ignoring: !_hudVisible,
                                              child: WatchTopHud(
                                                key: const ValueKey(
                                                    'watch_top_hud'),
                                                session: session,
                                                currentMedia: activeMedia,
                                                displayControlMode:
                                                    _desiredInitialControlMode ??
                                                        session.controlMode,
                                                pokeCooldownSeconds:
                                                    _pokeCooldownSeconds,
                                                bubblesHidden: _bubblesHidden,
                                                duoReactionsOpen:
                                                    _duoReactionsOpen,
                                                onBack: () =>
                                                    Navigator.of(context)
                                                        .maybePop(),
                                                onOpenHotPromote: () =>
                                                    _openDrawer(_ActiveDrawer
                                                        .hotPromote),
                                                onOpenEpisodes: () =>
                                                    _openDrawer(
                                                        _ActiveDrawer.episodes),
                                                onOpenContentSwitcher:
                                                    !session.isSolo
                                                        ? () => unawaited(
                                                              _openContentSwitcher(
                                                                initialKind:
                                                                    RoomMediaKind
                                                                        .video,
                                                              ),
                                                            )
                                                        : null,
                                                onTriggerPoke: _triggerDuoPoke,
                                                onToggleDuoReactions:
                                                    session.isDuoPrivate
                                                        ? () {
                                                            setState(() =>
                                                                _duoReactionsOpen =
                                                                    !_duoReactionsOpen);
                                                            if (_duoReactionsOpen) {
                                                              _hudAutoHideTimer
                                                                  ?.cancel();
                                                            } else {
                                                              _scheduleHudAutoHide();
                                                            }
                                                          }
                                                        : null,
                                                onDetachToSolo: _detachToSolo,
                                                onCopyCode: _copyInviteCode,
                                                onOpenMembers: () =>
                                                    _openRoomManagementDrawer(
                                                  initialTab:
                                                      PartyManageTab.members,
                                                ),
                                                onOpenRoomSettings: session
                                                        .canManageRoom
                                                    ? () =>
                                                        _openRoomManagementDrawer(
                                                          initialTab:
                                                              PartyManageTab
                                                                  .settings,
                                                        )
                                                    : null,
                                                onToggleBubbles: () => setState(
                                                  () => _bubblesHidden =
                                                      !_bubblesHidden,
                                                ),
                                                onToggleControlMode:
                                                    _handleToggleControlMode,
                                              ),
                                            ),
                                          ),
                                        if (showEditor) ...[
                                          const SizedBox(height: 8),
                                          Flexible(
                                            key: const ValueKey(
                                                'watch_duo_editor'),
                                            child: SingleChildScrollView(
                                              reverse: true,
                                              child: Align(
                                                alignment: Alignment.topRight,
                                                child: DuoReactionQuickBar(
                                                  cinemaStyle: true,
                                                  whisperFocusNode:
                                                      _whisperFocusNode,
                                                  onSendReaction: (kind,
                                                      {text = ''}) {
                                                    session.sendDuoReaction(
                                                      kind,
                                                      text: text,
                                                    );
                                                    if (kind !=
                                                        DuoReactionKind
                                                            .whisper) {
                                                      setState(() =>
                                                          _duoReactionsOpen =
                                                              false);
                                                    }
                                                  },
                                                  onClose: () => setState(
                                                    () => _duoReactionsOpen =
                                                        false,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (!compactEditor &&
                                            !session.isSolo &&
                                            session.pauseReason ==
                                                'ALL_OFFLINE') ...[
                                          const SizedBox(height: 8),
                                          Center(
                                            child: IgnorePointer(
                                              child: Container(
                                                key: const ValueKey(
                                                  'watch_all_offline_pause_pill',
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 6,
                                                ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      tokens.overlayHudStrong,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    tokens.radiusPill,
                                                  ),
                                                  border: Border.all(
                                                    color: const Color(
                                                            0xFFFFC145)
                                                        .withValues(
                                                            alpha: 0.55),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons
                                                          .pause_circle_outline_rounded,
                                                      size: 14,
                                                      color: Color(0xFFFFC145),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      '所有成员离线已自动暂停，等待续播',
                                                      style: CadenceTypography
                                                          .labelCaption(
                                                        tokens,
                                                        color: tokens
                                                            .videoHudForeground,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (session.isPartyRoom &&
                                            !session.canControlRoom) ...[
                                          const SizedBox(height: 6),
                                          Center(
                                            child: IgnorePointer(
                                              child: Container(
                                                key: const ValueKey(
                                                  'watch_presenter_control_hint',
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 11,
                                                  vertical: 5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: tokens.overlayHud,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    tokens.radiusPill,
                                                  ),
                                                  border: Border.all(
                                                    color:
                                                        tokens.videoHudBorder,
                                                  ),
                                                ),
                                                child: Text(
                                                  '由 ${session.presenterMember?.nickname ?? '主持人'} 主持中 · 暂停或拖动仅本地生效',
                                                  style: CadenceTypography
                                                      .labelMicro(
                                                    tokens,
                                                    color: tokens
                                                        .videoHudSecondary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (!compactEditor &&
                                            !session.isSolo &&
                                            session.isWaitingRoomReady) ...[
                                          const SizedBox(height: 8),
                                          Center(
                                            child: PartyBarrierHud(
                                              progress: session.barrierProgress,
                                              members: session.members,
                                              canForceStart:
                                                  session.canControlRoom,
                                              countdownSeconds:
                                                  _barrierCountdown,
                                              onForceStart:
                                                  session.forceStartBarrier,
                                            ),
                                          ),
                                        ],
                                        if (!compactEditor &&
                                            ((failure == null &&
                                                    (_localToast ??
                                                            session
                                                                .latestNotice) !=
                                                        null) ||
                                                reconnectMsg != null ||
                                                (_awaitingHotPromoteSnapshot &&
                                                    !session.isSolo &&
                                                    !session.hasRoomSnapshot) ||
                                                (session.isDuoPrivate &&
                                                    _pokeToastText !=
                                                        null))) ...[
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 6,
                                            alignment:
                                                WrapAlignment.spaceBetween,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              if (_awaitingHotPromoteSnapshot &&
                                                  !session.isSolo &&
                                                  !session.hasRoomSnapshot)
                                                IgnorePointer(
                                                  child: Container(
                                                    key: const ValueKey(
                                                      'watch_hot_promote_syncing_pill',
                                                    ),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: tokens
                                                          .overlayHudStrong,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        tokens.radiusPill,
                                                      ),
                                                      border: Border.all(
                                                        color: tokens
                                                            .videoHudBorder,
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        const SizedBox(
                                                          width: 12,
                                                          height: 12,
                                                          child:
                                                              CircularProgressIndicator(
                                                            strokeWidth: 1.8,
                                                            color: Colors.white,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            width: 7),
                                                        Text(
                                                          '正在同步房间状态…',
                                                          style:
                                                              CadenceTypography
                                                                  .labelCaption(
                                                            tokens,
                                                            color: tokens
                                                                .videoHudForeground,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              if (failure == null &&
                                                  (_localToast ??
                                                          session
                                                              .latestNotice) !=
                                                      null)
                                                IgnorePointer(
                                                  child: Container(
                                                    key: const ValueKey(
                                                        'watch_notice_pill'),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: tokens
                                                          .overlayHudStrong,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        tokens.radiusPill,
                                                      ),
                                                      border: Border.all(
                                                        color: tokens
                                                            .videoHudBorder,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      _localToast ??
                                                          session.latestNotice!,
                                                      style: CadenceTypography
                                                          .labelCaption(
                                                        tokens,
                                                        color: tokens
                                                            .videoHudForeground,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              if (session.isDuoPrivate &&
                                                  _pokeToastText != null)
                                                IgnorePointer(
                                                  child: Container(
                                                    key: const ValueKey(
                                                        'watch_duo_poke_toast'),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: tokens
                                                          .overlayHudStrong,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        tokens.radiusPill,
                                                      ),
                                                      border: Border.all(
                                                        color: const Color(
                                                                0xFFEBA8B7)
                                                            .withValues(
                                                                alpha: 0.5),
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        const Icon(
                                                          Icons
                                                              .touch_app_rounded,
                                                          size: 14,
                                                          color:
                                                              Color(0xFFEBA8B7),
                                                        ),
                                                        const SizedBox(
                                                            width: 6),
                                                        Text(
                                                          _pokeToastText!,
                                                          style:
                                                              CadenceTypography
                                                                  .labelCaption(
                                                            tokens,
                                                            color: tokens
                                                                .videoHudForeground,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              if (reconnectMsg != null)
                                                ReconnectStatusPill(
                                                  message: reconnectMsg,
                                                ),
                                            ],
                                          ),
                                        ],
                                        if (!compactEditor &&
                                            !session.isSolo &&
                                            ((!_bubblesHidden &&
                                                    _activeBubbles
                                                        .isNotEmpty) ||
                                                (session.isDuoPrivate &&
                                                    _activeDuoReactions
                                                        .isNotEmpty)))
                                          Expanded(
                                            child: IgnorePointer(
                                              child: Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 8),
                                                child: Align(
                                                  alignment: Alignment.topRight,
                                                  child: SingleChildScrollView(
                                                    physics:
                                                        const NeverScrollableScrollPhysics(),
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .end,
                                                      children: [
                                                        if (session
                                                                .isDuoPrivate &&
                                                            _activeDuoReactions
                                                                .isNotEmpty)
                                                          DuoReactionOverlay(
                                                            reactions:
                                                                _activeDuoReactions,
                                                            effectsEnabled:
                                                                _duoEffectsEnabled,
                                                            cinemaStyle: true,
                                                          ),
                                                        if (!_bubblesHidden &&
                                                            _activeBubbles
                                                                .isNotEmpty)
                                                          FloatingBubbleOverlay(
                                                            bubbles:
                                                                _activeBubbles,
                                                            mode: session.mode,
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),

                                // Z4: Private Duo POKE Ripple Overlay (toast moved into top flow above)
                                if (session.isDuoPrivate)
                                  Positioned.fill(
                                    child: DuoPokeRippleOverlay(
                                      progress: _duoEffectsEnabled
                                          ? _pokeRippleCtrl
                                          : const AlwaysStoppedAnimation(0),
                                      toastText: null,
                                    ),
                                  ),

                                // Z4: Detached Catch-Up Pill (HOST_ONLY local pause/seek)
                                if (!session.isSolo && session.isDetached)
                                  Positioned(
                                    key: const ValueKey(
                                        'watch_detached_catchup_slot'),
                                    bottom: isCompactBottom
                                        ? 136
                                        : (isShortLandscape ? 88 : 104),
                                    left: sideHudMargin,
                                    right: hudRightInset,
                                    child: SafeArea(
                                      top: false,
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                          bottom: cadenceExtraBottomClearance(
                                            context,
                                            includeKeyboard: false,
                                          ),
                                        ),
                                        child: Center(
                                          child: DetachedCatchUpPill(
                                            detachedDuration: _detachedDuration,
                                            onResync: () {
                                              HapticFeedback.lightImpact();
                                              session.resyncToRoom();
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                // Z4: Prefetched next-episode instant handoff pill
                                if (showNextEpisodeReady)
                                  Positioned(
                                    key: const ValueKey(
                                      'watch_next_episode_ready_slot',
                                    ),
                                    bottom: isCompactBottom
                                        ? 136
                                        : (isShortLandscape ? 86 : 102),
                                    left: sideHudMargin,
                                    right: hudRightInset,
                                    child: SafeArea(
                                      top: false,
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                          bottom: cadenceExtraBottomClearance(
                                            context,
                                            includeKeyboard: false,
                                          ),
                                        ),
                                        child: Align(
                                          alignment: Alignment.centerRight,
                                          child: WatchNextEpisodeReadyPill(
                                            episodeTitle: nextEpCandidate
                                                .episode.title,
                                            onPlayNext: () => unawaited(
                                              _selectEpisode(
                                                nextEpCandidate.lineIndex,
                                                nextEpCandidate.episode,
                                              ),
                                            ),
                                            onDismiss: () => setState(
                                              () => _dismissedNextEpisodeKey =
                                                  nextEpKey,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                // Z4: Restrained buffering & stalled in-place retry indicator
                                if (showBufferingIndicator)
                                  Positioned(
                                    key: const ValueKey(
                                      'watch_buffering_indicator_slot',
                                    ),
                                    top: 0,
                                    left: sideHudMargin,
                                    right: hudRightInset,
                                    bottom: subtitleSafeBottom,
                                    child: SafeArea(
                                      bottom: false,
                                      child: Center(
                                        child: VideoBufferingIndicator(
                                          bufferingPercentage:
                                              lp.bufferingPercentage,
                                          isStalled: lp.isStalled,
                                          retrying: _retryingStream,
                                          onRetry: lp.isStalled && !_screenLocked
                                              ? () => unawaited(
                                                    _retryCurrentStream(),
                                                  )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Long-press 2.0x boost pill (top center)
                                if (_isLongPressBoosting)
                                  Positioned(
                                    top: topHudMargin + 10,
                                    left: sideHudMargin,
                                    right: hudRightInset,
                                    child: const SafeArea(
                                      bottom: false,
                                      child: Center(
                                        child: LongPressSpeedPill(speed: 2.0),
                                      ),
                                    ),
                                  ),

                                // Restrained left-edge screen-lock / unlock control
                                if (!_emptyRoom &&
                                    !editingWhisper &&
                                    (_screenLocked || _hudVisible))
                                  Positioned(
                                    left: sideHudMargin,
                                    top: 0,
                                    bottom: 0,
                                    child: SafeArea(
                                      right: false,
                                      child: Center(
                                        child: WatchScreenLockOverlay(
                                          locked: _screenLocked,
                                          visible: _screenLocked
                                              ? _lockButtonVisible
                                              : _hudVisible,
                                          onToggleLock: _toggleScreenLock,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Restrained cinema gesture/shortcut indicator
                                if (_gestureIcon != null &&
                                    _gestureLabel != null &&
                                    _dragPreviewPosition == null)
                                  Positioned.fill(
                                    key: const ValueKey(
                                        'watch_gesture_indicator_slot'),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 44,
                                      ),
                                      child: Align(
                                        alignment: _gestureAlignment,
                                        child: CinemaGestureIndicator(
                                          icon: _gestureIcon!,
                                          label: _gestureLabel!,
                                          progress: _gestureProgress,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Horizontal drag seek preview bar
                                if (_dragPreviewPosition != null)
                                  Center(
                                    key: const ValueKey(
                                        'watch_drag_preview_slot'),
                                    child: HorizontalDragSeekPreview(
                                      targetPosition: _dragPreviewPosition!,
                                      totalDuration: _duration,
                                      deltaSeconds: _dragDeltaSeconds,
                                    ),
                                  ),

                                // Z5: Bottom Cinema Controls Bar
                                if (!_emptyRoom && !editingWhisper)
                                  Positioned(
                                    key: const ValueKey(
                                        'watch_bottom_controls_slot'),
                                    left: sideHudMargin,
                                    right: hudRightInset,
                                    bottom: bottomHudMargin,
                                    child: SafeArea(
                                      top: false,
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                          bottom: cadenceExtraBottomClearance(
                                            context,
                                            includeKeyboard: false,
                                          ),
                                        ),
                                        child: AnimatedOpacity(
                                          key: const ValueKey(
                                              'watch_bottom_hud_opacity'),
                                          opacity: _hudVisible ? 1 : 0,
                                          duration: CadenceTokens
                                              .modeTransitionDuration,
                                          curve:
                                              CadenceTokens.modeTransitionCurve,
                                          child: IgnorePointer(
                                            ignoring: !_hudVisible,
                                            child: WatchBottomControls(
                                              mode: session.mode,
                                              isPlaying: _isPlaying,
                                              position: _position,
                                              duration: _duration,
                                              bufferedPosition:
                                                  lp.bufferedPosition,
                                              playbackSpeed: lp.baseSpeed,
                                              seekStepSeconds:
                                                  _videoPrefs.seekStepSeconds,
                                              isMuted: _isMuted,
                                              isFullscreen: _fullscreenActiveOrPending,
                                              aspectMode: _aspectMode,
                                              bubbleController: _bubbleInput,
                                              bubbleFocusNode: _bubbleFocusNode,
                                              onTogglePlay: _togglePlayPause,
                                              onSeek: (pos) =>
                                                  lp.seekByUser(pos),
                                              onSpeedSelected: (rate) =>
                                                  lp.setSpeedByUser(rate),
                                              onAspectModeSelected:
                                                  _setAspectMode,
                                              onToggleMute: _toggleMute,
                                              onToggleFullscreen: () =>
                                                  unawaited(_toggleFullscreen()),
                                              onSendBubble: _sendQuickBubble,
                                              onUserInteraction: () =>
                                                  _revealHud(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                // Z6: Missing Plugin Auto-Align Loading Overlay
                                if (failure == null && resolveState.isLoading)
                                  Positioned.fill(
                                    key: const ValueKey(
                                        'watch_resolve_loading_overlay_slot'),
                                    child: PluginAlignLoadingOverlay(
                                      state: resolveState,
                                      isSolo: session.isSolo,
                                      onCancel: () {
                                        if (session.isSolo) {
                                          Navigator.of(context).maybePop();
                                        } else {
                                          _detachToSolo();
                                        }
                                      },
                                    ),
                                  ),

                                // Z6: Parse Failure Retry Overlay
                                if (errorMessage != null)
                                  Positioned.fill(
                                    key: const ValueKey(
                                        'watch_resolve_error_overlay_slot'),
                                    child: MediaResolveErrorOverlay(
                                      message: errorMessage,
                                      isSolo: session.isSolo,
                                      onRetry: () {
                                        final retryTarget = failure?.media ??
                                            resolveState.descriptor ??
                                            activeMedia;
                                        if (retryTarget != null) {
                                          unawaited(
                                            _loadMedia(
                                              retryTarget,
                                              retry: true,
                                            ),
                                          );
                                        }
                                      },
                                      onFallback: () {
                                        if (session.isSolo) {
                                          Navigator.of(context).maybePop();
                                        } else {
                                          _detachToSolo();
                                        }
                                      },
                                    ),
                                  ),

                                // Z6: Adaptive Non-Destructive Drawers (Episodes / Hot-Promote)
                                // Stable unique ValueKey on the outermost Positioned preserves
                                // HotPromotePanel State/Element when sibling resolve overlays
                                // mount or unmount in the same Stack.
                                if (_activeDrawer != _ActiveDrawer.none)
                                  Positioned(
                                    key: ValueKey(
                                      'watch_active_drawer_slot_${_activeDrawer.name}',
                                    ),
                                    top: isWideOverlay ? 0 : null,
                                    bottom: 0,
                                    right: 0,
                                    left: isWideOverlay ? null : 0,
                                    width: isWideOverlay
                                        ? sideDrawerWidth
                                        : null,
                                    height: isWideOverlay
                                        ? null
                                        : bottomDrawerHeight,
                                    child: Material(
                                      elevation: 6,
                                      color: Theme.of(themedContext)
                                          .colorScheme
                                          .surface,
                                      clipBehavior: Clip.antiAlias,
                                      borderRadius: isWideOverlay
                                          ? BorderRadius.zero
                                          : const BorderRadius.vertical(
                                              top: Radius.circular(20),
                                            ),
                                      child: switch (_activeDrawer) {
                                        _ActiveDrawer.episodes =>
                                          EpisodeSelectorPanel(
                                            lines: _episodeLines,
                                            currentMedia: activeMedia,
                                            canControl: session.canControlRoom,
                                            isSidePanel: isWideOverlay,
                                            onClose: _closeDrawer,
                                            onSelectEpisode: _selectEpisode,
                                            onSelectCatalogMedia:
                                                _selectCatalogMedia,
                                            onOpenPluginSearch:
                                                widget.pluginHub != null
                                                    ? _openPluginSearchSheet
                                                    : null,
                                          ),
                                        _ActiveDrawer.roomManage =>
                                          PartyRoomManagementPanel(
                                            roomName: session.roomName,
                                            roomDescription:
                                                session.roomDescription,
                                            controlMode:
                                                _desiredInitialControlMode ??
                                                    session.controlMode,
                                            isLocked: session.isRoomLocked,
                                            inviteCode: session
                                                .activeCredentials?.inviteCode,
                                            ownerId: session.ownerId,
                                            presenterId: session.presenterId,
                                            myDeviceId: session.myDeviceId,
                                            isOwner: session.isOwner,
                                            isPresenter: session.isPresenter,
                                            canManageRoom:
                                                session.canManageRoom,
                                            canTransferPresenter:
                                                session.canTransferPresenter,
                                            isSidePanel: isWideOverlay,
                                            initialTab: _roomManageInitialTab,
                                            members: [
                                              for (final m in session.members)
                                                PartyRoomMemberItem(
                                                  deviceId: m.deviceId,
                                                  nickname: m.nickname,
                                                  colorHex: m.colorHex,
                                                  isOnline: m.isOnline,
                                                  statusLabel:
                                                      _memberStateLabel(m),
                                                  isOwner: m.deviceId ==
                                                          session.ownerId ||
                                                      m.role == 'HOST',
                                                  isPresenter: session
                                                          .presenterId
                                                          .isNotEmpty &&
                                                      m.deviceId ==
                                                          session.presenterId,
                                                  secondaryRoleLabel: m
                                                              .deviceId ==
                                                          session.timekeeperId
                                                      ? '时间基准'
                                                      : null,
                                                ),
                                            ],
                                            onClose: _closeDrawer,
                                            onCopyInviteCode: _copyInviteCode,
                                            onUpdateRoomSettings:
                                                session.canManageRoom
                                                    ? ({
                                                        spaceName,
                                                        description,
                                                        controlMode,
                                                      }) {
                                                        _desiredInitialControlMode =
                                                            null;
                                                        _initialControlModeRequested =
                                                            false;
                                                        session
                                                            .updateRoomSettings(
                                                          spaceName: spaceName,
                                                          description:
                                                              description,
                                                          controlMode:
                                                              controlMode,
                                                        );
                                                      }
                                                    : null,
                                            onToggleRoomLock:
                                                session.canManageRoom
                                                    ? session.toggleRoomLock
                                                    : null,
                                            onTransferPresenter:
                                                session.canTransferPresenter
                                                    ? session.transferPresenter
                                                    : null,
                                          ),
                                        _ActiveDrawer.hotPromote ||
                                        _ActiveDrawer.none =>
                                          HotPromotePanel(
                                            initialServerUrl:
                                                widget.serverBaseUrl,
                                            initialNickname: widget.nickname,
                                            currentPosition: _position,
                                            mediaTitle: (_expectedSoloMedia ??
                                                    lp.currentMedia ??
                                                    widget.pendingMedia)
                                                ?.title ??
                                                '当前播放内容',
                                            busy: _promoteBusy,
                                            mediaLoading:
                                                _isTargetSoloMediaResolving,
                                            mediaErrorText:
                                                _targetSoloMediaError,
                                            onRetryMedia: _expectedSoloMedia ==
                                                    null
                                                ? null
                                                : () => unawaited(
                                                      _loadMedia(
                                                        _expectedSoloMedia!,
                                                        retry: true,
                                                      ),
                                                    ),
                                            errorText: _promoteError,
                                            isSidePanel: isWideOverlay,
                                            onClose: _closeDrawer,
                                            onPromote: _handleHotPromote,
                                          ),
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
