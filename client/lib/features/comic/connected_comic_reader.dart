import 'dart:async';

import '../../core/comic/comic_models.dart';
import '../../core/comic/local_comic_controller.dart';
import '../../core/config/room_preferences.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/comic_protocol.dart' as wire;
import '../../core/sync/space_api_client.dart';
import '../../core/sync/sync_session_controller.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../plugins/plugin_hub_controller.dart';
import '../plugins/widgets/source_settings_sheet.dart';
import '../../core/platform/site_webview_bridge.dart';
import '../rooms/widgets/room_media_switcher_sheet.dart';
import 'comic_hub_controller.dart';
import 'comic_library.dart';
import 'comic_reader_adapter.dart';
import 'comic_reader_page.dart';
import 'comic_ui_models.dart';

class ConnectedComicReader extends StatefulWidget {
  final SyncSessionController session;
  final ComicHubController hub;
  final SpaceApiClient api;
  final String deviceId;
  final String serverUrl;
  final String nickname;
  final ComicMedia media;
  final SessionMode initialMode;
  final bool? showCornerPageBadge;
  final ValueChanged<bool>? onShowCornerPageBadgeChanged;
  final RoomPreferencesController? roomPreferences;
  final bool? duoIntimateEffectsEnabled;
  final PluginHubController? pluginHub;
  final VoidCallback? onOpenContentSwitcher;
  final WidgetBuilder? canvasSurfaceBuilder;
  final VoidCallback onOpenSources;
  final VoidCallback? onOpenSourceSettings;

  const ConnectedComicReader(
      {super.key,
      required this.session,
      required this.hub,
      required this.api,
      required this.deviceId,
      required this.serverUrl,
      required this.nickname,
      required this.media,
      required this.onOpenSources,
      this.onOpenSourceSettings,
      this.initialMode = SessionMode.solo,
      this.showCornerPageBadge,
      this.onShowCornerPageBadgeChanged,
      this.roomPreferences,
      this.duoIntimateEffectsEnabled,
      this.pluginHub,
      this.onOpenContentSwitcher,
      this.canvasSurfaceBuilder});

  @override
  State<ConnectedComicReader> createState() => _ConnectedComicReaderState();
}

