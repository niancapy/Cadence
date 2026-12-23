import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Visual metadata for each [DuoReactionKind] shared by WatchPage & ComicReaderPage.
abstract final class DuoReactionVisual {
  static IconData iconFor(DuoReactionKind kind) => switch (kind) {
        DuoReactionKind.heart => Icons.favorite_rounded,
        DuoReactionKind.hug => Icons.volunteer_activism_rounded,
        DuoReactionKind.nudge => Icons.notifications_active_outlined,
        DuoReactionKind.laugh => Icons.sentiment_very_satisfied_rounded,
        DuoReactionKind.whisper => Icons.chat_bubble_outline_rounded,
      };

  static String shortBadgeFor(DuoReactionKind kind) => switch (kind) {
        DuoReactionKind.heart => '比心',
        DuoReactionKind.hug => '贴贴',
        DuoReactionKind.nudge => '催一下',
        DuoReactionKind.laugh => '笑哭',
        DuoReactionKind.whisper => '悄悄话',
      };

  static const List<DuoReactionKind> quickPresets = [
    DuoReactionKind.heart,
    DuoReactionKind.hug,
    DuoReactionKind.nudge,
    DuoReactionKind.laugh,
  ];
}

/// Compact, restrained intimate reaction & whisper bar for `DUO_PRIVATE` rooms.
/// Works over both dark video cinema HUD (`cinemaStyle: true`) and adaptive
/// comic reader HUD (`cinemaStyle: false`).
class DuoReactionQuickBar extends StatefulWidget {
  final bool cinemaStyle;
  final FocusNode? whisperFocusNode;
  final void Function(DuoReactionKind kind, {String text}) onSendReaction;
  final VoidCallback? onClose;

  const DuoReactionQuickBar({
    super.key,
    required this.onSendReaction,
    this.cinemaStyle = false,
    this.whisperFocusNode,
    this.onClose,
  });

  @override
  State<DuoReactionQuickBar> createState() => _DuoReactionQuickBarState();
}

