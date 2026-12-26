import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../home/widgets/mihon_detail_components.dart';
import 'comic_hub_controller.dart';
import 'comic_reader_adapter.dart';
import 'comic_reader_page.dart';
import 'comic_ui_models.dart';
import 'widgets/comic_cover_art.dart';

/// Callback invoked when the user starts reading a chapter from the detail page.
typedef OpenComicChapterCallback = void Function(
  ComicShelfEntry comic,
  ComicChapterItem chapter, {
  SessionMode initialMode,
  int initialPageIndex,
});

/// Cross-platform adaptive Mihon-grade Comic Detail Page:
/// - Desktop (`>= 900dp`): Native split-pane layout (fixed `356dp` ambient info
///   + 4-action left pane + independently scrollable clean single-column chapter list).
/// - Mobile (`< 900dp`): Soft ambient header + 2:3 cover + 4-action bar + collapsible
///   3-line synopsis + borderless single-column chapter list + bottom Extended FAB
///   clearing Android 48dp 3-button nav bars.
class ComicDetailPage extends StatefulWidget {
  final ComicShelfEntry comic;
  final ComicHubController? hubController;
  final OpenComicChapterCallback? onOpenChapter;
  final WidgetBuilder? readerCanvasBuilder;
  final Future<List<ComicPageImage>> Function(
    ComicShelfEntry comic,
    ComicChapterItem chapter,
  )? onLoadChapterPages;
  final String serverBaseUrl;
  final String nickname;

  const ComicDetailPage({
    super.key,
    required this.comic,
    this.hubController,
    this.onOpenChapter,
    this.readerCanvasBuilder,
    this.onLoadChapterPages,
    this.serverBaseUrl = '',
    this.nickname = '念念',
  });

  @override
  State<ComicDetailPage> createState() => _ComicDetailPageState();
}

class _ComicDetailPageState extends State<ComicDetailPage> {
  final TextEditingController _chapterFilterCtrl = TextEditingController();
  late ComicShelfEntry _comic;
  bool _descending = true;
  bool _unreadOnly = false;
  bool _synopsisExpanded = false;

  @override
  void initState() {
    super.initState();
    _comic = widget.hubController?.findBook(widget.comic) ?? widget.comic;
    widget.hubController?.addListener(_syncFromHub);
  }

  @override
  void dispose() {
    widget.hubController?.removeListener(_syncFromHub);
    _chapterFilterCtrl.dispose();
    super.dispose();
  }

  void _syncFromHub() {
    final fresh = widget.hubController?.findBook(_comic);
    if (fresh != null && mounted) {
      setState(() => _comic = fresh);
    }
  }

  List<ComicChapterItem> _visibleChapters(Map<String, String> displayTitles) {
    final q = _chapterFilterCtrl.text.trim().toLowerCase();
    final list = _comic.chapters.where((c) {
      if (_unreadOnly && _comic.isChapterRead(c.chapterId)) return false;
      if (q.isEmpty) return true;
      final resolvedTitle = displayTitles[c.chapterId] ?? c.displayTitle;
      return c.title.toLowerCase().contains(q) ||
          resolvedTitle.toLowerCase().contains(q) ||
          c.chapterId.toLowerCase().contains(q);
    }).toList();
    list.sort(
      (a, b) =>
          _descending ? b.index.compareTo(a.index) : a.index.compareTo(b.index),
    );
    return list;
  }

  ComicChapterItem? get _primaryChapter =>
      _comic.resumeChapter ??
      (_comic.chapters.isNotEmpty ? _comic.chapters.last : null);

