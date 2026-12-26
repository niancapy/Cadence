import 'dart:async';
import 'dart:math' as math;

import '../../../core/comic/comic_models.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_hub_controller.dart';
import '../../comic/comic_library.dart';
import '../../comic/comic_ui_models.dart';
import '../../home/widgets/space_cards.dart' show isCadenceDialogViewport;
import '../../plugins/plugin_hub_controller.dart';
import '../../plugins/widgets/extension_meta_badges.dart';

/// Extensible room media categories for the unified in-room switcher.
/// `audio` and `novel` are explicitly reserved slots for future media plugins
/// and stay hidden from [availableKinds] until implemented.
enum RoomMediaKind {
  video('影视', Icons.movie_outlined, true),
  comic('漫画', Icons.menu_book_outlined, true),
  audio('音频', Icons.headphones_outlined, false),
  novel('小说', Icons.auto_stories_outlined, false);

  final String label;
  final IconData icon;
  final bool isImplemented;

  const RoomMediaKind(this.label, this.icon, this.isImplemented);

  static List<RoomMediaKind> get availableKinds =>
      values.where((k) => k.isImplemented).toList(growable: false);
}

/// Opens the unified in-room content switcher (`影视 | 漫画`), adapting cleanly
/// between centered desktop dialog and safe-area mobile bottom sheet.
Future<void> showRoomMediaSwitcherSheet(
  BuildContext context, {
  RoomMediaKind initialKind = RoomMediaKind.video,
  required SyncSessionController session,
  PluginHubController? pluginHub,
  ComicHubController? comicHub,
  void Function(SharedMediaDescriptor, List<PlayLine>)? onVideoSelected,
}) async {
  final isWide = isCadenceDialogViewport(context);
  final credentials = session.activeCredentials;
  Widget sheet(BuildContext modalContext) => AnimatedBuilder(
        animation: session,
        builder: (context, _) => RoomMediaSwitcherSheet(
          initialKind: initialKind,
          canControl: session.canControlRoom &&
              session.activeCredentials == credentials,
          controllerName: session.presenterMember?.nickname,
          comicSupported: session.isSolo || session.comic.supported,
          pluginHub: pluginHub,
          comicHub: comicHub,
          isDialog: isWide,
          onClose: () => Navigator.of(modalContext).pop(),
          onSelectVideo: (descriptor, lines) {
            Navigator.of(modalContext).pop();
            onVideoSelected?.call(descriptor, lines);
            unawaited(session.switchToVideo(descriptor));
          },
          onSelectComic: (media) {
            Navigator.of(modalContext).pop();
            unawaited(session.switchToComic(media));
          },
        ),
      );

  if (isWide) {
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(context.cadence.radiusSheet),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580, maxHeight: 640),
          child: sheet(dialogCtx),
        ),
      ),
    );
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
          top: Radius.circular(context.cadence.radiusSheet)),
    ),
    builder: (sheetCtx) {
      final height = MediaQuery.sizeOf(sheetCtx).height;
      final keyboard = MediaQuery.viewInsetsOf(sheetCtx).bottom;
      final availableHeight = math.max(0.0, height - keyboard);
      final targetHeight = availableHeight < 320.0
          ? availableHeight
          : (height * 0.82).clamp(320.0, 680.0);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SizedBox(
          height: math.min(targetHeight, availableHeight),
          child: sheet(sheetCtx),
        ),
      );
    },
  );
}

class RoomMediaSwitcherSheet extends StatefulWidget {
  final RoomMediaKind initialKind;
  final bool canControl;
  final String? controllerName;
  final bool comicSupported;
  final PluginHubController? pluginHub;
  final ComicHubController? comicHub;
  final bool isDialog;
  final VoidCallback? onClose;
  final void Function(SharedMediaDescriptor descriptor, List<PlayLine> lines)?
      onSelectVideo;
  final void Function(ComicMedia comicMedia)? onSelectComic;

  const RoomMediaSwitcherSheet({
    super.key,
    this.initialKind = RoomMediaKind.video,
    required this.canControl,
    this.controllerName,
    this.comicSupported = true,
    this.pluginHub,
    this.comicHub,
    this.isDialog = false,
    this.onClose,
    this.onSelectVideo,
    this.onSelectComic,
  });

