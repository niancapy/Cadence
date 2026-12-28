import 'dart:async';
import 'dart:ui' as ui;

import '../../core/comic/comic_image_preloader.dart';
import '../../core/comic/comic_models.dart'
    show
        ComicNextChapterPrefetchState,
        ComicPageLoadPhase,
        ComicPageLoadState,
        ComicPreferences;
import '../../core/protocol/ws_models.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import 'comic_ui_models.dart';

typedef LoadChapterPagesCallback = Future<List<ComicPageImage>> Function(
  ComicShelfEntry comic,
  ComicChapterItem chapter,
);

typedef RetryComicPageCallback = Future<ComicPageImage> Function(
  ComicShelfEntry comic,
  ComicChapterItem chapter,
  int pageIndex,
);

typedef UserViewportChangedCallback = void Function(
  String chapterId,
  int pageIndex,
  double viewportRatio,
);

typedef ViewportAppliedCallback = void Function(
  int operationGeneration,
  String chapterId,
  int pageIndex,
  double viewportRatio,
);

typedef ComicReadingContext = ({
  String spaceId,
  int? mediaSeq,
  String book,
  String chapterId
});

typedef SendPinBubbleCallback = Future<ComicPinBubble?> Function({
  required String chapterId,
  required int pageIndex,
  required double normX,
  required double normY,
  required String text,
});

typedef PromoteComicCoReadCallback = Future<void> Function({
  required SessionMode targetMode,
  required String serverUrl,
  required String nickname,
  required int maxMembers,
  String spaceName,
  String description,
  String? controlMode,
});

typedef UpdateComicRoomSettingsCallback = void Function({
  String? spaceName,
  String? description,
  String? controlMode,
});

typedef SendComicDuoReactionCallback = void Function(
  DuoReactionKind kind, {
  String text,
});

/// Decoupled state & action adapter powering [ComicReaderPage].
///
/// Wave 5/6 integration can inject Track C's `LocalComicController` and
/// `ComicSyncController` through the optional callbacks and state mutators,
/// while keeping offline standalone reading and Widget tests zero-dependency.
class ComicReaderAdapter extends ChangeNotifier {
  final Future<void> Function(ComicChapterItem chapter, int page)?
      onOpenChapter;
  final ui.Image? Function(int index)? imageForPage;
  final VoidCallback? onLayoutChanged;
  int? viewportGeneration;
  final LoadChapterPagesCallback? onLoadChapterPages;
  final RetryComicPageCallback? onRetryPage;
  final UserViewportChangedCallback? onUserViewportChanged;
  final ViewportAppliedCallback? onViewportApplied;
  final Future<void> Function(ComicFollowMode mode)? onRequestFollowMode;
  final SendPinBubbleCallback? onSendPinBubble;
  final VoidCallback? onSendPoke;
  final VoidCallback? onReturnToLeader;
  final ValueChanged<ComicMemberPosition>? onJumpToMember;
  final PromoteComicCoReadCallback? onPromoteToCoRead;
  final VoidCallback? onDetachToSolo;
  final Future<void> Function()? onStayOnPreviousChapterSolo;
  final ValueChanged<bool>? onSpreadLayout;
  final VoidCallback? onRelayout;
  final void Function(int page, double ratio)? onPositionRequested;
  final VoidCallback? onOpenPluginSources;
  final VoidCallback? onOpenContentSwitcher;
  final ValueChanged<bool>? onShowCornerPageBadgeChanged;
  final ValueChanged<ComicPaperTheme>? onPaperThemeChanged;
  final ValueChanged<int>? onPreloadAheadPagesChanged;
  final ValueChanged<bool>? onPrefetchNextChapterChanged;
  final SendComicDuoReactionCallback? onSendDuoReaction;
  final UpdateComicRoomSettingsCallback? onUpdateRoomSettings;
  final VoidCallback? onToggleRoomLock;
  final ValueChanged<String>? onTransferPresenter;

  ComicShelfEntry _comic;
  ComicChapterItem _currentChapter;
  List<ComicPageImage> _pages;
  int _currentPageIndex;
  double _viewportRatio;
  ComicReadingMode _readingMode;
  ComicReadingDirection _direction;
  ComicPaperTheme _paperTheme;
  bool _coverSinglePage;
  double _canvasWidthScale;
  bool _showCornerPageBadge;
  int _preloadAheadPages;
  bool _prefetchNextChapter;
  ComicNextChapterPrefetchState _nextChapterPrefetchState;
  String? _prefetchedNextChapterId;
  ComicBubbleFilter _bubbleFilter;
  ComicReaderOverlayError? _overlayError;
  bool _loadingChapter = false;

