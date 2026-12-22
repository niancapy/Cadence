import 'dart:ui' show FontFeature, lerpDouble;

import '../core/protocol/ws_models.dart';
import 'material_compat.dart';

/// Three-mode micro-accent palette defined by `docs/design/DESIGN.md`.
///
/// Solo uses Silver Mist (`#E6E4DF`) + tool sage (`#8FA89B`).
/// Private Duo uses Warm Ember (`#E08A7B`) + soft apricot (`#F4B8A8`).
/// Party Room uses Signal Jade (`#4CC9B0`) + cool mint (`#86DFCD`).
@immutable
class CadenceModePalette {
  final Color accent;
  final Color accentSoft;
  final Color accentSurface;
  final Color accentBorder;

  const CadenceModePalette({
    required this.accent,
    required this.accentSoft,
    required this.accentSurface,
    required this.accentBorder,
  });

  static const solo = CadenceModePalette(
    accent: Color(0xFFE6E4DF),
    accentSoft: Color(0xFF8FA89B),
    accentSurface: Color(0x1AE6E4DF),
    accentBorder: Color(0x2EE6E4DF),
  );

  static const duoPrivate = CadenceModePalette(
    accent: Color(0xFFE08A7B),
    accentSoft: Color(0xFFF4B8A8),
    accentSurface: Color(0x29E08A7B),
    accentBorder: Color(0x5CE08A7B),
  );

  static const partyRoom = CadenceModePalette(
    accent: Color(0xFF4CC9B0),
    accentSoft: Color(0xFF86DFCD),
    accentSurface: Color(0x264CC9B0),
    accentBorder: Color(0x574CC9B0),
  );

  static CadenceModePalette forMode(SessionMode mode) => switch (mode) {
        SessionMode.solo => solo,
        SessionMode.duoPrivate => duoPrivate,
        SessionMode.partyRoom => partyRoom,
      };

  static CadenceModePalette lerp(
    CadenceModePalette a,
    CadenceModePalette b,
    double t,
  ) {
    return CadenceModePalette(
      accent: Color.lerp(a.accent, b.accent, t)!,
      accentSoft: Color.lerp(a.accentSoft, b.accentSoft, t)!,
      accentSurface: Color.lerp(a.accentSurface, b.accentSurface, t)!,
      accentBorder: Color.lerp(a.accentBorder, b.accentBorder, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CadenceModePalette &&
        other.accent == accent &&
        other.accentSoft == accentSoft &&
        other.accentSurface == accentSurface &&
        other.accentBorder == accentBorder;
  }

  @override
  int get hashCode =>
      Object.hash(accent, accentSoft, accentSurface, accentBorder);
}

/// Cadence Dark-First Cinema design system tokens (`ThemeExtension`).
@immutable
class CadenceTokens extends ThemeExtension<CadenceTokens> {
  final Color surfaceCinema;
  final Color surfaceCanvas;
  final Color surfacePanel;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceInput;
  final Color overlayHud;
  final Color overlayHudStrong;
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
    required this.surfaceCinema,
    required this.surfaceCanvas,
    required this.surfacePanel,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceInput,
    required this.overlayHud,
    required this.overlayHudStrong,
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
    this.radiusSheet = 20,
    this.radiusPill = 999,
  });

  factory CadenceTokens.dark(SessionMode mode) => CadenceTokens(
        surfaceCinema: const Color(0xFF000000),
        surfaceCanvas: const Color(0xFF0B0C0F),
        surfacePanel: const Color(0xFF121419),
        surfaceCard: const Color(0xFF181B22),
        surfaceElevated: const Color(0xFF20242E),
        surfaceInput: const Color(0xFF14171D),
        overlayHud: const Color(0xBD0B0C0F),
        overlayHudStrong: const Color(0xE00B0C0F),
        borderSubtle: const Color(0x12FFFFFF),
        borderDefault: const Color(0x21FFFFFF),
        borderFocus: const Color(0x57FFFFFF),
        textPrimary: const Color(0xFFF2F1EE),
        textSecondary: const Color(0xFFA4A8B3),
        textMuted: const Color(0xFF747A88),
        textOnAccent: const Color(0xFF0B0C0F),
        semanticSuccess: const Color(0xFF52C997),
        semanticWarning: const Color(0xFFF0B44C),
        semanticDanger: const Color(0xFFE86B6B),
        semanticInfo: const Color(0xFF6BA6E8),
        modePalette: CadenceModePalette.forMode(mode),
      );

