import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';
import '../solo_history_controller.dart';
import 'plugin_hub_sheet.dart';

/// Built-in local demo media catalog so Solo viewing works immediately offline
/// without any relay server or external plugin download.
class LocalCatalogItem {
  final SharedMediaDescriptor descriptor;
  final String sourceLabel;
  final String subtitle;
  final Duration duration;
  final List<PlayLine> lines;

  const LocalCatalogItem({
    required this.descriptor,
    required this.sourceLabel,
    required this.subtitle,
    required this.duration,
    required this.lines,
  });

  int get totalEpisodeCount =>
      lines.isEmpty ? 1 : lines.first.episodes.length;

  static const List<LocalCatalogItem> builtInCatalog = [
    LocalCatalogItem(
      descriptor: SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'bbb_demo',
        lineIndex: 0,
        epId: 'bbb_hls_1080p',
        title: 'Big Buck Bunny 开源测试片',
        episodeTitle: '第01集 · 1080P 正片',
      ),
      sourceLabel: '内置片库',
      subtitle: 'Blender 开源动画短片',
      duration: Duration(minutes: 9, seconds: 56),
      lines: [
        PlayLine(
          name: '超清线路',
          episodes: [
            EpisodeItem(epId: 'bbb_hls_1080p', title: '第01集 · 1080P 正片'),
            EpisodeItem(epId: 'bbb_hls_720p', title: '第02集 · 导演剪辑版'),
            EpisodeItem(epId: 'bbb_hls_bonus', title: '第03集 · 制作花絮'),
          ],
        ),
        PlayLine(
          name: '流畅备用',
          episodes: [
            EpisodeItem(epId: 'bbb_backup_720p', title: '第01集 · 720P 流畅'),
            EpisodeItem(epId: 'bbb_backup_480p', title: '第02集 · 480P 省流'),
          ],
        ),
      ],
    ),
    LocalCatalogItem(
      descriptor: SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'sintel_demo',
        lineIndex: 0,
        epId: 'sintel_ep01',
        title: 'Sintel 寻龙奇旅',
        episodeTitle: '第01集 · 剧场版',
      ),
      sourceLabel: '内置片库',
      subtitle: '奇幻冒险动画短片',
      duration: Duration(minutes: 14, seconds: 48),
      lines: [
        PlayLine(
          name: '原画线路',
          episodes: [
            EpisodeItem(epId: 'sintel_ep01', title: '第01集 · 剧场版'),
            EpisodeItem(epId: 'sintel_ep02', title: '第02集 · 概念原画集'),
          ],
        ),
      ],
    ),
    LocalCatalogItem(
      descriptor: SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'tos_demo',
        lineIndex: 0,
        epId: 'tos_ep01',
        title: 'Tears of Steel 钢铁之泪',
        episodeTitle: '第01集 · 科幻样片',
      ),
      sourceLabel: '内置片库',
      subtitle: '实拍科幻特效短片',
      duration: Duration(minutes: 12, seconds: 14),
      lines: [
        PlayLine(
          name: '原画线路',
          episodes: [
            EpisodeItem(epId: 'tos_ep01', title: '第01集 · 科幻样片'),
          ],
        ),
        PlayLine(
          name: '备用线路',
          episodes: [
            EpisodeItem(epId: 'tos_backup_720p', title: '第01集 · 720P 备用'),
          ],
        ),
      ],
    ),
  ];

  // Every built-in episode & play-line resolves to a distinct, HTTP 200 verified
  // open-source test stream while keeping ep_id strictly logical (Red Line 3).
  static const Map<String, PlayStreamSource> _builtInStreamMap = {
    'bbb_hls_1080p': PlayStreamSource(
      url:
          'https://test-streams.mux.dev/x36xhzz/url_8/193039199_mp4_h264_aac_fhd_7.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'bbb_hls_720p': PlayStreamSource(
      url:
          'https://test-streams.mux.dev/x36xhzz/url_0/193039199_mp4_h264_aac_hd_7.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'bbb_hls_bonus': PlayStreamSource(
      url: 'https://media.w3.org/2010/05/bunny/trailer.mp4',
      format: 'mp4',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'bbb_backup_720p': PlayStreamSource(
      url: 'https://media.w3.org/2010/05/bunny/movie.mp4',
      format: 'mp4',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'bbb_backup_480p': PlayStreamSource(
      url:
          'https://test-streams.mux.dev/x36xhzz/url_6/193039199_mp4_h264_aac_hq_7.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'bbb_demo_ep1': PlayStreamSource(
      url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'sintel_ep01': PlayStreamSource(
      url: 'https://media.w3.org/2010/05/sintel/trailer_hd.mp4',
      format: 'mp4',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'sintel_ep02': PlayStreamSource(
      url: 'https://media.w3.org/2010/05/sintel/trailer.mp4',
      format: 'mp4',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'sintel_demo_ep1': PlayStreamSource(
      url: 'https://media.w3.org/2010/05/sintel/trailer.webm',
      format: 'webm',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'tos_ep01': PlayStreamSource(
      url:
          'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
    'tos_backup_720p': PlayStreamSource(
      url:
          'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.mp4/.m3u8',
      format: 'hls',
      headers: {'User-Agent': 'Cadence/0.3'},
    ),
  };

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

  static List<MediaSearchItem> searchBuiltIn(String keyword) {
    final q = keyword.trim().toLowerCase();
    return builtInCatalog
        .where((item) {
          if (q.isEmpty) return true;
          return item.descriptor.title.toLowerCase().contains(q) ||
              item.descriptor.episodeTitle.toLowerCase().contains(q) ||
              item.subtitle.toLowerCase().contains(q) ||
              item.sourceLabel.toLowerCase().contains(q);
        })
        .map(
          (item) => MediaSearchItem(
            mediaId: item.descriptor.mediaId,
            title: item.descriptor.title,
            cover: '',
            remark: item.descriptor.episodeTitle,
          ),
        )
        .toList();
  }

  static MediaDetail? detailForBuiltIn(String mediaId) {
    for (final item in builtInCatalog) {
      if (item.descriptor.mediaId == mediaId) {
        return MediaDetail(
          title: item.descriptor.title,
          cover: '',
          desc: item.subtitle,
          lines: item.lines,
        );
      }
    }
    return null;
  }

  static PlayStreamSource? resolveBuiltInStream(String epId) =>
      _builtInStreamMap[epId];
}

/// Curated subtle cinema cover palettes (low saturation, refined in light & dark).
const List<(Color, Color, IconData)> _kCoverArtPalettes = [
  (Color(0xFF222E44), Color(0xFF394E72), Icons.movie_creation_outlined),
  (Color(0xFF20383F), Color(0xFF385E68), Icons.auto_awesome_outlined),
  (Color(0xFF382834), Color(0xFF5D4353), Icons.local_movies_outlined),
];

(Color, Color, IconData) _paletteForMediaId(String mediaId, int fallbackIndex) {
  return switch (mediaId) {
    'bbb_demo' => _kCoverArtPalettes[0],
    'sintel_demo' => _kCoverArtPalettes[1],
    'tos_demo' => _kCoverArtPalettes[2],
    _ => _kCoverArtPalettes[fallbackIndex % _kCoverArtPalettes.length],
  };
}

/// Minimal, gallery-grade Watch view:
/// - Continue Watching (shown ONLY when local history exists; completely hidden when empty)
/// - Curated 16:9 library grid (strictly 1-line title + 1-line minimal sub-info)
/// - Clean inline search results when searching
class SoloHeroSection extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final List<SoloHistoryEntry> recentHistory;
  final String searchQuery;
  final bool builtInEnabled;
  final bool hasAnyEnabledSources;
  final bool externalSearching;
  final List<PluginSearchHit> externalHits;
  final int partialFailureCount;
  final bool showPartialFailureBanner;
  final String? searchError;
  final String? detailError;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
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
    this.builtInEnabled = true,
    this.hasAnyEnabledSources = true,
    this.externalSearching = false,
    this.externalHits = const [],
    this.partialFailureCount = 0,
    this.showPartialFailureBanner = false,
    this.searchError,
    this.detailError,
    required this.onPlaySolo,
    this.onOpenExternalHit,
    required this.onClearSearch,
    this.onRetrySearch,
    this.onDismissPartialFailure,
    this.onDismissDetailError,
    this.onOpenPluginTab,
  });

  List<LocalCatalogItem> get _filteredCatalog {
    if (!builtInEnabled) return const [];
    final q = searchQuery.trim().toLowerCase();
    if (q.isEmpty) return LocalCatalogItem.builtInCatalog;
    return LocalCatalogItem.builtInCatalog.where((item) {
      return item.descriptor.title.toLowerCase().contains(q) ||
          item.descriptor.episodeTitle.toLowerCase().contains(q) ||
          item.subtitle.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = searchQuery.trim();

    if (query.isNotEmpty) {
      return _buildSearchResults(context, query);
    }

    final hasHistory = recentHistory.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasHistory) ...[
          Text('继续观看', style: theme.textTheme.titleMedium),
          const SizedBox(height: 16),
          _buildContinueWatchingGrid(context),
          const SizedBox(height: 36),
        ],
        Text('精选片库', style: theme.textTheme.titleMedium),
        const SizedBox(height: 16),
        _buildCatalogGrid(
          context,
          items: LocalCatalogItem.builtInCatalog,
          attachPrimaryKey: !hasHistory,
        ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context, String query) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final builtInResults =
        searchError != null ? const <LocalCatalogItem>[] : _filteredCatalog;
    final totalCount = builtInResults.length + externalHits.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '搜索「$query」($totalCount)',
                style: theme.textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onClearSearch,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              child: const Text('清除'),
            ),
          ],
        ),
        if (detailError != null) ...[
          const SizedBox(height: 10),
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
          const SizedBox(height: 10),
          PartialSearchFailureBanner(
            failedCount: partialFailureCount,
            onRetry: onRetrySearch ?? () {},
            onDismiss: onDismissPartialFailure ?? () {},
          ),
        ],
        const SizedBox(height: 16),
        if (searchError != null)
          Container(
            key: const ValueKey('home_search_error_banner'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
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
          Container(
            key: const ValueKey('home_empty_search_state'),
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
                  Icons.layers_clear_outlined,
                  size: 32,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  '当前未启用任何片源',
                  style: theme.textTheme.titleSmall,
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: onOpenPluginTab,
                    child: const Text('前往片源开启'),
                  ),
                ],
              ],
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
          Container(
            key: const ValueKey('home_empty_search_state'),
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
                const SizedBox(height: 12),
                Text(
                  '片库中未找到「$query」',
                  style: theme.textTheme.titleSmall,
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: onOpenPluginTab,
                    child: const Text('前往片源搜索'),
                  ),
                ],
              ],
            ),
          )
        else ...[
          if (builtInResults.isNotEmpty)
            _buildCatalogGrid(
              context,
              items: builtInResults,
              attachPrimaryKey: false,
            ),
          if (externalHits.isNotEmpty) ...[
            if (builtInResults.isNotEmpty) const SizedBox(height: 20),
            Material(
              key: const ValueKey('home_external_search_results'),
              color: colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (int i = 0; i < externalHits.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      key: ValueKey(
                        'home_external_hit_${externalHits[i].plugin.id}_${externalHits[i].item.mediaId}',
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 4,
                      ),
                      onTap: onOpenExternalHit != null
                          ? () => onOpenExternalHit!(externalHits[i])
                          : onOpenPluginTab,
                      title: Text(
                        externalHits[i].item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        externalHits[i].item.remark.isNotEmpty
                            ? '${externalHits[i].item.remark} · ${externalHits[i].plugin.name}'
                            : externalHits[i].plugin.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (externalSearching) ...[
            const SizedBox(height: 16),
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

  Widget _buildContinueWatchingGrid(BuildContext context) {
    final visible = recentHistory.take(3).toList();
    return LayoutBuilder(
      key: const ValueKey('home_recent_history_section'),
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 720 ? 3 : (width >= 480 ? 2 : 1);
        const gap = 20.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (int i = 0; i < visible.length; i++)
              SizedBox(
                width: cardWidth,
                child: _ContinueWatchingCard(
                  entry: visible[i],
                  paletteIndex: i,
                  isPrimaryCta: i == 0,
                  onTap: () => onPlaySolo(visible[i].descriptor),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildCatalogGrid(
    BuildContext context, {
    required List<LocalCatalogItem> items,
    required bool attachPrimaryKey,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 720 ? 3 : (width >= 480 ? 2 : 1);
        const gap = 20.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;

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
                  onTap: () => onPlaySolo(items[i].descriptor),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ContinueWatchingCard extends StatelessWidget {
  final SoloHistoryEntry entry;
  final int paletteIndex;
  final bool isPrimaryCta;
  final VoidCallback onTap;

  const _ContinueWatchingCard({
    required this.entry,
    required this.paletteIndex,
    required this.isPrimaryCta,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final media = entry.descriptor;
    final (startColor, endColor, artIcon) =
        _paletteForMediaId(media.mediaId, paletteIndex);

    final posStr = CadenceTypography.formatDuration(
      Duration(milliseconds: media.startPositionMs),
    );
    final totalStr = entry.estimatedDurationMs > 0
        ? CadenceTypography.formatDuration(
            Duration(milliseconds: entry.estimatedDurationMs),
          )
        : null;
    final timeBadge = totalStr != null ? '$posStr / $totalStr' : posStr;

    final card = CadenceHoverSurface(
      key: ValueKey('home_history_item_${media.epId}'),
      onTap: onTap,
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [startColor, endColor],
                ),
              ),
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.34),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.28),
                        ),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    child: Icon(
                      artIcon,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.54),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        timeBadge,
                        style: CadenceTypography.tabular(
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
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
                    child: LinearProgressIndicator(
                      value: entry.progressFraction,
                      minHeight: 3,
                      backgroundColor: Colors.white.withValues(alpha: 0.22),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  media.title.isNotEmpty ? media.title : media.mediaId,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  media.episodeTitle.isNotEmpty
                      ? media.episodeTitle
                      : '继续播放',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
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
  final VoidCallback onTap;

  const _CatalogPosterCard({
    required this.item,
    required this.paletteIndex,
    required this.isPrimaryCta,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final (startColor, endColor, artIcon) =
        _paletteForMediaId(item.descriptor.mediaId, paletteIndex);
    final epCount = item.totalEpisodeCount;
    final lineCount = item.lines.length;
    final metaLine = '$epCount 集 · $lineCount 条线路';

    final card = CadenceHoverSurface(
      key: ValueKey('home_catalog_card_${item.descriptor.mediaId}'),
      onTap: onTap,
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [startColor, endColor],
                ),
              ),
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                        ),
                      ),
                      child: Icon(
                        artIcon,
                        size: 21,
                        color: Colors.white.withValues(alpha: 0.92),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        CadenceTypography.formatDuration(item.duration),
                        style: CadenceTypography.tabular(
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            fontFamilyFallback: CadenceTypography.fontFallback,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.descriptor.title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  metaLine,
                  style: CadenceTypography.tabular(
                    (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (!isPrimaryCta) return card;
    return KeyedSubtree(
      key: const ValueKey('home_solo_primary_cta'),
      child: card,
    );
  }
}
