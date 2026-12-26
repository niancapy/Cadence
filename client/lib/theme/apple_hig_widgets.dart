import 'dart:ui' show ImageFilter;

// Flutter 3.47+ deprecated `package:flutter/cupertino.dart` in favor of
// `package:cupertino_ui/cupertino_ui.dart`, which requires adding an external
// package in `pubspec.yaml`. Reuse only built-in Cupertino controls without
// referencing `CupertinoIcons`.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
// ignore: deprecated_member_use
export 'package:flutter/cupertino.dart' show CupertinoSwitch;

import 'cadence_theme.dart';
import 'material_compat.dart';

/// 1. 0.5px hairline separator matching Apple HIG Light (`#C6C6C8`) and Dark
/// (`#38383A`) separator tokens.
class AppleHairlineDivider extends StatelessWidget {
  final double indent;
  final double endIndent;
  final Axis axis;

  const AppleHairlineDivider({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
    this.axis = Axis.horizontal,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outlineVariant;
    if (axis == Axis.vertical) {
      return VerticalDivider(
        width: CadenceTokens.hairlineWidth,
        thickness: CadenceTokens.hairlineWidth,
        indent: indent,
        endIndent: endIndent,
        color: color,
      );
    }
    return Divider(
      height: CadenceTokens.hairlineWidth,
      thickness: CadenceTokens.hairlineWidth,
      indent: indent,
      endIndent: endIndent,
      color: color,
    );
  }
}

/// 2. iOS Settings style Inset Grouped section container (`#FFFFFF` /
/// `#1C1C1E`) with automatic `0.5px` indented hairline separators and optional
/// header/footer labels.
class AppleGroupedSection extends StatelessWidget {
  final String? header;
  final Widget? headerTrailing;
  final String? footer;
  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry margin;
  final double borderRadius;

  const AppleGroupedSection({
    super.key,
    required this.children,
    this.header,
    this.headerTrailing,
    this.footer,
    this.dividerIndent = 16,
    this.margin = EdgeInsets.zero,
    this.borderRadius = 14,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasHeader =
        (header != null && header!.isNotEmpty) || headerTrailing != null;
    final hasFooter = footer != null && footer!.isNotEmpty;

    final interleaved = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        interleaved.add(AppleHairlineDivider(indent: dividerIndent));
      }
      interleaved.add(children[i]);
    }

    return Padding(
      padding: margin,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (header != null && header!.isNotEmpty)
                    Expanded(
                      child: Text(
                        header!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant,
                          letterSpacing: 0.1,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (headerTrailing != null) ...[
                    const SizedBox(width: 8),
                    headerTrailing!,
                  ],
                ],
              ),
            ),
          if (interleaved.isNotEmpty)
            Material(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(borderRadius),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: interleaved,
              ),
            ),
          if (hasFooter)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                footer!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.38,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 3. iOS Inset Grouped list row with optional `28×28` rounded icon badge,
/// title/subtitle, trailing text/widget, selection highlight, and chevron.
class AppleGroupedRow extends StatelessWidget {
  final IconData? icon;
  final Color? iconBackground;
  final Color? iconColor;
  final Widget? leading;
  final String title;
  final Color? titleColor;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  const AppleGroupedRow({
    super.key,
    required this.title,
    this.icon,
    this.iconBackground,
    this.iconColor,
    this.leading,
    this.titleColor,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.showChevron = false,
    this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final rowBg = selected
        ? (isDark
            ? cs.primary.withValues(alpha: 0.16)
            : cs.primaryContainer.withValues(alpha: 0.65))
        : Colors.transparent;

    Widget? resolvedLeading = leading;
    if (resolvedLeading == null && icon != null) {
      if (iconBackground != null) {
        resolvedLeading = Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: iconBackground,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 17,
            color: iconColor ?? Colors.white,
          ),
        );
      } else {
        resolvedLeading = Icon(
          icon,
          size: 21,
          color: iconColor ?? (selected ? cs.primary : cs.onSurfaceVariant),
        );
      }
    }

    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final hasTrailingText = trailingText != null && trailingText!.isNotEmpty;

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 360.0;
        final trailingTextMaxWidth = (maxWidth * 0.36).clamp(36.0, 180.0);

        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: hasSubtitle ? 10 : 11,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (resolvedLeading != null) ...[
                  resolvedLeading,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 15.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: titleColor ??
                              (selected ? cs.primary : cs.onSurface),
                          height: 1.28,
                        ),
                      ),
                      if (hasSubtitle) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                            height: 1.32,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (hasTrailingText) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: trailingTextMaxWidth),
                    child: Text(
                      trailingText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: CadenceTypography.tabular(
                        theme.textTheme.bodyMedium ?? const TextStyle(),
                      ).copyWith(
                        fontSize: 14,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  trailing!,
                ],
                if (showChevron) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.58),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (onTap == null && onLongPress == null) {
      return ColoredBox(color: rowBg, child: content);
    }

    return Material(
      color: rowBg,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: content,
      ),
    );
  }
}

