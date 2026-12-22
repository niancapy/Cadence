import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_reader_adapter.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/comic/widgets/comic_pin_bubble_layer.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';

class _LifecycleTrackingComicCanvas extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _LifecycleTrackingComicCanvas({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_LifecycleTrackingComicCanvas> createState() =>
      _LifecycleTrackingComicCanvasState();
}

class _LifecycleTrackingComicCanvasState
    extends State<_LifecycleTrackingComicCanvas> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      key: ValueKey('tracked_comic_canvas'),
      color: Color(0xFF151820),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ComicShelfEntry buildSampleComic() => ComicHubController.builtInDemoComics[0];

  for (final mode in [SessionMode.duoPrivate, SessionMode.partyRoom]) {
    testWidgets(
        '$mode opens the reader from a room snapshot and applies the viewport without feedback',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final player = FakePlayer();
      final video = createTestLocalPlayer(player: player);
      final socket = TestSocket();
      final image =
          await tester.runAsync(() => createTestImage(width: 200, height: 400));
      addTearDown(image!.dispose);
      final reader = LocalComicController(
          store: LocalComicStore(),
          loadPages: (_) async => [
                for (var i = 0; i < 3; i++)
                  ComicPageSource(
                      index: i,
                      url: 'https://example.test/page',
                      width: 200,
                      height: 400),
              ],
          loadImage: (_) async => image.clone());
      const store = SpaceCredentialsStore();
      final session = SyncSessionController(
          localPlayer: video,
          localComic: reader,
          credentialsStore: store,
          createClient: (_) => socket);
      addTearDown(() async {
        session.dispose();
        reader.dispose();
        video.dispose();
        await player.dispose();
      });
      const base = 'https://relay.test';
      final credentials = SpaceCredentials(
          serverBaseUrl: base,
          spaceId: 'room',
          spaceName: '共读',
          mode: mode,
          deviceId: 'me',
          nickname: '我',
          token: 'fixture',
          inviteCode: '123456');
      final media = ComicMedia(
          book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
          position: ComicPosition('river:1', 0),
          title: '沿河');
      await store.save(credentials, lastComic: media);
      await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
              localPlayer: video,
              syncSession: session,
              deviceId: 'me',
              initialServerUrl: base,
              videoSurfaceBuilder: (_) => const SizedBox.expand())));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同看'));
      await tester.pumpAndSettle();
      if (mode == SessionMode.duoPrivate) {
        await tester.tap(find.text('继续上次阅读'));
      } else {
        await tester.tap(find.text('返回'));
      }
      await tester.pump();
      expect(find.byType(WatchPage), findsNothing);
      expect(socket.connected, isTrue);
      socket.receive('ROOM_SNAPSHOT', {
        'comic': true,
        'space_kind': mode.toSpaceKindString(),
        'media': media.toJson(),
        'comic_state': {
          'media_seq': 1,
          'mode': 'VIEWPORT_FOLLOW',
          'leader_id': 'other',
          'anchor': {
            'chapter_id': 'river:1',
            'page_index': 1,
            'viewport_ratio': .25
          },
          'members': [
            {
              'device_id': 'me',
              'chapter_id': 'river:1',
              'page_index': 0,
              'viewport_ratio': 0,
              'mode': 'FOLLOWING'
            },
          ],
        },
      });
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderPage), findsOneWidget);
      expect(find.byType(WatchPage), findsNothing);
      expect(reader.viewportRequest, isNull);
      final scroll = tester.state<ScrollableState>(find
          .descendant(
              of: find.byKey(const ValueKey('comic_webtoon_canvas')),
              matching: find.byType(Scrollable))
          .first);
      expect(scroll.position.pixels, closeTo(1804, .01));
      expect(socket.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  group(
      'Wave 5 Track D: Discovery Comic Shelf, Detail Page & Three-Mode Reader',
      () {
    testWidgets(
        'Discovery comic shelf renders across Light/Dark themes and mobile portrait (390x844) / landscape (844x390) with zero overflow',
        (tester) async {
      for (final themeMode in const [ThemeMode.light, ThemeMode.dark]) {
        for (final size in const [
          Size(1280, 800),
          Size(390, 844),
          Size(844, 390),
        ]) {
          tester.view.physicalSize = size;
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
              darkTheme: buildCadenceDarkTheme(SessionMode.solo),
              themeMode: themeMode,
              home: HomeHubPage(
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'dev_comic_shelf',
                initialDiscoveryFilter: DiscoveryMediaFilter.comic,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Comic shelf overflow @ $size ($themeMode)',
          );
          expect(find.byKey(const ValueKey('comic_shelf_section')),
              findsOneWidget);
          expect(find.text('发现'), findsWidgets);
          expect(find.text('我的书架'), findsOneWidget);
        }
      }
    });

    testWidgets(
        'Desktop 1280x800 ComicDetailPage renders split-pane with clean single-column chapter list, read/unread dimming from read_chapter_ids, and hides missing updated_at_ms',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comic = buildSampleComic();
      final hub = ComicHubController(initialComics: [comic]);
      addTearDown(hub.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicDetailPage(
            comic: comic,
            hubController: hub,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('comic_detail_desktop_layout')),
        findsOneWidget,
      );
      final leftRect = tester.getRect(
          find.byKey(const ValueKey('comic_detail_desktop_left_pane')));
      final rightRect = tester.getRect(
        find.byKey(const ValueKey('comic_detail_desktop_right_pane')),
      );
      // Split-pane geometry: left info rail sits strictly left of chapter list
      expect(leftRect.right, lessThanOrEqualTo(rightRect.left + 1));

      // Single-column chapter list: consecutive rows stack vertically with same left x
      final ch5Rect = tester.getRect(
          find.byKey(const ValueKey('comic_chapter_row_clocktower:5')));
      final ch4Rect = tester.getRect(
          find.byKey(const ValueKey('comic_chapter_row_clocktower:4')));
      expect(ch5Rect.left, closeTo(ch4Rect.left, 1.0));
      expect(ch4Rect.top, greaterThanOrEqualTo(ch5Rect.bottom));

      // Chapter 5 has updatedAtMs -> shows formatted date 2026-12-20
      final ch5Meta = tester.widget<Text>(
        find.byKey(const ValueKey('comic_chapter_meta_clocktower:5')),
      );
      expect(ch5Meta.data, contains('2026-12-20'));

      // Chapter 4 has null updatedAtMs -> date and dangling separator cleanly omitted
      final ch4Meta = tester.widget<Text>(
        find.byKey(const ValueKey('comic_chapter_meta_clocktower:4')),
      );
      expect(ch4Meta.data, '4 页');
      expect(ch4Meta.data, isNot(contains('·')));
      expect(ch4Meta.data, isNot(contains('未知')));

      // Unread vs read dimming driven by read_chapter_ids
      final unreadTitle = tester.widget<Text>(
        find.byKey(const ValueKey('comic_chapter_title_clocktower:5')),
      );
      final readTitle = tester.widget<Text>(
        find.byKey(const ValueKey('comic_chapter_title_clocktower:2')),
      );
      expect(unreadTitle.style?.color, isNot(readTitle.style?.color));
      final readMeta = tester.widget<Text>(
        find.byKey(const ValueKey('comic_chapter_meta_clocktower:2')),
      );
      expect(readMeta.data, contains('已读'));
    });

    testWidgets(
        'Mobile ComicDetailPage FAB and co-read BottomSheet strictly clear Android 48dp 3-button nav bar (FakeViewPadding bottom: 48)',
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

      final comic = buildSampleComic();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicDetailPage(comic: comic),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('comic_detail_mobile_layout')),
        findsOneWidget,
      );

      final fabRect = tester
          .getRect(find.byKey(const ValueKey('comic_detail_mobile_read_fab')));
      expect(
        fabRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason:
            'Mobile detail FAB must stay strictly above 48dp 3-button nav bar',
      );

      // Open co-read BottomSheet -> bottom cancel button also clears 48dp nav bar
      await tester.tap(find.byKey(const ValueKey('comic_detail_invite_btn')));
      await tester.pumpAndSettle();

      final cancelRect = tester.getRect(
        find.byKey(const ValueKey('comic_detail_co_read_cancel_btn')),
      );
      expect(
        cancelRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason: 'Co-read BottomSheet actions must clear 48dp 3-button nav bar',
      );
    });

    testWidgets(
        'RED LINE 1: ComicReaderPage preserves persistent reading canvas across Solo -> Duo -> Party -> Solo hot-promote/detach, Light/Dark theme switch, and desktop drawer toggle',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var initCount = 0;
      var disposeCount = 0;

      final adapter = ComicReaderAdapter(comic: buildSampleComic());
      final themeController = CadenceThemeController(
        initialMode: ThemeMode.light,
      );
      addTearDown(() {
        themeController.dispose();
        adapter.dispose();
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
          child: ComicReaderPage(
            adapter: adapter,
            canvasSurfaceBuilder: (_) => _LifecycleTrackingComicCanvas(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Open desktop non-blocking settings drawer -> canvas stays mounted
      await tester.tap(find.byKey(const ValueKey('comic_reader_settings_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comic_reader_drawer_settings')),
        findsOneWidget,
      );
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Hot-promote Solo -> Private Duo
      await adapter.promoteToCoRead(
        targetMode: SessionMode.duoPrivate,
        serverUrl: 'http://127.0.0.1:8080',
        nickname: '念念',
        maxMembers: 2,
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Switch Light -> Dark theme live
      await themeController.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Switch Duo -> Party Room
      await adapter.promoteToCoRead(
        targetMode: SessionMode.partyRoom,
        serverUrl: 'http://127.0.0.1:8080',
        nickname: '念念',
        maxMembers: 8,
      );
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Hot-detach back to Solo
      adapter.detachToSolo();
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 0);
      expect(
        find.byKey(const ValueKey('comic_reader_promote_btn')),
        findsOneWidget,
      );
    });

    testWidgets(
        'Duo pinned bubbles default to semi-transparent expanded, collapse to dot on tap, preserve raw (0.01, 0.99) coordinates, and never clip outside page viewport',
        (tester) async {
      tester.view.physicalSize = const Size(420, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const edgeBottomLeft = ComicPinBubble(
        id: 'b_edge_bl',
        chapterId: 'clocktower:3',
        pageIndex: 0,
        normX: 0.01,
        normY: 0.99,
        text: '左下极限角气泡测试，验证不裁切且不篡改归一化坐标',
        senderId: 'dev_partner',
        senderName: '小葵',
        colorHex: '#964F5E',
      );
      const edgeTopRight = ComicPinBubble(
        id: 'b_edge_tr',
        chapterId: 'clocktower:3',
        pageIndex: 0,
        normX: 0.99,
        normY: 0.01,
        text: '右上极限角气泡测试',
        senderId: 'dev_me',
        senderName: '念念',
        colorHex: '#2F6575',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.duoPrivate),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                key: ValueKey('bubble_page_box'),
                width: 340,
                height: 500,
                child: ComicPinBubbleLayer(
                  bubbles: [edgeBottomLeft, edgeTopRight],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default state is expanded (NOT dot)
      expect(
        find.byKey(const ValueKey('comic_bubble_card_b_edge_bl')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('comic_bubble_dot_b_edge_bl')),
        findsNothing,
      );

      // Raw [0.0, 1.0] coordinates remain strictly unchanged on the data model
      expect(edgeBottomLeft.normX, 0.01);
      expect(edgeBottomLeft.normY, 0.99);
      expect(edgeTopRight.normX, 0.99);
      expect(edgeTopRight.normY, 0.01);

      // Rendered cards stay strictly within page bounding box (zero clipping)
      final pageRect =
          tester.getRect(find.byKey(const ValueKey('bubble_page_box')));
      final blRect = tester
          .getRect(find.byKey(const ValueKey('comic_bubble_card_b_edge_bl')));
      final trRect = tester
          .getRect(find.byKey(const ValueKey('comic_bubble_card_b_edge_tr')));

      expect(blRect.left, greaterThanOrEqualTo(pageRect.left));
      expect(blRect.right, lessThanOrEqualTo(pageRect.right));
      expect(blRect.top, greaterThanOrEqualTo(pageRect.top));
      expect(blRect.bottom, lessThanOrEqualTo(pageRect.bottom));

      expect(trRect.left, greaterThanOrEqualTo(pageRect.left));
      expect(trRect.right, lessThanOrEqualTo(pageRect.right));
      expect(trRect.top, greaterThanOrEqualTo(pageRect.top));
      expect(trRect.bottom, lessThanOrEqualTo(pageRect.bottom));

      // Tapping expanded bubble collapses into minimal dot
      await tester
          .tap(find.byKey(const ValueKey('comic_bubble_card_b_edge_bl')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comic_bubble_card_b_edge_bl')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('comic_bubble_dot_b_edge_bl')),
        findsOneWidget,
      );

      // Tapping dot re-expands the bubble
      await tester
          .tap(find.byKey(const ValueKey('comic_bubble_dot_b_edge_bl')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comic_bubble_card_b_edge_bl')),
        findsOneWidget,
      );
    });

    testWidgets(
        'Three reading modes (webtoon, single-page RTL/LTR, desktop double-page spread) & desktop keyboard shortcuts work cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final adapter = ComicReaderAdapter(
        comic: buildSampleComic(),
        initialPageIndex: 0,
        initialReadingMode: ComicReadingMode.webtoon,
      );
      addTearDown(adapter.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicReaderPage(adapter: adapter),
        ),
      );
      await tester.pumpAndSettle();

      expect(
          find.byKey(const ValueKey('comic_webtoon_canvas')), findsOneWidget);

      // Switch to Single Page mode via bottom cycle button
      await tester.tap(find.byKey(const ValueKey('comic_mode_cycle_btn')));
      await tester.pumpAndSettle();
      expect(adapter.readingMode, ComicReadingMode.singlePage);
      expect(
        find.byKey(const ValueKey('comic_single_page_canvas')),
        findsOneWidget,
      );

      // Desktop keyboard Right arrow advances page (LTR)
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(adapter.currentPageIndex, 1);

      // Switch to Double Page spread on 1280x800 desktop
      await tester.tap(find.byKey(const ValueKey('comic_mode_cycle_btn')));
      await tester.pumpAndSettle();
      expect(adapter.readingMode, ComicReadingMode.doublePage);
      expect(
        find.byKey(const ValueKey('comic_double_page_canvas')),
        findsOneWidget,
      );

      // Key F hides HUD & reveals corner page micro badge; Esc restores HUD
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('comic_reader_top_hud_opacity')),
            )
            .opacity,
        0.0,
      );
      expect(
        find.byKey(const ValueKey('comic_corner_page_badge')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('comic_reader_top_hud_opacity')),
            )
            .opacity,
        1.0,
      );
    });

    testWidgets(
        'Narrow mobile reader keeps top HUD vertical flow zero-overlap, bottom controls & sheets clear 48dp Android 3-button nav bar, and Party mode handles return-to-leader & stay-on-old-chapter hot-detach',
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

      final comic = buildSampleComic();
      final adapter = ComicReaderAdapter(
        comic: comic,
        initialChapter: comic.chapters[1], // clocktower:4
        initialPageIndex: 0,
        initialSyncState: const ComicSyncSnapshot(
          mode: SessionMode.partyRoom,
          spaceName: '周末漫画房',
          inviteCode: '619304',
          myDeviceId: 'dev_me',
          hostDeviceId: 'dev_host',
          leaderId: 'dev_host',
          followMode: ComicFollowMode.freeRead,
          isDetached: true,
          anchorChapterId: 'clocktower:4',
          anchorPageIndex: 2,
          reconnectStatus: '同步连接已断开，正在重连…',
          chapterSwitchNotice: ComicChapterSwitchNotice(
            previousChapterId: 'clocktower:3',
            previousChapterTitle: '第 03 话 · 钟楼之约',
            previousPageIndex: 1,
            newChapterId: 'clocktower:4',
            newChapterTitle: '第 04 话 · 响在午后的钟声',
            switchedByName: '小林',
          ),
          members: [
            ComicMemberPosition(
              deviceId: 'dev_host',
              nickname: '小林',
              colorHex: '#2F6575',
              chapterId: 'clocktower:4',
              pageIndex: 2,
              isHost: true,
              latestComment: '这一格的构图太棒了',
            ),
            ComicMemberPosition(
              deviceId: 'dev_me',
              nickname: '念念',
              colorHex: '#964F5E',
              chapterId: 'clocktower:4',
              pageIndex: 0,
              isDetached: true,
            ),
          ],
        ),
      );
      addTearDown(adapter.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.partyRoom),
          home: ComicReaderPage(adapter: adapter),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      // Unified top SafeArea vertical flow: reconnect pill & chapter switch banner
      // sit strictly below top HUD toolbar (zero overlap)
      final topHudRect =
          tester.getRect(find.byKey(const ValueKey('comic_reader_top_hud')));
      final reconnectRect = tester
          .getRect(find.byKey(const ValueKey('comic_reader_reconnect_pill')));
      final switchBannerRect = tester.getRect(
        find.byKey(const ValueKey('comic_reader_chapter_switch_banner')),
      );
      expect(reconnectRect.top, greaterThanOrEqualTo(topHudRect.bottom));
      expect(switchBannerRect.top, greaterThanOrEqualTo(reconnectRect.bottom));

      // Bottom control bar & return-to-leader pill clear 48dp Android 3-button nav bar
      final bottomBarRect =
          tester.getRect(find.byKey(const ValueKey('comic_reader_bottom_bar')));
      expect(
        bottomBarRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
        reason:
            'Reader bottom bar must stay strictly above 48dp 3-button nav bar',
      );

      // Tap return-to-leader capsule -> jumps to leader page (index 2) & clears detached
      await tester
          .tap(find.byKey(const ValueKey('comic_return_to_leader_btn')));
      await tester.pumpAndSettle();
      expect(adapter.currentPageIndex, 2);
      expect(adapter.syncState.isDetached, isFalse);

      // Tap Party avatar rail member -> shows member popover
      await tester
          .tap(find.byKey(const ValueKey('comic_rail_member_dev_host')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('comic_party_member_popover')),
        findsOneWidget,
      );

      // Tap「留在旧话独看」-> hot-detaches to Solo and opens previous chapter
      await tester
          .tap(find.byKey(const ValueKey('comic_stay_old_chapter_btn')));
      await tester.pumpAndSettle();
      expect(adapter.syncState.isSolo, isTrue);
      expect(adapter.currentChapter.chapterId, 'clocktower:3');
      expect(adapter.currentPageIndex, 1);
    });

    testWidgets(
        'Graceful missing-plugin overlay and single-page retry recover cleanly without crashing',
        (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var retryCalled = false;
      final adapter = ComicReaderAdapter(
        comic: buildSampleComic(),
        initialPages: const [
          ComicPageImage(
            index: 0,
            isFailed: true,
            errorMessage: '该页图源暂时受限，可尝试重试或切换线路',
          ),
        ],
        initialOverlayError: const ComicReaderOverlayError(
          kind: ComicOverlayErrorKind.missingPlugin,
          title: '未找到漫画来源',
          message: '请先在片源页订阅或导入对应漫画插件后重试',
          canRetry: true,
          canOpenSources: true,
        ),
        onLoadChapterPages: (comic, chapter) async {
          retryCalled = true;
          return const [
            ComicPageImage(
              index: 0,
              isFailed: true,
              errorMessage: '该页图源暂时受限，可尝试重试或切换线路',
            ),
          ];
        },
        onRetryPage: (comic, chapter, pageIndex) async {
          return ComicPageImage(
            index: pageIndex,
            panelTitle: '已恢复页面',
            panelCaption: '重试加载成功',
          );
        },
      );
      addTearDown(adapter.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicReaderPage(adapter: adapter),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('comic_reader_error_overlay')),
        findsOneWidget,
      );
      expect(find.text('未找到漫画来源'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('comic_reader_retry_btn')));
      await tester.pumpAndSettle();
      expect(retryCalled, isTrue);
      expect(
        find.byKey(const ValueKey('comic_reader_error_overlay')),
        findsNothing,
      );

      // Single-page failure card allows retrying just that page
      expect(find.byKey(const ValueKey('comic_page_failed_0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic_page_retry_btn_0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_page_failed_0')), findsNothing);
      expect(find.text('重试加载成功'), findsOneWidget);
    });
  });
}
