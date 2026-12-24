import 'dart:async';

import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_ui_models.dart';
import '../../comic/widgets/comic_cover_art.dart';
import '../../home/video_detail_page.dart';
import '../../home/widgets/mihon_poster_card.dart';
import '../../home/widgets/plugin_hub_sheet.dart';
import '../../home/widgets/solo_hero_section.dart';
import '../plugin_hub_controller.dart';
import 'extension_store_widgets.dart';

enum ExtensionBrowseMode {
  popular('热门'),
  latest('最新');

  final String label;
  const ExtensionBrowseMode(this.label);
}

typedef OpenPluginVideoCallback = Future<void> Function(
  PluginManifest plugin,
  MediaSearchItem item,
);

/// Mihon-grade Popular / Latest browse page for Spec v2 extensions:
/// - Segmented `热门 / 最新` toggle based on `plugin.capabilities`
/// - Virtualized `SliverGrid.builder` + `MihonPosterCard` with `coverHeaders`
/// - Infinite scroll + explicit "加载更多" pagination (`hasNextPage`, `page + 1`)
/// - Immediate Wave 4/5 revocation guard if the extension is disabled or uninstalled
/// - Direct routing into `ComicDetailPage` (comic) or `VideoDetailPage` (video)
class ExtensionBrowsePage extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final ValueChanged<ComicShelfEntry>? onOpenComicDetail;
  final OpenPluginVideoCallback? onOpenVideoDetail;
  final CadenceGridDensity gridDensity;
  final ExtensionBrowseMode? initialMode;

  const ExtensionBrowsePage({
    super.key,
    required this.plugin,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.onOpenComicDetail,
    this.onOpenVideoDetail,
    this.gridDensity = CadenceGridDensity.comfortable,
    this.initialMode,
  });

  @override
  State<ExtensionBrowsePage> createState() => _ExtensionBrowsePageState();
}

class _ExtensionBrowsePageState extends State<ExtensionBrowsePage> {
  final ScrollController _scrollCtrl = ScrollController();

  late ExtensionBrowseMode _mode;
  late PluginManifest _plugin;
  final List<MediaSearchItem> _items = <MediaSearchItem>[];
  final Set<String> _seenMediaIds = <String>{};
  int _page = 1;
  bool _hasNextPage = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  bool _revoked = false;
  int _loadGeneration = 0;
  int _lastCatalogRevision = 0;
  bool _openingDetail = false;

  @override
  void initState() {
    super.initState();
    _lastCatalogRevision = widget.pluginHub.catalogRevision;
    _plugin =
        widget.pluginHub.installedManifestFor(widget.plugin) ?? widget.plugin;
    _mode = widget.initialMode ??
        (_plugin.supportsPopular
            ? ExtensionBrowseMode.popular
            : ExtensionBrowseMode.latest);
    _scrollCtrl.addListener(_onScroll);
    widget.pluginHub.addListener(_onHubChanged);
    unawaited(_loadPage(reset: true));
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  bool get _isAuthorized {
    final pinned = widget.pluginHub.installedManifestFor(_plugin);
    return pinned != null &&
        pinned.version == _plugin.version &&
        pinned.sha256 == _plugin.sha256 &&
        widget.pluginHub.isPluginInstalled(pinned) &&
        widget.pluginHub.isPluginEnabled(pinned);
  }

  void _onHubChanged() {
    if (!mounted) return;
    if (widget.pluginHub.catalogRevision == _lastCatalogRevision) return;
    _lastCatalogRevision = widget.pluginHub.catalogRevision;
    final pinned = widget.pluginHub.installedManifestFor(_plugin);
    final changed = pinned != null &&
        (pinned.version != _plugin.version || pinned.sha256 != _plugin.sha256);
    if (changed) {
      _plugin = pinned;
      if (!_plugin.supportsPopular || !_plugin.supportsLatest) {
        _mode = _plugin.supportsPopular
            ? ExtensionBrowseMode.popular
            : ExtensionBrowseMode.latest;
      }
    }
    if (!_isAuthorized) {
      _loadGeneration++;
      setState(() {
        _revoked = true;
        _loading = false;
        _loadingMore = false;
        _hasNextPage = false;
        _error = null;
        _items.clear();
        _seenMediaIds.clear();
      });
    } else if (_revoked || changed) {
      setState(() => _revoked = false);
      unawaited(_loadPage(reset: true));
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loading || _loadingMore || !_hasNextPage) {
      return;
    }
    final pos = _scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      unawaited(_loadPage(reset: false));
    }
  }

