import 'dart:async';

import '../../../core/plugin/default_extension_repos.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../plugin_hub_controller.dart';
import 'extension_meta_badges.dart';
import 'extension_store_widgets.dart';

/// Sealed flat-list entries rendered by a single virtualized `SliverList.builder`
/// so 1,243+ extensions scroll at 60fps without nested scrollables or per-frame
/// sorting.
@immutable
sealed class ExtensionsFlatEntry {
  const ExtensionsFlatEntry();
}

@immutable
class ExtensionsUpdatesHeaderEntry extends ExtensionsFlatEntry {
  final int count;

  const ExtensionsUpdatesHeaderEntry({required this.count});
}

@immutable
class ExtensionsUpdateItemEntry extends ExtensionsFlatEntry {
  final PluginUpdateItem update;

  const ExtensionsUpdateItemEntry({required this.update});
}

@immutable
class ExtensionsInstalledHeaderEntry extends ExtensionsFlatEntry {
  final int count;

  const ExtensionsInstalledHeaderEntry({required this.count});
}

@immutable
class ExtensionsInstalledItemEntry extends ExtensionsFlatEntry {
  final PluginManifest plugin;

  const ExtensionsInstalledItemEntry({required this.plugin});
}

@immutable
class ExtensionsLangHeaderEntry extends ExtensionsFlatEntry {
  final String normalizedLang;
  final String displayLabel;
  final int count;

  const ExtensionsLangHeaderEntry({
    required this.normalizedLang,
    required this.displayLabel,
    required this.count,
  });
}

@immutable
class ExtensionsAvailableItemEntry extends ExtensionsFlatEntry {
  final PluginManifest plugin;

  const ExtensionsAvailableItemEntry({required this.plugin});
}

@immutable
class ExtensionsOtherLangMatchesEntry extends ExtensionsFlatEntry {
  final int matchCount;

  const ExtensionsOtherLangMatchesEntry({required this.matchCount});
}

@immutable
class ExtensionsEmptyReposCtaEntry extends ExtensionsFlatEntry {
  const ExtensionsEmptyReposCtaEntry();
}

@immutable
class ExtensionsNoMatchEntry extends ExtensionsFlatEntry {
  const ExtensionsNoMatchEntry();
}

/// Immutable snapshot of partitioned & sorted extensions for O(1) rendering.
@immutable
class ExtensionsCatalogSnapshot {
  final List<ExtensionsFlatEntry> entries;
  final int matchedCount;
  final int totalVisibleCount;
  final int otherLangMatchCount;
  final int updatesCount;
  final int installedCount;
  final int availableCount;

  const ExtensionsCatalogSnapshot({
    required this.entries,
    required this.matchedCount,
    required this.totalVisibleCount,
    required this.otherLangMatchCount,
    required this.updatesCount,
    required this.installedCount,
    required this.availableCount,
  });
}

@immutable
class _ExtensionsCacheKey {
  final int catalogRevision;
  final int visibilityRevision;
  final bool showNsfw;
  final ExtensionNsfwFilter nsfwFilter;
  final String updatesSignature;
  final String langSignature;
  final ExtensionMediaFilter mediaFilter;
  final String? repoFilter;
  final String debouncedQuery;