  @override
  State<RoomMediaSwitcherSheet> createState() => _RoomMediaSwitcherSheetState();
}

class _RoomMediaSwitcherSheetState extends State<RoomMediaSwitcherSheet> {
  late RoomMediaKind _selectedKind;
  int? _catalogRevision;
  int? _visibilityRevision;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(
    debugLabel: 'room_media_switcher_search',
  );

  // Video search & episode drill-down state
  int _videoSearchGeneration = 0;
  bool _videoSearching = false;
  List<PluginSearchHit> _videoHits = const [];
  String? _videoSearchError;
  int _videoDetailGeneration = 0;
  bool _videoDetailLoading = false;
  String? _videoDetailError;
  _SelectedVideoDetail? _selectedVideo;
  int _selectedLineIndex = 0;

  // Comic search & chapter drill-down state
  int _comicDetailGeneration = 0;
  bool _comicDetailLoading = false;
  String? _comicDetailError;
  ComicShelfEntry? _selectedComic;
  String _comicQuery = '';

  @override
  void initState() {
    super.initState();
    _catalogRevision = widget.pluginHub?.catalogRevision;
    _visibilityRevision = widget.pluginHub?.visibilityRevision;
    widget.pluginHub?.addListener(_catalogChanged);
    _selectedKind = widget.initialKind.isImplemented
        ? widget.initialKind
        : RoomMediaKind.video;
  }

