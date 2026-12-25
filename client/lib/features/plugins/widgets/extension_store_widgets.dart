import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import 'plugin_network_image.dart';

/// Media category filter for the Extension Store & Installed views.
enum ExtensionMediaFilter {
  all('全部'),
  video('影视'),
  comic('漫画');

  final String label;
  const ExtensionMediaFilter(this.label);
}

/// Language filter for large Spec v2 catalogs (Mihon-style).
enum ExtensionLangFilter {
  all('全部'),
  zh('中文'),
  en('英文'),
  ja('日文'),
  other('其他');

  final String label;
  const ExtensionLangFilter(this.label);
}

bool isChineseLang(String rawLang) {
  final lower = rawLang.trim().toLowerCase();
  return lower == 'zh' || lower.startsWith('zh-');
}

bool isEnglishLang(String rawLang) {
  final lower = rawLang.trim().toLowerCase();
  return lower == 'en' || lower.startsWith('en-');
}

bool isJapaneseLang(String rawLang) {
  final lower = rawLang.trim().toLowerCase();
  return lower == 'ja' || lower.startsWith('ja-') || lower == 'jp';
}

bool matchesExtensionLang(String rawLang, ExtensionLangFilter filter) {
  return switch (filter) {
    ExtensionLangFilter.all => true,
    ExtensionLangFilter.zh => isChineseLang(rawLang),
    ExtensionLangFilter.en => isEnglishLang(rawLang),
    ExtensionLangFilter.ja => isJapaneseLang(rawLang),
    ExtensionLangFilter.other => !isChineseLang(rawLang) &&
        !isEnglishLang(rawLang) &&
        !isJapaneseLang(rawLang),
  };
}

bool matchesExtensionMedia(String mediaType, ExtensionMediaFilter filter) {
  return switch (filter) {
    ExtensionMediaFilter.all => true,
    ExtensionMediaFilter.video => mediaType == 'video',
    ExtensionMediaFilter.comic => mediaType == 'comic',
  };
}

String formatExtensionLangLabel(String rawLang) {
  final lower = rawLang.trim().toLowerCase();
  if (lower.isEmpty || lower == 'all') return '多语言';
  if (isChineseLang(lower)) return '中文';
  if (isEnglishLang(lower)) return 'EN';
  if (isJapaneseLang(lower)) return 'JA';
  if (lower == 'ko' || lower.startsWith('ko-')) return 'KO';
  return rawLang.trim().toUpperCase();
}

int _langSortRank(String rawLang) {
  final lower = rawLang.trim().toLowerCase();
  if (isChineseLang(lower)) return 0;
  if (lower == 'all' || lower.isEmpty) return 1;
  if (isEnglishLang(lower)) return 2;
  if (isJapaneseLang(lower)) return 3;
  return 4;
}

/// Filters and prioritizes catalog extensions for Mihon-grade discoverability:
/// - Hides NSFW extensions by default unless [showNsfw] is enabled
/// - Matches name, id, and description locally without firing remote searches
/// - Prioritizes installed extensions and Chinese sources first
List<PluginManifest> filterAndSortCatalogExtensions({
  required List<PluginManifest> catalog,
  required bool Function(PluginManifest plugin) isInstalled,
  required String query,
  required ExtensionMediaFilter mediaFilter,
  required ExtensionLangFilter langFilter,
  required bool showNsfw,
}) {
  final term = query.trim().toLowerCase();
  final filtered = <PluginManifest>[];
  for (final plugin in catalog) {
    if (!showNsfw && (plugin.nsfw || plugin.contentWarning == 'nsfw')) {
      continue;
    }
    if (!matchesExtensionMedia(plugin.type, mediaFilter)) continue;
    if (!matchesExtensionLang(plugin.lang, langFilter)) continue;
    if (term.isNotEmpty) {
      final matchesName = plugin.name.toLowerCase().contains(term);
      final matchesId = plugin.id.toLowerCase().contains(term);
      final matchesDesc = plugin.description.toLowerCase().contains(term);
      if (!matchesName && !matchesId && !matchesDesc) continue;
    }
    filtered.add(plugin);
  }
  filtered.sort((a, b) {
    final installedA = isInstalled(a) ? 0 : 1;
    final installedB = isInstalled(b) ? 0 : 1;
    if (installedA != installedB) return installedA.compareTo(installedB);
    final langA = _langSortRank(a.lang);
    final langB = _langSortRank(b.lang);
    if (langA != langB) return langA.compareTo(langB);
    final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.id.compareTo(b.id);
  });
  return filtered;
}

