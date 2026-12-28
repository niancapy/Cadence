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
import 'source_settings_sheet.dart';

/// Apple HIG "内容源" (Sources) daily browsing view.
///
/// Organizes installed & enabled extensions into three virtualized Inset
/// Grouped sections:
/// 1. 最近使用 (`sources_section_last_used`)
/// 2. 已置顶 (`sources_section_pinned`)
/// 3. 按语言分组 (`sources_section_lang_<lang>`, prioritizing Chinese)
///
/// All state is strictly scoped by `(repoUrl, pluginId)` and filtered through
/// [PluginHubController.isVisible] so adult sources never leak when NSFW is off.
/// No top-level `显示 18+` toggle is exposed here; adult visibility is controlled
/// exclusively from Settings → 扩展与内容安全.
class SourcesTabView extends StatelessWidget {
  final PluginHubController pluginHub;
  final double sidePad;
  final ValueChanged<PluginManifest> onBrowsePopular;
  final ValueChanged<PluginManifest> onBrowseLatest;
  final ValueChanged<PluginManifest>? onBrowseSearch;
  final ValueChanged<PluginManifest> onOpenDetails;
  final VoidCallback onOpenLanguageFilter;
  final VoidCallback onOpenExtensionsTab;
  final String? selectedDetailKey;
  final void Function({required String message, required bool isError})?
      onClearCacheFeedback;

  const SourcesTabView({
    super.key,
    required this.pluginHub,
    required this.sidePad,
    required this.onBrowsePopular,
    required this.onBrowseLatest,
    this.onBrowseSearch,
    required this.onOpenDetails,
    required this.onOpenLanguageFilter,
    required this.onOpenExtensionsTab,
    this.selectedDetailKey,
    this.onClearCacheFeedback,
  });

  @override
  Widget build(BuildContext context) {
    return _SourcesTabBody(
      pluginHub: pluginHub,
      sidePad: sidePad,
      onBrowsePopular: onBrowsePopular,
      onBrowseLatest: onBrowseLatest,
      onBrowseSearch: onBrowseSearch,
      onOpenDetails: onOpenDetails,
      onOpenLanguageFilter: onOpenLanguageFilter,
      onOpenExtensionsTab: onOpenExtensionsTab,
      selectedDetailKey: selectedDetailKey,
      onClearCacheFeedback: onClearCacheFeedback,
    );
  }
}

sealed class _SourcesListEntry {
  const _SourcesListEntry();
}

final class _SourcesSectionHeaderEntry extends _SourcesListEntry {
  final Key sectionKey;
  final String title;
  final IconData icon;
  final int count;

  const _SourcesSectionHeaderEntry({
    required this.sectionKey,
    required this.title,
    required this.icon,
    required this.count,
  });
}

final class _SourcesItemEntry extends _SourcesListEntry {
  final PluginManifest plugin;
  final bool isLastUsedSlot;
  final bool isPinned;
  final bool isSelected;
  final AppleGroupedTilePosition position;

  const _SourcesItemEntry({
    required this.plugin,
    required this.isLastUsedSlot,
    required this.isPinned,
    required this.isSelected,
    required this.position,
  });
}

final class _SourcesHiddenLangBannerEntry extends _SourcesListEntry {
  final int hiddenCount;

  const _SourcesHiddenLangBannerEntry(this.hiddenCount);
}

final class _SourcesUninstalledHintEntry extends _SourcesListEntry {
  final int uninstalledCount;

  const _SourcesUninstalledHintEntry(this.uninstalledCount);
}

enum _SourceRowMenuAction { pin, settings, details, clearCache, disable }

class _SourcesTabBody extends StatefulWidget {
  final PluginHubController pluginHub;
  final double sidePad;
  final ValueChanged<PluginManifest> onBrowsePopular;
  final ValueChanged<PluginManifest> onBrowseLatest;
  final ValueChanged<PluginManifest>? onBrowseSearch;
  final ValueChanged<PluginManifest> onOpenDetails;
  final VoidCallback onOpenLanguageFilter;
  final VoidCallback onOpenExtensionsTab;
  final String? selectedDetailKey;
  final void Function({required String message, required bool isError})?
      onClearCacheFeedback;

