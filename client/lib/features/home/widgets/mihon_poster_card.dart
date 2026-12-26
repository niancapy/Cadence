import '../../../core/plugin/plugin_image_transform.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/widgets/plugin_network_image.dart';

const _mobileGridGap = 10.0;

/// Computes Mihon-style responsive poster grid column count:
/// - Mobile portrait (`< 520dp`): 3 columns (comfortable), 4 (compact), 2 (spacious)
/// - Compact tablet / narrow landscape (`520..739dp`): 4 columns
/// - Mobile landscape / tablet (`740..899dp`): 5 columns
/// - Desktop wide (`>= 900dp`): adaptive 4–7 columns (shifted ±1 by [density])
int mihonGridColumnCount(
  double availableWidth, {
  CadenceGridDensity density = CadenceGridDensity.comfortable,
}) {
  final int base;
  if (availableWidth < 520) {
    base = 3;
  } else if (availableWidth < 740) {
    base = 4;
  } else if (availableWidth < 900) {
    base = 5;
  } else {
    base = (availableWidth / 172).floor().clamp(4, 7);
  }
  final columns = switch (density) {
    CadenceGridDensity.compact =>
      (base + 1).clamp(availableWidth < 520 ? 3 : 4, 8),
    CadenceGridDensity.comfortable => base,
    CadenceGridDensity.spacious =>
      (base - 1).clamp(2, availableWidth >= 900 ? 6 : 4),
  };
  return availableWidth <= _mobileGridGap * (columns - 1) ? 1 : columns;
}

({bool isDesktop, double gap, double cardWidth}) mihonGridLayout(
  double width, {
  required CadenceGridDensity density,
}) {
  final isDesktop = width >= 820;
  final gap = isDesktop ? 16.0 : _mobileGridGap;
  final columns = mihonGridColumnCount(width, density: density);
  final usableWidth = (width - gap * (columns - 1)).clamp(0.0, double.infinity);
  return (isDesktop: isDesktop, gap: gap, cardWidth: usableWidth / columns);
}

/// Curated low-saturation cinema poster palettes matching `ComicCoverArtwork`.
const List<(Color, Color, Color, IconData)> _kVideoPosterPalettes = [
  (
    Color(0xFF212E45),
    Color(0xFF3C537A),
    Color(0xFFDCE6F7),
    Icons.movie_creation_outlined,
  ),
  (
    Color(0xFF1E373F),
    Color(0xFF3A626D),
    Color(0xFFD2ECF2),
    Icons.auto_awesome_outlined,
  ),
  (
    Color(0xFF382734),
    Color(0xFF624457),
    Color(0xFFF2DFE9),
    Icons.local_movies_outlined,
  ),
];

(Color, Color, Color, IconData) videoPosterPaletteFor(
  String _, {
  int fallbackIndex = 0,
}) {
  return _kVideoPosterPalettes[fallbackIndex.abs() % _kVideoPosterPalettes.length];
}

/// Clean 2:3 editorial poster artwork for video items (with optional network
/// cover URL and graceful offline gradient fallback).
class VideoPosterArtwork extends StatelessWidget {
  final String mediaId;
  final String coverUrl;
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;
  final int paletteIndex;
  final bool showMonogram;

  const VideoPosterArtwork({
    super.key,
    required this.mediaId,
    this.coverUrl = '',
    this.coverHeaders = const {},
    this.coverTransform,
    this.paletteIndex = 0,
    this.showMonogram = true,
  });

  @override
  Widget build(BuildContext context) {
    final (start, end, ink, icon) = videoPosterPaletteFor(
      mediaId,
      fallbackIndex: paletteIndex,
    );
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [start, end],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -20,
            top: -20,
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ink.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            left: -16,
            bottom: 28,
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ink.withValues(alpha: 0.06),
              ),
            ),
          ),
          if (showMonogram)
            Center(
              child: Icon(
                icon,
                size: 32,
                color: ink.withValues(alpha: 0.44),
              ),
            ),
        ],
      ),
    );

    final url = coverUrl;
    if (url.isEmpty ||
        (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return fallback;
    }

    return Image(
      image: PluginNetworkImage(url, coverHeaders, transform: coverTransform),
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => fallback,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return fallback;
      },
    );
  }
}

/// Signature Apple TV / Apple Books 2:3 poster card shared across Video & Comic:
/// - Clean `12px` rounded 2:3 poster with subtle `0.5px` inner hairline for
///   crisp separation on both Light (`#F2F2F7`) and OLED Dark (`#000000`)
/// - Top-left restrained unread/episode badge with tabular figures
/// - Optional top-right micro type badge (`影视` / `漫画`) ONLY in mixed "全部" view
/// - Soft multi-stop dark bottom scrim carrying crisp 2-line title
/// - Desktop hover: subtle lift + translucent quick-action micro buttons
class MihonPosterCard extends StatefulWidget {
  final Widget artwork;
  final String title;
  final VoidCallback onTap;
  final String? topLeftBadge;
  final Key? topLeftBadgeKey;
  final bool topLeftBadgeTonal;
  final String? mediaTypeBadge;
  final bool enableDesktopHoverActions;
  final VoidCallback? onQuickAction;
  final Key? quickActionKey;
  final String quickActionTooltip;
  final VoidCallback? onCoWatch;
  final String coWatchTooltip;

  const MihonPosterCard({
    super.key,
    required this.artwork,
    required this.title,
    required this.onTap,
    this.topLeftBadge,
    this.topLeftBadgeKey,
    this.topLeftBadgeTonal = false,
    this.mediaTypeBadge,
    this.enableDesktopHoverActions = true,
    this.onQuickAction,
    this.quickActionKey,
    this.quickActionTooltip = '继续',
    this.onCoWatch,
    this.coWatchTooltip = '一起看',
  });