  ComicSyncSnapshot _syncState;
  String? _pokeNotice;
  int _pokeCooldownSeconds = 0;
  Timer? _pokeCooldownTimer;
  Timer? _pokeNoticeTimer;
  bool _duoIntimateEffectsEnabled;
  final List<DuoReactionEvent> _activeDuoReactions = [];
  final List<Timer> _duoReactionTimers = [];
  ({ComicReadingContext context, int page, double ratio})? _origin;
  ComicReadingContext get readingContext => (
        spaceId: _syncState.spaceId,
        mediaSeq: _syncState.mediaSeq,
        book: _comic.bookKey,
        chapterId: _currentChapter.chapterId
      );
  int _nextBubbleSeq = 1;

  ComicReaderAdapter({
    required ComicShelfEntry comic,
    ComicChapterItem? initialChapter,
    int? initialPageIndex,
    double initialViewportRatio = 0.0,
    ComicReadingMode? initialReadingMode,
    ComicReadingDirection initialDirection = ComicReadingDirection.ltr,
    ComicPaperTheme initialPaperTheme = ComicPaperTheme.followTheme,
    bool coverSinglePage = true,
    double canvasWidthScale = 1.0,
    bool showCornerPageBadge = true,
    int preloadAheadPages = 4,
    bool prefetchNextChapter = true,
    ComicNextChapterPrefetchState initialNextChapterPrefetchState =
        ComicNextChapterPrefetchState.idle,
    String? initialPrefetchedNextChapterId,
    bool duoIntimateEffectsEnabled = true,
    ComicSyncSnapshot initialSyncState = const ComicSyncSnapshot(),
    List<ComicPageImage>? initialPages,
    ComicReaderOverlayError? initialOverlayError,
    this.onOpenChapter,
    this.imageForPage,
    this.onLayoutChanged,
    this.onLoadChapterPages,
    this.onRetryPage,
    this.onUserViewportChanged,
    this.onViewportApplied,
    this.onRequestFollowMode,
    this.onSendPinBubble,
    this.onSendPoke,
    this.onReturnToLeader,
    this.onJumpToMember,
    this.onPromoteToCoRead,
    this.onDetachToSolo,
    this.onStayOnPreviousChapterSolo,
    this.onSpreadLayout,
    this.onRelayout,
    this.onPositionRequested,
    this.onOpenPluginSources,
    this.onOpenContentSwitcher,
    this.onShowCornerPageBadgeChanged,
    this.onPaperThemeChanged,
    this.onPreloadAheadPagesChanged,
    this.onPrefetchNextChapterChanged,
    this.onSendDuoReaction,
    this.onUpdateRoomSettings,
    this.onToggleRoomLock,
    this.onTransferPresenter,
  }) : _comic = comic,
        _currentChapter = initialChapter ??
            comic.resumeChapter ??
            const ComicChapterItem(
              chapterId: 'chapter:1',
              title: '第 01 话',
              index: 0,
              pageCount: 4,
            ),
        _currentPageIndex = initialPageIndex ?? comic.lastPageIndex,
        _viewportRatio = initialViewportRatio,
        _readingMode = initialReadingMode ?? comic.defaultMode,
        _direction = initialDirection,
        _paperTheme = initialPaperTheme,
        _coverSinglePage = coverSinglePage,
        _canvasWidthScale = canvasWidthScale.clamp(0.7, 1.25),
        _showCornerPageBadge = showCornerPageBadge,
        _preloadAheadPages =
            ComicPreferences.supportedPreloadAheadPages
                    .contains(preloadAheadPages)
                ? preloadAheadPages
                : 4,
        _prefetchNextChapter = prefetchNextChapter,
        _nextChapterPrefetchState = initialNextChapterPrefetchState,
        _prefetchedNextChapterId = initialPrefetchedNextChapterId,
        _duoIntimateEffectsEnabled = duoIntimateEffectsEnabled,
        _bubbleFilter = ComicBubbleFilter.all,
        _syncState = initialSyncState,
        _overlayError = initialOverlayError,
        _pages = const [] {
    _pages = initialPages ?? buildDemoPages(_comic, _currentChapter);
    if (_pages.isNotEmpty) {
      _currentPageIndex = _currentPageIndex.clamp(0, _pages.length - 1);
    } else {
      _currentPageIndex = 0;
    }
  }

