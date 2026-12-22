import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/solo_hero_section.dart';

/// Adaptive episode & play-line selector drawer/panel.
/// Renders as a 360dp side panel on desktop/tablet and a dark bottom sheet on mobile
/// while keeping the underlying video mounted and playing.
class EpisodeSelectorPanel extends StatefulWidget {
  final List<PlayLine> lines;
  final SharedMediaDescriptor? currentMedia;
  final bool canControl;
  final VoidCallback onClose;
  final void Function(int lineIndex, EpisodeItem episode) onSelectEpisode;
  final List<LocalCatalogItem> quickCatalog;
  final void Function(SharedMediaDescriptor descriptor, List<PlayLine> lines)?
      onSelectCatalogMedia;
  final VoidCallback? onOpenPluginSearch;

  const EpisodeSelectorPanel({
    super.key,
    required this.lines,
    required this.currentMedia,
    required this.canControl,
    required this.onClose,
    required this.onSelectEpisode,
    this.quickCatalog = LocalCatalogItem.builtInCatalog,
    this.onSelectCatalogMedia,
    this.onOpenPluginSearch,
  });

  @override
  State<EpisodeSelectorPanel> createState() => _EpisodeSelectorPanelState();
}

class _EpisodeSelectorPanelState extends State<EpisodeSelectorPanel> {
  late int _selectedLineIndex;

  @override
  void initState() {
    super.initState();
    final initial = widget.currentMedia?.lineIndex ?? 0;
    _selectedLineIndex =
        initial >= 0 && initial < widget.lines.length ? initial : 0;
  }