  @override
  State<MihonPosterCard> createState() => _MihonPosterCardState();
}

class _MihonPosterCardState extends State<MihonPosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasHoverActions = widget.enableDesktopHoverActions &&
        (widget.onQuickAction != null || widget.onCoWatch != null);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: CadenceHoverSurface(
        onTap: widget.onTap,
        borderRadius: 12,
        backgroundColor: colorScheme.surfaceContainer,
        hoverBackgroundColor: colorScheme.surfaceContainer,
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.artwork,
              if (widget.topLeftBadge != null &&
                  widget.topLeftBadge!.isNotEmpty)
                Positioned(
                  top: 7,
                  left: 7,
                  child: Container(
                    key: widget.topLeftBadgeKey,
                    height: 20,
                    constraints: const BoxConstraints(minWidth: 22),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: widget.topLeftBadgeTonal
                          ? const Color(0xBF161618)
                          : colorScheme.primary,
                      borderRadius: BorderRadius.circular(6),
                      border: widget.topLeftBadgeTonal
                          ? Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                              width: CadenceTokens.hairlineWidth,
                            )
                          : null,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      widget.topLeftBadge!,
                      style: CadenceTypography.tabular(
                        TextStyle(
                          color: widget.topLeftBadgeTonal
                              ? const Color(0xFFF5F5F7)
                              : colorScheme.onPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                          fontFamilyFallback: CadenceTypography.fontFallback,
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.mediaTypeBadge != null &&
                  widget.mediaTypeBadge!.isNotEmpty)
                Positioned(
                  top: 7,
                  right: 7,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xAD161618),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                        width: CadenceTokens.hairlineWidth,
                      ),
                    ),
                    child: Text(
                      widget.mediaTypeBadge!,
                      style: const TextStyle(
                        color: Color(0xF0F5F5F7),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        fontFamilyFallback: CadenceTypography.fontFallback,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(9, 32, 9, 9),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        stops: [0.0, 0.36, 0.72, 1.0],
                        colors: [
                          Color(0xE008090C),
                          Color(0xA608090C),
                          Color(0x3808090C),
                          Color(0x0008090C),
                        ],
                      ),
                    ),
                    child: Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                        height: 1.24,
                        fontFamilyFallback: CadenceTypography.fontFallback,
                        shadows: [
                          Shadow(
                            color: Color(0x7A000000),
                            blurRadius: 6,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (hasHoverActions)
                Positioned(
                  right: 7,
                  bottom: 7,
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    curve: CadenceTokens.modeTransitionCurve,
                    child: IgnorePointer(
                      ignoring: !_hovered,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.onCoWatch != null) ...[
                            _HoverMicroAction(
                              icon: Icons.people_outline_rounded,
                              tooltip: widget.coWatchTooltip,
                              background: const Color(0xD41C1C1E),
                              foreground: Colors.white,
                              onTap: widget.onCoWatch!,
                            ),
                            const SizedBox(width: 5),
                          ],
                          if (widget.onQuickAction != null)
                            _HoverMicroAction(
                              buttonKey: widget.quickActionKey,
                              icon: Icons.play_arrow_rounded,
                              tooltip: widget.quickActionTooltip,
                              background: colorScheme.primary,
                              foreground: colorScheme.onPrimary,
                              onTap: widget.onQuickAction!,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.black.withValues(alpha: 0.07),
                        width: CadenceTokens.hairlineWidth,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HoverMicroAction extends StatelessWidget {
  final Key? buttonKey;
  final IconData icon;
  final String tooltip;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  const _HoverMicroAction({
    this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          key: buttonKey,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 17, color: foreground),
          ),
        ),
      ),
    );
  }
}

/// Compact Mihon-style horizontal "Continue Watching / Continue Reading" card.
/// Keeps height slim (~76dp) so 80%+ of the viewport belongs to the poster wall.
class MihonContinueCard extends StatelessWidget {
  final Widget thumbnail;
  final String title;
  final String subtitle;
  final double progress;
  final String? badgeLabel;
  final VoidCallback onTap;

  const MihonContinueCard({
    super.key,
    required this.thumbnail,
    required this.title,
    required this.subtitle,
    required this.progress,
    this.badgeLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return CadenceHoverSurface(
      onTap: onTap,
      borderRadius: 14,
      showBorder: true,
      borderColor: colorScheme.outlineVariant.withValues(
        alpha: isDark ? 0.45 : 0.50,
      ),
      backgroundColor: colorScheme.surfaceContainerLow,
      hoverBackgroundColor: isDark
          ? colorScheme.surfaceContainer
          : colorScheme.surfaceContainerLowest,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 8),
            child: Row(
              children: [
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 40,
                        height: 56,
                        child: thumbnail,
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.10)
                                  : Colors.black.withValues(alpha: 0.08),
                              width: CadenceTokens.hairlineWidth,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.15,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (badgeLabel != null && badgeLabel!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badgeLabel!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: CadenceTypography.tabular(
                          (theme.textTheme.bodySmall ?? const TextStyle())
                              .copyWith(
                            fontSize: 12.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.play_circle_filled_rounded,
                  size: 24,
                  color: colorScheme.primary,
                ),
              ],
            ),
          ),
          LinearProgressIndicator(
            value: progress.clamp(0.04, 1.0),
            minHeight: 2.5,
            backgroundColor: colorScheme.surfaceContainer,
            valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
          ),
        ],
      ),
    );
  }
}
