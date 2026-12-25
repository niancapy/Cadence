import 'dart:async';
import 'dart:math' show max, min;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/plugin/plugin_models.dart';
import '../../core/plugin/source_preferences.dart';
import 'plugin_hub_controller.dart';
import 'widgets/extension_store_widgets.dart' show ExtensionMediaFilter;

export 'widgets/extension_store_widgets.dart' show ExtensionMediaFilter;

enum GlobalSearchSourceStatus { loading, success, empty, error }

@immutable
class GlobalSearchSourceResult {
  final PluginManifest plugin;
  final GlobalSearchSourceStatus status;
  final List<MediaSearchItem> items;
  final bool hasNextPage;
  final String? errorMessage;

  const GlobalSearchSourceResult({
    required this.plugin,
    required this.status,
    this.items = const [],
    this.hasNextPage = false,
    this.errorMessage,
  });
}

/// Bounded-concurrency cross-source search controller (default max 4 in-flight
/// sources) with debounced input, per-source [CancelToken] propagation, dynamic
/// Mihon-style result ranking, per-source retry, and immediate revocation /
/// NSFW-hide cleanup.
class GlobalSearchController extends ChangeNotifier {
  static const int defaultMaxConcurrency = 4;
  static const Duration defaultDebounce = Duration(milliseconds: 250);

  final PluginHubController _pluginHub;
  final int _maxConcurrency;
  final Duration _debounceDuration;

  String _query = '';
  GlobalSearchScope _scope;
  bool _onlyShowHasResults;
  ExtensionMediaFilter _mediaFilter = ExtensionMediaFilter.all;
  String? _langFilter;

  int _searchGeneration = 0;
  int _lastCatalogRevision;
  int _lastVisibilityRevision;
  int _completedCount = 0;
  int _totalCount = 0;
  bool _disposed = false;
  Timer? _debounceTimer;

  final List<String> _order = <String>[];
  final Map<String, GlobalSearchSourceResult> _results =
      <String, GlobalSearchSourceResult>{};
  final Map<String, CancelToken> _activeTokens = <String, CancelToken>{};

  GlobalSearchController({
    required PluginHubController pluginHub,
    int maxConcurrency = defaultMaxConcurrency,
    Duration debounceDuration = defaultDebounce,
  })  : assert(maxConcurrency > 0),
        _pluginHub = pluginHub,
        _maxConcurrency = maxConcurrency,
        _debounceDuration = debounceDuration,
        _scope = pluginHub.sourcePreferences.globalSearchScope,
        _onlyShowHasResults =
            pluginHub.sourcePreferences.globalSearchOnlyHasResults,
        _lastCatalogRevision = pluginHub.catalogRevision,
        _lastVisibilityRevision = pluginHub.visibilityRevision {
    _pluginHub.addListener(_onPluginHubChanged);
  }

  String get query => _query;
  GlobalSearchScope get scope => _scope;
  bool get onlyShowHasResults => _onlyShowHasResults;
  ExtensionMediaFilter get mediaFilter => _mediaFilter;
  String? get langFilter => _langFilter;
  int get completedCount => _completedCount;
  int get totalCount => _totalCount;
  bool get isSearching =>
      _totalCount > 0 &&
      (_completedCount < _totalCount ||
          _results.values.any(
            (r) => r.status == GlobalSearchSourceStatus.loading,
          ));

  List<GlobalSearchSourceResult> get orderedResults {
    final entries = <({int index, GlobalSearchSourceResult result})>[];
    for (var i = 0; i < _order.length; i++) {
      final result = _results[_order[i]];
      if (result == null) continue;
      if (!_pluginHub.isVisible(result.plugin)) continue;
      entries.add((index: i, result: result));
    }
    entries.sort((a, b) {
      final rankCmp = _resultRank(a.result).compareTo(_resultRank(b.result));
      if (rankCmp != 0) return rankCmp;
      return a.index.compareTo(b.index);
    });
    return List.unmodifiable(entries.map((e) => e.result));
  }

  List<GlobalSearchSourceResult> get visibleResults {
    final ordered = orderedResults;
    if (!_onlyShowHasResults) return ordered;
    return List.unmodifiable(
      ordered.where(
        (r) => r.status == GlobalSearchSourceStatus.success && r.items.isNotEmpty,
      ),
    );
  }

  int _resultRank(GlobalSearchSourceResult result) {
    final pinned = _pluginHub.isPluginPinned(result.plugin);
    return switch (result.status) {
      GlobalSearchSourceStatus.success => pinned ? 0 : 1,
      GlobalSearchSourceStatus.loading => pinned ? 2 : 3,
      GlobalSearchSourceStatus.empty => 4,
      GlobalSearchSourceStatus.error => 5,
    };
  }

