import 'dart:async';

import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/space_cards.dart';
import '../plugin_hub_controller.dart';
import 'extension_meta_badges.dart';
import 'extension_store_widgets.dart';

enum LanguageFilterMode { sources, extensions }

/// Opens the persistent multi-select language filter sheet/dialog.
///
/// - Desktop/tablet (`>= 680×500`): centered Material 3 dialog.
/// - Mobile portrait & compact landscape: scrollable modal bottom sheet with
///   full Android 48dp navigation bar clearance.
/// - Strictly excludes hidden NSFW entries from language buckets and counts.
Future<void> showLanguageFilterSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  required LanguageFilterMode mode,
}) {
  if (isCadenceDialogViewport(context)) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 640),
          child: _LanguageFilterContent(
            pluginHub: pluginHub,
            mode: mode,
            isDialog: true,
            onClose: () => Navigator.of(dialogCtx).pop(),
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      final size = MediaQuery.sizeOf(sheetCtx);
      final extraBottom = cadenceExtraBottomClearance(sheetCtx);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size.height * 0.86),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: extraBottom),
            child: _LanguageFilterContent(
              pluginHub: pluginHub,
              mode: mode,
              isDialog: false,
              onClose: () => Navigator.of(sheetCtx).pop(),
            ),
          ),
        ),
      );
    },
  );
}

class _LanguageFilterContent extends StatefulWidget {
  final PluginHubController pluginHub;
  final LanguageFilterMode mode;
  final bool isDialog;
  final VoidCallback onClose;

  const _LanguageFilterContent({
    required this.pluginHub,
    required this.mode,
    required this.isDialog,
    required this.onClose,
  });

  @override
  State<_LanguageFilterContent> createState() => _LanguageFilterContentState();
}

class _LanguageFilterContentState extends State<_LanguageFilterContent> {
  final Set<String> _expandedLangKeys = <String>{};
  String? _inlineError;

  List<PluginManifest> _visiblePool() {
    final hub = widget.pluginHub;
    if (widget.mode == LanguageFilterMode.sources) {
      return hub.installedPlugins.where(hub.isVisible).toList();
    }
    final visibleCatalog = hub.catalogPlugins.where(hub.isVisible).toList();
    if (visibleCatalog.isNotEmpty) {
      return visibleCatalog;
    }
    return hub.installedPlugins.where(hub.isVisible).toList();
  }

