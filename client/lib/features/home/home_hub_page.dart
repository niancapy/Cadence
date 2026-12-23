import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_config.dart';
import '../../../core/comic/comic_models.dart';
import '../../../core/player/local_history_store.dart';
import '../../../core/player/local_player_controller.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/plugin_repository_service.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/space_api_client.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../comic/comic_detail_page.dart';
import '../comic/comic_hub_controller.dart';
import '../comic/comic_library.dart';
import '../comic/connected_comic_reader.dart';
import '../comic/comic_reader_adapter.dart';
import '../comic/comic_reader_page.dart';
import '../comic/comic_ui_models.dart';
import '../comic/widgets/comic_cover_art.dart';
import '../comic/widgets/comic_shelf_section.dart';
import '../plugins/plugin_hub_controller.dart';
import '../watch_room/watch_page.dart';
import 'solo_history_controller.dart';
import 'video_detail_page.dart';
import 'widgets/mihon_poster_card.dart';
import 'widgets/plugin_hub_sheet.dart';
import 'widgets/solo_hero_section.dart';
import 'widgets/space_cards.dart';

enum _HomeTab { discover, together, sources, settings }

/// Media category filter inside the unified「发现」view.
enum DiscoveryMediaFilter { all, video, comic, favorites }

class HomeHubPage extends StatefulWidget {
  final LocalPlayerController localPlayer;
  final SyncSessionController syncSession;
  final String deviceId;
  final SpaceApiClient? apiClient;
  final DuoSpaceSummary? initialDuoSummary;
  final LocalHistoryStore? historyStore;
  final PluginHubController? pluginHub;
  final PluginRepositoryService? pluginRepositoryService;
  final String? initialServerUrl;
  final WidgetBuilder? videoSurfaceBuilder;
  final CadenceThemeController? themeController;

  /// Optional comic bookshelf & search controller (Wave 5/6 integration hook).
  final ComicHubController? comicHub;

  /// Initial segment shown inside the unified「发现」tab (`全部` by default).
  final DiscoveryMediaFilter initialDiscoveryFilter;

  /// Optional override when opening a comic's detail page.
  final ValueChanged<ComicShelfEntry>? onOpenComicDetail;

  /// Optional override when jumping straight into the comic reader.
  final void Function(
    ComicShelfEntry comic, {
    ComicChapterItem? chapter,
    int? pageIndex,
  })? onOpenComicReader;

  /// Optional custom comic reader canvas builder passed through to
  /// [ComicReaderPage] (supports Red Line 1 tests and integration hooks).
  final WidgetBuilder? comicCanvasBuilder;

  const HomeHubPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
    this.apiClient,
    this.initialDuoSummary,
    this.historyStore,
    this.pluginHub,
    this.pluginRepositoryService,
    this.initialServerUrl,
    this.videoSurfaceBuilder,
    this.themeController,
    this.comicHub,
    this.initialDiscoveryFilter = DiscoveryMediaFilter.all,
    this.onOpenComicDetail,
    this.onOpenComicReader,
    this.comicCanvasBuilder,
  });

  @override
  State<HomeHubPage> createState() => _HomeHubPageState();
}

class _HomeHubPageState extends State<HomeHubPage> {
  static const _serverUrlPrefKey = 'cadence_sync_server_url_v1';
  static const _nicknamePrefKey = 'cadence_sync_nickname_v1';
  static const _favoriteVideosPrefKey = 'cadence_favorite_videos_v1';
  static const _defaultReadingModePrefKey = 'cadence_default_reading_mode_v1';
  static const _defaultCornerBadgePrefKey = 'cadence_default_corner_badge_v1';
  static const _gridDensityPrefKey = 'cadence_grid_density_v1';

  late final SpaceApiClient _api;
  late final SoloHistoryController _historyController;
  PluginHubController? _ownedPluginHub;
  late final PluginHubController _pluginHub;
  ComicHubController? _ownedComicHub;
  late final ComicHubController _comicHub;
  final _searchCtrl = TextEditingController();
  final _searchFocusNode = FocusNode(debugLabel: 'home_inline_search');

  late String _serverUrl;
  String _nickname = '念念';
  SharedMediaDescriptor? _savedSoloMedia;
  List<SoloHistoryEntry> _recentHistory = const [];
  final ValueNotifier<List<SoloHistoryEntry>> _historyNotifier =
      ValueNotifier<List<SoloHistoryEntry>>(const []);
  Set<String> _favoriteVideoIds = <String>{};
  DuoSpaceSummary? _boundDuo;
  SpaceCredentials? _lastDuoCreds;
  SpaceCredentials? _lastPartyCreds;

  bool _busy = false;
  String? _duoError;
  String? _partyError;
  _HomeTab _activeTab = _HomeTab.discover;
  late DiscoveryMediaFilter _discoveryFilter;
  DiscoverySortOrder _sortOrder = DiscoverySortOrder.recent;
  CadenceGridDensity _gridDensity = CadenceGridDensity.comfortable;
  bool _railExpanded = true;
  bool _searchExpanded = false;
  String _externalSearchQuery = '';
  ComicReadingMode _preferredReadingMode = ComicReadingMode.webtoon;
  bool _savingReadingMode = false;
  bool _preferredCornerBadge = true;

  // Multi-source Home search state (external/local plugins + partial/all failures)
  int _lastObservedCatalogRevision = 0;
  bool _needsDiscoverSearchRefresh = false;
  bool _homeExternalSearching = false;
  List<PluginSearchHit> _homeExternalHits = const [];
  List<PluginHubSearchFailure> _homePartialFailures = const [];
  bool _homePartialBannerDismissed = false;
  String? _homeSearchError;
  String? _homeDetailError;
  int _homeSearchGeneration = 0;

  @override
  void initState() {
    super.initState();
    _discoveryFilter = widget.initialDiscoveryFilter;
    _serverUrl = widget.initialServerUrl ?? AppConfig.defaultServerUrl;
    _api = widget.apiClient ??
        SpaceApiClient(
            credentialsStore: widget.syncSession.credentialsStore,
            supportsComics: widget.syncSession.localComic != null);
    _boundDuo = widget.initialDuoSummary;
    _historyController = SoloHistoryController(
      historyStore: widget.historyStore ?? widget.localPlayer.historyStore,
    );

    if (widget.pluginHub != null) {
      _pluginHub = widget.pluginHub!;
    } else {
      _ownedPluginHub = PluginHubController(
        repositoryService: widget.pluginRepositoryService ??
            widget.syncSession.pluginRepository,
      );
      _pluginHub = _ownedPluginHub!;
      unawaited(_pluginHub.loadSavedRepositories());
    }
    if (widget.comicHub != null) {
      _comicHub = widget.comicHub!;
    } else {
      _ownedComicHub = ComicHubController();
      _comicHub = _ownedComicHub!;
    }
    _lastObservedCatalogRevision = _pluginHub.catalogRevision;
    _pluginHub.addListener(_onDependencyChanged);
    widget.themeController?.addListener(_onDependencyChanged);
    widget.syncSession.localComic?.addListener(_onLocalComicChanged);

    unawaited(_loadPreferences());
    unawaited(_refreshSoloHistory());
  }

