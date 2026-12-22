import 'dart:async';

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
import 'widgets/episode_selector_sheet.dart';
import 'widgets/hot_promote_sheet.dart';
import 'widgets/watch_bottom_controls.dart';
import 'widgets/watch_sync_overlays.dart';
import 'widgets/watch_top_hud.dart';

enum _ActiveDrawer { none, episodes, hotPromote }

class WatchPage extends StatefulWidget {
  final LocalPlayerController localPlayer;
  final SyncSessionController syncSession;
  final String deviceId;
  final String serverBaseUrl;
  final String nickname;
  final List<PlayLine>? availableLines;
  final SpaceApiClient? apiClient;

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
    this.videoSurfaceBuilder,
  });

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  VideoController? _videoController;
  late final Widget _persistentVideoSurface;
  late final SpaceApiClient _api;
  late final AnimationController _pokeRippleCtrl;

  final TextEditingController _bubbleInput = TextEditingController();
  final FocusNode _bubbleFocusNode = FocusNode();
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
  String? _seekGestureHint;

  int _pokeCooldownSeconds = 0;
  int _barrierCountdown = 10;
  Duration _detachedDuration = Duration.zero;
  bool _wasWaitingBarrier = false;
  bool _wasDetached = false;

  Timer? _hudAutoHideTimer;
  Timer? _pokeCooldownTimer;
  Timer? _pokeToastTimer;
  Timer? _localToastTimer;
  Timer? _seekHintTimer;
  Timer? _barrierTimer;
  Timer? _detachedTimer;
  final List<Timer> _bubbleExpireTimers = [];

  List<PlayLine> get _effectiveLines =>
      widget.availableLines ??
      LocalCatalogItem.linesForMedia(
        widget.localPlayer.currentMedia?.mediaId ?? 'bbb_demo',
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _api = widget.apiClient ?? SpaceApiClient();

    // RED LINE 1: Build the video surface ONCE so Solo <-> Duo <-> Party mode
    // transitions NEVER destroy or recreate the underlying player widget tree!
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
    } else {
      await player.play();
    }
  }

  void _seekRelative(int deltaSeconds) {
    final target = _position + Duration(seconds: deltaSeconds);
    final clamped = target.isNegative ? Duration.zero : target;
    widget.localPlayer.seekByUser(clamped);
    setState(() {
      _seekGestureHint =
          deltaSeconds > 0 ? '+${deltaSeconds}s' : '${deltaSeconds}s';
    });
    _seekHintTimer?.cancel();
    _seekHintTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekGestureHint = null);
    });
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
  }

  Future<void> _toggleMute() async {
    final player = widget.localPlayer.player;
    if (_isMuted) {
      await player.setVolume(_volumeBeforeMute);
      if (mounted) setState(() => _isMuted = false);
    } else {
      final current = player.state.volume;
      if (current > 0) _volumeBeforeMute = current;
      await player.setVolume(0);
      if (mounted) setState(() => _isMuted = true);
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
    });
    _showLocalToast('已切回单人本地播放 · 当前进度已保留');
  }

  Future<void> _selectEpisode(int lineIndex, EpisodeItem ep) async {
    final current = widget.localPlayer.currentMedia ??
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
    setState(() => _activeDrawer = _ActiveDrawer.none);
    await widget.syncSession.loadMedia(next);
    _showLocalToast('已切换至 ${ep.title}');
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.syncSession.removeListener(_onSessionChanged);
    _bubbleFocusNode.removeListener(_onBubbleFocusChanged);
    _hudAutoHideTimer?.cancel();
    _pokeCooldownTimer?.cancel();
    _pokeToastTimer?.cancel();
    _localToastTimer?.cancel();
    _seekHintTimer?.cancel();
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
    super.dispose();
  }

  Map<ShortcutActivator, VoidCallback> _buildShortcuts(
    SyncSessionController session,
  ) {
    bool typing() => _bubbleFocusNode.hasFocus;

    return {
      const SingleActivator(LogicalKeyboardKey.space): () {
        if (!typing()) _togglePlayPause();
      },
      const SingleActivator(LogicalKeyboardKey.arrowRight): () {
        if (!typing()) _seekRelative(10);
      },
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
        if (!typing()) _seekRelative(-10);
      },
      const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true): () {
        if (!typing()) _seekRelative(30);
      },
      const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): () {
        if (!typing()) _seekRelative(-30);
      },
      const SingleActivator(LogicalKeyboardKey.arrowUp): () {
        if (!typing()) _adjustVolume(5);
      },
      const SingleActivator(LogicalKeyboardKey.arrowDown): () {
        if (!typing()) _adjustVolume(-5);
      },
      const SingleActivator(LogicalKeyboardKey.keyM): () {
        if (!typing()) _toggleMute();
      },
      const SingleActivator(LogicalKeyboardKey.keyP): () {
        if (!typing() && session.isDuoPrivate) _triggerDuoPoke();
      },
      const SingleActivator(LogicalKeyboardKey.keyR): () {
        if (!typing() && !session.isSolo && session.isDetached) {
          session.resyncToRoom();
        }
      },
      const SingleActivator(LogicalKeyboardKey.keyU): () {
        if (!typing() && session.isSolo) _openDrawer(_ActiveDrawer.hotPromote);
      },
      const SingleActivator(LogicalKeyboardKey.keyE): () {
        if (!typing()) _openDrawer(_ActiveDrawer.episodes);
      },
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (typing()) {
          _bubbleFocusNode.unfocus();
        } else if (_activeDrawer != _ActiveDrawer.none) {
          setState(() => _activeDrawer = _ActiveDrawer.none);
        }
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.syncSession;
    final lp = widget.localPlayer;

    return AnimatedBuilder(
      animation: Listenable.merge([session, lp]),
      child: _persistentVideoSurface,
      builder: (context, videoChild) {
        return CadenceModeTheme(
          mode: session.mode,
          child: Builder(
            builder: (themedContext) {
              final tokens = themedContext.cadence;
              return CallbackShortcuts(
                bindings: _buildShortcuts(session),
                child: Focus(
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
                              (constraints.maxHeight * 0.22).clamp(96.0, 220.0);
                          final isWideOverlay = constraints.maxWidth >= 720;

                          return Stack(
                            children: [
                              // Z0: Persistent Video Surface (NEVER recreated on mode switch!)
                              Positioned.fill(
                                key: const ValueKey('cadence_video_surface_slot'),
                                child: videoChild!,
                              ),

                              // Gesture tap/double-tap zone above video
                              Positioned.fill(
                                child: GestureDetector(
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
                                      _seekRelative(-10);
                                    } else if (ratio > 0.70) {
                                      _seekRelative(10);
                                    } else {
                                      _togglePlayPause();
                                    }
                                  },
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
                                    duration: const Duration(milliseconds: 220),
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
                                    duration: const Duration(milliseconds: 220),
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
                              if (!session.isSolo && session.isWaitingRoomReady)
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
                                        onForceStart: session.forceStartBarrier,
                                      ),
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
                              if ((_localToast ?? session.latestNotice) != null)
                                Positioned(
                                  top: session.isWaitingRoomReady ? 128 : 68,
                                  left: 16,
                                  child: SafeArea(
                                    bottom: false,
                                    child: IgnorePointer(
                                      child: Container(
                                        key: const ValueKey('watch_notice_pill'),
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
                                          _localToast ?? session.latestNotice!,
                                          style: CadenceTypography.labelCaption(
                                            tokens,
                                            color: tokens.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                              // Subtle double-tap seek indicator
                              if (_seekGestureHint != null)
                                Center(
                                  child: IgnorePointer(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 9,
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
                                        _seekGestureHint!,
                                        style: CadenceTypography.tabular(
                                          CadenceTypography.titleCard(tokens),
                                        ),
                                      ),
                                    ),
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
                                    opacity: _hudVisible ? 1 : 0,
                                    duration: const Duration(milliseconds: 220),
                                    child: IgnorePointer(
                                      ignoring: !_hudVisible,
                                      child: WatchTopHud(
                                        session: session,
                                        currentMedia: lp.currentMedia,
                                        pokeCooldownSeconds:
                                            _pokeCooldownSeconds,
                                        bubblesHidden: _bubblesHidden,
                                        onBack: () =>
                                            Navigator.of(context).maybePop(),
                                        onOpenHotPromote: () =>
                                            _openDrawer(_ActiveDrawer.hotPromote),
                                        onOpenEpisodes: () =>
                                            _openDrawer(_ActiveDrawer.episodes),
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
                                    opacity: _hudVisible ? 1 : 0,
                                    duration: const Duration(milliseconds: 220),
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
                                        onOpenEpisodes: () =>
                                            _openDrawer(_ActiveDrawer.episodes),
                                        onSendBubble: _sendQuickBubble,
                                        onUserInteraction: () => _revealHud(),
                                      ),
                                    ),
                                  ),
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
                                  child: _activeDrawer == _ActiveDrawer.episodes
                                      ? EpisodeSelectorPanel(
                                          lines: _effectiveLines,
                                          currentMedia: lp.currentMedia,
                                          canControl: session.canControlRoom,
                                          onClose: () => setState(() =>
                                              _activeDrawer = _ActiveDrawer.none),
                                          onSelectEpisode: _selectEpisode,
                                        )
                                      : HotPromotePanel(
                                          initialServerUrl: widget.serverBaseUrl,
                                          initialNickname: widget.nickname,
                                          currentPosition: _position,
                                          mediaTitle: lp.currentMedia?.title ??
                                              '当前播放内容',
                                          busy: _promoteBusy,
                                          errorText: _promoteError,
                                          onClose: () => setState(() =>
                                              _activeDrawer = _ActiveDrawer.none),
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
              );
            },
          ),
        );
      },
    );
  }
}
