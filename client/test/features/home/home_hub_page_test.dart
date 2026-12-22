import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/space_cards.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';

class _StubSpaceApiClient extends SpaceApiClient {
  final SpaceCredentials? createResult;
  final Object? joinError;
  String? requestedControlMode;

  _StubSpaceApiClient({this.createResult, this.joinError});

  @override
  Future<SpaceCredentials> createSpace({
    required String serverBaseUrl,
    required SessionMode mode,
    required String deviceId,
    required String nickname,
    String spaceName = '',
    int maxMembers = 8,
    String? controlMode,
  }) async {
    requestedControlMode = controlMode;
    return createResult!;
  }

  @override
  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    if (joinError != null) throw joinError!;
    return createResult!;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpHomeHub(
    WidgetTester tester, {
    required Size surfaceSize,
    DuoSpaceSummary? initialDuoSummary,
    LocalHistoryStore? historyStore,
    SpaceApiClient? apiClient,
    String? initialServerUrl,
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
          historyStore: historyStore,
          apiClient: apiClient,
          initialServerUrl: initialServerUrl,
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

    testWidgets(
        'renders empty local history state when LocalHistoryStore has no saved records',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 840));

      expect(
        find.byKey(const ValueKey('home_recent_history_empty')),
        findsOneWidget,
      );
      expect(find.text('暂无本地观看记录'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home_recent_history_section')),
        findsNothing,
      );
    });

