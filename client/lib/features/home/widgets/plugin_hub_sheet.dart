import 'dart:async';
import 'dart:math' as math;

import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_hub_controller.dart';
import '../../comic/comic_ui_models.dart';
import '../../comic/widgets/comic_cover_art.dart';
import '../../plugins/plugin_hub_controller.dart';
import '../../plugins/widgets/extension_browse_page.dart';
import '../../plugins/widgets/extension_store_widgets.dart';
import 'space_cards.dart';

typedef PlayPluginEpisodeCallback = void Function(
  SharedMediaDescriptor descriptor,
  List<PlayLine> lines,
);

/// Soft, dismissible partial-failure degradation bar shared by Home and Sources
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

/// Opens the Source & Plugin Hub in a clean centered Material 3 dialog on
/// desktop or rounded modal bottom sheet on mobile.
Future<void> showPluginHubSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  required PlayPluginEpisodeCallback onPlayEpisode,
  String initialQuery = '',
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width >= 760 && size.height >= 500) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return Dialog(
          insetPadding: const EdgeInsets.all(28),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820, maxHeight: 700),
            child: PluginHubPanel(
              pluginHub: pluginHub,
              initialQuery: initialQuery,
              isModal: true,
              onClose: () => Navigator.of(dialogCtx).pop(),
              onPlayEpisode: (desc, lines) {
                Navigator.of(dialogCtx).pop();
                onPlayEpisode(desc, lines);
              },
            ),
          ),
        );
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      final extraBottom = cadenceExtraBottomClearance(sheetCtx);
      return SizedBox(
        height: MediaQuery.sizeOf(sheetCtx).height * 0.88,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: extraBottom),
            child: PluginHubPanel(
              pluginHub: pluginHub,
              initialQuery: initialQuery,
              isModal: true,
              onClose: () => Navigator.of(sheetCtx).pop(),
              onPlayEpisode: (desc, lines) {
                Navigator.of(sheetCtx).pop();
                onPlayEpisode(desc, lines);
              },
            ),
          ),
        ),
      );
    },
  );
}

/// Refined Extensions & Multi-Media Search Hub panel (Mihon Browse / Extensions):
/// - Restrained header with Check Updates (+ subtle badge), Import Local, and Add Subscription
/// - Native Material 3 Switch toggle per installed extension (video / comic / future media)
/// - Progressive-disclosure dialogs for subscription and local JS extension import
/// - Cross-media search across enabled video & comic extensions with soft partial-failure bar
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
  /// [HomeHubPage], which performs a single centralized invalidation so an
  /// inactive panel cannot cancel another view's refreshed comic search.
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

enum _PluginHubSection { installed, store, search }

class _PluginHubPanelState extends State<PluginHubPanel> {
  final _searchCtrl = TextEditingController();
  final _storeFilterCtrl = TextEditingController();

  late _PluginHubSection _activeSection;
  ExtensionMediaFilter _typeFilter = ExtensionMediaFilter.all;
  ExtensionMediaFilter _storeMediaFilter = ExtensionMediaFilter.all;
  ExtensionLangFilter _storeLangFilter = ExtensionLangFilter.all;

  /// Null means searching across all enabled plugins.
  PluginManifest? _selectedPlugin;
  String? _statusNotice;
  bool _statusIsError = false;

  bool _searching = false;
  bool _hasRunSearch = false;
  String? _searchError;
  bool _videoAllFailed = false;
  int _videoFailedCount = 0;
  int _lastVideoSearchedCount = 0;
  List<PluginSearchHit> _hits = const [];
  List<PluginHubSearchFailure> _partialFailures = const [];
  bool _partialBannerDismissed = false;
  int _searchGeneration = 0;
  int _detailGeneration = 0;
  int _lastObservedCatalogRevision = 0;

  PluginSearchHit? _activeHit;
  MediaDetail? _activeDetail;
  bool _loadingDetail = false;
  String? _detailError;
  int _selectedLineIndex = 0;

  @override
  void initState() {
    super.initState();
    _lastObservedCatalogRevision = widget.pluginHub.catalogRevision;
    _activeSection = widget.isModal || widget.initialQuery.trim().isNotEmpty
        ? _PluginHubSection.search
        : _PluginHubSection.installed;
    _searchCtrl.text = widget.initialQuery;
    widget.pluginHub.addListener(_onHubChanged);
    if (_activeSection == _PluginHubSection.search) {
      _hasRunSearch = true;
      _runSearch(widget.initialQuery);
    }
  }

  void _invalidateSearchForCatalogChange() {
    _searchGeneration++;
    _detailGeneration++;
    _searching = false;
    _loadingDetail = false;
    _searchError = null;
    _videoAllFailed = false;
    _videoFailedCount = 0;
    _lastVideoSearchedCount = 0;
    _hits = const [];
    _partialFailures = const [];
    _partialBannerDismissed = false;
    _activeHit = null;
    _activeDetail = null;
    _detailError = null;
    if (widget.invalidateComicOnCatalogChange) {
      widget.comicHub?.cancelSearch();
    }
    final selected = _selectedPlugin;
    if (selected != null) {
      final stillEnabled = widget.pluginHub.enabledVideoPlugins.any(
        (p) => p.id == selected.id && p.repoUrl == selected.repoUrl,
      );
      if (!stillEnabled) {
        _selectedPlugin = null;
      }
    }
    if (_activeSection == _PluginHubSection.search) {
      _hasRunSearch = true;
      unawaited(_runSearch(_searchCtrl.text));
    } else {
      _hasRunSearch = false;
    }
  }

