import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'core/comic/local_comic_controller.dart';
import 'core/config/room_preferences.dart';
import 'features/comic/comic_hub_controller.dart';
import 'features/comic/comic_library.dart';
import 'core/player/local_history_store.dart';
import 'core/player/local_player_controller.dart';
import 'core/player/video_buffer_config.dart';
import 'core/player/video_preferences.dart';
import 'core/platform/desktop_window_chrome_controller.dart';
import 'core/platform/site_webview_bridge.dart';
import 'core/plugin/plugin_cookie_jar.dart';
import 'core/plugin/plugin_repository_service.dart';
import 'core/plugin/plugin_source_settings_store.dart';
import 'core/sync/space_api_client.dart';
import 'core/sync/space_credentials_store.dart';
import 'core/sync/sync_session_controller.dart';
import 'features/home/home_hub_page.dart';
import 'features/plugins/plugin_hub_controller.dart';
import 'features/plugins/widgets/guoapp_import_sheet.dart'
    show GuoappImportPreview;
import 'theme/cadence_theme.dart';
import 'theme/desktop_window_frame.dart';
import 'theme/material_compat.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: CadenceApp()));
}

PluginHubController createPluginHub(
  PluginRepositoryService repository, {
  LocalComicController? localComic,
  PluginSourceSettingsStore? sourceSettingsStore,
  Future<PluginSourceSettingsStore> Function()? sourceSettingsStoreProvider,
  PluginCookieJar? cookieJar,
  PluginCookieJar Function()? cookieJarProvider,
  SiteWebViewBridge? siteWebViewBridge,
}) {
  return PluginHubController(
    repositoryService: repository,
    sourceSettingsStore: sourceSettingsStore,
    sourceSettingsStoreProvider: sourceSettingsStoreProvider,
    cookieJar: cookieJar,
    cookieJarProvider: cookieJarProvider,
    siteWebViewBridge: siteWebViewBridge,
    onPluginToggle: (plugin, enabled) =>
        repository.setPluginEnabled(plugin.id, enabled, repoUrl: plugin.repoUrl),
    onUnsubscribeRepo: repository.unsubscribe,
    onImportLocalPlugin: ({required id, required name, required code}) {
      final version = PluginHubController.extractDeclaredManifestVersion(code);
      if (version == null) {
        throw const PluginHubException('脚本缺少明确的 manifest.version 声明');
      }
      final importPlugin = PluginHubController.declaresComic(code)
          ? repository.importLocalComicPlugin
          : repository.importLocalPlugin;
      return importPlugin(
        id: id,
        name: name,
        version: version,
        sourceCode: code,
      );
    },
    onRemoveLocalPlugin: (plugin) => repository.removeLocalPlugin(plugin.id),
    onCheckUpdates: (_) async => PluginUpdateCheckResult(
      updates: [
        for (final update in await repository.checkForUpdates())
          PluginUpdateItem(
            repoUrl: update.current.repoUrl,
            current: update.current,
            latest: update.latest,
          ),
      ],
    ),
    onApplyUpdates: (update) =>
        repository.updatePlugin(update.latest.id, repoUrl: update.repoUrl),
    onApplyUpdatesWithCancel: (update, {cancelToken}) =>
        repository.updatePlugin(
      update.latest.id,
      repoUrl: update.repoUrl,
      cancelToken: cancelToken,
    ),
    onGetDetail: (plugin, mediaId) => repository.getDetail(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      mediaId: mediaId,
    ),
    onResolveStream: repository.resolve,
    onListCatalogPlugins: repository.listCatalogPlugins,
    onListInstalledPlugins: repository.listInstalledPlugins,
    onInstallPlugin: (plugin) => repository.installPlugin(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
    ),
    onUninstallPlugin: (plugin) => repository.uninstallPlugin(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
    ),
    onBrowsePopular: (plugin, {int page = 1, cancelToken}) =>
        repository.browsePopular(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      page: page,
      cancelToken: cancelToken,
    ),
    onBrowseLatest: (plugin, {int page = 1, cancelToken}) =>
        repository.browseLatest(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
      page: page,
      cancelToken: cancelToken,
    ),
    onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
      return repository.searchPluginPage(
        repoUrl: plugin.repoUrl,
        pluginId: plugin.id,
        keyword: keyword,
        page: page,
        cancelToken: cancelToken,
      );
    },
    onListRepoMetadata: repository.listRepositoryMetadata,
    onPrepareGuoappZipUrl: (url) async {
      final prepared = await repository.prepareGuoappZipFromUrl(url);
      return GuoappImportPreview(
        bundle: prepared.bundle,
        sourceHint: prepared.sourceHint,
        willOverwriteExisting: prepared.willOverwriteExisting,
        existingVersion: prepared.existingVersion,
      );
    },
    onPrepareGuoappZipFile: (path) async {
      final prepared = await repository.prepareGuoappZipFromFile(path);
      return GuoappImportPreview(
        bundle: prepared.bundle,
        sourceHint: prepared.sourceHint,
        willOverwriteExisting: prepared.willOverwriteExisting,
        existingVersion: prepared.existingVersion,
      );
    },
    onPrepareGuoappPaste: ({required manifestJson, required mainJs}) async {
      final prepared = await repository.prepareGuoappFromText(
        manifestJson: manifestJson,
        mainJs: mainJs,
      );
      return GuoappImportPreview(
        bundle: prepared.bundle,
        sourceHint: prepared.sourceHint,
        willOverwriteExisting: prepared.willOverwriteExisting,
        existingVersion: prepared.existingVersion,
      );
    },
    onImportLocalGuoapp: (bundle) => repository.importLocalGuoappModule(bundle),
    onReadGuoappManifest: (plugin) => repository.readGuoappManifest(
      repoUrl: plugin.repoUrl,
      pluginId: plugin.id,
    ),
    onClearSourceCache: (plugin) async {
      if (localComic != null) {
        await localComic.clearSourceCache(plugin.repoUrl, plugin.id);
      }
      if (plugin.isGuoapp) {
        await repository.clearGuoappSourceState(
          repoUrl: plugin.repoUrl,
          pluginId: plugin.id,
        );
      }
    },
  );
}

