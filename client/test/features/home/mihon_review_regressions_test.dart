import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_reader_adapter.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';
import '../../fixtures/demo_comic_fixtures.dart';

class _TestRoomPreferences extends RoomPreferencesController {
  bool failWrite = false;

  @override
  Future<void> update(RoomPreferences next) async {
    if (failWrite) throw StateError('write failed');
    await super.update(next);
  }
}

class _RecordingSpaceApiClient extends SpaceApiClient {
  final List<({SessionMode mode, String? controlMode, String serverUrl})>
      createCalls = [];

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
    createCalls.add((
      mode: mode,
      controlMode: controlMode,
      serverUrl: serverBaseUrl,
    ));
    return SpaceCredentials(
      serverBaseUrl: serverBaseUrl,
      spaceId: 'room',
      spaceName: spaceName.isEmpty ? '同看房间' : spaceName,
      mode: mode,
      deviceId: deviceId,
      nickname: nickname,
      token: 'tok_hot',
      inviteCode: '482910',
      controlMode: controlMode ?? 'CO_CONTROL',
    );
  }
}

class _TrackedVideoSurface extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _TrackedVideoSurface({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_TrackedVideoSurface> createState() => _TrackedVideoSurfaceState();
}

class _TrackedVideoSurfaceState extends State<_TrackedVideoSurface> {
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
      key: ValueKey('p1_tracked_video_surface'),
      color: Color(0xFF000000),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Independent review P1 regressions (all 13 items)', () {
    testWidgets(
        'P1-1: hot-promoting Solo video via HomeHubPage with real localComic preserves WatchPage & Video Element across 200ms ROOM_SNAPSHOT delay',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var initCount = 0;
      var disposeCount = 0;
      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(player: player);
      final image =
          await tester.runAsync(() => createTestImage(width: 200, height: 400));
      addTearDown(image!.dispose);
      final localComic = LocalComicController(
        store: LocalComicStore(),
        loadPages: (_) async => [
          ComicPageSource(index: 0, url: 'https://example.test/p0', width: 200, height: 400),
        ],
        loadImage: (_) async => image.clone(),
      );
      TestSocket? socket;
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: localComic,
        createClient: (_) => socket = TestSocket(),
      );
      final api = _RecordingSpaceApiClient();
      addTearDown(() async {
        session.dispose();
        localComic.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localCatalog: demoCatalog,
            pluginHub: await demoVideoHub(),
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_host',
            apiClient: api,
            initialServerUrl: 'http://127.0.0.1:8080',
            videoSurfaceBuilder: (_) => _TrackedVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Sintel detail -> start playback
      await tester.tap(find.byKey(const ValueKey('home_catalog_card_sintel_demo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
      await tester.pumpAndSettle();

      expect(initCount, 1);
      expect(disposeCount, 0);
      final videoElement =
          tester.element(find.byKey(const ValueKey('p1_tracked_video_surface')));
      expect(videoElement.mounted, isTrue);

      // Open Hot-Promote panel -> promote to Duo -> wait 200ms BEFORE first ROOM_SNAPSHOT
      await tester.tap(find.byKey(const ValueKey('watch_hot_promote_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('hot_promote_duo_option')),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // RED LINE 1: Video Element MUST remain mounted while waiting for ROOM_SNAPSHOT
      expect(videoElement.mounted, isTrue);
      expect(initCount, 1);
      expect(disposeCount, 0);
      expect(find.byType(WatchPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watch_hot_promote_syncing_pill')),
        findsOneWidget,
      );

      // Deliver ROOM_SNAPSHOT -> still exact same mounted Element
      socket!.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'space_name': '我们的二人影院',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
        'is_locked': false,
        'members': [
          {
            'device_id': 'dev_host',
            'nickname': '念念',
            'color_hex': '#E08A7B',
            'role': 'HOST',
            'state': 'ONLINE',
            'is_online': true,
          },
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(videoElement.mounted, isTrue);
      expect(initCount, 1);
      expect(disposeCount, 0);
      expect(
        find.byKey(const ValueKey('watch_hot_promote_syncing_pill')),
        findsNothing,
      );

      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
      expect(videoElement.mounted, isTrue);
      expect(initCount, 1);
      expect(disposeCount, 0);
    });

    testWidgets(
        'P1-2: Video「一起看」opens HotPromotePanel directly and forwards selected HOST_ONLY/CO_CONTROL controlMode on first createSpace',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(player: player);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        createClient: (_) => TestSocket(),
      );
      final api = _RecordingSpaceApiClient();
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localCatalog: demoCatalog,
            pluginHub: await demoVideoHub(),
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_host',
            apiClient: api,
            initialServerUrl: 'http://127.0.0.1:8080',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Sintel detail -> tap「一起看」-> lands on WatchPage with HotPromotePanel already open
      await tester.tap(find.byKey(const ValueKey('home_catalog_card_sintel_demo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_detail_invite_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(WatchPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watch_hot_promote_panel')),
        findsOneWidget,
      );

      // Select HOST_ONLY and create Party Room -> first createSpace gets HOST_ONLY
      await tester.tap(find.byKey(const ValueKey('hot_promote_mode_host_only')));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('hot_promote_party_option')),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(api.createCalls.length, 1);
      expect(api.createCalls.single.mode, SessionMode.partyRoom);
      expect(api.createCalls.single.controlMode, 'HOST_ONLY');

      session.detachToSoloMode();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'P1-3: VideoDetailPage primary CTA, mobile FAB, and「一起看」strictly respect selected play line across all 4 viewport sizes',
        (tester) async {
      final bbb = demoCatalog.first;

      for (final size in const [
        Size(1280, 800),
        Size(390, 844),
        Size(844, 390),
        Size(320, 700),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        SharedMediaDescriptor? played;
        SharedMediaDescriptor? coWatched;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: VideoDetailPage(
              item: bbb,
              onPlayEpisode: (desc, _) => played = desc,
              onCoWatch: (desc, _) => coWatched = desc,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to line 1 (流畅备用)
        final lineChip = find.byKey(
          const ValueKey('video_detail_line_chip_1'),
          skipOffstage: false,
        );
        await tester.ensureVisible(lineChip);
        await tester.pumpAndSettle();
        await tester.tap(lineChip);
        await tester.pumpAndSettle();

        // Tap 4-action primary CTA -> must play bbb_backup_720p / lineIndex 1
        final primaryBtn =
            find.byKey(const ValueKey('video_detail_primary_play_btn'));
        await tester.ensureVisible(primaryBtn);
        await tester.pumpAndSettle();
        await tester.tap(primaryBtn);
        await tester.pumpAndSettle();
        expect(played?.epId, 'bbb_backup_720p', reason: 'size=$size');
        expect(played?.lineIndex, 1, reason: 'size=$size');

        // Tap「一起看」-> must also use bbb_backup_720p / lineIndex 1
        final inviteBtn = find.byKey(const ValueKey('video_detail_invite_btn'));
        await tester.ensureVisible(inviteBtn);
        await tester.pumpAndSettle();
        await tester.tap(inviteBtn);
        await tester.pumpAndSettle();
        expect(coWatched?.epId, 'bbb_backup_720p', reason: 'size=$size');
        expect(coWatched?.lineIndex, 1, reason: 'size=$size');

        // On mobile viewports (< 900), Extended FAB also honors line 1
        if (size.width < 900) {
          played = null;
          await tester.tap(find.byKey(const ValueKey('video_detail_mobile_play_fab')));
          await tester.pumpAndSettle();
          expect(played?.epId, 'bbb_backup_720p', reason: 'FAB @ $size');
          expect(played?.lineIndex, 1, reason: 'FAB @ $size');
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets(
        'P1-4: returning from WatchPage immediately refreshes VideoDetailPage progress, and desktop hover quick-play resumes episode 2',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(playing: false);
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
            localCatalog: demoCatalog,
            pluginHub: await demoVideoHub(),
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_p1_4',
            historyStore: const LocalHistoryStore(),
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open BBB detail -> tap episode 2 (bbb_hls_720p) -> pop WatchPage back to detail
      await tester.tap(find.byKey(const ValueKey('home_catalog_card_bbb_demo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_episode_row_bbb_hls_720p')));
      await tester.pumpAndSettle();
      expect(localPlayer.currentMedia?.epId, 'bbb_hls_720p');

      await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
      await tester.pumpAndSettle();

      // Detail immediately refreshes with episode 2 marked current
      expect(find.text('上次观看到此集'), findsOneWidget);

      // Return to Discover -> hover BBB card -> tap quick-play -> resumes bbb_hls_720p (NOT ep 1)
      await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
      await tester.pumpAndSettle();

      final bbbCard = find.byKey(const ValueKey('home_catalog_card_bbb_demo'));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: tester.getCenter(bbbCard));
      addTearDown(gesture.removePointer);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('home_video_quick_play_bbb_demo')));
      await tester.pumpAndSettle();
      expect(find.byType(WatchPage), findsOneWidget);
      expect(localPlayer.currentMedia?.epId, 'bbb_hls_720p');
    });

    testWidgets(
        'P1-5: Settings comic reading mode and corner badge toggle take effect in real Duo/Party ConnectedComicReader',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final ui.Image? image =
          await tester.runAsync(() => createTestImage(width: 200, height: 400));
      addTearDown(image!.dispose);
      final reader = LocalComicController(
        store: LocalComicStore(),
        loadPages: (_) async => [
          for (var i = 0; i < 4; i++)
            ComicPageSource(
              index: i,
              url: 'https://example.test/p$i',
              width: 200,
              height: 400,
            ),
        ],
        loadImage: (_) async => image.clone(),
      );
      final socket = TestSocket();
      const credStore = SpaceCredentialsStore();
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: reader,
        credentialsStore: credStore,
        createClient: (_) => socket,
      );
      addTearDown(() async {
        session.dispose();
        reader.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      const base = 'https://relay.test';
      const creds = SpaceCredentials(
        serverBaseUrl: base,
        spaceId: 'room',
        spaceName: '双人漫画房',
        mode: SessionMode.duoPrivate,
        deviceId: 'me',
        nickname: '我',
        token: 'tok',
      );
      final media = ComicMedia(
        book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
        position: ComicPosition('river:1', 0),
        title: '沿河',
      );
      await reader.store.cacheBook(media, {'river:1': '第一话'});
      await credStore.save(creds, lastComic: media);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'me',
            initialServerUrl: base,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Settings -> 漫画阅读设置 -> choose 单页 and disable corner page badge
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_cat_comic')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('settings_reading_mode_segmented')),
          matching: find.text('单页'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_corner_badge_switch')));
      await tester.pumpAndSettle();

      expect(reader.settings.layout, ComicLayout.leftToRight);
      expect(reader.settings.showCornerPageBadge, isFalse);

      // Enter saved Duo comic room via 房间 -> 进入房间
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room_card_enter_room')));
      await tester.pump();
      socket.receive('ROOM_SNAPSHOT', {
        'comic': true,
        'space_kind': 'DUO_PRIVATE',
        'media': media.toJson(),
        'members': [
          {'device_id': 'other', 'nickname': '乙', 'is_online': true, 'state': 'ONLINE'},
        ],
        'comic_state': {
          'media_seq': 1,
          'mode': 'VIEWPORT_FOLLOW',
          'leader_id': 'other',
          'anchor': {'chapter_id': 'river:1', 'page_index': 0, 'viewport_ratio': 0},
          'members': const [],
        },
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(ComicReaderPage), findsOneWidget);
      final adapter =
          tester.widget<ComicReaderPage>(find.byType(ComicReaderPage)).adapter;
      expect(adapter.readingMode, ComicReadingMode.singlePage);
      expect(adapter.showCornerPageBadge, isFalse);

      // Hide HUD -> zero corner page badge rendered
      await tester.tapAt(const Offset(640, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('comic_corner_page_badge')), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'P1-6: Favorites filter performs strictly local filtering and NEVER invokes external comic or video search callbacks',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final comicQueries = <String>[];
      final videoQueries = <String>[];
      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
      final comicHub = ComicHubController(
        onSearchComics: (q) async {
          comicQueries.add(q);
          return const [];
        },
      );
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, q) async {
          videoQueries.add(q);
          return const [];
        },
      );
      await installDemoVideo(pluginHub);
      addTearDown(() async {
        comicHub.dispose();
        pluginHub.dispose();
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
            deviceId: 'dev_p1_6',
            comicHub: comicHub,
            pluginHub: pluginHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to 收藏 -> expand search -> enter private_filter -> zero external calls
      await tester.tap(find.byKey(const ValueKey('home_discovery_favorites_segment')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'private_filter',
      );
      await tester.pumpAndSettle();

      expect(comicQueries, isEmpty);
      expect(videoQueries, isEmpty);
    });

    testWidgets(
        'P1-7: Favorites obeys Title/Updated sorting and Recent sort uses real read timestamps',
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
      final comicHub = ComicHubController(initialComics: demoComics);
      addTearDown(() async {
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
            deviceId: 'dev_p1_7',
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Go to 收藏 -> sort by 标题 -> 沿河渡口 precedes 白昼钟楼
      await tester.tap(find.byKey(const ValueKey('home_discovery_favorites_segment')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_option_title')));
      await tester.pumpAndSettle();

      final riverTitleRect =
          tester.getRect(find.byKey(const ValueKey('comic_shelf_card_river')));
      final clockTitleRect = tester
          .getRect(find.byKey(const ValueKey('comic_shelf_card_clocktower')));
      expect(
        riverTitleRect.left < clockTitleRect.left ||
            riverTitleRect.top < clockTitleRect.top,
        isTrue,
      );

      // Sort by 最近更新 -> 静默轨道 (2026-12-21) precedes 白昼钟楼 (2026-12-20)
      await tester.tap(find.byKey(const ValueKey('home_sort_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_option_updated')));
      await tester.pumpAndSettle();

      final orbitRect = tester
          .getRect(find.byKey(const ValueKey('comic_shelf_card_silent_orbit')));
      final clockUpdatedRect = tester
          .getRect(find.byKey(const ValueKey('comic_shelf_card_clocktower')));
      expect(orbitRect.left, lessThan(clockUpdatedRect.left));

      // Record newer reading progress on river -> 最近阅读 puts river BEFORE clocktower
      comicHub.recordReadingProgress(
        comic: comicHub.findByMediaId('river')!,
        chapterId: 'river:2',
        pageIndex: 1,
        pageTotal: 4,
      );
      await tester.tap(find.byKey(const ValueKey('home_sort_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_sort_option_recent')));
      await tester.pumpAndSettle();

      final riverRecentRect =
          tester.getRect(find.byKey(const ValueKey('comic_shelf_card_river')));
      final clockRecentRect = tester
          .getRect(find.byKey(const ValueKey('comic_shelf_card_clocktower')));
      expect(riverRecentRect.left, lessThan(clockRecentRect.left));
    });

    testWidgets(
        'P1-8: disabling fixture video source hides unplayable catalog posters from Discover empty-query wall',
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
      final hub = PluginHubController();
      await installDemoVideo(hub);
      addTearDown(() async {
        hub.dispose();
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
            deviceId: 'dev_p1_8',
            localCatalog: demoCatalog,
            pluginHub: hub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('home_catalog_card_bbb_demo')), findsOneWidget);

      // Go to 扩展 -> 扩展段 -> disable fixture demo source
      await tester.tap(find.text('扩展'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      await tester.tap(find
          .byKey(const ValueKey('plugin_switch_local://custom_mock_vod_demo')));
      await tester.pumpAndSettle();

      // Return to 发现 -> BBB poster is hidden in 全部 and 影视 shows recovery card
      await tester.tap(find.text('发现').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_catalog_card_bbb_demo')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('home_discovery_video_segment')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home_disabled_video_sources_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home_disabled_source_manage_btn')),
        findsOneWidget,
      );
    });

    testWidgets(
        'P1-9: system back (handlePopRoute) collapses Discover inline search across all 4 viewport sizes',
        (tester) async {
      for (final size in const [
        Size(1280, 800),
        Size(390, 844),
        Size(844, 390),
        Size(320, 700),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_p1_9',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'Sintel',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home_search_input')), findsOneWidget);

        // System back route is handled (returns true) and collapses search
        final handled = await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(handled, isTrue, reason: 'size=$size');
        expect(
          find.byKey(const ValueKey('home_search_input')),
          findsNothing,
          reason: 'size=$size',
        );

        await tester.pumpWidget(const SizedBox());
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets(
        'P1-10: SyncConnectionDialog rejects invalid server URL, preserves /cadence subpath, and shares readiness validation',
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

      final preferences = _TestRoomPreferences();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: localPlayer,
            syncSession: session,
            roomPreferences: preferences,
            deviceId: 'dev_p1_10',
            initialServerUrl: 'invalid server',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Invalid pre-configured URL must NOT display「服务就绪」
      await tester.tap(find.text('房间'));
      await tester.pumpAndSettle();
      expect(find.text('服务就绪'), findsNothing);
      expect(find.text('未配置服务'), findsOneWidget);

      // Open dialog -> try saving invalid server -> blocked with validation error
      await tester.tap(find.byKey(const ValueKey('home_sync_status_capsule')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('sync_server_url_input')),
        'invalid server',
      );
      await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sync_server_url_input')), findsOneWidget);
      expect(find.textContaining('不能包含空格'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_sync_server_url_v1'), isNull);

      for (final address in [
        'https://relay.invalid/cadence?foo=bar',
        'https://relay.invalid/cadence#fragment',
        'https://[1:2:3:4:5:6:7::8]/cadence',
      ]) {
        final input = find.byKey(const ValueKey('sync_server_url_input'));
        await tester.enterText(input, address);
        await tester.enterText(
            find.byKey(const ValueKey('sync_nickname_input')), '新昵称');
        await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.widget<TextField>(input).controller!.text, address);
        expect(find.textContaining('有效的 HTTP(S)'), findsOneWidget);
        expect(prefs.getString('cadence_sync_server_url_v1'), isNull);
        expect(prefs.getString('cadence_sync_nickname_v1'), isNull);
      }

      // Valid HTTPS reverse-proxy URL with /cadence subpath saves & marks ready
      await tester.enterText(
        find.byKey(const ValueKey('sync_server_url_input')),
        'https://relay.example.com/cadence',
      );
      final before = preferences.value;
      preferences.failWrite = true;
      await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
      await tester.pumpAndSettle();
      expect(preferences.value, same(before));
      expect(find.textContaining('房间偏好保存失败'), findsOneWidget);
      expect(find.text('新昵称'), findsOneWidget);
      expect(find.text('服务就绪'), findsNothing);
      preferences.failWrite = false;
      await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sync_server_url_input')), findsNothing);
      expect(
        prefs.getString('cadence_sync_server_url_v1'),
        'https://relay.example.com/cadence',
      );
      expect(find.text('服务就绪'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('home_sync_status_capsule')));
      await tester.pumpAndSettle();
      const loopback = 'https://[::1]/cadence';
      await tester.enterText(
          find.byKey(const ValueKey('sync_server_url_input')), loopback);
      await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
      await tester.pumpAndSettle();
      expect(prefs.getString('cadence_sync_server_url_v1'), loopback);
      expect(find.byKey(const ValueKey('sync_server_url_input')), findsNothing);

      // Clearing server URL is permitted and transitions status back to 未配置服务
      await tester.tap(find.byKey(const ValueKey('home_sync_status_capsule')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('sync_server_url_input')),
        '',
      );
      await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
      await tester.pumpAndSettle();
      expect(find.text('未配置服务'), findsOneWidget);
      expect(prefs.getString('cadence_sync_server_url_v1'), '');
    });

    testWidgets(
        'P1-11: landscape 844x390 (+top=24/bottom=48) Video & Comic source sheets and 320x700 Sources tab render with zero RenderFlex overflow',
        (tester) async {
      // 1. Landscape 844x390 + top=24, bottom=48 VideoDetailPage source sheet
      const landSize = Size(844, 390);
      tester.view.physicalSize = landSize;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: VideoDetailPage(
            item: demoCatalog.first,
            onPlayEpisode: (_, __) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_detail_source_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final backupChip = find.byKey(const ValueKey('video_source_line_chip_1'));
      await tester.ensureVisible(backupChip);
      await tester.pumpAndSettle();
      expect(backupChip.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(backupChip).bottom,
        lessThanOrEqualTo(landSize.height - 48),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      // 2. Landscape 844x390 + top=24, bottom=48 ComicDetailPage source sheet
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: ComicDetailPage(
            comic: demoComics.first,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comic_detail_source_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final modeTile = find.byKey(const ValueKey('comic_source_mode_tile'));
      await tester.ensureVisible(modeTile);
      await tester.pumpAndSettle();
      expect(modeTile.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(modeTile).bottom,
        lessThanOrEqualTo(landSize.height - 48),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      // 3. Ultra-narrow 320x700 Sources tab renders with zero horizontal overflow
      tester.view.physicalSize = const Size(320, 700);
      tester.view.resetViewPadding();
      tester.view.resetPadding();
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
            deviceId: 'dev_320',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('扩展'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'P1-12: landscape 844x390 (+top=24/bottom=48) Party ComicReader keeps chapter-switch banner, return-to-leader button, and bottom dock zero-overlap and hitTestable',
        (tester) async {
      const screenSize = Size(844, 390);
      const navBarHeight = 48.0;
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(
        top: 24,
        bottom: navBarHeight,
      );
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      final comic = demoComics.first;
      final adapter = ComicReaderAdapter(
        comic: comic,
        initialChapter: comic.chapters[1],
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

      final switchBanner =
          find.byKey(const ValueKey('comic_reader_chapter_switch_banner'));
      final stayBtn = find.byKey(const ValueKey('comic_stay_old_chapter_btn'));
      final leaderBtn =
          find.byKey(const ValueKey('comic_return_to_leader_btn'));
      final bottomBar = find.byKey(const ValueKey('comic_reader_bottom_bar'));

      final bannerRect = tester.getRect(switchBanner);
      final stayRect = tester.getRect(stayBtn);
      final leaderRect = tester.getRect(leaderBtn);
      final bottomRect = tester.getRect(bottomBar);

      expect(bannerRect.overlaps(leaderRect), isFalse);
      expect(stayRect.overlaps(leaderRect), isFalse);
      expect(leaderRect.overlaps(bottomRect), isFalse);
      expect(bannerRect.bottom, lessThanOrEqualTo(leaderRect.top));
      expect(
        bottomRect.bottom,
        lessThanOrEqualTo(screenSize.height - navBarHeight),
      );
      expect(stayBtn.hitTestable(), findsOneWidget);
      expect(leaderBtn.hitTestable(), findsOneWidget);
    });

    testWidgets(
        'P1-13: desktop 1280x800 WatchPage right drawers reserve sideDrawerWidth so speed, mute, and fullscreen stay 100% hitTestable',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var initCount = 0;
      var disposeCount = 0;
      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(
        player: player,
        initialMedia: demoCatalog.first.descriptor,
      );
      final session = TestSyncSessionController(localPlayer: localPlayer);
      addTearDown(() async {
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: WatchPage(
            localPlayer: localPlayer,
            syncSession: session,
            deviceId: 'dev_p1_13',
            availableLines: demoCatalog.first.lines,
            videoSurfaceBuilder: (_) => _TrackedVideoSurface(
              onInit: () => initCount++,
              onDispose: () => disposeCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Episodes side drawer
      await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
      await tester.pumpAndSettle();

      final episodeDrawerRect = tester.getRect(
        find.byKey(const ValueKey('watch_episode_selector_panel')),
      );
      for (final key in const [
        ValueKey('watch_speed_btn'),
        ValueKey('watch_mute_btn'),
        ValueKey('watch_fullscreen_btn'),
      ]) {
        final finder = find.byKey(key);
        expect(finder.hitTestable(), findsOneWidget, reason: '$key blocked by episodes drawer');
        expect(
          tester.getRect(finder).right,
          lessThanOrEqualTo(episodeDrawerRect.left),
          reason: '$key overlaps episodes drawer',
        );
      }
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Open Hot-Promote side drawer
      await tester.tap(find.byKey(const ValueKey('watch_hot_promote_btn')));
      await tester.pumpAndSettle();
      final promoteDrawerRect = tester.getRect(
        find.byKey(const ValueKey('watch_hot_promote_panel')),
      );
      for (final key in const [
        ValueKey('watch_speed_btn'),
        ValueKey('watch_mute_btn'),
        ValueKey('watch_fullscreen_btn'),
      ]) {
        final finder = find.byKey(key);
        expect(finder.hitTestable(), findsOneWidget, reason: '$key blocked by promote drawer');
        expect(
          tester.getRect(finder).right,
          lessThanOrEqualTo(promoteDrawerRect.left),
          reason: '$key overlaps promote drawer',
        );
      }
      expect(initCount, 1);
      expect(disposeCount, 0);
    });
  });
}
