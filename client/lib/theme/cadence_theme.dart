import 'dart:ui' show FontFeature, lerpDouble;

import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol/ws_models.dart';
import 'material_compat.dart';

/// Classic Flutter Material 3 seed color (restrained Indigo baseline).
const Color kCadenceSeedColor = Colors.indigo;

/// Persistent theme mode controller supporting Light / Dark / System switching.
class CadenceThemeController extends ChangeNotifier {
  static const String storageKey = 'cadence_theme_mode_v1';

  final Future<SharedPreferences> Function() _prefsProvider;
  ThemeMode _themeMode;
  bool _loaded = false;

  CadenceThemeController({
    ThemeMode initialMode = ThemeMode.system,
    Future<SharedPreferences> Function()? prefsProvider,
  })  : _themeMode = initialMode,
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  ThemeMode get themeMode => _themeMode;
  bool get isLoaded => _loaded;

  /// Loads the persisted `ThemeMode` from `SharedPreferences`.
  Future<void> load() async {
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(storageKey);
      final parsed = _parseThemeMode(raw);
      _loaded = true;
      if (parsed != null && parsed != _themeMode) {
        _themeMode = parsed;
        notifyListeners();
      }
    } catch (_) {
      _loaded = true;
    }
  }

  /// Sets [mode] immediately and persists it asynchronously.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode != mode) {
      _themeMode = mode;
      notifyListeners();
    }
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(storageKey, _encodeThemeMode(mode));
    } catch (_) {
      // Ignore persistence failure so UI remains responsive.
    }
  }

  /// Cycles cleanly between System -> Dark -> Light -> System so a single click
  /// from default Light/System immediately switches to Dark, then Light, then System.
  Future<void> cycleThemeMode() {
    final next = switch (_themeMode) {
      ThemeMode.system => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.light,
      ThemeMode.light => ThemeMode.system,
    };
    return setThemeMode(next);
  }

  IconData get icon => switch (_themeMode) {
        ThemeMode.system => Icons.brightness_auto_outlined,
        ThemeMode.light => Icons.light_mode_outlined,
        ThemeMode.dark => Icons.dark_mode_outlined,
      };

  String get label => switch (_themeMode) {
        ThemeMode.system => '跟随系统',
        ThemeMode.light => '明亮模式',
        ThemeMode.dark => '暗黑模式',
      };

  String get toggleTooltip => switch (_themeMode) {
        ThemeMode.system => '主题：跟随系统（点击切换暗黑）',
        ThemeMode.dark => '主题：暗黑模式（点击切换明亮）',
        ThemeMode.light => '主题：明亮模式（点击跟随系统）',
      };

  static String _encodeThemeMode(ThemeMode mode) => switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };

  static ThemeMode? _parseThemeMode(String? raw) => switch (raw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => null,
      };
}

/// Restrained three-mode Material 3 tonal accent palette derived directly from
/// the active `ColorScheme`.
@immutable
class CadenceModePalette {
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color accentSurface;
  final Color onAccentSurface;
  final Color accentBorder;

  const CadenceModePalette({
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.accentSurface,
    required this.onAccentSurface,
    required this.accentBorder,
  });

  factory CadenceModePalette.fromColorScheme(
    ColorScheme scheme,
    SessionMode mode,
  ) {
    return switch (mode) {
      SessionMode.solo => CadenceModePalette(
          accent: scheme.primary,
          onAccent: scheme.onPrimary,
          accentSoft: scheme.primary,
          accentSurface: scheme.primaryContainer,
          onAccentSurface: scheme.onPrimaryContainer,
          accentBorder: scheme.outlineVariant,
        ),
      SessionMode.duoPrivate => CadenceModePalette(
          accent: scheme.tertiary,
          onAccent: scheme.onTertiary,
          accentSoft: scheme.tertiary,
          accentSurface: scheme.tertiaryContainer,
          onAccentSurface: scheme.onTertiaryContainer,
          accentBorder: scheme.tertiary.withValues(alpha: 0.35),
        ),
      SessionMode.partyRoom => CadenceModePalette(
          accent: scheme.secondary,
          onAccent: scheme.onSecondary,
          accentSoft: scheme.secondary,
          accentSurface: scheme.secondaryContainer,
          onAccentSurface: scheme.onSecondaryContainer,
          accentBorder: scheme.secondary.withValues(alpha: 0.35),
        ),
    };
  }

  /// Light-mode static defaults derived from the classic Material 3 seed.
  static final ColorScheme _lightReferenceScheme = ColorScheme.fromSeed(
    seedColor: kCadenceSeedColor,
    brightness: Brightness.light,
  );

