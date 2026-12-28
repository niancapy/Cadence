import 'dart:async';

import 'package:dio/dio.dart';

import '../../../core/platform/site_webview_bridge.dart';
import '../../../core/plugin/guoapp_models.dart';
import '../../../core/plugin/plugin_http.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../comic/comic_ui_models.dart';
import '../../comic/widgets/comic_cover_art.dart';
import '../../home/video_detail_page.dart';
import '../../home/widgets/mihon_poster_card.dart';
import '../../home/widgets/plugin_hub_sheet.dart';
import '../../home/widgets/solo_hero_section.dart';
import '../plugin_hub_controller.dart';
import 'extension_meta_badges.dart';
import 'site_challenge_banner.dart';
import 'source_settings_sheet.dart';

enum ExtensionBrowseMode {
  popular('热门'),
  latest('最新'),
  search('搜索');

  final String label;
  const ExtensionBrowseMode(this.label);
}

typedef OpenPluginVideoCallback = Future<void> Function(
  PluginManifest plugin,
  MediaSearchItem item,
);

/// Mihon-grade Popular / Latest / In-Source Search browse page for extensions:
/// - Segmented `热门 / 最新 / 搜索` toggle based on `plugin.capabilities`
/// - Expandable in-source search bar + `initialQuery` handoff from Global Search
/// - Records `lastUsedSource` via `pluginHub.recordSourceUsed` when authorized
/// - Propagates `CancelToken` on mode/query switch, revocation, and dispose
/// - Virtualized `SliverGrid.builder` + `MihonPosterCard` with `coverHeaders`
/// - Immediate revocation guard if the extension is disabled, uninstalled, or NSFW closed
class ExtensionBrowsePage extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final ValueChanged<ComicShelfEntry>? onOpenComicDetail;
  final OpenPluginVideoCallback? onOpenVideoDetail;
  final CadenceGridDensity gridDensity;
  final ExtensionBrowseMode? initialMode;
  final String initialQuery;

  const ExtensionBrowsePage({
    super.key,
    required this.plugin,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.onOpenComicDetail,
    this.onOpenVideoDetail,
    this.gridDensity = CadenceGridDensity.comfortable,
    this.initialMode,
    this.initialQuery = '',
  });

  @override
  State<ExtensionBrowsePage> createState() => _ExtensionBrowsePageState();
}

class _ExtensionBrowsePageState extends State<ExtensionBrowsePage> {
  static const Duration _searchDebounceDuration = Duration(milliseconds: 250);

  final ScrollController _scrollCtrl = ScrollController();
  late final TextEditingController _searchCtrl;
  final FocusNode _searchFocusNode = FocusNode();

  late ExtensionBrowseMode _mode;
  late ExtensionBrowseMode _lastNonSearchMode;
  late PluginManifest _plugin;
  late bool _searchBarOpen;
  late String _activeQuery;
  final List<MediaSearchItem> _items = <MediaSearchItem>[];
  final Set<String> _seenMediaIds = <String>{};
  int _page = 1;
  bool _hasNextPage = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _openingWebView = false;
  String? _error;
  PluginFailure? _errorFailure;
  bool _revoked = false;
  int _loadGeneration = 0;
  int _lastCatalogRevision = 0;
  int _lastVisibilityRevision = 0;
  bool _openingDetail = false;
  CancelToken? _activeCancelToken;
  Timer? _searchDebounce;
  GuoappManifest? _guoappManifest;
  String? _guoappManifestLookupKey;
  int _guoappLoadSeq = 0;

  bool get _guoappLacksSearch =>
      _plugin.isGuoapp &&
      _guoappManifest != null &&
      !_guoappManifest!.supportsSearch;

