import 'dart:async';

import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_ui_models.dart';
import '../../comic/widgets/comic_cover_art.dart';
import '../../home/video_detail_page.dart';
import '../../home/widgets/mihon_poster_card.dart';
import '../../home/widgets/plugin_hub_sheet.dart' show PlayPluginEpisodeCallback;
import '../../home/widgets/solo_hero_section.dart';
import '../global_search_controller.dart';
import '../plugin_hub_controller.dart';
import 'extension_browse_page.dart' show OpenPluginVideoCallback;
import 'extension_meta_badges.dart';
import 'extension_store_widgets.dart';

/// Mihon-grade cross-source Global Search page:
/// - Bounded concurrency (<= 4) powered by [GlobalSearchController]
/// - Top linear progress bar + scope / only-has-results / media / language filters
/// - Per-source horizontal 2:3 poster carousels ([MihonPosterCard] + [PluginNetworkImage])
/// - Per-source loading placeholders, collapsed empty states, sanitized error & single-source retry
/// - Strict authorization & NSFW guards + same-origin `coverTransform` inheritance
/// - Full-page `< 260×120` cold-start viewport protection & 48dp Android nav clearance
class GlobalSearchPage extends StatefulWidget {
  final PluginHubController pluginHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final String initialQuery;
  final ValueChanged<ComicShelfEntry>? onOpenComicDetail;
  final OpenPluginVideoCallback? onOpenVideoDetail;
  final void Function(PluginManifest plugin, String query)? onOpenSourceSearch;
  final CadenceGridDensity gridDensity;

  const GlobalSearchPage({
    super.key,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.initialQuery = '',
    this.onOpenComicDetail,
    this.onOpenVideoDetail,
    this.onOpenSourceSearch,
    this.gridDensity = CadenceGridDensity.comfortable,
  });

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  late final GlobalSearchController _controller;
  late final TextEditingController _queryCtrl;
  final FocusNode _queryFocusNode = FocusNode();
  bool _openingDetail = false;