/// Clean borderless Material 3 tonal avatar for extensions with HTTPS iconUrl
/// fallback.
class ExtensionAvatar extends StatelessWidget {
  final PluginManifest plugin;
  final bool enabled;
  final double size;

  const ExtensionAvatar({
    super.key,
    required this.plugin,
    this.enabled = true,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isComic = plugin.type == 'comic';
    final bg = enabled
        ? (isComic
            ? colorScheme.tertiaryContainer
            : colorScheme.primaryContainer)
        : colorScheme.surfaceContainerHigh;
    final fg = enabled
        ? (isComic
            ? colorScheme.onTertiaryContainer
            : colorScheme.onPrimaryContainer)
        : colorScheme.onSurfaceVariant;

    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        isComic
            ? Icons.auto_stories_outlined
            : (plugin.type == 'video'
                ? Icons.movie_outlined
                : Icons.extension_outlined),
        size: size * 0.5,
        color: fg,
      ),
    );

    final iconUrl = plugin.iconUrl.trim();
    if (iconUrl.isEmpty || !iconUrl.startsWith('https://')) {
      return fallback;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: Image(
          image: PluginNetworkImage(iconUrl, const {}),
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return fallback;
          },
        ),
      ),
    );
  }
}

/// Restrained tonal micro-badge describing an extension capability
/// (`popular`, `latest`, `search`, `detail`, `pages`, `streams`).
class ExtensionCapabilityBadge extends StatelessWidget {
  final String capability;

  const ExtensionCapabilityBadge({
    super.key,
    required this.capability,
  });

