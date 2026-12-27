import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/room_preferences_store.dart';
import 'package:cadence_client/core/storage/video_preferences_store.dart';
import 'package:cadence_client/features/home/recent_activity_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoR19 = 'https://r19-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _R19PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? holdBeforeRemoveKey;
  Completer<void>? holdBeforeRemoveGate;
  Completer<void>? holdBeforeRemoveHit;

  String? rejectNextWriteKey;
  String? rejectNextRemoveKey;

  final Map<String, int> writeCounts = {};

  _R19PrefsStore(super.data) : super.withData();

  void armHoldGetAllSnapshot(Completer<void> gate, {Completer<void>? hit}) {
    holdNextGetAll = true;
    holdGetAllGate = gate;
    holdGetAllHit = hit;
  }

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
    holdBeforeWriteHit = hit;
  }

  void armHoldBeforeRemove(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    holdBeforeRemoveKey = key;
    holdBeforeRemoveGate = gate;
    holdBeforeRemoveHit = hit;
  }

  void armRejectNextWrite(String key) {
    rejectNextWriteKey = key;
  }

  void armRejectNextRemove(String key) {
    rejectNextRemoveKey = key;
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
    if (rejectNextWriteKey == key) {
      rejectNextWriteKey = null;
      return false;
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (holdBeforeRemoveKey == key) {
      final gate = holdBeforeRemoveGate;
      final hit = holdBeforeRemoveHit;
      holdBeforeRemoveKey = null;
      holdBeforeRemoveGate = null;
      holdBeforeRemoveHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }
    if (rejectNextRemoveKey == key) {
      rejectNextRemoveKey = null;
      return false;
    }
    return super.remove(key);
  }
}

