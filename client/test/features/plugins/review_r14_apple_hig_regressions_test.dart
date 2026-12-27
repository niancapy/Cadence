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

const _repoR14 = 'https://r14-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _R14PrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R14PrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
    holdBeforeWriteHit = hit;
  }

  /// Copies the current backend snapshot immediately inside `getAll()`, then
  /// suspends before returning that OLD snapshot until [gate] completes.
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

void _installPrefs(_R14PrefsStore store) {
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
      repoUrl: _repoR14,
      mediaId: mediaId,
      lineIndex: 0,
      epId: epId,
      title: title,
      episodeTitle: epTitle,
      startPositionMs: startPositionMs,
    );

Map<String, dynamic> _mediaJson({
  required String pluginId,
  required String mediaId,
  required String epId,
  required String title,
  required String epTitle,
  required int startPositionMs,
  bool isAdult = false,
}) =>
    {
      'plugin_id': pluginId,
      'repo_url': _repoR14,
      'media_id': mediaId,
      'line_index': 0,
      'ep_id': epId,
      'title': title,
      'episode_title': epTitle,
      'start_position_ms': startPositionMs,
      'is_adult': isAdult,
    };

Map<String, dynamic> _recentEntryJson({
  required String pluginId,
  required String mediaId,
  required String epId,
  required String title,
  required String epTitle,
  required int startPositionMs,
  required int updatedAtMs,
  int durationMs = 300000,
  bool isAdult = false,
}) =>
    {
      'media': {
        'plugin_id': pluginId,
        'repo_url': _repoR14,
        'media_id': mediaId,
        'line_index': 0,
        'ep_id': epId,
        'title': title,
        'episode_title': epTitle,
        'start_position_ms': startPositionMs,
      },
      'duration_ms': durationMs,
      'updated_at_ms': updatedAtMs,
      'is_adult': isAdult,
    };

List<Map<String, dynamic>> _backendRecentList(Map<String, Object> backend) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return const [];
  return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
}

Map<String, dynamic>? _backendRecentEntry(
  Map<String, Object> backend,
  String epId,
) {
  for (final item in _backendRecentList(backend)) {
    final media = item['media'] as Map<String, dynamic>?;
    if (media?['ep_id'] == epId) return item;
  }
  return null;
}