  static String labelFor(String capability) => switch (capability) {
        'popular' => '热门',
        'latest' => '最新',
        'search' => '搜索',
        'detail' => '详情',
        'pages' => '漫画页',
        'streams' => '视频流',
        _ => capability,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        labelFor(capability),
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Formats a Unix millisecond timestamp into a concise Chinese relative label
/// for repository synchronization status.
String formatRelativeSyncTime(int timestampMs, {int? nowMs}) {
  if (timestampMs <= 0) return '尚未刷新';
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final diffMs = now - timestampMs;
  if (diffMs < 60 * 1000) return '刚刚刷新';
  final minutes = diffMs ~/ (60 * 1000);
  if (minutes < 60) return '$minutes 分钟前';
  final hours = minutes ~/ 60;
  if (hours < 24) return '$hours 小时前';
  final days = hours ~/ 24;
  return '$days 天前';
}

/// Restrained tonal status capsule for repository sync state.
class ExtensionSyncStatusCapsule extends StatelessWidget {
  final bool syncing;
  final String? errorMessage;

  const ExtensionSyncStatusCapsule({
    super.key,
    this.syncing = false,
    this.errorMessage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;
    final hasError = !syncing && errorMessage != null && errorMessage!.isNotEmpty;

    final Color bg;
    final Color fg;
    final String label;
    if (syncing) {
      bg = cs.primaryContainer;
      fg = cs.onPrimaryContainer;
      label = '同步中';
    } else if (hasError) {
      bg = cs.errorContainer;
      fg = cs.onErrorContainer;
      label = '同步异常';
    } else {
      bg = cs.surfaceContainerHigh;
      fg = tokens.semanticSuccess;
      label = '已同步';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (syncing) ...[
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: fg,
              ),
            ),
            const SizedBox(width: 5),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: fg,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: hasError ? fg : cs.onSurfaceVariant,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Concise summary chip displaying the persisted multi-select language state
/// and opening the Language Filter sheet on tap.
class ExtensionLanguageSummaryChip extends StatelessWidget {
  final Set<String> enabledLanguageKeys;
  final bool isAllLanguagesEnabled;
  final VoidCallback onPressed;

  const ExtensionLanguageSummaryChip({
    super.key,
    required this.enabledLanguageKeys,
    required this.isAllLanguagesEnabled,
    required this.onPressed,
  });

  String _summaryLabel() {
    if (isAllLanguagesEnabled) return '语言：全部';
    if (enabledLanguageKeys.isEmpty) return '语言：未选择';
    final sorted = enabledLanguageKeys.toList()
      ..sort(ExtensionLanguageCatalog.compareLangs);
    if (sorted.length <= 2) {
      return '语言：${sorted.map(ExtensionLanguageCatalog.shortBadgeLabel).join(' · ')}';
    }
    return '语言：${ExtensionLanguageCatalog.shortBadgeLabel(sorted.first)} 等 ${sorted.length} 项';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = !isAllLanguagesEnabled;
    return ActionChip(
      key: const ValueKey('store_lang_filter_sheet_btn'),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: active ? cs.secondaryContainer : cs.surfaceContainer,
      avatar: Icon(
        Icons.translate_rounded,
        size: 15,
        color: active ? cs.onSecondaryContainer : cs.onSurfaceVariant,
      ),
      label: Text(
        _summaryLabel(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: active ? cs.onSecondaryContainer : cs.onSurface,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
      ),
      onPressed: onPressed,
    );
  }
}

/// Borderless micro-badge for media type, language, and NSFW labels.
class ExtensionMicroBadge extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const ExtensionMicroBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
  });

  factory ExtensionMicroBadge.mediaType(BuildContext context, String type) {
    final cs = Theme.of(context).colorScheme;
    return switch (type) {
      'comic' => ExtensionMicroBadge(
          label: '漫画',
          background: cs.tertiaryContainer,
          foreground: cs.onTertiaryContainer,
        ),
      'video' => ExtensionMicroBadge(
          label: '影视',
          background: cs.primaryContainer,
          foreground: cs.onPrimaryContainer,
        ),
      _ => ExtensionMicroBadge(
          label: type.toUpperCase(),
          background: cs.surfaceContainerHigh,
          foreground: cs.onSurfaceVariant,
        ),
    };
  }

  factory ExtensionMicroBadge.language(BuildContext context, String lang) {
    final cs = Theme.of(context).colorScheme;
    final label = formatExtensionLangLabel(lang);
    final isZh = isChineseLang(lang);
    return ExtensionMicroBadge(
      label: label,
      background:
          isZh ? cs.secondaryContainer : cs.surfaceContainerHighest,
      foreground:
          isZh ? cs.onSecondaryContainer : cs.onSurfaceVariant,
    );
  }

  factory ExtensionMicroBadge.nsfw(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ExtensionMicroBadge(
      label: 'NSFW',
      background: cs.errorContainer,
      foreground: cs.onErrorContainer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: foreground,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Clean Mihon-style filter bar for large Extension Store catalogs:
/// - Local name/id filter input (strictly separate from global content search)
/// - Media type pills (全部 / 影视 / 漫画)
/// - Language pills (全部 / 中文 / 英文 / 日文 / 其他)
/// - Controlled NSFW toggle (defaults to hidden)
class ExtensionStoreFilterBar extends StatelessWidget {
  final TextEditingController filterController;
  final ValueChanged<String> onFilterChanged;
  final ExtensionMediaFilter mediaFilter;
  final ValueChanged<ExtensionMediaFilter> onMediaFilterChanged;
  final ExtensionLangFilter langFilter;
  final ValueChanged<ExtensionLangFilter> onLangFilterChanged;
  final bool showNsfw;
  final ValueChanged<bool> onShowNsfwChanged;
  final int visibleCount;
  final int totalCount;

  const ExtensionStoreFilterBar({
    super.key,
    required this.filterController,
    required this.onFilterChanged,
    required this.mediaFilter,
    required this.onMediaFilterChanged,
    required this.langFilter,
    required this.onLangFilterChanged,
    required this.showNsfw,
    required this.onShowNsfwChanged,
    required this.visibleCount,
    required this.totalCount,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('extension_store_filter_input'),
          controller: filterController,
          onChanged: onFilterChanged,
          decoration: InputDecoration(
            hintText: '筛选商店扩展名称或标识…',
            filled: true,
            fillColor: colorScheme.surfaceContainer,
            prefixIcon: const Icon(Icons.filter_list_rounded, size: 19),
            suffixIcon: filterController.text.isNotEmpty
                ? IconButton(
                    key: const ValueKey('extension_store_filter_clear_btn'),
                    tooltip: '清空筛选',
                    onPressed: () {
                      filterController.clear();
                      onFilterChanged('');
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  )
                : null,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 11,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final media in ExtensionMediaFilter.values)
              ChoiceChip(
                key: ValueKey('store_media_filter_${media.name}'),
                selected: mediaFilter == media,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                label: Text(media.label),
                onSelected: (_) => onMediaFilterChanged(media),
              ),
            const SizedBox(width: 4),
            FilterChip(
              key: const ValueKey('store_show_nsfw_toggle'),
              selected: showNsfw,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                showNsfw
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 15,
              ),
              label: const Text('显示 NSFW'),
              onSelected: onShowNsfwChanged,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final lang in ExtensionLangFilter.values) ...[
                      ChoiceChip(
                        key: ValueKey('store_lang_filter_${lang.name}'),
                        selected: langFilter == lang,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        label: Text(lang.label),
                        onSelected: (_) => onLangFilterChanged(lang),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              visibleCount == totalCount
                  ? '共 $totalCount 个'
                  : '$visibleCount / $totalCount',
              key: const ValueKey('store_filtered_count'),
              style: CadenceTypography.tabular(
                theme.textTheme.bodySmall ?? const TextStyle(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Virtualized catalog row for the Mihon-grade Extension Store (`SliverList.builder`).
class ExtensionCatalogTile extends StatelessWidget {
  final PluginManifest plugin;
  final PluginManifest? installedManifest;
  final bool isInstalled;
  final bool isInstalling;
  final bool isUninstalling;
  final bool isEnabled;
  final bool hasUpdate;
  final VoidCallback onInstall;
  final VoidCallback? onUpdate;
  final VoidCallback? onUninstall;
  final VoidCallback? onBrowse;
  final VoidCallback? onTap;
  final bool selected;
  final ExtensionActionState actionState;
  final String? updateFromVersion;

  const ExtensionCatalogTile({
    super.key,
    required this.plugin,
    this.installedManifest,
    required this.isInstalled,
    required this.isInstalling,
    this.isUninstalling = false,
    required this.isEnabled,
    required this.hasUpdate,
    required this.onInstall,
    this.onUpdate,
    this.onUninstall,
    this.onBrowse,
    this.onTap,
    this.selected = false,
    this.actionState = ExtensionActionState.idle,
    this.updateFromVersion,
  });

  bool get _isReservedType =>
      plugin.type != 'video' && plugin.type != 'comic';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final activeManifest = installedManifest ?? plugin;
    final effectiveBusy = isInstalling || isUninstalling || actionState.isBusy;
    final canBrowse = isInstalled &&
        isEnabled &&
        onBrowse != null &&
        (activeManifest.supportsPopular || activeManifest.supportsLatest);

    Widget buildPrimaryAction() {
      if (_isReservedType) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '暂未开放',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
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
                    color: colorScheme.onSurfaceVariant,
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
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      if (!isInstalled) {
        return FilledButton.tonal(
          key: ValueKey('store_install_btn_${plugin.repoUrl}_${plugin.id}'),
          onPressed: onInstall,
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            visualDensity: VisualDensity.compact,
          ),
          child: const Text('安装'),
        );
      }
      if (hasUpdate && onUpdate != null) {
        return FilledButton.tonal(
          key: ValueKey('store_update_btn_${plugin.repoUrl}_${plugin.id}'),
          onPressed: onUpdate,
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            visualDensity: VisualDensity.compact,
          ),
          child: Text(
            actionState.phase == ExtensionActionPhase.failed ? '重试' : '更新',
          ),
        );
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canBrowse)
            IconButton(
              key: ValueKey('store_browse_btn_${plugin.repoUrl}_${plugin.id}'),
              tooltip: '浏览热门 / 最新',
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: onBrowse,
              icon: Icon(
                Icons.explore_outlined,
                size: 19,
                color: colorScheme.primary,
              ),
            ),
          if (plugin.schemaVersion == 2 && onUninstall != null)
            TextButton(
              key: ValueKey(
                  'store_uninstall_btn_${plugin.repoUrl}_${plugin.id}'),
              onPressed: onUninstall,
              style: TextButton.styleFrom(
                minimumSize: const Size(52, 38),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
                foregroundColor: colorScheme.onSurfaceVariant,
              ),
              child: const Text('卸载'),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '已安装',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      );
    }

    final versionText =
        (updateFromVersion != null && updateFromVersion!.isNotEmpty)
            ? 'v$updateFromVersion → v${plugin.version}'
            : 'v${activeManifest.version}';
    final actionError = actionState.phase == ExtensionActionPhase.failed
        ? actionState.errorMessage
        : null;

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ExtensionAvatar(
                plugin: plugin,
                enabled: !isInstalled || isEnabled,
                size: 40,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            plugin.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: (!isInstalled || isEnabled)
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (hasUpdate) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: colorScheme.tertiary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ExtensionMicroBadge.mediaType(context, plugin.type),
                        if (plugin.schemaVersion == 2 || plugin.lang != 'all')
                          ExtensionMicroBadge.language(context, plugin.lang),
                        if (plugin.nsfw || plugin.contentWarning == 'nsfw')
                          ExtensionMicroBadge.nsfw(context),
                        Text(
                          versionText,
                          style: CadenceTypography.tabular(
                            theme.textTheme.bodySmall ?? const TextStyle(),
                          ),
                        ),
                        if (isInstalled && !isEnabled)
                          Text(
                            '已停用',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              buildPrimaryAction(),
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
                  color: colorScheme.error,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Padding(
      key: ValueKey('store_ext_tile_${plugin.repoUrl}::${plugin.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? colorScheme.secondaryContainer.withValues(alpha: 0.45)
            : colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: onTap != null
            ? InkWell(
                onTap: onTap,
                child: rowContent,
              )
            : rowContent,
      ),
    );
  }
}

/// Responsive installed extension row supporting Switch, Browse (popular/latest),
/// Update, and Uninstall/Remove without horizontal overflow on 320dp screens.
class ExtensionInstalledTile extends StatelessWidget {
  final Key? tileKey;
  final PluginManifest plugin;
  final bool enabled;
  final bool hasUpdate;
  final bool isLocal;
  final bool canUninstall;
  final bool isBusy;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onBrowse;
  final VoidCallback? onUpdate;
  final VoidCallback? onUninstall;
  final VoidCallback? onTap;
  final bool selected;
  final ExtensionActionState actionState;

  const ExtensionInstalledTile({
    super.key,
    this.tileKey,
    required this.plugin,
    required this.enabled,
    this.hasUpdate = false,
    this.isLocal = false,
    this.canUninstall = false,
    this.isBusy = false,
    required this.onToggle,
    this.onBrowse,
    this.onUpdate,
    this.onUninstall,
    this.onTap,
    this.selected = false,
    this.actionState = ExtensionActionState.idle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final effectiveBusy = isBusy || actionState.isBusy;
    final actionError = actionState.phase == ExtensionActionPhase.failed
        ? actionState.errorMessage
        : null;
    final canBrowse = enabled &&
        onBrowse != null &&
        (plugin.supportsPopular || plugin.supportsLatest);
    final hasExtraActions = canBrowse ||
        (hasUpdate && onUpdate != null) ||
        (canUninstall && onUninstall != null);

    Widget buildActionStrip({required bool compact}) {
      if (compact) {
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (canBrowse)
              ActionChip(
                key: ValueKey(
                    'plugin_browse_btn_${plugin.repoUrl}_${plugin.id}'),
                avatar: const Icon(Icons.explore_outlined, size: 15),
                label: const Text('热门浏览'),
                visualDensity: VisualDensity.compact,
                onPressed: onBrowse,
              ),
            if (hasUpdate && onUpdate != null)
              ActionChip(
                key: ValueKey(
                    'plugin_update_btn_${plugin.repoUrl}_${plugin.id}'),
                avatar: const Icon(Icons.system_update_alt_rounded, size: 15),
                label: const Text('更新'),
                visualDensity: VisualDensity.compact,
                onPressed: effectiveBusy ? null : onUpdate,
              ),
            if (canUninstall && onUninstall != null)
              ActionChip(
                key: ValueKey(
                    'plugin_uninstall_btn_${plugin.repoUrl}_${plugin.id}'),
                avatar: const Icon(Icons.delete_outline_rounded, size: 15),
                label: Text(isLocal ? '移除' : '卸载'),
                visualDensity: VisualDensity.compact,
                onPressed: effectiveBusy ? null : onUninstall,
              ),
          ],
        );
      }

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canBrowse)
            TextButton.icon(
              key: ValueKey(
                  'plugin_browse_btn_${plugin.repoUrl}_${plugin.id}'),
              onPressed: onBrowse,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.explore_outlined, size: 17),
              label: const Text('浏览'),
            ),
          if (hasUpdate && onUpdate != null)
            TextButton(
              key: ValueKey(
                  'plugin_update_btn_${plugin.repoUrl}_${plugin.id}'),
              onPressed: effectiveBusy ? null : onUpdate,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('更新'),
            ),
          Switch(
            key: ValueKey('plugin_switch_${plugin.repoUrl}_${plugin.id}'),
            value: enabled,
            onChanged: effectiveBusy ? null : onToggle,
          ),
          if (canUninstall && onUninstall != null)
            IconButton(
              key: ValueKey(
                  'plugin_uninstall_btn_${plugin.repoUrl}_${plugin.id}'),
              tooltip: isLocal ? '移除本地扩展' : '卸载扩展',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: effectiveBusy ? null : onUninstall,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 460;
        final content = Padding(
          key: tileKey,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ExtensionAvatar(plugin: plugin, enabled: enabled, size: 38),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                plugin.name,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: enabled
                                      ? colorScheme.onSurface
                                      : colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (hasUpdate) ...[
                              const SizedBox(width: 6),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: colorScheme.tertiary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ExtensionMicroBadge.mediaType(context, plugin.type),
                            if (plugin.schemaVersion == 2 ||
                                plugin.lang != 'all')
                              ExtensionMicroBadge.language(
                                context,
                                plugin.lang,
                              ),
                            if (plugin.nsfw || plugin.contentWarning == 'nsfw')
                              ExtensionMicroBadge.nsfw(context),
                            Text(
                              'v${plugin.version}'
                              '${isLocal ? ' · 本地导入' : ''}'
                              '${enabled ? '' : ' · 已停用'}',
                              style: CadenceTypography.tabular(
                                theme.textTheme.bodySmall ?? const TextStyle(),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (narrow)
                    Switch(
                      key: ValueKey(
                        'plugin_switch_${plugin.repoUrl}_${plugin.id}',
                      ),
                      value: enabled,
                      onChanged: effectiveBusy ? null : onToggle,
                    )
                  else
                    buildActionStrip(compact: false),
                ],
              ),
              if (actionError != null && actionError.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 50),
                  child: Text(
                    actionError,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
              if (narrow && hasExtraActions) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 50),
                  child: buildActionStrip(compact: true),
                ),
              ],
            ],
          ),
        );

        if (onTap == null && !selected) return content;
        return Material(
          color: selected
              ? colorScheme.secondaryContainer.withValues(alpha: 0.45)
              : Colors.transparent,
          child: onTap != null ? InkWell(onTap: onTap, child: content) : content,
        );
      },
    );
  }
}
