import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Controlled adult-content sub-filter shown ONLY when `showNsfw == true`.
enum ExtensionNsfwFilter {
  all('全部'),
  safeOnly('常规'),
  adultOnly('仅 18+');

  final String label;
  const ExtensionNsfwFilter(this.label);
}

/// Evaluates whether an extension matches [filter] under the current session's
/// [showNsfw] gate. When [showNsfw] is `false`, adult sources are ALWAYS hidden
/// regardless of [filter].
bool matchesExtensionNsfwFilter({
  required bool isAdult,
  required bool showNsfw,
  required ExtensionNsfwFilter filter,
}) {
  if (!showNsfw) {
    return !isAdult;
  }
  return switch (filter) {
    ExtensionNsfwFilter.all => true,
    ExtensionNsfwFilter.safeOnly => !isAdult,
    ExtensionNsfwFilter.adultOnly => isAdult,
  };
}

/// Single reusable Apple HIG / Mihon metadata badge bar used across all 10 UI
/// surfaces (Sources, Extensions, Details, Global Search, Browse, Language
/// Filter, Guoapp Import Preview, Home Search, Video Detail, Room Switcher).
///
/// Enforces:
/// 1. Fixed ordering: Media Type -> Language -> `18+` -> Engine/Origin ->
///    `extraBadges` -> `trailingMeta`.
/// 2. Strict dual gate for `18+`: rendered ONLY when `isAdult && showNsfw`
///    across all 10 UI surfaces (never leaked when `showNsfw == false`).
/// 3. Apple HIG Light/Dark `ColorScheme` tokens (iOS System Red
///    `errorContainer` / `onErrorContainer` with `0.5px` hairline border for
///    `18+`, and restrained neutral language micro-badges).
/// 4. Zero-overflow layout via `Wrap` (default) or `FittedBox(scaleDown)`
///    (`singleLine: true`).
class ExtensionMetaBadges extends StatelessWidget {
  final String mediaType;
  final String lang;
  final bool isAdult;
  final bool showNsfw;
  final bool allowAdultPreview;
  final bool isGuoapp;
  final bool isBuiltIn;
  final bool isLocal;
  final bool showMediaType;
  final bool showLanguage;
  final bool singleLine;
  final bool compact;
  final String? keyPrefix;
  final Key? adultBadgeKey;
  final Key? languageBadgeKey;
  final List<Widget> extraBadges;
  final Widget? trailingMeta;

  const ExtensionMetaBadges({
    super.key,
    required this.mediaType,
    required this.lang,
    this.isAdult = false,
    required this.showNsfw,
    this.allowAdultPreview = false,
    this.isGuoapp = false,
    this.isBuiltIn = false,
    this.isLocal = false,
    this.showMediaType = true,
    this.showLanguage = true,
    this.singleLine = false,
    this.compact = false,
    this.keyPrefix,
    this.adultBadgeKey,
    this.languageBadgeKey,
    this.extraBadges = const [],
    this.trailingMeta,
  });

  factory ExtensionMetaBadges.fromManifest(
    PluginManifest plugin, {
    Key? key,
    required bool showNsfw,
    bool? isAdultOverride,
    bool allowAdultPreview = false,
    bool showMediaType = true,
    bool showLanguage = true,
    bool showSourceOrigin = false,
    bool? showGuoapp,
    bool singleLine = false,
    bool compact = false,
    String? keyPrefix,
    Key? adultBadgeKey,
    Key? languageBadgeKey,
    List<Widget> extraBadges = const [],
    Widget? trailingMeta,
  }) {
    final isBuiltIn =
        plugin.id == PluginManifest.builtInDemoId && plugin.repoUrl.isEmpty;
    final isLocal = plugin.isLocalCustom;
    return ExtensionMetaBadges(
      key: key,
      mediaType: plugin.type,
      lang: plugin.lang,
      isAdult:
          isAdultOverride ?? (plugin.nsfw || plugin.contentWarning == 'nsfw'),
      showNsfw: showNsfw,
      allowAdultPreview: allowAdultPreview,
      isGuoapp: (showGuoapp ?? !singleLine) && plugin.isGuoapp,
      isBuiltIn: showSourceOrigin && isBuiltIn,
      isLocal: showSourceOrigin && !isBuiltIn && isLocal,
      showMediaType: showMediaType,
      showLanguage: showLanguage,
      singleLine: singleLine,
      compact: compact,
      keyPrefix: keyPrefix,
      adultBadgeKey: adultBadgeKey,
      languageBadgeKey: languageBadgeKey,
      extraBadges: extraBadges,
      trailingMeta: trailingMeta,
    );
  }

  static bool _isChineseNormalized(String normalized) =>
      normalized == 'zh' ||
      normalized == 'zh-Hans' ||
      normalized == 'zh-Hant';