  @override
  void initState() {
    super.initState();
    _lastCatalogRevision = widget.pluginHub.catalogRevision;
    _lastVisibilityRevision = widget.pluginHub.visibilityRevision;
    _plugin =
        widget.pluginHub.installedManifestFor(widget.plugin) ?? widget.plugin;
    _activeQuery = widget.initialQuery.trim();
    _searchCtrl = TextEditingController(text: _activeQuery);
    _lastNonSearchMode = _plugin.supportsPopular
        ? ExtensionBrowseMode.popular
        : (_plugin.supportsLatest
            ? ExtensionBrowseMode.latest
            : ExtensionBrowseMode.search);

    if (_activeQuery.isNotEmpty) {
      _mode = ExtensionBrowseMode.search;
      _searchBarOpen = true;
    } else if (widget.initialMode != null &&
        _supportsMode(_plugin, widget.initialMode!)) {
      _mode = widget.initialMode!;
      _searchBarOpen = _mode == ExtensionBrowseMode.search;
      if (_mode != ExtensionBrowseMode.search) {
        _lastNonSearchMode = _mode;
      }
    } else {
      _mode = _lastNonSearchMode;
      _searchBarOpen = _mode == ExtensionBrowseMode.search;
    }

    _scrollCtrl.addListener(_onScroll);
    widget.pluginHub.addListener(_onHubChanged);
    _syncGuoappManifestLoad();
    _scheduleRecordSourceUsed();
    unawaited(_loadPage(reset: true));
  }

  void _syncGuoappManifestLoad() {
    final hub = widget.pluginHub;
    if (_revoked || !_isAuthorized || !_plugin.isGuoapp) {
      if (_guoappManifest != null || _guoappManifestLookupKey != null) {
        _guoappLoadSeq++;
        _guoappManifest = null;
        _guoappManifestLookupKey = null;
      }
      return;
    }
    final lookupKey =
        '${_plugin.repoUrl}::${_plugin.id}::${_plugin.version}::${hub.catalogRevision}::${hub.visibilityRevision}';
    if (_guoappManifestLookupKey == lookupKey) return;
    _guoappManifestLookupKey = lookupKey;
    final seq = ++_guoappLoadSeq;
    final snapshotPlugin = _plugin;
    unawaited(hub.readGuoappManifest(snapshotPlugin).then((manifest) {
      if (!mounted || seq != _guoappLoadSeq) return;
      final stillAuthorized = _isAuthorized &&
          !_revoked &&
          _plugin.repoUrl == snapshotPlugin.repoUrl &&
          _plugin.id == snapshotPlugin.id;
      setState(() {
        _guoappManifest = stillAuthorized ? manifest : null;
      });
    }));
  }

