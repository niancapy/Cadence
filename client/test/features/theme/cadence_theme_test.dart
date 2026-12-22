import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Refined Material 3 Theme & CadenceTokens', () {
    test('builds restrained neutral Light and Dark Material 3 hierarchies', () {
      final lightTheme = buildCadenceLightTheme(SessionMode.solo);
      final darkTheme = buildCadenceDarkTheme(SessionMode.solo);

      expect(lightTheme.useMaterial3, isTrue);
      expect(darkTheme.useMaterial3, isTrue);
      expect(lightTheme.brightness, Brightness.light);
      expect(darkTheme.brightness, Brightness.dark);

      // Exact refined neutral surfaces (Light: #F8F9FB / #FFFFFF; Dark: #0F1115 / #171A21 / #1E222B)
      expect(lightTheme.colorScheme.surface, const Color(0xFFF8F9FB));
      expect(lightTheme.colorScheme.surfaceContainerLow, const Color(0xFFFFFFFF));
      expect(darkTheme.colorScheme.surface, const Color(0xFF0F1115));
      expect(darkTheme.colorScheme.surfaceContainerLow, const Color(0xFF171A21));
      expect(darkTheme.colorScheme.surfaceContainer, const Color(0xFF1E222B));

      final lightSolo = lightTheme.extension<CadenceTokens>()!;
      final darkSolo = darkTheme.extension<CadenceTokens>()!;
      final lightDuo = CadenceTokens.light(SessionMode.duoPrivate);
      final lightParty = CadenceTokens.light(SessionMode.partyRoom);

      // Video canvas is always pure black in both Light and Dark modes
      expect(lightSolo.surfaceCinema, const Color(0xFF000000));
      expect(darkSolo.surfaceCinema, const Color(0xFF000000));

      // Unified radius ladder: 10 / 16 / 20 / 999
      expect(lightSolo.radiusControl, 10);
      expect(lightSolo.radiusCard, 16);
      expect(lightSolo.radiusSheet, 20);
      expect(lightSolo.radiusPill, 999);

      // Surfaces derive directly from ColorScheme and separate Light vs Dark clearly
      expect(lightSolo.surfaceCanvas, lightTheme.colorScheme.surface);
      expect(darkSolo.surfaceCanvas, darkTheme.colorScheme.surface);
      expect(lightSolo.surfaceCanvas.computeLuminance(), greaterThan(0.9));
      expect(darkSolo.surfaceCanvas.computeLuminance(), lessThan(0.05));
      expect(lightSolo.textPrimary, lightTheme.colorScheme.onSurface);
      expect(darkSolo.textPrimary, darkTheme.colorScheme.onSurface);

      // Three modes map cleanly to Material 3 primary / tertiary / secondary tonal roles
      expect(lightSolo.modePalette.accent, lightTheme.colorScheme.primary);
      expect(lightDuo.modePalette.accent, lightTheme.colorScheme.tertiary);
      expect(lightParty.modePalette.accent, lightTheme.colorScheme.secondary);

      // Curated 8-color Party Room member palette
      expect(CadenceTokens.partyMemberColors.length, 8);
    });

    test('copyWith overrides targeted fields while preserving all others', () {
      final base = CadenceTokens.light(SessionMode.solo);
      final updated = base.copyWith(
        modePalette: CadenceModePalette.duoPrivate,
        radiusCard: 20,
      );

      expect(updated.modePalette, CadenceModePalette.duoPrivate);
      expect(updated.radiusCard, 20);
      expect(updated.surfaceCanvas, base.surfaceCanvas);
      expect(updated.surfaceCard, base.surfaceCard);
      expect(updated.radiusControl, 10);
      expect(updated.radiusSheet, 20);
    });

    test('lerp interpolates mode palettes and radii accurately across t', () {
      final solo = CadenceTokens.light(SessionMode.solo);
      final duo = CadenceTokens.light(SessionMode.duoPrivate).copyWith(
        radiusCard: 24,
      );

      final atStart = solo.lerp(duo, 0.0);
      final atMid = solo.lerp(duo, 0.5);
      final atEnd = solo.lerp(duo, 1.0);

      expect(atStart.modePalette.accent, solo.modePalette.accent);
      expect(atEnd.modePalette.accent, duo.modePalette.accent);
      expect(
        atMid.modePalette.accent,
        Color.lerp(solo.modePalette.accent, duo.modePalette.accent, 0.5),
      );
      expect(atMid.radiusCard, 20.0);
      expect(solo.lerp(null, 0.5), solo);
    });

    testWidgets(
        'CadenceModeTheme interpolates mode accents while preserving Light/Dark brightness',
        (tester) async {
      SessionMode activeMode = SessionMode.solo;
      ThemeMode activeThemeMode = ThemeMode.light;
      late StateSetter setHostState;
      CadenceTokens? observedTokens;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: activeThemeMode,
              home: CadenceModeTheme(
                mode: activeMode,
                child: Builder(
                  builder: (ctx) {
                    observedTokens = ctx.cadence;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            );
          },
        ),
      );

      final expectedLightSolo = CadenceTokens.light(SessionMode.solo);
      final expectedLightDuo = CadenceTokens.light(SessionMode.duoPrivate);
      final expectedDarkParty = CadenceTokens.dark(SessionMode.partyRoom);

      expect(observedTokens?.brightness, Brightness.light);
      expect(
        observedTokens?.modePalette.accent,
        expectedLightSolo.modePalette.accent,
      );

      setHostState(() => activeMode = SessionMode.duoPrivate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      expect(
        observedTokens?.modePalette.accent,
        isNot(expectedLightSolo.modePalette.accent),
      );
      expect(
        observedTokens?.modePalette.accent,
        isNot(expectedLightDuo.modePalette.accent),
      );

      await tester.pumpAndSettle();
      expect(
        observedTokens?.modePalette.accent,
        expectedLightDuo.modePalette.accent,
      );

      // Switching app themeMode to Dark propagates Dark brightness into CadenceModeTheme
      setHostState(() {
        activeThemeMode = ThemeMode.dark;
        activeMode = SessionMode.partyRoom;
      });
      await tester.pumpAndSettle();
      expect(observedTokens?.brightness, Brightness.dark);
      expect(
        observedTokens?.modePalette.accent,
        expectedDarkParty.modePalette.accent,
      );
    });

    test('CadenceThemeController cycles, persists, and reloads ThemeMode',
        () async {
      final ctrl = CadenceThemeController();
      expect(ctrl.themeMode, ThemeMode.system);

      await ctrl.cycleThemeMode();
      expect(ctrl.themeMode, ThemeMode.dark);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CadenceThemeController.storageKey), 'dark');

      await ctrl.cycleThemeMode();
      expect(ctrl.themeMode, ThemeMode.light);
      expect(prefs.getString(CadenceThemeController.storageKey), 'light');

      await ctrl.cycleThemeMode();
      expect(ctrl.themeMode, ThemeMode.system);
      expect(prefs.getString(CadenceThemeController.storageKey), 'system');

      await ctrl.setThemeMode(ThemeMode.dark);

      final restored = CadenceThemeController();
      await restored.load();
      expect(restored.isLoaded, isTrue);
      expect(restored.themeMode, ThemeMode.dark);

      ctrl.dispose();
      restored.dispose();
    });

    test('CadenceTypography enforces tabular figures and formats codes/times',
        () {
      final tokens = CadenceTokens.light(SessionMode.solo);
      final tabular = CadenceTypography.tabular(
        CadenceTypography.bodyCompact(tokens),
      );

      expect(tabular.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(
        CadenceTypography.formatDuration(const Duration(minutes: 4, seconds: 7)),
        '04:07',
      );
      expect(
        CadenceTypography.formatDuration(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '01:02:03',
      );
      expect(CadenceTypography.formatRoomCode('482910'), '482 910');
      expect(CadenceTypography.formatRoomCode('ab12cd'), 'AB1 2CD');
    });
  });
}
