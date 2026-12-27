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

const _repoR13 = 'https://r13-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _R13PrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R13PrefsStore(super.data) : super.withData();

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

void _installPrefs(_R13PrefsStore store) {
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
      repoUrl: _repoR13,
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
      'repo_url': _repoR13,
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
        'repo_url': _repoR13,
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

Future<void> _triggerReload(_R13PrefsStore store, String mode) async {
  if (mode == 'directReload') {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
  } else {
    store.armRejectNext(_videoPrefsKey);
    var threw = false;
    try {
      await const VideoPreferencesStore().save(
        const VideoPreferences(defaultSpeed: 1.5),
      );
    } on StateError {
      threw = true;
    }
    expect(threw, isTrue);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R13 P0-1: Cold start missing last_media with future-skewed persisted timestamps hydrates clock floor across both keys',
      () {
    test(
      'full 10-entry list skewed +60s ahead (no last_media) -> loadEntries -> recordWatch(y@3000) -> recordWatch(z@7000) retains [z, y, x, e1..e7] and updates activity',
      () async {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 60000;
        final xDesc = _desc(epId: 'x', epTitle: 'EpX', startPositionMs: 45000);
        final yDesc = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 3000);
        final zDesc = _desc(
          pluginId: 'other',
          mediaId: 'mz',
          epId: 'z',
          title: 'ZShow',
          epTitle: 'EpZ',
          startPositionMs: 7000,
        );

        final seededList = [
          _recentEntryJson(
            pluginId: 'film',
            mediaId: 'mx',
            epId: 'x',
            title: 'ReviewFilm',
            epTitle: 'EpX',
            startPositionMs: 45000,
            updatedAtMs: futureTs,
          ),
          for (var i = 1; i <= 9; i++)
            _recentEntryJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'e$i',
              title: 'ReviewFilm',
              epTitle: 'Ep$i',
              startPositionMs: i * 1000,
              updatedAtMs: futureTs - i,
            ),
        ];
        final seededActivity = {
          RecentActivityStore.videoKey(xDesc): {
            'ts': futureTs,
            'sig': '0|x|45000',
          },
        };

        final store = _R13PrefsStore({
          _recentListKey: jsonEncode(seededList),
          _recentActivityKey: jsonEncode(seededActivity),
        });
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        final initial = await ctrl.loadEntries();
        expect(initial.length, 10);

        final afterY = await ctrl.recordWatch(yDesc);
        expect(afterY.first.descriptor.epId, 'y');
        await LocalHistoryStore.saveWithAdult(yDesc, isAdult: false);

        await ctrl.recordWatch(zDesc);
        await LocalHistoryStore.saveWithAdult(zDesc, isAdult: false);

        final snapshot = await store.getAll();
        final coldStore = _R13PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final coldEntries = await ctrl.loadEntries();

        expect(
          coldEntries.map((e) => e.descriptor.epId).toList(),
          ['z', 'y', 'x', 'e1', 'e2', 'e3', 'e4', 'e5', 'e6', 'e7'],
        );
        expect(_backendActivitySig(snapshot, yDesc), '0|y|3000');
        expect(_backendActivitySig(snapshot, zDesc), '0|z|7000');
      },
    );

    test(
      'single x=45000 skewed +120s ahead (no last_media) -> same-episode backward seek x@3000 -> z@7000 preserves x=3000 and activity 0|x|3000',
      () async {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 120000;
        final xOld = _desc(epId: 'x', startPositionMs: 45000);
        final xBack = _desc(epId: 'x', startPositionMs: 3000);
        final zDesc = _desc(
          pluginId: 'other',
          mediaId: 'mz',
          epId: 'z',
          title: 'ZShow',
          epTitle: 'EpZ',
          startPositionMs: 7000,
        );

        final store = _R13PrefsStore({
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
            RecentActivityStore.videoKey(xOld): {
              'ts': futureTs,
              'sig': '0|x|45000',
            },
          }),
        });
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(xBack);
        await ctrl.recordWatch(zDesc);
        await LocalHistoryStore.saveWithAdult(zDesc, isAdult: false);

        final snapshot = await store.getAll();
        final coldStore = _R13PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final loaded = await ctrl.loadEntries();

        expect(loaded.map((e) => e.descriptor.epId).toList(), ['z', 'x']);
        expect(loaded[0].descriptor.startPositionMs, 7000);
        expect(loaded[1].descriptor.startPositionMs, 3000);
        expect(_backendActivitySig(snapshot, xBack), '0|x|3000');
      },
    );

    test(
      'single x=45000 skewed +240s ahead (no last_media) -> same-show y@3000 -> z@7000 ranks y ahead of x and updates activity to 0|y|3000',
      () async {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 240000;
        final xOld = _desc(epId: 'x', startPositionMs: 45000);
        final yDesc = _desc(epId: 'y', epTitle: 'EpY', startPositionMs: 3000);
        final zDesc = _desc(
          pluginId: 'other',
          mediaId: 'mz',
          epId: 'z',
          title: 'ZShow',
          epTitle: 'EpZ',
          startPositionMs: 7000,
        );

        final store = _R13PrefsStore({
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
            RecentActivityStore.videoKey(xOld): {
              'ts': futureTs,
              'sig': '0|x|45000',
            },
          }),
        });
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        await ctrl.recordWatch(yDesc);
        await ctrl.recordWatch(zDesc);
        await LocalHistoryStore.saveWithAdult(zDesc, isAdult: false);

        final snapshot = await store.getAll();
        final coldStore = _R13PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final loaded = await ctrl.loadEntries();

        expect(loaded.map((e) => e.descriptor.epId).toList(), ['z', 'y', 'x']);
        expect(_backendActivitySig(snapshot, yDesc), '0|y|3000');
      },
    );

    test(
      'control: under +120s clock skew, held previousMedia receipt A still cannot roll back subsequent B(20000)->C(3000) or concurrent dedup',
      () async {
        final futureTs = DateTime.now().millisecondsSinceEpoch + 120000;
        final store = _R13PrefsStore({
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

        final gateW = Completer<void>();
        final hitW = Completer<void>();
        store.armHoldBeforeWrite(_recentActivityKey, gateW, hit: hitW);
        final futA = ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 10000),
          previousMedia: _desc(epId: 'w', epTitle: 'EpW', startPositionMs: 5000),
        );
        await hitW.future;

        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 20000),
          isAdult: true,
        );
        await ctrl.recordWatch(
          _desc(epId: 'x', startPositionMs: 3000),
          isAdult: false,
        );

        gateW.complete();
        await futA;

        final snapshot = await store.getAll();
        final coldStore = _R13PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final loaded = await ctrl.loadEntries();
        final xEntry = loaded.firstWhere((e) => e.descriptor.epId == 'x');
        expect(xEntry.descriptor.startPositionMs, 3000);
        expect(xEntry.isAdult, isTrue);
        expect(_backendActivitySig(snapshot, _desc()), '0|x|3000');
      },
    );
  });

  group(
      'R13 P0-2: In-flight prefs.reload() or VideoPreferencesStore.save(false) cache rollback self-heals on write completion',
      () {
    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      test(
        'base@12000 + held recordWatch(x@30000) + $mode -> release x -> independent recordWatch(w@40000) retains [w, x=30000, base=12000]',
        () async {
          final baseDesc = _desc(
            pluginId: 'other0',
            mediaId: 'mbase',
            epId: 'base',
            title: 'BaseShow',
            epTitle: 'EpBase',
            startPositionMs: 12000,
          );
          final xDesc = _desc(
            pluginId: 'film',
            mediaId: 'mx',
            epId: 'x',
            title: 'ReviewFilm',
            epTitle: 'EpX',
            startPositionMs: 30000,
          );
          final wDesc = _desc(
            pluginId: 'other1',
            mediaId: 'mw',
            epId: 'w',
            title: 'WShow',
            epTitle: 'EpW',
            startPositionMs: 40000,
          );

          final store = _R13PrefsStore({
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

          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(xDesc);
          await hitX.future;
          await LocalHistoryStore.saveWithAdult(xDesc, isAdult: false);

          // Roll back in-memory SharedPreferences cache while x's list write is in flight.
          await _triggerReload(store, mode);

          // Let x's list write succeed on the real backend.
          gateX.complete();
          await futX;

          final midBackend = await store.getAll();
          expect(_backendRecentPos(midBackend, 'x'), 30000);

          // Now record an independent show w without previousMedia.
          await ctrl.recordWatch(wDesc);
          await LocalHistoryStore.saveWithAdult(wDesc, isAdult: false);

          final snapshot = await store.getAll();
          final coldStore = _R13PrefsStore(Map<String, Object>.from(snapshot));
          _installPrefs(coldStore);
          final loaded = await ctrl.loadEntries();

          expect(
            loaded.map((e) => e.descriptor.epId).toList(),
            ['w', 'x', 'base'],
          );
          expect(loaded[0].descriptor.startPositionMs, 40000);
          expect(loaded[1].descriptor.startPositionMs, 30000);
          expect(loaded[2].descriptor.startPositionMs, 12000);
          expect(baseDesc.epId, 'base');
        },
      );

      test(
        'empty list + held recordWatch(x@30000) + $mode -> release x -> first loadEntries returns [x=30000] and subsequent w retains [w, x]',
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

          final store = _R13PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          final gateX = Completer<void>();
          final hitX = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateX, hit: hitX);
          final futX = ctrl.recordWatch(xDesc);
          await hitX.future;

          await _triggerReload(store, mode);

          gateX.complete();
          await futX;

          final immediate = await ctrl.loadEntries();
          expect(immediate.map((e) => e.descriptor.epId).toList(), ['x']);
          expect(immediate.first.descriptor.startPositionMs, 30000);

          await ctrl.recordWatch(wDesc);
          final snapshot = await store.getAll();
          expect(
            _backendRecentList(snapshot)
                .map((e) => (e['media'] as Map)['ep_id'])
                .toList(),
            ['w', 'x'],
          );
          expect(_backendRecentPos(snapshot, 'x'), 30000);
        },
      );

      for (final isAdult in const [false, true]) {
        test(
          'seeded x=5000 updated to x=30000 (isAdult=$isAdult) + $mode -> first loadEntries immediately returns 30000 with isAdult preserved',
          () async {
            final store = _R13PrefsStore({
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

            await _triggerReload(store, mode);

            gateX.complete();
            await futX;

            final immediate = await ctrl.loadEntries();
            expect(immediate.length, 1);
            expect(immediate.first.descriptor.startPositionMs, 30000);
            expect(immediate.first.isAdult, isAdult);
          },
        );
      }

      test(
        'activity key held write + $mode -> release x@30000 -> subsequent w@40000 preserves both activity signatures in cache and backend',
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
          final store = _R13PrefsStore({});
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

          await _triggerReload(store, mode);

          gateX.complete();
          await futX;

          // Verify same-instance cache is immediately consistent with backend.
          final cachedRaw = (await SharedPreferences.getInstance())
              .getString('cadence_recent_activity_v1');
          expect(cachedRaw, contains('0|x|30000'));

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
  });
}
