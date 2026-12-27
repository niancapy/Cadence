import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/storage/video_preferences_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/comic/widgets/comic_cover_art.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/recent_activity_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../fixtures/demo_comic_fixtures.dart';
import '../test_helpers.dart';

const _repoR15 = 'https://r15-review.cadence.test/index.v2.json';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _favVideosKey = 'flutter.cadence_favorite_videos_v1';

class _R15PrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R15PrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
    holdBeforeWriteHit = hit;
  }

  void armHoldGetAllSnapshot(Completer<void> gate, {Completer<void>? hit}) {
    holdNextGetAll = true;
    holdGetAllGate = gate;
    holdGetAllHit = hit;
  }

  void armRejectNext(String key) {
    rejectNextKey = key;
  }

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = Map<String, Object>.from(await super.getAll());
    if (holdNextGetAll) {
      final gate = holdGetAllGate;
      final hit = holdGetAllHit;
      holdNextGetAll = false;
      holdGetAllGate = null;
      holdGetAllHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }
    return snapshot;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writeCounts[key] = (writeCounts[key] ?? 0) + 1;
    if (holdBeforeWriteKey == key) {
      final gate = holdBeforeWriteGate;
      final hit = holdBeforeWriteHit;
      holdBeforeWriteKey = null;
      holdBeforeWriteGate = null;
      holdBeforeWriteHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }
    if (rejectNextKey == key) {
      rejectNextKey = null;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void _installPrefs(_R15PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

SharedMediaDescriptor _desc({
  String pluginId = 'film',
  String mediaId = 'mx',
  String epId = 'x',
  String title = 'ReviewFilm',
  String epTitle = 'EpX',
  int startPositionMs = 0,
}) =>
    SharedMediaDescriptor(
      pluginId: pluginId,
      repoUrl: _repoR15,
      mediaId: mediaId,
      lineIndex: 0,
      epId: epId,
      title: title,
      episodeTitle: epTitle,
      startPositionMs: startPositionMs,
    );

List<Map<String, dynamic>> _backendRecentList(Map<String, Object> backend) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return const [];
  return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
}

int? _backendRecentPos(Map<String, Object> backend, String epId) {
  for (final item in _backendRecentList(backend)) {
    final media = item['media'] as Map<String, dynamic>?;
    if (media?['ep_id'] == epId) {
      return (media?['start_position_ms'] as num?)?.toInt();
    }
  }
  return null;
}

String? _backendActivitySig(
  Map<String, Object> backend,
  SharedMediaDescriptor d,
) {
  final raw = backend[_recentActivityKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  final rec = decoded[RecentActivityStore.videoKey(d)] as Map<String, dynamic>?;
  return rec?['sig'] as String?;
}

int? _backendActivityTs(Map<String, Object> backend, String key) {
  final raw = backend[_recentActivityKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  final rec = decoded[key] as Map<String, dynamic>?;
  return (rec?['ts'] as num?)?.toInt();
}

Future<void> _startLateReload(
  _R15PrefsStore store,
  String mode,
  Completer<void> getAllGate,
  Completer<void> getAllHit,
) {
  store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
  if (mode == 'directReload') {
    return SharedPreferences.getInstance().then((p) => p.reload());
  } else {
    store.armRejectNext(_videoPrefsKey);
    return const VideoPreferencesStore()
        .save(const VideoPreferences(defaultSpeed: 1.5))
        .then<void>(
          (_) => fail('Expected StateError on rejected VideoPreferencesStore'),
          onError: (Object err) {
            expect(err, isA<StateError>());
          },
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R15 P0-1: Late-returning reload snapshot captured BEFORE saveWithAdult cannot overwrite newer confirmed last_media/list progress',
      () {
    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      test(
        'same-episode x@5000 -> x@30000(adult): snapshot captured BEFORE saveWithAdult(30000) & returned AFTER write completes keeps x@30000 ($mode)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final w40 = _desc(
            pluginId: 'other',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R15PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          // Seed x@5000 in both list and single key.
          await ctrl.recordWatch(x5);
          await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

          // Hold x@30000 before backend list write (single key is STILL 5000!).
          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(x30, isAdult: true);
          await hitX.future;

          // Start reload and snapshot getAll() BEFORE saveWithAdult(x@30000)!
          final gateGetAll = Completer<void>();
          final hitGetAll = Completer<void>();
          final futReload = _startLateReload(store, mode, gateGetAll, hitGetAll);
          await hitGetAll.future;

          // Now save latest single key and release x's list write.
          await LocalHistoryStore.saveWithAdult(x30, isAdult: true);
          gateX.complete();
          await futX;

          final midBackend = await store.getAll();
          expect(_backendRecentPos(midBackend, 'x'), 30000);

          // Release the stale getAll() snapshot (containing last_media=x@5000!).
          gateGetAll.complete();
          await futReload;

          // First loadEntries must reconcile against real backend and stay at 30000!
          final loaded = await ctrl.loadEntries();
          expect(loaded.first.descriptor.startPositionMs, 30000);
          expect(loaded.first.isAdult, isTrue);

          final postLoadBackend = await store.getAll();
          expect(_backendRecentPos(postLoadBackend, 'x'), 30000);
          expect(_backendActivitySig(postLoadBackend, x30), '0|x|30000');

          // Subsequent independent w@40000 -> cold read [w@40000, x@30000].
          await ctrl.recordWatch(w40);
          await LocalHistoryStore.saveWithAdult(w40, isAdult: false);

          final finalSnapshot = await store.getAll();
          final coldStore = _R15PrefsStore(Map<String, Object>.from(finalSnapshot));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 30000)],
          );
        },
      );

      test(
        'cross-title base@5000 + x@30000: snapshot captured BEFORE saveWithAdult(x@30000) keeps x@30000 ahead of base@5000 ($mode)',
        () async {
          final base5 = _desc(
            pluginId: 'other0',
            mediaId: 'mbase',
            epId: 'base',
            title: 'BaseShow',
            epTitle: 'EpBase',
            startPositionMs: 5000,
          );
          final x30 = _desc(epId: 'x', startPositionMs: 30000);

          final store = _R15PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(base5);
          await LocalHistoryStore.saveWithAdult(base5, isAdult: false);

          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(x30, isAdult: true);
          await hitX.future;

          final gateGetAll = Completer<void>();
          final hitGetAll = Completer<void>();
          final futReload = _startLateReload(store, mode, gateGetAll, hitGetAll);
          await hitGetAll.future;

          await LocalHistoryStore.saveWithAdult(x30, isAdult: true);
          gateX.complete();
          await futX;

          gateGetAll.complete();
          await futReload;

          final loaded = await ctrl.loadEntries();
          expect(
            loaded.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('x', 30000), ('base', 5000)],
          );
          final backend = await store.getAll();
          expect(
            _backendRecentList(backend)
                .map((e) => (e['media'] as Map)['ep_id'])
                .toList(),
            ['x', 'base'],
          );
        },
      );
    }

    test(
      'control: genuine user backward seek x@30000 -> x@3000 still persists and loads 3000',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final x3 = _desc(epId: 'x', startPositionMs: 3000);
        final store = _R15PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(x30);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

        await ctrl.recordWatch(x3);
        await LocalHistoryStore.saveWithAdult(x3, isAdult: false);

        final loaded = await ctrl.loadEntries();
        expect(loaded.first.descriptor.startPositionMs, 3000);
      },
    );
  });

  group(
      'R15 P0-2: Explicit clear, per-key remove, and persistEntries([]) never resurrect deleted adult history',
      () {
    test(
      'prefs.clear() after recordWatch(x@30000, adult) leaves loadEntries & backend empty with 0 resurrection writes',
      () async {
        final store = _R15PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 30000),
          isAdult: true,
        );
        expect(store.writeCounts[_recentListKey], 1);
        expect(store.writeCounts[_recentActivityKey], 1);

        final prefs = await SharedPreferences.getInstance();
        expect(await prefs.clear(), isTrue);

        final loaded = await ctrl.loadEntries();
        expect(loaded, isEmpty);
        expect(store.writeCounts[_recentListKey], 1);
        expect(store.writeCounts[_recentActivityKey], 1);

        final backend = await store.getAll();
        expect(backend.containsKey(_recentListKey), isFalse);
        expect(backend.containsKey(_recentActivityKey), isFalse);

        final coldStore = _R15PrefsStore(Map<String, Object>.from(backend));
        _installPrefs(coldStore);
        expect(await ctrl.loadEntries(), isEmpty);
      },
    );

    test(
      'per-key prefs.remove(listKey) & prefs.remove(activityKey) leaves loadEntries & backend empty with 0 resurrection writes',
      () async {
        final store = _R15PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 30000),
          isAdult: true,
        );
        expect(store.writeCounts[_recentListKey], 1);
        expect(store.writeCounts[_recentActivityKey], 1);

        final prefs = await SharedPreferences.getInstance();
        expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
        expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);

        final loaded = await ctrl.loadEntries();
        expect(loaded, isEmpty);
        expect(store.writeCounts[_recentListKey], 1);
        expect(store.writeCounts[_recentActivityKey], 1);

        final backend = await store.getAll();
        expect(backend.containsKey(_recentListKey), isFalse);
        expect(backend.containsKey(_recentActivityKey), isFalse);

        final coldStore = _R15PrefsStore(Map<String, Object>.from(backend));
        _installPrefs(coldStore);
        expect(await ctrl.loadEntries(), isEmpty);
      },
    );

    test(
      'late-returning reload snapshot containing [x] after persistEntries([]) never resurrects x (writeCount stays 2, cold read [])',
      () async {
        final store = _R15PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 30000),
          isAdult: true,
        );
        expect(store.writeCounts[_recentListKey], 1);

        // Hold a reload snapshot containing [x].
        final gateGetAll = Completer<void>();
        final hitGetAll = Completer<void>();
        final futReload = _startLateReload(
          store,
          'directReload',
          gateGetAll,
          hitGetAll,
        );
        await hitGetAll.future;

        // Explicitly clear list via persistEntries([]).
        await ctrl.persistEntries(const []);
        expect(store.writeCounts[_recentListKey], 2);
        expect(_backendRecentList(await store.getAll()), isEmpty);

        // Release stale reload snapshot containing [x].
        gateGetAll.complete();
        await futReload;

        final loaded = await ctrl.loadEntries();
        expect(loaded, isEmpty);
        expect(store.writeCounts[_recentListKey], 2);

        final backend = await store.getAll();
        expect(_backendRecentList(backend), isEmpty);

        final coldStore = _R15PrefsStore(Map<String, Object>.from(backend));
        _installPrefs(coldStore);
        expect(await ctrl.loadEntries(), isEmpty);
      },
    );

    test(
      'control: swapping platform backend with resetStatic() produces 0 extra writes on new empty or populated backend',
      () async {
        final oldStore = _R15PrefsStore({});
        _installPrefs(oldStore);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 30000));

        final newEmpty = _R15PrefsStore({});
        _installPrefs(newEmpty);
        expect(await ctrl.loadEntries(), isEmpty);
        expect(newEmpty.writeCounts[_recentListKey] ?? 0, 0);
        expect(newEmpty.writeCounts[_recentActivityKey] ?? 0, 0);
      },
    );
  });

  group(
      'R15 P1-1: ComicHubController shares unified monotonic clock without minTimestampMs feedback; HomeHub All & Favorites sort video ahead of older comic',
      () {
    Future<void> runCrossMediaHomeSortTest(
      WidgetTester tester, {
      required bool batch100And12Saves,
      required bool preSeedSkew60s,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const bbbItem = LocalCatalogItem(
        descriptor: SharedMediaDescriptor(
          pluginId: 'mock_vod_demo',
          repoUrl: '',
          mediaId: 'bbb_demo',
          lineIndex: 0,
          epId: 'bbb_1',
          title: 'Big Buck Bunny',
          episodeTitle: '第 1 集',
          startPositionMs: 0,
        ),
        sourceLabel: '演示影视源',
        subtitle: '测试视频',
        year: '2026',
        status: '完结',
        tags: ['动画'],
        duration: Duration(minutes: 10),
        updatedAtMs: 1766000000000,
        lines: [
          PlayLine(
            name: '默认线路',
            episodes: [EpisodeItem(epId: 'bbb_1', title: '第 1 集')],
          ),
        ],
      );
      final riverFixture = demoComics.firstWhere(
        (c) => c.mediaId == 'river',
      );

      final initialData = <String, Object>{
        _favVideosKey: <String>['bbb_demo'],
      };
      if (preSeedSkew60s) {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 60000;
        initialData[_recentActivityKey] = jsonEncode({
          'v:other|$_repoR15|skew': {
            'ts': futureTs,
            'sig': '0|s|1000',
          },
        });
      }
      final store = _R15PrefsStore(initialData);
      _installPrefs(store);

      const act = RecentActivityStore();
      final comicHub = ComicHubController();
      final player = FakePlayer();
      final local = LocalPlayerController(
        player: player,
        resolveStream: (_) async => const PlayStreamSource(
          url: 'https://r15.test/bbb.mp4',
          format: 'mp4',
        ),
      );
      final session = SyncSessionController(localPlayer: local);
      addTearDown(() async {
        session.dispose();
        local.dispose();
        comicHub.dispose();
        await player.dispose();
      });

      late int comicPersistedTs;
      late int videoPersistedTs;

      await tester.runAsync(() async {
        final comicStore = LocalComicStore();
        final ComicBookKey riverBook = (
          pluginId: riverFixture.pluginId,
          repoUrl: riverFixture.repoUrl,
          mediaId: riverFixture.mediaId,
        );
        final riverMedia = ComicMedia(
          book: riverBook,
          position: ComicPosition('river:1', 0),
          title: riverFixture.title,
          chapterTitle: riverFixture.chapters.first.title,
        );
        await comicStore.cacheBook(riverMedia, {
          for (final ch in riverFixture.chapters) ch.chapterId: ch.title,
        });
        await comicStore.setFavorite(riverMedia, true);
        await comicStore.saveProgress(riverMedia);
        await comicStore.load();

        if (batch100And12Saves || preSeedSkew60s) {
          final batch = [
            (
              key: RecentActivityStore.comicKey(riverBook),
              signature: RecentActivityStore.comicSignature(
                chapterId: 'river:1',
                pageIndex: 0,
                viewportRatio: 0,
                readCount: 0,
              ),
            ),
            for (var i = 0; i < 99; i++)
              (key: 'c:comic|$_repoR15|b$i', signature: 'ch1|$i|0.0000|1'),
          ];
          final tsMap = await act.syncBatchOrdered(batch);
          final loadedComics = [
            for (final entry in comicStore.favorites)
              comicFromMedia(
                entry.media,
                entry,
                lastReadAtMs:
                    tsMap[RecentActivityStore.comicKey(entry.media.book)] ?? 0,
              ),
          ];
          comicHub.replaceComics(loadedComics);
        } else {
          final loadedComics = [
            for (final entry in comicStore.favorites)
              comicFromMedia(entry.media, entry),
          ];
          comicHub.replaceComics(loadedComics);
        }

        final saves = batch100And12Saves ? 12 : 1;
        for (var page = 1; page <= saves; page++) {
          final cur = comicHub.findByMediaId('river')!;
          comicHub.applySavedProgress(
            cur.copyWith(
              lastChapterId: 'river:1',
              lastPageIndex: page,
              lastViewportRatio: 0.0,
              readChapterIds: const {'river:1'},
            ),
            20,
            touchActivity: true,
          );
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        // Wait for async _syncPersistedRecency to settle.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (batch100And12Saves) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }

        const histCtrl = SoloHistoryController(historyStore: LocalHistoryStore());
        final vidDesc = bbbItem.descriptor.copyWith(startPositionMs: 1000);
        final vidList = await histCtrl.recordWatch(vidDesc);
        await LocalHistoryStore.saveWithAdult(vidDesc, isAdult: false);

        final backend = await store.getAll();
        comicPersistedTs = _backendActivityTs(
          backend,
          RecentActivityStore.comicKey(riverBook),
        )!;
        videoPersistedTs = _backendActivityTs(
          backend,
          RecentActivityStore.videoKey(vidDesc),
        )!;
        expect(vidList.first.updatedAtMs, videoPersistedTs);
      });

      final displayedComicTs = comicHub.findByMediaId('river')!.lastReadAtMs;
      expect(videoPersistedTs, greaterThan(comicPersistedTs));
      expect(videoPersistedTs, greaterThan(displayedComicTs));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: HomeHubPage(
            localPlayer: local,
            syncSession: session,
            deviceId: 'dev_r15_p1_1',
            comicHub: comicHub,
            localCatalog: [bbbItem],
            videoSurfaceBuilder: (_) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify "全部" wall: video bbb_demo card appears BEFORE comic river card!
      final allVideoFinder =
          find.byKey(const ValueKey('home_catalog_card_bbb_demo'));
      final allComicFinder = find.byWidgetPredicate(
        (w) => w is ComicCoverCard && w.comic.mediaId == 'river',
      );
      expect(allVideoFinder, findsOneWidget);
      expect(allComicFinder, findsOneWidget);
      final allVideoPos = tester.getTopLeft(allVideoFinder);
      final allComicPos = tester.getTopLeft(allComicFinder);
      expect(
        allVideoPos.dy < allComicPos.dy ||
            (allVideoPos.dy == allComicPos.dy &&
                allVideoPos.dx < allComicPos.dx),
        isTrue,
        reason: 'All tab: video=$allVideoPos must precede comic=$allComicPos',
      );

      // Switch to "收藏" tab and verify Favorites wall: video BEFORE comic!
      await tester.tap(
        find.byKey(const ValueKey('home_discovery_favorites_segment')),
      );
      await tester.pumpAndSettle();

      final favVideoFinder =
          find.byKey(const ValueKey('home_fav_video_bbb_demo'));
      final favComicFinder = find.byWidgetPredicate(
        (w) => w is ComicCoverCard && w.comic.mediaId == 'river',
      );
      expect(favVideoFinder, findsOneWidget);
      expect(favComicFinder, findsOneWidget);
      final favVideoPos = tester.getTopLeft(favVideoFinder);
      final favComicPos = tester.getTopLeft(favComicFinder);
      expect(
        favVideoPos.dy < favComicPos.dy ||
            (favVideoPos.dy == favComicPos.dy &&
                favVideoPos.dx < favComicPos.dx),
        isTrue,
        reason:
            'Favorites tab: video=$favVideoPos must precede comic=$favComicPos',
      );
    }

    testWidgets(
      '100-comic batch restore + 12 applySavedProgress page saves + 500ms delay -> video ranks ahead of comic in both All and Favorites',
      (tester) => runCrossMediaHomeSortTest(
        tester,
        batch100And12Saves: true,
        preSeedSkew60s: false,
      ),
    );

    testWidgets(
      'pre-seeded +60s skewed activity + 1 applySavedProgress page save -> subsequent video ranks ahead of comic in both All and Favorites',
      (tester) => runCrossMediaHomeSortTest(
        tester,
        batch100And12Saves: false,
        preSeedSkew60s: true,
      ),
    );

    testWidgets(
      'control: normal single applySavedProgress save -> subsequent video ranks ahead of comic in both All and Favorites',
      (tester) => runCrossMediaHomeSortTest(
        tester,
        batch100And12Saves: false,
        preSeedSkew60s: false,
      ),
    );
  });
}