  ComicShelfEntry get comic => _comic;
  ComicChapterItem get currentChapter => _currentChapter;
  List<ComicPageImage> get pages => _pages;
  int get currentPageIndex => _currentPageIndex;
  double get viewportRatio => _viewportRatio;
  ComicReadingMode get readingMode => _readingMode;
  ComicReadingDirection get direction => _direction;
  ComicPaperTheme get paperTheme => _paperTheme;
  bool get coverSinglePage => _coverSinglePage;
  double get canvasWidthScale => _canvasWidthScale;
  bool get showCornerPageBadge => _showCornerPageBadge;
  int get preloadAheadPages => _preloadAheadPages;
  bool get prefetchNextChapter => _prefetchNextChapter;
  ComicNextChapterPrefetchState get nextChapterPrefetchState =>
      _nextChapterPrefetchState;
  String? get prefetchedNextChapterId => _prefetchedNextChapterId;
  bool get isNextChapterPrefetched =>
      _nextChapterPrefetchState == ComicNextChapterPrefetchState.ready &&
      nextChapter != null &&
      (_prefetchedNextChapterId == null ||
          _prefetchedNextChapterId == nextChapter!.chapterId);
  ComicBubbleFilter get bubbleFilter => _bubbleFilter;
  ComicReaderOverlayError? get overlayError => _overlayError;
  bool get isLoadingChapter => _loadingChapter;
  ComicSyncSnapshot get syncState => _syncState;
  String? get pokeNotice => _pokeNotice;
  int get pokeCooldownSeconds => _pokeCooldownSeconds;
  int? get returnOriginPageIndex => _origin?.page;
  bool get duoIntimateEffectsEnabled => _duoIntimateEffectsEnabled;
  List<DuoReactionEvent> get activeDuoReactions =>
      List.unmodifiable(_activeDuoReactions);

  /// Ordered chapters sorted ascending by [ComicChapterItem.index] for
  /// predictable previous/next navigation.
  List<ComicChapterItem> get orderedChapters {
    final sorted = List<ComicChapterItem>.from(_comic.chapters)
      ..sort((a, b) => a.index.compareTo(b.index));
    return sorted;
  }

  int get _currentOrderedIndex => orderedChapters
      .indexWhere((c) => c.chapterId == _currentChapter.chapterId);

  ComicChapterItem? get previousChapter {
    final idx = _currentOrderedIndex;
    if (idx <= 0) return null;
    return orderedChapters[idx - 1];
  }

  ComicChapterItem? get nextChapter {
    final idx = _currentOrderedIndex;
    final list = orderedChapters;
    if (idx < 0 || idx >= list.length - 1) return null;
    return list[idx + 1];
  }