  void onQueryChanged(String next) {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _query = next;
    if (next.trim().isEmpty) {
      cancelAll();
      _clearResults();
      notifyListeners();
      return;
    }
    notifyListeners();
    _debounceTimer = Timer(_debounceDuration, () {
      if (_disposed) return;
      unawaited(submitSearch(next));
    });
  }

  Future<void> submitSearch(String next) async {
    if (_disposed) return;
    _debounceTimer?.cancel();
    cancelAll();
    _query = next;
    final trimmed = next.trim();
    if (trimmed.isEmpty) {
      _clearResults();
      notifyListeners();
      return;
    }

    final targets = _selectTargetSources();
    _clearResults();
    if (targets.isEmpty) {
      notifyListeners();
      return;
    }

    final generation = _searchGeneration;
    final startVisibility = _pluginHub.visibilityRevision;
    _totalCount = targets.length;
    _completedCount = 0;
    for (final plugin in targets) {
      final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
      _order.add(key);
      _results[key] = GlobalSearchSourceResult(
        plugin: plugin,
        status: GlobalSearchSourceStatus.loading,
      );
    }
    notifyListeners();

    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        if (_disposed || _searchGeneration != generation) return;
        if (cursor >= targets.length) return;
        final plugin = targets[cursor++];
        await _runSingleSource(
          plugin: plugin,
          keyword: trimmed,
          generation: generation,
          startVisibilityRevision: startVisibility,
        );
      }
    }

    final concurrency = min(_maxConcurrency, targets.length);
    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
  }

  Future<void> retrySource(PluginManifest plugin) async {
    if (_disposed) return;
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return;
    if (!_isSourceAuthorized(plugin)) return;

    final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
    _activeTokens.remove(key)?.cancel('retry');

    final existing = _results[key];
    if (existing == null) {
      _order.add(key);
      _totalCount++;
    } else if (existing.status != GlobalSearchSourceStatus.loading) {
      _completedCount = max(0, _completedCount - 1);
    }
    _results[key] = GlobalSearchSourceResult(
      plugin: plugin,
      status: GlobalSearchSourceStatus.loading,
    );
    notifyListeners();

    await _runSingleSource(
      plugin: plugin,
      keyword: trimmed,
      generation: _searchGeneration,
      startVisibilityRevision: _pluginHub.visibilityRevision,
    );
  }

  void setScope(GlobalSearchScope next) {
    if (_disposed || _scope == next) return;
    _scope = next;
    unawaited(_pluginHub.sourcePreferences.setGlobalSearchScope(next));
    if (_query.trim().isNotEmpty) {
      unawaited(submitSearch(_query));
    } else {
      notifyListeners();
    }
  }

  void setOnlyShowHasResults(bool next) {
    if (_disposed || _onlyShowHasResults == next) return;
    _onlyShowHasResults = next;
    unawaited(_pluginHub.sourcePreferences.setGlobalSearchOnlyHasResults(next));
    notifyListeners();
  }

  void setMediaFilter(ExtensionMediaFilter next) {
    if (_disposed || _mediaFilter == next) return;
    _mediaFilter = next;
    if (_query.trim().isNotEmpty) {
      unawaited(submitSearch(_query));
    } else {
      notifyListeners();
    }
  }

  void setLangFilter(String? langKey) {
    if (_disposed) return;
    final normalized = (langKey == null ||
            langKey.trim().isEmpty ||
            langKey == ExtensionLanguageCatalog.allLanguagesSentinel)
        ? null
        : ExtensionLanguageCatalog.normalizeTag(langKey);
    if (_langFilter == normalized) return;
    _langFilter = normalized;
    if (_query.trim().isNotEmpty) {
      unawaited(submitSearch(_query));
    } else {
      notifyListeners();
    }
  }

  void cancelAll() {
    _debounceTimer?.cancel();
    _searchGeneration++;
    final tokens = _activeTokens.values.toList();
    _activeTokens.clear();
    for (final token in tokens) {
      if (!token.isCancelled) {
        token.cancel('superseded');
      }
    }
  }

  bool _isSourceAuthorized(PluginManifest plugin) =>
      _pluginHub.isPluginInstalled(plugin) &&
      _pluginHub.isPluginEnabled(plugin) &&
      _pluginHub.isVisible(plugin);

  static bool _isAdult(PluginManifest plugin) =>
      plugin.nsfw || plugin.contentWarning == 'nsfw';

  List<PluginManifest> _selectTargetSources() {
    final lastUsed = _pluginHub.lastUsedVisibleSource;
    final lastUsedKey = lastUsed == null
        ? null
        : PluginHubController.pluginKey(lastUsed.repoUrl, lastUsed.id);

    final filtered = _pluginHub.enabledPlugins.where((plugin) {
      if (!_pluginHub.isVisible(plugin)) return false;
      if (_mediaFilter == ExtensionMediaFilter.video && plugin.type != 'video') {
        return false;
      }
      if (_mediaFilter == ExtensionMediaFilter.comic && plugin.type != 'comic') {
        return false;
      }
      if (_scope == GlobalSearchScope.pinnedOnly &&
          !_pluginHub.isPluginPinned(plugin)) {
        return false;
      }
      if (_langFilter != null &&
          !ExtensionLanguageCatalog.matchesSelection(
            plugin.lang,
            {_langFilter!},
          )) {
        return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final pinCmp = (_pluginHub.isPluginPinned(a) ? 0 : 1)
          .compareTo(_pluginHub.isPluginPinned(b) ? 0 : 1);
      if (pinCmp != 0) return pinCmp;

      final aKey = PluginHubController.pluginKey(a.repoUrl, a.id);
      final bKey = PluginHubController.pluginKey(b.repoUrl, b.id);
      final lastCmp =
          (aKey == lastUsedKey ? 0 : 1).compareTo(bKey == lastUsedKey ? 0 : 1);
      if (lastCmp != 0) return lastCmp;

      final langCmp = ExtensionLanguageCatalog.compareLangs(a.lang, b.lang);
      if (langCmp != 0) return langCmp;

      final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return a.id.compareTo(b.id);
    });
    return filtered;
  }

  Future<void> _runSingleSource({
    required PluginManifest plugin,
    required String keyword,
    required int generation,
    required int startVisibilityRevision,
  }) async {
    final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
    bool stillValid() {
      if (_disposed || _searchGeneration != generation) return false;
      if (!_isSourceAuthorized(plugin)) return false;
      if (_isAdult(plugin) &&
          _pluginHub.visibilityRevision != startVisibilityRevision) {
        return false;
      }
      return true;
    }

    if (!stillValid()) {
      _removeEntry(key);
      return;
    }

    final token = CancelToken();
    _activeTokens[key] = token;
    try {
      final page = await _pluginHub.searchPluginPage(
        plugin,
        keyword,
        page: 1,
        cancelToken: token,
      );
      if (token.isCancelled || !stillValid()) return;
      _completeEntry(
        key,
        GlobalSearchSourceResult(
          plugin: plugin,
          status: page.items.isEmpty
              ? GlobalSearchSourceStatus.empty
              : GlobalSearchSourceStatus.success,
          items: List.unmodifiable(page.items),
          hasNextPage: page.hasNextPage,
        ),
      );
    } catch (error) {
      if (token.isCancelled ||
          (error is DioException && CancelToken.isCancel(error)) ||
          !stillValid()) {
        return;
      }
      _completeEntry(
        key,
        GlobalSearchSourceResult(
          plugin: plugin,
          status: GlobalSearchSourceStatus.error,
          errorMessage: PluginHubController.formatPluginError(error),
        ),
      );
    } finally {
      if (_activeTokens[key] == token) {
        _activeTokens.remove(key);
      }
    }
  }

  void _completeEntry(String key, GlobalSearchSourceResult next) {
    final prev = _results[key];
    if (prev == null) return;
    _results[key] = next;
    if (prev.status == GlobalSearchSourceStatus.loading) {
      _completedCount = min(_totalCount, _completedCount + 1);
    }
    notifyListeners();
  }

  void _removeEntry(String key) {
    final removed = _results.remove(key);
    _order.remove(key);
    if (removed != null) {
      _totalCount = _results.length;
      _completedCount = _results.values
          .where((r) => r.status != GlobalSearchSourceStatus.loading)
          .length;
      notifyListeners();
    }
  }

  void _clearResults() {
    _order.clear();
    _results.clear();
    _completedCount = 0;
    _totalCount = 0;
  }

  void _onPluginHubChanged() {
    if (_disposed) return;
    final catalogChanged = _pluginHub.catalogRevision != _lastCatalogRevision;
    final visibilityChanged =
        _pluginHub.visibilityRevision != _lastVisibilityRevision;
    if (!catalogChanged && !visibilityChanged) {
      // Pin toggles or preference updates can re-rank results without cancelling.
      notifyListeners();
      return;
    }

    _lastCatalogRevision = _pluginHub.catalogRevision;
    _lastVisibilityRevision = _pluginHub.visibilityRevision;

    // Immediately abort all in-flight searches and strip revoked/hidden entries.
    cancelAll();
    final removedKeys = <String>[];
    for (final entry in _results.entries) {
      final plugin = entry.value.plugin;
      final stillAllowed = _isSourceAuthorized(plugin) &&
          (!visibilityChanged || !_isAdult(plugin));
      if (!stillAllowed ||
          entry.value.status == GlobalSearchSourceStatus.loading) {
        removedKeys.add(entry.key);
      }
    }
    for (final key in removedKeys) {
      _results.remove(key);
      _order.remove(key);
    }
    _totalCount = _results.length;
    _completedCount = _results.values
        .where((r) => r.status != GlobalSearchSourceStatus.loading)
        .length;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAll();
    _pluginHub.removeListener(_onPluginHubChanged);
    super.dispose();
  }
}
