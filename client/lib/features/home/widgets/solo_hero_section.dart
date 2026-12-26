import '../../../core/plugin/plugin_image_transform.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';
import '../../plugins/widgets/extension_meta_badges.dart';
import '../solo_history_controller.dart';
import 'mihon_poster_card.dart';
import 'plugin_hub_sheet.dart';

/// Sort options shared across the unified Discovery wall.
enum DiscoverySortOrder {
  recent,
  title,
  updated;

  String get label => switch (this) {
        DiscoverySortOrder.recent => '最近阅读 / 观看',
        DiscoverySortOrder.title => '标题',
        DiscoverySortOrder.updated => '最近更新',
      };
}

class LocalCatalogItem {
  final SharedMediaDescriptor descriptor;
  final String sourceLabel;
  final String subtitle;
  final String year;
  final String status;
  final List<String> tags;
  final Duration duration;
  final int updatedAtMs;
  final String coverUrl;
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;
  final List<PlayLine> lines;
  final String sourceLang;
  final bool sourceIsAdult;

  const LocalCatalogItem({
    required this.descriptor,
    required this.sourceLabel,
    required this.subtitle,
    this.year = '',
    this.status = '',
    this.tags = const [],
    required this.duration,
    this.updatedAtMs = 0,
    this.coverUrl = '',
    this.coverHeaders = const {},
    this.coverTransform,
    required this.lines,
    this.sourceLang = '',
    this.sourceIsAdult = false,
  });

  int get totalEpisodeCount =>
      lines.isEmpty ? 1 : lines.first.episodes.length;

  static const List<LocalCatalogItem> builtInCatalog = [];

  static List<PlayLine> linesForMedia(String mediaId) {
    for (final item in builtInCatalog) {
      if (item.descriptor.mediaId == mediaId) return item.lines;
    }
    return const [];
  }

  static Duration? estimatedDurationFor(String mediaId) {
    for (final item in builtInCatalog) {
      if (item.descriptor.mediaId == mediaId) return item.duration;
    }
    return null;
  }
}