  const _ExtensionsCacheKey({
    required this.catalogRevision,
    required this.visibilityRevision,
    required this.showNsfw,
    required this.nsfwFilter,
    required this.updatesSignature,
    required this.langSignature,
    required this.mediaFilter,
    required this.repoFilter,
    required this.debouncedQuery,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ExtensionsCacheKey &&
          other.catalogRevision == catalogRevision &&
          other.visibilityRevision == visibilityRevision &&
          other.showNsfw == showNsfw &&
          other.nsfwFilter == nsfwFilter &&
          other.updatesSignature == updatesSignature &&
          other.langSignature == langSignature &&
          other.mediaFilter == mediaFilter &&
          other.repoFilter == repoFilter &&
          other.debouncedQuery == debouncedQuery;

  @override
  int get hashCode => Object.hash(
        catalogRevision,
        visibilityRevision,
        showNsfw,
        nsfwFilter,
        updatesSignature,
        langSignature,
        mediaFilter,
        repoFilter,
        debouncedQuery,
      );
}

/// Caches the O(N log N) bucketing & sorting of 1,243+ extensions across
/// unrelated widget rebuilds (hover, selection, per-item progress updates).
class ExtensionsCatalogCache {
  _ExtensionsCacheKey? _lastKey;
  ExtensionsCatalogSnapshot? _lastSnapshot;
  int _rebuildCount = 0;

  /// Number of times the full bucketing/sorting pipeline executed.
  int get rebuildCount => _rebuildCount;

  ExtensionsCatalogSnapshot resolve({
    required PluginHubController pluginHub,
    required ExtensionMediaFilter mediaFilter,
    ExtensionNsfwFilter nsfwFilter = ExtensionNsfwFilter.all,
    required String? repoFilter,
    required String debouncedQuery,
  }) {
    final prefs = pluginHub.sourcePreferences;
    final updates = pluginHub.availableUpdates;
    final updatesSig = updates
        .map((u) => '${u.repoUrl}::${u.latest.id}@${u.latest.version}')
        .join('|');
    final langSig = prefs.isAllLanguagesEnabled
        ? ExtensionLanguageCatalog.allLanguagesSentinel
        : (prefs.enabledLanguageKeys.toList()
              ..sort(ExtensionLanguageCatalog.compareLangs))
            .join(',');
    final normalizedQuery = debouncedQuery.trim().toLowerCase();

    final key = _ExtensionsCacheKey(
      catalogRevision: pluginHub.catalogRevision,
      visibilityRevision: pluginHub.visibilityRevision,
      showNsfw: pluginHub.showNsfw,
      nsfwFilter: nsfwFilter,
      updatesSignature: updatesSig,
      langSignature: langSig,
      mediaFilter: mediaFilter,
      repoFilter: repoFilter,
      debouncedQuery: normalizedQuery,
    );

    if (_lastKey == key && _lastSnapshot != null) {
      return _lastSnapshot!;
    }

    _rebuildCount++;
    final snapshot = _compute(
      pluginHub: pluginHub,
      updates: updates,
      mediaFilter: mediaFilter,
      nsfwFilter: nsfwFilter,
      repoFilter: repoFilter,
      term: normalizedQuery,
    );
    _lastKey = key;
    _lastSnapshot = snapshot;
    return snapshot;
  }

  static bool _matchesTerm(PluginManifest plugin, String term) {
    if (term.isEmpty) return true;
    return plugin.name.toLowerCase().contains(term) ||
        plugin.id.toLowerCase().contains(term) ||
        plugin.description.toLowerCase().contains(term);
  }

  static int _comparePlugins(PluginManifest a, PluginManifest b) {
    final langCmp = ExtensionLanguageCatalog.compareLangs(a.lang, b.lang);
    if (langCmp != 0) return langCmp;
    final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    final idCmp = a.id.compareTo(b.id);
    if (idCmp != 0) return idCmp;
    return a.repoUrl.compareTo(b.repoUrl);
  }

  static ExtensionsCatalogSnapshot _compute({
    required PluginHubController pluginHub,
    required List<PluginUpdateItem> updates,
    required ExtensionMediaFilter mediaFilter,
    required ExtensionNsfwFilter nsfwFilter,
    required String? repoFilter,
    required String term,
  }) {
    final prefs = pluginHub.sourcePreferences;
    final enabledLangs = prefs.enabledLanguageKeys;
    final allLangsEnabled = prefs.isAllLanguagesEnabled;

    bool matchesFilters(PluginManifest plugin) =>
        (repoFilter == null || plugin.repoUrl == repoFilter) &&
        matchesExtensionMedia(plugin.type, mediaFilter) &&
        matchesExtensionNsfwFilter(
          isAdult: pluginHub.isEffectivelyAdult(plugin),
          showNsfw: pluginHub.showNsfw,
          filter: nsfwFilter,
        ) &&
        _matchesTerm(plugin, term);

    // 1. Track all unique visible extensions for an NSFW-safe denominator.
    final visibleUniverseKeys = <String>{};

    // 2. Updates section (strictly visible; deduplicated by scoped key).
    final updateKeys = <String>{};
    final matchedUpdates = <PluginUpdateItem>[];
    for (final item in updates) {
      final latest = item.latest;
      if (!pluginHub.isVisible(latest)) continue;
      if (item.current != null && !pluginHub.isVisible(item.current!)) continue;
      final scopedKey = PluginHubController.pluginKey(item.repoUrl, latest.id);
      if (!updateKeys.add(scopedKey)) continue;
      visibleUniverseKeys.add(scopedKey);
      if (!matchesFilters(latest)) continue;
      matchedUpdates.add(item);
    }
    matchedUpdates.sort((a, b) => _comparePlugins(a.latest, b.latest));

    // 3. Installed section (excluding extensions already listed in Updates).
    final installedKeys = <String>{};
    final matchedInstalled = <PluginManifest>[];
    for (final plugin in pluginHub.installedPlugins) {
      if (!pluginHub.isVisible(plugin)) continue;
      final scopedKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
      visibleUniverseKeys.add(scopedKey);
      installedKeys.add(scopedKey);
      if (updateKeys.contains(scopedKey)) continue;
      if (!matchesFilters(plugin)) continue;
      matchedInstalled.add(plugin);
    }
    matchedInstalled.sort((a, b) {
      final enabledCmp = (pluginHub.isPluginEnabled(a) ? 0 : 1)
          .compareTo(pluginHub.isPluginEnabled(b) ? 0 : 1);
      if (enabledCmp != 0) return enabledCmp;
      return _comparePlugins(a, b);
    });

    // 4. Available catalog section (uninstalled v2 catalog items, grouped by lang).
    final availableByLang = <String, List<PluginManifest>>{};
    var otherLangMatchCount = 0;
    var availableTotal = 0;
    final seenCatalogKeys = <String>{};

    for (final plugin in pluginHub.catalogPlugins) {
      final pinned = pluginHub.installedManifestFor(plugin);
      if (!pluginHub.isVisible(plugin)) continue;
      if (pinned != null && !pluginHub.isVisible(pinned)) continue;

      final scopedKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
      if (!seenCatalogKeys.add(scopedKey)) continue;
      visibleUniverseKeys.add(scopedKey);

      final isInstalled =
          plugin.schemaVersion != 2 || installedKeys.contains(scopedKey);
      if (isInstalled || updateKeys.contains(scopedKey)) continue;

      if (!matchesFilters(plugin)) continue;

      final matchesLang = allLangsEnabled ||
          ExtensionLanguageCatalog.matchesSelection(plugin.lang, enabledLangs);
      if (!matchesLang) {
        if (term.isNotEmpty) {
          otherLangMatchCount++;
        }
        continue;
      }

      final normalizedLang = ExtensionLanguageCatalog.normalizeTag(plugin.lang);
      availableByLang
          .putIfAbsent(normalizedLang, () => <PluginManifest>[])
          .add(plugin);
      availableTotal++;
    }

    final sortedLangTags = availableByLang.keys.toList()
      ..sort(ExtensionLanguageCatalog.compareLangs);
    for (final tag in sortedLangTags) {
      availableByLang[tag]!.sort((a, b) {
        final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (nameCmp != 0) return nameCmp;
        return a.id.compareTo(b.id);
      });
    }

    // 5. Flatten into one virtualized list.
    final entries = <ExtensionsFlatEntry>[];

    if (matchedUpdates.isNotEmpty) {
      entries.add(ExtensionsUpdatesHeaderEntry(count: matchedUpdates.length));
      for (final item in matchedUpdates) {
        entries.add(ExtensionsUpdateItemEntry(update: item));
      }
    }

    if (matchedInstalled.isNotEmpty) {
      entries.add(
        ExtensionsInstalledHeaderEntry(count: matchedInstalled.length),
      );
      for (final plugin in matchedInstalled) {
        entries.add(ExtensionsInstalledItemEntry(plugin: plugin));
      }
    }

    for (final tag in sortedLangTags) {
      final group = availableByLang[tag]!;
      entries.add(
        ExtensionsLangHeaderEntry(
          normalizedLang: tag,
          displayLabel: ExtensionLanguageCatalog.displayName(tag),
          count: group.length,
        ),
      );
      for (final plugin in group) {
        entries.add(ExtensionsAvailableItemEntry(plugin: plugin));
      }
    }

    if (otherLangMatchCount > 0 && !allLangsEnabled) {
      entries.add(
        ExtensionsOtherLangMatchesEntry(matchCount: otherLangMatchCount),
      );
    }

    final matchedCount =
        matchedUpdates.length + matchedInstalled.length + availableTotal;

    if (matchedCount == 0 && otherLangMatchCount == 0) {
      if (pluginHub.repositories.isEmpty && term.isEmpty) {
        entries.add(const ExtensionsEmptyReposCtaEntry());
      } else {
        entries.add(const ExtensionsNoMatchEntry());
      }
    } else if (pluginHub.repositories.isEmpty &&
        term.isEmpty &&
        repoFilter == null) {
      entries.add(const ExtensionsEmptyReposCtaEntry());
    }

    return ExtensionsCatalogSnapshot(
      entries: List.unmodifiable(entries),
      matchedCount: matchedCount,
      totalVisibleCount: visibleUniverseKeys.length,
      otherLangMatchCount: otherLangMatchCount,
      updatesCount: matchedUpdates.length,
      installedCount: matchedInstalled.length,
      availableCount: availableTotal,
    );
  }
}

/// High-performance Mihon-grade Extensions management view capable of smooth
/// 60fps virtualized scrolling over 1,243+ Spec v2 extensions:
/// - Sticky debounced (200ms) local filter + media/language/repo/NSFW bar
/// - Single flat `SliverList.builder` with O(1) cached bucketing
/// - Partitions: Pending Updates (with Update All & rollback) -> Installed ->
///   Available grouped by language (Chinese prioritized)
/// - Strict NSFW isolation (never leaks hidden adult counts) and zero script
///   downloads on repository subscribe/refresh
class ExtensionsTabView extends StatefulWidget {
  final PluginHubController pluginHub;
  final double sidePad;
  final TextEditingController filterController;
  final FocusNode filterFocusNode;
  final ValueChanged<PluginManifest> onSelectExtension;
  final ValueChanged<PluginManifest> onBrowseExtension;
  final VoidCallback onOpenLanguageFilter;
  final VoidCallback onOpenRepos;
  final VoidCallback onOpenAddSubscription;
  final String? selectedDetailKey;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;

  const ExtensionsTabView({
    super.key,
    required this.pluginHub,
    required this.sidePad,
    required this.filterController,
    required this.filterFocusNode,
    required this.onSelectExtension,
    required this.onBrowseExtension,
    required this.onOpenLanguageFilter,
    required this.onOpenRepos,
    required this.onOpenAddSubscription,
    this.selectedDetailKey,
    this.onStatusFeedback,
  });

  @override
  State<ExtensionsTabView> createState() => _ExtensionsTabViewState();
}

class _ExtensionsTabViewState extends State<ExtensionsTabView> {
  static const Duration _filterDebounce = Duration(milliseconds: 200);

  ExtensionsCatalogCache _cache = ExtensionsCatalogCache();
  Timer? _debounceTimer;
  late String _lastRawQuery;
  late String _debouncedQuery;
  ExtensionMediaFilter _mediaFilter = ExtensionMediaFilter.all;
  ExtensionNsfwFilter _nsfwFilter = ExtensionNsfwFilter.all;
  String? _selectedRepoUrl;
  bool _dismissedSeedFailureBanner = false;
  DefaultRepoSeedState _lastSeedState = DefaultRepoSeedState.idle;

  @override
  void initState() {
    super.initState();
    _lastRawQuery = widget.filterController.text;
    _debouncedQuery = widget.filterController.text;
    _lastSeedState = widget.pluginHub.defaultRepoSeedState;
    widget.pluginHub.addListener(_onHubChanged);
    widget.filterController.addListener(_onFilterControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ExtensionsTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      _cache = ExtensionsCatalogCache();
      _nsfwFilter = ExtensionNsfwFilter.all;
      _dismissedSeedFailureBanner = false;
      _lastSeedState = widget.pluginHub.defaultRepoSeedState;
      widget.pluginHub.addListener(_onHubChanged);
    }
    if (oldWidget.filterController != widget.filterController) {
      oldWidget.filterController.removeListener(_onFilterControllerChanged);
      _lastRawQuery = widget.filterController.text;
      _debouncedQuery = widget.filterController.text;
      widget.filterController.addListener(_onFilterControllerChanged);
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    widget.pluginHub.removeListener(_onHubChanged);
    widget.filterController.removeListener(_onFilterControllerChanged);
    super.dispose();
  }

  void _onHubChanged() {
    if (!mounted) return;
    if (!widget.pluginHub.showNsfw) _nsfwFilter = ExtensionNsfwFilter.all;
    if (_selectedRepoUrl != null &&
        !widget.pluginHub.repositories
            .any((r) => r.repoUrl == _selectedRepoUrl)) {
      _selectedRepoUrl = null;
    }
    final nextSeedState = widget.pluginHub.defaultRepoSeedState;
    if (nextSeedState != _lastSeedState) {
      if (nextSeedState.isSeeding || nextSeedState.isFailed) {
        _dismissedSeedFailureBanner = false;
      }
      _lastSeedState = nextSeedState;
    }
    setState(() {});
  }

  Future<void> _retryOfficialSeeding() async {
    if (widget.pluginHub.defaultRepoSeedState.isSeeding ||
        widget.pluginHub.hasCorruptedReposStorage) {
      return;
    }
    final report = await widget.pluginHub.retryDefaultRepoSeeding();
    if (!mounted) return;
    if (!report.hasFailures && widget.pluginHub.isOfficialRepoSubscribed) {
      final meta = widget.pluginHub
          .metadataForRepo(DefaultExtensionRepos.fullCatalogUrl);
      _emitFeedback('已加载「${meta.displayName}」（${meta.pluginCount} 个可见扩展）');
    }
  }

  void _onFilterControllerChanged() {
    final next = widget.filterController.text;
    if (next == _lastRawQuery) return;
    _lastRawQuery = next;
    _debounceTimer?.cancel();

    if (next.trim().isEmpty) {
      if (_debouncedQuery != '') {
        setState(() => _debouncedQuery = '');
      } else {
        // Still repaint to hide clear button promptly.
        setState(() {});
      }
      return;
    }

    // Repaint only the clear-button icon without invalidating the 1,243 cache.
    setState(() {});
    _debounceTimer = Timer(_filterDebounce, () {
      if (!mounted) return;
      setState(() => _debouncedQuery = next);
    });
  }

  void _emitFeedback(String message, {bool isError = false}) {
    widget.onStatusFeedback?.call(message: message, isError: isError);
  }

  Future<void> _installPlugin(PluginManifest plugin) async {
    try {
      final installed = await widget.pluginHub.installPlugin(plugin);
      if (!mounted) return;
      if (widget.pluginHub.isVisible(installed)) {
        _emitFeedback('已安装扩展「${installed.name}」');
      }
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _emitFeedback(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _updateSinglePlugin(PluginManifest plugin) async {
    try {
      final updated = await widget.pluginHub.updatePlugin(plugin);
      if (!mounted) return;
      if (widget.pluginHub.isVisible(updated)) {
        _emitFeedback('已更新「${updated.name}」至 v${updated.version}');
      }
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _emitFeedback(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _runUpdateAll() async {
    if (widget.pluginHub.isApplyingUpdates) {
      widget.pluginHub.cancelBatchUpdate();
      _emitFeedback('正在取消剩余更新…');
      return;
    }
    try {
      final result = await widget.pluginHub.updateAllAvailable();
      if (!mounted) return;
      if (result.hasFailures && result.updated.isNotEmpty) {
        _emitFeedback(
          '已更新 ${result.updated.length} 个扩展，${result.failed.length} 个失败（已保留旧版本）',
          isError: true,
        );
      } else if (result.hasFailures) {
        _emitFeedback(
          '${result.failed.length} 个扩展更新失败（已保留旧版本）',
          isError: true,
        );
      } else if (result.updated.isNotEmpty) {
        _emitFeedback('已更新全部 ${result.updated.length} 个扩展');
      } else if (result.skippedCount > 0) {
        _emitFeedback('已取消或跳过 ${result.skippedCount} 个扩展更新');
      }
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _emitFeedback(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _togglePlugin(PluginManifest plugin, bool enabled) async {
    try {
      await widget.pluginHub.setPluginEnabled(plugin, enabled);
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _emitFeedback(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _confirmUninstallPlugin(PluginManifest plugin) async {
    final isLocal = PluginHubController.isLocalPlugin(plugin);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(isLocal ? '移除本地扩展' : '卸载扩展'),
        content: Text(
          isLocal
              ? '确认移除本地扩展「${plugin.name}」？移除后将立即撤销该扩展授权。'
              : '确认卸载「${plugin.name}」？卸载后将立即移除本地脚本缓存并撤销该扩展授权。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('plugin_uninstall_confirm_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(isLocal ? '移除' : '卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.pluginHub.uninstallPlugin(plugin);
      if (mounted) {
        _emitFeedback(isLocal ? '已移除本地扩展「${plugin.name}」' : '已卸载扩展「${plugin.name}」');
      }
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _emitFeedback(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _handlePullRefresh() async {
    if (widget.pluginHub.repositories.isEmpty ||
        widget.pluginHub.hasCorruptedReposStorage) {
      return;
    }
    try {
      final result = await widget.pluginHub.checkForUpdates();
      if (!mounted) return;
      if (result.hasFailures) {
        _emitFeedback('部分订阅检查失败，请稍后重试', isError: true);
      } else if (result.hasUpdates) {
        _emitFeedback('发现 ${result.updates.length} 个可更新扩展');
      } else {
        _emitFeedback('所有扩展均为最新版本');
      }
    } on PluginHubException catch (e) {
      if (mounted) _emitFeedback(e.message, isError: true);
    }
  }

  void _resetFilters() {
    _debounceTimer?.cancel();
    widget.filterController.clear();
    _lastRawQuery = '';
    setState(() {
      _debouncedQuery = '';
      _mediaFilter = ExtensionMediaFilter.all;
      _nsfwFilter = ExtensionNsfwFilter.all;
      _selectedRepoUrl = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildScrollView(context, constraints);
      },
    );
  }

  Widget _buildScrollView(BuildContext context, BoxConstraints constraints) {
    final hub = widget.pluginHub;
    final snapshot = _cache.resolve(
      pluginHub: hub,
      mediaFilter: _mediaFilter,
      nsfwFilter: _nsfwFilter,
      repoFilter: _selectedRepoUrl,
      debouncedQuery: _debouncedQuery,
    );
    final isCompactHeight = constraints.maxHeight < 460;
    final extraBottom = cadenceExtraBottomClearance(context);
    final repos = hub.repositories;
    final seedState = hub.defaultRepoSeedState;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final countLabel = snapshot.matchedCount == snapshot.totalVisibleCount
        ? '共 ${snapshot.totalVisibleCount} 个'
        : '${snapshot.matchedCount} / ${snapshot.totalVisibleCount}';

    final scrollView = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPersistentHeader(
          pinned: !isCompactHeight,
          floating: isCompactHeight,
          delegate: _ExtensionsFilterHeaderDelegate(
            height: 98,
            child: _ExtensionsStickyFilterBar(
              sidePad: widget.sidePad,
              filterController: widget.filterController,
              filterFocusNode: widget.filterFocusNode,
              onClearFilter: () {
                _debounceTimer?.cancel();
                widget.filterController.clear();
                _lastRawQuery = '';
                setState(() => _debouncedQuery = '');
              },
              mediaFilter: _mediaFilter,
              onMediaFilterChanged: (next) =>
                  setState(() => _mediaFilter = next),
              enabledLanguageKeys: hub.sourcePreferences.enabledLanguageKeys,
              isAllLanguagesEnabled: hub.sourcePreferences.isAllLanguagesEnabled,
              onOpenLanguageFilter: widget.onOpenLanguageFilter,
              repos: repos,
              metadataForRepo: hub.metadataForRepo,
              selectedRepoUrl: _selectedRepoUrl,
              onSelectRepo: (url) => setState(
                () => _selectedRepoUrl = _selectedRepoUrl == url ? null : url,
              ),
              showNsfw: hub.showNsfw,
              nsfwFilter: _nsfwFilter,
              onNsfwFilterChanged: (next) => setState(() => _nsfwFilter = next),
              countLabel: countLabel,
            ),
          ),
        ),
        if (seedState.isSeeding)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              widget.sidePad,
              8,
              widget.sidePad,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: Container(
                key: const ValueKey('extensions_seed_loading_banner'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '正在加载官方扩展仓目录（漫画与影视源按需安装）…',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (seedState.isFailed && !_dismissedSeedFailureBanner)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              widget.sidePad,
              8,
              widget.sidePad,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: Container(
                key: const ValueKey('extensions_seed_failed_banner'),
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      size: 18,
                      color: colorScheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        seedState.errorMessage ??
                            '官方扩展仓暂时无法连接，请检查网络后点击重试',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      key: const ValueKey('extensions_seed_retry_btn'),
                      onPressed: () => unawaited(_retryOfficialSeeding()),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('立即重试'),
                    ),
                    IconButton(
                      key: const ValueKey('extensions_seed_dismiss_btn'),
                      tooltip: '关闭提示',
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () =>
                          setState(() => _dismissedSeedFailureBanner = true),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            widget.sidePad,
            6,
            widget.sidePad,
            28 + extraBottom,
          ),
          sliver: SliverList.builder(
            key: const ValueKey('extension_store_sliver_list'),
            itemCount: snapshot.entries.length,
            itemBuilder: (context, index) => _buildFlatEntry(
              context,
              snapshot.entries,
              index,
            ),
          ),
        ),
      ],
    );

    if (repos.isEmpty) {
      return scrollView;
    }
    return RefreshIndicator(
      onRefresh: _handlePullRefresh,
      child: scrollView,
    );
  }

  static bool _isSameGroupTile(ExtensionsFlatEntry a, ExtensionsFlatEntry b) =>
      (a is ExtensionsUpdateItemEntry && b is ExtensionsUpdateItemEntry) ||
      (a is ExtensionsInstalledItemEntry && b is ExtensionsInstalledItemEntry) ||
      (a is ExtensionsAvailableItemEntry && b is ExtensionsAvailableItemEntry);

  static AppleGroupedTilePosition _tilePosition(
    List<ExtensionsFlatEntry> entries,
    int index,
  ) {
    final current = entries[index];
    final hasPrev = index > 0 && _isSameGroupTile(entries[index - 1], current);
    final hasNext = index + 1 < entries.length &&
        _isSameGroupTile(entries[index + 1], current);
    if (!hasPrev && !hasNext) return AppleGroupedTilePosition.single;
    if (!hasPrev) return AppleGroupedTilePosition.first;
    if (!hasNext) return AppleGroupedTilePosition.last;
    return AppleGroupedTilePosition.middle;
  }

  Widget _buildFlatEntry(
    BuildContext context,
    List<ExtensionsFlatEntry> entries,
    int index,
  ) {
    final entry = entries[index];
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hub = widget.pluginHub;

    switch (entry) {
      case ExtensionsUpdatesHeaderEntry(:final count):
        final applying = hub.isApplyingUpdates;
        return Padding(
          key: const ValueKey('extensions_section_updates'),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '可更新',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$count',
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelSmall ?? const TextStyle())
                              .copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('extensions_update_all_btn'),
                onPressed: () => unawaited(_runUpdateAll()),
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.primary,
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                icon: applying
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.system_update_alt_rounded, size: 16),
                label: Text(applying ? '取消更新' : '全部更新'),
              ),
            ],
          ),
        );

      case ExtensionsUpdateItemEntry(:final update):
        final latest = update.latest;
        final current = update.current ?? hub.installedManifestFor(latest);
        final scopedKey =
            PluginHubController.pluginKey(latest.repoUrl, latest.id);
        final actionState = hub.actionStateFor(latest);
        return ExtensionCatalogTile(
          plugin: latest,
          showNsfw: hub.showNsfw,
          isAdultOverride: hub.isEffectivelyAdult(latest),
          installedManifest: current,
          isInstalled: true,
          isInstalling: hub.isPluginInstalling(latest),
          isUninstalling: hub.isPluginUninstalling(latest),
          isEnabled: hub.isPluginEnabled(latest),
          hasUpdate: true,
          updateFromVersion: current?.version,
          actionState: actionState,
          selected: widget.selectedDetailKey == scopedKey,
          groupedPosition: _tilePosition(entries, index),
          onTap: () => widget.onSelectExtension(current ?? latest),
          onInstall: () => unawaited(_updateSinglePlugin(latest)),
          onUpdate: () => unawaited(_updateSinglePlugin(latest)),
          onBrowse:
              current == null ? null : () => widget.onBrowseExtension(current),
        );

      case ExtensionsInstalledHeaderEntry(:final count):
        return _SectionHeaderRow(
          key: const ValueKey('extensions_section_installed'),
          title: '已安装',
          count: count,
        );

      case ExtensionsInstalledItemEntry(:final plugin):
        final isLocal = PluginHubController.isLocalPlugin(plugin);
        final canUninstall = isLocal || plugin.schemaVersion == 2;
        final scopedKey =
            PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
        final selected = widget.selectedDetailKey == scopedKey;
        final actionState = hub.actionStateFor(plugin);
        return AppleGroupedSliverTile(
          position: _tilePosition(entries, index),
          selected: selected,
          dividerIndent: 64,
          child: ExtensionInstalledTile(
            tileKey: ValueKey('store_ext_tile_${plugin.repoUrl}::${plugin.id}'),
            plugin: plugin,
            showNsfw: hub.showNsfw,
            isAdultOverride: hub.isEffectivelyAdult(plugin),
            enabled: hub.isPluginEnabled(plugin),
            isLocal: isLocal,
            canUninstall: canUninstall,
            isBusy: hub.isPluginInstalling(plugin) ||
                hub.isPluginUninstalling(plugin),
            actionState: actionState,
            selected: selected,
            onTap: () => widget.onSelectExtension(plugin),
            onToggle: (v) => unawaited(_togglePlugin(plugin, v)),
            onBrowse: () => widget.onBrowseExtension(plugin),
            onUninstall: canUninstall
                ? () => unawaited(_confirmUninstallPlugin(plugin))
                : null,
          ),
        );

      case ExtensionsLangHeaderEntry(
          :final normalizedLang,
          :final displayLabel,
          :final count
        ):
        return _SectionHeaderRow(
          key: ValueKey('extensions_section_lang_$normalizedLang'),
          title: '可安装 · $displayLabel',
          count: count,
          trailingHint: '已订阅未安装 · 安装后加入搜索',
        );

      case ExtensionsAvailableItemEntry(:final plugin):
        final scopedKey =
            PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
        final actionState = hub.actionStateFor(plugin);
        return _UninstalledCatalogTile(
          plugin: plugin,
          showNsfw: hub.showNsfw,
          isAdultOverride: hub.isEffectivelyAdult(plugin),
          isInstalling: hub.isPluginInstalling(plugin),
          isUninstalling: hub.isPluginUninstalling(plugin),
          actionState: actionState,
          selected: widget.selectedDetailKey == scopedKey,
          groupedPosition: _tilePosition(entries, index),
          onTap: () => widget.onSelectExtension(plugin),
          onInstall: () => unawaited(_installPlugin(plugin)),
        );

      case ExtensionsOtherLangMatchesEntry(:final matchCount):
        return Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 12),
          child: Container(
            key: const ValueKey('store_other_lang_matches_banner'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.translate_rounded,
                  size: 18,
                  color: colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '其他未启用语言中还有 $matchCount 个匹配扩展',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onOpenLanguageFilter,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('语言筛选'),
                ),
              ],
            ),
          ),
        );

      case ExtensionsEmptyReposCtaEntry():
        return Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8),
          child: KeyedSubtree(
            key: const ValueKey('extension_store_empty_state'),
            child: SizedBox(
              width: double.infinity,
              child: AppleEmptyState(
                icon: Icons.bookmarks_outlined,
                title: '订阅扩展仓库以探索更多影视与漫画源',
                description: '添加 HTTPS 扩展仓库后按需安装，零自动脚本下载负担',
                primaryAction: FilledButton.icon(
                  onPressed: hub.hasCorruptedReposStorage
                      ? null
                      : widget.onOpenAddSubscription,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('添加仓库'),
                ),
                secondaryAction: OutlinedButton.icon(
                  onPressed: widget.onOpenRepos,
                  icon: const Icon(Icons.bookmarks_outlined, size: 17),
                  label: const Text('扩展仓库'),
                ),
              ),
            ),
          ),
        );

      case ExtensionsNoMatchEntry():
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: KeyedSubtree(
            key: const ValueKey('extension_store_no_match'),
            child: AppleEmptyState(
              icon: Icons.search_off_rounded,
              title: '没有符合当前筛选条件的扩展',
              description: '尝试清空关键词或调整媒体、语言与仓库筛选',
              primaryAction: TextButton(
                onPressed: _resetFilters,
                child: const Text('重置筛选'),
              ),
            ),
          ),
        );
    }
  }
}

class _UninstalledCatalogTile extends StatelessWidget {
  final PluginManifest plugin;
  final bool showNsfw;
  final bool isAdultOverride;
  final bool isInstalling;
  final bool isUninstalling;
  final ExtensionActionState actionState;
  final bool selected;
  final AppleGroupedTilePosition groupedPosition;
  final VoidCallback onTap;
  final VoidCallback onInstall;

  const _UninstalledCatalogTile({
    required this.plugin,
    required this.showNsfw,
    required this.isAdultOverride,
    required this.isInstalling,
    required this.isUninstalling,
    required this.actionState,
    required this.selected,
    required this.groupedPosition,
    required this.onTap,
    required this.onInstall,
  });

  bool get _isReservedType =>
      plugin.type != 'video' && plugin.type != 'comic';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final effectiveBusy = isInstalling || isUninstalling || actionState.isBusy;
    final actionError = actionState.phase == ExtensionActionPhase.failed
        ? actionState.errorMessage
        : null;
    final scopeKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);

    Widget buildAction() {
      if (_isReservedType) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '暂未开放',
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        );
      }
      if (effectiveBusy) {
        final isQueued =
            actionState.phase == ExtensionActionPhase.queued && !isInstalling;
        return SizedBox(
          key: ValueKey('store_installing_${plugin.repoUrl}_${plugin.id}'),
          height: 36,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isQueued)
                  Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  )
                else
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (isQueued) ...[
                  const SizedBox(width: 4),
                  Text(
                    '排队中',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return FilledButton.tonal(
        key: ValueKey('store_install_btn_${plugin.repoUrl}_${plugin.id}'),
        onPressed: onInstall,
        style: FilledButton.styleFrom(
          backgroundColor: cs.primaryContainer,
          foregroundColor: cs.primary,
          shape: const StadiumBorder(),
          minimumSize: const Size(64, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          visualDensity: VisualDensity.compact,
          textStyle: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        child: const Text('安装'),
      );
    }

    return KeyedSubtree(
      key: ValueKey('store_ext_tile_$scopeKey'),
      child: AppleGroupedSliverTile(
        position: groupedPosition,
        selected: selected,
        dividerIndent: 66,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ExtensionAvatar(plugin: plugin, enabled: true, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            plugin.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          ExtensionMetaBadges.fromManifest(
                            plugin,
                            showNsfw: showNsfw,
                            isAdultOverride: isAdultOverride,
                            keyPrefix: scopeKey,
                            trailingMeta: Text(
                              'v${plugin.version}',
                              style: CadenceTypography.tabular(
                                theme.textTheme.bodySmall ?? const TextStyle(),
                              ),
                            ),
                          ),
                          if (!_isReservedType) ...[
                            const SizedBox(height: 4),
                            Text(
                              '安装后加入搜索',
                              key: ValueKey(
                                'store_uninstalled_search_hint_$scopeKey',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    buildAction(),
                  ],
                ),
                if (actionError != null && actionError.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.only(left: 52),
                    child: Text(
                      actionError,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.error,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeaderRow extends StatelessWidget {
  final String title;
  final int count;
  final String? trailingHint;

  const _SectionHeaderRow({
    super.key,
    required this.title,
    required this.count,
    this.trailingHint,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: CadenceTypography.tabular(
              (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          if (trailingHint != null) ...[
            const Spacer(),
            Flexible(
              child: Text(
                trailingHint!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ExtensionsFilterHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const _ExtensionsFilterHeaderDelegate({
    required this.height,
    required this.child,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 0,
      child: SizedBox(
        height: height,
        child: Column(
          mainAxisSize: MainAxisSize.max,
          children: [
            Expanded(child: child),
            if (overlapsContent) const AppleHairlineDivider(),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _ExtensionsFilterHeaderDelegate oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}

class _ExtensionsStickyFilterBar extends StatelessWidget {
  final double sidePad;
  final TextEditingController filterController;
  final FocusNode filterFocusNode;
  final VoidCallback onClearFilter;
  final ExtensionMediaFilter mediaFilter;
  final ValueChanged<ExtensionMediaFilter> onMediaFilterChanged;
  final Set<String> enabledLanguageKeys;
  final bool isAllLanguagesEnabled;
  final VoidCallback onOpenLanguageFilter;
  final List<SubscribedRepoRecord> repos;
  final RepoMetadata Function(String repoUrl) metadataForRepo;
  final String? selectedRepoUrl;
  final ValueChanged<String> onSelectRepo;
  final bool showNsfw;
  final ExtensionNsfwFilter nsfwFilter;
  final ValueChanged<ExtensionNsfwFilter> onNsfwFilterChanged;
  final String countLabel;

  const _ExtensionsStickyFilterBar({
    required this.sidePad,
    required this.filterController,
    required this.filterFocusNode,
    required this.onClearFilter,
    required this.mediaFilter,
    required this.onMediaFilterChanged,
    required this.enabledLanguageKeys,
    required this.isAllLanguagesEnabled,
    required this.onOpenLanguageFilter,
    required this.repos,
    required this.metadataForRepo,
    required this.selectedRepoUrl,
    required this.onSelectRepo,
    required this.showNsfw,
    required this.nsfwFilter,
    required this.onNsfwFilterChanged,
    required this.countLabel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allRepoMetas = [
      for (final repo in repos) metadataForRepo(repo.repoUrl),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(sidePad, 8, sidePad, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppleSearchField(
            fieldKey: const ValueKey('extension_store_filter_input'),
            clearButtonKey: const ValueKey('extension_store_filter_clear_btn'),
            controller: filterController,
            focusNode: filterFocusNode,
            hintText: '筛选扩展名称、标识或简介…',
            onClear: onClearFilter,
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Expanded(
                  child: ShaderMask(
                    key: const ValueKey('store_filter_chips_fade'),
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                      ],
                      stops: [0.0, 0.88, 1.0],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(right: 14),
                      child: Row(
                        children: [
                          for (final media in ExtensionMediaFilter.values) ...[
                            ChoiceChip(
                              key: ValueKey('store_media_filter_${media.name}'),
                              selected: mediaFilter == media,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              label: Text(media.label),
                              onSelected: (_) => onMediaFilterChanged(media),
                            ),
                            const SizedBox(width: 6),
                          ],
                          ExtensionLanguageSummaryChip(
                            enabledLanguageKeys: enabledLanguageKeys,
                            isAllLanguagesEnabled: isAllLanguagesEnabled,
                            onPressed: onOpenLanguageFilter,
                          ),
                          const SizedBox(width: 6),
                          for (final repo in repos) ...[
                            Builder(
                              builder: (context) {
                                final meta = metadataForRepo(repo.repoUrl);
                                final shortName =
                                    DefaultExtensionRepos.shortChipLabel(
                                  meta,
                                  allRepoMetas,
                                );
                                return ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 180),
                                  child: FilterChip(
                                    key: ValueKey(
                                      'store_repo_filter_${repo.repoUrl}',
                                    ),
                                    selected: selectedRepoUrl == repo.repoUrl,
                                    showCheckmark: false,
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    avatar: const Icon(
                                      Icons.bookmarks_outlined,
                                      size: 14,
                                    ),
                                    label: Text(
                                      '$shortName (${meta.pluginCount})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      softWrap: false,
                                      style: CadenceTypography.tabular(
                                        theme.textTheme.labelMedium ??
                                            const TextStyle(),
                                      ),
                                    ),
                                    onSelected: (_) =>
                                        onSelectRepo(repo.repoUrl),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (showNsfw)
                            for (final filter
                                in ExtensionNsfwFilter.values) ...[
                              ChoiceChip(
                                key: ValueKey(
                                    'store_nsfw_filter_${filter.name}'),
                                selected: nsfwFilter == filter,
                                showCheckmark: false,
                                padding: EdgeInsets.zero,
                                labelPadding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                label: Text(filter.label),
                                onSelected: (_) => onNsfwFilterChanged(filter),
                              ),
                              const SizedBox(width: 6),
                            ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  countLabel,
                  key: const ValueKey('store_filtered_count'),
                  style: CadenceTypography.tabular(
                    theme.textTheme.bodySmall ?? const TextStyle(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
