import '../../../core/player/video_aspect_mode.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Cinema-grade minimal bottom controls layered over the dark video scrim.
/// Features a slim progress bar that subtly thickens on pointer hover, crisp
/// tabular timestamps, aspect mode, speed pill, mute, and native fullscreen toggle.
class WatchBottomControls extends StatefulWidget {
  final SessionMode mode;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final double playbackSpeed;
  final int seekStepSeconds;
  final bool isMuted;
  final bool isFullscreen;
  final VideoAspectMode aspectMode;
  final TextEditingController bubbleController;
  final FocusNode bubbleFocusNode;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onSpeedSelected;
  final ValueChanged<VideoAspectMode>? onAspectModeSelected;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleFullscreen;
  final ValueChanged<String> onSendBubble;
  final VoidCallback onUserInteraction;

  const WatchBottomControls({
    super.key,
    required this.mode,
    required this.isPlaying,
    required this.position,
    required this.duration,
    this.bufferedPosition = Duration.zero,
    required this.playbackSpeed,
    this.seekStepSeconds = 10,
    required this.isMuted,
    this.isFullscreen = false,
    this.aspectMode = VideoAspectMode.contain,
    required this.bubbleController,
    required this.bubbleFocusNode,
    required this.onTogglePlay,
    required this.onSeek,
    required this.onSpeedSelected,
    this.onAspectModeSelected,
    required this.onToggleMute,
    required this.onToggleFullscreen,
    required this.onSendBubble,
    required this.onUserInteraction,
  });

  @override
  State<WatchBottomControls> createState() => _WatchBottomControlsState();
}

