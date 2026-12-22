import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Adaptive episode & play-line selector drawer/panel.
/// Renders as a 360dp side panel on desktop/tablet and a dark bottom sheet on mobile
/// while keeping the underlying video mounted and playing.
class EpisodeSelectorPanel extends StatefulWidget {
  final List<PlayLine> lines;
  final SharedMediaDescriptor? currentMedia;
  final bool canControl;
  final VoidCallback onClose;
  final void Function(int lineIndex, EpisodeItem episode) onSelectEpisode;

  const EpisodeSelectorPanel({
    super.key,
    required this.lines,
    required this.currentMedia,
    required this.canControl,
    required this.onClose,
    required this.onSelectEpisode,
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
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final accent = tokens.modePalette.accent;
    final activeLine = widget.lines.isEmpty
        ? const PlayLine(name: '默认线路', episodes: [])
        : widget.lines[_selectedLineIndex];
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
                          '选集与线路',
                          style: CadenceTypography.titleCard(tokens),
                        ),
                        if (widget.currentMedia != null)
                          Text(
                            widget.currentMedia!.title,
                            style: CadenceTypography.labelMicro(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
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
                        selected: i == _selectedLineIndex,
                        label: Text(
                          widget.lines[i].name,
                          style: CadenceTypography.labelCaption(
                            tokens,
                            color: i == _selectedLineIndex
                                ? tokens.textOnAccent
                                : tokens.textPrimary,
                          ),
                        ),
                        selectedColor: accent,
                        backgroundColor: tokens.surfaceInput,
                        side: BorderSide(
                          color: i == _selectedLineIndex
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
                        final isCurrent = ep.epId == currentEpId &&
                            _selectedLineIndex ==
                                (widget.currentMedia?.lineIndex ?? 0);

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
                                      _selectedLineIndex,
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
        ),
      ),
    );
  }
}
