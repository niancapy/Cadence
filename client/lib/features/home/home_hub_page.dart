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
  final CadenceThemeController? themeController;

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
        _boundDuo =
            DuoSpaceSummary(spaceId: creds.spaceId, spaceName: creds.spaceName);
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
      final creds = await _api
          .createSpace(
            serverBaseUrl: _serverUrl.trim(),
            mode: SessionMode.duoPrivate,
            deviceId: widget.deviceId,
            nickname: _nickname.isEmpty ? '我' : _nickname,
            spaceName: '我们的二人影院',
          )
          .onError<SpaceSaveException>((error, _) => error.credentials);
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
      final creds = await _api
          .joinSpaceByCode(
            serverBaseUrl: _serverUrl.trim(),
            code: code,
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
    widget.themeController?.removeListener(_onDependencyChanged);
    _pluginHub.removeListener(_onDependencyChanged);
    _ownedPluginHub?.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasServerUrl = _serverUrl.trim().isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isCompact = width < 600;
        final isExpanded = width >= 880;
        final isWide = width >= 1120;

        return Scaffold(
          appBar: _buildAppBar(
            context: context,
            isCompact: isCompact,
            hasServerUrl: hasServerUrl,
          ),
          bottomNavigationBar: isCompact ? _buildBottomNav() : null,
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isCompact) ...[
                NavigationRail(
                  extended: isWide,
                  labelType: isWide
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  selectedIndex: _activeTab.index,
                  onDestinationSelected: (index) =>
                      setState(() => _activeTab = _HomeTab.values[index]),
                  destinations: [
                    const NavigationRailDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: Text('首页'),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.extension_outlined),
                      selectedIcon: const Icon(Icons.extension_rounded),
                      label: Text('插件源 (${_pluginHub.allPlugins.length})'),
                    ),
                    const NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: Text('设置'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1),
              ],
              Expanded(
                child: _buildMainWorkspace(
                  context: context,
                  isExpanded: isExpanded,
                  isWide: isWide,
                  hasServerUrl: hasServerUrl,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar({
    required BuildContext context,
    required bool isCompact,
    required bool hasServerUrl,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final themeCtrl = widget.themeController;

    final themeIcon = themeCtrl?.icon ??
        (theme.brightness == Brightness.dark
            ? Icons.dark_mode_outlined
            : Icons.light_mode_outlined);
    final themeTooltip = themeCtrl?.toggleTooltip ?? '切换明亮 / 暗黑主题';

    return AppBar(
      titleSpacing: isCompact ? 12 : null,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.play_circle_filled_rounded,
            color: colorScheme.primary,
            size: 24,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Cadence',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      actions: [
        if (!isCompact)
          TextButton.icon(
            key: const ValueKey('home_open_plugin_hub_btn'),
            onPressed: _openPluginHubModal,
            icon: const Icon(Icons.extension_outlined, size: 18),
            label: Text('插件源 (${_pluginHub.allPlugins.length})'),
          ),
        if (!isCompact) const SizedBox(width: 4),
        ActionChip(
          key: const ValueKey('home_sync_status_capsule'),
          onPressed: _openSyncSettings,
          visualDensity: VisualDensity.compact,
          padding: isCompact
              ? const EdgeInsets.symmetric(horizontal: 4)
              : null,
          avatar: Icon(
            Icons.circle,
            size: 9,
            color: hasServerUrl ? tokens.semanticSuccess : colorScheme.outline,
          ),
          label: Text(
            isCompact
                ? (hasServerUrl ? '同步' : '单机')
                : (hasServerUrl ? '同步就绪 · $_nickname' : '纯单机模式'),
          ),
        ),
        IconButton(
          key: const ValueKey('home_theme_toggle_btn'),
          tooltip: themeTooltip,
          onPressed: themeCtrl == null
              ? null
              : () => unawaited(themeCtrl.cycleThemeMode()),
          icon: Icon(themeIcon),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildBottomNav() {
    return NavigationBar(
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
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings_rounded),
          label: '设置',
        ),
      ],
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return TextField(
      key: const ValueKey('home_search_input'),
      controller: _searchCtrl,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _openPluginHubModal(),
      decoration: InputDecoration(
        hintText: '搜索本地片库或插件片源（离线纯本地可用）...',
        filled: true,
        fillColor: colorScheme.surfaceContainerHigh,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _searchCtrl.text.isNotEmpty
            ? IconButton(
                tooltip: '清除搜索',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() {});
                },
              )
            : IconButton(
                tooltip: '在插件中心搜索',
                icon: const Icon(Icons.manage_search_rounded),
                onPressed: _openPluginHubModal,
              ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
    );
  }

  Widget _buildMainWorkspace({
    required BuildContext context,
    required bool isExpanded,
    required bool isWide,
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
      return _buildSettingsView(context);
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

    final horizontalPad = isWide ? 28.0 : 16.0;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(horizontalPad, 16, horizontalPad, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSearchBar(context),
              const SizedBox(height: 20),
              if (isExpanded)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 62, child: soloColumn),
                    const SizedBox(width: 24),
                    Expanded(flex: 38, child: spacesColumn),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    soloColumn,
                    const SizedBox(height: 24),
                    spacesColumn,
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsView(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.cadence;
    final themeCtrl = widget.themeController;
    final selectedMode = themeCtrl?.themeMode ??
        (theme.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('外观与同步设置', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                '支持明亮 / 暗黑 / 跟随系统主题一键切换；同步中转服仅用于双人及多人房间，不影响单人本地观影。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('外观主题', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '当前模式：${themeCtrl?.label ?? (theme.brightness == Brightness.dark ? '暗黑模式' : '明亮模式')}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SegmentedButton<ThemeMode>(
                        key: const ValueKey('settings_theme_mode_segmented'),
                        segments: const [
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.system,
                            icon: Icon(Icons.brightness_auto_outlined),
                            label: Text('跟随系统'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.light,
                            icon: Icon(Icons.light_mode_outlined),
                            label: Text('明亮'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.dark,
                            icon: Icon(Icons.dark_mode_outlined),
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
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card.outlined(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: const Text('同步中转服地址'),
                      subtitle: Text(
                        _serverUrl.trim().isEmpty
                            ? '未配置（纯单机模式）'
                            : _serverUrl,
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.person_outline_rounded),
                      title: const Text('当前同看昵称'),
                      subtitle: Text(_nickname),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.devices_outlined),
                      title: const Text('本机设备标识'),
                      subtitle: Text(
                        widget.deviceId,
                        style: CadenceTypography.tabular(
                          theme.textTheme.bodyMedium ??
                              CadenceTypography.bodyPrimary(tokens),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: _openSyncSettings,
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('修改同步服务器与昵称'),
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