    testWidgets(
        'reads real LocalHistoryStore entry and renders title, episode, progress bar, and tabular timestamp',
        (tester) async {
      const savedMedia = SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'sintel_demo',
        lineIndex: 0,
        epId: 'sintel_ep01',
        title: 'Sintel 寻龙奇旅',
        episodeTitle: '第01集 · 剧场版',
        startPositionMs: 245000, // 04:05
      );
      SharedPreferences.setMockInitialValues({
        'cadence_solo_last_media': jsonEncode(savedMedia.toJson()),
      });

      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 900),
        historyStore: const LocalHistoryStore(),
      );

      expect(
        find.byKey(const ValueKey('home_recent_history_empty')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('home_recent_history_section')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_history_item_sintel_ep01')),
        findsOneWidget,
      );
      expect(find.text('Sintel 寻龙奇旅'), findsWidgets);
      expect(find.text('04:05 / 14:48'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home_history_item_sintel_ep01')),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'handles unconfigured server URL gracefully without crashing',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 900),
        initialServerUrl: '',
      );

      await tester.tap(find.byKey(const ValueKey('home_duo_create_cta')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('尚未配置有效的同步中转服地址，请先点击「配置」填写服务器地址'),
        findsOneWidget,
      );
    });

    testWidgets(
        'displays clear inline error when joining a locked Party Room',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 900),
        initialServerUrl: 'http://127.0.0.1:8080',
        apiClient: _StubSpaceApiClient(
          joinError: StateError('HTTP 423 room is locked'),
        ),
      );

      await tester.enterText(
        find.byKey(const ValueKey('home_party_code_input')),
        '482910',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('home_party_join_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('该放映厅已由房主锁房，暂不允许新成员加入'),
        findsOneWidget,
      );
    });

    testWidgets(
        'displays copyable pairing code on unbound Private Duo summary card',
        (tester) async {
      final stubApi = _StubSpaceApiClient(
        createResult: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'duo_new',
          spaceName: '我们的二人影院',
          mode: SessionMode.duoPrivate,
          deviceId: 'dev_home_test',
          nickname: '念念',
          token: 'tok',
          inviteCode: '482910',
        ),
      );
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 900),
        apiClient: stubApi,
        initialDuoSummary: const DuoSpaceSummary(
          spaceId: 'duo_new',
          spaceName: '我们的二人影院',
          partnerNickname: '等待伴侣配对',
          isLocked: false,
          inviteCode: '482910',
        ),
      );

      expect(find.text('一次性配对码 482 910'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home_duo_copy_code_btn')),
        findsOneWidget,
      );
    });

    testWidgets(
        'propagates HOST_ONLY initialControlMode from Party creation dialog into WatchPage and syncs ROOM_MODE once host connects',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      late TestSocket socket;
      final syncSession = SyncSessionController(
        localPlayer: localPlayer,
        createClient: (_) => socket = TestSocket(),
      );
      addTearDown(() async {
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      final stubApi = _StubSpaceApiClient(
        createResult: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'room',
          spaceName: '周末开黑放映厅',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_host',
          nickname: '念念',
          token: 'tok_party',
          inviteCode: '654321',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_host',
            apiClient: stubApi,
            initialServerUrl: 'http://127.0.0.1:8080',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Party Room creation dialog, select HOST_ONLY explicitly, and submit
      await tester.tap(find.byKey(const ValueKey('home_party_create_btn')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('party_create_mode_host_only')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('party_create_submit_btn')));
      await tester.pumpAndSettle();

      expect(stubApi.requestedControlMode, 'HOST_ONLY');
      // WatchPage receives initialControlMode == HOST_ONLY and shows 房主控场 immediately
      final watchPage = tester.widget<WatchPage>(find.byType(WatchPage));
      expect(watchPage.initialControlMode, 'HOST_ONLY');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_party_control_mode_btn')),
          matching: find.text('房主控场'),
        ),
        findsOneWidget,
      );
      expect(socket.connected, isTrue);

      // Server sends initial ROOM_SNAPSHOT defaulting to CO_CONTROL; host reconciles via ROOM_MODE
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '周末开黑放映厅',
        'control_mode': 'CO_CONTROL',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
        'is_locked': false,
        'members': [
          {
            'device_id': 'dev_host',
            'nickname': '念念',
            'color_hex': '#4CC9B0',
            'role': 'HOST',
            'state': 'ONLINE',
            'is_online': true,
          },
        ],
      });
      await tester.pump();

      final roomModeEvents =
          socket.sent.where((e) => e.$1 == 'ROOM_MODE').toList();
      expect(roomModeEvents.length, 1);
      expect(roomModeEvents.single.$2, {'control_mode': 'HOST_ONLY'});

      // Server confirms ROOM_MODE echo
      socket.receive('ROOM_MODE', {
        'control_mode': 'HOST_ONLY',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
      });
      await tester.pump();
      expect(syncSession.controlMode, 'HOST_ONLY');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_party_control_mode_btn')),
          matching: find.text('房主控场'),
        ),
        findsOneWidget,
      );

      syncSession.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'preserves CO_CONTROL initialControlMode without sending redundant ROOM_MODE',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      late TestSocket socket;
      final syncSession = SyncSessionController(
        localPlayer: localPlayer,
        createClient: (_) => socket = TestSocket(),
      );
      addTearDown(() async {
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      final stubApi = _StubSpaceApiClient(
        createResult: const SpaceCredentials(
          serverBaseUrl: 'http://127.0.0.1:8080',
          spaceId: 'room',
          spaceName: '自由协同房',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_host',
          nickname: '念念',
          token: 'tok_party',
          inviteCode: '112233',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_host',
            apiClient: stubApi,
            initialServerUrl: 'http://127.0.0.1:8080',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('home_party_create_btn')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('party_create_mode_co_control')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('party_create_submit_btn')));
      await tester.pumpAndSettle();

      expect(stubApi.requestedControlMode, 'CO_CONTROL');
      final watchPage = tester.widget<WatchPage>(find.byType(WatchPage));
      expect(watchPage.initialControlMode, 'CO_CONTROL');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_party_control_mode_btn')),
          matching: find.text('自由协同'),
        ),
        findsOneWidget,
      );

      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '自由协同房',
        'control_mode': 'CO_CONTROL',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
        'is_locked': false,
        'members': const [],
      });
      await tester.pump();
      expect(
        socket.sent.where((e) => e.$1 == 'ROOM_MODE'),
        isEmpty,
      );

      syncSession.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'renders distinct Light and Dark Material 3 surfaces and live-toggles theme via AppBar button with persistence',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final syncSession = TestSyncSessionController(localPlayer: localPlayer);
      final themeController = CadenceThemeController(
        initialMode: ThemeMode.light,
      );
      addTearDown(() async {
        themeController.dispose();
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeController,
          builder: (context, child) {
            return MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeController.themeMode,
              home: child,
            );
          },
          child: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_theme_test',
            themeController: themeController,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts in Light mode with bright Material 3 surface
      final lightContext = tester.element(find.byType(HomeHubPage));
      final lightSurface = Theme.of(lightContext).colorScheme.surface;
      expect(Theme.of(lightContext).brightness, Brightness.light);
      expect(lightSurface.computeLuminance(), greaterThan(0.8));

      // Tap AppBar toggle: light -> system -> dark
      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.system);

      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.dark);

      final darkContext = tester.element(find.byType(HomeHubPage));
      final darkSurface = Theme.of(darkContext).colorScheme.surface;
      expect(Theme.of(darkContext).brightness, Brightness.dark);
      expect(darkSurface.computeLuminance(), lessThan(0.2));
      expect(darkSurface, isNot(lightSurface));
      expect(tester.takeException(), isNull);

      // Verify persistence in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CadenceThemeController.storageKey), 'dark');

      // Tap once more: dark -> light
      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.light);
      expect(prefs.getString(CadenceThemeController.storageKey), 'light');
    });

    testWidgets(
        'switches theme mode directly from Settings SegmentedButton without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final syncSession = TestSyncSessionController(localPlayer: localPlayer);
      final themeController = CadenceThemeController(
        initialMode: ThemeMode.system,
      );
      addTearDown(() async {
        themeController.dispose();
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeController,
          builder: (context, child) {
            return MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeController.themeMode,
              home: child,
            );
          },
          child: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_settings_theme',
            themeController: themeController,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Settings via NavigationRail
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_theme_mode_segmented')),
        findsOneWidget,
      );

      await tester.tap(find.text('暗黑'));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.dark);
      expect(
        Theme.of(tester.element(find.byType(HomeHubPage))).brightness,
        Brightness.dark,
      );

      await tester.tap(find.text('明亮'));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.light);
      expect(
        Theme.of(tester.element(find.byType(HomeHubPage))).brightness,
        Brightness.light,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