class _DuoReactionQuickBarState extends State<DuoReactionQuickBar> {
  final _whisperCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _whisperCtrl.dispose();
    super.dispose();
  }

  void _sendWhisper() {
    final text = _whisperCtrl.text.trim();
    if (text.isEmpty) return;
    final validated = DuoReactionKind.whisper.validatedText(text);
    if (validated == null) {
      setState(() => _error = '悄悄话需为 1–48 字纯文本，不含链接');
      return;
    }
    setState(() => _error = null);
    widget.onSendReaction(DuoReactionKind.whisper, text: validated);
    _whisperCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final cinema = widget.cinemaStyle;

    final containerBg = cinema
        ? tokens.overlayHudStrong
        : CadenceHudSurface.capsuleFill(colorScheme);
    final borderColor = cinema
        ? const Color(0xFFEBA8B7).withValues(alpha: 0.35)
        : colorScheme.tertiary.withValues(alpha: 0.28);
    final accentColor = cinema ? const Color(0xFFEBA8B7) : colorScheme.tertiary;
    final fgColor = cinema ? tokens.videoHudForeground : colorScheme.onSurface;
    final hintColor =
        cinema ? tokens.videoHudSecondary : colorScheme.onSurfaceVariant;

    return Container(
      key: const ValueKey('duo_reaction_quick_bar'),
      constraints: const BoxConstraints(maxWidth: 460),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
        boxShadow: cinema
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ]
            : CadenceHudSurface.capsuleShadow(colorScheme),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final kind in DuoReactionVisual.quickPresets)
                      Material(
                        color: cinema
                            ? Colors.white.withValues(alpha: 0.10)
                            : colorScheme.tertiaryContainer.withValues(
                                alpha: 0.72,
                              ),
                        borderRadius: BorderRadius.circular(999),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('duo_reaction_btn_${kind.wire}'),
                          onTap: () => widget.onSendReaction(kind),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  DuoReactionVisual.iconFor(kind),
                                  size: 14,
                                  color: cinema
                                      ? accentColor
                                      : colorScheme.onTertiaryContainer,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  kind.label,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: cinema
                                        ? fgColor
                                        : colorScheme.onTertiaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: '收起亲密互动',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onPressed: widget.onClose,
                  icon: Icon(Icons.close_rounded, size: 17, color: hintColor),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: TextField(
              key: const ValueKey('duo_whisper_input'),
              controller: _whisperCtrl,
              focusNode: widget.whisperFocusNode,
              maxLength: 48,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _sendWhisper(),
              style: theme.textTheme.bodySmall?.copyWith(color: fgColor),
              cursorColor: accentColor,
              decoration: InputDecoration(
                counterText: '',
                isDense: true,
                hintText: '发一句 48 字内悄悄话…',
                hintStyle: theme.textTheme.bodySmall?.copyWith(color: hintColor),
                filled: true,
                fillColor: cinema
                    ? Colors.white.withValues(alpha: 0.08)
                    : colorScheme.surfaceContainer,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: accentColor, width: 1.2),
                ),
                suffixIcon: IconButton(
                  key: const ValueKey('duo_whisper_send_btn'),
                  tooltip: '发送悄悄话',
                  onPressed: _sendWhisper,
                  icon: Icon(
                    Icons.send_rounded,
                    size: 16,
                    color: accentColor,
                  ),
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 4),
            Text(
              _error!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: cinema ? const Color(0xFFFFB4AB) : colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Non-blocking floating overlay rendering incoming `DUO_REACTION` events.
/// Respects [effectsEnabled]: when enabled, renders a rose-tinted soft-glow
/// translucent pill with gentle rise/fade entrance; when disabled, falls back
/// to an ultra-minimal plain text indicator.
class DuoReactionOverlay extends StatelessWidget {
  final List<DuoReactionEvent> reactions;
  final bool effectsEnabled;
  final bool cinemaStyle;

  const DuoReactionOverlay({
    super.key,
    required this.reactions,
    this.effectsEnabled = true,
    this.cinemaStyle = false,
  });

  @override
  Widget build(BuildContext context) {
    if (reactions.isEmpty) return const SizedBox.shrink();

    final visible = reactions.length > 3
        ? reactions.sublist(reactions.length - 3)
        : reactions;

    return IgnorePointer(
      child: ConstrainedBox(
        key: const ValueKey('duo_reaction_overlay'),
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final event in visible)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _DuoReactionPill(
                  key: ValueKey('duo_reaction_item_${event.id}'),
                  event: event,
                  effectsEnabled: effectsEnabled,
                  cinemaStyle: cinemaStyle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DuoReactionPill extends StatelessWidget {
  final DuoReactionEvent event;
  final bool effectsEnabled;
  final bool cinemaStyle;

  const _DuoReactionPill({
    super.key,
    required this.event,
    required this.effectsEnabled,
    required this.cinemaStyle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final accent = cinemaStyle
        ? const Color(0xFFEBA8B7)
        : colorScheme.tertiary;
    final label = event.kind == DuoReactionKind.whisper
        ? event.text
        : (event.text.isNotEmpty
            ? '${event.kind.label} · ${event.text}'
            : event.kind.label);

    if (!effectsEnabled) {
      return Container(
        key: ValueKey('duo_reaction_minimal_${event.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: cinemaStyle
              ? tokens.overlayHud
              : colorScheme.surfaceContainerHigh.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '${event.senderName}：$label',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: cinemaStyle
                ? tokens.videoHudForeground
                : colorScheme.onSurface,
          ),
        ),
      );
    }

    final pill = Container(
      key: ValueKey('duo_reaction_effect_${event.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: cinemaStyle
            ? tokens.overlayHudStrong
            : colorScheme.tertiaryContainer.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent.withValues(alpha: cinemaStyle ? 0.55 : 0.35),
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: cinemaStyle ? 0.28 : 0.16),
            blurRadius: 14,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            DuoReactionVisual.iconFor(event.kind),
            size: 15,
            color: cinemaStyle ? accent : colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${event.senderName} ',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cinemaStyle
                          ? accent
                          : colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text: label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cinemaStyle
                          ? tokens.videoHudForeground
                          : colorScheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: CadenceTokens.modeTransitionDuration,
      curve: CadenceTokens.modeTransitionCurve,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 8),
          child: child,
        ),
      ),
      child: pill,
    );
  }
}