  @override
  void didUpdateWidget(covariant HomeHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeController != widget.themeController) {
      oldWidget.themeController?.removeListener(_onDependencyChanged);
      widget.themeController?.addListener(_onDependencyChanged);
    }
    if (oldWidget.syncSession.localComic != widget.syncSession.localComic) {
      oldWidget.syncSession.localComic?.removeListener(_onLocalComicChanged);
      widget.syncSession.localComic?.addListener(_onLocalComicChanged);
    }
  }

  static ComicReadingMode _readingModeFromLayout(ComicLayout layout) =>
      switch (layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        ComicLayout.leftToRight ||
        ComicLayout.rightToLeft =>
          ComicReadingMode.singlePage,
      };

  ComicReadingMode get _effectiveReadingMode {
    final localComic = widget.syncSession.localComic;
    if (!_savingReadingMode && localComic != null) {
      return _readingModeFromLayout(localComic.settings.layout);
    }
    return _preferredReadingMode;
  }

  void _onLocalComicChanged() {
    if (!mounted || _savingReadingMode) return;
    final localComic = widget.syncSession.localComic;
    if (localComic == null) return;
    final synced = _readingModeFromLayout(localComic.settings.layout);
    if (_preferredReadingMode != synced) {
      setState(() => _preferredReadingMode = synced);
    }
  }

  void _onDependencyChanged() {
    if (!mounted) return;
    final currentRevision = _pluginHub.catalogRevision;
    if (currentRevision != _lastObservedCatalogRevision) {
      _lastObservedCatalogRevision = currentRevision;
      _homeSearchGeneration++;
      _homeExternalSearching = false;
      _homeExternalHits = const [];
      _homePartialFailures = const [];
      _homeSearchError = null;
      _comicHub.cancelSearch();
      final hasActiveDiscoverQuery = _searchCtrl.text.trim().isNotEmpty &&
          _discoveryFilter != DiscoveryMediaFilter.favorites;
      if (_activeTab == _HomeTab.discover) {
        _needsDiscoverSearchRefresh = false;
        if (hasActiveDiscoverQuery) {
          _triggerSearchForActiveFilter(_searchCtrl.text);
        }
      } else {
        _needsDiscoverSearchRefresh = hasActiveDiscoverQuery;
      }
    }
    setState(() {});
  }

  void _selectTab(_HomeTab next) {
    if (_activeTab == next) return;
    setState(() => _activeTab = next);
    if (next == _HomeTab.discover) {
      final query = _searchCtrl.text.trim();
      if (query.isNotEmpty &&
          _discoveryFilter != DiscoveryMediaFilter.favorites) {
        final comicNeedsSync =
            (_discoveryFilter == DiscoveryMediaFilter.comic ||
                    _discoveryFilter == DiscoveryMediaFilter.all) &&
                _comicHub.lastRemoteQuery.toLowerCase() != query.toLowerCase();
        if (_needsDiscoverSearchRefresh || comicNeedsSync) {
          _needsDiscoverSearchRefresh = false;
          _triggerSearchForActiveFilter(_searchCtrl.text);
        }
      } else {
        _needsDiscoverSearchRefresh = false;
      }
    }
  }

  void _invalidateExternalSearch() {
    _homeSearchGeneration++;
    _needsDiscoverSearchRefresh = false;
    _homeExternalSearching = false;
    _homeExternalHits = const [];
    _homePartialFailures = const [];
    _homePartialBannerDismissed = false;
    _homeSearchError = null;
    _externalSearchQuery = '';
    _comicHub.cancelSearch();
  }

  void _triggerSearchForActiveFilter(String query) {
    switch (_discoveryFilter) {
      case DiscoveryMediaFilter.comic:
        _externalSearchQuery = query.trim();
        unawaited(_comicHub.search(query));
      case DiscoveryMediaFilter.video:
        _externalSearchQuery = query.trim();
        unawaited(_runHomeAggregatedSearch(query));
      case DiscoveryMediaFilter.all:
        _externalSearchQuery = query.trim();
        unawaited(_runHomeAggregatedSearch(query));
        unawaited(_comicHub.search(query));
      case DiscoveryMediaFilter.favorites:
        // Favorites search is strictly local-only; never dispatch to external plugins
        // and never expose the local filter term to the Sources tab.
        _invalidateExternalSearch();
    }
  }

  void _expandSearch() {
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _collapseSearch({bool clear = true}) {
    if (clear && _searchCtrl.text.isNotEmpty) {
      _searchCtrl.clear();
      _invalidateExternalSearch();
      if (_discoveryFilter != DiscoveryMediaFilter.favorites) {
        unawaited(_runHomeAggregatedSearch(''));
      }
    }
    _searchFocusNode.unfocus();
    setState(() => _searchExpanded = false);
  }

  Future<void> _runHomeAggregatedSearch(String rawQuery) async {
    final query = rawQuery.trim();
    final generation = ++_homeSearchGeneration;
    if (query.isEmpty) {
      if (mounted) {
        setState(() {
          _homeExternalSearching = false;
          _homeExternalHits = const [];
          _homePartialFailures = const [];
          _homePartialBannerDismissed = false;
          _homeSearchError = null;
          _homeDetailError = null;
        });
      }
      return;
    }

    final enabledNonBuiltIn = _pluginHub.enabledVideoPlugins
        .where((p) => !PluginHubController.isBuiltInPlugin(p))
        .toList();
    if (enabledNonBuiltIn.isEmpty && _pluginHub.onSearchPlugin == null) {
      if (mounted) {
        setState(() {
          _homeExternalSearching = false;
          _homeExternalHits = const [];
          _homePartialFailures = const [];
          _homePartialBannerDismissed = false;
          _homeSearchError = null;
          _homeDetailError = null;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _homeExternalSearching = true;
        _homePartialBannerDismissed = false;
        _homeSearchError = null;
        _homeDetailError = null;
      });
    }

    final result = await _pluginHub.searchEnabled(query);
    if (!mounted || generation != _homeSearchGeneration) return;
    if (result.allFailed) {
      setState(() {
        _homeExternalSearching = false;
        _homeExternalHits = const [];
        _homePartialFailures = const [];
        _homeSearchError = result.failures.first.message;
      });
      return;
    }
    final externalOnly = result.hits
        .where((h) => !PluginHubController.isBuiltInPlugin(h.plugin))
        .toList();
    setState(() {
      _homeExternalSearching = false;
      _homeExternalHits = externalOnly;
      _homePartialFailures =
          result.hasPartialFailure ? result.failures : const [];
      _homeSearchError = null;
    });
  }

  Future<void> _openExternalHitFromHome(PluginSearchHit hit) async {
    if (mounted && _homeDetailError != null) {
      setState(() => _homeDetailError = null);
    }
    try {
      final detail = await _pluginHub.getDetail(hit.plugin, hit.item.mediaId);
      if (!mounted) return;
      if (detail.lines.isEmpty || detail.lines.first.episodes.isEmpty) {
        const msg = '该影片暂无可播线路或剧集';
        setState(() => _homeDetailError = msg);
        _showSnack(msg);
        return;
      }
      final ep = detail.lines.first.episodes.first;
      final descriptor = SharedMediaDescriptor(
        pluginId: hit.plugin.id,
        repoUrl: hit.plugin.repoUrl,
        mediaId: hit.item.mediaId,
        lineIndex: 0,
        epId: ep.epId,
        title: detail.title.isNotEmpty ? detail.title : hit.item.title,
        episodeTitle: ep.title,
      );
      await _openSolo(descriptor, lines: detail.lines);
    } catch (e) {
      if (!mounted) return;
      final msg = '加载影片详情失败：${PluginHubController.formatPluginError(e)}';
      setState(() => _homeDetailError = msg);
      _showSnack(msg);
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final localComic = widget.syncSession.localComic;
    if (localComic != null) {
      try {
        await localComic.store.load();
      } on Object {
        // Ignore corrupted comic store here; reader surfaces recovery cleanly.
      }
    }
    if (!mounted) return;
    final storedServer = prefs.getString(_serverUrlPrefKey);
    final storedNick = prefs.getString(_nicknamePrefKey);
    final storedFavVideos = prefs.getStringList(_favoriteVideosPrefKey);
    final storedReadingMode = prefs.getString(_defaultReadingModePrefKey);
    final storedCornerBadge = prefs.getBool(_defaultCornerBadgePrefKey);
    final storedGridDensity = prefs.getString(_gridDensityPrefKey);
    final ComicReadingMode resolvedReadingMode;
    if (localComic != null) {
      resolvedReadingMode = switch (localComic.settings.layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        ComicLayout.leftToRight ||
        ComicLayout.rightToLeft =>
          ComicReadingMode.singlePage,
      };
    } else if (storedReadingMode != null) {
      resolvedReadingMode = ComicReadingMode.values
              .where((m) => m.name == storedReadingMode)
              .firstOrNull ??
          ComicReadingMode.webtoon;
    } else {
      resolvedReadingMode = _preferredReadingMode;
    }
    setState(() {
      if (storedServer != null && widget.initialServerUrl == null) {
        _serverUrl = storedServer;
      }
      if (storedNick != null && storedNick.isNotEmpty) {
        _nickname = storedNick;
      }
      if (storedFavVideos != null) {
        _favoriteVideoIds = storedFavVideos.toSet();
      }
      _preferredReadingMode = resolvedReadingMode;
      if (storedCornerBadge != null) {
        _preferredCornerBadge = storedCornerBadge;
      }
      if (storedGridDensity != null) {
        _gridDensity = CadenceGridDensity.parse(storedGridDensity);
      }
    });
    await _refreshDuo(widget.initialServerUrl ?? storedServer);
  }

  Future<void> _toggleVideoFavorite(String mediaId) async {
    final next = Set<String>.from(_favoriteVideoIds);
    if (!next.remove(mediaId)) {
      next.add(mediaId);
    }
    setState(() => _favoriteVideoIds = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoriteVideosPrefKey, next.toList());
  }

  Future<void> _setPreferredReadingMode(ComicReadingMode mode) async {
    setState(() {
      _preferredReadingMode = mode;
      _savingReadingMode = true;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_defaultReadingModePrefKey, mode.name);
    final localComic = widget.syncSession.localComic;
    if (localComic != null) {
      final current = localComic.settings;
      final nextLayout = switch (mode) {
        ComicReadingMode.webtoon => ComicLayout.strip,
        ComicReadingMode.doublePage => ComicLayout.spread,
        ComicReadingMode.singlePage => current.layout == ComicLayout.rightToLeft
            ? ComicLayout.rightToLeft
            : ComicLayout.leftToRight,
      };
      try {
        await localComic.setPreferences(
          ComicPreferences(
            layout: nextLayout,
            fit: current.fit,
            singleCover: current.singleCover,
          ),
        );
      } on Object catch (error) {
        _showSnack('阅读偏好保存失败（${error.runtimeType}）');
      } finally {
        _savingReadingMode = false;
        if (mounted) {
          setState(
            () => _preferredReadingMode =
                _readingModeFromLayout(localComic.settings.layout),
          );
        }
      }
    } else {
      _savingReadingMode = false;
    }
  }

  Future<void> _setPreferredCornerBadge(bool show) async {
    setState(() => _preferredCornerBadge = show);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_defaultCornerBadgePrefKey, show);
  }

  Future<void> _setGridDensity(CadenceGridDensity density) async {
    if (_gridDensity == density) return;
    setState(() => _gridDensity = density);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_gridDensityPrefKey, density.name);
  }

  SharedMediaDescriptor _resumeDescriptorForVideo(LocalCatalogItem item) {
    for (final entry in _recentHistory) {
      final d = entry.descriptor;
      if (d.mediaId == item.descriptor.mediaId &&
          d.pluginId == item.descriptor.pluginId &&
          d.repoUrl == item.descriptor.repoUrl) {
        return d;
      }
    }
    return item.descriptor;
  }

  bool _isVideoSourceEnabled(SharedMediaDescriptor descriptor) {
    if (descriptor.pluginId == PluginHubController.builtInDemoManifest.id &&
        descriptor.repoUrl.isEmpty) {
      return _pluginHub
          .isPluginEnabled(PluginHubController.builtInDemoManifest);
    }
    final match = _pluginHub.allPlugins
        .where(
          (p) =>
              p.id == descriptor.pluginId && p.repoUrl == descriptor.repoUrl,
        )
        .firstOrNull;
    if (match == null) return true;
    return _pluginHub.isPluginEnabled(match);
  }

  Future<void> _openVideoDetail(LocalCatalogItem item) async {
    final matching = _recentHistory
        .where(
          (e) =>
              e.descriptor.mediaId == item.descriptor.mediaId &&
              e.descriptor.pluginId == item.descriptor.pluginId &&
              e.descriptor.repoUrl == item.descriptor.repoUrl,
        )
        .toList();
    final lastEntry = matching.firstOrNull;
    final watchedEpIds = matching.map((e) => e.descriptor.epId).toSet();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoDetailPage(
          item: item,
          initialFavorited: _favoriteVideoIds.contains(item.descriptor.mediaId),
          lastWatchedEpId: lastEntry?.descriptor.epId,
          watchedEpIds: watchedEpIds,
          historyListenable: _historyNotifier,
          onToggleFavorite: () =>
              unawaited(_toggleVideoFavorite(item.descriptor.mediaId)),
          onPlayEpisode: (desc, lines) {
            unawaited(_openSolo(desc, lines: lines));
          },
          onCoWatch: (desc, lines) {
            unawaited(_openSolo(desc, lines: lines, autoOpenHotPromote: true));
          },
        ),
      ),
    );
  }

  Future<void> _persistNicknameIfChanged(String candidate) async {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty || trimmed == _nickname) return;
    setState(() => _nickname = trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nicknamePrefKey, trimmed);
  }

  Future<void> _refreshDuo(String? server) async {
    final store = widget.syncSession.credentialsStore;
    if (store == null) return;
    final selectedServer = _serverUrl;
    try {
      final saved = await store.loadLatestDuo(serverBaseUrl: server);
      final party =
          await store.loadLatestParty(serverBaseUrl: server ?? selectedServer);
      if (!mounted || selectedServer != _serverUrl) return;
      if (party != null) setState(() => _lastPartyCreds = party.credentials);
      if (saved == null) return;
      final creds = saved.credentials;
      final media = saved.lastMedia;
      final session = widget.syncSession;
      final comic = session.activeCredentials?.spaceId == creds.spaceId
          ? session.comic.duoSnapshot ?? saved.lastComic
          : saved.lastComic;
      final pairing = session.activeCredentials?.spaceId == creds.spaceId &&
          session.activeCredentials?.serverBaseUrl == creds.serverBaseUrl &&
          !session.isRoomLocked;
      setState(() {
        _lastDuoCreds = creds;
        _boundDuo = DuoSpaceSummary(
          spaceId: creds.spaceId,
          spaceName: creds.spaceName.isEmpty ? '我们的二人影院' : creds.spaceName,
          isLocked: !pairing,
          inviteCode: pairing ? creds.inviteCode : null,
          isComic: comic != null,
          lastMediaTitle: comic == null
              ? media?.title ?? ''
              : comic.title.isEmpty
                  ? comic.book.mediaId
                  : comic.title,
          lastEpisodeTitle: comic == null
              ? media?.episodeTitle ?? ''
              : '${comic.chapterTitle} · 第 ${comic.position.pageIndex + 1} 页',
          lastPosMs: media?.startPositionMs ?? 0,
        );
      });
    } on FormatException {
      if (mounted) setState(() => _duoError = '本机双人空间记录损坏，无法读取续播进度');
    } on PlatformException {
      if (mounted) setState(() => _duoError = '无法读取双人空间记录，请稍后重试');
    }
  }

  Future<void> _refreshSoloHistory() async {
    final entries = await _historyController.loadEntries();
    if (mounted) {
      setState(() {
        _recentHistory = entries;
        _savedSoloMedia = entries.isNotEmpty ? entries.first.descriptor : null;
      });
      _historyNotifier.value = List<SoloHistoryEntry>.unmodifiable(entries);
    }
  }

  Future<void> _openSolo(
    SharedMediaDescriptor item, {
    List<PlayLine>? lines,
    bool autoOpenHotPromote = false,
  }) async {
    widget.syncSession.detachToSoloMode();
    await _historyController.recordWatch(item);
    await _refreshSoloHistory();
    if (!mounted) return;
    await _pushWatchPage(
      lines: lines,
      pendingMedia: item,
      autoOpenHotPromote: autoOpenHotPromote,
    );
    if (mounted) await _refreshSoloHistory();
  }

  Future<void> _pushWatchPage({
    List<PlayLine>? lines,
    SharedMediaDescriptor? pendingMedia,
    String? initialControlMode,
    ComicMedia? soloComic,
    SessionMode initialMode = SessionMode.solo,
    bool autoOpenHotPromote = false,
  }) async {
    _pluginHub.clearResolveState();
    final session = widget.syncSession;
    var reading = soloComic;
    // RED LINE 1 (P1-1 / R2 P1-2): Determine video persistence strictly by
    // whether THIS route itself has already returned the WatchPage child.
    // Cold-entering an unknown-type room from Home/Together MUST show the
    // neutral loading page until the first ROOM_SNAPSHOT arrives, never
    // flashing stale `localPlayer.currentMedia` from an earlier Solo session.
    // Once this route mounts WatchPage (e.g. Solo -> Duo/Party hot-promote),
    // `watchSurfaceMounted` becomes true and WatchPage + Video stay mounted.
    var watchSurfaceMounted = false;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnimatedBuilder(
          animation: session,
          builder: (context, child) {
            if (session.localComic != null) {
              if (session.comic.active) {
                reading = session.comic.media;
              } else if (!session.isSolo &&
                  session.hasRoomSnapshot &&
                  !session.comic.promoting) {
                reading = null;
              } else if (!session.isSolo &&
                  reading == null &&
                  !watchSurfaceMounted) {
                return Scaffold(
                    appBar: AppBar(title: Text(session.spaceName)),
                    body: const Center(child: CircularProgressIndicator()));
              }
              if (reading != null) {
                return ConnectedComicReader(
                    session: session,
                    hub: _comicHub,
                    api: _api,
                    deviceId: widget.deviceId,
                    media: reading!,
                    serverUrl:
                        session.activeCredentials?.serverBaseUrl ?? _serverUrl,
                    nickname: _nickname,
                    initialMode: initialMode,
                    showCornerPageBadge: _preferredCornerBadge,
                    onShowCornerPageBadgeChanged: (v) =>
                        unawaited(_setPreferredCornerBadge(v)),
                    onOpenSources: () {
                      Navigator.of(context).popUntil((route) => route.isFirst);
                      setState(() => _activeTab = _HomeTab.sources);
                    });
              }
            }
            watchSurfaceMounted = true;
            return child!;
          },
          child: WatchPage(
            localPlayer: widget.localPlayer,
            syncSession: widget.syncSession,
            deviceId: widget.deviceId,
            serverBaseUrl:
                widget.syncSession.activeCredentials?.serverBaseUrl ??
                    _serverUrl,
            nickname: _nickname,
            availableLines: lines,
            apiClient: _api,
            pluginHub: _pluginHub,
            pendingMedia: pendingMedia,
            initialControlMode: initialControlMode,
            videoSurfaceBuilder: widget.videoSurfaceBuilder,
            autoOpenHotPromote: autoOpenHotPromote,
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (reading != null && session.localComic != null) {
      final reader = session.localComic!;
      await reader.flush();
      if (!mounted) return;
      final current = reader.current;
      if (current != null) {
        final saved = comicFromMedia(current, reader.store[current.book]);
        _comicHub.applySavedProgress(
          saved,
          reader.pages.length,
          touchActivity: true,
        );
      }
      final latestMode = _readingModeFromLayout(reader.settings.layout);
      if (_preferredReadingMode != latestMode) {
        setState(() => _preferredReadingMode = latestMode);
      }
      if (session.isPartyRoom) _lastPartyCreds = session.activeCredentials;
    }
    if (session.isDuoPrivate && session.credentialsSaveError != null) {
      final creds = session.activeCredentials!;
      setState(() {
        _lastDuoCreds = creds;
        _boundDuo =
            DuoSpaceSummary(spaceId: creds.spaceId, spaceName: creds.spaceName);
        _duoError = '空间凭证保存失败，请重新连接重试';
      });
      return;
    }
    await _refreshDuo(session.isDuoPrivate
        ? session.activeCredentials!.serverBaseUrl
        : _lastDuoCreds?.serverBaseUrl ?? _serverUrl);
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 2200),
      ),
    );
  }

  Future<void> _copyCode(String code, {String label = '邀请码'}) async {
    await Clipboard.setData(ClipboardData(text: code));
    _showSnack('已复制$label ${CadenceTypography.formatRoomCode(code)}');
  }

  String _formatSpaceError(Object error, {required bool isDuo}) {
    String detail = error.toString();
    int? statusCode;
    if (error is DioException) {
      statusCode = error.response?.statusCode;
      final data = error.response?.data;
      if (data is Map) {
        final serverMsg = data['error'] ?? data['message'];
        if (serverMsg is String && serverMsg.trim().isNotEmpty) {
          detail = serverMsg.trim();
        }
      } else if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return '连接同步服务器超时，请检查地址或网络';
      } else if (error.type == DioExceptionType.connectionError) {
        return '无法连接同步服务器，请检查地址配置';
      }
    }

    final lower = detail.toLowerCase();
    if (statusCode == 423 || lower.contains('lock') || lower.contains('423')) {
      return isDuo ? '该私密空间已绑定满员并锁房' : '该放映厅已由房主锁房，暂不允许加入';
    }
    if (statusCode == 409 || lower.contains('full') || lower.contains('max')) {
      return isDuo ? '私密双人空间人数已满' : '该放映厅人数已达上限';
    }
    if (statusCode == 404 ||
        lower.contains('404') ||
        lower.contains('invalid') ||
        lower.contains('expired')) {
      return isDuo ? '邀请码无效或已失效，请核对后重试' : '房间码无效或已过期，请核对后重试';
    }
    return '连接失败：$detail';
  }

  bool _ensureServerConfigured({required bool isDuo}) {
    if (!isValidConfiguredServerUrl(_serverUrl)) {
      const msg = '尚未配置同步服务器，请点击右上角状态胶囊配置地址';
      setState(() {
        if (isDuo) {
          _duoError = msg;
        } else {
          _partyError = msg;
        }
      });
      return false;
    }
    return true;
  }

  Future<void> _createDuoSpace(DuoCreateConfig config) async {
    await _persistNicknameIfChanged(config.nickname);
    if (!_ensureServerConfigured(isDuo: true)) return;
    setState(() {
      _busy = true;
      _duoError = null;
    });
    try {
      final creds = await _api
          .createSpace(
            serverBaseUrl: _serverUrl.trim(),
            mode: SessionMode.duoPrivate,
            deviceId: widget.deviceId,
            nickname: _nickname.isEmpty ? '我' : _nickname,
            spaceName: config.spaceName,
          )
          .onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted) return;
      _lastDuoCreds = creds;
      _boundDuo = DuoSpaceSummary(
        spaceId: creds.spaceId,
        spaceName: creds.spaceName.isEmpty ? config.spaceName : creds.spaceName,
        partnerNickname: '等待伴侣加入',
        isLocked: false,
        inviteCode: creds.inviteCode,
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showSnack(
          '空间已创建 · 邀请码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
        );
      }
      await _pushWatchPage();
    } catch (e) {
      if (mounted) {
        setState(() => _duoError = _formatSpaceError(e, isDuo: true));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resumeBoundDuo() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _duoError = null;
    });
    try {
      final session = widget.syncSession;
      final creds = _lastDuoCreds;
      if (creds != null &&
          (session.credentialsStore == null ||
              (session.credentialsSaveError != null &&
                  session.activeCredentials == creds))) {
        session.attachSpace(creds);
      } else if (!await session.reconnectLatestDuo(
        serverBaseUrl: creds?.serverBaseUrl ?? _serverUrl,
      )) {
        if (mounted) setState(() => _duoError = '未找到双人空间凭证，请重新配对');
        return;
      }
      if (!mounted) return;
      await _pushWatchPage();
    } on FormatException {
      if (mounted) setState(() => _duoError = '本机双人空间记录损坏，无法恢复');
    } on PlatformException {
      if (mounted) setState(() => _duoError = '无法恢复双人空间，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinSpaceByCode(
    SpaceJoinConfig config, {
    required bool isDuo,
  }) async {
    await _persistNicknameIfChanged(config.nickname);
    if (!_ensureServerConfigured(isDuo: isDuo)) return;
    setState(() {
      _busy = true;
      if (isDuo) {
        _duoError = null;
      } else {
        _partyError = null;
      }
    });
    try {
      final creds = await _api
          .joinSpaceByCode(
            serverBaseUrl: _serverUrl.trim(),
            code: config.code,
            deviceId: widget.deviceId,
            nickname: _nickname.isEmpty ? '伙伴' : _nickname,
          )
          .onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted) return;
      if (creds.mode == SessionMode.duoPrivate) {
        _lastDuoCreds = creds;
        _boundDuo = DuoSpaceSummary(
          spaceId: creds.spaceId,
          spaceName: creds.spaceName.isEmpty ? '我们的二人影院' : creds.spaceName,
          partnerNickname: '伴侣',
          partnerOnline: true,
          isLocked: true,
        );
      } else {
        _lastPartyCreds = creds;
      }
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      await _pushWatchPage();
    } catch (e) {
      if (mounted) {
        setState(() {
          final msg = _formatSpaceError(e, isDuo: isDuo);
          if (isDuo) {
            _duoError = msg;
          } else {
            _partyError = msg;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createPartyRoom(PartyCreateConfig config) async {
    await _persistNicknameIfChanged(config.nickname);
    if (!_ensureServerConfigured(isDuo: false)) return;
    setState(() {
      _busy = true;
      _partyError = null;
    });
    try {
      final creds = await _api
          .createSpace(
            serverBaseUrl: _serverUrl.trim(),
            mode: SessionMode.partyRoom,
            deviceId: widget.deviceId,
            nickname: _nickname.isEmpty ? '房主' : _nickname,
            spaceName: config.spaceName,
            maxMembers: config.maxMembers,
            controlMode: config.initialControlMode,
          )
          .onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted) return;
      _lastPartyCreds = creds;
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showSnack(
          '放映厅已创建 · 房间码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
        );
      }
      await _pushWatchPage(initialControlMode: config.initialControlMode);
    } catch (e) {
      if (mounted) {
        setState(() => _partyError = _formatSpaceError(e, isDuo: false));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reenterLastParty() async {
    final creds = _lastPartyCreds;
    if (creds == null) return;
    widget.syncSession.attachSpace(creds);
    if (!mounted) return;
    await _pushWatchPage();
  }

  Future<void> _openSyncSettings() async {
    final result =
        await showCadenceFormModal<({String serverUrl, String nickname})>(
      context: context,
      builder: (_) => SyncConnectionDialog(
        initialServerUrl: _serverUrl,
        initialNickname: _nickname,
      ),
    );
    if (result != null && mounted) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_serverUrlPrefKey, result.serverUrl);
      if (result.nickname.isNotEmpty) {
        await prefs.setString(_nicknamePrefKey, result.nickname);
      }
      if (!mounted) return;
      setState(() {
        if (_serverUrl != result.serverUrl) {
          _lastDuoCreds = null;
          _lastPartyCreds = null;
          _boundDuo = null;
        }
        _serverUrl = result.serverUrl;
        if (result.nickname.isNotEmpty) _nickname = result.nickname;
        _duoError = null;
        _partyError = null;
      });
      await _refreshDuo(_serverUrl);
    }
  }

  @override
  void dispose() {
    widget.syncSession.localComic?.removeListener(_onLocalComicChanged);
    widget.themeController?.removeListener(_onDependencyChanged);
    _pluginHub.removeListener(_onDependencyChanged);
    _ownedPluginHub?.dispose();
    _ownedComicHub?.dispose();
    _historyNotifier.dispose();
    _searchFocusNode.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openComicDetail(ComicShelfEntry comic) async {
    if (widget.onOpenComicDetail != null) {
      widget.onOpenComicDetail!(comic);
      return;
    }
    try {
      comic = await _comicHub.loadDetail(comic);
    } on Object catch (error) {
      _showSnack('漫画目录加载失败，请检查漫画源（${error.runtimeType}）');
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicDetailPage(
          comic: comic,
          onOpenChapter: widget.syncSession.localComic == null
              ? null
              : (book, chapter,
                      {initialMode = SessionMode.solo, initialPageIndex = 0}) =>
                  unawaited(_openComicReader(book,
                      chapter: chapter,
                      pageIndex: initialPageIndex,
                      initialMode: initialMode)),
          hubController: _comicHub,
          readerCanvasBuilder: widget.comicCanvasBuilder,
          serverBaseUrl: _serverUrl,
          nickname: _nickname,
        ),
      ),
    );
  }

  Future<void> _openComicReader(
    ComicShelfEntry comic, {
    ComicChapterItem? chapter,
    int? pageIndex,
    SessionMode initialMode = SessionMode.solo,
  }) async {
    final targetChapter = chapter ?? comic.resumeChapter;
    if (widget.onOpenComicReader != null) {
      widget.onOpenComicReader!(
        comic,
        chapter: targetChapter,
        pageIndex: pageIndex ?? comic.lastPageIndex,
      );
      return;
    }
    if (targetChapter == null) {
      await _openComicDetail(comic);
      return;
    }
    if (widget.syncSession.localComic != null) {
      widget.syncSession.detachToSoloMode();
      if (widget.localPlayer.isPlaying) {
        await widget.localPlayer
            .runRemoteAction(widget.localPlayer.player.pause);
        if (!mounted) return;
      }
      await _pushWatchPage(
          soloComic: comic.mediaFor(
              targetChapter,
              pageIndex ?? comic.lastPageIndex,
              targetChapter.chapterId == comic.lastChapterId
                  ? comic.lastViewportRatio
                  : 0),
          initialMode: initialMode);
      return;
    }
    if (comic.hasProgress) {
      _comicHub.applySavedProgress(
        comic,
        comic.lastPageTotal > 0
            ? comic.lastPageTotal
            : (targetChapter.pageCount ?? 4),
        touchActivity: true,
      );
    }
    final adapter = ComicReaderAdapter(
      comic: comic,
      initialChapter: targetChapter,
      initialPageIndex: pageIndex ?? comic.lastPageIndex,
      initialReadingMode: _preferredReadingMode,
      showCornerPageBadge: _preferredCornerBadge,
      onShowCornerPageBadgeChanged: (v) =>
          unawaited(_setPreferredCornerBadge(v)),
      onUserViewportChanged: (chId, pageIdx, ratio) {
        _comicHub.recordReadingProgress(
          comic: comic,
          chapterId: chId,
          pageIndex: pageIdx,
          pageTotal: targetChapter.pageCount ?? 4,
          viewportRatio: ratio,
          markChapterRead: pageIdx >= ((targetChapter.pageCount ?? 4) - 1),
        );
      },
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicReaderPage(
          adapter: adapter,
          serverBaseUrl: _serverUrl,
          nickname: _nickname,
          canvasSurfaceBuilder: widget.comicCanvasBuilder,
          onOpenSources: () {
            Navigator.of(context).maybePop();
            setState(() => _activeTab = _HomeTab.sources);
          },
        ),
      ),
    );
    final updatedMode = adapter.readingMode;
    adapter.dispose();
    if (mounted && _preferredReadingMode != updatedMode) {
      unawaited(_setPreferredReadingMode(updatedMode));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasServerUrl = isValidConfiguredServerUrl(_serverUrl);
    final interceptBackForSearch =
        _activeTab == _HomeTab.discover && _searchExpanded;

    return PopScope(
      canPop: !interceptBackForSearch,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && interceptBackForSearch) {
          _collapseSearch(clear: true);
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 900;
          final isWideDesktop = constraints.maxWidth >= 1160;
          final isCompactLandscape = !isDesktop &&
              constraints.maxWidth >= 600 &&
              constraints.maxHeight < 500;
          final useSideRail = isDesktop || isCompactLandscape;

          return Scaffold(
            bottomNavigationBar: useSideRail ? null : _buildBottomNav(context),
            body: SafeArea(
              bottom: useSideRail,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (useSideRail) ...[
                    _buildNavigationRail(
                      context,
                      compact: isCompactLandscape,
                      canExpand: isWideDesktop,
                    ),
                    const VerticalDivider(width: 1, thickness: 1),
                  ],
                  Expanded(
                    child: _buildActiveView(
                      context: context,
                      isDesktop: isDesktop,
                      isCompactLandscape: isCompactLandscape,
                      hasServerUrl: hasServerUrl,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNavigationRail(
    BuildContext context, {
    bool compact = false,
    bool canExpand = false,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extended = !compact && canExpand && _railExpanded;
    final rail = NavigationRail(
      extended: extended,
      minWidth: compact ? 72 : 84,
      minExtendedWidth: 204,
      groupAlignment: compact ? 0.0 : -0.88,
      labelType:
          extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
      selectedIndex: _activeTab.index,
      onDestinationSelected: (index) => _selectTab(_HomeTab.values[index]),
      leading: compact
          ? null
          : extended
              ? SizedBox(
                  width: 180,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(6, 10, 0, 18),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: colorScheme.primary,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: colorScheme.onPrimary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Cadence',
                            style: theme.textTheme.titleMedium?.copyWith(
                              letterSpacing: -0.2,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('home_rail_expand_btn'),
                          tooltip: '收起侧栏',
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          onPressed: () =>
                              setState(() => _railExpanded = false),
                          icon: Icon(
                            Icons.menu_open_rounded,
                            size: 19,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 20),
                  child: Tooltip(
                    message: canExpand ? '展开侧栏' : 'Cadence',
                    child: InkWell(
                      key: canExpand
                          ? const ValueKey('home_rail_expand_btn')
                          : null,
                      borderRadius: BorderRadius.circular(11),
                      onTap: canExpand
                          ? () => setState(() => _railExpanded = true)
                          : null,
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: colorScheme.primary,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: colorScheme.onPrimary,
                          size: 22,
                        ),
                      ),
                    ),
                  ),
                ),
      trailing: compact
          ? null
          : Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    extended ? 12 : 0,
                    0,
                    extended ? 12 : 0,
                    16,
                  ),
                  child: _buildRailThemeControl(context, extended: extended),
                ),
              ),
            ),
      destinations: const [
        NavigationRailDestination(
          icon: Icon(Icons.explore_outlined),
          selectedIcon: Icon(Icons.explore_rounded),
          label: Text('发现'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.people_outline_rounded),
          selectedIcon: Icon(Icons.people_rounded),
          label: Text('同看'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.extension_outlined),
          selectedIcon: Icon(Icons.extension_rounded),
          label: Text('扩展'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.tune_outlined),
          selectedIcon: Icon(Icons.tune_rounded),
          label: Text('设置'),
        ),
      ],
    );

    if (!compact) return rail;

    return LayoutBuilder(
      builder: (context, railConstraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: railConstraints.maxHeight),
            child: IntrinsicHeight(child: rail),
          ),
        );
      },
    );
  }

  Widget _buildRailThemeControl(
    BuildContext context, {
    required bool extended,
  }) {
    if (!extended) {
      return _buildThemeToggleButton(context);
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeCtrl = widget.themeController;
    final themeIcon = themeCtrl?.icon ??
        (theme.brightness == Brightness.dark
            ? Icons.dark_mode_outlined
            : Icons.light_mode_outlined);
    final themeLabel = themeCtrl?.label ??
        (theme.brightness == Brightness.dark ? '暗黑' : '明亮');
    final tooltip = themeCtrl?.toggleTooltip ?? '切换明暗主题';

    return Tooltip(
      message: tooltip,
      child: Material(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('home_theme_toggle_btn'),
          onTap: themeCtrl == null
              ? null
              : () => unawaited(themeCtrl.cycleThemeMode()),
          child: SizedBox(
            width: 176,
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(
                    themeIcon,
                    size: 19,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '外观 · $themeLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomNav(BuildContext context) {
    return ColoredBox(
      color: context.cadence.surfacePanel,
      child: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: NavigationBar(
          selectedIndex: _activeTab.index,
          onDestinationSelected: (i) => _selectTab(_HomeTab.values[i]),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore_rounded),
              label: '发现',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline_rounded),
              selectedIcon: Icon(Icons.people_rounded),
              label: '同看',
            ),
            NavigationDestination(
              icon: Icon(Icons.extension_outlined),
              selectedIcon: Icon(Icons.extension_rounded),
              label: '扩展',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeToggleButton(BuildContext context) {
    final theme = Theme.of(context);
    final themeCtrl = widget.themeController;
    final themeIcon = themeCtrl?.icon ??
        (theme.brightness == Brightness.dark
            ? Icons.dark_mode_outlined
            : Icons.light_mode_outlined);
    final themeTooltip = themeCtrl?.toggleTooltip ?? '切换明暗主题';

    return IconButton(
      key: const ValueKey('home_theme_toggle_btn'),
      tooltip: themeTooltip,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: themeCtrl == null
          ? null
          : () => unawaited(themeCtrl.cycleThemeMode()),
      icon: Icon(themeIcon, size: 21),
    );
  }

  Widget _buildServerStatusCapsule(
    BuildContext context, {
    required bool hasServerUrl,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;

    return Tooltip(
      message: hasServerUrl ? '同步服务器：$_serverUrl' : '点击配置同步服务器',
      child: InkWell(
        key: const ValueKey('home_sync_status_capsule'),
        onTap: _openSyncSettings,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: hasServerUrl
                            ? tokens.semanticSuccess
                            : colorScheme.outline,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      hasServerUrl ? '服务就绪' : '未配置服务',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveView({
    required BuildContext context,
    required bool isDesktop,
    required bool isCompactLandscape,
    required bool hasServerUrl,
  }) {
    return switch (_activeTab) {
      _HomeTab.discover => _buildDiscoverTab(
          context,
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
        ),
      _HomeTab.together => _buildTogetherTab(
          context,
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
          hasServerUrl: hasServerUrl,
        ),
      _HomeTab.sources => PluginHubPanel(
          pluginHub: _pluginHub,
          comicHub: _comicHub,
          initialQuery: _externalSearchQuery,
          invalidateComicOnCatalogChange: false,
          trailingHeaderAction:
              isDesktop ? null : _buildThemeToggleButton(context),
          onPlayEpisode: (descriptor, lines) {
            unawaited(_openSolo(descriptor, lines: lines));
          },
          onOpenComicDetail: (comic) => unawaited(_openComicDetail(comic)),
          onOpenComicReader: (comic) => unawaited(_openComicReader(comic)),
        ),
      _HomeTab.settings => _buildSettingsView(
          context,
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
        ),
    };
  }

  Widget _buildDiscoveryFilterRow(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const filters = [
      (
        filter: DiscoveryMediaFilter.all,
        label: '全部',
        icon: Icons.grid_view_rounded,
        key: ValueKey('home_discovery_all_segment'),
      ),
      (
        filter: DiscoveryMediaFilter.video,
        label: '影视',
        icon: Icons.movie_outlined,
        key: ValueKey('home_discovery_video_segment'),
      ),
      (
        filter: DiscoveryMediaFilter.comic,
        label: '漫画',
        icon: Icons.auto_stories_outlined,
        key: ValueKey('home_discovery_comic_segment'),
      ),
      (
        filter: DiscoveryMediaFilter.favorites,
        label: '收藏',
        icon: Icons.favorite_outline_rounded,
        key: ValueKey('home_discovery_favorites_segment'),
      ),
    ];

    return SingleChildScrollView(
      key: const ValueKey('home_discovery_filter_segmented'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < filters.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Builder(
              builder: (context) {
                final item = filters[i];
                final selected = _discoveryFilter == item.filter;
                final fg = selected
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant;
                return Material(
                  color: selected
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(999),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: item.key,
                    onTap: () {
                      if (selected) return;
                      final leavingFavorites =
                          _discoveryFilter == DiscoveryMediaFilter.favorites;
                      setState(() => _discoveryFilter = item.filter);
                      if (item.filter == DiscoveryMediaFilter.favorites) {
                        _invalidateExternalSearch();
                      } else if (leavingFavorites) {
                        if (_searchCtrl.text.isNotEmpty) {
                          _searchCtrl.clear();
                        }
                        _externalSearchQuery = '';
                      } else if (_searchCtrl.text.trim().isNotEmpty) {
                        _triggerSearchForActiveFilter(_searchCtrl.text);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(item.icon, size: 15, color: fg),
                          const SizedBox(width: 6),
                          Text(
                            item.label,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: fg,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSortMenuButton(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return PopupMenuButton<DiscoverySortOrder>(
      key: const ValueKey('home_sort_btn'),
      tooltip: '排序方式：${_sortOrder.label}',
      initialValue: _sortOrder,
      onSelected: (order) => setState(() => _sortOrder = order),
      itemBuilder: (_) => [
        for (final order in DiscoverySortOrder.values)
          PopupMenuItem<DiscoverySortOrder>(
            key: ValueKey('home_sort_option_${order.name}'),
            value: order,
            child: Row(
              children: [
                Icon(
                  _sortOrder == order
                      ? Icons.check_rounded
                      : Icons.sort_rounded,
                  size: 17,
                  color: _sortOrder == order
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
                ),
                const SizedBox(width: 10),
                Text(order.label),
              ],
            ),
          ),
      ],
      child: const SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Icon(Icons.sort_rounded, size: 21),
        ),
      ),
    );
  }

  Future<void> _openDisplayOptionsSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;
            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                key: const ValueKey('home_display_options_sheet'),
                padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + extraBottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('显示与排序', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 16),
                    Text(
                      '网格舒适度',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<CadenceGridDensity>(
                        key: const ValueKey('home_grid_density_segmented'),
                        showSelectedIcon: false,
                        segments: [
                          for (final d in CadenceGridDensity.values)
                            ButtonSegment<CadenceGridDensity>(
                              value: d,
                              label: Text(
                                d.label,
                                key: ValueKey('home_density_option_${d.name}'),
                              ),
                            ),
                        ],
                        selected: {_gridDensity},
                        onSelectionChanged: (sel) {
                          unawaited(_setGridDensity(sel.first));
                          setSheetState(() {});
                        },
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      '排序方式',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final order in DiscoverySortOrder.values)
                          ChoiceChip(
                            selected: _sortOrder == order,
                            label: Text(order.label),
                            onSelected: (_) {
                              setState(() => _sortOrder = order);
                              setSheetState(() {});
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDiscoverTopBar(
    BuildContext context, {
    required bool isDesktop,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedSwitcher(
      duration: CadenceTokens.modeTransitionDuration,
      switchInCurve: CadenceTokens.modeTransitionCurve,
      switchOutCurve: CadenceTokens.modeTransitionCurve,
      child: _searchExpanded
          ? Row(
              key: const ValueKey('home_inline_search_bar'),
              children: [
                IconButton(
                  key: const ValueKey('home_search_close_btn'),
                  tooltip: '收起搜索',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () => _collapseSearch(clear: true),
                  icon: const Icon(Icons.arrow_back_rounded, size: 21),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Focus(
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.escape) {
                        _collapseSearch(clear: true);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: _buildSearchPill(context),
                  ),
                ),
              ],
            )
          : Row(
              key: const ValueKey('home_default_top_bar'),
              children: [
                Text('发现', style: theme.textTheme.headlineSmall),
                const Spacer(),
                IconButton(
                  key: const ValueKey('home_search_toggle_btn'),
                  tooltip: '搜索影视与漫画',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: _expandSearch,
                  icon: Icon(
                    Icons.search_rounded,
                    size: 22,
                    color: colorScheme.onSurface,
                  ),
                ),
                _buildSortMenuButton(context),
                IconButton(
                  key: const ValueKey('home_display_options_btn'),
                  tooltip: '显示与网格密度（当前：${_gridDensity.label}）',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () => unawaited(_openDisplayOptionsSheet(context)),
                  icon: Icon(
                    Icons.view_comfy_alt_outlined,
                    size: 21,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (!isDesktop) _buildThemeToggleButton(context),
              ],
            ),
    );
  }

  Widget _buildDiscoverTab(
    BuildContext context, {
    required bool isDesktop,
    required bool isCompactLandscape,
  }) {
    final horizontalPad = isDesktop ? 28.0 : 12.0;
    final topPad = isCompactLandscape ? 8.0 : 12.0;
    final bottomPad = isCompactLandscape ? 20.0 : 32.0;
    final builtInEnabled =
        _pluginHub.isPluginEnabled(PluginHubController.builtInDemoManifest);
    final hasAnyEnabled = _pluginHub.enabledVideoPlugins.isNotEmpty;

    return SingleChildScrollView(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1320),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDiscoverTopBar(context, isDesktop: isDesktop),
              const SizedBox(height: 8),
              _buildDiscoveryFilterRow(context),
              SizedBox(height: isCompactLandscape ? 12 : 16),
              if (_discoveryFilter == DiscoveryMediaFilter.all)
                _buildUnifiedAllWall(
                  context,
                  builtInEnabled: builtInEnabled,
                  hasAnyEnabled: hasAnyEnabled,
                )
              else if (_discoveryFilter == DiscoveryMediaFilter.video)
                SoloHeroSection(
                  savedSoloMedia: _savedSoloMedia,
                  recentHistory: _recentHistory,
                  searchQuery: _searchCtrl.text,
                  builtInEnabled: builtInEnabled,
                  hasAnyEnabledSources: hasAnyEnabled,
                  externalSearching: _homeExternalSearching,
                  externalHits: _homeExternalHits,
                  partialFailureCount: _homePartialFailures.length,
                  showPartialFailureBanner: _homePartialFailures.isNotEmpty &&
                      !_homePartialBannerDismissed,
                  searchError: _homeSearchError,
                  detailError: _homeDetailError,
                  sortOrder: _sortOrder,
                  gridDensity: _gridDensity,
                  onPlaySolo: (desc) => _openSolo(desc),
                  onOpenVideoDetail: (item) =>
                      unawaited(_openVideoDetail(item)),
                  onCoWatchVideo: (item) => _openSolo(
                    _resumeDescriptorForVideo(item),
                    lines: item.lines,
                    autoOpenHotPromote: true,
                  ),
                  onOpenExternalHit: (hit) =>
                      unawaited(_openExternalHitFromHome(hit)),
                  onClearSearch: () => _collapseSearch(clear: true),
                  onRetrySearch: () =>
                      unawaited(_runHomeAggregatedSearch(_searchCtrl.text)),
                  onDismissPartialFailure: () =>
                      setState(() => _homePartialBannerDismissed = true),
                  onDismissDetailError: () =>
                      setState(() => _homeDetailError = null),
                  onOpenPluginTab: () =>
                      setState(() => _activeTab = _HomeTab.sources),
                )
              else if (_discoveryFilter == DiscoveryMediaFilter.comic)
                ComicShelfSection(
                  controller: _comicHub,
                  searchQuery: _searchCtrl.text,
                  sortOrder: _sortOrder,
                  gridDensity: _gridDensity,
                  onOpenDetail: (comic) => unawaited(_openComicDetail(comic)),
                  onQuickResume: (comic) => unawaited(_openComicReader(comic)),
                  onCoRead: (comic) => unawaited(
                    _openComicReader(comic, initialMode: SessionMode.duoPrivate),
                  ),
                  onClearSearch: () => _collapseSearch(clear: true),
                  onOpenSourcesTab: () =>
                      setState(() => _activeTab = _HomeTab.sources),
                )
              else
                _buildFavoritesWall(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUnifiedAllWall(
    BuildContext context, {
    required bool builtInEnabled,
    required bool hasAnyEnabled,
  }) {
    final query = _searchCtrl.text.trim();
    if (query.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SoloHeroSection(
            savedSoloMedia: _savedSoloMedia,
            recentHistory: _recentHistory,
            searchQuery: query,
            builtInEnabled: builtInEnabled,
            hasAnyEnabledSources: hasAnyEnabled,
            externalSearching: _homeExternalSearching,
            externalHits: _homeExternalHits,
            partialFailureCount: _homePartialFailures.length,
            showPartialFailureBanner:
                _homePartialFailures.isNotEmpty && !_homePartialBannerDismissed,
            searchError: _homeSearchError,
            detailError: _homeDetailError,
            sortOrder: _sortOrder,
            gridDensity: _gridDensity,
            showTypeBadge: true,
            onPlaySolo: (desc) => _openSolo(desc),
            onOpenVideoDetail: (item) => unawaited(_openVideoDetail(item)),
            onCoWatchVideo: (item) => _openSolo(
              _resumeDescriptorForVideo(item),
              lines: item.lines,
              autoOpenHotPromote: true,
            ),
            onOpenExternalHit: (hit) =>
                unawaited(_openExternalHitFromHome(hit)),
            onClearSearch: () => _collapseSearch(clear: true),
            onRetrySearch: () => _triggerSearchForActiveFilter(query),
            onDismissPartialFailure: () =>
                setState(() => _homePartialBannerDismissed = true),
            onDismissDetailError: () => setState(() => _homeDetailError = null),
            onOpenPluginTab: () =>
                setState(() => _activeTab = _HomeTab.sources),
          ),
          AnimatedBuilder(
            animation: _comicHub,
            builder: (context, _) {
              final comicHits = _comicHub.resultsForQuery(query);
              if (comicHits.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 22),
                child: ComicShelfSection(
                  controller: _comicHub,
                  searchQuery: query,
                  sortOrder: _sortOrder,
                  gridDensity: _gridDensity,
                  showTypeBadge: true,
                  onOpenDetail: (comic) => unawaited(_openComicDetail(comic)),
                  onQuickResume: (comic) => unawaited(_openComicReader(comic)),
                  onCoRead: (comic) => unawaited(
                    _openComicReader(comic, initialMode: SessionMode.duoPrivate),
                  ),
                  onClearSearch: () => _collapseSearch(clear: true),
                  onOpenSourcesTab: () =>
                      setState(() => _activeTab = _HomeTab.sources),
                ),
              );
            },
          ),
        ],
      );
    }

    return AnimatedBuilder(
      animation: _comicHub,
      builder: (context, _) {
        final theme = Theme.of(context);
        final videoHistory = _recentHistory;
        final comicHistory = _comicHub.continueReadingComics;
        final hasVideoHistory = videoHistory.isNotEmpty;
        final hasComicHistory = comicHistory.isNotEmpty;

        // P1-8: Respect plugin enabled state on empty-query poster wall.
        // Disabled built-in catalog items are omitted unless present in user's
        // favorites or history (where they render a disabled badge + recovery).
        final videos = LocalCatalogItem.builtInCatalog.where((item) {
          if (builtInEnabled) return true;
          final id = item.descriptor.mediaId;
          return _favoriteVideoIds.contains(id) ||
              videoHistory.any((h) => h.descriptor.mediaId == id);
        }).toList();
        final comics = List<ComicShelfEntry>.from(_comicHub.allComics);

        final entries = _buildSortedMixedEntries(
          videos: videos,
          comics: comics,
          videoHistory: videoHistory,
        );

        var attachedPrimaryCta = hasVideoHistory;

        return Column(
          key: const ValueKey('home_unified_all_wall'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasVideoHistory || hasComicHistory) ...[
              Row(
                children: [
                  Text(
                    hasVideoHistory && hasComicHistory
                        ? '继续看 / 继续读'
                        : hasVideoHistory
                            ? '继续观看'
                            : '继续阅读',
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                key: hasVideoHistory
                    ? const ValueKey('home_recent_history_section')
                    : const ValueKey('comic_continue_reading_section'),
                height: 78,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < videoHistory.length; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      SizedBox(
                        width: 248,
                        child: _buildVideoContinueTile(
                          videoHistory[i],
                          paletteIndex: i,
                          isPrimaryCta: i == 0,
                          showTypeBadge: true,
                        ),
                      ),
                    ],
                    for (var i = 0; i < comicHistory.length; i++) ...[
                      if (hasVideoHistory || i > 0) const SizedBox(width: 12),
                      SizedBox(
                        width: 248,
                        child: _buildComicContinueTile(
                          comicHistory[i],
                          showTypeBadge: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
            if (entries.isEmpty)
              Container(
                key: const ValueKey('home_disabled_video_sources_card'),
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.extension_off_outlined,
                      size: 30,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text('当前没有已启用的扩展', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 14),
                    FilledButton.tonal(
                      key: const ValueKey('home_disabled_source_manage_btn'),
                      onPressed: () =>
                          setState(() => _activeTab = _HomeTab.sources),
                      child: const Text('前往扩展开启'),
                    ),
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final isDesktop = width >= 820;
                  final columns = mihonGridColumnCount(
                    width,
                    density: _gridDensity,
                  );
                  final gap = isDesktop ? 16.0 : 10.0;
                  final cardWidth = (width - gap * (columns - 1)) / columns;

                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (var i = 0; i < entries.length; i++)
                        SizedBox(
                          width: cardWidth,
                          child: entries[i].video != null
                              ? Builder(
                                  builder: (context) {
                                    final item = entries[i].video!;
                                    final sourceEnabled =
                                        _isVideoSourceEnabled(item.descriptor);
                                    final resumeDesc =
                                        _resumeDescriptorForVideo(item);
                                    final hasHist = videoHistory.any(
                                      (h) =>
                                          h.descriptor.mediaId ==
                                          item.descriptor.mediaId,
                                    );
                                    final epCount = item.totalEpisodeCount;
                                    final card = MihonPosterCard(
                                      key: ValueKey(
                                        'home_catalog_card_${item.descriptor.mediaId}',
                                      ),
                                      artwork: VideoPosterArtwork(
                                        mediaId: item.descriptor.mediaId,
                                        paletteIndex: i,
                                      ),
                                      title: item.descriptor.title,
                                      onTap: sourceEnabled
                                          ? () =>
                                              unawaited(_openVideoDetail(item))
                                          : () => _handleDisabledSourceTap(
                                                item.descriptor.title,
                                              ),
                                      topLeftBadge: !sourceEnabled
                                          ? '已停用'
                                          : hasHist
                                              ? '续播'
                                              : epCount > 1
                                                  ? '$epCount 集'
                                                  : null,
                                      topLeftBadgeTonal:
                                          !sourceEnabled || !hasHist,
                                      mediaTypeBadge: '影视',
                                      enableDesktopHoverActions:
                                          isDesktop && sourceEnabled,
                                      onQuickAction: sourceEnabled
                                          ? () => _openSolo(
                                                resumeDesc,
                                                lines: item.lines,
                                              )
                                          : null,
                                      quickActionKey: ValueKey(
                                        'home_video_quick_play_${item.descriptor.mediaId}',
                                      ),
                                      quickActionTooltip:
                                          hasHist ? '继续观看' : '开始播放',
                                      onCoWatch: sourceEnabled
                                          ? () => _openSolo(
                                                resumeDesc,
                                                lines: item.lines,
                                                autoOpenHotPromote: true,
                                              )
                                          : null,
                                      coWatchTooltip: '一起看',
                                    );
                                    if (!attachedPrimaryCta && sourceEnabled) {
                                      attachedPrimaryCta = true;
                                      return KeyedSubtree(
                                        key: const ValueKey(
                                          'home_solo_primary_cta',
                                        ),
                                        child: card,
                                      );
                                    }
                                    return card;
                                  },
                                )
                              : ComicCoverCard(
                                  comic: entries[i].comic!,
                                  showDesktopQuickResume: isDesktop,
                                  showTypeBadge: true,
                                  onOpenDetail: () => unawaited(
                                    _openComicDetail(entries[i].comic!),
                                  ),
                                  onQuickResume: () => unawaited(
                                    _openComicReader(entries[i].comic!),
                                  ),
                                  onCoRead: () => unawaited(
                                    _openComicReader(
                                      entries[i].comic!,
                                      initialMode: SessionMode.duoPrivate,
                                    ),
                                  ),
                                ),
                        ),
                    ],
                  );
                },
              ),
          ],
        );
      },
    );
  }

  void _handleDisabledSourceTap(String mediaTitle) {
    _showSnack('「$mediaTitle」所属扩展已停用，正在前往扩展管理');
    setState(() => _activeTab = _HomeTab.sources);
  }

  List<
      ({
        String title,
        int updatedMs,
        int recentMs,
        int originalIndex,
        LocalCatalogItem? video,
        ComicShelfEntry? comic,
      })> _buildSortedMixedEntries({
    required List<LocalCatalogItem> videos,
    required List<ComicShelfEntry> comics,
    required List<SoloHistoryEntry> videoHistory,
  }) {
    final videoRecency = <String, int>{};
    for (final entry in videoHistory) {
      final d = entry.descriptor;
      final key = '${d.pluginId}|${d.repoUrl}|${d.mediaId}';
      final prev = videoRecency[key] ?? 0;
      if (entry.updatedAtMs > prev) {
        videoRecency[key] = entry.updatedAtMs;
      }
    }

    int latestComicMs(ComicShelfEntry c) {
      var maxMs = 0;
      for (final ch in c.chapters) {
        final ms = ch.updatedAtMs ?? 0;
        if (ms > maxMs) maxMs = ms;
      }
      return maxMs;
    }

    final entries = <({
      String title,
      int updatedMs,
      int recentMs,
      int originalIndex,
      LocalCatalogItem? video,
      ComicShelfEntry? comic,
    })>[
      for (var i = 0; i < videos.length; i++)
        (
          title: videos[i].descriptor.title,
          updatedMs: videos[i].updatedAtMs,
          recentMs: videoRecency[
                  '${videos[i].descriptor.pluginId}|${videos[i].descriptor.repoUrl}|${videos[i].descriptor.mediaId}'] ??
              0,
          originalIndex: i,
          video: videos[i],
          comic: null,
        ),
      for (var i = 0; i < comics.length; i++)
        (
          title: comics[i].title,
          updatedMs: latestComicMs(comics[i]),
          recentMs: comics[i].lastReadAtMs,
          originalIndex: videos.length + i,
          video: null,
          comic: comics[i],
        ),
    ];

    switch (_sortOrder) {
      case DiscoverySortOrder.recent:
        entries.sort((a, b) {
          if (a.recentMs != b.recentMs) {
            return b.recentMs.compareTo(a.recentMs);
          }
          return a.originalIndex.compareTo(b.originalIndex);
        });
      case DiscoverySortOrder.title:
        entries.sort((a, b) => a.title.compareTo(b.title));
      case DiscoverySortOrder.updated:
        entries.sort((a, b) {
          final cmp = b.updatedMs.compareTo(a.updatedMs);
          if (cmp != 0) return cmp;
          return a.title.compareTo(b.title);
        });
    }
    return entries;
  }

  Widget _buildVideoContinueTile(
    SoloHistoryEntry entry, {
    required int paletteIndex,
    required bool isPrimaryCta,
    bool showTypeBadge = false,
  }) {
    final media = entry.descriptor;
    final sourceEnabled = _isVideoSourceEnabled(media);
    final posStr = CadenceTypography.formatDuration(
      Duration(milliseconds: media.startPositionMs),
    );
    final totalStr = entry.estimatedDurationMs > 0
        ? CadenceTypography.formatDuration(
            Duration(milliseconds: entry.estimatedDurationMs),
          )
        : null;
    final timeBadge = totalStr != null ? '$posStr / $totalStr' : posStr;
    final card = MihonContinueCard(
      key: ValueKey('home_history_item_${media.epId}'),
      thumbnail: VideoPosterArtwork(
        mediaId: media.mediaId,
        paletteIndex: paletteIndex,
        showMonogram: false,
      ),
      title: media.title.isNotEmpty ? media.title : media.mediaId,
      subtitle: sourceEnabled ? timeBadge : '扩展已停用 · 点击恢复',
      badgeLabel: !sourceEnabled
          ? '已停用'
          : (showTypeBadge ? '影视' : null),
      progress: entry.progressFraction,
      onTap: sourceEnabled
          ? () => _openSolo(media)
          : () => _handleDisabledSourceTap(
                media.title.isNotEmpty ? media.title : media.mediaId,
              ),
    );
    if (!isPrimaryCta) return card;
    return KeyedSubtree(
      key: const ValueKey('home_solo_primary_cta'),
      child: card,
    );
  }

  Widget _buildComicContinueTile(
    ComicShelfEntry comic, {
    bool showTypeBadge = false,
  }) {
    final chapterTitle = comic.resumeChapter?.title ?? '继续阅读';
    final pageText = comic.lastPageTotal > 0
        ? '${comic.lastPageIndex + 1}/${comic.lastPageTotal} 页'
        : '第 ${comic.lastPageIndex + 1} 页';
    return MihonContinueCard(
      key: ValueKey('comic_continue_card_${comic.mediaId}'),
      thumbnail: ComicCoverArtwork(comic: comic, showMonogram: false),
      title: comic.title,
      subtitle: '$chapterTitle · $pageText',
      badgeLabel: showTypeBadge ? '漫画' : null,
      progress: comic.resumeProgressFraction,
      onTap: () => unawaited(_openComicReader(comic)),
    );
  }

  Widget _buildFavoritesWall(BuildContext context) {
    return AnimatedBuilder(
      animation: _comicHub,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final q = _searchCtrl.text.trim().toLowerCase();
        final favVideos = LocalCatalogItem.builtInCatalog.where((v) {
          if (!_favoriteVideoIds.contains(v.descriptor.mediaId)) return false;
          if (q.isEmpty) return true;
          return v.descriptor.title.toLowerCase().contains(q);
        }).toList();
        final favComics = _comicHub.shelfComics.where((c) {
          if (q.isEmpty) return true;
          return c.title.toLowerCase().contains(q) ||
              c.author.toLowerCase().contains(q);
        }).toList();

        if (favVideos.isEmpty && favComics.isEmpty) {
          return Center(
            child: Container(
              key: const ValueKey('home_empty_favorites_state'),
              constraints: const BoxConstraints(maxWidth: 400),
              margin: const EdgeInsets.symmetric(vertical: 40),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.favorite_outline_rounded,
                    size: 32,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text('书架收藏还是空的', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '在影视或漫画详情页点按「收藏」即可固定到这里',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        setState(() => _activeTab = _HomeTab.sources),
                    icon: const Icon(Icons.extension_outlined, size: 17),
                    label: const Text('前往扩展探索'),
                  ),
                ],
              ),
            ),
          );
        }

        // P1-7: Share unified sorting across Favorites just like All / Video / Comic.
        final sortedEntries = _buildSortedMixedEntries(
          videos: favVideos,
          comics: favComics,
          videoHistory: _recentHistory,
        );

        return LayoutBuilder(
          key: const ValueKey('home_favorites_wall'),
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final isDesktop = width >= 820;
            final columns = mihonGridColumnCount(
              width,
              density: _gridDensity,
            );
            final gap = isDesktop ? 16.0 : 10.0;
            final cardWidth = (width - gap * (columns - 1)) / columns;

            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var i = 0; i < sortedEntries.length; i++)
                  SizedBox(
                    width: cardWidth,
                    child: sortedEntries[i].video != null
                        ? Builder(
                            builder: (context) {
                              final video = sortedEntries[i].video!;
                              final sourceEnabled =
                                  _isVideoSourceEnabled(video.descriptor);
                              final resumeDesc =
                                  _resumeDescriptorForVideo(video);
                              return MihonPosterCard(
                                key: ValueKey(
                                  'home_fav_video_${video.descriptor.mediaId}',
                                ),
                                artwork: VideoPosterArtwork(
                                  mediaId: video.descriptor.mediaId,
                                  paletteIndex: i,
                                ),
                                title: video.descriptor.title,
                                topLeftBadge: !sourceEnabled
                                    ? '已停用'
                                    : video.totalEpisodeCount > 1
                                        ? '${video.totalEpisodeCount} 集'
                                        : null,
                                topLeftBadgeTonal: true,
                                mediaTypeBadge: '影视',
                                enableDesktopHoverActions:
                                    isDesktop && sourceEnabled,
                                onTap: sourceEnabled
                                    ? () => unawaited(_openVideoDetail(video))
                                    : () => _handleDisabledSourceTap(
                                          video.descriptor.title,
                                        ),
                                onQuickAction: sourceEnabled
                                    ? () => _openSolo(
                                          resumeDesc,
                                          lines: video.lines,
                                        )
                                    : null,
                                onCoWatch: sourceEnabled
                                    ? () => _openSolo(
                                          resumeDesc,
                                          lines: video.lines,
                                          autoOpenHotPromote: true,
                                        )
                                    : null,
                              );
                            },
                          )
                        : ComicCoverCard(
                            comic: sortedEntries[i].comic!,
                            showDesktopQuickResume: isDesktop,
                            showTypeBadge: true,
                            onOpenDetail: () =>
                                unawaited(_openComicDetail(sortedEntries[i].comic!)),
                            onQuickResume: () =>
                                unawaited(_openComicReader(sortedEntries[i].comic!)),
                            onCoRead: () => unawaited(
                              _openComicReader(
                                sortedEntries[i].comic!,
                                initialMode: SessionMode.duoPrivate,
                              ),
                            ),
                          ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildSearchPill(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hint = switch (_discoveryFilter) {
      DiscoveryMediaFilter.comic => '搜索漫画书名、作者…',
      DiscoveryMediaFilter.video => '搜索影片…',
      DiscoveryMediaFilter.all => '搜索影视与漫画…',
      DiscoveryMediaFilter.favorites => '过滤我的收藏…',
    };
    return TextField(
      key: const ValueKey('home_search_input'),
      controller: _searchCtrl,
      focusNode: _searchFocusNode,
      onChanged: (value) {
        setState(() {});
        _triggerSearchForActiveFilter(value);
      },
      onSubmitted: (value) {
        if (value.trim().isNotEmpty) {
          _triggerSearchForActiveFilter(value);
          setState(() {});
        }
      },
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: colorScheme.surfaceContainer,
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 19,
          color: colorScheme.onSurfaceVariant,
        ),
        suffixIcon: _searchCtrl.text.isNotEmpty
            ? IconButton(
                tooltip: '清除搜索',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  _invalidateExternalSearch();
                  if (_discoveryFilter != DiscoveryMediaFilter.favorites) {
                    unawaited(_runHomeAggregatedSearch(''));
                  }
                  setState(() {});
                },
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
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 11,
        ),
      ),
    );
  }

  Widget _buildTogetherTab(
    BuildContext context, {
    required bool isDesktop,
    required bool isCompactLandscape,
    required bool hasServerUrl,
  }) {
    final theme = Theme.of(context);
    final horizontalPad = isDesktop ? 36.0 : 20.0;
    final topPad = isCompactLandscape ? 16.0 : 28.0;
    final bottomPad = isCompactLandscape ? 20.0 : 36.0;

    final duoCard = PrivateDuoCard(
      boundSpace: _boundDuo,
      busy: _busy,
      defaultNickname: _nickname,
      errorText: _duoError,
      onCreateDuo: _createDuoSpace,
      onJoinDuoByCode: (config) => _joinSpaceByCode(config, isDuo: true),
      onResumeBoundDuo: _resumeBoundDuo,
      onCopyInviteCode: _boundDuo?.inviteCode != null
          ? () => _copyCode(_boundDuo!.inviteCode!, label: '邀请码')
          : null,
      onResetBoundDuo: _boundDuo == null
          ? null
          : () => setState(() {
                _boundDuo = null;
                _lastDuoCreds = null;
              }),
    );

    final partyCard = PartyRoomCard(
      busy: _busy,
      defaultNickname: _nickname,
      errorText: _partyError,
      activePartyCode: _lastPartyCreds?.inviteCode,
      activePartyName: _lastPartyCreds?.spaceName,
      onJoinByCode: (config) => _joinSpaceByCode(config, isDuo: false),
      onCreateParty: _createPartyRoom,
      onCopyActivePartyCode: _lastPartyCreds?.inviteCode != null
          ? () => _copyCode(_lastPartyCreds!.inviteCode!, label: '房间码')
          : null,
      onReenterParty: _lastPartyCreds != null ? _reenterLastParty : null,
    );

    return SingleChildScrollView(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('同看', style: theme.textTheme.headlineSmall),
                  const Spacer(),
                  _buildServerStatusCapsule(
                    context,
                    hasServerUrl: hasServerUrl,
                  ),
                  if (!isDesktop) ...[
                    const SizedBox(width: 8),
                    _buildThemeToggleButton(context),
                  ],
                ],
              ),
              SizedBox(height: isCompactLandscape ? 20 : 32),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 680) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: duoCard),
                        const SizedBox(width: 24),
                        Expanded(child: partyCard),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      duoCard,
                      const SizedBox(height: 20),
                      partyCard,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsView(
    BuildContext context, {
    required bool isDesktop,
    required bool isCompactLandscape,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final themeCtrl = widget.themeController;
    final selectedMode = themeCtrl?.themeMode ??
        (theme.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light);
    final horizontalPad = isDesktop ? 28.0 : 16.0;
    final topPad = isCompactLandscape ? 10.0 : 16.0;
    final bottomPad = isCompactLandscape ? 20.0 : 36.0;

    return SingleChildScrollView(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('设置', style: theme.textTheme.headlineSmall),
                  const Spacer(),
                  if (!isDesktop) _buildThemeToggleButton(context),
                ],
              ),
              const SizedBox(height: 22),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '外观',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('主题模式', style: theme.textTheme.bodyMedium),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ThemeMode>(
                              key: const ValueKey(
                                'settings_theme_mode_segmented',
                              ),
                              segments: const [
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.system,
                                  icon: Icon(
                                    Icons.brightness_auto_outlined,
                                    size: 17,
                                  ),
                                  label: Text('跟随系统'),
                                ),
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.light,
                                  icon: Icon(
                                    Icons.light_mode_outlined,
                                    size: 17,
                                  ),
                                  label: Text('明亮'),
                                ),
                                ButtonSegment<ThemeMode>(
                                  value: ThemeMode.dark,
                                  icon: Icon(
                                    Icons.dark_mode_outlined,
                                    size: 17,
                                  ),
                                  label: Text('暗黑'),
                                ),
                              ],
                              selected: {selectedMode},
                              onSelectionChanged: themeCtrl == null
                                  ? null
                                  : (selection) {
                                      unawaited(
                                        themeCtrl.setThemeMode(selection.first),
                                      );
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('书架网格密度', style: theme.textTheme.bodyMedium),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<CadenceGridDensity>(
                              key: const ValueKey(
                                'settings_grid_density_segmented',
                              ),
                              showSelectedIcon: false,
                              segments: [
                                for (final d in CadenceGridDensity.values)
                                  ButtonSegment<CadenceGridDensity>(
                                    value: d,
                                    label: Text(d.label),
                                  ),
                              ],
                              selected: {_gridDensity},
                              onSelectionChanged: (sel) =>
                                  unawaited(_setGridDensity(sel.first)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '阅读与播放',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('默认阅读方式', style: theme.textTheme.bodyMedium),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ComicReadingMode>(
                              key: const ValueKey(
                                'settings_reading_mode_segmented',
                              ),
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: ComicReadingMode.webtoon,
                                  label: Text('条漫'),
                                ),
                                ButtonSegment(
                                  value: ComicReadingMode.singlePage,
                                  label: Text('单页'),
                                ),
                                ButtonSegment(
                                  value: ComicReadingMode.doublePage,
                                  label: Text('双页'),
                                ),
                              ],
                              selected: {_effectiveReadingMode},
                              onSelectionChanged: (sel) => unawaited(
                                _setPreferredReadingMode(sel.first),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    SwitchListTile(
                      key: const ValueKey('settings_corner_badge_switch'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      secondary: const Icon(Icons.pin_outlined),
                      title: const Text('沉浸态显示角落页码微标'),
                      subtitle: const Text('收起 HUD 时在角落保留轻淡页码'),
                      value: _preferredCornerBadge,
                      onChanged: (v) => unawaited(_setPreferredCornerBadge(v)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '同看服务',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      onTap: _openSyncSettings,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: const Icon(Icons.person_outline_rounded),
                      title: const Text('默认昵称'),
                      subtitle: Text(_nickname),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    ListTile(
                      onTap: _openSyncSettings,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: const Icon(Icons.dns_outlined),
                      title: const Text('同步服务器地址'),
                      subtitle: Text(
                        _serverUrl.trim().isEmpty ? '未配置' : _serverUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '关于',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colorScheme.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: colorScheme.onPrimary,
                          size: 20,
                        ),
                      ),
                      title: const Text('Cadence'),
                      subtitle: const Text('跨端同步影音与漫画播放器'),
                      trailing: Text(
                        'v0.3',
                        style: CadenceTypography.tabular(
                          theme.textTheme.labelMedium ?? const TextStyle(),
                        ),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      title: const Text('设备标识'),
                      trailing: Text(
                        widget.deviceId,
                        style: CadenceTypography.tabular(
                          theme.textTheme.bodySmall ??
                              CadenceTypography.labelCaption(tokens),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