  void _onHubChanged() {
    if (!mounted) return;
    final currentRevision = widget.pluginHub.catalogRevision;
    if (currentRevision != _lastObservedCatalogRevision) {
      _lastObservedCatalogRevision = currentRevision;
      _invalidateSearchForCatalogChange();
    } else {
      final selected = _selectedPlugin;
      if (selected != null) {
        final stillEnabled = widget.pluginHub.enabledVideoPlugins.any(
          (p) => p.id == selected.id && p.repoUrl == selected.repoUrl,
        );
        if (!stillEnabled) {
          _selectedPlugin = null;
        }
      }
    }
    setState(() {});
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
          _activeSection = _PluginHubSection.store;
        }
      });
    }
  }

  Future<void> _installPlugin(PluginManifest plugin) async {
    try {
      final installed = await widget.pluginHub.installPlugin(plugin);
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusNotice = widget.pluginHub.isVisible(installed)
            ? '已安装扩展「${installed.name}」'
            : null;
      });
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _updateSinglePlugin(PluginManifest plugin) async {
    try {
      final updated = await widget.pluginHub.updatePlugin(plugin);
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusNotice = widget.pluginHub.isVisible(updated)
            ? '已更新「${updated.name}」至 v${updated.version}'
            : null;
      });
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _confirmUninstallPlugin(PluginManifest plugin) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('卸载扩展'),
        content: Text('确认卸载「${plugin.name}」？卸载后将立即移除本地脚本缓存并撤销该扩展授权。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('plugin_uninstall_confirm_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('确认卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.pluginHub.uninstallPlugin(plugin);
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusNotice = widget.pluginHub.isVisible(plugin)
            ? '已卸载扩展「${plugin.name}」'
            : null;
      });
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _openExtensionBrowse(PluginManifest plugin) async {
    if (!widget.pluginHub.isPluginInstalled(plugin) ||
        !widget.pluginHub.isPluginEnabled(plugin)) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExtensionBrowsePage(
          plugin: plugin,
          pluginHub: widget.pluginHub,
          onPlayEpisode: widget.onPlayEpisode,
          onOpenComicDetail: widget.onOpenComicDetail,
          onOpenVideoDetail: widget.onOpenVideoDetail,
          gridDensity: widget.gridDensity,
        ),
      ),
    );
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
            ? '已导入本地扩展「${imported.name}」'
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

  Future<void> _togglePlugin(PluginManifest plugin, bool enabled) async {
    try {
      await widget.pluginHub.setPluginEnabled(plugin, enabled);
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
      return;
    }
    if (!mounted) return;
    if (!enabled &&
        _selectedPlugin != null &&
        _selectedPlugin!.id == plugin.id &&
        _selectedPlugin!.repoUrl == plugin.repoUrl) {
      _selectedPlugin = null;
    }
    if (!enabled &&
        _activeHit != null &&
        _activeHit!.plugin.id == plugin.id &&
        _activeHit!.plugin.repoUrl == plugin.repoUrl) {
      _activeHit = null;
      _activeDetail = null;
      _detailError = null;
    }
  }

  Future<void> _removeRepo(String repoUrl) async {
    try {
      await widget.pluginHub.removeRepository(repoUrl);
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _removeLocalPlugin(String pluginId) async {
    try {
      await widget.pluginHub.removeLocalPlugin(pluginId);
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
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

  Future<void> _refreshRepo(String repoUrl) async {
    setState(() {
      _statusNotice = null;
    });
    try {
      final manifests = await widget.pluginHub.subscribeRepository(repoUrl);
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusNotice = '已更新订阅（${manifests.length} 个扩展）';
      });
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    }
  }

  Future<void> _runSearch(String query) async {
    final generation = ++_searchGeneration;
    _detailGeneration++;
    final targetPlugin = _selectedPlugin;
    setState(() {
      _searching = true;
      _hits = const [];
      _searchError = null;
      _videoAllFailed = false;
      _videoFailedCount = 0;
      _lastVideoSearchedCount = 0;
      _partialFailures = const [];
      _partialBannerDismissed = false;
      _activeHit = null;
      _activeDetail = null;
      _detailError = null;
      _loadingDetail = false;
    });
    if (targetPlugin == null && widget.comicHub != null) {
      if (query.trim().isNotEmpty) {
        unawaited(widget.comicHub!.search(query));
      } else {
        widget.comicHub!.cancelSearch();
      }
    }
    try {
      final result = await widget.pluginHub.searchEnabled(
        query,
        onlyPlugin: targetPlugin,
      );
      if (!mounted || generation != _searchGeneration) return;
      _lastVideoSearchedCount = result.searchedSourceCount;
      if (result.allFailed) {
        setState(() {
          _hits = const [];
          _videoAllFailed = true;
          _videoFailedCount = result.failures.length;
          _partialFailures = const [];
          _searchError = result.failures.first.message;
        });
      } else {
        final scopedHits = targetPlugin == null
            ? result.hits
            : result.hits
                .where(
                  (hit) =>
                      hit.plugin.id == targetPlugin.id &&
                      hit.plugin.repoUrl == targetPlugin.repoUrl,
                )
                .toList(growable: false);
        setState(() {
          _hits = scopedHits;
          _videoAllFailed = false;
          _videoFailedCount = 0;
          _partialFailures =
              result.hasPartialFailure ? result.failures : const [];
          _searchError = null;
        });
      }
    } on PluginHubException catch (e) {
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _hits = const [];
          _videoAllFailed = true;
          _videoFailedCount = 1;
          _searchError = e.message;
        });
      }
    } catch (e) {
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _hits = const [];
          _videoAllFailed = true;
          _videoFailedCount = 1;
          _searchError = PluginHubController.formatPluginError(e);
        });
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _openHitDetail(PluginSearchHit hit) async {
    final targetPlugin = _selectedPlugin;
    if (targetPlugin != null &&
        (hit.plugin.id != targetPlugin.id ||
            hit.plugin.repoUrl != targetPlugin.repoUrl)) {
      return;
    }
    if (!widget.pluginHub.isPluginEnabled(hit.plugin)) {
      return;
    }
    final searchGen = _searchGeneration;
    final detailGen = ++_detailGeneration;
    setState(() {
      _activeHit = hit;
      _activeDetail = null;
      _detailError = null;
      _loadingDetail = true;
      _selectedLineIndex = 0;
    });
    try {
      final detail =
          await widget.pluginHub.getDetail(hit.plugin, hit.item.mediaId);
      if (!mounted ||
          searchGen != _searchGeneration ||
          detailGen != _detailGeneration) {
        return;
      }
      setState(() => _activeDetail = detail);
    } on PluginHubException catch (e) {
      if (mounted &&
          searchGen == _searchGeneration &&
          detailGen == _detailGeneration) {
        setState(() => _detailError = e.message);
      }
    } catch (e) {
      if (mounted &&
          searchGen == _searchGeneration &&
          detailGen == _detailGeneration) {
        setState(() => _detailError = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted &&
          searchGen == _searchGeneration &&
          detailGen == _detailGeneration) {
        setState(() => _loadingDetail = false);
      }
    }
  }

  void _playEpisode(
    PluginSearchHit hit,
    MediaDetail detail,
    int lineIndex,
    EpisodeItem ep,
  ) {
    final descriptor = SharedMediaDescriptor(
      pluginId: hit.plugin.id,
      repoUrl: hit.plugin.repoUrl,
      mediaId: hit.item.mediaId,
      lineIndex: lineIndex,
      epId: ep.epId,
      title: detail.title.isNotEmpty ? detail.title : hit.item.title,
      episodeTitle: ep.title,
      startPositionMs: 0,
    );
    widget.onPlayEpisode(descriptor, detail.lines);
  }

  String _displayRepoHost(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host;
  }

  String _displayPluginName(PluginManifest plugin) {
    if (PluginHubController.isBuiltInPlugin(plugin)) {
      return '内置示例库';
    }
    return plugin.name;
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _searchCtrl.dispose();
    _storeFilterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final isCompactLandscape = size.width >= 600 && size.height < 500;
    final baseHorizontalPad = widget.isModal
        ? 20.0
        : (size.width >= 900 ? 36.0 : (size.width < 360 ? 12.0 : 20.0));
    final topPad = widget.isModal
        ? 18.0
        : (isCompactLandscape ? 16.0 : 28.0);
    final bottomPad = (isCompactLandscape ? 24.0 : 36.0) +
        (widget.isModal ? 0.0 : cadenceExtraBottomClearance(context));

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        final sidePad = math.max(
          baseHorizontalPad,
          (constraints.maxWidth - 1080.0) / 2,
        );
        final compactTabs = constraints.maxWidth < 380;

        return CustomScrollView(
          key: const ValueKey('plugin_hub_panel'),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(sidePad, topPad, sidePad, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(context),
                    if (!widget.pluginHub.hasCorruptedReposStorage &&
                        widget.pluginHub.reposStorageError != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        widget.pluginHub.reposStorageError!,
                        style: TextStyle(color: colorScheme.error),
                      ),
                    ],
                    if (_statusNotice != null) ...[
                      const SizedBox(height: 16),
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
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: () =>
                                  setState(() => _statusNotice = null),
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
                    ],
                    for (final repositories in [
                      if (widget.pluginHub.hasCorruptedReposStorage) true,
                      if (widget.pluginHub.hasCorruptedLocalPluginsStorage)
                        false,
                    ]) ...[
                      const SizedBox(height: 16),
                      Container(
                        key: ValueKey(repositories
                            ? 'plugin_corrupted_repos_banner'
                            : 'plugin_corrupted_storage_banner'),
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
                              key: ValueKey(repositories
                                  ? 'plugin_reset_corrupted_repos_btn'
                                  : 'plugin_reset_corrupted_storage_btn'),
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
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<_PluginHubSection>(
                        key: const ValueKey('plugin_hub_section_segmented'),
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: [
                          ButtonSegment(
                            value: _PluginHubSection.installed,
                            icon: compactTabs
                                ? null
                                : const Icon(Icons.extension_outlined,
                                    size: 17),
                            label: Text(
                              '已安装',
                              key: const ValueKey('plugin_tab_installed'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ButtonSegment(
                            value: _PluginHubSection.store,
                            icon: compactTabs
                                ? null
                                : const Icon(Icons.storefront_outlined,
                                    size: 17),
                            label: Text(
                              compactTabs ? '商店' : '扩展商店',
                              key: const ValueKey('plugin_tab_store'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ButtonSegment(
                            value: _PluginHubSection.search,
                            icon: compactTabs
                                ? null
                                : const Icon(Icons.search_rounded, size: 17),
                            label: Text(
                              compactTabs ? '探索' : '探索与搜索',
                              key: const ValueKey('plugin_tab_search'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        selected: {_activeSection},
                        onSelectionChanged: (sel) {
                          final next = sel.first;
                          setState(() => _activeSection = next);
                          if (next == _PluginHubSection.search &&
                              !_hasRunSearch) {
                            _hasRunSearch = true;
                            _runSearch(_searchCtrl.text);
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                ),
              ),
            ),
            if (_activeSection == _PluginHubSection.installed)
              ..._buildInstalledSlivers(context, sidePad: sidePad)
            else if (_activeSection == _PluginHubSection.store)
              ..._buildStoreSlivers(context, sidePad: sidePad)
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: sidePad),
                sliver: SliverToBoxAdapter(
                  child: _buildSearchAndDetailSection(context),
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
          ],
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final updateCount = widget.pluginHub.availableUpdates.length;
    final checking = widget.pluginHub.isCheckingUpdates;

    final checkUpdatesBtn = TextButton.icon(
      key: const ValueKey('plugin_check_updates_btn'),
      onPressed: checking || widget.pluginHub.hasCorruptedReposStorage
          ? null
          : _handleCheckUpdates,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
      ),
      icon: checking
          ? const SizedBox(
              width: 15,
              height: 15,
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
              child: const Icon(Icons.update_rounded, size: 18),
            ),
      label: Text(updateCount > 0 ? '有更新' : '检查更新'),
    );

    final importLocalBtn = OutlinedButton.icon(
      key: const ValueKey('plugin_open_local_import_btn'),
      onPressed: _openImportLocalPluginDialog,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      icon: const Icon(Icons.code_rounded, size: 17),
      label: const Text('导入本地'),
    );

    final addSubBtn = FilledButton.tonalIcon(
      key: const ValueKey('plugin_open_subscribe_btn'),
      onPressed: widget.pluginHub.hasCorruptedReposStorage
          ? null
          : _openAddSubscriptionDialog,
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      icon: const Icon(Icons.add_rounded, size: 18),
      label: const Text('添加订阅'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        if (wide) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  widget.isModal ? '搜索扩展' : '扩展',
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              checkUpdatesBtn,
              const SizedBox(width: 8),
              importLocalBtn,
              const SizedBox(width: 8),
              addSubBtn,
              if (widget.trailingHeaderAction != null) ...[
                const SizedBox(width: 4),
                widget.trailingHeaderAction!,
              ],
              if (widget.onClose != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '关闭',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.isModal ? '搜索扩展' : '扩展',
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                if (widget.trailingHeaderAction != null)
                  widget.trailingHeaderAction!,
                if (widget.onClose != null)
                  IconButton(
                    tooltip: '关闭',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                addSubBtn,
                importLocalBtn,
                checkUpdatesBtn,
              ],
            ),
          ],
        );
      },
    );
  }

  bool _matchesTypeFilter(String type) =>
      matchesExtensionMedia(type, _typeFilter);

  bool _hasPendingUpdate(PluginManifest plugin) {
    return widget.pluginHub.availableUpdates.any(
      (u) =>
          (u.current?.id == plugin.id || u.latest.id == plugin.id) &&
          u.repoUrl == plugin.repoUrl,
    );
  }

  List<Widget> _buildInstalledSlivers(
    BuildContext context, {
    required double sidePad,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final repos = widget.pluginHub.repositories;
    final locals = widget.pluginHub.localPlugins
        .where((l) => _matchesTypeFilter(l.manifest.type) &&
            widget.pluginHub.isVisible(l.manifest))
        .toList();
    final builtIn = PluginHubController.builtInDemoManifest;
    final showBuiltIn = _matchesTypeFilter(builtIn.type);
    final builtInEnabled = widget.pluginHub.isPluginEnabled(builtIn);
    final enabledCount = widget.pluginHub.enabledPlugins.length;
    final totalInstalledCount = widget.pluginHub.installedPlugins
        .where(widget.pluginHub.isVisible)
        .length;

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: sidePad),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final item in ExtensionMediaFilter.values)
                          ChoiceChip(
                            selected: _typeFilter == item,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            label: Text(item.label),
                            onSelected: (_) =>
                                setState(() => _typeFilter = item),
                          ),
                      ],
                    ),
                    Text(
                      '已启用 $enabledCount / $totalInstalledCount',
                      style: CadenceTypography.tabular(
                        theme.textTheme.bodySmall ?? const TextStyle(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (showBuiltIn || locals.isNotEmpty)
                Material(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      if (showBuiltIn)
                        ListTile(
                          key: const ValueKey('plugin_builtin_demo_card'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          leading: ExtensionAvatar(
                            plugin: builtIn,
                            enabled: builtInEnabled,
                            size: 40,
                          ),
                          title: Text(
                            '内置示例库',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: builtInEnabled
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(
                              children: [
                                ExtensionMicroBadge.mediaType(context, 'video'),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    builtInEnabled ? '3 部精选示例影片' : '已停用',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          trailing: Switch(
                            key: ValueKey(
                              'plugin_switch_${builtIn.repoUrl}_${builtIn.id}',
                            ),
                            value: builtInEnabled,
                            onChanged: (v) => _togglePlugin(builtIn, v),
                          ),
                        ),
                      for (var i = 0; i < locals.length; i++) ...[
                        if (showBuiltIn || i > 0)
                          const Divider(height: 1, indent: 66, endIndent: 14),
                        _buildLocalPluginRow(context, locals[i]),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ];

    for (final repo in repos) {
      final isV2 = PluginHubController.isV2Repository(repo);
      final installed = repo.plugins
          .map(widget.pluginHub.installedManifestFor)
          .whereType<PluginManifest>()
          .where(widget.pluginHub.isVisible);
      final installedTotalForRepo = installed.length;
      final installedEntries =
          installed.where((p) => _matchesTypeFilter(p.type)).toList();

      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 12, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: Material(
              key: ValueKey('plugin_repo_card_${repo.repoUrl}'),
              color: colorScheme.surfaceContainerLow,
              borderRadius: installedEntries.isEmpty
                  ? BorderRadius.circular(16)
                  : const BorderRadius.vertical(top: Radius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.rss_feed_rounded,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _displayRepoHost(repo.repoUrl),
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: colorScheme.primary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                isV2
                                    ? '已装 $installedTotalForRepo / ${repo.plugins.length}'
                                    : '${repo.plugins.length} 个扩展',
                                style: CadenceTypography.tabular(
                                  theme.textTheme.labelSmall ??
                                      const TextStyle(),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '刷新订阅',
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          onPressed:
                              widget.pluginHub.isSubscribing(repo.repoUrl)
                                  ? null
                                  : () => _refreshRepo(repo.repoUrl),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                        ),
                        IconButton(
                          tooltip: '移除订阅',
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          onPressed: () => _removeRepo(repo.repoUrl),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                    if (isV2 && installedTotalForRepo == 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 2, 8, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '此仓库支持按需安装，尚未安装扩展',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(
                                () => _activeSection = _PluginHubSection.store,
                              ),
                              child: const Text('去商店安装'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      if (installedEntries.isNotEmpty) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: sidePad),
            sliver: SliverList.builder(
              itemCount: installedEntries.length,
              itemBuilder: (context, index) {
                final plugin = installedEntries[index];
                final isLast = index == installedEntries.length - 1;
                return Material(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: isLast
                      ? const BorderRadius.vertical(bottom: Radius.circular(16))
                      : BorderRadius.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Divider(height: 1, indent: 14, endIndent: 14),
                      _buildRepoPluginRow(context, plugin),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      }
    }

    return slivers;
  }

  List<Widget> _buildStoreSlivers(
    BuildContext context, {
    required double sidePad,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final catalog = widget.pluginHub.catalogPlugins.where((plugin) {
      final pinned = widget.pluginHub.installedManifestFor(plugin);
      return pinned == null || widget.pluginHub.isVisible(pinned);
    }).toList();
    final repos = widget.pluginHub.repositories;
    final filtered = filterAndSortCatalogExtensions(
      catalog: catalog,
      isInstalled: (p) =>
          p.schemaVersion != 2 || widget.pluginHub.isPluginInstalled(p),
      query: _storeFilterCtrl.text,
      mediaFilter: _storeMediaFilter,
      langFilter: _storeLangFilter,
      showNsfw: widget.pluginHub.showNsfw,
    );

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: sidePad),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (repos.isNotEmpty) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final repo in repos) ...[
                        InputChip(
                          key: ValueKey('store_repo_chip_${repo.repoUrl}'),
                          avatar: const Icon(Icons.rss_feed_rounded, size: 15),
                          label: Text(
                            '${_displayRepoHost(repo.repoUrl)} (${repo.plugins.length})',
                            style: CadenceTypography.tabular(
                              theme.textTheme.labelSmall ?? const TextStyle(),
                            ),
                          ),
                          onPressed:
                              widget.pluginHub.isSubscribing(repo.repoUrl)
                                  ? null
                                  : () => _refreshRepo(repo.repoUrl),
                          onDeleted: () => _removeRepo(repo.repoUrl),
                          deleteButtonTooltipMessage: '移除订阅',
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              ExtensionStoreFilterBar(
                filterController: _storeFilterCtrl,
                onFilterChanged: (_) => setState(() {}),
                mediaFilter: _storeMediaFilter,
                onMediaFilterChanged: (next) =>
                    setState(() => _storeMediaFilter = next),
                langFilter: _storeLangFilter,
                onLangFilterChanged: (next) =>
                    setState(() => _storeLangFilter = next),
                showNsfw: widget.pluginHub.showNsfw,
                onShowNsfwChanged: (next) {
                  _statusNotice = null;
                  widget.pluginHub.showNsfw = next;
                },
                visibleCount: filtered.length,
                totalCount: catalog.length,
              ),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    ];

    if (catalog.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sidePad),
          sliver: SliverToBoxAdapter(
            child: Container(
              key: const ValueKey('extension_store_empty_state'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.storefront_outlined,
                    size: 32,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 10),
                  Text('尚未订阅扩展仓库', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '添加 HTTPS 仓库后即可按需浏览并安装扩展，零自动下载负担',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.tonalIcon(
                    onPressed: widget.pluginHub.hasCorruptedReposStorage
                        ? null
                        : _openAddSubscriptionDialog,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加订阅'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return slivers;
    }

    if (filtered.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sidePad),
          sliver: SliverToBoxAdapter(
            child: Container(
              key: const ValueKey('extension_store_no_match'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Text('没有符合当前筛选条件的扩展', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '尝试清空关键词或调整语言 / 媒体筛选',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () {
                      _storeFilterCtrl.clear();
                      setState(() {
                        _storeMediaFilter = ExtensionMediaFilter.all;
                        _storeLangFilter = ExtensionLangFilter.all;
                      });
                    },
                    child: const Text('重置筛选'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return slivers;
    }

    slivers.add(
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: sidePad),
        sliver: SliverList.builder(
          key: const ValueKey('extension_store_sliver_list'),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final plugin = filtered[index];
            final installedManifest =
                widget.pluginHub.installedManifestFor(plugin);
            final isInstalled = plugin.schemaVersion == 2
                ? installedManifest != null
                : true;
            final activeManifest = installedManifest ?? plugin;
            return ExtensionCatalogTile(
              plugin: plugin,
              installedManifest: installedManifest,
              isInstalled: isInstalled,
              isInstalling: widget.pluginHub.isPluginInstalling(plugin),
              isUninstalling: widget.pluginHub.isPluginUninstalling(plugin),
              isEnabled: widget.pluginHub.isPluginEnabled(activeManifest),
              hasUpdate: isInstalled && _hasPendingUpdate(activeManifest),
              onInstall: () => unawaited(_installPlugin(plugin)),
              onUpdate: () => unawaited(_updateSinglePlugin(activeManifest)),
              onUninstall: plugin.schemaVersion == 2
                  ? () => unawaited(_confirmUninstallPlugin(activeManifest))
                  : null,
              onBrowse: (activeManifest.supportsPopular ||
                      activeManifest.supportsLatest)
                  ? () => unawaited(_openExtensionBrowse(activeManifest))
                  : null,
            );
          },
        ),
      ),
    );
    return slivers;
  }

  Widget _buildLocalPluginRow(BuildContext context, LocalPluginRecord local) {
    final plugin = local.manifest;
    final enabled = widget.pluginHub.isPluginEnabled(plugin);
    return ExtensionInstalledTile(
      tileKey: ValueKey('plugin_local_card_${plugin.id}'),
      plugin: plugin,
      enabled: enabled,
      isLocal: true,
      canUninstall: true,
      onToggle: (v) => _togglePlugin(plugin, v),
      onBrowse: (plugin.supportsPopular || plugin.supportsLatest)
          ? () => unawaited(_openExtensionBrowse(plugin))
          : null,
      onUninstall: () => _removeLocalPlugin(plugin.id),
    );
  }

  Widget _buildRepoPluginRow(BuildContext context, PluginManifest plugin) {
    final enabled = widget.pluginHub.isPluginEnabled(plugin);
    final hasUpdate = _hasPendingUpdate(plugin);
    final isBusy = widget.pluginHub.isPluginInstalling(plugin) ||
        widget.pluginHub.isPluginUninstalling(plugin);

    return ExtensionInstalledTile(
      plugin: plugin,
      enabled: enabled,
      hasUpdate: hasUpdate,
      canUninstall: plugin.schemaVersion == 2,
      isBusy: isBusy,
      onToggle: (v) => _togglePlugin(plugin, v),
      onBrowse: (plugin.supportsPopular || plugin.supportsLatest)
          ? () => unawaited(_openExtensionBrowse(plugin))
          : null,
      onUpdate: hasUpdate ? () => unawaited(_updateSinglePlugin(plugin)) : null,
      onUninstall: plugin.schemaVersion == 2
          ? () => unawaited(_confirmUninstallPlugin(plugin))
          : null,
    );
  }

  List<ComicShelfEntry> _authorizedComicHitsForQuery(String query) {
    final comicHub = widget.comicHub;
    if (comicHub == null || _selectedPlugin != null) {
      return const [];
    }
    final hubHasComicManifests =
        widget.pluginHub.installedPlugins.any((p) => p.type == 'comic');
    final enabledComics = widget.pluginHub.enabledComicPlugins;
    if (comicHub.hasRemoteSearchCallback) {
      if (enabledComics.isEmpty) return const [];
      final raw = query.isEmpty
          ? comicHub.allComics
          : comicHub.remoteResultsForQuery(query);
      return raw
          .where(
            (c) => widget.pluginHub
                .isComicPluginAuthorizedAndEnabled(c.repoUrl, c.pluginId),
          )
          .toList(growable: false);
    }
    final raw =
        query.isEmpty ? comicHub.allComics : comicHub.resultsForQuery(query);
    if (!hubHasComicManifests) {
      return raw;
    }
    return raw
        .where(
          (c) => widget.pluginHub
              .isComicPluginAuthorizedAndEnabled(c.repoUrl, c.pluginId),
        )
        .toList(growable: false);
  }

  Widget _buildSearchAndDetailSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final enabledPlugins = widget.pluginHub.enabledVideoPlugins;

    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.pluginHub,
        if (widget.comicHub != null) widget.comicHub!,
      ]),
      builder: (context, _) {
        final query = _searchCtrl.text.trim();
        final comicHub = widget.comicHub;
        final includeComics = comicHub != null && _selectedPlugin == null;
        final comicSearching = includeComics && comicHub.isSearching;
        final anySearching = _searching || comicSearching;

        final enabledComicPlugins = widget.pluginHub.enabledComicPlugins;
        final hasOfflineDemoComics = includeComics &&
            !comicHub.hasRemoteSearchCallback &&
            widget.pluginHub.installedPlugins.every((p) => p.type != 'comic') &&
            comicHub.allComics.isNotEmpty;
        final browsablePlugins = widget.pluginHub.enabledPlugins
            .where((p) => p.supportsPopular || p.supportsLatest)
            .toList(growable: false);
        final hasAnyComicSources =
            includeComics && (enabledComicPlugins.isNotEmpty || hasOfflineDemoComics);
        final hasAnyVideoSources = _selectedPlugin != null
            ? widget.pluginHub.isPluginEnabled(_selectedPlugin!)
            : enabledPlugins.isNotEmpty;
        final hasAnyEnabledSources = hasAnyVideoSources || hasAnyComicSources;

        final comicHits = _authorizedComicHitsForQuery(query);
        final visibleVideoHits = _hits.where((hit) {
          if (_selectedPlugin != null &&
              (hit.plugin.id != _selectedPlugin!.id ||
                  hit.plugin.repoUrl != _selectedPlugin!.repoUrl)) {
            return false;
          }
          return widget.pluginHub.isPluginEnabled(hit.plugin);
        }).toList(growable: false);
        final hasVideoHits = visibleVideoHits.isNotEmpty;
        final hasComicHits = comicHits.isNotEmpty;
        final hasAnyHits = hasVideoHits || hasComicHits;

        final videoFailureCount =
            _videoAllFailed ? _videoFailedCount : _partialFailures.length;
        final comicFailureCount = (includeComics &&
                query.isNotEmpty &&
                comicHub.lastRemoteQuery.toLowerCase() == query.toLowerCase())
            ? comicHub.searchFailureCount
            : 0;
        final totalFailureCount = videoFailureCount + comicFailureCount;

        final searchedComicCount = includeComics && query.isNotEmpty
            ? (enabledComicPlugins.isNotEmpty
                ? enabledComicPlugins.length
                : (comicFailureCount > 0 ? comicFailureCount : 0))
            : 0;
        final totalSearchedSources =
            _lastVideoSearchedCount + searchedComicCount;
        final allSearchedFailed = !anySearching &&
            !hasAnyHits &&
            totalFailureCount > 0 &&
            (totalSearchedSources == 0 ||
                totalFailureCount >= totalSearchedSources);
        final showPartialBanner = totalFailureCount > 0 &&
            !_partialBannerDismissed &&
            !allSearchedFailed;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (browsablePlugins.isNotEmpty) ...[
              Text('热门 / 最新浏览', style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              SingleChildScrollView(
                key: const ValueKey('plugin_explore_browse_strip'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final plugin in browsablePlugins) ...[
                      ActionChip(
                        key: ValueKey(
                          'explore_browse_chip_${plugin.repoUrl}_${plugin.id}',
                        ),
                        avatar: Icon(
                          plugin.type == 'comic'
                              ? Icons.auto_stories_outlined
                              : Icons.movie_outlined,
                          size: 16,
                        ),
                        label: Text(plugin.name),
                        onPressed: () =>
                            unawaited(_openExtensionBrowse(plugin)),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
            ],
            Text('跨源聚合搜索', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (enabledPlugins.length > 1) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('plugin_source_chip_all'),
                    selected: _selectedPlugin == null,
                    label: const Text('全部扩展'),
                    onSelected: (_) {
                      setState(() => _selectedPlugin = null);
                      _runSearch(_searchCtrl.text);
                    },
                  ),
                  for (final plugin in enabledPlugins)
                    ChoiceChip(
                      key: ValueKey(
                        'plugin_source_chip_${plugin.repoUrl}_${plugin.id}',
                      ),
                      selected: _selectedPlugin != null &&
                          plugin.id == _selectedPlugin!.id &&
                          plugin.repoUrl == _selectedPlugin!.repoUrl,
                      label: Text(_displayPluginName(plugin)),
                      onSelected: (_) {
                        setState(() => _selectedPlugin = plugin);
                        _runSearch(_searchCtrl.text);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('plugin_hub_search_input'),
                    controller: _searchCtrl,
                    onSubmitted: _runSearch,
                    decoration: InputDecoration(
                      hintText: widget.comicHub != null
                          ? '搜索全扩展影视与漫画…'
                          : '搜索媒体名称…',
                      filled: true,
                      fillColor: colorScheme.surfaceContainer,
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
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
                        borderSide:
                            BorderSide(color: colorScheme.primary, width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const ValueKey('plugin_hub_search_btn'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 48),
                  ),
                  onPressed:
                      anySearching ? null : () => _runSearch(_searchCtrl.text),
                  child: const Text('搜索'),
                ),
              ],
            ),
            if (showPartialBanner) ...[
              const SizedBox(height: 12),
              PartialSearchFailureBanner(
                failedCount: totalFailureCount,
                onRetry: () => _runSearch(_searchCtrl.text),
                onDismiss: () =>
                    setState(() => _partialBannerDismissed = true),
              ),
            ],
            const SizedBox(height: 16),
            if (_activeHit != null)
              _buildDetailView(context, _activeHit!)
            else
              _buildSearchResultsList(
                context,
                hasAnyEnabledSources: hasAnyEnabledSources,
                anySearching: anySearching,
                comicSearching: comicSearching,
                allSearchedFailed: allSearchedFailed,
                videoHits: visibleVideoHits,
                comicHits: comicHits,
              ),
          ],
        );
      },
    );
  }

  Widget _buildComicSearchGroup(
    BuildContext context, {
    required List<ComicShelfEntry> comics,
    required bool comicSearching,
    required bool topPadding,
  }) {
    if (comics.isEmpty && !comicSearching) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      key: const ValueKey('plugin_hub_comic_results'),
      padding: EdgeInsets.only(top: topPadding ? 18 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('漫画扩展', style: theme.textTheme.titleSmall),
              const SizedBox(width: 8),
              Text(
                '${comics.length} 部',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelSmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (comicSearching && comics.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            Material(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < comics.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 68, endIndent: 16),
                    ListTile(
                      key: ValueKey('plugin_comic_hit_${comics[i].bookKey}'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      onTap: () {
                        if (widget.onOpenComicDetail != null) {
                          widget.onOpenComicDetail!(comics[i]);
                        } else if (widget.onOpenComicReader != null) {
                          widget.onOpenComicReader!(comics[i]);
                        }
                      },
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: SizedBox(
                          width: 36,
                          height: 50,
                          child: ComicCoverArtwork(
                            comic: comics[i],
                            showMonogram: false,
                          ),
                        ),
                      ),
                      title: Text(
                        comics[i].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (comics[i].author.isNotEmpty) comics[i].author,
                          comics[i].sourceLabel,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchResultsList(
    BuildContext context, {
    required bool hasAnyEnabledSources,
    required bool anySearching,
    required bool comicSearching,
    required bool allSearchedFailed,
    required List<PluginSearchHit> videoHits,
    required List<ComicShelfEntry> comicHits,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasVideoHits = videoHits.isNotEmpty;
    final hasComicHits = comicHits.isNotEmpty;
    final hasAnyHits = hasVideoHits || hasComicHits;

    if (!hasAnyEnabledSources) {
      return Container(
        key: const ValueKey('plugin_hub_no_enabled_sources'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Text('暂无已启用的扩展', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '开启「已安装扩展」中的任意开关即可恢复检索',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    if (anySearching && !hasAnyHits) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (allSearchedFailed) {
      final errorText = _searchError ??
          widget.comicHub?.searchError ??
          '扩展检索失败，请检查授权与网络连接';
      return Container(
        key: const ValueKey('plugin_hub_search_error'),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                errorText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: () => _runSearch(_searchCtrl.text),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    if (!hasAnyHits) {
      return Container(
        key: const ValueKey('plugin_hub_empty_search'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Text('未搜索到匹配内容', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '尝试更换关键词或切换其他扩展',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    final showSourceLabel =
        _selectedPlugin == null && widget.pluginHub.enabledVideoPlugins.length > 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasVideoHits)
          Material(
            key: const ValueKey('plugin_hub_results'),
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (int i = 0; i < videoHits.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 1, indent: 16, endIndent: 16),
                  Builder(
                    builder: (context) {
                      final hit = videoHits[i];
                      final subtitleParts = <String>[
                        if (hit.item.remark.isNotEmpty) hit.item.remark,
                        if (showSourceLabel) _displayPluginName(hit.plugin),
                      ];
                      return ListTile(
                        key: ValueKey(
                          'plugin_search_hit_${hit.plugin.repoUrl}::${hit.plugin.id}::${hit.item.mediaId}',
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 4,
                        ),
                        onTap: () => _openHitDetail(hit),
                        title: Text(
                          hit.item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: subtitleParts.isNotEmpty
                            ? Text(
                                subtitleParts.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : null,
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        if (hasComicHits || comicSearching)
          _buildComicSearchGroup(
            context,
            comics: comicHits,
            comicSearching: comicSearching,
            topPadding: hasVideoHits,
          ),
        if (_searching && hasComicHits && !hasVideoHits)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDetailView(BuildContext context, PluginSearchHit hit) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      key: const ValueKey('plugin_hub_detail_panel'),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            key: const ValueKey('plugin_detail_back_btn'),
            onPressed: () {
              _detailGeneration++;
              setState(() {
                _activeHit = null;
                _activeDetail = null;
                _detailError = null;
                _loadingDetail = false;
              });
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('返回列表'),
          ),
          const SizedBox(height: 8),
          if (_loadingDetail)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_detailError != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _detailError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => _openHitDetail(hit),
                  child: const Text('重试'),
                ),
              ],
            )
          else if (_activeDetail != null) ...[
            Text(
              _activeDetail!.title.isNotEmpty
                  ? _activeDetail!.title
                  : hit.item.title,
              style: theme.textTheme.titleLarge,
            ),
            if (_activeDetail!.desc.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _activeDetail!.desc,
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            if (_activeDetail!.lines.isEmpty)
              Text('暂无可播线路', style: theme.textTheme.bodySmall)
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (int i = 0; i < _activeDetail!.lines.length; i++)
                    ChoiceChip(
                      key: ValueKey('plugin_detail_line_$i'),
                      selected: i == _selectedLineIndex,
                      label: Text(_activeDetail!.lines[i].name),
                      onSelected: (_) =>
                          setState(() => _selectedLineIndex = i),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _activeDetail!
                    .lines[_selectedLineIndex.clamp(
                        0, _activeDetail!.lines.length - 1)]
                    .episodes
                    .map((ep) {
                  return OutlinedButton.icon(
                    key: ValueKey('plugin_detail_ep_${ep.epId}'),
                    onPressed: () => _playEpisode(
                      hit,
                      _activeDetail!,
                      _selectedLineIndex,
                      ep,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 17),
                    label: Text(ep.title.isNotEmpty ? ep.title : ep.epId),
                  );
                }).toList(),
              ),
            ],
          ],
        ],
      ),
    );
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
      final isV2 = manifests.any((m) => m.schemaVersion == 2);
      Navigator.of(context).pop((count: manifests.length, isV2: isV2));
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
          Text('添加扩展订阅', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          key: const ValueKey('plugin_repo_url_input'),
          controller: _urlCtrl,
          autofocus: true,
          onSubmitted: (_) => _subscribing ? null : _submit(),
          decoration: const InputDecoration(
            labelText: '订阅地址',
            hintText: 'https://example.com/plugins/index.json',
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
      title: const Text('添加扩展订阅'),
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

/// Progressive-disclosure dialog for importing a local JS plugin script with
/// lightweight syntax/export validation and restrained security hint.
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWide = isCadenceDialogViewport(context);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('导入本地扩展', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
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
            hintText: '粘贴包含 search / getDetail / getPlayUrl 的脚本代码…',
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

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('导入本地扩展'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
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
      ],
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
            child: _busy && widget.pluginHub.isApplyingUpdates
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
