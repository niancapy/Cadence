import 'dart:async';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/features/watch_room/widgets/hot_promote_sheet.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

class _R3RecordingSpaceApiClient extends SpaceApiClient {
  final List<
      ({
        SessionMode mode,
        String? controlMode,
        String serverUrl,
        String nickname,
        int maxMembers,
      })> createCalls = [];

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
      nickname: nickname,
      maxMembers: maxMembers,
    ));
    return SpaceCredentials(
      serverBaseUrl: serverBaseUrl,
      spaceId: 'room',
      spaceName: spaceName.isEmpty ? '同看房间' : spaceName,
      mode: mode,
      deviceId: deviceId,
      nickname: nickname,
      token: 'tok_r3',
      inviteCode: '731904',
      controlMode: controlMode ?? 'CO_CONTROL',
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Round 3 final review P1 regressions (2 single-point items)', () {
    Future<void> verifyFormPreservedAcrossResolve({
      required WidgetTester tester,
      required Size viewportSize,
      required bool failFirstThenRetry,
    }) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = viewportSize;
      tester.view.devicePixelRatio = 1.0;

      final player = FakePlayer(
        playing: false,
        duration: const Duration(minutes: 12),
      );
      Completer<PlayStreamSource>? gate;
      var attempts = 0;
      final localPlayer = LocalPlayerController(
        player: player,
        resolveStream: (desc) async {
          if (desc.mediaId == 'sintel_demo') {
            attempts++;
            final activeGate = gate;
            if (activeGate != null && !activeGate.isCompleted) {
              return activeGate.future;
            }
          }
          return PlayStreamSource(
            url: 'https://stream.test/${desc.mediaId}/${desc.epId}.m3u8',
            format: 'hls',
          );
        },
      );
      TestSocket? socket;
      final session = SyncSessionController(
        localPlayer: localPlayer,
        createClient: (_) => socket = TestSocket(),
      );
      final api = _R3RecordingSpaceApiClient();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localCatalog: demoCatalog,
              pluginHub: await demoVideoHub(),
              localPlayer: localPlayer,
              syncSession: session,
              deviceId: 'dev_r3',
              apiClient: api,
              initialServerUrl: 'https://relay.test/cadence',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Sintel detail -> tap「一起看」with delayed stream resolution
        gate = Completer<PlayStreamSource>();
        final sintelCard =
            find.byKey(const ValueKey('home_catalog_card_sintel_demo'));
        await tester.ensureVisible(sintelCard);
        await tester.pumpAndSettle();
        await tester.tap(sintelCard);
        await tester.pumpAndSettle();

        final inviteBtn = find.byKey(const ValueKey('video_detail_invite_btn'));
        await tester.ensureVisible(inviteBtn);
        await tester.pumpAndSettle();
        await tester.tap(inviteBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(WatchPage), findsOneWidget);
        expect(find.byType(HotPromotePanel), findsOneWidget);
        expect(
          find.byKey(const ValueKey('hot_promote_media_loading')),
          findsOneWidget,
        );

        final panelElement = tester.element(find.byType(HotPromotePanel));
        expect(panelElement.mounted, isTrue);

        // While resolving, pre-select HOST_ONLY, 12人, custom server URL & nickname
        final hostOnlyFinder =
            find.byKey(const ValueKey('hot_promote_mode_host_only'));
        await tester.ensureVisible(hostOnlyFinder);
        await tester.pump();
        await tester.tap(hostOnlyFinder);
        await tester.pump();

        final twelveMembersChip = find.text('12 人');
        await tester.ensureVisible(twelveMembersChip);
        await tester.pump();
        await tester.tap(twelveMembersChip);
        await tester.pump();

        final toggleServerFieldsBtn = find.text('修改服务器或昵称');
        await tester.ensureVisible(toggleServerFieldsBtn);
        await tester.pump();
        await tester.tap(toggleServerFieldsBtn);
        await tester.pump();

        final serverField = find.widgetWithText(TextField, '同步服务器地址');
        final nickField = find.widgetWithText(TextField, '显示昵称');
        await tester.ensureVisible(serverField);
        await tester.pump();
        await tester.enterText(serverField, 'https://new.test/cadence');
        await tester.pump();
        await tester.ensureVisible(nickField);
        await tester.pump();
        await tester.enterText(nickField, 'User2');
        await tester.pump();

        // Verify waiting-state edits are live and submit is disabled
        final segBefore = tester.widget<SegmentedButton<String>>(
          find.byKey(const ValueKey('hot_promote_control_mode_segment')),
        );
        expect(segBefore.selected, {'HOST_ONLY'});
        expect(find.text('User2'), findsOneWidget);
        final partyBtnFinder = find.descendant(
          of: find.byKey(const ValueKey('hot_promote_party_option')),
          matching: find.byType(FilledButton),
        );
        expect(tester.widget<FilledButton>(partyBtnFinder).onPressed, isNull);

        if (failFirstThenRetry) {
          // Fail first attempt -> error shown, panel Element & form edits MUST survive
          gate.completeError(StateError('模拟解析超时'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(panelElement.mounted, isTrue, reason: 'error @ $viewportSize');
          expect(
            find.byKey(const ValueKey('hot_promote_media_error')),
            findsOneWidget,
          );
          expect(
            tester
                .widget<SegmentedButton<String>>(
                  find.byKey(
                    const ValueKey('hot_promote_control_mode_segment'),
                  ),
                )
                .selected,
            {'HOST_ONLY'},
          );

          // Tap retry -> succeeds -> panel Element & form edits STILL survive
          final retryBtn =
              find.byKey(const ValueKey('hot_promote_media_retry_btn'));
          await tester.ensureVisible(retryBtn);
          await tester.pump();
          await tester.tap(retryBtn);
          await tester.pumpAndSettle();
          expect(attempts, 2);
        } else {
          // Complete delayed resolution -> panel Element & form edits MUST survive
          gate.complete(
            const PlayStreamSource(
              url: 'https://stream.test/sintel_demo/sintel_ep01.m3u8',
              format: 'hls',
            ),
          );
          await tester.pumpAndSettle();
        }

        // CRITICAL: Exact same HotPromotePanel Element stayed mounted!
        expect(
          panelElement.mounted,
          isTrue,
          reason: 'HotPromotePanel unmounted @ $viewportSize retry=$failFirstThenRetry',
        );
        final segAfter = tester.widget<SegmentedButton<String>>(
          find.byKey(const ValueKey('hot_promote_control_mode_segment')),
        );
        expect(segAfter.selected, {'HOST_ONLY'}, reason: 'size=$viewportSize');
        expect(find.text('User2'), findsOneWidget, reason: 'size=$viewportSize');
        expect(
          find.text('https://new.test/cadence'),
          findsOneWidget,
          reason: 'size=$viewportSize',
        );

        // Submit Party room -> first createSpace MUST receive edited values!
        await tester.ensureVisible(partyBtnFinder);
        await tester.pump();
        expect(tester.widget<FilledButton>(partyBtnFinder).onPressed, isNotNull);
        await tester.tap(partyBtnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(api.createCalls.length, 1, reason: 'size=$viewportSize');
        final call = api.createCalls.single;
        expect(call.mode, SessionMode.partyRoom);
        expect(call.serverUrl, 'https://new.test/cadence');
        expect(call.nickname, 'User2');
        expect(call.maxMembers, 12);
        expect(call.controlMode, 'HOST_ONLY');

        // Verify ROOM_SNAPSHOT promotes exact Sintel coordinates
        socket!.receive('ROOM_SNAPSHOT', {
          'space_kind': 'PARTY_ROOM',
          'space_name': '好友多人放映厅',
          'host_device_id': 'dev_r3',
          'timekeeper_id': 'dev_r3',
          'control_mode': 'HOST_ONLY',
          'is_locked': false,
          'members': [
            {
              'device_id': 'dev_r3',
              'nickname': 'User2',
              'role': 'HOST',
              'state': 'ONLINE',
              'is_online': true,
            },
          ],
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final loadPkts =
            socket!.sent.where((pkt) => pkt.$1 == 'LOAD_MEDIA').toList();
        expect(loadPkts, isNotEmpty);
        expect(loadPkts.first.$2['media_id'], 'sintel_demo');
        expect(loadPkts.first.$2['ep_id'], 'sintel_ep01');
        expect(loadPkts.first.$2['line_index'], 0);

        session.detachToSoloMode();
        await tester.pump(const Duration(seconds: 4));
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        session.dispose();
        localPlayer.dispose();
        await player.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      }
    }

    testWidgets(
        'R3 P1-1: HotPromotePanel Element and edited HOST_ONLY/server/nickname/maxMembers survive delayed resolve and error-retry across all 4 viewport sizes',
        (tester) async {
      for (final size in const [
        Size(1280, 800),
        Size(390, 844),
        Size(844, 390),
        Size(320, 700),
      ]) {
        await verifyFormPreservedAcrossResolve(
          tester: tester,
          viewportSize: size,
          failFirstThenRetry: false,
        );
      }
      // Also verify fail -> retry path across desktop and mobile
      await verifyFormPreservedAcrossResolve(
        tester: tester,
        viewportSize: const Size(1280, 800),
        failFirstThenRetry: true,
      );
      await verifyFormPreservedAcrossResolve(
        tester: tester,
        viewportSize: const Size(390, 844),
        failFirstThenRetry: true,
      );
    });

    testWidgets(
        'R3 P1-4: background inactive->resumed during video playback preserves older comic timestamp and BBB-first order, while active comic re-read of same page advances comic ahead of BBB',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ui.Image? image =
          await tester.runAsync(() => createTestImage(width: 200, height: 400));
      addTearDown(image!.dispose);

      const historyStore = LocalHistoryStore();
      final repo = PluginRepositoryService(storage: MemoryStorage());
      final bbb = demoCatalog.first.descriptor;
      final riverMedia = ComicMedia(
        book: (
          pluginId: 'mock_comic_demo',
          repoUrl: 'local://custom',
          mediaId: 'river',
        ),
        position: ComicPosition('river:1', 2, 0.25),
        title: '沿河',
        chapterTitle: '第一话',
      );

      // 1. Real LocalComicController opens & saves river ch1 page 2; both river and BBB favorited
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('cadence_favorite_videos_v1', [bbb.mediaId]);

      final comicStore = LocalComicStore();
      final reader = LocalComicController(
        store: comicStore,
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
      await comicStore.cacheBook(riverMedia, {'river:1': '第一话'});
      await comicStore.setFavorite(riverMedia, true);
      final comicHub = createComicHub(repo, reader);
      await reader.openChapter(riverMedia);
      reader.onUserViewport(ComicPosition('river:1', 2, 0.25));
      await reader.flush();
      await restoreComicLibrary(comicHub, comicStore, repo);

      final riverTsBeforeVideo = comicHub.shelfComics
          .firstWhere((c) => c.mediaId == 'river')
          .lastReadAtMs;
      expect(riverTsBeforeVideo, greaterThan(1000000000));

      final player = FakePlayer(playing: false);
      final localPlayer = createTestLocalPlayer(player: player);
      final session = SyncSessionController(
        localPlayer: localPlayer,
        localComic: reader,
        createClient: (_) => TestSocket(),
      );
      addTearDown(() async {
        session.dispose();
        comicHub.dispose();
        reader.dispose();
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
            deviceId: 'dev_r3_p1_4',
            historyStore: historyStore,
            comicHub: comicHub,
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 2. Open BBB from Discover -> play ep 1
      await tester.tap(find.byKey(const ValueKey('home_catalog_card_bbb_demo')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(WatchPage), findsOneWidget);

      // 3. Simulate app inactive -> resumed during video playback (triggers shared reader.flush())
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Pop back to Discover
      await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
      await tester.pumpAndSettle();

      // Verify river timestamp NEVER changed during video background flush!
      final riverTsAfterLifecycle = comicHub.shelfComics
          .firstWhere((c) => c.mediaId == 'river')
          .lastReadAtMs;
      expect(riverTsAfterLifecycle, riverTsBeforeVideo);

      // BBB MUST rank BEFORE river in BOTH「全部」and「收藏」
      final allBbbX = tester
          .getTopLeft(find.byKey(const ValueKey('home_catalog_card_bbb_demo')))
          .dx;
      final allRiverX = tester
          .getTopLeft(find.byKey(const ValueKey('comic_shelf_card_river')))
          .dx;
      expect(allBbbX, lessThan(allRiverX));

      await tester.tap(
        find.byKey(const ValueKey('home_discovery_favorites_segment')),
      );
      await tester.pumpAndSettle();
      final favBbbX = tester
          .getTopLeft(find.byKey(const ValueKey('home_fav_video_bbb_demo')))
          .dx;
      final favRiverX = tester
          .getTopLeft(find.byKey(const ValueKey('comic_shelf_card_river')))
          .dx;
      expect(favBbbX, lessThan(favRiverX));

      // Cold-rebuild shelf -> BBB STILL before river and river ts unchanged
      final coldHub1 = ComicHubController(initialComics: const []);
      addTearDown(coldHub1.dispose);
      await restoreComicLibrary(coldHub1, LocalComicStore(), repo);
      final coldRiverTs1 = coldHub1.shelfComics
          .firstWhere((c) => c.mediaId == 'river')
          .lastReadAtMs;
      expect(coldRiverTs1, riverTsBeforeVideo);
      final coldEntries1 =
          await const SoloHistoryController(historyStore: historyStore)
              .loadEntries();
      expect(coldEntries1.first.updatedAtMs, greaterThan(coldRiverTs1));

      // 4. Control 2: User actively re-opens river to continue reading the EXACT SAME page 2
      await tester.tap(
        find.byKey(const ValueKey('home_discovery_all_segment')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comic_continue_card_river')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ComicReaderPage), findsOneWidget);

      // Exit without scrolling to a new page -> genuine re-read MUST advance river ahead of BBB!
      await tester.tap(find.byKey(const ValueKey('comic_reader_back_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final riverTsAfterReread = comicHub.shelfComics
          .firstWhere((c) => c.mediaId == 'river')
          .lastReadAtMs;
      expect(riverTsAfterReread, greaterThan(coldEntries1.first.updatedAtMs));

      // river now ranks BEFORE BBB in BOTH「全部」and「收藏」
      final rereadAllBbbX = tester
          .getTopLeft(find.byKey(const ValueKey('home_catalog_card_bbb_demo')))
          .dx;
      final rereadAllRiverX = tester
          .getTopLeft(find.byKey(const ValueKey('comic_shelf_card_river')))
          .dx;
      expect(rereadAllRiverX, lessThan(rereadAllBbbX));

      await tester.tap(
        find.byKey(const ValueKey('home_discovery_favorites_segment')),
      );
      await tester.pumpAndSettle();
      final rereadFavBbbX = tester
          .getTopLeft(find.byKey(const ValueKey('home_fav_video_bbb_demo')))
          .dx;
      final rereadFavRiverX = tester
          .getTopLeft(find.byKey(const ValueKey('comic_shelf_card_river')))
          .dx;
      expect(rereadFavRiverX, lessThan(rereadFavBbbX));

      // Cold-rebuild shelf -> river STILL persists ahead of BBB!
      final coldHub2 = ComicHubController(initialComics: const []);
      addTearDown(coldHub2.dispose);
      await restoreComicLibrary(coldHub2, LocalComicStore(), repo);
      final coldRiverTs2 = coldHub2.shelfComics
          .firstWhere((c) => c.mediaId == 'river')
          .lastReadAtMs;
      expect(coldRiverTs2, riverTsAfterReread);
      expect(coldRiverTs2, greaterThan(coldEntries1.first.updatedAtMs));
    });
  });
}
