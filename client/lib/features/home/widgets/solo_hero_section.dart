import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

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
      ],
    ),
  ];

  static List<PlayLine> linesForMedia(String mediaId) {
    for (final item in builtInCatalog) {
      if (item.descriptor.mediaId == mediaId) return item.lines;
    }
    return builtInCatalog.first.lines;
  }
}

/// Solo Local-First primary viewing area: Hero resume/onboarding card,
/// instant plugin search results, and recent local catalog strip.
class SoloHeroSection extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final String searchQuery;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
  final VoidCallback onClearSearch;
  final VoidCallback? onOpenPluginTab;

  const SoloHeroSection({
    super.key,
    required this.savedSoloMedia,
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
          savedSoloMedia: savedSoloMedia,
          onPlaySolo: onPlaySolo,
          onOpenPluginTab: onOpenPluginTab,
        ),

        const SizedBox(height: 28),

        // Local catalog / recent watch strip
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
                '本地片源与最近观看',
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
            '可尝试搜索“Big Buck Bunny”、“Sintel”或“MockVOD”，或在插件源页导入自定义仓库。',
            style: CadenceTypography.labelCaption(tokens),
          ),
        ],
      ),
    );
  }
}

class _SoloPrimaryCard extends StatelessWidget {
  final SharedMediaDescriptor? savedSoloMedia;
  final ValueChanged<SharedMediaDescriptor> onPlaySolo;
  final VoidCallback? onOpenPluginTab;

  const _SoloPrimaryCard({
    required this.savedSoloMedia,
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
    const estTotal = Duration(minutes: 9, seconds: 56);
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
                    )
                  else if (onOpenPluginTab != null)
                    OutlinedButton.icon(
                      onPressed: onOpenPluginTab,
                      icon: const Icon(Icons.extension_rounded, size: 16),
                      label: const Text('管理本地插件源'),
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
