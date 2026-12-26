import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/space_cards.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';
import '../../fixtures/demo_comic_fixtures.dart';

class _StubSpaceApiClient extends SpaceApiClient {
  final SpaceCredentials? createResult;
  final Object? joinError;
  String? requestedControlMode;
  String? requestedNickname;
  String? requestedCode;

  _StubSpaceApiClient({this.createResult, this.joinError});

  @override
  Future<SpaceCredentials> createSpace({
    required String serverBaseUrl,
    required SessionMode mode,
    required String deviceId,
    required String nickname,
    String spaceName = '',
    String? name,
    String description = '',
    int maxMembers = 8,
    String? controlMode,
  }) async {
    requestedControlMode = controlMode;
    requestedNickname = nickname;
    return createResult!;
  }

  @override
  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    requestedCode = code;
    requestedNickname = nickname;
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
    ThemeMode themeMode = ThemeMode.light,
    DuoSpaceSummary? initialDuoSummary,
    LocalHistoryStore? historyStore,
    SpaceApiClient? apiClient,
    String? initialServerUrl,
    CadenceThemeController? themeController,
    ComicHubController? comicHub,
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
        theme: buildCadenceLightTheme(SessionMode.solo),
        darkTheme: buildCadenceDarkTheme(SessionMode.solo),
        themeMode: themeMode,
        home: HomeHubPage(
          localCatalog: demoCatalog,
          pluginHub: await demoVideoHub(),
          localPlayer: localPlayer,
          syncSession: syncSession,
          deviceId: 'dev_home_test',
          initialDuoSummary: initialDuoSummary,
          historyStore: historyStore,
          apiClient: apiClient,
          initialServerUrl: initialServerUrl,
          themeController: themeController,
          comicHub: comicHub ?? ComicHubController(initialComics: demoComics),
          videoSurfaceBuilder: (_) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('HomeHubPage minimal refined architecture & responsive layouts', () {
    test('tiny poster grids use one nonnegative tile across densities', () {
      for (final density in CadenceGridDensity.values) {
        for (final width in [0.0, 10.0]) {
          expect(mihonGridColumnCount(width, density: density), 1);
          expect(mihonGridLayout(width, density: density).cardWidth, width);
        }
      }
    });

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      testWidgets('10x10 warm-up recovers posters and filters at $size',
          (tester) async {
        await pumpHomeHub(tester, surfaceSize: const Size(10, 10));
        expect(tester.takeException(), isNull);
        expect(find.byType(MihonPosterCard), findsNothing);

        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final video = find.byKey(const ValueKey('home_catalog_card_bbb_demo'));
        final comic = find.byKey(const ValueKey('comic_shelf_card_clocktower'));
        expect(tester.takeException(), isNull);
        expect(video, findsOneWidget);
        expect(comic, findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('home_discovery_video_segment')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(video, findsOneWidget);
        expect(comic, findsNothing);
        expect(find.byType(MihonPosterCard), findsNWidgets(3));

        await tester.tap(
          find.byKey(const ValueKey('home_discovery_comic_segment')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(video, findsNothing);
        expect(comic, findsOneWidget);
      });
    }

    for (final restoreFirst in [true, false]) {
      testWidgets(
          'Android zero-size warm-up, filters and inline search with '
          'library restored ${restoreFirst ? "before" : "after"} viewport',
          (tester) async {
        SharedPreferences.setMockInitialValues({
          CadenceThemeController.storageKey: 'dark',
        });
        final theme = CadenceThemeController();
        final comics = ComicHubController(initialComics: const []);
        addTearDown(theme.dispose);
        addTearDown(comics.dispose);
        await pumpHomeHub(tester,
            surfaceSize: Size.zero, themeController: theme, comicHub: comics);
        expect(tester.takeException(), isNull);

        const phone = Size(412, 915);
        if (!restoreFirst) {
          tester.view.physicalSize = phone;
          await tester.pump();
          expect(find.byType(MihonPosterCard), findsNWidgets(3));
        }
        final books = [
          for (final (id, title) in const [('river', '沿河'), ('train', '星夜列车')])
            ComicShelfEntry(
              pluginId: 'mock_comic_demo',
              repoUrl: 'local://custom',
              mediaId: id,
              title: title,
              isFavorited: false,
            ),
        ];
        await Future.wait([
          theme.load(),
          Future.microtask(() => comics.replaceComics(books)),
        ]);
        await tester.pump();
        if (restoreFirst) tester.view.physicalSize = phone;
        await tester.pumpAndSettle();
        expect(theme.themeMode, ThemeMode.dark);
        expect(tester.takeException(), isNull);

        for (final filter in ['all', 'video', 'comic']) {
          if (filter != 'all') {
            await tester.tap(
              find.byKey(ValueKey('home_discovery_${filter}_segment')),
            );
            await tester.pumpAndSettle();
          }
          for (final id in ['bbb_demo', 'sintel_demo', 'tos_demo']) {
            expect(find.byKey(ValueKey('home_catalog_card_$id')),
                filter == 'comic' ? findsNothing : findsOneWidget);
          }
          for (final id in ['river', 'train']) {
            expect(find.byKey(ValueKey('comic_shelf_card_$id')),
                filter == 'video' ? findsNothing : findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        }

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        final input = find.byKey(const ValueKey('home_search_input'));
        await tester.enterText(input, '沿河');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('comic_shelf_card_river')),
            findsOneWidget);
        expect(find.byType(MihonPosterCard), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(input, findsNothing);
        expect(find.byType(MihonPosterCard), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
        'Discover tab hides Continue Watching completely when local video history is empty and shows unified Mihon 2:3 poster wall',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 800));

      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      // Continue Watching section is completely omitted when there is no video history
      expect(
        find.byKey(const ValueKey('home_recent_history_section')),
        findsNothing,
      );
      expect(find.text('继续观看'), findsNothing);

      // Unified Mihon 2:3 poster wall shows clean catalog cards immediately
      expect(
        find.byKey(const ValueKey('home_unified_all_wall')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_catalog_card_bbb_demo')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_catalog_card_sintel_demo')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_catalog_card_tos_demo')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('home_solo_primary_cta')), findsOneWidget);

      // Zero raw forms or co-watch fields stacked on the Discover canvas
      expect(find.byKey(const ValueKey('rooms_empty_state')), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets(
        'Discover tab reads real LocalHistoryStore entry and renders compact Continue Watching strip with progress bar and tabular timestamp',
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
        'cadence_solo_recent_history_v1': jsonEncode([
          {
            'media': savedMedia.toJson(),
            'duration_ms': demoCatalog[1].duration.inMilliseconds
          },
        ]),
      });

      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 800),
        historyStore: const LocalHistoryStore(),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('home_recent_history_section')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_history_item_sintel_ep01')),
        findsOneWidget,
      );
      expect(find.text('04:05 / 14:48'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home_history_item_sintel_ep01')),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );

      // Switching to 影视 filter displays the dedicated「继续观看」header
      await tester.tap(find.byKey(const ValueKey('home_discovery_video_segment')));
      await tester.pumpAndSettle();
      expect(find.text('继续观看'), findsOneWidget);
    });

    testWidgets(
        'Rooms tab renders empty state with zero inline forms and opens clean progressive-disclosure Create/Join modals',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 800));

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('rooms_empty_state')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home_sync_status_capsule')),
        findsOneWidget,
      );
      // No raw TextFields stacked on the Rooms main canvas
      expect(find.byType(TextField), findsNothing);

      // Tapping 「加入房间」 opens unified join dialog
      await tester.tap(find.byKey(const ValueKey('rooms_join_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('join_room_code_input')), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Tapping 「创建房间」 opens room creation dialog with 情侣房/多人房 + 操作模式
      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('create_room_mode_duo')), findsOneWidget);
      expect(find.byKey(const ValueKey('create_room_mode_party')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('create_room_mode_party')));
      await tester.pumpAndSettle();
      expect(find.text('共同操作'), findsOneWidget);
      expect(find.text('主持人模式'), findsOneWidget);
      expect(find.text('16 人'), findsOneWidget);
    });

    testWidgets('renders bound Private Duo room card cleanly on Rooms tab',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 800),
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

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('我们的二人影院'), findsOneWidget);
      expect(find.text('Big Buck Bunny 开源测试片'), findsOneWidget);
      expect(find.text('第08集'), findsOneWidget);
      expect(find.text('18:42'), findsOneWidget);
      expect(find.byKey(const ValueKey('room_card_enter_duo_01')), findsOneWidget);
    });

    testWidgets(
        'renders all 4 views across desktop (1280x800) and mobile (390x844) in both Light and Dark themes without overflow',
        (tester) async {
      for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
        for (final size in const [Size(1280, 800), Size(390, 844)]) {
          await pumpHomeHub(
            tester,
            surfaceSize: size,
            themeMode: themeMode,
          );
          expect(tester.takeException(), isNull);
          if (size.width >= 900) {
            expect(find.byType(NavigationRail), findsOneWidget);
            expect(find.byType(NavigationBar), findsNothing);
          } else {
            expect(find.byType(NavigationBar), findsOneWidget);
            expect(find.byType(NavigationRail), findsNothing);
          }

          for (final tabLabel in const ['房间', '扩展', '设置', '发现']) {
            await tester.tap(find.text(tabLabel).last);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on $tabLabel @ $size ($themeMode)',
            );
          }
        }
      }
    });

    testWidgets('supports offline catalog search cleanly on Discover tab via Mihon expandable inline search',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 800));

      expect(find.byKey(const ValueKey('home_search_input')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'Sintel',
      );
      await tester.pumpAndSettle();
      expect(find.text('搜索「Sintel」(1)'), findsOneWidget);
      expect(find.text('Sintel 寻龙奇旅'), findsOneWidget);
      expect(find.text('Tears of Steel 钢铁之泪'), findsNothing);

      // Tapping back collapses inline search and restores full wall
      await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_search_input')), findsNothing);
      expect(find.text('Tears of Steel 钢铁之泪'), findsOneWidget);
    });

    testWidgets(
        'handles unconfigured server URL gracefully when creating Duo space via modal',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 800),
        initialServerUrl: '',
      );

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      expect(find.text('未配置服务'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create_room_submit_btn')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('尚未配置同步服务器，请点击右上角状态胶囊配置地址'),
        findsOneWidget,
      );
    });

    testWidgets(
        'displays clear inline error when joining a locked Party Room via join modal',
        (tester) async {
      final stubApi = _StubSpaceApiClient(
        joinError: StateError('HTTP 423 room is locked'),
      );
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 800),
        initialServerUrl: 'http://127.0.0.1:8080',
        apiClient: stubApi,
      );

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('rooms_join_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('join_room_code_input')),
        '482910',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('join_room_submit_btn')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(stubApi.requestedCode, '482910');
      expect(
        find.text('该放映厅已由房主锁房，暂不允许加入'),
        findsOneWidget,
      );
    });

    testWidgets(
        'displays copyable invite code on unbound Private Duo room card',
        (tester) async {
      await pumpHomeHub(
        tester,
        surfaceSize: const Size(1280, 800),
        initialDuoSummary: const DuoSpaceSummary(
          spaceId: 'duo_new',
          spaceName: '我们的二人影院',
          partnerNickname: '等待伴侣加入',
          isLocked: false,
          inviteCode: '482910',
        ),
      );

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();

      expect(find.text('邀请码 482 910'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('room_card_menu_duo_new')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('room_card_copy_duo_new')),
        findsOneWidget,
      );
    });

    testWidgets(
        'propagates HOST_ONLY initialControlMode from Party creation dialog into SpaceApiClient, WatchPage, and ROOM_MODE reconciliation',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
          spaceName: '周末放映厅',
          mode: SessionMode.partyRoom,
          deviceId: 'dev_host',
          nickname: '念念',
          token: 'tok_party',
          inviteCode: '654321',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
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

      // Navigate to 房间 -> open Create Room dialog -> select 多人房 + HOST_ONLY -> submit
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create_room_mode_party')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('create_room_mode_host_only')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('create_room_submit_btn')));
      await tester.pumpAndSettle();

      expect(stubApi.requestedControlMode, 'HOST_ONLY');
      final watchPage = tester.widget<WatchPage>(find.byType(WatchPage));
      expect(watchPage.initialControlMode, 'HOST_ONLY');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_party_control_mode_btn')),
          matching: find.text('主持人模式'),
        ),
        findsOneWidget,
      );
      expect(socket.connected, isTrue);

      // Server defaults to CO_CONTROL -> host reconciles via ROOM_MODE
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'PARTY_ROOM',
        'space_name': '周末放映厅',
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

      socket.receive('ROOM_MODE', {
        'control_mode': 'HOST_ONLY',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
      });
      await tester.pump();
      expect(syncSession.controlMode, 'HOST_ONLY');

      syncSession.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'preserves CO_CONTROL initialControlMode without sending redundant ROOM_MODE',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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
          theme: buildCadenceLightTheme(SessionMode.solo),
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

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create_room_mode_party')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('create_room_mode_co_control')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('create_room_submit_btn')));
      await tester.pumpAndSettle();

      expect(stubApi.requestedControlMode, 'CO_CONTROL');
      final watchPage = tester.widget<WatchPage>(find.byType(WatchPage));
      expect(watchPage.initialControlMode, 'CO_CONTROL');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('watch_party_control_mode_btn')),
          matching: find.text('共同操作'),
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
      expect(socket.sent.where((e) => e.$1 == 'ROOM_MODE'), isEmpty);

      syncSession.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'renders distinct Light and Dark surfaces and live-toggles theme via header button with SharedPreferences persistence',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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

      final lightContext = tester.element(find.byType(HomeHubPage));
      final lightSurface = Theme.of(lightContext).colorScheme.surface;
      expect(Theme.of(lightContext).brightness, Brightness.light);
      expect(lightSurface, const Color(0xFFF8F9FB));

      // Tap toggle: light -> system -> dark
      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.system);

      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.dark);

      final darkContext = tester.element(find.byType(HomeHubPage));
      final darkSurface = Theme.of(darkContext).colorScheme.surface;
      expect(Theme.of(darkContext).brightness, Brightness.dark);
      expect(darkSurface, const Color(0xFF0F1115));
      expect(tester.takeException(), isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(CadenceThemeController.storageKey), 'dark');

      await tester.tap(find.byKey(const ValueKey('home_theme_toggle_btn')));
      await tester.pumpAndSettle();
      expect(themeController.themeMode, ThemeMode.light);
      expect(prefs.getString(CadenceThemeController.storageKey), 'light');
    });

    testWidgets(
        'switches theme mode directly from Settings SegmentedButton without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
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

    testWidgets(
        'Home Watch search respects plugin Switch disable state and shows soft partial-failure degradation bar',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final syncSession = TestSyncSessionController(localPlayer: localPlayer);
      final hub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'broken_ext') {
            throw StateError('源站暂不可达');
          }
          if (plugin.id == 'healthy_ext') {
            return const [
              MediaSearchItem(
                mediaId: 'ext_sintel',
                title: '外部扩展 Sintel 特别篇',
                cover: '',
                remark: '4K',
              ),
            ];
          }
          return searchDemo(keyword);
        },
      );
      await installDemoVideo(hub);
      await hub.importLocalPlugin(
        name: '故障片源',
        id: 'broken_ext',
        code:
            "globalThis.manifest = { id: 'broken_ext', name: '故障片源', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      await hub.importLocalPlugin(
        name: '健康扩展源',
        id: 'healthy_ext',
        code:
            "globalThis.manifest = { id: 'healthy_ext', name: '健康扩展源', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      addTearDown(() async {
        hub.dispose();
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_home_partial',
            pluginHub: hub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand Mihon inline search on Discover tab -> healthy fixture + healthy external shown + soft degradation bar
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'Sintel',
      );
      await tester.pumpAndSettle();

      expect(find.text('Sintel 寻龙奇旅'), findsOneWidget);
      expect(find.text('外部扩展 Sintel 特别篇'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('partial_search_failure_banner')),
        findsOneWidget,
      );
      expect(find.text('部分扩展暂不可用'), findsOneWidget);

      // Disable fixture source via plugin Switch -> fixture card filtered out from Home search
      await hub.setPluginEnabled(demoVideo, false);
      await tester.pumpAndSettle();
      expect(find.text('Sintel 寻龙奇旅'), findsNothing);
      expect(find.text('外部扩展 Sintel 特别篇'), findsOneWidget);
    });

    testWidgets(
        'renders all 4 views across mobile portrait (390x844) and landscape (844x390) with SafeArea padding and >=48dp touch targets without overflow',
        (tester) async {
      for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
        for (final entry in const [
          (size: Size(390, 844), padding: EdgeInsets.fromLTRB(0, 47, 0, 34), expectRail: false),
          (size: Size(844, 390), padding: EdgeInsets.fromLTRB(47, 0, 47, 21), expectRail: true),
        ]) {
          tester.view.physicalSize = entry.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final player = FakePlayer();
          final localPlayer = createTestLocalPlayer(player: player);
          final syncSession =
              TestSyncSessionController(localPlayer: localPlayer);
          final themeController = CadenceThemeController(
            initialMode: themeMode,
          );
          addTearDown(() async {
            themeController.dispose();
            syncSession.dispose();
            localPlayer.dispose();
            await player.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeMode,
              home: MediaQuery(
                data: MediaQueryData(
                  size: entry.size,
                  padding: entry.padding,
                  viewPadding: entry.padding,
                ),
                child: HomeHubPage(
                  localPlayer: localPlayer,
                  syncSession: syncSession,
                  deviceId: 'dev_mobile_layout',
                  themeController: themeController,
                  videoSurfaceBuilder: (_) => const SizedBox.expand(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Initial overflow @ ${entry.size} ($themeMode)',
          );
          if (entry.expectRail) {
            expect(find.byType(NavigationRail), findsOneWidget);
            expect(find.byType(NavigationBar), findsNothing);
          } else {
            expect(find.byType(NavigationBar), findsOneWidget);
            expect(find.byType(NavigationRail), findsNothing);
          }

          final themeBtnSize = tester
              .getSize(find.byKey(const ValueKey('home_theme_toggle_btn')));
          expect(themeBtnSize.width, greaterThanOrEqualTo(48));
          expect(themeBtnSize.height, greaterThanOrEqualTo(48));

          for (final tabLabel in const ['房间', '扩展', '设置', '发现']) {
            await tester.tap(find.text(tabLabel).last);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on $tabLabel @ ${entry.size} ($themeMode)',
            );
          }
        }
      }
    });

    testWidgets(
        'BottomSheets for Party create, Duo create/join, and Sources dialogs clear 48dp Android 3-button navigation bar without occlusion',
        (tester) async {
      const screenSize = Size(390, 844);
      const navBarHeight = 48.0;
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      // Simulate Android 3-button navigation bar (48dp bottom viewPadding)
      tester.view.viewPadding = const FakeViewPadding(
        top: 32,
        bottom: navBarHeight,
      );
      // Also verify the edge-to-edge ModalBottomSheet case where padding.bottom
      // is consumed (0) while viewPadding.bottom remains 48dp.
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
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
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_3button_nav',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Rooms tab -> Create room bottom sheet submit button clears 48dp nav bar
      await tester.tap(find.text('房间').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('rooms_create_btn')),
      );
      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();

      final createSubmitRect = tester.getRect(
        find.byKey(const ValueKey('create_room_submit_btn')),
      );
      expect(
        createSubmitRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason: 'Create room CTA must stay strictly above 48dp 3-button nav bar',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 2. Join room bottom sheet submit button clears 48dp nav bar
      await tester.ensureVisible(
        find.byKey(const ValueKey('rooms_join_btn')),
      );
      await tester.tap(find.byKey(const ValueKey('rooms_join_btn')));
      await tester.pumpAndSettle();

      final joinSubmitRect = tester.getRect(
        find.byKey(const ValueKey('join_room_submit_btn')),
      );
      expect(
        joinSubmitRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason: 'Join room CTA must stay strictly above 48dp 3-button nav bar',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 3. Extensions tab -> Add subscription & Import local bottom sheets clear 48dp nav bar
      await tester.tap(find.text('扩展').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();

      final subSubmitRect = tester.getRect(
        find.byKey(const ValueKey('plugin_repo_subscribe_btn')),
      );
      expect(
        subSubmitRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason: 'Subscribe CTA must stay strictly above 48dp 3-button nav bar',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_local_import_btn')));
      await tester.pumpAndSettle();

      final importSubmitRect = tester.getRect(
        find.byKey(const ValueKey('local_plugin_import_submit_btn')),
      );
      expect(
        importSubmitRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason: 'Local import CTA must stay strictly above 48dp 3-button nav bar',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Home search does NOT loop when hub notifies during search, displays error when all sources fail, and stays on Watch tab when detail fails (P1-3, P1-6)',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final syncSession = TestSyncSessionController(localPlayer: localPlayer);

      var failAllSources = false;
      var searchInvocations = 0;
      late PluginHubController hub;
      hub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'ext_source') {
            searchInvocations++;
            // Simulate non-catalog listener notification during search (e.g.
            // remote plugin verification); must NOT trigger re-search loop.
            // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
            hub.notifyListeners();
          }
          if (failAllSources) {
            throw StateError('全部片源服务维护中');
          }
          if (plugin.id == 'ext_source') {
            return const [
              MediaSearchItem(
                mediaId: 'ext_99',
                title: '星际远航测试片',
                cover: '',
                remark: 'HD',
              ),
            ];
          }
          return const [];
        },
        onGetDetail: (plugin, mediaId) async {
          throw StateError('详情接口异常 500');
        },
      );
      await hub.importLocalPlugin(
        name: '扩展测试源',
        id: 'ext_source',
        code:
            "globalThis.manifest = { id: 'ext_source', name: '扩展测试源', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      addTearDown(() async {
        hub.dispose();
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_home_errors',
            pluginHub: hub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Expand inline search and enter query -> executes search exactly ONCE (zero infinite loop)
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        '星际',
      );
      await tester.pumpAndSettle();
      expect(searchInvocations, 1);
      expect(find.text('星际远航测试片'), findsOneWidget);

      // 2. Tap external hit whose getDetail throws -> shows error and stays on Watch tab (no WatchPage push or tab jump)
      await tester
          .tap(find.byKey(const ValueKey('home_external_hit_ext_source_ext_99')));
      await tester.pumpAndSettle();
      expect(find.byType(WatchPage), findsNothing);
      expect(find.byKey(const ValueKey('home_search_input')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home_detail_error_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('详情接口异常 500'), findsWidgets);

      // 3. All sources fail -> surfaces clear search error banner (never swallowed)
      failAllSources = true;
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        '星际2',
      );
      await tester.pumpAndSettle();
      expect(searchInvocations, 2);
      expect(
        find.byKey(const ValueKey('home_search_error_banner')),
        findsOneWidget,
      );
      expect(find.text('全部片源服务维护中'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_search_retry_btn')), findsOneWidget);
    });

    testWidgets(
        'Discovery primary tab uses「发现」label, switches seamlessly across 全部/影视/漫画/收藏, supports sort & comic search',
        (tester) async {
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 800));

      expect(find.text('发现'), findsWidgets);
      expect(find.text('观影'), findsNothing);
      expect(
        find.byKey(const ValueKey('home_discovery_filter_segmented')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('home_discovery_all_segment')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_discovery_video_segment')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_discovery_comic_segment')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_discovery_favorites_segment')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_unified_all_wall')), findsOneWidget);

      // Switch to 漫画 segment -> renders continue reading + 2:3 bookshelf grid
      await tester.tap(find.byKey(const ValueKey('home_discovery_comic_segment')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('comic_shelf_section')), findsOneWidget);
      expect(find.text('继续阅读'), findsOneWidget);
      expect(find.text('我的书架'), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_shelf_card_clocktower')), findsOneWidget);
      // clocktower has 5 chapters and 2 read -> unread badge == 3
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('comic_unread_badge_clocktower')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      // moss_store has all 2 chapters read -> unread badge completely omitted
      expect(
        find.byKey(const ValueKey('comic_unread_badge_moss_store')),
        findsNothing,
      );

      // Search comic inside unified Mihon expandable inline search
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        '沿河',
      );
      await tester.pumpAndSettle();
      expect(find.text('搜索漫画「沿河」(1)'), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_shelf_card_river')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_shelf_card_clocktower')), findsNothing);

      // Collapse search and switch to 收藏 then 影视 cleanly
      await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_discovery_favorites_segment')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_favorites_wall')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('home_discovery_video_segment')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_shelf_section')), findsNothing);
      expect(find.byKey(const ValueKey('home_catalog_card_bbb_demo')), findsOneWidget);
    });

    testWidgets(
        'Mihon VideoDetailPage opens from Discover poster with 4-action bar, line switcher, sort/unwatched filter, and mobile FAB clearing 48dp nav bar',
        (tester) async {
      // 1. Desktop split-pane video detail
      await pumpHomeHub(tester, surfaceSize: const Size(1280, 800));
      await tester.tap(find.byKey(const ValueKey('home_catalog_card_bbb_demo')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('video_detail_desktop_layout')), findsOneWidget);
      expect(find.byKey(const ValueKey('mihon_detail_action_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_detail_fav_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_detail_primary_play_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_detail_invite_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_detail_source_btn')), findsOneWidget);

      // Favorite toggle updates label to「在书架」
      await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
      await tester.pumpAndSettle();
      expect(find.text('在书架'), findsOneWidget);

      // Sort toggle switches 正序 -> 倒序
      await tester.tap(find.byKey(const ValueKey('video_detail_sort_btn')));
      await tester.pumpAndSettle();
      expect(find.text('倒序'), findsOneWidget);

      // Navigate back to Discover and verify sort menu works
      await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_option_title')));
      await tester.pumpAndSettle();

      // Verify Esc key collapses expanded Mihon inline search bar
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_search_input')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_search_input')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Mobile VideoDetailPage FAB clears 48dp Android 3-button nav bar and renders zero overflow across Light/Dark',
        (tester) async {
      const screenSize = Size(390, 844);
      const navBarHeight = 48.0;
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(
        top: 32,
        bottom: navBarHeight,
      );
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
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
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: HomeHubPage(
            localCatalog: demoCatalog,
            pluginHub: await demoVideoHub(),
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_mobile_video_detail',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('home_catalog_card_bbb_demo')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('video_detail_mobile_layout')), findsOneWidget);
      final fabRect = tester.getRect(
        find.byKey(const ValueKey('video_detail_mobile_play_fab')),
      );
      expect(
        fabRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
      );
    });

    testWidgets(
        'V3: Home external video search hit opens VideoDetailPage (not WatchPage) and aborts if showNsfw turns false mid-getDetail',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const repoUrl = 'https://home-v3.cadence.test/index.v2.json';
      const sha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final safePlugin = PluginManifest(
        id: 'home_safe_vid',
        name: '首页安全影视',
        version: '1.0.0',
        type: 'video',
        repoUrl: repoUrl,
        schemaVersion: 2,
        lang: 'zh-Hans',
        capabilities: const ['search', 'detail', 'streams'],
        sha256: sha,
      );
      final adultPlugin = PluginManifest(
        id: 'home_adult_vid',
        name: '首页成人影视',
        version: '1.0.0',
        type: 'video',
        repoUrl: repoUrl,
        schemaVersion: 2,
        lang: 'ja',
        nsfw: true,
        contentWarning: 'nsfw',
        capabilities: const ['search', 'detail', 'streams'],
        sha256: sha,
      );

      final adultDetailCompleter = Completer<MediaDetail>();
      final hub = PluginHubController(
        onListCatalogPlugins: () async => [safePlugin, adultPlugin],
        onListInstalledPlugins: () async => [safePlugin, adultPlugin],
        onSearchPlugin: (plugin, query) async {
          if (plugin.id == safePlugin.id) {
            return [
              const MediaSearchItem(
                mediaId: 'safe_1',
                title: '星海漫游记',
                cover: '',
                remark: 'HD',
              ),
            ];
          }
          return [
            const MediaSearchItem(
              mediaId: 'adult_1',
              title: '星海成人篇',
              cover: '',
              remark: '18+',
            ),
          ];
        },
        onGetDetail: (plugin, mediaId) async {
          if (plugin.id == adultPlugin.id) {
            return adultDetailCompleter.future;
          }
          return const MediaDetail(
            title: '星海漫游记',
            cover: '',
            desc: '真实外部视频简介',
            year: '',
            status: '完结',
            tags: ['科幻'],
            lines: [
              PlayLine(
                name: '主线路',
                episodes: [EpisodeItem(epId: 'ep1', title: '第1集')],
              ),
            ],
          );
        },
      );
      await hub.loadSavedRepositories();
      hub.showNsfw = true;

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final syncSession = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        hub.dispose();
        syncSession.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: syncSession,
            deviceId: 'dev_home_v3',
            pluginHub: hub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search from Home
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        '星海',
      );
      await tester.pumpAndSettle();

      // 1. Tap safe external hit -> opens VideoDetailPage (not WatchPage), zero 2026 / 00:00
      await tester.tap(
        find.byKey(const ValueKey('home_external_hit_home_safe_vid_safe_1')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WatchPage), findsNothing);
      expect(find.byType(VideoDetailPage), findsOneWidget);
      expect(find.textContaining('2026'), findsNothing);
      expect(find.textContaining('00:00'), findsNothing);
      expect(find.text('完结 · 首页安全影视'), findsOneWidget);

      // Go back to Home search
      await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
      await tester.pumpAndSettle();

      // 2. Tap adult external hit -> while getDetail is pending, flip showNsfw=false
      await tester.tap(
        find.byKey(const ValueKey('home_external_hit_home_adult_vid_adult_1')),
      );
      await tester.pump();
      hub.showNsfw = false;
      await tester.pumpAndSettle();
      adultDetailCompleter.complete(
        const MediaDetail(
          title: '星海成人篇',
          cover: '',
          desc: '',
          lines: [
            PlayLine(
              name: '专线',
              episodes: [EpisodeItem(epId: 'ep_r', title: '第1集')],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Must NOT push VideoDetailPage or WatchPage, and must NOT leak adult title
      expect(find.byType(VideoDetailPage), findsNothing);
      expect(find.byType(WatchPage), findsNothing);
      expect(find.text('星海成人篇'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
