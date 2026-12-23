import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Cadence UI/UX Skeleton v2 regressions', () {
    testWidgets(
        'Navigation uses「扩展」across desktop & mobile with zero「片源」copy leakage',
        (tester) async {
      for (final size in const [Size(1280, 800), Size(390, 844)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            darkTheme: buildCadenceDarkTheme(SessionMode.solo),
            themeMode: themeCtrl.themeMode,
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_v2_nav',
              themeController: themeCtrl,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('片源'), findsNothing, reason: 'size=$size');
        expect(find.text('扩展'), findsWidgets, reason: 'size=$size');

        for (final tab in const ['发现', '同看', '扩展', '设置']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Exception on $tab @ $size',
          );
          expect(
            find.textContaining('片源'),
            findsNothing,
            reason: 'Residual 片源 copy on $tab @ $size',
          );
        }

        // Also verify Extensions -> 探索与搜索 sub-tab has zero 片源 copy
        await tester.tap(find.text('扩展').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin_tab_search')));
        await tester.pumpAndSettle();
        expect(find.textContaining('片源'), findsNothing, reason: 'size=$size');

        await tester.pumpWidget(const SizedBox());
        themeCtrl.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets(
        'Desktop wide NavigationRail expands/collapses cleanly and pins a single global theme control in the rail',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);
      addTearDown(() async {
        themeCtrl.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeCtrl,
          builder: (context, _) => MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            darkTheme: buildCadenceDarkTheme(SessionMode.solo),
            themeMode: themeCtrl.themeMode,
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_v2_rail',
              themeController: themeCtrl,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default wide desktop rail is expanded with pinned single theme button
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.extended, isTrue);
      expect(
        find.byKey(const ValueKey('home_theme_toggle_btn')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byKey(const ValueKey('home_theme_toggle_btn')),
        ),
        findsOneWidget,
      );

      // Theme toggle button stays unique across all 4 tabs and switches theme live
      for (final tab in const ['同看', '扩展', '设置', '发现']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('home_theme_toggle_btn')),
          findsOneWidget,
        );
      }

      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeCtrl.themeMode, ThemeMode.system);

      // Collapse and re-expand desktop rail without exceptions
      await tester.tap(find.byKey(const ValueKey('home_rail_expand_btn')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isFalse,
      );
      expect(
        find.byKey(const ValueKey('home_theme_toggle_btn')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('home_rail_expand_btn')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Discover display options sheet switches grid density, persists to SharedPreferences, and syncs bidirectionally with Settings',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_v2_density',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder =
          find.byKey(const ValueKey('home_catalog_card_bbb_demo'));
      final comfortableWidth = tester.getSize(cardFinder).width;

      // Open Discover Display Options -> switch to 紧凑 (compact -> more cols -> narrower card)
      await tester.tap(find.byKey(const ValueKey('home_display_options_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home_display_options_sheet')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('home_density_option_compact')));
      await tester.pumpAndSettle();

      // Dismiss sheet
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      final compactWidth = tester.getSize(cardFinder).width;
      expect(compactWidth, lessThan(comfortableWidth));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_grid_density_v1'), 'compact');

      // Switch to Settings -> verify SegmentedButton reflects compact -> change to spacious
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('设置'),
        ),
      );
      await tester.pumpAndSettle();

      final settingsSeg = tester.widget<SegmentedButton<CadenceGridDensity>>(
        find.byKey(const ValueKey('settings_grid_density_segmented')),
      );
      expect(settingsSeg.selected, {CadenceGridDensity.compact});

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('settings_grid_density_segmented')),
          matching: find.text('宽松'),
        ),
      );
      await tester.pumpAndSettle();
      expect(prefs.getString('cadence_grid_density_v1'), 'spacious');

      // Return to Discover -> verify card is now wider than comfortable
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('发现'),
        ),
      );
      await tester.pumpAndSettle();
      final spaciousWidth = tester.getSize(cardFinder).width;
      expect(spaciousWidth, greaterThan(comfortableWidth));
    });

    testWidgets(
        'Extensions tab supports cross-media aggregated search (video + comic) and opens ComicDetailPage cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final comicHub = ComicHubController();
      final externalVideoQueries = <String>[];
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'ext_vid') {
            externalVideoQueries.add(keyword);
            return const [
              MediaSearchItem(
                mediaId: 'ext_m1',
                title: '扩展影视样例',
                cover: '',
                remark: '4K',
              ),
            ];
          }
          return const [];
        },
      );
      await pluginHub.importLocalPlugin(
        name: '测试视频扩展',
        id: 'ext_vid',
        code:
            "globalThis.manifest = { id: 'ext_vid', name: '测试视频扩展', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      addTearDown(() async {
        pluginHub.dispose();
        comicHub.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_v2_ext_search',
            pluginHub: pluginHub,
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to「扩展」->「探索与搜索」
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('扩展'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_tab_search')));
      await tester.pumpAndSettle();

      // Search comic title「沿河」-> renders comic extension hit & opens ComicDetailPage
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '沿河',
      );
      await tester.tap(find.byKey(const ValueKey('plugin_hub_search_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin_hub_comic_results')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin_comic_hit_river')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('plugin_comic_hit_river')),
      );
      await tester.tap(find.byKey(const ValueKey('plugin_comic_hit_river')));
      await tester.pumpAndSettle();

      expect(find.byType(ComicDetailPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'All 4 viewport sizes (1280x800, 390x844, 844x390, 320x700) in Light & Dark render zero overflow and Display Options sheet clears Android 48dp nav bar',
        (tester) async {
      for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
        for (final size in const [
          Size(1280, 800),
          Size(390, 844),
          Size(844, 390),
          Size(320, 700),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          if (size == const Size(390, 844)) {
            tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 48);
            tester.view.padding = const FakeViewPadding(top: 32, bottom: 0);
          } else {
            tester.view.resetViewPadding();
            tester.view.resetPadding();
          }

          final player = FakePlayer();
          final localPlayer = createTestLocalPlayer(player: player);
          final session = TestSyncSessionController(localPlayer: localPlayer);
          final themeCtrl = CadenceThemeController(initialMode: themeMode);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeMode,
              home: HomeHubPage(
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'dev_v2_matrix',
                themeController: themeCtrl,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Initial overflow @ $size ($themeMode)',
          );

          for (final tab in const ['同看', '扩展', '设置', '发现']) {
            await tester.tap(find.text(tab).last);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on $tab @ $size ($themeMode)',
            );
          }

          if (size == const Size(390, 844)) {
            await tester.tap(
              find.byKey(const ValueKey('home_display_options_btn')),
            );
            await tester.pumpAndSettle();
            final densityRect = tester.getRect(
              find.byKey(const ValueKey('home_grid_density_segmented')),
            );
            expect(
              densityRect.bottom,
              lessThanOrEqualTo(size.height - 48),
              reason: 'Display sheet must clear Android 48dp nav bar',
            );
            await tester.tapAt(const Offset(10, 10));
            await tester.pumpAndSettle();
          }

          await tester.pumpWidget(const SizedBox());
          themeCtrl.dispose();
          session.dispose();
          localPlayer.dispose();
          await player.dispose();
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });
  });
}
