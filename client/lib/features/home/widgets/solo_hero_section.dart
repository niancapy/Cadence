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

/// Solo Local-First primary viewing area: Hero resume/onboarding card,
/// real `LocalHistoryStore` recent watch list, instant plugin search results,
/// and offline demo catalog strip.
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
    final tokens = context.cadence;
    final query = searchQuery.trim();
    final results = _filteredCatalog;
    final heroMedia = savedSoloMedia ??
        (recentHistory.isNotEmpty ? recentHistory.first.descriptor : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (query.isNotEmpty) ...[
          _buildSearchResultsHeader(tokens, query, results.length),
          const SizedBox(height: 12),
          if (results.isEmpty)
            _buildEmptySearchState(tokens, query)
          else
            Column(
              children: results
                  .map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _CatalogListRow(
                        item: item,
                        onTap: () => onPlaySolo(item.descriptor),
                      ),
                    ),
                  )
                  .toList(),
            ),
          const SizedBox(height: 24),
        ],

        // Primary Hero Card: Resume last Solo watch OR zero-friction starter card
        _SoloPrimaryCard(
          savedSoloMedia: heroMedia,
          estimatedDuration: heroMedia != null
              ? LocalCatalogItem.estimatedDurationFor(heroMedia.mediaId)
              : null,
          onPlaySolo: onPlaySolo,
          onOpenPluginTab: onOpenPluginTab,
        ),

        const SizedBox(height: 28),

        // Real LocalHistoryStore recent watch section (with empty state)
        _buildRecentHistorySection(tokens),

        const SizedBox(height: 28),

        // Offline built-in demo catalog strip
        Row(
          children: [
            Icon(
              Icons.local_movies_rounded,
              size: 16,
              color: tokens.modePalette.accentSoft,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '本地演示片库',
                style: CadenceTypography.titleSection(tokens),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '离线可用 · 零服务器门槛',
              style: CadenceTypography.labelMicro(tokens),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final useHorizontal = constraints.maxWidth < 520;
            if (useHorizontal) {
              return SizedBox(
                height: 126,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: LocalCatalogItem.builtInCatalog.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final item = LocalCatalogItem.builtInCatalog[index];
                    return SizedBox(
                      width: 224,
                      child: _CompactMediaTile(
                        item: item,
                        onTap: () => onPlaySolo(item.descriptor),
                      ),
                    );
                  },
                ),
              );
            }

            return Column(
              children: LocalCatalogItem.builtInCatalog
                  .map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _CatalogListRow(
                        item: item,
                        onTap: () => onPlaySolo(item.descriptor),
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildRecentHistorySection(CadenceTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.history_rounded,
              size: 16,
              color: tokens.modePalette.accentSoft,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '最近观看（本地续播）',
                style: CadenceTypography.titleSection(tokens),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (recentHistory.isNotEmpty)
              Text(
                '${recentHistory.length} 条记录',
                style: CadenceTypography.tabular(
                  CadenceTypography.labelMicro(tokens),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (recentHistory.isEmpty)
          Container(
            key: const ValueKey('home_recent_history_empty'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: tokens.surfaceCard,
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Icon(
                    Icons.schedule_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '暂无本地观看记录',
                        style: CadenceTypography.bodyCompact(tokens),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '开始单人播放后将自动离线保存进度，下次一键续播。',
                        style: CadenceTypography.labelMicro(tokens),
                      ),
                    ],
                  ),
                ),
                if (onOpenPluginTab != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: onOpenPluginTab,
                    child: const Text('搜片'),
                  ),
                ],
              ],
            ),
          )
        else
          Column(
            key: const ValueKey('home_recent_history_section'),
            children: recentHistory
                .map(
                  (entry) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _HistoryListRow(
                      entry: entry,
                      onTap: () => onPlaySolo(entry.descriptor),
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _buildSearchResultsHeader(
    CadenceTokens tokens,
    String query,
    int count,
  ) {
    return Row(
      children: [
        Icon(Icons.search_rounded, size: 16, color: tokens.modePalette.accentSoft),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '本地插件搜索「$query」($count)',
            style: CadenceTypography.titleSection(tokens),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: onClearSearch,
          child: const Text('清除'),
        ),
      ],
    );
  }

  Widget _buildEmptySearchState(CadenceTokens tokens, String query) {
    return Container(
      key: const ValueKey('home_empty_search_state'),
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '未在已加载本地插件中找到「$query」',
            style: CadenceTypography.bodyCompact(tokens),
          ),
          const SizedBox(height: 6),
          Text(
            '可尝试搜索“Big Buck Bunny”、“Sintel”或“MockVOD”，或打开插件中心订阅更多仓库。',
            style: CadenceTypography.labelCaption(tokens),
          ),
          if (onOpenPluginTab != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onOpenPluginTab,
              icon: const Icon(Icons.extension_rounded, size: 16),
              label: const Text('前往插件中心搜片'),
            ),
          ],
        ],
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
    final tokens = context.cadence;
    final solo = CadenceModePalette.solo;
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

    return Material(
      key: ValueKey('home_history_item_${media.epId}'),
      color: tokens.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: solo.accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: solo.accentBorder),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: solo.accent,
                  size: 20,
                ),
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
                            style: CadenceTypography.bodyCompact(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeLabel,
                          style: CadenceTypography.tabular(
                            CadenceTypography.labelCaption(
                              tokens,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      media.episodeTitle.isNotEmpty
                          ? '${media.episodeTitle} · ${media.pluginId}'
                          : media.pluginId,
                      style: CadenceTypography.labelMicro(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(tokens.radiusPill),
                      child: LinearProgressIndicator(
                        value: entry.progressFraction,
                        minHeight: 3,
                        backgroundColor: tokens.borderDefault,
                        valueColor: AlwaysStoppedAnimation<Color>(solo.accent),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '续播',
                style: CadenceTypography.labelCaption(
                  tokens,
                  color: solo.accentSoft,
                ),
              ),
            ],
          ),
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
    final tokens = context.cadence;
    final soloPalette = CadenceModePalette.solo;
    final hasHistory = savedSoloMedia != null;
    final activeMedia =
        savedSoloMedia ?? LocalCatalogItem.builtInCatalog.first.descriptor;

    final currentPos = Duration(milliseconds: activeMedia.startPositionMs);
    final estTotal = estimatedDuration ?? const Duration(minutes: 9, seconds: 56);
    final progress = hasHistory && estTotal.inMilliseconds > 0
        ? (activeMedia.startPositionMs / estTotal.inMilliseconds).clamp(0.04, 0.98)
        : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 460;
          final poster = _CinemaThumb(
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
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: soloPalette.accentSurface,
                      borderRadius: BorderRadius.circular(tokens.radiusPill),
                      border: Border.all(color: soloPalette.accentBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.person_rounded,
                          size: 13,
                          color: soloPalette.accentSoft,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          hasHistory ? '单人续播 · 本地进度' : '单人独看 · 零服务器门槛',
                          style: CadenceTypography.labelMicro(
                            tokens,
                            color: soloPalette.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (activeMedia.episodeTitle.isNotEmpty)
                    Text(
                      activeMedia.episodeTitle,
                      style: CadenceTypography.labelCaption(tokens),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                activeMedia.title,
                style: CadenceTypography.titleCard(tokens),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Text(
                hasHistory
                    ? '离线自动落盘本机进度；播放途中随时点右上角「拉人同看」不断流热升级为双人或多人房。'
                    : '无需配置同步中转服即可直接用本地插件播放；看至精彩处随时可无缝拉伴侣或好友进房。',
                style: CadenceTypography.labelCaption(tokens),
              ),
              if (hasHistory) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(tokens.radiusPill),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: tokens.borderDefault,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            soloPalette.accent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${CadenceTypography.formatDuration(currentPos)} / ${CadenceTypography.formatDuration(estTotal)}',
                      style: CadenceTypography.tabular(
                        CadenceTypography.labelCaption(
                          tokens,
                          color: tokens.textPrimary,
                        ),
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
                    style: FilledButton.styleFrom(
                      backgroundColor: soloPalette.accent,
                      foregroundColor: tokens.textOnAccent,
                    ),
                    onPressed: () => onPlaySolo(activeMedia),
                    icon: const Icon(Icons.play_arrow_rounded, size: 19),
                    label: Text(hasHistory ? '继续单人观看' : '立即单人播放'),
                  ),
                  if (hasHistory)
                    OutlinedButton.icon(
                      onPressed: () => onPlaySolo(
                        LocalCatalogItem.builtInCatalog.first.descriptor,
                      ),
                      icon: const Icon(Icons.replay_rounded, size: 16),
                      label: const Text('从头播放测试片'),
                    ),
                  if (onOpenPluginTab != null)
                    OutlinedButton.icon(
                      onPressed: onOpenPluginTab,
                      icon: const Icon(Icons.extension_rounded, size: 16),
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
                SizedBox(height: 124, width: double.infinity, child: poster),
                const SizedBox(height: 16),
                info,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 156, height: 112, child: poster),
              const SizedBox(width: 18),
              Expanded(child: info),
            ],
          );
        },
      ),
    );
  }
}

