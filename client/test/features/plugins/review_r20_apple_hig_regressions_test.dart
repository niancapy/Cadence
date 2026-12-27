import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoR20 = 'https://r20-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomServerKey = 'flutter.cadence_sync_server_url_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';
const _roomEffectsKey = 'flutter.cadence_duo_intimate_effects_v1';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';

class _R20PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? holdBeforeWriteKey;
  int? holdBeforeWriteOnCount;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? holdAfterWriteKey;
  int? holdAfterWriteOnCount;
  Completer<void>? holdAfterWriteGate;
  Completer<void>? holdAfterWriteHit;

  String? rejectWriteKey;
  int? rejectWriteOnCount;

  final Map<String, int> writeCounts = {};

  _R20PrefsStore(super.data) : super.withData();

  void armHoldGetAllSnapshot(Completer<void> gate, {Completer<void>? hit}) {
    holdNextGetAll = true;
    holdGetAllGate = gate;
    holdGetAllHit = hit;
  }

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    holdBeforeWriteKey = key;
    holdBeforeWriteOnCount = onWriteCount;
    holdBeforeWriteGate = gate;
    holdBeforeWriteHit = hit;
  }

  void armHoldAfterWriteReceipt(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    holdAfterWriteKey = key;
    holdAfterWriteOnCount = onWriteCount;
    holdAfterWriteGate = gate;
    holdAfterWriteHit = hit;
  }

  void armRejectWrite(String key, {int? onWriteCount}) {
    rejectWriteKey = key;
    rejectWriteOnCount = onWriteCount;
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
    final count = (writeCounts[key] ?? 0) + 1;
    writeCounts[key] = count;

    if (holdBeforeWriteKey == key &&
        (holdBeforeWriteOnCount == null || holdBeforeWriteOnCount == count)) {
      final gate = holdBeforeWriteGate;
      final hit = holdBeforeWriteHit;
      holdBeforeWriteKey = null;
      holdBeforeWriteOnCount = null;
      holdBeforeWriteGate = null;
      holdBeforeWriteHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }

    if (rejectWriteKey == key &&
        (rejectWriteOnCount == null || rejectWriteOnCount == count)) {
      rejectWriteKey = null;
      rejectWriteOnCount = null;
      return false;
    }

    final ok = await super.setValue(valueType, key, value);

    if (holdAfterWriteKey == key &&
        (holdAfterWriteOnCount == null || holdAfterWriteOnCount == count)) {
      final gate = holdAfterWriteGate;
      final hit = holdAfterWriteHit;
      holdAfterWriteKey = null;
      holdAfterWriteOnCount = null;
      holdAfterWriteGate = null;
      holdAfterWriteHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }

    return ok;
  }
}

