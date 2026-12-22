import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/solo_hero_section.dart';

/// Refined adaptive episode & play-line selector drawer (right slide panel on
/// desktop, rounded bottom sheet on mobile) blending cleanly with Light & Dark.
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
  final bool isSidePanel;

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
    this.isSidePanel = true,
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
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
        color: colorScheme.surface,
        border: widget.isSidePanel
            ? Border(left: BorderSide(color: colorScheme.outlineVariant))
            : Border(top: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: SafeArea(
        top: widget.isSidePanel,
        left: !widget.isSidePanel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.isSidePanel)
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 34,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                widget.isSidePanel ? 12 : 8,
                8,
                8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEmptyRoomMode ? '选择影片' : '选集',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (hasMedia) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.currentMedia!.title,
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.onOpenPluginSearch != null &&
                      widget.canControl &&
                      !isEmptyRoomMode)
                    IconButton(
                      tooltip: '搜索片源',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: widget.onOpenPluginSearch,
                      icon: const Icon(Icons.search_rounded, size: 20),
                    ),
                  IconButton(
                    tooltip: '关闭',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            if (!widget.canControl)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '当前为房主控场，仅房主可切换选集',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
            if (isEmptyRoomMode) ...[
              const Divider(height: 1),
              Expanded(child: _buildEmptyRoomPicker(context)),
            ] else ...[
              if (widget.lines.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (int i = 0; i < widget.lines.length; i++)
                        ChoiceChip(
                          key: ValueKey('episode_line_chip_$i'),
                          selected: i == safeLineIndex,
                          label: Text(widget.lines[i].name),
                          onSelected: (_) =>
                              setState(() => _selectedLineIndex = i),
                        ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: activeLine.episodes.isEmpty
                    ? Center(
                        child: Text(
                          '暂无可选剧集',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          16,
                          16,
                          16 + cadenceExtraBottomClearance(context),
                        ),
                        itemCount: activeLine.episodes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final ep = activeLine.episodes[idx];
                          final isCurrent = hasMedia &&
                              ep.epId == currentEpId &&
                              safeLineIndex == widget.currentMedia!.lineIndex;

                          return Material(
                            color: isCurrent
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: isCurrent
                                    ? colorScheme.primary.withValues(alpha: 0.5)
                                    : colorScheme.outlineVariant,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey('episode_item_${ep.epId}'),
                              onTap: widget.canControl
                                  ? () => widget.onSelectEpisode(
                                        safeLineIndex,
                                        ep,
                                      )
                                  : null,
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
                                            ? colorScheme.primary
                                            : colorScheme.surfaceContainer,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        (idx + 1).toString().padLeft(2, '0'),
                                        style: CadenceTypography.tabular(
                                          (theme.textTheme.labelSmall ??
                                                  const TextStyle())
                                              .copyWith(
                                            color: isCurrent
                                                ? colorScheme.onPrimary
                                                : colorScheme.onSurfaceVariant,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        ep.title,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          color: isCurrent
                                              ? colorScheme.onPrimaryContainer
                                              : colorScheme.onSurface,
                                          fontWeight: isCurrent
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (isCurrent)
                                      Icon(
                                        Icons.equalizer_rounded,
                                        size: 18,
                                        color: colorScheme.primary,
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

  Widget _buildEmptyRoomPicker(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListView(
      key: const ValueKey('episode_empty_room_guide'),
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + cadenceExtraBottomClearance(context),
      ),
      children: [
        if (widget.onOpenPluginSearch != null && widget.canControl) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              key: const ValueKey('episode_empty_search_plugin_btn'),
              onPressed: widget.onOpenPluginSearch,
              icon: const Icon(Icons.search_rounded, size: 17),
              label: const Text('搜索片源'),
            ),
          ),
          const SizedBox(height: 20),
        ],
        Text(
          '精选片库',
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: 10),
        for (final item in widget.quickCatalog) ...[
          Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: ValueKey('episode_catalog_item_${item.descriptor.mediaId}'),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              onTap: widget.canControl && widget.onSelectCatalogMedia != null
                  ? () => widget.onSelectCatalogMedia!(
                        item.descriptor,
                        item.lines,
                      )
                  : null,
              leading: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 19,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              title: Text(
                item.descriptor.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${item.totalEpisodeCount} 集 · ${item.lines.length} 条线路',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}
