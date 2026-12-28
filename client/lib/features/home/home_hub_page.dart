import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';
import '../../core/config/room_preferences.dart';
import '../../core/comic/comic_models.dart';
import '../../core/player/local_history_store.dart';
import '../../core/player/local_player_controller.dart';
import '../../core/player/player_fullscreen_adapter.dart';
import '../../core/player/video_preferences.dart';
import '../../core/plugin/plugin_models.dart';
import '../../core/plugin/plugin_repository_service.dart';
import '../../core/protocol/ws_models.dart';
import '../../core/sync/space_api_client.dart';
import '../../core/sync/space_credentials_store.dart';
import '../../core/sync/sync_session_controller.dart';
import '../../theme/apple_hig_widgets.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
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
import '../rooms/rooms_hub_page.dart';
import '../rooms/widgets/room_list_card.dart';
import '../rooms/widgets/room_modals.dart';
import '../rooms/widgets/room_media_switcher_sheet.dart';
import '../settings/settings_hub_page.dart';
import '../watch_room/watch_page.dart';
import 'solo_history_controller.dart';
import 'video_detail_page.dart';
import 'widgets/mihon_poster_card.dart';
import 'widgets/plugin_hub_sheet.dart';
import 'widgets/solo_hero_section.dart';
import 'widgets/space_cards.dart';

enum _HomeTab { discover, rooms, sources, settings }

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
  final List<LocalCatalogItem> localCatalog;
  final PluginRepositoryService? pluginRepositoryService;
  final String? initialServerUrl;
  final WidgetBuilder? videoSurfaceBuilder;
  final CadenceThemeController? themeController;
  final VideoPreferencesController? videoPreferences;
  final RoomPreferencesController? roomPreferences;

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

  /// Optional native fullscreen adapter injected into [WatchPage].
  final PlayerFullscreenAdapter? fullscreenAdapter;

  const HomeHubPage({
    super.key,
    required this.localPlayer,
    required this.syncSession,
    required this.deviceId,
    this.apiClient,
    this.initialDuoSummary,
    this.historyStore,
    this.pluginHub,
    this.localCatalog = const [],
    this.pluginRepositoryService,
    this.initialServerUrl,
    this.videoSurfaceBuilder,
    this.themeController,
    this.videoPreferences,
    this.roomPreferences,
    this.comicHub,
    this.initialDiscoveryFilter = DiscoveryMediaFilter.all,
    this.onOpenComicDetail,
    this.onOpenComicReader,
    this.comicCanvasBuilder,
    this.fullscreenAdapter,
  });

  @override
  State<HomeHubPage> createState() => _HomeHubPageState();
}

class _HomeHubPageState extends State<HomeHubPage> {
  static const _favoriteVideosPrefKey = 'cadence_favorite_videos_v1';
  static const _externalFavoriteVideosPrefKey =
      'cadence_external_video_favorites_v1';
  static const _externalFavPersistFailureMsg =
      '收藏保存失败，将在后续状态同步时自动重试';
  static const _gridDensityPrefKey = 'cadence_grid_density_v1';

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  late final SpaceApiClient _api;
  late final SoloHistoryController _historyController;
  VideoPreferencesController? _ownedVideoPreferences;
  late final VideoPreferencesController _videoPreferences;
  RoomPreferencesController? _ownedRoomPreferences;
  late final RoomPreferencesController _roomPreferences;
  PluginHubController? _ownedPluginHub;
  late final PluginHubController _pluginHub;
  ComicHubController? _ownedComicHub;
  late final ComicHubController _comicHub;
  final _searchCtrl = TextEditingController();
  final _searchFocusNode = FocusNode(debugLabel: 'home_inline_search');

  late String _serverUrl;
  String _nickname = '念念';
  List<SoloHistoryEntry> _recentHistory = const [];
  final ValueNotifier<List<SoloHistoryEntry>> _historyNotifier =
      ValueNotifier<List<SoloHistoryEntry>>(const []);
  Set<String> _favoriteVideoIds = <String>{};
  final Set<String> _confirmedAdultMediaKeys = <String>{};
  Map<String, _ExternalFavoriteVideo> _externalFavoriteVideos =
      <String, _ExternalFavoriteVideo>{};
  Future<void> _externalFavPersistQueue = Future<void>.value();
  int _externalFavoritesRevision = 0;
  bool _externalFavoritesDirty = false;
  bool _externalFavFailureNotified = false;
  bool _pendingExternalFavFailureSnack = false;
  bool _pendingExternalFavSnackScheduled = false;
  List<RoomDisplayItem> _rooms = const [];
  final Map<String, SavedSpace> _memorySpaces = {};
  bool _loadingRoomSummaries = false;
  bool _roomsOfflineMode = false;
  int _roomsRefreshGeneration = 0;

  bool _busy = false;
  String? _roomsError;
  _HomeTab _activeTab = _HomeTab.discover;
  late DiscoveryMediaFilter _discoveryFilter;
  DiscoverySortOrder _sortOrder = DiscoverySortOrder.recent;
  CadenceGridDensity _gridDensity = CadenceGridDensity.comfortable;
  bool _railExpanded = true;
  bool _searchExpanded = false;
  String _externalSearchQuery = '';
  ComicPreferences _fallbackComicPrefs = const ComicPreferences();
  ComicPreferences? _lastObservedComicPrefs;
  final ValueNotifier<int> _settingsChangeTick = ValueNotifier<int>(0);

  // Multi-source Home search state (external/local plugins + partial/all failures)
  int _lastObservedCatalogRevision = 0;
  int _lastObservedVisibilityRevision = 0;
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
    final injectedVideoPrefs =
        widget.videoPreferences ?? widget.localPlayer.videoPreferences;
    if (injectedVideoPrefs != null) {
      _videoPreferences = injectedVideoPrefs;
    } else {
      _ownedVideoPreferences = VideoPreferencesController();
      _videoPreferences = _ownedVideoPreferences!;
    }
    if (widget.roomPreferences != null) {
      _roomPreferences = widget.roomPreferences!;
    } else {
      _ownedRoomPreferences = RoomPreferencesController();
      _roomPreferences = _ownedRoomPreferences!;
    }
    _serverUrl =
        widget.initialServerUrl ?? _roomPreferences.value.serverBaseUrl;
    _nickname = _roomPreferences.value.nickname;
    _api = widget.apiClient ??
        SpaceApiClient(
            credentialsStore: widget.syncSession.credentialsStore,
            supportsComics: widget.syncSession.localComic != null);
    _historyController = SoloHistoryController(
      historyStore: widget.historyStore ?? widget.localPlayer.historyStore,
    );

    if (widget.pluginHub != null) {
      _pluginHub = widget.pluginHub!;
    } else {
      final localComic = widget.syncSession.localComic;
      _ownedPluginHub = PluginHubController(
        repositoryService: widget.pluginRepositoryService ??
            widget.syncSession.pluginRepository,
        onClearSourceCache: localComic == null
            ? null
            : (plugin) => localComic.clearSourceCache(plugin.repoUrl, plugin.id),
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
    _lastObservedVisibilityRevision = _pluginHub.visibilityRevision;
    _pluginHub.addListener(_onDependencyChanged);
    _videoPreferences.addListener(_onPreferencesChanged);
    _roomPreferences.addListener(_onRoomPreferencesChanged);
    widget.themeController?.addListener(_onDependencyChanged);
    _lastObservedComicPrefs = widget.syncSession.localComic?.settings;
    widget.syncSession.localComic?.addListener(_onLocalComicChanged);
    widget.localPlayer.onSoloMediaOpened = _handleSoloMediaOpened;

    unawaited(_loadPreferences());
    unawaited(_refreshSoloHistory());
  }

  @override
  void didUpdateWidget(covariant HomeHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localPlayer != widget.localPlayer) {
      if (oldWidget.localPlayer.onSoloMediaOpened == _handleSoloMediaOpened) {
        oldWidget.localPlayer.onSoloMediaOpened = null;
      }
      widget.localPlayer.onSoloMediaOpened = _handleSoloMediaOpened;
    }
    if (oldWidget.themeController != widget.themeController) {
      oldWidget.themeController?.removeListener(_onDependencyChanged);
      widget.themeController?.addListener(_onDependencyChanged);
    }
    if (oldWidget.syncSession.localComic != widget.syncSession.localComic) {
      oldWidget.syncSession.localComic?.removeListener(_onLocalComicChanged);
      _lastObservedComicPrefs = widget.syncSession.localComic?.settings;
    widget.syncSession.localComic?.addListener(_onLocalComicChanged);
    }
  }

  ComicPreferences get _effectiveComicPreferences {
    final localComic = widget.syncSession.localComic;
    if (localComic != null) return localComic.settings;
    return _fallbackComicPrefs;
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    _settingsChangeTick.value++;
    setState(() {});
  }

  void _onRoomPreferencesChanged() {
    if (!mounted) return;
    final rp = _roomPreferences.value;
    setState(() {
      if (widget.initialServerUrl == null ||
          rp.serverBaseUrl != AppConfig.defaultServerUrl) {
        _serverUrl = rp.serverBaseUrl;
      }
      if (rp.nickname.isNotEmpty) {
        _nickname = rp.nickname;
      }
    });
    _settingsChangeTick.value++;
  }

  static bool _sameComicPreferences(ComicPreferences a, ComicPreferences b) =>
      a.layout == b.layout &&
      a.fit == b.fit &&
      a.singleCover == b.singleCover &&
      a.showCornerPageBadge == b.showCornerPageBadge &&
      a.paperTheme == b.paperTheme &&
      a.preloadAheadPages == b.preloadAheadPages &&
      a.prefetchNextChapter == b.prefetchNextChapter;

  void _onLocalComicChanged() {
    if (!mounted) return;
    final localComic = widget.syncSession.localComic;
    if (localComic == null) return;
    final latest = localComic.settings;
    final prev = _lastObservedComicPrefs;
    if (prev != null && _sameComicPreferences(prev, latest)) {
      return;
    }
    _lastObservedComicPrefs = latest;
    _settingsChangeTick.value++;
    setState(() {});
  }