void _installPrefs(_R19PrefsStore store) {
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
      repoUrl: _repoR19,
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

Future<void> _startEmptySnapshotReload(
  _R19PrefsStore store,
  String mode,
  Completer<void> gate,
  Completer<void> hit,
) {
  store.armHoldGetAllSnapshot(gate, hit: hit);
  if (mode == 'directReload') {
    return SharedPreferences.getInstance().then((p) => p.reload());
  }
  store.armRejectNextWrite(_roomNicknameKey);
  return const RoomPreferencesStore()
      .save(const RoomPreferences(nickname: 'OtherNick'))
      .then<void>(
        (_) => fail('Expected StateError on rejected RoomPreferencesStore'),
        onError: (Object err) {
          expect(err, isA<StateError>());
        },
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R19 P0-1: Successful clearHistory followed by in-flight VideoPreferencesStore never lets a suspended older reload resurrect deleted adult history (5 scenarios)',
      () {
    for (final diverged in const [false, true]) {
      final label = diverged ? 'divergedCache' : 'cleanCache';
      test(
        'recordWatch(w) suspended in getAll -> clearHistory -> videoPrefs in-flight -> release never resurrects x@30000 ($label)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final w40 = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R19PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const vPrefs = VideoPreferencesStore();

          if (diverged) {
            await ctrl.recordWatch(x5);
            final extGate = Completer<void>();
            final extHit = Completer<void>();
            store.armHoldGetAllSnapshot(extGate, hit: extHit);
            final extReload =
                SharedPreferences.getInstance().then((p) => p.reload());
            await extHit.future;
            await ctrl.recordWatch(x30, isAdult: true);
            extGate.complete();
            await extReload;
          } else {
            await ctrl.recordWatch(x30, isAdult: true);
          }

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final futW = ctrl.recordWatch(w40);
          await intHit.future;

          final prefs = await SharedPreferences.getInstance();
          await SoloHistoryController.clearHistory(preferences: prefs);
          expect(_backendRecentList(await store.getAll()), isEmpty);

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          intGate.complete();
          final returned = await futW;

          vGate.complete();
          await futV;

          expect(returned.map((e) => e.descriptor.epId).toList(), ['w']);
          final backend = await store.getAll();
          expect(
            _backendRecentList(backend)
                .map((e) => (e['media'] as Map)['ep_id'])
                .toList(),
            ['w'],
          );
          expect(_backendActivitySig(backend, x30), isNull);

          final coldStore = _R19PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000)],
          );
        },
      );
    }

    test(
      'loadRecord suspended in getAll -> clearHistory -> videoPrefs in-flight -> release returns null',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final store = _R19PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x30, isAdult: true);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: true);

        final intGate = Completer<void>();
        final intHit = Completer<void>();
        store.armHoldGetAllSnapshot(intGate, hit: intHit);
        final futRec = LocalHistoryStore.loadRecord();
        await intHit.future;

        final prefs = await SharedPreferences.getInstance();
        await SoloHistoryController.clearHistory(preferences: prefs);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        intGate.complete();
        final rec = await futRec;

        vGate.complete();
        await futV;

        expect(rec, isNull);
      },
    );

    test(
      'loadEntries suspended in getAll -> clearHistory -> videoPrefs in-flight -> release returns []',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final store = _R19PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x30, isAdult: true);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: true);

        final intGate = Completer<void>();
        final intHit = Completer<void>();
        store.armHoldGetAllSnapshot(intGate, hit: intHit);
        final futLoad = ctrl.loadEntries();
        await intHit.future;

        final prefs = await SharedPreferences.getInstance();
        await SoloHistoryController.clearHistory(preferences: prefs);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        intGate.complete();
        final entries = await futLoad;

        vGate.complete();
        await futV;

        expect(entries, isEmpty);
      },
    );

    test(
      'activity.record(w) suspended in getAll -> clearHistory -> videoPrefs in-flight -> release never writes x sig back',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final w40 = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 40000,
        );
        final store = _R19PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const act = RecentActivityStore();
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x30, isAdult: true);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: true);

        final intGate = Completer<void>();
        final intHit = Completer<void>();
        store.armHoldGetAllSnapshot(intGate, hit: intHit);
        final futAct = act.record(
          RecentActivityStore.videoKey(w40),
          RecentActivityStore.videoSignature(w40),
        );
        await intHit.future;

        final prefs = await SharedPreferences.getInstance();
        await SoloHistoryController.clearHistory(preferences: prefs);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        intGate.complete();
        await futAct;

        vGate.complete();
        await futV;

        expect(_backendActivitySig(await store.getAll(), x30), isNull);
      },
    );
  });

  group(
      'R19 P0-2: Stale empty snapshot (RoomPreferencesStore.save failure or direct prefs.reload) + videoPrefs in-flight never erases committed x@45000/true or downgrades adult protection (5 scenarios + 2 controls)',
      () {
    for (final mode in const ['roomPrefsSaveFalse', 'directReload']) {
      test(
        '$mode empty snapshot -> recordWatch(x@45000, true) -> release -> videoPrefs in-flight -> recordWatch(w@40000) preserves x@45000 & sig',
        () async {
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final w40 = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R19PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const vPrefs = VideoPreferencesStore();

          final emptyGate = Completer<void>();
          final emptyHit = Completer<void>();
          final futEmpty =
              _startEmptySnapshotReload(store, mode, emptyGate, emptyHit);
          await emptyHit.future;

          await ctrl.recordWatch(x45, isAdult: true);
          expect(_backendRecentPos(await store.getAll(), 'x'), 45000);

          emptyGate.complete();
          await futEmpty;

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          await ctrl.recordWatch(w40);

          vGate.complete();
          await futV;

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 45000);
          expect(_backendActivitySig(backend, x45), '0|x|45000');

          final coldStore = _R19PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 45000)],
          );
        },
      );

      test(
        '$mode empty snapshot -> saveWithAdult(x@45000, true) -> release -> videoPrefs in-flight -> loadRecord & save(x@3000) preserve 45000/true & 3000/true',
        () async {
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final x3 = _desc(epId: 'x', startPositionMs: 3000);

          final store = _R19PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();
          const vPrefs = VideoPreferencesStore();

          final emptyGate = Completer<void>();
          final emptyHit = Completer<void>();
          final futEmpty =
              _startEmptySnapshotReload(store, mode, emptyGate, emptyHit);
          await emptyHit.future;

          await LocalHistoryStore.saveWithAdult(x45, isAdult: true);

          emptyGate.complete();
          await futEmpty;

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          final rec = await LocalHistoryStore.loadRecord();
          expect(rec?.media.startPositionMs, 45000);
          expect(rec?.isAdult, isTrue);

          await const LocalHistoryStore().save(x3);

          vGate.complete();
          await futV;

          final coldStore = _R19PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final coldRec = await LocalHistoryStore.loadRecord();
          expect(coldRec?.media.startPositionMs, 3000);
          expect(coldRec?.isAdult, isTrue);
        },
      );
    }

    test(
      'roomPrefsSaveFalse empty snapshot -> saveWithAdult(x@45000, true) -> release -> videoPrefs(1.5, true) in-flight -> direct save(x@3000) -> cold openAndPlaySolo(x@0) keeps [3000/true, 0, 0]',
      () async {
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x3 = _desc(epId: 'x', startPositionMs: 3000);
        final x0 = _desc(epId: 'x', startPositionMs: 0);

        final store = _R19PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vPrefs = VideoPreferencesStore();

        final emptyGate = Completer<void>();
        final emptyHit = Completer<void>();
        final futEmpty = _startEmptySnapshotReload(
          store,
          'roomPrefsSaveFalse',
          emptyGate,
          emptyHit,
        );
        await emptyHit.future;

        await LocalHistoryStore.saveWithAdult(x45, isAdult: true);

        emptyGate.complete();
        await futEmpty;

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: true),
        );
        await vHit.future;

        // Directly save x@3000 WITHOUT intermediate loadRecord!
        await const LocalHistoryStore().save(x3);

        vGate.complete();
        await futV;

        final coldStore = _R19PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final coldRec = await LocalHistoryStore.loadRecord();
        expect(coldRec?.media.startPositionMs, 3000);
        expect(coldRec?.isAdult, isTrue);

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

    test(
      'control (R18 P0-2): real external prefs.clear() followed by in-flight videoPrefs still keeps recordWatch(w) free of x and preserves videoPrefs 1.5/false',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final w40 = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 40000,
        );

        final store = _R19PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x30, isAdult: true);
        final prefs = await SharedPreferences.getInstance();
        expect(await prefs.clear(), isTrue);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        await ctrl.recordWatch(w40);

        vGate.complete();
        await futV;

        final backend = await store.getAll();
        expect(
          _backendRecentList(backend)
              .map((e) => (e['media'] as Map)['ep_id'])
              .toList(),
          ['w'],
        );
        expect(_backendActivitySig(backend, x30), isNull);
        final loadedV = await vPrefs.load();
        expect(loadedV.defaultSpeed, 1.5);
        expect(loadedV.rememberSoloProgress, isFalse);
      },
    );

    test(
      'control: RoomPreferencesStore save & load round-trips normally alongside VideoPreferencesStore',
      () async {
        final store = _R19PrefsStore({});
        _installPrefs(store);
        const rPrefs = RoomPreferencesStore();
        const vPrefs = VideoPreferencesStore();

        await rPrefs.save(
          const RoomPreferences(
            nickname: '小满',
            duoIntimateEffectsEnabled: false,
          ),
        );
        await vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.25, rememberSoloProgress: false),
        );

        final loadedR = await rPrefs.load();
        final loadedV = await vPrefs.load();
        expect(loadedR.nickname, '小满');
        expect(loadedR.duoIntimateEffectsEnabled, isFalse);
        expect(loadedV.defaultSpeed, 1.25);
        expect(loadedV.rememberSoloProgress, isFalse);
      },
    );
  });

  group(
      'R19 P1-1: clearHistory throws StateError on partial remove failure and keeps memory consistent with real backend (3 scenarios)',
      () {
    for (final rejectKey in const [
      _lastMediaKey,
      _recentListKey,
      _recentActivityKey,
    ]) {
      test(
        'rejecting remove($rejectKey) throws StateError and keeps failed key intact while succeeded keys stay cleared',
        () async {
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final store = _R19PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x30, isAdult: true);
          await LocalHistoryStore.saveWithAdult(x30, isAdult: true);

          store.armRejectNextRemove(rejectKey);
          await expectLater(
            SoloHistoryController.clearHistory(),
            throwsStateError,
          );

          final backend = await store.getAll();
          expect(backend.containsKey(rejectKey), isTrue);
          for (final other in const [
            _lastMediaKey,
            _recentListKey,
            _recentActivityKey,
          ]) {
            if (other != rejectKey) {
              expect(backend.containsKey(other), isFalse);
            }
          }

          if (rejectKey == _lastMediaKey) {
            final rec = await LocalHistoryStore.loadRecord();
            expect(rec?.media.startPositionMs, 30000);
            expect(rec?.isAdult, isTrue);
          } else if (rejectKey == _recentListKey) {
            final entries = await ctrl.loadEntries();
            expect(entries.length, 1);
            expect(entries.single.descriptor.startPositionMs, 30000);
          } else {
            expect(_backendActivitySig(backend, x30), '0|x|30000');
            expect(await LocalHistoryStore.loadRecord(), isNull);
          }
        },
      );
    }
  });

  group(
      'R19 P1-2: clearHistory aborts remaining removes after platform swap + resetStatic() with 0 deletions on new backend (2 scenarios)',
      () {
    for (final holdKey in const [_lastMediaKey, _recentListKey]) {
      test(
        'platform swap + resetStatic() while clearHistory is paused on remove($holdKey) leaves new backend w@50000 intact',
        () async {
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final w50 = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 50000,
          );

          final oldStore = _R19PrefsStore({});
          _installPrefs(oldStore);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x30, isAdult: true);
          await LocalHistoryStore.saveWithAdult(x30, isAdult: true);
          final oldPrefs = await SharedPreferences.getInstance();

          final rmGate = Completer<void>();
          final rmHit = Completer<void>();
          oldStore.armHoldBeforeRemove(holdKey, rmGate, hit: rmHit);
          final futClear =
              SoloHistoryController.clearHistory(preferences: oldPrefs);
          await rmHit.future;

          // Swap to new platform + resetStatic() and populate w@50000.
          final newStore = _R19PrefsStore({});
          _installPrefs(newStore);
          await ctrl.recordWatch(w50);
          expect(_backendRecentPos(await newStore.getAll(), 'w'), 50000);
          expect(_backendActivitySig(await newStore.getAll(), w50), '0|w|50000');

          rmGate.complete();
          await futClear;

          final newBackend = await newStore.getAll();
          expect(_backendRecentPos(newBackend, 'w'), 50000);
          expect(_backendActivitySig(newBackend, w50), '0|w|50000');
        },
      );
    }
  });
}
