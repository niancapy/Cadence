import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Bottom video playback control bar layered over the pure-black video scrim.
/// Uses standard Material icons, standard `Slider`, and crisp white foregrounds
/// so controls stay cleanly legible in both Light and Dark app themes.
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
  final VoidCallback onOpenEpisodes;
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
    required this.onOpenEpisodes,
    required this.onSendBubble,
    required this.onUserInteraction,
  });

  @override
  State<WatchBottomControls> createState() => _WatchBottomControlsState();
}

class _WatchBottomControlsState extends State<WatchBottomControls> {
  double? _draggingMs;

  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
  static const _duoQuickReactions = [
    (Icons.favorite_border_rounded, '心动了'),
    (Icons.sentiment_very_satisfied_rounded, '笑死我了'),
    (Icons.auto_awesome_rounded, '名场面'),
    (Icons.local_fire_department_rounded, '燃起来了'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final totalMs = widget.duration.inMilliseconds;
    final maxMs = totalMs > 0 ? totalMs.toDouble() : 1000.0;
    final currentMs = (_draggingMs ?? widget.position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final displayPos = Duration(milliseconds: currentMs.round());

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 620;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Standard Material 3 Slider over translucent scrim
            Row(
              children: [
                Text(
                  CadenceTypography.formatDuration(displayPos),
                  style: CadenceTypography.tabular(
                    CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.videoHudForeground,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3.5,
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white30,
                      thumbColor: Colors.white,
                      overlayColor: Colors.white24,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                    ),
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
                const SizedBox(width: 8),
                Text(
                  CadenceTypography.formatDuration(widget.duration),
                  style: CadenceTypography.tabular(
                    CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.videoHudSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (isCompact)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildControlStrip(context, tokens),
                  if (widget.mode != SessionMode.solo) ...[
                    const SizedBox(height: 8),
                    _buildBubbleInputRow(tokens, compact: true),
                  ],
                ],
              )
            else
              Row(
                children: [
                  _buildControlStrip(context, tokens),
                  const SizedBox(width: 14),
                  if (widget.mode != SessionMode.solo)
                    Expanded(child: _buildBubbleInputRow(tokens, compact: false))
                  else
                    const Spacer(),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _buildControlStrip(BuildContext context, CadenceTokens tokens) {
    final colorScheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          key: const ValueKey('watch_play_pause_btn'),
          tooltip: widget.isPlaying ? '暂停 (Space)' : '播放 (Space)',
          onPressed: () {
            widget.onUserInteraction();
            widget.onTogglePlay();
          },
          icon: Icon(
            widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: tokens.videoHudForeground,
            size: 26,
          ),
        ),
        IconButton(
          tooltip: '后退 10 秒',
          onPressed: () {
            widget.onUserInteraction();
            final target = widget.position - const Duration(seconds: 10);
            widget.onSeek(target.isNegative ? Duration.zero : target);
          },
          icon: Icon(
            Icons.replay_10_rounded,
            color: tokens.videoHudSecondary,
            size: 20,
          ),
        ),
        IconButton(
          tooltip: '快进 10 秒',
          onPressed: () {
            widget.onUserInteraction();
            widget.onSeek(widget.position + const Duration(seconds: 10));
          },
          icon: Icon(
            Icons.forward_10_rounded,
            color: tokens.videoHudSecondary,
            size: 20,
          ),
        ),
        IconButton(
          tooltip: widget.isMuted ? '取消静音 (M)' : '本地静音 (M)',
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
        PopupMenuButton<double>(
          tooltip: '倍速选择',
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: tokens.overlayHud,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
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
        TextButton.icon(
          onPressed: () {
            widget.onUserInteraction();
            widget.onOpenEpisodes();
          },
          style: TextButton.styleFrom(
            foregroundColor: tokens.videoHudForeground,
          ),
          icon: Icon(
            Icons.view_list_rounded,
            size: 16,
            color: tokens.videoHudSecondary,
          ),
          label: Text(
            '选集/线路',
            style: CadenceTypography.labelCaption(
              tokens,
              color: tokens.videoHudForeground,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBubbleInputRow(CadenceTokens tokens, {required bool compact}) {
    final isDuo = widget.mode == SessionMode.duoPrivate;

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 38,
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
                hintText: isDuo ? '给对方发句悄悄话（回车发送）...' : '发条右上角轻弹幕（回车发送）...',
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
                  borderSide: const BorderSide(color: Colors.white, width: 1.3),
                ),
                suffixIcon: IconButton(
                  tooltip: '发送',
                  onPressed: () =>
                      widget.onSendBubble(widget.bubbleController.text),
                  icon: Icon(
                    Icons.send_rounded,
                    size: 16,
                    color: tokens.videoHudForeground,
                  ),
                ),
              ),
              onSubmitted: widget.onSendBubble,
            ),
          ),
        ),
        if (isDuo && !compact) ...[
          const SizedBox(width: 6),
          for (final reaction in _duoQuickReactions)
            Tooltip(
              message: reaction.$2,
              child: IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onSendBubble(reaction.$2),
                icon: Icon(
                  reaction.$1,
                  size: 17,
                  color: const Color(0xFFF4B4C6),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
