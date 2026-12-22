import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/space_cards.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpHomeHub(
    WidgetTester tester, {
    required Size surfaceSize,
    DuoSpaceSummary? initialDuoSummary,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final player = FakePlayer();
    final localPlayer = createTestLocalPlayer(player: player);
    final syncSession = TestSyncSessionController(localPlayer: localPlayer);
    addTearDown(() async {
      syncSession.dispose();
      localPlayer.dispose();
      await player.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceTheme(SessionMode.solo),
        home: HomeHubPage(
          localPlayer: localPlayer,
          syncSession: syncSession,
          deviceId: 'dev_home_test',
          initialDuoSummary: initialDuoSummary,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('HomeHubPage three-mode entry & responsive layout', () {
    testWidgets('renders Solo, Private Duo, and Party Room entries on desktop without overflow',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 840));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('home_solo_primary_cta')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_private_duo_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_party_room_card')), findsOneWidget);
      expect(find.text('2/2 永久锁房'), findsOneWidget);
      expect(find.text('好友多人放映厅'), findsWidgets);
      expect(find.byKey(const ValueKey('home_party_code_input')), findsOneWidget);
    });

    testWidgets('renders bound Private Duo "last seen resume" card accurately',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1024, 768),
        initialDuoSummary: const DuoSpaceSummary(
          spaceId: 'duo_01',
          spaceName: '我们的二人影院',
          partnerNickname: '小葵',
          partnerOnline: true,
          partnerWaiting: true,
          isLocked: true,
          lastMediaTitle: 'Big Buck Bunny 开源测试片',
          lastEpisodeTitle: '第08集',
          lastPosMs: 1122000,
          totalDurationMs: 2710000,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('我们的二人影院'), findsWidgets);
      expect(find.text('小葵 正在房间等你'), findsOneWidget);
      expect(find.text('上次看到：第08集'), findsOneWidget);
      expect(find.text('18:42'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_duo_resume_cta')), findsOneWidget);
    });

    testWidgets('adapts cleanly across Compact mobile (390x844) and Medium (720x900) without overflow',
        (tester) async {
      // Compact mobile viewport
      await pumpHomeHub(tester, surfaceSize: const Size(390, 844));
      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byKey(const ValueKey('home_solo_primary_cta')), findsOneWidget);

      // Scroll down to verify Duo and Party cards render cleanly on narrow width
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('home_private_duo_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_party_room_card')), findsOneWidget);

      // Medium tablet/narrow desktop viewport
      await pumpHomeHub(tester, surfaceSize: const Size(720, 900));
      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const ValueKey('home_solo_primary_cta')), findsOneWidget);
    });

    testWidgets('supports offline Solo catalog search and Party create dialog',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 840));

      // Search filters local catalog offline without server
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'Sintel',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('本地插件搜索「Sintel」(1)'), findsOneWidget);
      expect(find.text('Sintel 寻龙奇旅'), findsWidgets);

      // Open Party Room creation dialog
      await tester.tap(find.byKey(const ValueKey('home_party_create_btn')));
      await tester.pumpAndSettle();
      expect(find.text('创建好友多人放映厅'), findsOneWidget);
      expect(find.text('房主控场'), findsOneWidget);
      expect(find.text('自由协同'), findsOneWidget);
      expect(find.text('16 人'), findsOneWidget);
    });
  });
}