class _WatchBottomControlsState extends State<WatchBottomControls> {
  double? _draggingMs;
  bool _sliderHovered = false;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final totalMs = widget.duration.inMilliseconds;
    final maxMs = totalMs > 0 ? totalMs.toDouble() : 1000.0;
    final currentMs = (_draggingMs ?? widget.position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final bufferedMs =
        widget.bufferedPosition.inMilliseconds.toDouble().clamp(0.0, maxMs);
    final displayPos = Duration(milliseconds: currentMs.round());
    final activeSlider = _sliderHovered || _draggingMs != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 680;
        final isUltraNarrow = constraints.maxWidth < 400;
        final showSeekButtons = constraints.maxWidth >= 520;
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Slim progress bar that expands subtly on hover/drag while
            // offering a comfortable 36dp touch target for finger scrubbing.
            MouseRegion(
              onEnter: (_) => setState(() => _sliderHovered = true),
              onExit: (_) => setState(() => _sliderHovered = false),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: activeSlider ? 5 : 3,
                  activeTrackColor: tokens.videoHudForeground,
                  secondaryActiveTrackColor:
                      Colors.white.withValues(alpha: 0.48),
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                  thumbColor: tokens.videoHudForeground,
                  overlayColor: Colors.white.withValues(alpha: 0.14),
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: activeSlider ? 6.5 : 5.0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 16,
                  ),
                ),
                child: SizedBox(
                  height: 36,
                  child: Slider(
                    value: currentMs,
                    secondaryTrackValue: totalMs > 0 ? bufferedMs : null,
                    min: 0,
                    max: maxMs,
                    onChangeStart: (v) {
                      widget.onUserInteraction();
                      setState(() => _draggingMs = v);
                    },
                    onChanged: (v) {
                      widget.onUserInteraction();
                      setState(() => _draggingMs = v);
                    },
                    onChangeEnd: (v) {
                      setState(() => _draggingMs = null);
                      widget.onSeek(Duration(milliseconds: v.round()));
                    },
                  ),
                ),
              ),
            ),
            if (isCompact)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _buildLeftControls(
                          tokens,
                          displayPos,
                          showSeekButtons: showSeekButtons,
                          flexibleTime: true,
                          ultraNarrow: isUltraNarrow,
                        ),
                      ),
                      const SizedBox(width: 4),
                      _buildRightControls(
                        context,
                        tokens,
                        ultraNarrow: isUltraNarrow,
                      ),
                    ],
                  ),
                  if (widget.mode != SessionMode.solo) ...[
                    const SizedBox(height: 6),
                    _buildBubbleInput(tokens),
                  ],
                ],
              )
            else
              Row(
                children: [
                  _buildLeftControls(
                    tokens,
                    displayPos,
                    showSeekButtons: true,
                  ),
                  const SizedBox(width: 12),
                  if (widget.mode != SessionMode.solo)
                    Expanded(
                      child: Align(
                        alignment: Alignment.center,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: _buildBubbleInput(tokens),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 12),
                  _buildRightControls(context, tokens),
                ],
              ),
          ],
        );
        return Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: tokens.videoHudBorder,
              width: CadenceTokens.hairlineWidth,
            ),
          ),
          child: AppleFrostedBar(
            tintColor: tokens.overlayHud,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isUltraNarrow ? 6 : (isCompact ? 10 : 14),
                vertical: 5,
              ),
              child: controls,
            ),
          ),
        );
      },
    );
  }

  Widget _buildLeftControls(
    CadenceTokens tokens,
    Duration displayPos, {
    required bool showSeekButtons,
    bool flexibleTime = false,
    bool ultraNarrow = false,
  }) {
    final timeText =
        '${CadenceTypography.formatDuration(displayPos)} / ${CadenceTypography.formatDuration(widget.duration)}';
    final btnWidth = ultraNarrow ? 38.0 : 48.0;
    final iconStyle = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size(btnWidth, 48),
      fixedSize: Size(btnWidth, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final timeWidget = Text(
      timeText,
      maxLines: 1,
      softWrap: false,
      style: CadenceTypography.tabular(
        CadenceTypography.labelCaption(
          tokens,
          color: tokens.videoHudForeground,
        ),
      ),
    );
    return Row(
      mainAxisSize: flexibleTime ? MainAxisSize.max : MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('watch_play_pause_btn'),
          tooltip: widget.isPlaying ? '暂停 (Space)' : '播放 (Space)',
          style: iconStyle,
          onPressed: () {
            widget.onUserInteraction();
            widget.onTogglePlay();
          },
          icon: Icon(
            widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: tokens.videoHudForeground,
            size: 25,
          ),
        ),
        if (showSeekButtons) ...[
          IconButton(
            key: const ValueKey('watch_seek_back_btn'),
            tooltip: '后退 ${widget.seekStepSeconds} 秒',
            style: iconStyle,
            onPressed: () {
              widget.onUserInteraction();
              final target =
                  widget.position - Duration(seconds: widget.seekStepSeconds);
              widget.onSeek(target.isNegative ? Duration.zero : target);
            },
            icon: Icon(
              switch (widget.seekStepSeconds) {
                5 => Icons.replay_5_rounded,
                30 => Icons.replay_30_rounded,
                _ => Icons.replay_10_rounded,
              },
              color: tokens.videoHudSecondary,
              size: 20,
            ),
          ),
          IconButton(
            key: const ValueKey('watch_seek_forward_btn'),
            tooltip: '快进 ${widget.seekStepSeconds} 秒',
            style: iconStyle,
            onPressed: () {
              widget.onUserInteraction();
              widget.onSeek(
                widget.position + Duration(seconds: widget.seekStepSeconds),
              );
            },
            icon: Icon(
              switch (widget.seekStepSeconds) {
                5 => Icons.forward_5_rounded,
                30 => Icons.forward_30_rounded,
                _ => Icons.forward_10_rounded,
              },
              color: tokens.videoHudSecondary,
              size: 20,
            ),
          ),
        ],
        const SizedBox(width: 4),
        if (flexibleTime)
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: timeWidget,
              ),
            ),
          )
        else
          timeWidget,
      ],
    );
  }

  Widget _buildRightControls(
    BuildContext context,
    CadenceTokens tokens, {
    bool ultraNarrow = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final btnWidth = ultraNarrow ? 36.0 : 48.0;
    final pillMinWidth = ultraNarrow ? 36.0 : 48.0;
    final pillHPad = ultraNarrow ? 6.0 : 9.0;
    final iconStyle = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size(btnWidth, 48),
      fixedSize: Size(btnWidth, 48),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onAspectModeSelected != null)
          PopupMenuButton<VideoAspectMode>(
            key: const ValueKey('watch_aspect_mode_btn'),
            tooltip: '画面比例',
            onSelected: (mode) {
              widget.onUserInteraction();
              widget.onAspectModeSelected!(mode);
            },
            itemBuilder: (_) => VideoAspectMode.values.map((m) {
              final selected = widget.aspectMode == m;
              return PopupMenuItem<VideoAspectMode>(
                key: ValueKey('watch_aspect_option_${m.name}'),
                value: m,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (selected)
                      Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: colorScheme.primary,
                      )
                    else
                      const SizedBox(width: 16),
                    const SizedBox(width: 8),
                    Text(
                      m.label,
                      style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected
                            ? colorScheme.primary
                            : colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 48,
                minHeight: 48,
              ),
              child: Center(
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: pillHPad,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(tokens.radiusPill),
                    border: Border.all(
                        color: tokens.videoHudBorder,
                        width: CadenceTokens.hairlineWidth),
                  ),
                  child: Text(
                    widget.aspectMode.label,
                    style: CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.videoHudForeground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        PopupMenuButton<double>(
          key: const ValueKey('watch_speed_btn'),
          tooltip: '播放倍速',
          onSelected: (rate) {
            widget.onUserInteraction();
            widget.onSpeedSelected(rate);
          },
          itemBuilder: (_) => _speeds.map((s) {
            final selected = (widget.playbackSpeed - s).abs() < 0.01;
            return PopupMenuItem<double>(
              value: s,
              child: Text(
                '${s}x',
                style: CadenceTypography.tabular(
                  TextStyle(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color:
                        selected ? colorScheme.primary : colorScheme.onSurface,
                  ),
                ),
              ),
            );
          }).toList(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: pillMinWidth, minHeight: 48),
            child: Center(
              child: Container(
                padding:
                    EdgeInsets.symmetric(horizontal: pillHPad, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(tokens.radiusPill),
                  border: Border.all(
                      color: tokens.videoHudBorder,
                      width: CadenceTokens.hairlineWidth),
                ),
                child: Text(
                  '${widget.playbackSpeed}x',
                  style: CadenceTypography.tabular(
                    CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.videoHudForeground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('watch_mute_btn'),
          tooltip: widget.isMuted ? '取消静音 (M)' : '静音 (M)',
          style: iconStyle,
          onPressed: () {
            widget.onUserInteraction();
            widget.onToggleMute();
          },
          icon: Icon(
            widget.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            color: tokens.videoHudSecondary,
            size: 20,
          ),
        ),
        IconButton(
          key: const ValueKey('watch_fullscreen_btn'),
          tooltip: widget.isFullscreen ? '退出全屏 (F)' : '进入全屏 (F)',
          style: iconStyle,
          onPressed: widget.onToggleFullscreen,
          icon: Icon(
            widget.isFullscreen
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
            color: tokens.videoHudSecondary,
            size: 22,
          ),
        ),
      ],
    );
  }

  Widget _buildBubbleInput(CadenceTokens tokens) {
    final isDuo = widget.mode == SessionMode.duoPrivate;

    return SizedBox(
      height: 36,
      child: TextField(
        key: const ValueKey('watch_bubble_input'),
        controller: widget.bubbleController,
        focusNode: widget.bubbleFocusNode,
        maxLength: 48,
        style: CadenceTypography.bodyCompact(
          tokens,
          color: tokens.videoHudForeground,
        ),
        cursorColor: Colors.white,
        decoration: InputDecoration(
          counterText: '',
          hintText: isDuo ? '发句悄悄话…' : '发条轻弹幕…',
          hintStyle: TextStyle(
            color: tokens.videoHudSecondary,
            fontSize: 13,
          ),
          filled: true,
          fillColor: Colors.white10,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(tokens.radiusPill),
            borderSide: BorderSide(color: tokens.videoHudBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(tokens.radiusPill),
            borderSide: BorderSide(color: tokens.videoHudBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(tokens.radiusPill),
            borderSide: const BorderSide(color: Colors.white, width: 1.2),
          ),
          suffixIcon: IconButton(
            tooltip: '发送',
            onPressed: () => widget.onSendBubble(widget.bubbleController.text),
            icon: Icon(
              Icons.send_rounded,
              size: 16,
              color: tokens.videoHudForeground,
            ),
          ),
        ),
        onSubmitted: widget.onSendBubble,
      ),
    );
  }
}
