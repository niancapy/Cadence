import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import '../../core/comic/comic_models.dart' show ComicPageLoadPhase;
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../plugins/widgets/plugin_network_image.dart';
import 'comic_reader_adapter.dart';
import 'comic_ui_models.dart';
import 'widgets/comic_pin_bubble_layer.dart';
import 'widgets/comic_reader_hud.dart';

class _ComicTurnPageIntent extends Intent {
  final int delta; // -1 prev, +1 next
  const _ComicTurnPageIntent(this.delta);
}

class _ComicToggleHudIntent extends Intent {
  const _ComicToggleHudIntent();
}

class _ComicToggleChaptersIntent extends Intent {
  const _ComicToggleChaptersIntent();
}

class _ComicToggleBubblesIntent extends Intent {
  const _ComicToggleBubblesIntent();
}

class _ComicPokeIntent extends Intent {
  const _ComicPokeIntent();
}

class _ComicEscapeIntent extends Intent {
  const _ComicEscapeIntent();
}

class _ComicGuardedAction<T extends Intent> extends Action<T> {
  final bool Function() isAllowed;
  final void Function(T intent) onInvoke;

  _ComicGuardedAction({
    required this.isAllowed,
    required this.onInvoke,
  });

  @override
  bool isEnabled(T intent) => isAllowed();

  @override
  Object? invoke(T intent) {
    onInvoke(intent);
    return null;
  }
}

/// Three-mode immersive Cadence Comic Reader (`条漫 / 单页 / 双页对开`).
///
/// Strictly enforces **Red Line 1**: the reading canvas subtree is created once
/// in `initState` with a stable [ValueKey] and remains mounted without rebuild
/// or disposal across Solo ↔ Duo ↔ Party hot-promote/detach, Light ↔ Dark
/// theme changes, desktop side-drawer toggles, and viewport resizes.
class ComicReaderPage extends StatefulWidget {
  final ComicReaderAdapter adapter;
  final String serverBaseUrl;
  final String nickname;
  final VoidCallback? onOpenSiteWebView;
  final VoidCallback? onOpenSources;

  /// Optional custom canvas surface builder (useful for integration hooks and
  /// Red Line 1 lifecycle tracking tests).
  final WidgetBuilder? canvasSurfaceBuilder;

