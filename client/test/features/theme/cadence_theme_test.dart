import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/widgets/extension_meta_badges.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Apple HIG Theme & CadenceTokens', () {
    test('builds Apple HIG Light and OLED Dark color hierarchies and accents',
        () {
      final lightTheme = buildCadenceLightTheme(SessionMode.solo);
      final darkTheme = buildCadenceDarkTheme(SessionMode.solo);

      expect(lightTheme.useMaterial3, isTrue);
      expect(darkTheme.useMaterial3, isTrue);
      expect(lightTheme.brightness, Brightness.light);
      expect(darkTheme.brightness, Brightness.dark);

      // Exact Apple HIG Light surfaces & restrained accents
      expect(lightTheme.colorScheme.surface, const Color(0xFFF2F2F7));
      expect(
        lightTheme.colorScheme.surfaceContainerLowest,
        const Color(0xFFFFFFFF),
      );
      expect(
        lightTheme.colorScheme.surfaceContainerLow,
        const Color(0xFFFFFFFF),
      );
      expect(lightTheme.colorScheme.surfaceContainer, const Color(0xFFE5E5EA));
      expect(
        lightTheme.colorScheme.surfaceContainerHigh,
        const Color(0xFFD1D1D6),
      );
      expect(lightTheme.colorScheme.outlineVariant, const Color(0xFFC6C6C8));
      expect(lightTheme.colorScheme.onSurface, const Color(0xFF000000));
      expect(lightTheme.colorScheme.onSurfaceVariant, const Color(0xFF6C6C70));
      expect(lightTheme.colorScheme.primary, const Color(0xFF007AFF));
      expect(lightTheme.colorScheme.secondary, const Color(0xFF5856D6));
      expect(lightTheme.colorScheme.tertiary, const Color(0xFFFF2D55));
      expect(lightTheme.colorScheme.error, const Color(0xFFFF3B30));

      // Exact Apple HIG OLED Dark surfaces & accents
      expect(darkTheme.colorScheme.surface, const Color(0xFF000000));
      expect(
        darkTheme.colorScheme.surfaceContainerLowest,
        const Color(0xFF000000),
      );
      expect(
        darkTheme.colorScheme.surfaceContainerLow,
        const Color(0xFF1C1C1E),
      );
      expect(darkTheme.colorScheme.surfaceContainer, const Color(0xFF2C2C2E));
      expect(
        darkTheme.colorScheme.surfaceContainerHigh,
        const Color(0xFF3A3A3C),
      );
      expect(darkTheme.colorScheme.outlineVariant, const Color(0xFF38383A));
      expect(darkTheme.colorScheme.onSurface, const Color(0xFFFFFFFF));
      expect(darkTheme.colorScheme.onSurfaceVariant, const Color(0xFF98989D));
      expect(darkTheme.colorScheme.primary, const Color(0xFF0A84FF));
      expect(darkTheme.colorScheme.secondary, const Color(0xFF5E5CE6));
      expect(darkTheme.colorScheme.tertiary, const Color(0xFFFF375F));
      expect(darkTheme.colorScheme.error, const Color(0xFFFF453A));

      // Apple HIG navigation bar, hairline divider, and bottom sheet grabber
      expect(lightTheme.dividerTheme.thickness, 0.5);
      expect(darkTheme.dividerTheme.thickness, 0.5);
      expect(lightTheme.navigationBarTheme.indicatorColor, Colors.transparent);
      expect(lightTheme.navigationBarTheme.height, 56);
      expect(darkTheme.navigationBarTheme.indicatorColor, Colors.transparent);
      expect(darkTheme.navigationBarTheme.height, 56);
      expect(lightTheme.bottomSheetTheme.dragHandleSize, const Size(36, 5));

      final lightSolo = lightTheme.extension<CadenceTokens>()!;
      final darkSolo = darkTheme.extension<CadenceTokens>()!;
      final lightDuo = CadenceTokens.light(SessionMode.duoPrivate);
      final lightParty = CadenceTokens.light(SessionMode.partyRoom);

      // Frosted bar base colors and semantic success/warning
      expect(lightSolo.surfacePanel, const Color(0xFFF9F9FB));
      expect(darkSolo.surfacePanel, const Color(0xFF161618));
      expect(lightSolo.semanticSuccess, const Color(0xFF34C759));
      expect(darkSolo.semanticSuccess, const Color(0xFF30D158));
      expect(lightSolo.semanticWarning, const Color(0xFFFF9500));
      expect(darkSolo.semanticWarning, const Color(0xFFFF9F0A));

      // Video canvas is always pure black in both Light and Dark modes
      expect(lightSolo.surfaceCinema, const Color(0xFF000000));
      expect(darkSolo.surfaceCinema, const Color(0xFF000000));

      // Unified radius ladder: 10 / 16 / 20 / 999
      expect(lightSolo.radiusControl, 10);
      expect(lightSolo.radiusCard, 16);
      expect(lightSolo.radiusSheet, 20);
      expect(lightSolo.radiusPill, 999);
      expect(CadenceTokens.hairlineWidth, 0.5);

      // Surfaces derive directly from ColorScheme and separate Light vs Dark clearly
      expect(lightSolo.surfaceCanvas, lightTheme.colorScheme.surface);
      expect(darkSolo.surfaceCanvas, darkTheme.colorScheme.surface);
      expect(lightSolo.surfaceCanvas.computeLuminance(), greaterThan(0.85));
      expect(darkSolo.surfaceCanvas.computeLuminance(), lessThan(0.05));
      expect(lightSolo.textPrimary, lightTheme.colorScheme.onSurface);
      expect(darkSolo.textPrimary, darkTheme.colorScheme.onSurface);

      // Three modes map cleanly to Apple Blue / Rose / Indigo roles
      expect(lightSolo.modePalette.accent, const Color(0xFF007AFF));
      expect(lightDuo.modePalette.accent, const Color(0xFFFF2D55));
      expect(lightParty.modePalette.accent, const Color(0xFF5856D6));

      // Curated 8-color Party Room member palette
      expect(CadenceTokens.partyMemberColors.length, 8);

      // Value equality across repeated ThemeData builds (prevents spurious AnimatedTheme ticks)
      expect(
        buildCadenceLightTheme(SessionMode.solo),
        buildCadenceLightTheme(SessionMode.solo),
      );
      expect(
        buildCadenceDarkTheme(SessionMode.duoPrivate),
        buildCadenceDarkTheme(SessionMode.duoPrivate),
      );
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

    test('CadenceTypography enforces Apple HIG scale and tabular figures', () {
      final tokens = CadenceTokens.light(SessionMode.solo);
      expect(CadenceTypography.fontFallback.first, 'SF Pro Display');
      expect(CadenceTypography.largeTitle(tokens).fontSize, 28);
      expect(CadenceTypography.largeTitle(tokens, compact: true).fontSize, 22);
      expect(CadenceTypography.title2(tokens).fontSize, 22);
      expect(CadenceTypography.headline(tokens).fontSize, 17);
      expect(CadenceTypography.subhead(tokens).fontSize, 14.5);
      expect(CadenceTypography.footnote(tokens).fontSize, 13);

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

  group('Apple HIG Shared Primitives (apple_hig_widgets.dart)', () {
    testWidgets(
        'AppleHairlineDivider renders 0.5px horizontal and vertical lines in Light & Dark',
        (tester) async {
      for (final theme in [
        buildCadenceLightTheme(),
        buildCadenceDarkTheme(),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Column(
                children: [
                  AppleHairlineDivider(indent: 16, endIndent: 8),
                  SizedBox(
                    height: 32,
                    child: Row(
                      children: [
                        AppleHairlineDivider(axis: Axis.vertical, indent: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final hDivider = tester.widget<Divider>(find.byType(Divider));
        expect(hDivider.thickness, 0.5);
        expect(hDivider.indent, 16);
        expect(hDivider.endIndent, 8);
        expect(hDivider.color, theme.colorScheme.outlineVariant);

        final vDivider =
            tester.widget<VerticalDivider>(find.byType(VerticalDivider));
        expect(vDivider.thickness, 0.5);
        expect(vDivider.indent, 4);
        expect(vDivider.color, theme.colorScheme.outlineVariant);
      }
    });

    testWidgets(
        'AppleGroupedSection and AppleGroupedRow render Inset cards, dividers, and callbacks',
        (tester) async {
      var tapped = false;
      var longPressed = false;

      for (final theme in [
        buildCadenceLightTheme(),
        buildCadenceDarkTheme(),
      ]) {
        tapped = false;
        longPressed = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: AppleGroupedSection(
                header: '外观与显示',
                headerTrailing: const Text('详情'),
                footer: '立即生效，跨设备保持统一体验。',
                dividerIndent: 56,
                children: [
                  AppleGroupedRow(
                    key: const ValueKey('row_appearance'),
                    icon: Icons.palette_outlined,
                    iconBackground: theme.colorScheme.primary,
                    title: '主题模式',
                    subtitle: '跟随系统、明亮或暗黑',
                    trailingText: '暗黑',
                    showChevron: true,
                    selected: true,
                    onTap: () => tapped = true,
                    onLongPress: () => longPressed = true,
                  ),
                  const AppleGroupedRow(
                    key: ValueKey('row_safety'),
                    icon: Icons.shield_outlined,
                    title: '扩展与内容安全',
                    trailingText: '已启用内容安全保护',
                    showChevron: true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('外观与显示'), findsOneWidget);
        expect(find.text('详情'), findsOneWidget);
        expect(find.text('立即生效，跨设备保持统一体验。'), findsOneWidget);
        expect(find.byType(AppleHairlineDivider), findsOneWidget);

        // Inset card uses surfaceContainerLow (#FFFFFF light / #1C1C1E dark)
        final cardMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(AppleGroupedSection),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Material &&
                      w.color == theme.colorScheme.surfaceContainerLow,
                ),
              )
              .first,
        );
        expect(cardMaterial.color, theme.colorScheme.surfaceContainerLow);

        await tester.tap(find.byKey(const ValueKey('row_appearance')));
        await tester.pumpAndSettle();
        expect(tapped, isTrue);

        await tester.longPress(find.byKey(const ValueKey('row_appearance')));
        await tester.pumpAndSettle();
        expect(longPressed, isTrue);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'AppleSlidingSegmentedControl switches segments cleanly in Light & Dark',
        (tester) async {
      var selected = 'sources';
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return AppleSlidingSegmentedControl<String>(
                  groupValue: selected,
                  expand: true,
                  children: const {
                    'sources': Text('内容源', key: ValueKey('seg_sources')),
                    'extensions': Text('扩展库 (2)', key: ValueKey('seg_ext')),
                  },
                  onValueChanged: (v) => setHostState(() => selected = v),
                );
              },
            ),
          ),
        ),
      );

      expect(
        find.byType(CupertinoSlidingSegmentedControl<String>),
        findsOneWidget,
      );
      expect(selected, 'sources');

      await tester.tap(find.byKey(const ValueKey('seg_ext')));
      await tester.pumpAndSettle();
      expect(selected, 'extensions');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AppleSearchField supports typing, dynamic clear button, submit, and cancel',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final changes = <String>[];
      String? submitted;
      var cleared = false;
      var cancelled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: AppleSearchField(
                fieldKey: const ValueKey('test_search_input'),
                clearButtonKey: const ValueKey('test_search_clear'),
                controller: controller,
                hintText: '搜索影视或漫画',
                onChanged: changes.add,
                onSubmitted: (v) => submitted = v,
                onClear: () => cleared = true,
                onCancel: () => cancelled = true,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('test_search_clear')), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('test_search_input')),
        '三体',
      );
      await tester.pump();
      expect(changes, contains('三体'));
      expect(find.byKey(const ValueKey('test_search_clear')), findsOneWidget);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(submitted, '三体');

      await tester.tap(find.byKey(const ValueKey('test_search_clear')));
      await tester.pump();
      expect(controller.text, isEmpty);
      expect(cleared, isTrue);
      expect(changes.last, '');
      expect(find.byKey(const ValueKey('test_search_clear')), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(cancelled, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AppleFrostedBar wraps BackdropFilter in ClipRect with 0.5px borders',
        (tester) async {
      final lightTheme = buildCadenceLightTheme();
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          home: const Scaffold(
            body: AppleFrostedBar(
              showTopBorder: true,
              showBottomBorder: true,
              showRightBorder: true,
              child: SizedBox(height: 56, child: Center(child: Text('导航栏'))),
            ),
          ),
        ),
      );

      expect(find.byType(ClipRect), findsWidgets);
      expect(find.byType(BackdropFilter), findsOneWidget);
      final decorated = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(AppleFrostedBar),
          matching: find.byType(DecoratedBox),
        ),
      );
      final box = decorated.decoration as BoxDecoration;
      final border = box.border! as Border;
      expect(border.top.width, 0.5);
      expect(border.bottom.width, 0.5);
      expect(border.right.width, 0.5);
      expect(border.top.color, lightTheme.colorScheme.outlineVariant);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AppleSheetHeader renders grabber, title/subtitle, badge, and close callback',
        (tester) async {
      var closed = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(),
          home: Scaffold(
            body: AppleSheetHeader(
              title: '扩展仓库',
              subtitle: '仅支持 HTTPS 仓库订阅',
              badge: const Text('2'),
              trailing: const Icon(Icons.refresh_rounded),
              onClose: () => closed = true,
            ),
          ),
        ),
      );

      expect(find.text('扩展仓库'), findsOneWidget);
      expect(find.text('仅支持 HTTPS 仓库订阅'), findsOneWidget);
      expect(find.byType(AppleHairlineDivider), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AppleEmptyState triggers actions and safely collapses on <260x120 warm-up frames',
        (tester) async {
      var primaryTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(),
          home: Scaffold(
            body: AppleEmptyState(
              icon: Icons.bookmarks_outlined,
              title: '暂无已启用的内容源',
              description: '前往扩展库安装并启用你喜欢的内容源。',
              primaryAction: FilledButton(
                onPressed: () => primaryTapped = true,
                child: const Text('前往扩展库'),
              ),
              secondaryAction: OutlinedButton(
                onPressed: () {},
                child: const Text('添加仓库'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('暂无已启用的内容源'), findsOneWidget);
      await tester.tap(find.text('前往扩展库'));
      await tester.pump();
      expect(primaryTapped, isTrue);

      // Warm-up tiny box (10x10 and 0x0) must render cleanly with zero overflow
      for (final tiny in const [Size(10, 10), Size.zero]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(),
            home: Center(
              child: SizedBox.fromSize(
                size: tiny,
                child: const AppleEmptyState(
                  icon: Icons.inbox_outlined,
                  title: '空空如也',
                  description: '说明文案',
                ),
              ),
            ),
          ),
        );
        expect(find.text('空空如也'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'AppleGroupedSliverTile applies Inset corners & dividers across all 4 positions',
        (tester) async {
      const positions = [
        AppleGroupedTilePosition.single,
        AppleGroupedTilePosition.first,
        AppleGroupedTilePosition.middle,
        AppleGroupedTilePosition.last,
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverList.builder(
                  itemCount: positions.length,
                  itemBuilder: (context, index) {
                    final pos = positions[index];
                    return AppleGroupedSliverTile(
                      key: ValueKey('tile_${pos.name}'),
                      position: pos,
                      selected: pos == AppleGroupedTilePosition.first,
                      child: ListTile(title: Text('条目 ${pos.name}')),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );

      // Only `first` and `middle` render a bottom hairline divider
      expect(find.byType(AppleHairlineDivider), findsNWidgets(2));

      Material materialOf(AppleGroupedTilePosition pos) =>
          tester.widget<Material>(
            find
                .descendant(
                  of: find.byKey(ValueKey('tile_${pos.name}')),
                  matching: find.byType(Material),
                )
                .first,
          );

      expect(
        materialOf(AppleGroupedTilePosition.single).borderRadius,
        BorderRadius.circular(14),
      );
      expect(
        materialOf(AppleGroupedTilePosition.first).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(14)),
      );
      expect(
        materialOf(AppleGroupedTilePosition.middle).borderRadius,
        BorderRadius.zero,
      );
      expect(
        materialOf(AppleGroupedTilePosition.last).borderRadius,
        const BorderRadius.vertical(bottom: Radius.circular(14)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'all 9 Apple HIG primitives render with zero overflow across 4 viewports, 48dp Android nav bar, and narrow screens',
        (tester) async {
      final viewports = <(Size, double)>[
        (const Size(390, 844), 48.0), // Mobile portrait + 48dp Android 3-button nav
        (const Size(844, 390), 0.0), // Mobile landscape
        (const Size(768, 1024), 0.0), // Tablet portrait
        (const Size(1280, 800), 0.0), // Desktop wide
        (const Size(260, 568), 48.0), // Extreme narrow screen + 48dp nav bar
      ];

      for (final theme in [
        buildCadenceLightTheme(),
        buildCadenceDarkTheme(),
      ]) {
        for (final (size, bottomNavBar) in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final searchController = TextEditingController(text: '示例');
          addTearDown(searchController.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) {
                final mq = MediaQuery.of(context);
                return MediaQuery(
                  data: mq.copyWith(
                    viewPadding: EdgeInsets.only(bottom: bottomNavBar),
                    padding: EdgeInsets.zero,
                  ),
                  child: child!,
                );
              },
              home: Scaffold(
                body: Column(
                  children: [
                    AppleFrostedBar(
                      showBottomBorder: true,
                      child: AppleSheetHeader(
                        title: '扩展工作台',
                        subtitle: 'Apple HIG 零溢出验证',
                        onClose: () {},
                      ),
                    ),
                    Expanded(
                      child: CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.all(12),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  AppleSlidingSegmentedControl<int>(
                                    groupValue: 0,
                                    expand: true,
                                    children: const {
                                      0: Text('内容源'),
                                      1: Text('扩展库 (12)'),
                                    },
                                    onValueChanged: (_) {},
                                  ),
                                  const SizedBox(height: 10),
                                  AppleSearchField(
                                    controller: searchController,
                                    hintText: '搜索内容源或扩展',
                                    onCancel: () {},
                                  ),
                                  const SizedBox(height: 10),
                                  AppleGroupedSection(
                                    header: '常规设置',
                                    footer: '适配 4 视口与 Android 48dp 三键导航栏。',
                                    children: [
                                      AppleGroupedRow(
                                        icon: Icons.bookmarks_outlined,
                                        iconBackground:
                                            theme.colorScheme.primary,
                                        title: '扩展仓库管理',
                                        subtitle: '支持 HTTPS 订阅源',
                                        trailingText: '2 个仓库',
                                        showChevron: true,
                                        onTap: () {},
                                      ),
                                      const AppleGroupedRow(
                                        icon: Icons.shield_outlined,
                                        title: '扩展与内容安全',
                                        trailingText: '已保护',
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  const SizedBox(
                                    height: 160,
                                    child: AppleEmptyState(
                                      icon: Icons.explore_outlined,
                                      title: '等待发现精彩内容',
                                      description: '从扩展库订阅内容源即可开始探索。',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            sliver: SliverList.builder(
                              itemCount: 3,
                              itemBuilder: (context, index) {
                                final pos = switch (index) {
                                  0 => AppleGroupedTilePosition.first,
                                  1 => AppleGroupedTilePosition.middle,
                                  _ => AppleGroupedTilePosition.last,
                                };
                                return AppleGroupedSliverTile(
                                  position: pos,
                                  child: AppleGroupedRow(
                                    title: '虚拟化条目 #$index',
                                    trailingText: 'v1.0.$index',
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppleFrostedBar(
                      showTopBorder: true,
                      child: SafeArea(
                        top: false,
                        maintainBottomViewPadding: true,
                        child: NavigationBar(
                          selectedIndex: 0,
                          onDestinationSelected: (_) {},
                          destinations: const [
                            NavigationDestination(
                              icon: Icon(Icons.explore_outlined),
                              label: '发现',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.groups_outlined),
                              label: '房间',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.extension_outlined),
                              label: '扩展',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.settings_outlined),
                              label: '设置',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (bottomNavBar > 0) {
            final navRect = tester.getRect(find.byType(NavigationBar));
            expect(
              navRect.bottom,
              lessThanOrEqualTo(size.height - bottomNavBar + 0.5),
              reason: 'NavigationBar must clear 48dp Android nav bar @ $size',
            );
          }
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  group('ExtensionMetaBadges Apple HIG Contract', () {
    testWidgets(
        'renders iOS System Red 18+ badge strictly under showNsfw and neutral language pill',
        (tester) async {
      for (final theme in [
        buildCadenceLightTheme(),
        buildCadenceDarkTheme(),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExtensionMetaBadges(
                    mediaType: 'video',
                    lang: 'zh',
                    isAdult: true,
                    showNsfw: false,
                    keyPrefix: 'hidden',
                  ),
                  ExtensionMetaBadges(
                    mediaType: 'comic',
                    lang: 'ja',
                    isAdult: true,
                    showNsfw: true,
                    keyPrefix: 'shown',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ext_badge_18plus_hidden')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ext_badge_18plus_shown')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ext_badge_lang_shown')),
          findsOneWidget,
        );

        final adultBox = tester
            .widget<Container>(
              find.byKey(const ValueKey('ext_badge_18plus_shown')),
            )
            .decoration! as BoxDecoration;
        expect(adultBox.color, theme.colorScheme.errorContainer);
        final border = adultBox.border! as Border;
        expect(border.top.width, 0.5);
        expect(border.top.color, theme.colorScheme.error.withValues(alpha: 0.35));
        expect(tester.takeException(), isNull);
      }
    });
  });
}
