import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/js_plugin_runtime.dart';
import '../../core/plugin/plugin_models.dart';
import '../../core/plugin/plugin_repository_service.dart';
import '../../core/protocol/ws_models.dart';
import '../home/widgets/solo_hero_section.dart';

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
    final manifestMap = rawManifest is Map
        ? Map<String, dynamic>.from(rawManifest)
        : <String, dynamic>{};
    return LocalPluginRecord(
      manifest: PluginManifest.fromJson(
        manifestMap,
        repoUrl: PluginHubController.localPluginRepoUrl,
      ),
      code: json['code'] as String? ?? '',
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

/// Failure captured from a single source during multi-source search.
@immutable
class PluginSearchFailure {
  final PluginManifest plugin;
  final String message;

  const PluginSearchFailure({
    required this.plugin,
    required this.message,
  });
}

/// Aggregated multi-source search result supporting graceful partial failure.
@immutable
class AggregatedSearchResult {
  final List<PluginSearchHit> hits;
  final List<PluginSearchFailure> failures;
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

/// User-facing validation or network error raised by plugin hub operations.
class PluginHubException implements Exception {
  final String message;

  const PluginHubException(this.message);

  @override
  String toString() => message;
}

/// Optional bridge callbacks reserved for future `wave4-plugins-core` wiring
/// without coupling the UI layer to unmerged core APIs.
typedef PluginToggleBridge = Future<void> Function(
  PluginManifest plugin,
  bool enabled,
);
typedef PluginUpdateCheckBridge = Future<PluginUpdateCheckResult> Function(
  List<SubscribedRepoRecord> repositories,
);
typedef PluginUpdateApplyBridge = Future<void> Function(
  List<PluginUpdateItem> updates,
);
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

/// Feature-layer coordinator bridging `PluginRepositoryService`, built-in
/// offline demo catalog, UI search/detail panels, local script imports,
/// enable/disable toggles, update checks, and `LocalPlayerController`.
class PluginHubController extends ChangeNotifier {
  static const String _reposStorageKey = 'cadence_subscribed_plugin_repos_v1';
  static const String _disabledPluginsStorageKey =
      'cadence_disabled_plugins_v1';
  static const String _localPluginsStorageKey = 'cadence_local_plugins_v1';

  /// Internal namespace for user-imported standalone JS scripts.
  static const String localPluginRepoUrl = 'local://imported';

  static const PluginManifest builtInDemoManifest = PluginManifest(
    id: 'mock_vod_demo',
    name: '公开测试流演示源',
    version: '1.1.0',
    type: 'video',
    repoUrl: '',
  );

  PluginRepositoryService? _repositoryService;
  bool _ownsRepositoryService = false;
  final ValueNotifier<MediaResolveState> resolveState =
      ValueNotifier<MediaResolveState>(MediaResolveState.idle);

  // Reserved optional core-layer bridges for seamless Wave 4 integration.
  final PluginToggleBridge? onPluginToggle;
  final PluginUpdateCheckBridge? onCheckUpdates;
  final PluginUpdateApplyBridge? onApplyUpdates;
  final LocalPluginImportBridge? onImportLocalPlugin;
  final LocalPluginRemoveBridge? onRemoveLocalPlugin;
  final PluginSearchBridge? onSearchPlugin;
  final PluginDetailBridge? onGetDetail;
  final PluginResolveBridge? onResolveStream;

  List<SubscribedRepoRecord> _repositories = const [];
  List<LocalPluginRecord> _localPlugins = const [];
  final Set<String> _disabledPlugins = <String>{};
  final Set<String> _verifiedRemotePlugins = <String>{};
  List<PluginUpdateItem> _availableUpdates = const [];
  final Map<String, SubscribedRepoRecord> _pendingRepoUpdates =
      <String, SubscribedRepoRecord>{};
  bool _checkingUpdates = false;
  bool _applyingUpdates = false;
  bool _loaded = false;

  PluginHubController({
    PluginRepositoryService? repositoryService,
    this.onPluginToggle,
    this.onCheckUpdates,
    this.onApplyUpdates,
    this.onImportLocalPlugin,
    this.onRemoveLocalPlugin,
    this.onSearchPlugin,
    this.onGetDetail,
    this.onResolveStream,
  }) : _repositoryService = repositoryService;

  PluginRepositoryService get repositoryService {
    final existing = _repositoryService;
    if (existing != null) return existing;
    final created = PluginRepositoryService();
    _repositoryService = created;
    _ownsRepositoryService = true;
    return created;
  }

  List<SubscribedRepoRecord> get repositories =>
      List.unmodifiable(_repositories);

  List<LocalPluginRecord> get localPlugins => List.unmodifiable(_localPlugins);

  List<PluginUpdateItem> get availableUpdates =>
      List.unmodifiable(_availableUpdates);

  bool get hasAvailableUpdates => _availableUpdates.isNotEmpty;

  bool get isCheckingUpdates => _checkingUpdates;

  bool get isApplyingUpdates => _applyingUpdates;

  bool get isLoaded => _loaded;

  /// All available video plugins: built-in demo, locally imported, then repos.
  List<PluginManifest> get allPlugins => [
        builtInDemoManifest,
        for (final local in _localPlugins) local.manifest,
        for (final repo in _repositories) ...repo.plugins,
      ];

  /// Only plugins currently enabled via the Material 3 Switch toggle.
  List<PluginManifest> get enabledPlugins =>
      allPlugins.where(isPluginEnabled).toList();

  static bool isBuiltInPlugin(PluginManifest manifest) =>
      manifest.repoUrl.isEmpty && manifest.id == builtInDemoManifest.id;

  static bool isLocalPlugin(PluginManifest manifest) =>
      manifest.repoUrl == localPluginRepoUrl;

  static String pluginKey(String repoUrl, String pluginId) =>
      '$repoUrl::$pluginId';

  bool isPluginEnabled(PluginManifest manifest) =>
      !_disabledPlugins.contains(pluginKey(manifest.repoUrl, manifest.id));

  bool isPluginInstalled(PluginManifest manifest) {
    if (isBuiltInPlugin(manifest) || isLocalPlugin(manifest)) {
      return true;
    }
    return _verifiedRemotePlugins
        .contains(pluginKey(manifest.repoUrl, manifest.id));
  }

  Future<void> loadSavedRepositories() async {
    final prefs = await SharedPreferences.getInstance();

    final rawRepos = prefs.getString(_reposStorageKey);
    if (rawRepos == null || rawRepos.isEmpty) {
      _repositories = const [];
    } else {
      try {
        final decoded = jsonDecode(rawRepos);
        if (decoded is List) {
          _repositories = decoded
              .whereType<Map>()
              .map(
                (e) => SubscribedRepoRecord.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .where((r) => r.repoUrl.isNotEmpty)
              .toList();
        }
      } on FormatException {
        _repositories = const [];
      } on TypeError {
        _repositories = const [];
      }
    }

    final rawLocal = prefs.getString(_localPluginsStorageKey);
    if (rawLocal == null || rawLocal.isEmpty) {
      _localPlugins = const [];
    } else {
      try {
        final decoded = jsonDecode(rawLocal);
        if (decoded is List) {
          _localPlugins = decoded
              .whereType<Map>()
              .map(
                (e) => LocalPluginRecord.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .where((r) => r.manifest.id.isNotEmpty && r.code.isNotEmpty)
              .toList();
        }
      } on FormatException {
        _localPlugins = const [];
      } on TypeError {
        _localPlugins = const [];
      }
    }

    _disabledPlugins.clear();
    final rawDisabled = prefs.getStringList(_disabledPluginsStorageKey);
    if (rawDisabled != null) {
      _disabledPlugins.addAll(rawDisabled);
    }

    _loaded = true;
    notifyListeners();
  }

  Future<void> _persistRepositories() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _reposStorageKey,
      jsonEncode(_repositories.map((r) => r.toJson()).toList()),
    );
  }

  Future<void> _persistDisabledPlugins() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _disabledPluginsStorageKey,
      _disabledPlugins.toList()..sort(),
    );
  }

  Future<void> _persistLocalPlugins() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _localPluginsStorageKey,
      jsonEncode(_localPlugins.map((r) => r.toJson()).toList()),
    );
  }

  /// Toggles an installed plugin on/off, persists state, and forwards to the
  /// optional core bridge when connected.
  Future<void> setPluginEnabled(PluginManifest manifest, bool enabled) async {
    final key = pluginKey(manifest.repoUrl, manifest.id);
    final changed = enabled
        ? _disabledPlugins.remove(key)
        : _disabledPlugins.add(key);
    if (!changed) return;
    notifyListeners();
    await _persistDisabledPlugins();
    if (onPluginToggle != null) {
      await onPluginToggle!(manifest, enabled);
    }
  }

  /// Validates local JS plugin metadata and basic script syntax/exports before
  /// import. Returns [LocalPluginDraftValidation.valid] when ready.
  LocalPluginDraftValidation validateLocalPluginDraft({
    required String name,
    required String id,
    required String code,
  }) {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      return LocalPluginDraftValidation.invalid('请输入片源名称');
    }
    final trimmedId = id.trim();
    if (trimmedId.isEmpty) {
      return LocalPluginDraftValidation.invalid('请输入片源标识');
    }
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{1,47}$').hasMatch(trimmedId)) {
      return LocalPluginDraftValidation.invalid(
        '片源标识需为 2–48 位字母、数字、下划线或连字符',
      );
    }
    if (trimmedId == builtInDemoManifest.id ||
        _localPlugins.any((item) => item.manifest.id == trimmedId)) {
      return LocalPluginDraftValidation.invalid('已存在相同标识的片源，请更换标识');
    }

    final trimmedCode = code.trim();
    if (trimmedCode.isEmpty) {
      return LocalPluginDraftValidation.invalid('请粘贴插件脚本代码');
    }
    if (!_hasBalancedBrackets(trimmedCode)) {
      return LocalPluginDraftValidation.invalid('脚本语法校验未通过：括号未正确闭合');
    }
    if (!_hasRequiredVideoExports(trimmedCode)) {
      return LocalPluginDraftValidation.invalid(
        '脚本缺少必需的检索或解析函数（search / getDetail / getPlayUrl）',
      );
    }
    return LocalPluginDraftValidation.valid;
  }

  /// Imports a local standalone JS plugin after front-end validation,
  /// optionally delegating registration to [onImportLocalPlugin].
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
              type: 'video',
              repoUrl: localPluginRepoUrl,
            );
      final normalizedManifest = manifest.repoUrl == localPluginRepoUrl
          ? manifest
          : PluginManifest(
              id: manifest.id,
              name: manifest.name,
              version: manifest.version,
              type: manifest.type,
              repoUrl: localPluginRepoUrl,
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
      _disabledPlugins.remove(
        pluginKey(normalizedManifest.repoUrl, normalizedManifest.id),
      );
      await _persistLocalPlugins();
      await _persistDisabledPlugins();
      notifyListeners();
      return normalizedManifest;
    } catch (e) {
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
  }

  Future<void> removeLocalPlugin(String pluginId) async {
    final target = _localPlugins
        .where((item) => item.manifest.id == pluginId)
        .firstOrNull;
    if (target == null) return;
    _localPlugins =
        _localPlugins.where((item) => item.manifest.id != pluginId).toList();
    _disabledPlugins.remove(
      pluginKey(target.manifest.repoUrl, target.manifest.id),
    );
    await _persistLocalPlugins();
    await _persistDisabledPlugins();
    if (onRemoveLocalPlugin != null) {
      await onRemoveLocalPlugin!(target.manifest);
    }
    notifyListeners();
  }

  /// Validates and subscribes an HTTPS repository `index.json` via
  /// `PluginRepositoryService.subscribe`.
  Future<List<PluginManifest>> subscribeRepository(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const PluginHubException('请输入 HTTPS 插件仓库 index.json 地址');
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) {
      throw const PluginHubException('仓库地址格式无效，请输入完整的 HTTPS 链接');
    }
    if (parsed.scheme != 'https') {
      throw const PluginHubException('仅支持 HTTPS 插件仓库地址（安全校验未通过）');
    }
    if (parsed.hasFragment || parsed.userInfo.isNotEmpty) {
      throw const PluginHubException('仓库地址不得包含凭证或 # 片段');
    }

    try {
      final manifests = await repositoryService.subscribe(trimmed);
      final normalizedUrl = parsed.toString();
      final record = SubscribedRepoRecord(
        repoUrl: normalizedUrl,
        plugins: manifests,
        subscribedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _repositories = [
        record,
        ..._repositories.where((r) => r.repoUrl != normalizedUrl),
      ];
      _pendingRepoUpdates.remove(normalizedUrl);
      _availableUpdates = _availableUpdates
          .where((item) => item.repoUrl != normalizedUrl)
          .toList();
      await _persistRepositories();
      notifyListeners();
      return manifests;
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  Future<void> removeRepository(String repoUrl) async {
    _repositories = _repositories.where((r) => r.repoUrl != repoUrl).toList();
    _verifiedRemotePlugins.removeWhere((k) => k.startsWith('$repoUrl::'));
    _disabledPlugins.removeWhere((k) => k.startsWith('$repoUrl::'));
    _pendingRepoUpdates.remove(repoUrl);
    _availableUpdates =
        _availableUpdates.where((item) => item.repoUrl != repoUrl).toList();
    await _persistRepositories();
    await _persistDisabledPlugins();
    notifyListeners();
  }

  /// Checks all subscribed repositories for version updates or newly added
  /// plugins, delegating to [onCheckUpdates] when wired to core.
  Future<PluginUpdateCheckResult> checkForUpdates() async {
    if (_checkingUpdates) {
      return PluginUpdateCheckResult(updates: _availableUpdates);
    }
    _checkingUpdates = true;
    notifyListeners();
    try {
      if (onCheckUpdates != null) {
        final result = await onCheckUpdates!(_repositories);
        _availableUpdates = List.unmodifiable(result.updates);
        notifyListeners();
        return result;
      }

      if (_repositories.isEmpty) {
        _availableUpdates = const [];
        _pendingRepoUpdates.clear();
        notifyListeners();
        return const PluginUpdateCheckResult();
      }

      final foundUpdates = <PluginUpdateItem>[];
      final failedRepos = <String>[];
      final pending = <String, SubscribedRepoRecord>{};

      for (final repo in _repositories) {
        try {
          final latestManifests =
              await repositoryService.subscribe(repo.repoUrl);
          final currentById = {
            for (final p in repo.plugins) p.id: p,
          };
          var repoChanged = false;
          for (final latest in latestManifests) {
            final current = currentById[latest.id];
            if (current == null || current.version != latest.version) {
              repoChanged = true;
              foundUpdates.add(
                PluginUpdateItem(
                  repoUrl: repo.repoUrl,
                  current: current,
                  latest: latest,
                ),
              );
            }
          }
          if (repoChanged) {
            pending[repo.repoUrl] = SubscribedRepoRecord(
              repoUrl: repo.repoUrl,
              plugins: latestManifests,
              subscribedAtMs: DateTime.now().millisecondsSinceEpoch,
            );
          }
        } catch (_) {
          failedRepos.add(repo.repoUrl);
        }
      }

      _pendingRepoUpdates
        ..clear()
        ..addAll(pending);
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

  /// Applies pending updates discovered by [checkForUpdates].
  Future<int> applyAvailableUpdates() async {
    if (_availableUpdates.isEmpty || _applyingUpdates) return 0;
    _applyingUpdates = true;
    notifyListeners();
    try {
      final appliedCount = _availableUpdates.length;
      if (onApplyUpdates != null) {
        await onApplyUpdates!(_availableUpdates);
      }

      if (_pendingRepoUpdates.isNotEmpty) {
        _repositories = _repositories.map((repo) {
          return _pendingRepoUpdates[repo.repoUrl] ?? repo;
        }).toList();
        await _persistRepositories();
      } else if (onApplyUpdates != null) {
        // Apply version bumps reflected in availableUpdates when core bridge
        // handled the network update.
        final byRepo = <String, Map<String, PluginManifest>>{};
        for (final item in _availableUpdates) {
          byRepo.putIfAbsent(item.repoUrl, () => {})[item.latest.id] =
              item.latest;
        }
        _repositories = _repositories.map((repo) {
          final repoPatch = byRepo[repo.repoUrl];
          if (repoPatch == null) return repo;
          final updated = <PluginManifest>[
            for (final p in repo.plugins) repoPatch[p.id] ?? p,
            for (final entry in repoPatch.entries)
              if (!repo.plugins.any((p) => p.id == entry.key)) entry.value,
          ];
          return SubscribedRepoRecord(
            repoUrl: repo.repoUrl,
            plugins: updated,
            subscribedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
        }).toList();
        await _persistRepositories();
      }

      _pendingRepoUpdates.clear();
      _availableUpdates = const [];
      notifyListeners();
      return appliedCount;
    } finally {
      _applyingUpdates = false;
      notifyListeners();
    }
  }

  /// Searches across all enabled plugins (or a specific [onlyPlugin] if enabled)
  /// without letting a failing source abort healthy ones.
  Future<AggregatedSearchResult> searchEnabled(
    String keyword, {
    PluginManifest? onlyPlugin,
  }) async {
    final trimmed = keyword.trim();
    final List<PluginManifest> targets;
    if (onlyPlugin != null) {
      targets = isPluginEnabled(onlyPlugin) ? [onlyPlugin] : const [];
    } else {
      targets = enabledPlugins;
    }

    if (targets.isEmpty) {
      return const AggregatedSearchResult(searchedSourceCount: 0);
    }

    final hits = <PluginSearchHit>[];
    final failures = <PluginSearchFailure>[];

    for (final plugin in targets) {
      try {
        final items = await _searchSinglePlugin(plugin, trimmed);
        for (final item in items) {
          hits.add(PluginSearchHit(plugin: plugin, item: item));
        }
      } catch (e) {
        failures.add(
          PluginSearchFailure(
            plugin: plugin,
            message: formatPluginError(e),
          ),
        );
      }
    }

    return AggregatedSearchResult(
      hits: hits,
      failures: failures,
      searchedSourceCount: targets.length,
    );
  }

  /// Searches across the selected plugin (or built-in demo when null).
  Future<List<PluginSearchHit>> search(
    String keyword, {
    PluginManifest? plugin,
  }) async {
    final target = plugin ?? builtInDemoManifest;
    if (!isPluginEnabled(target)) return const [];
    final trimmed = keyword.trim();
    try {
      final items = await _searchSinglePlugin(target, trimmed);
      return items
          .map((item) => PluginSearchHit(plugin: target, item: item))
          .toList();
    } catch (e) {
      if (e is PluginHubException) rethrow;
      throw PluginHubException(formatPluginError(e));
    }
  }

  Future<List<MediaSearchItem>> _searchSinglePlugin(
    PluginManifest target,
    String keyword,
  ) async {
    if (onSearchPlugin != null) {
      return onSearchPlugin!(target, keyword);
    }

    if (isBuiltInPlugin(target)) {
      return LocalCatalogItem.searchBuiltIn(keyword);
    }

    if (isLocalPlugin(target)) {
      final record = _localPlugins
          .where((item) => item.manifest.id == target.id)
          .firstOrNull;
      if (record == null) {
        throw const PluginHubException('未找到该本地片源脚本');
      }
      final runtime = JsPluginRuntime();
      try {
        await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
        );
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
      _verifiedRemotePlugins.add(pluginKey(target.repoUrl, target.id));
      final items = await runtime.search(keyword);
      notifyListeners();
      return items;
    } finally {
      runtime.dispose();
    }
  }

  /// Loads media detail (description, play lines, episodes) for a search hit.
  Future<MediaDetail> getDetail(PluginManifest plugin, String mediaId) async {
    if (onGetDetail != null) {
      try {
        return await onGetDetail!(plugin, mediaId);
      } catch (e) {
        if (e is PluginHubException) rethrow;
        throw PluginHubException(formatPluginError(e));
      }
    }

    if (isBuiltInPlugin(plugin)) {
      final detail = LocalCatalogItem.detailForBuiltIn(mediaId);
      if (detail == null) {
        throw const PluginHubException('未在内置演示源中找到该剧目');
      }
      return detail;
    }

    if (isLocalPlugin(plugin)) {
      final record = _localPlugins
          .where((item) => item.manifest.id == plugin.id)
          .firstOrNull;
      if (record == null) {
        throw const PluginHubException('未找到该本地片源脚本');
      }
      final runtime = JsPluginRuntime();
      try {
        await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
        );
        return await runtime.getDetail(mediaId);
      } catch (e) {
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
        _verifiedRemotePlugins.add(pluginKey(plugin.repoUrl, plugin.id));
        final detail = await runtime.getDetail(mediaId);
        notifyListeners();
        return detail;
      } finally {
        runtime.dispose();
      }
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  /// Stream resolver wired directly into `LocalPlayerController.resolveStream`.
  /// Supports built-in offline demo catalog, locally imported JS scripts, and
  /// subscribed QuickJS plugins, updating [resolveState] so `WatchPage` can
  /// display alignment & retry UI.
  Future<PlayStreamSource> resolveStream(SharedMediaDescriptor descriptor) async {
    if (onResolveStream != null) {
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: descriptor,
        message: '正在本地解析播放地址…',
      );
      try {
        final source = await onResolveStream!(descriptor);
        resolveState.value = MediaResolveState.idle;
        return source;
      } catch (e) {
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.error,
          descriptor: descriptor,
          message: formatPluginError(e),
        );
        rethrow;
      }
    }

    final effectiveRepo = _resolveRepoUrlFor(descriptor);

    // Built-in offline demo source (zero server / zero subscription required)
    if (effectiveRepo.isEmpty && descriptor.pluginId == builtInDemoManifest.id) {
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: descriptor,
        message: '正在解析内置演示源片源…',
      );
      final source = LocalCatalogItem.resolveBuiltInStream(descriptor.epId);
      if (source == null) {
        const msg = '内置演示源中未找到对应剧集，请重新选集或重试';
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.error,
          descriptor: descriptor,
          message: msg,
        );
        throw StateError(msg);
      }
      resolveState.value = MediaResolveState.idle;
      return source;
    }

    // Locally imported standalone JS script
    if (effectiveRepo == localPluginRepoUrl) {
      final record = _localPlugins
          .where((item) => item.manifest.id == descriptor.pluginId)
          .firstOrNull;
      if (record == null) {
        final msg = '本地片源「${descriptor.pluginId}」已被移除，请重新导入';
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
        await runtime.loadPluginScript(
          record.code,
          repoUrl: localPluginRepoUrl,
        );
        final source = await runtime.getPlayUrl(descriptor.epId);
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
    final needsAlign = !_verifiedRemotePlugins.contains(key);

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

      final source = await repositoryService.resolve(targetDescriptor);
      _verifiedRemotePlugins.add(key);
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

  String _resolveRepoUrlFor(SharedMediaDescriptor descriptor) {
    if (descriptor.repoUrl.trim().isNotEmpty) {
      return descriptor.repoUrl.trim();
    }
    if (descriptor.pluginId == builtInDemoManifest.id) return '';
    if (_localPlugins.any((p) => p.manifest.id == descriptor.pluginId)) {
      return localPluginRepoUrl;
    }
    for (final repo in _repositories) {
      if (repo.plugins.any((p) => p.id == descriptor.pluginId)) {
        return repo.repoUrl;
      }
    }
    return '';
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

  static bool _hasRequiredVideoExports(String code) {
    bool declares(String fn) {
      return RegExp(
        '(?:function\\s+$fn\\b|(?:globalThis\\.|var\\s+|let\\s+|const\\s+)?$fn\\s*=)',
      ).hasMatch(code);
    }

    return declares('search') &&
        declares('getDetail') &&
        declares('getPlayUrl');
  }

  static String formatPluginError(Object error) {
    if (error is PluginHubException) return error.message;
    if (error is FormatException) {
      final msg = error.message;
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
      if (msg.contains('Plugin not in subscribed index')) {
        return '已订阅仓库中不包含该插件，请刷新仓库索引后重试';
      }
      return msg;
    }
    return '插件操作失败：$error';
  }

  @override
  void dispose() {
    if (_ownsRepositoryService) {
      _repositoryService?.dispose();
    }
    resolveState.dispose();
    super.dispose();
  }
}