  const _SourcesTabBody({
    required this.pluginHub,
    required this.sidePad,
    required this.onBrowsePopular,
    required this.onBrowseLatest,
    this.onBrowseSearch,
    required this.onOpenDetails,
    required this.onOpenLanguageFilter,
    required this.onOpenExtensionsTab,
    this.selectedDetailKey,
    this.onClearCacheFeedback,
  });

  @override
  State<_SourcesTabBody> createState() => _SourcesTabBodyState();
}

class _SourcesTabBodyState extends State<_SourcesTabBody> {
  ExtensionMediaFilter _mediaFilter = ExtensionMediaFilter.all;
  ExtensionNsfwFilter _nsfwFilter = ExtensionNsfwFilter.all;

  @override
  void initState() {
    super.initState();
    widget.pluginHub.addListener(_onHubChanged);
  }

  @override
  void didUpdateWidget(covariant _SourcesTabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      widget.pluginHub.addListener(_onHubChanged);
      if (!widget.pluginHub.showNsfw &&
          _nsfwFilter != ExtensionNsfwFilter.all) {
        _nsfwFilter = ExtensionNsfwFilter.all;
      }
    }
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    super.dispose();
  }

  void _onHubChanged() {
    if (!widget.pluginHub.showNsfw &&
        _nsfwFilter != ExtensionNsfwFilter.all) {
      setState(() => _nsfwFilter = ExtensionNsfwFilter.all);
    }
  }

  bool _isAdultPlugin(PluginManifest plugin) =>
      widget.pluginHub.isEffectivelyAdult(plugin);

  void _emitFeedback(String message, {required bool isError}) {
    final callback = widget.onClearCacheFeedback;
    if (callback != null) {
      callback(message: message, isError: isError);
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleTogglePin(PluginManifest plugin) async {
    try {
      await widget.pluginHub.togglePluginPin(plugin);
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleClearCache(PluginManifest plugin) async {
    try {
      await widget.pluginHub.clearSourceCache(plugin);
      _emitFeedback('已清除「${plugin.name}」的单源缓存', isError: false);
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleDisable(PluginManifest plugin) async {
    try {
      await widget.pluginHub.setPluginEnabled(plugin, false);
      _emitFeedback('已停用「${plugin.name}」', isError: false);
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  String _repoSubtitle(PluginManifest plugin) {
    if (PluginHubController.isLocalPlugin(plugin)) return '本地扩展';
    return widget.pluginHub.metadataForRepo(plugin.repoUrl).displayName;
  }

  String _languageSummaryLabel(SourcePreferencesController prefs) {
    if (prefs.isAllLanguagesEnabled) return '全部语言';
    final keys = prefs.enabledLanguageKeys;
    if (keys.isEmpty) return '未选语言';
    if (keys.length == 1) {
      return ExtensionLanguageCatalog.displayName(keys.first);
    }
    final sorted = keys.toList()..sort(ExtensionLanguageCatalog.compareLangs);
    final first = ExtensionLanguageCatalog.displayName(sorted.first);
    return '$first等 ${keys.length} 项';
  }

  int _compareSources(PluginManifest a, PluginManifest b) {
    final langCmp = ExtensionLanguageCatalog.compareLangs(a.lang, b.lang);
    if (langCmp != 0) return langCmp;
    final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    final idCmp = a.id.compareTo(b.id);
    if (idCmp != 0) return idCmp;
    return a.repoUrl.compareTo(b.repoUrl);
  }

  static AppleGroupedTilePosition _positionFor(int index, int length) {
    if (length <= 1) return AppleGroupedTilePosition.single;
    if (index == 0) return AppleGroupedTilePosition.first;
    if (index == length - 1) return AppleGroupedTilePosition.last;
    return AppleGroupedTilePosition.middle;
  }

  List<_SourcesListEntry> _buildEntries({
    required List<PluginManifest> allEnabledVisible,
    required ExtensionNsfwFilter effectiveNsfwFilter,
    required int uninstalledVisibleCount,
  }) {
    final hub = widget.pluginHub;
    final prefs = hub.sourcePreferences;
    final enabledLangs = prefs.enabledLanguageKeys;
    final showNsfw = hub.showNsfw;

    final mediaMatched = allEnabledVisible
        .where(
          (p) =>
              matchesExtensionMedia(p.type, _mediaFilter) &&
              matchesExtensionNsfwFilter(
                isAdult: _isAdultPlugin(p),
                showNsfw: showNsfw,
                filter: effectiveNsfwFilter,
              ),
        )
        .toList();

    final entries = <_SourcesListEntry>[];

    // 1. Last Used section (strictly visibility-gated by hub.lastUsedVisibleSource).
    final lastUsed = hub.lastUsedVisibleSource;
    if (lastUsed != null &&
        matchesExtensionMedia(lastUsed.type, _mediaFilter) &&
        matchesExtensionNsfwFilter(
          isAdult: _isAdultPlugin(lastUsed),
          showNsfw: showNsfw,
          filter: effectiveNsfwFilter,
        )) {
      final lastKey = PluginHubController.pluginKey(
        lastUsed.repoUrl,
        lastUsed.id,
      );
      entries.add(
        const _SourcesSectionHeaderEntry(
          sectionKey: ValueKey('sources_section_last_used'),
          title: '最近使用',
          icon: Icons.history_rounded,
          count: 1,
        ),
      );
      entries.add(
        _SourcesItemEntry(
          plugin: lastUsed,
          isLastUsedSlot: true,
          isPinned: hub.isPluginPinned(lastUsed),
          isSelected: widget.selectedDetailKey == lastKey,
          position: AppleGroupedTilePosition.single,
        ),
      );
    }

    // 2. Pinned sources (strictly scoped by (repoUrl, pluginId)).
    final pinned = <PluginManifest>[];
    final unpinned = <PluginManifest>[];
    for (final plugin in mediaMatched) {
      if (hub.isPluginPinned(plugin)) {
        pinned.add(plugin);
      } else {
        unpinned.add(plugin);
      }
    }
    pinned.sort(_compareSources);

    if (pinned.isNotEmpty) {
      entries.add(
        _SourcesSectionHeaderEntry(
          sectionKey: const ValueKey('sources_section_pinned'),
          title: '已置顶',
          icon: Icons.push_pin_outlined,
          count: pinned.length,
        ),
      );
      for (var i = 0; i < pinned.length; i++) {
        final plugin = pinned[i];
        final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
        entries.add(
          _SourcesItemEntry(
            plugin: plugin,
            isLastUsedSlot: false,
            isPinned: true,
            isSelected: widget.selectedDetailKey == key,
            position: _positionFor(i, pinned.length),
          ),
        );
      }
    }

    // 3. Language-grouped sources (filtered by persisted enabledLanguageKeys).
    final grouped = <String, List<PluginManifest>>{};
    var hiddenByLangCount = 0;
    for (final plugin in unpinned) {
      if (!ExtensionLanguageCatalog.matchesSelection(
          plugin.lang, enabledLangs)) {
        hiddenByLangCount++;
        continue;
      }
      final langKey = ExtensionLanguageCatalog.normalizeTag(plugin.lang);
      grouped.putIfAbsent(langKey, () => <PluginManifest>[]).add(plugin);
    }

    final sortedLangKeys = grouped.keys.toList()
      ..sort(ExtensionLanguageCatalog.compareLangs);

    for (final langKey in sortedLangKeys) {
      final list = grouped[langKey]!..sort(_compareSources);
      entries.add(
        _SourcesSectionHeaderEntry(
          sectionKey: ValueKey('sources_section_lang_$langKey'),
          title: ExtensionLanguageCatalog.displayName(langKey),
          icon: Icons.translate_rounded,
          count: list.length,
        ),
      );
      for (var i = 0; i < list.length; i++) {
        final plugin = list[i];
        final key = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
        entries.add(
          _SourcesItemEntry(
            plugin: plugin,
            isLastUsedSlot: false,
            isPinned: false,
            isSelected: widget.selectedDetailKey == key,
            position: _positionFor(i, list.length),
          ),
        );
      }
    }

    if (hiddenByLangCount > 0) {
      entries.add(_SourcesHiddenLangBannerEntry(hiddenByLangCount));
    }

    if (uninstalledVisibleCount > 0) {
      entries.add(_SourcesUninstalledHintEntry(uninstalledVisibleCount));
    }

    return entries;
  }

  Future<void> _showLongPressOptions(
    BuildContext context,
    PluginManifest plugin,
    bool isPinned,
  ) async {
    final action = await showModalBottomSheet<_SourceRowMenuAction>(
      context: context,
      useSafeArea: true,
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: widget.pluginHub,
          builder: (ctx, _) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;
            final extraBottom = cadenceExtraBottomClearance(ctx);
            final hub = widget.pluginHub;
            final visible = hub.isVisible(plugin) &&
                hub.isPluginInstalled(plugin) &&
                hub.isPluginEnabled(plugin);
            if (!visible) {
              return SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + extraBottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.visibility_off_outlined,
                        size: 28,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '该内容源当前不可见',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
              );
            }
            final livePinned = hub.isPluginPinned(plugin);
            final scopeKey = PluginHubController.pluginKey(
              plugin.repoUrl,
              plugin.id,
            );
            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + extraBottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExtensionAvatar(
                            plugin: plugin,
                            enabled: true,
                            size: 38,
                          ),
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
                                  style: theme.textTheme.titleSmall,
                                ),
                                const SizedBox(height: 4),
                                ExtensionMetaBadges.fromManifest(
                                  plugin,
                                  showNsfw: hub.showNsfw,
                                  isAdultOverride:
                                      hub.isEffectivelyAdult(plugin),
                                  compact: true,
                                  keyPrefix: 'menu_$scopeKey',
                                  trailingMeta: Text(
                                    _repoSubtitle(plugin),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppleGroupedSection(
                      dividerIndent: 52,
                      children: [
                        AppleGroupedRow(
                          icon: livePinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          title: livePinned ? '取消置顶' : '置顶内容源',
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_SourceRowMenuAction.pin),
                        ),
                        AppleGroupedRow(
                          icon: Icons.tune_rounded,
                          title: '图源设置',
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_SourceRowMenuAction.settings),
                        ),
                        AppleGroupedRow(
                          icon: Icons.info_outline_rounded,
                          title: '查看扩展详情',
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_SourceRowMenuAction.details),
                        ),
                        AppleGroupedRow(
                          icon: Icons.cleaning_services_outlined,
                          title: '清除单源缓存',
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_SourceRowMenuAction.clearCache),
                        ),
                        AppleGroupedRow(
                          icon: Icons.visibility_off_outlined,
                          iconColor: colorScheme.error,
                          title: '停用此内容源',
                          titleColor: colorScheme.error,
                          onTap: () => Navigator.of(sheetCtx)
                              .pop(_SourceRowMenuAction.disable),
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
    if (action == null || !mounted) return;
    await _dispatchMenuAction(action, plugin);
  }

  Future<void> _dispatchMenuAction(
    _SourceRowMenuAction action,
    PluginManifest plugin,
  ) async {
    switch (action) {
      case _SourceRowMenuAction.pin:
        await _handleTogglePin(plugin);
      case _SourceRowMenuAction.settings:
        if (!mounted) return;
        await showSourceSettingsSheet(
          context,
          plugin: plugin,
          pluginHub: widget.pluginHub,
          onStatusFeedback: widget.onClearCacheFeedback,
        );
      case _SourceRowMenuAction.details:
        widget.onOpenDetails(plugin);
      case _SourceRowMenuAction.clearCache:
        await _handleClearCache(plugin);
      case _SourceRowMenuAction.disable:
        await _handleDisable(plugin);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildContent(context);
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.pluginHub,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final extraBottom = cadenceExtraBottomClearance(context);
        final hub = widget.pluginHub;

        final effectiveNsfwFilter =
            hub.showNsfw ? _nsfwFilter : ExtensionNsfwFilter.all;
        final allEnabledVisible = hub.enabledPlugins
            .where((p) => hub.isVisible(p) && hub.isPluginInstalled(p))
            .toList();
        final installedKeys = <String>{
          for (final p in hub.installedPlugins)
            PluginHubController.pluginKey(p.repoUrl, p.id),
        };
        final uninstalledVisibleCount = hub.catalogPlugins
            .where(
              (p) =>
                  p.schemaVersion == 2 &&
                  hub.isVisible(p) &&
                  !installedKeys.contains(
                    PluginHubController.pluginKey(p.repoUrl, p.id),
                  ),
            )
            .length;

        final entries = _buildEntries(
          allEnabledVisible: allEnabledVisible,
          effectiveNsfwFilter: effectiveNsfwFilter,
          uninstalledVisibleCount: uninstalledVisibleCount,
        );
        final hasVisibleSourceItems =
            entries.any((entry) => entry is _SourcesItemEntry);

        return CustomScrollView(
          key: const ValueKey('sources_tab_scroll'),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                widget.sidePad,
                10,
                widget.sidePad,
                8,
              ),
              sliver: SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final media in ExtensionMediaFilter.values) ...[
                        ChoiceChip(
                          key: ValueKey('sources_media_filter_${media.name}'),
                          selected: _mediaFilter == media,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          label: Text(media.label),
                          onSelected: (_) {
                            if (_mediaFilter != media) {
                              setState(() => _mediaFilter = media);
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                      ActionChip(
                        key: const ValueKey('sources_lang_filter_chip'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.translate_rounded, size: 15),
                        label: Text(
                          _languageSummaryLabel(hub.sourcePreferences),
                        ),
                        onPressed: widget.onOpenLanguageFilter,
                      ),
                      if (hub.showNsfw) ...[
                        for (final filter in ExtensionNsfwFilter.values) ...[
                          const SizedBox(width: 6),
                          ChoiceChip(
                            key: ValueKey('sources_nsfw_filter_${filter.name}'),
                            selected: effectiveNsfwFilter == filter,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            label: Text(filter.label),
                            onSelected: (_) {
                              if (_nsfwFilter != filter) {
                                setState(() => _nsfwFilter = filter);
                              }
                            },
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (allEnabledVisible.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    widget.sidePad,
                    20,
                    widget.sidePad,
                    24 + extraBottom,
                  ),
                  child: KeyedSubtree(
                    key: const ValueKey('sources_empty_no_enabled'),
                    child: Builder(
                      builder: (context) {
                        final hasNoInstalled = hub.installedPlugins
                            .where(hub.isVisible)
                            .isEmpty;
                        final officialRepo = hub.repositories
                            .where((r) =>
                                r.repoUrl ==
                                DefaultExtensionRepos.fullCatalogUrl)
                            .firstOrNull;
                        final officialComics = officialRepo == null
                            ? 0
                            : officialRepo.plugins
                                .where(
                                    (p) => hub.isVisible(p) && p.type == 'comic')
                                .length;
                        final officialVideos = officialRepo == null
                            ? 0
                            : officialRepo.plugins
                                .where(
                                    (p) => hub.isVisible(p) && p.type == 'video')
                                .length;
                        final officialReadyDescription = (hasNoInstalled &&
                                officialRepo != null &&
                                (officialComics + officialVideos) > 0)
                            ? '官方扩展仓已就绪（含 $officialComics 个漫画源、$officialVideos 个影视源），前往扩展库一键按需安装'
                            : (uninstalledVisibleCount > 0
                                ? '已订阅 $uninstalledVisibleCount 个未安装扩展（安装后加入搜索与浏览），前往「扩展库」按需安装。'
                                : '前往「扩展库」安装或启用影视与漫画扩展后，即可在此快速浏览热门与最新内容。');
                        return AppleEmptyState(
                          icon: Icons.explore_outlined,
                          title: '暂无已启用的内容源',
                          description: officialReadyDescription,
                          primaryAction: FilledButton(
                            key: const ValueKey('sources_go_extensions_btn'),
                            onPressed: widget.onOpenExtensionsTab,
                            child: const Text('前往扩展库'),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              )
            else if (!hasVisibleSourceItems)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    widget.sidePad,
                    20,
                    widget.sidePad,
                    24 + extraBottom,
                  ),
                  child: KeyedSubtree(
                    key: const ValueKey('sources_empty_filtered'),
                    child: AppleEmptyState(
                      icon: Icons.translate_rounded,
                      title: '当前筛选条件下无匹配内容源',
                      description:
                          '可调整语言筛选或切换全部媒体类型以查看更多已启用内容源。',
                      primaryAction: FilledButton(
                        onPressed: widget.onOpenLanguageFilter,
                        child: const Text('语言筛选'),
                      ),
                      secondaryAction: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          if (_mediaFilter != ExtensionMediaFilter.all)
                            OutlinedButton(
                              onPressed: () => setState(
                                () => _mediaFilter = ExtensionMediaFilter.all,
                              ),
                              child: const Text('显示全部类型'),
                            ),
                          if (effectiveNsfwFilter != ExtensionNsfwFilter.all)
                            OutlinedButton(
                              onPressed: () => setState(
                                () => _nsfwFilter = ExtensionNsfwFilter.all,
                              ),
                              child: const Text('显示全部内容'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  widget.sidePad,
                  4,
                  widget.sidePad,
                  24 + extraBottom,
                ),
                sliver: SliverList.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return switch (entry) {
                      _SourcesSectionHeaderEntry() => _SourcesSectionHeader(
                          key: entry.sectionKey,
                          title: entry.title,
                          icon: entry.icon,
                          count: entry.count,
                        ),
                      _SourcesItemEntry() => _SourceRowTile(
                          plugin: entry.plugin,
                          subtitle: _repoSubtitle(entry.plugin),
                          position: entry.position,
                          showNsfw: hub.showNsfw,
                          isAdult: hub.isEffectivelyAdult(entry.plugin),
                          isLastUsedSlot: entry.isLastUsedSlot,
                          isPinned: entry.isPinned,
                          isSelected: entry.isSelected,
                          onTapPrimary: () {
                            if (entry.plugin.supportsPopular) {
                              widget.onBrowsePopular(entry.plugin);
                            } else if (entry.plugin.supportsLatest) {
                              widget.onBrowseLatest(entry.plugin);
                            } else if (widget.onBrowseSearch != null) {
                              widget.onBrowseSearch!(entry.plugin);
                            } else {
                              widget.onOpenDetails(entry.plugin);
                            }
                          },
                          onTapLatest: entry.plugin.supportsLatest
                              ? () => widget.onBrowseLatest(entry.plugin)
                              : null,
                          onTapSearch: !entry.plugin.supportsPopular &&
                                  !entry.plugin.supportsLatest &&
                                  widget.onBrowseSearch != null
                              ? () => widget.onBrowseSearch!(entry.plugin)
                              : null,
                          onTogglePin: () =>
                              unawaited(_handleTogglePin(entry.plugin)),
                          onOpenDetails: () =>
                              widget.onOpenDetails(entry.plugin),
                          onMenuAction: (action) => unawaited(
                            _dispatchMenuAction(action, entry.plugin),
                          ),
                          onLongPress: () => unawaited(
                            _showLongPressOptions(
                              context,
                              entry.plugin,
                              entry.isPinned,
                            ),
                          ),
                        ),
                      _SourcesHiddenLangBannerEntry() => Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Container(
                            key: const ValueKey(
                              'sources_hidden_lang_banner',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.translate_rounded,
                                  size: 18,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '还有 ${entry.hiddenCount} 个其他语言的已启用内容源已隐藏',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                TextButton(
                                  onPressed: widget.onOpenLanguageFilter,
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(48, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: const Text('调整语言'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      _SourcesUninstalledHintEntry() => Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Container(
                            key: const ValueKey(
                              'sources_uninstalled_hint_banner',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: colorScheme.outlineVariant,
                                width: CadenceTokens.hairlineWidth,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.download_for_offline_outlined,
                                  size: 18,
                                  color: colorScheme.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '还有 ${entry.uninstalledCount} 个已订阅未安装扩展，安装后加入搜索',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                TextButton(
                                  onPressed: widget.onOpenExtensionsTab,
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(48, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: const Text('前往安装'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    };
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SourcesSectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final int count;

  const _SourcesSectionHeader({
    super.key,
    required this.title,
    required this.icon,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
      child: Row(
        children: [
          Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: CadenceTypography.tabular(
              (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceRowTile extends StatefulWidget {
  final PluginManifest plugin;
  final String subtitle;
  final AppleGroupedTilePosition position;
  final bool showNsfw;
  final bool isAdult;
  final bool isLastUsedSlot;
  final bool isPinned;
  final bool isSelected;
  final VoidCallback onTapPrimary;
  final VoidCallback? onTapLatest;
  final VoidCallback? onTapSearch;
  final VoidCallback onTogglePin;
  final VoidCallback onOpenDetails;
  final ValueChanged<_SourceRowMenuAction> onMenuAction;
  final VoidCallback onLongPress;

  const _SourceRowTile({
    required this.plugin,
    required this.subtitle,
    required this.position,
    required this.showNsfw,
    required this.isAdult,
    required this.isLastUsedSlot,
    required this.isPinned,
    required this.isSelected,
    required this.onTapPrimary,
    required this.onTapLatest,
    required this.onTapSearch,
    required this.onTogglePin,
    required this.onOpenDetails,
    required this.onMenuAction,
    required this.onLongPress,
  });

  @override
  State<_SourceRowTile> createState() => _SourceRowTileState();
}

class _SourceRowTileState extends State<_SourceRowTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final plugin = widget.plugin;
    final prefix = widget.isLastUsedSlot ? 'source_last_used' : 'source';
    final isLocal = PluginHubController.isLocalPlugin(plugin);
    final scopeKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);

    Widget tileBody = LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 400;
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 14,
            vertical: 10,
          ),
          child: Row(
            children: [
              ExtensionAvatar(
                plugin: plugin,
                enabled: true,
                size: compact ? 36 : 40,
              ),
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
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    ExtensionMetaBadges.fromManifest(
                      plugin,
                      showNsfw: widget.showNsfw,
                      isAdultOverride: widget.isAdult,
                      keyPrefix: widget.isLastUsedSlot
                          ? 'last_used_$scopeKey'
                          : scopeKey,
                      trailingMeta: !compact
                          ? Text(
                              widget.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.onTapLatest != null)
                    TextButton(
                      key: ValueKey(
                        '${prefix}_latest_btn_${plugin.repoUrl}_${plugin.id}',
                      ),
                      onPressed: widget.onTapLatest,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 38),
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 8 : 10,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('最新'),
                    )
                  else if (widget.onTapSearch != null)
                    TextButton(
                      key: ValueKey(
                        '${prefix}_search_btn_${plugin.repoUrl}_${plugin.id}',
                      ),
                      onPressed: widget.onTapSearch,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 38),
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 8 : 10,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('搜索'),
                    ),
                  if (_hovered && !compact)
                    IconButton(
                      key: ValueKey(
                        '${prefix}_details_hover_btn_${plugin.repoUrl}_${plugin.id}',
                      ),
                      tooltip: '扩展详情',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onOpenDetails,
                      icon: Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  IconButton(
                    key: ValueKey(
                      '${prefix}_pin_btn_${plugin.repoUrl}_${plugin.id}',
                    ),
                    tooltip: widget.isPinned ? '取消置顶' : '置顶内容源',
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 38,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onTogglePin,
                    icon: Icon(
                      widget.isPinned
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      size: 18,
                      color: widget.isPinned
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  PopupMenuButton<_SourceRowMenuAction>(
                    key: ValueKey(
                      '${prefix}_more_btn_${plugin.repoUrl}_${plugin.id}',
                    ),
                    tooltip: '更多操作',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 168),
                    icon: Icon(
                      Icons.more_vert_rounded,
                      size: 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    onSelected: widget.onMenuAction,
                    itemBuilder: (menuCtx) => [
                      PopupMenuItem(
                        value: _SourceRowMenuAction.pin,
                        child: Row(
                          children: [
                            Icon(
                              widget.isPinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Text(widget.isPinned ? '取消置顶' : '置顶内容源'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: _SourceRowMenuAction.settings,
                        child: Row(
                          children: [
                            Icon(Icons.tune_rounded, size: 18),
                            SizedBox(width: 10),
                            Text('图源设置'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: _SourceRowMenuAction.details,
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 18),
                            SizedBox(width: 10),
                            Text('扩展详情'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: _SourceRowMenuAction.clearCache,
                        child: Row(
                          children: [
                            Icon(Icons.cleaning_services_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('清除单源缓存'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: _SourceRowMenuAction.disable,
                        child: Row(
                          children: [
                            Icon(
                              Icons.visibility_off_outlined,
                              size: 18,
                              color: colorScheme.error,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '停用此内容源',
                              style: TextStyle(color: colorScheme.error),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (!widget.isLastUsedSlot && isLocal) {
      tileBody = KeyedSubtree(
        key: ValueKey('plugin_local_card_${plugin.id}'),
        child: tileBody,
      );
    }

    return KeyedSubtree(
      key: ValueKey('${prefix}_row_${plugin.repoUrl}::${plugin.id}'),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AppleGroupedSliverTile(
          position: widget.position,
          selected: widget.isSelected,
          dividerIndent: 64,
          child: ColoredBox(
            color: !widget.isSelected && _hovered
                ? colorScheme.surfaceContainer.withValues(alpha: 0.45)
                : Colors.transparent,
            child: InkWell(
              key: !widget.isLastUsedSlot && plugin.supportsPopular
                  ? ValueKey(
                      'plugin_browse_btn_${plugin.repoUrl}_${plugin.id}',
                    )
                  : null,
              onTap: widget.onTapPrimary,
              onLongPress: widget.onLongPress,
              child: tileBody,
            ),
          ),
        ),
      ),
    );
  }
}