  Key? get _resolvedLanguageKey {
    if (languageBadgeKey != null) return languageBadgeKey;
    final prefix = keyPrefix;
    if (prefix != null && prefix.isNotEmpty) {
      return ValueKey('ext_badge_lang_$prefix');
    }
    return null;
  }

  Key? get _resolvedAdultKey {
    if (adultBadgeKey != null) return adultBadgeKey;
    final prefix = keyPrefix;
    if (prefix != null && prefix.isNotEmpty) {
      return ValueKey('ext_badge_18plus_$prefix');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final useCompact = compact || singleLine;
    final badgePadding = useCompact
        ? const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5)
        : const EdgeInsets.symmetric(horizontal: 6, vertical: 2);
    final fontSize = useCompact ? 10.0 : 10.5;

    Widget pill({
      Key? badgeKey,
      required String label,
      required Color background,
      required Color foreground,
      FontWeight fontWeight = FontWeight.w600,
      Border? border,
    }) {
      return Container(
        key: badgeKey,
        padding: badgePadding,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(6),
          border: border,
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: fontSize,
            fontWeight: fontWeight,
            color: foreground,
            height: 1.2,
          ),
        ),
      );
    }

    final isDark = theme.brightness == Brightness.dark;
    final items = <Widget>[];

    // 1. Media type badge
    final trimmedType = mediaType.trim();
    if (showMediaType && trimmedType.isNotEmpty) {
      final (label, bg, fg) = switch (trimmedType) {
        'comic' => ('漫画', cs.tertiaryContainer, cs.onTertiaryContainer),
        'video' => ('影视', cs.primaryContainer, cs.onPrimaryContainer),
        _ => (
            trimmedType.toUpperCase(),
            cs.surfaceContainer,
            cs.onSurfaceVariant,
          ),
      };
      items.add(pill(label: label, background: bg, foreground: fg));
    }

    // 2. Language badge (restrained Apple HIG pill, never raw BCP-47)
    if (showLanguage) {
      final normalized = ExtensionLanguageCatalog.normalizeTag(lang);
      final label = ExtensionLanguageCatalog.mihonBadgeLabel(normalized);
      final isZh = _isChineseNormalized(normalized);
      items.add(
        pill(
          badgeKey: _resolvedLanguageKey,
          label: label,
          background: isZh
              ? cs.secondaryContainer
              : (isDark ? cs.surfaceContainerHigh : cs.surfaceContainer),
          foreground: isZh ? cs.onSecondaryContainer : cs.onSurfaceVariant,
          fontWeight: isZh ? FontWeight.w600 : FontWeight.w500,
          border: isZh
              ? null
              : Border.all(
                  color: cs.outlineVariant.withValues(
                    alpha: isDark ? 0.55 : 0.45,
                  ),
                  width: CadenceTokens.hairlineWidth,
                ),
        ),
      );
    }

    // 3. Apple HIG iOS System Red `18+` adult badge (strict dual-gated)
    if (isAdult && showNsfw) {
      final baseStyle = CadenceTypography.tabular(
        theme.textTheme.labelSmall ?? const TextStyle(),
      ).copyWith(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        height: 1.2,
        letterSpacing: 0.2,
        color: cs.onErrorContainer,
      );
      items.add(
        Semantics(
          label: '18+ 成人内容',
          excludeSemantics: true,
          child: Container(
            key: _resolvedAdultKey,
            padding: badgePadding,
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: cs.error.withValues(alpha: 0.35),
                width: CadenceTokens.hairlineWidth,
              ),
            ),
            child: Text(
              '18+',
              maxLines: 1,
              softWrap: false,
              style: baseStyle,
            ),
          ),
        ),
      );
    }

    // 4. Optional engine / origin badges
    if (isGuoapp) {
      items.add(
        pill(
          label: '小果源',
          background: cs.secondaryContainer,
          foreground: cs.onSecondaryContainer,
        ),
      );
    }
    if (isBuiltIn) {
      items.add(
        pill(
          label: '内置',
          background: isDark ? cs.surfaceContainerHigh : cs.surfaceContainer,
          foreground: cs.onSurfaceVariant,
        ),
      );
    } else if (isLocal) {
      items.add(
        pill(
          label: '本地',
          background: isDark ? cs.surfaceContainerHigh : cs.surfaceContainer,
          foreground: cs.onSurfaceVariant,
        ),
      );
    }

    // 5. Extra custom badges
    if (extraBadges.isNotEmpty) {
      items.addAll(extraBadges);
    }

    // 6. Optional trailing plain metadata text/widget
    if (trailingMeta != null) {
      items.add(trailingMeta!);
    }

    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    if (singleLine) {
      final rowChildren = <Widget>[];
      for (var i = 0; i < items.length; i++) {
        if (i > 0) rowChildren.add(const SizedBox(width: 4));
        rowChildren.add(items[i]);
      }
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: rowChildren,
        ),
      );
    }

    return Wrap(
      spacing: useCompact ? 4 : 5,
      runSpacing: useCompact ? 3 : 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: items,
    );
  }
}