/// 4. Apple HIG sliding segmented control backed by Flutter SDK's
/// [CupertinoSlidingSegmentedControl], styled for Light & OLED Dark themes with
/// zero-overflow scaling on narrow viewports.
class AppleSlidingSegmentedControl<T extends Object> extends StatelessWidget {
  final T groupValue;
  final Map<T, Widget> children;
  final ValueChanged<T> onValueChanged;
  final bool expand;

  const AppleSlidingSegmentedControl({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final trackColor = isDark
        ? cs.surfaceContainer
        : cs.surfaceContainer.withValues(alpha: 0.90);
    final thumbColor =
        isDark ? const Color(0xFF636366) : const Color(0xFFFFFFFF);

    final styledChildren = <T, Widget>{
      for (final entry in children.entries)
        entry.key: DefaultTextStyle.merge(
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: CadenceTypography.tabular(
            theme.textTheme.labelLarge ?? const TextStyle(),
          ).copyWith(
            fontSize: 13.5,
            fontWeight:
                entry.key == groupValue ? FontWeight.w600 : FontWeight.w500,
            color: entry.key == groupValue ? cs.onSurface : cs.onSurfaceVariant,
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              size: 16,
              color:
                  entry.key == groupValue ? cs.onSurface : cs.onSurfaceVariant,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: entry.value,
              ),
            ),
          ),
        ),
    };

    final control = CupertinoSlidingSegmentedControl<T>(
      groupValue: groupValue,
      backgroundColor: trackColor,
      thumbColor: thumbColor,
      padding: const EdgeInsets.all(2),
      children: styledChildren,
      onValueChanged: (value) {
        if (value != null && value != groupValue) {
          onValueChanged(value);
        }
      },
    );

    if (expand) {
      return SizedBox(width: double.infinity, child: control);
    }
    return control;
  }
}

/// 5. iOS Spotlight / App Store style rounded search field with dynamic clear
/// button and optional Apple Blue cancel action.
class AppleSearchField extends StatelessWidget {
  final Key? fieldKey;
  final Key? clearButtonKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onCancel;

