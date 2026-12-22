import '../../core/plugin/plugin_models.dart';
import '../../core/protocol/ws_models.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import 'widgets/mihon_detail_components.dart';
import 'widgets/mihon_poster_card.dart';
import 'widgets/solo_hero_section.dart';

/// Unified Mihon-grade Video Detail Page mirroring [ComicDetailPage]:
/// - Desktop (`>= 900dp`): Native split-pane (fixed `356dp` ambient info + 4-action
///   pane on the left, independently scrollable single-column episode list on the right).
/// - Mobile (`< 900dp`): Soft ambient header + 2:3 cover + 4-action bar + collapsible
///   3-line synopsis + single-column episode list + Extended FAB clearing Android 3-button nav.
class VideoDetailPage extends StatefulWidget {
  final LocalCatalogItem item;
  final bool initialFavorited;
  final String? lastWatchedEpId;
  final Set<String> watchedEpIds;
  final VoidCallback? onToggleFavorite;
  final void Function(SharedMediaDescriptor descriptor, List<PlayLine> lines)
      onPlayEpisode;
  final void Function(SharedMediaDescriptor descriptor, List<PlayLine> lines)?
      onCoWatch;

  const VideoDetailPage({
    super.key,
    required this.item,
    this.initialFavorited = false,
    this.lastWatchedEpId,
    this.watchedEpIds = const {},
    this.onToggleFavorite,
    required this.onPlayEpisode,
    this.onCoWatch,
  });

