import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Cinema-grade minimal bottom controls layered over the dark video scrim.
/// Features a slim progress bar that subtly thickens on pointer hover, crisp
/// tabular timestamps, speed pill, mute, and immersive/fullscreen toggle.
class WatchBottomControls extends StatefulWidget {
  final SessionMode mode;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final double playbackSpeed;
  final bool isMuted;
  final TextEditingController bubbleController;
  final FocusNode bubbleFocusNode;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onSpeedSelected;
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
    required this.playbackSpeed,
    required this.isMuted,
    required this.bubbleController,
    required this.bubbleFocusNode,
    required this.onTogglePlay,
    required this.onSeek,
    required this.onSpeedSelected,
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

  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final totalMs = widget.duration.inMilliseconds;
    final maxMs = totalMs > 0 ? totalMs.toDouble() : 1000.0;
    final currentMs = (_draggingMs ?? widget.position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final displayPos = Duration(milliseconds: currentMs.round());
    final activeSlider = _sliderHovered || _draggingMs != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 680;
        final showSeekButtons = constraints.maxWidth >= 430;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Slim progress bar that expands subtly on hover/drag
            MouseRegion(
              onEnter: (_) => setState(() => _sliderHovered = true),
              onExit: (_) => setState(() => _sliderHovered = false),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: activeSlider ? 4.8 : 3.0,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.26),
                  thumbColor: Colors.white,
                  overlayColor: Colors.white.withValues(alpha: 0.16),
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: activeSlider ? 6.5 : 5.0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                ),
                child: SizedBox(
                  height: 24,
                  child: Slider(
                    value: currentMs,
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
            const SizedBox(height: 4),
            if (isCompact)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _buildLeftControls(
                        tokens,
                        displayPos,
                        showSeekButtons: showSeekButtons,
                      ),
                      const Spacer(),
                      _buildRightControls(context, tokens),
                    ],
                  ),
                  if (widget.mode != SessionMode.solo) ...[
                    const SizedBox(height: 8),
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
                  const SizedBox(width: 16),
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
                  const SizedBox(width: 16),
                  _buildRightControls(context, tokens),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _buildLeftControls(
    CadenceTokens tokens,
    Duration displayPos, {
    required bool showSeekButtons,
  }) {
    final timeText =
        '${CadenceTypography.formatDuration(displayPos)} / ${CadenceTypography.formatDuration(widget.duration)}';
    final iconStyle = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(34, 34),
      fixedSize: const Size(34, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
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
            size: 24,
          ),
        ),
        if (showSeekButtons) ...[
          IconButton(
            tooltip: '后退 10 秒',
            style: iconStyle,
            onPressed: () {
              widget.onUserInteraction();
              final target = widget.position - const Duration(seconds: 10);
              widget.onSeek(target.isNegative ? Duration.zero : target);
            },
            icon: Icon(
              Icons.replay_10_rounded,
              color: tokens.videoHudSecondary,
              size: 19,
            ),
          ),
          IconButton(
            tooltip: '快进 10 秒',
            style: iconStyle,
            onPressed: () {
              widget.onUserInteraction();
              widget.onSeek(widget.position + const Duration(seconds: 10));
            },
            icon: Icon(
              Icons.forward_10_rounded,
              color: tokens.videoHudSecondary,
              size: 19,
            ),
          ),
        ],
        const SizedBox(width: 6),
        Text(
          timeText,
          style: CadenceTypography.tabular(
            CadenceTypography.labelCaption(
              tokens,
              color: tokens.videoHudForeground,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRightControls(BuildContext context, CadenceTokens tokens) {
    final colorScheme = Theme.of(context).colorScheme;
    final iconStyle = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(34, 34),
      fixedSize: const Size(34, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<double>(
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
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: tokens.overlayHud,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              border: Border.all(color: tokens.videoHudBorder),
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
        const SizedBox(width: 4),
        IconButton(
          tooltip: widget.isMuted ? '取消静音 (M)' : '静音 (M)',
          style: iconStyle,
          onPressed: () {
            widget.onUserInteraction();
            widget.onToggleMute();
          },
          icon: Icon(
            widget.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            color: tokens.videoHudSecondary,
            size: 19,
          ),
        ),
        IconButton(
          key: const ValueKey('watch_fullscreen_btn'),
          tooltip: '沉浸全屏 (F)',
          style: iconStyle,
          onPressed: widget.onToggleFullscreen,
          icon: Icon(
            Icons.fullscreen_rounded,
            color: tokens.videoHudSecondary,
            size: 21,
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
          fillColor: tokens.overlayHud,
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
