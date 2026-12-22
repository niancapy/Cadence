import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/config/app_config.dart';
import '../../core/player/local_player_controller.dart';
import '../../core/plugin/plugin_models.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/space_api_client.dart';
import '../../core/sync/sync_session_controller.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../home/widgets/solo_hero_section.dart';
import '../plugins/plugin_hub_controller.dart';
import 'widgets/episode_selector_sheet.dart';
import 'widgets/hot_promote_sheet.dart';
import 'widgets/watch_bottom_controls.dart';
import 'widgets/watch_sync_overlays.dart';
import 'widgets/watch_top_hud.dart';

enum _ActiveDrawer { none, episodes, hotPromote }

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

class _ToggleImmersiveHudIntent extends Intent {
  const _ToggleImmersiveHudIntent();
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

  /// Optional media resolution state (missing-plugin auto-align & error retry).
  final ValueListenable<MediaResolveState>? mediaResolveState;

  /// Optional descriptor targeted during initial load/retry.
  final SharedMediaDescriptor? pendingMedia;

  /// Optional weak-network reconnect status message (shown as Z4 micro pill).
  final ValueListenable<String?>? reconnectStatus;

  /// Optional custom retry callback when stream parsing fails.
  final Future<void> Function(SharedMediaDescriptor descriptor)? onRetryMedia;

  /// Optional custom video surface builder. When null, mounts `media_kit_video`'s
  /// `Video` widget once and preserves it across Solo / Duo / Party switches.
  final WidgetBuilder? videoSurfaceBuilder;