class CadenceApp extends StatefulWidget {
  final CadenceThemeController? themeController;
  final bool enableDefaultRepoSeeding;
  final Player? player;
  final PluginRepositoryService? pluginRepository;
  final PluginSourceSettingsStore? sourceSettingsStore;
  final PluginCookieJar? cookieJar;
  final SiteWebViewBridge? siteWebViewBridge;

  const CadenceApp({
    super.key,
    this.themeController,
    this.enableDefaultRepoSeeding = true,
    this.player,
    this.pluginRepository,
    this.sourceSettingsStore,
    this.cookieJar,
    this.siteWebViewBridge,
  });

  @override
  State<CadenceApp> createState() => _CadenceAppState();
}

class _CadenceAppState extends State<CadenceApp> with WidgetsBindingObserver {
  late final String _deviceId;
  late final Player _player;
  late final LocalHistoryStore _historyStore;
  late final VideoPreferencesController _videoPreferences;
  late final RoomPreferencesController _roomPreferences;
  late final PluginRepositoryService _pluginRepository;
  PluginCookieJar? _sharedCookieJar;
  late final SiteWebViewBridge _siteWebViewBridge;
  PluginSourceSettingsStore? _sharedSourceSettingsStore;
  Future<PluginSourceSettingsStore>? _sourceSettingsStoreFuture;
  late final PluginHubController _pluginHub;
  late final LocalPlayerController _localPlayer;
  late final LocalComicController _localComic;
  late final ComicHubController _comicHub;
  late final SpaceApiClient _spaceApi;
  late final SyncSessionController _syncSession;
  CadenceThemeController? _ownedThemeController;
  late final CadenceThemeController _themeController;

  PluginCookieJar _provideCookieJar() =>
      _sharedCookieJar ??= widget.cookieJar ?? PluginCookieJar();

  Future<PluginSourceSettingsStore> _provideSourceSettingsStore() {
    final existing = widget.sourceSettingsStore ?? _sharedSourceSettingsStore;
    if (existing != null) return Future<PluginSourceSettingsStore>.value(existing);
    return _sourceSettingsStoreFuture ??=
        SharedPreferences.getInstance().then((prefs) {
      // Fail-closed for secret storage until platform keystore transforms are injected.
      return _sharedSourceSettingsStore ??= PluginSourceSettingsStore(prefs);
    });
  }

