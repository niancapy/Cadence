import 'dart:ui' show FontFeature, lerpDouble;

import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol/ws_models.dart';
import 'material_compat.dart';

/// Apple HIG System Blue seed color for the Cadence visual system.
const Color kCadenceSeedColor = Color(0xFF007AFF);

/// Poster wall grid density preference shared across Discovery and Settings.
enum CadenceGridDensity {
  compact,
  comfortable,
  spacious;

  String get label => switch (this) {
        CadenceGridDensity.compact => '紧凑',
        CadenceGridDensity.comfortable => '舒适',
        CadenceGridDensity.spacious => '宽松',
      };

  static CadenceGridDensity parse(String? raw) => switch (raw) {
        'compact' => CadenceGridDensity.compact,
        'spacious' => CadenceGridDensity.spacious,
        _ => CadenceGridDensity.comfortable,
      };
}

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

  /// Cycles cleanly between System -> Dark -> Light -> System.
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
        ThemeMode.light => '明亮',
        ThemeMode.dark => '暗黑',
      };

  String get toggleTooltip => switch (_themeMode) {
        ThemeMode.system => '主题：跟随系统（点击切换暗黑）',
        ThemeMode.dark => '主题：暗黑（点击切换明亮）',
        ThemeMode.light => '主题：明亮（点击跟随系统）',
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

/// Builds an Apple HIG inspired [ColorScheme] with crisp Light (`#F2F2F7` /
/// `#FFFFFF`) and OLED Dark (`#000000` / `#1C1C1E` / `#2C2C2E`) layering,
/// restrained Apple System Blue primary accent, and iOS System Red error role.
ColorScheme buildCadenceColorScheme({
  required Brightness brightness,
  Color seedColor = kCadenceSeedColor,
}) {
  final base = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: brightness,
  );
  if (brightness == Brightness.dark) {
    return base.copyWith(
      primary: const Color(0xFF0A84FF),
      onPrimary: const Color(0xFFFFFFFF),
      primaryContainer: const Color(0xFF112A4A),
      onPrimaryContainer: const Color(0xFF8CC3FF),
      secondary: const Color(0xFF5E5CE6),
      onSecondary: const Color(0xFFFFFFFF),
      secondaryContainer: const Color(0xFF1E1D4B),
      onSecondaryContainer: const Color(0xFFB8B7FF),
      tertiary: const Color(0xFFFF375F),
      onTertiary: const Color(0xFFFFFFFF),
      tertiaryContainer: const Color(0xFF471221),
      onTertiaryContainer: const Color(0xFFFFB2C2),
      surface: const Color(0xFF000000),
      surfaceContainerLowest: const Color(0xFF000000),
      surfaceContainerLow: const Color(0xFF1C1C1E),
      surfaceContainer: const Color(0xFF2C2C2E),
      surfaceContainerHigh: const Color(0xFF3A3A3C),
      surfaceContainerHighest: const Color(0xFF48484A),
      onSurface: const Color(0xFFFFFFFF),
      onSurfaceVariant: const Color(0xFF98989D),
      outline: const Color(0xFF636366),
      outlineVariant: const Color(0xFF38383A),
      error: const Color(0xFFFF453A),
      onError: const Color(0xFFFFFFFF),
      errorContainer: const Color(0xFF481715),
      onErrorContainer: const Color(0xFFFFB4AE),
    );
  }
  return base.copyWith(
    primary: const Color(0xFF007AFF),
    onPrimary: const Color(0xFFFFFFFF),
    primaryContainer: const Color(0xFFE5F1FF),
    onPrimaryContainer: const Color(0xFF004A99),
    secondary: const Color(0xFF5856D6),
    onSecondary: const Color(0xFFFFFFFF),
    secondaryContainer: const Color(0xFFECEBFF),
    onSecondaryContainer: const Color(0xFF2D2B8F),
    tertiary: const Color(0xFFFF2D55),
    onTertiary: const Color(0xFFFFFFFF),
    tertiaryContainer: const Color(0xFFFFE5EB),
    onTertiaryContainer: const Color(0xFF8C0D2A),
    surface: const Color(0xFFF2F2F7),
    surfaceContainerLowest: const Color(0xFFFFFFFF),
    surfaceContainerLow: const Color(0xFFFFFFFF),
    surfaceContainer: const Color(0xFFE5E5EA),
    surfaceContainerHigh: const Color(0xFFD1D1D6),
    surfaceContainerHighest: const Color(0xFFC7C7CC),
    onSurface: const Color(0xFF000000),
    onSurfaceVariant: const Color(0xFF6C6C70),
    outline: const Color(0xFFAEAEB2),
    outlineVariant: const Color(0xFFC6C6C8),
    error: const Color(0xFFFF3B30),
    onError: const Color(0xFFFFFFFF),
    errorContainer: const Color(0xFFFFE8E6),
    onErrorContainer: const Color(0xFFB31B12),
  );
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
          accentBorder: scheme.tertiary.withValues(alpha: 0.28),
        ),
      SessionMode.partyRoom => CadenceModePalette(
          accent: scheme.secondary,
          onAccent: scheme.onSecondary,
          accentSoft: scheme.secondary,
          accentSurface: scheme.secondaryContainer,
          onAccentSurface: scheme.onSecondaryContainer,
          accentBorder: scheme.secondary.withValues(alpha: 0.28),
        ),
    };
  }

  static final ColorScheme _lightReferenceScheme = buildCadenceColorScheme(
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
    final scheme = colorScheme ?? buildCadenceColorScheme(brightness: brightness);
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
/// Unified radius ladder: small control 10px, card 16px, dialog/sheet 20px,
/// pill 999px. Motion: 220ms `Curves.easeOutCubic`.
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
    this.radiusSm = 10,
    this.radiusControl = 10,
    this.radiusCard = 16,
    this.radiusSheet = 20,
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
      surfacePanel: isDark
          ? const Color(0xFF161618)
          : const Color(0xFFF9F9FB),
      surfaceCard: scheme.surfaceContainerLow,
      surfaceElevated: isDark
          ? scheme.surfaceContainerHigh
          : scheme.surfaceContainerLowest,
      surfaceInput: scheme.surfaceContainer,
      overlayHud: const Color(0xB80B0C10),
      overlayHudStrong: const Color(0xE6141418),
      videoHudForeground: const Color(0xFFFFFFFF),
      videoHudSecondary: const Color(0xC8FFFFFF),
      videoHudBorder: const Color(0x28FFFFFF),
      borderSubtle: scheme.outlineVariant,
      borderDefault: scheme.outline,
      borderFocus: scheme.primary,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      textMuted: scheme.onSurfaceVariant.withValues(alpha: 0.72),
      textOnAccent: palette.onAccent,
      semanticSuccess:
          isDark ? const Color(0xFF30D158) : const Color(0xFF34C759),
      semanticWarning:
          isDark ? const Color(0xFFFF9F0A) : const Color(0xFFFF9500),
      semanticDanger: scheme.error,
      semanticInfo: scheme.primary,
      modePalette: palette,
    );
  }

  /// Hairline separator thickness matching Apple HIG `0.5px` rule.
  static const double hairlineWidth = 0.5;

  factory CadenceTokens.light(SessionMode mode) => CadenceTokens.fromColorScheme(
        buildCadenceColorScheme(brightness: Brightness.light),
        mode,
      );

  factory CadenceTokens.dark(SessionMode mode) => CadenceTokens.fromColorScheme(
        buildCadenceColorScheme(brightness: Brightness.dark),
        mode,
      );

  /// Refined transition timing (220ms easeOutCubic).
  static const Duration modeTransitionDuration = Duration(milliseconds: 220);
  static const Curve modeTransitionCurve = Curves.easeOutCubic;

  /// Enforced tabular figures for timestamps, room codes, counts & speeds.
  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  /// Curated 8-color Party Room member identity palette.
  static const List<Color> partyMemberColors = [
    Color(0xFF3E9C94),
    Color(0xFFD67B5A),
    Color(0xFF5D87CE),
    Color(0xFFC89B3C),
    Color(0xFF8C73C9),
    Color(0xFF5BA867),
    Color(0xFFCA6B85),
    Color(0xFF4B9BB2),
  ];

  /// Subtle top protective gradient for cinema HUD over bright video frames.
  static const LinearGradient scrimTop = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xAD000000), Color(0x00000000)],
  );

  /// Subtle bottom protective gradient for cinema controls over video frames.
  static const LinearGradient scrimBottom = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xC8000000), Color(0x00000000)],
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