  @override
  void didUpdateWidget(covariant EpisodeSelectorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lines.isEmpty) {
      _selectedLineIndex = 0;
    } else if (_selectedLineIndex >= widget.lines.length) {
      final preferred = widget.currentMedia?.lineIndex ?? 0;
      _selectedLineIndex =
          preferred >= 0 && preferred < widget.lines.length ? preferred : 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final accent = tokens.modePalette.accent;
    final hasMedia = widget.currentMedia != null;
    final isEmptyRoomMode = !hasMedia && widget.lines.isEmpty;
    final safeLineIndex = widget.lines.isEmpty
        ? 0
        : _selectedLineIndex.clamp(0, widget.lines.length - 1);
    final activeLine = widget.lines.isEmpty
        ? const PlayLine(name: '默认线路', episodes: [])
        : widget.lines[safeLineIndex];
    final currentEpId = widget.currentMedia?.epId ?? '';

    return Container(
      key: const ValueKey('watch_episode_selector_panel'),
      decoration: BoxDecoration(
        color: tokens.overlayHudStrong,
        border: Border(left: BorderSide(color: tokens.borderDefault)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Icon(Icons.playlist_play_rounded, size: 20, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEmptyRoomMode ? '选择影片 / 片源' : '选集与线路',
                          style: CadenceTypography.titleCard(tokens),
                        ),
                        if (hasMedia)
                          Text(
                            widget.currentMedia!.title,
                            style: CadenceTypography.labelMicro(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        else
                          Text(
                            '尚未选片',
                            style: CadenceTypography.labelMicro(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (widget.onOpenPluginSearch != null &&
                      widget.canControl &&
                      !isEmptyRoomMode)
                    IconButton(
                      tooltip: '搜索更换片源',
                      onPressed: widget.onOpenPluginSearch,
                      icon: Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: tokens.textSecondary,
                      ),
                    ),
                  IconButton(
                    tooltip: '关闭面板',
                    onPressed: widget.onClose,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),

            if (!widget.canControl)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.semanticWarning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(
                      color: tokens.semanticWarning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    '当前为房主控场模式，仅房主可切换房间剧集与线路',
                    style: CadenceTypography.labelMicro(
                      tokens,
                      color: tokens.semanticWarning,
                    ),
                  ),
                ),
              ),

            if (isEmptyRoomMode) ...[
              Divider(height: 1, color: tokens.borderSubtle),
              Expanded(
                child: _buildEmptyRoomPicker(tokens, accent),
              ),
            ] else ...[
              // PlayLine switcher pills
              if (widget.lines.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (int i = 0; i < widget.lines.length; i++)
                        ChoiceChip(
                          key: ValueKey('episode_line_chip_$i'),
                          selected: i == safeLineIndex,
                          label: Text(
                            widget.lines[i].name,
                            style: CadenceTypography.labelCaption(
                              tokens,
                              color: i == safeLineIndex
                                  ? tokens.textOnAccent
                                  : tokens.textPrimary,
                            ),
                          ),
                          selectedColor: accent,
                          backgroundColor: tokens.surfaceInput,
                          side: BorderSide(
                            color: i == safeLineIndex
                                ? accent
                                : tokens.borderSubtle,
                          ),
                          onSelected: (_) =>
                              setState(() => _selectedLineIndex = i),
                        ),
                    ],
                  ),
                ),

              const SizedBox(height: 12),
              Divider(height: 1, color: tokens.borderSubtle),

              // Episode list
              Expanded(
                child: activeLine.episodes.isEmpty
                    ? Center(
                        child: Text(
                          '当前线路暂无可选剧集',
                          style: CadenceTypography.labelCaption(tokens),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: activeLine.episodes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final ep = activeLine.episodes[idx];
                          final isCurrent = hasMedia &&
                              ep.epId == currentEpId &&
                              safeLineIndex == widget.currentMedia!.lineIndex;

                          return Material(
                            color: isCurrent
                                ? tokens.modePalette.accentSurface
                                : tokens.surfaceCard,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(tokens.radiusControl),
                              side: BorderSide(
                                color: isCurrent
                                    ? tokens.modePalette.accentBorder
                                    : tokens.borderSubtle,
                              ),
                            ),
                            child: InkWell(
                              key: ValueKey('episode_item_${ep.epId}'),
                              onTap: widget.canControl
                                  ? () => widget.onSelectEpisode(
                                        safeLineIndex,
                                        ep,
                                      )
                                  : null,
                              borderRadius:
                                  BorderRadius.circular(tokens.radiusControl),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 26,
                                      height: 26,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? accent
                                            : tokens.surfaceInput,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        (idx + 1).toString().padLeft(2, '0'),
                                        style: CadenceTypography.tabular(
                                          CadenceTypography.labelMicro(
                                            tokens,
                                            color: isCurrent
                                                ? tokens.textOnAccent
                                                : tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        ep.title,
                                        style: CadenceTypography.bodyCompact(
                                          tokens,
                                          color: isCurrent
                                              ? accent
                                              : tokens.textPrimary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (isCurrent)
                                      Icon(
                                        Icons.equalizer_rounded,
                                        size: 16,
                                        color: accent,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyRoomPicker(CadenceTokens tokens, Color accent) {
    return ListView(
      key: const ValueKey('episode_empty_room_guide'),
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceCard,
            borderRadius: BorderRadius.circular(tokens.radiusControl),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前房间尚未选片',
                style: CadenceTypography.bodyCompact(tokens),
              ),
              const SizedBox(height: 4),
              Text(
                widget.canControl
                    ? '可搜索已订阅插件片源，或直接从下方内置演示片库挑选影片开始同看。'
                    : '等待房主选片后，此处将自动展示当前剧集的线路与选集列表。',
                style: CadenceTypography.labelMicro(tokens),
              ),
              if (widget.onOpenPluginSearch != null && widget.canControl) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('episode_empty_search_plugin_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: tokens.textOnAccent,
                    ),
                    onPressed: widget.onOpenPluginSearch,
                    icon: const Icon(Icons.search_rounded, size: 17),
                    label: const Text('打开插件中心搜索片源'),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '内置演示片库（点击直接选片）',
          style: CadenceTypography.labelMicro(tokens),
        ),
        const SizedBox(height: 8),
        for (final item in widget.quickCatalog) ...[
          Material(
            color: tokens.surfaceCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              side: BorderSide(color: tokens.borderSubtle),
            ),
            child: InkWell(
              key: ValueKey('episode_catalog_item_${item.descriptor.mediaId}'),
              onTap: widget.canControl && widget.onSelectCatalogMedia != null
                  ? () => widget.onSelectCatalogMedia!(
                        item.descriptor,
                        item.lines,
                      )
                  : null,
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: tokens.surfaceInput,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 18,
                        color: widget.canControl ? accent : tokens.textMuted,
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
                          const SizedBox(height: 2),
                          Text(
                            '${item.lines.length} 条线路 · ${item.descriptor.episodeTitle}',
                            style: CadenceTypography.labelMicro(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}
