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
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

class _R2RecordingSpaceApiClient extends SpaceApiClient {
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
      token: 'tok_r2',
      inviteCode: '619420',
      controlMode: controlMode ?? 'CO_CONTROL',
    );
  }
}

class _TrackedSurface extends StatefulWidget {
  final VoidCallback onInit;

  const _TrackedSurface({required this.onInit});

  @override
  State<_TrackedSurface> createState() => _TrackedSurfaceState();
}

class _TrackedSurfaceState extends State<_TrackedSurface> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Round 2 independent review P1 regressions (all 5 groups)', () {
    Future<void> verifyDelayedCoWatch({
      required WidgetTester tester,
      required bool withStaleBbb,
      required SessionMode targetMode,
      String? partyControlMode,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;

      final player = FakePlayer(
        playing: false,
        duration: const Duration(minutes: 12),
      );
      Completer<PlayStreamSource>? sintelGate;
      final localPlayer = LocalPlayerController(
        player: player,
        resolveStream: (desc) async {
          if (desc.mediaId == 'sintel_demo' && sintelGate != null) {
            return sintelGate.future;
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
      final api = _R2RecordingSpaceApiClient();
      try {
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
              initialServerUrl: 'https://relay.test/cadence',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        if (withStaleBbb) {
          await tester.tap(
            find.byKey(const ValueKey('home_catalog_card_bbb_demo')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('video_episode_row_bbb_hls_720p')),
          );
          await tester.pumpAndSettle();
          expect(localPlayer.currentMedia?.mediaId, 'bbb_demo');
          expect(localPlayer.currentMedia?.epId, 'bbb_hls_720p');

          await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
          await tester.pumpAndSettle();
        }

        // Delay Sintel stream resolution before tapping「一起看」
        sintelGate = Completer<PlayStreamSource>();
        await tester.tap(
          find.byKey(const ValueKey('home_catalog_card_sintel_demo')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_invite_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(WatchPage), findsOneWidget);
        expect(
          find.byKey(const ValueKey('watch_hot_promote_panel')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('hot_promote_media_loading')),
          findsOneWidget,
        );

        // Create buttons MUST be disabled while Sintel is resolving
        final duoBtnFinder = find.descendant(
          of: find.byKey(const ValueKey('hot_promote_duo_option')),
          matching: find.byType(FilledButton),
        );
        final partyBtnFinder = find.descendant(
          of: find.byKey(const ValueKey('hot_promote_party_option')),
          matching: find.byType(FilledButton),
        );
        expect(tester.widget<FilledButton>(duoBtnFinder).onPressed, isNull);
        expect(tester.widget<FilledButton>(partyBtnFinder).onPressed, isNull);

        // Even tapping disabled button does not create room or emit stale BBB
        await tester.tap(
          targetMode == SessionMode.duoPrivate ? duoBtnFinder : partyBtnFinder,
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(api.createCalls, isEmpty);
        expect(socket, isNull);

        // Release Sintel stream resolution -> buttons unlock
        sintelGate.complete(
          const PlayStreamSource(
            url: 'https://stream.test/sintel_demo/main.m3u8',
            format: 'hls',
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('hot_promote_media_loading')),
          findsNothing,
        );
        expect(localPlayer.currentMedia?.mediaId, 'sintel_demo');
        expect(localPlayer.currentMedia?.epId, 'sintel_ep01');
        expect(localPlayer.currentMedia?.lineIndex, 0);

        if (targetMode == SessionMode.partyRoom && partyControlMode != null) {
          await tester.tap(
            find.byKey(
              ValueKey(
                partyControlMode == 'HOST_ONLY'
                    ? 'hot_promote_mode_host_only'
                    : 'hot_promote_mode_co_control',
              ),
            ),
          );
          await tester.pump();
        }

        await tester.tap(
          targetMode == SessionMode.duoPrivate ? duoBtnFinder : partyBtnFinder,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(api.createCalls.length, 1);
        expect(api.createCalls.single.mode, targetMode);
        if (targetMode == SessionMode.partyRoom) {
          expect(api.createCalls.single.controlMode, partyControlMode);
        }
        expect(socket, isNotNull);

        // Deliver initial empty ROOM_SNAPSHOT -> first LOAD_MEDIA MUST be sintel_demo!
        socket!.receive('ROOM_SNAPSHOT', {
          'space_kind': targetMode.toSpaceKindString(),
          'space_name': '同看房间',
          'host_device_id': 'dev_host',
          'timekeeper_id': 'dev_host',
          'control_mode': partyControlMode ?? 'CO_CONTROL',
          'is_locked': false,
          'members': [
            {
              'device_id': 'dev_host',
              'nickname': '念念',
              'role': 'HOST',
              'state': 'ONLINE',
              'is_online': true,
            },
          ],
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final loadMediaPackets =
            socket!.sent.where((pkt) => pkt.$1 == 'LOAD_MEDIA').toList();
        expect(
          loadMediaPackets,
          isNotEmpty,
          reason:
              'withStaleBbb=$withStaleBbb mode=$targetMode control=$partyControlMode',
        );
        final payload = loadMediaPackets.first.$2;
        expect(payload['media_id'], 'sintel_demo');
        expect(payload['ep_id'], 'sintel_ep01');
        expect(payload['line_index'], 0);
        expect(payload['plugin_id'], 'mock_vod_demo');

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
        'R2 P1-1a: stale Solo BBB + delayed Sintel co-watch blocks submit until ready and emits LOAD_MEDIA(sintel_demo) across Duo, Party HOST_ONLY, Party CO_CONTROL',
        (tester) async {
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: true,
        targetMode: SessionMode.duoPrivate,
      );
      SharedPreferences.setMockInitialValues({});
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: true,
        targetMode: SessionMode.partyRoom,
        partyControlMode: 'HOST_ONLY',
      );
      SharedPreferences.setMockInitialValues({});
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: true,
        targetMode: SessionMode.partyRoom,
        partyControlMode: 'CO_CONTROL',
      );
    });

    testWidgets(
        'R2 P1-1b: fresh (no prior media) + delayed Sintel co-watch blocks submit until ready and emits LOAD_MEDIA(sintel_demo) across Duo, Party HOST_ONLY, Party CO_CONTROL',
        (tester) async {
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: false,
        targetMode: SessionMode.duoPrivate,
      );
      SharedPreferences.setMockInitialValues({});
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: false,
        targetMode: SessionMode.partyRoom,
        partyControlMode: 'HOST_ONLY',
      );
      SharedPreferences.setMockInitialValues({});
      await verifyDelayedCoWatch(
        tester: tester,
        withStaleBbb: false,
        targetMode: SessionMode.partyRoom,
        partyControlMode: 'CO_CONTROL',
      );
    });

    testWidgets(
        'R2 P1-1c: failed Sintel stream resolve disables promote, shows in-panel retry, and after retry emits LOAD_MEDIA(sintel_demo)',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final player = FakePlayer(
        playing: false,
        duration: const Duration(minutes: 12),
      );
      var sintelAttempts = 0;
      final localPlayer = LocalPlayerController(
        player: player,
        resolveStream: (desc) async {
          if (desc.mediaId == 'sintel_demo') {
            sintelAttempts++;
            if (sintelAttempts == 1) {
              throw StateError('模拟线路临时解析超时');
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
      final api = _R2RecordingSpaceApiClient();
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
            initialServerUrl: 'https://relay.test/cadence',
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('home_catalog_card_sintel_demo')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('video_detail_invite_btn')));
      await tester.pumpAndSettle();

      // First resolve failed -> error card + retry button visible, promote disabled
      expect(
        find.byKey(const ValueKey('hot_promote_media_error')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('hot_promote_media_retry_btn')),
        findsOneWidget,
      );
      final duoBtn = find.descendant(
        of: find.byKey(const ValueKey('hot_promote_duo_option')),
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(duoBtn).onPressed, isNull);

      // Tap retry -> succeeds -> Duo create emits LOAD_MEDIA(sintel_demo)
      await tester.tap(
        find.byKey(const ValueKey('hot_promote_media_retry_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hot_promote_media_error')), findsNothing);
      expect(tester.widget<FilledButton>(duoBtn).onPressed, isNotNull);

      await tester.tap(duoBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      socket!.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'space_name': '二人影院',
        'host_device_id': 'dev_host',
        'timekeeper_id': 'dev_host',
        'is_locked': false,
        'members': [
          {
            'device_id': 'dev_host',
            'nickname': '念念',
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
    });

    testWidgets(
        'R2 P1-2: cold-entering Duo or Party comic room after Solo BBB playback NEVER flashes stale WatchPage/Video during 200ms ROOM_SNAPSHOT delay',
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

      for (final mode in const [SessionMode.duoPrivate, SessionMode.partyRoom]) {
        SharedPreferences.setMockInitialValues({});
        final player = FakePlayer(playing: false);
        final localPlayer = createTestLocalPlayer(player: player);
        final reader = LocalComicController(
          store: LocalComicStore(),
          loadPages: (_) async => [
            ComicPageSource(
              index: 0,
              url: 'https://example.test/p0',
              width: 200,
              height: 400,
            ),
          ],
          loadImage: (_) async => image.clone(),
        );
        TestSocket? socket;
        const credStore = SpaceCredentialsStore();
        final session = SyncSessionController(
          localPlayer: localPlayer,
          localComic: reader,
          credentialsStore: credStore,
          createClient: (_) => socket = TestSocket(),
        );

        const base = 'https://relay.test';
        final creds = SpaceCredentials(
          serverBaseUrl: base,
          spaceId: 'room',
          spaceName: mode == SessionMode.duoPrivate ? '双人漫房' : '多人漫房',
          mode: mode,
          deviceId: 'me',
          nickname: '我',
          token: 'tok_cold',
          inviteCode: '123456',
        );
        final media = ComicMedia(
          book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
          position: ComicPosition('river:1', 0),
          title: '沿河',
        );
        await reader.store.cacheBook(media, {'river:1': '第一话'});
        await credStore.save(creds, lastComic: media);

        var surfaceInits = 0;
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localCatalog: demoCatalog,
                pluginHub: await demoVideoHub(),
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'me',
                initialServerUrl: base,
                videoSurfaceBuilder: (_) =>
                    _TrackedSurface(onInit: () => surfaceInits++),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Play BBB episode 2 in Solo, then exit back to Discover
          await tester.tap(
            find.byKey(const ValueKey('home_catalog_card_bbb_demo')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('video_episode_row_bbb_hls_720p')),
          );
          await tester.pumpAndSettle();
          expect(localPlayer.currentMedia?.mediaId, 'bbb_demo');
          expect(surfaceInits, 1);

          await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
          await tester.pumpAndSettle();

          // Cold-enter Duo or Party comic room with 200ms delayed comic snapshot
          await tester.tap(find.text('房间'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('room_card_enter_room')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          // MUST show neutral loading page; ZERO stale WatchPage / Video surface flash!
          expect(find.byType(WatchPage), findsNothing, reason: 'mode=$mode');
          expect(surfaceInits, 1, reason: 'No stale Video mount @ $mode');
          expect(find.byType(CircularProgressIndicator), findsOneWidget);

          // Deliver comic ROOM_SNAPSHOT -> transitions directly to ComicReaderPage
          socket!.receive('ROOM_SNAPSHOT', {
            'comic': true,
            'space_kind': mode.toSpaceKindString(),
            'media': media.toJson(),
            'members': [
              {
                'device_id': 'other',
                'nickname': '乙',
                'is_online': true,
                'state': 'ONLINE',
              },
            ],
            'comic_state': {
              'media_seq': 1,
              'mode': 'VIEWPORT_FOLLOW',
              'leader_id': 'other',
              'anchor': {
                'chapter_id': 'river:1',
                'page_index': 0,
                'viewport_ratio': 0,
              },
              'members': const [],
            },
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(ComicReaderPage), findsOneWidget);
          expect(find.byType(WatchPage), findsNothing);
          expect(surfaceInits, 1);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          session.dispose();
          reader.dispose();
          localPlayer.dispose();
          await player.dispose();
        }
      }
    });

    testWidgets(
        'R2 P1-3: Favorites filter term never leaks to Sources tab external search, and switching to Favorites cancels in-flight comic search',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final videoSearches = <String>[];
      final pluginHub = PluginHubController(
        onSearchPlugin: (plugin, query) async {
          if (plugin.id == 'ext_source') {
            videoSearches.add(query);
          }
          return const [];
        },
      );
      await installDemoVideo(pluginHub);
      await pluginHub.importLocalPlugin(
        id: 'ext_source',
        name: '外部测试影视源',
        code:
            'const manifest = { id: "ext_source", name: "外部测试影视源", version: "1.0.0" }; function search(){return [];} function getDetail(){return {};} function getPlayUrl(){return {};}',
      );

      final delayedComicCompleter = Completer<List<ComicShelfEntry>>();
      final comicHub = ComicHubController(
        onSearchComics: (query) {
          if (query == 'delayed') {
            return delayedComicCompleter.future;
          }
          return Future.value(const []);
        },
      );
      final player = FakePlayer();
      final localPlayer = createTestLocalPlayer(player: player);
      final session = TestSyncSessionController(localPlayer: localPlayer);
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
            deviceId: 'dev_p1_3',
            pluginHub: pluginHub,
            comicHub: comicHub,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. In「全部」, type "delayed" -> comic search is in-flight
      await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'delayed',
      );
      await tester.pump();
      expect(comicHub.isSearching, isTrue);

      // Switch to「收藏」-> MUST cancel in-flight comic search immediately
      await tester.tap(
        find.byKey(const ValueKey('home_discovery_favorites_segment')),
      );
      await tester.pump();
      expect(comicHub.isSearching, isFalse);

      // Late delayed comic result arrives -> MUST NOT write back to controller
      delayedComicCompleter.complete(const [
        ComicShelfEntry(
          pluginId: 'ext_comic',
          repoUrl: 'local://custom',
          mediaId: 'late-hit',
          title: 'Late Hit Comic',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(
        comicHub.resultsForQuery('delayed').any((c) => c.mediaId == 'late-hit'),
        isFalse,
      );

      // 2. Clear previous external search log, type private_filter in「收藏」
      videoSearches.clear();
      await tester.enterText(
        find.byKey(const ValueKey('home_search_input')),
        'private_filter',
      );
      await tester.pumpAndSettle();
      expect(videoSearches, isEmpty);

      // Switch directly to「扩展」tab -> private_filter MUST NOT leak to ext_source
      await tester.tap(find.text('扩展'));
      await tester.pumpAndSettle();
      expect(videoSearches, isEmpty);
    });

    testWidgets(
        'R2 P1-4: persisted real activity timestamps preserve cross-media Recent sort across cold restart, catalog reload, and bidirectional interleaved watch/read',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final bbb = demoCatalog.first.descriptor;
      const historyStore = LocalHistoryStore();
      const historyCtrl = SoloHistoryController(historyStore: historyStore);
      final repo = PluginRepositoryService(storage: MemoryStorage());
      final riverMedia = ComicMedia(
        book: (
          pluginId: 'mock_comic_demo',
          repoUrl: 'local://custom',
          mediaId: 'river',
        ),
        position: ComicPosition('river:1', 0),
        title: '沿河',
      );

      // 1. Watch BBB first (and favorite it), then read & favorite river
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('cadence_favorite_videos_v1', [bbb.mediaId]);
      await historyStore.save(bbb);
      await historyCtrl.recordWatch(bbb);

      final comicStore1 = LocalComicStore();
      await comicStore1.cacheBook(riverMedia, {'river:1': '第一话'});
      await comicStore1.saveProgress(riverMedia);
      await comicStore1.setFavorite(riverMedia, true);

      // Cold-rebuild comic hub + HomeHubPage
      Future<({double bbbX, double riverX, double favBbbX, double favRiverX, int riverTs})>
          mountColdAndMeasure() async {
        final comicStore = LocalComicStore();
        final hub = ComicHubController(initialComics: const []);
        await restoreComicLibrary(hub, comicStore, repo);
        final riverTs = hub.shelfComics
            .firstWhere((c) => c.mediaId == 'river')
            .lastReadAtMs;

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final session = TestSyncSessionController(localPlayer: localPlayer);
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localCatalog: demoCatalog,
                pluginHub: await demoVideoHub(),
                localPlayer: localPlayer,
                syncSession: session,
                deviceId: 'dev_p1_4_cold',
                historyStore: historyStore,
                comicHub: hub,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final allBbbPos = tester.getTopLeft(
            find.byKey(const ValueKey('home_catalog_card_bbb_demo')),
          );
          final allRiverPos = tester.getTopLeft(
            find.byKey(const ValueKey('comic_shelf_card_river')),
          );

          await tester.tap(
            find.byKey(const ValueKey('home_discovery_favorites_segment')),
          );
          await tester.pumpAndSettle();
          final favBbbPos = tester.getTopLeft(
            find.byKey(const ValueKey('home_fav_video_bbb_demo')),
          );
          final favRiverPos = tester.getTopLeft(
            find.byKey(const ValueKey('comic_shelf_card_river')),
          );

          return (
            bbbX: allBbbPos.dx,
            riverX: allRiverPos.dx,
            favBbbX: favBbbPos.dx,
            favRiverX: favRiverPos.dx,
            riverTs: riverTs,
          );
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          hub.dispose();
          session.dispose();
          localPlayer.dispose();
          await player.dispose();
        }
      }

      // First cold boot: river (read after BBB) MUST sort BEFORE BBB in All & Favorites
      final boot1 = await mountColdAndMeasure();
      expect(boot1.riverTs, greaterThan(1000000000));
      expect(boot1.riverX, lessThan(boot1.bbbX));
      expect(boot1.favRiverX, lessThan(boot1.favBbbX));

      // Second reload (catalog / cold reload without new activity): order MUST hold
      final boot2 = await mountColdAndMeasure();
      expect(boot2.riverTs, boot1.riverTs);
      expect(boot2.riverX, lessThan(boot2.bbbX));
      expect(boot2.favRiverX, lessThan(boot2.favBbbX));

      // Interleave: watch BBB again -> cold rebuild -> BBB MUST now sort BEFORE river
      final bbbEp2 = SharedMediaDescriptor(
        pluginId: bbb.pluginId,
        repoUrl: bbb.repoUrl,
        mediaId: bbb.mediaId,
        lineIndex: bbb.lineIndex,
        epId: 'bbb_hls_720p',
        title: bbb.title,
        episodeTitle: '高清线路 · 第2集',
        startPositionMs: 42000,
      );
      await historyStore.save(bbbEp2);
      await historyCtrl.recordWatch(bbbEp2);

      final boot3 = await mountColdAndMeasure();
      expect(boot3.bbbX, lessThan(boot3.riverX));
      expect(boot3.favBbbX, lessThan(boot3.favRiverX));

      // Interleave again: read river to page 2 -> cold rebuild -> river back BEFORE BBB
      final comicStore2 = LocalComicStore();
      await comicStore2.saveProgress(
        riverMedia.at(ComicPosition('river:1', 2, 0.5)),
      );

      final boot4 = await mountColdAndMeasure();
      expect(boot4.riverTs, greaterThan(boot3.riverTs));
      expect(boot4.riverX, lessThan(boot4.bbbX));
      expect(boot4.favRiverX, lessThan(boot4.favBbbX));
    });

    testWidgets(
        'R2 P1-5: changing comic reading mode inside Duo and Party rooms immediately syncs back to Settings SegmentedButton',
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

      for (final mode in const [SessionMode.duoPrivate, SessionMode.partyRoom]) {
        SharedPreferences.setMockInitialValues({});
        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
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

        const base = 'https://relay.test';
        final creds = SpaceCredentials(
          serverBaseUrl: base,
          spaceId: 'room',
          spaceName: mode == SessionMode.duoPrivate ? '双人漫房' : '多人漫房',
          mode: mode,
          deviceId: 'me',
          nickname: '我',
          token: 'tok_r2_5',
          inviteCode: '123456',
        );
        final media = ComicMedia(
          book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
          position: ComicPosition('river:1', 0),
          title: '沿河',
        );
        await reader.store.cacheBook(media, {'river:1': '第一话'});
        await credStore.save(creds, lastComic: media);

        try {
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

          // Settings -> 漫画阅读设置 -> pick 单页 and turn off corner badge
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
          await tester.tap(
            find.byKey(const ValueKey('settings_corner_badge_switch')),
          );
          await tester.pumpAndSettle();
          expect(reader.settings.layout, ComicLayout.leftToRight);

          // Enter Duo or Party comic room
          await tester.tap(find.text('房间'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('room_card_enter_room')),
          );
          await tester.pump();
          socket.receive('ROOM_SNAPSHOT', {
            'comic': true,
            'space_kind': mode.toSpaceKindString(),
            'media': media.toJson(),
            'members': [
              {
                'device_id': 'other',
                'nickname': '乙',
                'is_online': true,
                'state': 'ONLINE',
              },
            ],
            'comic_state': {
              'media_seq': 1,
              'mode': 'VIEWPORT_FOLLOW',
              'leader_id': 'other',
              'anchor': {
                'chapter_id': 'river:1',
                'page_index': 0,
                'viewport_ratio': 0,
              },
              'members': const [],
            },
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(ComicReaderPage), findsOneWidget);

          // Cycle reading mode inside room: singlePage -> doublePage (ComicLayout.spread)
          await tester.tap(find.byKey(const ValueKey('comic_mode_cycle_btn')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
          expect(
            reader.settings.layout,
            ComicLayout.spread,
            reason: 'mode=$mode',
          );

          // Exit reader back to HomeHub -> open Settings -> MUST display doublePage!
          await tester.tap(find.byKey(const ValueKey('comic_reader_back_btn')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationRail),
              matching: find.text('设置'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('settings_cat_comic')));
          await tester.pumpAndSettle();

          final seg = tester.widget<SegmentedButton<ComicReadingMode>>(
            find.byKey(const ValueKey('settings_reading_mode_segmented')),
          );
          expect(
            seg.selected,
            {ComicReadingMode.doublePage},
            reason: 'Settings must reflect spread mode after $mode room exit',
          );
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          session.dispose();
          reader.dispose();
          localPlayer.dispose();
          await player.dispose();
        }
      }
    });
  });
}
