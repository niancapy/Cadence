import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/video_preferences_store.dart';
import 'package:cadence_client/features/home/recent_activity_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR16 = 'https://r16-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _R16PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R16PrefsStore(super.data) : super.withData();

  void armHoldGetAllSnapshot(Completer<void> gate, {Completer<void>? hit}) {
    holdNextGetAll = true;
    holdGetAllGate = gate;
    holdGetAllHit = hit;
  }

  void armRejectNext(String key) {
    rejectNextKey = key;
  }

  int get totalWrites => writeCounts.values.fold<int>(0, (a, b) => a + b);

  void resetWriteCounts() => writeCounts.clear();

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
    if (rejectNextKey == key) {
      rejectNextKey = null;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void _installPrefs(_R16PrefsStore store) {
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
      repoUrl: _repoR16,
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

Map<String, dynamic>? _backendLastMedia(Map<String, Object> backend) {
  final raw = backend[_lastMediaKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  return jsonDecode(raw) as Map<String, dynamic>;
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
  _R16PrefsStore store,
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
      'R16 P0-1: Linearizable internal reload never lets a stale snapshot overwrite commits made while reload is suspended (16 scenarios)',
      () {
    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      for (final targetPos in const [45000, 3000, 0]) {
        test(
          'loadEntries internal reload paused on 30000 while saveWithAdult(x@$targetPos) commits preserves $targetPos across reload, activity & cold read ($mode)',
          () async {
            final x5 = _desc(epId: 'x', startPositionMs: 5000);
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final xTarget = _desc(epId: 'x', startPositionMs: targetPos);
            final w40 = _desc(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'WShow',
              epTitle: 'EpW',
              startPositionMs: 40000,
            );

            final store = _R16PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

            await ctrl.recordWatch(x5);
            await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

            // Capture stale 5000 snapshot, advance single key to 30000, release stale snapshot.
            final extGate = Completer<void>();
            final extHit = Completer<void>();
            final extReload = _startExternalReload(store, mode, extGate, extHit);
            await extHit.future;

            await LocalHistoryStore.saveWithAdult(x30, isAdult: false);
            extGate.complete();
            await extReload;

            // Pause internal reload during loadEntries() after it snapshots 30000.
            final intGate = Completer<void>();
            final intHit = Completer<void>();
            store.armHoldGetAllSnapshot(intGate, hit: intHit);
            final loadFut = ctrl.loadEntries();
            await intHit.future;

            // Commit targetPos while internal reload is suspended.
            await LocalHistoryStore.saveWithAdult(xTarget, isAdult: false);
            expect(
              _backendLastMedia(await store.getAll())?['start_position_ms'],
              targetPos,
            );

            // Release internal reload snapshot (30000).
            intGate.complete();
            await loadFut;

            final reloaded = await ctrl.loadEntries();
            expect(reloaded.first.descriptor.startPositionMs, targetPos);
            expect(
              _backendActivitySig(await store.getAll(), xTarget),
              '0|x|$targetPos',
            );

            await ctrl.recordWatch(w40);
            await LocalHistoryStore.saveWithAdult(w40, isAdult: false);

            final coldStore = _R16PrefsStore(
              Map<String, Object>.from(await store.getAll()),
            );
            _installPrefs(coldStore);
            final cold = await ctrl.loadEntries();
            expect(
              cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
              [('w', 40000), ('x', targetPos)],
            );
          },
        );
      }

      test(
        'both single key & list at 30000 -> internal reload paused while saveWithAdult(x@45000, adult:true) commits keeps 45000 and isAdult=true ($mode)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final w40 = _desc(
            pluginId: 'other',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x5);
          await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await ctrl.recordWatch(x30);
          await LocalHistoryStore.saveWithAdult(x30, isAdult: false);
          extGate.complete();
          await extReload;

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final loadFut = ctrl.loadEntries();
          await intHit.future;

          await LocalHistoryStore.saveWithAdult(x45, isAdult: true);
          final midLast = _backendLastMedia(await store.getAll());
          expect(midLast?['start_position_ms'], 45000);
          expect(midLast?['is_adult'], isTrue);

          intGate.complete();
          await loadFut;

          final reloaded = await ctrl.loadEntries();
          expect(reloaded.first.descriptor.startPositionMs, 45000);
          expect(reloaded.first.isAdult, isTrue);

          await ctrl.recordWatch(w40);
          await LocalHistoryStore.saveWithAdult(w40, isAdult: false);

          final coldStore = _R16PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          final coldX = cold.firstWhere((e) => e.descriptor.epId == 'x');
          expect(coldX.descriptor.startPositionMs, 45000);
          expect(coldX.isAdult, isTrue);
        },
      );

      test(
        'list-only: internal reload paused on 30000 while persistEntries(x@45000, adult:true, ts+1) commits keeps 45000/true on first and subsequent loads ($mode)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);

          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x5);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          final after30 = await ctrl.recordWatch(x30);
          final prevTs = after30.first.updatedAtMs;
          extGate.complete();
          await extReload;

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final loadFut = ctrl.loadEntries();
          await intHit.future;

          await ctrl.persistEntries([
            SoloHistoryEntry(
              descriptor: x45,
              estimatedDurationMs: 300000,
              updatedAtMs: prevTs + 1,
              isAdult: true,
            ),
          ]);
          expect(_backendRecentPos(await store.getAll(), 'x'), 45000);

          intGate.complete();
          final firstLoaded = await loadFut;
          expect(firstLoaded.first.descriptor.startPositionMs, 45000);
          expect(firstLoaded.first.isAdult, isTrue);

          final secondLoaded = await ctrl.loadEntries();
          expect(secondLoaded.first.descriptor.startPositionMs, 45000);
          expect(secondLoaded.first.isAdult, isTrue);
        },
      );

      test(
        'list-only: internal reload paused on 30000 while persistEntries([]) commits keeps empty list across loads and cold read after w@40000 ($mode)',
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

          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x5);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await ctrl.recordWatch(x30);
          extGate.complete();
          await extReload;

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final loadFut = ctrl.loadEntries();
          await intHit.future;

          await ctrl.persistEntries(const []);
          expect(_backendRecentList(await store.getAll()), isEmpty);

          intGate.complete();
          final firstLoaded = await loadFut;
          expect(firstLoaded, isEmpty);

          final secondLoaded = await ctrl.loadEntries();
          expect(secondLoaded, isEmpty);

          await ctrl.recordWatch(w40);
          final coldStore = _R16PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000)],
          );
        },
      );

      test(
        'single-key loadRecord internal reload paused while saveWithAdult(x@45000) commits returns 45000 and updates platform list ($mode)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);

          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x5);
          await LocalHistoryStore.saveWithAdult(x5, isAdult: false);

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await LocalHistoryStore.saveWithAdult(x30, isAdult: false);
          extGate.complete();
          await extReload;

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final recFut = LocalHistoryStore.loadRecord();
          await intHit.future;

          await LocalHistoryStore.saveWithAdult(x45, isAdult: false);

          intGate.complete();
          final rec = await recFut;
          expect(rec?.media.startPositionMs, 45000);

          final loaded = await ctrl.loadEntries();
          expect(loaded.first.descriptor.startPositionMs, 45000);
          expect(_backendRecentPos(await store.getAll(), 'x'), 45000);
        },
      );

      test(
        'activity record(a) internal reload paused while record(x, 0|x|45000) commits preserves 0|x|45000 after writing w ($mode)',
        () async {
          final x5 = _desc(epId: 'x', startPositionMs: 5000);
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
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

          final store = _R16PrefsStore({});
          _installPrefs(store);
          const act = RecentActivityStore();
          final xKey = RecentActivityStore.videoKey(x30);

          await act.record(xKey, RecentActivityStore.videoSignature(x5));

          final extGate = Completer<void>();
          final extHit = Completer<void>();
          final extReload = _startExternalReload(store, mode, extGate, extHit);
          await extHit.future;

          await act.record(xKey, RecentActivityStore.videoSignature(x30));
          extGate.complete();
          await extReload;

          final intGate = Completer<void>();
          final intHit = Completer<void>();
          store.armHoldGetAllSnapshot(intGate, hit: intHit);
          final futA = act.record(
            RecentActivityStore.videoKey(a1),
            RecentActivityStore.videoSignature(a1),
          );
          await intHit.future;

          await act.record(xKey, RecentActivityStore.videoSignature(x45));
          expect(_backendActivitySig(await store.getAll(), x45), '0|x|45000');

          intGate.complete();
          await futA;

          await act.record(
            RecentActivityStore.videoKey(w40),
            RecentActivityStore.videoSignature(w40),
          );
          expect(_backendActivitySig(await store.getAll(), x45), '0|x|45000');
        },
      );
    }
  });

  group(
      'R16 P0-2: Explicit clear/remove interleaved with late snapshot or failed dirty write never resurrects deleted adult history (8 scenarios + 2 R10 controls)',
      () {
    for (final clearViaRemove in const [false, true]) {
      final clearLabel = clearViaRemove ? 'perKeyRemove' : 'prefsClear';

      for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
        test(
          'no-reject: stale snapshot holding [x@30000, adult] released AFTER $clearLabel never resurrects x on loadEntries or subsequent w@40000 ($mode)',
          () async {
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final w40 = _desc(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'WShow',
              epTitle: 'EpW',
              startPositionMs: 40000,
            );

            final store = _R16PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

            await ctrl.recordWatch(x30, isAdult: true);

            // Capture snapshot containing [x@30000] & activity x.
            final extGate = Completer<void>();
            final extHit = Completer<void>();
            final extReload = _startExternalReload(store, mode, extGate, extHit);
            await extHit.future;

            // Explicitly delete via clear() or per-key remove().
            final prefs = await SharedPreferences.getInstance();
            if (clearViaRemove) {
              expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
              expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
            } else {
              expect(await prefs.clear(), isTrue);
            }
            final clearedBackend = await store.getAll();
            expect(_backendRecentList(clearedBackend), isEmpty);
            expect(_backendActivitySig(clearedBackend, x30), isNull);

            // Release stale snapshot -> cache equals lastConfirmedEncoded!
            extGate.complete();
            await extReload;

            final loaded = await ctrl.loadEntries();
            expect(loaded, isEmpty);

            await ctrl.recordWatch(w40);
            final afterW = await store.getAll();
            expect(
              _backendRecentList(afterW)
                  .map((e) => (e['media'] as Map)['ep_id'])
                  .toList(),
              ['w'],
            );
            expect(_backendActivitySig(afterW, x30), isNull);

            final coldStore = _R16PrefsStore(Map<String, Object>.from(afterW));
            _installPrefs(coldStore);
            final cold = await ctrl.loadEntries();
            expect(
              cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
              [('w', 40000)],
            );
          },
        );
      }

      for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
        final rejectLabel =
            rejectKey == _recentListKey ? 'rejectList2nd' : 'rejectActivity2nd';
        test(
          'failed-retry: $rejectLabel then $clearLabel leaves loadEntries/cold empty and writeCounts strictly at 2 with no x resurrection',
          () async {
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final y35 = _desc(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'y',
              title: 'ReviewFilm',
              epTitle: 'EpY',
              startPositionMs: 35000,
            );

            final store = _R16PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

            await ctrl.recordWatch(x30, isAdult: true);
            expect(store.writeCounts[_recentListKey], 1);
            expect(store.writeCounts[_recentActivityKey], 1);

            store.armRejectNext(rejectKey);
            await ctrl.recordWatch(y35);
            expect(store.writeCounts[_recentListKey], 2);
            expect(store.writeCounts[_recentActivityKey], 2);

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
            expect(store.writeCounts[_recentListKey], 2);
            expect(store.writeCounts[_recentActivityKey], 2);

            final postLoad = await store.getAll();
            expect(_backendRecentList(postLoad), isEmpty);
            expect(_backendActivitySig(postLoad, x30), isNull);

            final coldStore = _R16PrefsStore(Map<String, Object>.from(postLoad));
            _installPrefs(coldStore);
            expect(await ctrl.loadEntries(), isEmpty);
          },
        );
      }
    }

    test(
      'control (R10 P1-1): initially empty backend + rejected first recordWatch + reload() still recovers x@20000/true on first loadEntries',
      () async {
        final x20 = _desc(epId: 'x', startPositionMs: 20000);
        for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          store.armRejectNext(rejectKey);
          await ctrl.recordWatch(x20, isAdult: true);

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();

          final loaded = await ctrl.loadEntries();
          expect(loaded.length, 1);
          expect(loaded.single.descriptor.startPositionMs, 20000);
          expect(loaded.single.isAdult, isTrue);

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 20000);
          expect(_backendActivitySig(backend, x20), '0|x|20000');
        }
      },
    );

    test(
      'control (R10 P0-2): non-empty backend x@45000(false) + rejected adult update x@20000(true) + reload() still reconciles and persists 20000/true',
      () async {
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x20 = _desc(epId: 'x', startPositionMs: 20000);
        for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
          final store = _R16PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.recordWatch(x45, isAdult: false);
          store.armRejectNext(rejectKey);
          await ctrl.recordWatch(x20, isAdult: true);

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();

          final loaded = await ctrl.loadEntries();
          expect(loaded.length, 1);
          expect(loaded.single.descriptor.startPositionMs, 20000);
          expect(loaded.single.isAdult, isTrue);

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 20000);
          expect(_backendActivitySig(backend, x20), '0|x|20000');
        }
      },
    );
  });

  group(
      'R16 P1-1: Platform swap + resetStatic() while internal reload is suspended performs strictly 0 writes on new empty or populated backend (6 scenarios)',
      () {
    for (final populatedNew in const [false, true]) {
      final newLabel = populatedNew ? 'populatedW50000' : 'empty';

      for (final entry in const ['persistEntries', 'activityRecord', 'saveWithAdult']) {
        test(
          '$entry paused in internal reload during platform swap to $newLabel writes strictly 0 times to new platform',
          () async {
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final x35 = _desc(epId: 'x', startPositionMs: 35000);
            final w50 = _desc(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'WShow',
              epTitle: 'EpW',
              startPositionMs: 50000,
            );

            final oldStore = _R16PrefsStore({});
            _installPrefs(oldStore);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
            const act = RecentActivityStore();

            await ctrl.recordWatch(x30);
            await LocalHistoryStore.saveWithAdult(x30, isAdult: false);

            // Remove target key on old prefs to guarantee cache divergence.
            final oldPrefs = await SharedPreferences.getInstance();
            if (entry == 'persistEntries') {
              await oldPrefs.remove('cadence_solo_recent_history_v1');
            } else if (entry == 'activityRecord') {
              await oldPrefs.remove('cadence_recent_activity_v1');
            } else {
              await oldPrefs.remove('cadence_solo_last_media');
            }

            final gate = Completer<void>();
            final hit = Completer<void>();
            oldStore.armHoldGetAllSnapshot(gate, hit: hit);

            late final Future<void> oldOp;
            if (entry == 'persistEntries') {
              oldOp = ctrl.persistEntries(const []);
            } else if (entry == 'activityRecord') {
              oldOp = act
                  .record(RecentActivityStore.videoKey(x35), '0|x|35000')
                  .then((_) {});
            } else {
              oldOp = LocalHistoryStore.saveWithAdult(x35, isAdult: false);
            }
            await hit.future;

            // Swap to new platform + resetStatic().
            final newStore = _R16PrefsStore({});
            _installPrefs(newStore);
            if (populatedNew) {
              await ctrl.recordWatch(w50);
              await LocalHistoryStore.saveWithAdult(w50, isAdult: false);
            }
            newStore.resetWriteCounts();

            // Release old suspended reload receipt.
            gate.complete();
            await oldOp;

            expect(newStore.totalWrites, 0);
            final newBackend = await newStore.getAll();
            if (populatedNew) {
              expect(_backendRecentPos(newBackend, 'w'), 50000);
              expect(_backendRecentPos(newBackend, 'x'), isNull);
              expect(_backendActivitySig(newBackend, w50), '0|w|50000');
              expect(_backendActivitySig(newBackend, x35), isNull);
              expect(_backendLastMedia(newBackend)?['ep_id'], 'w');
              expect(_backendLastMedia(newBackend)?['start_position_ms'], 50000);
            } else {
              expect(newBackend, isEmpty);
            }
          },
        );
      }
    }
  });
}