  @override
  void initState() {
    super.initState();
    _controller = GlobalSearchController(pluginHub: widget.pluginHub);
    _queryCtrl = TextEditingController(text: widget.initialQuery);
    _controller.addListener(_onControllerChanged);
    widget.pluginHub.addListener(_onHubChanged);
    if (widget.initialQuery.trim().isNotEmpty) {
      unawaited(_controller.submitSearch(widget.initialQuery));
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    widget.pluginHub.removeListener(_onHubChanged);
    _controller.dispose();
    _queryCtrl.dispose();
    _queryFocusNode.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _onHubChanged() {
    if (mounted) setState(() {});
  }

  bool _isAuthorized(PluginManifest plugin) =>
      widget.pluginHub.isPluginInstalled(plugin) &&
      widget.pluginHub.isPluginEnabled(plugin) &&
      widget.pluginHub.isVisible(plugin);

  Future<void> _openItem(PluginManifest plugin, MediaSearchItem item) async {
    if (!mounted || _openingDetail || !_isAuthorized(plugin)) return;
    unawaited(widget.pluginHub.recordSourceUsed(plugin));

    if (plugin.type == 'comic') {
      final entry = ComicShelfEntry(
        pluginId: plugin.id,
        repoUrl: plugin.repoUrl,
        mediaId: item.mediaId,
        title: item.title,
        coverUrl: item.cover,
        coverHeaders: item.coverHeaders,
        coverTransform: item.coverTransform,
        statusText: item.remark,
        sourceLabel: plugin.name,
        isFavorited: false,
      );
      widget.onOpenComicDetail?.call(entry);
      return;
    }

    if (widget.onOpenVideoDetail != null) {
      _openingDetail = true;
      try {
        await widget.onOpenVideoDetail!(plugin, item);
      } finally {
        _openingDetail = false;
      }
      return;
    }

    final startCatalogRev = widget.pluginHub.catalogRevision;
    final startVisibilityRev = widget.pluginHub.visibilityRevision;
    _openingDetail = true;
    try {
      final detail = await widget.pluginHub.getDetail(plugin, item.mediaId);
      if (!mounted ||
          startCatalogRev != widget.pluginHub.catalogRevision ||
          startVisibilityRev != widget.pluginHub.visibilityRevision ||
          !_isAuthorized(plugin)) {
        return;
      }
      if (detail.lines.isEmpty || detail.lines.first.episodes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该影片暂无可播线路或剧集')),
        );
        return;
      }
      final firstEp = detail.lines.first.episodes.first;
      final catalogItem = LocalCatalogItem(
        descriptor: SharedMediaDescriptor(
          pluginId: plugin.id,
          repoUrl: plugin.repoUrl,
          mediaId: item.mediaId,
          lineIndex: 0,
          epId: firstEp.epId,
          title: detail.title.isNotEmpty ? detail.title : item.title,
          episodeTitle: firstEp.title,
        ),
        sourceLabel: plugin.name,
        sourceLang: plugin.lang,
        sourceIsAdult: widget.pluginHub.isEffectivelyAdult(plugin),
        year: detail.year,
        status: detail.status ?? '',
        tags: detail.tags,
        subtitle: detail.desc,
        duration: Duration.zero,
        coverUrl: detail.cover.isNotEmpty ? detail.cover : item.cover,
        coverHeaders: detail.coverHeaders.isNotEmpty
            ? detail.coverHeaders
            : inheritedCoverHeaders(
                item.cover, detail.cover, item.coverHeaders),
        coverTransform: detail.coverTransform ??
            inheritedCoverTransform(
                item.cover, detail.cover, item.coverTransform),
        lines: detail.lines,
      );
      final hub = widget.pluginHub;
      final navigator = Navigator.of(context);
      final route = MaterialPageRoute<void>(
        builder: (_) => VideoDetailPage(
          item: catalogItem,
          pluginHub: widget.pluginHub,
          onPlayEpisode: widget.onPlayEpisode,
        ),
      );
      void closeRevokedDetail() {
        if (route.isActive && (!mounted || !_isAuthorized(plugin))) {
          // The source sheet is a separate route above the fallback detail.
          navigator.popUntil((top) => top is! ModalBottomSheetRoute);
          navigator.removeRoute(route);
        }
      }

      hub.addListener(closeRevokedDetail);
      try {
        await navigator.push(route);
      } finally {
        hub.removeListener(closeRevokedDetail);
      }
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

  void _openSourceHeader(PluginManifest plugin) {
    if (!_isAuthorized(plugin)) return;
    unawaited(widget.pluginHub.recordSourceUsed(plugin));
    widget.onOpenSourceSearch?.call(plugin, _controller.query.trim());
  }

  List<String> _availableLanguages() {
    final langs = <String>{};
    for (final plugin in widget.pluginHub.enabledPlugins) {
      if (!widget.pluginHub.isVisible(plugin)) continue;
      langs.add(ExtensionLanguageCatalog.normalizeTag(plugin.lang));
    }
    final sorted = langs.toList()..sort(ExtensionLanguageCatalog.compareLangs);
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildPage(context, constraints);
      },
    );
  }

  Widget _buildPage(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);
    final horizontalPad = constraints.maxWidth >= 900 ? 28.0 : 12.0;
    final usableWidth =
        (constraints.maxWidth - horizontalPad * 2).clamp(0.0, 1320.0);
    final sidePad = ((constraints.maxWidth - usableWidth) / 2)
        .clamp(horizontalPad, double.infinity);

    final isWide = constraints.maxWidth >= 720;
    final cardWidth = switch (widget.gridDensity) {
      CadenceGridDensity.compact => isWide ? 116.0 : 104.0,
      CadenceGridDensity.comfortable => isWide ? 132.0 : 114.0,
      CadenceGridDensity.spacious => isWide ? 148.0 : 128.0,
    };
    final cardHeight = cardWidth * 1.5;

    final availableLangs = _availableLanguages();
    final visibleResults = _controller.visibleResults;
    final hasQuery = _controller.query.trim().isNotEmpty;
    final visibleEnabledCount = widget.pluginHub.enabledPlugins
        .where(widget.pluginHub.isVisible)
        .length;

    return Scaffold(
      key: const ValueKey('global_search_page'),
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          onPressed: () {
            _controller.cancelAll();
            Navigator.of(context).maybePop();
          },
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        titleSpacing: 4,
        title: SizedBox(
          height: 42,
          child: TextField(
            key: const ValueKey('plugin_hub_search_input'),
            controller: _queryCtrl,
            focusNode: _queryFocusNode,
            autofocus: widget.initialQuery.trim().isEmpty,
            textInputAction: TextInputAction.search,
            onChanged: (value) {
              _controller.onQueryChanged(value);
              setState(() {});
            },
            onSubmitted: (value) => unawaited(_controller.submitSearch(value)),
            decoration: InputDecoration(
              isDense: true,
              hintText: '跨已启用图源搜索漫画或影视…',
              filled: true,
              fillColor: cs.surfaceContainer,
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              suffixIcon: _queryCtrl.text.isNotEmpty
                  ? IconButton(
                      tooltip: '清空搜索',
                      onPressed: () {
                        _queryCtrl.clear();
                        _controller.onQueryChanged('');
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide(color: cs.primary, width: 1.5),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 9,
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: '立即搜索',
            onPressed: _queryCtrl.text.trim().isEmpty
                ? null
                : () => unawaited(_controller.submitSearch(_queryCtrl.text)),
            icon: const Icon(Icons.arrow_forward_rounded),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(_controller.isSearching ? 3 : 0),
          child: _controller.isSearching
              ? LinearProgressIndicator(
                  key: const ValueKey('global_search_progress_bar'),
                  minHeight: 3,
                  value: _controller.totalCount > 0 &&
                          _controller.completedCount > 0
                      ? (_controller.completedCount / _controller.totalCount)
                          .clamp(0.0, 1.0)
                      : null,
                )
              : const SizedBox.shrink(),
        ),
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(sidePad, 10, sidePad, 8),
              sliver: SliverToBoxAdapter(
                child: SizedBox(
                  height: 40,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          key: const ValueKey('global_search_scope_all'),
                          selected: _controller.scope == GlobalSearchScope.all,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: const Text('全部已启用'),
                          onSelected: (_) =>
                              _controller.setScope(GlobalSearchScope.all),
                        ),
                        const SizedBox(width: 6),
                        ChoiceChip(
                          key: const ValueKey('global_search_scope_pinned'),
                          selected:
                              _controller.scope == GlobalSearchScope.pinnedOnly,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: const Icon(Icons.push_pin_outlined, size: 14),
                          label: const Text('仅置顶'),
                          onSelected: (_) => _controller
                              .setScope(GlobalSearchScope.pinnedOnly),
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          key: const ValueKey(
                              'global_search_only_results_chip'),
                          selected: _controller.onlyShowHasResults,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: const Text('仅显示有结果'),
                          onSelected: _controller.setOnlyShowHasResults,
                        ),
                        const SizedBox(width: 10),
                        for (final media in ExtensionMediaFilter.values) ...[
                          ChoiceChip(
                            key: ValueKey('global_search_media_${media.name}'),
                            selected: _controller.mediaFilter == media,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            label: Text(media.label),
                            onSelected: (_) =>
                                _controller.setMediaFilter(media),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (availableLangs.length >= 2) ...[
                          const SizedBox(width: 4),
                          ChoiceChip(
                            selected: _controller.langFilter == null,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            label: const Text('全部语言'),
                            onSelected: (_) => _controller.setLangFilter(null),
                          ),
                          const SizedBox(width: 6),
                          for (final lang in availableLangs) ...[
                            ChoiceChip(
                              selected: _controller.langFilter == lang,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              label: Text(
                                ExtensionLanguageCatalog.mihonBadgeLabel(lang),
                              ),
                              onSelected: (_) => _controller.setLangFilter(
                                _controller.langFilter == lang ? null : lang,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (!hasQuery)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      sidePad,
                      24,
                      sidePad,
                      24 + extraBottom,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.travel_explore_rounded,
                          size: 36,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '跨源全局搜索',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          visibleEnabledCount > 0
                              ? '将在 $visibleEnabledCount 个已启用图源中并行检索（最多 4 路并发）'
                              : '当前暂无已启用图源，请先在扩展页安装并启用图源',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_controller.totalCount == 0)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      sidePad,
                      24,
                      sidePad,
                      24 + extraBottom,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.search_off_rounded,
                          size: 34,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '当前筛选范围内暂无可搜索图源',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        if (_controller.scope == GlobalSearchScope.pinnedOnly ||
                            _controller.mediaFilter !=
                                ExtensionMediaFilter.all ||
                            _controller.langFilter != null)
                          TextButton(
                            onPressed: () {
                              _controller.setScope(GlobalSearchScope.all);
                              _controller
                                  .setMediaFilter(ExtensionMediaFilter.all);
                              _controller.setLangFilter(null);
                            },
                            child: const Text('重置筛选范围'),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            else if (visibleResults.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      sidePad,
                      24,
                      sidePad,
                      24 + extraBottom,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_controller.isSearching) ...[
                          const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '正在检索图源（${_controller.completedCount}/${_controller.totalCount}）…',
                            style: CadenceTypography.tabular(
                              theme.textTheme.bodySmall ?? const TextStyle(),
                            ),
                          ),
                        ] else ...[
                          Icon(
                            Icons.inbox_outlined,
                            size: 34,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '未找到有结果的图源',
                            style: theme.textTheme.titleSmall,
                          ),
                          if (_controller.onlyShowHasResults) ...[
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: () =>
                                  _controller.setOnlyShowHasResults(false),
                              child: const Text('显示全部图源状态'),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  sidePad,
                  4,
                  sidePad,
                  28 + extraBottom,
                ),
                sliver: SliverList.builder(
                  itemCount: visibleResults.length,
                  itemBuilder: (context, index) {
                    final result = visibleResults[index];
                    return _GlobalSearchSourceSection(
                      result: result,
                      showNsfw: widget.pluginHub.showNsfw,
                      isAdult:
                          widget.pluginHub.isEffectivelyAdult(result.plugin),
                      isPinned: widget.pluginHub.isPluginPinned(result.plugin),
                      cardWidth: cardWidth,
                      cardHeight: cardHeight,
                      onOpenSource: () => _openSourceHeader(result.plugin),
                      onOpenItem: (item) =>
                          unawaited(_openItem(result.plugin, item)),
                      onRetry: () =>
                          unawaited(_controller.retrySource(result.plugin)),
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

class _GlobalSearchSourceSection extends StatelessWidget {
  final GlobalSearchSourceResult result;
  final bool showNsfw;
  final bool isAdult;
  final bool isPinned;
  final double cardWidth;
  final double cardHeight;
  final VoidCallback onOpenSource;
  final ValueChanged<MediaSearchItem> onOpenItem;
  final VoidCallback onRetry;

  const _GlobalSearchSourceSection({
    required this.result,
    required this.showNsfw,
    required this.isAdult,
    required this.isPinned,
    required this.cardWidth,
    required this.cardHeight,
    required this.onOpenSource,
    required this.onOpenItem,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final plugin = result.plugin;
    final scopedKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);

    return Padding(
      key: ValueKey('global_search_source_$scopedKey'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('global_search_source_header_$scopedKey'),
              onTap: onOpenSource,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  children: [
                    ExtensionAvatar(plugin: plugin, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              plugin.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isPinned) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.push_pin_rounded,
                              size: 13,
                              color: cs.primary,
                            ),
                          ],
                          const SizedBox(width: 6),
                          Flexible(
                            flex: 2,
                            child: ExtensionMetaBadges.fromManifest(
                              plugin,
                              showNsfw: showNsfw,
                              isAdultOverride: isAdult,
                              singleLine: true,
                              keyPrefix: 'gs_$scopedKey',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    switch (result.status) {
                      GlobalSearchSourceStatus.loading => const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      GlobalSearchSourceStatus.success => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${result.items.length}${result.hasNextPage ? '+' : ''} 项',
                              style: CadenceTypography.tabular(
                                (theme.textTheme.labelSmall ??
                                        const TextStyle())
                                    .copyWith(color: cs.onSurfaceVariant),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                          ],
                        ),
                      GlobalSearchSourceStatus.empty => Text(
                          '无结果',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      GlobalSearchSourceStatus.error => Icon(
                          Icons.error_outline_rounded,
                          size: 17,
                          color: cs.error,
                        ),
                    },
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          switch (result.status) {
            GlobalSearchSourceStatus.loading => SizedBox(
                height: cardHeight,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: 3,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, _) => Container(
                    width: cardWidth,
                    height: cardHeight,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                ),
              ),
            GlobalSearchSourceStatus.success => SizedBox(
                height: cardHeight,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: result.items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, idx) {
                    final item = result.items[idx];
                    final isComic = plugin.type == 'comic';
                    final artwork = isComic
                        ? ComicCoverArtwork(
                            comic: ComicShelfEntry(
                              pluginId: plugin.id,
                              repoUrl: plugin.repoUrl,
                              mediaId: item.mediaId,
                              title: item.title,
                              coverUrl: item.cover,
                              coverHeaders: item.coverHeaders,
                              coverTransform: item.coverTransform,
                              coverSeed: idx,
                              sourceLabel: plugin.name,
                              isFavorited: false,
                            ),
                          )
                        : VideoPosterArtwork(
                            mediaId: item.mediaId,
                            coverUrl: item.cover,
                            coverHeaders: item.coverHeaders,
                            coverTransform: item.coverTransform,
                            paletteIndex: idx,
                          );
                    return SizedBox(
                      width: cardWidth,
                      height: cardHeight,
                      child: MihonPosterCard(
                        key: ValueKey(
                          'global_search_card_$scopedKey::${item.mediaId}',
                        ),
                        artwork: artwork,
                        title: item.title,
                        topLeftBadge:
                            item.remark.isNotEmpty ? item.remark : null,
                        topLeftBadgeTonal: true,
                        enableDesktopHoverActions: false,
                        onTap: () => onOpenItem(item),
                      ),
                    );
                  },
                ),
              ),
            GlobalSearchSourceStatus.empty => Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '该图源未找到匹配结果',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            GlobalSearchSourceStatus.error => Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        result.errorMessage ?? '该图源暂时不可用',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      key: ValueKey('global_search_source_retry_$scopedKey'),
                      onPressed: onRetry,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              ),
          },
        ],
      ),
    );
  }
}