  Future<void> _toggleSourceEnabled(PluginManifest plugin, bool enabled) async {
    setState(() => _inlineError = null);
    try {
      await widget.pluginHub.setPluginEnabled(plugin, enabled);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _inlineError = e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e);
      });
    }
  }

  static AppleGroupedTilePosition _positionFor(int index, int length) {
    if (length <= 1) return AppleGroupedTilePosition.single;
    if (index == 0) return AppleGroupedTilePosition.first;
    if (index == length - 1) return AppleGroupedTilePosition.last;
    return AppleGroupedTilePosition.middle;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildSheetContent(context);
      },
    );
  }

  Widget _buildSheetContent(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.pluginHub,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final prefs = widget.pluginHub.sourcePreferences;
        final enabledLangs = prefs.enabledLanguageKeys;
        final pool = _visiblePool();

        final grouped = <String, List<PluginManifest>>{};
        for (final plugin in pool) {
          final tag = ExtensionLanguageCatalog.normalizeTag(plugin.lang);
          grouped.putIfAbsent(tag, () => <PluginManifest>[]).add(plugin);
        }

        final sortedLangKeys = grouped.keys.toList()
          ..sort(ExtensionLanguageCatalog.compareLangs);
        for (final list in grouped.values) {
          list.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
        }

        final isZhOnly = !prefs.isAllLanguagesEnabled &&
            enabledLangs.length == 1 &&
            enabledLangs.contains('zh');
        final isCommon = !prefs.isAllLanguagesEnabled &&
            enabledLangs.length ==
                ExtensionLanguageCatalog.defaultEnabledLanguageKeys.length &&
            enabledLangs.containsAll(
              ExtensionLanguageCatalog.defaultEnabledLanguageKeys,
            );
        final isAll = prefs.isAllLanguagesEnabled;

        final title = widget.mode == LanguageFilterMode.sources
            ? '内容源语言筛选'
            : '扩展库语言筛选';
        final subtitle = widget.mode == LanguageFilterMode.sources
            ? '选择要在「内容源」中显示的语种，可展开单独启停已安装内容源'
            : '选择要在「扩展库」目录中优先显示的语种（持久化保存）';

        return Material(
          key: const ValueKey('language_filter_sheet'),
          color: colorScheme.surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppleSheetHeader(
                title: title,
                subtitle: subtitle,
                showGrabber: !widget.isDialog,
                trailing: IconButton(
                  key: const ValueKey('language_filter_close_btn'),
                  tooltip: '关闭',
                  onPressed: widget.onClose,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainer,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('language_preset_zh_only'),
                      selected: isZhOnly,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: const Text('仅中文'),
                      onSelected: (_) => unawaited(
                        prefs.setEnabledLanguageKeys(const {'zh'}),
                      ),
                    ),
                    ChoiceChip(
                      key: const ValueKey('language_preset_common'),
                      selected: isCommon,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: const Text('常用语言'),
                      onSelected: (_) =>
                          unawaited(prefs.resetLanguagesToDefault()),
                    ),
                    ChoiceChip(
                      key: const ValueKey('language_preset_all'),
                      selected: isAll,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: const Text('全部语言'),
                      onSelected: (_) => unawaited(prefs.selectAllLanguages()),
                    ),
                  ],
                ),
              ),
              if (_inlineError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _inlineError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ),
              const AppleHairlineDivider(),
              if (sortedLangKeys.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: AppleEmptyState(
                    icon: Icons.translate_rounded,
                    title: '当前暂无可选语种',
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    itemCount: sortedLangKeys.length,
                    itemBuilder: (context, index) {
                      final langKey = sortedLangKeys[index];
                      final items = grouped[langKey]!;
                      final selected = ExtensionLanguageCatalog.matchesSelection(
                        langKey,
                        enabledLangs,
                      );
                      final canExpand =
                          widget.mode == LanguageFilterMode.sources &&
                              items.isNotEmpty;
                      final expanded =
                          canExpand && _expandedLangKeys.contains(langKey);

                      final langDisplayName =
                          ExtensionLanguageCatalog.displayName(langKey);
                      final langBadgeLabel =
                          ExtensionLanguageCatalog.mihonBadgeLabel(langKey);
                      final langSubtitle = langBadgeLabel == langDisplayName
                          ? '${items.length} 个'
                          : '$langBadgeLabel · ${items.length} 个';

                      return AppleGroupedSliverTile(
                        position: _positionFor(index, sortedLangKeys.length),
                        dividerIndent: 16,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: canExpand
                                  ? () => setState(() {
                                        if (expanded) {
                                          _expandedLangKeys.remove(langKey);
                                        } else {
                                          _expandedLangKeys.add(langKey);
                                        }
                                      })
                                  : () => unawaited(
                                        prefs.toggleLanguageKey(
                                          langKey,
                                          allAvailableKeys: sortedLangKeys,
                                        ),
                                      ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    if (canExpand) ...[
                                      Icon(
                                        expanded
                                            ? Icons.expand_less_rounded
                                            : Icons.expand_more_rounded,
                                        key: ValueKey(
                                          'language_expand_$langKey',
                                        ),
                                        size: 20,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            langDisplayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleSmall,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            langSubtitle,
                                            style: CadenceTypography.tabular(
                                              theme.textTheme.bodySmall ??
                                                  const TextStyle(),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      key: ValueKey(
                                        'language_toggle_$langKey',
                                      ),
                                      value: selected,
                                      onChanged: (_) => unawaited(
                                        prefs.toggleLanguageKey(
                                          langKey,
                                          allAvailableKeys: sortedLangKeys,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (expanded) ...[
                              const AppleHairlineDivider(indent: 16),
                              for (var i = 0; i < items.length; i++) ...[
                                if (i > 0)
                                  const AppleHairlineDivider(indent: 56),
                                _LanguageSourceToggleTile(
                                  plugin: items[i],
                                  enabled: widget.pluginHub
                                      .isPluginEnabled(items[i]),
                                  showNsfw: widget.pluginHub.showNsfw,
                                  isAdult: widget.pluginHub
                                      .isEffectivelyAdult(items[i]),
                                  onChanged: (next) => unawaited(
                                    _toggleSourceEnabled(items[i], next),
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LanguageSourceToggleTile extends StatelessWidget {
  final PluginManifest plugin;
  final bool enabled;
  final bool showNsfw;
  final bool isAdult;
  final ValueChanged<bool> onChanged;

  const _LanguageSourceToggleTile({
    required this.plugin,
    required this.enabled,
    required this.showNsfw,
    required this.isAdult,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scopeKey = PluginHubController.pluginKey(plugin.repoUrl, plugin.id);
    return InkWell(
      onTap: () => onChanged(!enabled),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 12, 6),
        child: Row(
          children: [
            ExtensionAvatar(plugin: plugin, enabled: enabled, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      plugin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ExtensionMetaBadges.fromManifest(
                    plugin,
                    showNsfw: showNsfw,
                    isAdultOverride: isAdult,
                    showMediaType: true,
                    showLanguage: false,
                    singleLine: true,
                    compact: true,
                    keyPrefix: 'langsheet_$scopeKey',
                  ),
                ],
              ),
            ),
            Checkbox(
              key: ValueKey(
                'language_source_toggle_${plugin.repoUrl}_${plugin.id}',
              ),
              value: enabled,
              onChanged: (val) => onChanged(val ?? false),
            ),
          ],
        ),
      ),
    );
  }
}