  void _onDependencyChanged() {
    if (!mounted) return;
    _reconcileExternalFavoriteRatings();
    _reconcileRecentHistoryRatings();
    _syncVisibleHistoryNotifier();
    final currentRevision = _pluginHub.catalogRevision;
    final currentVisibilityRevision = _pluginHub.visibilityRevision;
    if (currentRevision != _lastObservedCatalogRevision ||
        currentVisibilityRevision != _lastObservedVisibilityRevision) {
      _soloOpenGeneration++;
      _lastObservedCatalogRevision = currentRevision;
      _lastObservedVisibilityRevision = currentVisibilityRevision;
      _homeSearchGeneration++;
      _homeExternalSearching = false;
      _homeExternalHits = const [];
      _homePartialFailures = const [];
      _homeSearchError = null;
      _homeDetailError = null;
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
    _soloOpenGeneration++;
    setState(() => _activeTab = next);
    if (next == _HomeTab.rooms) {
      unawaited(_refreshRooms(fetchSummaries: true));
    } else if (next == _HomeTab.discover) {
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

    if (_pluginHub.enabledVideoPlugins.isEmpty &&
        _pluginHub.onSearchPlugin == null) {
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
    setState(() {
      _homeExternalSearching = false;
      _homeExternalHits = result.hits;
      _homePartialFailures =
          result.hasPartialFailure ? result.failures : const [];
      _homeSearchError = null;
    });
  }

  Future<void> _openExternalHitFromHome(PluginSearchHit hit) async {
    if (!_pluginHub.isPluginInstalled(hit.plugin) ||
        !_pluginHub.isPluginEnabled(hit.plugin) ||
        !_pluginHub.isVisible(hit.plugin)) {
      return;
    }
    if (mounted && _homeDetailError != null) {
      setState(() => _homeDetailError = null);
    }
    final startCatalogRev = _pluginHub.catalogRevision;
    final startVisibilityRev = _pluginHub.visibilityRevision;
    try {
      final detail = await _pluginHub.getDetail(hit.plugin, hit.item.mediaId);
      if (!mounted ||
          startCatalogRev != _pluginHub.catalogRevision ||
          startVisibilityRev != _pluginHub.visibilityRevision ||
          !_pluginHub.isPluginInstalled(hit.plugin) ||
          !_pluginHub.isPluginEnabled(hit.plugin) ||
          !_pluginHub.isVisible(hit.plugin)) {
        return;
      }
      if (detail.lines.isEmpty || detail.lines.first.episodes.isEmpty) {
        const msg = '该影片暂无可播线路或剧集';
        setState(() => _homeDetailError = msg);
        _showSnack(msg);
        return;
      }
      final catalogItem = _buildPluginVideoCatalogItem(
        hit.plugin,
        hit.item,
        detail,
      );
      await _openVideoDetail(catalogItem);
    } catch (e) {
      if (!mounted ||
          startCatalogRev != _pluginHub.catalogRevision ||
          startVisibilityRev != _pluginHub.visibilityRevision ||
          !_pluginHub.isVisible(hit.plugin)) {
        return;
      }
      final msg = '加载影片详情失败：${PluginHubController.formatPluginError(e)}';
      setState(() => _homeDetailError = msg);
      _showSnack(msg);
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (_ownedVideoPreferences != null) {
      try {
        await _ownedVideoPreferences!.load();
      } on Object {
        // Fallback to default video preferences on corrupted entry.
      }
    }
    if (_ownedRoomPreferences != null) {
      try {
        await _ownedRoomPreferences!.load();
      } on Object {
        // Fallback to default room preferences on corrupted entry.
      }
    }
    final localComic = widget.syncSession.localComic;
    if (localComic != null) {
      try {
        await localComic.store.load();
      } on Object {
        // Ignore corrupted comic store here; reader surfaces recovery cleanly.
      }
    }
    if (!mounted) return;
    final storedFavVideos = prefs.getStringList(_favoriteVideosPrefKey);
    final storedExternalFavs = prefs.getString(_externalFavoriteVideosPrefKey);
    final parsedExternalFavs = _parseExternalFavoritesJson(storedExternalFavs);
    final storedGridDensity = prefs.getString(_gridDensityPrefKey);
    final loadedRoomPrefs = _roomPreferences.value;
    setState(() {
      if (widget.initialServerUrl == null) {
        _serverUrl = loadedRoomPrefs.serverBaseUrl;
      }
      if (loadedRoomPrefs.nickname.isNotEmpty) {
        _nickname = loadedRoomPrefs.nickname;
      }
      if (storedFavVideos != null) {
        _favoriteVideoIds = storedFavVideos.toSet();
      }
      _externalFavoriteVideos = parsedExternalFavs;
      if (storedGridDensity != null) {
        _gridDensity = CadenceGridDensity.parse(storedGridDensity);
      }
    });
    _reconcileExternalFavoriteRatings();
    _reconcileRecentHistoryRatings();
    _syncVisibleHistoryNotifier();
    _settingsChangeTick.value++;
    await _refreshRooms(fetchSummaries: false);
  }

  /// Monotonically latches any observed adult rating (`installed` or `catalog`)
  /// onto persisted external video favorites (including legacy entries that
  /// lacked an `isAdult` field) so subsequent upgrades to a safe version or
  /// cold reboots can never re-expose previously adult favorites while
  /// `showNsfw == false`.
  void _reconcileExternalFavoriteRatings() {
    var changed = false;
    if (_externalFavoriteVideos.isNotEmpty) {
      final updated = Map<String, _ExternalFavoriteVideo>.from(
        _externalFavoriteVideos,
      );
      for (final entry in _externalFavoriteVideos.entries) {
        final fav = entry.value;
        if (fav.isAdult == true) continue;
        final catalog = _findCatalogPlugin(fav.repoUrl, fav.pluginId);
        final installed = _findInstalledPlugin(fav.repoUrl, fav.pluginId);
        if (_isPluginManifestAdult(installed) ||
            _isPluginManifestAdult(catalog)) {
          updated[entry.key] = fav.copyWith(isAdult: true);
          changed = true;
        }
      }
      if (changed) {
        _externalFavoriteVideos = updated;
        _externalFavoritesRevision++;
        _externalFavoritesDirty = true;
      }
    }
    if (changed || _externalFavoritesDirty) {
      unawaited(_persistExternalFavorites());
    }
  }

  bool get _hasMountedScaffold =>
      (_scaffoldKey.currentState?.mounted ?? false) ||
      Scaffold.maybeOf(context) != null;

  void _notifyExternalFavoritePersistFailure({required bool force}) {
    if (!mounted || (!force && _externalFavFailureNotified)) return;
    if (_hasMountedScaffold) {
      _externalFavFailureNotified = true;
      _pendingExternalFavFailureSnack = false;
      _showSnack(_externalFavPersistFailureMsg);
    } else {
      _pendingExternalFavFailureSnack = true;
    }
  }

  void _schedulePendingExternalFavFailureSnackIfNeeded() {
    if (!_pendingExternalFavFailureSnack ||
        !_externalFavoritesDirty ||
        _externalFavFailureNotified ||
        _pendingExternalFavSnackScheduled) {
      return;
    }
    _pendingExternalFavSnackScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingExternalFavSnackScheduled = false;
      if (!mounted ||
          !_pendingExternalFavFailureSnack ||
          !_externalFavoritesDirty ||
          _externalFavFailureNotified ||
          !_hasMountedScaffold) {
        return;
      }
      _externalFavFailureNotified = true;
      _pendingExternalFavFailureSnack = false;
      _showSnack(_externalFavPersistFailureMsg);
    });
  }

  Future<void> _persistExternalFavorites({bool notifyOnFailure = false}) {
    final previous = _externalFavPersistQueue.catchError((Object _) {});
    final next = previous.then((_) async {
      if (!_externalFavoritesDirty) return;
      final writeRevision = _externalFavoritesRevision;
      final snapshot = _externalFavoriteVideos.values
          .map((e) => e.toJson())
          .toList(growable: false);
      var persisted = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        persisted = await prefs.setString(
          _externalFavoriteVideosPrefKey,
          jsonEncode(snapshot),
        );
      } on Object {
        persisted = false;
      }
      if (persisted) {
        if (_externalFavoritesRevision == writeRevision) {
          _externalFavoritesDirty = false;
          _externalFavFailureNotified = false;
          _pendingExternalFavFailureSnack = false;
        }
        return;
      }
      _externalFavoritesDirty = true;
      _notifyExternalFavoritePersistFailure(force: notifyOnFailure);
    }).catchError((Object _) {
      // Keep the serialization chain unbroken and retain dirty state for retry.
      _externalFavoritesDirty = true;
    });
    _externalFavPersistQueue = next;
    return next;
  }

  bool _isLocalCatalogVideo(SharedMediaDescriptor descriptor) =>
      widget.localCatalog.any((item) => item.descriptor.sameTitle(descriptor));

  static String _externalFavoriteKey(
    String repoUrl,
    String pluginId,
    String mediaId,
  ) =>
      '${PluginHubController.pluginKey(repoUrl, pluginId)}::$mediaId';

  static Map<String, _ExternalFavoriteVideo> _parseExternalFavoritesJson(
    String? raw,
  ) {
    if (raw == null || raw.trim().isEmpty) {
      return <String, _ExternalFavoriteVideo>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String, _ExternalFavoriteVideo>{};
      final map = <String, _ExternalFavoriteVideo>{};
      for (final entry in decoded) {
        final parsed = _ExternalFavoriteVideo.tryFromJson(entry);
        if (parsed != null) {
          map[_externalFavoriteKey(
            parsed.repoUrl,
            parsed.pluginId,
            parsed.mediaId,
          )] = parsed;
        }
      }
      return map;
    } on Object {
      return <String, _ExternalFavoriteVideo>{};
    }
  }

  bool _isVideoFavorited(SharedMediaDescriptor descriptor) {
    if (_isLocalCatalogVideo(descriptor)) {
      return _favoriteVideoIds.contains(descriptor.mediaId);
    }
    return _externalFavoriteVideos.containsKey(
      _externalFavoriteKey(
        descriptor.repoUrl,
        descriptor.pluginId,
        descriptor.mediaId,
      ),
    );
  }

  Future<void> _toggleVideoFavoriteItem(LocalCatalogItem item) async {
    final desc = item.descriptor;
    if (_isLocalCatalogVideo(desc)) {
      final next = Set<String>.from(_favoriteVideoIds);
      if (!next.remove(desc.mediaId)) {
        next.add(desc.mediaId);
      }
      setState(() => _favoriteVideoIds = next);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_favoriteVideosPrefKey, next.toList());
      return;
    }
    final key = _externalFavoriteKey(desc.repoUrl, desc.pluginId, desc.mediaId);
    final next = Map<String, _ExternalFavoriteVideo>.from(
      _externalFavoriteVideos,
    );
    if (next.remove(key) == null) {
      final catalogMatch = _findCatalogPlugin(desc.repoUrl, desc.pluginId);
      final installedMatch = _findInstalledPlugin(desc.repoUrl, desc.pluginId);
      final isAdultAtSave = item.sourceIsAdult ||
          _isPluginManifestAdult(installedMatch) ||
          _isPluginManifestAdult(catalogMatch);
      next[key] = _ExternalFavoriteVideo(
        repoUrl: desc.repoUrl,
        pluginId: desc.pluginId,
        mediaId: desc.mediaId,
        title: desc.title.trim().isNotEmpty ? desc.title.trim() : desc.mediaId,
        sourceLabel: item.sourceLabel.trim(),
        coverUrl: _ExternalFavoriteVideo.safePersistableCoverUrl(item.coverUrl),
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
        isAdult: isAdultAtSave,
      );
    }
    setState(() => _externalFavoriteVideos = next);
    _externalFavoritesRevision++;
    _externalFavoritesDirty = true;
    await _persistExternalFavorites(notifyOnFailure: true);
  }

  Future<void> _updateComicPreferences(ComicPreferences next) async {
    final localComic = widget.syncSession.localComic;
    setState(() => _fallbackComicPrefs = next);
    if (localComic != null) {
      try {
        await localComic.setPreferences(next);
      } on Object catch (error) {
        _showSnack('阅读偏好保存失败（${error.runtimeType}）');
      }
    }
    if (mounted) {
      _settingsChangeTick.value++;
      setState(() {});
    }
  }