  const ComicReaderPage({
    super.key,
    required this.adapter,
    this.serverBaseUrl = '',
    this.nickname = '念念',
    this.onOpenSiteWebView,
    this.onOpenSources,
    this.canvasSurfaceBuilder,
  });

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage> {
  final FocusNode _readerFocusNode = FocusNode(debugLabel: 'comic_reader_root');
  final FocusNode _pinInputFocusNode = FocusNode(debugLabel: 'comic_pin_input');
  final FocusNode _whisperFocusNode = FocusNode(debugLabel: 'comic_whisper');
  final GlobalKey<_PersistentComicCanvasState> _canvasKey =
      GlobalKey<_PersistentComicCanvasState>();

  late final Widget _persistentCanvas;

  bool _hudVisible = true;
  bool _pinPlacementMode = false;
  bool _duoReactionsOpen = false;
  ComicReaderDrawerKind _desktopDrawer = ComicReaderDrawerKind.none;
  ({
    ComicReadingContext context,
    int pageIndex,
    double normX,
    double normY
  })? _pendingPinAnchor;

  @override
  void initState() {
    super.initState();
    // RED LINE 1: Construct the reader canvas ONCE so mode hot-promote/detach,
    // Light/Dark theme toggles, and drawer switches never destroy/recreate it.
    if (widget.canvasSurfaceBuilder != null) {
      _persistentCanvas = Builder(
        key: const ValueKey('cadence_persistent_comic_canvas'),
        builder: widget.canvasSurfaceBuilder!,
      );
    } else {
      _persistentCanvas = _PersistentComicCanvas(
        key: _canvasKey,
        adapter: widget.adapter,
        isPinPlacementActive: () => _pinPlacementMode,
        onToggleHud: _toggleHud,
        onRequestPinComposer: _openPinComposer,
      );
    }
    _whisperFocusNode.addListener(() => setState(() {}));
    widget.adapter.addListener(_onAdapterChanged);
    _applyRequestedViewport();
  }

  @override
  void dispose() {
    widget.adapter.removeListener(_onAdapterChanged);
    _readerFocusNode.dispose();
    _pinInputFocusNode.dispose();
    _whisperFocusNode.dispose();
    super.dispose();
  }

  int? _scheduledViewport;
  void _applyRequestedViewport() {
    final adapter = widget.adapter;
    final generation = adapter.viewportGeneration;
    if (generation == null || generation == _scheduledViewport) return;
    _scheduledViewport = generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || adapter.viewportGeneration != generation) return;
      _canvasKey.currentState
          ?.jumpToPage(adapter.currentPageIndex, adapter.viewportRatio);
      adapter.reportViewportApplied(generation,
          actual: _canvasKey.currentState?.stripPosition);
    });
  }

  bool get _draftValid {
    final draft = _pendingPinAnchor;
    final adapter = widget.adapter;
    return draft != null &&
        !adapter.syncState.isSolo &&
        draft.context == adapter.readingContext &&
        draft.pageIndex >= 0 &&
        draft.pageIndex < adapter.pages.length;
  }

  void _onAdapterChanged() {
    if (!_draftValid) _pendingPinAnchor = null;
    if (widget.adapter.syncState.isSolo) {
      _pinPlacementMode = false;
      _duoReactionsOpen = false;
    }
    _applyRequestedViewport();
    if (!mounted) return;
    setState(() {});
  }

  bool _isTextInputFocused() {
    if (_pinInputFocusNode.hasFocus) return true;
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _togglePlacement() {
    setState(() => _pinPlacementMode = !_pinPlacementMode);
    _canvasKey.currentState?.refreshPlacement();
  }

  void _toggleHud() {
    setState(() => _hudVisible = !_hudVisible);
  }

  void _openPinComposer(int pageIndex, double normX, double normY) {
    setState(() {
      _pinPlacementMode = false;
      _canvasKey.currentState?.refreshPlacement();
      _pendingPinAnchor = (
        context: widget.adapter.readingContext,
        pageIndex: pageIndex,
        normX: normX,
        normY: normY
      );
      _hudVisible = true;
    });
  }

  Future<void> _submitPin(String text) async {
    final anchor = _pendingPinAnchor;
    if (anchor == null || !_draftValid) return;
    await widget.adapter.sendPinBubble(
      pageIndex: anchor.pageIndex,
      normX: anchor.normX,
      normY: anchor.normY,
      text: text,
    );
    if (mounted && anchor == _pendingPinAnchor) {
      setState(() => _pendingPinAnchor = null);
    }
  }

  void _handleEscape() {
    if (_pendingPinAnchor != null) {
      setState(() => _pendingPinAnchor = null);
      return;
    }
    if (_pinPlacementMode) {
      _togglePlacement();
      return;
    }
    if (_desktopDrawer != ComicReaderDrawerKind.none) {
      setState(() => _desktopDrawer = ComicReaderDrawerKind.none);
      return;
    }
    if (!_hudVisible) {
      setState(() => _hudVisible = true);
    }
  }

  void _stepPage(int delta) {
    final total = widget.adapter.pages.length;
    if (total <= 0) return;
    final step = _canvasKey.currentState?.spreadVisible == true ? 2 : 1;
    final target =
        (widget.adapter.currentPageIndex + delta * step).clamp(0, total - 1);
    _jumpToPage(target);
  }

  void _jumpToPage(int pageIndex) {
    widget.adapter.reportUserViewport(pageIndex, 0.0);
    _canvasKey.currentState?.jumpToPage(pageIndex);
  }

  void _cycleReadingMode() {
    final next = switch (widget.adapter.readingMode) {
      ComicReadingMode.webtoon => ComicReadingMode.singlePage,
      ComicReadingMode.singlePage => ComicReadingMode.doublePage,
      ComicReadingMode.doublePage => ComicReadingMode.webtoon,
    };
    widget.adapter.setReadingMode(next);
  }

  Future<void> _openDrawer(ComicReaderDrawerKind kind) async {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 900) {
      setState(() {
        _desktopDrawer =
            _desktopDrawer == kind ? ComicReaderDrawerKind.none : kind;
      });
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      builder: (sheetCtx) {
        final size = MediaQuery.sizeOf(sheetCtx);
        if (size.width < 260 || size.height < 120) {
          return const SizedBox.shrink();
        }
        return SizedBox(
          height: math.min(size.height * 0.68, 560),
          child: AnimatedBuilder(
            animation: widget.adapter,
            builder: (context, _) => ComicReaderDrawerContent(
              kind: kind,
              adapter: widget.adapter,
              isSideDrawer: false,
              isWideViewport: false,
              serverBaseUrl: widget.serverBaseUrl,
              nickname: widget.nickname,
              onClose: () => Navigator.of(sheetCtx).pop(),
              onSelectChapter: (chapter) {
                Navigator.of(sheetCtx).pop();
                unawaited(widget.adapter.openChapter(chapter));
              },
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final adapter = widget.adapter;
    final sync = adapter.syncState;

    return CadenceModeTheme(
      mode: sync.mode,
      child: Builder(
        builder: (themedCtx) {
          final colorScheme = Theme.of(themedCtx).colorScheme;
          final paperBg =
              adapter.paperTheme.resolveBackgroundColor(colorScheme);
          final size = MediaQuery.sizeOf(themedCtx);
          final editingWhisper = sync.isDuo &&
              _duoReactionsOpen &&
              (_whisperFocusNode.hasFocus ||
                  MediaQuery.viewInsetsOf(themedCtx).bottom > 0);
          final isDesktop = size.width >= 900;
          final showDesktopDrawer =
              isDesktop && _desktopDrawer != ComicReaderDrawerKind.none;

          final horizontalPrevDelta =
              adapter.direction == ComicReadingDirection.rtl &&
                      adapter.readingMode != ComicReadingMode.webtoon
                  ? 1
                  : -1;
          final horizontalNextDelta = -horizontalPrevDelta;

          return Shortcuts(
            shortcuts: <ShortcutActivator, Intent>{
              const SingleActivator(LogicalKeyboardKey.arrowRight):
                  _ComicTurnPageIntent(horizontalNextDelta),
              const SingleActivator(LogicalKeyboardKey.keyD):
                  _ComicTurnPageIntent(horizontalNextDelta),
              const SingleActivator(LogicalKeyboardKey.arrowLeft):
                  _ComicTurnPageIntent(horizontalPrevDelta),
              const SingleActivator(LogicalKeyboardKey.keyA):
                  _ComicTurnPageIntent(horizontalPrevDelta),
              const SingleActivator(LogicalKeyboardKey.arrowDown):
                  const _ComicTurnPageIntent(1),
              const SingleActivator(LogicalKeyboardKey.keyJ):
                  const _ComicTurnPageIntent(1),
              const SingleActivator(LogicalKeyboardKey.space):
                  const _ComicTurnPageIntent(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp):
                  const _ComicTurnPageIntent(-1),
              const SingleActivator(LogicalKeyboardKey.keyK):
                  const _ComicTurnPageIntent(-1),
              const SingleActivator(LogicalKeyboardKey.keyF):
                  const _ComicToggleHudIntent(),
              const SingleActivator(LogicalKeyboardKey.keyC):
                  const _ComicToggleChaptersIntent(),
              const SingleActivator(LogicalKeyboardKey.keyB):
                  const _ComicToggleBubblesIntent(),
              const SingleActivator(LogicalKeyboardKey.keyP):
                  const _ComicPokeIntent(),
              const SingleActivator(LogicalKeyboardKey.escape):
                  const _ComicEscapeIntent(),
            },
            child: Actions(
              actions: <Type, Action<Intent>>{
                _ComicTurnPageIntent: _ComicGuardedAction<_ComicTurnPageIntent>(
                  isAllowed: () => !_isTextInputFocused(),
                  onInvoke: (intent) => _stepPage(intent.delta),
                ),
                _ComicToggleHudIntent:
                    _ComicGuardedAction<_ComicToggleHudIntent>(
                  isAllowed: () => !_isTextInputFocused(),
                  onInvoke: (_) => _toggleHud(),
                ),
                _ComicToggleChaptersIntent:
                    _ComicGuardedAction<_ComicToggleChaptersIntent>(
                  isAllowed: () => !_isTextInputFocused(),
                  onInvoke: (_) =>
                      unawaited(_openDrawer(ComicReaderDrawerKind.chapters)),
                ),
                _ComicToggleBubblesIntent:
                    _ComicGuardedAction<_ComicToggleBubblesIntent>(
                  isAllowed: () => !_isTextInputFocused(),
                  onInvoke: (_) => adapter.cycleBubbleFilter(),
                ),
                _ComicPokeIntent: _ComicGuardedAction<_ComicPokeIntent>(
                  isAllowed: () => !_isTextInputFocused() && sync.isDuo,
                  onInvoke: (_) => adapter.sendDuoPoke(),
                ),
                _ComicEscapeIntent: _ComicGuardedAction<_ComicEscapeIntent>(
                  isAllowed: () => true,
                  onInvoke: (_) {
                    if (_pinInputFocusNode.hasFocus) {
                      _pinInputFocusNode.unfocus();
                    }
                    _handleEscape();
                  },
                ),
              },
              child: Focus(
                focusNode: _readerFocusNode,
                autofocus: true,
                child: Scaffold(
                  key: const ValueKey('comic_reader_page'),
                  backgroundColor: paperBg,
                  body: LayoutBuilder(
                    builder: (context, viewportConstraints) {
                      final tinyViewport =
                          viewportConstraints.maxWidth < 260 ||
                          viewportConstraints.maxHeight < 120;
                      return Stack(
                        children: [
                          // RED LINE 1: Persistent reader canvas stays in this exact
                          // tree position across mode/theme/drawer/layout transitions.
                          Positioned.fill(
                            child: AnimatedPadding(
                              duration: CadenceTokens.modeTransitionDuration,
                              curve: CadenceTokens.modeTransitionCurve,
                              padding: EdgeInsets.only(
                                right: !tinyViewport && showDesktopDrawer
                                    ? 340
                                    : 0,
                              ),
                              child: _persistentCanvas,
                            ),
                          ),

                          if (!tinyViewport) ...[

                      // Minimal corner page micro badge when HUD is hidden
                      if (!_hudVisible &&
                          adapter.showCornerPageBadge &&
                          adapter.pages.isNotEmpty)
                        Positioned(
                          right: showDesktopDrawer ? 354 : 14,
                          bottom: 12 +
                              MediaQuery.viewPaddingOf(themedCtx).bottom,
                          child: IgnorePointer(
                            child: ClipRRect(
                              key: const ValueKey(
                                  'comic_corner_page_badge'),
                              borderRadius: BorderRadius.circular(
                                  themedCtx.cadence.radiusPill),
                              child: AppleFrostedBar(
                                tintColor: CadenceHudSurface.capsuleFill(
                                    colorScheme),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  child: Text(
                                    '${adapter.currentPageIndex + 1} / ${adapter.pages.length}',
                                    style: CadenceTypography.tabular(
                                      TextStyle(
                                        color: colorScheme.onSurface,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                      // Party Room right-edge member avatar page rail
                      if (sync.isParty && sync.members.isNotEmpty)
                        Positioned(
                          right: showDesktopDrawer ? 350 : 10,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: ComicPartyAvatarRail(
                              adapter: adapter,
                              onJumpToMember: (member) {
                                adapter.jumpToMember(member);
                                if (adapter.onJumpToMember == null) {
                                  _canvasKey.currentState
                                      ?.jumpToPage(member.pageIndex);
                                }
                              },
                            ),
                          ),
                        ),

                      Positioned.fill(
                        right: showDesktopDrawer ? 340 : 0,
                        child: Column(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: ComicReaderTopHudColumn(
                                  adapter: adapter,
                                  hudVisible: _hudVisible,
                                  pinPlacementActive: _pinPlacementMode,
                                  duoReactionsOpen: _duoReactionsOpen,
                                  whisperFocusNode: _whisperFocusNode,
                                  editingWhisper: editingWhisper,
                                  onBack: () =>
                                      Navigator.of(themedCtx).maybePop(),
                                  onTogglePinPlacement: _togglePlacement,
                                  onToggleDuoReactions: sync.isDuo
                                      ? () => setState(
                                            () => _duoReactionsOpen =
                                                !_duoReactionsOpen,
                                          )
                                      : null,
                                  onOpenChapters: () => unawaited(
                                    _openDrawer(ComicReaderDrawerKind.chapters),
                                  ),
                                  onOpenSettings: () => unawaited(
                                    _openDrawer(ComicReaderDrawerKind.settings),
                                  ),
                                  onOpenSpace: () => unawaited(
                                    _openDrawer(ComicReaderDrawerKind.space),
                                  ),
                                ),
                              ),
                            ),
                            if (_pendingPinAnchor == null && !editingWhisper)
                              ComicReaderBottomBar(
                                adapter: adapter,
                                hudVisible: _hudVisible,
                                onSeekPage: _jumpToPage,
                                onPreviousChapter: () {
                                  final prev = adapter.previousChapter;
                                  if (prev != null) {
                                    unawaited(adapter.openChapter(prev));
                                  }
                                },
                                onNextChapter: () {
                                  final next = adapter.nextChapter;
                                  if (next != null) {
                                    unawaited(adapter.openChapter(next));
                                  }
                                },
                                onOpenChapters: () => unawaited(
                                  _openDrawer(ComicReaderDrawerKind.chapters),
                                ),
                                onCycleReadingMode: _cycleReadingMode,
                                onOpenSettings: () => unawaited(
                                  _openDrawer(ComicReaderDrawerKind.settings),
                                ),
                                onOpenSpace: () => unawaited(
                                  _openDrawer(ComicReaderDrawerKind.space),
                                ),
                              ),
                          ],
                        ),
                      ),

                      // Pin bubble composer card
                      if (_pendingPinAnchor != null)
                        Positioned(
                          left: 0,
                          right: showDesktopDrawer ? 340 : 0,
                          bottom: 0,
                          child: ComicPinComposerCard(
                            pageIndex: _pendingPinAnchor!.pageIndex,
                            normX: _pendingPinAnchor!.normX,
                            normY: _pendingPinAnchor!.normY,
                            focusNode: _pinInputFocusNode,
                            onSubmit: _submitPin,
                            onCancel: () =>
                                setState(() => _pendingPinAnchor = null),
                          ),
                        ),

                      // Graceful missing-plugin / load-error / offline overlay
                      if (adapter.overlayError != null)
                        Positioned.fill(
                          right: showDesktopDrawer ? 340 : 0,
                          child: ComicReaderErrorOverlay(
                            error: adapter.overlayError!,
                            onRetry: () =>
                                unawaited(adapter.retryCurrentChapter()),
                            onOpenSiteWebView: widget.onOpenSiteWebView,
                            onOpenSources: widget.onOpenSources ??
                                adapter.onOpenPluginSources,
                          ),
                        ),

                      // Desktop non-blocking right side drawer (340dp)
                      if (showDesktopDrawer)
                        Positioned(
                          top: 0,
                          bottom: 0,
                          right: 0,
                          width: 340,
                          child: ComicReaderDrawerContent(
                            kind: _desktopDrawer,
                            adapter: adapter,
                            isSideDrawer: true,
                            isWideViewport: true,
                            serverBaseUrl: widget.serverBaseUrl,
                            nickname: widget.nickname,
                            onClose: () => setState(
                              () => _desktopDrawer = ComicReaderDrawerKind.none,
                            ),
                            onSelectChapter: (chapter) {
                              unawaited(adapter.openChapter(chapter));
                            },
                          ),
                        ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Persistent internal reading canvas widget that owns the ScrollController and
/// PageController across mode/theme/drawer transitions.
class _PersistentComicCanvas extends StatefulWidget {
  final ComicReaderAdapter adapter;
  final bool Function() isPinPlacementActive;
  final VoidCallback onToggleHud;
  final void Function(int pageIndex, double normX, double normY)
      onRequestPinComposer;

  const _PersistentComicCanvas({
    super.key,
    required this.adapter,
    required this.isPinPlacementActive,
    required this.onToggleHud,
    required this.onRequestPinComposer,
  });

  @override
  State<_PersistentComicCanvas> createState() => _PersistentComicCanvasState();
}

class _PersistentComicCanvasState extends State<_PersistentComicCanvas> {
  final ScrollController _webtoonScrollCtrl = ScrollController();
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController =
        PageController(initialPage: widget.adapter.currentPageIndex);
    widget.adapter.addListener(_onAdapterUpdated);
  }

  @override
  void dispose() {
    widget.adapter.removeListener(_onAdapterUpdated);
    _webtoonScrollCtrl.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onAdapterUpdated() {
    if (mounted) setState(() {});
  }

  void refreshPlacement() => setState(() {});

  List<double> _pageOffsets = const [];
  bool _relayoutPending = false;
  bool? _spread;
  bool get spreadVisible => _spread == true;

  (int, double)? get stripPosition {
    if (!_webtoonScrollCtrl.hasClients || _pageOffsets.length < 2) return null;
    final offset = _webtoonScrollCtrl.offset;
    final index = _pageOffsets
        .lastIndexWhere((top) => top <= offset)
        .clamp(0, _pageOffsets.length - 2);
    final height = _pageOffsets[index + 1] - _pageOffsets[index] - 4;
    final adapter = widget.adapter;
    if (adapter.viewportGeneration != null &&
        index == adapter.currentPageIndex &&
        offset == _pageOffsets[index] + height * adapter.viewportRatio) {
      return (index, adapter.viewportRatio);
    }
    final ratio = (offset - _pageOffsets[index]) / height;
    if (ratio >= 1 && index < _pageOffsets.length - 2) return (index + 1, 0.0);
    return (index, ratio.clamp(0.0, 1.0));
  }

  void _relayout() {
    final adapter = widget.adapter;
    if (_relayoutPending || adapter.viewportGeneration != null) return;
    final context = adapter.readingContext;
    _relayoutPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _relayoutPending = false;
      if (!mounted ||
          adapter.readingContext != context ||
          adapter.viewportGeneration != null ||
          adapter.pages.isEmpty) {
        return;
      }
      final request = adapter.onRelayout;
      if (request != null) {
        request();
      } else {
        jumpToPage(adapter.currentPageIndex, adapter.viewportRatio);
      }
    });
  }

  bool _jumping = false;

  void jumpToPage(int pageIndex, [double ratio = 0]) {
    _jumping = true;
    try {
      _positionViewport(pageIndex, ratio);
    } finally {
      _jumping = false;
    }
  }

  void _positionViewport(int pageIndex, double ratio) {
    final adapter = widget.adapter;
    if (adapter.readingMode == ComicReadingMode.webtoon) {
      if (_webtoonScrollCtrl.hasClients && adapter.pages.isNotEmpty) {
        final maxExtent = _webtoonScrollCtrl.position.maxScrollExtent;
        if (pageIndex >= _pageOffsets.length - 1) return;
        final top = _pageOffsets[pageIndex];
        final height = _pageOffsets[pageIndex + 1] - top - 4;
        _webtoonScrollCtrl.jumpTo((top + height * ratio).clamp(0.0, maxExtent));
      }
      return;
    }

    if (!_pageController.hasClients) return;
    final targetSlot = _slotForPage(pageIndex);
    _pageController.jumpToPage(targetSlot);
  }

  int _slotForPage(int pageIndex) {
    final adapter = widget.adapter;
    if (spreadVisible) {
      final spreads = _buildDoublePageSpreads(
        adapter.pages,
        coverSinglePage: adapter.coverSinglePage,
      );
      for (var i = 0; i < spreads.length; i++) {
        if (spreads[i].any((p) => p.index == pageIndex)) return i;
      }
      return 0;
    }
    return pageIndex.clamp(0, math.max(0, adapter.pages.length - 1));
  }

  List<List<ComicPageImage>> _buildDoublePageSpreads(
    List<ComicPageImage> pages, {
    required bool coverSinglePage,
  }) {
    if (pages.isEmpty) return const [];
    final spreads = <List<ComicPageImage>>[];
    var i = 0;
    if (coverSinglePage) {
      spreads.add([pages[0]]);
      i = 1;
    }
    while (i < pages.length) {
      if (i + 1 < pages.length) {
        spreads.add([pages[i], pages[i + 1]]);
        i += 2;
      } else {
        spreads.add([pages[i]]);
        i += 1;
      }
    }
    return spreads;
  }

  void _handleTapOnCanvas(TapUpDetails details, BoxConstraints constraints) {
    final adapter = widget.adapter;
    final dx = details.localPosition.dx;
    final width = constraints.maxWidth;
    if (adapter.readingMode == ComicReadingMode.webtoon) {
      widget.onToggleHud();
      return;
    }
    if (dx < width * 0.32) {
      final delta = adapter.direction == ComicReadingDirection.rtl ? 1 : -1;
      _stepPaginated(delta);
    } else if (dx > width * 0.68) {
      final delta = adapter.direction == ComicReadingDirection.rtl ? -1 : 1;
      _stepPaginated(delta);
    } else {
      widget.onToggleHud();
    }
  }

  void _stepPaginated(int delta) {
    final adapter = widget.adapter;
    if (adapter.pages.isEmpty) return;
    final nextPage =
        (adapter.currentPageIndex + (spreadVisible ? delta * 2 : delta))
            .clamp(0, adapter.pages.length - 1);
    adapter.reportUserViewport(nextPage, 0.0);
    jumpToPage(nextPage);
  }

  @override
  Widget build(BuildContext context) {
    final adapter = widget.adapter;
    if (adapter.isLoadingChapter) {
      return const Center(child: CircularProgressIndicator());
    }
    if (adapter.pages.isEmpty) {
      return Center(
        child: Text(
          '当前章节暂无页面',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        final isWide = constraints.maxWidth >= 900;
        final effectiveMode =
            adapter.readingMode == ComicReadingMode.doublePage && !isWide
                ? ComicReadingMode.singlePage
                : adapter.readingMode;

        final spread = effectiveMode == ComicReadingMode.doublePage;
        if (_spread != spread) {
          adapter.onSpreadLayout?.call(spread);
          if (_spread != null) _relayout();
          _spread = spread;
        }
        return switch (effectiveMode) {
          ComicReadingMode.webtoon => _buildWebtoonCanvas(context, constraints),
          ComicReadingMode.singlePage =>
            _buildSinglePageCanvas(context, constraints),
          ComicReadingMode.doublePage =>
            _buildDoublePageCanvas(context, constraints),
        };
      },
    );
  }

  Widget _buildWebtoonCanvas(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final adapter = widget.adapter;
    final isWide = constraints.maxWidth >= 900;
    final maxWidth = isWide
        ? (720.0 * adapter.canvasWidthScale)
            .clamp(420.0, constraints.maxWidth - 32)
        : constraints.maxWidth;

    final previousOffsets = _pageOffsets;
    _pageOffsets = [0];
    for (final page in adapter.pages) {
      final height =
          page.isFailed || (page.isLoading && adapter.imageForPage == null)
              ? 220.0
              : maxWidth / page.aspectRatio;
      _pageOffsets.add(_pageOffsets.last + height + 4);
    }
    if (previousOffsets.isNotEmpty &&
        !listEquals(previousOffsets, _pageOffsets)) {
      _relayout();
    }
    return GestureDetector(
      key: const ValueKey('comic_webtoon_canvas'),
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) => _handleTapOnCanvas(d, constraints),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollUpdateNotification &&
              _webtoonScrollCtrl.hasClients &&
              !_jumping &&
              !_relayoutPending &&
              adapter.viewportGeneration == null) {
            final (page, ratio) = stripPosition!;
            adapter.reportUserViewport(page, ratio);
          }
          return false;
        },
        child: ListView.builder(
          controller: _webtoonScrollCtrl,
          scrollCacheExtent: const ScrollCacheExtent.viewport(1.2),
          padding: EdgeInsets.only(
              top: 72, bottom: math.max(72, constraints.maxHeight - 72)),
          itemCount: adapter.pages.length,
          itemExtentBuilder: (index, _) =>
              _pageOffsets[index + 1] - _pageOffsets[index],
          itemBuilder: (context, index) {
            final page = adapter.pages[index];
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: _ComicPageTile(
                  page: page,
                  adapter: adapter,
                  isPinPlacementActive: widget.isPinPlacementActive,
                  onRequestPinComposer: widget.onRequestPinComposer,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSinglePageCanvas(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final adapter = widget.adapter;
    return GestureDetector(
      key: const ValueKey('comic_single_page_canvas'),
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) => _handleTapOnCanvas(d, constraints),
      child: PageView.builder(
        controller: _pageController,
        reverse: adapter.direction == ComicReadingDirection.rtl,
        itemCount: adapter.pages.length,
        onPageChanged: (index) {
          if (!_jumping &&
              !_relayoutPending &&
              adapter.viewportGeneration == null) {
            adapter.reportUserViewport(index, 0.0);
          }
        },
        itemBuilder: (context, index) {
          final page = adapter.pages[index];
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 64),
              child: _ComicPageTile(
                page: page,
                adapter: adapter,
                fitHeight: true,
                isPinPlacementActive: widget.isPinPlacementActive,
                onRequestPinComposer: widget.onRequestPinComposer,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDoublePageCanvas(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final adapter = widget.adapter;
    final spreads = _buildDoublePageSpreads(
      adapter.pages,
      coverSinglePage: adapter.coverSinglePage,
    );

    return GestureDetector(
      key: const ValueKey('comic_double_page_canvas'),
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) => _handleTapOnCanvas(d, constraints),
      child: PageView.builder(
        controller: _pageController,
        reverse: adapter.direction == ComicReadingDirection.rtl,
        itemCount: spreads.length,
        onPageChanged: (slot) {
          if (!_jumping &&
              !_relayoutPending &&
              adapter.viewportGeneration == null &&
              slot >= 0 &&
              slot < spreads.length) {
            adapter.reportUserViewport(spreads[slot].first.index, 0.0);
          }
        },
        itemBuilder: (context, slot) {
          final pair = spreads[slot];
          final ordered = adapter.direction == ComicReadingDirection.rtl
              ? pair.reversed.toList()
              : pair;
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 64),
              child: Row(
                key: ValueKey('comic_double_spread_$slot'),
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < ordered.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Flexible(
                      child: _ComicPageTile(
                        page: ordered[i],
                        adapter: adapter,
                        fitHeight: true,
                        isPinPlacementActive: widget.isPinPlacementActive,
                        onRequestPinComposer: widget.onRequestPinComposer,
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

/// Renders one comic page with independent loading/error states, 150ms fade-in
/// on first ready frame, pin placement hit-testing, and [ComicPinBubbleLayer].
class _ComicPageTile extends StatefulWidget {
  final ComicPageImage page;
  final ComicReaderAdapter adapter;
  final bool fitHeight;
  final bool Function() isPinPlacementActive;
  final void Function(int pageIndex, double normX, double normY)
      onRequestPinComposer;

  const _ComicPageTile({
    required this.page,
    required this.adapter,
    required this.isPinPlacementActive,
    required this.onRequestPinComposer,
    this.fitHeight = false,
  });

  @override
  State<_ComicPageTile> createState() => _ComicPageTileState();
}

class _ComicPageTileState extends State<_ComicPageTile> {
  ui.Image? _lastImage;
  bool _animateFirstReady = false;

  @override
  void initState() {
    super.initState();
    _lastImage = widget.adapter.imageForPage?.call(widget.page.index);
  }

  @override
  void didUpdateWidget(covariant _ComicPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentImage = widget.adapter.imageForPage?.call(widget.page.index);
    if (oldWidget.page.index != widget.page.index) {
      _lastImage = currentImage;
      _animateFirstReady = false;
      return;
    }
    if (_lastImage == null && currentImage != null) {
      _animateFirstReady = true;
    } else if (currentImage == null) {
      _animateFirstReady = false;
    }
    _lastImage = currentImage;
  }

  void _emitPinAtLocalPosition(Offset localPosition, Size boxSize) {
    if (boxSize.width <= 0 || boxSize.height <= 0) return;
    final normX = (localPosition.dx / boxSize.width).clamp(0.0, 1.0);
    final normY = (localPosition.dy / boxSize.height).clamp(0.0, 1.0);
    widget.onRequestPinComposer(widget.page.index, normX, normY);
  }

  Widget _buildLoadingPlaceholder(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final page = widget.page;
    final phase = page.effectiveLoadPhase;
    final progress = page.loadProgress;
    final attempt = page.loadAttempt;
    final hasDeterminateProgress = phase == ComicPageLoadPhase.downloading &&
        progress != null &&
        progress.isFinite &&
        progress > 0 &&
        progress <= 1.0;
    final percent = hasDeterminateProgress
        ? (progress.clamp(0.0, 1.0) * 100).round()
        : null;
    final statusLabel = switch (phase) {
      ComicPageLoadPhase.idle || ComicPageLoadPhase.queued => '排队加载中…',
      ComicPageLoadPhase.decoding => '解码渲染中…',
      ComicPageLoadPhase.downloading =>
        attempt > 0 ? '重连下载中（第 ${attempt + 1} 次）…' : '下载中…',
      _ => '加载中…',
    };

    return Center(
      child: Container(
        key: ValueKey('comic_page_loading_${page.index}'),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(context.cadence.radiusSheet),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasDeterminateProgress)
              SizedBox(
                width: 46,
                height: 46,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      key: ValueKey('comic_page_progress_${page.index}'),
                      value: progress.clamp(0.0, 1.0),
                      strokeWidth: 2.8,
                      backgroundColor: colorScheme.surfaceContainerHighest,
                    ),
                    Text(
                      '$percent%',
                      style: CadenceTypography.tabular(
                        (theme.textTheme.labelSmall ?? const TextStyle())
                            .copyWith(
                          color: colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  key: ValueKey('comic_page_progress_${page.index}'),
                  strokeWidth: 2.2,
                ),
              ),
            const SizedBox(height: 10),
            Text(
              '第 ${page.index + 1} 页',
              style: CadenceTypography.tabular(
                (theme.textTheme.labelMedium ?? const TextStyle()).copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              statusLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final page = widget.page;
    final adapter = widget.adapter;
    final bubbles = adapter.bubblesForPage(page.index);

    final Widget pageContent;
    final image = adapter.imageForPage?.call(page.index);
    if (image != null) {
      final rawImage = RawImage(image: image, fit: BoxFit.contain);
      pageContent = _animateFirstReady
          ? Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: colorScheme.surfaceContainerLow),
                TweenAnimationBuilder<double>(
                  key: ValueKey(
                    'comic_page_fade_${page.index}_${identityHashCode(image)}',
                  ),
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  builder: (_, opacity, child) =>
                      Opacity(opacity: opacity, child: child),
                  child: rawImage,
                ),
              ],
            )
          : rawImage;
    } else if (page.isLoading) {
      pageContent = _buildLoadingPlaceholder(context);
    } else if (page.isFailed) {
      pageContent = Center(
        child: Container(
          key: ValueKey('comic_page_failed_${page.index}'),
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(context.cadence.radiusSheet),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image_outlined,
                size: 30,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              Text(
                '第 ${page.index + 1} 页加载失败',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                page.effectiveErrorMessage ?? '该页图源暂时受限，可尝试重试或切换线路',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: ValueKey('comic_page_retry_btn_${page.index}'),
                onPressed: () => adapter.retrySinglePage(page.index),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    } else {
      pageContent = _buildDemoOrNetworkArtwork(context);
    }

    if (!widget.fitHeight &&
        (page.isFailed || (adapter.imageForPage == null && page.isLoading))) {
      return SizedBox(
        width: double.infinity,
        height: 220,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: pageContent,
        ),
      );
    }

    return AspectRatio(
      aspectRatio: page.aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxSize = constraints.biggest;
          return GestureDetector(
            key: ValueKey('comic_page_surface_${page.index}'),
            behavior: HitTestBehavior.translucent,
            onLongPressStart: adapter.syncState.isSolo
                ? null
                : (details) =>
                    _emitPinAtLocalPosition(details.localPosition, boxSize),
            onTapUp: !adapter.syncState.isSolo && widget.isPinPlacementActive()
                ? (details) =>
                    _emitPinAtLocalPosition(details.localPosition, boxSize)
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  pageContent,
                  if (bubbles.isNotEmpty) ComicPinBubbleLayer(bubbles: bubbles),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDemoOrNetworkArtwork(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final page = widget.page;
    final adapter = widget.adapter;
    final isDarkPaper = adapter.paperTheme.isDarkSurface(colorScheme);
    final cardBg =
        isDarkPaper ? const Color(0xFF1A1D24) : const Color(0xFFFFFFFF);
    final lineInk =
        isDarkPaper ? const Color(0xFF343B4B) : const Color(0xFFD9DEE8);
    final textInk =
        isDarkPaper ? const Color(0xFFE5E8F0) : const Color(0xFF1C222D);

    final demoPanel = DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        border: Border.all(color: lineInk),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'P.${(page.index + 1).toString().padLeft(2, '0')}',
                  style: CadenceTypography.tabular(
                    (theme.textTheme.labelMedium ?? const TextStyle()).copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    page.panelTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              flex: 5,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: lineInk, width: 1.4),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDarkPaper
                        ? const [Color(0xFF222836), Color(0xFF191D26)]
                        : const [Color(0xFFF3F6FA), Color(0xFFE7EDF6)],
                  ),
                ),
                padding: const EdgeInsets.all(14),
                alignment: Alignment.bottomLeft,
                child: Text(
                  page.panelCaption.isNotEmpty
                      ? page.panelCaption
                      : '第 ${page.index + 1} 页分镜画面',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: textInk,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: lineInk, width: 1.2),
                        color: isDarkPaper
                            ? const Color(0xFF20242E)
                            : const Color(0xFFF8F9FC),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: lineInk, width: 1.2),
                        color: isDarkPaper
                            ? const Color(0xFF1E2430)
                            : const Color(0xFFF1F4F9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final url = page.url;
    if (url.isEmpty ||
        (!url.startsWith('http://') && !url.startsWith('https://'))) {
      return demoPanel;
    }

    return Image(
      image:
          PluginNetworkImage(url, page.headers, transform: page.imageTransform),
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => demoPanel,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return demoPanel;
      },
    );
  }
}
