import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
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

/// Cross-platform adaptive Comic Detail Page:
/// - Desktop (`>= 900dp`): Native split-pane layout (fixed `360dp` gallery info
///   left rail + independently scrollable clean single-column chapter list).
/// - Mobile (`< 900dp`): Mihon-inspired vertical flow with soft cover ambient
///   header, compact action bar, collapsible 2-line synopsis, single-column
///   chapter list, and bottom floating CTA clearing Android 3-button nav bars.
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
  bool _synopsisExpanded = false;

  @override
  void initState() {
    super.initState();
    _comic = widget.hubController?.findBook(widget.comic) ??
        widget.comic;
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

  List<ComicChapterItem> get _visibleChapters {
    final q = _chapterFilterCtrl.text.trim().toLowerCase();
    final list = _comic.chapters.where((c) {
      if (q.isEmpty) return true;
      return c.title.toLowerCase().contains(q) ||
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
            SnackBar(content: Text('收藏保存失败（${error.runtimeType}）')));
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

  Future<void> _openCoReadSheet() async {
    final chapter = _primaryChapter;
    if (chapter == null) return;
    final selectedMode = await showModalBottomSheet<SessionMode>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final colorScheme = theme.colorScheme;
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + extraBottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('发起同看', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  '从「${_comic.title} · ${chapter.title}」开启共读',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 18),
                FilledButton.tonalIcon(
                  key: const ValueKey('comic_detail_start_duo_btn'),
                  onPressed: () =>
                      Navigator.of(sheetCtx).pop(SessionMode.duoPrivate),
                  icon: Icon(
                    Icons.favorite_outline_rounded,
                    color: colorScheme.tertiary,
                  ),
                  label: const Text('私密双人共读'),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const ValueKey('comic_detail_start_party_btn'),
                  onPressed: () =>
                      Navigator.of(sheetCtx).pop(SessionMode.partyRoom),
                  icon: Icon(
                    Icons.groups_outlined,
                    color: colorScheme.secondary,
                  ),
                  label: const Text('好友多人共读'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  key: const ValueKey('comic_detail_co_read_cancel_btn'),
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  child: const Text('取消'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selectedMode != null && mounted) {
      await _launchReader(chapter, initialMode: selectedMode);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;
        if (isDesktop) {
          return _buildDesktopSplitLayout(context);
        }
        return _buildMobileVerticalLayout(context);
      },
    );
  }

  Widget _buildDesktopSplitLayout(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final primaryChapter = _primaryChapter;
    final chapters = _visibleChapters;
    final (ambientStart, ambientEnd, _, _) =
        comicCoverPaletteFor(_comic.coverSeed);

    return Scaffold(
      key: const ValueKey('comic_detail_desktop_layout'),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                border: Border(
                  bottom: BorderSide(color: colorScheme.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  TextButton.icon(
                    key: const ValueKey('comic_detail_back_btn'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 19),
                    label: const Text('返回书架'),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    key: const ValueKey('comic_detail_invite_btn'),
                    onPressed: primaryChapter == null ? null : _openCoReadSheet,
                    icon: const Icon(Icons.group_add_outlined, size: 18),
                    label: const Text('邀请一起看'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: const ValueKey('comic_detail_desktop_left_pane'),
                    width: 360,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
                        border: Border(
                          right: BorderSide(color: colorScheme.outlineVariant),
                        ),
                      ),
                      child: SingleChildScrollView(
                        child: Stack(
                          children: [
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 150,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      ambientStart.withValues(alpha: 0.28),
                                      ambientEnd.withValues(alpha: 0.12),
                                      colorScheme.surface.withValues(alpha: 0),
                                    ],
                                  ),
                                ),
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
                                          width: 118,
                                          height: 177,
                                          child:
                                              ComicCoverArtwork(comic: _comic),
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
                                              _comic.title,
                                              style:
                                                  theme.textTheme.titleLarge,
                                            ),
                                            if (_comic.author.isNotEmpty) ...[
                                              const SizedBox(height: 6),
                                              Text(
                                                _comic.author,
                                                style:
                                                    theme.textTheme.bodyMedium
                                                        ?.copyWith(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 10),
                                            Text(
                                              '${_comic.statusText} · ${_comic.defaultMode.label}',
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
                                  const SizedBox(height: 22),
                                  SizedBox(
                                    width: double.infinity,
                                    child: FilledButton.icon(
                                      key: const ValueKey(
                                        'comic_detail_primary_read_btn',
                                      ),
                                      onPressed: primaryChapter == null
                                          ? null
                                          : () => _launchReader(primaryChapter),
                                      icon: const Icon(
                                        Icons.play_arrow_rounded,
                                        size: 20,
                                      ),
                                      label: Text(
                                        _comic.hasProgress
                                            ? '继续阅读 ${primaryChapter?.title ?? ''}'
                                            : '开始阅读',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          key: const ValueKey(
                                            'comic_detail_fav_btn',
                                          ),
                                          onPressed: _toggleFavorite,
                                          icon: Icon(
                                            _comic.isFavorited
                                                ? Icons.favorite_rounded
                                                : Icons
                                                    .favorite_outline_rounded,
                                            size: 18,
                                            color: _comic.isFavorited
                                                ? colorScheme.tertiary
                                                : null,
                                          ),
                                          label: Text(
                                            _comic.isFavorited ? '已收藏' : '加入书架',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: primaryChapter == null
                                              ? null
                                              : _openCoReadSheet,
                                          icon: const Icon(
                                            Icons.people_outline_rounded,
                                            size: 18,
                                          ),
                                          label: const Text('发起同看'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_comic.description.isNotEmpty) ...[
                                    const SizedBox(height: 22),
                                    Text(
                                      '简介',
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _comic.description,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  if (_comic.tags.isNotEmpty) ...[
                                    const SizedBox(height: 16),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final tag
                                            in _comic.tags.take(3))
                                          Chip(
                                            label: Text(tag),
                                            visualDensity:
                                                VisualDensity.compact,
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
                  ),
                  Expanded(
                    key: const ValueKey('comic_detail_desktop_right_pane'),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(28, 20, 28, 14),
                          child: Row(
                            children: [
                              Text(
                                '共 ${_comic.chapters.length} 话',
                                style: CadenceTypography.tabular(
                                  theme.textTheme.titleMedium ??
                                      const TextStyle(),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 260),
                                  child: TextField(
                                    key: const ValueKey(
                                      'comic_detail_chapter_filter',
                                    ),
                                    controller: _chapterFilterCtrl,
                                    onChanged: (_) => setState(() {}),
                                    decoration: const InputDecoration(
                                      hintText: '筛选话次…',
                                      isDense: true,
                                      prefixIcon: Icon(
                                        Icons.search_rounded,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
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
                        const Divider(height: 1),
                        Expanded(
                          child: ListView.separated(
                            key: const ValueKey('comic_detail_chapter_list'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 16,
                            ),
                            itemCount: chapters.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 6),
                            itemBuilder: (context, index) => _ChapterListRow(
                              chapter: chapters[index],
                              isRead: _comic.isChapterRead(
                                chapters[index].chapterId,
                              ),
                              isCurrentResume: chapters[index].chapterId ==
                                  _comic.lastChapterId,
                              resumePageIndex: _comic.lastPageIndex,
                              onTap: () => _launchReader(chapters[index]),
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
    final primaryChapter = _primaryChapter;
    final chapters = _visibleChapters;
    final extraBottom = cadenceExtraBottomClearance(context);
    final (ambientStart, ambientEnd, _, _) =
        comicCoverPaletteFor(_comic.coverSeed);

    return Scaffold(
      key: const ValueKey('comic_detail_mobile_layout'),
      body: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        ambientStart.withValues(alpha: 0.30),
                        ambientEnd.withValues(alpha: 0.14),
                        colorScheme.surface,
                      ],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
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
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              const Spacer(),
                              IconButton(
                                key: const ValueKey('comic_detail_invite_btn'),
                                tooltip: '邀请一起看',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: primaryChapter == null
                                    ? null
                                    : _openCoReadSheet,
                                icon: const Icon(Icons.group_add_outlined),
                              ),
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
                                  child: ComicCoverArtwork(comic: _comic),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 6),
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
                                    const SizedBox(height: 8),
                                    Text(
                                      '${_comic.statusText} · ${_comic.defaultMode.label}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const ValueKey('comic_detail_fav_btn'),
                                  onPressed: _toggleFavorite,
                                  icon: Icon(
                                    _comic.isFavorited
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_outline_rounded,
                                    size: 18,
                                    color: _comic.isFavorited
                                        ? colorScheme.tertiary
                                        : null,
                                  ),
                                  label: Text(
                                    _comic.isFavorited ? '已收藏' : '加入书架',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: primaryChapter == null
                                      ? null
                                      : _openCoReadSheet,
                                  icon: const Icon(
                                    Icons.people_outline_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('邀请同看'),
                                ),
                              ),
                            ],
                          ),
                          if (_comic.description.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => setState(
                                () => _synopsisExpanded = !_synopsisExpanded,
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _comic.description,
                                      maxLines: _synopsisExpanded ? null : 2,
                                      overflow: _synopsisExpanded
                                          ? TextOverflow.visible
                                          : TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.bodyMedium?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _synopsisExpanded ? '收起简介' : '展开简介',
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        color: colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (_comic.tags.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final tag in _comic.tags.take(3))
                                  Chip(
                                    label: Text(tag),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                  child: Row(
                    children: [
                      Text(
                        '共 ${_comic.chapters.length} 话',
                        style: CadenceTypography.tabular(
                          theme.textTheme.titleMedium ?? const TextStyle(),
                        ),
                      ),
                      const Spacer(),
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
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  96 + extraBottom,
                ),
                sliver: SliverList.separated(
                  itemCount: chapters.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) => _ChapterListRow(
                    chapter: chapters[index],
                    isRead: _comic.isChapterRead(chapters[index].chapterId),
                    isCurrentResume:
                        chapters[index].chapterId == _comic.lastChapterId,
                    resumePageIndex: _comic.lastPageIndex,
                    onTap: () => _launchReader(chapters[index]),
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
}

/// Clean single-column chapter list row (owner-decided default #2):
/// - Crisp title for unread, primaryContainer highlight for current resume,
///   subtly dimmed `onSurfaceVariant` for read chapters (`read_chapter_ids`).
/// - Displays formatted `updated_at_ms` ONLY when non-null; omits date & separator
///   gracefully when absent.
class _ChapterListRow extends StatelessWidget {
  final ComicChapterItem chapter;
  final bool isRead;
  final bool isCurrentResume;
  final int resumePageIndex;
  final VoidCallback onTap;

  const _ChapterListRow({
    required this.chapter,
    required this.isRead,
    required this.isCurrentResume,
    required this.resumePageIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final formattedDate = chapter.formattedUpdatedAt;

    final titleColor = isCurrentResume
        ? colorScheme.onPrimaryContainer
        : isRead
            ? colorScheme.onSurfaceVariant.withValues(alpha: 0.72)
            : colorScheme.onSurface;

    final metaParts = <String>[];
    if (formattedDate != null) {
      metaParts.add(formattedDate);
    }
    if (isCurrentResume) {
      final total = chapter.pageCount;
      metaParts.add(
        total != null && total > 0
            ? '读至第 ${resumePageIndex + 1}/$total 页'
            : '读至第 ${resumePageIndex + 1} 页',
      );
    } else if (isRead) {
      metaParts.add('已读');
    } else if (chapter.pageCount != null && chapter.pageCount! > 0) {
      metaParts.add('${chapter.pageCount} 页');
    }

    return Material(
      key: ValueKey('comic_chapter_row_${chapter.chapterId}'),
      color: isCurrentResume
          ? colorScheme.primaryContainer.withValues(alpha: 0.72)
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isCurrentResume
              ? colorScheme.primary.withValues(alpha: 0.45)
              : colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              if (isCurrentResume) ...[
                Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chapter.title,
                      key: ValueKey('comic_chapter_title_${chapter.chapterId}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: titleColor,
                        fontWeight:
                            isCurrentResume ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        metaParts.join(' · '),
                        key:
                            ValueKey('comic_chapter_meta_${chapter.chapterId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelSmall ?? const TextStyle())
                              .copyWith(
                            color: isCurrentResume
                                ? colorScheme.onPrimaryContainer
                                    .withValues(alpha: 0.85)
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
