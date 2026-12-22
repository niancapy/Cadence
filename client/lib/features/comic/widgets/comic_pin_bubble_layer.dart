import 'dart:math' as math;

import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../comic_ui_models.dart';

/// Renders pinned storyboard bubbles over a single comic page's bounding box.
///
/// Owner-decided default:
/// - Bubbles default to **semi-transparent expanded** state; tapping collapses
///   a bubble into a minimal dot (tapping again re-expands it).
/// - Raw `[0.0, 1.0]` normalized coordinates (`normX`, `normY`) are NEVER
///   mutated; edge-flip alignment is computed purely in the render layer so
///   extreme corners such as `(0.01, 0.99)` never clip outside the viewport.
class ComicPinBubbleLayer extends StatefulWidget {
  final List<ComicPinBubble> bubbles;
  final Set<String>? initiallyCollapsedIds;

  const ComicPinBubbleLayer({
    super.key,
    required this.bubbles,
    this.initiallyCollapsedIds,
  });

  @override
  State<ComicPinBubbleLayer> createState() => _ComicPinBubbleLayerState();
}

class _ComicPinBubbleLayerState extends State<ComicPinBubbleLayer> {
  final Set<String> _collapsedIds = {};

  @override
  void initState() {
    super.initState();
    if (widget.initiallyCollapsedIds != null) {
      _collapsedIds.addAll(widget.initiallyCollapsedIds!);
    }
  }

  void _toggleBubble(String id) {
    setState(() {
      if (!_collapsedIds.remove(id)) {
        _collapsedIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.bubbles.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) return const SizedBox.shrink();

        const edgeMargin = 8.0;
        const dotSize = 18.0;
        final maxCardWidth = math.max(96.0, math.min(196.0, width - edgeMargin * 2));

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final bubble in widget.bubbles)
              _buildPositionedBubble(
                context: context,
                bubble: bubble,
                width: width,
                height: height,
                edgeMargin: edgeMargin,
                dotSize: dotSize,
                maxCardWidth: maxCardWidth,
              ),
          ],
        );
      },
    );
  }

  Widget _buildPositionedBubble({
    required BuildContext context,
    required ComicPinBubble bubble,
    required double width,
    required double height,
    required double edgeMargin,
    required double dotSize,
    required double maxCardWidth,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = CadenceTypography.memberColorFor(bubble.colorHex);
    final isCollapsed = _collapsedIds.contains(bubble.id);

    // Keep raw normX/normY untouched on the model; map to local pixel anchor.
    final ax = bubble.normX.clamp(0.0, 1.0) * width;
    final ay = bubble.normY.clamp(0.0, 1.0) * height;

    if (isCollapsed) {
      final dotLeft = (ax - dotSize / 2)
          .clamp(edgeMargin, math.max(edgeMargin, width - dotSize - edgeMargin))
          .toDouble();
      final dotTop = (ay - dotSize / 2)
          .clamp(edgeMargin, math.max(edgeMargin, height - dotSize - edgeMargin))
          .toDouble();
      return Positioned(
        left: dotLeft,
        top: dotTop,
        child: Tooltip(
          message: '${bubble.senderName}：${bubble.text}',
          child: GestureDetector(
            key: ValueKey('comic_bubble_dot_${bubble.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleBubble(bubble.id),
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.92),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.92),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.24),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Flip horizontally when anchored on the right half; flip vertically upward
    // when anchored on the lower half so extreme corners like (0.01, 0.99) or
    // (0.99, 0.01) stay strictly inside [edgeMargin, width/height - edgeMargin].
    final flipLeft = ax > width * 0.55;
    final flipUp = ay > height * 0.55;

    final double? left = flipLeft
        ? null
        : ax.clamp(
            edgeMargin,
            math.max(edgeMargin, width - maxCardWidth - edgeMargin),
          );
    final double? right = flipLeft
        ? (width - ax).clamp(
            edgeMargin,
            math.max(edgeMargin, width - maxCardWidth - edgeMargin),
          )
        : null;
    final double? top = flipUp
        ? null
        : ay.clamp(edgeMargin, math.max(edgeMargin, height - 64.0));
    final double? bottom = flipUp
        ? (height - ay).clamp(edgeMargin, math.max(edgeMargin, height - 64.0))
        : null;

    final surfaceColor = isDark
        ? const Color(0xD9171A21) // semi-transparent frosted dark
        : const Color(0xDBFFFFFF); // semi-transparent frosted light

    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: GestureDetector(
        key: ValueKey('comic_bubble_card_${bubble.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleBubble(bubble.id),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxCardWidth,
            maxHeight: math.max(64.0, height - edgeMargin * 2),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: accent.withValues(alpha: 0.45),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        bubble.senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  bubble.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    height: 1.32,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Edge-safe inline composer dialog/sheet for pinning a bubble at `[normX, normY]`.
class ComicPinComposerCard extends StatefulWidget {
  final int pageIndex;
  final double normX;
  final double normY;
  final FocusNode focusNode;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;

  const ComicPinComposerCard({
    super.key,
    required this.pageIndex,
    required this.normX,
    required this.normY,
    required this.focusNode,
    required this.onSubmit,
    required this.onCancel,
  });

  @override
  State<ComicPinComposerCard> createState() => _ComicPinComposerCardState();
}

class _ComicPinComposerCardState extends State<ComicPinComposerCard> {
  final TextEditingController _ctrl = TextEditingController();
  static const List<String> _quickReplies = ['这格好棒', '哈哈哈哈', '注意细节'];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _send([String? overrideText]) {
    final text = (overrideText ?? _ctrl.text).trim();
    if (text.isEmpty) return;
    widget.onSubmit(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + extraBottom),
        child: Material(
          key: const ValueKey('comic_pin_composer_card'),
          color: colorScheme.surfaceContainerLow,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '在第 ${widget.pageIndex + 1} 页贴分镜气泡',
                      style: theme.textTheme.titleSmall,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '取消',
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      onPressed: widget.onCancel,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final phrase in _quickReplies)
                      ActionChip(
                        label: Text(phrase),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _send(phrase),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('comic_pin_input'),
                        controller: _ctrl,
                        focusNode: widget.focusNode,
                        maxLength: 60,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(
                          hintText: '写一句吐槽或想法…',
                          counterText: '',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const ValueKey('comic_pin_submit_btn'),
                      onPressed: () => _send(),
                      child: const Text('发送'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
