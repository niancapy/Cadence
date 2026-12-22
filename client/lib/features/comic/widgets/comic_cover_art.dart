import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../comic_ui_models.dart';

/// Restrained gallery-grade low-saturation palettes for offline comic covers.
const List<(Color, Color, Color, IconData)> _kComicCoverPalettes = [
  (
    Color(0xFF22304A),
    Color(0xFF3E567C),
    Color(0xFFD6E2F5),
    Icons.schedule_outlined,
  ),
  (
    Color(0xFF1F3842),
    Color(0xFF3C6470),
    Color(0xFFD1EAEF),
    Icons.water_outlined,
  ),
  (
    Color(0xFF283A3B),
    Color(0xFF4B6D6D),
    Color(0xFFD6ECE8),
    Icons.mail_outline_rounded,
  ),
  (
    Color(0xFF382C26),
    Color(0xFF634E42),
    Color(0xFFF0E4D8),
    Icons.storefront_outlined,
  ),
  (
    Color(0xFF25243A),
    Color(0xFF47456B),
    Color(0xFFE0DFF5),
    Icons.public_outlined,
  ),
  (
    Color(0xFF3A2730),
    Color(0xFF674754),
    Color(0xFFF3DFE6),
    Icons.auto_stories_outlined,
  ),
];

(Color, Color, Color, IconData) comicCoverPaletteFor(int seed) {
  return _kComicCoverPalettes[seed.abs() % _kComicCoverPalettes.length];
}

/// Renders either the remote cover image (with graceful offline fallback) or a
/// restrained editorial gradient cover with clean minimalist typography accent.
class ComicCoverArtwork extends StatelessWidget {
  final ComicShelfEntry comic;
  final bool showMonogram;

  const ComicCoverArtwork({
    super.key,
    required this.comic,
    this.showMonogram = true,
  });

  @override
  Widget build(BuildContext context) {
    final (start, end, ink, icon) = comicCoverPaletteFor(comic.coverSeed);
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
            right: -18,
            top: -18,
            child: Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ink.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            left: -14,
            bottom: 24,
            child: Container(
              width: 64,
              height: 64,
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
                color: ink.withValues(alpha: 0.42),
              ),
            ),
        ],
      ),
    );

    final url = comic.coverUrl.trim();
    if (url.isEmpty ||
        (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return fallback;
    }

    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => fallback,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return fallback;
      },
    );
  }
}

/// Mihon-inspired clean 2:3 comic bookshelf card:
/// - `12px` radius + `1px` `outlineVariant` border
/// - Restrained top-left unread badge (`unreadCount > 0` only; hidden at 0)
/// - Soft bottom gradient scrim for clean 2-line title, zero external clutter
/// - Desktop hover lift + quick-resume icon button
class ComicCoverCard extends StatefulWidget {
  final ComicShelfEntry comic;
  final VoidCallback onOpenDetail;
  final VoidCallback? onQuickResume;
  final bool showDesktopQuickResume;

  const ComicCoverCard({
    super.key,
    required this.comic,
    required this.onOpenDetail,
    this.onQuickResume,
    this.showDesktopQuickResume = true,
  });

  @override
  State<ComicCoverCard> createState() => _ComicCoverCardState();
}

class _ComicCoverCardState extends State<ComicCoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final unread = widget.comic.unreadCount;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: CadenceHoverSurface(
        key: ValueKey('comic_shelf_card_${widget.comic.mediaId}'),
        onTap: widget.onOpenDetail,
        borderRadius: 12,
        backgroundColor: colorScheme.surfaceContainer,
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ComicCoverArtwork(comic: widget.comic),
              if (unread > 0)
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    key: ValueKey('comic_unread_badge_${widget.comic.mediaId}'),
                    height: 20,
                    constraints: const BoxConstraints(minWidth: 22),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(6),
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
                      '$unread',
                      style: CadenceTypography.tabular(
                        TextStyle(
                          color: colorScheme.onPrimary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                          fontFamilyFallback: CadenceTypography.fontFallback,
                        ),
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
                    padding: const EdgeInsets.fromLTRB(10, 28, 10, 10),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        stops: [0.0, 0.58, 1.0],
                        colors: [
                          Color(0xD60C0E13),
                          Color(0x700C0E13),
                          Color(0x000C0E13),
                        ],
                      ),
                    ),
                    child: Text(
                      widget.comic.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFF6F7FA),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.26,
                        fontFamilyFallback: CadenceTypography.fontFallback,
                        shadows: [
                          Shadow(
                            color: Color(0x59000000),
                            blurRadius: 3,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.showDesktopQuickResume && widget.onQuickResume != null)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: CadenceTokens.modeTransitionCurve,
                    child: IgnorePointer(
                      ignoring: !_hovered,
                      child: Tooltip(
                        message: widget.comic.hasProgress ? '继续阅读' : '开始阅读',
                        child: Material(
                          color: colorScheme.primary,
                          shape: const CircleBorder(),
                          elevation: 2,
                          child: InkWell(
                            key: ValueKey(
                              'comic_quick_resume_${widget.comic.mediaId}',
                            ),
                            customBorder: const CircleBorder(),
                            onTap: widget.onQuickResume,
                            child: SizedBox(
                              width: 30,
                              height: 30,
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: colorScheme.onPrimary,
                              ),
                            ),
                          ),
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