class _ConnectedComicReaderState extends State<ConnectedComicReader>
    with WidgetsBindingObserver {
  SyncSessionController get session => widget.session;
  LocalComicController get reader => session.localComic!;
  late final ComicReaderAdapter adapter;
  late final StreamSubscription<FloatingBubbleItem> bubbles;
  late final StreamSubscription<DuoReactionEvent> duoReactions;
  bool promoting = false;
  bool _syncingHint = false;
  ComicBookKey? requestedBook;
  late ComicMedia selection = widget.media;
  ComicMedia? previousChapter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = reader.settings;
    reader.images.configure(preloadAheadPages: settings.preloadAheadPages);
    final comic = comicFromMedia(widget.media, reader.store[widget.media.book]);
    adapter = ComicReaderAdapter(
      comic: widget.hub.findBook(comic) ?? comic,
      initialChapter: comic.chapters
          .firstWhere((c) => c.chapterId == widget.media.position.chapterId),
      initialPages: const [],
      initialReadingMode: switch (settings.layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        _ => ComicReadingMode.singlePage,
      },
      initialDirection: settings.layout == ComicLayout.rightToLeft
          ? ComicReadingDirection.rtl
          : ComicReadingDirection.ltr,
      initialPaperTheme:
          ComicPaperThemePresetMapper.fromPreset(settings.paperTheme),
      coverSinglePage: settings.singleCover,
      showCornerPageBadge:
          widget.showCornerPageBadge ?? settings.showCornerPageBadge,
      preloadAheadPages: settings.preloadAheadPages,
      prefetchNextChapter: settings.prefetchNextChapter,
      duoIntimateEffectsEnabled: widget.duoIntimateEffectsEnabled ??
          widget.roomPreferences?.value.duoIntimateEffectsEnabled ??
          true,
      onShowCornerPageBadgeChanged: _saveCornerBadge,
      onPaperThemeChanged: _savePaperTheme,
      onPreloadAheadPagesChanged: _savePreloadAheadPages,
      onPrefetchNextChapterChanged: _savePrefetchNextChapter,
      onLayoutChanged: _saveLayout,
      onSendDuoReaction: session.sendDuoReaction,
      onUpdateRoomSettings: session.updateRoomSettings,
      onToggleRoomLock: session.toggleRoomLock,
      onTransferPresenter: session.transferPresenter,
      onOpenContentSwitcher: _openContentSwitcher,
      onSpreadLayout: (spread) => reader.spreadVisible = spread,
      onRelayout: reader.relayout,
      onPositionRequested: (page, ratio) => reader.positionAt(
          ComicPosition(adapter.currentChapter.chapterId, page, ratio)),
      imageForPage: (index) => reader.images.image(reader.pages[index]),
      onOpenChapter: _open,
      onRetryPage: (_, chapter, index) async {
        reader.retryPage(index);
        return _page(reader.pages[index]);
      },
      onUserViewportChanged: (chapter, page, ratio) {
        widget.hub.recordReadingProgress(
            comic: adapter.comic,
            chapterId: chapter,
            pageIndex: page,
            pageTotal: reader.pages.length,
            viewportRatio: ratio);
      },
      onViewportApplied: (generation, chapter, page, ratio) => reader
          .onViewportApplied(generation, ComicPosition(chapter, page, ratio)),
      onRequestFollowMode: (mode) async {
        final free = mode == ComicFollowMode.freeRead;
        if (session.isPartyRoom && (session.isOwner || session.isPresenter)) {
          session.comic.requestFollowMode(
              free
                  ? wire.ComicFollowMode.freeRead
                  : wire.ComicFollowMode.viewportFollow,
              leaderId: session.comic.leaderId.isEmpty
                  ? session.myDeviceId
                  : session.comic.leaderId);
        } else if (free) {
          session.comic.requestFollowMode(wire.ComicFollowMode.freeRead);
        } else {
          session.resyncToRoom();
        }
      },
      onSendPinBubble: (
          {required chapterId,
          required pageIndex,
          required normX,
          required normY,
          required text}) async {
        try {
          final state = adapter.syncState;
          if (chapterId != session.comic.media?.position.chapterId ||
              state.mediaSeq != session.comic.mediaSeq ||
              state.spaceId != session.activeCredentials?.spaceId) {
            return null;
          }
          session.comic.sendPin(
              pageIndex: pageIndex, normX: normX, normY: normY, text: text);
        } on FormatException catch (error) {
          _notice(error.message);
        }
        return null;
      },
      onSendPoke: session.sendDuoPoke,
      onReturnToLeader: session.resyncToRoom,
      onJumpToMember: (member) => session.comic.jumpToMember(member.deviceId),
      onPromoteToCoRead: _promote,
      onDetachToSolo: session.detachToSoloMode,
      onStayOnPreviousChapterSolo: () async {
        final old = previousChapter;
        if (old == null) return;
        session.detachToSoloMode();
        selection = old;
        await reader.openChapter(old);
      },
    );
    bubbles = session.incomingBubbles.listen((bubble) {
      if (bubble.kind == 'POKE') {
        adapter.receivePartnerPoke(bubble.senderNickname,
            adapter.syncState.partnerMember?.pageIndex ?? 0);
      }
    });
    duoReactions =
        session.incomingDuoReactions.listen(adapter.receiveDuoReaction);
    widget.roomPreferences?.addListener(_onRoomPreferencesChanged);
    reader.onViewportRequested = (_) => _render();
    reader.addListener(_render);
    reader.images.addListener(_render);
    session.addListener(_sync);
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (session.comic.active) {
        final current = reader.current;
        if (!reader.loading &&
            current != null &&
            current.sameChapter(session.comic.media!)) {
          reader.positionAt(current.position);
        }
        final activeMedia = session.comic.media;
        if (activeMedia != null) {
          widget.hub.applySavedProgress(
            comicFromMedia(activeMedia, reader.store[activeMedia.book]),
            reader.pages.length,
            touchActivity: true,
          );
        }
        return;
      }
      if (!await reader.openChapter(widget.media) || !mounted) return;
      final opened = reader.current ?? widget.media;
      widget.hub.applySavedProgress(
        comicFromMedia(opened, reader.store[opened.book]),
        reader.pages.length,
        touchActivity: true,
      );
      if (widget.initialMode != SessionMode.solo) {
        await _promote(
            targetMode: widget.initialMode,
            serverUrl: widget.serverUrl,
            nickname: widget.nickname,
            maxMembers: 8);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    session.notifyAppLifecycle(
        inBackground: state != AppLifecycleState.resumed);
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _openContentSwitcher() {
    if (session.isSolo) return;
    if (widget.onOpenContentSwitcher != null) {
      widget.onOpenContentSwitcher!();
      return;
    }
    unawaited(
      showRoomMediaSwitcherSheet(
        context,
        initialKind: RoomMediaKind.comic,
        session: session,
        pluginHub: widget.pluginHub,
        comicHub: widget.hub,
      ),
    );
  }

  void _onRoomPreferencesChanged() {
    final prefs = widget.roomPreferences;
    if (prefs == null || widget.duoIntimateEffectsEnabled != null) return;
    adapter.setDuoIntimateEffectsEnabled(prefs.value.duoIntimateEffectsEnabled);
  }

  Future<void> _saveLayout() async {
    final layout = switch (adapter.readingMode) {
      ComicReadingMode.webtoon => ComicLayout.strip,
      ComicReadingMode.doublePage => ComicLayout.spread,
      ComicReadingMode.singlePage =>
        adapter.direction == ComicReadingDirection.rtl
            ? ComicLayout.rightToLeft
            : ComicLayout.leftToRight,
    };
    try {
      await reader.setPreferences(reader.settings.copyWith(
        layout: layout,
        singleCover: adapter.coverSinglePage,
      ));
    } on Object catch (error) {
      _notice('阅读偏好保存失败（${error.runtimeType}）');
    }
  }

  void _saveCornerBadge(bool show) {
    widget.onShowCornerPageBadgeChanged?.call(show);
    unawaited(
      reader
          .setPreferences(reader.settings.copyWith(showCornerPageBadge: show))
          .catchError((Object error) {
        _notice('阅读偏好保存失败（${error.runtimeType}）');
      }),
    );
  }

  void _savePaperTheme(ComicPaperTheme theme) {
    unawaited(
      reader
          .setPreferences(
        reader.settings.copyWith(paperTheme: theme.toPreset()),
      )
          .catchError((Object error) {
        _notice('阅读偏好保存失败（${error.runtimeType}）');
      }),
    );
  }

  void _savePreloadAheadPages(int pages) {
    reader.images.configure(preloadAheadPages: pages);
    unawaited(
      reader
          .setPreferences(
        reader.settings.copyWith(preloadAheadPages: pages),
      )
          .catchError((Object error) {
        _notice('阅读偏好保存失败（${error.runtimeType}）');
      }),
    );
  }

  void _savePrefetchNextChapter(bool enabled) {
    if (!enabled) {
      reader.setNextChapterHint(null);
    }
    unawaited(
      reader
          .setPreferences(
        reader.settings.copyWith(prefetchNextChapter: enabled),
      )
          .catchError((Object error) {
        _notice('阅读偏好保存失败（${error.runtimeType}）');
      }),
    );
  }

  Future<void> _promote(
      {required SessionMode targetMode,
      required String serverUrl,
      required String nickname,
      required int maxMembers,
      String spaceName = '',
      String description = '',
      String? controlMode}) async {
    if (promoting || !session.isSolo) return;
    if (serverUrl.trim().isEmpty) {
      _notice('请先在房间与连接设置中填写同步服务器地址');
      return;
    }
    promoting = true;
    try {
      final rooms =
          targetMode == SessionMode.duoPrivate && spaceName.trim().isEmpty
              ? await session.credentialsStore?.listSavedSpaces(
                  serverBaseUrl: serverUrl, mode: SessionMode.duoPrivate)
              : null;
      if (!mounted || !session.isSolo) return;
      final target = rooms?.firstOrNull?.credentials;
      if (target != null && rooms!.length > 1) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('邀请共读'),
            content: Text('将当前漫画分享至情侣房「${target.spaceName}」？'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('分享')),
            ],
          ),
        );
        if (!mounted || !session.isSolo || confirmed != true) return;
      }
      final credentials = target ??
          await widget.api
              .createSpace(
                  serverBaseUrl: serverUrl,
                  mode: targetMode,
                  deviceId: widget.deviceId,
                  nickname: nickname.isEmpty ? '我' : nickname,
                  maxMembers: maxMembers,
                  spaceName: spaceName.trim().isNotEmpty
                      ? spaceName.trim()
                      : (targetMode == SessionMode.duoPrivate
                          ? '我们的情侣房'
                          : '好友多人房'),
                  description: targetMode == SessionMode.partyRoom
                      ? description.trim()
                      : '',
                  controlMode: targetMode == SessionMode.partyRoom
                      ? (controlMode ?? 'CO_CONTROL')
                      : null)
              .onError<SpaceSaveException>((error, _) => error.credentials);
      if (mounted) session.attachSpace(credentials, promoteCurrentComic: true);
    } on Object catch (error) {
      _notice('共读连接失败，请检查服务器和凭证（${error.runtimeType}）');
    } finally {
      promoting = false;
    }
  }

  Future<void> _open(ComicChapterItem chapter, int page) async {
    if (!session.isSolo && session.isDetached) {
      session.resyncToRoom();
      return;
    }
    final next = adapter.comic.mediaFor(chapter, page);
    if (session.isSolo) selection = next;
    await session.comic.loadMedia(next);
  }

  ComicPageImage _page(ComicPageSource source) {
    final image = reader.images.image(source);
    final state = reader.pageState(source.index);
    final failed = state.isError || reader.images.error(source) != null;
    return ComicPageImage(
      index: source.index,
      url: source.url,
      headers: source.httpHeaders,
      imageTransform: source.imageTransform,
      width: source.width ?? image?.width,
      height: source.height ?? image?.height,
      isFailed: failed,
      isLoading: !failed && image == null,
      errorMessage: state.errorMessage,
      loadState: state,
    );
  }

  void _render() {
    final prefs = reader.settings;
    reader.images.configure(preloadAheadPages: prefs.preloadAheadPages);
    adapter.syncExternalPreferences(
      readingMode: switch (prefs.layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        _ => ComicReadingMode.singlePage,
      },
      direction: prefs.layout == ComicLayout.rightToLeft
          ? ComicReadingDirection.rtl
          : ComicReadingDirection.ltr,
      coverSinglePage: prefs.singleCover,
      showCornerPageBadge: prefs.showCornerPageBadge,
      paperTheme: ComicPaperThemePresetMapper.fromPreset(prefs.paperTheme),
      preloadAheadPages: prefs.preloadAheadPages,
      prefetchNextChapter: prefs.prefetchNextChapter,
    );
    final current = reader.current;
    final media = session.comic.media ?? selection;
    final visible = current?.sameChapter(media) == true && reader.error == null;
    final entry = reader.store[media.book];
    final cached = comicFromMedia(media, entry);
    final book = widget.hub.findBook(cached) ?? cached;
    final chapter = book.chapters
            .where((c) => c.chapterId == media.position.chapterId)
            .firstOrNull ??
        cached.chapters
            .firstWhere((c) => c.chapterId == media.position.chapterId);
    final pos = visible ? current!.position : media.position;
    adapter.present(
      comic: book,
      chapter: chapter,
      pages: visible ? reader.pages.map(_page).toList() : const [],
      page: pos.pageIndex,
      ratio: pos.viewportRatio,
      loading: reader.loading && !visible,
      error: reader.error,
      generation: visible ? reader.viewportRequest?.generation : null,
      nextChapterPrefetchState: reader.nextChapterPrefetchState,
      prefetchedNextChapterId: reader.prefetchedNextChapterId,
    );
    if (!_syncingHint) {
      final isComicActive = session.isSolo ||
          session.activeMediaKind == ActiveRoomMediaKind.comic;
      if (!reader.loading || !prefs.prefetchNextChapter || !isComicActive) {
        _syncingHint = true;
        try {
          final nextChapter = adapter.nextChapter;
          final hint = visible &&
                  isComicActive &&
                  prefs.prefetchNextChapter &&
                  nextChapter != null
              ? book.mediaFor(nextChapter, 0)
              : null;
          reader.setNextChapterHint(hint);
        } finally {
          _syncingHint = false;
        }
      }
    }
    if (visible && requestedBook != media.book) {
      requestedBook = media.book;
      if (entry == null || entry.chapters.isEmpty) unawaited(_loadDetail(book));
    }
  }

  Future<void> _loadDetail(ComicShelfEntry book) async {
    try {
      await widget.hub.loadDetail(book);
      if (mounted) _render();
    } on Object catch (error) {
      _notice('目录加载失败（${error.runtimeType}）');
    }
  }

  void _sync() {
    if (!session.isSolo &&
        session.activeMediaKind != ActiveRoomMediaKind.comic) {
      reader.setNextChapterHint(null);
    }
    final comic = session.comic;
    final next = comic.media;
    if (next == null) {
      previousChapter = null;
    } else if (!selection.sameChapter(next)) {
      previousChapter = reader.visibleMedia;
      selection = next;
    }
    final old = previousChapter;
    final anchor = comic.anchor;
    final members = comic.members;
    final modes = comic.memberModes;
    adapter.updateSyncState(ComicSyncSnapshot(
      mode: session.mode,
      spaceName: session.spaceName,
      roomDescription: session.roomDescription,
      spaceId: session.activeCredentials?.spaceId ?? '',
      mediaSeq: comic.mediaSeq,
      chapterSwitchNotice: old == null
          ? null
          : ComicChapterSwitchNotice(
              previousChapterId: old.position.chapterId,
              previousChapterTitle: old.chapterTitle.isEmpty
                  ? old.position.chapterId
                  : old.chapterTitle,
              previousPageIndex: old.position.pageIndex,
              newChapterId: selection.position.chapterId,
              newChapterTitle: selection.chapterTitle.isEmpty
                  ? selection.position.chapterId
                  : selection.chapterTitle,
              switchedByName: ''),
      isLocked: session.isRoomLocked,
      inviteCode:
          session.isRoomLocked ? null : session.activeCredentials?.inviteCode,
      controlMode: session.controlMode,
      myDeviceId: session.myDeviceId,
      hostDeviceId: session.ownerId,
      presenterId: session.presenterId,
      pauseReason: session.pauseReason,
      canManageRoomOverride: session.canManageRoom,
      canControlRoomOverride: session.canControlRoom,
      canTransferPresenterOverride: session.canTransferPresenter,
      leaderId: comic.leaderId,
      followMode: comic.mode == wire.ComicFollowMode.freeRead
          ? ComicFollowMode.freeRead
          : ComicFollowMode.viewportFollow,
      isDetached: session.isDetached,
      reconnectStatus: session.latestNotice,
      anchorChapterId: anchor?.chapterId,
      anchorPageIndex: anchor?.pageIndex ?? 0,
      anchorViewportRatio: anchor?.viewportRatio ?? 0,
      members: [
        for (final member in session.members)
          ComicMemberPosition(
              deviceId: member.deviceId,
              nickname: member.nickname,
              colorHex: member.colorHex,
              chapterId: members[member.deviceId]?.chapterId ??
                  anchor?.chapterId ??
                  '',
              pageIndex: members[member.deviceId]?.pageIndex ?? 0,
              viewportRatio: members[member.deviceId]?.viewportRatio ?? 0,
              isHost: member.deviceId == session.ownerId,
              isPresenter: session.presenterId.isNotEmpty &&
                  member.deviceId == session.presenterId,
              isOnline: member.isOnline,
              isDetached:
                  modes[member.deviceId] == wire.ComicFollowMode.detached),
      ],
      bubbles: [
        for (final pin in comic.pins)
          ComicPinBubble(
              id: identityHashCode(pin).toString(),
              chapterId: pin.chapterId,
              pageIndex: pin.pageIndex,
              normX: pin.normX,
              normY: pin.normY,
              text: pin.text,
              senderId: pin.senderId!,
              senderName: pin.senderName!,
              isHost: pin.senderId == session.hostDeviceId),
      ],
    ));
    _render();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.roomPreferences?.removeListener(_onRoomPreferencesChanged);
    bubbles.cancel();
    duoReactions.cancel();
    session.removeListener(_sync);
    reader.removeListener(_render);
    reader.images.removeListener(_render);
    reader.onViewportRequested = null;
    reader.setNextChapterHint(null);
    reader.cancelPending();
    unawaited(reader.flush());
    adapter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hub = widget.pluginHub;
    final book = (session.comic.media ?? selection).book;
    final source = hub?.installedPlugins
        .where((p) =>
            p.id == book.pluginId &&
            p.repoUrl == book.repoUrl &&
            hub.isVisible(p))
        .firstOrNull;
    return ComicReaderPage(
        adapter: adapter,
        serverBaseUrl: widget.serverUrl,
        nickname: widget.nickname,
        onOpenSiteWebView: source == null
            ? null
            : () async {
                final result = await hub!.openSourceInWebView(source);
                if (!context.mounted) return;
                if (result.status == SiteWebViewStatus.completed) {
                  await adapter.retryCurrentChapter();
                } else if (result.status != SiteWebViewStatus.cancelled) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(result.errorMessage ?? '无法打开站点')));
                }
              },
        onOpenSources: widget.onOpenSourceSettings ??
            (source == null
                ? widget.onOpenSources
                : () => showSourceSettingsSheet(context,
                    plugin: source, pluginHub: hub!)),
        canvasSurfaceBuilder: widget.canvasSurfaceBuilder);
  }
}