  /// 320ms smooth theme transition curve for Solo <-> Duo <-> Party switching.
  static const Duration modeTransitionDuration = Duration(milliseconds: 320);
  static const Curve modeTransitionCurve = Curves.easeOutExpo;

  /// Enforced tabular figures for timestamps, room codes, barrier counts & rates.
  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  /// Curated 8-color mid-low saturation Party Room member palette.
  static const List<Color> partyMemberColors = [
    Color(0xFF6CC4B2),
    Color(0xFFE39C7E),
    Color(0xFF7FAEE8),
    Color(0xFFD8B86A),
    Color(0xFFB89BE0),
    Color(0xFF8CC98A),
    Color(0xFFE38DA2),
    Color(0xFF8EC5D6),
  ];

  /// Top protective scrim gradient for readability over bright frames.
  static const LinearGradient scrimTop = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xB8000000), Color(0x00000000)],
  );

  /// Bottom protective scrim gradient for progress bar and inputs.
  static const LinearGradient scrimBottom = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xD1000000), Color(0x00000000)],
  );

  @override
  CadenceTokens copyWith({
    Color? surfaceCinema,
    Color? surfaceCanvas,
    Color? surfacePanel,
    Color? surfaceCard,
    Color? surfaceElevated,
    Color? surfaceInput,
    Color? overlayHud,
    Color? overlayHudStrong,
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
      surfaceCinema: surfaceCinema ?? this.surfaceCinema,
      surfaceCanvas: surfaceCanvas ?? this.surfaceCanvas,
      surfacePanel: surfacePanel ?? this.surfacePanel,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceInput: surfaceInput ?? this.surfaceInput,
      overlayHud: overlayHud ?? this.overlayHud,
      overlayHudStrong: overlayHudStrong ?? this.overlayHudStrong,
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
      surfaceCinema: Color.lerp(surfaceCinema, other.surfaceCinema, t)!,
      surfaceCanvas: Color.lerp(surfaceCanvas, other.surfaceCanvas, t)!,
      surfacePanel: Color.lerp(surfacePanel, other.surfacePanel, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceInput: Color.lerp(surfaceInput, other.surfaceInput, t)!,
      overlayHud: Color.lerp(overlayHud, other.overlayHud, t)!,
      overlayHudStrong:
          Color.lerp(overlayHudStrong, other.overlayHudStrong, t)!,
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
        other.surfaceCinema == surfaceCinema &&
        other.surfaceCanvas == surfaceCanvas &&
        other.surfacePanel == surfacePanel &&
        other.surfaceCard == surfaceCard &&
        other.surfaceElevated == surfaceElevated &&
        other.surfaceInput == surfaceInput &&
        other.overlayHud == overlayHud &&
        other.overlayHudStrong == overlayHudStrong &&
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
        surfaceCinema,
        surfaceCanvas,
        surfacePanel,
        surfaceCard,
        surfaceElevated,
        surfaceInput,
        overlayHud,
        overlayHudStrong,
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

/// Compact utility type scale & tabular-figure formatting helpers.
abstract final class CadenceTypography {
  static const List<String> fontFallback = [
    'SF Pro Text',
    'PingFang SC',
    'Segoe UI Variable',
    'Segoe UI',
    'Microsoft YaHei UI',
    'Roboto',
    'Noto Sans CJK SC',
  ];

  static TextStyle displayPage(CadenceTokens t) => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.48,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleCard(CadenceTokens t) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.32,
        letterSpacing: -0.17,
        color: t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleSection(CadenceTokens t) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: 0.14,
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
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.40,
        color: color ?? t.textPrimary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelCaption(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.35,
        letterSpacing: 0.12,
        color: color ?? t.textSecondary,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle labelMicro(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.25,
        letterSpacing: 0.22,
        color: color ?? t.textMuted,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle codeDisplay(CadenceTokens t, {Color? color}) => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 1.20,
        letterSpacing: 4.0,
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

/// Builds the complete Material 3 dark cinema `ThemeData` for [mode].
ThemeData buildCadenceTheme(SessionMode mode) {
  final tokens = CadenceTokens.dark(mode);
  final accent = tokens.modePalette.accent;

  final colorScheme = ColorScheme.dark(
    brightness: Brightness.dark,
    primary: accent,
    onPrimary: tokens.textOnAccent,
    secondary: tokens.modePalette.accentSoft,
    onSecondary: tokens.textOnAccent,
    surface: tokens.surfaceCard,
    onSurface: tokens.textPrimary,
    surfaceContainerLowest: tokens.surfaceCanvas,
    surfaceContainerLow: tokens.surfacePanel,
    surfaceContainer: tokens.surfaceCard,
    surfaceContainerHigh: tokens.surfaceElevated,
    outline: tokens.borderDefault,
    outlineVariant: tokens.borderSubtle,
    error: tokens.semanticDanger,
    onError: tokens.textOnAccent,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: tokens.surfaceCanvas,
    canvasColor: tokens.surfaceCanvas,
    dividerColor: tokens.borderSubtle,
    extensions: [tokens],
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.surfaceCanvas,
      foregroundColor: tokens.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: tokens.surfaceCard,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        side: BorderSide(color: tokens.borderSubtle),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        side: BorderSide(color: tokens.borderDefault),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens.radiusSheet),
        ),
        side: BorderSide(color: tokens.borderDefault),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.surfaceElevated,
      contentTextStyle: CadenceTypography.bodyCompact(tokens),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        side: BorderSide(color: tokens.borderDefault),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderDefault),
      ),
      textStyle: CadenceTypography.labelCaption(tokens, color: tokens.textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: tokens.textOnAccent,
        disabledBackgroundColor: tokens.surfaceElevated,
        disabledForegroundColor: tokens.textMuted,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        textStyle: CadenceTypography.bodyCompact(tokens),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusControl),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.textPrimary,
        side: BorderSide(color: tokens.borderDefault),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        textStyle: CadenceTypography.bodyCompact(tokens),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusControl),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: tokens.textSecondary,
        textStyle: CadenceTypography.bodyCompact(tokens),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusSm),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surfaceInput,
      hintStyle: TextStyle(color: tokens.textMuted, fontSize: 13.5),
      labelStyle: TextStyle(color: tokens.textSecondary, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: accent, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.semanticDanger, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.semanticDanger, width: 1.4),
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      activeTrackColor: accent,
      inactiveTrackColor: const Color(0x33FFFFFF),
      thumbColor: accent,
      overlayColor: tokens.modePalette.accentSurface,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
  );
}

/// Smoothly interpolates `CadenceTokens` over 320ms when switching session modes
/// without recreating descendant subtrees (preserving video playback state).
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
    return AnimatedTheme(
      data: buildCadenceTheme(mode),
      duration: CadenceTokens.modeTransitionDuration,
      curve: CadenceTokens.modeTransitionCurve,
      child: child,
    );
  }
}

/// Shorthand accessor for `CadenceTokens` from `BuildContext`.
extension CadenceThemeContext on BuildContext {
  CadenceTokens get cadence =>
      Theme.of(this).extension<CadenceTokens>() ??
      CadenceTokens.dark(SessionMode.solo);
}