  /// Strictly isolates bubbles by current `chapterId` and [pageIndex],
  /// guaranteeing previous-chapter bubbles never bleed into a new chapter.
  List<ComicPinBubble> bubblesForPage(int pageIndex) {
    if (_bubbleFilter == ComicBubbleFilter.hidden) return const [];
    return _syncState.bubbles.where((b) {
      if (b.chapterId != _currentChapter.chapterId) return false;
      if (b.pageIndex != pageIndex) return false;
      if (_bubbleFilter == ComicBubbleFilter.hostOnly && !b.isHost) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  void setReadingMode(ComicReadingMode mode) {
    if (_readingMode == mode) return;
    _readingMode = mode;
    onLayoutChanged?.call();
    notifyListeners();
  }

  void setDirection(ComicReadingDirection dir) {
    if (_direction == dir) return;
    _direction = dir;
    onLayoutChanged?.call();
    notifyListeners();
  }

  void setPaperTheme(ComicPaperTheme theme) {
    if (_paperTheme == theme) return;
    _paperTheme = theme;
    onPaperThemeChanged?.call(theme);
    notifyListeners();
  }

  void setDuoIntimateEffectsEnabled(bool enabled) {
    if (_duoIntimateEffectsEnabled == enabled) return;
    _duoIntimateEffectsEnabled = enabled;
    notifyListeners();
  }

  /// Syncs external persisted preferences (from Settings) into the live adapter
  /// without firing persistence callbacks in a loop.
  void syncExternalPreferences({
    ComicReadingMode? readingMode,
    ComicReadingDirection? direction,
    bool? coverSinglePage,
    bool? showCornerPageBadge,
    ComicPaperTheme? paperTheme,
    int? preloadAheadPages,
    bool? prefetchNextChapter,
  }) {
    var changed = false;
    if (readingMode != null && _readingMode != readingMode) {
      _readingMode = readingMode;
      changed = true;
    }
    if (direction != null && _direction != direction) {
      _direction = direction;
      changed = true;
    }
    if (coverSinglePage != null && _coverSinglePage != coverSinglePage) {
      _coverSinglePage = coverSinglePage;
      changed = true;
    }
    if (showCornerPageBadge != null &&
        _showCornerPageBadge != showCornerPageBadge) {
      _showCornerPageBadge = showCornerPageBadge;
      changed = true;
    }
    if (paperTheme != null && _paperTheme != paperTheme) {
      _paperTheme = paperTheme;
      changed = true;
    }
    if (preloadAheadPages != null &&
        ComicPreferences.supportedPreloadAheadPages
            .contains(preloadAheadPages) &&
        _preloadAheadPages != preloadAheadPages) {
      _preloadAheadPages = preloadAheadPages;
      changed = true;
    }
    if (prefetchNextChapter != null &&
        _prefetchNextChapter != prefetchNextChapter) {
      _prefetchNextChapter = prefetchNextChapter;
      if (!prefetchNextChapter) {
        _nextChapterPrefetchState = ComicNextChapterPrefetchState.idle;
        _prefetchedNextChapterId = null;
      }
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void setPreloadAheadPages(int pages) {
    if (!ComicPreferences.supportedPreloadAheadPages.contains(pages) ||
        _preloadAheadPages == pages) {
      return;
    }
    _preloadAheadPages = pages;
    onPreloadAheadPagesChanged?.call(pages);
    notifyListeners();
  }

  void setPrefetchNextChapter(bool enabled) {
    if (_prefetchNextChapter == enabled) return;
    _prefetchNextChapter = enabled;
    if (!enabled) {
      _nextChapterPrefetchState = ComicNextChapterPrefetchState.idle;
      _prefetchedNextChapterId = null;
    }
    onPrefetchNextChapterChanged?.call(enabled);
    notifyListeners();
  }

  void updateNextChapterPrefetch(
    ComicNextChapterPrefetchState state, {
    String? chapterId,
  }) {
    final nextId =
        state == ComicNextChapterPrefetchState.ready ? chapterId : null;
    if (_nextChapterPrefetchState == state &&
        _prefetchedNextChapterId == nextId) {
      return;
    }
    _nextChapterPrefetchState = state;
    _prefetchedNextChapterId = nextId;
    notifyListeners();
  }

  void sendDuoReaction(DuoReactionKind kind, {String text = ''}) {
    if (!_syncState.isDuo) return;
    if (onSendDuoReaction != null) {
      onSendDuoReaction!(kind, text: text);
      return;
    }
    final validated = kind.validatedText(text);
    if (validated == null) return;
    receiveDuoReaction(
      DuoReactionEvent(
        kind: kind,
        text: validated,
        senderId: _syncState.myDeviceId,
        senderName: '我',
        colorHex: '#F472B6',
        sentTs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void receiveDuoReaction(DuoReactionEvent event) {
    _activeDuoReactions.add(event);
    late Timer timer;
    timer = Timer(const Duration(milliseconds: 3200), () {
      _duoReactionTimers.remove(timer);
      _activeDuoReactions.removeWhere((e) => e.id == event.id);
      notifyListeners();
    });
    _duoReactionTimers.add(timer);
    notifyListeners();
  }

  void updateRoomSettings({
    String? spaceName,
    String? description,
    String? controlMode,
  }) {
    if (!_syncState.canManageRoom) return;
    if (onUpdateRoomSettings != null) {
      onUpdateRoomSettings!(
        spaceName: spaceName,
        description: description,
        controlMode: controlMode,
      );
      return;
    }
    _syncState = _syncState.copyWith(
      spaceName: spaceName ?? _syncState.spaceName,
      roomDescription: description ?? _syncState.roomDescription,
      controlMode: controlMode ?? _syncState.controlMode,
    );
    notifyListeners();
  }

  void toggleRoomLock() {
    if (!_syncState.canManageRoom) return;
    if (onToggleRoomLock != null) {
      onToggleRoomLock!();
      return;
    }
    _syncState = _syncState.copyWith(isLocked: !_syncState.isLocked);
    notifyListeners();
  }

  void transferPresenter(String targetDeviceId) {
    if (!_syncState.canTransferPresenter || targetDeviceId.trim().isEmpty) {
      return;
    }
    if (onTransferPresenter != null) {
      onTransferPresenter!(targetDeviceId);
      return;
    }
    _syncState = _syncState.copyWith(presenterId: targetDeviceId);
    notifyListeners();
  }

  void setCoverSinglePage(bool enabled) {
    if (_coverSinglePage == enabled) return;
    _coverSinglePage = enabled;
    onLayoutChanged?.call();
    notifyListeners();
  }

  void setCanvasWidthScale(double scale) {
    final clamped = scale.clamp(0.7, 1.25);
    if ((_canvasWidthScale - clamped).abs() < 0.005) return;
    _canvasWidthScale = clamped;
    notifyListeners();
  }

  void setShowCornerPageBadge(bool show) {
    if (_showCornerPageBadge == show) return;
    _showCornerPageBadge = show;
    onShowCornerPageBadgeChanged?.call(show);
    notifyListeners();
  }

  void cycleBubbleFilter() {
    _bubbleFilter = _bubbleFilter.next;
    notifyListeners();
  }

  void setOverlayError(ComicReaderOverlayError? error) {
    _overlayError = error;
    notifyListeners();
  }

  void present({
    required ComicShelfEntry comic,
    required ComicChapterItem chapter,
    required List<ComicPageImage> pages,
    required int page,
    required double ratio,
    required bool loading,
    required String? error,
    required int? generation,
    ComicNextChapterPrefetchState? nextChapterPrefetchState,
    String? prefetchedNextChapterId,
  }) {
    if (_comic.bookKey != comic.bookKey ||
        chapter.chapterId != _currentChapter.chapterId) {
      _origin = null;
    }
    _comic = comic;
    _currentChapter = chapter;
    _pages = pages;
    _currentPageIndex = page;
    _viewportRatio = ratio;
    _loadingChapter = loading;
    viewportGeneration = generation;
    if (nextChapterPrefetchState != null) {
      _nextChapterPrefetchState = nextChapterPrefetchState;
      _prefetchedNextChapterId =
          nextChapterPrefetchState == ComicNextChapterPrefetchState.ready
              ? prefetchedNextChapterId
              : null;
    }
    _overlayError = error == null
        ? null
        : ComicReaderOverlayError(
            kind: ComicOverlayErrorKind.loadFailed,
            title: '漫画读取失败',
            message: error,
            canRetry: true,
            canOpenSources: true);
    notifyListeners();
  }

  void updateSyncState(ComicSyncSnapshot snapshot) {
    if (_syncState.spaceId != snapshot.spaceId ||
        _syncState.mediaSeq != snapshot.mediaSeq) {
      _origin = null;
    }
    _syncState = snapshot;
    notifyListeners();
  }

  void reportUserViewport(int pageIndex, double viewportRatio) {
    if (_pages.isEmpty) return;
    final safePage = pageIndex.clamp(0, _pages.length - 1);
    final safeRatio = viewportRatio.clamp(0.0, 1.0);
    final changed =
        safePage != _currentPageIndex || safeRatio != _viewportRatio;
    _currentPageIndex = safePage;
    _viewportRatio = safeRatio;

    if (onOpenChapter != null) {
      if (changed) {
        onUserViewportChanged?.call(
            _currentChapter.chapterId, safePage, safeRatio);
      }
      return;
    }

    // Mark current chapter read in local comic metadata when reaching last page
    if (safePage >= _pages.length - 1 &&
        !_comic.readChapterIds.contains(_currentChapter.chapterId)) {
      _comic = _comic.copyWith(
        readChapterIds: Set<String>.unmodifiable({
          ..._comic.readChapterIds,
          _currentChapter.chapterId,
        }),
      );
    }

    // In Party viewportFollow mode, manual navigation away from leader enters
    // detached state without forcing viewport back.
    if (_syncState.isParty &&
        _syncState.followMode == ComicFollowMode.viewportFollow &&
        _syncState.leaderId.isNotEmpty &&
        _syncState.leaderId != _syncState.myDeviceId &&
        safePage != _syncState.anchorPageIndex &&
        !_syncState.isDetached) {
      _syncState = _syncState.copyWith(isDetached: true);
    }

    // Update self position in member rail
    if (!_syncState.isSolo && _syncState.members.isNotEmpty) {
      final updatedMembers = _syncState.members.map((m) {
        if (m.deviceId == _syncState.myDeviceId) {
          return ComicMemberPosition(
            deviceId: m.deviceId,
            nickname: m.nickname,
            colorHex: m.colorHex,
            chapterId: _currentChapter.chapterId,
            pageIndex: safePage,
            viewportRatio: safeRatio,
            isHost: m.isHost,
            isOnline: m.isOnline,
            isDetached: _syncState.isDetached,
            latestComment: m.latestComment,
          );
        }
        return m;
      }).toList(growable: false);
      _syncState = _syncState.copyWith(members: updatedMembers);
    }

    if (changed) {
      onUserViewportChanged?.call(
          _currentChapter.chapterId, safePage, safeRatio);
      notifyListeners();
    }
  }

  void reportViewportApplied(int operationGeneration, {(int, double)? actual}) {
    onViewportApplied?.call(
      operationGeneration,
      _currentChapter.chapterId,
      actual?.$1 ?? _currentPageIndex,
      actual?.$2 ?? _viewportRatio,
    );
  }

  Future<void> openChapter(
    ComicChapterItem chapter, {
    int initialPage = 0,
    bool clearChapterNotice = true,
  }) async {
    if (onOpenChapter != null) {
      await onOpenChapter!(chapter, initialPage);
      return;
    }
    _loadingChapter = true;
    _overlayError = null;
    _origin = null;
    notifyListeners();

    try {
      final loaded = onLoadChapterPages != null
          ? await onLoadChapterPages!(_comic, chapter)
          : buildDemoPages(_comic, chapter);
      _currentChapter = chapter;
      _pages = loaded;
      _currentPageIndex =
          loaded.isEmpty ? 0 : initialPage.clamp(0, loaded.length - 1);
      _viewportRatio = 0.0;
      _loadingChapter = false;

      // Clear previous chapter's bubbles when switching chapters
      final retainedBubbles = _syncState.bubbles
          .where((b) => b.chapterId == chapter.chapterId)
          .toList(growable: false);
      _syncState = _syncState.copyWith(
        bubbles: retainedBubbles,
        clearChapterSwitchNotice: clearChapterNotice,
      );
      notifyListeners();
    } catch (e) {
      _loadingChapter = false;
      final failure = comicFailure(e);
      _overlayError = ComicReaderOverlayError(
        kind: ComicOverlayErrorKind.loadFailed,
        title: '章节加载失败',
        message: failure == null
            ? '未能读取「${chapter.title}」的页面，请重试或检查来源状态'
            : comicFailureMessage(failure),
        canRetry: true,
        canOpenSources: true,
      );
      notifyListeners();
    }
  }

  Future<void> retryCurrentChapter() =>
      openChapter(_currentChapter, initialPage: _currentPageIndex);

  Future<void> retrySinglePage(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= _pages.length) return;
    final current = _pages[pageIndex];
    final nextPages = List<ComicPageImage>.from(_pages);
    nextPages[pageIndex] = current.copyWith(
      isLoading: true,
      isFailed: false,
      clearError: true,
      loadState: const ComicPageLoadState(phase: ComicPageLoadPhase.queued),
    );
    _pages = List<ComicPageImage>.unmodifiable(nextPages);
    notifyListeners();

    try {
      final reloaded = onRetryPage != null
          ? await onRetryPage!(_comic, _currentChapter, pageIndex)
          : current.copyWith(
              isLoading: false,
              isFailed: false,
              clearError: true,
              loadState: const ComicPageLoadState(
                phase: ComicPageLoadPhase.ready,
              ),
            );
      final after = List<ComicPageImage>.from(_pages);
      if (pageIndex < after.length) {
        after[pageIndex] = reloaded;
        _pages = List<ComicPageImage>.unmodifiable(after);
      }
    } catch (e) {
      final failure = comicFailure(e);
      final message = failure == null
          ? '该页图源暂时受限，可尝试重试或切换线路'
          : comicFailureMessage(failure);
      final after = List<ComicPageImage>.from(_pages);
      if (pageIndex < after.length) {
        after[pageIndex] = current.copyWith(
          isLoading: false,
          isFailed: true,
          errorMessage: message,
          loadState: ComicPageLoadState(
            phase: ComicPageLoadPhase.error,
            errorMessage: message,
          ),
        );
        _pages = List<ComicPageImage>.unmodifiable(after);
      }
    }
    notifyListeners();
  }

  Future<void> requestFollowMode(ComicFollowMode mode) async {
    if (onRequestFollowMode != null) {
      await onRequestFollowMode!(mode);
      return;
    }
    _syncState = _syncState.copyWith(
      followMode: mode,
      isDetached:
          mode == ComicFollowMode.freeRead ? _syncState.isDetached : false,
    );
    notifyListeners();
  }

  /// Sends a pinned bubble preserving raw `[0.0, 1.0]` normalized coordinates.
  Future<ComicPinBubble?> sendPinBubble({
    required int pageIndex,
    required double normX,
    required double normY,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || pageIndex < 0 || pageIndex >= _pages.length) {
      return null;
    }
    if (onSendPinBubble != null) {
      final created = await onSendPinBubble!(
        chapterId: _currentChapter.chapterId,
        pageIndex: pageIndex,
        normX: normX,
        normY: normY,
        text: trimmed,
      );
      if (created != null) {
        _syncState = _syncState.copyWith(
          bubbles: [..._syncState.bubbles, created],
        );
        notifyListeners();
      }
      return created;
    }
    final localBubble = ComicPinBubble(
      id: 'pin_${_nextBubbleSeq++}',
      chapterId: _currentChapter.chapterId,
      pageIndex: pageIndex,
      normX: normX,
      normY: normY,
      text: trimmed,
      senderId: _syncState.myDeviceId,
      senderName: '我',
      colorHex: _syncState.isDuo ? '#964F5E' : '#2F6575',
      isHost: _syncState.isHost,
    );
    _syncState = _syncState.copyWith(
      bubbles: [..._syncState.bubbles, localBubble],
    );
    notifyListeners();
    return localBubble;
  }

  void sendDuoPoke() {
    if (_pokeCooldownSeconds > 0) return;
    onSendPoke?.call();
    final partnerName = _syncState.partnerMember?.nickname ?? '伴侣';
    final partnerPage =
        (_syncState.partnerMember?.pageIndex ?? _currentPageIndex) + 1;
    _pokeNotice = '已轻戳 $partnerName（在第 $partnerPage 页）';
    _pokeCooldownSeconds = 3;
    _pokeCooldownTimer?.cancel();
    _pokeCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_pokeCooldownSeconds <= 1) {
        _pokeCooldownSeconds = 0;
        timer.cancel();
      } else {
        _pokeCooldownSeconds--;
      }
      notifyListeners();
    });
    _pokeNoticeTimer?.cancel();
    _pokeNoticeTimer = Timer(const Duration(seconds: 3), () {
      _pokeNotice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void receivePartnerPoke(String partnerName, int partnerPageIndex) {
    _pokeNotice = '$partnerName 戳了你一下（在第 ${partnerPageIndex + 1} 页）';
    _pokeNoticeTimer?.cancel();
    _pokeNoticeTimer = Timer(const Duration(seconds: 3), () {
      _pokeNotice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void returnToLeader() {
    if (onReturnToLeader != null) {
      onReturnToLeader!();
      return;
    }
    final leaderPage = _syncState.anchorPageIndex;
    if (_pages.isNotEmpty) {
      _currentPageIndex = leaderPage.clamp(0, _pages.length - 1);
      _viewportRatio = _syncState.anchorViewportRatio.clamp(0.0, 1.0);
    }
    _syncState = _syncState.copyWith(
      isDetached: false,
      followMode: ComicFollowMode.viewportFollow,
    );
    _origin = null;
    notifyListeners();
  }

  void jumpToMember(ComicMemberPosition member) {
    if (_currentPageIndex != member.pageIndex ||
        _viewportRatio != member.viewportRatio) {
      _origin = (
        context: readingContext,
        page: _currentPageIndex,
        ratio: _viewportRatio
      );
    }
    if (onJumpToMember != null) {
      onJumpToMember!(member);
      return;
    }
    if (_pages.isNotEmpty) {
      _currentPageIndex = member.pageIndex.clamp(0, _pages.length - 1);
      _viewportRatio = member.viewportRatio.clamp(0.0, 1.0);
    }
    notifyListeners();
  }

  void returnToOriginPage() {
    final origin = _origin;
    _origin = null;
    if (origin == null ||
        origin.context != readingContext ||
        origin.page >= _pages.length) {
      return;
    }
    if (onPositionRequested != null) {
      onPositionRequested!(origin.page, origin.ratio);
      return;
    }
    _currentPageIndex = origin.page;
    _viewportRatio = origin.ratio;
    notifyListeners();
  }

  Future<void> promoteToCoRead({
    required SessionMode targetMode,
    required String serverUrl,
    required String nickname,
    required int maxMembers,
    String spaceName = '',
    String description = '',
    String? controlMode,
  }) async {
    if (onPromoteToCoRead != null) {
      await onPromoteToCoRead!(
        targetMode: targetMode,
        serverUrl: serverUrl,
        nickname: nickname,
        maxMembers: maxMembers,
        spaceName: spaceName,
        description: description,
        controlMode: controlMode,
      );
      return;
    }
    final isDuo = targetMode == SessionMode.duoPrivate;
    final resolvedControl =
        !isDuo && (controlMode == 'HOST_ONLY' || controlMode == 'CO_CONTROL')
            ? controlMode!
            : 'CO_CONTROL';
    _syncState = ComicSyncSnapshot(
      mode: targetMode,
      spaceName: spaceName.trim().isNotEmpty
          ? spaceName.trim()
          : (isDuo ? '我们的情侣房' : '好友多人房'),
      roomDescription: isDuo ? '' : description.trim(),
      inviteCode: isDuo ? '482910' : '619304',
      isLocked: isDuo,
      controlMode: resolvedControl,
      myDeviceId: 'dev_me',
      hostDeviceId: 'dev_me',
      presenterId: isDuo ? '' : 'dev_me',
      leaderId: 'dev_me',
      followMode:
          isDuo ? ComicFollowMode.viewportFollow : ComicFollowMode.freeRead,
      anchorChapterId: _currentChapter.chapterId,
      anchorPageIndex: _currentPageIndex,
      anchorViewportRatio: _viewportRatio,
      members: [
        ComicMemberPosition(
          deviceId: 'dev_me',
          nickname: nickname.isEmpty ? '我' : nickname,
          colorHex: isDuo ? '#964F5E' : '#2F6575',
          chapterId: _currentChapter.chapterId,
          pageIndex: _currentPageIndex,
          viewportRatio: _viewportRatio,
          isHost: true,
          isPresenter: !isDuo,
        ),
        if (isDuo)
          ComicMemberPosition(
            deviceId: 'dev_partner',
            nickname: '小葵',
            colorHex: '#C97D6E',
            chapterId: _currentChapter.chapterId,
            pageIndex: _currentPageIndex,
          ),
      ],
    );
    notifyListeners();
  }

  void detachToSolo() {
    onDetachToSolo?.call();
    _origin = null;
    _activeDuoReactions.clear();
    _syncState = const ComicSyncSnapshot(mode: SessionMode.solo);
    notifyListeners();
  }

  /// Triggered when the room switches chapter and the user chooses to stay on
  /// the old chapter by hot-detaching back to Solo mode.
  Future<void> stayOnPreviousChapterSolo() async {
    final notice = _syncState.chapterSwitchNotice;
    if (onStayOnPreviousChapterSolo != null) {
      await onStayOnPreviousChapterSolo!();
      return;
    }
    _syncState = const ComicSyncSnapshot(mode: SessionMode.solo);
    if (notice != null) {
      ComicChapterItem? prevChapter;
      for (final ch in _comic.chapters) {
        if (ch.chapterId == notice.previousChapterId) {
          prevChapter = ch;
          break;
        }
      }
      if (prevChapter != null) {
        await openChapter(
          prevChapter,
          initialPage: notice.previousPageIndex,
          clearChapterNotice: true,
        );
        return;
      }
    }
    notifyListeners();
  }

  /// Generates clean offline demo pages so standalone reading & Widget tests
  /// display rich, structured storyboard panels with zero network calls.
  static List<ComicPageImage> buildDemoPages(
    ComicShelfEntry comic,
    ComicChapterItem chapter,
  ) {
    final count = (chapter.pageCount ?? 4).clamp(1, 24);
    const captions = [
      '午后的光斜过钟楼石阶，风铃轻响。',
      '泛黄的修缮手册摊开在长椅上，折角还留着铅笔批注。',
      '云影从屋檐滑落，远处的海面泛起细碎银光。',
      '“走吧，趁日落之前去看看最高的观景窗。”',
    ];
    return List<ComicPageImage>.generate(count, (i) {
      return ComicPageImage(
        index: i,
        width: 900,
        height: 1280,
        panelTitle: '${comic.title} · ${chapter.title}',
        panelCaption: captions[i % captions.length],
      );
    });
  }

  @override
  void dispose() {
    _pokeCooldownTimer?.cancel();
    _pokeNoticeTimer?.cancel();
    for (final t in _duoReactionTimers) {
      t.cancel();
    }
    _duoReactionTimers.clear();
    super.dispose();
  }
}
