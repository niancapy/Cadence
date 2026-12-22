import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_config.dart';
import '../../../core/player/local_history_store.dart';
import '../../../core/player/local_player_controller.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/plugin_repository_service.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/space_api_client.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../plugins/plugin_hub_controller.dart';
import '../watch_room/watch_page.dart';
import 'solo_history_controller.dart';
import 'widgets/plugin_hub_sheet.dart';
import 'widgets/solo_hero_section.dart';
import 'widgets/space_cards.dart';

enum _HomeTab { home, plugins, settings }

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
  _HomeTab _activeTab = _HomeTab.home;

  @override
  void initState() {
    super.initState();
    _serverUrl = widget.initialServerUrl ?? AppConfig.defaultServerUrl;
    _api = widget.apiClient ??
        SpaceApiClient(credentialsStore: widget.syncSession.credentialsStore);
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
    _pluginHub.addListener(_onPluginHubChanged);

    unawaited(_loadPreferences());
    unawaited(_refreshSoloHistory());
  }

  void _onPluginHubChanged() {
    if (mounted) setState(() {});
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

  Future<void> _refreshDuo(String? server) async {
    final store = widget.syncSession.credentialsStore;
    if (store == null) return;
    final selectedServer = _serverUrl;
    try {
      final saved = await store.loadLatestDuo(serverBaseUrl: server);
      if (!mounted || selectedServer != _serverUrl || saved == null) return;
      final creds = saved.credentials;
      final media = saved.lastMedia;
      final session = widget.syncSession;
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
          lastMediaTitle: media?.title ?? '',
          lastEpisodeTitle: media?.episodeTitle ?? '',
          lastPosMs: media?.startPositionMs ?? 0,
        );
      });
    } on FormatException {
      if (mounted) setState(() => _duoError = '本机双人空间记录损坏，无法读取续播进度');
    } on PlatformException {
      if (mounted) setState(() => _duoError = '无法读取双人空间记录，请检查本机存储后重试');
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
  }) async {
    _pluginHub.clearResolveState();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WatchPage(
          localPlayer: widget.localPlayer,
          syncSession: widget.syncSession,
          deviceId: widget.deviceId,
          serverBaseUrl:
              widget.syncSession.activeCredentials?.serverBaseUrl ?? _serverUrl,
          nickname: _nickname,
          availableLines: lines,
          apiClient: _api,
          pluginHub: _pluginHub,
          pendingMedia: pendingMedia,
          initialControlMode: initialControlMode,
          videoSurfaceBuilder: widget.videoSurfaceBuilder,
        ),
      ),
    );
    if (!mounted) return;
    final session = widget.syncSession;
    if (session.isDuoPrivate && session.credentialsSaveError != null) {
      final creds = session.activeCredentials!;
      setState(() {
        _lastDuoCreds = creds;
        _boundDuo = DuoSpaceSummary(spaceId: creds.spaceId, spaceName: creds.spaceName);
        _duoError = '凭证保存失败，请在关闭应用前重新连接以重试保存';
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
        duration: const Duration(milliseconds: 2400),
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
        return '连接同步中转服超时，请检查服务器地址或网络（单人播放不受影响）';
      } else if (error.type == DioExceptionType.connectionError) {
        return '无法连接同步中转服，请检查地址是否正确（单人播放不受影响）';
      }
    }

    final lower = detail.toLowerCase();
    if (statusCode == 423 || lower.contains('lock') || lower.contains('423')) {
      return isDuo
          ? '该私密双人空间已绑定满 2 人并永久锁房，无法再加入第 3 台设备'
          : '该放映厅已由房主锁房，暂不允许新成员加入';
    }
    if (statusCode == 409 || lower.contains('full') || lower.contains('max')) {
      return isDuo ? '私密双人空间人数已满（2/2）' : '该放映厅人数已达上限';
    }
    if (statusCode == 404 ||
        lower.contains('404') ||
        lower.contains('invalid') ||
        lower.contains('expired')) {
      return isDuo ? '配对码无效或已失效，请核对 6 位码后重试' : '房间码无效或已过期，请核对后重试';
    }
    return '同步服务请求失败（单人本地播放不受影响）：$detail';
  }

  bool _ensureServerConfigured({required bool isDuo}) {
    final trimmed = _serverUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty ||
        uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      const msg = '尚未配置有效的同步中转服地址，请先点击「配置」填写服务器地址';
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

  Future<void> _createDuoSpace() async {
    if (!_ensureServerConfigured(isDuo: true)) return;
    setState(() {
      _busy = true;
      _duoError = null;
    });
    try {
      final creds = await _api.createSpace(
        serverBaseUrl: _serverUrl.trim(),
        mode: SessionMode.duoPrivate,
        deviceId: widget.deviceId,
        nickname: _nickname.isEmpty ? '我' : _nickname,
        spaceName: '我们的二人影院',
      ).onError<SpaceSaveException>((error, _) => error.credentials);
      if (!mounted) return;
      _lastDuoCreds = creds;
      _boundDuo = DuoSpaceSummary(
        spaceId: creds.spaceId,
        spaceName: creds.spaceName.isEmpty ? '我们的二人影院' : creds.spaceName,
        partnerNickname: '等待伴侣配对',
        isLocked: false,
        inviteCode: creds.inviteCode,
      );
      widget.syncSession.attachSpace(creds);
      if (!mounted) return;
      if (creds.inviteCode != null && creds.inviteCode!.isNotEmpty) {
        _showSnack(
          '已创建私密双人空间 · 配对码 ${CadenceTypography.formatRoomCode(creds.inviteCode!)}',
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
      if (creds != null && (session.credentialsStore == null ||
          (session.credentialsSaveError != null && session.activeCredentials == creds))) {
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
      if (mounted) setState(() => _duoError = '无法恢复双人空间，请检查本机记录后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinSpaceByCode(String code, {required bool isDuo}) async {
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
      final creds = await _api.joinSpaceByCode(
        serverBaseUrl: _serverUrl.trim(),
        code: code,
        deviceId: widget.deviceId,
        nickname: _nickname.isEmpty ? '伙伴' : _nickname,
      ).onError<SpaceSaveException>((error, _) => error.credentials);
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
    if (!_ensureServerConfigured(isDuo: false)) return;
    setState(() {
      _busy = true;
      _partyError = null;
    });
    try {
      final creds = await _api.createSpace(
        serverBaseUrl: _serverUrl.trim(),
        mode: SessionMode.partyRoom,
        deviceId: widget.deviceId,
        nickname: _nickname.isEmpty ? '房主' : _nickname,
        spaceName: config.spaceName,
        maxMembers: config.maxMembers,
        // TODO(merge-codex): 主干合入 SpaceApiClient.createSpace(controlMode:) 后
        // 直接透传 `controlMode: config.initialControlMode`。
        // 当前同时透传至 WatchPage，在建房连上会话后通过 SyncSessionController 对齐控场模式。
      ).onError<SpaceSaveException>((error, _) => error.credentials);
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
    final result = await showDialog<({String serverUrl, String nickname})>(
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

  Future<void> _openPluginHubModal() async {
    await showPluginHubSheet(
      context,
      pluginHub: _pluginHub,
      initialQuery: _searchCtrl.text,
      onPlayEpisode: (descriptor, lines) {
        unawaited(_openSolo(descriptor, lines: lines));
      },
    );
  }

  @override
  void dispose() {
    _pluginHub.removeListener(_onPluginHubChanged);
    _ownedPluginHub?.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final hasServerUrl = _serverUrl.trim().isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isCompact = width < 600;
        final isMedium = width >= 600 && width < 840;
        final isExpanded = width >= 840;
        final isWideCinema = width >= 1200;

        return Scaffold(
          backgroundColor: tokens.surfaceCanvas,
          bottomNavigationBar: isCompact ? _buildBottomNav(tokens) : null,
          body: SafeArea(
            child: Column(
              children: [
                _buildTopBar(
                  tokens: tokens,
                  isCompact: isCompact,
                  hasServerUrl: hasServerUrl,
                ),
                if (isCompact)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: _buildSearchField(tokens),
                  ),
                Divider(height: 1, color: tokens.borderSubtle),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (isMedium) _buildMediumRail(tokens),
                      if (isExpanded)
                        _buildDesktopSidebar(
                          tokens: tokens,
                          width: isWideCinema ? 236 : 220,
                          hasServerUrl: hasServerUrl,
                        ),
                      if (!isCompact)
                        VerticalDivider(width: 1, color: tokens.borderSubtle),
                      Expanded(
                        child: _buildMainWorkspace(
                          tokens: tokens,
                          isExpanded: isExpanded,
                          isWideCinema: isWideCinema,
                          hasServerUrl: hasServerUrl,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar({
    required CadenceTokens tokens,
    required bool isCompact,
    required bool hasServerUrl,
  }) {
    return Container(
      height: 58,
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 16 : 20),
      color: tokens.surfaceCanvas,
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: tokens.borderDefault),
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 16,
              color: tokens.modePalette.accent,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'Cadence',
            style: CadenceTypography.titleCard(tokens),
          ),
          if (!isCompact) ...[
            const SizedBox(width: 20),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: _buildSearchField(tokens),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              key: const ValueKey('home_open_plugin_hub_btn'),
              onPressed: _openPluginHubModal,
              icon: Icon(
                Icons.extension_rounded,
                size: 16,
                color: tokens.modePalette.accentSoft,
              ),
              label: Text('插件源 (${_pluginHub.allPlugins.length})'),
            ),
            const SizedBox(width: 12),
          ] else
            const Spacer(),

          // Sync server status capsule (keeps relay settings out of Solo path)
          InkWell(
            key: const ValueKey('home_sync_status_capsule'),
            onTap: _openSyncSettings,
            borderRadius: BorderRadius.circular(tokens.radiusPill),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.surfaceCard,
                borderRadius: BorderRadius.circular(tokens.radiusPill),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: hasServerUrl
                          ? tokens.semanticSuccess
                          : tokens.textMuted,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isCompact
                        ? (hasServerUrl ? '同步就绪' : '单机')
                        : (hasServerUrl ? '同步中转就绪 · $_nickname' : '纯单机模式'),
                    style: CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '同步中转服与昵称设置',
            onPressed: _openSyncSettings,
            icon: Icon(
              Icons.tune_rounded,
              size: 19,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(CadenceTokens tokens) {
    return SizedBox(
      height: 38,
      child: TextField(
        key: const ValueKey('home_search_input'),
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _openPluginHubModal(),
        style: CadenceTypography.bodyCompact(tokens),
        decoration: InputDecoration(
          hintText: '搜索本地插件片源（离线纯本地可用）...',
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 18,
            color: tokens.textMuted,
          ),
          suffixIcon: _searchCtrl.text.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.close_rounded, size: 16, color: tokens.textMuted),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {});
                  },
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }

  Widget _buildDesktopSidebar({
    required CadenceTokens tokens,
    required double width,
    required bool hasServerUrl,
  }) {
    return Container(
      width: width,
      color: tokens.surfacePanel,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SidebarItem(
            icon: Icons.home_rounded,
            label: '首页 HomeHub',
            selected: _activeTab == _HomeTab.home,
            onTap: () => setState(() => _activeTab = _HomeTab.home),
          ),
          const SizedBox(height: 4),
          _SidebarItem(
            icon: Icons.extension_rounded,
            label: '本地插件源 (${_pluginHub.allPlugins.length})',
            selected: _activeTab == _HomeTab.plugins,
            onTap: () => setState(() => _activeTab = _HomeTab.plugins),
          ),
          const SizedBox(height: 4),
          _SidebarItem(
            icon: Icons.settings_rounded,
            label: '同步与偏好',
            selected: _activeTab == _HomeTab.settings,
            onTap: () => setState(() => _activeTab = _HomeTab.settings),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '同看空间',
              style: CadenceTypography.labelMicro(tokens),
            ),
          ),
          const SizedBox(height: 8),
          _SidebarItem(
            icon: Icons.favorite_rounded,
            iconColor: CadenceModePalette.duoPrivate.accent,
            label: _boundDuo?.spaceName ?? '私密双人空间',
            selected: false,
            onTap: () {
              setState(() => _activeTab = _HomeTab.home);
              if (_boundDuo != null) {
                _resumeBoundDuo();
              } else {
                _createDuoSpace();
              }
            },
          ),
          const SizedBox(height: 4),
          _SidebarItem(
            icon: Icons.groups_rounded,
            iconColor: CadenceModePalette.partyRoom.accent,
            label: '好友多人放映厅',
            selected: false,
            onTap: () => setState(() => _activeTab = _HomeTab.home),
          ),
          const Spacer(),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tokens.surfaceCard,
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasServerUrl ? '中转服已配置' : '纯单机运行中',
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  hasServerUrl ? _serverUrl : '无需服务器即可本地观影',
                  style: CadenceTypography.labelMicro(tokens),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediumRail(CadenceTokens tokens) {
    return Container(
      width: 68,
      color: tokens.surfacePanel,
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          _RailIconButton(
            icon: Icons.home_rounded,
            tooltip: '首页',
            selected: _activeTab == _HomeTab.home,
            onTap: () => setState(() => _activeTab = _HomeTab.home),
          ),
          const SizedBox(height: 8),
          _RailIconButton(
            icon: Icons.extension_rounded,
            tooltip: '本地插件源',
            selected: _activeTab == _HomeTab.plugins,
            onTap: () => setState(() => _activeTab = _HomeTab.plugins),
          ),
          const SizedBox(height: 8),
          _RailIconButton(
            icon: Icons.settings_rounded,
            tooltip: '同步设置',
            selected: _activeTab == _HomeTab.settings,
            onTap: () => setState(() => _activeTab = _HomeTab.settings),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNav(CadenceTokens tokens) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfacePanel,
        border: Border(top: BorderSide(color: tokens.borderSubtle)),
      ),
      child: NavigationBar(
        height: 62,
        backgroundColor: Colors.transparent,
        indicatorColor: tokens.modePalette.accentSurface,
        selectedIndex: _activeTab.index,
        onDestinationSelected: (i) =>
            setState(() => _activeTab = _HomeTab.values[i]),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.extension_outlined),
            selectedIcon: Icon(Icons.extension_rounded),
            label: '插件源',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune_rounded),
            label: '设置',
          ),
        ],
      ),
    );
  }

  Widget _buildMainWorkspace({
    required CadenceTokens tokens,
    required bool isExpanded,
    required bool isWideCinema,
    required bool hasServerUrl,
  }) {
    if (_activeTab == _HomeTab.plugins) {
      return PluginHubPanel(
        pluginHub: _pluginHub,
        initialQuery: _searchCtrl.text,
        onPlayEpisode: (descriptor, lines) {
          unawaited(_openSolo(descriptor, lines: lines));
        },
      );
    }
    if (_activeTab == _HomeTab.settings) {
      return _buildSettingsView(tokens);
    }

    final soloColumn = SoloHeroSection(
      savedSoloMedia: _savedSoloMedia,
      recentHistory: _recentHistory,
      searchQuery: _searchCtrl.text,
      onPlaySolo: (desc) => _openSolo(desc),
      onClearSearch: () {
        _searchCtrl.clear();
        setState(() {});
      },
      onOpenPluginTab: () => setState(() => _activeTab = _HomeTab.plugins),
    );

    final spacesColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrivateDuoCard(
          boundSpace: _boundDuo,
          busy: _busy,
          hasServerUrl: hasServerUrl,
          errorText: _duoError,
          onCreateDuo: _createDuoSpace,
          onJoinDuoByCode: (code) => _joinSpaceByCode(code, isDuo: true),
          onResumeBoundDuo: _resumeBoundDuo,
          onCopyInviteCode: _boundDuo?.inviteCode != null
              ? () => _copyCode(_boundDuo!.inviteCode!, label: '配对码')
              : null,
          onOpenSyncSettings: _openSyncSettings,
          onResetBoundDuo: _boundDuo == null
              ? null
              : () => setState(() {
                    _boundDuo = null;
                    _lastDuoCreds = null;
                  }),
        ),
        const SizedBox(height: 16),
        PartyRoomCard(
          busy: _busy,
          hasServerUrl: hasServerUrl,
          errorText: _partyError,
          activePartyCode: _lastPartyCreds?.inviteCode,
          activePartyName: _lastPartyCreds?.spaceName,
          onJoinByCode: (code) => _joinSpaceByCode(code, isDuo: false),
          onCreateParty: _createPartyRoom,
          onCopyActivePartyCode: _lastPartyCreds?.inviteCode != null
              ? () => _copyCode(_lastPartyCreds!.inviteCode!, label: '房间码')
              : null,
          onReenterParty: _lastPartyCreds != null ? _reenterLastParty : null,
          onOpenSyncSettings: _openSyncSettings,
        ),
      ],
    );

    final horizontalPad = isWideCinema ? 28.0 : 18.0;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(horizontalPad, 20, horizontalPad, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1160),
          child: isExpanded
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 62, child: soloColumn),
                    const SizedBox(width: 24),
                    Expanded(flex: 38, child: spacesColumn),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    soloColumn,
                    const SizedBox(height: 24),
                    spacesColumn,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildSettingsView(CadenceTokens tokens) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('同步与偏好设置', style: CadenceTypography.displayPage(tokens)),
              const SizedBox(height: 8),
              Text(
                '中转服仅用于私密双人与好友多人房间信令同步；不配置也不影响单人本地观影。',
                style: CadenceTypography.labelCaption(tokens),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: tokens.surfaceCard,
                  borderRadius: BorderRadius.circular(tokens.radiusCard),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SettingRow(
                      label: '同步中转服地址',
                      value: _serverUrl.trim().isEmpty
                          ? '未配置（纯单机模式）'
                          : _serverUrl,
                    ),
                    Divider(height: 24, color: tokens.borderSubtle),
                    _SettingRow(
                      label: '当前同看昵称',
                      value: _nickname,
                    ),
                    Divider(height: 24, color: tokens.borderSubtle),
                    _SettingRow(
                      label: '本机设备标识',
                      value: widget.deviceId,
                      tabular: true,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _openSyncSettings,
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: const Text('修改同步服务器与昵称'),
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

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Material(
      color: selected ? tokens.surfaceElevated : Colors.transparent,
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: iconColor ??
                    (selected ? tokens.textPrimary : tokens.textSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: CadenceTypography.bodyCompact(
                    tokens,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RailIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _RailIconButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(tokens.radiusControl),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected ? tokens.textPrimary : tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final String label;
  final String value;
  final bool tabular;

  const _SettingRow({
    required this.label,
    required this.value,
    this.tabular = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final valueStyle = CadenceTypography.bodyCompact(tokens);
    return Row(
      children: [
        Expanded(
          child: Text(label, style: CadenceTypography.labelCaption(tokens)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            style: tabular ? CadenceTypography.tabular(valueStyle) : valueStyle,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}
