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
import '../comic/widgets/comic_shelf_section.dart';
import '../plugins/plugin_hub_controller.dart';
import '../watch_room/watch_page.dart';
import 'solo_history_controller.dart';
import 'widgets/plugin_hub_sheet.dart';
import 'widgets/solo_hero_section.dart';
import 'widgets/space_cards.dart';

enum _HomeTab { discover, together, sources, settings }

/// Media category filter inside the unified「发现」view.
enum DiscoveryMediaFilter { video, comic }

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

  /// Initial segment shown inside the unified「发现」tab (`影视` by default).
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
    this.initialDiscoveryFilter = DiscoveryMediaFilter.video,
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

  late final SpaceApiClient _api;
  late final SoloHistoryController _historyController;
  PluginHubController? _ownedPluginHub;
  late final PluginHubController _pluginHub;
  ComicHubController? _ownedComicHub;
  late final ComicHubController _comicHub;
  final _searchCtrl = TextEditingController();

  late String _serverUrl;
  String _nickname = '念念';
  SharedMediaDescriptor? _savedSoloMedia;
  List<SoloHistoryEntry> _recentHistory = const [];
  DuoSpaceSummary? _boundDuo;
  SpaceCredentials? _lastDuoCreds;
  SpaceCredentials? _lastPartyCreds;

  bool _busy = false;
  String? _duoError;
  String? _partyError;
  _HomeTab _activeTab = _HomeTab.discover;
  late DiscoveryMediaFilter _discoveryFilter;

  // Multi-source Home search state (external/local plugins + partial/all failures)
  int _lastObservedCatalogRevision = 0;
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
  }

  void _onDependencyChanged() {
    if (!mounted) return;
    final currentRevision = _pluginHub.catalogRevision;
    if (currentRevision != _lastObservedCatalogRevision) {
      _lastObservedCatalogRevision = currentRevision;
      if (_searchCtrl.text.trim().isNotEmpty) {
        if (_discoveryFilter == DiscoveryMediaFilter.comic) {
          unawaited(_comicHub.search(_searchCtrl.text));
        } else {
          unawaited(_runHomeAggregatedSearch(_searchCtrl.text));
        }
      }
    }
    setState(() {});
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
    if (!mounted) return;
    final storedServer = prefs.getString(_serverUrlPrefKey);
    final storedNick = prefs.getString(_nicknamePrefKey);
    if ((storedServer != null && widget.initialServerUrl == null) ||
        (storedNick != null && storedNick.isNotEmpty)) {
      setState(() {
        if (storedServer != null && widget.initialServerUrl == null) {
          _serverUrl = storedServer;
        }
        if (storedNick != null && storedNick.isNotEmpty) {
          _nickname = storedNick;
        }
      });
    }
    await _refreshDuo(widget.initialServerUrl ?? storedServer);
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
    }
  }

  Future<void> _openSolo(
    SharedMediaDescriptor item, {
    List<PlayLine>? lines,
  }) async {
    widget.syncSession.detachToSoloMode();
    unawaited(_historyController.recordWatch(item));
    await _pushWatchPage(lines: lines, pendingMedia: item);
    if (mounted) await _refreshSoloHistory();
  }

  Future<void> _pushWatchPage({
    List<PlayLine>? lines,
    SharedMediaDescriptor? pendingMedia,
    String? initialControlMode,
    ComicMedia? soloComic,
    SessionMode initialMode = SessionMode.solo,
  }) async {
    _pluginHub.clearResolveState();
    final session = widget.syncSession;
    var reading = soloComic;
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
              } else if (!session.isSolo && reading == null) {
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
                    onOpenSources: () {
                      Navigator.of(context).popUntil((route) => route.isFirst);
                      setState(() => _activeTab = _HomeTab.sources);
                    });
              }
            }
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
        final book = _comicHub.findBook(saved) ?? saved;
        _comicHub.replaceComics([
          book.copyWith(
              lastChapterId: saved.lastChapterId,
              lastPageIndex: saved.lastPageIndex,
              lastViewportRatio: saved.lastViewportRatio,
              lastPageTotal: reader.pages.length,
              readChapterIds: saved.readChapterIds),
          ..._comicHub.allComics.where((c) => c.bookKey != book.bookKey),
        ]);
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
    final trimmed = _serverUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty ||
        uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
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
    widget.themeController?.removeListener(_onDependencyChanged);
    _pluginHub.removeListener(_onDependencyChanged);
    _ownedPluginHub?.dispose();
    _ownedComicHub?.dispose();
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
    final adapter = ComicReaderAdapter(
      comic: comic,
      initialChapter: targetChapter,
      initialPageIndex: pageIndex ?? comic.lastPageIndex,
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
    adapter.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasServerUrl = _serverUrl.trim().isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;
        final isCompactLandscape = !isDesktop &&
            constraints.maxWidth >= 600 &&
            constraints.maxHeight < 500;
        final useSideRail = isDesktop || isCompactLandscape;

        return Scaffold(
          bottomNavigationBar: useSideRail ? null : _buildBottomNav(),
          body: SafeArea(
            bottom: useSideRail,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (useSideRail) ...[
                  _buildNavigationRail(
                    context,
                    compact: isCompactLandscape,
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
    );
  }

  Widget _buildNavigationRail(
    BuildContext context, {
    bool compact = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final rail = NavigationRail(
      minWidth: compact ? 72 : 84,
      groupAlignment: compact ? 0.0 : -0.88,
      labelType: NavigationRailLabelType.all,
      selectedIndex: _activeTab.index,
      onDestinationSelected: (index) =>
          setState(() => _activeTab = _HomeTab.values[index]),
      leading: compact
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 20),
              child: Tooltip(
                message: 'Cadence',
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
          icon: Icon(Icons.layers_outlined),
          selectedIcon: Icon(Icons.layers_rounded),
          label: Text('片源'),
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

  Widget _buildBottomNav() {
    return NavigationBar(
      selectedIndex: _activeTab.index,
      onDestinationSelected: (i) =>
          setState(() => _activeTab = _HomeTab.values[i]),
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
          icon: Icon(Icons.layers_outlined),
          selectedIcon: Icon(Icons.layers_rounded),
          label: '片源',
        ),
        NavigationDestination(
          icon: Icon(Icons.tune_outlined),
          selectedIcon: Icon(Icons.tune_rounded),
          label: '设置',
        ),
      ],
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
                border: Border.all(color: colorScheme.outlineVariant),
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
          initialQuery: _searchCtrl.text,
          trailingHeaderAction: _buildThemeToggleButton(context),
          onPlayEpisode: (descriptor, lines) {
            unawaited(_openSolo(descriptor, lines: lines));
          },
        ),
      _HomeTab.settings => _buildSettingsView(
          context,
          isDesktop: isDesktop,
          isCompactLandscape: isCompactLandscape,
        ),
    };
  }

  Widget _buildDiscoveryFilterSegment(BuildContext context) {
    return SegmentedButton<DiscoveryMediaFilter>(
      key: const ValueKey('home_discovery_filter_segmented'),
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      segments: const [
        ButtonSegment<DiscoveryMediaFilter>(
          value: DiscoveryMediaFilter.video,
          label: Text(
            '影视',
            key: ValueKey('home_discovery_video_segment'),
          ),
        ),
        ButtonSegment<DiscoveryMediaFilter>(
          value: DiscoveryMediaFilter.comic,
          label: Text(
            '漫画',
            key: ValueKey('home_discovery_comic_segment'),
          ),
        ),
      ],
      selected: {_discoveryFilter},
      onSelectionChanged: (selection) {
        final next = selection.first;
        if (next == _discoveryFilter) return;
        setState(() => _discoveryFilter = next);
        if (_searchCtrl.text.trim().isNotEmpty) {
          if (next == DiscoveryMediaFilter.comic) {
            unawaited(_comicHub.search(_searchCtrl.text));
          } else {
            unawaited(_runHomeAggregatedSearch(_searchCtrl.text));
          }
        }
      },
    );
  }

  Widget _buildDiscoverTab(
    BuildContext context, {
    required bool isDesktop,
    required bool isCompactLandscape,
  }) {
    final theme = Theme.of(context);
    final horizontalPad = isDesktop ? 36.0 : 20.0;
    final topPad = isCompactLandscape ? 16.0 : 28.0;
    final bottomPad = isCompactLandscape ? 20.0 : 36.0;
    final builtInEnabled =
        _pluginHub.isPluginEnabled(PluginHubController.builtInDemoManifest);
    final hasAnyEnabled = _pluginHub.enabledVideoPlugins.isNotEmpty;

    return SingleChildScrollView(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final wideHeader = constraints.maxWidth >= 680;
                  if (wideHeader) {
                    return Row(
                      children: [
                        Text('发现', style: theme.textTheme.headlineSmall),
                        const SizedBox(width: 16),
                        _buildDiscoveryFilterSegment(context),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 380),
                              child: _buildSearchPill(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _buildThemeToggleButton(context),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text('发现', style: theme.textTheme.headlineSmall),
                          const SizedBox(width: 12),
                          _buildDiscoveryFilterSegment(context),
                          const Spacer(),
                          _buildThemeToggleButton(context),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _buildSearchPill(context),
                    ],
                  );
                },
              ),
              SizedBox(height: isCompactLandscape ? 20 : 28),
              if (_discoveryFilter == DiscoveryMediaFilter.video)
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
                  onPlaySolo: (desc) => _openSolo(desc),
                  onOpenExternalHit: (hit) =>
                      unawaited(_openExternalHitFromHome(hit)),
                  onClearSearch: () {
                    _searchCtrl.clear();
                    unawaited(_runHomeAggregatedSearch(''));
                    setState(() {});
                  },
                  onRetrySearch: () =>
                      unawaited(_runHomeAggregatedSearch(_searchCtrl.text)),
                  onDismissPartialFailure: () =>
                      setState(() => _homePartialBannerDismissed = true),
                  onDismissDetailError: () =>
                      setState(() => _homeDetailError = null),
                  onOpenPluginTab: () =>
                      setState(() => _activeTab = _HomeTab.sources),
                )
              else
                ComicShelfSection(
                  controller: _comicHub,
                  searchQuery: _searchCtrl.text,
                  onOpenDetail: (comic) => unawaited(_openComicDetail(comic)),
                  onQuickResume: (comic) => unawaited(_openComicReader(comic)),
                  onClearSearch: () {
                    _searchCtrl.clear();
                    unawaited(_comicHub.search(''));
                    setState(() {});
                  },
                  onOpenSourcesTab: () =>
                      setState(() => _activeTab = _HomeTab.sources),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchPill(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isComic = _discoveryFilter == DiscoveryMediaFilter.comic;
    return TextField(
      key: const ValueKey('home_search_input'),
      controller: _searchCtrl,
      onChanged: (value) {
        setState(() {});
        if (isComic) {
          unawaited(_comicHub.search(value));
        } else {
          unawaited(_runHomeAggregatedSearch(value));
        }
      },
      onSubmitted: (value) {
        if (value.trim().isNotEmpty) {
          if (isComic) {
            unawaited(_comicHub.search(value));
          } else {
            unawaited(_runHomeAggregatedSearch(value));
          }
          setState(() {});
        }
      },
      decoration: InputDecoration(
        hintText: isComic ? '搜索漫画书名、作者…' : '搜索影片…',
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
                  if (isComic) {
                    unawaited(_comicHub.search(''));
                  } else {
                    unawaited(_runHomeAggregatedSearch(''));
                  }
                  setState(() {});
                },
              )
            : null,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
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
                  const SizedBox(width: 8),
                  _buildThemeToggleButton(context),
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
    final horizontalPad = isDesktop ? 36.0 : 20.0;
    final topPad = isCompactLandscape ? 16.0 : 28.0;
    final bottomPad = isCompactLandscape ? 20.0 : 36.0;

    return SingleChildScrollView(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('设置', style: theme.textTheme.headlineSmall),
                  const Spacer(),
                  _buildThemeToggleButton(context),
                ],
              ),
              const SizedBox(height: 28),
              Text('外观', style: theme.textTheme.titleSmall),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('主题模式', style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        key: const ValueKey('settings_theme_mode_segmented'),
                        segments: const [
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.system,
                            icon:
                                Icon(Icons.brightness_auto_outlined, size: 17),
                            label: Text('跟随系统'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.light,
                            icon: Icon(Icons.light_mode_outlined, size: 17),
                            label: Text('明亮'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.dark,
                            icon: Icon(Icons.dark_mode_outlined, size: 17),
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
              const SizedBox(height: 28),
              Text('同看服务', style: theme.textTheme.titleSmall),
              const SizedBox(height: 10),
              Material(
                color: colorScheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: colorScheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      onTap: _openSyncSettings,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 4,
                      ),
                      leading: const Icon(Icons.person_outline_rounded),
                      title: const Text('默认昵称'),
                      subtitle: Text(_nickname),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      onTap: _openSyncSettings,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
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
              const SizedBox(height: 28),
              Text('关于', style: theme.textTheme.titleSmall),
              const SizedBox(height: 10),
              Material(
                color: colorScheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: colorScheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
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
                      subtitle: const Text('跨端同步观影播放器'),
                      trailing: Text(
                        'v0.3',
                        style: CadenceTypography.tabular(
                          theme.textTheme.labelMedium ?? const TextStyle(),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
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
