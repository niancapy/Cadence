import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../solo_history_controller.dart';

/// Built-in local demo media catalog so Solo mode works immediately offline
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

  static const List<LocalCatalogItem> builtInCatalog = [
    LocalCatalogItem(
      descriptor: SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'bbb_demo',
        lineIndex: 0,
        epId: 'bbb_hls_1080p',
        title: 'Big Buck Bunny 开源测试片',
        episodeTitle: '第01集 · 1080P HLS',
      ),
      sourceLabel: 'MockVOD',
      subtitle: 'Blender 开源动画 · 零服务器直播',
      duration: Duration(minutes: 9, seconds: 56),
      lines: [
        PlayLine(
          name: '超清 HLS 线路',
          episodes: [
            EpisodeItem(epId: 'bbb_hls_1080p', title: '第01集 · 1080P 正片'),
            EpisodeItem(epId: 'bbb_hls_720p', title: '第02集 · 导演剪辑版'),
            EpisodeItem(epId: 'bbb_hls_bonus', title: '第03集 · 制作花絮'),
          ],
        ),
        PlayLine(
          name: '备用流畅线路',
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
      sourceLabel: 'MockVOD',
      subtitle: '奇幻冒险短片 · 本地 QuickJS 插件示例',
      duration: Duration(minutes: 14, seconds: 48),
      lines: [
        PlayLine(
          name: '默认原画线路',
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
      sourceLabel: 'MockVOD',
      subtitle: '实拍特效短片 · 支持中途热升级同看',
      duration: Duration(minutes: 12, seconds: 14),
      lines: [
        PlayLine(
          name: '默认原画线路',
          episodes: [
            EpisodeItem(epId: 'tos_ep01', title: '第01集 · 科幻样片'),
          ],
        ),
        PlayLine(
          name: '备用 HLS 线路',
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

/// Solo Local-First primary viewing area using clean Material 3 cards,
/// recent history list, search results, and Kazumi-inspired catalog cards.
class SoloHeroSection extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final List<SoloHistoryEntry> recentHistory;
  final String searchQuery;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
  final VoidCallback onClearSearch;
  final VoidCallback? onOpenPluginTab;

  const SoloHeroSection({
    super.key,
    required this.savedSoloMedia,
    this.recentHistory = const [],
    required this.searchQuery,
    required this.onPlaySolo,
    required this.onClearSearch,
    this.onOpenPluginTab,
  });

  List<LocalCatalogItem> get _filteredCatalog {
    final q = searchQuery.trim().toLowerCase();
    if (q.isEmpty) return LocalCatalogItem.builtInCatalog;
    return LocalCatalogItem.builtInCatalog.where((item) {
      return item.descriptor.title.toLowerCase().contains(q) ||
          item.descriptor.episodeTitle.toLowerCase().contains(q) ||
          item.subtitle.toLowerCase().contains(q) ||
          item.sourceLabel.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final query = searchQuery.trim();
    final results = _filteredCatalog;
    final heroMedia = savedSoloMedia ??
        (recentHistory.isNotEmpty ? recentHistory.first.descriptor : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (query.isNotEmpty) ...[
          Row(
            children: [
              Icon(Icons.search_rounded, size: 18, color: colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '本地插件搜索「$query」(${results.length})',
                  style: theme.textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: onClearSearch,
                child: const Text('清除'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (results.isEmpty)
            _buildEmptySearchState(context, query)
          else
            Card.outlined(
              child: Column(
                children: [
                  for (int i = 0; i < results.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _CatalogListTile(
                      item: results[i],
                      onTap: () => onPlaySolo(results[i].descriptor),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 24),
        ],

        // Primary Hero Card
        _SoloPrimaryCard(
          savedSoloMedia: heroMedia,
          estimatedDuration: heroMedia != null
              ? LocalCatalogItem.estimatedDurationFor(heroMedia.mediaId)
              : null,
          onPlaySolo: onPlaySolo,
          onOpenPluginTab: onOpenPluginTab,
        ),

        const SizedBox(height: 24),

        // Recent Watch History
        _buildRecentHistorySection(context),

        const SizedBox(height: 24),

        // Built-in Demo Catalog
        Row(
          children: [
            Icon(
              Icons.video_library_outlined,
              size: 18,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '本地演示片库',
                style: theme.textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '离线可用 · 零服务器门槛',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (width >= 560) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (int i = 0;
                      i < LocalCatalogItem.builtInCatalog.length;
                      i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(
                      child: _CatalogPosterCard(
                        item: LocalCatalogItem.builtInCatalog[i],
                        toneIndex: i,
                        onTap: () => onPlaySolo(
                          LocalCatalogItem.builtInCatalog[i].descriptor,
                        ),
                      ),
                    ),
                  ],
                ],
              );
            }

            return SizedBox(
              height: 176,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: LocalCatalogItem.builtInCatalog.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final item = LocalCatalogItem.builtInCatalog[index];
                  return SizedBox(
                    width: 220,
                    child: _CatalogPosterCard(
                      item: item,
                      toneIndex: index,
                      onTap: () => onPlaySolo(item.descriptor),
                    ),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildRecentHistorySection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.history_rounded, size: 18, color: colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '最近观看（本地续播）',
                style: theme.textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (recentHistory.isNotEmpty)
              Text(
                '${recentHistory.length} 条记录',
                style: CadenceTypography.tabular(
                  (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (recentHistory.isEmpty)
          Card.outlined(
            key: const ValueKey('home_recent_history_empty'),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: CircleAvatar(
                backgroundColor: colorScheme.surfaceContainerHighest,
                foregroundColor: colorScheme.onSurfaceVariant,
                child: const Icon(Icons.schedule_rounded, size: 20),
              ),
              title: const Text('暂无本地观看记录'),
              subtitle: const Text('开始单人播放后将自动离线保存进度，下次一键续播。'),
              trailing: onOpenPluginTab != null
                  ? OutlinedButton(
                      onPressed: onOpenPluginTab,
                      child: const Text('搜片'),
                    )
                  : null,
            ),
          )
        else
          Card.outlined(
            key: const ValueKey('home_recent_history_section'),
            child: Column(
              children: [
                for (int i = 0; i < recentHistory.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _HistoryListRow(
                    entry: recentHistory[i],
                    onTap: () => onPlaySolo(recentHistory[i].descriptor),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildEmptySearchState(BuildContext context, String query) {
    final theme = Theme.of(context);
    return Card.outlined(
      key: const ValueKey('home_empty_search_state'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '未在已加载本地插件中找到「$query」',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              '可尝试搜索“Big Buck Bunny”、“Sintel”或“MockVOD”，或打开插件中心订阅更多仓库。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (onOpenPluginTab != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onOpenPluginTab,
                icon: const Icon(Icons.extension_outlined, size: 16),
                label: const Text('前往插件中心搜片'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HistoryListRow extends StatelessWidget {
  final SoloHistoryEntry entry;
  final VoidCallback onTap;

  const _HistoryListRow({
    required this.entry,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final media = entry.descriptor;
    final posStr = CadenceTypography.formatDuration(
      Duration(milliseconds: media.startPositionMs),
    );
    final totalStr = entry.estimatedDurationMs > 0
        ? CadenceTypography.formatDuration(
            Duration(milliseconds: entry.estimatedDurationMs),
          )
        : null;
    final timeLabel = totalStr != null ? '$posStr / $totalStr' : '已看至 $posStr';

    return InkWell(
      key: ValueKey('home_history_item_${media.epId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: colorScheme.primaryContainer,
              foregroundColor: colorScheme.onPrimaryContainer,
              child: const Icon(Icons.play_arrow_rounded, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          media.title.isNotEmpty ? media.title : media.mediaId,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        timeLabel,
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelMedium ?? const TextStyle())
                              .copyWith(color: colorScheme.primary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    media.episodeTitle.isNotEmpty
                        ? '${media.episodeTitle} · ${media.pluginId}'
                        : media.pluginId,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: entry.progressFraction,
                      minHeight: 4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              onPressed: onTap,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('续播'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SoloPrimaryCard extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final Duration? estimatedDuration;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
  final VoidCallback? onOpenPluginTab;

  const _SoloPrimaryCard({
    required this.savedSoloMedia,
    this.estimatedDuration,
    required this.onPlaySolo,
    this.onOpenPluginTab,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasHistory = savedSoloMedia != null;
    final activeMedia =
        savedSoloMedia ?? LocalCatalogItem.builtInCatalog.first.descriptor;

    final currentPos = Duration(milliseconds: activeMedia.startPositionMs);
    final estTotal = estimatedDuration ?? const Duration(minutes: 9, seconds: 56);
    final progress = hasHistory && estTotal.inMilliseconds > 0
        ? (activeMedia.startPositionMs / estTotal.inMilliseconds)
            .clamp(0.04, 0.98)
        : 0.0;

    return Card.filled(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 460;
            final poster = _TonalPosterThumb(
              isResume: hasHistory,
              sourceLabel: activeMedia.pluginId == 'mock_vod_demo'
                  ? 'MockVOD'
                  : activeMedia.pluginId,
            );
            final info = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_outline_rounded,
                            size: 14,
                            color: colorScheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            hasHistory ? '单人续播 · 本地进度' : '单人独看 · 零服务器门槛',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (activeMedia.episodeTitle.isNotEmpty)
                      Text(
                        activeMedia.episodeTitle,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  activeMedia.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  hasHistory
                      ? '离线自动保存本机进度；播放途中随时点右上角「拉人同看」不断流热升级为双人或多人房。'
                      : '无需配置同步中转服即可直接用本地插件播放；看至精彩处随时可无缝拉伴侣或好友进房。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (hasHistory) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${CadenceTypography.formatDuration(currentPos)} / ${CadenceTypography.formatDuration(estTotal)}',
                        style: CadenceTypography.tabular(
                          theme.textTheme.labelMedium ?? const TextStyle(),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('home_solo_primary_cta'),
                      onPressed: () => onPlaySolo(activeMedia),
                      icon: const Icon(Icons.play_arrow_rounded, size: 19),
                      label: Text(hasHistory ? '继续单人观看' : '立即单人播放'),
                    ),
                    if (hasHistory)
                      OutlinedButton.icon(
                        onPressed: () => onPlaySolo(
                          LocalCatalogItem.builtInCatalog.first.descriptor,
                        ),
                        icon: const Icon(Icons.replay_rounded, size: 17),
                        label: const Text('从头播放测试片'),
                      ),
                    if (onOpenPluginTab != null)
                      FilledButton.tonalIcon(
                        onPressed: onOpenPluginTab,
                        icon: const Icon(Icons.extension_outlined, size: 17),
                        label: const Text('插件搜片与订阅'),
                      ),
                  ],
                ),
              ],
            );

            if (!isWide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: 112, width: double.infinity, child: poster),
                  const SizedBox(height: 14),
                  info,
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 152, height: 112, child: poster),
                const SizedBox(width: 18),
                Expanded(child: info),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TonalPosterThumb extends StatelessWidget {
  final bool isResume;
  final String sourceLabel;

  const _TonalPosterThumb({
    required this.isResume,
    required this.sourceLabel,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Stack(
        children: [
          Center(
            child: CircleAvatar(
              radius: 22,
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              child: Icon(
                isResume ? Icons.play_arrow_rounded : Icons.movie_outlined,
                size: 26,
              ),
            ),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                sourceLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CatalogListTile extends StatelessWidget {
  final LocalCatalogItem item;
  final VoidCallback onTap;

  const _CatalogListTile({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
        child: const Icon(Icons.play_arrow_rounded),
      ),
      title: Text(
        item.descriptor.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${item.descriptor.episodeTitle} · ${item.subtitle}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            CadenceTypography.formatDuration(item.duration),
            style: CadenceTypography.tabular(
              theme.textTheme.labelMedium ?? const TextStyle(),
            ),
          ),
          Text(
            item.sourceLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CatalogPosterCard extends StatelessWidget {
  final LocalCatalogItem item;
  final int toneIndex;
  final VoidCallback onTap;

  const _CatalogPosterCard({
    required this.item,
    required this.toneIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final (bg, fg) = switch (toneIndex % 3) {
      0 => (colorScheme.primaryContainer, colorScheme.onPrimaryContainer),
      1 => (colorScheme.secondaryContainer, colorScheme.onSecondaryContainer),
      _ => (colorScheme.tertiaryContainer, colorScheme.onTertiaryContainer),
    };

    return Card.outlined(
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 88,
              width: double.infinity,
              color: bg,
              child: Stack(
                children: [
                  Center(
                    child: Icon(
                      Icons.play_circle_outline_rounded,
                      size: 36,
                      color: fg,
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surface.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        item.sourceLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surface.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        CadenceTypography.formatDuration(item.duration),
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelSmall ?? const TextStyle())
                              .copyWith(color: colorScheme.onSurface),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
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
                    item.descriptor.episodeTitle,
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
      ),
    );
  }
}
