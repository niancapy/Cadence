import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_reader_adapter.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/features/watch_room/widgets/watch_sync_overlays.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_comic_fixtures.dart';

class _RecordingRoomsApiClient extends SpaceApiClient {
  Map<String, RoomSummaryItem> summaryResponse;
  bool throwOnSummary = false;
  int leaveStatus = 0;

  SessionMode? lastCreateMode;
  String? lastCreateName;
  String? lastCreateDesc;
  String? lastCreateControlMode;
  int? lastCreateMaxMembers;
  String? lastJoinCode;
  final List<String> leftSpaceIds = [];
  int summaryFetchCount = 0;

  _RecordingRoomsApiClient({
    super.credentialsStore,
    super.dio,
    this.summaryResponse = const {},
  });

  @override
  Future<Map<String, RoomSummaryItem>> fetchRoomSummaries({
    required String serverBaseUrl,
    required List<SpaceCredentials> spaces,
  }) async {
    summaryFetchCount++;
    if (throwOnSummary) throw StateError('offline');
    return summaryResponse;
  }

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
    lastCreateMode = mode;
    lastCreateName = name ?? spaceName;
    lastCreateDesc = description;
    lastCreateControlMode = controlMode;
    lastCreateMaxMembers = maxMembers;
    final creds = SpaceCredentials(
          serverBaseUrl: serverBaseUrl,
          spaceId: mode == SessionMode.duoPrivate ? 'duo_created' : 'pty_created',
          spaceName: (name ?? spaceName).isEmpty
              ? (mode == SessionMode.duoPrivate ? '我们的情侣房' : '好友多人房')
              : (name ?? spaceName),
          description: description,
          ownerId: deviceId,
          mode: mode,
          controlMode: controlMode ?? 'CO_CONTROL',
          deviceId: deviceId,
          nickname: nickname,
          token: 'tok_created',
          inviteCode: '654321',
        );
    await credentialsStore?.save(creds, maxMembers: maxMembers);
    return creds;
  }

  @override
  Future<SpaceCredentials> joinSpaceByCode({
    required String serverBaseUrl,
    required String code,
    required String deviceId,
    required String nickname,
  }) async {
    lastJoinCode = code;
    final creds = SpaceCredentials(
          serverBaseUrl: serverBaseUrl,
          spaceId: 'pty_joined',
          spaceName: '加入的房间',
          mode: SessionMode.partyRoom,
          deviceId: deviceId,
          nickname: nickname,
          token: 'tok_joined',
          inviteCode: code,
        );
    await credentialsStore?.save(creds);
    return creds;
  }

  @override
  Future<bool> leaveSpace(SpaceCredentials credentials) async {
    if (leaveStatus != 0) return super.leaveSpace(credentials);
    leftSpaceIds.add(credentials.spaceId);
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Track C: Navigation, Rooms Hub, Duo Reactions, Party Controls & Split Settings', () {
    testWidgets(
        'Main navigation replaces「同看」with「房间」and renders all 4 tabs across 4 viewport sizes (1280x800, 390x844, 844x390, 320x700) without overflow or nav bar occlusion',
        (tester) async {
      const sizes = [
        Size(1280, 800),
        Size(390, 844),
        Size(844, 390),
        Size(320, 700),
      ];

      for (final size in sizes) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        if (size.width < 600) {
          tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
        } else {
          tester.view.resetViewPadding();
          tester.view.resetPadding();
        }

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
              deviceId: 'dev_nav',
              themeController: themeCtrl,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('同看'), findsNothing, reason: 'size=$size');
        expect(find.text('片源'), findsNothing, reason: 'size=$size');

        for (final tab in const ['发现', '房间', '扩展', '设置']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow on $tab @ $size',
          );
        }

        if (size.width < 600) {
          final navBarRect = tester.getRect(find.byType(NavigationBar));
          expect(
            navBarRect.bottom,
            lessThanOrEqualTo(size.height - 48),
            reason: 'Bottom NavigationBar must clear 48dp Android 3-button nav @ $size',
          );
        }

        await tester.pumpWidget(const SizedBox());
        themeCtrl.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });

    testWidgets(
        'Rooms Hub lists saved Duo & Party rooms, syncs live summaries, falls back gracefully offline, creates rooms with full metadata, joins, reconnects, and leaves',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const store = SpaceCredentialsStore();
      const base = 'https://relay.example.com/cadence';
      const duoCreds = SpaceCredentials(
        serverBaseUrl: base,
        spaceId: 'duo_1',
        spaceName: '旧情侣房名',
        mode: SessionMode.duoPrivate,
        deviceId: 'dev_me',
        nickname: '念念',
        ownerId: 'dev_me',
        token: 'tok_duo',
      );
      const partyCreds = SpaceCredentials(
        serverBaseUrl: base,
        spaceId: 'pty_1',
        spaceName: '周五动漫夜',
        description: '本地缓存简介',
        mode: SessionMode.partyRoom,
        controlMode: 'HOST_ONLY',
        deviceId: 'dev_me',
        nickname: '念念',
        ownerId: 'dev_me',
        token: 'tok_pty',
        inviteCode: '482910',
      );
      await store.save(partyCreds, memberCount: 3, maxMembers: 8);
      await store.save(duoCreds, isLocked: true, memberCount: 2, maxMembers: 2);
      final beforeRefresh = await store.listSavedSpaces();
      final dio = Dio();
      addTearDown(() => dio.close(force: true));

      final api = _RecordingRoomsApiClient(
        credentialsStore: store,
        dio: dio,
        summaryResponse: {
          'duo_1': const RoomSummaryItem(
            serverBaseUrl: base,
            spaceId: 'duo_1',
            status: RoomSummaryStatus.ok,
            mode: SessionMode.duoPrivate,
            spaceName: '我们的星空屋',
            isLocked: true,
            ownerId: 'dev_me',
            onlineCount: 2,
            memberCount: 2,
            maxMembers: 2,
            isPlaying: true,
            lastMedia: SharedMediaDescriptor(
              pluginId: 'mock_vod_demo',
              repoUrl: '',
              mediaId: 'sintel_demo',
              lineIndex: 0,
              epId: 'sintel_ep01',
              title: 'Sintel 寻龙奇旅',
              episodeTitle: '第01集',
              startPositionMs: 95000,
            ),
          ),
          'pty_1': const RoomSummaryItem(
            serverBaseUrl: base,
            spaceId: 'pty_1',
            status: RoomSummaryStatus.ok,
            mode: SessionMode.partyRoom,
            spaceName: '周五动漫夜',
            description: '每周五晚九点准时发车',
            controlMode: 'HOST_ONLY',
            ownerId: 'dev_me',
            presenterId: 'dev_b',
            presenterNickname: '小葵',
            onlineCount: 3,
            memberCount: 4,
            maxMembers: 8,
            pauseReason: 'ALL_OFFLINE',
          ),
        },
      );

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      TestSocket? socket;
      final session = SyncSessionController(
        localPlayer: localPlayer,
        credentialsStore: store,
        createClient: (_) => socket = TestSocket(),
      );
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
            deviceId: 'dev_me',
            apiClient: api,
            initialServerUrl: base,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();

      // Live summaries rendered & written back to SpaceCredentialsStore
      expect(api.summaryFetchCount, greaterThanOrEqualTo(1));
      expect(find.text('我们的星空屋'), findsOneWidget);
      expect(find.text('Sintel 寻龙奇旅'), findsOneWidget);
      expect(find.text('01:35'), findsOneWidget);
      expect(find.text('周五动漫夜'), findsOneWidget);
      expect(find.text('每周五晚九点准时发车'), findsOneWidget);
      expect(find.textContaining('我是房主 · 主持人：小葵'), findsOneWidget);
      expect(find.text('在线 3/8 人'), findsOneWidget);

      final persistedDuo =
          await store.load(serverBaseUrl: base, spaceId: 'duo_1');
      expect(persistedDuo?.credentials.spaceName, '我们的星空屋');
      final afterRefresh = await store.listSavedSpaces();
      expect(afterRefresh.map((s) => (s.credentials.spaceId, s.updatedAtMs)),
          beforeRefresh.map((s) => (s.credentials.spaceId, s.updatedAtMs)));

      // Filter by 多人房 hides 情侣房, then reset to 全部
      await tester.tap(find.byKey(const ValueKey('rooms_filter_party')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('room_card_duo_1')), findsNothing);
      expect(find.byKey(const ValueKey('room_card_pty_1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rooms_filter_all')));
      await tester.pumpAndSettle();

      // Offline fallback gracefully displays saved local rooms without crashing
      api.throwOnSummary = true;
      await tester.tap(find.byKey(const ValueKey('rooms_refresh_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rooms_offline_banner')), findsOneWidget);
      expect(find.text('我们的星空屋'), findsOneWidget);
      api.throwOnSummary = false;

      Future<void> leaveParty() async {
        await tester.tap(find.byKey(const ValueKey('room_card_menu_pty_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('room_card_leave_pty_1')));
        await tester.pumpAndSettle();
        await tester.tap(
            find.byKey(const ValueKey('room_leave_confirm_btn_pty_1')));
        await tester.pumpAndSettle();
      }

      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        if (api.leaveStatus == 200) {
          handler.resolve(Response(
              requestOptions: request,
              statusCode: 200,
              data: {'ok': false, 'removed': false}));
        } else {
          handler.reject(DioException(
              requestOptions: request,
              response: Response(
                  requestOptions: request,
                  statusCode: api.leaveStatus,
                  data: 'proxy rejected request')));
        }
      }));
      for (final status in [500, 401, 200]) {
        api.leaveStatus = status;
        await leaveParty();
        final retained =
            await store.load(serverBaseUrl: base, spaceId: 'pty_1');
        expect(retained?.credentials.token, 'tok_pty', reason: 'HTTP $status');
        expect(find.text('退出房间失败，已保留本机记录，请稍后重试'), findsOneWidget);
        expect(find.text('仅从本机移除'), findsOneWidget);
        if (status == 200) {
          await tester.tap(find.text('仅从本机移除'));
          await tester.pumpAndSettle();
          expect(
              await store.load(serverBaseUrl: base, spaceId: 'pty_1'), isNull);
          await store.save(partyCreds);
          await tester.tap(find.byKey(const ValueKey('rooms_refresh_btn')));
          await tester.pumpAndSettle();
        } else {
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
      }
      api.leaveStatus = 0;
      await leaveParty();
      expect(api.leftSpaceIds, contains('pty_1'));
      expect(find.byKey(const ValueKey('room_card_pty_1')), findsNothing);
      expect(
        await store.load(serverBaseUrl: base, spaceId: 'pty_1'),
        isNull,
      );

      // Create Party Room modal forwards spaceName, description, maxMembers & HOST_ONLY
      await tester.tap(find.byKey(const ValueKey('rooms_create_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create_room_mode_party')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('create_room_name_input')),
        '深夜剧场',
      );
      await tester.enterText(
        find.byKey(const ValueKey('create_room_desc_input')),
        '一起看科幻经典',
      );
      await tester.tap(find.byKey(const ValueKey('create_room_max_12')));
      await tester
          .tap(find.byKey(const ValueKey('create_room_mode_host_only')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create_room_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.lastCreateMode, SessionMode.partyRoom);
      expect(api.lastCreateName, '深夜剧场');
      expect(api.lastCreateDesc, '一起看科幻经典');
      expect(api.lastCreateMaxMembers, 12);
      expect(api.lastCreateControlMode, 'HOST_ONLY');
      expect(socket?.connected, isTrue);

      await tester.pumpWidget(const SizedBox());
      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    void mobileView(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);
    }

    for (final size in [const Size(844, 390), const Size(320, 700)]) {
      testWidgets('whisper editor clears the keyboard and controls at $size',
          (tester) async {
        mobileView(tester, size);
        final player = FakePlayer();
        final local = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: local)
          ..applyState(mode: SessionMode.duoPrivate);
        addTearDown(() async {
          session.dispose();
          local.dispose();
          await player.dispose();
        });
        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
          home: WatchPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'me',
              videoSurfaceBuilder: (_) => const SizedBox.expand()),
        ));
        await tester.pumpAndSettle();
        final toggle =
            find.byKey(const ValueKey('watch_duo_reaction_toggle_btn'));
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        final input = find.byKey(const ValueKey('duo_whisper_input'));
        await tester.tap(input);
        await tester.enterText(input, '悄悄话');
        final keyboard = size.width > 700 ? 180.0 : 300.0;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final button = find.byKey(const ValueKey('duo_whisper_send_btn'));
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.getBottomRight(button).dy,
            lessThanOrEqualTo(size.height - keyboard));
        expect(find.byKey(const ValueKey('watch_bottom_hud_opacity')),
            findsNothing);
        await tester.tap(button);
        await tester.pump();
        expect(session.sentDuoReactions.single.text, '悄悄话');
      });
    }

    testWidgets('landscape comic whisper stays tappable above the keyboard',
        (tester) async {
      mobileView(tester, const Size(844, 390));
      final sent = <(DuoReactionKind, String)>[];
      final adapter = ComicReaderAdapter(
        comic: demoComics.first,
        initialSyncState: const ComicSyncSnapshot(mode: SessionMode.duoPrivate),
        onSendDuoReaction: (kind, {text = ''}) => sent.add((kind, text)),
      );
      addTearDown(adapter.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.duoPrivate),
        home: ComicReaderPage(
            adapter: adapter,
            canvasSurfaceBuilder: (_) => const SizedBox.expand()),
      ));
      await tester.pumpAndSettle();
      final canvas =
          find.byKey(const ValueKey('cadence_persistent_comic_canvas'));
      final original = tester.element(canvas);
      final bar = find.byKey(const ValueKey('comic_reader_bottom_bar'));
      await tester
          .tap(find.byKey(const ValueKey('comic_duo_reaction_toggle_btn')));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('duo_whisper_input'));
      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await tester.enterText(input, 'hello');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(bar, findsNothing);
      final send = find.byKey(const ValueKey('duo_whisper_send_btn'));
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.getRect(send).bottom, lessThanOrEqualTo(390 - 180));
      await tester.tap(send);
      await tester.pump();
      expect(sent, [(DuoReactionKind.whisper, 'hello')]);
      FocusManager.instance.primaryFocus!.unfocus();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(bar, findsOneWidget);
      expect(tester.element(canvas), same(original));
    });

    testWidgets('landscape comic shows the latest whisper above the bottom bar',
        (tester) async {
      mobileView(tester, const Size(844, 390));
      final adapter = ComicReaderAdapter(
        comic: demoComics.first,
        initialSyncState: const ComicSyncSnapshot(mode: SessionMode.duoPrivate),
      );
      addTearDown(adapter.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.duoPrivate),
        home: ComicReaderPage(
            adapter: adapter,
            canvasSurfaceBuilder: (_) => const SizedBox.expand()),
      ));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('comic_duo_reaction_toggle_btn')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        adapter.receiveDuoReaction(DuoReactionEvent(
            kind: DuoReactionKind.whisper,
            text: '字' * 48,
            senderId: 'peer',
            senderName: '伙伴',
            colorHex: '#F472B6',
            sentTs: 100 + i));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      final overlay =
          tester.getRect(find.byKey(const ValueKey('duo_reaction_overlay')));
      final bar =
          tester.getRect(find.byKey(const ValueKey('comic_reader_bottom_bar')));
      expect(find.byKey(const ValueKey('duo_reaction_item_102_peer_WHISPER')),
          findsOneWidget);
      expect(overlay.height, greaterThan(0));
      expect(overlay.bottom, lessThan(bar.top));
      expect(overlay.bottom, lessThan(282));
      expect(overlay.bottom, lessThanOrEqualTo(342));
      expect(overlay.overlaps(bar), isFalse);
    });

    testWidgets(
        'Duo intimate reactions work in both WatchPage & ComicReaderPage, respect effectsEnabled toggle, protect keyboard shortcuts, and preserve Red Line 1',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: const SharedMediaDescriptor(
          pluginId: 'mock_vod_demo',
          repoUrl: '',
          mediaId: 'bbb_demo',
          lineIndex: 0,
          epId: 'bbb_hls_1080p',
          title: 'Big Buck Bunny',
          episodeTitle: '1080P',
        ),
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final roomPrefs = RoomPreferencesController();
      addTearDown(() async {
        roomPrefs.dispose();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      session.applyState(
        mode: SessionMode.duoPrivate,
        spaceName: '情侣星空屋',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'https://relay.test',
          spaceId: 'duo_rx',
          spaceName: '情侣星空屋',
          mode: SessionMode.duoPrivate,
          deviceId: 'dev_a',
          nickname: '念念',
          token: 'tok',
        ),
        members: const [
          RoomMemberPresence(
            deviceId: 'dev_a',
            nickname: '念念',
            colorHex: '#F472B6',
            role: 'HOST',
            state: 'ONLINE',
            isOnline: true,
          ),
          RoomMemberPresence(
            deviceId: 'dev_b',
            nickname: '小葵',
            colorHex: '#60A5FA',
            role: 'MEMBER',
            state: 'ONLINE',
            isOnline: true,
          ),
        ],
      );

      var videoBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_a',
            roomPreferences: roomPrefs,
            videoSurfaceBuilder: (_) {
              videoBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(videoBuilds, 1);

      // Open Duo reaction quick bar & send HEART + WHISPER
      await tester
          .tap(find.byKey(const ValueKey('watch_duo_reaction_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('duo_reaction_quick_bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('duo_reaction_btn_HEART')));
      await tester.pumpAndSettle();
      expect(session.sentDuoReactions.last.kind, DuoReactionKind.heart);

      // Re-open bar and send 48-char whisper; Space key inside whisper input must NOT toggle playback
      await tester
          .tap(find.byKey(const ValueKey('watch_duo_reaction_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('duo_whisper_input')));
      await tester.enterText(
        find.byKey(const ValueKey('duo_whisper_input')),
        '这幕好甜呀',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(localPlayer.isPlaying, isFalse);

      await tester.tap(find.byKey(const ValueKey('duo_whisper_send_btn')));
      await tester.pumpAndSettle();
      expect(session.sentDuoReactions.last.kind, DuoReactionKind.whisper);
      expect(session.sentDuoReactions.last.text, '这幕好甜呀');

      // Receive incoming DUO_REACTION -> effect pill shown when effectsEnabled=true
      const rx1 = DuoReactionEvent(
        kind: DuoReactionKind.hug,
        text: '抱抱',
        senderId: 'dev_b',
        senderName: '小葵',
        colorHex: '#F472B6',
        sentTs: 1001,
      );
      session.emitIncomingDuoReaction(rx1);
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(ValueKey('duo_reaction_effect_${rx1.id}')),
        findsOneWidget,
      );

      // Turn off duoIntimateEffectsEnabled -> switches to minimal plain indicator without rebuilding video
      await roomPrefs.update(
        roomPrefs.value.copyWith(duoIntimateEffectsEnabled: false),
      );
      await tester.pump();
      expect(
        find.byKey(ValueKey('duo_reaction_minimal_${rx1.id}')),
        findsOneWidget,
      );
      final haptics = <MethodCall>[];
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.tap(find.byKey(const ValueKey('watch_duo_poke_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final ripple = tester
          .widget<DuoPokeRippleOverlay>(find.byType(DuoPokeRippleOverlay));
      expect(ripple.progress.value, 0);
      expect(find.text('已轻轻戳了戳对方'), findsOneWidget);
      session.emitIncomingBubble(const FloatingBubbleItem(
          id: 'p',
          kind: 'POKE',
          senderNickname: '伙伴',
          colorHex: '#F472B6',
          content: '戳'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(ripple.progress.value, 0);
      expect(find.text('伙伴 戳了你一下'), findsOneWidget);
      expect(haptics, isEmpty);
      expect(videoBuilds, 1,
          reason: 'Red Line 1: video surface must never rebuild');

      await tester.pump(const Duration(seconds: 4));

      // ComicReaderPage Duo intimate reactions + Red Line 1 canvas preservation
      final sentFromComic = <({DuoReactionKind kind, String text})>[];
      final comicAdapter = ComicReaderAdapter(
        comic: demoComics.first,
        initialSyncState: const ComicSyncSnapshot(
          mode: SessionMode.duoPrivate,
          spaceName: '双人漫房',
          myDeviceId: 'dev_a',
          hostDeviceId: 'dev_a',
          members: [
            ComicMemberPosition(
              deviceId: 'dev_a',
              nickname: '念念',
              colorHex: '#F472B6',
              chapterId: 'clocktower:1',
              pageIndex: 0,
              isHost: true,
            ),
            ComicMemberPosition(
              deviceId: 'dev_b',
              nickname: '小葵',
              colorHex: '#60A5FA',
              chapterId: 'clocktower:1',
              pageIndex: 0,
            ),
          ],
        ),
        onSendDuoReaction: (kind, {text = ''}) =>
            sentFromComic.add((kind: kind, text: text)),
      );
      addTearDown(comicAdapter.dispose);

      var comicCanvasBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.duoPrivate),
          home: ComicReaderPage(
            adapter: comicAdapter,
            canvasSurfaceBuilder: (_) {
              comicCanvasBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(comicCanvasBuilds, 1);

      await tester
          .tap(find.byKey(const ValueKey('comic_duo_reaction_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('duo_reaction_btn_LAUGH')));
      await tester.pumpAndSettle();
      expect(sentFromComic.single.kind, DuoReactionKind.laugh);

      comicAdapter.receiveDuoReaction(
        const DuoReactionEvent(
          kind: DuoReactionKind.nudge,
          text: '快翻页',
          senderId: 'dev_b',
          senderName: '小葵',
          colorHex: '#F472B6',
          sentTs: 2002,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('duo_reaction_overlay')), findsOneWidget);
      expect(comicCanvasBuilds, 1, reason: 'Red Line 1: comic canvas never rebuilds');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'Party Room owner edits room settings, transfers & reclaims presenter, non-controller sees presenter hint, and ALL_OFFLINE pause notice clears on resume (Video & Comic)',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: const SharedMediaDescriptor(
          pluginId: 'mock_vod_demo',
          repoUrl: '',
          mediaId: 'bbb_demo',
          lineIndex: 0,
          epId: 'bbb_hls_1080p',
          title: 'Big Buck Bunny',
          episodeTitle: '1080P',
        ),
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      const members = [
        RoomMemberPresence(
          deviceId: 'dev_owner',
          nickname: '房主念念',
          colorHex: '#4CC9B0',
          role: 'HOST',
          state: 'ONLINE',
          isOnline: true,
        ),
        RoomMemberPresence(
          deviceId: 'dev_b',
          nickname: '小葵',
          colorHex: '#7FAEE8',
          role: 'MEMBER',
          state: 'ONLINE',
          isOnline: true,
        ),
        RoomMemberPresence(
          deviceId: 'dev_c',
          nickname: '阿强',
          colorHex: '#E08A7B',
          role: 'MEMBER',
          state: 'ONLINE',
          isOnline: true,
        ),
      ];

      // 1. Owner currently delegated presenter to dev_b, room paused due to ALL_OFFLINE
      session.applyState(
        mode: SessionMode.partyRoom,
        spaceName: '周五影院',
        roomDescription: '旧描述',
        controlMode: 'HOST_ONLY',
        hostDeviceId: 'dev_owner',
        presenterId: 'dev_b',
        pauseReason: 'ALL_OFFLINE',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'https://relay.test',
          spaceId: 'pty_manage',
          spaceName: '周五影院',
          mode: SessionMode.partyRoom,
          controlMode: 'HOST_ONLY',
          ownerId: 'dev_owner',
          deviceId: 'dev_owner',
          nickname: '房主念念',
          token: 'tok',
          inviteCode: '123456',
        ),
        members: members,
      );

      var videoBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.partyRoom),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_owner',
            videoSurfaceBuilder: (_) {
              videoBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ALL_OFFLINE notice visible, then disappears once pauseReason clears
      expect(
        find.byKey(const ValueKey('watch_all_offline_pause_pill')),
        findsOneWidget,
      );
      expect(find.text('所有成员离线已自动暂停，等待续播'), findsOneWidget);
      session.applyState(pauseReason: '');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('watch_all_offline_pause_pill')),
        findsNothing,
      );

      // Open Party management drawer -> verify 房主 & 主持人 badges, 移交主持人 & 收回主持人
      await tester.tap(find.byKey(const ValueKey('watch_party_roster_pill')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('member_badge_owner_dev_owner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('member_badge_presenter_dev_b')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('party_reclaim_presenter_btn')),
        findsOneWidget,
      );

      // Transfer presenter to dev_c, then reclaim as owner
      await tester
          .tap(find.byKey(const ValueKey('party_transfer_presenter_dev_c')));
      await tester.pumpAndSettle();
      expect(session.transferredPresenters, ['dev_c']);
      expect(session.presenterId, 'dev_c');

      await tester
          .tap(find.byKey(const ValueKey('party_reclaim_presenter_btn')));
      await tester.pumpAndSettle();
      expect(session.transferredPresenters, ['dev_c', 'dev_owner']);
      expect(session.presenterId, 'dev_owner');

      // Switch to 房间设置 tab -> edit name, description, and switch to CO_CONTROL
      await tester.tap(find.byKey(const ValueKey('party_manage_tab_settings')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('party_settings_name_input')),
        '周末新厅',
      );
      await tester.enterText(
        find.byKey(const ValueKey('party_settings_desc_input')),
        '大家一起挑片',
      );
      await tester.tap(find.byKey(const ValueKey('party_settings_mode_co')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('party_settings_save_btn')));
      await tester.pumpAndSettle();

      expect(session.roomSettingsUpdates.single.spaceName, '周末新厅');
      expect(session.roomSettingsUpdates.single.description, '大家一起挑片');
      expect(session.roomSettingsUpdates.single.controlMode, 'CO_CONTROL');
      expect(videoBuilds, 1, reason: 'Red Line 1: video surface never rebuilt');

      // 2. Non-owner, non-presenter member in HOST_ONLY sees presenter hint & no Settings tab
      session.applyState(
        controlMode: 'HOST_ONLY',
        presenterId: 'dev_b',
        activeCredentials: const SpaceCredentials(
          serverBaseUrl: 'https://relay.test',
          spaceId: 'pty_manage',
          spaceName: '周末新厅',
          mode: SessionMode.partyRoom,
          controlMode: 'HOST_ONLY',
          ownerId: 'dev_owner',
          deviceId: 'dev_c',
          nickname: '阿强',
          token: 'tok',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch_presenter_control_hint')),
        findsOneWidget,
      );
      expect(find.textContaining('由 小葵 主持中'), findsOneWidget);
      expect(find.byKey(const ValueKey('party_manage_tab_settings')), findsNothing);
      expect(find.byKey(const ValueKey('watch_party_settings_btn')), findsNothing);

      // 3. ComicReaderPage Party room: non-controller hint + ALL_OFFLINE pill + owner settings
      final comicAdapter = ComicReaderAdapter(
        comic: demoComics.first,
        initialSyncState: const ComicSyncSnapshot(
          mode: SessionMode.partyRoom,
          spaceName: '多人漫房',
          roomDescription: '追更中',
          controlMode: 'HOST_ONLY',
          myDeviceId: 'dev_c',
          hostDeviceId: 'dev_owner',
          presenterId: 'dev_b',
          pauseReason: 'ALL_OFFLINE',
          members: [
            ComicMemberPosition(
              deviceId: 'dev_owner',
              nickname: '房主念念',
              colorHex: '#4CC9B0',
              chapterId: 'clocktower:1',
              pageIndex: 0,
              isHost: true,
            ),
            ComicMemberPosition(
              deviceId: 'dev_b',
              nickname: '小葵',
              colorHex: '#7FAEE8',
              chapterId: 'clocktower:1',
              pageIndex: 1,
              isPresenter: true,
            ),
          ],
        ),
      );
      addTearDown(comicAdapter.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.partyRoom),
          home: ComicReaderPage(
            adapter: comicAdapter,
            canvasSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comic_all_offline_pause_pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('comic_presenter_control_hint')),
        findsOneWidget,
      );
      expect(find.textContaining('由 小葵 主持中'), findsOneWidget);
    });

    testWidgets(
        'Settings splits cleanly into 6 Apple HIG Inset Grouped categories (incl. deep 扩展与内容安全 hosting sole 18+ switch) with real VideoPreferences & ComicPreferences persistence and playback wiring',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final prefs = await SharedPreferences.getInstance();
      final videoPrefs = VideoPreferencesController(preferences: prefs);
      final roomPrefs = RoomPreferencesController(preferences: prefs);
      await videoPrefs.load();
      await roomPrefs.load();

      final player = FakePlayer();
      final localPlayer = LocalPlayerController(
        player: player,
        videoPreferences: videoPrefs,
        resolveStream: (_) async => const PlayStreamSource(
          url: 'https://example.invalid/stream.m3u8',
          format: 'hls',
        ),
      );
      final localComic = LocalComicController(
        store: LocalComicStore(preferences: prefs),
        loadPages: (_) async => [
          ComicPageSource(index: 0, url: 'https://example.invalid/0.png'),
        ],
      );
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
      );
      final themeCtrl = CadenceThemeController(initialMode: ThemeMode.light);
      addTearDown(() async {
        themeCtrl.dispose();
        session.dispose();
        localComic.dispose();
        localPlayer.dispose();
        roomPrefs.dispose();
        videoPrefs.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_settings',
            themeController: themeCtrl,
            videoPreferences: videoPrefs,
            roomPreferences: roomPrefs,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Settings on 1280x800 desktop -> 6 categories visible, old「阅读与播放」gone, zero 18+ exposure in top-level subtitles
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_desktop_split')), findsOneWidget);
      expect(find.text('阅读与播放'), findsNothing);
      expect(find.byKey(const ValueKey('settings_cat_appearance')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_cat_video')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_cat_comic')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_cat_rooms')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_cat_safety')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_cat_about')), findsOneWidget);
      // Appearance panel must NOT contain 18+ switch; top-level list must NOT expose 18+ text
      expect(find.byKey(const ValueKey('settings_show_nsfw_switch')), findsNothing);
      expect(find.textContaining('18+'), findsNothing);

      // Deep「扩展与内容安全」category hosts the sole session-only 18+ switch
      await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_panel_safety')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_show_nsfw_switch')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
      await tester.pumpAndSettle();
      expect(
        prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
        isEmpty,
        reason: 'Session-only 18+ switch must never persist to SharedPreferences',
      );
      await tester.tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
      await tester.pumpAndSettle();

      // 1. 视频播放设置: change default speed to 1.5x, seek step to 15s, turn off autoHideHud
      await tester.tap(find.byKey(const ValueKey('settings_cat_video')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_video_speed_1.5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_video_seek_15')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('settings_video_autohide_hud_switch')));
      await tester.pumpAndSettle();

      expect(videoPrefs.value.defaultSpeed, 1.5);
      expect(videoPrefs.value.seekStepSeconds, 15);
      expect(videoPrefs.value.autoHideHud, isFalse);
      expect(localPlayer.baseSpeed, 1.5);

      // 2. 漫画阅读设置: switch to 单页, warmSepia paper, hide corner badge
      await tester.tap(find.byKey(const ValueKey('settings_cat_comic')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('settings_reading_mode_segmented')),
          matching: find.text('单页'),
        ),
      );
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('settings_comic_paper_warmSepia')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('settings_corner_badge_switch')));
      await tester.pumpAndSettle();

      expect(localComic.settings.layout, ComicLayout.leftToRight);
      expect(localComic.settings.paperTheme, ComicPaperPreset.warmSepia);
      expect(localComic.settings.showCornerPageBadge, isFalse);

      // 3. 房间与连接: toggle duoIntimateEffectsEnabled
      await tester.tap(find.byKey(const ValueKey('settings_cat_rooms')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('settings_duo_effects_switch')));
      await tester.pumpAndSettle();
      expect(roomPrefs.value.duoIntimateEffectsEnabled, isFalse);

      // 4. Verify WatchPage consumes videoPrefs (15s seek step + autoHideHud=false + autoPlayNextEpisode)
      const ep1 = SharedMediaDescriptor(
        pluginId: 'mock_vod_demo',
        repoUrl: '',
        mediaId: 'sintel_demo',
        lineIndex: 0,
        epId: 'ep1',
        title: '测试剧集',
        episodeTitle: '第1集',
      );
      localPlayer.currentMedia = ep1;
      await player.seek(const Duration(seconds: 60));
      await player.play();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_settings',
            videoPreferences: videoPrefs,
            availableLines: const [
              PlayLine(
                name: '默认线路',
                episodes: [
                  EpisodeItem(epId: 'ep1', title: '第1集'),
                  EpisodeItem(epId: 'ep2', title: '第2集'),
                ],
              ),
            ],
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Forward button seeks by 15s (from 60s -> 75s)
      await tester.tap(find.byKey(const ValueKey('watch_seek_forward_btn')));
      await tester.pump();
      expect(player.state.position, const Duration(seconds: 75));

      // With autoHideHud=false, HUD remains visible even after 4 seconds of playback
      await tester.pump(const Duration(seconds: 4));
      final hudOpacity = tester.widget<AnimatedOpacity>(
        find.byKey(const ValueKey('watch_bottom_hud_opacity')),
      );
      expect(hudOpacity.opacity, 1.0);

      // Auto-play next episode triggers on stream.completed
      (player.stream as FakePlayerStream).completedCtrl.add(true);
      await tester.pumpAndSettle();
      expect(localPlayer.currentMedia?.epId, 'ep2');
      await session.loadMedia(ep1);
      await tester.pumpAndSettle();
      expect(localPlayer.currentMedia?.epId, 'ep1');
      (player.stream as FakePlayerStream).completedCtrl.add(true);
      await tester.pumpAndSettle();
      expect(localPlayer.currentMedia?.epId, 'ep2');

      // 5. Mobile 390x844 Settings pushes dedicated sub-pages & clears 48dp nav bar
      tester.view.physicalSize = const Size(390, 844);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_settings',
            themeController: themeCtrl,
            videoPreferences: videoPrefs,
            roomPreferences: roomPrefs,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_mobile_categories')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_cat_safety')),
        findsOneWidget,
      );
      expect(find.textContaining('18+'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_subpage_safety')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_show_nsfw_switch')),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_cat_video')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_subpage_video')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Reset video preferences restores defaults (1.0x / 10s / autoHideHud=true)
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_video_reset_btn')),
      );
      await tester.tap(find.byKey(const ValueKey('settings_video_reset_btn')));
      await tester.pumpAndSettle();
      expect(videoPrefs.value.defaultSpeed, 1.0);
      expect(videoPrefs.value.seekStepSeconds, 10);
      expect(videoPrefs.value.autoHideHud, isTrue);

      await tester.pumpWidget(const SizedBox());
      tester.view.resetViewPadding();
      tester.view.resetPadding();
    });

    testWidgets(
        'WatchPage HotPromotePanel forwards roomName, description & HOST_ONLY controlMode directly to SpaceApiClient.createSpace without rebuilding video surface',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _RecordingRoomsApiClient();
      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: const SharedMediaDescriptor(
          pluginId: 'mock_vod_demo',
          repoUrl: '',
          mediaId: 'bbb_demo',
          lineIndex: 0,
          epId: 'bbb_hls_1080p',
          title: 'Big Buck Bunny',
          episodeTitle: '1080P',
        ),
      );
      final session = SyncSessionController(
        localPlayer: localPlayer,
        createClient: (_) => TestSocket(),
      );
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      var videoBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_hot',
            serverBaseUrl: 'https://relay.example.com/cadence',
            apiClient: api,
            autoOpenHotPromote: true,
            videoSurfaceBuilder: (_) {
              videoBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(videoBuilds, 1);

      await tester.enterText(
        find.byKey(const ValueKey('hot_promote_name_input')),
        '热升级多人厅',
      );
      await tester.enterText(
        find.byKey(const ValueKey('hot_promote_desc_input')),
        '中途拉好友一起看',
      );
      await tester.tap(find.byKey(const ValueKey('hot_promote_mode_host_only')));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('hot_promote_party_option')),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(api.lastCreateMode, SessionMode.partyRoom);
      expect(api.lastCreateName, '热升级多人厅');
      expect(api.lastCreateDesc, '中途拉好友一起看');
      expect(api.lastCreateControlMode, 'HOST_ONLY');
      expect(videoBuilds, 1, reason: 'Red Line 1: video surface must stay mounted');

      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