  @override
  State<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends State<VideoDetailPage> {
  late bool _isFavorited;
  int _selectedLineIndex = 0;
  bool _descending = false;
  bool _unwatchedOnly = false;
  bool _synopsisExpanded = false;

  @override
  void initState() {
    super.initState();
    _isFavorited = widget.initialFavorited;
  }

  PlayLine get _activeLine => widget.item.lines.isEmpty
      ? const PlayLine(name: '默认线路', episodes: [])
      : widget.item.lines[_selectedLineIndex.clamp(0, widget.item.lines.length - 1)];

  List<(int, EpisodeItem)> get _visibleEpisodes {
    final eps = _activeLine.episodes;
    final indexed = <(int, EpisodeItem)>[
      for (var i = 0; i < eps.length; i++) (i, eps[i]),
    ];
    final filtered = _unwatchedOnly
        ? indexed.where((e) => !widget.watchedEpIds.contains(e.$2.epId)).toList()
        : indexed;
    if (_descending) {
      return filtered.reversed.toList();
    }
    return filtered;
  }

  SharedMediaDescriptor _descriptorFor(EpisodeItem ep) {
    final base = widget.item.descriptor;
    return SharedMediaDescriptor(
      pluginId: base.pluginId,
      repoUrl: base.repoUrl,
      mediaId: base.mediaId,
      lineIndex: _selectedLineIndex,
      epId: ep.epId,
      title: base.title,
      episodeTitle: ep.title,
    );
  }

  SharedMediaDescriptor get _primaryDescriptor {
    final lastId = widget.lastWatchedEpId;
    if (lastId != null) {
      for (var li = 0; li < widget.item.lines.length; li++) {
        for (final ep in widget.item.lines[li].episodes) {
          if (ep.epId == lastId) {
            return SharedMediaDescriptor(
              pluginId: widget.item.descriptor.pluginId,
              repoUrl: widget.item.descriptor.repoUrl,
              mediaId: widget.item.descriptor.mediaId,
              lineIndex: li,
              epId: ep.epId,
              title: widget.item.descriptor.title,
              episodeTitle: ep.title,
            );
          }
        }
      }
    }
    return widget.item.descriptor;
  }

  void _toggleFavorite() {
    setState(() => _isFavorited = !_isFavorited);
    widget.onToggleFavorite?.call();
  }

  void _showSourceSheet() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + extraBottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('影片来源与线路', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.layers_outlined),
                  title: Text(widget.item.sourceLabel),
                  subtitle: Text(
                    '插件标识：${widget.item.descriptor.pluginId} · 共 ${widget.item.lines.length} 条线路',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < widget.item.lines.length; i++)
                      ChoiceChip(
                        selected: _selectedLineIndex == i,
                        label: Text(
                          '${widget.item.lines[i].name} (${widget.item.lines[i].episodes.length} 集)',
                        ),
                        onSelected: (_) {
                          setState(() => _selectedLineIndex = i);
                          Navigator.of(sheetCtx).pop();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return _buildDesktopSplitLayout(context);
        }
        return _buildMobileVerticalLayout(context);
      },
    );
  }

  List<MihonDetailAction> _buildActions(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasProgress = widget.lastWatchedEpId != null;
    return [
      MihonDetailAction(
        buttonKey: const ValueKey('video_detail_fav_btn'),
        icon: _isFavorited ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
        label: _isFavorited ? '在书架' : '收藏',
        highlighted: _isFavorited,
        highlightColor: colorScheme.tertiary,
        onTap: _toggleFavorite,
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('video_detail_primary_play_btn'),
        icon: Icons.play_arrow_rounded,
        label: hasProgress ? '继续' : '开始',
        highlighted: true,
        onTap: () => widget.onPlayEpisode(_primaryDescriptor, widget.item.lines),
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('video_detail_invite_btn'),
        icon: Icons.people_outline_rounded,
        label: '一起看',
        onTap: widget.onCoWatch == null
            ? null
            : () => widget.onCoWatch!(_primaryDescriptor, widget.item.lines),
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('video_detail_source_btn'),
        icon: Icons.layers_outlined,
        label: '来源',
        onTap: _showSourceSheet,
      ),
    ];
  }

  Widget _buildDesktopSplitLayout(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final (ambientStart, ambientEnd, _, _) =
        videoPosterPaletteFor(widget.item.descriptor.mediaId);
    final episodes = _visibleEpisodes;
    final hasProgress = widget.lastWatchedEpId != null;

    return Scaffold(
      key: const ValueKey('video_detail_desktop_layout'),
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    TextButton.icon(
                      key: const ValueKey('video_detail_back_btn'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      label: const Text('返回'),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: () => widget.onPlayEpisode(
                        _primaryDescriptor,
                        widget.item.lines,
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 19),
                      label: Text(hasProgress ? '继续观看' : '开始观看'),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: const ValueKey('video_detail_desktop_left_pane'),
                    width: 356,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: colorScheme.outlineVariant
                                .withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                      child: SingleChildScrollView(
                        child: Stack(
                          children: [
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: MihonAmbientBackdrop(
                                startColor: ambientStart,
                                endColor: ambientEnd,
                                height: 180,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: SizedBox(
                                          width: 112,
                                          height: 168,
                                          child: VideoPosterArtwork(
                                            mediaId:
                                                widget.item.descriptor.mediaId,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const SizedBox(height: 4),
                                            Text(
                                              widget.item.descriptor.title,
                                              style: theme.textTheme.titleLarge,
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              '${widget.item.year} · ${widget.item.sourceLabel}',
                                              style: theme.textTheme.bodySmall,
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              '片长 ${CadenceTypography.formatDuration(widget.item.duration)} · ${widget.item.lines.length} 条线路',
                                              style: CadenceTypography.tabular(
                                                theme.textTheme.bodySmall ??
                                                    const TextStyle(),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  MihonDetailActionBar(
                                    actions: _buildActions(context),
                                  ),
                                  if (widget.item.subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    MihonCollapsibleSynopsis(
                                      text: widget.item.subtitle,
                                      expanded: _synopsisExpanded,
                                      onToggle: () => setState(
                                        () => _synopsisExpanded =
                                            !_synopsisExpanded,
                                      ),
                                    ),
                                  ],
                                  if (widget.item.tags.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    MihonTagWrap(tags: widget.item.tags),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    key: const ValueKey('video_detail_desktop_right_pane'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 20, 12),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '共 ${_activeLine.episodes.length} 集',
                                    style: CadenceTypography.tabular(
                                      theme.textTheme.titleMedium ??
                                          const TextStyle(),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  MihonInlineFilterPills(
                                    unreadOnly: _unwatchedOnly,
                                    unreadLabel: '未看',
                                    onChanged: (v) =>
                                        setState(() => _unwatchedOnly = v),
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.item.lines.length > 1) ...[
                                    for (var i = 0;
                                        i < widget.item.lines.length;
                                        i++) ...[
                                      ChoiceChip(
                                        selected: _selectedLineIndex == i,
                                        label: Text(widget.item.lines[i].name),
                                        visualDensity: VisualDensity.compact,
                                        onSelected: (_) => setState(
                                          () => _selectedLineIndex = i,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                  ],
                                  TextButton.icon(
                                    key: const ValueKey('video_detail_sort_btn'),
                                    onPressed: () => setState(
                                      () => _descending = !_descending,
                                    ),
                                    icon: const Icon(
                                      Icons.swap_vert_rounded,
                                      size: 18,
                                    ),
                                    label: Text(_descending ? '倒序' : '正序'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            itemCount: episodes.length,
                            separatorBuilder: (_, __) => const Divider(
                              height: 1,
                              indent: 14,
                              endIndent: 14,
                            ),
                            itemBuilder: (context, index) {
                              final (epIdx, ep) = episodes[index];
                              final isWatched =
                                  widget.watchedEpIds.contains(ep.epId);
                              final isCurrent =
                                  widget.lastWatchedEpId == ep.epId;
                              return MihonListRow(
                                rowKey: ValueKey('video_episode_row_${ep.epId}'),
                                title: ep.title,
                                subtitle: isCurrent
                                    ? '上次观看到此集'
                                    : isWatched
                                        ? '已看'
                                        : _activeLine.name,
                                trailingDate:
                                    'EP ${(epIdx + 1).toString().padLeft(2, '0')}',
                                isCompleted: isWatched,
                                isCurrent: isCurrent,
                                onTap: () => widget.onPlayEpisode(
                                  _descriptorFor(ep),
                                  widget.item.lines,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileVerticalLayout(BuildContext context) {
    final theme = Theme.of(context);
    final extraBottom = cadenceExtraBottomClearance(context);
    final (ambientStart, ambientEnd, _, _) =
        videoPosterPaletteFor(widget.item.descriptor.mediaId);
    final episodes = _visibleEpisodes;
    final hasProgress = widget.lastWatchedEpId != null;

    return Scaffold(
      key: const ValueKey('video_detail_mobile_layout'),
      body: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: MihonAmbientBackdrop(
                        startColor: ambientStart,
                        endColor: ambientEnd,
                        height: 230,
                      ),
                    ),
                    SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  key: const ValueKey('video_detail_back_btn'),
                                  tooltip: '返回',
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                  icon: const Icon(Icons.arrow_back_rounded),
                                ),
                                const Spacer(),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 100,
                                    height: 150,
                                    child: VideoPosterArtwork(
                                      mediaId: widget.item.descriptor.mediaId,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const SizedBox(height: 6),
                                      Text(
                                        widget.item.descriptor.title,
                                        style: theme.textTheme.titleLarge,
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '${widget.item.year} · ${widget.item.sourceLabel}',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '片长 ${CadenceTypography.formatDuration(widget.item.duration)}',
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.bodySmall ??
                                              const TextStyle(),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            MihonDetailActionBar(
                              actions: _buildActions(context),
                            ),
                            if (widget.item.subtitle.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              MihonCollapsibleSynopsis(
                                text: widget.item.subtitle,
                                expanded: _synopsisExpanded,
                                onToggle: () => setState(
                                  () => _synopsisExpanded = !_synopsisExpanded,
                                ),
                              ),
                            ],
                            if (widget.item.tags.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              MihonTagWrap(tags: widget.item.tags),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.item.lines.length > 1) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (var i = 0; i < widget.item.lines.length; i++)
                              ChoiceChip(
                                selected: _selectedLineIndex == i,
                                label: Text(widget.item.lines[i].name),
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) =>
                                    setState(() => _selectedLineIndex = i),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      Row(
                        children: [
                          Text(
                            '共 ${_activeLine.episodes.length} 集',
                            style: CadenceTypography.tabular(
                              theme.textTheme.titleMedium ?? const TextStyle(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          MihonInlineFilterPills(
                            unreadOnly: _unwatchedOnly,
                            unreadLabel: '未看',
                            onChanged: (v) =>
                                setState(() => _unwatchedOnly = v),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            key: const ValueKey('video_detail_sort_btn'),
                            onPressed: () =>
                                setState(() => _descending = !_descending),
                            icon: const Icon(Icons.swap_vert_rounded, size: 18),
                            label: Text(_descending ? '倒序' : '正序'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(10, 0, 10, 96 + extraBottom),
                sliver: SliverList.separated(
                  itemCount: episodes.length,
                  separatorBuilder: (_, __) => const Divider(
                    height: 1,
                    indent: 14,
                    endIndent: 14,
                  ),
                  itemBuilder: (context, index) {
                    final (epIdx, ep) = episodes[index];
                    final isWatched = widget.watchedEpIds.contains(ep.epId);
                    final isCurrent = widget.lastWatchedEpId == ep.epId;
                    return MihonListRow(
                      rowKey: ValueKey('video_episode_row_${ep.epId}'),
                      title: ep.title,
                      subtitle: isCurrent
                          ? '上次观看到此集'
                          : isWatched
                              ? '已看'
                              : _activeLine.name,
                      trailingDate:
                          'EP ${(epIdx + 1).toString().padLeft(2, '0')}',
                      isCompleted: isWatched,
                      isCurrent: isCurrent,
                      onTap: () => widget.onPlayEpisode(
                        _descriptorFor(ep),
                        widget.item.lines,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          Positioned(
            right: 16,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 16 + extraBottom),
                child: FloatingActionButton.extended(
                  key: const ValueKey('video_detail_mobile_play_fab'),
                  onPressed: () => widget.onPlayEpisode(
                    _primaryDescriptor,
                    widget.item.lines,
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(hasProgress ? '继续观看' : '开始观看'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