/// Apple HIG typography ladder & tabular-figure formatting helpers.
abstract final class CadenceTypography {
  static const List<String> fontFallback = [
    'SF Pro Display',
    'SF Pro Text',
    'PingFang SC',
    'Segoe UI Variable',
    'Segoe UI',
    'Microsoft YaHei UI',
    'Roboto',
    'Noto Sans CJK SC',
  ];

  static TextStyle largeTitle(CadenceTokens t, {bool compact = false}) =>
      TextStyle(
        fontSize: compact ? 22 : 28,
        fontWeight: FontWeight.w700,
        height: 1.20,
        letterSpacing: compact ? -0.35 : -0.5,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle title2(CadenceTokens t) => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        height: 1.24,
        letterSpacing: -0.35,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle headline(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.30,
        letterSpacing: -0.2,
        color: color ?? t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle subhead(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w400,
        height: 1.40,
        color: color ?? t.textSecondary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle footnote(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.36,
        color: color ?? t.textSecondary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle displayPage(CadenceTokens t) => TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 1.20,
        letterSpacing: -0.5,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleCard(CadenceTokens t) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.30,
        letterSpacing: -0.2,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleSection(CadenceTokens t) => TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        height: 1.32,
        letterSpacing: -0.15,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle bodyPrimary(CadenceTokens t) => TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle bodyCompact(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        height: 1.38,
        color: color ?? t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelCaption(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.36,
        color: color ?? t.textSecondary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelMicro(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        height: 1.25,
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

  static TextTheme buildTextTheme(ColorScheme scheme) {
    final onSurface = scheme.onSurface;
    final onVariant = scheme.onSurfaceVariant;
    return TextTheme(
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 1.20,
        letterSpacing: -0.5,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      headlineSmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        height: 1.24,
        letterSpacing: -0.35,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.26,
        letterSpacing: -0.3,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      titleMedium: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.30,
        letterSpacing: -0.2,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      titleSmall: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.32,
        letterSpacing: -0.15,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      bodyLarge: TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      bodyMedium: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w400,
        height: 1.44,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      bodySmall: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.38,
        color: onVariant,
        fontFamilyFallback: fontFallback,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.28,
        color: onSurface,
        fontFamilyFallback: fontFallback,
      ),
      labelMedium: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        height: 1.28,
        color: onVariant,
        fontFamilyFallback: fontFallback,
      ),
      labelSmall: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        height: 1.24,
        color: onVariant,
        fontFamilyFallback: fontFallback,
      ),
    );
  }
}

/// Builds a refined, restrained Material 3 `ThemeData`.
ThemeData buildCadenceTheme(
  SessionMode mode, {
  Brightness brightness = Brightness.light,
  Color seedColor = kCadenceSeedColor,
}) {
  final colorScheme = buildCadenceColorScheme(
    brightness: brightness,
    seedColor: seedColor,
  );
  final tokens = CadenceTokens.fromColorScheme(colorScheme, mode);
  final isDark = brightness == Brightness.dark;

  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(tokens.radiusControl),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: colorScheme.surface,
    textTheme: CadenceTypography.buildTextTheme(colorScheme),
    extensions: [tokens],
    appBarTheme: AppBarTheme(
      backgroundColor: colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      foregroundColor: colorScheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: isDark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 8 : 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSheet),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: isDark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.34),
      dragHandleSize: const Size(36, 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens.radiusSheet),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        shape: controlShape,
        minimumSize: const Size(48, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: CadenceTypography.fontFallback,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: controlShape,
        minimumSize: const Size(48, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        side: BorderSide(
          color: colorScheme.outlineVariant,
          width: CadenceTokens.hairlineWidth,
        ),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontFamilyFallback: CadenceTypography.fontFallback,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: controlShape,
        minimumSize: const Size(48, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: isDark
          ? colorScheme.surfaceContainer
          : colorScheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 8 : 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(controlShape),
        side: WidgetStatePropertyAll(
          BorderSide(
            color: colorScheme.outlineVariant,
            width: CadenceTokens.hairlineWidth,
          ),
        ),
        visualDensity: VisualDensity.comfortable,
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: tokens.surfacePanel,
      indicatorColor: isDark
          ? colorScheme.primary.withValues(alpha: 0.18)
          : colorScheme.primaryContainer,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      selectedIconTheme: IconThemeData(color: colorScheme.primary),
      unselectedIconTheme: IconThemeData(color: colorScheme.onSurfaceVariant),
      selectedLabelTextStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: colorScheme.primary,
        fontFamilyFallback: CadenceTypography.fontFallback,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: colorScheme.onSurfaceVariant,
        fontFamilyFallback: CadenceTypography.fontFallback,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: tokens.surfacePanel,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 56,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: _AppleNavBarIconTheme(
        selectedColor: colorScheme.primary,
        unselectedColor: colorScheme.onSurfaceVariant,
      ),
      labelTextStyle: _AppleNavBarLabelStyle(
        selectedColor: colorScheme.primary,
        unselectedColor: colorScheme.onSurfaceVariant,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colorScheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        borderSide: BorderSide(color: colorScheme.error),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: colorScheme.outlineVariant,
      thickness: CadenceTokens.hairlineWidth,
      space: CadenceTokens.hairlineWidth,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colorScheme.surfaceContainer,
      selectedColor: colorScheme.primaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
      ),
      side: BorderSide.none,
    ),
  );
}

/// Value-equal [WidgetStateProperty] for Apple HIG [NavigationBar] icons so
/// repeated [buildCadenceTheme] calls preserve [ThemeData] equality and never
/// trigger spurious [AnimatedTheme] transitions.
@immutable
class _AppleNavBarIconTheme implements WidgetStateProperty<IconThemeData?> {
  final Color selectedColor;
  final Color unselectedColor;

  const _AppleNavBarIconTheme({
    required this.selectedColor,
    required this.unselectedColor,
  });

  @override
  IconThemeData? resolve(Set<WidgetState> states) {
    final selected = states.contains(WidgetState.selected);
    return IconThemeData(
      size: 24,
      color: selected ? selectedColor : unselectedColor,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _AppleNavBarIconTheme &&
          other.selectedColor == selectedColor &&
          other.unselectedColor == unselectedColor;

  @override
  int get hashCode => Object.hash(selectedColor, unselectedColor);
}

/// Value-equal [WidgetStateProperty] for Apple HIG [NavigationBar] labels so
/// repeated [buildCadenceTheme] calls preserve [ThemeData] equality.
@immutable
class _AppleNavBarLabelStyle implements WidgetStateProperty<TextStyle?> {
  final Color selectedColor;
  final Color unselectedColor;

  const _AppleNavBarLabelStyle({
    required this.selectedColor,
    required this.unselectedColor,
  });

  @override
  TextStyle? resolve(Set<WidgetState> states) {
    final selected = states.contains(WidgetState.selected);
    return TextStyle(
      fontSize: 11.5,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? selectedColor : unselectedColor,
      fontFamilyFallback: CadenceTypography.fontFallback,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _AppleNavBarLabelStyle &&
          other.selectedColor == selectedColor &&
          other.unselectedColor == unselectedColor;

  @override
  int get hashCode => Object.hash(selectedColor, unselectedColor);
}

/// Builds the refined Material 3 Light theme for [mode].
ThemeData buildCadenceLightTheme([SessionMode mode = SessionMode.solo]) =>
    buildCadenceTheme(mode, brightness: Brightness.light);

/// Builds the refined Material 3 Dark theme for [mode].
ThemeData buildCadenceDarkTheme([SessionMode mode = SessionMode.solo]) =>
    buildCadenceTheme(mode, brightness: Brightness.dark);

/// Subtle interactive hover container for desktop mouse feedback using pure
/// Material 3 tonal layering (gentle lift & soft shadow without hard borders).
class CadenceHoverSurface extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? hoverBackgroundColor;
  final Color? borderColor;
  final Color? hoverBorderColor;
  final bool showBorder;
  final bool enableScale;

  const CadenceHoverSurface({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = 16,
    this.backgroundColor,
    this.hoverBackgroundColor,
    this.borderColor,
    this.hoverBorderColor,
    this.showBorder = false,
    this.enableScale = true,
  });

  @override
  State<CadenceHoverSurface> createState() => _CadenceHoverSurfaceState();
}

class _CadenceHoverSurfaceState extends State<CadenceHoverSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = widget.backgroundColor ?? colorScheme.surfaceContainerLow;
    final activeBg = widget.hoverBackgroundColor ??
        (isDark
            ? colorScheme.surfaceContainer
            : colorScheme.surfaceContainerLowest);
    final baseBorder = widget.borderColor ??
        (widget.showBorder ? colorScheme.outlineVariant : Colors.transparent);
    final activeBorder = widget.hoverBorderColor ??
        (widget.showBorder
            ? colorScheme.primary.withValues(alpha: isDark ? 0.45 : 0.34)
            : colorScheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.65));
    final radius = BorderRadius.circular(widget.borderRadius);

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        scale: (_hovered && widget.enableScale && widget.onTap != null)
            ? 1.012
            : 1.0,
        duration: CadenceTokens.modeTransitionDuration,
        curve: CadenceTokens.modeTransitionCurve,
        child: AnimatedContainer(
          duration: CadenceTokens.modeTransitionDuration,
          curve: CadenceTokens.modeTransitionCurve,
          decoration: BoxDecoration(
            color: _hovered && widget.onTap != null ? activeBg : bg,
            borderRadius: radius,
            border: widget.showBorder || (_hovered && widget.onTap != null)
                ? Border.all(
                    color: _hovered && widget.onTap != null
                        ? activeBorder
                        : baseBorder,
                    width: CadenceTokens.hairlineWidth,
                  )
                : null,
            boxShadow: _hovered && widget.onTap != null
                ? [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: isDark ? 0.30 : 0.08),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : const [],
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: widget.onTap != null
                ? InkWell(
                    onTap: widget.onTap,
                    borderRadius: radius,
                    child: widget.child,
                  )
                : widget.child,
          ),
        ),
      ),
    );
  }
}

/// Translucent frosted Apple HIG surface colors for floating reader and
/// co-read HUD capsules in both Light and Dark themes.
abstract final class CadenceHudSurface {
  static Color capsuleFill(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
          ? scheme.surfaceContainerLow.withValues(alpha: 0.84)
          : scheme.surfaceContainerLowest.withValues(alpha: 0.86);

  static Color subtleBorder(ColorScheme scheme) =>
      scheme.outlineVariant.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.72 : 0.80,
      );

  static List<BoxShadow> capsuleShadow(ColorScheme scheme) => [
        BoxShadow(
          color: Colors.black.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.40 : 0.10,
          ),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ];
}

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

/// Computes extra bottom clearance needed beyond what an ancestor `SafeArea`
/// (`MediaQuery.paddingOf(context).bottom`) already reserves, ensuring modal
/// sheets, drawers, and controls clear Android 3-button navigation bars
/// (`viewPadding.bottom`) and soft keyboards (`viewInsets.bottom`) without
/// double-counting.
double cadenceExtraBottomClearance(
  BuildContext context, {
  bool includeKeyboard = true,
}) {
  final mq = MediaQuery.of(context);
  final handledBySafeArea = mq.padding.bottom;
  final navBar = mq.viewPadding.bottom;
  final requiredBottom = includeKeyboard
      ? (mq.viewInsets.bottom > navBar ? mq.viewInsets.bottom : navBar)
      : navBar;
  final extra = requiredBottom - handledBySafeArea;
  return extra > 0 ? extra : 0;
}

/// Restrained paper backdrop choices for the comic reader canvas.
enum ComicPaperTheme {
  followTheme,
  pureWhite,
  warmSepia,
  pureBlack;

  String get label => switch (this) {
        ComicPaperTheme.followTheme => '跟随主题',
        ComicPaperTheme.pureWhite => '纯白',
        ComicPaperTheme.warmSepia => '护眼米黄',
        ComicPaperTheme.pureBlack => '纯黑',
      };

  Color resolveBackgroundColor(ColorScheme scheme) => switch (this) {
        ComicPaperTheme.followTheme => scheme.brightness == Brightness.dark
            ? const Color(0xFF000000)
            : const Color(0xFFF2F2F7),
        ComicPaperTheme.pureWhite => const Color(0xFFFFFFFF),
        ComicPaperTheme.warmSepia => const Color(0xFFF5EFE0),
        ComicPaperTheme.pureBlack => const Color(0xFF000000),
      };

  bool isDarkSurface(ColorScheme scheme) => switch (this) {
        ComicPaperTheme.followTheme => scheme.brightness == Brightness.dark,
        ComicPaperTheme.pureWhite => false,
        ComicPaperTheme.warmSepia => false,
        ComicPaperTheme.pureBlack => true,
      };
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