  @override
  void initState() {
    super.initState();
    _deviceId = 'dev_${const Uuid().v4().substring(0, 8)}';
    final config =
        VideoBufferConfig(VideoBufferProfile.standard, defaultTargetPlatform);
    _player = widget.player ??
        Player(configuration: PlayerConfiguration(bufferSize: config.bufferSize));
    _historyStore = const LocalHistoryStore();
    _videoPreferences = VideoPreferencesController();
    _roomPreferences = RoomPreferencesController();
    unawaited(_videoPreferences.load());
    unawaited(_roomPreferences.load());
    _pluginRepository = widget.pluginRepository ?? PluginRepositoryService();
    _sharedCookieJar = widget.cookieJar;
    _siteWebViewBridge = widget.siteWebViewBridge ?? const SiteWebViewBridge();
    _sharedSourceSettingsStore = widget.sourceSettingsStore;
    _localComic = createLocalComic(_pluginRepository);
    _pluginHub = createPluginHub(
      _pluginRepository,
      localComic: _localComic,
      sourceSettingsStore: widget.sourceSettingsStore,
      sourceSettingsStoreProvider: _provideSourceSettingsStore,
      cookieJar: widget.cookieJar,
      cookieJarProvider: _provideCookieJar,
      siteWebViewBridge: _siteWebViewBridge,
    );
    _comicHub = createComicHub(_pluginRepository, _localComic);
    unawaited(_initializeLibrary());

    if (widget.themeController != null) {
      _themeController = widget.themeController!;
    } else {
      _ownedThemeController = CadenceThemeController();
      _themeController = _ownedThemeController!;
      unawaited(_themeController.load());
    }

    // Base layer (Red Line 1): 100% Local-First offline foundation.
    _localPlayer = LocalPlayerController(
      player: _player,
      historyStore: _historyStore,
      videoPreferences: _videoPreferences,
      resolveStream: _pluginHub.resolveStream,
      videoCatalog: _pluginHub,
    );
    if (DesktopWindowChromeController.supported) {
      DesktopWindowChromeController.shared
          .attach(onCloseRequested: _localPlayer.stopPlayback);
    }
    WidgetsBinding.instance.addObserver(this);

    // Optional overlay layer: starts dormant in SessionMode.solo (zero network calls)
    const credentials = SpaceCredentialsStore();
    _spaceApi =
        SpaceApiClient(credentialsStore: credentials, supportsComics: true);
    _syncSession = SyncSessionController(
      localPlayer: _localPlayer,
      localComic: _localComic,
      credentialsStore: credentials,
      pluginRepository: _pluginRepository,
      videoCatalog: _pluginHub,
    );
  }

  bool _catalogListenerAttached = false;

  Future<void> _initializeLibrary() async {
    try {
      await _pluginHub.loadSavedRepositories();
      await cleanupLegacyAutoComicDemo(_pluginHub);
      if (!mounted) return;
      if (!_catalogListenerAttached) {
        _catalogListenerAttached = true;
        _pluginHub.addListener(_onCatalogChanged);
      }
      _onCatalogChanged();
      if (widget.enableDefaultRepoSeeding) {
        await _pluginHub.runDefaultRepoSeeding(
          isCancelled: () => !mounted,
        );
      }
    } on Object catch (error) {
      if (mounted) {
        if (!_catalogListenerAttached) {
          _catalogListenerAttached = true;
          _pluginHub.addListener(_onCatalogChanged);
        }
        _comicHub.reportError('漫画源初始化失败，请检查扩展设置（${error.runtimeType}）');
      }
    }
  }

  int _catalogRevision = -1;
  void _onCatalogChanged() {
    if (_catalogRevision == _pluginHub.catalogRevision) return;
    _catalogRevision = _pluginHub.catalogRevision;
    _localPlayer.clearPrefetch();
    unawaited(
        restoreComicLibrary(_comicHub, _localComic.store, _pluginRepository)
            .catchError((Object error) {
      if (mounted) {
        _comicHub.reportError('漫画书架加载失败，请检查扩展与本机记录（${error.runtimeType}）');
      }
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        (defaultTargetPlatform == TargetPlatform.android &&
            state == AppLifecycleState.paused)) {
      unawaited(_localPlayer
          .setBackgroundPrefetchSuspended(state == AppLifecycleState.paused));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pluginHub.removeListener(_onCatalogChanged);
    _comicHub.dispose();
    _ownedThemeController?.dispose();
    _syncSession.dispose();
    _localComic.dispose();
    if (DesktopWindowChromeController.supported) {
      DesktopWindowChromeController.shared.detach();
    }
    _localPlayer.dispose();
    _videoPreferences.dispose();
    _roomPreferences.dispose();
    _pluginHub.dispose();
    _pluginRepository.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_syncSession, _themeController]),
      builder: (context, child) {
        return MaterialApp(
          title: 'Cadence',
          debugShowCheckedModeBanner: false,
          theme: buildCadenceLightTheme(_syncSession.mode),
          darkTheme: buildCadenceDarkTheme(_syncSession.mode),
          themeMode: _themeController.themeMode,
          themeAnimationDuration: CadenceTokens.modeTransitionDuration,
          themeAnimationCurve: CadenceTokens.modeTransitionCurve,
          builder: (context, child) => DesktopWindowFrame(
            controller: DesktopWindowChromeController.shared,
            child: child!,
          ),
          home: child,
        );
      },
      child: HomeHubPage(
        localPlayer: _localPlayer,
        syncSession: _syncSession,
        apiClient: _spaceApi,
        deviceId: _deviceId,
        historyStore: _historyStore,
        pluginHub: _pluginHub,
        comicHub: _comicHub,
        themeController: _themeController,
        videoPreferences: _videoPreferences,
        roomPreferences: _roomPreferences,
      ),
    );
  }
}
