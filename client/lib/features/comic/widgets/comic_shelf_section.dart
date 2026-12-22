import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../comic_hub_controller.dart';
import '../comic_ui_models.dart';
import 'comic_cover_art.dart';

/// Unified Discovery comic bookshelf view:
/// - Clean Continue Reading strip (hidden automatically when empty)
/// - Mihon-inspired 2:3 bookshelf cover grid (5 cols wide desktop / 3 cols mobile)
/// - Inline search results & empty bookshelf state
class ComicShelfSection extends StatelessWidget {
  final ComicHubController controller;
  final String searchQuery;
  final ValueChanged<ComicShelfEntry> onOpenDetail;
  final ValueChanged<ComicShelfEntry> onQuickResume;
  final VoidCallback onClearSearch;
  final VoidCallback? onOpenSourcesTab;

  const ComicShelfSection({
    super.key,
    required this.controller,
    required this.searchQuery,
    required this.onOpenDetail,
    required this.onQuickResume,
    required this.onClearSearch,
    this.onOpenSourcesTab,
  });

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
    final shelf = controller.shelfComics;

    final suggestions = controller.allComics
        .where((book) => !book.isFavorited && !book.hasProgress)
        .toList();
    if (controller.libraryError != null) return Text(controller.libraryError!);
    if (shelf.isEmpty && continueItems.isEmpty && suggestions.isEmpty) {
      return Center(
        child: Container(
          key: const ValueKey('comic_empty_shelf_state'),
          constraints: const BoxConstraints(maxWidth: 420),
          margin: const EdgeInsets.symmetric(vertical: 40),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outlineVariant),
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
                '去发现喜欢的漫画，或前往片源添加漫画订阅',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              if (onOpenSourcesTab != null) ...[
                const SizedBox(height: 18),
                OutlinedButton(
                  onPressed: onOpenSourcesTab,
                  child: const Text('管理漫画来源'),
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
              Text('继续阅读', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '${continueItems.length} 部在读',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildContinueStrip(context, continueItems),
          const SizedBox(height: 30),
        ],
        if (shelf.isNotEmpty) ...[
          Row(
            children: [
              Text('我的书架', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '共 ${shelf.length} 部',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildCoverGrid(context, shelf),
        ],
        if (suggestions.isNotEmpty) ...[
          Text('发现漫画', style: theme.textTheme.titleMedium),
          const SizedBox(height: 14),
          _buildCoverGrid(context, suggestions),
        ],
      ],
    );
  }

  Widget _buildContinueStrip(
    BuildContext context,
    List<ComicShelfEntry> items,
  ) {
    return LayoutBuilder(
      key: const ValueKey('comic_continue_reading_section'),
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 640;
        if (isWide) {
          final visible = items.take(2).toList();
          const gap = 14.0;
          final cardWidth = (constraints.maxWidth - gap) / 2;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final comic in visible)
                SizedBox(
                  width: cardWidth,
                  child: _ContinueComicCard(
                    comic: comic,
                    onTap: () => onQuickResume(comic),
                  ),
                ),
            ],
          );
        }
        return SizedBox(
          height: 102,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              return SizedBox(
                width: 268,
                child: _ContinueComicCard(
                  comic: items[index],
                  onTap: () => onQuickResume(items[index]),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildCoverGrid(BuildContext context, List<ComicShelfEntry> comics) {
    return LayoutBuilder(
      key: const ValueKey('comic_bookshelf_grid'),
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isDesktop = width >= 820;
        final columns = width >= 920
            ? 5
            : width >= 680
                ? 4
                : 3;
        final gap = isDesktop ? 18.0 : 10.0;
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
                  onOpenDetail: () => onOpenDetail(comic),
                  onQuickResume: () => onQuickResume(comic),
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
    final hits = controller.resultsForQuery(query);

    return Column(
      key: const ValueKey('comic_search_results_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '搜索漫画「$query」(${hits.length})',
                style: theme.textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onClearSearch,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text('清除'),
            ),
          ],
        ),
        if (controller.searchError != null) ...[
          const SizedBox(height: 10),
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
        const SizedBox(height: 14),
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
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 32,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text('未找到与「$query」相关的漫画', style: theme.textTheme.titleSmall),
                if (onOpenSourcesTab != null) ...[
                  const SizedBox(height: 14),
                  OutlinedButton(
                    onPressed: onOpenSourcesTab,
                    child: const Text('前往片源管理'),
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

class _ContinueComicCard extends StatelessWidget {
  final ComicShelfEntry comic;
  final VoidCallback onTap;

  const _ContinueComicCard({
    required this.comic,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final chapterTitle = comic.resumeChapter?.title ?? '继续阅读';
    final pageText = comic.lastPageTotal > 0
        ? '第 ${comic.lastPageIndex + 1}/${comic.lastPageTotal} 页'
        : '第 ${comic.lastPageIndex + 1} 页';

    return CadenceHoverSurface(
      key: ValueKey('comic_continue_card_${comic.mediaId}'),
      onTap: onTap,
      borderRadius: 16,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 50,
                height: 74,
                child: ComicCoverArtwork(comic: comic, showMonogram: false),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.title,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$chapterTitle · $pageText',
                    style: CadenceTypography.tabular(
                      theme.textTheme.bodySmall ?? const TextStyle(),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: comic.resumeProgressFraction,
                            minHeight: 3,
                            backgroundColor: colorScheme.surfaceContainerHigh,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        comic.defaultMode.label,
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
