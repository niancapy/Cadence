import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/site_webview_bridge.dart';
import '../../core/plugin/default_extension_repos.dart';
import '../../core/plugin/guoapp_models.dart';
import '../../core/plugin/js_plugin_runtime.dart';
import '../../core/plugin/plugin_cookie_jar.dart';
import '../../core/plugin/plugin_http.dart';
import '../../core/plugin/plugin_models.dart';
import '../../core/plugin/plugin_repository_service.dart';
import '../../core/plugin/plugin_source_settings_store.dart';
import '../../core/plugin/source_preferences.dart';
import '../../core/protocol/ws_models.dart';
import 'widgets/guoapp_import_sheet.dart'
    show
        GuoappCommitImportCallback,
        GuoappImportPreview,
        GuoappPrepareLocalPathCallback,
        GuoappPreparePasteCallback,
        GuoappPrepareZipUrlCallback;

/// Persisted record of a user-subscribed HTTPS plugin repository.
@immutable
class SubscribedRepoRecord {
  final String repoUrl;
  final List<PluginManifest> plugins;
  final int subscribedAtMs;

  const SubscribedRepoRecord({
    required this.repoUrl,
    required this.plugins,
    required this.subscribedAtMs,
  });

  factory SubscribedRepoRecord.fromJson(Map<String, dynamic> json) {
    final repoUrl = json['repo_url'] as String? ?? '';
    final rawPlugins = (json['plugins'] as List?) ?? const [];
    return SubscribedRepoRecord(
      repoUrl: repoUrl,
      plugins: rawPlugins
          .whereType<Map>()
          .map(
            (e) => PluginManifest.fromJson(
              Map<String, dynamic>.from(e),
              repoUrl: repoUrl,
            ),
          )
          .toList(),
      subscribedAtMs: (json['subscribed_at_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'repo_url': repoUrl,
        'plugins': plugins.map((p) => p.toJson()).toList(),
        'subscribed_at_ms': subscribedAtMs,
      };
}

/// Persisted record of a locally imported JS plugin script.
@immutable
class LocalPluginRecord {
  final PluginManifest manifest;
  final String code;
  final int importedAtMs;

  const LocalPluginRecord({
    required this.manifest,
    required this.code,
    required this.importedAtMs,
  });

  factory LocalPluginRecord.fromJson(Map<String, dynamic> json) {
    final rawManifest = json['manifest'];
    if (rawManifest is! Map) {
      throw const FormatException('Invalid local plugin manifest');
    }
    final manifestMap = Map<String, dynamic>.from(rawManifest);
    final id = manifestMap['id'];
    final name = manifestMap['name'];
    final code = json['code'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        code is! String ||
        code.trim().isEmpty) {
      throw const FormatException('Invalid local plugin record');
    }
    return LocalPluginRecord(
      manifest: PluginManifest.fromJson(
        manifestMap,
        repoUrl: PluginHubController.localPluginRepoUrl,
      ),
      code: code,
      importedAtMs: (json['imported_at_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'manifest': manifest.toJson(),
        'code': code,
        'imported_at_ms': importedAtMs,
      };
}

/// Validation result for the local JS plugin import dialog.
@immutable
class LocalPluginDraftValidation {
  final String? error;

  const LocalPluginDraftValidation._(this.error);

  static const valid = LocalPluginDraftValidation._(null);

  factory LocalPluginDraftValidation.invalid(String message) =>
      LocalPluginDraftValidation._(message);

  bool get isValid => error == null;
}

/// Describes an available plugin update discovered from a subscribed repo.
@immutable
class PluginUpdateItem {
  final String repoUrl;
  final PluginManifest? current;
  final PluginManifest latest;

  const PluginUpdateItem({
    required this.repoUrl,
    required this.latest,
    this.current,
  });

  bool get isNewPlugin => current == null;
}

/// Summary returned by [PluginHubController.checkForUpdates].
@immutable
class PluginUpdateCheckResult {
  final List<PluginUpdateItem> updates;
  final List<String> failedRepos;

  const PluginUpdateCheckResult({
    this.updates = const [],
    this.failedRepos = const [],
  });

  bool get hasUpdates => updates.isNotEmpty;
  bool get hasFailures => failedRepos.isNotEmpty;
}

/// Aggregated search hit associating a [MediaSearchItem] with its source plugin.
@immutable
class PluginSearchHit {
  final PluginManifest plugin;
  final MediaSearchItem item;

  const PluginSearchHit({
    required this.plugin,
    required this.item,
  });
}

/// Feature-layer failure captured from a single source during multi-source
/// search (named distinctly from core `PluginSearchFailure` to avoid
/// `ambiguous_import`).
@immutable
class PluginHubSearchFailure {
  final PluginManifest plugin;
  final String message;

  const PluginHubSearchFailure({
    required this.plugin,
    required this.message,
  });
}

/// Aggregated multi-source search result supporting graceful partial failure.
@immutable
class AggregatedSearchResult {
  final List<PluginSearchHit> hits;
  final List<PluginHubSearchFailure> failures;
  final int searchedSourceCount;

  const AggregatedSearchResult({
    this.hits = const [],
    this.failures = const [],
    this.searchedSourceCount = 0,
  });

  bool get hasFailures => failures.isNotEmpty;

  /// True when at least one source failed while another source succeeded
  /// (or returned hits), so UI should show a soft dismissible notice instead
  /// of blocking the whole page.
  bool get hasPartialFailure =>
      failures.isNotEmpty &&
      (hits.isNotEmpty || failures.length < searchedSourceCount);

  bool get allFailed =>
      searchedSourceCount > 0 &&
      failures.length >= searchedSourceCount &&
      hits.isEmpty;
}

enum MediaResolvePhase {
  idle,
  verifyingPlugin,
  installingPlugin,
  resolvingStream,
  error,
}

/// Real-time resolution state exposed to `WatchPage` for missing-plugin
/// alignment progress and parse-failure retry overlays.
@immutable
class MediaResolveState {
  final MediaResolvePhase phase;
  final SharedMediaDescriptor? descriptor;
  final String? message;
  final bool isMissingPluginAlignment;

  const MediaResolveState({
    this.phase = MediaResolvePhase.idle,
    this.descriptor,
    this.message,
    this.isMissingPluginAlignment = false,
  });

  static const idle = MediaResolveState();

  bool get isLoading =>
      phase == MediaResolvePhase.verifyingPlugin ||
      phase == MediaResolvePhase.installingPlugin ||
      phase == MediaResolvePhase.resolvingStream;

  bool get hasError => phase == MediaResolvePhase.error;

  int get stepIndex => switch (phase) {
        MediaResolvePhase.verifyingPlugin => 0,
        MediaResolvePhase.installingPlugin => 1,
        MediaResolvePhase.resolvingStream => 2,
        _ => 0,
      };
}

/// Lifecycle status of built-in official extension repository seeding.
enum DefaultRepoSeedStatus {
  idle,
  seeding,
  ready,
  failed,
}

/// Observable state exposed to the Extensions UI so official repository
/// seeding never fails silently and offers in-session retry/restore actions.
@immutable
class DefaultRepoSeedState {
  final DefaultRepoSeedStatus status;
  final String? errorMessage;

  const DefaultRepoSeedState({
    this.status = DefaultRepoSeedStatus.idle,
    this.errorMessage,
  });

  static const idle = DefaultRepoSeedState();
  static const seeding = DefaultRepoSeedState(
    status: DefaultRepoSeedStatus.seeding,
  );
  static const ready = DefaultRepoSeedState(
    status: DefaultRepoSeedStatus.ready,
  );

  bool get isIdle => status == DefaultRepoSeedStatus.idle;
  bool get isSeeding => status == DefaultRepoSeedStatus.seeding;
  bool get isReady => status == DefaultRepoSeedStatus.ready;
  bool get isFailed => status == DefaultRepoSeedStatus.failed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DefaultRepoSeedState &&
          other.status == status &&
          other.errorMessage == errorMessage;

  @override
  int get hashCode => Object.hash(status, errorMessage);
}

/// User-facing validation, persistence, or network error raised by plugin hub
/// operations.
class PluginHubException implements Exception {
  final String message;
  final PluginFailure? failure;

  const PluginHubException(this.message, {this.failure});

  @override
  String toString() => message;
}

/// The app entry point shares these operations with room playback.
typedef PluginToggleBridge = Future<void> Function(
  PluginManifest plugin,
  bool enabled,
);
typedef RepoUnsubscribeBridge = Future<void> Function(String repoUrl);
typedef PluginUpdateCheckBridge = Future<PluginUpdateCheckResult> Function(
  List<SubscribedRepoRecord> repositories,
);
typedef PluginUpdateApplyBridge = Future<PluginManifest> Function(
  PluginUpdateItem update,
);
typedef PluginUpdateApplyCancelBridge = Future<PluginManifest> Function(
  PluginUpdateItem update, {
  CancelToken? cancelToken,
});
typedef LocalPluginImportBridge = Future<PluginManifest> Function({
  required String id,
  required String name,
  required String code,
});
typedef LocalPluginRemoveBridge = Future<void> Function(PluginManifest plugin);
typedef PluginSearchBridge = Future<List<MediaSearchItem>> Function(
  PluginManifest plugin,
  String keyword,
);
typedef PluginDetailBridge = Future<MediaDetail> Function(
  PluginManifest plugin,
  String mediaId,
);
typedef PluginResolveBridge = Future<PlayStreamSource> Function(
  SharedMediaDescriptor descriptor,
);
typedef PluginCatalogListBridge = Future<List<PluginManifest>> Function();
typedef PluginInstalledListBridge = Future<List<PluginManifest>> Function();
typedef PluginInstallBridge = Future<PluginManifest> Function(
  PluginManifest plugin,
);
typedef PluginUninstallBridge = Future<void> Function(PluginManifest plugin);
typedef PluginBrowsePageBridge = Future<MediaPageResult> Function(
  PluginManifest plugin, {
  int page,
  CancelToken? cancelToken,
});
typedef PluginSearchPageBridge = Future<MediaPageResult> Function(
  PluginManifest plugin,
  String keyword, {
  int page,
  CancelToken? cancelToken,
});
typedef PluginClearSourceCacheBridge = Future<void> Function(
  PluginManifest plugin,
);
typedef RepoMetadataListBridge = Future<List<RepoMetadata>> Function();
typedef GuoappManifestReadBridge = Future<GuoappManifest?> Function(
  PluginManifest plugin,
);

/// Coordinates plugin repositories, UI search/detail panels, local imports,
/// enable/disable toggles, read-only update checks, and `LocalPlayerController`.
class PluginHubController extends ChangeNotifier implements LegacyVideoCatalog {
  static const String _reposStorageKey = 'cadence_subscribed_plugin_repos_v1';
  static const String _disabledPluginsStorageKey =
      'cadence_disabled_plugins_v1';
  static const String _localPluginsStorageKey = 'cadence_local_plugins_v1';
  static const String _repoMetaStorageKey = 'cadence_repo_meta_v1';

  /// Canonical namespace for user-imported standalone JS scripts, aligned with
  /// the core plugin runtime convention.
  static const String localPluginRepoUrl = 'local://custom';

  PluginRepositoryService? _repositoryService;
  bool _ownsRepositoryService = false;
  final SourcePreferencesController _sourcePreferences;
  final bool _ownsSourcePreferences;
  PluginSourceSettingsStore? _sourceSettingsStore;
  final Future<PluginSourceSettingsStore> Function()?
      _sourceSettingsStoreProvider;
  PluginCookieJar? _cookieJar;
  final PluginCookieJar Function()? _cookieJarProvider;
  final SiteWebViewBridge _siteWebViewBridge;
  final Dio? _readOnlyDio;
  final Future<SharedPreferences> Function() _prefsProvider;
  final ValueNotifier<MediaResolveState> resolveState =
      ValueNotifier<MediaResolveState>(MediaResolveState.idle);

  final PluginToggleBridge? onPluginToggle;
  final RepoUnsubscribeBridge? onUnsubscribeRepo;
  final PluginUpdateCheckBridge? onCheckUpdates;
  final PluginUpdateApplyBridge? onApplyUpdates;
  final PluginUpdateApplyCancelBridge? onApplyUpdatesWithCancel;
  final LocalPluginImportBridge? onImportLocalPlugin;
  final LocalPluginRemoveBridge? onRemoveLocalPlugin;
  final PluginSearchBridge? onSearchPlugin;
  final PluginSearchPageBridge? onSearchPluginPage;
  final PluginDetailBridge? onGetDetail;
  final PluginResolveBridge? onResolveStream;
  final PluginCatalogListBridge? onListCatalogPlugins;
  final PluginInstalledListBridge? onListInstalledPlugins;
  final PluginInstallBridge? onInstallPlugin;
  final PluginUninstallBridge? onUninstallPlugin;
  final PluginBrowsePageBridge? onBrowsePopular;
  final PluginBrowsePageBridge? onBrowseLatest;
  final PluginClearSourceCacheBridge? onClearSourceCache;
  final RepoMetadataListBridge? onListRepoMetadata;
  final GuoappPrepareZipUrlCallback? onPrepareGuoappZipUrl;
  final GuoappPrepareLocalPathCallback? onPrepareGuoappZipFile;
  final GuoappPreparePasteCallback? onPrepareGuoappPaste;
  final GuoappCommitImportCallback? onImportLocalGuoapp;
  final GuoappManifestReadBridge? onReadGuoappManifest;

  List<SubscribedRepoRecord> _repositories = const [];
  List<LocalPluginRecord> _localPlugins = const [];
  final Map<String, RepoMetadata> _repoMetadata = <String, RepoMetadata>{};
  final Map<String, ExtensionActionState> _actionStates =
      <String, ExtensionActionState>{};
  final Set<String> _disabledPlugins = <String>{};
  final Set<String> _verifiedRemotePlugins = <String>{};
  final Map<String, PluginManifest> _installedRemotePlugins =
      <String, PluginManifest>{};
  final Set<String> _installingPluginKeys = <String>{};
  final Set<String> _uninstallingPluginKeys = <String>{};
  List<PluginUpdateItem> _availableUpdates = const [];
  final _subscribing = <String>{};
  bool _checkingUpdates = false;
  bool _applyingUpdates = false;
  bool _batchUpdateCancelled = false;
  CancelToken? _batchUpdateCancelToken;
  bool _loaded = false;
  int _loadSavedReposInFlight = 0;
  bool _catalogReconcilePending = false;
  int _catalogRevision = 0;
  int _visibilityRevision = 0;
  int _lastServiceVisibilityRevision = 0;
  StreamSubscription<PluginManifest>? _roomInstalls;
  StreamSubscription<PluginEnablementChange>? _enablementChanges;
  bool _showNsfw = false;

  bool _localPluginsStorageCorrupted = false;
  String? _localPluginsStorageError;
  bool _reposStorageCorrupted = false;
  String? _reposStorageError;
  DefaultRepoSeedState _defaultRepoSeedState = DefaultRepoSeedState.idle;
  Future<DefaultRepoSeedReport>? _defaultRepoSeedInFlight;
  bool _lastSeedBypassedMarker = false;
  final Set<CancelToken> _activeSubCancelTokens = <CancelToken>{};
  bool _disposed = false;

  PluginHubController({
    PluginRepositoryService? repositoryService,
    SourcePreferencesController? sourcePreferences,
    PluginSourceSettingsStore? sourceSettingsStore,
    Future<PluginSourceSettingsStore> Function()? sourceSettingsStoreProvider,
    PluginCookieJar? cookieJar,
    PluginCookieJar Function()? cookieJarProvider,
    SiteWebViewBridge? siteWebViewBridge,
    Dio? readOnlyHttpClient,
    Future<SharedPreferences> Function()? prefsProvider,
    this.onPluginToggle,
    this.onUnsubscribeRepo,
    this.onCheckUpdates,
    this.onApplyUpdates,
    this.onApplyUpdatesWithCancel,
    this.onImportLocalPlugin,
    this.onRemoveLocalPlugin,
    this.onSearchPlugin,
    this.onSearchPluginPage,
    this.onGetDetail,
    this.onResolveStream,
    this.onListCatalogPlugins,
    this.onListInstalledPlugins,
    this.onInstallPlugin,
    this.onUninstallPlugin,
    this.onBrowsePopular,
    this.onBrowseLatest,
    this.onClearSourceCache,
    this.onListRepoMetadata,
    this.onPrepareGuoappZipUrl,
    this.onPrepareGuoappZipFile,
    this.onPrepareGuoappPaste,
    this.onImportLocalGuoapp,
    this.onReadGuoappManifest,
  })  : _repositoryService = repositoryService,
        _sourceSettingsStore = sourceSettingsStore,
        _sourceSettingsStoreProvider = sourceSettingsStoreProvider,
        _cookieJar = cookieJar,
        _cookieJarProvider = cookieJarProvider,
        _siteWebViewBridge = siteWebViewBridge ?? const SiteWebViewBridge(),
        _readOnlyDio = readOnlyHttpClient,
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
        _ownsSourcePreferences = sourcePreferences == null,
        _sourcePreferences = sourcePreferences ??
            SourcePreferencesController(
              prefsProvider: prefsProvider ?? SharedPreferences.getInstance,
            ) {
    _sourcePreferences.addListener(_onSourcePreferencesChanged);
    if (repositoryService != null) _listenToRepository(repositoryService);
  }

  void _safeNotifyListeners() {
    if (!_disposed) notifyListeners();
  }

  void _onSourcePreferencesChanged() {
    _safeNotifyListeners();
  }

  void _listenToRepository(PluginRepositoryService service) {
    _lastServiceVisibilityRevision = service.visibilityRevision;
    service.addListener(_onRepositoryServiceChanged);
    _roomInstalls = service.roomInstalls.listen(_onRoomInstall);
    _enablementChanges = service.enablementChanges.listen(_onEnablementChange);
  }

  void _onRepositoryServiceChanged() {
    final service = _repositoryService;
    if (service == null || _disposed) return;
    if (service.visibilityRevision != _lastServiceVisibilityRevision) {
      _lastServiceVisibilityRevision = service.visibilityRevision;
      _showNsfw = service.showNsfw;
      if (!service.showNsfw) {
        unawaited(_clearAdultLastUsed());
      }
      _bumpCatalogRevision();
      _safeNotifyListeners();
    } else if (service.lastAdultRevocationError != _lastObservedServiceRevocationError) {
      _lastObservedServiceRevocationError = service.lastAdultRevocationError;
      _safeNotifyListeners();
    }
  }

  void _onEnablementChange(PluginEnablementChange change) {
    var changed = false;
    for (final plugin in allPlugins) {
      if (plugin.id != change.id) continue;
      if (change.repoUrl != null && plugin.repoUrl != change.repoUrl) continue;
      if (_setEnabled(_toggleKey(plugin), change.enabled)) changed = true;
    }
    if (changed) _notifyEnablement(change.enabled);
  }

  void _onRoomInstall(PluginManifest plugin) {
    final key = pluginKey(plugin.repoUrl, plugin.id);
    _installedRemotePlugins[key] = plugin;
    _verifiedRemotePlugins.add(key);
    _bumpCatalogRevision();
    notifyListeners();
  }

  @protected
  PluginRepositoryService createRepositoryService() => PluginRepositoryService();

  PluginRepositoryService get repositoryService {
    final existing = _repositoryService;
    if (existing != null) return existing;
    final created = createRepositoryService()..showNsfw = _showNsfw;
    _listenToRepository(created);
    _repositoryService = created;
    _ownsRepositoryService = true;
    return created;
  }

  SourcePreferencesController get sourcePreferences => _sourcePreferences;

  PluginCookieJar get cookieJar =>
      _cookieJar ??= _cookieJarProvider?.call() ?? PluginCookieJar();

  SiteWebViewBridge get siteWebViewBridge => _siteWebViewBridge;

  Future<PluginSourceSettingsStore> _resolveSourceSettingsStore() async {
    final existing = _sourceSettingsStore;
    if (existing != null) return existing;
    final provider = _sourceSettingsStoreProvider;
    if (provider != null) {
      final created = await provider();
      _sourceSettingsStore ??= created;
      return _sourceSettingsStore!;
    }
    final prefs = await _prefsProvider();
    _sourceSettingsStore ??= PluginSourceSettingsStore(prefs);
    return _sourceSettingsStore!;
  }

  Object? _lastAdultRevocationError;
  Object? _lastObservedServiceRevocationError;
  Future<void> _lastAdultRevocationFuture = Future<void>.value();

  Object? get lastAdultRevocationError =>
      _repositoryService?.lastAdultRevocationError ?? _lastAdultRevocationError;

  Future<void> get lastAdultRevocationFuture =>
      _repositoryService?.lastAdultRevocationFuture ??
      _lastAdultRevocationFuture;

  Future<void> _revokeAdultSiteData() async {
    final seen = <String>{};
    final adults = <PluginManifest>[];
    for (final plugin in [...installedPlugins, ...allPlugins]) {
      final key = pluginKey(plugin.repoUrl, plugin.id);
      if (seen.add(key) && isEffectivelyAdult(plugin)) {
        adults.add(plugin);
      }
    }
    if (adults.isEmpty) return;
    Object? firstError;
    StackTrace? firstStack;
    final store = _sourceSettingsStore;
    if (store != null) {
      try {
        await store.revokeNsfw(adults);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    final jar = _cookieJar;
    if (jar != null) {
      for (final adult in adults) {
        try {
          await jar.clearAllForSource(adult.repoUrl, adult.id);
        } catch (error, stack) {
          firstError ??= error;
          firstStack ??= stack;
        }
      }
    }
    if (firstError != null) {
      _lastAdultRevocationError = firstError;
      _safeNotifyListeners();
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  /// Reads all non-redacted source preference values for [plugin] from
  /// [PluginSourceSettingsStore].
  Future<Map<String, dynamic>> readSourceSettings(PluginManifest plugin) async {
    if (!isVisible(plugin)) {
      throw const PluginHubException('该扩展当前不可见');
    }
    final store = await _resolveSourceSettingsStore();
    return store.readAll(plugin);
  }

  /// Saves a single source preference value for [plugin]. Secret values are
  /// never logged or included in error messages.
  Future<void> saveSourceSetting(
    PluginManifest plugin,
    String key,
    Object value,
  ) async {
    if (!isVisible(plugin)) {
      throw const PluginHubException('该扩展当前不可见，无法保存设置');
    }
    final store = await _resolveSourceSettingsStore();
    await store.write(plugin, key, value);
    _safeNotifyListeners();
  }

  /// Resets all saved per-source preferences for [plugin] back to defaults.
  Future<void> resetSourceSettings(PluginManifest plugin) async {
    if (!isVisible(plugin)) {
      throw const PluginHubException('该扩展当前不可见，无法重置设置');
    }
    final store = await _resolveSourceSettingsStore();
    await store.reset(plugin);
    _safeNotifyListeners();
  }

  static List<String> _sourceSiteDomains(PluginManifest plugin) {
    final domains = <String>{};
    for (final raw in [plugin.baseUrl, ...plugin.mirrors]) {
      if (raw.isEmpty || !isPluginHttpsUrl(raw)) continue;
      final host = Uri.tryParse(raw)?.host.toLowerCase() ?? '';
      if (host.isNotEmpty) domains.add(host);
    }
    return domains.toList();
  }

  Future<String?> _resolveSourceWebViewUrl(
    PluginManifest plugin, {
    String? initialUrl,
  }) async {
    if (initialUrl != null &&
        initialUrl.trim().isNotEmpty &&
        isPluginHttpsUrl(initialUrl.trim())) {
      return initialUrl.trim();
    }
    try {
      final prefs = await readSourceSettings(plugin);
      final effective = resolveEffectiveBaseUrl(plugin, prefs);
      if (isPluginHttpsUrl(effective)) return effective;
    } on Object {
      // Fallback to manifest baseUrl / mirrors below.
    }
    for (final candidate in [plugin.baseUrl, ...plugin.mirrors]) {
      if (candidate.isNotEmpty && isPluginHttpsUrl(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// Opens [plugin]'s site inside the native WebView session (Track 1B
  /// security contract: keeps session inside WebView and returns status only;
  /// never exports or transfers HttpOnly cookies).
  Future<SiteWebViewResult> openSourceInWebView(
    PluginManifest plugin, {
    String? initialUrl,
  }) async {
    if (!isVisible(plugin)) {
      return const SiteWebViewResult(SiteWebViewStatus.cancelled);
    }
    final url = await _resolveSourceWebViewUrl(plugin, initialUrl: initialUrl);
    if (url == null) {
      return const SiteWebViewResult(
        SiteWebViewStatus.error,
        errorCode: 'missingBaseUrl',
        errorMessage: '该图源未提供可用的 HTTPS 站点地址',
      );
    }
    final result = await _siteWebViewBridge.openSiteSession(
      SiteWebViewRequest(
        url: url,
        title: plugin.name,
        partitionKey: pluginKey(plugin.repoUrl, plugin.id),
      ),
    );
    if (!isVisible(plugin)) {
      return const SiteWebViewResult(SiteWebViewStatus.cancelled);
    }
    return result;
  }

  /// Clears both [PluginCookieJar] site cookies and native WebView cookies for
  /// [plugin]'s site domains.
  Future<SiteWebViewResult> clearSourceSiteData(PluginManifest plugin) async {
    final domains = _sourceSiteDomains(plugin);
    await cookieJar.clearSiteCookies(
      plugin.repoUrl,
      plugin.id,
      domains: domains.isEmpty ? null : domains,
    );
    if (domains.isEmpty) {
      return const SiteWebViewResult(SiteWebViewStatus.completed);
    }
    return _siteWebViewBridge.clearSiteWebViewCookies(
      domains: domains,
      partitionKey: pluginKey(plugin.repoUrl, plugin.id),
    );
  }

  List<SubscribedRepoRecord> get repositories =>
      List.unmodifiable(_repositories);

  List<LocalPluginRecord> get localPlugins => List.unmodifiable(_localPlugins);

  List<PluginUpdateItem> get availableUpdates =>
      List.unmodifiable(_availableUpdates.where((u) =>
          isVisible(u.latest) && (u.current == null || isVisible(u.current!))));

  int get pendingUpdateCount => availableUpdates.length;

  bool get hasAvailableUpdates => availableUpdates.isNotEmpty;

  bool get isCheckingUpdates => _checkingUpdates;

  bool get isApplyingUpdates => _applyingUpdates;

  bool get isLoaded => _loaded;

  /// True when no saved-repository catalog reconciliation is in flight or
  /// incomplete. Standalone in-memory hubs that never called
  /// [loadSavedRepositories] are ready immediately.
  bool get isCatalogReady =>
      _loadSavedReposInFlight == 0 && !_catalogReconcilePending;

  /// Monotonically increasing revision bumped ONLY when the installed/enabled
  /// source catalog changes (add/remove/toggle/subscribe/update). Never bumped
  /// by search or detail calls, preventing listener re-search loops.
  @override
  int get catalogRevision => _catalogRevision;

  int get visibilityRevision =>
      _visibilityRevision + (_repositoryService?.visibilityRevision ?? 0);

  @override
  bool get showNsfw => _repositoryService?.showNsfw ?? _showNsfw;

  @override
  bool isVideoSourceAdult(String repoUrl, String pluginId) {
    for (final p in installedPlugins) {
      if (p.repoUrl == repoUrl && p.id == pluginId && isEffectivelyAdult(p)) {
        return true;
      }
    }
    for (final p in allPlugins) {
      if (p.repoUrl == repoUrl && p.id == pluginId && isEffectivelyAdult(p)) {
        return true;
      }
    }
    if (repoUrl.isEmpty) {
      return installedPlugins
              .any((p) => p.id == pluginId && isEffectivelyAdult(p)) ||
          allPlugins.any((p) => p.id == pluginId && isEffectivelyAdult(p));
    }
    return false;
  }

  set showNsfw(bool value) {
    if (showNsfw == value) return;
    unawaited(setShowNsfw(value).catchError((Object _, StackTrace __) {}));
  }

  /// Updates the session-only NSFW visibility flag immediately for UI, then
  /// awaits adult site-data revocation when turning off (`false`).
  ///
  /// When bound to a [PluginRepositoryService], persistence cleanup is owned
  /// exclusively by the service's serialized queue so each adult source is
  /// cleared strictly once. Standalone hubs (without a service) run cleanup
  /// directly. Any storage cleanup failure is recorded in
  /// [lastAdultRevocationError] and propagated to callers awaiting this Future.
  Future<void> setShowNsfw(bool value) async {
    if (showNsfw == value) {
      if (!value) await lastAdultRevocationFuture;
      return;
    }
    _showNsfw = value;
    _visibilityRevision++;
    _lastAdultRevocationError = null;
    final service = _repositoryService;
    if (service != null) {
      final serviceFuture = service.setShowNsfw(value);
      _lastServiceVisibilityRevision = service.visibilityRevision;
      _lastObservedServiceRevocationError = service.lastAdultRevocationError;
      if (!value) {
        unawaited(_clearAdultLastUsed());
      }
      _bumpCatalogRevision();
      _safeNotifyListeners();
      try {
        await serviceFuture;
      } finally {
        _lastObservedServiceRevocationError = service.lastAdultRevocationError;
      }
      return;
    }
    if (!value) {
      unawaited(_clearAdultLastUsed());
      final op = _revokeAdultSiteData();
      _lastAdultRevocationFuture = op;
      unawaited(op.then((_) {}, onError: (Object _, StackTrace __) {}));
      _bumpCatalogRevision();
      _safeNotifyListeners();
      await op;
      return;
    }
    _lastAdultRevocationFuture = Future<void>.value();
    _bumpCatalogRevision();
    _safeNotifyListeners();
  }

  static bool _isAdultManifest(PluginManifest plugin) =>
      plugin.nsfw || plugin.contentWarning == 'nsfw';

  /// Returns the subscribed catalog manifest for the same `(repoUrl, id)` scope,
  /// if present.
  PluginManifest? catalogManifestFor(PluginManifest plugin) {
    if (isLocalPlugin(plugin)) {
      return _localPlugins
          .where((item) => item.manifest.id == plugin.id)
          .firstOrNull
          ?.manifest;
    }
    for (final repo in _repositories) {
      if (repo.repoUrl != plugin.repoUrl) continue;
      for (final candidate in repo.plugins) {
        if (candidate.id == plugin.id) {
          return candidate;
        }
      }
    }
    return null;
  }

  /// Conservative effective adult rating across [plugin], its installed
  /// manifest, and its subscribed catalog manifest for the same `(repoUrl, id)`
  /// scope. Keeps installed manifest as the script source while unifying
  /// visibility and `18+` badges across search, favorites, and details.
  bool isEffectivelyAdult(PluginManifest plugin) {
    if (_isAdultManifest(plugin)) return true;
    final installed = installedManifestFor(plugin);
    if (installed != null && _isAdultManifest(installed)) return true;
    final catalog = catalogManifestFor(plugin);
    if (catalog != null && _isAdultManifest(catalog)) return true;
    return false;
  }

  bool isVisible(PluginManifest plugin) =>
      showNsfw || !isEffectivelyAdult(plugin);

  Future<void> _clearAdultLastUsed() => _sourcePreferences.clearLastUsedIf(
        (record) {
          final match = allPlugins
              .where((p) =>
                  p.repoUrl == record.repoUrl && p.id == record.pluginId)
              .firstOrNull;
          final installed = installedPlugins
              .where((p) =>
                  p.repoUrl == record.repoUrl && p.id == record.pluginId)
              .firstOrNull;
          return (match != null && isEffectivelyAdult(match)) ||
              (installed != null && isEffectivelyAdult(installed));
        },
      );

  RepoMetadata metadataForRepo(String repoUrl) {
    final metadata = _rawMetadataForRepo(repoUrl);
    final displayName = DefaultExtensionRepos.resolveDisplayName(
      metadata,
      _repositories.map((r) =>
          _repoMetadata[r.repoUrl] ?? RepoMetadata(repoUrl: r.repoUrl)),
    );
    return displayName == metadata.displayName
        ? metadata
        : metadata.copyWith(name: displayName);
  }

  RepoMetadata _rawMetadataForRepo(String repoUrl) {
    final stored = _repoMetadata[repoUrl];
    final record =
        _repositories.where((r) => r.repoUrl == repoUrl).firstOrNull;
    final visibleCount = record == null
        ? (stored?.pluginCount ?? 0)
        : record.plugins.where(isVisible).length;
    if (stored != null) {
      return stored.copyWith(pluginCount: visibleCount);
    }
    return RepoMetadata(
      repoUrl: repoUrl,
      schemaVersion: record != null && isV2Repository(record) ? 2 : 1,
      pluginCount: visibleCount,
      lastRefreshedAtMs: record?.subscribedAtMs ?? 0,
      repoFormat: record != null && record.plugins.any((p) => p.isGuoapp)
          ? 'guoapp'
          : 'cadence',
    );
  }

  ExtensionActionState actionStateFor(PluginManifest plugin) =>
      _actionStates[pluginKey(plugin.repoUrl, plugin.id)] ??
      ExtensionActionState.idle;

  bool isPluginPinned(PluginManifest plugin) =>
      isVisible(plugin) &&
      _sourcePreferences.isPinned(plugin.repoUrl, plugin.id);

  PluginManifest? get lastUsedVisibleSource {
    final record = _sourcePreferences.lastUsedSource;
    if (record == null) return null;
    for (final plugin in installedPlugins) {
      if (plugin.repoUrl == record.repoUrl && plugin.id == record.pluginId) {
        if (isPluginInstalled(plugin) &&
            isPluginEnabled(plugin) &&
            isVisible(plugin)) {
          return plugin;
        }
        return null;
      }
    }
    return null;
  }

  Future<void> togglePluginPin(PluginManifest plugin) async {
    if (!isVisible(plugin)) return;
    await _sourcePreferences.togglePin(plugin.repoUrl, plugin.id);
  }

  Future<void> recordSourceUsed(PluginManifest plugin) async {
    if (!isVisible(plugin) ||
        !isPluginInstalled(plugin) ||
        !isPluginEnabled(plugin)) {
      return;
    }
    await _sourcePreferences.recordLastUsed(plugin.repoUrl, plugin.id);
  }

  Future<void> clearSourceCache(PluginManifest plugin) async {
    if (onClearSourceCache != null) {
      await onClearSourceCache!(plugin);
      return;
    }
    if (_repositoryService != null && plugin.isGuoapp) {
      await _repositoryService!.clearGuoappSourceState(
        repoUrl: plugin.repoUrl,
        pluginId: plugin.id,
      );
    }
  }

  /// Reads read-only `guoapp` manifest metadata (declared `hosts` and
  /// `dynamicHosts`) for an installed & visible `guoapp` module without
  /// executing any script.
  Future<GuoappManifest?> readGuoappManifest(PluginManifest plugin) async {
    if (!plugin.isGuoapp || !isVisible(plugin)) return null;
    if (isLocalPlugin(plugin)) {
      final record = _localPlugins
          .where((item) => item.manifest.id == plugin.id)
          .firstOrNull;
      if (record != null && GuoappModuleBundle.isEncodedBundle(record.code)) {
        try {
          final bundle = GuoappModuleBundle.decode(record.code);
          if (bundle.manifest.adult && !showNsfw) return null;
          return bundle.manifest;
        } on FormatException {
          return null;
        }
      }
    }
    if (onReadGuoappManifest != null) {
      final gm = await onReadGuoappManifest!(plugin);
      if (gm != null && gm.adult && !showNsfw) return null;
      return gm;
    }
    if (_repositoryService != null) {
      return _repositoryService!.readGuoappManifest(
        repoUrl: plugin.repoUrl,
        pluginId: plugin.id,
      );
    }
    return null;
  }

  String buildSanitizedDiagnostics(PluginManifest plugin) {
    final normalizedLang = ExtensionLanguageCatalog.normalizeTag(plugin.lang);
    final langLabel = ExtensionLanguageCatalog.displayName(normalizedLang);
    final repoLine = isLocalPlugin(plugin)
        ? '本地自定义脚本'
        : () {
            final meta = metadataForRepo(plugin.repoUrl);
            final host = Uri.tryParse(plugin.repoUrl)?.host ?? '';
            return host.isEmpty || host == meta.displayName
                ? meta.displayName
                : '${meta.displayName} ($host)';
          }();
    final statusParts = <String>[
      isPluginInstalled(plugin) ? '已安装' : '未安装',
      isPluginEnabled(plugin) ? '已启用' : '已停用',
      if (isPluginPinned(plugin)) '已置顶',
    ];
    final lines = <String>[
      '扩展名称：${plugin.name}',
      '扩展 ID：${plugin.id}',
      '版本：v${plugin.version} (Spec v${plugin.schemaVersion})',
      if (plugin.isGuoapp) '引擎：小果兼容引擎 (guoapp)',
      '类型：${plugin.type == 'comic' ? '漫画' : '影视'}',
      '语言：$langLabel ($normalizedLang)',
      '分级：${isEffectivelyAdult(plugin) ? '18+ (nsfw)' : plugin.contentWarning}',
      '所属仓库：$repoLine',
      '状态：${statusParts.join(' / ')}',
      '能力：${plugin.capabilities.join(', ')}',
      'SHA-256：${plugin.sha256.isEmpty ? '无' : plugin.sha256}',
    ];
    final origin = plugin.origin;
    if (origin != null) {
      final safeFields = <String>[];
      for (final key in const ['provider', 'pkg', 'theme']) {
        final v = origin[key];
        if (v is String && v.trim().isNotEmpty && !v.contains('://')) {
          safeFields.add('$key=${v.trim()}');
        }
      }
      final commit = origin['commit'];
      if (commit is String && commit.trim().isNotEmpty) {
        final shortCommit =
            commit.trim().length > 8 ? commit.trim().substring(0, 8) : commit.trim();
        safeFields.add('commit=$shortCommit');
      }
      if (safeFields.isNotEmpty) {
        lines.add('溯源：${safeFields.join(', ')}');
      }
    }
    return lines.join('\n');
  }

  bool get hasCorruptedLocalPluginsStorage => _localPluginsStorageCorrupted;

  String? get localPluginsStorageError => _localPluginsStorageError;

  bool get hasCorruptedReposStorage => _reposStorageCorrupted;

  DefaultRepoSeedState get defaultRepoSeedState => _defaultRepoSeedState;

  bool get isOfficialRepoSubscribed => _repositories
      .any((r) => r.repoUrl == DefaultExtensionRepos.fullCatalogUrl);

  bool isSubscribing(String repoUrl) => _subscribing.contains(repoUrl);

  Set<String> get installingPluginKeys =>
      Set.unmodifiable(_installingPluginKeys);

  bool isPluginInstalling(PluginManifest manifest) =>
      _installingPluginKeys.contains(pluginKey(manifest.repoUrl, manifest.id));

  bool isPluginUninstalling(PluginManifest manifest) =>
      _uninstallingPluginKeys
          .contains(pluginKey(manifest.repoUrl, manifest.id));

  String? get reposStorageError => _reposStorageError;

  /// All catalog plugins from subscribed repositories (v1 & v2).
  List<PluginManifest> get catalogPlugins => [
        for (final repo in _repositories) ...repo.plugins,
      ];

  /// Only installed plugins: locally imported, all subscribed v1
  /// repo entries, and explicitly installed v2 repo entries (pinned version).
  List<PluginManifest> get installedPlugins => [
        for (final local in _localPlugins) local.manifest,
        for (final repo in _repositories)
          for (final plugin in repo.plugins)
            if (plugin.schemaVersion != 2)
              plugin
            else if (_installedRemotePlugins
                .containsKey(pluginKey(repo.repoUrl, plugin.id)))
              _installedRemotePlugins[pluginKey(repo.repoUrl, plugin.id)]!,
      ];

  /// All known plugins across local and subscribed catalogs.
  List<PluginManifest> get allPlugins => [
        for (final local in _localPlugins) local.manifest,
        for (final repo in _repositories) ...repo.plugins,
      ];

  /// Only installed plugins currently enabled via the Material 3 Switch toggle.
  List<PluginManifest> get enabledVideoPlugins =>
      enabledPlugins.where((plugin) => plugin.type == 'video').toList();

  List<PluginManifest> get enabledComicPlugins =>
      enabledPlugins.where((plugin) => plugin.type == 'comic').toList();

  bool isComicPluginAuthorizedAndEnabled(String repoUrl, String pluginId) =>
      enabledComicPlugins.any(
        (plugin) => plugin.repoUrl == repoUrl && plugin.id == pluginId,
      );

  List<PluginManifest> get enabledPlugins =>
      installedPlugins.where(isPluginEnabled).toList();

  static bool isLocalPlugin(PluginManifest manifest) =>
      manifest.repoUrl == localPluginRepoUrl;

  static bool isV2Repository(SubscribedRepoRecord repo) =>
      repo.plugins.any((plugin) => plugin.schemaVersion == 2);

  static String pluginKey(String repoUrl, String pluginId) =>
      '$repoUrl::$pluginId';

  String _toggleKey(PluginManifest plugin) =>
      pluginKey(plugin.repoUrl, plugin.id);

  bool isPluginEnabled(PluginManifest manifest) =>
      isVisible(manifest) && !_disabledPlugins.contains(_toggleKey(manifest));

  PluginManifest? installedManifestFor(PluginManifest manifest) {
    if (isLocalPlugin(manifest)) {
      return _localPlugins
          .where((item) => item.manifest.id == manifest.id)
          .firstOrNull
          ?.manifest;
    }
    if (manifest.schemaVersion != 2) {
      for (final repo in _repositories) {
        if (repo.repoUrl != manifest.repoUrl) continue;
        final match = repo.plugins
            .where((p) => p.id == manifest.id && p.schemaVersion != 2)
            .firstOrNull;
        if (match != null) return match;
      }
      return null;
    }
    return _installedRemotePlugins[pluginKey(manifest.repoUrl, manifest.id)];
  }

  bool isPluginInstalled(PluginManifest manifest) {
    if (isLocalPlugin(manifest)) {
      return _localPlugins.any((item) => item.manifest.id == manifest.id);
    }
    final key = pluginKey(manifest.repoUrl, manifest.id);
    if (manifest.schemaVersion == 2) {
      return _installedRemotePlugins.containsKey(key);
    }
    if (_verifiedRemotePlugins.contains(key)) {
      return true;
    }
    return _repositories.any(
      (repo) =>
          repo.repoUrl == manifest.repoUrl &&
          repo.plugins.any((p) => p.id == manifest.id && p.schemaVersion != 2),
    );
  }

  void _bumpCatalogRevision() {
    _catalogRevision++;
  }

  Future<void> loadSavedRepositories() async {
    _loadSavedReposInFlight++;
    try {
      final prefs = await _prefsProvider();

      _reposStorageCorrupted = false;
      _reposStorageError = null;
      final rawRepos = prefs.getString(_reposStorageKey);
      if (rawRepos == null) {
        _repositories = const [];
      } else {
        try {
          final decoded = jsonDecode(rawRepos);
          if (decoded is! List) {
            throw const FormatException('Invalid repositories JSON root');
          }
          _repositories = decoded.map((e) {
            if (e is! Map<String, dynamic> || e['plugins'] is! List) {
              throw const FormatException('Invalid repository record');
            }
            final record = SubscribedRepoRecord.fromJson(e);
            final uri = pluginHttpUri(record.repoUrl);
            if (uri.scheme != 'https' || uri.hasFragment ||
                (e['plugins'] as List).length != record.plugins.length) {
              throw const FormatException('Invalid repository record');
            }
            return record;
          }).toList();
        } on FormatException {
          _repositories = const [];
          _reposStorageCorrupted = true;
          _reposStorageError = '本机订阅仓库记录已损坏，未自动清空原始数据';
        } on TypeError {
          _repositories = const [];
          _reposStorageCorrupted = true;
          _reposStorageError = '本机订阅仓库记录已损坏，未自动清空原始数据';
        }
      }

      if (_reposStorageCorrupted) {
        repositoryService.quarantineSubscriptions();
        _availableUpdates = const [];
      }

      _localPluginsStorageCorrupted = false;
      _localPluginsStorageError = null;
      final rawLocal = prefs.getString(_localPluginsStorageKey);
      if (rawLocal == null || rawLocal.isEmpty) {
        _localPlugins = const [];
      } else {
        try {
          final decoded = jsonDecode(rawLocal);
          if (decoded is! List) {
            throw const FormatException('Invalid local plugins JSON root');
          }
          _localPlugins = decoded.map((e) {
            if (e is! Map) {
              throw const FormatException('Invalid local plugin entry');
            }
            return LocalPluginRecord.fromJson(Map<String, dynamic>.from(e));
          }).toList();
        } on FormatException {
          _localPlugins = const [];
          _localPluginsStorageCorrupted = true;
          _localPluginsStorageError =
              '本机自定义扩展清单已损坏，为保留原始数据已暂停本地导入，请先确认重置';
        } on TypeError {
          _localPlugins = const [];
          _localPluginsStorageCorrupted = true;
          _localPluginsStorageError =
              '本机自定义扩展清单已损坏，为保留原始数据已暂停本地导入，请先确认重置';
        }
      }

      _disabledPlugins.clear();
      final rawDisabled = prefs.getStringList(_disabledPluginsStorageKey);
      if (rawDisabled != null) {
        _disabledPlugins.addAll(rawDisabled);
      }

      _loadStoredRepoMetadata(prefs);
      await _sourcePreferences.load();

      final needsReconcile = _repositoryService != null ||
          _repositories.isNotEmpty ||
          onListCatalogPlugins != null ||
          onListInstalledPlugins != null ||
          onListRepoMetadata != null;
      if (needsReconcile) {
        _catalogReconcilePending = true;
        final before = jsonEncode(_repositories);
        String localManifests() =>
            jsonEncode(_localPlugins.map((p) => p.manifest.toJson()).toList());
        final localBefore = localManifests();
        await _reconcileCatalog();
        _catalogReconcilePending = false;
        try {
          if (!_reposStorageCorrupted && before != jsonEncode(_repositories)) {
            await _persistRepositories();
          }
        } on Exception catch (error) {
          _reposStorageError = formatPluginError(error);
        } on StateError catch (error) {
          _reposStorageError = formatPluginError(error);
        }
        try {
          if (!_localPluginsStorageCorrupted &&
              localBefore != localManifests()) {
            await _persistLocalPlugins();
          }
          if (!setEquals(
              rawDisabled?.toSet() ?? <String>{}, _disabledPlugins)) {
            await _persistDisabledPlugins();
          }
        } on Exception catch (error) {
          _localPluginsStorageError = formatPluginError(error);
        } on StateError catch (error) {
          _localPluginsStorageError = formatPluginError(error);
        }
      } else {
        _catalogReconcilePending = false;
      }
      if (!showNsfw) {
        await _clearAdultLastUsed();
      }
      _loaded = true;
      _bumpCatalogRevision();
    } finally {
      _loadSavedReposInFlight--;
    }
    notifyListeners();
  }

  void _loadStoredRepoMetadata(SharedPreferences prefs) {
    _repoMetadata.clear();
    final raw = prefs.getString(_repoMetaStorageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final repoUrl = entry.key as String;
        final meta = RepoMetadata.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
          repoUrl: repoUrl,
        );
        _repoMetadata[repoUrl] = meta;
      }
    } catch (_) {
      _repoMetadata.clear();
    }
  }

  Future<void> _persistRepoMetadata() async {
    try {
      final prefs = await _prefsProvider();
      final payload = <String, dynamic>{
        for (final entry in _repoMetadata.entries)
          entry.key: entry.value.toJson(),
      };
      await prefs.setString(_repoMetaStorageKey, jsonEncode(payload));
    } catch (_) {
      // Non-authoritative metadata cache; never block core authorization writes.
    }
  }

  Future<void> _syncRepoMetadataFromCore({String? onlyRepoUrl}) async {
    final List<RepoMetadata> fetched;
    try {
      if (onListRepoMetadata != null) {
        fetched = await onListRepoMetadata!();
      } else if (_repositoryService != null) {
        if (onlyRepoUrl != null) {
          final single = await repositoryService.repositoryMetadata(onlyRepoUrl);
          fetched = single == null ? const [] : [single];
        } else {
          fetched = await repositoryService.listRepositoryMetadata();
        }
      } else {
        fetched = const [];
      }
    } catch (_) {
      return;
    }

    var changed = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final meta in fetched) {
      if (onlyRepoUrl != null && meta.repoUrl != onlyRepoUrl) continue;
      final existing = _repoMetadata[meta.repoUrl];
      final refreshedAt = meta.lastRefreshedAtMs > 0
          ? meta.lastRefreshedAtMs
          : (existing?.lastRefreshedAtMs ??
              (onlyRepoUrl != null ? now : 0));
      final merged = meta.copyWith(
        lastRefreshedAtMs: refreshedAt,
        clearSyncError: onlyRepoUrl != null,
      );
      _repoMetadata[meta.repoUrl] = merged;
      changed = true;
    }

    if (onlyRepoUrl == null) {
      final activeUrls = {for (final repo in _repositories) repo.repoUrl};
      final beforeLen = _repoMetadata.length;
      _repoMetadata.removeWhere((url, _) => !activeUrls.contains(url));
      if (_repoMetadata.length != beforeLen) changed = true;
    }

    if (changed) {
      await _persistRepoMetadata();
    }
  }

  Future<void> _syncInstalledFromCore() async {
    if (_repositoryService == null && onListInstalledPlugins == null) return;
    final installed = onListInstalledPlugins != null
        ? await onListInstalledPlugins!()
        : await repositoryService.listInstalledPlugins();
    _installedRemotePlugins
      ..clear()
      ..addEntries(
        installed
            .where((p) => !isLocalPlugin(p))
            .map((p) => MapEntry(pluginKey(p.repoUrl, p.id), p)),
      );
    final v2CatalogKeys = {
      for (final repo in _repositories)
        for (final plugin in repo.plugins)
          if (plugin.schemaVersion == 2) pluginKey(repo.repoUrl, plugin.id),
    };
    _verifiedRemotePlugins.removeWhere(
      (key) =>
          v2CatalogKeys.contains(key) &&
          !_installedRemotePlugins.containsKey(key),
    );
    for (final entry in _installedRemotePlugins.entries) {
      if (entry.value.schemaVersion == 2) {
        _verifiedRemotePlugins.add(entry.key);
      }
    }
  }

  // UI preferences are a projection. Only the core may authorize a source.
  Future<void> _reconcileCatalog() async {
    final catalog = onListCatalogPlugins != null
        ? await onListCatalogPlugins!()
        : await repositoryService.listCatalogPlugins();
    final installed = onListInstalledPlugins != null
        ? await onListInstalledPlugins!()
        : await repositoryService.listInstalledPlugins();

    _installedRemotePlugins
      ..clear()
      ..addEntries(
        installed
            .where((p) => !isLocalPlugin(p))
            .map((p) => MapEntry(pluginKey(p.repoUrl, p.id), p)),
      );
    final v2Keys = {
      for (final p in catalog)
        if (p.schemaVersion == 2 && !isLocalPlugin(p))
          pluginKey(p.repoUrl, p.id),
    };
    _verifiedRemotePlugins.removeWhere(
      (key) => v2Keys.contains(key) && !_installedRemotePlugins.containsKey(key),
    );
    for (final entry in _installedRemotePlugins.entries) {
      if (entry.value.schemaVersion == 2) {
        _verifiedRemotePlugins.add(entry.key);
      }
    }

    if (!_reposStorageCorrupted) {
      final urls = (_repositoryService != null || onListCatalogPlugins == null)
          ? await repositoryService.subscribedUrls()
          : {
              for (final p in catalog)
                if (!isLocalPlugin(p) && p.repoUrl.isNotEmpty) p.repoUrl,
            };
      final dates = {
        for (final repo in _repositories) repo.repoUrl: repo.subscribedAtMs
      };
      _repositories = [
        for (final url in {...dates.keys, ...urls})
          if (urls.contains(url))
            SubscribedRepoRecord(
                repoUrl: url,
                subscribedAtMs: dates[url] ?? 0,
                plugins: catalog.where((p) => p.repoUrl == url).toList()),
      ];
    }
    if (!_localPluginsStorageCorrupted &&
        (onRemoveLocalPlugin != null ||
            onImportLocalPlugin != null ||
            onImportLocalGuoapp != null ||
            installed.any((p) => isLocalPlugin(p) && p.isGuoapp))) {
      final dates = {
        for (final local in _localPlugins) local.manifest.id: local.importedAtMs
      };
      _localPlugins = [
        for (final plugin in installed.where(isLocalPlugin))
          LocalPluginRecord(
              manifest: plugin,
              code: await repositoryService.localSource(plugin.id),
              importedAtMs: dates[plugin.id] ?? 0),
      ];
    }
    await _syncEnablement(allPlugins);
    await _syncRepoMetadataFromCore();
    _availableUpdates = _availableUpdates
        .where((item) =>
            isPluginEnabled(item.latest) &&
            _repositories.any((r) => r.repoUrl == item.repoUrl) &&
            (item.latest.schemaVersion != 2 ||
                _installedRemotePlugins.containsKey(
                  pluginKey(item.repoUrl, item.latest.id),
                )))
        .toList();
  }

  Future<Never> _catalogWriteFailed(Object error) async {
    await _reconcileCatalog();
    _bumpCatalogRevision();
    notifyListeners();
    throw PluginHubException(
        '核心授权已生效，清单保存失败，请检查存储后重试：${formatPluginError(error)}');
  }

  /// Explicitly clears a corrupted local-plugin manifest storage entry only
  /// after user confirmation.
  Future<void> resetCorruptedLocalPluginsStorage() async {
    final prefs = await _prefsProvider();
    final removed = await prefs.remove(_localPluginsStorageKey);
    if (!removed) {
      throw const PluginHubException('重置损坏的本地扩展清单失败，请检查存储权限后重试');
    }
    _localPlugins = const [];
    _localPluginsStorageCorrupted = false;
    _localPluginsStorageError = null;
    _bumpCatalogRevision();
    notifyListeners();
  }

  Future<void> resetCorruptedReposStorage() async {
    if (!_reposStorageCorrupted) return;
    final prefs = await _prefsProvider();
    await repositoryService.resetSubscriptions();
    if (!await prefs.remove(_reposStorageKey)) {
      throw const PluginHubException('重置损坏的订阅清单失败，请检查存储权限后重试');
    }
    _reposStorageCorrupted = false;
    _reposStorageError = null;
    _verifiedRemotePlugins.clear();
    _installedRemotePlugins.clear();
    _availableUpdates = const [];
    _bumpCatalogRevision();
    notifyListeners();
  }

  void _requireHealthyRepos() {
    if (_reposStorageCorrupted) throw PluginHubException(_reposStorageError!);
  }

  bool _syncRepositoryPlugins(
    List<PluginManifest> Function(SubscribedRepoRecord) pluginsFor,
  ) {
    var changed = false;
    _repositories = _repositories.map((repo) {
      final plugins = pluginsFor(repo);
      if (plugins.length == repo.plugins.length &&
          plugins.asMap().keys.every(
              (i) => mapEquals(plugins[i].toJson(), repo.plugins[i].toJson()))) {
        return repo;
      }
      changed = true;
      return SubscribedRepoRecord(
        repoUrl: repo.repoUrl,
        subscribedAtMs: repo.subscribedAtMs,
        plugins: plugins,
      );
    }).toList();
    return changed;
  }

  Future<void> _persistRepositories() async {
    _requireHealthyRepos();
    final prefs = await _prefsProvider();
    final saved = await prefs.setString(
      _reposStorageKey,
      jsonEncode(_repositories.map((r) => r.toJson()).toList()),
    );
    if (!saved) {
      throw const PluginHubException('保存订阅仓库记录失败，请检查存储空间或权限后重试');
    }
    _reposStorageError = null;
  }

  bool _setEnabled(String key, bool enabled) =>
      enabled ? _disabledPlugins.remove(key) : _disabledPlugins.add(key);

  PluginToggleBridge? _toggleFor(PluginManifest plugin) {
    final service = _repositoryService;
    if (service == null || !isLocalPlugin(plugin)) return onPluginToggle;
    return onPluginToggle ??
        (source, enabled) => service.setPluginEnabled(source.id, enabled,
            repoUrl: source.repoUrl);
  }

  Future<void> _readEnablement(PluginManifest plugin,
      {bool notify = false}) async {
    final service = repositoryService;
    final key = _toggleKey(plugin);
    int generation() =>
        service.registrationGeneration(plugin.repoUrl, plugin.id);
    // A newer commit may already have reached this hub through the stream.
    int before;
    bool enabled;
    do {
      before = generation();
      final recorded =
          await service.recordedEnablement(plugin.id, repoUrl: plugin.repoUrl);
      if (recorded == null &&
          isLocalPlugin(plugin) &&
          _disabledPlugins.contains(key)) {
        enabled = await service.migrateLocalDisable(plugin.id);
      } else {
        enabled = recorded ?? true;
      }
    } while (before != generation());
    final changed = _setEnabled(key, enabled);
    if (changed && notify) _notifyEnablement(enabled);
  }

  Future<void> _syncEnablement(Iterable<PluginManifest> plugins) async {
    final service = _repositoryService;
    if (service == null) return;
    final targets = <PluginManifest>[
      for (final plugin in plugins)
        if (_toggleFor(plugin) != null) plugin,
    ];
    if (targets.isEmpty) return;

    final targetIds = <String>{for (final plugin in targets) plugin.id};
    final beforeByKey = <String, int>{
      for (final plugin in targets)
        _toggleKey(plugin):
            service.registrationGeneration(plugin.repoUrl, plugin.id),
    };
    final allEnablements =
        await service.readAllEnablements(pluginIds: targetIds);

    for (final plugin in targets) {
      final toggle = _toggleFor(plugin);
      if (toggle == null) continue;
      final key = _toggleKey(plugin);
      final settings = allEnablements[plugin.id];
      final repoKey = plugin.repoUrl.isEmpty ||
              plugin.repoUrl == PluginManifest.localRepoUrl
          ? plugin.repoUrl
          : pluginHttpUri(plugin.repoUrl).toString();
      final recorded =
          settings == null ? null : (settings[repoKey] ?? settings['*']);

      // Migrate a pre-bridge UI disable only when core has no recorded choice.
      if (!isLocalPlugin(plugin) &&
          _disabledPlugins.contains(key) &&
          recorded == null) {
        final hasSetting = await service.hasEnablementSetting(
          plugin.id,
          repoUrl: plugin.repoUrl,
        );
        if (!hasSetting && _disabledPlugins.contains(key)) {
          await toggle(plugin, false);
        }
        await _readEnablement(plugin);
        continue;
      }

      if (isLocalPlugin(plugin) &&
          _disabledPlugins.contains(key) &&
          recorded == null) {
        await _readEnablement(plugin);
        continue;
      }

      if (service.registrationGeneration(plugin.repoUrl, plugin.id) !=
          beforeByKey[key]) {
        await _readEnablement(plugin);
        continue;
      }

      _setEnabled(key, recorded ?? true);
    }
  }

  Future<void> _persistDisabledPlugins() async {
    final prefs = await _prefsProvider();
    final saved = await prefs.setStringList(
      _disabledPluginsStorageKey,
      _disabledPlugins.toList()..sort(),
    );
    if (!saved) {
      throw const PluginHubException('保存扩展启停状态失败，请检查存储空间或权限后重试');
    }
  }

  Future<void> _persistLocalPlugins() async {
    if (_localPluginsStorageCorrupted) {
      throw PluginHubException(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再写入',
      );
    }
    final prefs = await _prefsProvider();
    final saved = await prefs.setString(
      _localPluginsStorageKey,
      jsonEncode(_localPlugins.map((r) => r.toJson()).toList()),
    );
    if (!saved) {
      throw const PluginHubException('保存本地扩展清单失败，请检查存储空间或权限后重试');
    }
  }

  /// Toggles an installed plugin on/off. Calls [onPluginToggle] FIRST to ensure
  /// underlying authorization is authoritative even on a preferences failure.
  Future<void> setPluginEnabled(PluginManifest manifest, bool enabled) async {
    final key = _toggleKey(manifest);
    final wasDisabled = _disabledPlugins.contains(key);
    if (wasDisabled == !enabled) {
      if (_repositoryService == null || !isLocalPlugin(manifest)) return;
      // A different service may have changed the persisted switch.
      await _readEnablement(manifest, notify: true);
      if (_disabledPlugins.contains(key) == !enabled) return;
    }

    final toggle = _toggleFor(manifest);
    if (toggle != null) {
      try {
        await toggle(manifest, enabled);
      } catch (e) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      }
    }

    // A shared service already notified its hubs synchronously on commit.
    final changed = _setEnabled(key, enabled);
    try {
      await _persistDisabledPlugins();
    } catch (e) {
      if (toggle != null) await _catalogWriteFailed(e);
      _setEnabled(key, !wasDisabled);
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
    if (changed) _notifyEnablement(enabled);
  }

  void _notifyEnablement(bool enabled) {
    if (!enabled) {
      _availableUpdates = _availableUpdates
          .where((item) => isPluginEnabled(item.latest))
          .toList();
    }
    _bumpCatalogRevision();
    notifyListeners();
  }

  /// Validates local JS plugin metadata, syntax, required exports, and strict
  /// agreement between user-provided [id] and the script's declared
  /// `manifest.id` to prevent cross-plugin storage namespace spoofing.
  LocalPluginDraftValidation validateLocalPluginDraft({
    required String name,
    required String id,
    required String code,
  }) {
    if (_localPluginsStorageCorrupted) {
      return LocalPluginDraftValidation.invalid(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再导入',
      );
    }
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      return LocalPluginDraftValidation.invalid('请输入扩展名称');
    }
    final trimmedId = id.trim();
    if (trimmedId.isEmpty) {
      return LocalPluginDraftValidation.invalid('请输入扩展标识');
    }
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{1,47}$').hasMatch(trimmedId)) {
      return LocalPluginDraftValidation.invalid(
        '扩展标识需为 2–48 位字母、数字、下划线或连字符',
      );
    }
    if (_localPlugins.any((item) => item.manifest.id == trimmedId)) {
      return LocalPluginDraftValidation.invalid('已存在相同标识的扩展，请更换标识');
    }

    final trimmedCode = code.trim();
    if (trimmedCode.isEmpty) {
      return LocalPluginDraftValidation.invalid('请粘贴插件脚本代码');
    }
    if (!_hasBalancedBrackets(trimmedCode)) {
      return LocalPluginDraftValidation.invalid('脚本语法校验未通过：括号未正确闭合');
    }
    if (!_hasRequiredExports(trimmedCode)) {
      return LocalPluginDraftValidation.invalid(
        declaresComic(trimmedCode)
            ? '漫画脚本须提供 search / getDetail / getChapterPages'
            : '脚本缺少必需的检索或解析函数（search / getDetail / getPlayUrl 或 getStream）',
      );
    }

    final declaredManifestId = extractDeclaredManifestId(trimmedCode);
    if (declaredManifestId == null || declaredManifestId.isEmpty) {
      return LocalPluginDraftValidation.invalid(
        '脚本缺少明确的 manifest.id 声明，已拒绝导入',
      );
    }
    if (declaredManifestId != trimmedId) {
      return LocalPluginDraftValidation.invalid(
        '脚本内声明的 manifest.id（$declaredManifestId）与填写的扩展标识（$trimmedId）不一致，已拒绝导入',
      );
    }

    return LocalPluginDraftValidation.valid;
  }

  /// Imports a local standalone JS plugin after strict validation, optionally
  /// delegating registration to [onImportLocalPlugin].
  Future<PluginManifest> importLocalPlugin({
    required String name,
    required String id,
    required String code,
  }) async {
    final check = validateLocalPluginDraft(name: name, id: id, code: code);
    if (!check.isValid) {
      throw PluginHubException(check.error!);
    }

    final trimmedName = name.trim();
    final trimmedId = id.trim();
    final trimmedCode = code.trim();

    final oldKey = pluginKey(localPluginRepoUrl, trimmedId);
    final wasDisabled = _disabledPlugins.contains(oldKey);
    PluginManifest? registered;
    try {
      final manifest = onImportLocalPlugin != null
          ? await onImportLocalPlugin!(
              id: trimmedId,
              name: trimmedName,
              code: trimmedCode,
            )
          : PluginManifest(
              id: trimmedId,
              name: trimmedName,
              version: '1.0.0',
              type: declaresComic(trimmedCode) ? 'comic' : 'video',
              repoUrl: localPluginRepoUrl,
            );

      if (onImportLocalPlugin != null) registered = manifest;
      if (manifest.id != trimmedId) {
        throw PluginHubException(
          '脚本内声明的 manifest.id（${manifest.id}）与填写的扩展标识（$trimmedId）不一致，已拒绝导入',
        );
      }

      final normalizedManifest = manifest.repoUrl == localPluginRepoUrl
          ? manifest
          : PluginManifest(
              id: manifest.id,
              name: manifest.name,
              version: manifest.version,
              type: manifest.type,
              repoUrl: localPluginRepoUrl,
              schemaVersion: manifest.schemaVersion,
              lang: manifest.lang,
              nsfw: manifest.nsfw,
              contentWarning: manifest.contentWarning,
              baseUrl: manifest.baseUrl,
              iconUrl: manifest.iconUrl,
              mirrors: manifest.mirrors,
              capabilities: manifest.capabilities,
              sha256: manifest.sha256,
              origin: manifest.origin,
              description: manifest.description,
              engine: manifest.engine,
            );

      final record = LocalPluginRecord(
        manifest: normalizedManifest,
        code: trimmedCode,
        importedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _localPlugins = [
        record,
        ..._localPlugins.where((item) => item.manifest.id != trimmedId),
      ];
      if (onPluginToggle != null) {
        await _syncEnablement([normalizedManifest]);
      } else if (_disabledPlugins.remove(oldKey)) {
        await _persistDisabledPlugins();
      }
      await _persistLocalPlugins();
      _bumpCatalogRevision();
      notifyListeners();
      return normalizedManifest;
    } catch (e) {
      try {
        if (registered != null) {
          if (onRemoveLocalPlugin != null) {
            await onRemoveLocalPlugin!(registered);
          } else {
            await repositoryService.removeLocalPlugin(registered.id);
          }
        }
      } finally {
        _localPlugins =
            _localPlugins.where((p) => p.manifest.id != trimmedId).toList();
        if (wasDisabled) _disabledPlugins.add(oldKey);
      }
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
  }

  GuoappImportPreview _toGuoappPreview(GuoappPreparedImport prepared) =>
      GuoappImportPreview(
        bundle: prepared.bundle,
        sourceHint: prepared.sourceHint,
        willOverwriteExisting: prepared.willOverwriteExisting,
        existingVersion: prepared.existingVersion,
      );

  /// Downloads and safely unpacks a `guoapp` `.zip` archive from an HTTPS URL
  /// for security preview (zero disk persistence).
  Future<GuoappImportPreview> prepareGuoappZipFromUrl(String httpsUrl) async {
    if (_localPluginsStorageCorrupted) {
      throw PluginHubException(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再导入',
      );
    }
    if (onPrepareGuoappZipUrl != null) {
      return onPrepareGuoappZipUrl!(httpsUrl);
    }
    return _toGuoappPreview(
      await repositoryService.prepareGuoappZipFromUrl(httpsUrl),
    );
  }

  /// Reads and safely unpacks a desktop local `.zip` `guoapp` archive for
  /// security preview (zero disk persistence).
  Future<GuoappImportPreview> prepareGuoappZipFromFile(String filePath) async {
    if (_localPluginsStorageCorrupted) {
      throw PluginHubException(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再导入',
      );
    }
    if (onPrepareGuoappZipFile != null) {
      return onPrepareGuoappZipFile!(filePath);
    }
    return _toGuoappPreview(
      await repositoryService.prepareGuoappZipFromFile(filePath),
    );
  }

  /// Parses pasted `manifest.json` + `main.js` for security preview (zero disk
  /// persistence).
  Future<GuoappImportPreview> prepareGuoappFromText({
    required String manifestJson,
    required String mainJs,
  }) async {
    if (_localPluginsStorageCorrupted) {
      throw PluginHubException(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再导入',
      );
    }
    if (onPrepareGuoappPaste != null) {
      return onPrepareGuoappPaste!(
        manifestJson: manifestJson,
        mainJs: mainJs,
      );
    }
    return _toGuoappPreview(
      await repositoryService.prepareGuoappFromText(
        manifestJson: manifestJson,
        mainJs: mainJs,
      ),
    );
  }

  /// Commits a verified `guoapp` video module bundle to local storage with
  /// atomic NSFW gating, QuickJS export verification, and rollback on failure.
  Future<PluginManifest> importLocalGuoappModule(
    GuoappModuleBundle bundle,
  ) async {
    if (_localPluginsStorageCorrupted) {
      throw PluginHubException(
        _localPluginsStorageError ?? '本机自定义扩展清单已损坏，请先重置后再导入',
      );
    }
    final isAdult = bundle.manifest.adult;
    if (isAdult && !showNsfw) {
      throw const PluginHubException('当前未开启「显示 18+」，已禁止导入限制级模块');
    }
    final id = bundle.manifest.id;
    final startVisibility = visibilityRevision;
    final oldKey = pluginKey(localPluginRepoUrl, id);
    final prevRecords = List<LocalPluginRecord>.from(_localPlugins);
    final wasDisabled = _disabledPlugins.contains(oldKey);
    final encodedBundle = bundle.encode();
    PluginManifest? registered;
    try {
      final manifest = onImportLocalGuoapp != null
          ? await onImportLocalGuoapp!(bundle)
          : await repositoryService.importLocalGuoappModule(bundle);
      registered = manifest;

      if ((isAdult || _isAdultManifest(manifest)) &&
          (!isVisible(manifest) || visibilityRevision != startVisibility)) {
        throw const PluginHubException('导入期间成人内容开关已变更，操作已取消');
      }

      final normalizedManifest = manifest.repoUrl == localPluginRepoUrl
          ? manifest
          : bundle.manifest.toPluginManifest(
              repoUrl: localPluginRepoUrl,
              mainJsSha256: bundle.mainJsSha256,
            );

      final record = LocalPluginRecord(
        manifest: normalizedManifest,
        code: encodedBundle,
        importedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _localPlugins = [
        record,
        ..._localPlugins.where((item) => item.manifest.id != id),
      ];
      if (onPluginToggle != null) {
        await _syncEnablement([normalizedManifest]);
      } else if (_disabledPlugins.remove(oldKey)) {
        await _persistDisabledPlugins();
      }
      await _persistLocalPlugins();
      _bumpCatalogRevision();
      notifyListeners();
      return normalizedManifest;
    } catch (e) {
      try {
        if (registered != null) {
          final existedBefore =
              prevRecords.any((item) => item.manifest.id == id);
          if (!existedBefore) {
            if (onRemoveLocalPlugin != null) {
              await onRemoveLocalPlugin!(registered);
            } else {
              await repositoryService.removeLocalPlugin(registered.id);
            }
          }
        }
      } finally {
        _localPlugins = prevRecords;
        if (wasDisabled) _disabledPlugins.add(oldKey);
      }
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
  }

  /// Removes a locally imported plugin. Invokes [onRemoveLocalPlugin] FIRST to
  /// revoke underlying core registration before mutating UI state.
  Future<void> removeLocalPlugin(String pluginId) async {
    final target = _localPlugins
        .where((item) => item.manifest.id == pluginId)
        .firstOrNull;
    if (target == null) return;

    final hasCoreRevoke = onRemoveLocalPlugin != null ||
        (_repositoryService != null && target.manifest.isGuoapp);
    if (hasCoreRevoke) {
      try {
        if (onRemoveLocalPlugin != null) {
          await onRemoveLocalPlugin!(target.manifest);
        } else {
          await _repositoryService!.removeLocalPlugin(pluginId);
        }
      } catch (e) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      }
    }

    final prevLocalPlugins = List<LocalPluginRecord>.from(_localPlugins);
    final prevDisabled = Set<String>.from(_disabledPlugins);

    _localPlugins =
        _localPlugins.where((item) => item.manifest.id != pluginId).toList();
    _disabledPlugins.remove(
      pluginKey(target.manifest.repoUrl, target.manifest.id),
    );
    _actionStates.remove(
      pluginKey(target.manifest.repoUrl, target.manifest.id),
    );
    try {
      await _persistLocalPlugins();
      await _persistDisabledPlugins();
    } catch (e) {
      if (hasCoreRevoke) await _catalogWriteFailed(e);
      _localPlugins = prevLocalPlugins;
      _disabledPlugins
        ..clear()
        ..addAll(prevDisabled);
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }

    unawaited(
      _sourcePreferences.removeBySource(
        target.manifest.repoUrl,
        target.manifest.id,
      ),
    );
    _bumpCatalogRevision();
    notifyListeners();
  }

  /// Validates and subscribes an HTTPS repository `index.json` via
  /// `PluginRepositoryService.subscribe`.
  Future<List<PluginManifest>> subscribeRepository(
    String rawUrl, {
    CancelToken? cancelToken,
    bool Function()? isCancelled,
  }) async {
    _requireHealthyRepos();
    if (_disposed || isCancelled?.call() == true) {
      throw const PluginHubException('操作已取消');
    }
    if (rawUrl.trim().isEmpty) {
      throw const PluginHubException('请输入 HTTPS 插件仓库 index.json 地址');
    }
    final Uri parsed;
    try {
      parsed = pluginHttpUri(rawUrl, trim: true);
    } on FormatException {
      throw const PluginHubException('仓库地址格式无效，请输入完整的 HTTPS 链接');
    }
    if (parsed.scheme != 'https') {
      throw const PluginHubException('仅支持 HTTPS 插件仓库地址（安全校验未通过）');
    }
    if (parsed.hasFragment) {
      throw const PluginHubException('仓库地址不得包含凭证或 # 片段');
    }

    final normalizedUrl = parsed.toString();
    if (!_subscribing.add(normalizedUrl)) {
      throw const PluginHubException('该仓库正在刷新，请稍后重试');
    }
    final linkedToken = CancelToken();
    _activeSubCancelTokens.add(linkedToken);
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) {
        if (!linkedToken.isCancelled) linkedToken.cancel('external_cancelled');
      }));
    }
    bool isAborted() =>
        _disposed || linkedToken.isCancelled || isCancelled?.call() == true;

    _safeNotifyListeners();
    final isNew = !_repositories.any((r) => r.repoUrl == normalizedUrl);
    SubscribedRepoRecord? record;
    var committed = false;
    try {
      final manifests = await repositoryService.subscribe(
        normalizedUrl,
        rawSource: rawUrl.trim(),
        cancelToken: linkedToken,
        isCancelled: isAborted,
      );
      if (isAborted()) {
        throw const PluginHubException('操作已取消');
      }
      record = SubscribedRepoRecord(
        repoUrl: normalizedUrl,
        plugins: manifests,
        subscribedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _repositories = [
        record,
        ..._repositories.where((r) => r.repoUrl != normalizedUrl),
      ];
      await _syncInstalledFromCore();
      await _syncEnablement(manifests);
      if (isAborted()) {
        throw const PluginHubException('操作已取消');
      }
      await _persistRepositories();
      if (!_repositories.contains(record)) throw RepositoryNotSubscribedError();
      committed = true;
      if (_catalogReconcilePending) {
        final beforeReconcile = jsonEncode(_repositories);
        await _reconcileCatalog();
        _catalogReconcilePending = false;
        _loaded = true;
        if (!_reposStorageCorrupted &&
            beforeReconcile != jsonEncode(_repositories)) {
          await _persistRepositories();
        }
        if (!showNsfw) {
          await _clearAdultLastUsed();
        }
      }
      await _syncRepoMetadataFromCore(onlyRepoUrl: normalizedUrl);
      if (!_repoMetadata.containsKey(normalizedUrl)) {
        _repoMetadata[normalizedUrl] = RepoMetadata(
          repoUrl: normalizedUrl,
          schemaVersion: isV2Repository(record) ? 2 : 1,
          pluginCount: manifests.where(isVisible).length,
          lastRefreshedAtMs: record.subscribedAtMs,
          repoFormat: manifests.any((m) => m.isGuoapp) ? 'guoapp' : 'cadence',
        );
        await _persistRepoMetadata();
      } else {
        _repoMetadata[normalizedUrl] = _repoMetadata[normalizedUrl]!.copyWith(
          lastRefreshedAtMs: record.subscribedAtMs,
          clearSyncError: true,
        );
        await _persistRepoMetadata();
      }
      if (normalizedUrl == DefaultExtensionRepos.fullCatalogUrl) {
        _lastSeedBypassedMarker = false;
        _defaultRepoSeedState = DefaultRepoSeedState.ready;
      }
      return manifests;
    } catch (e) {
      // Revoking a refresh would also delete the existing script cache.
      if (isNew && record != null && _repositories.contains(record)) {
        try {
          if (!_disposed) {
            final revoke = onUnsubscribeRepo ?? repositoryService.unsubscribe;
            await revoke(normalizedUrl);
          }
        } finally {
          _repositories = _repositories.where((item) => item != record).toList();
        }
      } else if (!isNew &&
          !_disposed &&
          _repositories.any((r) => r.repoUrl == normalizedUrl)) {
        final msg = e is PluginHubException ? e.message : formatPluginError(e);
        _repoMetadata[normalizedUrl] = _rawMetadataForRepo(normalizedUrl).copyWith(
          lastSyncError: msg,
        );
      }
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    } finally {
      _activeSubCancelTokens.remove(linkedToken);
      if (committed &&
          !_disposed &&
          _repositories.any((r) => r.repoUrl == normalizedUrl)) {
        _availableUpdates = _availableUpdates
            .where((item) => item.repoUrl != normalizedUrl)
            .toList();
        _bumpCatalogRevision();
      }
      _subscribing.remove(normalizedUrl);
      _safeNotifyListeners();
    }
  }

  Future<void> _recordOfficialRepoSeeded(
    String canonicalUrl, {
    bool throwOnFailure = false,
  }) async {
    try {
      final prefs = await _prefsProvider();
      final existing = DefaultExtensionRepos.readSeededUrls(prefs)
        ..add(canonicalUrl);
      final saved =
          await DefaultExtensionRepos.writeSeededUrls(prefs, existing);
      if (!saved && throwOnFailure) {
        throw const PluginHubException(
          '已退订，但保存官方扩展仓删除记录失败，请检查存储空间或权限后重试',
        );
      }
    } on PluginHubException {
      if (throwOnFailure) rethrow;
    } on Object catch (error) {
      if (throwOnFailure) {
        throw PluginHubException(
          '已退订，但保存官方扩展仓删除记录失败：${formatPluginError(error)}',
        );
      }
    }
  }

  /// Removes a subscribed repository. Calls [onUnsubscribeRepo] FIRST so
  /// underlying authorization is revoked before mutating UI state.
  Future<void> removeRepository(String repoUrl) async {
    final exists = _repositories.any((r) => r.repoUrl == repoUrl);
    if (!exists && !_subscribing.contains(repoUrl)) return;

    Object? cleanupError;
    try {
      await (onUnsubscribeRepo ?? repositoryService.unsubscribe)(repoUrl);
    } catch (e) {
      if ((await repositoryService.subscribedUrls()).contains(repoUrl)) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      }
      cleanupError = e;
    }

    _repositories = _repositories.where((r) => r.repoUrl != repoUrl).toList();
    _verifiedRemotePlugins.removeWhere((k) => k.startsWith('$repoUrl::'));
    _installedRemotePlugins.removeWhere((k, _) => k.startsWith('$repoUrl::'));
    _disabledPlugins.removeWhere((k) => k.startsWith('$repoUrl::'));
    _actionStates.removeWhere((k, _) => k.startsWith('$repoUrl::'));
    _repoMetadata.remove(repoUrl);
    _availableUpdates =
        _availableUpdates.where((item) => item.repoUrl != repoUrl).toList();
    try {
      await _persistRepositories();
      await _persistDisabledPlugins();
    } catch (e) {
      await _catalogWriteFailed(e);
    }

    String canonicalRemoved = repoUrl;
    try {
      canonicalRemoved = pluginHttpUri(repoUrl, trim: true).toString();
    } on FormatException {
      // Preserve raw URL if non-HTTP.
    }
    Object? seedMarkerError;
    if (DefaultExtensionRepos.urls.contains(canonicalRemoved)) {
      // Persist explicit user deletion intent so a manually added & deleted
      // official repo will not be resurrected on the next cold start.
      try {
        await _recordOfficialRepoSeeded(
          canonicalRemoved,
          throwOnFailure: true,
        );
      } on Object catch (e) {
        seedMarkerError = e;
      }
    }
    if (canonicalRemoved == DefaultExtensionRepos.fullCatalogUrl) {
      _lastSeedBypassedMarker = false;
      if (_defaultRepoSeedState.isReady) {
        _defaultRepoSeedState = DefaultRepoSeedState.idle;
      }
    }
    unawaited(_sourcePreferences.removeByRepo(repoUrl));
    unawaited(_persistRepoMetadata());
    _bumpCatalogRevision();
    _safeNotifyListeners();
    if (seedMarkerError != null) {
      if (seedMarkerError is PluginHubException) throw seedMarkerError;
      throw PluginHubException(
        '已退订，但保存官方扩展仓删除记录失败：${formatPluginError(seedMarkerError)}',
      );
    }
    if (cleanupError != null) {
      throw PluginHubException(
          '已退订，脚本缓存清理失败，请检查存储权限：${formatPluginError(cleanupError)}');
    }
  }

  static String _formatSeedError(Object error) {
    final raw = formatPluginError(error);
    if (error is TimeoutException ||
        raw.contains('超时') ||
        raw.contains('网络请求失败')) {
      return '官方扩展仓暂时无法连接，请检查网络后点击重试';
    }
    if (raw.contains('HTTP ')) {
      return '官方扩展仓拉取失败，请稍后点击重试';
    }
    if (raw.contains('SHA-256') ||
        raw.contains('HTTPS') ||
        raw.contains('校验')) {
      return raw;
    }
    return '官方扩展仓初始化失败，请检查网络后点击重试';
  }

  /// Runs one-shot official repository seeding while updating
  /// [defaultRepoSeedState] so UI can render progress and in-session retry.
  ///
  /// Legacy users who only have [DefaultExtensionRepos.videoOnlyUrl] subscribed
  /// (and never manually deleted [DefaultExtensionRepos.fullCatalogUrl]) are
  /// automatically backfilled with [DefaultExtensionRepos.fullCatalogUrl] so
  /// all official comic and video sources are restored losslessly.
  Future<DefaultRepoSeedReport> runDefaultRepoSeeding({
    bool Function()? isCancelled,
    List<String> defaultUrls = DefaultExtensionRepos.urls,
  }) {
    final inFlight = _defaultRepoSeedInFlight;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        return await _runDefaultRepoSeedingInternal(
          isCancelled: isCancelled,
          defaultUrls: defaultUrls,
        );
      } finally {
        _defaultRepoSeedInFlight = null;
      }
    }();
    _defaultRepoSeedInFlight = future;
    return future;
  }

  Future<DefaultRepoSeedReport> _runDefaultRepoSeedingInternal({
    bool Function()? isCancelled,
    required List<String> defaultUrls,
  }) async {
    bool isAborted() => _disposed || isCancelled?.call() == true;
    try {
      if (isAborted()) {
        return const DefaultRepoSeedReport();
      }
      if (_reposStorageCorrupted) {
        _defaultRepoSeedState = DefaultRepoSeedState.idle;
        return const DefaultRepoSeedReport(skippedBecauseCorrupted: true);
      }

      _lastSeedBypassedMarker = false;
      _defaultRepoSeedState = DefaultRepoSeedState.seeding;
      _safeNotifyListeners();

      final report = await const DefaultExtensionRepoSeeder().seedIfNeeded(
        prefsProvider: _prefsProvider,
        existingRepoUrls: _repositories.map((r) => r.repoUrl),
        isStorageCorrupted: _reposStorageCorrupted,
        subscribeRepository: (url) => subscribeRepository(
          url,
          isCancelled: isAborted,
        ),
        isCancelled: isAborted,
        defaultUrls: defaultUrls,
      );

      if (_disposed) return report;

      if (report.skippedBecauseCorrupted) {
        _defaultRepoSeedState = DefaultRepoSeedState.idle;
      } else if (report.hasFailures) {
        final firstError = report.failedUrls.values.first;
        _defaultRepoSeedState = DefaultRepoSeedState(
          status: DefaultRepoSeedStatus.failed,
          errorMessage: _formatSeedError(firstError),
        );
      } else if (report.subscribedUrls.isNotEmpty ||
          report.adoptedExistingUrls.isNotEmpty ||
          isOfficialRepoSubscribed) {
        _defaultRepoSeedState = DefaultRepoSeedState.ready;
      } else {
        _defaultRepoSeedState = DefaultRepoSeedState.idle;
      }
      _safeNotifyListeners();
      return report;
    } on Object catch (error) {
      if (!_disposed) {
        _defaultRepoSeedState = DefaultRepoSeedState(
          status: DefaultRepoSeedStatus.failed,
          errorMessage: _formatSeedError(error),
        );
        _safeNotifyListeners();
      }
      final failedKey = defaultUrls.isNotEmpty
          ? defaultUrls.first
          : DefaultExtensionRepos.fullCatalogUrl;
      return DefaultRepoSeedReport(
        failedUrls: Map.unmodifiable(<String, Object>{failedKey: error}),
      );
    }
  }

  /// Retries official repository seeding in the current session after an
  /// earlier offline/network failure. When the failed attempt originated from
  /// an explicit [restoreOfficialRepository] request, preserves that explicit
  /// restore intent (bypassing the prior deletion marker).
  Future<DefaultRepoSeedReport> retryDefaultRepoSeeding({
    bool Function()? isCancelled,
  }) {
    if (!_lastSeedBypassedMarker) {
      return runDefaultRepoSeeding(isCancelled: isCancelled);
    }
    final inFlight = _defaultRepoSeedInFlight;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        if (_disposed || isCancelled?.call() == true) {
          return const DefaultRepoSeedReport();
        }
        if (_reposStorageCorrupted) {
          _defaultRepoSeedState = DefaultRepoSeedState.idle;
          return const DefaultRepoSeedReport(skippedBecauseCorrupted: true);
        }
        await restoreOfficialRepository(isCancelled: isCancelled);
        return const DefaultRepoSeedReport(
          subscribedUrls: <String>[DefaultExtensionRepos.fullCatalogUrl],
        );
      } on Object catch (error) {
        return DefaultRepoSeedReport(
          failedUrls: Map.unmodifiable(<String, Object>{
            DefaultExtensionRepos.fullCatalogUrl: error,
          }),
        );
      } finally {
        _defaultRepoSeedInFlight = null;
      }
    }();
    _defaultRepoSeedInFlight = future;
    return future;
  }

  /// Explicitly restores the official full-catalog repository even when the
  /// user previously deleted it (bypassing the one-shot seeded marker while
  /// keeping the marker recorded afterwards so future deletions stay respected).
  Future<List<PluginManifest>> restoreOfficialRepository({
    bool Function()? isCancelled,
  }) async {
    _requireHealthyRepos();
    const url = DefaultExtensionRepos.fullCatalogUrl;
    _lastSeedBypassedMarker = true;
    _defaultRepoSeedState = DefaultRepoSeedState.seeding;
    _safeNotifyListeners();
    try {
      final manifests = await subscribeRepository(
        url,
        isCancelled: isCancelled,
      );
      await _recordOfficialRepoSeeded(url);
      if (!_disposed) {
        _lastSeedBypassedMarker = false;
        _defaultRepoSeedState = DefaultRepoSeedState.ready;
        _safeNotifyListeners();
      }
      return manifests;
    } catch (error) {
      if (!_disposed) {
        _lastSeedBypassedMarker = true;
        _defaultRepoSeedState = DefaultRepoSeedState(
          status: DefaultRepoSeedStatus.failed,
          errorMessage: _formatSeedError(error),
        );
        _safeNotifyListeners();
      }
      if (error is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(error));
    }
  }

  /// Refreshes all subscribed repositories sequentially without downloading
  /// any extension scripts (Spec v2 lazy install invariant). A single failing
  /// repository never blocks refreshing the remaining ones.
  Future<({int succeeded, List<String> failedRepos})>
      refreshAllRepositories() async {
    _requireHealthyRepos();
    final urls = [for (final repo in _repositories) repo.repoUrl];
    var succeeded = 0;
    final failedRepos = <String>[];
    for (final url in urls) {
      if (!_repositories.any((r) => r.repoUrl == url)) continue;
      try {
        await subscribeRepository(url);
        succeeded++;
      } catch (e) {
        failedRepos.add(url);
        final msg = e is PluginHubException ? e.message : formatPluginError(e);
        if (_repositories.any((r) => r.repoUrl == url)) {
          _repoMetadata[url] = _rawMetadataForRepo(url).copyWith(
            lastSyncError: msg,
          );
          notifyListeners();
        }
      }
    }
    return (succeeded: succeeded, failedRepos: failedRepos);
  }

  /// Explicitly installs a subscribed Spec v2 (or v1) extension on demand,
  /// verifying integrity via core `PluginRepositoryService.installPlugin`.
  /// Never writes dirty state on SHA-256 or manifest validation failure.
  Future<PluginManifest> installPlugin(PluginManifest plugin) async {
    if (isLocalPlugin(plugin)) {
      final existing = installedManifestFor(plugin);
      if (existing == null) {
        throw const PluginHubException('该本地扩展已被移除，无法安装');
      }
      return existing;
    }
    if (!isVisible(plugin)) {
      throw const PluginHubException('当前已隐藏成人内容，无法安装该扩展');
    }
    final key = pluginKey(plugin.repoUrl, plugin.id);
    if (!_installingPluginKeys.add(key)) {
      throw const PluginHubException('该扩展正在安装中，请稍候');
    }
    final startVisibility = visibilityRevision;
    final isAdult = _isAdultManifest(plugin);
    _actionStates[key] = const ExtensionActionState(
      phase: ExtensionActionPhase.downloading,
    );
    notifyListeners();
    try {
      final installed = onInstallPlugin != null
          ? await onInstallPlugin!(plugin)
          : await repositoryService.installPlugin(
              repoUrl: plugin.repoUrl,
              pluginId: plugin.id,
            );
      final installedAdult = isAdult || _isAdultManifest(installed);
      if (installedAdult &&
          (!isVisible(installed) || visibilityRevision != startVisibility)) {
        try {
          if (onUninstallPlugin != null) {
            await onUninstallPlugin!(installed);
          } else if (_repositoryService != null) {
            await repositoryService.uninstallPlugin(
              repoUrl: installed.repoUrl,
              pluginId: installed.id,
            );
          }
        } catch (_) {}
        _actionStates[key] = ExtensionActionState.idle;
        throw const PluginHubException('安装期间成人内容开关已变更，操作已取消');
      }
      _installedRemotePlugins[key] = installed;
      _verifiedRemotePlugins.add(key);
      _actionStates[key] = const ExtensionActionState(
        phase: ExtensionActionPhase.succeeded,
      );
      if (_repositoryService != null) await _readEnablement(installed);
      _bumpCatalogRevision();
      notifyListeners();
      return installed;
    } catch (e) {
      final msg = e is PluginHubException ? e.message : formatPluginError(e);
      if (_actionStates[key] != ExtensionActionState.idle) {
        _actionStates[key] = ExtensionActionState(
          phase: ExtensionActionPhase.failed,
          errorMessage: msg,
        );
      }
      if (e is PluginHubException) rethrow;
      throw PluginHubException(msg);
    } finally {
      _installingPluginKeys.remove(key);
      notifyListeners();
    }
  }

  /// Uninstalls an installed Spec v2 (or local) extension. Revokes core
  /// registration FIRST so stale hits and room playback are invalidated
  /// immediately even if cache cleanup throws.
  Future<void> uninstallPlugin(PluginManifest plugin) async {
    if (isLocalPlugin(plugin)) {
      await removeLocalPlugin(plugin.id);
      return;
    }
    final key = pluginKey(plugin.repoUrl, plugin.id);
    if (!_uninstallingPluginKeys.add(key)) {
      return;
    }
    notifyListeners();
    Object? cleanupError;
    try {
      try {
        if (onUninstallPlugin != null) {
          await onUninstallPlugin!(plugin);
        } else {
          await repositoryService.uninstallPlugin(
            repoUrl: plugin.repoUrl,
            pluginId: plugin.id,
          );
        }
      } catch (e) {
        final stillInstalled = _repositoryService != null
            ? await repositoryService.isPluginInstalled(
                plugin.repoUrl,
                plugin.id,
              )
            : true;
        if (stillInstalled) {
          if (e is PluginHubException) rethrow;
          throw PluginHubException(formatPluginError(e));
        }
        cleanupError = e;
      }
      _installedRemotePlugins.remove(key);
      _verifiedRemotePlugins.remove(key);
      _actionStates.remove(key);
      _availableUpdates = _availableUpdates
          .where((item) =>
              !(item.repoUrl == plugin.repoUrl &&
                  (item.current?.id == plugin.id ||
                      item.latest.id == plugin.id)))
          .toList();
      unawaited(_sourcePreferences.removeBySource(plugin.repoUrl, plugin.id));
      _bumpCatalogRevision();
      notifyListeners();
      if (cleanupError != null) {
        throw PluginHubException(
          '已卸载扩展，缓存清理失败，请检查存储权限：${formatPluginError(cleanupError)}',
        );
      }
    } finally {
      _uninstallingPluginKeys.remove(key);
      notifyListeners();
    }
  }

  /// Updates a single installed extension to its latest verified release.
  Future<PluginManifest> updatePlugin(PluginManifest plugin) async {
    _requireHealthyRepos();
    if (!isVisible(plugin)) {
      throw const PluginHubException('当前已隐藏成人内容，无法更新该扩展');
    }
    final key = pluginKey(plugin.repoUrl, plugin.id);
    final startVisibility = visibilityRevision;
    final isAdult = _isAdultManifest(plugin);
    final matchingUpdate = _availableUpdates
        .where((u) =>
            u.repoUrl == plugin.repoUrl &&
            (u.current?.id == plugin.id || u.latest.id == plugin.id))
        .firstOrNull;
    final item = matchingUpdate ??
        PluginUpdateItem(
          repoUrl: plugin.repoUrl,
          current: installedManifestFor(plugin) ?? plugin,
          latest: plugin,
        );
    _actionStates[key] = const ExtensionActionState(
      phase: ExtensionActionPhase.downloading,
    );
    notifyListeners();
    try {
      final updated = onApplyUpdates != null
          ? await onApplyUpdates!(item)
          : await repositoryService.updatePlugin(
              plugin.id,
              repoUrl: plugin.repoUrl,
            );
      if ((isAdult || _isAdultManifest(updated)) &&
          (!isVisible(updated) || visibilityRevision != startVisibility)) {
        _actionStates[key] = ExtensionActionState.idle;
        notifyListeners();
        throw const PluginHubException('更新期间成人内容开关已变更，操作已取消');
      }
      if (updated.schemaVersion == 2) {
        _installedRemotePlugins[key] = updated;
        _verifiedRemotePlugins.add(key);
      }
      _actionStates[key] = const ExtensionActionState(
        phase: ExtensionActionPhase.succeeded,
      );
      _availableUpdates = _availableUpdates
          .where((u) =>
              !(u.repoUrl == plugin.repoUrl && u.latest.id == plugin.id))
          .toList();
      final repoChanged = _syncRepositoryPlugins((repo) => [
            for (final p in repo.plugins)
              if (repo.repoUrl == plugin.repoUrl && p.id == plugin.id)
                updated
              else
                p,
          ]);
      _bumpCatalogRevision();
      if (repoChanged) {
        await _persistRepositories();
      }
      notifyListeners();
      return updated;
    } on Exception catch (error) {
      final msg =
          error is PluginHubException ? error.message : formatPluginError(error);
      if (_actionStates[key] != ExtensionActionState.idle) {
        _actionStates[key] = ExtensionActionState(
          phase: ExtensionActionPhase.failed,
          errorMessage: msg,
        );
      }
      if (error is ObsoletePluginUpdateError) {
        _availableUpdates = _availableUpdates
            .where((u) =>
                !(u.repoUrl == plugin.repoUrl && u.latest.id == plugin.id))
            .toList();
      }
      notifyListeners();
      if (error is PluginHubException) rethrow;
      throw PluginHubException(msg);
    } on StateError catch (error) {
      final msg = formatPluginError(error);
      _actionStates[key] = ExtensionActionState(
        phase: ExtensionActionPhase.failed,
        errorMessage: msg,
      );
      if (error is ObsoletePluginUpdateError) {
        _availableUpdates = _availableUpdates
            .where((u) =>
                !(u.repoUrl == plugin.repoUrl && u.latest.id == plugin.id))
            .toList();
      }
      notifyListeners();
      throw PluginHubException(msg);
    }
  }

  /// Browses popular items from an installed & enabled Spec v2 extension.
  Future<MediaPageResult> browsePopular(
    PluginManifest plugin, {
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _browseExtension(plugin, page: page, latest: false, cancelToken: cancelToken);

  /// Browses latest items from an installed & enabled Spec v2 extension.
  Future<MediaPageResult> browseLatest(
    PluginManifest plugin, {
    int page = 1,
    CancelToken? cancelToken,
  }) =>
      _browseExtension(plugin, page: page, latest: true, cancelToken: cancelToken);

  Future<MediaPageResult> _browseExtension(
    PluginManifest plugin, {
    required int page,
    required bool latest,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    if (!isPluginInstalled(plugin) ||
        !isPluginEnabled(plugin) ||
        !isVisible(plugin)) {
      throw const PluginHubException('该扩展未安装、已停用或不可见，无法浏览');
    }
    if (latest && !plugin.supportsLatest) {
      throw const PluginHubException('该扩展不支持「最新」浏览');
    }
    if (!latest && !plugin.supportsPopular) {
      throw const PluginHubException('该扩展不支持「热门」浏览');
    }
    final revision = _searchRevision;
    try {
      final bridge = latest ? onBrowseLatest : onBrowsePopular;
      final MediaPageResult result;
      if (bridge != null) {
        result = await bridge(plugin, page: page, cancelToken: cancelToken);
      } else {
        result = latest
            ? await repositoryService.browseLatest(
                repoUrl: plugin.repoUrl,
                pluginId: plugin.id,
                page: page,
                cancelToken: cancelToken,
              )
            : await repositoryService.browsePopular(
                repoUrl: plugin.repoUrl,
                pluginId: plugin.id,
                page: page,
                cancelToken: cancelToken,
              );
      }
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      if (revision != _searchRevision ||
          !isPluginEnabled(plugin) ||
          !isVisible(plugin)) {
        throw StateError('Plugin revoked');
      }
      return result;
    } catch (e) {
      if (cancelToken?.isCancelled == true ||
          (e is DioException && CancelToken.isCancel(e))) {
        throw StateError('Plugin call cancelled');
      }
      if (e is PluginHubException) rethrow;
      if (e is StateError && e.message == 'Plugin revoked') rethrow;
      throw PluginHubException(
        formatPluginError(e),
        failure: classifyPluginFailure(e),
      );
    }
  }

  /// Searches a single installed & enabled plugin with pagination and
  /// [CancelToken] propagation.
  Future<MediaPageResult> searchPluginPage(
    PluginManifest plugin,
    String keyword, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw StateError('Plugin call cancelled');
    }
    if (!isPluginInstalled(plugin) ||
        !isPluginEnabled(plugin) ||
        !isVisible(plugin)) {
      throw const PluginHubException('该扩展未安装、已停用或不可见，无法搜索');
    }
    final revision = _searchRevision;
    final trimmed = keyword.trim();
    try {
      final MediaPageResult result;
      if (onSearchPluginPage != null) {
        result = await onSearchPluginPage!(
          plugin,
          trimmed,
          page: page,
          cancelToken: cancelToken,
        );
      } else if (onSearchPlugin != null) {
        final items = await onSearchPlugin!(plugin, trimmed);
        result = MediaPageResult(items: items, hasNextPage: false);
      } else if (isLocalPlugin(plugin) &&
          onImportLocalPlugin == null &&
          !(_repositoryService != null && plugin.isGuoapp)) {
        final record = _localPlugins
            .where((item) => item.manifest.id == plugin.id)
            .firstOrNull;
        if (record == null) {
          throw const PluginHubException('未找到该本地扩展脚本');
        }
        final runtime = JsPluginRuntime();
        try {
          final loaded = await runtime.loadPluginScript(
            record.code,
            repoUrl: localPluginRepoUrl,
            registration: record.manifest.isGuoapp ? record.manifest : null,
          );
          if (loaded.id != plugin.id) {
            throw const PluginHubException('本地脚本声明标识与已安装记录不一致，已拒绝执行');
          }
          if (cancelToken?.isCancelled == true) {
            throw StateError('Plugin call cancelled');
          }
          if (revision != _searchRevision || !isPluginEnabled(loaded)) {
            throw StateError('Plugin revoked');
          }
          result = await runtime.searchPage(
            trimmed,
            page: page,
            cancelToken: cancelToken,
          );
        } finally {
          runtime.dispose();
        }
      } else {
        result = await repositoryService.searchPluginPage(
          repoUrl: plugin.repoUrl,
          pluginId: plugin.id,
          keyword: trimmed,
          page: page,
          cancelToken: cancelToken,
        );
      }
      if (cancelToken?.isCancelled == true) {
        throw StateError('Plugin call cancelled');
      }
      if (revision != _searchRevision ||
          !isPluginEnabled(plugin) ||
          !isVisible(plugin)) {
        throw StateError('Plugin revoked');
      }
      _markInstalled(plugin);
      return result;
    } catch (e) {
      if (cancelToken?.isCancelled == true ||
          (e is DioException && CancelToken.isCancel(e))) {
        throw StateError('Plugin call cancelled');
      }
      if (e is PluginHubException) rethrow;
      if (e is StateError && e.message == 'Plugin revoked') rethrow;
      throw PluginHubException(
        formatPluginError(e),
        failure: classifyPluginFailure(e),
      );
    }
  }

  /// Performs a strictly READ-ONLY check across all subscribed repositories for
  /// version updates or newly added plugins. Never invokes
  /// `PluginRepositoryService.subscribe` or mutates active persisted indexes.
  Future<PluginUpdateCheckResult> checkForUpdates() async {
    _requireHealthyRepos();
    if (_checkingUpdates) {
      return PluginUpdateCheckResult(updates: _availableUpdates);
    }
    final revision = _catalogRevision;
    _checkingUpdates = true;
    notifyListeners();
    try {
      if (onCheckUpdates != null) {
        final result = await onCheckUpdates!(_repositories);
        if (revision != _catalogRevision) {
          return PluginUpdateCheckResult(updates: _availableUpdates);
        }
        final filtered = result.updates
            .where((u) =>
                isVisible(u.latest) &&
                (u.current == null || isVisible(u.current!)) &&
                isPluginEnabled(u.latest))
            .toList();
        _availableUpdates = List.unmodifiable(filtered);
        notifyListeners();
        return PluginUpdateCheckResult(
          updates: filtered,
          failedRepos: result.failedRepos,
        );
      }

      if (_repositories.isEmpty) {
        _availableUpdates = const [];
        notifyListeners();
        return const PluginUpdateCheckResult();
      }

      final foundUpdates = <PluginUpdateItem>[];
      final failedRepos = <String>[];

      final ownsClient = _readOnlyDio == null;
      final client = _readOnlyDio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 25),
            ),
          );

      try {
        for (final repo in _repositories) {
          try {
            final latestManifests =
                await _fetchReadOnlyIndex(client, repo.repoUrl);
            final isV2 = isV2Repository(repo);
            final currentById = {
              for (final p in repo.plugins)
                if (!isV2)
                  p.id: p
                else if (_installedRemotePlugins
                    .containsKey(pluginKey(repo.repoUrl, p.id)))
                  p.id: _installedRemotePlugins[pluginKey(repo.repoUrl, p.id)]!,
            };
            for (final latest in latestManifests) {
              if (isV2 && !currentById.containsKey(latest.id)) continue;
              if (!isVisible(latest) || !isPluginEnabled(latest)) continue;
              final current = currentById[latest.id];
              if (current != null && !isVisible(current)) continue;
              if (current == null ||
                  isNewerPluginVersion(latest.version, current.version)) {
                foundUpdates.add(
                  PluginUpdateItem(
                    repoUrl: repo.repoUrl,
                    current: current,
                    latest: latest,
                  ),
                );
              }
            }
          } catch (_) {
            failedRepos.add(repo.repoUrl);
          }
        }
      } finally {
        if (ownsClient) client.close(force: true);
      }

      if (revision != _catalogRevision) {
        return PluginUpdateCheckResult(updates: _availableUpdates);
      }
      _availableUpdates = List.unmodifiable(foundUpdates);
      notifyListeners();
      return PluginUpdateCheckResult(
        updates: foundUpdates,
        failedRepos: failedRepos,
      );
    } finally {
      _checkingUpdates = false;
      notifyListeners();
    }
  }

  Future<List<PluginManifest>> _fetchReadOnlyIndex(
    Dio client,
    String repoUrl,
  ) async {
    final repo = pluginHttpUri(repoUrl);
    if (repo.scheme != 'https' || repo.hasFragment) {
      throw const FormatException('Expected HTTPS repository index');
    }
    final candidates = DefaultExtensionRepos.transportCandidatesFor(repo);
    String? rawBody;
    Object? lastError;
    StackTrace? lastStack;
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      final hasNext = i + 1 < candidates.length;
      try {
        final response = await client.getUri<String>(
          candidate,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
          ),
        );
        final code = response.statusCode;
        if (code == 200 && response.data != null) {
          rawBody = response.data!;
          break;
        }
        final err = StateError('Plugin repository HTTP $code');
        if (hasNext && code != null && code >= 500 && code < 600) {
          lastError = err;
          lastStack = StackTrace.current;
          continue;
        }
        throw err;
      } on Object catch (error, stack) {
        final retriable = error is TimeoutException ||
            (error is DioException &&
                !CancelToken.isCancel(error) &&
                (error.type == DioExceptionType.connectionTimeout ||
                    error.type == DioExceptionType.sendTimeout ||
                    error.type == DioExceptionType.receiveTimeout ||
                    error.type == DioExceptionType.connectionError ||
                    (error.type == DioExceptionType.unknown &&
                        error.response == null) ||
                    (error.type == DioExceptionType.badResponse &&
                        (error.response?.statusCode ?? 0) >= 500 &&
                        (error.response?.statusCode ?? 0) < 600)));
        if (hasNext && retriable) {
          lastError = error;
          lastStack = stack;
          continue;
        }
        rethrow;
      }
    }
    if (rawBody == null) {
      Error.throwWithStackTrace(
        lastError ?? StateError('Plugin repository fetch failed'),
        lastStack ?? StackTrace.current,
      );
    }
    final data = jsonDecode(rawBody);
    if (data is Map<String, dynamic> && GuoappIndexParser.isGuoappIndex(data)) {
      if (!repo.path.endsWith('.json') || repo.hasQuery) {
        throw const FormatException('Invalid extension repository');
      }
      final entries = GuoappIndexParser.parse(rawBody);
      return [
        for (final entry in entries)
          entry.toPluginManifest(repoUrl: repo.toString()),
      ];
    }
    if (data is! Map || data['plugins'] is! List) {
      throw const FormatException('Invalid plugin index');
    }
    final seenIds = <String>{};
    final manifests = <PluginManifest>[];
    for (final item in data['plugins'] as List) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid plugin entry');
      }
      final path = item['scriptUrl'] ?? item['script_url'];
      if (path is! String) {
        throw const FormatException('Invalid plugin entry');
      }
      final manifest = PluginManifest.validated(item, repoUrl: repo.toString());
      final script = repo.resolve(path);
      if (path.trim().isEmpty ||
          script.scheme != 'https' ||
          script.host.isEmpty ||
          script.origin != repo.origin ||
          script.userInfo.isNotEmpty ||
          script.hasFragment) {
        throw const FormatException('Invalid script URL');
      }
      if (!seenIds.add(manifest.id)) {
        throw const FormatException('Duplicate plugin ID');
      }
      manifests.add(manifest);
    }
    return manifests;
  }

  void cancelBatchUpdate() {
    if (_applyingUpdates) {
      _batchUpdateCancelled = true;
      final token = _batchUpdateCancelToken;
      if (token != null && !token.isCancelled) {
        token.cancel('batch_update_cancelled');
      }
    }
  }

  /// Updates all visible pending extensions sequentially with per-item
  /// [ExtensionActionState] transitions, re-checking visibility/NSFW and
  /// subscription state before and after every `await`. A single failing item
  /// rolls back cleanly without blocking the remaining updates.
  Future<BatchUpdateResult> updateAllAvailable() async {
    _requireHealthyRepos();
    final candidates = List<PluginUpdateItem>.from(availableUpdates);
    if (candidates.isEmpty || _applyingUpdates) {
      return const BatchUpdateResult();
    }
    _applyingUpdates = true;
    _batchUpdateCancelled = false;
    final batchCancelToken = CancelToken();
    _batchUpdateCancelToken = batchCancelToken;
    final startVisibility = visibilityRevision;
    final initialRepos = {for (final repo in _repositories) repo.repoUrl};
    final initialInstalledV2 = Set<String>.from(_installedRemotePlugins.keys);
    for (final item in candidates) {
      _actionStates[pluginKey(item.repoUrl, item.latest.id)] =
          const ExtensionActionState(phase: ExtensionActionPhase.queued);
    }
    notifyListeners();

    final updatedList = <PluginManifest>[];
    final failed = <String, String>{};
    var skippedCount = 0;
    final appliedByKey = <String, PluginManifest>{};
    final v1RefreshedRepos = <String>{};

    bool isStillAuthorized(PluginUpdateItem item, {PluginManifest? resolved}) {
      final candidate = resolved ?? item.latest;
      final isAdult = _isAdultManifest(item.latest) ||
          (item.current != null && _isAdultManifest(item.current!)) ||
          _isAdultManifest(candidate);
      if (isAdult &&
          (!isVisible(candidate) || visibilityRevision != startVisibility)) {
        return false;
      }
      if (!isVisible(candidate) || !isPluginEnabled(candidate)) {
        return false;
      }
      if (initialRepos.contains(item.repoUrl) &&
          !_repositories.any((r) => r.repoUrl == item.repoUrl)) {
        return false;
      }
      final key = pluginKey(item.repoUrl, item.latest.id);
      if (item.latest.schemaVersion == 2 &&
          initialInstalledV2.contains(key) &&
          !_installedRemotePlugins.containsKey(key)) {
        return false;
      }
      return true;
    }

    bool isCancellationError(Object error) {
      if (error is DioException && CancelToken.isCancel(error)) return true;
      if (error is StateError && error.message == 'Plugin call cancelled') {
        return true;
      }
      return false;
    }

    try {
      final applyWithCancel = onApplyUpdatesWithCancel;
      final apply = onApplyUpdates;
      for (final item in candidates) {
        final key = pluginKey(item.repoUrl, item.latest.id);
        if (_batchUpdateCancelled || !isStillAuthorized(item)) {
          skippedCount++;
          _actionStates[key] = ExtensionActionState.idle;
          notifyListeners();
          continue;
        }

        _actionStates[key] = const ExtensionActionState(
          phase: ExtensionActionPhase.downloading,
        );
        notifyListeners();

        try {
          final PluginManifest updated;
          if (applyWithCancel != null) {
            updated = await applyWithCancel(
              item,
              cancelToken: batchCancelToken,
            );
          } else if (apply != null) {
            updated = await apply(item);
          } else if (item.latest.schemaVersion == 2 && !item.isNewPlugin) {
            updated = await repositoryService.updatePlugin(
              item.latest.id,
              repoUrl: item.repoUrl,
              cancelToken: batchCancelToken,
            );
          } else {
            // V1 index updates commit via subscribeRepository (no script download
            // for uncached video entries, keeping legacy tests compatible).
            if (v1RefreshedRepos.add(item.repoUrl)) {
              await subscribeRepository(item.repoUrl);
            }
            updated = _repositories
                    .where((r) => r.repoUrl == item.repoUrl)
                    .expand((r) => r.plugins)
                    .where((p) => p.id == item.latest.id)
                    .firstOrNull ??
                item.latest;
          }

          if (!isStillAuthorized(item, resolved: updated)) {
            skippedCount++;
            _actionStates[key] = ExtensionActionState.idle;
            notifyListeners();
            continue;
          }

          // Commit in-memory state whenever a legitimate disk update already
          // succeeded, even if cancelBatchUpdate() arrived right after commit,
          // so disk and memory never tear. Remaining queued items are skipped.
          if (updated.schemaVersion == 2) {
            _installedRemotePlugins[key] = updated;
            _verifiedRemotePlugins.add(key);
          }
          appliedByKey[key] = updated;
          updatedList.add(updated);
          _availableUpdates = _availableUpdates
              .where((u) =>
                  !(u.repoUrl == item.repoUrl && u.latest.id == item.latest.id))
              .toList();
          _actionStates[key] = const ExtensionActionState(
            phase: ExtensionActionPhase.succeeded,
          );
          final repoChanged = _syncRepositoryPlugins((repo) => [
                for (final plugin in repo.plugins)
                  appliedByKey[pluginKey(repo.repoUrl, plugin.id)] ?? plugin,
              ]);
          if (repoChanged || updated.schemaVersion == 2) {
            _bumpCatalogRevision();
          }
          notifyListeners();
        } on Exception catch (error) {
          if (_batchUpdateCancelled && isCancellationError(error)) {
            skippedCount++;
            _actionStates[key] = ExtensionActionState.idle;
            notifyListeners();
            continue;
          }
          if (!isStillAuthorized(item) &&
              (isCancellationError(error) || error is PluginDisabledError)) {
            skippedCount++;
            _actionStates[key] = ExtensionActionState.idle;
            notifyListeners();
            continue;
          }
          final msg = error is PluginHubException
              ? error.message
              : formatPluginError(error);
          failed[key] = msg;
          _actionStates[key] = ExtensionActionState(
            phase: ExtensionActionPhase.failed,
            errorMessage: msg,
          );
          if (error is ObsoletePluginUpdateError) {
            _availableUpdates = _availableUpdates
                .where((u) => !(u.repoUrl == item.repoUrl &&
                    u.latest.id == item.latest.id))
                .toList();
          }
          notifyListeners();
        } on StateError catch (error) {
          if (_batchUpdateCancelled && isCancellationError(error)) {
            skippedCount++;
            _actionStates[key] = ExtensionActionState.idle;
            notifyListeners();
            continue;
          }
          if (!isStillAuthorized(item) &&
              (isCancellationError(error) || error is PluginDisabledError)) {
            skippedCount++;
            _actionStates[key] = ExtensionActionState.idle;
            notifyListeners();
            continue;
          }
          final msg = formatPluginError(error);
          failed[key] = msg;
          _actionStates[key] = ExtensionActionState(
            phase: ExtensionActionPhase.failed,
            errorMessage: msg,
          );
          if (error is ObsoletePluginUpdateError) {
            _availableUpdates = _availableUpdates
                .where((u) => !(u.repoUrl == item.repoUrl &&
                    u.latest.id == item.latest.id))
                .toList();
          }
          notifyListeners();
        }
      }

      if (appliedByKey.isNotEmpty) {
        final hasMatchingRepo = _repositories.any((repo) => repo.plugins.any(
            (plugin) =>
                appliedByKey.containsKey(pluginKey(repo.repoUrl, plugin.id))));
        if (hasMatchingRepo && v1RefreshedRepos.isEmpty) {
          await _persistRepositories();
        }
      }

      return BatchUpdateResult(
        updated: List.unmodifiable(updatedList),
        failed: Map.unmodifiable(failed),
        skippedCount: skippedCount,
      );
    } finally {
      _applyingUpdates = false;
      _batchUpdateCancelled = false;
      _batchUpdateCancelToken = null;
      notifyListeners();
    }
  }

  /// Applies pending updates discovered by [checkForUpdates] only after explicit
  /// user confirmation.
  Future<int> applyAvailableUpdates() async {
    final result = await updateAllAvailable();
    if (result.hasFailures) {
      throw PluginHubException([
        for (final p in result.updated) '已更新 ${p.id} 至 v${p.version}',
        for (final entry in result.failed.entries)
          '更新失败 ${entry.key.split('::').last}：${entry.value}',
      ].join('\n'));
    }
    return result.updated.length;
  }

  (int, int) get _searchRevision => (_catalogRevision, visibilityRevision);

  /// Searches across all enabled plugins (or a specific [onlyPlugin] if enabled)
  /// without letting a failing source abort healthy ones.
  Future<AggregatedSearchResult> searchEnabled(
    String keyword, {
    PluginManifest? onlyPlugin,
  }) async {
    final trimmed = keyword.trim();
    final revision = _searchRevision;
    final targets = enabledVideoPlugins
        .where((plugin) =>
            onlyPlugin == null ||
            (plugin.repoUrl == onlyPlugin.repoUrl && plugin.id == onlyPlugin.id))
        .toList();

    if (targets.isEmpty) {
      return const AggregatedSearchResult(searchedSourceCount: 0);
    }

    final hits = <PluginSearchHit>[];
    final failures = <PluginHubSearchFailure>[];

    for (final plugin in targets) {
      if (revision != _searchRevision) break;
      try {
        final items = await _searchSinglePlugin(plugin, trimmed);
        for (final item in items) {
          hits.add(PluginSearchHit(plugin: plugin, item: item));
        }
      } catch (e) {
        failures.add(
          PluginHubSearchFailure(
            plugin: plugin,
            message: formatPluginError(e),
          ),
        );
      }
    }

    if (revision != _searchRevision) {
      return const AggregatedSearchResult(searchedSourceCount: 0);
    }
    return AggregatedSearchResult(
      hits: hits,
      failures: failures,
      searchedSourceCount: targets.length,
    );
  }

  /// Searches only the selected plugin.
  Future<List<PluginSearchHit>> search(
    String keyword, {
    PluginManifest? plugin,
  }) async {
    if (plugin == null || !isPluginEnabled(plugin)) return const [];
    final revision = _searchRevision;
    final trimmed = keyword.trim();
    try {
      final items = await _searchSinglePlugin(plugin, trimmed);
      if (revision != _searchRevision) return const [];
      return items
          .map((item) => PluginSearchHit(plugin: plugin, item: item))
          .toList();
    } catch (e) {
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
  }

  void _markInstalled(PluginManifest plugin) {
    if (!isPluginInstalled(plugin)) {
      _verifiedRemotePlugins.add(pluginKey(plugin.repoUrl, plugin.id));
      notifyListeners();
    }
  }

  Future<List<MediaSearchItem>> _searchSinglePlugin(
    PluginManifest target,
    String keyword,
  ) async {
    if (onSearchPlugin != null) {
      final items = await onSearchPlugin!(target, keyword);
      _markInstalled(target);
      return items;
    }

    final revision = _searchRevision;
    if (isLocalPlugin(target) &&
        onImportLocalPlugin == null &&
        !(_repositoryService != null && target.isGuoapp)) {
      final record = _localPlugins
          .where((item) => item.manifest.id == target.id)
          .firstOrNull;
      if (record == null) {
        throw const PluginHubException('未找到该本地扩展脚本');
      }
      final runtime = JsPluginRuntime();
      try {
        final loaded = await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
          registration: record.manifest.isGuoapp ? record.manifest : null,
        );
        if (loaded.id != target.id) {
          throw const PluginHubException('本地脚本声明标识与已安装记录不一致，已拒绝执行');
        }
        if (revision != _searchRevision || !isPluginEnabled(loaded)) {
          return const [];
        }
        return await runtime.search(keyword);
      } finally {
        runtime.dispose();
      }
    }

    final runtime = await repositoryService.ensureInstalled(
      repoUrl: target.repoUrl,
      pluginId: target.id,
    );
    try {
      if (revision != _searchRevision || !isPluginEnabled(runtime.manifest!)) {
        return const [];
      }
      final items = await runtime.search(keyword);
      _markInstalled(target);
      return items;
    } finally {
      runtime.dispose();
    }
  }

  /// Loads media detail (description, play lines, episodes) for a search hit.
  Future<MediaDetail> getDetail(PluginManifest plugin, String mediaId) async {
    if (onGetDetail != null) {
      try {
        final detail = await onGetDetail!(plugin, mediaId);
        _markInstalled(plugin);
        return detail;
      } catch (e) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      }
    }

    if (isLocalPlugin(plugin) &&
        !(_repositoryService != null && plugin.isGuoapp)) {
      final record = _localPlugins
          .where((item) => item.manifest.id == plugin.id)
          .firstOrNull;
      if (record == null) {
        throw const PluginHubException('未找到该本地扩展脚本');
      }
      final runtime = JsPluginRuntime();
      try {
        final loaded = await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
          registration: record.manifest.isGuoapp ? record.manifest : null,
        );
        if (loaded.id != plugin.id) {
          throw const PluginHubException('本地脚本声明标识与已安装记录不一致，已拒绝执行');
        }
        return await runtime.getDetail(mediaId);
      } catch (e) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      } finally {
        runtime.dispose();
      }
    }

    try {
      final runtime = await repositoryService.ensureInstalled(
        repoUrl: plugin.repoUrl,
        pluginId: plugin.id,
      );
      try {
        final detail = await runtime.getDetail(mediaId);
        _markInstalled(plugin);
        return detail;
      } finally {
        runtime.dispose();
      }
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  /// Stream resolver wired directly into `LocalPlayerController.resolveStream`.
  /// Supports locally imported JS scripts and
  /// subscribed QuickJS plugins, updating [resolveState] so `WatchPage` can
  /// display alignment & retry UI.
  Future<PlayStreamSource> resolveStream(SharedMediaDescriptor descriptor) async {
    final effectiveRepo = descriptor.repoUrl.isEmpty
        ? _legacyVideoRepo(descriptor.pluginId) ?? ''
        : descriptor.repoUrl;

    final record = effectiveRepo == localPluginRepoUrl
        ? _localPlugins
            .where((item) => item.manifest.id == descriptor.pluginId)
            .firstOrNull
        : null;
    if (record != null) {
      if (_repositoryService != null) {
        await _readEnablement(record.manifest, notify: true);
      }
      if (!isPluginEnabled(record.manifest)) {
        throw PluginDisabledError(descriptor.pluginId);
      }
    }

    // Locally imported standalone JS script
    if (effectiveRepo == localPluginRepoUrl &&
        onResolveStream == null &&
        !(_repositoryService != null && record?.manifest.isGuoapp == true)) {
      if (record == null || !_localPlugins.contains(record)) {
        final msg = '本地扩展「${descriptor.pluginId}」已被移除，请重新导入';
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.error,
          descriptor: descriptor,
          message: msg,
        );
        throw StateError(msg);
      }
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: descriptor,
        message: '正在本地解析播放地址…',
      );
      final runtime = JsPluginRuntime();
      try {
        final loaded = await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
          registration: record.manifest.isGuoapp ? record.manifest : null,
        );
        if (loaded.id != descriptor.pluginId) {
          throw const PluginHubException('本地脚本声明标识与已安装记录不一致，已拒绝执行');
        }
        final source = await runtime.getPlayUrl(
          descriptor.epId,
          mediaId: descriptor.mediaId,
        );
        resolveState.value = MediaResolveState.idle;
        return source;
      } catch (e) {
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.error,
          descriptor: descriptor,
          message: formatPluginError(e),
        );
        rethrow;
      } finally {
        runtime.dispose();
      }
    }

    if (effectiveRepo.isEmpty) {
      final msg = '插件「${descriptor.pluginId}」尚未订阅仓库源，请先在插件中心订阅 HTTPS 仓库';
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.error,
        descriptor: descriptor,
        message: msg,
      );
      throw StateError(msg);
    }

    final key = pluginKey(effectiveRepo, descriptor.pluginId);
    final needsAlign = effectiveRepo != localPluginRepoUrl &&
        !_verifiedRemotePlugins.contains(key);

    resolveState.value = MediaResolveState(
      phase: MediaResolvePhase.verifyingPlugin,
      descriptor: descriptor,
      message: '正在校验插件源 ${descriptor.pluginId}…',
      isMissingPluginAlignment: needsAlign,
    );

    try {
      if (needsAlign) {
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.installingPlugin,
          descriptor: descriptor,
          message: '检测到本地缺少插件，正在从已订阅仓库自动拉取安装…',
          isMissingPluginAlignment: true,
        );
      }

      final targetDescriptor = descriptor.repoUrl.isEmpty
          ? SharedMediaDescriptor(
              pluginId: descriptor.pluginId,
              repoUrl: effectiveRepo,
              mediaId: descriptor.mediaId,
              lineIndex: descriptor.lineIndex,
              epId: descriptor.epId,
              title: descriptor.title,
              episodeTitle: descriptor.episodeTitle,
              startPositionMs: descriptor.startPositionMs,
            )
          : descriptor;

      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: targetDescriptor,
        message: '正在本地解析播放地址…',
        isMissingPluginAlignment: needsAlign,
      );

      final resolve = onResolveStream ?? repositoryService.resolve;
      final source = await resolve(targetDescriptor);
      if (needsAlign) {
        _verifiedRemotePlugins.add(key);
      }
      resolveState.value = MediaResolveState.idle;
      notifyListeners();
      return source;
    } catch (e) {
      final friendly = formatPluginError(e);
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.error,
        descriptor: descriptor,
        message: friendly,
        isMissingPluginAlignment: needsAlign,
      );
      rethrow;
    }
  }

  void clearResolveState() {
    if (resolveState.value.phase != MediaResolvePhase.idle) {
      resolveState.value = MediaResolveState.idle;
    }
  }

  // A disabled first match must not fall through to a same-ID source.
  @override
  ({String repoUrl, bool enabled})? legacyVideoSource(String pluginId) {
    final repo = _legacyVideoRepo(pluginId);
    if (repo == null) return null;
    return (
      repoUrl: repo,
      enabled: !_disabledPlugins.contains(pluginKey(repo, pluginId)),
    );
  }

  String? _legacyVideoRepo(String pluginId) {
    if (_localPlugins.any((p) => p.manifest.id == pluginId)) {
      return localPluginRepoUrl;
    }
    for (final repo in _repositories) {
      if (repo.plugins.any((p) => p.id == pluginId)) {
        return repo.repoUrl;
      }
    }
    return null;
  }

  /// Extracts the statically declared `manifest.id` string literal from a JS
  /// plugin script (supporting `globalThis.manifest = { id: '...' }` and
  /// `const/let/var manifest = { "id": "..." }`, ignoring comments).
  static String? extractDeclaredManifestId(String code) =>
      _manifestString(code, 'id');

  static String? extractDeclaredManifestVersion(String code) =>
      _manifestString(code, 'version');

  static String? _manifestString(String code, String field) {
    final stripped = _stripJsComments(code);
    final match = RegExp(
      r'(?:globalThis\.|(?:var|let|const)\s+)?manifest\s*=\s*\{',
    ).firstMatch(stripped);
    if (match == null) return null;

    final startBrace = match.end - 1;
    final endBrace = _findMatchingBrace(stripped, startBrace);
    if (endBrace == -1) return null;

    final objectBody = stripped.substring(startBrace + 1, endBrace);
    final value = RegExp(
      r'(?:^|[,{\s])'
      '''(?:$field|'$field'|"$field")'''
      r'''\s*:\s*(?:'([^'\\\r\n]+)'|"([^"\\\r\n]+)")''',
    ).firstMatch(objectBody);
    if (value == null) return null;
    final raw = value.group(1) ?? value.group(2);
    return raw?.trim();
  }

  static String _stripJsComments(String code) {
    final buf = StringBuffer();
    String? quote;
    var inLineComment = false;
    var inBlockComment = false;

    for (int i = 0; i < code.length; i++) {
      final ch = code[i];
      final next = i + 1 < code.length ? code[i + 1] : '';

      if (inLineComment) {
        if (ch == '\n') {
          inLineComment = false;
          buf.write('\n');
        }
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          i++;
        }
        continue;
      }
      if (quote != null) {
        buf.write(ch);
        if (ch == r'\' && i + 1 < code.length) {
          buf.write(code[++i]);
          continue;
        }
        if (ch == quote) quote = null;
        continue;
      }

      if (ch == '/' && next == '/') {
        inLineComment = true;
        i++;
        continue;
      }
      if (ch == '/' && next == '*') {
        inBlockComment = true;
        i++;
        continue;
      }
      if (ch == "'" || ch == '"' || ch == '`') {
        quote = ch;
        buf.write(ch);
        continue;
      }
      buf.write(ch);
    }
    return buf.toString();
  }

  static int _findMatchingBrace(String code, int openIndex) {
    var depth = 0;
    String? quote;
    for (int i = openIndex; i < code.length; i++) {
      final ch = code[i];
      if (quote != null) {
        if (ch == r'\') {
          i++;
          continue;
        }
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"' || ch == '`') {
        quote = ch;
        continue;
      }
      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  static bool _hasBalancedBrackets(String code) {
    final stack = <String>[];
    String? quote;
    var inLineComment = false;
    var inBlockComment = false;

    for (int i = 0; i < code.length; i++) {
      final ch = code[i];
      final next = i + 1 < code.length ? code[i + 1] : '';

      if (inLineComment) {
        if (ch == '\n') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          i++;
        }
        continue;
      }
      if (quote != null) {
        if (ch == r'\') {
          i++;
          continue;
        }
        if (ch == quote) quote = null;
        continue;
      }

      if (ch == '/' && next == '/') {
        inLineComment = true;
        i++;
        continue;
      }
      if (ch == '/' && next == '*') {
        inBlockComment = true;
        i++;
        continue;
      }
      if (ch == "'" || ch == '"' || ch == '`') {
        quote = ch;
        continue;
      }

      if (ch == '(' || ch == '{' || ch == '[') {
        stack.add(ch);
      } else if (ch == ')' || ch == '}' || ch == ']') {
        if (stack.isEmpty) return false;
        final open = stack.removeLast();
        final matches = (open == '(' && ch == ')') ||
            (open == '{' && ch == '}') ||
            (open == '[' && ch == ']');
        if (!matches) return false;
      }
    }

    return quote == null && !inBlockComment && stack.isEmpty;
  }

  static bool declaresComic(String code) =>
      _manifestString(code, 'mediaType') == 'comic' ||
      _manifestString(code, 'type') == 'comic';

  static bool _hasRequiredExports(String code) {
    bool declares(String fn) {
      return RegExp(
        '(?:function\\s+$fn\\b|(?:globalThis\\.|var\\s+|let\\s+|const\\s+)?$fn\\s*=)',
      ).hasMatch(code);
    }

    return declares('search') &&
        declares('getDetail') &&
        (declaresComic(code)
            ? declares('getChapterPages')
            : (declares('getPlayUrl') || declares('getStream')));
  }

  static PluginFailure? classifyPluginFailure(Object error) {
    if (error is PluginHubException) return error.failure;
    if (error is PluginCallError) return error.failure;
    if (error is PluginImageFailure) return error.failure;
    if (error is PluginStructuredError) {
      return switch (error.code) {
        PluginFailureCode.challengeRequired => PluginFailure.challengeRequired,
        PluginFailureCode.loginRequired => PluginFailure.loginRequired,
        PluginFailureCode.lockedChapter => PluginFailure.lockedChapter,
        PluginFailureCode.rateLimited => PluginFailure.rateLimited,
        PluginFailureCode.emptyCatalog => PluginFailure.emptyCatalog,
        PluginFailureCode.networkError => PluginFailure.networkError,
        PluginFailureCode.parseError => PluginFailure.parseError,
      };
    }
    if (error is TimeoutException) return PluginFailure.timeout;
    if (error is DioException) return PluginFailure.httpError(error);
    return null;
  }

  static String formatPluginError(Object error) {
    if (error is PluginCallError) return error.failure.message;
    if (error is PluginImageFailure) return error.failure.message;
    if (error is PluginStructuredError) {
      return classifyPluginFailure(error)!.message;
    }
    if (error is PluginResultError) return error.message;
    if (error is TimeoutException) return PluginFailure.timeout.message;
    if (error is PluginHubException) return error.message;
    if (error is FormatException) {
      final msg = error.message;
      if (msg.contains('SHA-256')) {
        return '扩展脚本完整性校验失败（SHA-256 不匹配），已阻止安装以保护安全';
      }
      if (msg.contains('Reserved extension type')) {
        return '该扩展类型暂未开放（当前仅支持影视与漫画扩展）';
      }
      if (msg.contains('HTTPS')) {
        return '仅支持 HTTPS 插件仓库地址（安全校验未通过）';
      }
      if (msg.contains('Invalid script URL')) {
        return '插件脚本地址必须与仓库同源且使用 HTTPS';
      }
      if (msg.contains('Duplicate plugin ID')) {
        return '仓库索引中存在重复的插件 ID，已拒绝导入';
      }
      if (msg.contains('manifest differs')) {
        return '插件脚本声明与仓库索引不一致，已中止安装';
      }
      final lower = msg.toLowerCase();
      if (lower.contains('zip-slip') ||
          lower.contains('zip-bomb') ||
          lower.contains('crc') ||
          lower.contains('zip')) {
        return '模块压缩包格式无效或未通过安全校验';
      }
      if (lower.contains('ssrf') ||
          lower.contains('blocked') ||
          lower.contains('public ip') ||
          lower.contains('loopback')) {
        return '目标地址未通过安全策略校验，已拦截访问';
      }
      if (lower.contains('exceeds') || lower.contains('size limit')) {
        return '模块文件超过安全大小上限，已拒绝导入';
      }
      return '仓库索引或插件格式校验失败：$msg';
    }
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code != null) {
        return '请求插件仓库失败（HTTP $code），请检查地址是否可访问';
      }
      return '网络请求失败，请检查网络连接或仓库地址是否正确';
    }
    if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Repository not subscribed')) {
        return '该插件所属仓库尚未订阅，请先在插件中心订阅仓库源';
      }
      if (msg.contains('Plugin not installed')) {
        return '该扩展尚未安装，请先在扩展商店中安装';
      }
      if (msg.contains('Plugin not in subscribed index')) {
        return '已订阅仓库中不包含该插件，请刷新仓库索引后重试';
      }
      return msg;
    }
    return '插件操作失败：$error';
  }

  @override
  void dispose() {
    _disposed = true;
    _batchUpdateCancelled = true;
    final batchToken = _batchUpdateCancelToken;
    if (batchToken != null && !batchToken.isCancelled) {
      batchToken.cancel('disposed');
    }
    _batchUpdateCancelToken = null;
    final subTokens = _activeSubCancelTokens.toList();
    _activeSubCancelTokens.clear();
    for (final token in subTokens) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _sourcePreferences.removeListener(_onSourcePreferencesChanged);
    if (_ownsSourcePreferences) {
      _sourcePreferences.dispose();
    }
    _repositoryService?.removeListener(_onRepositoryServiceChanged);
    _roomInstalls?.cancel();
    _enablementChanges?.cancel();
    if (_ownsRepositoryService) {
      _repositoryService?.dispose();
    }
    resolveState.dispose();
    super.dispose();
  }
}