class _CinemaThumb extends StatelessWidget {
  final bool isResume;
  final String sourceLabel;

  const _CinemaThumb({
    required this.isResume,
    required this.sourceLabel,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceCinema,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: tokens.borderDefault),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF171B22), Color(0xFF0A0B0E)],
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: CadenceModePalette.solo.accentSurface,
                shape: BoxShape.circle,
                border: Border.all(color: CadenceModePalette.solo.accentBorder),
              ),
              child: Icon(
                isResume ? Icons.play_arrow_rounded : Icons.movie_filter_rounded,
                color: CadenceModePalette.solo.accent,
                size: 24,
              ),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: tokens.overlayHud,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Text(
                sourceLabel,
                style: CadenceTypography.labelMicro(
                  tokens,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CatalogListRow extends StatelessWidget {
  final LocalCatalogItem item;
  final VoidCallback onTap;

  const _CatalogListRow({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Material(
      color: tokens.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: CadenceModePalette.solo.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.descriptor.title,
                      style: CadenceTypography.bodyCompact(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${item.descriptor.episodeTitle} · ${item.subtitle}',
                      style: CadenceTypography.labelMicro(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    CadenceTypography.formatDuration(item.duration),
                    style: CadenceTypography.tabular(
                      CadenceTypography.labelCaption(tokens),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.sourceLabel,
                    style: CadenceTypography.labelMicro(
                      tokens,
                      color: CadenceModePalette.solo.accentSoft,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactMediaTile extends StatelessWidget {
  final LocalCatalogItem item;
  final VoidCallback onTap;

  const _CompactMediaTile({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Material(
      color: tokens.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.sourceLabel,
                      style: CadenceTypography.labelMicro(
                        tokens,
                        color: CadenceModePalette.solo.accentSoft,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    CadenceTypography.formatDuration(item.duration),
                    style: CadenceTypography.tabular(
                      CadenceTypography.labelMicro(tokens),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                item.descriptor.title,
                style: CadenceTypography.bodyCompact(tokens),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                item.descriptor.episodeTitle,
                style: CadenceTypography.labelMicro(tokens),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
