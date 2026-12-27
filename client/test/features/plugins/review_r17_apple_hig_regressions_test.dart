import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/storage/video_preferences_store.dart';
import 'package:cadence_client/features/home/recent_activity_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoR17 = 'https://r17-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _comicLibraryKey = 'flutter.cadence_comic_library';

class _R17PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R17PrefsStore(super.data) : super.withData();

  void armHoldGetAllSnapshot(Completer<void> gate, {Completer<void>? hit}) {
    holdNextGetAll = true;
    holdGetAllGate = gate;
    holdGetAllHit = hit;
  }

  void clearHoldGetAll() {
    holdNextGetAll = false;
    holdGetAllGate = null;
    holdGetAllHit = null;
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

void _installPrefs(_R17PrefsStore store) {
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
      repoUrl: _repoR17,
      mediaId: mediaId,
      lineIndex: 0,
      epId: epId,
      title: title,
      episodeTitle: epTitle,
      startPositionMs: startPositionMs,
    );

ComicMedia _comic(String id, {int pageIndex = 1}) => ComicMedia(
      book: (
        pluginId: 'comic_src',
        repoUrl: _repoR17,
        mediaId: id,
      ),
      title: 'Comic $id',
      chapterTitle: 'Ch 1',
      position: ComicPosition('ch1', pageIndex, 0.25),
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

bool? _backendRecentIsAdult(Map<String, Object> backend, String epId) {
  for (final item in _backendRecentList(backend)) {
    final media = item['media'] as Map<String, dynamic>?;
    if (media?['ep_id'] == epId) {
      return item['is_adult'] as bool?;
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

Future<void> _startExternalReload(
  _R17PrefsStore store,
  String mode,
  Completer<void> gate,
  Completer<void> hit,
) {
  store.armHoldGetAllSnapshot(gate, hit: hit);
  if (mode == 'directReload') {
    return SharedPreferences.getInstance().then((p) => p.reload());
  }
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R17 P0-1: deferredToInFlight & retry-cap fallback use authoritative per-key state instead of stale prefs cache (10 scenarios)',
      () {
    test(
      'public-only: recordWatch(w) internal getAll paused -> x@45000/true commits -> w single-key held -> release preserves x@45000/true & sig',
      () async {
        final base5 = _desc(
          pluginId: 'other0',
          mediaId: 'mbase',
          epId: 'base',
          title: 'BaseShow',
          epTitle: 'EpBase',
          startPositionMs: 5000,
        );
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final w40 = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 40000,
        );

        final store = _R17PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(base5);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futW = ctrl.recordWatch(w40);

        await Future.any<void>([getAllHit.future, futW]);
        if (getAllHit.isCompleted) {
          await ctrl.recordWatch(x45, isAdult: true);
          expect(_backendRecentPos(await store.getAll(), 'x'), 45000);

          final lastGate = Completer<void>();
          final lastHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, lastGate, hit: lastHit);
          final futLastW = LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          await lastHit.future;

          getAllGate.complete();
          await futW;

          lastGate.complete();
          await futLastW;
        } else {
          store.clearHoldGetAll();
          await ctrl.recordWatch(x45, isAdult: true);
          await LocalHistoryStore.saveWithAdult(w40, isAdult: false);
        }

        final backend = await store.getAll();
        expect(_backendRecentPos(backend, 'x'), 45000);
        expect(_backendRecentIsAdult(backend, 'x'), isTrue);
        expect(_backendActivitySig(backend, x45), '0|x|45000');

        final coldStore = _R17PrefsStore(Map<String, Object>.from(backend));
        _installPrefs(coldStore);
        final cold = await ctrl.loadEntries();
        final coldX = cold.firstWhere((e) => e.descriptor.epId == 'x');
        expect(coldX.descriptor.startPositionMs, 45000);
        expect(coldX.isAdult, isTrue);
      },
    );

    test(
      'public-only: activity.record(w) internal getAll paused -> x@45000/true commits -> w single-key held -> release preserves 0|x|45000',
      () async {
        final base5 = _desc(
          pluginId: 'other0',
          mediaId: 'mbase',
          epId: 'base',
          title: 'BaseShow',
          epTitle: 'EpBase',
          startPositionMs: 5000,
        );
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final w40 = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 40000,
        );

        final store = _R17PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const act = RecentActivityStore();

        await ctrl.recordWatch(base5);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futActW = act.record(
          RecentActivityStore.videoKey(w40),
          RecentActivityStore.videoSignature(w40),
        );

        await Future.any<void>([getAllHit.future, futActW]);
        if (getAllHit.isCompleted) {
          await ctrl.recordWatch(x45, isAdult: true);
          expect(_backendActivitySig(await store.getAll(), x45), '0|x|45000');

          final lastGate = Completer<void>();
          final lastHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, lastGate, hit: lastHit);
          final futLastW = LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          await lastHit.future;

          getAllGate.complete();
          await futActW;

          lastGate.complete();
          await futLastW;
        } else {
          store.clearHoldGetAll();
          await ctrl.recordWatch(x45, isAdult: true);
          await LocalHistoryStore.saveWithAdult(w40, isAdult: false);
        }

        expect(_backendActivitySig(await store.getAll(), x45), '0|x|45000');
      },
    );

    test(
      'public-only: saveWithAdult(x@3000, false) internal getAll paused -> x@45000/true commits -> other activity held -> cold read keeps x@3000/true',
      () async {
        final x5 = _desc(epId: 'x', startPositionMs: 5000);
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x3 = _desc(epId: 'x', startPositionMs: 3000);
        final other = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 1000,
        );

        final store = _R17PrefsStore({});
        _installPrefs(store);
        const act = RecentActivityStore();

        await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futSave3 = LocalHistoryStore.saveWithAdult(x3, isAdult: false);

        await Future.any<void>([getAllHit.future, futSave3]);
        if (getAllHit.isCompleted) {
          await LocalHistoryStore.saveWithAdult(x45, isAdult: true);

          final actGate = Completer<void>();
          final actHit = Completer<void>();
          store.armHoldBeforeWrite(_recentActivityKey, actGate, hit: actHit);
          final futAct = act.record(
            RecentActivityStore.videoKey(other),
            RecentActivityStore.videoSignature(other),
          );
          await actHit.future;

          getAllGate.complete();
          await futSave3;

          actGate.complete();
          await futAct;

          final coldStore = _R17PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final coldRec = await LocalHistoryStore.loadRecord();
          expect(coldRec?.media.startPositionMs, 3000);
          expect(coldRec?.isAdult, isTrue);
        } else {
          store.clearHoldGetAll();
          await LocalHistoryStore.saveWithAdult(x45, isAdult: true);
          await LocalHistoryStore.saveWithAdult(x3, isAdult: false);
          final coldStore = _R17PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final coldRec = await LocalHistoryStore.loadRecord();
          expect(coldRec?.media.startPositionMs, 3000);
          expect(coldRec?.isAdult, isTrue);
        }
      },
    );

    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      test(
        'external stale snapshot ($mode) + in-flight single-key w: recordWatch(w) preserves x@45000/true & sig',
        () async {
          final base5 = _desc(
            pluginId: 'other0',
            mediaId: 'mbase',
            epId: 'base',
            title: 'BaseShow',
            epTitle: 'EpBase',
            startPositionMs: 5000,
          );
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final w40 = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(base5);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await ctrl.recordWatch(x45, isAdult: true);

          final lastGate = Completer<void>();
          final lastHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, lastGate, hit: lastHit);
          final futLastW = LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          await lastHit.future;

          extGate.complete();
          await extReload;

          await ctrl.recordWatch(w40);

          lastGate.complete();
          await futLastW;

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 45000);
          expect(_backendRecentIsAdult(backend, 'x'), isTrue);
          expect(_backendActivitySig(backend, x45), '0|x|45000');

          final coldStore = _R17PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 45000), ('base', 5000)],
          );
          expect(
            cold.firstWhere((e) => e.descriptor.epId == 'x').isAdult,
            isTrue,
          );
        },
      );

      test(
        'external stale snapshot ($mode) + in-flight single-key w: activity.record(w) preserves 0|x|45000',
        () async {
          final base5 = _desc(
            pluginId: 'other0',
            mediaId: 'mbase',
            epId: 'base',
            title: 'BaseShow',
            epTitle: 'EpBase',
            startPositionMs: 5000,
          );
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final w40 = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const act = RecentActivityStore();

          await ctrl.recordWatch(base5);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await ctrl.recordWatch(x45, isAdult: true);

          final lastGate = Completer<void>();
          final lastHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, lastGate, hit: lastHit);
          final futLastW = LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          await lastHit.future;

          extGate.complete();
          await extReload;

          await act.record(
            RecentActivityStore.videoKey(w40),
            RecentActivityStore.videoSignature(w40),
          );

          lastGate.complete();
          await futLastW;

          expect(_backendActivitySig(await store.getAll(), x45), '0|x|45000');
        },
      );

      test(
        'external stale snapshot ($mode) + in-flight activity: loadRecord returns x@45000/true and save(x@3000) keeps isAdult=true',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final x3 = _desc(epId: 'x', startPositionMs: 3000);
          final other = _desc(
            pluginId: 'otherW',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 1000,
          );

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const act = RecentActivityStore();

          await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await LocalHistoryStore.saveWithAdult(x45, isAdult: true);

          final actGate = Completer<void>();
          final actHit = Completer<void>();
          store.armHoldBeforeWrite(_recentActivityKey, actGate, hit: actHit);
          final futAct = act.record(
            RecentActivityStore.videoKey(other),
            RecentActivityStore.videoSignature(other),
          );
          await actHit.future;

          extGate.complete();
          await extReload;

          final rec = await LocalHistoryStore.loadRecord();
          expect(rec?.media.startPositionMs, 45000);
          expect(rec?.isAdult, isTrue);

          await const LocalHistoryStore().save(x3);

          actGate.complete();
          await futAct;

          final coldStore = _R17PrefsStore(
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
      'retry-cap (6 rounds): activity record(a) hitting maxReloadAttempts preserves 0|x|36000 instead of reverting to 35000',
      () async {
        final x5 = _desc(epId: 'x', startPositionMs: 5000);
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final a1 = _desc(
          pluginId: 'otherA',
          mediaId: 'ma',
          epId: 'a',
          title: 'AShow',
          epTitle: 'EpA',
          startPositionMs: 1000,
        );
        final w40 = _desc(
          pluginId: 'otherW',
          mediaId: 'mw',
          epId: 'w',
          title: 'WShow',
          epTitle: 'EpW',
          startPositionMs: 40000,
        );

        final store = _R17PrefsStore({});
        _installPrefs(store);
        const act = RecentActivityStore();
        final xKey = RecentActivityStore.videoKey(x30);

        await act.record(xKey, RecentActivityStore.videoSignature(x5));

        final extGate = Completer<void>();
        final extHit = Completer<void>();
        final extReload =
            _startExternalReload(store, 'directReload', extGate, extHit);
        await extHit.future;

        await act.record(xKey, RecentActivityStore.videoSignature(x30));
        extGate.complete();
        await extReload;

        // Arm round 1 before starting record(a), then advance x by +1000 for 6 rounds.
        var roundGate = Completer<void>();
        var roundHit = Completer<void>();
        store.armHoldGetAllSnapshot(roundGate, hit: roundHit);
        final futA = act.record(
          RecentActivityStore.videoKey(a1),
          RecentActivityStore.videoSignature(a1),
        );

        for (var round = 1; round <= 6; round++) {
          await roundHit.future;
          final pos = 30000 + round * 1000;
          await act.record(xKey, '0|x|$pos');
          expect(_backendActivitySig(await store.getAll(), x30), '0|x|$pos');
          final prevGate = roundGate;
          if (round < 6) {
            roundGate = Completer<void>();
            roundHit = Completer<void>();
            store.armHoldGetAllSnapshot(roundGate, hit: roundHit);
          }
          prevGate.complete();
        }

        await futA;
        expect(_backendActivitySig(await store.getAll(), x30), '0|x|36000');

        await act.record(
          RecentActivityStore.videoKey(w40),
          RecentActivityStore.videoSignature(w40),
        );
        expect(_backendActivitySig(await store.getAll(), x30), '0|x|36000');
      },
    );
  });

  group(
      'R17 P0-2: Pending dirty adult rating in recent list still blocks auto-resume in LocalPlayerController.openAndPlaySolo (2 scenarios + control)',
      () {
    for (final preSeedNonAdult in const [false, true]) {
      final label = preSeedNonAdult ? 'preSeededNonAdultX5000' : 'emptyList';
      test(
        '$label: rejected list write recordWatch(x@45000, adult:true) still blocks openAndPlaySolo(x@0) auto-resume with showNsfw=false',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final x0 = _desc(epId: 'x', startPositionMs: 0);

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          if (preSeedNonAdult) {
            await ctrl.recordWatch(x5, isAdult: false);
          }
          await LocalHistoryStore.saveWithAdult(x45, isAdult: false);

          store.armRejectNext(_recentListKey);
          final recorded = await ctrl.recordWatch(x45, isAdult: true);
          expect(recorded.first.isAdult, isTrue);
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
          expect(
            await LocalHistoryStore.isMarkedAdultInRecentHistory(x0),
            isTrue,
          );
          expect(local.currentMedia?.startPositionMs, 0);
          expect(player.state.position, Duration.zero);
        },
      );
    }

    test(
      'control: normal (non-rejected) adult recordWatch(x@45000, true) blocks openAndPlaySolo(x@0) auto-resume',
      () async {
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x0 = _desc(epId: 'x', startPositionMs: 0);
        final store = _R17PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await LocalHistoryStore.saveWithAdult(x45, isAdult: false);
        await ctrl.recordWatch(x45, isAdult: true);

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
      'R17 P0-3: Explicit clear/remove with recordWatch or single-sided first-write rejection never resurrects deleted history (6 scenarios + R10 P1-1 control)',
      () {
    for (final clearViaRemove in const [false, true]) {
      final clearLabel = clearViaRemove ? 'perKeyRemove' : 'prefsClear';

      test(
        'no-single-key: recordWatch(w) interleaved with $clearLabel never resurrects deleted adult x@30000',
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

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x30, isAdult: true);

          final getAllGate = Completer<void>();
          final getAllHit = Completer<void>();
          store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
          final futW = ctrl.recordWatch(w40);

          await Future.any<void>([getAllHit.future, futW]);
          final hitInternalGetAll = getAllHit.isCompleted;
          if (!hitInternalGetAll) {
            store.clearHoldGetAll();
          }
          final prefs = await SharedPreferences.getInstance();
          if (clearViaRemove) {
            expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
            expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
          } else {
            expect(await prefs.clear(), isTrue);
          }
          expect(_backendRecentList(await store.getAll()), isEmpty);
          expect(_backendActivitySig(await store.getAll(), x30), isNull);

          if (hitInternalGetAll) {
            getAllGate.complete();
            await futW;
          }

          final loaded = await ctrl.loadEntries();
          final backend = await store.getAll();
          expect(loaded.any((e) => e.descriptor.epId == 'x'), isFalse);
          expect(_backendRecentPos(backend, 'x'), isNull);
          expect(_backendActivitySig(backend, x30), isNull);

          final coldStore = _R17PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(cold.any((e) => e.descriptor.epId == 'x'), isFalse);
        },
      );

      for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
        final rejectLabel =
            rejectKey == _recentListKey ? 'rejectFirstList' : 'rejectFirstActivity';
        test(
          'empty-backend single-sided $rejectLabel then $clearLabel: loadEntries & cold read stay empty and writeCounts stay 1/1',
          () async {
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final store = _R17PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

            store.armRejectNext(rejectKey);
            await ctrl.recordWatch(x30, isAdult: true);
            expect(store.writeCounts[_recentListKey], 1);
            expect(store.writeCounts[_recentActivityKey], 1);

            final prefs = await SharedPreferences.getInstance();
            if (clearViaRemove) {
              expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
              expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
            } else {
              expect(await prefs.clear(), isTrue);
            }
            final cleared = await store.getAll();
            expect(cleared.containsKey(_recentListKey), isFalse);
            expect(cleared.containsKey(_recentActivityKey), isFalse);

            final loaded = await ctrl.loadEntries();
            expect(loaded, isEmpty);
            expect(store.writeCounts[_recentListKey], 1);
            expect(store.writeCounts[_recentActivityKey], 1);

            final postLoad = await store.getAll();
            expect(_backendRecentList(postLoad), isEmpty);
            expect(_backendActivitySig(postLoad, x30), isNull);

            final coldStore = _R17PrefsStore(Map<String, Object>.from(postLoad));
            _installPrefs(coldStore);
            expect(await ctrl.loadEntries(), isEmpty);
          },
        );
      }
    }

    test(
      'control (R10 P1-1): empty-backend single-sided first reject + plain prefs.reload() (NO clear) still recovers x@30000/true',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          store.armRejectNext(rejectKey);
          await ctrl.recordWatch(x30, isAdult: true);

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();

          final loaded = await ctrl.loadEntries();
          expect(loaded.length, 1);
          expect(loaded.single.descriptor.startPositionMs, 30000);
          expect(loaded.single.isAdult, isTrue);

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendActivitySig(backend, x30), '0|x|30000');
        }
      },
    );
  });

  group(
      'R17 P0-4: SharedPrefsSyncCoord never rolls back LocalComicStore or VideoPreferencesStore on the same SharedPreferences instance (10 scenarios)',
      () {
    for (final entry in const [
      'loadEntries',
      'saveWithAdult',
      'activityRecord',
      'recordWatch',
    ]) {
      test(
        'in-flight LocalComicStore save(second) + concurrent $entry preserves second across new store & third save',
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
          final first = _comic('first');
          final second = _comic('second');
          final third = _comic('third');

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const act = RecentActivityStore();

          await ctrl.recordWatch(x30);
          await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

          final comicStore1 = LocalComicStore();
          await comicStore1.saveProgress(first);

          final comicGate = Completer<void>();
          final comicHit = Completer<void>();
          store.armHoldBeforeWrite(_comicLibraryKey, comicGate, hit: comicHit);
          final futSecond = comicStore1.saveProgress(second);
          await comicHit.future;

          if (entry == 'loadEntries') {
            await ctrl.loadEntries();
          } else if (entry == 'saveWithAdult') {
            await LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          } else if (entry == 'activityRecord') {
            await act.record(
              RecentActivityStore.videoKey(w40),
              RecentActivityStore.videoSignature(w40),
            );
          } else {
            await ctrl.recordWatch(w40);
          }

          comicGate.complete();
          await futSecond;

          // New LocalComicStore on SAME SharedPreferences instance must see second!
          final comicStore2 = LocalComicStore();
          await comicStore2.load();
          expect(
            comicStore2.history.map((e) => e.media.book.mediaId).toList(),
            ['second', 'first'],
          );

          await comicStore2.saveProgress(third);

          final coldStore = _R17PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final comicStoreCold = LocalComicStore();
          await comicStoreCold.load();
          expect(
            comicStoreCold.history.map((e) => e.media.book.mediaId).toList(),
            ['third', 'second', 'first'],
          );
        },
      );

      test(
        'in-flight VideoPreferencesStore save(1.5, false) + concurrent $entry keeps 1.5/false on same-instance & cold load',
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

          final store = _R17PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const act = RecentActivityStore();
          const vPrefs = VideoPreferencesStore();

          await ctrl.recordWatch(x30);
          await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futSave = vPrefs.save(
            const VideoPreferences(
              defaultSpeed: 1.5,
              rememberSoloProgress: false,
            ),
          );
          await vHit.future;

          if (entry == 'loadEntries') {
            await ctrl.loadEntries();
          } else if (entry == 'saveWithAdult') {
            await LocalHistoryStore.saveWithAdult(w40, isAdult: false);
          } else if (entry == 'activityRecord') {
            await act.record(
              RecentActivityStore.videoKey(w40),
              RecentActivityStore.videoSignature(w40),
            );
          } else {
            await ctrl.recordWatch(w40);
          }

          vGate.complete();
          await futSave;

          final sameInst = await vPrefs.load();
          expect(sameInst.defaultSpeed, 1.5);
          expect(sameInst.rememberSoloProgress, isFalse);

          final coldStore = _R17PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await vPrefs.load();
          expect(cold.defaultSpeed, 1.5);
          expect(cold.rememberSoloProgress, isFalse);
        },
      );
    }

    test(
      'reverse order: loadEntries paused in getAll while LocalComicStore saves second does not roll back comic cache',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final first = _comic('first');
        final second = _comic('second');
        final third = _comic('third');

        final store = _R17PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(x30);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

        final comicStore1 = LocalComicStore();
        await comicStore1.saveProgress(first);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await comicStore1.saveProgress(second);

        getAllGate.complete();
        await futLoad;

        final comicStore2 = LocalComicStore();
        await comicStore2.load();
        expect(
          comicStore2.history.map((e) => e.media.book.mediaId).toList(),
          ['second', 'first'],
        );

        await comicStore2.saveProgress(third);

        final coldStore = _R17PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final comicStoreCold = LocalComicStore();
        await comicStoreCold.load();
        expect(
          comicStoreCold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'second', 'first'],
        );
      },
    );

    test(
      'reverse order: loadEntries paused in getAll while VideoPreferencesStore saves 1.5/false keeps 1.5/false on same-instance load',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final store = _R17PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x30);
        await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

        final getAllGate = Completer<void>();
        final getAllHit = Completer<void>();
        store.armHoldGetAllSnapshot(getAllGate, hit: getAllHit);
        final futLoad = ctrl.loadEntries();
        await getAllHit.future;

        await vPrefs.save(
          const VideoPreferences(
            defaultSpeed: 1.5,
            rememberSoloProgress: false,
          ),
        );

        getAllGate.complete();
        await futLoad;

        final sameInst = await vPrefs.load();
        expect(sameInst.defaultSpeed, 1.5);
        expect(sameInst.rememberSoloProgress, isFalse);
      },
    );
  });
}
