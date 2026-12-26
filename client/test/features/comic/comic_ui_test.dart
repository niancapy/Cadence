import '../../core/plugin/test_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import '../../core/comic/local_comic_test.dart' show FailingPreferences;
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
import 'package:cadence_client/features/comic/widgets/comic_shelf_section.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_comic_fixtures.dart';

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

  ComicShelfEntry buildSampleComic() => demoComics[0];

  for (final mode in [SessionMode.duoPrivate, SessionMode.partyRoom]) {
    Future<
            ({
              LocalComicController reader,
              TestSocket socket,
              SyncSessionController session,
              ComicMedia media,
              ComicReaderAdapter adapter,
              ComicHubController hub
            })>
        openRoom(WidgetTester tester,
            {bool narrow = false,
            bool dimensions = true,
            bool freeRead = false}) async {
      tester.view.physicalSize =
          narrow ? const Size(390, 844) : const Size(1280, 800);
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
                for (var i = 0; i < 4; i++)
                  ComicPageSource(
                      index: i,
                      url: 'https://example.test/page',
                      width: dimensions ? 200 : null,
                      height: dimensions ? 400 : null),
              ],
          loadImage: (_) async => image.clone());
      if (narrow) {
        await reader.setPreferences(const ComicPreferences(
            layout: ComicLayout.spread, singleCover: false));
      }
      final repository = PluginRepositoryService(storage: MemoryStorage());
      addTearDown(repository.dispose);
      final hub = createComicHub(repository, reader);
      addTearDown(hub.dispose);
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
      await reader.store.cacheBook(media, {'river:1': '第一话', 'river:2': '第二话'});
      await store.save(credentials, lastComic: media);
      await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
              comicHub: hub,
              localPlayer: video,
              syncSession: session,
              deviceId: 'me',
              initialServerUrl: base,
              videoSurfaceBuilder: (_) => const SizedBox.expand())));
      await tester.pumpAndSettle();
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room_card_enter_room')));
      await tester.pump();
      expect(find.byType(WatchPage), findsNothing);
      expect(socket.connected, isTrue);
      socket.receive('ROOM_SNAPSHOT', {
        'comic': true,
        'space_kind': mode.toSpaceKindString(),
        'media': media.toJson(),
        'members': [
          if (freeRead)
            {
              'device_id': 'third',
              'nickname': '丙',
              'is_online': true,
              'state': 'ONLINE'
            },
          {
            'device_id': 'other',
            'nickname': '乙',
            'is_online': true,
            'state': 'ONLINE'
          }
        ],
        'comic_state': {
          'media_seq': 1,
          'mode': freeRead ? 'FREE_READ' : 'VIEWPORT_FOLLOW',
          'leader_id': 'other',
          'anchor': {
            'chapter_id': 'river:1',
            'page_index': 1,
            'viewport_ratio': .25
          },
          'members': [
            {
              'device_id': 'other',
              'chapter_id': 'river:1',
              'page_index': 2,
              'viewport_ratio': .4,
              'mode': freeRead ? 'FREE_READ' : 'FOLLOWING'
            },
            {
              'device_id': 'third',
              'chapter_id': 'river:1',
              'page_index': 2,
              'viewport_ratio': .4,
              'mode': freeRead ? 'FREE_READ' : 'FOLLOWING'
            },
            {
              'device_id': 'me',
              'chapter_id': 'river:1',
              'page_index': 0,
              'viewport_ratio': 0,
              'mode': freeRead ? 'FREE_READ' : 'FOLLOWING'
            },
          ],
        },
      });
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderPage), findsOneWidget);
      expect(find.byType(WatchPage), findsNothing);
      expect(reader.viewportRequest, isNull);
      final adapter =
          tester.widget<ComicReaderPage>(find.byType(ComicReaderPage)).adapter;
      return (
        reader: reader,
        socket: socket,
        session: session,
        media: media,
        adapter: adapter,
        hub: hub
      );
    }

    void switchChapter(TestSocket socket, ComicMedia media,
        {String chapter = 'river:2'}) {
      socket.receive('LOAD_MEDIA',
          {...media.toJson(), 'chapter_id': chapter, 'page_index': 0},
          seq: 8);
      socket.receive(
          'COMIC_SYNC_STATE',
          {
            'media_seq': 8,
            'mode': 'VIEWPORT_FOLLOW',
            'leader_id': 'other',
            'anchor': {
              'chapter_id': chapter,
              'page_index': 0,
              'viewport_ratio': 0
            },
            'members': []
          },
          seq: 9);
    }

    ScrollableState canvas(WidgetTester tester) =>
        tester.state<ScrollableState>(find
            .descendant(
                of: find.byKey(const ValueKey('comic_webtoon_canvas')),
                matching: find.byType(Scrollable))
            .first);
    testWidgets(
        '$mode opens the reader from a room snapshot and applies the viewport without feedback',
        (tester) async {
      final (:adapter, :socket, :reader, :session, media: _, hub: _) =
          await openRoom(tester);
      final scroll = canvas(tester);
      expect(scroll.position.pixels, closeTo(1804, .01));
      adapter.setCanvasWidthScale(.7);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, closeTo(1264, .01));
      expect(reader.current!.position.toJson(),
          {'chapter_id': 'river:1', 'page_index': 1, 'viewport_ratio': .25});
      expect(session.comic.inRemoteGuard, isTrue);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, closeTo(979, .01));
      expect(socket.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
    if (mode == SessionMode.duoPrivate) {
      testWidgets(
          'image dimensions arriving during real drags preserve the final takeover',
          (tester) async {
        final room = await openRoom(tester, dimensions: false);
        await tester.pump(const Duration(milliseconds: 500));
        for (var i = 0; i < 4; i++) {
          await tester.timedDrag(
              find.byKey(const ValueKey('comic_webtoon_canvas')),
              const Offset(0, -350),
              const Duration(milliseconds: 180));
          await tester.pump(const Duration(milliseconds: 10));
        }
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 750));
        final offset = canvas(tester).position.pixels;
        expect(room.reader.current!.position.pageIndex, 2);
        expect(room.socket.sent.map((e) => e.$1), ['COMIC_PROGRESS']);
        final sent = room.socket.sent.single.$2;
        expect(sent['page_index'], 2);
        // The evicted first page uses the 1000 px placeholder, then 1440 px and two gaps.
        expect(sent['viewport_ratio'], closeTo((offset - 2448) / 1440, .0001));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('second zoom preserves a gesture made during cooldown',
          (tester) async {
        final room = await openRoom(tester);
        await tester.pump(const Duration(milliseconds: 500));
        room.adapter.setCanvasWidthScale(.9);
        await tester.pumpAndSettle();
        room.adapter.reportUserViewport(1, .7);
        expect(room.session.comic.pendingLocalGesture,
            ComicPosition('river:1', 1, .7));
        room.adapter.setCanvasWidthScale(.7);
        await tester.pump();
        await tester.pump();
        expect(room.reader.viewportRequest, isNull);
        await tester.pump(const Duration(milliseconds: 349));
        expect(room.socket.sent, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(room.socket.sent.map((e) => e.$1), ['COMIC_PROGRESS']);
        expect(room.socket.sent.single.$2['viewport_ratio'], .7);
        expect(canvas(tester).position.pixels, closeTo(1717.6, .01));
        await tester.pump(const Duration(milliseconds: 500));
        expect(room.socket.sent, hasLength(1));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('80 small scroll steps reach takeover and committed history',
          (tester) async {
        final room = await openRoom(tester);
        await tester.pump(const Duration(milliseconds: 400));
        room.adapter.reportUserViewport(1, 0);
        for (var i = 1; i <= 80; i++) {
          room.adapter.reportUserViewport(1, i / 200);
          await tester.pump(const Duration(milliseconds: 5));
        }
        await tester.pump(const Duration(milliseconds: 174));
        expect(room.socket.sent, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(room.socket.sent.single.$1, 'COMIC_PROGRESS');
        expect(room.socket.sent.single.$2['viewport_ratio'], .4);
        expect(room.reader.store[room.media.book]!.media.position.viewportRatio,
            .4);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('$mode closes draft on chapter switch, reload and leave',
        (tester) async {
      final room = await openRoom(tester);
      for (final action in ['reload', 'switch', 'leave']) {
        await tester.longPressAt(const Offset(640, 350));
        await tester.pumpAndSettle();
        final input = find.byKey(const ValueKey('comic_pin_input'));
        await tester.enterText(input, 'old chapter');
        if (action == 'leave') {
          room.session.detachToSoloMode();
        } else {
          final id = action == 'reload' ? 'river:1' : 'river:2';
          room.socket.receive(
              'LOAD_MEDIA', {...room.media.toJson(), 'chapter_id': id},
              seq: action == 'reload' ? 5 : 8);
        }
        await tester.pumpAndSettle();
        expect(input, findsNothing, reason: action);
        expect(
            room.socket.sent.where((e) => e.$1 == 'COMIC_PIN_BUBBLE'), isEmpty);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        '$mode restores the old chapter and precise offset after LOAD_MEDIA',
        (tester) async {
      final room = await openRoom(tester);
      switchChapter(room.socket, room.media);
      await tester.pumpAndSettle();
      expect(room.reader.current!.position.chapterId, 'river:2');
      await tester
          .tap(find.byKey(const ValueKey('comic_stay_old_chapter_btn')));
      await tester.pumpAndSettle();
      expect(room.session.isSolo, isTrue);
      expect(room.reader.current!.position, ComicPosition('river:1', 1, .25));
      expect(canvas(tester).position.pixels, closeTo(1804, .01));
      await tester.pumpWidget(const SizedBox());
    });

    if (mode == SessionMode.partyRoom) {
      testWidgets(
          'free readers can return to their page independently of resync',
          (tester) async {
        final room = await openRoom(tester, freeRead: true);
        final member = room.adapter.syncState.members
            .singleWhere((m) => m.deviceId == 'third');
        room.adapter.jumpToMember(member);
        await tester.pumpAndSettle();
        expect(room.reader.current!.position.pageIndex, 2);
        expect(room.adapter.returnOriginPageIndex, 1);
        final origin = find.byKey(const ValueKey('comic_return_origin_btn'));
        expect(find.byKey(const ValueKey('comic_return_to_leader_btn')),
            findsOneWidget);
        expect(origin, findsOneWidget);
        await tester.tap(origin);
        await tester.pumpAndSettle();
        expect(room.session.comic.inRemoteGuard, isTrue);
        expect(room.reader.current!.position, ComicPosition('river:1', 1, .25));
        expect(canvas(tester).position.pixels, closeTo(1804, .01));
        expect(room.adapter.syncState.followMode, ComicFollowMode.freeRead);
        await tester.pump(const Duration(milliseconds: 500));
        expect(room.socket.sent, isEmpty);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets(
        '$mode programmatic member return restores canvas without a gesture',
        (tester) async {
      final room = await openRoom(tester);
      const member = ComicMemberPosition(
          deviceId: 'third',
          nickname: '丙',
          colorHex: '#000000',
          chapterId: 'river:1',
          pageIndex: 2,
          viewportRatio: .4);
      room.adapter.jumpToMember(member);
      await tester.pumpAndSettle();
      expect(canvas(tester).position.pixels, closeTo(3464, .01));
      await tester.tap(find.byKey(const ValueKey('comic_return_origin_btn')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(canvas(tester).position.pixels, closeTo(1804, .01));
      expect(room.reader.current!.position, ComicPosition('river:1', 1, .25));
      expect(room.socket.sent, isEmpty);
      room.adapter.jumpToMember(member);
      switchChapter(room.socket, room.media);
      await tester.pumpAndSettle();
      expect(room.adapter.returnOriginPageIndex, isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        '$mode narrow spread marks only the actually displayed last page',
        (tester) async {
      final room = await openRoom(tester, narrow: true);
      expect(find.byKey(const ValueKey('comic_single_page_canvas')),
          findsOneWidget);
      for (final page in [2, 3]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await room.reader.flush();
        expect(room.reader.current!.position.pageIndex, page);
        final ids = page == 2 ? <String>{} : {'river:1'};
        expect(room.reader.store[room.media.book]!.readChapterIds, ids);
        expect(room.hub.findBook(room.adapter.comic)!.readChapterIds, ids);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('$mode return to leader requests full snapshot',
        (tester) async {
      final room = await openRoom(tester);
      room.socket.receive(
          'COMIC_SYNC_STATE',
          {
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
                'page_index': 1,
                'viewport_ratio': .25,
                'mode': 'DETACHED'
              }
            ]
          },
          seq: 5);
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('comic_return_to_leader_btn')));
      expect(room.socket.sent.single.$1, 'RESYNC_ME');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'party waits for a leader and uses shared rather than personal page',
      (tester) async {
    final adapter = ComicReaderAdapter(
        comic: buildSampleComic(),
        initialSyncState: const ComicSyncSnapshot(
            mode: SessionMode.partyRoom,
            anchorPageIndex: 2,
            members: [
              ComicMemberPosition(
                  deviceId: 'host',
                  nickname: '离线',
                  colorHex: '#000000',
                  chapterId: 'clocktower:3',
                  pageIndex: 0,
                  isHost: true,
                  isOnline: false),
              ComicMemberPosition(
                  deviceId: 'other',
                  nickname: '领读人',
                  colorHex: '#000000',
                  chapterId: 'clocktower:3',
                  pageIndex: 0),
            ]));
    addTearDown(adapter.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.partyRoom),
        home: ComicReaderPage(adapter: adapter)));
    await tester.pumpAndSettle();
    expect(find.text('等待领读者'), findsOneWidget);
    adapter.updateSyncState(adapter.syncState.copyWith(leaderId: 'other'));
    await tester.pumpAndSettle();
    expect(find.text('领读：领读人 · 第 3 页'), findsOneWidget);
  });

  testWidgets('image taps toggle HUD and page edges navigate', (tester) async {
    final adapter =
        ComicReaderAdapter(comic: buildSampleComic(), initialPageIndex: 0);
    addTearDown(adapter.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ComicReaderPage(adapter: adapter)));
    await tester.pumpAndSettle();
    for (final opacity in [0.0, 1.0]) {
      await tester.tapAt(const Offset(400, 300));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<AnimatedOpacity>(
                  find.byKey(const ValueKey('comic_reader_top_hud_opacity')))
              .opacity,
          opacity);
    }
    adapter.setReadingMode(ComicReadingMode.singlePage);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(550, 300));
    await tester.pumpAndSettle();
    expect(adapter.currentPageIndex, 1);
  });

  test('return to origin never invokes the user gesture callback', () {
    final changes = <double>[];
    final adapter = ComicReaderAdapter(
        comic: buildSampleComic(),
        initialPageIndex: 0,
        initialViewportRatio: .27,
        onOpenChapter: (_, __) async {},
        onJumpToMember: (_) {},
        onUserViewportChanged: (chapter, page, ratio) => changes.add(ratio));
    addTearDown(adapter.dispose);
    adapter.jumpToMember(const ComicMemberPosition(
        deviceId: 'other',
        nickname: '乙',
        colorHex: '#000000',
        chapterId: 'clocktower:3',
        pageIndex: 2));
    adapter.present(
        comic: adapter.comic,
        chapter: adapter.currentChapter,
        pages: adapter.pages,
        page: 2,
        ratio: .3,
        loading: false,
        error: null,
        generation: 1);
    adapter.returnToOriginPage();
    expect(changes, isEmpty);
    expect(adapter.currentPageIndex, 0);
    expect(adapter.viewportRatio, .27);
  });

  test('invalid chapter date is hidden', () {
    const item = ComicChapterItem(
        chapterId: 'date',
        title: 'date',
        index: 0,
        updatedAtMs: 8640000000000001);
    expect(item.formattedUpdatedAt, isNull);
  });

  test('failed progress writes never mark the shelf as read', () async {
    final prefs = FailingPreferences()..fail = false;
    final reader = LocalComicController(
        store: LocalComicStore(preferences: prefs),
        loadPages: (_) async =>
            [ComicPageSource(index: 0, url: 'https://example.test/image')],
        loadImage: (_) => Future.error(const FormatException()));
    addTearDown(reader.dispose);
    final repo = PluginRepositoryService(storage: MemoryStorage());
    addTearDown(repo.dispose);
    final hub = createComicHub(repo, reader);
    addTearDown(hub.dispose);
    final book = buildSampleComic().copyWith(readChapterIds: {});
    hub.replaceComics([book]);
    final chapter = book.chapters.first;
    await reader.openChapter(book.mediaFor(chapter));
    await reader.flush();
    prefs.fail = true;
    hub.recordReadingProgress(
        comic: book,
        chapterId: chapter.chapterId,
        pageIndex: 0,
        pageTotal: 1,
        markChapterRead: true);
    await reader.flush();
    expect(reader.error, contains('保存失败'));
    expect(reader.store[book.book]!.readChapterIds, isEmpty);
    expect(hub.findBook(book)!.readChapterIds, isEmpty);
  });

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
                comicHub: ComicHubController(initialComics: demoComics),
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
      tester.view.physicalSize = Size.zero;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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
      const top = ValueKey('comic_reader_top_hud');
      const bottom = ValueKey('comic_reader_bottom_bar');
      for (final size in const [
        Size.zero,
        Size(10, 10),
        Size(259, 844),
        Size(844, 119),
        Size(390, 844),
        Size(844, 390),
        Size(768, 1024),
        Size(1280, 800),
      ]) {
        tester.view.physicalSize = size;
        final navBar = size.width == 390 ? 48.0 : 0.0;
        tester.view.viewPadding = FakeViewPadding(bottom: navBar);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size');
        expect(initCount, 1);
        expect(disposeCount, 0);
        if (size.width < 260 || size.height < 120) {
          expect(find.byKey(top), findsNothing);
          expect(find.byKey(bottom), findsNothing);
          continue;
        }
        for (final key in [top, bottom]) {
          expect(
            find.descendant(
              of: find.byKey(key),
              matching: find.byType(BackdropFilter),
            ),
            findsOneWidget,
          );
        }
        expect(
          tester.getBottomLeft(find.byKey(bottom)).dy,
          lessThanOrEqualTo(size.height - navBar),
        );
      }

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

    testWidgets('Hidden HUD page badge clears Android 3-button navigation',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      tester.view.padding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.reset);
      final adapter = ComicReaderAdapter(comic: buildSampleComic());
      addTearDown(adapter.dispose);
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderPage(adapter: adapter)),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(195, 422));
      await tester.pumpAndSettle();
      final badge = find.byKey(const ValueKey('comic_corner_page_badge'));
      expect(tester.getBottomRight(badge).dy, 844 - 48 - 12);
      tester.view.padding = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(badge).dy, 844 - 48 - 12);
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
          message: '请先在扩展库安装对应漫画扩展后重试',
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

    testWidgets(
        'Mihon ComicDetailPage 4-action bar, unread-only filter, sort toggle, and grouped Reader Settings tabs work cleanly',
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

      // 4-action Mihon bar present: 在书架 / 继续 / 一起看 / 来源
      expect(find.byKey(const ValueKey('mihon_detail_action_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_detail_fav_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_detail_primary_read_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_detail_invite_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_detail_source_btn')), findsOneWidget);

      // Filter to 未读 -> read chapters (clocktower:1, clocktower:2) disappear
      expect(find.byKey(const ValueKey('comic_chapter_row_clocktower:2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic_detail_filter_unread')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_chapter_row_clocktower:2')), findsNothing);
      expect(find.byKey(const ValueKey('comic_chapter_row_clocktower:5')), findsOneWidget);

      // Restore 全部 and toggle sort 正序
      await tester.tap(find.byKey(const ValueKey('comic_detail_filter_all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_chapter_row_clocktower:2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic_detail_sort_btn')));
      await tester.pumpAndSettle();
      expect(find.text('正序'), findsOneWidget);

      // Open the reader and switch between reading, display and co-reading.
      final adapter = ComicReaderAdapter(comic: comic);
      addTearDown(adapter.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: ComicReaderPage(adapter: adapter),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('comic_bottom_settings_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_settings_group_tabs')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_settings_mode_segmented')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('comic_settings_tab_display')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_paper_warmSepia')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_settings_corner_badge_switch')), findsOneWidget);

      expect(find.text('共读'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic_settings_tab_coread')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_promote_duo_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('ComicChapterItem.displayTitle formats bare numbers, blank titles, numbered titles, and title-only labels', () {
      expect(
        const ComicChapterItem(chapterId: 'z1', title: '1', index: 0).displayTitle,
        '第 1 话',
      );
      expect(
        const ComicChapterItem(chapterId: 'z2', title: '12.5', index: 11).displayTitle,
        '第 12.5 话',
      );
      expect(
        const ComicChapterItem(chapterId: 'z3', title: '8-12', index: 7).displayTitle,
        '第 8-12 话',
      );
      expect(
        const ComicChapterItem(chapterId: 'empty', title: '   ', index: 2).displayTitle,
        '第 3 话',
      );
      expect(
        const ComicChapterItem(chapterId: 'full1', title: '第1话 启程', index: 0).displayTitle,
        '第1话 启程',
      );
      expect(
        const ComicChapterItem(chapterId: 'full2', title: '第 05 话 · 写给明天的明信片', index: 4).displayTitle,
        '第 05 话 · 写给明天的明信片',
      );
      expect(
        const ComicChapterItem(chapterId: 'vol1', title: '第23卷', index: 0).displayTitle,
        '第23卷',
      );
      expect(
        const ComicChapterItem(chapterId: 'vol2', title: '22卷增页', index: 1).displayTitle,
        '22卷增页',
      );
      expect(
        const ComicChapterItem(chapterId: 'cn_num', title: '第二话 归途', index: 1).displayTitle,
        '第二话 归途',
      );
      expect(
        const ComicChapterItem(chapterId: 'en1', title: 'Chapter 12 - Storm', index: 11).displayTitle,
        'Chapter 12 - Storm',
      );
      expect(
        const ComicChapterItem(chapterId: 'plain1', title: '启航', index: 0).displayTitle,
        '第 1 话 · 启航',
      );
      expect(
        const ComicChapterItem(chapterId: 'plain2', title: '神秘的开始', index: 3).displayTitle,
        '第 4 话 · 神秘的开始',
      );
      // P1-1: 节/節, fullwidth digits, unnumbered special prefixes, and strict 第+unit matching
      expect(
        const ComicChapterItem(chapterId: 'sec1', title: '9节', index: 8).displayTitle,
        '9节',
      );
      expect(
        const ComicChapterItem(chapterId: 'sec2', title: '9節', index: 8).displayTitle,
        '9節',
      );
      expect(
        const ComicChapterItem(chapterId: 'fw1', title: '第１话', index: 0).displayTitle,
        '第１话',
      );
      expect(
        const ComicChapterItem(chapterId: 'fw2', title: '１２话', index: 11).displayTitle,
        '１２话',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp1', title: '番外：雨夜', index: 5).displayTitle,
        '番外：雨夜',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp2', title: '序章 陨落', index: 0).displayTitle,
        '序章 陨落',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp3', title: '序幕', index: 0).displayTitle,
        '序幕',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp4', title: '楔子', index: 0).displayTitle,
        '楔子',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp5', title: '特别篇 温泉回', index: 9).displayTitle,
        '特别篇 温泉回',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp6', title: '特典', index: 10).displayTitle,
        '特典',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp7', title: '后记', index: 11).displayTitle,
        '后记',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp8', title: '尾声', index: 12).displayTitle,
        '尾声',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp9', title: '附录', index: 13).displayTitle,
        '附录',
      );
      expect(
        const ComicChapterItem(chapterId: 'sp10', title: '预告', index: 14).displayTitle,
        '预告',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp1', title: 'Prologue: Dawn', index: 0).displayTitle,
        'Prologue: Dawn',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp2', title: 'Epilogue', index: 15).displayTitle,
        'Epilogue',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp3', title: 'Extra 1', index: 16).displayTitle,
        'Extra 1',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp4', title: 'Special', index: 17).displayTitle,
        'Special',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp5', title: 'Omake', index: 18).displayTitle,
        'Omake',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp6', title: 'Bonus', index: 19).displayTitle,
        'Bonus',
      );
      expect(
        const ComicChapterItem(chapterId: 'en_sp7', title: 'Oneshot', index: 0).displayTitle,
        'Oneshot',
      );
      expect(
        const ComicChapterItem(chapterId: 'phrase1', title: '第一场雪', index: 0).displayTitle,
        '第 1 话 · 第一场雪',
      );
      // R2 P1: range and enumeration merged chapters with explicit chapter units
      expect(
        const ComicChapterItem(chapterId: 'm1', title: '第1至3话', index: 0).displayTitle,
        '第1至3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm2', title: '第1、2话', index: 0).displayTitle,
        '第1、2话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm3', title: '第1–3话', index: 0).displayTitle,
        '第1–3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm4', title: '第一至三话', index: 0).displayTitle,
        '第一至三话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm5', title: '第1、2、3话', index: 0).displayTitle,
        '第1、2、3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm6', title: '第1-3话', index: 0).displayTitle,
        '第1-3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm7', title: '第1~3话', index: 0).displayTitle,
        '第1~3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm8', title: '第1到3话', index: 0).displayTitle,
        '第1到3话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm9', title: '第1和2话', index: 0).displayTitle,
        '第1和2话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm10', title: '第1与2话', index: 0).displayTitle,
        '第1与2话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm11', title: '第1&2话', index: 0).displayTitle,
        '第1&2话',
      );
      expect(
        const ComicChapterItem(chapterId: 'm_neg', title: '第一和第三场雪', index: 0).displayTitle,
        '第 1 话 · 第一和第三场雪',
      );
    });

    test('ComicChapterItem.resolveDisplayTitles and ComicShelfEntry.chapterDisplayTitle preserve distinguishable raw titles on formatting collisions', () {
      const chapters = [
        ComicChapterItem(chapterId: 'a', title: '1', index: 0),
        ComicChapterItem(chapterId: 'b', title: '第 1 话', index: 1),
        ComicChapterItem(chapterId: 'c', title: '2', index: 2),
      ];

      final resolved = ComicChapterItem.resolveDisplayTitles(chapters);
      expect(resolved['a'], '1');
      expect(resolved['b'], '第 1 话');
      expect(resolved['c'], '第 2 话');
      expect({resolved['a'], resolved['b']}, hasLength(2));

      const comic = ComicShelfEntry(
        pluginId: 'kei.zh.zerobyw',
        repoUrl: 'https://repo.example/index.v2.json',
        mediaId: 'collision_demo',
        title: '碰撞测试漫画',
        chapters: chapters,
      );
      expect(comic.chapterDisplayTitle(chapters[0]), '1');
      expect(comic.chapterDisplayTitle(chapters[1]), '第 1 话');
      expect(comic.chapterDisplayTitle(chapters[2]), '第 2 话');
    });

    testWidgets(
        'ComicDetailPage preserves P1-1 chapter numbering/special prefixes and deduplicates colliding formatted titles with independent tap and filter',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const comic = ComicShelfEntry(
        pluginId: 'kei.zh.zerobyw',
        repoUrl: 'https://repo.example/index.v2.json',
        mediaId: 'p1_regression',
        title: '章节识别与碰撞回归',
        chapters: [
          ComicChapterItem(chapterId: 'a', title: '1', index: 0),
          ComicChapterItem(chapterId: 'b', title: '第 1 话', index: 1),
          ComicChapterItem(chapterId: 'sec', title: '9节', index: 2),
          ComicChapterItem(chapterId: 'extra', title: '番外：雨夜', index: 3),
          ComicChapterItem(chapterId: 'prologue', title: '序章 陨落', index: 4),
          ComicChapterItem(chapterId: 'fullwidth', title: '第１话', index: 5),
          ComicChapterItem(chapterId: 'snow', title: '第一场雪', index: 6),
          ComicChapterItem(chapterId: 'm_zhi', title: '第1至3话', index: 7),
          ComicChapterItem(chapterId: 'm_list', title: '第1、2话', index: 8),
          ComicChapterItem(chapterId: 'm_endash', title: '第1–3话', index: 9),
          ComicChapterItem(chapterId: 'm_cn_range', title: '第一至三话', index: 10),
          ComicChapterItem(chapterId: 'm_triple', title: '第1、2、3话', index: 11),
        ],
      );

      final openedIds = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicDetailPage(
            comic: comic,
            onOpenChapter: (_, ch, {initialMode = SessionMode.solo, initialPageIndex = 0}) {
              openedIds.add(ch.chapterId);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // P1-1 five required cases
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_sec'))).data,
        '9节',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_extra'))).data,
        '番外：雨夜',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_prologue'))).data,
        '序章 陨落',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_fullwidth'))).data,
        '第１话',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_snow'))).data,
        '第 7 话 · 第一场雪',
      );
      // R2 P1 five merged-chapter cases preserved verbatim without redundant prefix
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_m_zhi'))).data,
        '第1至3话',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_m_list'))).data,
        '第1、2话',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_m_endash'))).data,
        '第1–3话',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_m_cn_range'))).data,
        '第一至三话',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('comic_chapter_title_m_triple'))).data,
        '第1、2、3话',
      );

      // P1-2 colliding pair: (a, 0, "1") and (b, 1, "第 1 话") render two distinct labels
      final titleA = tester
          .widget<Text>(find.byKey(const ValueKey('comic_chapter_title_a')))
          .data;
      final titleB = tester
          .widget<Text>(find.byKey(const ValueKey('comic_chapter_title_b')))
          .data;
      expect({titleA, titleB}, {'1', '第 1 话'});
      expect({titleA, titleB}, hasLength(2));

      // Both rows are independently clickable
      await tester.ensureVisible(
        find.byKey(const ValueKey('comic_chapter_row_a')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comic_chapter_row_a')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('comic_chapter_row_b')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comic_chapter_row_b')));
      await tester.pumpAndSettle();
      expect(openedIds, ['a', 'b']);

      // Filtering by "第 1 话" isolates row b; clearing restores both; filtering by "第一场雪" isolates snow
      final filterField = find.byKey(const ValueKey('comic_detail_chapter_filter'));
      await tester.enterText(filterField, '第 1 话');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_chapter_row_b')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_chapter_row_a')), findsNothing);

      await tester.enterText(filterField, '第一场雪');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_chapter_row_snow')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_chapter_row_b')), findsNothing);

      await tester.enterText(filterField, '');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_chapter_row_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic_chapter_row_b')), findsOneWidget);
    });

    testWidgets(
        'ComicDetailPage renders complete readable chapter titles across bare-number, blank, title-only, and numbered chapters in light/dark themes and 4 viewports + 10x10 warm-up recovery',
        (tester) async {
      final comic = ComicShelfEntry(
        pluginId: 'kei.zh.zerobyw',
        repoUrl: 'https://repo.example/index.v2.json',
        mediaId: 'k1:demo',
        title: '从异世界归来的大叔在末世开无双',
        author: '示例作者',
        sourceLabel: 'zero搬运网',
        lastChapterId: 'ch_2',
        lastPageIndex: 3,
        lastPageTotal: 12,
        readChapterIds: const {'ch_1'},
        chapters: const [
          ComicChapterItem(chapterId: 'ch_1', title: '1', index: 0),
          ComicChapterItem(chapterId: 'ch_2', title: '8-12', index: 1),
          ComicChapterItem(chapterId: 'ch_3', title: '', index: 2),
          ComicChapterItem(chapterId: 'ch_4', title: '神秘的开始', index: 3),
          ComicChapterItem(chapterId: 'ch_5', title: '第5话 终点回响', index: 4),
          ComicChapterItem(chapterId: 'ch_6', title: '第23卷 终章', index: 5),
        ],
      );

      final expectedLabels = <String, String>{
        'ch_1': '第 1 话',
        'ch_2': '第 8-12 话',
        'ch_3': '第 3 话',
        'ch_4': '第 4 话 · 神秘的开始',
        'ch_5': '第5话 终点回响',
        'ch_6': '第23卷 终章',
      };

      for (final isDark in [false, true]) {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        final hub = ComicHubController(initialComics: [comic]);

        await tester.pumpWidget(
          MaterialApp(
            theme: isDark
                ? buildCadenceDarkTheme(SessionMode.solo)
                : buildCadenceLightTheme(SessionMode.solo),
            home: ComicDetailPage(
              key: ValueKey('detail_$isDark'),
              comic: comic,
              hubController: hub,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final entry in expectedLabels.entries) {
          final rowFinder = find.byKey(ValueKey('comic_chapter_row_${entry.key}'));
          final titleFinder = find.byKey(ValueKey('comic_chapter_title_${entry.key}'));
          expect(rowFinder, findsOneWidget);
          expect(titleFinder, findsOneWidget);
          final textWidget = tester.widget<Text>(titleFinder);
          expect(textWidget.data, entry.value);
          final rowRect = tester.getRect(rowFinder);
          final titleRect = tester.getRect(titleFinder);
          expect(titleRect.width, greaterThan(0));
          expect(titleRect.height, greaterThan(0));
          expect(titleRect.left, greaterThanOrEqualTo(rowRect.left));
          expect(titleRect.right, lessThanOrEqualTo(rowRect.right + 0.5));
          expect(titleRect.top, greaterThanOrEqualTo(rowRect.top));
          expect(titleRect.bottom, lessThanOrEqualTo(rowRect.bottom + 0.5));
        }

        // Read/unread dimming + resume highlight preserved
        final readColor = tester
            .widget<Text>(find.byKey(const ValueKey('comic_chapter_title_ch_1')))
            .style
            ?.color;
        final unreadColor = tester
            .widget<Text>(find.byKey(const ValueKey('comic_chapter_title_ch_5')))
            .style
            ?.color;
        expect(readColor, isNot(unreadColor));
        expect(find.text('继续阅读 第 8-12 话'), findsOneWidget);

        // Chapter filter matches formatted displayTitle
        await tester.enterText(
          find.byKey(const ValueKey('comic_detail_chapter_filter')),
          '神秘的开始',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('comic_chapter_row_ch_4')), findsOneWidget);
        expect(find.byKey(const ValueKey('comic_chapter_row_ch_1')), findsNothing);

        hub.dispose();
      }

      // 4 viewports + 0x0 / 10x10 warm-up recovery with zero RenderFlex overflow
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() {
        FlutterError.onError = oldHandler;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final size in const [
        Size(0, 0),
        Size(10, 10),
        Size(390, 844),
        Size(844, 390),
        Size(768, 1024),
        Size(1280, 800),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: ComicDetailPage(comic: comic),
          ),
        );
        await tester.pumpAndSettle();
        if (size.width >= 260 && size.height >= 120) {
          expect(find.text('第23卷 终章'), findsOneWidget);
        }
      }
      expect(errors, isEmpty, reason: 'Unexpected layout errors: $errors');
    });

    testWidgets(
        'ComicShelfSection renders visible comic card titles inside card bounds in light/dark themes with and without cover',
        (tester) async {
      final comics = [
        const ComicShelfEntry(
          pluginId: 'kei.zh.zerobyw',
          repoUrl: 'https://repo.example/index.v2.json',
          mediaId: 'with_cover',
          title: '离去者日渐疏远',
          coverUrl: 'https://img.example/cover1.jpg',
          isFavorited: true,
        ),
        const ComicShelfEntry(
          pluginId: 'kei.zh.zerobyw',
          repoUrl: 'https://repo.example/index.v2.json',
          mediaId: 'no_cover',
          title: '描绘直至生命尽头',
          coverUrl: '',
          isFavorited: true,
        ),
      ];

      for (final isDark in [false, true]) {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        final hub = ComicHubController(initialComics: comics);

        await tester.pumpWidget(
          MaterialApp(
            theme: isDark
                ? buildCadenceDarkTheme(SessionMode.solo)
                : buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ComicShelfSection(
                  controller: hub,
                  searchQuery: '',
                  onOpenDetail: (_) {},
                  onQuickResume: (_) {},
                  onClearSearch: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final comic in comics) {
          final cardFinder = find.byKey(ValueKey('comic_shelf_card_${comic.mediaId}'));
          final titleFinder = find.descendant(
            of: cardFinder,
            matching: find.text(comic.title),
          );
          expect(cardFinder, findsOneWidget);
          expect(titleFinder, findsOneWidget);
          final cardRect = tester.getRect(cardFinder);
          final titleRect = tester.getRect(titleFinder);
          expect(titleRect.width, greaterThan(0));
          expect(titleRect.height, greaterThan(0));
          expect(titleRect.left, greaterThanOrEqualTo(cardRect.left));
          expect(titleRect.right, lessThanOrEqualTo(cardRect.right + 0.5));
          expect(titleRect.top, greaterThanOrEqualTo(cardRect.top));
          expect(titleRect.bottom, lessThanOrEqualTo(cardRect.bottom + 0.5));
        }

        hub.dispose();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });
}