  Future<void> _setGridDensity(CadenceGridDensity density) async {
    if (_gridDensity == density) return;
    setState(() => _gridDensity = density);
    _settingsChangeTick.value++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_gridDensityPrefKey, density.name);
  }

  SharedMediaDescriptor _resumeDescriptorForVideo(LocalCatalogItem item) {
    for (final entry in _visibleRecentHistory) {
      final d = entry.descriptor;
      if (d.mediaId == item.descriptor.mediaId &&
          d.pluginId == item.descriptor.pluginId &&
          d.repoUrl == item.descriptor.repoUrl) {
        return d;
      }
    }
    return item.descriptor;
  }

  static bool _isPluginManifestAdult(PluginManifest? plugin) =>
      plugin != null && (plugin.nsfw || plugin.contentWarning == 'nsfw');

  PluginManifest? _findCatalogPlugin(String repoUrl, String pluginId) {
    for (final p in _pluginHub.allPlugins) {
      if (p.repoUrl == repoUrl && p.id == pluginId) {
        return p;
      }
    }
    return null;
  }

  PluginManifest? _findInstalledPlugin(String repoUrl, String pluginId) {
    final catalog = _findCatalogPlugin(repoUrl, pluginId);
    if (catalog != null) {
      final installed = _pluginHub.installedManifestFor(catalog);
      if (installed != null) return installed;
    }
    for (final p in _pluginHub.installedPlugins) {
      if (p.repoUrl == repoUrl && p.id == pluginId) {
        return p;
      }
    }
    return null;
  }

  bool _isVideoSourceEnabled(SharedMediaDescriptor descriptor) {
    final isLocalCatalog = _isLocalCatalogVideo(descriptor);
    final isExternalRepo = descriptor.repoUrl.isNotEmpty &&
        descriptor.repoUrl != PluginManifest.localRepoUrl;
    final isCustomLocal =
        descriptor.repoUrl == PluginManifest.localRepoUrl && !isLocalCatalog;
    if ((isExternalRepo || isCustomLocal) && !_pluginHub.isCatalogReady) {
      return false;
    }
    final catalog = _findCatalogPlugin(descriptor.repoUrl, descriptor.pluginId);
    final installed =
        _findInstalledPlugin(descriptor.repoUrl, descriptor.pluginId);
    final effective = installed ?? catalog;
    if (effective == null) {
      if (isLocalCatalog) return true;
      return descriptor.repoUrl.isEmpty;
    }
    final isAdult = _pluginHub.isEffectivelyAdult(effective) ||
        (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
        (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
    if (isAdult && !_pluginHub.showNsfw) {
      return false;
    }
    return (effective.schemaVersion != 2 ||
            _pluginHub.isPluginInstalled(effective)) &&
        _pluginHub.isPluginEnabled(effective) &&
        _pluginHub.isVisible(effective) &&
        (installed == null || _pluginHub.isVisible(installed)) &&
        (catalog == null || _pluginHub.isVisible(catalog));
  }

  ({PluginManifest plugin, bool isAdult})? _resolveAuthorizedExternalFavorite(
    _ExternalFavoriteVideo fav,
  ) {
    final catalog = _findCatalogPlugin(fav.repoUrl, fav.pluginId);
    final installed = _findInstalledPlugin(fav.repoUrl, fav.pluginId);
    final effective = installed ?? catalog;
    if (effective == null) return null;
    if (!_pluginHub.isPluginInstalled(effective) ||
        !_pluginHub.isPluginEnabled(effective)) {
      return null;
    }
    if (catalog != null && !_pluginHub.isPluginEnabled(catalog)) {
      return null;
    }
    final isAdult = fav.isAdult == true ||
        _isPluginManifestAdult(installed) ||
        _isPluginManifestAdult(catalog);
    if (isAdult && !_pluginHub.showNsfw) {
      return null;
    }
    if (!_pluginHub.isVisible(effective)) {
      return null;
    }
    if (catalog != null && !_pluginHub.isVisible(catalog)) {
      return null;
    }
    return (plugin: effective, isAdult: isAdult);
  }

  void _syncVisibleHistoryNotifier() {
    _historyNotifier.value =
        List<SoloHistoryEntry>.unmodifiable(_visibleRecentHistory);
  }

  /// Monotonically latches any observed adult rating (`installed`, `catalog`,
  /// or persisted external favorite) onto persisted recent-watch entries so
  /// subsequent catalog refreshes, uninstalls, or reinstalls of a non-adult
  /// version never re-expose previously adult history while `showNsfw == false`.
  void _reconcileRecentHistoryRatings() {
    if (!_pluginHub.isCatalogReady || _recentHistory.isEmpty) return;
    for (final entry in _recentHistory) {
      if (entry.isAdult == true) {
        final d = entry.descriptor;
        _confirmedAdultMediaKeys
            .add(_externalFavoriteKey(d.repoUrl, d.pluginId, d.mediaId));
      }
    }
    var changed = false;
    final updated = <SoloHistoryEntry>[];
    for (final entry in _recentHistory) {
      if (entry.isAdult == true) {
        updated.add(entry);
        continue;
      }
      final desc = entry.descriptor;
      final mediaKey =
          _externalFavoriteKey(desc.repoUrl, desc.pluginId, desc.mediaId);
      final catalog = _findCatalogPlugin(desc.repoUrl, desc.pluginId);
      final installed = _findInstalledPlugin(desc.repoUrl, desc.pluginId);
      final fav = _externalFavoriteVideos[mediaKey];
      final adultNow = _confirmedAdultMediaKeys.contains(mediaKey) ||
          fav?.isAdult == true ||
          (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
          (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
      if (adultNow) {
        _confirmedAdultMediaKeys.add(mediaKey);
        updated.add(entry.copyWith(isAdult: true));
        changed = true;
      } else {
        updated.add(entry);
      }
    }
    if (!changed) return;
    _recentHistory = updated;
    _syncVisibleHistoryNotifier();
    unawaited(_runSerializedHistoryIo(
      () => _historyController.persistEntries(updated),
    ));
  }

  List<SoloHistoryEntry> get _visibleRecentHistory {
    return _recentHistory.where((entry) {
      final desc = entry.descriptor;
      final mediaKey =
          _externalFavoriteKey(desc.repoUrl, desc.pluginId, desc.mediaId);
      final catalog = _findCatalogPlugin(desc.repoUrl, desc.pluginId);
      final installed = _findInstalledPlugin(desc.repoUrl, desc.pluginId);
      final fav = _externalFavoriteVideos[mediaKey];
      final isLocalCatalog = _isLocalCatalogVideo(desc);
      final isExternalRepo = desc.repoUrl.isNotEmpty &&
          desc.repoUrl != PluginManifest.localRepoUrl;
      final isCustomLocal =
          desc.repoUrl == PluginManifest.localRepoUrl && !isLocalCatalog;

      if (isExternalRepo || isCustomLocal) {
        if (!_pluginHub.isCatalogReady) return false;
        final effective = installed ?? catalog;
        if (effective == null) return false;
        if (effective.schemaVersion == 2 &&
            !_pluginHub.isPluginInstalled(effective)) {
          return false;
        }
        final isAdult = entry.isAdult == true ||
            _confirmedAdultMediaKeys.contains(mediaKey) ||
            fav?.isAdult == true ||
            _pluginHub.isEffectivelyAdult(effective) ||
            (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
            (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
        if (isAdult && !_pluginHub.showNsfw) {
          return false;
        }
        if (!_pluginHub.isVisible(effective)) return false;
        if (installed != null && !_pluginHub.isVisible(installed)) return false;
        if (catalog != null && !_pluginHub.isVisible(catalog)) return false;
        return true;
      }

      if ((entry.isAdult == true ||
              _confirmedAdultMediaKeys.contains(mediaKey) ||
              fav?.isAdult == true) &&
          !_pluginHub.showNsfw) {
        return false;
      }
      if (((installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
              (catalog != null && _pluginHub.isEffectivelyAdult(catalog))) &&
          !_pluginHub.showNsfw) {
        return false;
      }
      if (installed != null && !_pluginHub.isVisible(installed)) return false;
      if (catalog != null && !_pluginHub.isVisible(catalog)) return false;
      if (desc.repoUrl.isEmpty && !_pluginHub.showNsfw) {
        final hasAdultMatch = _pluginHub.allPlugins.any(
              (p) => p.id == desc.pluginId && _pluginHub.isEffectivelyAdult(p),
            ) ||
            _pluginHub.installedPlugins.any(
              (p) => p.id == desc.pluginId && _pluginHub.isEffectivelyAdult(p),
            );
        if (hasAdultMatch) return false;
      }
      return true;
    }).toList();
  }

  LocalCatalogItem _buildPluginVideoCatalogItem(
    PluginManifest plugin,
    MediaSearchItem item,
    MediaDetail detail, {
    bool forceAdult = false,
  }) {
    final firstEp = detail.lines.first.episodes.first;
    final installed = _findInstalledPlugin(plugin.repoUrl, plugin.id);
    final catalog = _findCatalogPlugin(plugin.repoUrl, plugin.id);
    return LocalCatalogItem(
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
      sourceLang: plugin.lang,
      sourceIsAdult: forceAdult ||
          _isPluginManifestAdult(plugin) ||
          _isPluginManifestAdult(installed) ||
          _isPluginManifestAdult(catalog),
    );
  }

  Future<void> _openPluginVideoDetail(
    PluginManifest plugin,
    MediaSearchItem item, {
    bool forceAdult = false,
  }) async {
    bool isStillAuthorized() {
      final installed = _findInstalledPlugin(plugin.repoUrl, plugin.id);
      final catalog = _findCatalogPlugin(plugin.repoUrl, plugin.id);
      final effective = installed ?? plugin;
      final isAdult = forceAdult ||
          _isPluginManifestAdult(plugin) ||
          _isPluginManifestAdult(installed) ||
          _isPluginManifestAdult(catalog);
      if (isAdult && !_pluginHub.showNsfw) return false;
      if (!_pluginHub.isPluginInstalled(effective) ||
          !_pluginHub.isPluginEnabled(effective) ||
          !_pluginHub.isVisible(effective) ||
          !_pluginHub.isVisible(plugin)) {
        return false;
      }
      if (catalog != null &&
          (!_pluginHub.isPluginEnabled(catalog) ||
              !_pluginHub.isVisible(catalog))) {
        return false;
      }
      return true;
    }

    if (!isStillAuthorized()) {
      return;
    }
    final startCatalogRev = _pluginHub.catalogRevision;
    final startVisibilityRev = _pluginHub.visibilityRevision;
    final effectivePlugin =
        _findInstalledPlugin(plugin.repoUrl, plugin.id) ?? plugin;
    try {
      final detail = await _pluginHub.getDetail(effectivePlugin, item.mediaId);
      if (!mounted ||
          startCatalogRev != _pluginHub.catalogRevision ||
          startVisibilityRev != _pluginHub.visibilityRevision ||
          !isStillAuthorized()) {
        return;
      }
      if (detail.lines.isEmpty || detail.lines.first.episodes.isEmpty) {
        _showSnack('该影片暂无可播线路或剧集');
        return;
      }
      final catalogItem = _buildPluginVideoCatalogItem(
        effectivePlugin,
        item,
        detail,
        forceAdult: forceAdult,
      );
      await _openVideoDetail(catalogItem);
    } on Object catch (e) {
      if (mounted &&
          startCatalogRev == _pluginHub.catalogRevision &&
          startVisibilityRev == _pluginHub.visibilityRevision &&
          isStillAuthorized()) {
        _showSnack('加载影片详情失败：${PluginHubController.formatPluginError(e)}');
      }
    }
  }

  Future<void> _openVideoDetail(LocalCatalogItem item) async {
    if (item.sourceIsAdult) {
      final d = item.descriptor;
      _confirmedAdultMediaKeys
          .add(_externalFavoriteKey(d.repoUrl, d.pluginId, d.mediaId));
    }
    _syncVisibleHistoryNotifier();
    final matching = _visibleRecentHistory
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
        builder: (detailContext) => VideoDetailPage(
          item: item,
          initialFavorited: _isVideoFavorited(item.descriptor),
          lastWatchedEpId: lastEntry?.descriptor.epId,
          watchedEpIds: watchedEpIds,
          historyListenable: _historyNotifier,
          pluginHub: _pluginHub,
          onToggleFavorite: () => unawaited(_toggleVideoFavoriteItem(item)),
          onPlayEpisode: (desc, lines) {
            unawaited(_openSolo(
              desc,
              lines: lines,
              forceAdult: item.sourceIsAdult,
              resumeFromHistory: desc.startPositionMs > 0,
              callerRoute: ModalRoute.of(detailContext),
            ));
          },
          onCoWatch: (desc, lines) {
            unawaited(_openSolo(
              desc,
              lines: lines,
              autoOpenHotPromote: true,
              forceAdult: item.sourceIsAdult,
              resumeFromHistory: desc.startPositionMs > 0,
              callerRoute: ModalRoute.of(detailContext),
            ));
          },
        ),
      ),
    );
  }

  Future<void> _persistNicknameIfChanged(String candidate) async {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty || trimmed == _nickname) return;
    setState(() => _nickname = trimmed);
    try {
      await _roomPreferences.update(
        _roomPreferences.value.copyWith(nickname: trimmed),
      );
    } on Object {
      // Ignore persistence error when server URL is invalid.
    }
  }

  List<SavedSpace> _fallbackMemorySpaces(String? serverFilter) {
    final items = <SavedSpace>[..._memorySpaces.values];
    if (items.isEmpty && widget.initialDuoSummary != null) {
      final duo = widget.initialDuoSummary!;
      final base = isValidConfiguredServerUrl(_serverUrl)
          ? AppConfig.normalizeServerBaseUrl(_serverUrl)
          : AppConfig.defaultServerUrl;
      items.add(
        SavedSpace(
          SpaceCredentials(
            serverBaseUrl: base,
            spaceId: duo.spaceId,
            spaceName: duo.spaceName,
            mode: SessionMode.duoPrivate,
            deviceId: widget.deviceId,
            nickname: _nickname,
            token: 'preview',
            inviteCode: duo.inviteCode,
          ),
          DateTime.now().millisecondsSinceEpoch,
          duo.hasResumeMedia && !duo.isComic
              ? SharedMediaDescriptor(
                  pluginId: 'preview',
                  repoUrl: '',
                  mediaId: duo.spaceId,
                  lineIndex: 0,
                  epId: 'resume',
                  title: duo.lastMediaTitle,
                  episodeTitle: duo.lastEpisodeTitle,
                  startPositionMs: duo.lastPosMs,
                )
              : null,
          isLocked: duo.isLocked,
          memberCount: duo.isLocked ? 2 : 1,
          maxMembers: 2,
          onlineCount: duo.partnerOnline ? 2 : 1,
        ),
      );
    }
    if (serverFilter != null && isValidConfiguredServerUrl(serverFilter)) {
      final normalized = AppConfig.normalizeServerBaseUrl(serverFilter);
      return items
          .where((s) => s.credentials.serverBaseUrl == normalized)
          .toList();
    }
    return items;
  }

  Future<void> _refreshRooms({bool fetchSummaries = true}) async {
    final generation = ++_roomsRefreshGeneration;
    final store = widget.syncSession.credentialsStore;
    final hasServer = isValidConfiguredServerUrl(_serverUrl);
    final serverFilter = hasServer ? _serverUrl : null;
    List<SavedSpace> savedList;
    try {
      if (store != null) {
        savedList = await store.listSavedSpaces(serverBaseUrl: serverFilter);
        if (savedList.isEmpty && _memorySpaces.isNotEmpty) {
          savedList = _fallbackMemorySpaces(serverFilter);
        }
      } else {
        savedList = _fallbackMemorySpaces(serverFilter);
      }
    } on FormatException {
      if (mounted) {
        setState(() => _roomsError = '本机房间记录损坏，无法读取');
      }
      return;
    } on PlatformException {
      if (mounted) {
        setState(() => _roomsError = '无法读取本机房间记录，请稍后重试');
      }
      return;
    }

    if (!mounted || generation != _roomsRefreshGeneration) return;
    setState(() {
      _rooms = savedList
          .map(
            (s) => RoomDisplayItem(
              saved: s,
              offlineFallback: !hasServer,
            ),
          )
          .toList();
      _roomsOfflineMode = !hasServer;
      _loadingRoomSummaries = fetchSummaries && hasServer && savedList.isNotEmpty;
    });

    if (!fetchSummaries || !hasServer || savedList.isEmpty) return;

    try {
      final summaries = await _api.fetchRoomSummaries(
        serverBaseUrl: _serverUrl,
        spaces: savedList.map((s) => s.credentials).toList(),
      );
      if (!mounted || generation != _roomsRefreshGeneration) return;

      if (summaries.isEmpty) {
        setState(() {
          _loadingRoomSummaries = false;
          _roomsOfflineMode = true;
          _rooms = savedList
              .map((s) => RoomDisplayItem(saved: s, offlineFallback: true))
              .toList();
        });
        return;
      }

      // Write back fresh live metadata into local store without touching tokens.
      if (store != null) {
        for (final entry in summaries.entries) {
          final summary = entry.value;
          if (summary.status != RoomSummaryStatus.ok) continue;
          try {
            await store.updateMetadata(
              touchActivity: false,
              serverBaseUrl: summary.serverBaseUrl,
              spaceId: summary.spaceId,
              spaceName: summary.spaceName,
              description: summary.description,
              controlMode: summary.controlMode,
              isLocked: summary.isLocked,
              ownerId: summary.ownerId,
              presenterId: summary.presenterId,
              presenterNickname: summary.presenterNickname,
              memberCount: summary.memberCount,
              maxMembers: summary.maxMembers,
              onlineCount: summary.onlineCount,
              lastMedia: summary.lastMedia,
              lastComic: summary.lastComic,
              clearLastMedia:
                  summary.lastMedia == null && summary.lastComic == null,
            );
          } on Object {
            // Best-effort cache refresh; never interrupt UI display.
          }
        }
      }

      if (!mounted || generation != _roomsRefreshGeneration) return;
      setState(() {
        _loadingRoomSummaries = false;
        _roomsOfflineMode = false;
        _rooms = savedList
            .map(
              (s) => RoomDisplayItem(
                saved: s,
                summary: summaries[s.credentials.spaceId],
                offlineFallback: false,
              ),
            )
            .toList();
      });
    } on Object {
      if (!mounted || generation != _roomsRefreshGeneration) return;
      setState(() {
        _loadingRoomSummaries = false;
        _roomsOfflineMode = true;
        _rooms = savedList
            .map((s) => RoomDisplayItem(saved: s, offlineFallback: true))
            .toList();
      });
    }
  }

  int _historyRefreshGeneration = 0;
  int _soloOpenGeneration = 0;
  _PendingSoloOpen? _activePendingSoloOpen;
  Future<void>? _historyIoQueue;
  bool _watchRouteActive = false;

  Future<T> _runSerializedHistoryIo<T>(Future<T> Function() task) {
    final previous = _historyIoQueue;
    final next = previous == null
        ? task()
        : previous.catchError((Object _) {}).then((_) => task());
    late final Future<void> tracked;
    tracked = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace _) {
        debugPrint(
          'Cadence: serialized history IO failed (${error.runtimeType})',
        );
      },
    ).whenComplete(() {
      if (identical(_historyIoQueue, tracked)) {
        _historyIoQueue = null;
      }
    });
    _historyIoQueue = tracked;
    return next;
  }

  void _handleSoloMediaOpened(
    SharedMediaDescriptor descriptor,
    bool isAdult, {
    SharedMediaDescriptor? previousMedia,
    bool previousIsAdult = false,
  }) {
    if (!mounted) return;
    bool resolveAdult(SharedMediaDescriptor target, bool hint) {
      final key = _externalFavoriteKey(
        target.repoUrl,
        target.pluginId,
        target.mediaId,
      );
      final catalog = _findCatalogPlugin(target.repoUrl, target.pluginId);
      final installed = _findInstalledPlugin(target.repoUrl, target.pluginId);
      final savedFav = _externalFavoriteVideos[key];
      final adult = hint ||
          _confirmedAdultMediaKeys.contains(key) ||
          savedFav?.isAdult == true ||
          (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
          (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
      if (adult) {
        _confirmedAdultMediaKeys.add(key);
        widget.localPlayer.markMediaAdult(target);
      }
      return adult;
    }

    final isAdultAtSave = resolveAdult(descriptor, isAdult);
    final hasDistinctPrevious =
        previousMedia != null && !previousMedia.sameEpisode(descriptor);
    final prevAdultAtSave =
        hasDistinctPrevious ? resolveAdult(previousMedia, previousIsAdult) : false;

    final commitRefreshGen = _historyRefreshGeneration;
    unawaited(_runSerializedHistoryIo(() async {
      final entries = await _historyController.recordWatch(
        descriptor,
        isAdult: isAdultAtSave ? true : null,
        previousMedia: hasDistinctPrevious ? previousMedia : null,
        previousIsAdult: prevAdultAtSave ? true : null,
      );
      if (!mounted || _historyRefreshGeneration != commitRefreshGen) return;
      setState(() {
        _recentHistory = entries;
      });
      _reconcileRecentHistoryRatings();
      _syncVisibleHistoryNotifier();
    }));
  }

  Future<void> _flushPendingHistoryIo() async {
    while (_historyIoQueue != null) {
      final pending = _historyIoQueue!;
      await pending;
      if (identical(_historyIoQueue, pending)) break;
    }
  }

  bool _isPendingSoloOpenStillValid(_PendingSoloOpen pending) {
    if (!mounted) return false;
    if (pending.generation != _soloOpenGeneration) return false;
    if (_activeTab != pending.tab) return false;
    if (pending.catalogRevision != _pluginHub.catalogRevision ||
        pending.visibilityRevision != _pluginHub.visibilityRevision) {
      return false;
    }
    final route = pending.expectedRoute;
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  Future<void> _refreshSoloHistory({bool flushPending = true}) async {
    final generation = ++_historyRefreshGeneration;
    if (flushPending) {
      await widget.localPlayer.flushPendingHistoryPersist();
      if (!mounted || generation != _historyRefreshGeneration) return;
    }
    final entries =
        await _runSerializedHistoryIo(() => _historyController.loadEntries());
    if (!mounted || generation != _historyRefreshGeneration) return;
    setState(() {
      _recentHistory = entries;
    });
    _reconcileRecentHistoryRatings();
    _syncVisibleHistoryNotifier();
  }

  Future<void> _openSolo(
    SharedMediaDescriptor item, {
    List<PlayLine>? lines,
    bool autoOpenHotPromote = false,
    bool forceAdult = false,
    bool? resumeFromHistory,
    ModalRoute<dynamic>? callerRoute,
  }) async {
    if (_watchRouteActive) return;
    final expectedRoute = callerRoute ?? ModalRoute.of(context);
    final shouldRefreshResumePos =
        resumeFromHistory ?? (item.startPositionMs > 0);
    final targetSignature = [
      identityHashCode(expectedRoute),
      _activeTab.name,
      item.repoUrl,
      item.pluginId,
      item.mediaId,
      item.lineIndex,
      item.epId,
      shouldRefreshResumePos,
      autoOpenHotPromote,
      forceAdult,
    ].join('\u001f');

    final existing = _activePendingSoloOpen;
    if (existing != null &&
        _isPendingSoloOpenStillValid(existing) &&
        existing.targetSignature == targetSignature) {
      return;
    }

    final openGen = ++_soloOpenGeneration;
    final request = _PendingSoloOpen(
      generation: openGen,
      tab: _activeTab,
      catalogRevision: _pluginHub.catalogRevision,
      visibilityRevision: _pluginHub.visibilityRevision,
      expectedRoute: expectedRoute,
      targetSignature: targetSignature,
    );
    _activePendingSoloOpen = request;

    bool canStillOpen(SharedMediaDescriptor candidate) {
      if (!mounted) return false;
      if (_watchRouteActive) return false;
      if (!identical(_activePendingSoloOpen, request)) return false;
      if (!_isPendingSoloOpenStillValid(request)) return false;
      final catalog = _findCatalogPlugin(candidate.repoUrl, candidate.pluginId);
      final installed =
          _findInstalledPlugin(candidate.repoUrl, candidate.pluginId);
      final sourceIsAdultNow = forceAdult ||
          (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
          (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
      if (sourceIsAdultNow && !_pluginHub.showNsfw) return false;
      if (shouldRefreshResumePos && !_pluginHub.showNsfw) {
        final mediaKey = _externalFavoriteKey(
          candidate.repoUrl,
          candidate.pluginId,
          candidate.mediaId,
        );
        final savedFav = _externalFavoriteVideos[mediaKey];
        final entryAdult = _recentHistory.any(
          (e) => e.descriptor.sameTitle(candidate) && e.isAdult == true,
        );
        if (entryAdult ||
            _confirmedAdultMediaKeys.contains(mediaKey) ||
            savedFav?.isAdult == true) {
          return false;
        }
      }
      if (!_isVideoSourceEnabled(candidate)) return false;
      return true;
    }

    late final SharedMediaDescriptor readyItem;
    try {
      if (widget.localPlayer.hasPendingHistoryPersist) {
        await widget.localPlayer.flushPendingHistoryPersist();
        if (!canStillOpen(item)) return;
      }

      if (_historyIoQueue != null) {
        await _flushPendingHistoryIo();
        if (!canStillOpen(item)) return;
      }

      var effectiveItem = item;
      if (shouldRefreshResumePos) {
        final latestRecord = await LocalHistoryStore.loadRecord();
        if (!canStillOpen(item)) return;
        if (latestRecord != null && item.sameEpisode(latestRecord.media)) {
          final isHiddenAdultRecord = !_pluginHub.showNsfw &&
              (latestRecord.isAdult ||
                  await LocalHistoryStore.isMarkedAdultInRecentHistory(
                    latestRecord.media,
                  ));
          if (!canStillOpen(item)) return;
          if (isHiddenAdultRecord) return;
          effectiveItem = item.copyWith(
            startPositionMs: latestRecord.media.startPositionMs,
          );
        }
      }
      if (!canStillOpen(effectiveItem)) return;

      // Irreversible WatchPage push point: recordWatch is deferred until
      // LocalPlayerController actually opens and commits playback
      // (`onSoloMediaOpened`), so resolving cancellations or stream errors
      // leave persisted history and activity timestamps untouched.
      final mediaKey = _externalFavoriteKey(
        effectiveItem.repoUrl,
        effectiveItem.pluginId,
        effectiveItem.mediaId,
      );
      final catalog =
          _findCatalogPlugin(effectiveItem.repoUrl, effectiveItem.pluginId);
      final installed =
          _findInstalledPlugin(effectiveItem.repoUrl, effectiveItem.pluginId);
      final savedFav = _externalFavoriteVideos[mediaKey];
      final isAdultAtSave = forceAdult ||
          _confirmedAdultMediaKeys.contains(mediaKey) ||
          savedFav?.isAdult == true ||
          (installed != null && _pluginHub.isEffectivelyAdult(installed)) ||
          (catalog != null && _pluginHub.isEffectivelyAdult(catalog));
      if (isAdultAtSave) {
        _confirmedAdultMediaKeys.add(mediaKey);
        widget.localPlayer.markMediaAdult(effectiveItem);
      }
      widget.syncSession.detachToSoloMode();
      readyItem = effectiveItem;
      _watchRouteActive = true;
    } finally {
      if (identical(_activePendingSoloOpen, request)) {
        _activePendingSoloOpen = null;
      }
    }

    try {
      await _pushWatchPage(
        lines: lines,
        pendingMedia: readyItem,
        autoOpenHotPromote: autoOpenHotPromote,
      );
    } finally {
      _watchRouteActive = false;
    }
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
    VideoController? routeVideoController;
    Widget? cachedWatchPage;
    var lineMedia = pendingMedia;
    ({SharedMediaDescriptor media, List<PlayLine> lines})? selectedVideo;
    final routeFullscreenAdapter =
        widget.fullscreenAdapter ?? MediaKitFullscreenAdapter();
    ActiveRoomMediaKind? lastObservedKind =
        soloComic != null ? ActiveRoomMediaKind.comic : null;

    Future<void> openSwitcher(BuildContext routeContext, RoomMediaKind kind) =>
        showRoomMediaSwitcherSheet(
          routeContext,
          initialKind: kind,
          session: session,
          pluginHub: _pluginHub,
          comicHub: _comicHub,
          onVideoSelected: (media, lines) {
            selectedVideo = (media: media, lines: lines);
          },
        );

    Widget obtainWatchPage(BuildContext routeContext) {
      if (widget.videoSurfaceBuilder == null) {
        routeVideoController ??= VideoController(widget.localPlayer.player);
      }
      return cachedWatchPage ??= WatchPage(
        localPlayer: widget.localPlayer,
        syncSession: widget.syncSession,
        deviceId: widget.deviceId,
        serverBaseUrl:
            widget.syncSession.activeCredentials?.serverBaseUrl ?? _serverUrl,
        nickname: _nickname,
        availableLines: lines,
        apiClient: _api,
        pluginHub: _pluginHub,
        comicHub: _comicHub,
        pendingMedia: pendingMedia,
        initialControlMode: initialControlMode,
        videoSurfaceBuilder: widget.videoSurfaceBuilder,
        sharedVideoController: routeVideoController,
        fullscreenAdapter: routeFullscreenAdapter,
        onOpenContentSwitcher: (kind) => openSwitcher(routeContext, kind),
        autoOpenHotPromote: autoOpenHotPromote,
        videoPreferences: _videoPreferences,
        roomPreferences: _roomPreferences,
      );
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnimatedBuilder(
          animation: session,
          builder: (routeContext, _) {
            final currentKind = session.activeMediaKind;
            final media = session.roomMedia;
            if (session.hasRoomSnapshot && media != lineMedia) {
              final selected = selectedVideo;
              if (selected != null && selected.media.sameTitle(media)) {
                lines = selected.lines;
                cachedWatchPage = null;
              } else if (lineMedia?.sameTitle(media) != true) {
                lines = null;
                cachedWatchPage = null;
              }
              selectedVideo = null;
              lineMedia = media;
            }
            if (!session.isSolo &&
                lastObservedKind != null &&
                lastObservedKind != currentKind) {
              if (lastObservedKind == ActiveRoomMediaKind.video &&
                  currentKind == ActiveRoomMediaKind.comic) {
                if (routeFullscreenAdapter.isFullscreen) {
                  unawaited(routeFullscreenAdapter.exitFullscreen());
                }
                final comic = session.comic.media;
                if (comic != null) {
                  final chapterText = comic.chapterTitle.isNotEmpty
                      ? ' ${comic.chapterTitle}'
                      : '';
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final messenger = ScaffoldMessenger.maybeOf(routeContext);
                    if (messenger == null || !routeContext.mounted) return;
                    messenger.hideCurrentSnackBar();
                    messenger.showSnackBar(
                      SnackBar(
                        content:
                            Text('已切换为漫画：《${comic.title}》$chapterText'),
                        duration: const Duration(milliseconds: 2200),
                      ),
                    );
                  });
                }
              } else if (lastObservedKind == ActiveRoomMediaKind.comic &&
                  currentKind == ActiveRoomMediaKind.video) {
                final video = session.roomMedia;
                if (video != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final messenger = ScaffoldMessenger.maybeOf(routeContext);
                    if (messenger == null || !routeContext.mounted) return;
                    messenger.hideCurrentSnackBar();
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('已切换为影视：${video.title}'),
                        duration: const Duration(milliseconds: 2200),
                      ),
                    );
                  });
                }
              }
            }
            if (currentKind != ActiveRoomMediaKind.none ||
                session.hasRoomSnapshot) {
              lastObservedKind = currentKind;
            }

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
                    pluginHub: _pluginHub,
                    api: _api,
                    deviceId: widget.deviceId,
                    media: reading!,
                    serverUrl:
                        session.activeCredentials?.serverBaseUrl ?? _serverUrl,
                    nickname: _nickname,
                    initialMode: initialMode,
                    roomPreferences: _roomPreferences,
                    canvasSurfaceBuilder: widget.comicCanvasBuilder,
                    onOpenContentSwitcher: () => unawaited(
                        openSwitcher(routeContext, RoomMediaKind.comic)),
                    onOpenSources: () {
                      Navigator.of(routeContext)
                          .popUntil((route) => route.isFirst);
                      setState(() => _activeTab = _HomeTab.sources);
                    });
              }
            }
            watchSurfaceMounted = true;
            return obtainWatchPage(routeContext);
          },
        ),
      ),
    );
    if (routeFullscreenAdapter.isFullscreen) {
      await routeFullscreenAdapter.exitFullscreen();
    }
    if (widget.fullscreenAdapter == null) {
      routeFullscreenAdapter.dispose();
    }
    if (!mounted) return;
    if (!session.isSolo && session.credentialsSaveError != null) {
      final creds = session.activeCredentials!;
      _memorySpaces[creds.spaceId] = SavedSpace(
        creds,
        DateTime.now().millisecondsSinceEpoch,
        null,
      );
      setState(() => _roomsError = '空间凭证保存失败，请重新连接重试');
    }
    // A replacement completes push before its incoming WatchPage can mount.
    if (widget.localPlayer.watchOwner == null) {
      session.detachToSoloMode(silent: true);
      await widget.localPlayer.stopPlayback(reason: 'watch_route_popped');
    }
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
      _settingsChangeTick.value++;
    }
    await _refreshRooms(fetchSummaries: _activeTab == _HomeTab.rooms);
  }

  void _showSnack(String message) {
    if (!mounted || !_hasMountedScaffold) return;
    final scaffoldCtx = _scaffoldKey.currentContext;
    final messenger = scaffoldCtx != null
        ? ScaffoldMessenger.maybeOf(scaffoldCtx)
        : ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    try {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 2200),
        ),
      );
    } on Object {
      // Never allow snackbar presentation errors to interrupt async flows.
    }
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

  bool _ensureServerConfigured() {
    if (!isValidConfiguredServerUrl(_serverUrl)) {
      setState(() {
        _roomsError = '尚未配置同步服务器，请点击右上角状态胶囊配置地址';
      });
      return false;
    }
    return true;
  }

  Future<void> _createRoom(CreateRoomConfig config) async {
    await _persistNicknameIfChanged(config.nickname);
    if (!_ensureServerConfigured()) return;
    setState(() {
      _busy = true;
      _roomsError = null;
    });
    final isDuo = config.mode == SessionMode.duoPrivate;
    try {
      final creds = await _api
          .createSpace(
            serverBaseUrl: _serverUrl.trim(),
            mode: config.mode,
            deviceId: widget.deviceId,
            nickname: _nickname.isEmpty ? (isDuo ? '我' : '房主') : _nickname,
            spaceName: config.spaceName,
            description: isDuo ? '' : config.description,
            maxMembers: isDuo ? 2 : config.maxMembers,
            controlMode: isDuo ? null : config.controlMode,
          )
          .onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted) return;
      _memorySpaces[creds.spaceId] = SavedSpace(
        creds,
        DateTime.now().millisecondsSinceEpoch,
        null,
        maxMembers: isDuo ? 2 : config.maxMembers,
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showSnack(
          '${isDuo ? '情侣房' : '多人房'}已创建 · 邀请码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
        );
      }
      await _pushWatchPage(
        initialControlMode: isDuo ? null : config.controlMode,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _roomsError = _formatSpaceError(e, isDuo: isDuo));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinRoom(JoinRoomConfig config) async {
    await _persistNicknameIfChanged(config.nickname);
    if (!_ensureServerConfigured()) return;
    setState(() {
      _busy = true;
      _roomsError = null;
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
      _memorySpaces[creds.spaceId] = SavedSpace(
        creds,
        DateTime.now().millisecondsSinceEpoch,
        null,
        isLocked: creds.mode == SessionMode.duoPrivate,
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      await _pushWatchPage();
    } catch (e) {
      if (mounted) {
        setState(() => _roomsError = _formatSpaceError(e, isDuo: false));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enterRoom(RoomDisplayItem item) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _roomsError = null;
    });
    try {
      final session = widget.syncSession;
      final creds = item.credentials;
      if (session.credentialsStore == null ||
          (session.credentialsSaveError != null &&
              session.activeCredentials?.spaceId == creds.spaceId)) {
        session.attachSpace(creds);
      } else {
        final ok = await session.reconnectSpace(
          serverBaseUrl: creds.serverBaseUrl,
          spaceId: creds.spaceId,
        );
        if (!ok) {
          session.attachSpace(creds);
        }
      }
      if (!mounted) return;
      await _pushWatchPage();
    } on FormatException {
      if (mounted) setState(() => _roomsError = '本机房间记录损坏，无法恢复');
    } on PlatformException {
      if (mounted) setState(() => _roomsError = '无法恢复房间连接，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leaveRoom(RoomDisplayItem item) async {
    final creds = item.credentials;
    final active = widget.syncSession.activeCredentials;
    if (active?.spaceId == creds.spaceId &&
        active?.serverBaseUrl == creds.serverBaseUrl) {
      widget.syncSession.detachToSoloMode();
    }
    final bool removed;
    try {
      removed = await _api.leaveSpace(creds);
    } on DioException {
      return _offerLocalRemoval(item);
    } on FormatException {
      return _offerLocalRemoval(item);
    }
    await _removeLocalRoom(item, removed: removed);
  }

  void _offerLocalRemoval(RoomDisplayItem item) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('退出房间失败，已保留本机记录，请稍后重试'),
      action: SnackBarAction(
        label: '仅从本机移除',
        onPressed: () => _removeLocalRoom(item, removed: false),
      ),
    ));
  }

  Future<void> _removeLocalRoom(RoomDisplayItem item,
      {required bool removed}) async {
    final creds = item.credentials;
    try {
      await widget.syncSession.credentialsStore?.delete(
        serverBaseUrl: creds.serverBaseUrl,
        spaceId: creds.spaceId,
      );
    } on FormatException {
      if (mounted) _showSnack('本机房间记录损坏，无法移除');
      return;
    } on PlatformException {
      if (mounted) _showSnack('本机房间记录移除失败，请稍后重试');
      return;
    } on StateError {
      if (mounted) _showSnack('本机房间记录移除失败，请稍后重试');
      return;
    }
    _memorySpaces.remove(creds.spaceId);
    if (!mounted) return;
    _showSnack(removed
        ? '已退出房间「${item.spaceName}」'
        : '已从本机列表移除「${item.spaceName}」');
    await _refreshRooms(fetchSummaries: false);
  }

  Future<void> _clearAllSavedRooms() async {
    _memorySpaces.clear();
    try {
      await widget.syncSession.credentialsStore?.clearAll();
    } on Object {
      // Best-effort clear.
    }
    if (!mounted) return;
    _showSnack('已清空本机已保存的房间列表');
    await _refreshRooms(fetchSummaries: false);
  }

  Future<void> _openSyncSettings() async {
    final saved = await showCadenceFormModal<bool>(
      context: context,
      builder: (_) => SyncConnectionDialog(
        initialServerUrl: _serverUrl,
        initialNickname: _nickname,
        preferences: _roomPreferences,
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        _serverUrl = _roomPreferences.value.serverBaseUrl;
        _roomsError = null;
      });
      await _refreshRooms(fetchSummaries: _activeTab == _HomeTab.rooms);
    }
  }

  @override
  void dispose() {
    if (_externalFavoritesDirty) {
      unawaited(_persistExternalFavorites());
    }
    if (widget.localPlayer.onSoloMediaOpened == _handleSoloMediaOpened) {
      widget.localPlayer.onSoloMediaOpened = null;
    }
    widget.syncSession.localComic?.removeListener(_onLocalComicChanged);
    widget.themeController?.removeListener(_onDependencyChanged);
    _videoPreferences.removeListener(_onPreferencesChanged);
    _roomPreferences.removeListener(_onRoomPreferencesChanged);
    _pluginHub.removeListener(_onDependencyChanged);
    _ownedVideoPreferences?.dispose();
    _ownedRoomPreferences?.dispose();
    _ownedPluginHub?.dispose();
    _ownedComicHub?.dispose();
    _settingsChangeTick.dispose();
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
    final comicPrefs = _effectiveComicPreferences;
    final adapter = ComicReaderAdapter(
      comic: comic,
      initialChapter: targetChapter,
      initialPageIndex: pageIndex ?? comic.lastPageIndex,
      initialReadingMode: switch (comicPrefs.layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        _ => ComicReadingMode.singlePage,
      },
      initialDirection: comicPrefs.layout == ComicLayout.rightToLeft
          ? ComicReadingDirection.rtl
          : ComicReadingDirection.ltr,
      initialPaperTheme:
          ComicPaperThemePresetMapper.fromPreset(comicPrefs.paperTheme),
      coverSinglePage: comicPrefs.singleCover,
      showCornerPageBadge: comicPrefs.showCornerPageBadge,
      preloadAheadPages: comicPrefs.preloadAheadPages,
      prefetchNextChapter: comicPrefs.prefetchNextChapter,
      duoIntimateEffectsEnabled:
          _roomPreferences.value.duoIntimateEffectsEnabled,
      onShowCornerPageBadgeChanged: (v) => unawaited(
        _updateComicPreferences(
          _effectiveComicPreferences.copyWith(showCornerPageBadge: v),
        ),
      ),
      onPaperThemeChanged: (theme) => unawaited(
        _updateComicPreferences(
          _effectiveComicPreferences.copyWith(paperTheme: theme.toPreset()),
        ),
      ),
      onPreloadAheadPagesChanged: (pages) => unawaited(
        _updateComicPreferences(
          _effectiveComicPreferences.copyWith(preloadAheadPages: pages),
        ),
      ),
      onPrefetchNextChapterChanged: (enabled) => unawaited(
        _updateComicPreferences(
          _effectiveComicPreferences.copyWith(prefetchNextChapter: enabled),
        ),
      ),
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
    final updatedLayout = switch (adapter.readingMode) {
      ComicReadingMode.webtoon => ComicLayout.strip,
      ComicReadingMode.doublePage => ComicLayout.spread,
      ComicReadingMode.singlePage =>
        adapter.direction == ComicReadingDirection.rtl
            ? ComicLayout.rightToLeft
            : ComicLayout.leftToRight,
    };
    final updatedSingleCover = adapter.coverSinglePage;
    adapter.dispose();
    if (mounted) {
      final current = _effectiveComicPreferences;
      if (current.layout != updatedLayout ||
          current.singleCover != updatedSingleCover) {
        unawaited(
          _updateComicPreferences(
            current.copyWith(
              layout: updatedLayout,
              singleCover: updatedSingleCover,
            ),
          ),
        );
      }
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
          // Android warm-up sizes can be smaller than the title and four actions.
          if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
            return const SizedBox.shrink();
          }

          final isDesktop = constraints.maxWidth >= 900;
          final isWideDesktop = constraints.maxWidth >= 1160;
          final isCompactLandscape = !isDesktop &&
              constraints.maxWidth >= 600 &&
              constraints.maxHeight < 500;
          final useSideRail = isDesktop || isCompactLandscape;
          _schedulePendingExternalFavFailureSnackIfNeeded();

          return Scaffold(
            key: _scaffoldKey,
            bottomNavigationBar: useSideRail ? null : _buildBottomNav(context),
            body: SafeArea(
              bottom: useSideRail,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (useSideRail)
                    AppleFrostedBar(
                      showRightBorder: true,
                      child: _buildNavigationRail(
                        context,
                        compact: isCompactLandscape,
                        canExpand: isWideDesktop,
                      ),
                    ),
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
      backgroundColor: Colors.transparent,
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
          icon: Icon(Icons.meeting_room_outlined),
          selectedIcon: Icon(Icons.meeting_room_rounded),
          label: Text('房间'),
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
    return AppleFrostedBar(
      showTopBorder: true,
      child: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: NavigationBar(
          backgroundColor: Colors.transparent,
          selectedIndex: _activeTab.index,
          onDestinationSelected: (i) => _selectTab(_HomeTab.values[i]),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore_rounded),
              label: '发现',
            ),
            NavigationDestination(
              icon: Icon(Icons.meeting_room_outlined),
              selectedIcon: Icon(Icons.meeting_room_rounded),
              label: '房间',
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
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                  width: CadenceTokens.hairlineWidth,
                ),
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
      _HomeTab.rooms => RoomsHubPage(
          rooms: _rooms,
          loadingSummaries: _loadingRoomSummaries,
          busy: _busy,
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
          hasServerUrl: hasServerUrl,
          offlineMode: _roomsOfflineMode,
          defaultNickname: _nickname,
          errorText: _roomsError,
          serverStatusCapsule: _buildServerStatusCapsule(
            context,
            hasServerUrl: hasServerUrl,
          ),
          mobileThemeToggle:
              isDesktop ? null : _buildThemeToggleButton(context),
          onRefresh: () => _refreshRooms(fetchSummaries: true),
          onCreateRoom: _createRoom,
          onJoinRoom: _joinRoom,
          onEnterRoom: _enterRoom,
          onLeaveRoom: _leaveRoom,
          onCopyInviteCode: (code) => unawaited(_copyCode(code, label: '邀请码')),
        ),
      _HomeTab.sources => PluginHubPanel(
          pluginHub: _pluginHub,
          comicHub: _comicHub,
          initialQuery: _externalSearchQuery,
          gridDensity: _gridDensity,
          invalidateComicOnCatalogChange: false,
          onPlayEpisode: (descriptor, lines) {
            unawaited(_openSolo(descriptor, lines: lines));
          },
          onOpenComicDetail: (comic) => unawaited(_openComicDetail(comic)),
          onOpenComicReader: (comic) => unawaited(_openComicReader(comic)),
          onOpenVideoDetail: _openPluginVideoDetail,
        ),
      _HomeTab.settings => SettingsHubPage(
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
          deviceId: widget.deviceId,
          themeController: widget.themeController,
          gridDensity: _gridDensity,
          onGridDensityChanged: (d) => unawaited(_setGridDensity(d)),
          videoPreferences: _videoPreferences,
          comicPreferences: _effectiveComicPreferences,
          onComicPreferencesChanged: (p) =>
              unawaited(_updateComicPreferences(p)),
          onResetComicPreferences: () =>
              unawaited(_updateComicPreferences(const ComicPreferences())),
          roomPreferences: _roomPreferences,
          effectiveServerUrl: _serverUrl,
          effectiveNickname: _nickname,
          onOpenSyncConnectionDialog: () => unawaited(_openSyncSettings()),
          soloHistoryCount: _visibleRecentHistory.length,
          comicShelfCount: _comicHub.shelfComics.length,
          savedRoomsCount: _rooms.length,
          onClearSavedRooms: _clearAllSavedRooms,
          showNsfw: _pluginHub.showNsfw,
          showNsfwGetter: () => _pluginHub.showNsfw,
          onShowNsfwChanged: (value) {
            final messenger = ScaffoldMessenger.maybeOf(context);
            unawaited(
              _pluginHub.setShowNsfw(value).catchError((Object _, StackTrace __) {
                if (!mounted) return;
                messenger?.showSnackBar(
                  const SnackBar(
                    content: Text('已隐藏成人内容，但部分站点数据清理失败，请重试'),
                  ),
                );
              }),
            );
          },
          mobileThemeToggle:
              isDesktop ? null : _buildThemeToggleButton(context),
          externalRefreshListenable: Listenable.merge([
            _settingsChangeTick,
            _pluginHub,
            if (widget.syncSession.localComic != null)
              widget.syncSession.localComic!,
          ]),
        ),
    };
  }

  Widget _buildDiscoveryFilterRow(
    BuildContext context, {
    required bool isDesktop,
  }) {
    final control = AppleSlidingSegmentedControl<DiscoveryMediaFilter>(
      key: const ValueKey('home_discovery_filter_segmented'),
      expand: true,
      groupValue: _discoveryFilter,
      children: const {
        DiscoveryMediaFilter.all: Row(
          key: ValueKey('home_discovery_all_segment'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.grid_view_rounded, size: 15),
            SizedBox(width: 5),
            Text('全部'),
          ],
        ),
        DiscoveryMediaFilter.video: Row(
          key: ValueKey('home_discovery_video_segment'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.movie_outlined, size: 15),
            SizedBox(width: 5),
            Text('影视'),
          ],
        ),
        DiscoveryMediaFilter.comic: Row(
          key: ValueKey('home_discovery_comic_segment'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_stories_outlined, size: 15),
            SizedBox(width: 5),
            Text('漫画'),
          ],
        ),
        DiscoveryMediaFilter.favorites: Row(
          key: ValueKey('home_discovery_favorites_segment'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.favorite_outline_rounded, size: 15),
            SizedBox(width: 5),
            Text('收藏'),
          ],
        ),
      },
      onValueChanged: (next) {
        if (next == _discoveryFilter) return;
        final leavingFavorites =
            _discoveryFilter == DiscoveryMediaFilter.favorites;
        setState(() => _discoveryFilter = next);
        if (next == DiscoveryMediaFilter.favorites) {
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
    );

    if (isDesktop) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: control,
        ),
      );
    }
    return control;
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
            final colorScheme = Theme.of(ctx).colorScheme;
            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                key: const ValueKey('home_display_options_sheet'),
                padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + extraBottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppleSheetHeader(
                      title: '显示与排序',
                      showGrabber: false,
                      onClose: () => Navigator.of(ctx).pop(),
                    ),
                    const SizedBox(height: 16),
                    AppleGroupedSection(
                      header: '网格舒适度',
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child:
                              AppleSlidingSegmentedControl<CadenceGridDensity>(
                            key: const ValueKey('home_grid_density_segmented'),
                            expand: true,
                            groupValue: _gridDensity,
                            children: {
                              for (final d in CadenceGridDensity.values)
                                d: Text(
                                  d.label,
                                  key: ValueKey('home_density_option_${d.name}'),
                                ),
                            },
                            onValueChanged: (next) {
                              unawaited(_setGridDensity(next));
                              setSheetState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    AppleGroupedSection(
                      header: '排序方式',
                      children: [
                        for (final order in DiscoverySortOrder.values)
                          AppleGroupedRow(
                            title: order.label,
                            selected: _sortOrder == order,
                            trailing: _sortOrder == order
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 19,
                                    color: colorScheme.primary,
                                  )
                                : null,
                            onTap: () {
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
    required bool isCompactLandscape,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final titleStyle = isCompactLandscape
        ? theme.textTheme.headlineSmall
        : theme.textTheme.headlineMedium;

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
                Text('发现', style: titleStyle),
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
    final videos = widget.localCatalog
        .where((item) => _isVideoSourceEnabled(item.descriptor))
        .toList();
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
              _buildDiscoverTopBar(
                context,
                isDesktop: isDesktop,
                isCompactLandscape: isCompactLandscape,
              ),
              const SizedBox(height: 10),
              _buildDiscoveryFilterRow(context, isDesktop: isDesktop),
              SizedBox(height: isCompactLandscape ? 12 : 16),
              if (_discoveryFilter == DiscoveryMediaFilter.all)
                _buildUnifiedAllWall(
                  context,
                  videos: videos,
                  hasAnyEnabled: hasAnyEnabled,
                )
              else if (_discoveryFilter == DiscoveryMediaFilter.video &&
                  _searchCtrl.text.trim().isEmpty &&
                  videos.isEmpty &&
                  _visibleRecentHistory.isEmpty &&
                  _hasVisibleVideoFavorites)
                _buildFavoritesWall(context)
              else if (_discoveryFilter == DiscoveryMediaFilter.video)
                SoloHeroSection(
                  savedSoloMedia: _visibleRecentHistory.firstOrNull?.descriptor,
                  recentHistory: _visibleRecentHistory,
                  searchQuery: _searchCtrl.text,
                  localCatalog: videos,
                  isSourceEnabled: _isVideoSourceEnabled,
                  hasAnyEnabledSources: hasAnyEnabled,
                  externalSearching: _homeExternalSearching,
                  externalHits: _homeExternalHits
                      .where(
                        (h) =>
                            _pluginHub.isPluginInstalled(h.plugin) &&
                            _pluginHub.isPluginEnabled(h.plugin) &&
                            _pluginHub.isVisible(h.plugin),
                      )
                      .toList(),
                  partialFailureCount: _homePartialFailures.length,
                  showPartialFailureBanner: _homePartialFailures.isNotEmpty &&
                      !_homePartialBannerDismissed,
                  searchError: _homeSearchError,
                  detailError: _homeDetailError,
                  sortOrder: _sortOrder,
                  gridDensity: _gridDensity,
                  showNsfw: _pluginHub.showNsfw,
                  isPluginAdult: _pluginHub.isEffectivelyAdult,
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
                ListenableBuilder(
                  listenable: _comicHub,
                  builder: (context, _) {
                    if (_searchCtrl.text.trim().isEmpty &&
                        _comicHub.allComics.isEmpty) {
                      return DiscoveryEmptyCard(
                          onOpenPluginTab: () => _selectTab(_HomeTab.sources));
                    }
                    return ComicShelfSection(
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
                    );
                  },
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
    required List<LocalCatalogItem> videos,
    required bool hasAnyEnabled,
  }) {
    final query = _searchCtrl.text.trim();
    if (query.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SoloHeroSection(
            savedSoloMedia: _visibleRecentHistory.firstOrNull?.descriptor,
            recentHistory: _visibleRecentHistory,
            searchQuery: query,
            hasAnyEnabledSources: hasAnyEnabled,
            externalSearching: _homeExternalSearching,
            externalHits: _homeExternalHits
                .where(
                  (h) =>
                      _pluginHub.isPluginInstalled(h.plugin) &&
                      _pluginHub.isPluginEnabled(h.plugin) &&
                      _pluginHub.isVisible(h.plugin),
                )
                .toList(),
            partialFailureCount: _homePartialFailures.length,
            showPartialFailureBanner:
                _homePartialFailures.isNotEmpty && !_homePartialBannerDismissed,
            searchError: _homeSearchError,
            detailError: _homeDetailError,
            sortOrder: _sortOrder,
            gridDensity: _gridDensity,
            showTypeBadge: true,
            showNsfw: _pluginHub.showNsfw,
            isPluginAdult: _pluginHub.isEffectivelyAdult,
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
        final videoHistory = _visibleRecentHistory;
        final comicHistory = _comicHub.continueReadingComics;
        final hasVideoHistory = videoHistory.isNotEmpty;
        final hasComicHistory = comicHistory.isNotEmpty;

        final comics = List<ComicShelfEntry>.from(_comicHub.allComics);

        final entries = _buildSortedMixedEntries(
          videos: videos,
          comics: comics,
          videoHistory: videoHistory,
        );

        if (entries.isEmpty && !hasVideoHistory && _hasVisibleVideoFavorites) {
          return _buildFavoritesWall(context);
        }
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
            if (entries.isEmpty && !hasVideoHistory && !hasComicHistory)
              DiscoveryEmptyCard(
                  onOpenPluginTab: () => _selectTab(_HomeTab.sources))
            else if (entries.isNotEmpty)
              LayoutBuilder(
                builder: (context, constraints) {
                  final (:isDesktop, :gap, :cardWidth) = mihonGridLayout(
                    constraints.maxWidth,
                    density: _gridDensity,
                  );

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
          ? () => _openSolo(media, resumeFromHistory: true)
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
    final resumeChapter = comic.resumeChapter;
    final chapterTitle = resumeChapter != null
        ? comic.chapterDisplayTitle(resumeChapter)
        : '继续阅读';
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

  bool get _hasVisibleVideoFavorites => _externalFavoriteVideos.values
      .any((fav) => _resolveAuthorizedExternalFavorite(fav) != null);

  Widget _buildFavoritesWall(BuildContext context) {
    return AnimatedBuilder(
      animation: _comicHub,
      builder: (context, _) {
        final q = _searchCtrl.text.trim().toLowerCase();
        final favVideos = widget.localCatalog.where((v) {
          if (!_favoriteVideoIds.contains(v.descriptor.mediaId)) return false;
          if (q.isEmpty) return true;
          return v.descriptor.title.toLowerCase().contains(q);
        }).toList();
        final externalFavVideos =
            <({_ExternalFavoriteVideo fav, PluginManifest plugin, bool isAdult})>[];
        for (final fav in _externalFavoriteVideos.values) {
          final resolved = _resolveAuthorizedExternalFavorite(fav);
          if (resolved == null) continue;
          final plugin = resolved.plugin;
          if (q.isNotEmpty &&
              !fav.title.toLowerCase().contains(q) &&
              !plugin.name.toLowerCase().contains(q) &&
              !fav.sourceLabel.toLowerCase().contains(q)) {
            continue;
          }
          externalFavVideos.add((
            fav: fav,
            plugin: plugin,
            isAdult: resolved.isAdult,
          ));
        }
        final favComics = _comicHub.shelfComics.where((c) {
          if (_discoveryFilter == DiscoveryMediaFilter.video) return false;
          if (q.isEmpty) return true;
          return c.title.toLowerCase().contains(q) ||
              c.author.toLowerCase().contains(q);
        }).toList();

        if (favVideos.isEmpty &&
            externalFavVideos.isEmpty &&
            favComics.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: AppleEmptyState(
              key: const ValueKey('home_empty_favorites_state'),
              icon: Icons.favorite_outline_rounded,
              title: '书架收藏还是空的',
              description: '在影视或漫画详情页点按「收藏」即可固定到这里',
              primaryAction: FilledButton.icon(
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                ),
                onPressed: () => setState(() => _activeTab = _HomeTab.sources),
                icon: const Icon(Icons.extension_outlined, size: 17),
                label: const Text('前往扩展探索'),
              ),
            ),
          );
        }

        // P1-7: Share unified sorting across Favorites just like All / Video / Comic.
        final videoRecency = <String, int>{};
        for (final entry in _visibleRecentHistory) {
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

        final sortedEntries = <({
          String title,
          int updatedMs,
          int recentMs,
          int originalIndex,
          LocalCatalogItem? video,
          ({_ExternalFavoriteVideo fav, PluginManifest plugin, bool isAdult})?
              externalVideo,
          ComicShelfEntry? comic,
        })>[
          for (var i = 0; i < favVideos.length; i++)
            (
              title: favVideos[i].descriptor.title,
              updatedMs: favVideos[i].updatedAtMs,
              recentMs: videoRecency[
                      '${favVideos[i].descriptor.pluginId}|${favVideos[i].descriptor.repoUrl}|${favVideos[i].descriptor.mediaId}'] ??
                  0,
              originalIndex: i,
              video: favVideos[i],
              externalVideo: null,
              comic: null,
            ),
          for (var i = 0; i < externalFavVideos.length; i++)
            (
              title: externalFavVideos[i].fav.title,
              updatedMs: externalFavVideos[i].fav.savedAtMs,
              recentMs: videoRecency[
                      '${externalFavVideos[i].fav.pluginId}|${externalFavVideos[i].fav.repoUrl}|${externalFavVideos[i].fav.mediaId}'] ??
                  externalFavVideos[i].fav.savedAtMs,
              originalIndex: favVideos.length + i,
              video: null,
              externalVideo: externalFavVideos[i],
              comic: null,
            ),
          for (var i = 0; i < favComics.length; i++)
            (
              title: favComics[i].title,
              updatedMs: latestComicMs(favComics[i]),
              recentMs: favComics[i].lastReadAtMs,
              originalIndex: favVideos.length + externalFavVideos.length + i,
              video: null,
              externalVideo: null,
              comic: favComics[i],
            ),
        ];

        switch (_sortOrder) {
          case DiscoverySortOrder.recent:
            sortedEntries.sort((a, b) {
              if (a.recentMs != b.recentMs) {
                return b.recentMs.compareTo(a.recentMs);
              }
              return a.originalIndex.compareTo(b.originalIndex);
            });
          case DiscoverySortOrder.title:
            sortedEntries.sort((a, b) => a.title.compareTo(b.title));
          case DiscoverySortOrder.updated:
            sortedEntries.sort((a, b) {
              final cmp = b.updatedMs.compareTo(a.updatedMs);
              if (cmp != 0) return cmp;
              return a.title.compareTo(b.title);
            });
        }

        return LayoutBuilder(
          key: const ValueKey('home_favorites_wall'),
          builder: (context, constraints) {
            final (:isDesktop, :gap, :cardWidth) = mihonGridLayout(
              constraints.maxWidth,
              density: _gridDensity,
            );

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
                        : sortedEntries[i].externalVideo != null
                            ? Builder(
                                builder: (context) {
                                  final ext = sortedEntries[i].externalVideo!;
                                  final fav = ext.fav;
                                  final plugin = ext.plugin;
                                  final scopeKey =
                                      PluginHubController.pluginKey(
                                    fav.repoUrl,
                                    fav.pluginId,
                                  );
                                  final isAdult = ext.isAdult;
                                  final showAdultTag =
                                      isAdult && _pluginHub.showNsfw;
                                  return MihonPosterCard(
                                    key: ValueKey(
                                      'home_fav_ext_video_${scopeKey}_${fav.mediaId}',
                                    ),
                                    artwork: VideoPosterArtwork(
                                      mediaId: fav.mediaId,
                                      coverUrl: fav.coverUrl,
                                      paletteIndex: i,
                                    ),
                                    title: fav.title,
                                    topLeftBadge: showAdultTag ? '18+' : null,
                                    topLeftBadgeKey: showAdultTag
                                        ? ValueKey(
                                            'ext_badge_18plus_fav_${scopeKey}_${fav.mediaId}',
                                          )
                                        : null,
                                    topLeftBadgeTonal: !showAdultTag,
                                    mediaTypeBadge: '影视',
                                    enableDesktopHoverActions: false,
                                    onTap: () => unawaited(
                                      _openPluginVideoDetail(
                                        plugin,
                                        MediaSearchItem(
                                          mediaId: fav.mediaId,
                                          title: fav.title,
                                          cover: fav.coverUrl,
                                          remark: '',
                                        ),
                                        forceAdult: isAdult,
                                      ),
                                    ),
                                  );
                                },
                              )
                            : ComicCoverCard(
                                comic: sortedEntries[i].comic!,
                                showDesktopQuickResume: isDesktop,
                                showTypeBadge: true,
                                onOpenDetail: () => unawaited(
                                  _openComicDetail(sortedEntries[i].comic!),
                                ),
                                onQuickResume: () => unawaited(
                                  _openComicReader(sortedEntries[i].comic!),
                                ),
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
    final hint = switch (_discoveryFilter) {
      DiscoveryMediaFilter.comic => '搜索漫画书名、作者…',
      DiscoveryMediaFilter.video => '搜索影片…',
      DiscoveryMediaFilter.all => '搜索影视与漫画…',
      DiscoveryMediaFilter.favorites => '过滤我的收藏…',
    };
    return AppleSearchField(
      fieldKey: const ValueKey('home_search_input'),
      controller: _searchCtrl,
      focusNode: _searchFocusNode,
      hintText: hint,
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
      onClear: () {
        _invalidateExternalSearch();
        if (_discoveryFilter != DiscoveryMediaFilter.favorites) {
          unawaited(_runHomeAggregatedSearch(''));
        }
        setState(() {});
      },
    );
  }
}

/// Lightweight logical snapshot persisted under
/// `cadence_external_video_favorites_v1` for external/guoapp video favorites.
/// Strictly omits `coverHeaders`, `coverTransform`, stream URLs, and signed
/// query parameters (Red Line 3 & Red Line 6).
class _ExternalFavoriteVideo {
  final String repoUrl;
  final String pluginId;
  final String mediaId;
  final String title;
  final String sourceLabel;
  final String coverUrl;
  final int savedAtMs;
  final bool? isAdult;

  const _ExternalFavoriteVideo({
    required this.repoUrl,
    required this.pluginId,
    required this.mediaId,
    required this.title,
    required this.sourceLabel,
    required this.coverUrl,
    required this.savedAtMs,
    this.isAdult,
  });

  _ExternalFavoriteVideo copyWith({bool? isAdult}) => _ExternalFavoriteVideo(
        repoUrl: repoUrl,
        pluginId: pluginId,
        mediaId: mediaId,
        title: title,
        sourceLabel: sourceLabel,
        coverUrl: coverUrl,
        savedAtMs: savedAtMs,
        isAdult: isAdult ?? this.isAdult,
      );

  static String safePersistableCoverUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      final uri = pluginHttpUri(trimmed);
      if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
        return '';
      }
      return uri.toString();
    } on FormatException {
      return '';
    }
  }

  Map<String, Object?> toJson() => {
        'repoUrl': repoUrl,
        'pluginId': pluginId,
        'mediaId': mediaId,
        'title': title,
        'sourceLabel': sourceLabel,
        'coverUrl': safePersistableCoverUrl(coverUrl),
        'savedAtMs': savedAtMs,
        if (isAdult != null) 'isAdult': isAdult,
      };

  static _ExternalFavoriteVideo? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final repoUrl = raw['repoUrl'];
    final pluginId = raw['pluginId'];
    final mediaId = raw['mediaId'];
    final title = raw['title'];
    final sourceLabel = raw['sourceLabel'];
    final coverUrl = raw['coverUrl'];
    final savedAtMs = raw['savedAtMs'];
    final rawIsAdult = raw['isAdult'];
    if (repoUrl is! String ||
        pluginId is! String ||
        mediaId is! String ||
        title is! String) {
      return null;
    }
    if (rawIsAdult != null && rawIsAdult is! bool) {
      return null;
    }
    final cleanPluginId = pluginId.trim();
    final cleanMediaId = mediaId.trim();
    final cleanTitle = title.trim();
    if (cleanPluginId.isEmpty || cleanMediaId.isEmpty || cleanTitle.isEmpty) {
      return null;
    }
    return _ExternalFavoriteVideo(
      repoUrl: repoUrl.trim(),
      pluginId: cleanPluginId,
      mediaId: cleanMediaId,
      title: cleanTitle,
      sourceLabel: sourceLabel is String ? sourceLabel.trim() : '',
      coverUrl: coverUrl is String ? safePersistableCoverUrl(coverUrl) : '',
      savedAtMs: savedAtMs is int ? savedAtMs : 0,
      isAdult: rawIsAdult as bool?,
    );
  }
}

class _PendingSoloOpen {
  final int generation;
  final _HomeTab tab;
  final int catalogRevision;
  final int visibilityRevision;
  final ModalRoute<dynamic>? expectedRoute;
  final String targetSignature;

  const _PendingSoloOpen({
    required this.generation,
    required this.tab,
    required this.catalogRevision,
    required this.visibilityRevision,
    required this.expectedRoute,
    required this.targetSignature,
  });
}
