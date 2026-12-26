import '../../../theme/material_compat.dart';
import '../../home/widgets/mihon_poster_card.dart';
import '../../plugins/widgets/plugin_network_image.dart';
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

    final url = comic.coverUrl;
    if (url.isEmpty ||
        (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return fallback;
    }

    return Image(
      image: PluginNetworkImage(url, comic.coverHeaders,
          transform: comic.coverTransform),
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => fallback,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return fallback;
      },
    );
  }
}

/// Apple Books-inspired clean 2:3 comic bookshelf card built on [MihonPosterCard]:
/// - `12px` radius with subtle `0.5px` inner hairline on Light & OLED Dark
/// - Restrained top-left Apple Blue unread badge (`unreadCount > 0` only; hidden at 0)
/// - Optional subtle `漫画` type micro-badge in mixed "全部" view
/// - Soft multi-stop bottom gradient scrim for clean 2-line title, zero external clutter
/// - Desktop hover lift + quick-resume & co-read micro buttons
class ComicCoverCard extends StatelessWidget {
  final ComicShelfEntry comic;
  final VoidCallback onOpenDetail;
  final VoidCallback? onQuickResume;
  final VoidCallback? onCoRead;
  final bool showDesktopQuickResume;
  final bool showTypeBadge;

  const ComicCoverCard({
    super.key,
    required this.comic,
    required this.onOpenDetail,
    this.onQuickResume,
    this.onCoRead,
    this.showDesktopQuickResume = true,
    this.showTypeBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final unread = comic.unreadCount;
    return MihonPosterCard(
      key: ValueKey('comic_shelf_card_${comic.mediaId}'),
      artwork: ComicCoverArtwork(comic: comic),
      title: comic.title,
      onTap: onOpenDetail,
      topLeftBadge: unread > 0 ? '$unread' : null,
      topLeftBadgeKey:
          unread > 0 ? ValueKey('comic_unread_badge_${comic.mediaId}') : null,
      mediaTypeBadge: showTypeBadge ? '漫画' : null,
      enableDesktopHoverActions: showDesktopQuickResume,
      onQuickAction: onQuickResume,
      quickActionKey: ValueKey('comic_quick_resume_${comic.mediaId}'),
      quickActionTooltip: comic.hasProgress ? '继续阅读' : '开始阅读',
      onCoWatch: onCoRead,
      coWatchTooltip: '一起看',
    );
  }
}
