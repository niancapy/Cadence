import 'package:flutter/foundation.dart' show ValueListenable;

import '../../core/plugin/plugin_models.dart';
import '../../core/protocol/ws_models.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../plugins/plugin_hub_controller.dart';
import '../plugins/widgets/extension_meta_badges.dart';
import 'solo_history_controller.dart';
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
  final ValueListenable<List<SoloHistoryEntry>>? historyListenable;
  final PluginHubController? pluginHub;
  final bool showNsfw;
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
    this.historyListenable,
    this.pluginHub,
    this.showNsfw = false,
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
  bool _userManuallySelectedLine = false;
  bool _descending = false;
  bool _unwatchedOnly = false;
  bool _synopsisExpanded = false;

  String? _lastWatchedEpId;
  int? _lastWatchedLineIndex;
  int _lastWatchedPositionMs = 0;
  Set<String> _watchedEpIds = const {};
  ModalRoute<dynamic>? _ownRoute;
  BuildContext? _sourceSheetContext;
  bool _revocationPopScheduled = false;

  @override
  void initState() {
    super.initState();
    _isFavorited = widget.initialFavorited;
    _lastWatchedEpId = widget.lastWatchedEpId;
    _watchedEpIds = Set<String>.from(widget.watchedEpIds);
    _syncHistoryFromListenable(initial: true);
    widget.historyListenable?.addListener(_onHistoryChanged);
    widget.pluginHub?.addListener(_onPluginHubChanged);
    _selectInitialLineFromHistory();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownRoute = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(covariant VideoDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.historyListenable != widget.historyListenable) {
      oldWidget.historyListenable?.removeListener(_onHistoryChanged);
      widget.historyListenable?.addListener(_onHistoryChanged);
      _syncHistoryFromListenable(initial: false);
    }
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub?.removeListener(_onPluginHubChanged);
      widget.pluginHub?.addListener(_onPluginHubChanged);
    }
  }

  @override
  void dispose() {
    widget.historyListenable?.removeListener(_onHistoryChanged);
    widget.pluginHub?.removeListener(_onPluginHubChanged);
    super.dispose();
  }

  bool get _isBuiltInVideo =>
      widget.item.descriptor.pluginId == PluginManifest.builtInDemoId &&
      widget.item.descriptor.repoUrl.isEmpty;

  PluginManifest? _resolveSourcePlugin() {
    final hub = widget.pluginHub;
    if (hub == null) return null;
    if (_isBuiltInVideo) {
      return PluginHubController.builtInDemoManifest;
    }
    final desc = widget.item.descriptor;
    for (final p in hub.installedPlugins) {
      if (p.id == desc.pluginId && p.repoUrl == desc.repoUrl) {
        return p;
      }
    }
    for (final p in hub.allPlugins) {
      if (p.id == desc.pluginId && p.repoUrl == desc.repoUrl) {
        return p;
      }
    }
    return null;
  }

  PluginManifest? _resolveCatalogPlugin() {
    final hub = widget.pluginHub;
    if (hub == null || _isBuiltInVideo) return null;
    final desc = widget.item.descriptor;
    for (final p in hub.allPlugins) {
      if (p.id == desc.pluginId && p.repoUrl == desc.repoUrl) {
        return p;
      }
    }
    return null;
  }

  bool get _effectiveShowNsfw => widget.pluginHub?.showNsfw ?? widget.showNsfw;

  bool get _isRevokedOrHidden {
    final hub = widget.pluginHub;
    if (hub == null) return false;
    if (_isBuiltInVideo) {
      return !hub.isPluginEnabled(PluginHubController.builtInDemoManifest);
    }
    if (widget.item.sourceIsAdult && !hub.showNsfw) {
      return true;
    }
    final plugin = _resolveSourcePlugin();
    if (plugin == null) return true;
    final catalog = _resolveCatalogPlugin();
    if (catalog != null &&
        (!hub.isPluginEnabled(catalog) || !hub.isVisible(catalog))) {
      return true;
    }
    return !hub.isPluginInstalled(plugin) ||
        !hub.isPluginEnabled(plugin) ||
        !hub.isVisible(plugin);
  }

  void _onPluginHubChanged() {
    if (!mounted) return;
    if (_isRevokedOrHidden) {
      final sheetCtx = _sourceSheetContext;
      if (sheetCtx != null && sheetCtx.mounted) {
        Navigator.of(sheetCtx).pop();
      }
      _sourceSheetContext = null;
      if (!_revocationPopScheduled) {
        _revocationPopScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final route = _ownRoute;
          if (route != null && route.isActive && !route.isFirst) {
            Navigator.of(context).removeRoute(route);
          }
        });
      }
    }
    setState(() {});
  }

  Widget _buildSourceMetaBadges({
    Key? badgeBarKey,
    required String keyPrefix,
    bool compact = true,
  }) {
    final sourcePlugin = _resolveSourcePlugin();
    final effectiveLang = widget.item.sourceLang.isNotEmpty
        ? widget.item.sourceLang
        : (sourcePlugin?.lang ?? 'all');
    final effectiveIsAdult = widget.item.sourceIsAdult ||
        (sourcePlugin != null &&
            (widget.pluginHub?.isEffectivelyAdult(sourcePlugin) ??
                (sourcePlugin.nsfw ||
                    sourcePlugin.contentWarning == 'nsfw')));
    return ExtensionMetaBadges(
      key: badgeBarKey,
      mediaType: 'video',
      lang: effectiveLang,
      isAdult: effectiveIsAdult,
      showNsfw: _effectiveShowNsfw,
      isGuoapp: sourcePlugin?.isGuoapp ?? false,
      isBuiltIn: _isBuiltInVideo,
      isLocal: !_isBuiltInVideo && (sourcePlugin?.isLocalCustom ?? false),
      compact: compact,
      keyPrefix: keyPrefix,
    );
  }

  String _formatPrimaryMetaLine() {
    final parts = <String>[
      if (widget.item.year.trim().isNotEmpty) widget.item.year.trim(),
      if (widget.item.status.trim().isNotEmpty) widget.item.status.trim(),
      if (widget.item.sourceLabel.trim().isNotEmpty)
        widget.item.sourceLabel.trim(),
    ];
    return parts.join(' · ');
  }

  String _formatSecondaryMetaLine({required bool includeLinesWithDuration}) {
    final hasDuration = widget.item.duration > Duration.zero;
    final parts = <String>[
      if (hasDuration)
        '片长 ${CadenceTypography.formatDuration(widget.item.duration)}',
      if (widget.item.lines.isNotEmpty &&
          (includeLinesWithDuration || !hasDuration))
        '${widget.item.lines.length} 条线路',
    ];
    return parts.join(' · ');
  }

  void _onHistoryChanged() {
    if (!mounted) return;
    setState(() {
      _syncHistoryFromListenable(initial: false);
      if (!_userManuallySelectedLine) {
        _selectInitialLineFromHistory();
      }
    });
  }

  void _syncHistoryFromListenable({required bool initial}) {
    final entries = widget.historyListenable?.value;
    if (entries == null) return;
    final matching = entries
        .where(
          (e) =>
              e.descriptor.mediaId == widget.item.descriptor.mediaId &&
              e.descriptor.pluginId == widget.item.descriptor.pluginId &&
              e.descriptor.repoUrl == widget.item.descriptor.repoUrl,
        )
        .toList();
    if (matching.isNotEmpty) {
      final latest = matching.first.descriptor;
      _lastWatchedEpId = latest.epId;
      _lastWatchedLineIndex = latest.lineIndex;
      _lastWatchedPositionMs = latest.startPositionMs;
      _watchedEpIds = matching.map((e) => e.descriptor.epId).toSet();
    } else if (initial) {
      _lastWatchedEpId = widget.lastWatchedEpId;
      _watchedEpIds = Set<String>.from(widget.watchedEpIds);
    }
  }

  void _selectInitialLineFromHistory() {
    final epId = _lastWatchedEpId;
    if (epId == null || widget.item.lines.isEmpty) return;
    final preferredLine = _lastWatchedLineIndex;
    if (preferredLine != null &&
        preferredLine >= 0 &&
        preferredLine < widget.item.lines.length &&
        widget.item.lines[preferredLine].episodes.any((e) => e.epId == epId)) {
      _selectedLineIndex = preferredLine;
      return;
    }
    for (var li = 0; li < widget.item.lines.length; li++) {
      if (widget.item.lines[li].episodes.any((e) => e.epId == epId)) {
        _selectedLineIndex = li;
        return;
      }
    }
  }

  void _selectLine(int index) {
    setState(() {
      _selectedLineIndex = index;
      _userManuallySelectedLine = true;
    });
  }

  PlayLine get _activeLine => widget.item.lines.isEmpty
      ? const PlayLine(name: '默认线路', episodes: [])
      : widget.item.lines[
          _selectedLineIndex.clamp(0, widget.item.lines.length - 1)];

  List<(int, EpisodeItem)> get _visibleEpisodes {
    final eps = _activeLine.episodes;
    final indexed = <(int, EpisodeItem)>[
      for (var i = 0; i < eps.length; i++) (i, eps[i]),
    ];
    final filtered = _unwatchedOnly
        ? indexed.where((e) => !_watchedEpIds.contains(e.$2.epId)).toList()
        : indexed;
    if (_descending) {
      return filtered.reversed.toList();
    }
    return filtered;
  }

  SharedMediaDescriptor _descriptorFor(EpisodeItem ep, {int startPositionMs = 0}) {
    final base = widget.item.descriptor;
    return SharedMediaDescriptor(
      pluginId: base.pluginId,
      repoUrl: base.repoUrl,
      mediaId: base.mediaId,
      lineIndex: _selectedLineIndex,
      epId: ep.epId,
      title: base.title,
      episodeTitle: ep.title,
      startPositionMs: startPositionMs,
    );
  }

  /// Strictly honors the currently selected play line: resumes the last watched
  /// episode on `_activeLine` if present, otherwise starts `_activeLine`'s first
  /// playable episode.
  SharedMediaDescriptor get _primaryDescriptor {
    final activeEpisodes = _activeLine.episodes;
    final lastId = _lastWatchedEpId;
    if (lastId != null) {
      for (final ep in activeEpisodes) {
        if (ep.epId == lastId) {
          return _descriptorFor(
            ep,
            startPositionMs: _lastWatchedPositionMs,
          );
        }
      }
    }
    if (activeEpisodes.isNotEmpty) {
      return _descriptorFor(activeEpisodes.first);
    }
    return widget.item.descriptor;
  }

  bool get _hasProgressOnActiveLine =>
      _lastWatchedEpId != null &&
      _activeLine.episodes.any((e) => e.epId == _lastWatchedEpId);

  void _toggleFavorite() {
    setState(() => _isFavorited = !_isFavorited);
    widget.onToggleFavorite?.call();
  }

  void _showSourceSheet() {
    if (_isRevokedOrHidden) return;
    final scopeKey = PluginHubController.pluginKey(
      widget.item.descriptor.repoUrl,
      widget.item.descriptor.pluginId,
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        _sourceSheetContext = sheetCtx;
        final theme = Theme.of(sheetCtx);
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.85;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              key: const ValueKey('video_source_sheet_scroll'),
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
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildSourceMetaBadges(
                      badgeBarKey:
                          const ValueKey('video_detail_sheet_source_badges'),
                      keyPrefix: 'detail_sheet_$scopeKey',
                      compact: false,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < widget.item.lines.length; i++)
                        ChoiceChip(
                          key: ValueKey('video_source_line_chip_$i'),
                          selected: _selectedLineIndex == i,
                          label: Text(
                            '${widget.item.lines[i].name} (${widget.item.lines[i].episodes.length} 集)',
                          ),
                          onSelected: (_) {
                            _selectLine(i);
                            Navigator.of(sheetCtx).pop();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ).whenComplete(() {
      _sourceSheetContext = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        if (_isRevokedOrHidden) {
          return const Scaffold(
            key: ValueKey('video_detail_revoked_state'),
            body: Center(
              child: Text('该内容所属扩展已停用或隐藏'),
            ),
          );
        }
        if (constraints.maxWidth >= 900) {
          return _buildDesktopSplitLayout(context);
        }
        return _buildMobileVerticalLayout(context);
      },
    );
  }

  List<MihonDetailAction> _buildActions(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasProgress = _hasProgressOnActiveLine;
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
    final hasProgress = _hasProgressOnActiveLine;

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
                                            coverUrl: widget.item.coverUrl,
                                            coverHeaders:
                                                widget.item.coverHeaders,
                                            coverTransform:
                                                widget.item.coverTransform,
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
                                            if (_formatPrimaryMetaLine()
                                                .isNotEmpty) ...[
                                              const SizedBox(height: 6),
                                              Text(
                                                _formatPrimaryMetaLine(),
                                                style:
                                                    theme.textTheme.bodySmall,
                                              ),
                                            ],
                                            if (_formatSecondaryMetaLine(
                                              includeLinesWithDuration: true,
                                            ).isNotEmpty) ...[
                                              const SizedBox(height: 6),
                                              Text(
                                                _formatSecondaryMetaLine(
                                                  includeLinesWithDuration:
                                                      true,
                                                ),
                                                style:
                                                    CadenceTypography.tabular(
                                                  theme.textTheme.bodySmall ??
                                                      const TextStyle(),
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 8),
                                            _buildSourceMetaBadges(
                                              badgeBarKey: const ValueKey(
                                                'video_detail_source_badges',
                                              ),
                                              keyPrefix:
                                                  'detail_${PluginHubController.pluginKey(widget.item.descriptor.repoUrl, widget.item.descriptor.pluginId)}',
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
                                        key: ValueKey('video_detail_line_chip_$i'),
                                        selected: _selectedLineIndex == i,
                                        label: Text(widget.item.lines[i].name),
                                        visualDensity: VisualDensity.compact,
                                        onSelected: (_) => _selectLine(i),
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
                              final isWatched = _watchedEpIds.contains(ep.epId);
                              final isCurrent = _lastWatchedEpId == ep.epId;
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
    final compactHeight = MediaQuery.sizeOf(context).height < 500;
    final coverWidth = compactHeight ? 72.0 : 100.0;
    final coverHeight = compactHeight ? 108.0 : 150.0;
    final (ambientStart, ambientEnd, _, _) =
        videoPosterPaletteFor(widget.item.descriptor.mediaId);
    final episodes = _visibleEpisodes;
    final hasProgress = _hasProgressOnActiveLine;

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
                            SizedBox(height: compactHeight ? 2 : 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: coverWidth,
                                    height: coverHeight,
                                    child: VideoPosterArtwork(
                                      mediaId: widget.item.descriptor.mediaId,
                                      coverUrl: widget.item.coverUrl,
                                      coverHeaders: widget.item.coverHeaders,
                                      coverTransform:
                                          widget.item.coverTransform,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(height: compactHeight ? 2 : 6),
                                      Text(
                                        widget.item.descriptor.title,
                                        style: theme.textTheme.titleLarge,
                                      ),
                                      if (_formatPrimaryMetaLine()
                                          .isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          _formatPrimaryMetaLine(),
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ],
                                      if (_formatSecondaryMetaLine(
                                        includeLinesWithDuration: false,
                                      ).isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          _formatSecondaryMetaLine(
                                            includeLinesWithDuration: false,
                                          ),
                                          style: CadenceTypography.tabular(
                                            theme.textTheme.bodySmall ??
                                                const TextStyle(),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      _buildSourceMetaBadges(
                                        badgeBarKey: const ValueKey(
                                          'video_detail_source_badges',
                                        ),
                                        keyPrefix:
                                            'detail_${PluginHubController.pluginKey(widget.item.descriptor.repoUrl, widget.item.descriptor.pluginId)}',
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: compactHeight ? 6 : 14),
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
                                key: ValueKey('video_detail_line_chip_$i'),
                                selected: _selectedLineIndex == i,
                                label: Text(widget.item.lines[i].name),
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => _selectLine(i),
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
                    final isWatched = _watchedEpIds.contains(ep.epId);
                    final isCurrent = _lastWatchedEpId == ep.epId;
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
