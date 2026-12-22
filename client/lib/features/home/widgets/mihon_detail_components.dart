import 'dart:ui' show ImageFilter;

import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Signature Mihon-style frameless vertical icon+label action item.
@immutable
class MihonDetailAction {
  final Key? buttonKey;
  final IconData icon;
  final String label;
  final bool highlighted;
  final Color? highlightColor;
  final VoidCallback? onTap;

  const MihonDetailAction({
    this.buttonKey,
    required this.icon,
    required this.label,
    this.highlighted = false,
    this.highlightColor,
    required this.onTap,
  });
}

/// Mihon's signature 4-item frameless horizontal action row (icon above concise
/// short label, zero heavy outlines, comfortable >= 52dp tap target).
class MihonDetailActionBar extends StatelessWidget {
  final List<MihonDetailAction> actions;

  const MihonDetailActionBar({
    super.key,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      key: const ValueKey('mihon_detail_action_bar'),
      children: [
        for (final action in actions)
          Expanded(
            child: InkWell(
              key: action.buttonKey,
              onTap: action.onTap,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        action.icon,
                        size: 22,
                        color: action.onTap == null
                            ? colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.38)
                            : action.highlighted
                                ? (action.highlightColor ?? colorScheme.primary)
                                : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        action.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 12,
                          fontWeight: action.highlighted
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: action.onTap == null
                              ? colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.38)
                              : action.highlighted
                                  ? (action.highlightColor ??
                                      colorScheme.primary)
                                  : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Soft low-opacity blurred ambient backdrop that melts seamlessly into
/// `colorScheme.surface` behind the detail header.
class MihonAmbientBackdrop extends StatelessWidget {
  final Color startColor;
  final Color endColor;
  final double height;

  const MihonAmbientBackdrop({
    super.key,
    required this.startColor,
    required this.endColor,
    this.height = 200,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final topAlpha = isDark ? 0.34 : 0.18;
    final midAlpha = isDark ? 0.14 : 0.07;

    return SizedBox(
      height: height,
      child: ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.55, 1.0],
                colors: [
                  startColor.withValues(alpha: topAlpha),
                  endColor.withValues(alpha: midAlpha),
                  colorScheme.surface.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Collapsible synopsis defaulting to 3 lines with smooth AnimatedSize reveal.
class MihonCollapsibleSynopsis extends StatelessWidget {
  final String text;
  final bool expanded;
  final VoidCallback onToggle;

  const MihonCollapsibleSynopsis({
    super.key,
    required this.text,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      key: const ValueKey('mihon_detail_synopsis_toggle'),
      borderRadius: BorderRadius.circular(10),
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: AnimatedSize(
          duration: CadenceTokens.modeTransitionDuration,
          curve: CadenceTokens.modeTransitionCurve,
          alignment: Alignment.topLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                maxLines: expanded ? null : 3,
                overflow:
                    expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.54,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    expanded ? '收起简介' : '展开简介',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Restrained borderless tonal tag pills for detail headers.
class MihonTagWrap extends StatelessWidget {
  final List<String> tags;

  const MihonTagWrap({
    super.key,
    required this.tags,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    if (tags.isEmpty) return const SizedBox.shrink();

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in tags.take(6))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              tag,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

/// Borderless Mihon-style single-column chapter / episode list row:
/// - Minimum 56dp height for relaxed touch and mouse scanning
/// - Unread items stay crisp; read/watched items dim naturally (~52% opacity)
/// - Current resume item gets a clean tonal highlight and leading indicator
/// - Right side cleanly displays optional formatted date (omitted when null)
class MihonListRow extends StatefulWidget {
  final Key? rowKey;
  final Key? titleKey;
  final Key? metaKey;
  final String title;
  final String? subtitle;
  final String? trailingDate;
  final bool isCompleted;
  final bool isCurrent;
  final VoidCallback onTap;

  const MihonListRow({
    super.key,
    this.rowKey,
    this.titleKey,
    this.metaKey,
    required this.title,
    this.subtitle,
    this.trailingDate,
    required this.isCompleted,
    required this.isCurrent,
    required this.onTap,
  });

  @override
  State<MihonListRow> createState() => _MihonListRowState();
}

class _MihonListRowState extends State<MihonListRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final titleColor = widget.isCurrent
        ? colorScheme.onPrimaryContainer
        : widget.isCompleted
            ? colorScheme.onSurfaceVariant.withValues(alpha: 0.56)
            : colorScheme.onSurface;

    final metaColor = widget.isCurrent
        ? colorScheme.onPrimaryContainer.withValues(alpha: 0.80)
        : widget.isCompleted
            ? colorScheme.onSurfaceVariant.withValues(alpha: 0.50)
            : colorScheme.onSurfaceVariant;

    final bgColor = widget.isCurrent
        ? colorScheme.primaryContainer.withValues(alpha: 0.72)
        : _hovered
            ? colorScheme.surfaceContainerLow
            : Colors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        key: widget.rowKey,
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  if (widget.isCurrent) ...[
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: colorScheme.onPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          key: widget.titleKey,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: titleColor,
                            fontWeight: widget.isCurrent
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        if (widget.subtitle != null &&
                            widget.subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            widget.subtitle!,
                            key: widget.metaKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CadenceTypography.tabular(
                              (theme.textTheme.labelSmall ?? const TextStyle())
                                  .copyWith(color: metaColor),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.trailingDate != null &&
                      widget.trailingDate!.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    Text(
                      widget.trailingDate!,
                      style: CadenceTypography.tabular(
                        (theme.textTheme.labelSmall ?? const TextStyle())
                            .copyWith(color: metaColor),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact tonal filter pill pair (e.g. `全部` / `未读` or `全部` / `未看`) used
/// in detail list headers.
class MihonInlineFilterPills extends StatelessWidget {
  final bool unreadOnly;
  final String allLabel;
  final String unreadLabel;
  final Key? allKey;
  final Key? unreadKey;
  final ValueChanged<bool> onChanged;

  const MihonInlineFilterPills({
    super.key,
    required this.unreadOnly,
    this.allLabel = '全部',
    this.unreadLabel = '未读',
    this.allKey,
    this.unreadKey,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Widget buildPill({
      required Key? key,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return Material(
        color: selected
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        buildPill(
          key: allKey,
          label: allLabel,
          selected: !unreadOnly,
          onTap: () => onChanged(false),
        ),
        const SizedBox(width: 6),
        buildPill(
          key: unreadKey,
          label: unreadLabel,
          selected: unreadOnly,
          onTap: () => onChanged(true),
        ),
      ],
    );
  }
}
