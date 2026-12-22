import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/solo_hero_section.dart';

/// Adaptive episode & play-line selector panel built with native Material 3
/// components so Light and Dark themes stay clean, high-contrast, and native.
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
        border: Border(left: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.playlist_play_rounded,
                    size: 22,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEmptyRoomMode ? '选择影片 / 片源' : '选集与线路',
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          hasMedia ? widget.currentMedia!.title : '尚未选片',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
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
                      icon: const Icon(Icons.search_rounded, size: 20),
                    ),
                  IconButton(
                    tooltip: '关闭面板',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            if (!widget.canControl)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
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
                    '当前为房主控场模式，仅房主可切换房间剧集与线路',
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
                  padding: const EdgeInsets.symmetric(horizontal: 16),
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
              const SizedBox(height: 12),
              const Divider(height: 1),
              Expanded(
                child: activeLine.episodes.isEmpty
                    ? Center(
                        child: Text(
                          '当前线路暂无可选剧集',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: activeLine.episodes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final ep = activeLine.episodes[idx];
                          final isCurrent = hasMedia &&
                              ep.epId == currentEpId &&
                              safeLineIndex == widget.currentMedia!.lineIndex;

                          return Card(
                            elevation: 0,
                            color: isCurrent
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: isCurrent
                                    ? colorScheme.primary
                                    : colorScheme.outlineVariant,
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
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 28,
                                      height: 28,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? colorScheme.primary
                                            : colorScheme
                                                .surfaceContainerHighest,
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
      padding: const EdgeInsets.all(16),
      children: [
        Card.filled(
          color: colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('当前房间尚未选片', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  widget.canControl
                      ? '可搜索已订阅插件片源，或直接从下方内置演示片库挑选影片开始同看。'
                      : '等待房主选片后，此处将自动展示当前剧集的线路与选集列表。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (widget.onOpenPluginSearch != null && widget.canControl) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey('episode_empty_search_plugin_btn'),
                      onPressed: widget.onOpenPluginSearch,
                      icon: const Icon(Icons.search_rounded, size: 17),
                      label: const Text('打开插件中心搜索片源'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '内置演示片库（点击直接选片）',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (final item in widget.quickCatalog) ...[
          Card.outlined(
            child: ListTile(
              key: ValueKey('episode_catalog_item_${item.descriptor.mediaId}'),
              onTap: widget.canControl && widget.onSelectCatalogMedia != null
                  ? () => widget.onSelectCatalogMedia!(
                        item.descriptor,
                        item.lines,
                      )
                  : null,
              leading: CircleAvatar(
                radius: 17,
                backgroundColor: colorScheme.primaryContainer,
                foregroundColor: colorScheme.onPrimaryContainer,
                child: const Icon(Icons.play_arrow_rounded, size: 18),
              ),
              title: Text(
                item.descriptor.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${item.lines.length} 条线路 · ${item.descriptor.episodeTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}
