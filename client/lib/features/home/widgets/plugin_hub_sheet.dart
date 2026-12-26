import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_hub_controller.dart';
import '../../comic/comic_ui_models.dart';
import '../../plugins/plugin_hub_controller.dart';
import '../../plugins/widgets/extension_browse_page.dart';
import '../../plugins/widgets/extension_details_panel.dart';
import '../../plugins/widgets/extension_repos_sheet.dart';
import '../../plugins/widgets/extensions_tab_view.dart';
import '../../plugins/widgets/global_search_page.dart';
import '../../plugins/widgets/guoapp_import_sheet.dart';
import '../../plugins/widgets/language_filter_sheet.dart';
import '../../plugins/widgets/sources_tab_view.dart';
import 'space_cards.dart';

typedef PlayPluginEpisodeCallback = void Function(
  SharedMediaDescriptor descriptor,
  List<PlayLine> lines,
);

/// Soft, dismissible partial-failure degradation bar shared by Home and
/// search views. Never blocks healthy results with a full-page error.
class PartialSearchFailureBanner extends StatelessWidget {
  final int failedCount;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  const PartialSearchFailureBanner({
    super.key,
    required this.failedCount,
    required this.onRetry,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;

    return Container(
      key: const ValueKey('partial_search_failure_banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: tokens.semanticWarning,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              failedCount > 1
                  ? '部分扩展暂不可用（$failedCount 个）'
                  : '部分扩展暂不可用',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            key: const ValueKey('partial_search_retry_btn'),
            onPressed: onRetry,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: const Text('重试'),
          ),
          IconButton(
            key: const ValueKey('partial_search_dismiss_btn'),
            tooltip: '关闭提示',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onDismiss,
            icon: Icon(
              Icons.close_rounded,
              size: 17,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the Mihon-grade Global Search page directly (replacing the cramped
/// legacy modal dialog on desktop & mobile).
Future<void> showPluginHubSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  required PlayPluginEpisodeCallback onPlayEpisode,
  String initialQuery = '',
  ValueChanged<ComicShelfEntry>? onOpenComicDetail,
  OpenPluginVideoCallback? onOpenVideoDetail,
  CadenceGridDensity gridDensity = CadenceGridDensity.comfortable,
}) {
  final rootRoute = ModalRoute.of(context);
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (routeCtx) {
        void handlePlay(SharedMediaDescriptor desc, List<PlayLine> lines) {
          if (routeCtx.mounted) {
            Navigator.of(routeCtx).popUntil(
              (r) => (rootRoute != null && r == rootRoute) || r.isFirst,
            );
          }
          onPlayEpisode(desc, lines);
        }

        return GlobalSearchPage(
          pluginHub: pluginHub,
          initialQuery: initialQuery,
          gridDensity: gridDensity,
          onPlayEpisode: handlePlay,
          onOpenComicDetail: onOpenComicDetail,
          onOpenVideoDetail: onOpenVideoDetail,
          onOpenSourceSearch: (plugin, query) {
            if (!routeCtx.mounted) return;
            Navigator.of(routeCtx).push<void>(
              MaterialPageRoute(
                builder: (_) => ExtensionBrowsePage(
                  plugin: plugin,
                  pluginHub: pluginHub,
                  initialMode: ExtensionBrowseMode.search,
                  initialQuery: query,
                  gridDensity: gridDensity,
                  onPlayEpisode: handlePlay,
                  onOpenComicDetail: onOpenComicDetail,
                  onOpenVideoDetail: onOpenVideoDetail,
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

enum _BrowseWorkspaceTab { sources, extensions }

/// Mihon-grade Extensions & Sources workspace (`图源` | `扩展`):
/// - Top-level two-segment architecture decoupling daily browsing (`图源`) from
///   1,243+ catalog installation & updates (`扩展` with update count badge).
/// - Dedicated header actions for Global Search, Language Filter, Repositories
///   Manager, Check Updates, Local Import, and Add Repository.
/// - Desktop wide (`>= 840×500`): non-blocking Master-Detail split pane with
///   [ExtensionDetailsPanel] on the right and safe keyboard shortcuts
///   (`Ctrl+K` / `/` to search, `Esc` layered dismiss).
/// - Mobile / compact (`< 840` or `< 500` height): single-column flow pushing
///   [ExtensionDetailsPage] and respecting Android 48dp 3-button nav clearance.
/// - Full `< 260×120` warm-up viewport protection.
class PluginHubPanel extends StatefulWidget {
  final PluginHubController pluginHub;
  final ComicHubController? comicHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final ValueChanged<ComicShelfEntry>? onOpenComicDetail;
  final ValueChanged<ComicShelfEntry>? onOpenComicReader;
  final OpenPluginVideoCallback? onOpenVideoDetail;
  final CadenceGridDensity gridDensity;
  final VoidCallback? onClose;
  final String initialQuery;
  final bool isModal;
  final Widget? trailingHeaderAction;

  /// Whether this panel owns cancelling [comicHub] search when
  /// [pluginHub.catalogRevision] changes. Set to `false` when hosted inside
  /// [HomeHubPage], which performs centralized invalidation.
  final bool invalidateComicOnCatalogChange;

  const PluginHubPanel({
    super.key,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.comicHub,
    this.onOpenComicDetail,
    this.onOpenComicReader,
    this.onOpenVideoDetail,
    this.gridDensity = CadenceGridDensity.comfortable,
    this.onClose,
    this.initialQuery = '',
    this.isModal = false,
    this.trailingHeaderAction,
    this.invalidateComicOnCatalogChange = true,
  });

  @override
  State<PluginHubPanel> createState() => _PluginHubPanelState();
}

class _PluginHubPanelState extends State<PluginHubPanel> {
  final TextEditingController _storeFilterCtrl = TextEditingController();
  final FocusNode _storeFilterFocusNode =
      FocusNode(debugLabel: 'extensions_store_filter');

  _BrowseWorkspaceTab _activeTab = _BrowseWorkspaceTab.sources;
  PluginManifest? _selectedDetailPlugin;
  String? _statusNotice;
  bool _statusIsError = false;
  int _lastObservedCatalogRevision = 0;

  @override
  void initState() {
    super.initState();
    _lastObservedCatalogRevision = widget.pluginHub.catalogRevision;
    widget.pluginHub.addListener(_onHubChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyEvent);
  }

  @override
  void didUpdateWidget(covariant PluginHubPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      _lastObservedCatalogRevision = widget.pluginHub.catalogRevision;
      _selectedDetailPlugin = null;
      widget.pluginHub.addListener(_onHubChanged);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyEvent);
    widget.pluginHub.removeListener(_onHubChanged);
    _storeFilterCtrl.dispose();
    _storeFilterFocusNode.dispose();
    super.dispose();
  }

  String? get _selectedDetailKey {
    final selected = _selectedDetailPlugin;
    if (selected == null) return null;
    return PluginHubController.pluginKey(selected.repoUrl, selected.id);
  }

  PluginManifest? _resolveSelectedDetail() {
    final selected = _selectedDetailPlugin;
    if (selected == null) return null;
    final hub = widget.pluginHub;
    final installed = hub.installedManifestFor(selected);
    if (installed != null) {
      return hub.isVisible(installed) ? installed : null;
    }
    for (final candidate in hub.allPlugins) {
      if (candidate.repoUrl == selected.repoUrl &&
          candidate.id == selected.id) {
        return hub.isVisible(candidate) ? candidate : null;
      }
    }
    return null;
  }

  void _onHubChanged() {
    if (!mounted) return;
    final currentRevision = widget.pluginHub.catalogRevision;
    if (currentRevision != _lastObservedCatalogRevision) {
      _lastObservedCatalogRevision = currentRevision;
      if (widget.invalidateComicOnCatalogChange) {
        widget.comicHub?.cancelSearch();
      }
    }
    if (_selectedDetailPlugin != null) {
      final resolved = _resolveSelectedDetail();
      _selectedDetailPlugin = resolved;
    }
    setState(() {});
  }

  bool _isTextInputFocused() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final ctx = focus.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _handleHardwareKeyEvent(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return false;

    final logicalKey = event.logicalKey;
    final kb = HardwareKeyboard.instance;
    final isPrimaryModifier = kb.isControlPressed || kb.isMetaPressed;
    final isAlt = kb.isAltPressed;

    // '/' focuses search when not typing in any text input.
    if (logicalKey == LogicalKeyboardKey.slash &&
        !isPrimaryModifier &&
        !isAlt) {
      if (_isTextInputFocused()) return false;
      _triggerSearchShortcut();
      return true;
    }

    // Ctrl+K / Cmd+K focuses search unless an unrelated text input is focused.
    if (logicalKey == LogicalKeyboardKey.keyK &&
        isPrimaryModifier &&
        !isAlt) {
      if (_isTextInputFocused() && !_storeFilterFocusNode.hasFocus) {
        return false;
      }
      _triggerSearchShortcut();
      return true;
    }

    // Esc layered dismiss: clear filter text -> unfocus filter -> close detail pane.
    if (logicalKey == LogicalKeyboardKey.escape) {
      if (_activeTab == _BrowseWorkspaceTab.extensions &&
          _storeFilterCtrl.text.isNotEmpty) {
        _storeFilterCtrl.clear();
        _storeFilterFocusNode.unfocus();
        setState(() {});
        return true;
      }
      if (_storeFilterFocusNode.hasFocus) {
        _storeFilterFocusNode.unfocus();
        return true;
      }
      if (_selectedDetailPlugin != null) {
        setState(() => _selectedDetailPlugin = null);
        return true;
      }
    }

    return false;
  }

  void _triggerSearchShortcut() {
    if (_activeTab == _BrowseWorkspaceTab.extensions) {
      _storeFilterFocusNode.requestFocus();
    } else {
      unawaited(_openGlobalSearch());
    }
  }

  void _setStatusFeedback({required String message, required bool isError}) {
    if (!mounted) return;
    setState(() {
      _statusNotice = message;
      _statusIsError = isError;
    });
  }

  Future<void> _openGlobalSearch({String? query}) async {
    final initial = query ?? widget.initialQuery;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => GlobalSearchPage(
          pluginHub: widget.pluginHub,
          initialQuery: initial,
          gridDensity: widget.gridDensity,
          onPlayEpisode: widget.onPlayEpisode,
          onOpenComicDetail: widget.onOpenComicDetail,
          onOpenVideoDetail: widget.onOpenVideoDetail,
          onOpenSourceSearch: (plugin, searchQuery) {
            unawaited(
              _openExtensionBrowse(
                plugin,
                navigatorContext: routeCtx,
                initialMode: ExtensionBrowseMode.search,
                initialQuery: searchQuery,
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openLanguageFilter() async {
    await showLanguageFilterSheet(
      context,
      pluginHub: widget.pluginHub,
      mode: _activeTab == _BrowseWorkspaceTab.sources
          ? LanguageFilterMode.sources
          : LanguageFilterMode.extensions,
    );
  }

  Future<void> _openReposManager() async {
    await showExtensionReposSheet(
      context,
      pluginHub: widget.pluginHub,
      onFeedback: _setStatusFeedback,
    );
  }

  Future<void> _openAddSubscriptionDialog() async {
    final result = await showCadenceFormModal<({int count, bool isV2})>(
      context: context,
      builder: (_) => _AddSubscriptionDialog(pluginHub: widget.pluginHub),
    );
    if (result != null && mounted) {
      setState(() {
        _statusIsError = false;
        _statusNotice = result.isV2
            ? '订阅成功，已加载 ${result.count} 个扩展（按需安装）'
            : '订阅成功，已加载 ${result.count} 个扩展';
        if (result.isV2) {
          _activeTab = _BrowseWorkspaceTab.extensions;
        }
      });
    }
  }

  Future<void> _openImportLocalPluginDialog() async {
    final imported = await showCadenceFormModal<PluginManifest>(
      context: context,
      builder: (_) => _ImportLocalPluginDialog(pluginHub: widget.pluginHub),
    );
    if (imported != null && mounted) {
      setState(() {
        _statusIsError = false;
        _statusNotice = widget.pluginHub.isVisible(imported)
            ? (imported.isGuoapp
                ? '已导入小果影视源「${imported.name}」'
                : '已导入本地扩展「${imported.name}」')
            : null;
      });
    }
  }

  Future<void> _handleCheckUpdates() async {
    final PluginUpdateCheckResult result;
    try {
      result = await widget.pluginHub.checkForUpdates();
    } on Exception catch (error) {
      _showUpdateError(error);
      return;
    } on StateError catch (error) {
      _showUpdateError(error);
      return;
    }
    if (!mounted) return;
    if (result.hasUpdates) {
      await _openUpdatesDialog();
      return;
    }
    if (result.hasFailures) {
      setState(() {
        _statusIsError = false;
        _statusNotice = '部分订阅检查失败，请稍后重试';
      });
      return;
    }
    setState(() {
      _statusIsError = false;
      _statusNotice = '已是最新';
    });
  }

  void _showUpdateError(Object error) {
    if (!mounted) return;
    setState(() {
      _statusIsError = true;
      _statusNotice = PluginHubController.formatPluginError(error);
    });
  }

  Future<void> _openUpdatesDialog() async {
    final appliedCount = await showCadenceFormModal<int>(
      context: context,
      builder: (_) => _PluginUpdatesDialog(pluginHub: widget.pluginHub),
    );
    if (appliedCount != null && mounted) {
      setState(() {
        _statusIsError = false;
        _statusNotice = appliedCount > 0 ? '已更新 $appliedCount 个扩展' : '已是最新';
      });
    }
  }

  Future<void> _resetCorruptedStorage({required bool repositories}) async {
    try {
      if (repositories) {
        await widget.pluginHub.resetCorruptedReposStorage();
      } else {
        await widget.pluginHub.resetCorruptedLocalPluginsStorage();
      }
      if (mounted) {
        setState(() {
          _statusIsError = false;
          _statusNotice = repositories
              ? '已撤销旧订阅，现在可以重新添加仓库'
              : '已重置损坏的本地扩展清单，现在可以重新导入';
        });
      }
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _openExtensionBrowse(
    PluginManifest plugin, {
    BuildContext? navigatorContext,
    ExtensionBrowseMode? initialMode,
    String initialQuery = '',
  }) async {
    final hub = widget.pluginHub;
    if (!hub.isPluginInstalled(plugin) ||
        !hub.isPluginEnabled(plugin) ||
        !hub.isVisible(plugin)) {
      return;
    }
    final navCtx = navigatorContext ?? context;
    if (!navCtx.mounted) return;
    await Navigator.of(navCtx).push<void>(
      MaterialPageRoute(
        builder: (_) => ExtensionBrowsePage(
          plugin: plugin,
          pluginHub: hub,
          initialMode: initialMode,
          initialQuery: initialQuery,
          onPlayEpisode: widget.onPlayEpisode,
          onOpenComicDetail: widget.onOpenComicDetail,
          onOpenVideoDetail: widget.onOpenVideoDetail,
          gridDensity: widget.gridDensity,
        ),
      ),
    );
  }

  Future<void> _openExtensionDetails(
    PluginManifest plugin, {
    required bool useMasterDetail,
  }) async {
    if (!widget.pluginHub.isVisible(plugin)) return;
    if (useMasterDetail) {
      setState(() => _selectedDetailPlugin = plugin);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ExtensionDetailsPage(
          plugin: plugin,
          pluginHub: widget.pluginHub,
          onBrowsePopular: (p) => unawaited(
            _openExtensionBrowse(
              p,
              initialMode: ExtensionBrowseMode.popular,
            ),
          ),
          onBrowseLatest: (p) => unawaited(
            _openExtensionBrowse(
              p,
              initialMode: ExtensionBrowseMode.latest,
            ),
          ),
          onBrowseSearch: (p) => unawaited(
            _openExtensionBrowse(
              p,
              initialMode: ExtensionBrowseMode.search,
            ),
          ),
          onStatusFeedback: _setStatusFeedback,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isCompactLandscape = size.width >= 600 && size.height < 500;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }

        final useMasterDetail =
            constraints.maxWidth >= 840 && constraints.maxHeight >= 500;
        final resolvedDetail =
            useMasterDetail ? _resolveSelectedDetail() : null;
        final showSidePane = useMasterDetail && resolvedDetail != null;
        final sidePaneWidth = constraints.maxWidth >= 1060 ? 400.0 : 360.0;
        final leftWidth = showSidePane
            ? math.max(320.0, constraints.maxWidth - sidePaneWidth - 1.0)
            : constraints.maxWidth;

        final basePad = widget.isModal
            ? 16.0
            : (leftWidth >= 900 ? 28.0 : (leftWidth < 360 ? 12.0 : 18.0));
        final sidePad = showSidePane
            ? basePad
            : math.max(basePad, (leftWidth - 1240.0) / 2);
        final topPad = widget.isModal
            ? 14.0
            : (isCompactLandscape ? 10.0 : 18.0);

        final leftWorkspace = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(sidePad, topPad, sidePad, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeader(
                    context,
                    availableWidth: leftWidth - sidePad * 2,
                    isCompactLandscape: isCompactLandscape,
                  ),
                  ..._buildNoticeBanners(context),
                ],
              ),
            ),
            Expanded(
              child: _activeTab == _BrowseWorkspaceTab.sources
                  ? SourcesTabView(
                      pluginHub: widget.pluginHub,
                      sidePad: sidePad,
                      selectedDetailKey:
                          showSidePane ? _selectedDetailKey : null,
                      onBrowsePopular: (plugin) => unawaited(
                        _openExtensionBrowse(
                          plugin,
                          initialMode: ExtensionBrowseMode.popular,
                        ),
                      ),
                      onBrowseLatest: (plugin) => unawaited(
                        _openExtensionBrowse(
                          plugin,
                          initialMode: ExtensionBrowseMode.latest,
                        ),
                      ),
                      onBrowseSearch: (plugin) => unawaited(
                        _openExtensionBrowse(
                          plugin,
                          initialMode: ExtensionBrowseMode.search,
                        ),
                      ),
                      onOpenDetails: (plugin) => unawaited(
                        _openExtensionDetails(
                          plugin,
                          useMasterDetail: useMasterDetail,
                        ),
                      ),
                      onOpenLanguageFilter: () =>
                          unawaited(_openLanguageFilter()),
                      onOpenExtensionsTab: () => setState(
                        () => _activeTab = _BrowseWorkspaceTab.extensions,
                      ),
                      onClearCacheFeedback: _setStatusFeedback,
                    )
                  : ExtensionsTabView(
                      pluginHub: widget.pluginHub,
                      sidePad: sidePad,
                      filterController: _storeFilterCtrl,
                      filterFocusNode: _storeFilterFocusNode,
                      selectedDetailKey:
                          showSidePane ? _selectedDetailKey : null,
                      onSelectExtension: (plugin) => unawaited(
                        _openExtensionDetails(
                          plugin,
                          useMasterDetail: useMasterDetail,
                        ),
                      ),
                      onBrowseExtension: (plugin) => unawaited(
                        _openExtensionBrowse(
                          plugin,
                          initialMode: plugin.supportsPopular
                              ? ExtensionBrowseMode.popular
                              : (plugin.supportsLatest
                                  ? ExtensionBrowseMode.latest
                                  : ExtensionBrowseMode.search),
                        ),
                      ),
                      onOpenLanguageFilter: () =>
                          unawaited(_openLanguageFilter()),
                      onOpenRepos: () => unawaited(_openReposManager()),
                      onOpenAddSubscription: () =>
                          unawaited(_openAddSubscriptionDialog()),
                      onStatusFeedback: _setStatusFeedback,
                    ),
            ),
          ],
        );

        if (!showSidePane) {
          return SizedBox.expand(
            key: const ValueKey('plugin_hub_panel'),
            child: leftWorkspace,
          );
        }

        return Row(
          key: const ValueKey('plugin_hub_panel'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: leftWorkspace),
            const VerticalDivider(width: 1, thickness: 1),
            SizedBox(
              key: const ValueKey('plugin_master_detail_pane'),
              width: sidePaneWidth,
              child: ExtensionDetailsPanel(
                plugin: resolvedDetail,
                pluginHub: widget.pluginHub,
                isSidePane: true,
                onClose: () => setState(() => _selectedDetailPlugin = null),
                onBrowsePopular: (p) => unawaited(
                  _openExtensionBrowse(
                    p,
                    initialMode: ExtensionBrowseMode.popular,
                  ),
                ),
                onBrowseLatest: (p) => unawaited(
                  _openExtensionBrowse(
                    p,
                    initialMode: ExtensionBrowseMode.latest,
                  ),
                ),
                onBrowseSearch: (p) => unawaited(
                  _openExtensionBrowse(
                    p,
                    initialMode: ExtensionBrowseMode.search,
                  ),
                ),
                onStatusFeedback: _setStatusFeedback,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSegmentToggle(
    BuildContext context, {
    required bool compact,
    required int updateCount,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return SegmentedButton<_BrowseWorkspaceTab>(
      key: const ValueKey('plugin_hub_section_segmented'),
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
      ),
      segments: [
        ButtonSegment<_BrowseWorkspaceTab>(
          value: _BrowseWorkspaceTab.sources,
          icon: compact ? null : const Icon(Icons.explore_outlined, size: 17),
          label: const Text(
            '图源',
            key: ValueKey('plugin_tab_sources'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ButtonSegment<_BrowseWorkspaceTab>(
          value: _BrowseWorkspaceTab.extensions,
          icon: compact ? null : const Icon(Icons.extension_outlined, size: 17),
          label: Row(
            key: const ValueKey('plugin_tab_extensions'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '扩展',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (updateCount > 0) ...[
                const SizedBox(width: 6),
                Container(
                  key: const ValueKey('plugin_tab_extensions_badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$updateCount',
                    style: CadenceTypography.tabular(
                      (Theme.of(context).textTheme.labelSmall ??
                              const TextStyle())
                          .copyWith(
                        color: colorScheme.onTertiary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
      selected: {_activeTab},
      onSelectionChanged: (sel) {
        final next = sel.first;
        if (next != _activeTab) {
          setState(() => _activeTab = next);
        }
      },
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required double availableWidth,
    required bool isCompactLandscape,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final updateCount = widget.pluginHub.pendingUpdateCount;
    final checking = widget.pluginHub.isCheckingUpdates;
    final corruptedRepos = widget.pluginHub.hasCorruptedReposStorage;

    final singleRowWide = availableWidth >= 720;
    final showTextOnWide = availableWidth >= 980;
    final compactSegment = availableWidth < 360;
    final iconConstraints = availableWidth < 360
        ? const BoxConstraints(minWidth: 40, minHeight: 44)
        : const BoxConstraints(minWidth: 44, minHeight: 44);

    final globalSearchBtn = showTextOnWide
        ? FilledButton.tonalIcon(
            key: const ValueKey('plugin_open_global_search_btn'),
            onPressed: () => unawaited(_openGlobalSearch()),
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 42),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            icon: const Icon(Icons.travel_explore_rounded, size: 18),
            label: const Text('全局搜索'),
          )
        : IconButton(
            key: const ValueKey('plugin_open_global_search_btn'),
            tooltip: '全局搜索（Ctrl+K 或 /）',
            constraints: iconConstraints,
            onPressed: () => unawaited(_openGlobalSearch()),
            icon: const Icon(Icons.travel_explore_rounded, size: 21),
          );

    final langFilterBtn = IconButton(
      key: const ValueKey('plugin_open_lang_filter_btn'),
      tooltip: '语言筛选',
      constraints: iconConstraints,
      onPressed: () => unawaited(_openLanguageFilter()),
      icon: const Icon(Icons.translate_rounded, size: 20),
    );

    final reposBtn = IconButton(
      key: const ValueKey('plugin_open_repos_btn'),
      tooltip: '仓库管理',
      constraints: iconConstraints,
      onPressed: () => unawaited(_openReposManager()),
      icon: const Icon(Icons.source_outlined, size: 20),
    );

    final checkUpdatesIcon = checking
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Badge(
            key: updateCount > 0
                ? const ValueKey('plugin_updates_badge')
                : null,
            isLabelVisible: updateCount > 0,
            backgroundColor: colorScheme.tertiary,
            textColor: colorScheme.onTertiary,
            label: Text('$updateCount'),
            child: const Icon(Icons.update_rounded, size: 20),
          );

    final checkUpdatesBtn = IconButton(
      key: const ValueKey('plugin_check_updates_btn'),
      tooltip: updateCount > 0 ? '有 $updateCount 个可用更新' : '检查更新',
      constraints: iconConstraints,
      onPressed: checking || corruptedRepos ? null : _handleCheckUpdates,
      icon: checkUpdatesIcon,
    );

    final importLocalBtn = showTextOnWide || !singleRowWide
        ? OutlinedButton.icon(
            key: const ValueKey('plugin_open_local_import_btn'),
            onPressed: _openImportLocalPluginDialog,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.code_rounded, size: 17),
            label: const Text('导入本地'),
          )
        : IconButton(
            key: const ValueKey('plugin_open_local_import_btn'),
            tooltip: '导入本地扩展',
            constraints: iconConstraints,
            onPressed: _openImportLocalPluginDialog,
            icon: const Icon(Icons.code_rounded, size: 20),
          );

    final addSubBtn = FilledButton.tonalIcon(
      key: const ValueKey('plugin_open_subscribe_btn'),
      onPressed: corruptedRepos ? null : _openAddSubscriptionDialog,
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.add_rounded, size: 18),
      label: const Text('添加仓库'),
    );

    if (singleRowWide) {
      return Row(
        children: [
          Text(
            widget.isModal ? '图源与扩展' : '扩展',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(width: 14),
          _buildSegmentToggle(
            context,
            compact: false,
            updateCount: updateCount,
          ),
          const Spacer(),
          globalSearchBtn,
          const SizedBox(width: 4),
          langFilterBtn,
          reposBtn,
          checkUpdatesBtn,
          const SizedBox(width: 4),
          importLocalBtn,
          const SizedBox(width: 6),
          addSubBtn,
          if (widget.trailingHeaderAction != null) ...[
            const SizedBox(width: 4),
            widget.trailingHeaderAction!,
          ],
          if (widget.onClose != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: '关闭',
              constraints: iconConstraints,
              onPressed: widget.onClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.isModal ? '图源与扩展' : '扩展',
                style: theme.textTheme.headlineSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            globalSearchBtn,
            langFilterBtn,
            reposBtn,
            checkUpdatesBtn,
            if (widget.trailingHeaderAction != null)
              widget.trailingHeaderAction!,
            if (widget.onClose != null)
              IconButton(
                tooltip: '关闭',
                constraints: iconConstraints,
                onPressed: widget.onClose,
                icon: const Icon(Icons.close_rounded),
              ),
          ],
        ),
        SizedBox(height: isCompactLandscape ? 6 : 8),
        if (isCompactLandscape)
          Row(
            children: [
              _buildSegmentToggle(
                context,
                compact: compactSegment,
                updateCount: updateCount,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        addSubBtn,
                        const SizedBox(width: 8),
                        importLocalBtn,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          )
        else ...[
          SizedBox(
            width: double.infinity,
            child: _buildSegmentToggle(
              context,
              compact: compactSegment,
              updateCount: updateCount,
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                addSubBtn,
                const SizedBox(width: 8),
                importLocalBtn,
              ],
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildNoticeBanners(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final widgets = <Widget>[];

    if (!widget.pluginHub.hasCorruptedReposStorage &&
        widget.pluginHub.reposStorageError != null) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        Text(
          widget.pluginHub.reposStorageError!,
          style: TextStyle(color: colorScheme.error),
        ),
      );
    }

    if (_statusNotice != null) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        Container(
          key: ValueKey(
            _statusIsError
                ? 'plugin_repo_error_banner'
                : 'plugin_repo_success_banner',
          ),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: BoxDecoration(
            color: _statusIsError
                ? colorScheme.errorContainer
                : colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                _statusIsError
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_outline_rounded,
                size: 16,
                color: _statusIsError
                    ? colorScheme.onErrorContainer
                    : colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _statusNotice!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _statusIsError
                        ? colorScheme.onErrorContainer
                        : colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭提示',
                constraints: const BoxConstraints(
                  minWidth: 44,
                  minHeight: 44,
                ),
                onPressed: () => setState(() => _statusNotice = null),
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: _statusIsError
                      ? colorScheme.onErrorContainer
                      : colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      );
    }

    for (final repositories in [
      if (widget.pluginHub.hasCorruptedReposStorage) true,
      if (widget.pluginHub.hasCorruptedLocalPluginsStorage) false,
    ]) {
      widgets.add(const SizedBox(height: 10));
      widgets.add(
        Container(
          key: ValueKey(
            repositories
                ? 'plugin_corrupted_repos_banner'
                : 'plugin_corrupted_storage_banner',
          ),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          decoration: BoxDecoration(
            color: colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  repositories
                      ? '订阅清单已损坏，已暂停仓库授权。重置将撤销所有旧订阅。'
                      : widget.pluginHub.localPluginsStorageError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey(
                  repositories
                      ? 'plugin_reset_corrupted_repos_btn'
                      : 'plugin_reset_corrupted_storage_btn',
                ),
                onPressed: () => _resetCorruptedStorage(
                  repositories: repositories,
                ),
                child: Text(
                  '重置清单',
                  style: TextStyle(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return widgets;
  }
}

/// Focused progressive-disclosure dialog for adding an HTTPS repository.
class _AddSubscriptionDialog extends StatefulWidget {
  final PluginHubController pluginHub;

  const _AddSubscriptionDialog({required this.pluginHub});

  @override
  State<_AddSubscriptionDialog> createState() => _AddSubscriptionDialogState();
}

class _AddSubscriptionDialogState extends State<_AddSubscriptionDialog> {
  final _urlCtrl = TextEditingController();
  bool _subscribing = false;
  String? _error;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _subscribing = true;
      _error = null;
    });
    try {
      final manifests =
          await widget.pluginHub.subscribeRepository(_urlCtrl.text);
      if (!mounted) return;
      final visibleCount = manifests.where(widget.pluginHub.isVisible).length;
      final isV2 = manifests.any((m) => m.schemaVersion == 2);
      Navigator.of(context).pop((count: visibleCount, isV2: isV2));
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWide = isCadenceDialogViewport(context);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('添加扩展仓库', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          key: const ValueKey('plugin_repo_url_input'),
          controller: _urlCtrl,
          autofocus: true,
          onSubmitted: (_) => _subscribing ? null : _submit(),
          decoration: const InputDecoration(
            labelText: '仓库地址',
            hintText: 'https://example.com/plugins/index.v2.json',
            helperText: '支持 Cadence Spec v1/v2 与小果 (guoapp) HTTPS 索引',
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('plugin_repo_error_banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        if (!isWide) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed:
                      _subscribing ? null : () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('plugin_repo_subscribe_btn'),
                  onPressed: _subscribing ? null : _submit,
                  child: _subscribing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('添加'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('添加扩展仓库'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: _subscribing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('plugin_repo_subscribe_btn'),
          onPressed: _subscribing ? null : _submit,
          child: _subscribing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('添加'),
        ),
      ],
    );
  }
}

enum _LocalImportTab { cadence, guoapp }

bool _supportsGuoappLocalZipPath() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

/// Progressive-disclosure dialog for importing a local JS plugin script or a
/// `guoapp` video source module with syntax/export validation and restrained
/// security preview.
class _ImportLocalPluginDialog extends StatefulWidget {
  final PluginHubController pluginHub;

  const _ImportLocalPluginDialog({required this.pluginHub});

  @override
  State<_ImportLocalPluginDialog> createState() =>
      _ImportLocalPluginDialogState();
}

class _ImportLocalPluginDialogState extends State<_ImportLocalPluginDialog> {
  final _nameCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  _LocalImportTab _tab = _LocalImportTab.cadence;
  bool _importing = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _idCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final manifest = await widget.pluginHub.importLocalPlugin(
        name: _nameCtrl.text,
        id: _idCtrl.text,
        code: _codeCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(manifest);
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mqSize = MediaQuery.sizeOf(context);
    if (mqSize.width < 260 || mqSize.height < 120) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWide = isCadenceDialogViewport(context);
    final enableLocalPath = _supportsGuoappLocalZipPath();

    final modeSwitcher = SizedBox(
      width: double.infinity,
      child: SegmentedButton<_LocalImportTab>(
        key: const ValueKey('local_import_mode_segmented'),
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment<_LocalImportTab>(
            value: _LocalImportTab.cadence,
            label: Text(
              'Cadence 脚本',
              key: ValueKey('local_import_tab_cadence'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ButtonSegment<_LocalImportTab>(
            value: _LocalImportTab.guoapp,
            label: Text(
              '小果影视源',
              key: ValueKey('local_import_tab_guoapp'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        selected: {_tab},
        onSelectionChanged: _importing
            ? null
            : (selected) {
                final next = selected.first;
                if (next != _tab) {
                  setState(() {
                    _tab = next;
                    _error = null;
                  });
                }
              },
      ),
    );

    final cadenceBody = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('local_plugin_name_input'),
          controller: _nameCtrl,
          decoration: const InputDecoration(
            labelText: '扩展名称',
            hintText: '例如：我的影视 / 漫画扩展',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('local_plugin_id_input'),
          controller: _idCtrl,
          decoration: const InputDecoration(
            labelText: '扩展标识',
            hintText: '例如：my_source_01',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('local_plugin_code_input'),
          controller: _codeCtrl,
          minLines: 4,
          maxLines: 7,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface,
            fontFamily: 'monospace',
          ),
          decoration: const InputDecoration(
            labelText: '脚本代码',
            hintText: '粘贴包含 search / getDetail / getPlayUrl 或 getChapterPages 的脚本代码…',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          key: const ValueKey('local_plugin_safety_hint'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '本地脚本仅在本机沙箱运行，请仅导入信任来源的代码',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('local_plugin_error_banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        if (!isWide) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed:
                      _importing ? null : () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('local_plugin_import_submit_btn'),
                  onPressed: _importing ? null : _submit,
                  child: _importing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('导入'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    final guoappBody = ListenableBuilder(
      listenable: widget.pluginHub,
      builder: (context, _) => GuoappImportPanel(
        showNsfw: widget.pluginHub.showNsfw,
        enableLocalPathMode: enableLocalPath,
        onPrepareZipUrl: widget.pluginHub.prepareGuoappZipFromUrl,
        onPreparePaste: widget.pluginHub.prepareGuoappFromText,
        onPrepareLocalPath: enableLocalPath
            ? widget.pluginHub.prepareGuoappZipFromFile
            : null,
        onCommitImport: widget.pluginHub.importLocalGuoappModule,
        onImported: (manifest) {
          if (mounted) Navigator.of(context).pop(manifest);
        },
        onCancel: () {
          if (mounted) Navigator.of(context).pop();
        },
      ),
    );

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('导入本地扩展', style: theme.textTheme.titleLarge),
          const SizedBox(height: 14),
        ],
        modeSwitcher,
        const SizedBox(height: 14),
        if (_tab == _LocalImportTab.cadence) cadenceBody else guoappBody,
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('导入本地扩展'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(child: body),
      ),
      actions: _tab == _LocalImportTab.cadence
          ? [
              TextButton(
                onPressed:
                    _importing ? null : () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('local_plugin_import_submit_btn'),
                onPressed: _importing ? null : _submit,
                child: _importing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('导入'),
              ),
            ]
          : null,
    );
  }
}

/// Restrained update overview & apply dialog triggered from the header check.
class _PluginUpdatesDialog extends StatefulWidget {
  final PluginHubController pluginHub;

  const _PluginUpdatesDialog({required this.pluginHub});

  @override
  State<_PluginUpdatesDialog> createState() => _PluginUpdatesDialogState();
}

class _PluginUpdatesDialogState extends State<_PluginUpdatesDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _runUpdateAction({required bool apply}) async {
    setState(() => _busy = true);
    try {
      if (apply) {
        final count = await widget.pluginHub.applyAvailableUpdates();
        if (mounted) Navigator.of(context).pop(count);
      } else {
        final result = await widget.pluginHub.checkForUpdates();
        _error = result.hasFailures ? '部分订阅检查失败，请稍后重试' : null;
      }
    } on Exception catch (error) {
      _error = PluginHubController.formatPluginError(error);
    } on StateError catch (error) {
      _error = PluginHubController.formatPluginError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final updates = widget.pluginHub.availableUpdates;
    final isWide = isCadenceDialogViewport(context);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('扩展更新', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        if (updates.isEmpty && _error == null)
          Text('所有扩展均为最新版本', style: theme.textTheme.bodyMedium)
        else if (updates.isNotEmpty)
          Material(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < updates.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    dense: true,
                    title: Text(updates[i].latest.name),
                    subtitle: Text(
                      updates[i].isNewPlugin
                          ? '新增扩展 · v${updates[i].latest.version}'
                          : 'v${updates[i].current!.version} → v${updates[i].latest.version}',
                      style: CadenceTypography.tabular(
                        theme.textTheme.bodySmall ?? const TextStyle(),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        TextButton(
          onPressed: _busy ? null : () => _runUpdateAction(apply: false),
          child: const Text('重新检查'),
        ),
        if (!isWide) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: const Text('稍后'),
                ),
              ),
              if (updates.isNotEmpty) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('plugin_apply_updates_btn'),
                    onPressed:
                        _busy ? null : () => _runUpdateAction(apply: true),
                    child: const Text('全部更新'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('扩展更新'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        if (updates.isNotEmpty)
          FilledButton(
            key: const ValueKey('plugin_apply_updates_btn'),
            onPressed: _busy ? null : () => _runUpdateAction(apply: true),
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('全部更新'),
          ),
      ],
    );
  }
}