  Future<void> _loadPage({required bool reset}) async {
    if (!_isAuthorized) {
      if (mounted) {
        setState(() {
          _revoked = true;
          _loading = false;
          _loadingMore = false;
          _items.clear();
          _seenMediaIds.clear();
        });
      }
      return;
    }
    if (!reset && (_loading || _loadingMore || !_hasNextPage)) return;

    final generation = reset ? ++_loadGeneration : _loadGeneration;
    final targetPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _page = 1;
        _hasNextPage = false;
        _items.clear();
        _seenMediaIds.clear();
      } else {
        _loadingMore = true;
        _error = null;
      }
    });

    try {
      final result = _mode == ExtensionBrowseMode.popular
          ? await widget.pluginHub.browsePopular(
              _plugin,
              page: targetPage,
            )
          : await widget.pluginHub.browseLatest(
              _plugin,
              page: targetPage,
            );
      if (!mounted || generation != _loadGeneration || !_isAuthorized) return;
      setState(() {
        _page = targetPage;
        _hasNextPage = result.hasNextPage;
        for (final item in result.items) {
          if (_seenMediaIds.add(item.mediaId)) {
            _items.add(item);
          }
        }
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } on PluginHubException catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = PluginHubController.formatPluginError(e);
      });
    }
  }

  void _switchMode(ExtensionBrowseMode next) {
    if (_mode == next) return;
    setState(() => _mode = next);
    unawaited(_loadPage(reset: true));
  }

  Future<void> _handleItemTap(MediaSearchItem item, int generation) async {
    if (!mounted ||
        generation != _loadGeneration ||
        !_isAuthorized ||
        _openingDetail) {
      return;
    }
    if (_plugin.type == 'comic') {
      final entry = ComicShelfEntry(
        pluginId: _plugin.id,
        repoUrl: _plugin.repoUrl,
        mediaId: item.mediaId,
        title: item.title,
        coverUrl: item.cover,
        coverHeaders: item.coverHeaders,
        coverTransform: item.coverTransform,
        statusText: item.remark,
        sourceLabel: _plugin.name,
        isFavorited: false,
      );
      widget.onOpenComicDetail?.call(entry);
      return;
    }

    if (widget.onOpenVideoDetail != null) {
      _openingDetail = true;
      try {
        await widget.onOpenVideoDetail!(_plugin, item);
      } finally {
        _openingDetail = false;
      }
      return;
    }

    _openingDetail = true;
    try {
      final detail = await widget.pluginHub.getDetail(_plugin, item.mediaId);
      if (!mounted || generation != _loadGeneration || !_isAuthorized) return;
      if (detail.lines.isEmpty || detail.lines.first.episodes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该影片暂无可播线路或剧集')),
        );
        return;
      }
      final firstEp = detail.lines.first.episodes.first;
      final catalogItem = LocalCatalogItem(
        descriptor: SharedMediaDescriptor(
          pluginId: _plugin.id,
          repoUrl: _plugin.repoUrl,
          mediaId: item.mediaId,
          lineIndex: 0,
          epId: firstEp.epId,
          title: detail.title.isNotEmpty ? detail.title : item.title,
          episodeTitle: firstEp.title,
        ),
        sourceLabel: _plugin.name,
        subtitle: detail.desc,
        duration: Duration.zero,
        coverUrl: detail.cover.isNotEmpty ? detail.cover : item.cover,
        coverHeaders:
            inheritedCoverHeaders(item.cover, detail.cover, item.coverHeaders),
        coverTransform: inheritedCoverTransform(
            item.cover, detail.cover, item.coverTransform),
        lines: detail.lines,
      );
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VideoDetailPage(
            item: catalogItem,
            onPlayEpisode: widget.onPlayEpisode,
          ),
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '加载详情失败：${PluginHubController.formatPluginError(e)}',
            ),
          ),
        );
      }
    } finally {
      _openingDetail = false;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth < 260 || constraints.maxHeight < 120
                ? const SizedBox.shrink()
                : _buildPage(context),
      );

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);
    final supportsBoth = _plugin.supportsPopular && _plugin.supportsLatest;

    return Scaffold(
      key: const ValueKey('extension_browse_page'),
      appBar: AppBar(
        leading: IconButton(
          key: const ValueKey('extension_browse_back_btn'),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                _revoked ? '扩展浏览' : _plugin.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            ExtensionMicroBadge.mediaType(context, _plugin.type),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('extension_browse_refresh_btn'),
            tooltip: '刷新',
            onPressed:
                _loading || _revoked ? null : () => _loadPage(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
            return const SizedBox.shrink();
          }

          final horizontalPad = constraints.maxWidth >= 900 ? 28.0 : 12.0;
          final usableWidth =
              (constraints.maxWidth - horizontalPad * 2).clamp(0.0, 1320.0);
          final sidePad = ((constraints.maxWidth - usableWidth) / 2)
              .clamp(horizontalPad, double.infinity);
          final columns = mihonGridColumnCount(
            usableWidth,
            density: widget.gridDensity,
          );
          final gap = usableWidth >= 820 ? 14.0 : 10.0;

          if (_revoked) {
            return SafeArea(
              top: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + extraBottom),
                  child: Container(
                    key: const ValueKey('extension_browse_revoked_notice'),
                    constraints: const BoxConstraints(maxWidth: 420),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.block_rounded,
                          size: 28,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text('该扩展已卸载或停用', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 4),
                        Text(
                          '已清空当前浏览缓存，请返回扩展商店重新安装或启用。',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          return SafeArea(
            top: false,
            child: RefreshIndicator(
              onRefresh: () => _loadPage(reset: true),
              child: CustomScrollView(
                key: const ValueKey('extension_browse_scroll'),
                controller: _scrollCtrl,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (supportsBoth)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(sidePad, 12, sidePad, 12),
                      sliver: SliverToBoxAdapter(
                        child: SegmentedButton<ExtensionBrowseMode>(
                          key:
                              const ValueKey('extension_browse_mode_segmented'),
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment(
                              value: ExtensionBrowseMode.popular,
                              icon: Icon(Icons.local_fire_department_outlined,
                                  size: 17),
                              label: Text(
                                '热门',
                                key: ValueKey('extension_browse_tab_popular'),
                              ),
                            ),
                            ButtonSegment(
                              value: ExtensionBrowseMode.latest,
                              icon: Icon(Icons.schedule_rounded, size: 17),
                              label: Text(
                                '最新',
                                key: ValueKey('extension_browse_tab_latest'),
                              ),
                            ),
                          ],
                          selected: {_mode},
                          onSelectionChanged: (sel) => _switchMode(sel.first),
                        ),
                      ),
                    )
                  else
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  if (_loading && _items.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                      ),
                    )
                  else if (_error != null && _items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: sidePad),
                          child: Container(
                            key: const ValueKey('extension_browse_error'),
                            constraints: const BoxConstraints(maxWidth: 440),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onErrorContainer,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  key: const ValueKey(
                                      'extension_browse_retry_btn'),
                                  onPressed: () => _loadPage(reset: true),
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (_items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          '暂无${_mode.label}内容',
                          key: const ValueKey('extension_browse_empty'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: sidePad),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: gap,
                          mainAxisSpacing: gap,
                          childAspectRatio: 2 / 3,
                        ),
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final generation = _loadGeneration;
                          final isComic = _plugin.type == 'comic';
                          final artwork = isComic
                              ? ComicCoverArtwork(
                                  comic: ComicShelfEntry(
                                    pluginId: _plugin.id,
                                    repoUrl: _plugin.repoUrl,
                                    mediaId: item.mediaId,
                                    title: item.title,
                                    coverUrl: item.cover,
                                    coverHeaders: item.coverHeaders,
                                    coverTransform: item.coverTransform,
                                    coverSeed: index,
                                    sourceLabel: _plugin.name,
                                    isFavorited: false,
                                  ),
                                )
                              : VideoPosterArtwork(
                                  mediaId: item.mediaId,
                                  coverUrl: item.cover,
                                  coverHeaders: item.coverHeaders,
                                  coverTransform: item.coverTransform,
                                  paletteIndex: index,
                                );
                          return MihonPosterCard(
                            key: ValueKey(
                              'extension_browse_item_${_plugin.repoUrl}::${_plugin.id}::${item.mediaId}',
                            ),
                            artwork: artwork,
                            title: item.title,
                            topLeftBadge:
                                item.remark.isNotEmpty ? item.remark : null,
                            topLeftBadgeTonal: true,
                            enableDesktopHoverActions: false,
                            onTap: () =>
                                unawaited(_handleItemTap(item, generation)),
                          );
                        },
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        sidePad,
                        16,
                        sidePad,
                        28 + extraBottom,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: _loadingMore
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : _error != null
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            _error!,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color: colorScheme.error,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        TextButton(
                                          onPressed: () =>
                                              _loadPage(reset: false),
                                          child: const Text('重试'),
                                        ),
                                      ],
                                    )
                                  : _hasNextPage
                                      ? OutlinedButton(
                                          key: const ValueKey(
                                            'extension_browse_load_more_btn',
                                          ),
                                          onPressed: () =>
                                              _loadPage(reset: false),
                                          child: const Text('加载更多'),
                                        )
                                      : Text(
                                          '已显示全部内容',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