/// Mihon-grade Watch discovery section using unified 2:3 posters and compact
/// horizontal Continue Watching strip:
/// - Continue Watching (compact horizontal strip, shown ONLY when history exists)
/// - Unified 2:3 Mihon poster grid (responsive 3–7 columns)
/// - Clean inline search results when searching
class SoloHeroSection extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final List<SoloHistoryEntry> recentHistory;
  final String searchQuery;
  final List<LocalCatalogItem> localCatalog;
  final bool Function(SharedMediaDescriptor)? isSourceEnabled;
  final bool hasAnyEnabledSources;
  final bool externalSearching;
  final List<PluginSearchHit> externalHits;
  final int partialFailureCount;
  final bool showPartialFailureBanner;
  final String? searchError;
  final String? detailError;
  final DiscoverySortOrder sortOrder;
  final CadenceGridDensity gridDensity;
  final bool showTypeBadge;
  final bool showNsfw;
  final bool Function(PluginManifest)? isPluginAdult;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
  final ValueChanged<LocalCatalogItem>? onOpenVideoDetail;
  final ValueChanged<LocalCatalogItem>? onCoWatchVideo;
  final ValueChanged<PluginSearchHit>? onOpenExternalHit;
  final VoidCallback onClearSearch;
  final VoidCallback? onRetrySearch;
  final VoidCallback? onDismissPartialFailure;
  final VoidCallback? onDismissDetailError;
  final VoidCallback? onOpenPluginTab;

  const SoloHeroSection({
    super.key,
    required this.savedSoloMedia,
    this.recentHistory = const [],
    required this.searchQuery,
    this.localCatalog = const [],
    this.isSourceEnabled,
    this.hasAnyEnabledSources = true,
    this.externalSearching = false,
    this.externalHits = const [],
    this.partialFailureCount = 0,
    this.showPartialFailureBanner = false,
    this.searchError,
    this.detailError,
    this.sortOrder = DiscoverySortOrder.recent,
    this.gridDensity = CadenceGridDensity.comfortable,
    this.showTypeBadge = false,
    this.showNsfw = false,
    this.isPluginAdult,
    required this.onPlaySolo,
    this.onOpenVideoDetail,
    this.onCoWatchVideo,
    this.onOpenExternalHit,
    required this.onClearSearch,
    this.onRetrySearch,
    this.onDismissPartialFailure,
    this.onDismissDetailError,
    this.onOpenPluginTab,
  });

  List<LocalCatalogItem> _sortCatalog(List<LocalCatalogItem> source) {
    final list = List<LocalCatalogItem>.from(source);
    final historyTime = <String, int>{};
    for (var i = 0; i < recentHistory.length; i++) {
      final entry = recentHistory[i];
      historyTime.putIfAbsent(
        entry.descriptor.mediaId,
        () => entry.updatedAtMs > 0
            ? entry.updatedAtMs
            : (1000000 - i),
      );
    }
    switch (sortOrder) {
      case DiscoverySortOrder.recent:
        list.sort((a, b) {
          final ta = historyTime[a.descriptor.mediaId] ?? 0;
          final tb = historyTime[b.descriptor.mediaId] ?? 0;
          if (ta != tb) return tb.compareTo(ta);
          return 0;
        });
      case DiscoverySortOrder.title:
        list.sort((a, b) => a.descriptor.title.compareTo(b.descriptor.title));
      case DiscoverySortOrder.updated:
        list.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    }
    return list;
  }

  SharedMediaDescriptor _resumeDescriptorFor(LocalCatalogItem item) {
    for (final entry in recentHistory) {
      final d = entry.descriptor;
      if (d.mediaId == item.descriptor.mediaId &&
          d.pluginId == item.descriptor.pluginId &&
          d.repoUrl == item.descriptor.repoUrl) {
        return d;
      }
    }
    return item.descriptor;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = searchQuery.trim();

    if (query.isNotEmpty) {
      return _buildSearchResults(context, query);
    }

    final hasHistory = recentHistory.isNotEmpty;
    final catalog = _sortCatalog(localCatalog);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasHistory) ...[
          Row(
            children: [
              Text('继续观看', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '${recentHistory.length} 部',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildContinueWatchingStrip(context),
          const SizedBox(height: 22),
        ],
        if (!hasHistory && catalog.isEmpty)
          DiscoveryEmptyCard(onOpenPluginTab: onOpenPluginTab)
        else if (catalog.isNotEmpty)
          _buildCatalogGrid(
            context,
            items: catalog,
            attachPrimaryKey: !hasHistory,
          ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context, String query) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final totalCount = externalHits.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '搜索「$query」($totalCount)',
                style: CadenceTypography.tabular(
                  theme.textTheme.titleMedium ?? const TextStyle(),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onClearSearch,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 44),
              ),
              child: const Text('清除'),
            ),
          ],
        ),
        if (detailError != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('home_detail_error_banner'),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 16,
                  color: colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    detailError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                if (onDismissDetailError != null)
                  IconButton(
                    tooltip: '关闭提示',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: onDismissDetailError,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (showPartialFailureBanner && partialFailureCount > 0) ...[
          const SizedBox(height: 8),
          PartialSearchFailureBanner(
            failedCount: partialFailureCount,
            onRetry: onRetrySearch ?? () {},
            onDismiss: onDismissPartialFailure ?? () {},
          ),
        ],
        const SizedBox(height: 12),
        if (searchError != null)
          Container(
            key: const ValueKey('home_search_error_banner'),
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    searchError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  key: const ValueKey('home_search_retry_btn'),
                  onPressed: onRetrySearch,
                  child: const Text('重试'),
                ),
              ],
            ),
          )
        else if (!hasAnyEnabledSources)
          Padding(
            key: const ValueKey('home_empty_search_state'),
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: AppleEmptyState(
              icon: Icons.extension_off_outlined,
              title: '当前未启用任何扩展',
              description: '前往「扩展」启用内容源后即可搜索影片与剧集',
              primaryAction: onOpenPluginTab != null
                  ? FilledButton(
                      onPressed: onOpenPluginTab,
                      child: const Text('前往扩展开启'),
                    )
                  : null,
            ),
          )
        else if (totalCount == 0 && externalSearching)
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
        else if (totalCount == 0)
          Padding(
            key: const ValueKey('home_empty_search_state'),
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: AppleEmptyState(
              icon: Icons.search_off_rounded,
              title: '媒体库中未找到「$query」',
              description: '试试更换关键词，或前往扩展浏览更多内容源',
              primaryAction: onOpenPluginTab != null
                  ? FilledButton.tonal(
                      onPressed: onOpenPluginTab,
                      child: const Text('前往扩展搜索'),
                    )
                  : null,
            ),
          )
        else ...[
          if (externalHits.isNotEmpty) ...[
            Material(
              key: const ValueKey('home_external_search_results'),
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (int i = 0; i < externalHits.length; i++) ...[
                    if (i > 0) const AppleHairlineDivider(indent: 66),
                    Builder(
                      builder: (context) {
                        final hit = externalHits[i];
                        final isDark = theme.brightness == Brightness.dark;
                        final scopeKey = PluginHubController.pluginKey(
                          hit.plugin.repoUrl,
                          hit.plugin.id,
                        );
                        final metaText = hit.item.remark.isNotEmpty
                            ? '${hit.plugin.name} · ${hit.item.remark}'
                            : hit.plugin.name;
                        return InkWell(
                          key: ValueKey(
                            'home_external_hit_${hit.plugin.id}_${hit.item.mediaId}',
                          ),
                          onTap: onOpenExternalHit != null
                              ? () => onOpenExternalHit!(hit)
                              : onOpenPluginTab,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Stack(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 40,
                                        height: 60,
                                        child: VideoPosterArtwork(
                                          mediaId: hit.item.mediaId,
                                          coverUrl: hit.item.cover,
                                          coverHeaders: hit.item.coverHeaders,
                                          coverTransform:
                                              hit.item.coverTransform,
                                          paletteIndex: i,
                                          showMonogram: false,
                                        ),
                                      ),
                                    ),
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: isDark
                                                  ? Colors.white
                                                      .withValues(alpha: 0.10)
                                                  : Colors.black
                                                      .withValues(alpha: 0.08),
                                              width:
                                                  CadenceTokens.hairlineWidth,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        hit.item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      const SizedBox(height: 6),
                                      ExtensionMetaBadges.fromManifest(
                                        hit.plugin,
                                        showNsfw: showNsfw,
                                        isAdultOverride:
                                            isPluginAdult?.call(hit.plugin),
                                        compact: true,
                                        keyPrefix: 'home_$scopeKey',
                                        trailingMeta: Text(
                                          metaText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                  color: colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.58),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (externalSearching) ...[
            const SizedBox(height: 14),
            const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildContinueWatchingStrip(BuildContext context) {
    final visible = recentHistory.take(6).toList();
    return SizedBox(
      key: const ValueKey('home_recent_history_section'),
      height: 78,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          return SizedBox(
            width: 248,
            child: _ContinueWatchingCard(
              entry: visible[i],
              paletteIndex: i,
              isPrimaryCta: i == 0,
              isDisabled:
                  !(isSourceEnabled?.call(visible[i].descriptor) ?? true),
              onOpenPluginTab: onOpenPluginTab,
              onTap: () => onPlaySolo(visible[i].descriptor),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCatalogGrid(
    BuildContext context, {
    required List<LocalCatalogItem> items,
    required bool attachPrimaryKey,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final (:isDesktop, :gap, :cardWidth) = mihonGridLayout(
          constraints.maxWidth,
          density: gridDensity,
        );

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (int i = 0; i < items.length; i++)
              SizedBox(
                width: cardWidth,
                child: _CatalogPosterCard(
                  item: items[i],
                  paletteIndex: i,
                  isPrimaryCta: attachPrimaryKey && i == 0,
                  isDesktop: isDesktop,
                  showTypeBadge: showTypeBadge,
                  hasHistory: recentHistory.any(
                    (h) => h.descriptor.mediaId == items[i].descriptor.mediaId,
                  ),
                  onTap: () {
                    if (onOpenVideoDetail != null) {
                      onOpenVideoDetail!(items[i]);
                    } else {
                      onPlaySolo(items[i].descriptor);
                    }
                  },
                  onQuickPlay: () => onPlaySolo(_resumeDescriptorFor(items[i])),
                  onCoWatch: onCoWatchVideo == null
                      ? null
                      : () => onCoWatchVideo!(items[i]),
                ),
              ),
          ],
        );
      },
    );
  }
}

class DiscoveryEmptyCard extends StatelessWidget {
  final VoidCallback? onOpenPluginTab;

  const DiscoveryEmptyCard({super.key, required this.onOpenPluginTab});

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('home_disabled_video_sources_card'),
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: AppleEmptyState(
        icon: Icons.explore_outlined,
        title: '还没有浏览或收藏的内容',
        description: '已内置官方扩展仓库，前往「扩展」安装喜欢的影视或漫画源即可开始浏览',
        primaryAction: onOpenPluginTab != null
            ? FilledButton(
                key: const ValueKey('home_disabled_source_manage_btn'),
                onPressed: onOpenPluginTab,
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                ),
                child: const Text('前往扩展探索'),
              )
            : null,
      ),
    );
  }
}

class _ContinueWatchingCard extends StatelessWidget {
  final SoloHistoryEntry entry;
  final int paletteIndex;
  final bool isPrimaryCta;
  final bool isDisabled;
  final VoidCallback? onOpenPluginTab;
  final VoidCallback onTap;

  const _ContinueWatchingCard({
    required this.entry,
    required this.paletteIndex,
    required this.isPrimaryCta,
    required this.isDisabled,
    this.onOpenPluginTab,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final media = entry.descriptor;
    final posStr = CadenceTypography.formatDuration(
      Duration(milliseconds: media.startPositionMs),
    );
    final totalStr = entry.estimatedDurationMs > 0
        ? CadenceTypography.formatDuration(
            Duration(milliseconds: entry.estimatedDurationMs),
          )
        : null;
    final timeBadge = totalStr != null ? '$posStr / $totalStr' : posStr;

    final card = MihonContinueCard(
      key: ValueKey('home_history_item_${media.epId}'),
      thumbnail: VideoPosterArtwork(
        mediaId: media.mediaId,
        paletteIndex: paletteIndex,
        showMonogram: false,
      ),
      title: media.title.isNotEmpty ? media.title : media.mediaId,
      subtitle: isDisabled ? '扩展已停用 · 点击恢复' : timeBadge,
      badgeLabel: isDisabled ? '已停用' : null,
      progress: entry.progressFraction,
      onTap: isDisabled && onOpenPluginTab != null ? onOpenPluginTab! : onTap,
    );

    if (!isPrimaryCta) return card;
    return KeyedSubtree(
      key: const ValueKey('home_solo_primary_cta'),
      child: card,
    );
  }
}

class _CatalogPosterCard extends StatelessWidget {
  final LocalCatalogItem item;
  final int paletteIndex;
  final bool isPrimaryCta;
  final bool isDesktop;
  final bool showTypeBadge;
  final bool hasHistory;
  final VoidCallback onTap;
  final VoidCallback onQuickPlay;
  final VoidCallback? onCoWatch;

  const _CatalogPosterCard({
    required this.item,
    required this.paletteIndex,
    required this.isPrimaryCta,
    required this.isDesktop,
    required this.showTypeBadge,
    required this.hasHistory,
    required this.onTap,
    required this.onQuickPlay,
    this.onCoWatch,
  });

  @override
  Widget build(BuildContext context) {
    final epCount = item.totalEpisodeCount;
    final badge = hasHistory
        ? '续播'
        : epCount > 1
            ? '$epCount 集'
            : null;

    final card = MihonPosterCard(
      key: ValueKey('home_catalog_card_${item.descriptor.mediaId}'),
      artwork: VideoPosterArtwork(
        mediaId: item.descriptor.mediaId,
        paletteIndex: paletteIndex,
      ),
      title: item.descriptor.title,
      onTap: onTap,
      topLeftBadge: badge,
      topLeftBadgeTonal: !hasHistory,
      mediaTypeBadge: showTypeBadge ? '影视' : null,
      enableDesktopHoverActions: isDesktop,
      onQuickAction: onQuickPlay,
      quickActionKey: ValueKey('home_video_quick_play_${item.descriptor.mediaId}'),
      quickActionTooltip: hasHistory ? '继续观看' : '开始播放',
      onCoWatch: onCoWatch,
      coWatchTooltip: '一起看',
    );

    if (!isPrimaryCta) return card;
    return KeyedSubtree(
      key: const ValueKey('home_solo_primary_cta'),
      child: card,
    );
  }
}