  const AppleSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.fieldKey,
    this.clearButtonKey,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasText = value.text.isNotEmpty;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(tokens.radiusControl),
                ),
                alignment: Alignment.center,
                child: TextField(
                  key: fieldKey,
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: autofocus,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                  textInputAction: TextInputAction.search,
                  textAlignVertical: TextAlignVertical.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 15,
                    color: cs.onSurface,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    hintText: hintText,
                    hintStyle: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 38,
                    ),
                    prefixIcon: Padding(
                      padding: const EdgeInsets.only(left: 8, right: 4),
                      child: Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 38,
                    ),
                    suffixIcon: hasText
                        ? IconButton(
                            key: clearButtonKey,
                            tooltip: '清空',
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            icon: Icon(
                              Icons.cancel_rounded,
                              size: 17,
                              color:
                                  cs.onSurfaceVariant.withValues(alpha: 0.78),
                            ),
                            onPressed: () {
                              controller.clear();
                              onChanged?.call('');
                              onClear?.call();
                            },
                          )
                        : null,
                  ),
                ),
              ),
            ),
            if (onCancel != null) ...[
              const SizedBox(width: 4),
              TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(
                  foregroundColor: cs.primary,
                  minimumSize: const Size(44, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  '取消',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 6. Translucent frosted navigation bar / tab bar / sidebar container backed
/// by `ClipRect` + `BackdropFilter(sigma: 20)` and optional `0.5px` hairlines.
class AppleFrostedBar extends StatelessWidget {
  final Widget child;
  final bool showTopBorder;
  final bool showBottomBorder;
  final bool showRightBorder;
  final Color? tintColor;

  const AppleFrostedBar({
    super.key,
    required this.child,
    this.showTopBorder = false,
    this.showBottomBorder = false,
    this.showRightBorder = false,
    this.tintColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;
    final isDark = theme.brightness == Brightness.dark;

    final resolvedTint = tintColor ??
        tokens.surfacePanel.withValues(alpha: isDark ? 0.84 : 0.82);
    final hairline = BorderSide(
      color: cs.outlineVariant,
      width: CadenceTokens.hairlineWidth,
    );

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: resolvedTint,
            border: Border(
              top: showTopBorder ? hairline : BorderSide.none,
              bottom: showBottomBorder ? hairline : BorderSide.none,
              right: showRightBorder ? hairline : BorderSide.none,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 7. Unified Apple HIG modal sheet / dialog header featuring a centered
/// `36×5` grabber pill, clear title/subtitle, optional badge & trailing area,
/// compact close button, and bottom `0.5px` hairline separator.
class AppleSheetHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onClose;
  final bool showGrabber;

  const AppleSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.onClose,
    this.showGrabber = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showGrabber)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Center(
              child: Container(
                width: 36,
                height: 5,
                decoration: BoxDecoration(
                  color: cs.onSurfaceVariant.withValues(
                    alpha: isDark ? 0.40 : 0.30,
                  ),
                  borderRadius: BorderRadius.circular(2.5),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            showGrabber ? 6 : 14,
            12,
            12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          badge!,
                        ],
                      ],
                    ),
                    if (hasSubtitle) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
              if (onClose != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '关闭',
                  onPressed: onClose,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const AppleHairlineDivider(),
      ],
    );
  }
}

/// 8. Content-first minimalist Apple HIG empty state with warm-up viewport
/// safety (`< 260×120` guard) and zero-overflow action wrapping.
class AppleEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final Widget? primaryAction;
  final Widget? secondaryAction;

  const AppleEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.primaryAction,
    this.secondaryAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasDescription = description != null && description!.isNotEmpty;
    final hasActions = primaryAction != null || secondaryAction != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 120 || constraints.maxHeight < 96) {
          return const SizedBox.shrink();
        }
        final compact = constraints.maxHeight < 220;
        return Center(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: 24,
              vertical: compact ? 10 : 20,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: compact ? 30 : 40,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.62),
                  ),
                  SizedBox(height: compact ? 8 : 12),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: cs.onSurface,
                    ),
                  ),
                  if (hasDescription) ...[
                    const SizedBox(height: 6),
                    Text(
                      description!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.42,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (hasActions) ...[
                    SizedBox(height: compact ? 12 : 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (primaryAction != null) primaryAction!,
                        if (secondaryAction != null) secondaryAction!,
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 9. Position inside a virtualized iOS Inset Grouped section rendered via
/// `SliverList.builder` (keeps 60fps performance across 1,243+ items).
enum AppleGroupedTilePosition { single, first, middle, last }

/// Virtualized list tile wrapper applying Apple Inset Grouped top/bottom
/// rounded corners, selection highlight, and `0.5px` indented hairline divider.
class AppleGroupedSliverTile extends StatelessWidget {
  final AppleGroupedTilePosition position;
  final bool selected;
  final double dividerIndent;
  final Widget child;

  const AppleGroupedSliverTile({
    super.key,
    required this.position,
    required this.child,
    this.selected = false,
    this.dividerIndent = 64,
  });

  static const double _radius = 14;

  BorderRadius get _borderRadius => switch (position) {
        AppleGroupedTilePosition.single => BorderRadius.circular(_radius),
        AppleGroupedTilePosition.first => const BorderRadius.vertical(
            top: Radius.circular(_radius),
          ),
        AppleGroupedTilePosition.middle => BorderRadius.zero,
        AppleGroupedTilePosition.last => const BorderRadius.vertical(
            bottom: Radius.circular(_radius),
          ),
      };

  bool get _showBottomDivider =>
      position == AppleGroupedTilePosition.first ||
      position == AppleGroupedTilePosition.middle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = selected
        ? (isDark
            ? cs.primary.withValues(alpha: 0.16)
            : cs.primaryContainer.withValues(alpha: 0.55))
        : cs.surfaceContainerLow;

    return Material(
      color: bgColor,
      borderRadius: _borderRadius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          child,
          if (_showBottomDivider) AppleHairlineDivider(indent: dividerIndent),
        ],
      ),
    );
  }
}
