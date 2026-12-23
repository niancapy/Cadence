import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/mihon_poster_card.dart';
import '../../home/widgets/solo_hero_section.dart' show DiscoverySortOrder;
import '../comic_hub_controller.dart';
import '../comic_ui_models.dart';
import 'comic_cover_art.dart';

/// Unified Discovery comic bookshelf view (Mihon-grade content wall):
/// - Compact horizontal Continue Reading strip (hidden automatically when empty)
/// - Responsive 2:3 bookshelf cover grid (3 cols mobile portrait / 5 cols landscape / 4–7 cols desktop)
/// - Inline search results & clean borderless empty state
class ComicShelfSection extends StatelessWidget {
  final ComicHubController controller;
  final String searchQuery;
  final DiscoverySortOrder sortOrder;
  final CadenceGridDensity gridDensity;
  final bool showTypeBadge;
  final ValueChanged<ComicShelfEntry> onOpenDetail;
  final ValueChanged<ComicShelfEntry> onQuickResume;
  final ValueChanged<ComicShelfEntry>? onCoRead;
  final VoidCallback onClearSearch;
  final VoidCallback? onOpenSourcesTab;

  const ComicShelfSection({
    super.key,
    required this.controller,
    required this.searchQuery,
    this.sortOrder = DiscoverySortOrder.recent,
    this.gridDensity = CadenceGridDensity.comfortable,
    this.showTypeBadge = false,
    required this.onOpenDetail,
    required this.onQuickResume,
    this.onCoRead,
    required this.onClearSearch,
    this.onOpenSourcesTab,
  });

  List<ComicShelfEntry> _sortComics(List<ComicShelfEntry> source) {
    final list = List<ComicShelfEntry>.from(source);
    int latestUpdate(ComicShelfEntry comic) {
      var maxMs = 0;
      for (final ch in comic.chapters) {
        final ms = ch.updatedAtMs ?? 0;
        if (ms > maxMs) maxMs = ms;
      }
      return maxMs;
    }

    switch (sortOrder) {
      case DiscoverySortOrder.recent:
        list.sort((a, b) {
          if (a.lastReadAtMs != b.lastReadAtMs) {
            return b.lastReadAtMs.compareTo(a.lastReadAtMs);
          }
          if (a.hasProgress != b.hasProgress) {
            return a.hasProgress ? -1 : 1;
          }
          return 0;
        });
      case DiscoverySortOrder.title:
        list.sort((a, b) => a.title.compareTo(b.title));
      case DiscoverySortOrder.updated:
        list.sort((a, b) {
          final cmp = latestUpdate(b).compareTo(latestUpdate(a));
          if (cmp != 0) return cmp;
          return a.title.compareTo(b.title);
        });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final query = searchQuery.trim();
        if (query.isNotEmpty) {
          return _buildSearchResults(context, query);
        }
        return _buildShelfView(context);
      },
    );
  }

  Widget _buildShelfView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final continueItems = controller.continueReadingComics;
    final shelf = _sortComics(controller.shelfComics);
    final suggestions = _sortComics(
      controller.allComics
          .where((book) => !book.isFavorited && !book.hasProgress)
          .toList(),
    );
    if (controller.libraryError != null) return Text(controller.libraryError!);
    if (shelf.isEmpty && continueItems.isEmpty && suggestions.isEmpty) {
      return Center(
        child: Container(
          key: const ValueKey('comic_empty_shelf_state'),
          constraints: const BoxConstraints(maxWidth: 400),
          margin: const EdgeInsets.symmetric(vertical: 40),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.auto_stories_outlined,
                  size: 26,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 14),
              Text('书架还是空的', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '去发现喜欢的漫画，或前往扩展添加漫画订阅',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              if (onOpenSourcesTab != null) ...[
                const SizedBox(height: 18),
                FilledButton.tonal(
                  onPressed: onOpenSourcesTab,
                  child: const Text('管理扩展'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('comic_shelf_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (continueItems.isNotEmpty) ...[
          Row(
            children: [
              Text('继续阅读', style: theme.textTheme.titleSmall),
              const Spacer(),
              Text(
                '${continueItems.length} 部在读',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelSmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildContinueStrip(context, continueItems),
          const SizedBox(height: 22),
        ],
        if (shelf.isNotEmpty) ...[
          Row(
            children: [
              Text('我的书架', style: theme.textTheme.titleSmall),
              const Spacer(),
              Text(
                '共 ${shelf.length} 部',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelSmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildCoverGrid(context, shelf),
        ],
        if (suggestions.isNotEmpty) ...[
          if (shelf.isNotEmpty) const SizedBox(height: 22),
          Text('发现漫画', style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          _buildCoverGrid(context, suggestions),
        ],
      ],
    );
  }

  Widget _buildContinueStrip(
    BuildContext context,
    List<ComicShelfEntry> items,
  ) {
    return SizedBox(
      key: const ValueKey('comic_continue_reading_section'),
      height: 78,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final comic = items[index];
          final chapterTitle = comic.resumeChapter?.title ?? '继续阅读';
          final pageText = comic.lastPageTotal > 0
              ? '${comic.lastPageIndex + 1}/${comic.lastPageTotal} 页'
              : '第 ${comic.lastPageIndex + 1} 页';
          return SizedBox(
            width: 248,
            child: MihonContinueCard(
              key: ValueKey('comic_continue_card_${comic.mediaId}'),
              thumbnail: ComicCoverArtwork(comic: comic, showMonogram: false),
              title: comic.title,
              subtitle: '$chapterTitle · $pageText',
              progress: comic.resumeProgressFraction,
              onTap: () => onQuickResume(comic),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCoverGrid(BuildContext context, List<ComicShelfEntry> comics) {
    return LayoutBuilder(
      key: const ValueKey('comic_bookshelf_grid'),
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isDesktop = width >= 820;
        final columns = mihonGridColumnCount(width, density: gridDensity);
        final gap = isDesktop ? 16.0 : 10.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final comic in comics)
              SizedBox(
                width: cardWidth,
                child: ComicCoverCard(
                  comic: comic,
                  showDesktopQuickResume: isDesktop,
                  showTypeBadge: showTypeBadge,
                  onOpenDetail: () => onOpenDetail(comic),
                  onQuickResume: () => onQuickResume(comic),
                  onCoRead: onCoRead == null ? null : () => onCoRead!(comic),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSearchResults(BuildContext context, String query) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hits = _sortComics(controller.resultsForQuery(query));

    return Column(
      key: const ValueKey('comic_search_results_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '搜索漫画「$query」(${hits.length})',
                style: theme.textTheme.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onClearSearch,
              style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
              child: const Text('清除'),
            ),
          ],
        ),
        if (controller.searchError != null) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    controller.searchError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => controller.search(query),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (controller.isSearching && hits.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (hits.isEmpty)
          Container(
            key: const ValueKey('comic_empty_search_state'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 30,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text('未找到与「$query」相关的漫画', style: theme.textTheme.titleSmall),
                if (onOpenSourcesTab != null) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonal(
                    onPressed: onOpenSourcesTab,
                    child: const Text('前往扩展管理'),
                  ),
                ],
              ],
            ),
          )
        else
          _buildCoverGrid(context, hits),
      ],
    );
  }
}