int? _backendRecentPos(Map<String, Object> backend, String epId) {
  final entry = _backendRecentEntry(backend, epId);
  return ((entry?['media'] as Map<String, dynamic>?)?['start_position_ms']
          as num?)
      ?.toInt();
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
  _R14PrefsStore store,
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
      'R14 P0-1: Single unified ticket formula prevents double-counting across syncSingle, record, syncBatchOrdered, and recordWatch',
      () {
    test(
      'clock +60s ahead & missing last_media: two open->save->loadEntries rounds (45s->47s->50s) -> explicit x@0 -> x@3000 -> switch y@0 (prev x@3000) -> y@10000 cold-reads [y@10000, x@3000]',
      () async {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 60000;
        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x47 = _desc(epId: 'x', startPositionMs: 47000);
        final x50 = _desc(epId: 'x', startPositionMs: 50000);
        final x0 = _desc(epId: 'x', startPositionMs: 0);
        final x3 = _desc(epId: 'x', startPositionMs: 3000);
        final y0 = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 0);
        final y10 = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 10000);

        final store = _R14PrefsStore({
          _recentListKey: jsonEncode([
            _recentEntryJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 45000,
              updatedAtMs: futureTs,
            ),
          ]),
          _recentActivityKey: jsonEncode({
            RecentActivityStore.videoKey(x45): {
              'ts': futureTs,
              'sig': '0|x|45000',
            },
          }),
        });
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.loadEntries();

        // Round 1: open x@45000 -> save x@47000 -> refresh
        await ctrl.recordWatch(x45);
        await LocalHistoryStore.saveWithAdult(x47, isAdult: false);
        await ctrl.loadEntries();

        // Round 2: open x@47000 -> save x@50000 -> refresh
        await ctrl.recordWatch(x47);
        await LocalHistoryStore.saveWithAdult(x50, isAdult: false);
        await ctrl.loadEntries();

        // Explicit reselect x@0 -> advance to x@3000 -> switch to y@0 (prev x@3000) -> save y@10000 -> refresh
        final afterReselect = await ctrl.recordWatch(x0);
        expect(afterReselect.first.descriptor.startPositionMs, 0);
        await LocalHistoryStore.saveWithAdult(x3, isAdult: false);

        final afterSwitch = await ctrl.recordWatch(y0, previousMedia: x3);
        expect(
          afterSwitch.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
          [('y', 0), ('x', 3000)],
        );
        await LocalHistoryStore.saveWithAdult(y10, isAdult: false);
        await ctrl.loadEntries();

        final snapshot = await store.getAll();
        expect(_backendRecentPos(snapshot, 'y'), 10000);
        expect(_backendRecentPos(snapshot, 'x'), 3000);

        final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final cold = await ctrl.loadEntries();
        expect(
          cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
          [('y', 10000), ('x', 3000)],
        );
      },
    );

    test(
      'no clock skew: syncBatchOrdered of 100 comics avoids quadratic inflation (+5050ms) and keeps subsequent two-round video refresh + reselect + switch at [y@10000, x@3000]',
      () async {
        final store = _R14PrefsStore({});
        _installPrefs(store);
        const act = RecentActivityStore();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        final comics = [
          for (var i = 0; i < 100; i++)
            (key: 'c:comic|$_repoR14|b$i', signature: 'ch1|$i|0.0000|1'),
        ];
        final batchTs = await act.syncBatchOrdered(comics);
        final newestComicTs = batchTs[comics.first.key]!;
        final oldestComicTs = batchTs[comics.last.key]!;
        // Spread across 100 comics must be strictly linear (~99ms), never quadratic (~5050ms).
        expect(newestComicTs - oldestComicTs, 99);

        final x45 = _desc(epId: 'x', startPositionMs: 45000);
        final x47 = _desc(epId: 'x', startPositionMs: 47000);
        final x50 = _desc(epId: 'x', startPositionMs: 50000);
        final x0 = _desc(epId: 'x', startPositionMs: 0);
        final x3 = _desc(epId: 'x', startPositionMs: 3000);
        final y0 = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 0);
        final y10 = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 10000);

        await ctrl.recordWatch(x45);
        await LocalHistoryStore.saveWithAdult(x47, isAdult: false);
        await ctrl.loadEntries();

        await ctrl.recordWatch(x47);
        await LocalHistoryStore.saveWithAdult(x50, isAdult: false);
        await ctrl.loadEntries();

        await ctrl.recordWatch(x0);
        await LocalHistoryStore.saveWithAdult(x3, isAdult: false);
        await ctrl.recordWatch(y0, previousMedia: x3);
        await LocalHistoryStore.saveWithAdult(y10, isAdult: false);
        await ctrl.loadEntries();

        final snapshot = await store.getAll();
        final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final cold = await ctrl.loadEntries();
        expect(
          cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
          [('y', 10000), ('x', 3000)],
        );
      },
    );

    test(
      'cross-media ordering: after syncBatchOrdered of 100 comics + reading a comic + 500ms delay, opened video ranks strictly AFTER comic',
      () async {
        final store = _R14PrefsStore({});
        _installPrefs(store);
        const act = RecentActivityStore();
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        final comics = [
          for (var i = 0; i < 100; i++)
            (key: 'c:comic|$_repoR14|b$i', signature: 'ch1|$i|0.0000|1'),
        ];
        await act.syncBatchOrdered(comics);
        final readComicKey = comics[10].key;
        final comicTs = await act.record(readComicKey, 'ch2|3|0.5000|2');

        await Future<void>.delayed(const Duration(milliseconds: 500));

        final vid = _desc(epId: 'x', startPositionMs: 1000);
        final list = await ctrl.recordWatch(vid);
        final videoTs = list.first.updatedAtMs;

        expect(videoTs, greaterThan(comicTs));
        expect(videoTs - comicTs, greaterThanOrEqualTo(400));

        // Verify persisted backend preserves the same ordering on cold read.
        final snapshot = await store.getAll();
        final persistedVideoTs =
            _backendActivityTs(snapshot, RecentActivityStore.videoKey(vid))!;
        final persistedComicTs = _backendActivityTs(snapshot, readComicKey)!;
        expect(persistedVideoTs, greaterThan(persistedComicTs));
      },
    );

    for (final rounds in const [1, 2, 3]) {
      test(
        'after $rounds exit-refresh rounds under +60s clock skew, backward seek x@3000 then independent w@40000 cold-reads [w@40000, x@3000]',
        () async {
          final futureTs = DateTime.now().millisecondsSinceEpoch + 60000;
          final store = _R14PrefsStore({
            _recentListKey: jsonEncode([
              _recentEntryJson(
                pluginId: 'film',
                mediaId: 'mx',
                epId: 'x',
                title: 'ReviewFilm',
                epTitle: 'EpX',
                startPositionMs: 45000,
                updatedAtMs: futureTs,
              ),
            ]),
            _recentActivityKey: jsonEncode({
              RecentActivityStore.videoKey(_desc()): {
                'ts': futureTs,
                'sig': '0|x|45000',
              },
            }),
          });
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          await ctrl.loadEntries();
          for (var r = 1; r <= rounds; r++) {
            final saved = _desc(epId: 'x', startPositionMs: 45000 + r * 2000);
            await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 45000 + (r - 1) * 2000));
            await LocalHistoryStore.saveWithAdult(saved, isAdult: false);
            await ctrl.loadEntries();
          }

          await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 3000));
          final wDesc = _desc(
            pluginId: 'other',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );
          await ctrl.recordWatch(wDesc);
          await LocalHistoryStore.saveWithAdult(wDesc, isAdult: false);

          final snapshot = await store.getAll();
          final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();

          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 3000)],
          );
          expect(_backendActivitySig(snapshot, _desc()), '0|x|3000');
        },
      );
    }

    test(
      'control: held previousMedia receipt A still cannot roll back subsequent updates after refresh rounds',
      () async {
        final store = _R14PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 1000));
        await LocalHistoryStore.saveWithAdult(
          _desc(epId: 'x', startPositionMs: 2000),
          isAdult: false,
        );
        await ctrl.loadEntries();

        final gateW = Completer<void>();
        final hitW = Completer<void>();
        store.armHoldBeforeWrite(_recentActivityKey, gateW, hit: hitW);
        final futA = ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 10000),
          previousMedia: _desc(epId: 'w', epTitle: 'EpW', startPositionMs: 5000),
        );
        await hitW.future;

        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 30000),
          isAdult: true,
        );
        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 3000),
          isAdult: false,
        );
        await LocalHistoryStore.saveWithAdult(
          _desc(epId: 'x', startPositionMs: 3000),
          isAdult: true,
        );

        gateW.complete();
        await futA;

        final snapshot = await store.getAll();
        final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final cold = await ctrl.loadEntries();
        final xEntry = cold.firstWhere((e) => e.descriptor.epId == 'x');
        expect(xEntry.descriptor.startPositionMs, 3000);
        expect(xEntry.isAdult, isTrue);
        expect(_backendActivitySig(snapshot, _desc()), '0|x|3000');
      },
    );
  });

  group(
      'R14 P0-2: Late-returning prefs.reload() snapshot (completing AFTER setString receipt) cannot erase or revert confirmed writes',
      () {
    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      test(
        'base@12000 + held x@30000(adult) + late-returning $mode -> release x -> release reload -> independent w@40000 cold-reads [w@40000, x@30000(adult), base@12000]',
        () async {
          final xDesc = _desc(epId: 'x', startPositionMs: 30000);
          final wDesc = _desc(
            pluginId: 'other1',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );
          final store = _R14PrefsStore({
            _lastMediaKey: jsonEncode(
              _mediaJson(
                pluginId: 'other0',
                mediaId: 'mbase',
                epId: 'base',
                title: 'BaseShow',
                epTitle: 'EpBase',
                startPositionMs: 12000,
              ),
            ),
            _recentListKey: jsonEncode([
              _recentEntryJson(
                pluginId: 'other0',
                mediaId: 'mbase',
                epId: 'base',
                title: 'BaseShow',
                epTitle: 'EpBase',
                startPositionMs: 12000,
                updatedAtMs: 1000,
              ),
            ]),
          });
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          // 1. Hold x@30000 before backend list write.
          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(xDesc, isAdult: true);
          await hitX.future;
          await LocalHistoryStore.saveWithAdult(xDesc, isAdult: true);

          // 2. Start reload() and capture OLD getAll snapshot, then HOLD reload return!
          final gateGetAll = Completer<void>();
          final hitGetAll = Completer<void>();
          final futReload = _startLateReload(store, mode, gateGetAll, hitGetAll);
          await hitGetAll.future;

          // 3. Release x write and wait for recordWatch to finish cleanly.
          gateX.complete();
          await futX;
          final midBackend = await store.getAll();
          expect(_backendRecentPos(midBackend, 'x'), 30000);

          // 4. NOW release the stale getAll snapshot so reload() overwrites prefs cache AFTER receipt!
          gateGetAll.complete();
          await futReload;

          // 5. Record independent show w without previousMedia -> cold rebuild must keep x=30000!
          await ctrl.recordWatch(wDesc);
          await LocalHistoryStore.saveWithAdult(wDesc, isAdult: false);

          final snapshot = await store.getAll();
          final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 30000), ('base', 12000)],
          );
          expect(cold[1].isAdult, isTrue);
        },
      );

      test(
        'empty list + held x@30000 + late-returning $mode -> first loadEntries returns [x@30000] and subsequent w retains [w, x]',
        () async {
          final xDesc = _desc(epId: 'x', startPositionMs: 30000);
          final wDesc = _desc(
            pluginId: 'other1',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );
          final store = _R14PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(xDesc);
          await hitX.future;

          final gateGetAll = Completer<void>();
          final hitGetAll = Completer<void>();
          final futReload = _startLateReload(store, mode, gateGetAll, hitGetAll);
          await hitGetAll.future;

          gateX.complete();
          await futX;

          gateGetAll.complete();
          await futReload;

          final immediate = await ctrl.loadEntries();
          expect(
            immediate.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('x', 30000)],
          );

          await ctrl.recordWatch(wDesc);
          final snapshot = await store.getAll();
          final coldStore = _R14PrefsStore(Map<String, Object>.from(snapshot));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000), ('x', 30000)],
          );
        },
      );

      for (final isAdult in const [false, true]) {
        test(
          'seeded x=5000 updated to x=30000 (isAdult=$isAdult) + late-returning $mode -> first loadEntries immediately returns 30000 with isAdult preserved',
          () async {
            final store = _R14PrefsStore({
              _recentListKey: jsonEncode([
                _recentEntryJson(
                  pluginId: 'film',
                  mediaId: 'mx',
                  epId: 'x',
                  title: 'ReviewFilm',
                  epTitle: 'EpX',
                  startPositionMs: 5000,
                  updatedAtMs: 1000,
                  isAdult: isAdult,
                ),
              ]),
            });
            _installPrefs(store);
            const ctrl =
                SoloHistoryController(historyStore: LocalHistoryStore());

            final gateX = Completer<void>();
            final hitX = Completer<void>();
            store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
            final futX = ctrl.recordWatch(
              _desc(epId: 'x', startPositionMs: 30000),
              isAdult: isAdult,
            );
            await hitX.future;

            final gateGetAll = Completer<void>();
            final hitGetAll = Completer<void>();
            final futReload =
                _startLateReload(store, mode, gateGetAll, hitGetAll);
            await hitGetAll.future;

            gateX.complete();
            await futX;

            gateGetAll.complete();
            await futReload;

            final immediate = await ctrl.loadEntries();
            expect(immediate.length, 1);
            expect(immediate.first.descriptor.startPositionMs, 30000);
            expect(immediate.first.isAdult, isAdult);
          },
        );
      }

      test(
        'activity key: held x@30000 + late-returning $mode -> subsequent syncSingle & record(w@40000) preserve both 0|x|30000 and 0|w|40000',
        () async {
          final xDesc = _desc(epId: 'x', startPositionMs: 30000);
          final wDesc = _desc(
            pluginId: 'other1',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );
          final store = _R14PrefsStore({});
          _installPrefs(store);
          const act = RecentActivityStore();

          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentActivityKey, gateX, hit: hitX);
          final futX = act.record(
            RecentActivityStore.videoKey(xDesc),
            RecentActivityStore.videoSignature(xDesc),
          );
          await hitX.future;

          final gateGetAll = Completer<void>();
          final hitGetAll = Completer<void>();
          final futReload = _startLateReload(store, mode, gateGetAll, hitGetAll);
          await hitGetAll.future;

          gateX.complete();
          await futX;

          gateGetAll.complete();
          await futReload;

          await act.record(
            RecentActivityStore.videoKey(wDesc),
            RecentActivityStore.videoSignature(wDesc),
          );

          final snapshot = await store.getAll();
          expect(_backendActivitySig(snapshot, xDesc), '0|x|30000');
          expect(_backendActivitySig(snapshot, wDesc), '0|w|40000');
        },
      );
    }

    test(
      'control: swapping platform store & resetStatic() isolates lastConfirmed with 0 extra writes to new backend',
      () async {
        final oldStore = _R14PrefsStore({});
        _installPrefs(oldStore);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 30000));

        // Swap to a brand-new empty backend and resetStatic().
        final newEmptyStore = _R14PrefsStore({});
        _installPrefs(newEmptyStore);
        final emptyLoaded = await ctrl.loadEntries();
        expect(emptyLoaded, isEmpty);
        expect(newEmptyStore.writeCounts[_recentListKey] ?? 0, 0);
        expect(newEmptyStore.writeCounts[_recentActivityKey] ?? 0, 0);

        // Swap to a brand-new populated backend with w=50000.
        final newPopStore = _R14PrefsStore({
          _recentListKey: jsonEncode([
            _recentEntryJson(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'NewShow',
              epTitle: 'EpW',
              startPositionMs: 50000,
              updatedAtMs: 500,
            ),
          ]),
        });
        _installPrefs(newPopStore);
        final popLoaded = await ctrl.loadEntries();
        expect(popLoaded.map((e) => e.descriptor.epId).toList(), ['w']);
        expect(newPopStore.writeCounts[_recentListKey] ?? 0, 0);
        expect(newPopStore.writeCounts[_recentActivityKey] ?? 0, 0);
      },
    );
  });
}