  Future<void> _toggleFavorite() async {
    if (widget.hubController != null) {
      try {
        await widget.hubController!.toggleFavorite(_comic);
      } on Object catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('收藏保存失败（${error.runtimeType}）')),
          );
        }
      }
    } else {
      setState(() => _comic = _comic.copyWith(isFavorited: !_comic.isFavorited));
    }
  }

  Future<void> _launchReader(
    ComicChapterItem chapter, {
    SessionMode initialMode = SessionMode.solo,
    int? initialPageIndex,
  }) async {
    final startPage = initialPageIndex ??
        (chapter.chapterId == _comic.lastChapterId ? _comic.lastPageIndex : 0);
    if (widget.onOpenChapter != null) {
      widget.onOpenChapter!(
        _comic,
        chapter,
        initialMode: initialMode,
        initialPageIndex: startPage,
      );
      return;
    }

    final initialSync = switch (initialMode) {
      SessionMode.solo => const ComicSyncSnapshot(mode: SessionMode.solo),
      SessionMode.duoPrivate => ComicSyncSnapshot(
          mode: SessionMode.duoPrivate,
          spaceName: '我们的双人漫画室',
          inviteCode: '482910',
          isLocked: true,
          myDeviceId: 'dev_me',
          hostDeviceId: 'dev_me',
          leaderId: 'dev_me',
          followMode: ComicFollowMode.viewportFollow,
          anchorChapterId: chapter.chapterId,
          anchorPageIndex: startPage,
          members: [
            ComicMemberPosition(
              deviceId: 'dev_me',
              nickname: widget.nickname,
              colorHex: '#964F5E',
              chapterId: chapter.chapterId,
              pageIndex: startPage,
              isHost: true,
            ),
            ComicMemberPosition(
              deviceId: 'dev_partner',
              nickname: '小葵',
              colorHex: '#C97D6E',
              chapterId: chapter.chapterId,
              pageIndex: startPage,
            ),
          ],
        ),
      SessionMode.partyRoom => ComicSyncSnapshot(
          mode: SessionMode.partyRoom,
          spaceName: '好友共读房',
          inviteCode: '619304',
          isLocked: false,
          myDeviceId: 'dev_me',
          hostDeviceId: 'dev_me',
          leaderId: 'dev_me',
          followMode: ComicFollowMode.freeRead,
          anchorChapterId: chapter.chapterId,
          anchorPageIndex: startPage,
          members: [
            ComicMemberPosition(
              deviceId: 'dev_me',
              nickname: widget.nickname,
              colorHex: '#2F6575',
              chapterId: chapter.chapterId,
              pageIndex: startPage,
              isHost: true,
            ),
          ],
        ),
    };

    final adapter = ComicReaderAdapter(
      comic: _comic,
      initialChapter: chapter,
      initialPageIndex: startPage,
      initialSyncState: initialSync,
      onLoadChapterPages: widget.onLoadChapterPages,
      onUserViewportChanged: (chId, pageIdx, ratio) {
        widget.hubController?.recordReadingProgress(
          comic: _comic,
          chapterId: chId,
          pageIndex: pageIdx,
          pageTotal: chapter.pageCount ?? 4,
          viewportRatio: ratio,
          markChapterRead: pageIdx >= ((chapter.pageCount ?? 4) - 1),
        );
      },
    );

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicReaderPage(
          adapter: adapter,
          serverBaseUrl: widget.serverBaseUrl,
          nickname: widget.nickname,
          canvasSurfaceBuilder: widget.readerCanvasBuilder,
        ),
      ),
    );
    adapter.dispose();
  }

  static AppleGroupedTilePosition _groupedPosition(int index, int count) {
    if (count <= 1) return AppleGroupedTilePosition.single;
    if (index == 0) return AppleGroupedTilePosition.first;
    if (index == count - 1) return AppleGroupedTilePosition.last;
    return AppleGroupedTilePosition.middle;
  }

  Widget _buildFramedCover({
    required double width,
    required double height,
    required bool isDark,
  }) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ComicCoverArtwork(comic: _comic),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                  width: CadenceTokens.hairlineWidth,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCoReadSheet() async {
    final chapter = _primaryChapter;
    if (chapter == null) return;
    final selectedMode = await showModalBottomSheet<SessionMode>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        final colorScheme = Theme.of(sheetCtx).colorScheme;
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppleSheetHeader(
                title: '发起一起看',
                subtitle:
                    '从「${_comic.title} · ${_comic.chapterDisplayTitle(chapter)}」开启共读',
                showGrabber: false,
                onClose: () => Navigator.of(sheetCtx).pop(),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 20 + extraBottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppleGroupedSection(
                        dividerIndent: 56,
                        children: [
                          AppleGroupedRow(
                            key: const ValueKey('comic_detail_start_duo_btn'),
                            icon: Icons.favorite_rounded,
                            iconBackground: colorScheme.tertiary,
                            title: '私密双人共读',
                            subtitle: '专属情侣空间，支持同屏跟随与心意互动',
                            showChevron: true,
                            onTap: () => Navigator.of(sheetCtx)
                                .pop(SessionMode.duoPrivate),
                          ),
                          AppleGroupedRow(
                            key:
                                const ValueKey('comic_detail_start_party_btn'),
                            icon: Icons.groups_rounded,
                            iconBackground: colorScheme.secondary,
                            title: '好友多人共读',
                            subtitle: '多人同步或自由浏览，支持主持人控场',
                            showChevron: true,
                            onTap: () => Navigator.of(sheetCtx)
                                .pop(SessionMode.partyRoom),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        key: const ValueKey('comic_detail_co_read_cancel_btn'),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    if (selectedMode != null && mounted) {
      await _launchReader(chapter, initialMode: selectedMode);
    }
  }

  void _openSourceInfoSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        final colorScheme = Theme.of(sheetCtx).colorScheme;
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.85;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppleSheetHeader(
                  title: '漫画来源与信息',
                  showGrabber: false,
                  onClose: () => Navigator.of(sheetCtx).pop(),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    key: const ValueKey('comic_source_sheet_scroll'),
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 20 + extraBottom),
                    child: AppleGroupedSection(
                      dividerIndent: 56,
                      children: [
                        AppleGroupedRow(
                          icon: Icons.layers_outlined,
                          iconBackground: colorScheme.primary,
                          title: _comic.sourceLabel,
                          subtitle: '插件标识：${_comic.pluginId}',
                        ),
                        AppleGroupedRow(
                          key: const ValueKey('comic_source_mode_tile'),
                          icon: Icons.chrome_reader_mode_outlined,
                          iconBackground: colorScheme.secondary,
                          title: '推荐阅读方式：${_comic.defaultMode.fullLabel}',
                          subtitle: _comic.unreadCount > 0
                              ? '未读 ${_comic.unreadCount} 话 · 共 ${_comic.chapters.length} 话'
                              : '全部已读 · 共 ${_comic.chapters.length} 话',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<MihonDetailAction> _buildFourActions(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final primaryChapter = _primaryChapter;
    return [
      MihonDetailAction(
        buttonKey: const ValueKey('comic_detail_fav_btn'),
        icon: _comic.isFavorited
            ? Icons.favorite_rounded
            : Icons.favorite_outline_rounded,
        label: _comic.isFavorited ? '在书架' : '收藏',
        highlighted: _comic.isFavorited,
        highlightColor: colorScheme.tertiary,
        onTap: _toggleFavorite,
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('comic_detail_primary_read_btn'),
        icon: Icons.play_arrow_rounded,
        label: _comic.hasProgress ? '继续' : '开始',
        highlighted: true,
        onTap:
            primaryChapter == null ? null : () => _launchReader(primaryChapter),
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('comic_detail_invite_btn'),
        icon: Icons.people_outline_rounded,
        label: '一起看',
        onTap: primaryChapter == null ? null : _openCoReadSheet,
      ),
      MihonDetailAction(
        buttonKey: const ValueKey('comic_detail_source_btn'),
        icon: Icons.layers_outlined,
        label: '来源',
        onTap: _openSourceInfoSheet,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        if (constraints.maxWidth >= 900) {
          return _buildDesktopSplitLayout(context);
        }
        return _buildMobileVerticalLayout(context);
      },
    );
  }

  Widget _buildDesktopSplitLayout(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final primaryChapter = _primaryChapter;
    final displayTitles = ComicChapterItem.resolveDisplayTitles(_comic.chapters);
    final chapters = _visibleChapters(displayTitles);
    final (ambientStart, ambientEnd, _, _) =
        comicCoverPaletteFor(_comic.coverSeed);
    final hasInfoSection =
        _comic.description.isNotEmpty || _comic.tags.isNotEmpty;

    return Scaffold(
      key: const ValueKey('comic_detail_desktop_layout'),
      body: SafeArea(
        child: Column(
          children: [
            AppleFrostedBar(
              showBottomBorder: true,
              child: SizedBox(
                height: 52,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      TextButton.icon(
                        key: const ValueKey('comic_detail_back_btn'),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.chevron_left_rounded, size: 22),
                        label: const Text('返回书架'),
                      ),
                      const Spacer(),
                      if (primaryChapter != null)
                        Flexible(
                          child: FilledButton.icon(
                            onPressed: () => _launchReader(primaryChapter),
                            style: FilledButton.styleFrom(
                              shape: const StadiumBorder(),
                              minimumSize: const Size(48, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                            ),
                            icon:
                                const Icon(Icons.play_arrow_rounded, size: 19),
                            label: Text(
                              _comic.hasProgress
                                  ? '继续阅读 ${displayTitles[primaryChapter.chapterId] ?? primaryChapter.displayTitle}'
                                  : '开始阅读',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: const ValueKey('comic_detail_desktop_left_pane'),
                    width: 356,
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
                              height: 196,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildFramedCover(
                                      width: 112,
                                      height: 168,
                                      isDark: isDark,
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const SizedBox(height: 4),
                                          Text(
                                            _comic.title,
                                            style: theme.textTheme.titleLarge,
                                          ),
                                          if (_comic.author.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            Text(
                                              _comic.author,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 8),
                                          Text(
                                            '${_comic.statusText} · ${_comic.sourceLabel}',
                                            style: theme.textTheme.bodySmall,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            _comic.unreadCount > 0
                                                ? '未读 ${_comic.unreadCount} 话 / 共 ${_comic.chapters.length} 话'
                                                : '全部已读 · 共 ${_comic.chapters.length} 话',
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
                                AppleGroupedSection(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 2,
                                      ),
                                      child: MihonDetailActionBar(
                                        actions: _buildFourActions(context),
                                      ),
                                    ),
                                  ],
                                ),
                                if (hasInfoSection) ...[
                                  const SizedBox(height: 16),
                                  AppleGroupedSection(
                                    header: '简介',
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (_comic.description.isNotEmpty)
                                              MihonCollapsibleSynopsis(
                                                text: _comic.description,
                                                expanded: _synopsisExpanded,
                                                onToggle: () => setState(
                                                  () => _synopsisExpanded =
                                                      !_synopsisExpanded,
                                                ),
                                              ),
                                            if (_comic.description.isNotEmpty &&
                                                _comic.tags.isNotEmpty)
                                              const SizedBox(height: 10),
                                            if (_comic.tags.isNotEmpty)
                                              MihonTagWrap(tags: _comic.tags),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const AppleHairlineDivider(axis: Axis.vertical),
                  Expanded(
                    key: const ValueKey('comic_detail_desktop_right_pane'),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 14, 20, 12),
                          child: Row(
                            children: [
                              Text(
                                '共 ${_comic.chapters.length} 话',
                                style: CadenceTypography.tabular(
                                  theme.textTheme.titleMedium ??
                                      const TextStyle(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              MihonInlineFilterPills(
                                unreadOnly: _unreadOnly,
                                allKey: const ValueKey(
                                  'comic_detail_filter_all',
                                ),
                                unreadKey: const ValueKey(
                                  'comic_detail_filter_unread',
                                ),
                                onChanged: (v) =>
                                    setState(() => _unreadOnly = v),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 220),
                                    child: AppleSearchField(
                                      fieldKey: const ValueKey(
                                        'comic_detail_chapter_filter',
                                      ),
                                      controller: _chapterFilterCtrl,
                                      hintText: '筛选话次…',
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton.icon(
                                key: const ValueKey('comic_detail_sort_btn'),
                                onPressed: () =>
                                    setState(() => _descending = !_descending),
                                icon: const Icon(
                                  Icons.swap_vert_rounded,
                                  size: 18,
                                ),
                                label: Text(_descending ? '倒序' : '正序'),
                              ),
                            ],
                          ),
                        ),
                        const AppleHairlineDivider(),
                        Expanded(
                          child: chapters.isEmpty
                              ? AppleEmptyState(
                                  icon: Icons.auto_stories_outlined,
                                  title: _unreadOnly ? '所有话次均已读完' : '未找到匹配话次',
                                )
                              : ListView.builder(
                                  key: const ValueKey(
                                    'comic_detail_chapter_list',
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    14,
                                    24,
                                    24,
                                  ),
                                  itemCount: chapters.length,
                                  itemBuilder: (context, index) =>
                                      AppleGroupedSliverTile(
                                    position: _groupedPosition(
                                      index,
                                      chapters.length,
                                    ),
                                    dividerIndent: 16,
                                    child: _buildChapterRow(
                                      chapters[index],
                                      displayTitles,
                                    ),
                                  ),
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
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final primaryChapter = _primaryChapter;
    final displayTitles = ComicChapterItem.resolveDisplayTitles(_comic.chapters);
    final chapters = _visibleChapters(displayTitles);
    final extraBottom = cadenceExtraBottomClearance(context);
    final compactHeight = MediaQuery.sizeOf(context).height < 500;
    final coverWidth = compactHeight ? 72.0 : 104.0;
    final coverHeight = compactHeight ? 108.0 : 156.0;
    final (ambientStart, ambientEnd, _, _) =
        comicCoverPaletteFor(_comic.coverSeed);
    final hasInfoSection =
        _comic.description.isNotEmpty || _comic.tags.isNotEmpty;

    return Scaffold(
      key: const ValueKey('comic_detail_mobile_layout'),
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
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  key: const ValueKey('comic_detail_back_btn'),
                                  tooltip: '返回',
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                  icon: const Icon(Icons.chevron_left_rounded,
                                      size: 28),
                                ),
                                const Spacer(),
                              ],
                            ),
                            SizedBox(height: compactHeight ? 2 : 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildFramedCover(
                                  width: coverWidth,
                                  height: coverHeight,
                                  isDark: isDark,
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(height: compactHeight ? 2 : 6),
                                      Text(
                                        _comic.title,
                                        style: theme.textTheme.titleLarge,
                                      ),
                                      if (_comic.author.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          _comic.author,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 6),
                                      Text(
                                        '${_comic.statusText} · ${_comic.sourceLabel}',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: compactHeight ? 8 : 16),
                            AppleGroupedSection(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: MihonDetailActionBar(
                                    actions: _buildFourActions(context),
                                  ),
                                ),
                              ],
                            ),
                            if (hasInfoSection) ...[
                              const SizedBox(height: 14),
                              AppleGroupedSection(
                                header: '简介',
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (_comic.description.isNotEmpty)
                                          MihonCollapsibleSynopsis(
                                            text: _comic.description,
                                            expanded: _synopsisExpanded,
                                            onToggle: () => setState(
                                              () => _synopsisExpanded =
                                                  !_synopsisExpanded,
                                            ),
                                          ),
                                        if (_comic.description.isNotEmpty &&
                                            _comic.tags.isNotEmpty)
                                          const SizedBox(height: 10),
                                        if (_comic.tags.isNotEmpty)
                                          MihonTagWrap(tags: _comic.tags),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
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
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '共 ${_comic.chapters.length} 话',
                            style: CadenceTypography.tabular(
                              theme.textTheme.titleMedium ?? const TextStyle(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          MihonInlineFilterPills(
                            unreadOnly: _unreadOnly,
                            allKey: const ValueKey('comic_detail_filter_all'),
                            unreadKey:
                                const ValueKey('comic_detail_filter_unread'),
                            onChanged: (v) => setState(() => _unreadOnly = v),
                          ),
                        ],
                      ),
                      TextButton.icon(
                        key: const ValueKey('comic_detail_sort_btn'),
                        onPressed: () =>
                            setState(() => _descending = !_descending),
                        icon: const Icon(Icons.swap_vert_rounded, size: 18),
                        label: Text(_descending ? '倒序' : '正序'),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 96 + extraBottom),
                sliver: chapters.isEmpty
                    ? SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: AppleEmptyState(
                            icon: Icons.auto_stories_outlined,
                            title: _unreadOnly ? '所有话次均已读完' : '暂无章节',
                          ),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: chapters.length,
                        itemBuilder: (context, index) => AppleGroupedSliverTile(
                          position: _groupedPosition(index, chapters.length),
                          dividerIndent: 16,
                          child: _buildChapterRow(
                            chapters[index],
                            displayTitles,
                          ),
                        ),
                      ),
              ),
            ],
          ),
          if (primaryChapter != null)
            Positioned(
              right: 16,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: 16 + extraBottom),
                  child: FloatingActionButton.extended(
                    key: const ValueKey('comic_detail_mobile_read_fab'),
                    shape: const StadiumBorder(),
                    elevation: 2,
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    onPressed: () => _launchReader(primaryChapter),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(_comic.hasProgress ? '继续阅读' : '开始阅读'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChapterRow(
    ComicChapterItem chapter,
    Map<String, String> displayTitles,
  ) {
    final isRead = _comic.isChapterRead(chapter.chapterId);
    final isCurrentResume = chapter.chapterId == _comic.lastChapterId;
    final formattedDate = chapter.formattedUpdatedAt;

    final metaParts = <String>[];
    if (formattedDate != null) {
      metaParts.add(formattedDate);
    }
    if (isCurrentResume) {
      final total = chapter.pageCount;
      metaParts.add(
        total != null && total > 0
            ? '读至第 ${_comic.lastPageIndex + 1}/$total 页'
            : '读至第 ${_comic.lastPageIndex + 1} 页',
      );
    } else if (isRead) {
      metaParts.add('已读');
    } else if (chapter.pageCount != null && chapter.pageCount! > 0) {
      metaParts.add('${chapter.pageCount} 页');
    }

    return MihonListRow(
      rowKey: ValueKey('comic_chapter_row_${chapter.chapterId}'),
      titleKey: ValueKey('comic_chapter_title_${chapter.chapterId}'),
      metaKey: ValueKey('comic_chapter_meta_${chapter.chapterId}'),
      title: displayTitles[chapter.chapterId] ?? chapter.displayTitle,
      subtitle: metaParts.isNotEmpty ? metaParts.join(' · ') : null,
      isCompleted: isRead,
      isCurrent: isCurrentResume,
      onTap: () => _launchReader(chapter),
    );
  }
}