void _installPrefs(_R20PrefsStore store) {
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
      repoUrl: _repoR20,
      mediaId: mediaId,
      lineIndex: 0,
      epId: epId,
      title: title,
      episodeTitle: epTitle,
      startPositionMs: startPositionMs,
    );

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r20',
        repoUrl: _repoR20,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R20 P0-1: Rejected overlapping auxiliary write B never lingers in in-flight state or pollutes subsequent saves (5 scenarios)',
      () {
    test(
      'LocalComicStore: A(good) receipt held + B(bad) rejected + save(third) yields [third, good, base] on same instance and cold read',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final s0 = LocalComicStore();
        await s0.saveProgress(_comic('base', 'Base'));
        expect(store.writeCounts[_comicKey], 1);

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldAfterWriteReceipt(
          _comicKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = LocalComicStore().saveProgress(_comic('good', 'Good'));
        await aHit.future;

        final afterA = await store.getAll();
        final rawA = afterA[_comicKey] as String;
        expect(rawA, contains('"good"'));

        store.armRejectWrite(_comicKey, onWriteCount: 3);
        await expectLater(
          LocalComicStore().saveProgress(_comic('bad', 'Bad')),
          throwsStateError,
        );
        expect((await store.getAll())[_comicKey], rawA);

        final sCheck = LocalComicStore();
        await sCheck.load();
        expect(
          sCheck.history.map((e) => e.media.book.mediaId).toList(),
          ['good', 'base'],
        );

        final sThird = LocalComicStore();
        await sThird.saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final sameInst = LocalComicStore();
        await sameInst.load();
        expect(
          sameInst.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'good', 'base'],
        );

        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = LocalComicStore();
        await cold.load();
        expect(
          cold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'good', 'base'],
        );
      },
    );

    test(
      'RoomPreferencesStore: A(good) receipt held + B(bad) rejected + toggle effects keeps good on same instance and cold read',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const rStore = RoomPreferencesStore();

        await rStore.save(const RoomPreferences(nickname: 'init'));
        expect(store.writeCounts[_roomNicknameKey], 1);

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldAfterWriteReceipt(
          _roomNicknameKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = rStore.save(const RoomPreferences(nickname: 'good'));
        await aHit.future;
        expect((await store.getAll())[_roomNicknameKey], 'good');

        store.armRejectWrite(_roomNicknameKey, onWriteCount: 3);
        await expectLater(
          rStore.save(const RoomPreferences(nickname: 'bad')),
          throwsStateError,
        );
        expect((await store.getAll())[_roomNicknameKey], 'good');

        final cur = await rStore.load();
        expect(cur.nickname, 'good');

        await rStore.save(cur.copyWith(duoIntimateEffectsEnabled: false));

        aGate.complete();
        await futA;

        final same = await rStore.load();
        expect(same.nickname, 'good');
        expect(same.duoIntimateEffectsEnabled, isFalse);

        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await rStore.load();
        expect(cold.nickname, 'good');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesStore: A(1.25) receipt held + B(1.5) rejected + toggle rememberSoloProgress keeps 1.25 on same instance and cold read',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();

        await vStore.save(const VideoPreferences(defaultSpeed: 1.0));
        expect(store.writeCounts[_videoPrefsKey], 1);

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldAfterWriteReceipt(
          _videoPrefsKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = vStore.save(const VideoPreferences(defaultSpeed: 1.25));
        await aHit.future;
        final rawA = (await store.getAll())[_videoPrefsKey] as String;
        expect(rawA, contains('1.25'));

        store.armRejectWrite(_videoPrefsKey, onWriteCount: 3);
        await expectLater(
          vStore.save(const VideoPreferences(defaultSpeed: 1.5)),
          throwsStateError,
        );
        expect((await store.getAll())[_videoPrefsKey], rawA);

        final cur = await vStore.load();
        expect(cur.defaultSpeed, 1.25);

        await vStore.save(cur.copyWith(rememberSoloProgress: false));

        aGate.complete();
        await futA;

        final same = await vStore.load();
        expect(same.defaultSpeed, 1.25);
        expect(same.rememberSoloProgress, isFalse);

        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await vStore.load();
        expect(cold.defaultSpeed, 1.25);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );

    test(
      'RoomPreferencesStore: A(n1) held before write + B(n2) rejected never exposes n2 to load()',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const rStore = RoomPreferencesStore();

        await rStore.save(const RoomPreferences(nickname: 'n0'));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _roomNicknameKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = rStore.save(const RoomPreferences(nickname: 'n1'));
        await aHit.future;

        store.armRejectWrite(_roomNicknameKey, onWriteCount: 3);
        await expectLater(
          rStore.save(const RoomPreferences(nickname: 'n2')),
          throwsStateError,
        );

        expect((await rStore.load()).nickname, 'n1');

        aGate.complete();
        await futA;

        expect((await rStore.load()).nickname, 'n1');
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect((await rStore.load()).nickname, 'n1');
      },
    );

    test(
      'VideoPreferencesStore: A(1.25) held before write + B(1.5) rejected never exposes 1.5 to load()',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();

        await vStore.save(const VideoPreferences(defaultSpeed: 1.0));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _videoPrefsKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = vStore.save(const VideoPreferences(defaultSpeed: 1.25));
        await aHit.future;

        store.armRejectWrite(_videoPrefsKey, onWriteCount: 3);
        await expectLater(
          vStore.save(const VideoPreferences(defaultSpeed: 1.5)),
          throwsStateError,
        );

        expect((await vStore.load()).defaultSpeed, 1.25);

        aGate.complete();
        await futA;

        expect((await vStore.load()).defaultSpeed, 1.25);
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect((await vStore.load()).defaultSpeed, 1.25);
      },
    );
  });

  group(
      'R20 P1-1: RoomPreferencesStore.save uses effective baseline instead of stale rolled-back cache for A -> B -> A diffing (4 scenarios)',
      () {
    test(
      'nickname first -> second -> first persists first to platform while videoPrefs is in flight',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const rStore = RoomPreferencesStore();
        const vStore = VideoPreferencesStore();

        await ctrl.recordWatch(_desc(startPositionMs: 10000));
        await rStore.save(const RoomPreferences(nickname: 'first'));
        expect(store.writeCounts[_roomNicknameKey], 1);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await rStore.save(const RoomPreferences(nickname: 'second'));
        expect(store.writeCounts[_roomNicknameKey], 2);
        expect((await store.getAll())[_roomNicknameKey], 'second');

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        await vHit.future;

        getAllGate.complete();
        await futLoad;

        expect((await rStore.load()).nickname, 'second');

        await rStore.save(const RoomPreferences(nickname: 'first'));
        expect(store.writeCounts[_roomNicknameKey], 3);
        expect((await store.getAll())[_roomNicknameKey], 'first');

        vGate.complete();
        await futV;

        expect((await rStore.load()).nickname, 'first');
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect((await rStore.load()).nickname, 'first');
      },
    );

    test(
      'duoIntimateEffectsEnabled false -> true -> false persists false to platform while videoPrefs is in flight',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const rStore = RoomPreferencesStore();
        const vStore = VideoPreferencesStore();

        await ctrl.recordWatch(_desc(startPositionMs: 10000));
        await rStore.save(
          const RoomPreferences(duoIntimateEffectsEnabled: false),
        );
        expect(store.writeCounts[_roomEffectsKey], 1);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await rStore.save(
          const RoomPreferences(duoIntimateEffectsEnabled: true),
        );
        expect(store.writeCounts[_roomEffectsKey], 2);
        expect((await store.getAll())[_roomEffectsKey], isTrue);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        await vHit.future;

        getAllGate.complete();
        await futLoad;

        expect((await rStore.load()).duoIntimateEffectsEnabled, isTrue);

        await rStore.save(
          const RoomPreferences(duoIntimateEffectsEnabled: false),
        );
        expect(store.writeCounts[_roomEffectsKey], 3);
        expect((await store.getAll())[_roomEffectsKey], isFalse);

        vGate.complete();
        await futV;

        expect((await rStore.load()).duoIntimateEffectsEnabled, isFalse);
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect((await rStore.load()).duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'serverBaseUrl s1 -> s2 -> s1 persists s1 to platform while videoPrefs is in flight',
      () async {
        const s1 = 'https://s1.cadence.test';
        const s2 = 'https://s2.cadence.test';
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const rStore = RoomPreferencesStore();
        const vStore = VideoPreferencesStore();

        await ctrl.recordWatch(_desc(startPositionMs: 10000));
        await rStore.save(const RoomPreferences(serverBaseUrl: s1));
        expect(store.writeCounts[_roomServerKey], 1);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await rStore.save(const RoomPreferences(serverBaseUrl: s2));
        expect(store.writeCounts[_roomServerKey], 2);
        expect((await store.getAll())[_roomServerKey], s2);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        await vHit.future;

        getAllGate.complete();
        await futLoad;

        expect((await rStore.load()).serverBaseUrl, s2);

        await rStore.save(const RoomPreferences(serverBaseUrl: s1));
        expect(store.writeCounts[_roomServerKey], 3);
        expect((await store.getAll())[_roomServerKey], s1);

        vGate.complete();
        await futV;

        expect((await rStore.load()).serverBaseUrl, s1);
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect((await rStore.load()).serverBaseUrl, s1);
      },
    );

    test(
      'RoomPreferencesController.update + VideoPreferencesController.update: effects false -> true -> false stays false after reload and cold start',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        final roomCtrl = RoomPreferencesController();
        final videoCtrl = VideoPreferencesController();
        addTearDown(() {
          roomCtrl.dispose();
          videoCtrl.dispose();
        });

        await ctrl.recordWatch(_desc(startPositionMs: 10000));
        await roomCtrl.update(
          const RoomPreferences(duoIntimateEffectsEnabled: false),
        );

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await roomCtrl.update(
          const RoomPreferences(duoIntimateEffectsEnabled: true),
        );
        expect((await store.getAll())[_roomEffectsKey], isTrue);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = videoCtrl.update(
          const VideoPreferences(defaultSpeed: 1.5),
        );
        await vHit.future;

        getAllGate.complete();
        await futLoad;

        await roomCtrl.update(
          const RoomPreferences(duoIntimateEffectsEnabled: false),
        );
        expect(roomCtrl.value.duoIntimateEffectsEnabled, isFalse);
        expect((await store.getAll())[_roomEffectsKey], isFalse);

        vGate.complete();
        await futV;

        await roomCtrl.load();
        expect(roomCtrl.value.duoIntimateEffectsEnabled, isFalse);

        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        expect(
          (await const RoomPreferencesStore().load()).duoIntimateEffectsEnabled,
          isFalse,
        );
      },
    );
  });

  group(
      'R20 P1-2: isMarkedAdultInRecentHistory respects confirmed-empty clearHistory under in-flight videoPrefs while preserving R17 P0-2 pending-adult zeroing (1 scenario + 1 control)',
      () {
    test(
      'clearHistory -> videoPrefs(1.5, true) in-flight -> release stale loadEntries -> saveWithAdult(x@45000, false) -> openAndPlaySolo(x@0) resumes at 45000',
      () async {
        final x30 = _desc(startPositionMs: 30000);
        final x45 = _desc(startPositionMs: 45000);
        final x0 = _desc(startPositionMs: 0);

        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vStore = VideoPreferencesStore();

        await ctrl.recordWatch(x30, isAdult: true);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await SoloHistoryController.clearHistory();
        expect(await store.getAll(), isEmpty);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vStore.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: true),
        );
        await vHit.future;

        getAllGate.complete();
        expect(await futLoad, isEmpty);

        await LocalHistoryStore.saveWithAdult(x45, isAdult: false);
        final rec = await LocalHistoryStore.loadRecord();
        expect(rec?.media.startPositionMs, 45000);
        expect(rec?.isAdult, isFalse);

        expect(
          await LocalHistoryStore.isMarkedAdultInRecentHistory(x0),
          isFalse,
        );

        final player = FakePlayer(position: Duration.zero);
        final local = createTestLocalPlayer(player: player);
        addTearDown(() async {
          local.dispose();
          await player.dispose();
        });
        await local.openAndPlaySolo(x0);
        expect(local.currentMedia?.startPositionMs, 45000);
        expect(player.state.position, const Duration(milliseconds: 45000));

        vGate.complete();
        await futV;

        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final coldRec = await LocalHistoryStore.loadRecord();
        expect(coldRec?.media.startPositionMs, 45000);
        expect(coldRec?.isAdult, isFalse);
      },
    );

    test(
      'control (R17 P0-2): rejected adult recent-list write still keeps isMarkedAdultInRecentHistory == true and zeros openAndPlaySolo(x@0)',
      () async {
        final x45 = _desc(startPositionMs: 45000);
        final x0 = _desc(startPositionMs: 0);

        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        store.armRejectWrite(_recentListKey);
        await ctrl.recordWatch(x45, isAdult: true);
        await LocalHistoryStore.saveWithAdult(x45, isAdult: false);

        expect(
          await LocalHistoryStore.isMarkedAdultInRecentHistory(x0),
          isTrue,
        );

        final player = FakePlayer(position: Duration.zero);
        final local = createTestLocalPlayer(player: player);
        addTearDown(() async {
          local.dispose();
          await player.dispose();
        });
        await local.openAndPlaySolo(x0);
        expect(local.currentMedia?.startPositionMs, 0);
        expect(player.state.position, Duration.zero);
      },
    );
  });

  group(
      'R20 P1-3: Two overlapping succeeded same-key writes converge same-instance load() with cold read (2 scenarios)',
      () {
    test(
      'RoomPreferencesStore: n0 -> A(n1) held before write -> B(n2) commits -> A(n1) commits -> same-instance load() and cold read both return n1',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const rStore = RoomPreferencesStore();

        await rStore.save(const RoomPreferences(nickname: 'n0'));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _roomNicknameKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = rStore.save(const RoomPreferences(nickname: 'n1'));
        await aHit.future;

        await rStore.save(const RoomPreferences(nickname: 'n2'));

        aGate.complete();
        await futA;

        final sameInst = await rStore.load();
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await rStore.load();

        expect(cold.nickname, 'n1');
        expect(sameInst.nickname, cold.nickname);
      },
    );

    test(
      'VideoPreferencesStore: 1.0 -> A(1.25) held before write -> B(1.5) commits -> A(1.25) commits -> same-instance load() and cold read both return 1.25',
      () async {
        final store = _R20PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();

        await vStore.save(const VideoPreferences(defaultSpeed: 1.0));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _videoPrefsKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = vStore.save(const VideoPreferences(defaultSpeed: 1.25));
        await aHit.future;

        await vStore.save(const VideoPreferences(defaultSpeed: 1.5));

        aGate.complete();
        await futA;

        final sameInst = await vStore.load();
        final coldStore = _R20PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await vStore.load();

        expect(cold.defaultSpeed, 1.25);
        expect(sameInst.defaultSpeed, cold.defaultSpeed);
      },
    );
  });
}