  const WatchPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
    this.serverBaseUrl = AppConfig.defaultServerUrl,
    this.nickname = '念念',
    this.availableLines,
    this.apiClient,
    this.mediaResolveState,
    this.pendingMedia,
    this.reconnectStatus,
    this.onRetryMedia,
    this.videoSurfaceBuilder,
  });

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  VideoController? _videoController;
  late final Widget _persistentVideoSurface;
  late final SpaceApiClient _api;
  late final AnimationController _pokeRippleCtrl;

  final FocusNode _watchFocusNode = FocusNode(debugLabel: 'watch_page_root');
  final TextEditingController _bubbleInput = TextEditingController();
  final FocusNode _bubbleFocusNode = FocusNode(debugLabel: 'watch_bubble_input');
  final List<FloatingBubbleItem> _activeBubbles = [];

  StreamSubscription<FloatingBubbleItem>? _bubbleSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playingSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  bool _isMuted = false;
  double _volumeBeforeMute = 100.0;

  bool _hudVisible = true;
  bool _bubblesHidden = false;
  _ActiveDrawer _activeDrawer = _ActiveDrawer.none;
  bool _promoteBusy = false;
  String? _promoteError;
  String? _localToast;
  String? _pokeToastText;

  // Restrained cinema gesture/shortcut indicator
  IconData? _gestureIcon;
  String? _gestureLabel;
  Alignment _gestureAlignment = Alignment.center;

  // Horizontal drag seek preview state
  Duration? _dragStartPosition;
  Duration? _dragPreviewPosition;
  int _dragDeltaSeconds = 0;

  // Local media load error fallback (when resolveState notifier is not supplied)
  String? _localResolveError;
  SharedMediaDescriptor? _lastAttemptedMedia;

  int _pokeCooldownSeconds = 0;
  int _barrierCountdown = 10;
  Duration _detachedDuration = Duration.zero;
  bool _wasWaitingBarrier = false;
  bool _wasDetached = false;

  Timer? _hudAutoHideTimer;
  Timer? _pokeCooldownTimer;
  Timer? _pokeToastTimer;
  Timer? _localToastTimer;
  Timer? _gestureHintTimer;
  Timer? _barrierTimer;
  Timer? _detachedTimer;
  final List<Timer> _bubbleExpireTimers = [];

  List<PlayLine> get _effectiveLines =>
      widget.availableLines ??
      LocalCatalogItem.linesForMedia(
        widget.localPlayer.currentMedia?.mediaId ??
            widget.pendingMedia?.mediaId ??
            'bbb_demo',
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _api = widget.apiClient ?? SpaceApiClient();
    _lastAttemptedMedia = widget.pendingMedia ?? widget.localPlayer.currentMedia;

    // RED LINE 1: Build the video surface ONCE so Solo <-> Duo <-> Party mode
    // switches, HUD toggles, and gestures NEVER destroy or recreate the player!
    if (widget.videoSurfaceBuilder != null) {
      _persistentVideoSurface = Builder(
        key: const ValueKey('cadence_persistent_video_surface'),
        builder: widget.videoSurfaceBuilder!,
      );
    } else {
      _videoController = VideoController(widget.localPlayer.player);
      _persistentVideoSurface = Video(
        key: const ValueKey('cadence_persistent_video_surface'),
        controller: _videoController!,
        controls: NoVideoControls,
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
    _volumeBeforeMute = playerState.volume > 0 ? playerState.volume : 100.0;
    _isMuted = playerState.volume == 0;

    _posSub = widget.localPlayer.player.stream.position.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durSub = widget.localPlayer.player.stream.duration.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _playingSub = widget.localPlayer.player.stream.playing.listen((playing) {
      if (!mounted) return;
      setState(() => _isPlaying = playing);
      if (playing) {
        _scheduleHudAutoHide();
      } else {
        _hudAutoHideTimer?.cancel();
      }
    });

    _bubbleSub = widget.syncSession.incomingBubbles.listen(_onIncomingBubble);
    widget.syncSession.addListener(_onSessionChanged);
    _bubbleFocusNode.addListener(_onBubbleFocusChanged);
    _syncOverlayTimers();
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
    if (_bubbleFocusNode.hasFocus) {
      _hudAutoHideTimer?.cancel();
      if (!_hudVisible && mounted) setState(() => _hudVisible = true);
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _onSessionChanged() {
    _syncOverlayTimers();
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
    final inBg =
        state == AppLifecycleState.paused || state == AppLifecycleState.inactive;
    widget.syncSession.notifyAppLifecycle(inBackground: inBg);
  }

  void _revealHud({bool autoHide = true}) {
    if (!_hudVisible && mounted) {
      setState(() => _hudVisible = true);
    }
    if (autoHide) {
      _scheduleHudAutoHide();
    } else {
      _hudAutoHideTimer?.cancel();
    }
  }

  void _toggleImmersiveHud() {
    if (_hudVisible) {
      _hudAutoHideTimer?.cancel();
      setState(() => _hudVisible = false);
    } else {
      setState(() => _hudVisible = true);
      _scheduleHudAutoHide();
    }
  }

  void _scheduleHudAutoHide() {
    _hudAutoHideTimer?.cancel();
    if (!_isPlaying ||
        _bubbleFocusNode.hasFocus ||
        _activeDrawer != _ActiveDrawer.none) {
      return;
    }
    _hudAutoHideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted ||
          _bubbleFocusNode.hasFocus ||
          _activeDrawer != _ActiveDrawer.none) {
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
    Alignment alignment = Alignment.center,
  }) {
    if (!mounted) return;
    setState(() {
      _gestureIcon = icon;
      _gestureLabel = label;
      _gestureAlignment = alignment;
    });
    _gestureHintTimer?.cancel();
    _gestureHintTimer = Timer(const Duration(milliseconds: 750), () {
      if (mounted) {
        setState(() {
          _gestureIcon = null;
          _gestureLabel = null;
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
    _pokeRippleCtrl.forward(from: 0);
    setState(() => _pokeToastText = toastText);
    _pokeToastTimer?.cancel();
    _pokeToastTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _pokeToastText = null);
    });
    HapticFeedback.mediumImpact();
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
    final player = widget.localPlayer.player;
    HapticFeedback.selectionClick();
    if (_isPlaying) {
      await player.pause();
      _showGestureIndicator(
        icon: Icons.pause_rounded,
        label: '已暂停',
      );
    } else {
      await player.play();
      _showGestureIndicator(
        icon: Icons.play_arrow_rounded,
        label: '播放中',
      );
    }
  }

  void _seekRelative(int deltaSeconds, {Alignment alignment = Alignment.center}) {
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
    final current = widget.localPlayer.player.state.volume;
    final next = (current + delta).clamp(0.0, 100.0);
    await widget.localPlayer.player.setVolume(next);
    if (!mounted) return;
    setState(() {
      _isMuted = next == 0;
      if (next > 0) _volumeBeforeMute = next;
    });
    _showGestureIndicator(
      icon: next == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: '音量 ${next.round()}%',
    );
  }

  Future<void> _stepSpeed(int direction) async {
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
      if (mounted) setState(() => _isMuted = false);
      _showGestureIndicator(
        icon: Icons.volume_up_rounded,
        label: '音量 ${_volumeBeforeMute.round()}%',
      );
    } else {
      final current = player.state.volume;
      if (current > 0) _volumeBeforeMute = current;
      await player.setVolume(0);
      if (mounted) setState(() => _isMuted = true);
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
    setState(() {
      _activeBubbles.clear();
      _activeDrawer = _ActiveDrawer.none;
      _localResolveError = null;
    });
    _showLocalToast('已切回单人本地播放 · 当前进度已保留');
  }

  Future<void> _selectEpisode(int lineIndex, EpisodeItem ep) async {
    final current = widget.localPlayer.currentMedia ??
        widget.pendingMedia ??
        LocalCatalogItem.builtInCatalog.first.descriptor;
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
    setState(() {
      _activeDrawer = _ActiveDrawer.none;
      _localResolveError = null;
      _lastAttemptedMedia = next;
    });
    try {
      await widget.syncSession.loadMedia(next);
      if (mounted) _showLocalToast('已切换至 ${ep.title}');
    } catch (e) {
      if (mounted) {
        setState(() => _localResolveError = PluginHubController.formatPluginError(e));
      }
    }
  }

  Future<void> _retryMediaLoad(SharedMediaDescriptor? target) async {
    final descriptor = target ??
        _lastAttemptedMedia ??
        widget.localPlayer.currentMedia ??
        widget.pendingMedia ??
        LocalCatalogItem.builtInCatalog.first.descriptor;
    setState(() => _localResolveError = null);
    try {
      if (widget.onRetryMedia != null) {
        await widget.onRetryMedia!(descriptor);
      } else {
        await widget.syncSession.loadMedia(descriptor);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _localResolveError = PluginHubController.formatPluginError(e));
      }
    }
  }

  Future<void> _handleHotPromote({
    required SessionMode targetMode,
    required String serverUrl,
    required String nickname,
    required int maxMembers,
  }) async {
    setState(() {
      _promoteBusy = true;
      _promoteError = null;
    });
    try {
      final creds = await _api.createSpace(
        serverBaseUrl: serverUrl.isEmpty ? widget.serverBaseUrl : serverUrl,
        mode: targetMode,
        deviceId: widget.deviceId,
        nickname: nickname,
        spaceName: targetMode == SessionMode.duoPrivate
            ? '我们的二人影院'
            : '好友多人放映厅',
        maxMembers: maxMembers,
      );
      widget.syncSession.attachSpace(
        creds,
        promoteCurrentPlayback: true,
      );
      if (!mounted) return;
      setState(() => _activeDrawer = _ActiveDrawer.none);
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showLocalToast(
          '已热升级 · 邀请码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _promoteError = '无法连接同步中转服（当前视频继续独看播放）：$e',
        );
      }
    } finally {
      if (mounted) setState(() => _promoteBusy = false);
    }
  }

  void _openDrawer(_ActiveDrawer drawer) {
    _hudAutoHideTimer?.cancel();
    setState(() {
      _hudVisible = true;
      _promoteError = null;
      _activeDrawer = _activeDrawer == drawer ? _ActiveDrawer.none : drawer;
    });
  }

  Future<void> _openMembersDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => PartyMembersDialog(session: widget.syncSession),
    );
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_activeDrawer != _ActiveDrawer.none) return;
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
    if (preview != null && delta != 0) {
      unawaited(widget.localPlayer.seekByUser(preview));
    }
  }

  void _onHorizontalDragCancel() {
    if (_dragPreviewPosition == null) return;
    setState(() {
      _dragStartPosition = null;
      _dragPreviewPosition = null;
      _dragDeltaSeconds = 0;
    });
  }

  void _handleDismissOverlay() {
    if (_isTextInputFocused()) {
      FocusManager.instance.primaryFocus?.unfocus();
      _watchFocusNode.requestFocus();
      return;
    }
    if (_activeDrawer != _ActiveDrawer.none) {
      setState(() => _activeDrawer = _ActiveDrawer.none);
      _watchFocusNode.requestFocus();
      return;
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
    SingleActivator(LogicalKeyboardKey.keyF): _ToggleImmersiveHudIntent(),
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
    bool allowPlaybackKey() => !_isTextInputFocused();

    return {
      _TogglePlayPauseIntent: _GuardedAction<_TogglePlayPauseIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (_) => unawaited(_togglePlayPause()),
      ),
      _SeekRelativeIntent: _GuardedAction<_SeekRelativeIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) => _seekRelative(
          intent.deltaSeconds,
          alignment: intent.deltaSeconds > 0
              ? Alignment.centerRight
              : Alignment.centerLeft,
        ),
      ),
      _AdjustVolumeIntent: _GuardedAction<_AdjustVolumeIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) => unawaited(_adjustVolume(intent.delta)),
      ),
      _StepSpeedIntent: _GuardedAction<_StepSpeedIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (intent) => unawaited(_stepSpeed(intent.direction)),
      ),
      _ToggleImmersiveHudIntent: _GuardedAction<_ToggleImmersiveHudIntent>(
        isAllowed: allowPlaybackKey,
        onInvoke: (_) => _toggleImmersiveHud(),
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
    WidgetsBinding.instance.removeObserver(this);
    widget.syncSession.removeListener(_onSessionChanged);
    _bubbleFocusNode.removeListener(_onBubbleFocusChanged);
    _hudAutoHideTimer?.cancel();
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
    _bubbleSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _pokeRippleCtrl.dispose();
    _bubbleInput.dispose();
    _bubbleFocusNode.dispose();
    _watchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.syncSession;
    final lp = widget.localPlayer;

    final listenables = <Listenable>[
      session,
      lp,
      if (widget.mediaResolveState != null) widget.mediaResolveState!,
      if (widget.reconnectStatus != null) widget.reconnectStatus!,
    ];

    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      child: _persistentVideoSurface,
      builder: (context, videoChild) {
        final resolveState =
            widget.mediaResolveState?.value ?? MediaResolveState.idle;
        final errorMessage = resolveState.hasError
            ? (resolveState.message ?? '片源解析失败，请重试')
            : _localResolveError;
        final reconnectMsg = _effectiveReconnectMessage(session);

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
                        cursor: _hudVisible
                            ? SystemMouseCursors.basic
                            : SystemMouseCursors.none,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final subtitleSafeBottom =
                                (constraints.maxHeight * 0.22)
                                    .clamp(96.0, 220.0);
                            final isWideOverlay = constraints.maxWidth >= 720;

                            return Stack(
                              children: [
                                // Z0: Persistent Video Surface (NEVER recreated on mode/HUD/gesture switches!)
                                Positioned.fill(
                                  key: const ValueKey(
                                      'cadence_video_surface_slot'),
                                  child: videoChild!,
                                ),

                                // Gesture zone: single-tap HUD toggle, left/right/center double-tap,
                                // and horizontal drag seek preview.
                                Positioned.fill(
                                  child: GestureDetector(
                                    key: const ValueKey('watch_gesture_layer'),
                                    behavior: HitTestBehavior.translucent,
                                    onTap: () {
                                      if (_activeDrawer != _ActiveDrawer.none) {
                                        setState(() =>
                                            _activeDrawer = _ActiveDrawer.none);
                                        return;
                                      }
                                      setState(() => _hudVisible = !_hudVisible);
                                      if (_hudVisible) _scheduleHudAutoHide();
                                    },
                                    onDoubleTapDown: (details) {
                                      final ratio = details.localPosition.dx /
                                          constraints.maxWidth;
                                      if (ratio < 0.30) {
                                        _seekRelative(
                                          -10,
                                          alignment: Alignment.centerLeft,
                                        );
                                      } else if (ratio > 0.70) {
                                        _seekRelative(
                                          10,
                                          alignment: Alignment.centerRight,
                                        );
                                      } else {
                                        unawaited(_togglePlayPause());
                                      }
                                    },
                                    onHorizontalDragStart:
                                        _onHorizontalDragStart,
                                    onHorizontalDragUpdate: (details) =>
                                        _onHorizontalDragUpdate(
                                      details,
                                      constraints.maxWidth,
                                    ),
                                    onHorizontalDragEnd: _onHorizontalDragEnd,
                                    onHorizontalDragCancel:
                                        _onHorizontalDragCancel,
                                    child: const SizedBox.expand(),
                                  ),
                                ),

                                // Z1: Top & bottom protective gradient scrims
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  height: 120,
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          const Duration(milliseconds: 220),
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
                                  height: 160,
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          const Duration(milliseconds: 220),
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: CadenceTokens.scrimBottom,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // Z3: Top-Right Floating Bubbles (strictly above bottom 22% subtitle band)
                                if (!session.isSolo && !_bubblesHidden)
                                  Positioned(
                                    top: 68,
                                    right: 16,
                                    bottom: subtitleSafeBottom,
                                    child: Align(
                                      alignment: Alignment.topRight,
                                      child: FloatingBubbleOverlay(
                                        bubbles: _activeBubbles,
                                        mode: session.mode,
                                      ),
                                    ),
                                  ),

                                // Z4: Private Duo POKE Ripple Overlay
                                if (session.isDuoPrivate)
                                  Positioned.fill(
                                    child: DuoPokeRippleOverlay(
                                      progress: _pokeRippleCtrl,
                                      toastText: _pokeToastText,
                                    ),
                                  ),

                                // Z4: Smart Buffering Barrier HUD (stays visible even when HUD hides)
                                if (!session.isSolo &&
                                    session.isWaitingRoomReady)
                                  Positioned(
                                    top: 64,
                                    left: 16,
                                    right: 16,
                                    child: SafeArea(
                                      bottom: false,
                                      child: Center(
                                        child: PartyBarrierHud(
                                          progress: session.barrierProgress,
                                          members: session.members,
                                          canForceStart: session.canControlRoom,
                                          countdownSeconds: _barrierCountdown,
                                          onForceStart:
                                              session.forceStartBarrier,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Z4: Weak-Network Reconnect Micro Pill
                                if (reconnectMsg != null)
                                  Positioned(
                                    top: session.isWaitingRoomReady ? 128 : 68,
                                    right: 16,
                                    child: SafeArea(
                                      bottom: false,
                                      child: ReconnectStatusPill(
                                        message: reconnectMsg,
                                      ),
                                    ),
                                  ),

                                // Z4: Detached Catch-Up Pill (HOST_ONLY local pause/seek)
                                if (!session.isSolo && session.isDetached)
                                  Positioned(
                                    bottom: 102,
                                    left: 16,
                                    right: 16,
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

                                // Z4: Transient Notice Pill
                                if ((_localToast ?? session.latestNotice) !=
                                    null)
                                  Positioned(
                                    top: session.isWaitingRoomReady ? 128 : 68,
                                    left: 16,
                                    child: SafeArea(
                                      bottom: false,
                                      child: IgnorePointer(
                                        child: Container(
                                          key: const ValueKey(
                                              'watch_notice_pill'),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tokens.overlayHudStrong,
                                            borderRadius: BorderRadius.circular(
                                              tokens.radiusPill,
                                            ),
                                            border: Border.all(
                                              color: tokens.borderDefault,
                                            ),
                                          ),
                                          child: Text(
                                            _localToast ??
                                                session.latestNotice!,
                                            style:
                                                CadenceTypography.labelCaption(
                                              tokens,
                                              color: tokens.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                // Restrained cinema gesture/shortcut indicator
                                if (_gestureIcon != null &&
                                    _gestureLabel != null &&
                                    _dragPreviewPosition == null)
                                  Positioned.fill(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 44,
                                      ),
                                      child: Align(
                                        alignment: _gestureAlignment,
                                        child: CinemaGestureIndicator(
                                          icon: _gestureIcon!,
                                          label: _gestureLabel!,
                                        ),
                                      ),
                                    ),
                                  ),

                                // Horizontal drag seek preview bar
                                if (_dragPreviewPosition != null)
                                  Center(
                                    child: HorizontalDragSeekPreview(
                                      targetPosition: _dragPreviewPosition!,
                                      totalDuration: _duration,
                                      deltaSeconds: _dragDeltaSeconds,
                                    ),
                                  ),

                                // Z5: Top Cinema HUD Bar
                                Positioned(
                                  top: 12,
                                  left: 16,
                                  right: 16,
                                  child: SafeArea(
                                    bottom: false,
                                    child: AnimatedOpacity(
                                      key: const ValueKey(
                                          'watch_top_hud_opacity'),
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          const Duration(milliseconds: 220),
                                      child: IgnorePointer(
                                        ignoring: !_hudVisible,
                                        child: WatchTopHud(
                                          session: session,
                                          currentMedia: lp.currentMedia ??
                                              widget.pendingMedia,
                                          pokeCooldownSeconds:
                                              _pokeCooldownSeconds,
                                          bubblesHidden: _bubblesHidden,
                                          onBack: () =>
                                              Navigator.of(context).maybePop(),
                                          onOpenHotPromote: () => _openDrawer(
                                              _ActiveDrawer.hotPromote),
                                          onOpenEpisodes: () => _openDrawer(
                                              _ActiveDrawer.episodes),
                                          onTriggerPoke: _triggerDuoPoke,
                                          onDetachToSolo: _detachToSolo,
                                          onCopyCode: _copyInviteCode,
                                          onOpenMembers: _openMembersDialog,
                                          onToggleBubbles: () => setState(() =>
                                              _bubblesHidden = !_bubblesHidden),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // Z5: Bottom Cinema Controls Bar
                                Positioned(
                                  left: 16,
                                  right: 16,
                                  bottom: 12,
                                  child: SafeArea(
                                    top: false,
                                    child: AnimatedOpacity(
                                      key: const ValueKey(
                                          'watch_bottom_hud_opacity'),
                                      opacity: _hudVisible ? 1 : 0,
                                      duration:
                                          const Duration(milliseconds: 220),
                                      child: IgnorePointer(
                                        ignoring: !_hudVisible,
                                        child: WatchBottomControls(
                                          mode: session.mode,
                                          isPlaying: _isPlaying,
                                          position: _position,
                                          duration: _duration,
                                          playbackSpeed: lp.baseSpeed,
                                          isMuted: _isMuted,
                                          bubbleController: _bubbleInput,
                                          bubbleFocusNode: _bubbleFocusNode,
                                          onTogglePlay: _togglePlayPause,
                                          onSeek: (pos) => lp.seekByUser(pos),
                                          onSpeedSelected: (rate) =>
                                              lp.setSpeedByUser(rate),
                                          onToggleMute: _toggleMute,
                                          onOpenEpisodes: () => _openDrawer(
                                              _ActiveDrawer.episodes),
                                          onSendBubble: _sendQuickBubble,
                                          onUserInteraction: () => _revealHud(),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // Z6: Missing Plugin Auto-Align Loading Overlay
                                if (resolveState.isLoading)
                                  Positioned.fill(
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
                                if (!resolveState.isLoading &&
                                    errorMessage != null)
                                  Positioned.fill(
                                    child: MediaResolveErrorOverlay(
                                      message: errorMessage,
                                      isSolo: session.isSolo,
                                      onRetry: () => unawaited(
                                        _retryMediaLoad(
                                            resolveState.descriptor),
                                      ),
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
                                if (_activeDrawer != _ActiveDrawer.none)
                                  Positioned(
                                    top: isWideOverlay ? 0 : null,
                                    bottom: 0,
                                    right: 0,
                                    left: isWideOverlay ? null : 0,
                                    width: isWideOverlay ? 360 : null,
                                    height: isWideOverlay
                                        ? null
                                        : (constraints.maxHeight * 0.62)
                                            .clamp(280.0, 460.0),
                                    child: _activeDrawer ==
                                            _ActiveDrawer.episodes
                                        ? EpisodeSelectorPanel(
                                            lines: _effectiveLines,
                                            currentMedia: lp.currentMedia ??
                                                widget.pendingMedia,
                                            canControl: session.canControlRoom,
                                            onClose: () => setState(() =>
                                                _activeDrawer =
                                                    _ActiveDrawer.none),
                                            onSelectEpisode: _selectEpisode,
                                          )
                                        : HotPromotePanel(
                                            initialServerUrl:
                                                widget.serverBaseUrl,
                                            initialNickname: widget.nickname,
                                            currentPosition: _position,
                                            mediaTitle:
                                                lp.currentMedia?.title ??
                                                    widget.pendingMedia
                                                        ?.title ??
                                                    '当前播放内容',
                                            busy: _promoteBusy,
                                            errorText: _promoteError,
                                            onClose: () => setState(() =>
                                                _activeDrawer =
                                                    _ActiveDrawer.none),
                                            onPromote: _handleHotPromote,
                                          ),
                                  ),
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