  @override
  void dispose() {
    widget.pluginHub?.removeListener(_catalogChanged);
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _catalogChanged() {
    final revision = widget.pluginHub?.catalogRevision;
    final visibilityRevision = widget.pluginHub?.visibilityRevision;
    if (revision == _catalogRevision &&
        visibilityRevision == _visibilityRevision) {
      return;
    }
    _catalogRevision = revision;
    _visibilityRevision = visibilityRevision;
    _resetSelection(_selectedKind);
  }

  void _switchKind(RoomMediaKind next) {
    if (!next.isImplemented || _selectedKind == next) return;
    _resetSelection(next);
  }

  void _resetSelection(RoomMediaKind next) {
    _videoSearchGeneration++;
    _videoDetailGeneration++;
    _comicDetailGeneration++;
    _searchCtrl.clear();
    setState(() {
      _selectedKind = next;
      _videoSearching = false;
      _videoHits = const [];
      _videoSearchError = null;
      _videoDetailLoading = false;
      _videoDetailError = null;
      _selectedVideo = null;
      _selectedLineIndex = 0;
      _comicDetailLoading = false;
      _comicDetailError = null;
      _selectedComic = null;
      _comicQuery = '';
    });
  }

  Future<void> _submitSearch([String? overrideQuery]) async {
    final query = (overrideQuery ?? _searchCtrl.text).trim();
    if (_selectedKind == RoomMediaKind.video) {
      final gen = ++_videoSearchGeneration;
      _videoDetailGeneration++;
      setState(() {
        _selectedVideo = null;
        _videoDetailLoading = false;
        _videoDetailError = null;
        _videoHits = const [];
        _videoSearchError = null;
        _videoSearching = query.isNotEmpty && widget.pluginHub != null;
      });
      if (query.isEmpty || widget.pluginHub == null) return;
      try {
        final result = await widget.pluginHub!.searchEnabled(query);
        if (!mounted || gen != _videoSearchGeneration) return;
        setState(() {
          _videoSearching = false;
          _videoHits = result.hits
              .where((hit) => _videoEnabled(hit.plugin.repoUrl, hit.plugin.id))
              .toList();
          _videoSearchError = result.allFailed
              ? '所选视频扩展暂不可用，请检查扩展设置'
              : (result.hasPartialFailure ? '部分视频扩展未返回结果（已展示可用来源）' : null);
        });
      } on Object {
        if (!mounted || gen != _videoSearchGeneration) return;
        setState(() {
          _videoSearching = false;
          _videoHits = const [];
          _videoSearchError = '搜索视频扩展失败，请重试';
        });
      }
      return;
    }

    if (_selectedKind == RoomMediaKind.comic) {
      _comicDetailGeneration++;
      setState(() {
        _comicQuery = query;
        _selectedComic = null;
        _comicDetailLoading = false;
        _comicDetailError = null;
      });
      final comicHub = widget.comicHub;
      if (comicHub != null) {
        if (query.isEmpty) {
          comicHub.cancelSearch();
        } else {
          unawaited(comicHub.search(query));
        }
      }
    }
  }

  Future<void> _openPluginVideo(PluginSearchHit hit) async {
    final hub = widget.pluginHub;
    if (hub == null) return;
    if (!hub.isVisible(hit.plugin) ||
        !_videoEnabled(hit.plugin.repoUrl, hit.plugin.id)) {
      return;
    }
    final gen = ++_videoDetailGeneration;
    final startCatalogRev = hub.catalogRevision;
    final startVisibilityRev = hub.visibilityRevision;
    setState(() {
      _videoDetailLoading = true;
      _videoDetailError = null;
      _selectedLineIndex = 0;
      _selectedVideo = _SelectedVideoDetail(
        pluginId: hit.plugin.id,
        repoUrl: hit.plugin.repoUrl,
        mediaId: hit.item.mediaId,
        title: hit.item.title,
        sourceLabel: hit.plugin.name,
        lines: const [],
        plugin: hit.plugin,
      );
    });
    try {
      final detail = await hub.getDetail(hit.plugin, hit.item.mediaId);
      if (!mounted ||
          gen != _videoDetailGeneration ||
          startCatalogRev != hub.catalogRevision ||
          startVisibilityRev != hub.visibilityRevision ||
          !hub.isVisible(hit.plugin) ||
          !_videoEnabled(hit.plugin.repoUrl, hit.plugin.id)) {
        return;
      }
      setState(() {
        _videoDetailLoading = false;
        _selectedLineIndex = 0;
        _selectedVideo = _SelectedVideoDetail(
          pluginId: hit.plugin.id,
          repoUrl: hit.plugin.repoUrl,
          mediaId: hit.item.mediaId,
          title: detail.title.isNotEmpty ? detail.title : hit.item.title,
          sourceLabel: hit.plugin.name,
          lines: detail.lines,
          plugin: hit.plugin,
        );
      });
    } on Object catch (e) {
      if (!mounted ||
          gen != _videoDetailGeneration ||
          startCatalogRev != hub.catalogRevision ||
          startVisibilityRev != hub.visibilityRevision ||
          !hub.isVisible(hit.plugin)) {
        return;
      }
      setState(() {
        _videoDetailLoading = false;
        _videoDetailError = PluginHubController.formatPluginError(e);
      });
    }
  }

  Future<void> _openComicDetail(ComicShelfEntry comic) async {
    final gen = ++_comicDetailGeneration;
    final hub = widget.comicHub;
    final cached = hub?.findBook(comic) ?? comic;
    if (cached.chapters.isNotEmpty || hub == null) {
      setState(() {
        _comicDetailLoading = false;
        _comicDetailError = null;
        _selectedComic = cached;
      });
      return;
    }
    setState(() {
      _comicDetailLoading = true;
      _comicDetailError = null;
      _selectedComic = cached;
    });
    try {
      final detailed = await hub.loadDetail(cached);
      if (!mounted || gen != _comicDetailGeneration) return;
      setState(() {
        _comicDetailLoading = false;
        _selectedComic = detailed;
      });
    } on Object {
      if (!mounted || gen != _comicDetailGeneration) return;
      setState(() {
        _comicDetailLoading = false;
        _comicDetailError = '章节目录加载失败，请检查漫画扩展状态';
      });
    }
  }

  bool _videoEnabled(String repoUrl, String pluginId) =>
      widget.pluginHub?.enabledVideoPlugins.any(
        (plugin) =>
            plugin.repoUrl == repoUrl &&
            plugin.id == pluginId &&
            widget.pluginHub!.isVisible(plugin),
      ) ??
      true;

  bool _comicEnabled(ComicShelfEntry comic) =>
      widget.pluginHub?.isComicPluginAuthorizedAndEnabled(
        comic.repoUrl,
        comic.pluginId,
      ) ??
      true;

  List<ComicShelfEntry> _matchingComics(ComicHubController? hub) {
    final q = _comicQuery.trim();
    if (hub == null) return const [];
    if (q.isEmpty) {
      return hub.allComics;
    }
    final localMatches = hub.allComics.where((c) {
      final lower = q.toLowerCase();
      return c.title.toLowerCase().contains(lower) ||
          c.author.toLowerCase().contains(lower) ||
          c.description.toLowerCase().contains(lower) ||
          c.tags.any((t) => t.toLowerCase().contains(lower));
    }).toList();
    final remote = hub.remoteResultsForQuery(q);
    if (remote.isEmpty) return localMatches;
    final seen = localMatches.map((c) => c.bookKey).toSet();
    return [
      ...localMatches,
      for (final hit in remote)
        if (seen.add(hit.bookKey)) hit,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final comics = widget.comicHub;
    final extraBottom = widget.isDialog
        ? 0.0
        : cadenceExtraBottomClearance(context, includeKeyboard: false);

    return Material(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
            return const SizedBox.shrink();
          }
          final height = constraints.maxHeight -
              (widget.isDialog ? 0 : MediaQuery.paddingOf(context).bottom);
          final compact = height < 240 ||
              (MediaQuery.viewInsetsOf(context).bottom > 0 && height < 340);
          Widget results() => _selectedKind == RoomMediaKind.video
              ? _buildVideoTab(context, extraBottom)
              : _buildComicTab(context, extraBottom);

          return SafeArea(
            top: false,
            bottom: !widget.isDialog,
            child: Column(
              key: const ValueKey('room_media_switcher_sheet'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact) ...[
                  AppleSheetHeader(
                    title: '切换房间内容',
                    showGrabber: !widget.isDialog,
                    trailing: widget.onClose == null
                        ? null
                        : IconButton(
                            key:
                                const ValueKey('room_media_switcher_close_btn'),
                            tooltip: '关闭',
                            onPressed: widget.onClose,
                            icon: const Icon(Icons.cancel_rounded),
                            color: colors.onSurfaceVariant,
                          ),
                  ),
                  if (!widget.canControl)
                    Padding(
                      key:
                          const ValueKey('room_media_switcher_readonly_notice'),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text(
                        widget.controllerName?.trim().isNotEmpty == true
                            ? '当前为主持人模式，由 ${widget.controllerName} 控制切换内容'
                            : '当前为主持人模式，仅房主或主持人可切换房间内容',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: AppleSlidingSegmentedControl<RoomMediaKind>(
                      key: const ValueKey('room_media_switcher_segmented'),
                      expand: true,
                      groupValue: _selectedKind,
                      onValueChanged: _switchKind,
                      children: {
                        for (final kind in RoomMediaKind.availableKinds)
                          kind: Text(
                            kind.label,
                            key: ValueKey('room_media_tab_${kind.name}'),
                          ),
                      },
                    ),
                  ),
                ],
                Padding(
                  key: const ValueKey('room_media_search_row'),
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: AppleSearchField(
                          fieldKey: const ValueKey(
                              'room_media_switcher_search_input'),
                          controller: _searchCtrl,
                          focusNode: _searchFocusNode,
                          hintText: _selectedKind == RoomMediaKind.video
                              ? '搜索影片名称…'
                              : '搜索漫画或选择书架漫画…',
                          onSubmitted: _submitSearch,
                          onChanged: (value) {
                            if (value.trim().isEmpty) {
                              unawaited(_submitSearch(''));
                            }
                          },
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('room_media_switcher_search_btn'),
                        tooltip: '搜索',
                        color: colors.primary,
                        onPressed: () => unawaited(_submitSearch()),
                        icon: const Icon(Icons.arrow_circle_right_rounded),
                      ),
                    ],
                  ),
                ),
                const AppleHairlineDivider(),
                Expanded(
                  child: comics == null
                      ? results()
                      : AnimatedBuilder(
                          animation: comics,
                          builder: (context, _) => results(),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // Keep long episode and chapter lists lazy inside the surrounding ListView.
  Iterable<Widget> _groupedRows(List<Widget> rows) sync* {
    for (final (index, row) in rows.indexed) {
      final position = rows.length == 1
          ? AppleGroupedTilePosition.single
          : index == 0
              ? AppleGroupedTilePosition.first
              : index == rows.length - 1
                  ? AppleGroupedTilePosition.last
                  : AppleGroupedTilePosition.middle;
      yield AppleGroupedSliverTile(
        position: position,
        dividerIndent: 48,
        child: row,
      );
    }
  }

  Widget _buildVideoTab(BuildContext context, double extraBottom) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selected = _selectedVideo;

    if (selected != null) {
      final safeLineIdx = selected.lines.isEmpty
          ? 0
          : _selectedLineIndex.clamp(0, selected.lines.length - 1);
      final activeLine =
          selected.lines.isEmpty ? null : selected.lines[safeLineIdx];

      return ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + extraBottom),
        children: [
          Row(
            children: [
              TextButton.icon(
                key: const ValueKey('room_media_switcher_video_back_btn'),
                onPressed: () {
                  _videoDetailGeneration++;
                  setState(() {
                    _selectedVideo = null;
                    _videoDetailLoading = false;
                    _videoDetailError = null;
                  });
                },
                icon: const Icon(Icons.arrow_back_rounded, size: 17),
                label: const Text('返回列表'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  selected.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          if (selected.plugin != null) ...[
            const SizedBox(height: 6),
            ExtensionMetaBadges.fromManifest(
              selected.plugin!,
              showNsfw: widget.pluginHub?.showNsfw ?? false,
              isAdultOverride:
                  widget.pluginHub?.isEffectivelyAdult(selected.plugin!),
              showMediaType: false,
              compact: true,
              trailingMeta: Text(
                selected.sourceLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (_videoDetailLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_videoDetailError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _videoDetailError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            )
          else if (selected.lines.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                '暂无可选剧集线路',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            if (selected.lines.length > 1) ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < selected.lines.length; i++)
                    ChoiceChip(
                      label: Text(selected.lines[i].name),
                      selected: i == safeLineIdx,
                      onSelected: (_) => setState(() => _selectedLineIndex = i),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (activeLine != null)
              ..._groupedRows([
                for (final ep in activeLine.episodes)
                  ListTile(
                    key: ValueKey(
                      'switcher_video_ep_${selected.mediaId}_$safeLineIdx'
                      '_${ep.epId}',
                    ),
                    enabled: widget.canControl,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: Text(
                      ep.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: widget.canControl
                        ? const Icon(Icons.chevron_right_rounded, size: 18)
                        : null,
                    onTap: widget.canControl
                        ? () {
                            if (!mounted ||
                                selected != _selectedVideo ||
                                !_videoEnabled(
                                    selected.repoUrl, selected.pluginId)) {
                              return;
                            }
                            final descriptor = SharedMediaDescriptor(
                              pluginId: selected.pluginId,
                              repoUrl: selected.repoUrl,
                              mediaId: selected.mediaId,
                              lineIndex: safeLineIdx,
                              epId: ep.epId,
                              title: selected.title,
                              episodeTitle: ep.title,
                              startPositionMs: 0,
                            );
                            widget.onSelectVideo?.call(
                              descriptor,
                              selected.lines,
                            );
                          }
                        : null,
                  ),
              ]),
          ],
        ],
      );
    }

    final query = _searchCtrl.text.trim();

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + extraBottom),
      children: [
        if (_videoSearchError != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _videoSearchError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_videoSearching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_videoHits.isNotEmpty) ...[
          Text('扩展搜索结果', style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          ..._groupedRows([
            for (final hit in _videoHits.where(
              (h) => _videoEnabled(h.plugin.repoUrl, h.plugin.id),
            ))
              Builder(
                builder: (context) {
                  final scopeKey = PluginHubController.pluginKey(
                    hit.plugin.repoUrl,
                    hit.plugin.id,
                  );
                  final metaText = [
                    hit.plugin.name,
                    if (hit.item.remark.isNotEmpty) hit.item.remark,
                  ].join(' · ');
                  return ListTile(
                    key: ValueKey(
                      'switcher_video_${hit.plugin.repoUrl}_${hit.plugin.id}_${hit.item.mediaId}',
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    leading: const Icon(Icons.movie_outlined),
                    title: Text(
                      hit.item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: ExtensionMetaBadges.fromManifest(
                        hit.plugin,
                        showNsfw: widget.pluginHub?.showNsfw ?? false,
                        isAdultOverride:
                            widget.pluginHub?.isEffectivelyAdult(hit.plugin),
                        showMediaType: false,
                        compact: true,
                        keyPrefix: 'switcher_$scopeKey',
                        trailingMeta: Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => unawaited(_openPluginVideo(hit)),
                  );
                },
              ),
          ]),
          const SizedBox(height: 12),
        ],
        if (!_videoSearching && _videoHits.isEmpty && _videoSearchError == null)
          AppleEmptyState(
            icon: Icons.movie_outlined,
            title: query.isEmpty ? '搜索已启用的影视源，或前往扩展页安装' : '未找到匹配影片，请尝试其他关键词',
          ),
      ],
    );
  }

  Widget _buildComicTab(BuildContext context, double extraBottom) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hub = widget.comicHub;
    final selected = _selectedComic;
    final canSubmitComic = widget.canControl && widget.comicSupported;

    if (selected != null) {
      final chapters = List<ComicChapterItem>.from(selected.chapters)
        ..sort((a, b) => a.index.compareTo(b.index));
      final displayTitles = ComicChapterItem.resolveDisplayTitles(chapters);

      return ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + extraBottom),
        children: [
          if (!widget.comicSupported) ...[
            _buildComicUnsupportedBanner(theme, colorScheme),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              TextButton.icon(
                key: const ValueKey('room_media_switcher_comic_back_btn'),
                onPressed: () {
                  _comicDetailGeneration++;
                  setState(() {
                    _selectedComic = null;
                    _comicDetailLoading = false;
                    _comicDetailError = null;
                  });
                },
                icon: const Icon(Icons.arrow_back_rounded, size: 17),
                label: const Text('返回列表'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  selected.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_comicDetailLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_comicDetailError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _comicDetailError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            )
          else if (chapters.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                '暂无可选章节',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            ..._groupedRows([
              for (final chapter in chapters)
                ListTile(
                  key: ValueKey(
                    'switcher_comic_chapter_${selected.bookKey}_${chapter.chapterId}',
                  ),
                  enabled: canSubmitComic,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text(
                    displayTitles[chapter.chapterId] ?? chapter.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: chapter.pageCount != null
                      ? Text('${chapter.pageCount} 页')
                      : null,
                  trailing: canSubmitComic
                      ? const Icon(Icons.chevron_right_rounded, size: 18)
                      : null,
                  onTap: canSubmitComic
                      ? () {
                          if (!mounted ||
                              selected != _selectedComic ||
                              !_comicEnabled(selected)) {
                            return;
                          }
                          widget.onSelectComic?.call(
                            selected.mediaFor(chapter, 0, 0.0),
                          );
                        }
                      : null,
                ),
            ]),
          ],
        ],
      );
    }

    final comics = _matchingComics(hub).where(_comicEnabled).toList();
    final isSearching = hub?.isSearching ?? false;
    final searchError = hub?.searchError;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + extraBottom),
      children: [
        if (!widget.comicSupported) ...[
          _buildComicUnsupportedBanner(theme, colorScheme),
          const SizedBox(height: 10),
        ],
        if (searchError != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              searchError,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (isSearching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (comics.isNotEmpty) ...[
          Text(
            _comicQuery.isEmpty ? '书架与已启用漫画源' : '漫画搜索结果',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 6),
          ..._groupedRows([
            for (final comic in comics)
              ListTile(
                key: ValueKey('switcher_comic_${comic.bookKey}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                leading: const Icon(Icons.auto_stories_outlined),
                title: Text(
                  comic.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (comic.sourceLabel.isNotEmpty) comic.sourceLabel,
                    if (comic.chapters.isNotEmpty) '${comic.chapters.length} 话',
                    if (comic.statusText.isNotEmpty) comic.statusText,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => unawaited(_openComicDetail(comic)),
              ),
          ]),
        ] else if (!isSearching && searchError == null)
          AppleEmptyState(
            icon: Icons.auto_stories_outlined,
            title: _comicQuery.isEmpty
                ? '暂无可用漫画，请在扩展页启用漫画源或输入关键词搜索'
                : '未找到匹配漫画，请尝试其他关键词',
          ),
      ],
    );
  }

  Widget _buildComicUnsupportedBanner(
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      key: const ValueKey('room_media_switcher_comic_unsupported'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前同步服务器不支持漫画共读，请升级后使用',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedVideoDetail {
  final String pluginId;
  final String repoUrl;
  final String mediaId;
  final String title;
  final String sourceLabel;
  final List<PlayLine> lines;
  final PluginManifest? plugin;

  const _SelectedVideoDetail({
    required this.pluginId,
    required this.repoUrl,
    required this.mediaId,
    required this.title,
    required this.sourceLabel,
    required this.lines,
    this.plugin,
  });
}
