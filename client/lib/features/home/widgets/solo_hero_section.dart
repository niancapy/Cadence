import '../../../core/plugin/plugin_image_transform.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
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

/// Built-in local demo media catalog so Solo viewing works immediately offline
/// without any relay server or external plugin download.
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
      subtitle: 'Blender 开源动画短片，描绘清晨草地上温柔大兔与顽皮松鼠之间的轻松日常。',
      year: '2008',
      tags: ['动画', '治愈', '1080P'],
      duration: Duration(minutes: 9, seconds: 56),
      updatedAtMs: 1766188800000,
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
      subtitle: '奇幻冒险动画短片，少女踏上跨越风雪与荒原的旅途，寻找失散的小幼龙。',
      year: '2010',
      tags: ['奇幻', '冒险', '剧场版'],
      duration: Duration(minutes: 14, seconds: 48),
      updatedAtMs: 1766016000000,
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
      subtitle: '实拍科幻特效短片，在近未来阿姆斯特丹展开关于记忆重塑与救赎的实验。',
      year: '2012',
      tags: ['科幻', '实拍', '特效'],
      duration: Duration(minutes: 12, seconds: 14),
      updatedAtMs: 1765756800000,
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
          year: item.year,
          tags: item.tags,
        );
      }
    }
    return null;
  }

  static PlayStreamSource? resolveBuiltInStream(String epId) =>
      _builtInStreamMap[epId];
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
  final bool builtInEnabled;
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
    this.builtInEnabled = true,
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

  List<LocalCatalogItem> get _filteredCatalog {
    if (!builtInEnabled) return const [];
    final q = searchQuery.trim().toLowerCase();
    final matches = q.isEmpty
        ? LocalCatalogItem.builtInCatalog
        : LocalCatalogItem.builtInCatalog.where((item) {
            return item.descriptor.title.toLowerCase().contains(q) ||
                item.descriptor.episodeTitle.toLowerCase().contains(q) ||
                item.subtitle.toLowerCase().contains(q);
          }).toList();
    return _sortCatalog(matches);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = searchQuery.trim();

    if (query.isNotEmpty) {
      return _buildSearchResults(context, query);
    }

    final hasHistory = recentHistory.isNotEmpty;
    final catalog = builtInEnabled
        ? _sortCatalog(LocalCatalogItem.builtInCatalog)
        : const <LocalCatalogItem>[];
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasHistory) ...[
          Row(
            children: [
              Text('继续观看', style: theme.textTheme.titleSmall),
              const Spacer(),
              Text(
                '${recentHistory.length} 部',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelSmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildContinueWatchingStrip(context),
          const SizedBox(height: 22),
        ],
        if (catalog.isEmpty)
          Container(
            key: const ValueKey('home_disabled_video_sources_card'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.extension_off_outlined,
                  size: 30,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text('内置示例库已停用', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  '前往扩展重新开启，或添加新的影视订阅',
                  style: theme.textTheme.bodySmall,
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonal(
                    key: const ValueKey('home_disabled_source_manage_btn'),
                    onPressed: onOpenPluginTab,
                    child: const Text('前往扩展开启'),
                  ),
                ],
              ],
            ),
          )
        else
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
                style: theme.textTheme.titleSmall,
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
          Container(
            key: const ValueKey('home_empty_search_state'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.extension_off_outlined,
                  size: 30,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text(
                  '当前未启用任何扩展',
                  style: theme.textTheme.titleSmall,
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonal(
                    onPressed: onOpenPluginTab,
                    child: const Text('前往扩展开启'),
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
                Text(
                  '媒体库中未找到「$query」',
                  style: theme.textTheme.titleSmall,
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonal(
                    onPressed: onOpenPluginTab,
                    child: const Text('前往扩展搜索'),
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
            if (builtInResults.isNotEmpty) const SizedBox(height: 18),
            Material(
              key: const ValueKey('home_external_search_results'),
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (int i = 0; i < externalHits.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 16, endIndent: 16),
                    Builder(
                      builder: (context) {
                        final hit = externalHits[i];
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
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 40,
                                    height: 60,
                                    child: VideoPosterArtwork(
                                      mediaId: hit.item.mediaId,
                                      coverUrl: hit.item.cover,
                                      coverHeaders: hit.item.coverHeaders,
                                      coverTransform: hit.item.coverTransform,
                                      paletteIndex: i,
                                      showMonogram: false,
                                    ),
                                  ),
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
                                  color: colorScheme.onSurfaceVariant,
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
              builtInEnabled: builtInEnabled,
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

class _ContinueWatchingCard extends StatelessWidget {
  final SoloHistoryEntry entry;
  final int paletteIndex;
  final bool isPrimaryCta;
  final bool builtInEnabled;
  final VoidCallback? onOpenPluginTab;
  final VoidCallback onTap;

  const _ContinueWatchingCard({
    required this.entry,
    required this.paletteIndex,
    required this.isPrimaryCta,
    required this.builtInEnabled,
    this.onOpenPluginTab,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final media = entry.descriptor;
    final isDisabled = !builtInEnabled &&
        media.pluginId == PluginHubController.builtInDemoManifest.id &&
        media.repoUrl.isEmpty;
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