  static CadenceModePalette get solo =>
      CadenceModePalette.fromColorScheme(_lightReferenceScheme, SessionMode.solo);

  static CadenceModePalette get duoPrivate => CadenceModePalette.fromColorScheme(
        _lightReferenceScheme,
        SessionMode.duoPrivate,
      );

  static CadenceModePalette get partyRoom => CadenceModePalette.fromColorScheme(
        _lightReferenceScheme,
        SessionMode.partyRoom,
      );

  static CadenceModePalette forMode(
    SessionMode mode, {
    ColorScheme? colorScheme,
    Brightness brightness = Brightness.light,
  }) {
    final scheme = colorScheme ??
        ColorScheme.fromSeed(
          seedColor: kCadenceSeedColor,
          brightness: brightness,
        );
    return CadenceModePalette.fromColorScheme(scheme, mode);
  }

  static CadenceModePalette lerp(
    CadenceModePalette a,
    CadenceModePalette b,
    double t,
  ) {
    return CadenceModePalette(
      accent: Color.lerp(a.accent, b.accent, t)!,
      onAccent: Color.lerp(a.onAccent, b.onAccent, t)!,
      accentSoft: Color.lerp(a.accentSoft, b.accentSoft, t)!,
      accentSurface: Color.lerp(a.accentSurface, b.accentSurface, t)!,
      onAccentSurface: Color.lerp(a.onAccentSurface, b.onAccentSurface, t)!,
      accentBorder: Color.lerp(a.accentBorder, b.accentBorder, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CadenceModePalette &&
        other.accent == accent &&
        other.onAccent == onAccent &&
        other.accentSoft == accentSoft &&
        other.accentSurface == accentSurface &&
        other.onAccentSurface == onAccentSurface &&
        other.accentBorder == accentBorder;
  }

  @override
  int get hashCode => Object.hash(
        accent,
        onAccent,
        accentSoft,
        accentSurface,
        onAccentSurface,
        accentBorder,
      );
}

/// Cadence Material 3 semantic design tokens (`ThemeExtension`).
///
/// All surface, border, and text roles derive directly from the active
/// `ColorScheme` so Light and Dark modes stay native, crisp, and WCAG-readable.
/// Video player HUD overlays over pure black video keep explicit light-on-dark
/// scrim tokens (`videoHudSurface`, `videoHudForeground`).
@immutable
class CadenceTokens extends ThemeExtension<CadenceTokens> {
  final Brightness brightness;
  final Color surfaceCinema;
  final Color surfaceCanvas;
  final Color surfacePanel;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceInput;
  final Color overlayHud;
  final Color overlayHudStrong;
  final Color videoHudForeground;
  final Color videoHudSecondary;
  final Color videoHudBorder;
  final Color borderSubtle;
  final Color borderDefault;
  final Color borderFocus;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textOnAccent;
  final Color semanticSuccess;
  final Color semanticWarning;
  final Color semanticDanger;
  final Color semanticInfo;
  final CadenceModePalette modePalette;
  final double radiusSm;
  final double radiusControl;
  final double radiusCard;
  final double radiusSheet;
  final double radiusPill;

  const CadenceTokens({
    required this.brightness,
    required this.surfaceCinema,
    required this.surfaceCanvas,
    required this.surfacePanel,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceInput,
    required this.overlayHud,
    required this.overlayHudStrong,
    required this.videoHudForeground,
    required this.videoHudSecondary,
    required this.videoHudBorder,
    required this.borderSubtle,
    required this.borderDefault,
    required this.borderFocus,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textOnAccent,
    required this.semanticSuccess,
    required this.semanticWarning,
    required this.semanticDanger,
    required this.semanticInfo,
    required this.modePalette,
    this.radiusSm = 8,
    this.radiusControl = 12,
    this.radiusCard = 16,
    this.radiusSheet = 24,
    this.radiusPill = 999,
  });

  factory CadenceTokens.fromColorScheme(
    ColorScheme scheme,
    SessionMode mode,
  ) {
    final isDark = scheme.brightness == Brightness.dark;
    final palette = CadenceModePalette.fromColorScheme(scheme, mode);

    return CadenceTokens(
      brightness: scheme.brightness,
      surfaceCinema: const Color(0xFF000000),
      surfaceCanvas: scheme.surface,
      surfacePanel: scheme.surfaceContainerLow,
      surfaceCard: scheme.surfaceContainerLow,
      surfaceElevated: scheme.surfaceContainerHigh,
      surfaceInput: scheme.surfaceContainerHighest,
      overlayHud: const Color(0xAD000000),
      overlayHudStrong: const Color(0xD9121318),
      videoHudForeground: const Color(0xFFFFFFFF),
      videoHudSecondary: const Color(0xCCFFFFFF),
      videoHudBorder: const Color(0x33FFFFFF),
      borderSubtle: scheme.outlineVariant,
      borderDefault: scheme.outline,
      borderFocus: scheme.primary,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      textMuted: scheme.onSurfaceVariant.withValues(alpha: 0.76),
      textOnAccent: palette.onAccent,
      semanticSuccess:
          isDark ? const Color(0xFF6DD58C) : const Color(0xFF1B7F4B),
      semanticWarning:
          isDark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00),
      semanticDanger: scheme.error,
      semanticInfo: scheme.primary,
      modePalette: palette,
    );
  }

  factory CadenceTokens.light(SessionMode mode) => CadenceTokens.fromColorScheme(
        ColorScheme.fromSeed(
          seedColor: kCadenceSeedColor,
          brightness: Brightness.light,
        ),
        mode,
      );

  factory CadenceTokens.dark(SessionMode mode) => CadenceTokens.fromColorScheme(
        ColorScheme.fromSeed(
          seedColor: kCadenceSeedColor,
          brightness: Brightness.dark,
        ),
        mode,
      );

  /// Smooth theme transition timing for Solo <-> Duo <-> Party switching.
  static const Duration modeTransitionDuration = Duration(milliseconds: 280);
  static const Curve modeTransitionCurve = Curves.easeOutCubic;

  /// Enforced tabular figures for timestamps, room codes, barrier counts & rates.
  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  /// Curated 8-color Party Room member identity palette.
  static const List<Color> partyMemberColors = [
    Color(0xFF26A69A),
    Color(0xFFEF7E56),
    Color(0xFF5C8CE6),
    Color(0xFFD6A43A),
    Color(0xFF9C7CE0),
    Color(0xFF5FB86B),
    Color(0xFFDC6B8A),
    Color(0xFF4CA7C2),
  ];

  /// Top protective scrim gradient for readability over bright video frames.
  static const LinearGradient scrimTop = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xB3000000), Color(0x00000000)],
  );

  /// Bottom protective scrim gradient for playback controls over video frames.
  static const LinearGradient scrimBottom = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xCC000000), Color(0x00000000)],
  );

  @override
  CadenceTokens copyWith({
    Brightness? brightness,
    Color? surfaceCinema,
    Color? surfaceCanvas,
    Color? surfacePanel,
    Color? surfaceCard,
    Color? surfaceElevated,
    Color? surfaceInput,
    Color? overlayHud,
    Color? overlayHudStrong,
    Color? videoHudForeground,
    Color? videoHudSecondary,
    Color? videoHudBorder,
    Color? borderSubtle,
    Color? borderDefault,
    Color? borderFocus,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textOnAccent,
    Color? semanticSuccess,
    Color? semanticWarning,
    Color? semanticDanger,
    Color? semanticInfo,
    CadenceModePalette? modePalette,
    double? radiusSm,
    double? radiusControl,
    double? radiusCard,
    double? radiusSheet,
    double? radiusPill,
  }) {
    return CadenceTokens(
      brightness: brightness ?? this.brightness,
      surfaceCinema: surfaceCinema ?? this.surfaceCinema,
      surfaceCanvas: surfaceCanvas ?? this.surfaceCanvas,
      surfacePanel: surfacePanel ?? this.surfacePanel,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceInput: surfaceInput ?? this.surfaceInput,
      overlayHud: overlayHud ?? this.overlayHud,
      overlayHudStrong: overlayHudStrong ?? this.overlayHudStrong,
      videoHudForeground: videoHudForeground ?? this.videoHudForeground,
      videoHudSecondary: videoHudSecondary ?? this.videoHudSecondary,
      videoHudBorder: videoHudBorder ?? this.videoHudBorder,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderDefault: borderDefault ?? this.borderDefault,
      borderFocus: borderFocus ?? this.borderFocus,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textOnAccent: textOnAccent ?? this.textOnAccent,
      semanticSuccess: semanticSuccess ?? this.semanticSuccess,
      semanticWarning: semanticWarning ?? this.semanticWarning,
      semanticDanger: semanticDanger ?? this.semanticDanger,
      semanticInfo: semanticInfo ?? this.semanticInfo,
      modePalette: modePalette ?? this.modePalette,
      radiusSm: radiusSm ?? this.radiusSm,
      radiusControl: radiusControl ?? this.radiusControl,
      radiusCard: radiusCard ?? this.radiusCard,
      radiusSheet: radiusSheet ?? this.radiusSheet,
      radiusPill: radiusPill ?? this.radiusPill,
    );
  }

  @override
  CadenceTokens lerp(ThemeExtension<CadenceTokens>? other, double t) {
    if (other is! CadenceTokens) return this;
    return CadenceTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      surfaceCinema: Color.lerp(surfaceCinema, other.surfaceCinema, t)!,
      surfaceCanvas: Color.lerp(surfaceCanvas, other.surfaceCanvas, t)!,
      surfacePanel: Color.lerp(surfacePanel, other.surfacePanel, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceInput: Color.lerp(surfaceInput, other.surfaceInput, t)!,
      overlayHud: Color.lerp(overlayHud, other.overlayHud, t)!,
      overlayHudStrong:
          Color.lerp(overlayHudStrong, other.overlayHudStrong, t)!,
      videoHudForeground:
          Color.lerp(videoHudForeground, other.videoHudForeground, t)!,
      videoHudSecondary:
          Color.lerp(videoHudSecondary, other.videoHudSecondary, t)!,
      videoHudBorder: Color.lerp(videoHudBorder, other.videoHudBorder, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderDefault: Color.lerp(borderDefault, other.borderDefault, t)!,
      borderFocus: Color.lerp(borderFocus, other.borderFocus, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textOnAccent: Color.lerp(textOnAccent, other.textOnAccent, t)!,
      semanticSuccess: Color.lerp(semanticSuccess, other.semanticSuccess, t)!,
      semanticWarning: Color.lerp(semanticWarning, other.semanticWarning, t)!,
      semanticDanger: Color.lerp(semanticDanger, other.semanticDanger, t)!,
      semanticInfo: Color.lerp(semanticInfo, other.semanticInfo, t)!,
      modePalette: CadenceModePalette.lerp(modePalette, other.modePalette, t),
      radiusSm: lerpDouble(radiusSm, other.radiusSm, t)!,
      radiusControl: lerpDouble(radiusControl, other.radiusControl, t)!,
      radiusCard: lerpDouble(radiusCard, other.radiusCard, t)!,
      radiusSheet: lerpDouble(radiusSheet, other.radiusSheet, t)!,
      radiusPill: lerpDouble(radiusPill, other.radiusPill, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CadenceTokens &&
        other.brightness == brightness &&
        other.surfaceCinema == surfaceCinema &&
        other.surfaceCanvas == surfaceCanvas &&
        other.surfacePanel == surfacePanel &&
        other.surfaceCard == surfaceCard &&
        other.surfaceElevated == surfaceElevated &&
        other.surfaceInput == surfaceInput &&
        other.overlayHud == overlayHud &&
        other.overlayHudStrong == overlayHudStrong &&
        other.videoHudForeground == videoHudForeground &&
        other.videoHudSecondary == videoHudSecondary &&
        other.videoHudBorder == videoHudBorder &&
        other.borderSubtle == borderSubtle &&
        other.borderDefault == borderDefault &&
        other.borderFocus == borderFocus &&
        other.textPrimary == textPrimary &&
        other.textSecondary == textSecondary &&
        other.textMuted == textMuted &&
        other.textOnAccent == textOnAccent &&
        other.semanticSuccess == semanticSuccess &&
        other.semanticWarning == semanticWarning &&
        other.semanticDanger == semanticDanger &&
        other.semanticInfo == semanticInfo &&
        other.modePalette == modePalette &&
        other.radiusSm == radiusSm &&
        other.radiusControl == radiusControl &&
        other.radiusCard == radiusCard &&
        other.radiusSheet == radiusSheet &&
        other.radiusPill == radiusPill;
  }

  @override
  int get hashCode => Object.hashAll([
        brightness,
        surfaceCinema,
        surfaceCanvas,
        surfacePanel,
        surfaceCard,
        surfaceElevated,
        surfaceInput,
        overlayHud,
        overlayHudStrong,
        videoHudForeground,
        videoHudSecondary,
        videoHudBorder,
        borderSubtle,
        borderDefault,
        borderFocus,
        textPrimary,
        textSecondary,
        textMuted,
        textOnAccent,
        semanticSuccess,
        semanticWarning,
        semanticDanger,
        semanticInfo,
        modePalette,
        radiusSm,
        radiusControl,
        radiusCard,
        radiusSheet,
        radiusPill,
      ]);
}

/// Clean Material 3 typography & tabular-figure formatting helpers.
abstract final class CadenceTypography {
  static const List<String> fontFallback = [
    'Segoe UI Variable',
    'Segoe UI',
    'Microsoft YaHei UI',
    'SF Pro Text',
    'PingFang SC',
    'Roboto',
    'Noto Sans CJK SC',
  ];

  static TextStyle displayPage(CadenceTokens t) => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        height: 1.28,
        letterSpacing: -0.2,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleCard(CadenceTokens t) => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.35,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleSection(CadenceTokens t) => TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w600,
        height: 1.35,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle bodyPrimary(CadenceTokens t) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.50,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle bodyCompact(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        height: 1.40,
        color: color ?? t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelCaption(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        height: 1.35,
        color: color ?? t.textSecondary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelMicro(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        height: 1.28,
        color: color ?? t.textMuted,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle codeDisplay(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 1.20,
        letterSpacing: 3.6,
        color: color ?? t.textPrimary,
        fontFeatures: CadenceTokens.tabularFeatures,
        fontFamilyFallback: fontFallback,
      );

  /// Enforces `FontFeature.tabularFigures()` on numeric indicators.
  static TextStyle tabular(TextStyle base) => base.copyWith(
        fontFeatures: CadenceTokens.tabularFeatures,
      );

  /// Formats playback duration as `MM:SS` or `HH:MM:SS`.
  static String formatDuration(Duration duration) {
    final safe = duration.isNegative ? Duration.zero : duration;
    final totalSeconds = safe.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${two(hours)}:${two(minutes)}:${two(seconds)}';
    }
    return '${two(minutes)}:${two(seconds)}';
  }

  /// Groups a 6-character pairing/room code as `482 910` for zero misreads.
  static String formatRoomCode(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (cleaned.length <= 3) return cleaned;
    if (cleaned.length == 6) {
      return '${cleaned.substring(0, 3)} ${cleaned.substring(3)}';
    }
    return cleaned;
  }

  /// Parses `#RRGGBB` or deterministically maps into the curated 8-color palette.
  static Color memberColorFor(String hexOrSeed) {
    final cleaned = hexOrSeed.trim().replaceFirst('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse('FF$cleaned', radix: 16);
      if (parsed != null) return Color(parsed);
    }
    final hash = hexOrSeed.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    return CadenceTokens
        .partyMemberColors[hash.abs() % CadenceTokens.partyMemberColors.length];
  }
}

/// Builds a clean native Flutter Material 3 `ThemeData` from `ColorScheme.fromSeed`.
ThemeData buildCadenceTheme(
  SessionMode mode, {
  Brightness brightness = Brightness.light,
  Color seedColor = kCadenceSeedColor,
}) {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: brightness,
  );
  final tokens = CadenceTokens.fromColorScheme(colorScheme, mode);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    extensions: [tokens],
    appBarTheme: const AppBarTheme(
      centerTitle: false,
      scrolledUnderElevation: 1,
    ),
    cardTheme: const CardThemeData(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colorScheme.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      showDragHandle: true,
    ),
  );
}

/// Builds the classic Material 3 Light theme for [mode].
ThemeData buildCadenceLightTheme([SessionMode mode = SessionMode.solo]) =>
    buildCadenceTheme(mode, brightness: Brightness.light);

/// Builds the classic Material 3 Dark theme for [mode].
ThemeData buildCadenceDarkTheme([SessionMode mode = SessionMode.solo]) =>
    buildCadenceTheme(mode, brightness: Brightness.dark);

/// Smoothly interpolates `CadenceTokens` when switching session modes while
/// automatically respecting the active Light/Dark brightness and preserving
/// descendant video playback subtrees.
class CadenceModeTheme extends StatelessWidget {
  final SessionMode mode;
  final Widget child;

  const CadenceModeTheme({
    super.key,
    required this.mode,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return AnimatedTheme(
      data: buildCadenceTheme(mode, brightness: brightness),
      duration: CadenceTokens.modeTransitionDuration,
      curve: CadenceTokens.modeTransitionCurve,
      child: child,
    );
  }
}

/// Shorthand accessor for `CadenceTokens` from `BuildContext`.
extension CadenceThemeContext on BuildContext {
  CadenceTokens get cadence {
    final existing = Theme.of(this).extension<CadenceTokens>();
    if (existing != null) return existing;
    return CadenceTokens.fromColorScheme(
      Theme.of(this).colorScheme,
      SessionMode.solo,
    );
  }
}