  void _scheduleRecordSourceUsed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isAuthorized) return;
      unawaited(widget.pluginHub.recordSourceUsed(_plugin));
    });
  }

  @override
  void didUpdateWidget(covariant ExtensionBrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      widget.pluginHub.addListener(_onHubChanged);
      _lastCatalogRevision = widget.pluginHub.catalogRevision;
      _lastVisibilityRevision = widget.pluginHub.visibilityRevision;
    }
    if (oldWidget.plugin.repoUrl != widget.plugin.repoUrl ||
        oldWidget.plugin.id != widget.plugin.id ||
        oldWidget.pluginHub != widget.pluginHub) {
      _searchDebounce?.cancel();
      _cancelInFlight('plugin_switched');
      _plugin =
          widget.pluginHub.installedManifestFor(widget.plugin) ?? widget.plugin;
      _activeQuery = widget.initialQuery.trim();
      _searchCtrl.text = _activeQuery;
      _lastNonSearchMode = _plugin.supportsPopular
          ? ExtensionBrowseMode.popular
          : (_plugin.supportsLatest
              ? ExtensionBrowseMode.latest
              : ExtensionBrowseMode.search);
      if (_activeQuery.isNotEmpty) {
        _mode = ExtensionBrowseMode.search;
        _searchBarOpen = true;
      } else if (widget.initialMode != null &&
          _supportsMode(_plugin, widget.initialMode!)) {
        _mode = widget.initialMode!;
        _searchBarOpen = _mode == ExtensionBrowseMode.search;
        if (_mode != ExtensionBrowseMode.search) {
          _lastNonSearchMode = _mode;
        }
      } else {
        _mode = _lastNonSearchMode;
        _searchBarOpen = _mode == ExtensionBrowseMode.search;
      }
      _revoked = false;
      _syncGuoappManifestLoad();
      _scheduleRecordSourceUsed();
      unawaited(_loadPage(reset: true));
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _cancelInFlight('disposed');
    widget.pluginHub.removeListener(_onHubChanged);
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  bool _supportsMode(PluginManifest manifest, ExtensionBrowseMode mode) {
    return switch (mode) {
      ExtensionBrowseMode.popular => manifest.supportsPopular,
      ExtensionBrowseMode.latest => manifest.supportsLatest,
      ExtensionBrowseMode.search => true,
    };
  }

  void _cancelInFlight(String reason) {
    final token = _activeCancelToken;
    _activeCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel(reason);
    }
  }

  bool get _isAuthorized {
    final pinned = widget.pluginHub.installedManifestFor(_plugin);
    return pinned != null &&
        pinned.version == _plugin.version &&
        pinned.sha256 == _plugin.sha256 &&
        widget.pluginHub.isVisible(pinned) &&
        widget.pluginHub.isPluginInstalled(pinned) &&
        widget.pluginHub.isPluginEnabled(pinned);
  }

  void _onHubChanged() {
    if (!mounted) return;
    if (widget.pluginHub.catalogRevision == _lastCatalogRevision &&
        widget.pluginHub.visibilityRevision == _lastVisibilityRevision) {
      return;
    }
    _lastCatalogRevision = widget.pluginHub.catalogRevision;
    _lastVisibilityRevision = widget.pluginHub.visibilityRevision;
    final pinned = widget.pluginHub.installedManifestFor(_plugin);
    final changed = pinned != null &&
        (pinned.version != _plugin.version || pinned.sha256 != _plugin.sha256);
    if (changed) {
      _plugin = pinned;
      if (!_supportsMode(_plugin, _mode)) {
        _mode = _plugin.supportsPopular
            ? ExtensionBrowseMode.popular
            : (_plugin.supportsLatest
                ? ExtensionBrowseMode.latest
                : ExtensionBrowseMode.search);
        _searchBarOpen = _mode == ExtensionBrowseMode.search;
      }
      if (!_supportsMode(_plugin, _lastNonSearchMode)) {
        _lastNonSearchMode = _plugin.supportsPopular
            ? ExtensionBrowseMode.popular
            : (_plugin.supportsLatest
                ? ExtensionBrowseMode.latest
                : ExtensionBrowseMode.search);
      }
    }
    if (!_isAuthorized) {
      _searchDebounce?.cancel();
      _cancelInFlight('revoked');
      _loadGeneration++;
      _guoappLoadSeq++;
      _guoappManifest = null;
      _guoappManifestLookupKey = null;
      setState(() {
        _revoked = true;
        _loading = false;
        _loadingMore = false;
        _hasNextPage = false;
        _error = null;
        _errorFailure = null;
        _items.clear();
        _seenMediaIds.clear();
      });
    } else if (_revoked || changed) {
      setState(() => _revoked = false);
      _syncGuoappManifestLoad();
      _scheduleRecordSourceUsed();
      unawaited(_loadPage(reset: true));
    } else {
      _syncGuoappManifestLoad();
      setState(() {});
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
      _cancelInFlight('revoked');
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

    if (_mode == ExtensionBrowseMode.search &&
        (_activeQuery.isEmpty || _guoappLacksSearch)) {
      _cancelInFlight(
        _guoappLacksSearch ? 'search_unsupported' : 'empty_query',
      );
      _loadGeneration++;
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          _hasNextPage = false;
          _error = null;
          _errorFailure = null;
          _items.clear();
          _seenMediaIds.clear();
        });
      }
      return;
    }

    if (!_supportsMode(_plugin, _mode)) {
      _mode = _plugin.supportsPopular
          ? ExtensionBrowseMode.popular
          : (_plugin.supportsLatest
              ? ExtensionBrowseMode.latest
              : ExtensionBrowseMode.search);
      _searchBarOpen = _mode == ExtensionBrowseMode.search;
      if (_mode == ExtensionBrowseMode.search && _activeQuery.isEmpty) {
        if (mounted) setState(() {});
        return;
      }
    }

    if (reset) {
      _cancelInFlight('superseded');
    }
    final token = CancelToken();
    _activeCancelToken = token;
    final generation = reset ? ++_loadGeneration : _loadGeneration;
    final targetPage = reset ? 1 : _page + 1;
    final querySnapshot = _activeQuery;
    final modeSnapshot = _mode;

    setState(() {
      if (reset) {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _errorFailure = null;
        _page = 1;
        _hasNextPage = false;
        _items.clear();
        _seenMediaIds.clear();
      } else {
        _loadingMore = true;
        _error = null;
        _errorFailure = null;
      }
    });

    try {
      final MediaPageResult result;
      switch (modeSnapshot) {
        case ExtensionBrowseMode.popular:
          result = await widget.pluginHub.browsePopular(
            _plugin,
            page: targetPage,
            cancelToken: token,
          );
        case ExtensionBrowseMode.latest:
          result = await widget.pluginHub.browseLatest(
            _plugin,
            page: targetPage,
            cancelToken: token,
          );
        case ExtensionBrowseMode.search:
          result = await widget.pluginHub.searchPluginPage(
            _plugin,
            querySnapshot,
            page: targetPage,
            cancelToken: token,
          );
      }
      if (!mounted ||
          token.isCancelled ||
          generation != _loadGeneration ||
          !_isAuthorized) {
        return;
      }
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
        _errorFailure = null;
      });
    } on PluginHubException catch (e) {
      if (!mounted || token.isCancelled || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.message;
        _errorFailure = e.failure;
      });
    } catch (e) {
      if (!mounted ||
          token.isCancelled ||
          generation != _loadGeneration ||
          (e is DioException && CancelToken.isCancel(e)) ||
          (e is StateError && e.message == 'Plugin call cancelled')) {
        return;
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = PluginHubController.formatPluginError(e);
        _errorFailure = PluginHubController.classifyPluginFailure(e);
      });
    } finally {
      if (identical(_activeCancelToken, token)) {
        _activeCancelToken = null;
      }
    }
  }

  Future<void> _openSourceSettings() async {
    if (_revoked || !_isAuthorized) return;
    await showSourceSettingsSheet(
      context,
      plugin: _plugin,
      pluginHub: widget.pluginHub,
      onWebViewCompleted: () {
        if (mounted && !_revoked && _isAuthorized) {
          unawaited(_loadPage(reset: true));
        }
      },
    );
  }

  Future<void> _openWebViewAndRetry() async {
    if (_openingWebView || _revoked || !_isAuthorized) return;
    setState(() => _openingWebView = true);
    try {
      final result = await widget.pluginHub.openSourceInWebView(_plugin);
      if (!mounted || _revoked || !_isAuthorized) return;
      if (result.status == SiteWebViewStatus.completed) {
        unawaited(_loadPage(reset: true));
      } else if (result.status == SiteWebViewStatus.unavailable) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('当前平台暂不支持内置浏览器')),
        );
      } else if (result.status == SiteWebViewStatus.error) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(result.errorMessage ?? '无法打开内置浏览器，请检查站点地址'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingWebView = false);
    }
  }

  void _switchMode(ExtensionBrowseMode next) {
    if (_mode == next) return;
    _searchDebounce?.cancel();
    setState(() {
      _mode = next;
      if (next == ExtensionBrowseMode.search) {
        _searchBarOpen = true;
      } else {
        _lastNonSearchMode = next;
      }
    });
    if (next == ExtensionBrowseMode.search && _activeQuery.isEmpty) {
      _cancelInFlight('mode_search_idle');
      _loadGeneration++;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _hasNextPage = false;
        _error = null;
        _errorFailure = null;
        _items.clear();
        _seenMediaIds.clear();
      });
      _searchFocusNode.requestFocus();
      return;
    }
    unawaited(_loadPage(reset: true));
  }

  void _toggleSearchBar() {
    if (_revoked) return;
    if (_searchBarOpen) {
      _searchDebounce?.cancel();
      final hadText = _searchCtrl.text.isNotEmpty;
      _searchCtrl.clear();
      _activeQuery = '';
      if (_lastNonSearchMode != ExtensionBrowseMode.search &&
          _supportsMode(_plugin, _lastNonSearchMode)) {
        setState(() {
          _searchBarOpen = false;
          _mode = _lastNonSearchMode;
        });
        unawaited(_loadPage(reset: true));
      } else if (hadText) {
        unawaited(_loadPage(reset: true));
      } else {
        setState(() => _searchBarOpen = false);
      }
      return;
    }
    setState(() {
      _searchBarOpen = true;
      _mode = ExtensionBrowseMode.search;
    });
    if (_activeQuery.isEmpty) {
      _cancelInFlight('open_search_idle');
      _loadGeneration++;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _hasNextPage = false;
        _error = null;
        _errorFailure = null;
        _items.clear();
        _seenMediaIds.clear();
      });
    }
    _searchFocusNode.requestFocus();
  }

  void _onSearchChanged(String raw) {
    final trimmed = raw.trim();
    _searchDebounce?.cancel();
    if (_mode != ExtensionBrowseMode.search) {
      setState(() => _mode = ExtensionBrowseMode.search);
    }
    if (trimmed.isEmpty) {
      _activeQuery = '';
      unawaited(_loadPage(reset: true));
      return;
    }
    _searchDebounce = Timer(_searchDebounceDuration, () {
      if (!mounted || _revoked) return;
      _activeQuery = trimmed;
      unawaited(_loadPage(reset: true));
    });
    setState(() {});
  }

  void _onSearchSubmitted(String raw) {
    _searchDebounce?.cancel();
    final trimmed = raw.trim();
    setState(() {
      _mode = ExtensionBrowseMode.search;
      _searchBarOpen = true;
      _activeQuery = trimmed;
    });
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
        year: detail.year,
        status: detail.status ?? '',
        tags: detail.tags,
        duration: Duration.zero,
        coverUrl: detail.cover.isNotEmpty ? detail.cover : item.cover,
        coverHeaders: detail.coverHeaders.isNotEmpty
            ? detail.coverHeaders
            : inheritedCoverHeaders(
                item.cover,
                detail.cover,
                item.coverHeaders,
              ),
        coverTransform: detail.coverTransform ??
            inheritedCoverTransform(
              item.cover,
              detail.cover,
              item.coverTransform,
            ),
        lines: detail.lines,
        sourceLang: _plugin.lang,
        sourceIsAdult: widget.pluginHub.isEffectivelyAdult(_plugin),
      );
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VideoDetailPage(
            item: catalogItem,
            pluginHub: widget.pluginHub,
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

  Map<ExtensionBrowseMode, Widget> _buildModeSegmentChildren({
    required bool compact,
  }) {
    Widget labelRow(Key key, IconData icon, String text) {
      if (compact) {
        return Text(text, key: key);
      }
      return Row(
        key: key,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15),
          const SizedBox(width: 5),
          Text(text),
        ],
      );
    }

    return {
      if (_plugin.supportsPopular)
        ExtensionBrowseMode.popular: labelRow(
          const ValueKey('extension_browse_tab_popular'),
          Icons.local_fire_department_outlined,
          '热门',
        ),
      if (_plugin.supportsLatest)
        ExtensionBrowseMode.latest: labelRow(
          const ValueKey('extension_browse_tab_latest'),
          Icons.schedule_rounded,
          '最新',
        ),
      ExtensionBrowseMode.search: labelRow(
        const ValueKey('extension_browse_tab_search'),
        Icons.search_rounded,
        '搜索',
      ),
    };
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

    return Scaffold(
      key: const ValueKey('extension_browse_page'),
      appBar: AppBar(
        leading: IconButton(
          key: const ValueKey('extension_browse_back_btn'),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: LayoutBuilder(
          builder: (context, constraints) {
            final maxBadgeWidth =
                (constraints.maxWidth * 0.52).clamp(0.0, 140.0);
            return Row(
              children: [
                Flexible(
                  child: Text(
                    _revoked ? '扩展浏览' : _plugin.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!_revoked && maxBadgeWidth >= 48) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxBadgeWidth),
                    child: ExtensionMetaBadges.fromManifest(
                      _plugin,
                      showNsfw: widget.pluginHub.showNsfw,
                      isAdultOverride:
                          widget.pluginHub.isEffectivelyAdult(_plugin),
                      singleLine: true,
                      compact: true,
                      keyPrefix: 'browse',
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        actions: [
          if (!_revoked)
            IconButton(
              key: const ValueKey('extension_browse_search_toggle_btn'),
              tooltip: _searchBarOpen ? '收起源内搜索' : '源内搜索',
              onPressed: _toggleSearchBar,
              icon: Icon(
                _searchBarOpen ? Icons.search_off_rounded : Icons.search_rounded,
              ),
            ),
          if (!_revoked)
            IconButton(
              key: const ValueKey('extension_browse_settings_btn'),
              tooltip: '图源设置',
              onPressed: () => unawaited(_openSourceSettings()),
              icon: const Icon(Icons.tune_rounded),
            ),
          IconButton(
            key: const ValueKey('extension_browse_refresh_btn'),
            tooltip: '刷新',
            onPressed:
                _loading || _revoked ? null : () => _loadPage(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(CadenceTokens.hairlineWidth),
          child: AppleHairlineDivider(),
        ),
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
          final compactSegments = constraints.maxWidth < 400;
          final segmentChildren =
              _buildModeSegmentChildren(compact: compactSegments);
          final showSearchInput =
              _searchBarOpen || _mode == ExtensionBrowseMode.search;

          if (_revoked) {
            return SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: extraBottom),
                child: const KeyedSubtree(
                  key: ValueKey('extension_browse_revoked_notice'),
                  child: AppleEmptyState(
                    icon: Icons.block_rounded,
                    title: '该扩展已卸载或停用',
                    description: '已清空当前浏览缓存，请返回扩展库重新安装或启用。',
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
                  if (segmentChildren.length >= 2)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        sidePad,
                        12,
                        sidePad,
                        showSearchInput ? 10 : 12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: AppleSlidingSegmentedControl<ExtensionBrowseMode>(
                          key:
                              const ValueKey('extension_browse_mode_segmented'),
                          expand: constraints.maxWidth < 600,
                          groupValue: _mode,
                          children: segmentChildren,
                          onValueChanged: _switchMode,
                        ),
                      ),
                    )
                  else
                    const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  if (showSearchInput)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(sidePad, 0, sidePad, 12),
                      sliver: SliverToBoxAdapter(
                        child: AppleSearchField(
                          fieldKey:
                              const ValueKey('extension_browse_search_input'),
                          clearButtonKey: const ValueKey(
                            'extension_browse_search_clear_btn',
                          ),
                          controller: _searchCtrl,
                          focusNode: _searchFocusNode,
                          hintText: '在「${_plugin.name}」内搜索作品…',
                          onChanged: _onSearchChanged,
                          onSubmitted: _onSearchSubmitted,
                        ),
                      ),
                    ),
                  if (_mode == ExtensionBrowseMode.search &&
                      _guoappLacksSearch &&
                      !_loading &&
                      _items.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          sidePad,
                          20,
                          sidePad,
                          24 + extraBottom,
                        ),
                        child: KeyedSubtree(
                          key: const ValueKey(
                            'extension_browse_guoapp_no_search_notice',
                          ),
                          child: AppleEmptyState(
                            icon: Icons.info_outline_rounded,
                            title: '不支持源内搜索',
                            description: '该小果源未声明搜索能力，建议浏览热门或最新',
                            primaryAction: _plugin.supportsPopular
                                ? FilledButton(
                                    key: const ValueKey(
                                      'extension_browse_no_search_go_popular_btn',
                                    ),
                                    onPressed: () => _switchMode(
                                      ExtensionBrowseMode.popular,
                                    ),
                                    child: const Text('浏览热门'),
                                  )
                                : null,
                            secondaryAction: _plugin.supportsLatest
                                ? OutlinedButton(
                                    key: const ValueKey(
                                      'extension_browse_no_search_go_latest_btn',
                                    ),
                                    onPressed: () => _switchMode(
                                      ExtensionBrowseMode.latest,
                                    ),
                                    child: const Text('浏览最新'),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    )
                  else if (_mode == ExtensionBrowseMode.search &&
                      _activeQuery.isEmpty &&
                      !_loading)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            sidePad,
                            16,
                            sidePad,
                            24 + extraBottom,
                          ),
                          child: Text(
                            '输入关键词以在当前内容源内搜索',
                            key: const ValueKey('extension_browse_search_idle'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (_loading && _items.isEmpty)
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
                          child: _errorFailure != null &&
                                  SiteChallengeBanner.isStructuredBannerFailure(
                                    _errorFailure!,
                                  )
                              ? SiteChallengeBanner(
                                  failure: _errorFailure!,
                                  sourceName: _plugin.name,
                                  busy: _openingWebView,
                                  onOpenWebView: () =>
                                      unawaited(_openWebViewAndRetry()),
                                  onOpenSettings: () =>
                                      unawaited(_openSourceSettings()),
                                  onRetry: () => _loadPage(reset: true),
                                )
                              : Container(
                                  key: const ValueKey('extension_browse_error'),
                                  constraints:
                                      const BoxConstraints(maxWidth: 440),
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
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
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
                          _mode == ExtensionBrowseMode.search
                              ? '未找到与「$_activeQuery」相关的作品'
                              : '暂无${_mode.label}内容',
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
