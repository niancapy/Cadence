import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CadenceTokens & CadenceModePalette', () {
    test('provides exact Dark-First Cinema tokens and three-mode accents', () {
      final solo = CadenceTokens.dark(SessionMode.solo);
      final duo = CadenceTokens.dark(SessionMode.duoPrivate);
      final party = CadenceTokens.dark(SessionMode.partyRoom);

      // Shared cinema surface ladder
      expect(solo.surfaceCinema, const Color(0xFF000000));
      expect(solo.surfaceCanvas, const Color(0xFF0B0C0F));
      expect(solo.surfacePanel, const Color(0xFF121419));
      expect(solo.surfaceCard, const Color(0xFF181B22));
      expect(solo.surfaceElevated, const Color(0xFF20242E));
      expect(solo.textPrimary, const Color(0xFFF2F1EE));
      expect(solo.semanticSuccess, const Color(0xFF52C997));
      expect(solo.semanticWarning, const Color(0xFFF0B44C));
      expect(solo.semanticDanger, const Color(0xFFE86B6B));

      // Three distinct mode micro-accents
      expect(solo.modePalette.accent, const Color(0xFFE6E4DF));
      expect(solo.modePalette.accentSoft, const Color(0xFF8FA89B));

      expect(duo.modePalette.accent, const Color(0xFFE08A7B));
      expect(duo.modePalette.accentSoft, const Color(0xFFF4B8A8));

      expect(party.modePalette.accent, const Color(0xFF4CC9B0));
      expect(party.modePalette.accentSoft, const Color(0xFF86DFCD));

      // Curated 8-color member palette
      expect(CadenceTokens.partyMemberColors.length, 8);
      expect(CadenceTokens.partyMemberColors.first, const Color(0xFF6CC4B2));
    });

    test('copyWith overrides targeted fields while preserving all others', () {
      final base = CadenceTokens.dark(SessionMode.solo);
      final updated = base.copyWith(
        modePalette: CadenceModePalette.duoPrivate,
        radiusCard: 20,
      );

      expect(updated.modePalette, CadenceModePalette.duoPrivate);
      expect(updated.radiusCard, 20);
      expect(updated.surfaceCanvas, const Color(0xFF0B0C0F));
      expect(updated.surfaceCard, const Color(0xFF181B22));
      expect(updated.radiusControl, 12);
    });

    test('lerp interpolates mode palettes and radii accurately across t', () {
      final solo = CadenceTokens.dark(SessionMode.solo);
      final duo = CadenceTokens.dark(SessionMode.duoPrivate).copyWith(
        radiusCard: 24,
      );

      final atStart = solo.lerp(duo, 0.0);
      final atMid = solo.lerp(duo, 0.5);
      final atEnd = solo.lerp(duo, 1.0);

      expect(atStart.modePalette.accent, const Color(0xFFE6E4DF));
      expect(atEnd.modePalette.accent, const Color(0xFFE08A7B));
      expect(
        atMid.modePalette.accent,
        Color.lerp(const Color(0xFFE6E4DF), const Color(0xFFE08A7B), 0.5),
      );
      expect(atMid.radiusCard, 20.0);
      expect(solo.lerp(null, 0.5), solo);
    });

    testWidgets('CadenceModeTheme smoothly interpolates theme over 320ms',
        (tester) async {
      SessionMode activeMode = SessionMode.solo;
      late StateSetter setHostState;
      Color? observedAccent;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return MaterialApp(
              home: CadenceModeTheme(
                mode: activeMode,
                child: Builder(
                  builder: (ctx) {
                    observedAccent = ctx.cadence.modePalette.accent;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            );
          },
        ),
      );

      expect(observedAccent, const Color(0xFFE6E4DF));

      setHostState(() => activeMode = SessionMode.duoPrivate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(observedAccent, isNot(const Color(0xFFE6E4DF)));
      expect(observedAccent, isNot(const Color(0xFFE08A7B)));

      await tester.pumpAndSettle();
      expect(observedAccent, const Color(0xFFE08A7B));

      setHostState(() => activeMode = SessionMode.partyRoom);
      await tester.pumpAndSettle();
      expect(observedAccent, const Color(0xFF4CC9B0));
    });

    test('CadenceTypography enforces tabular figures and formats codes/times',
        () {
      final tokens = CadenceTokens.dark(SessionMode.solo);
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
