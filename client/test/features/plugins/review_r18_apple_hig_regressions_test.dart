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

const _repoR18 = 'https://r18-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _comicLibraryKey = 'flutter.cadence_comic_library';

class _R18PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R18PrefsStore(super.data) : super.withData();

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

void _installPrefs(_R18PrefsStore store) {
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
      repoUrl: _repoR18,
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
        repoUrl: _repoR18,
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
  _R18PrefsStore store,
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
      'R18 P0-1 (Parts 2 & 3): External stale snapshot matching lastConfirmedEncoded after clear/remove never resurrects history on direct recordWatch or triggers auto-resume on loadRecord + openAndPlaySolo (8 scenarios)',
      () {
    for (final mode in const ['directReload', 'videoPrefsSaveFalse']) {
      for (final clearViaRemove in const [false, true]) {
        final clearLabel = clearViaRemove ? 'perKeyRemove' : 'prefsClear';

        test(
          'Part 2 ($mode, $clearLabel): direct recordWatch(w@40000) without prior loadEntries keeps only [w@40000] and no x activity sig',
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

            final store = _R18PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

            await ctrl.recordWatch(x30, isAdult: true);

            final extGate = Completer<void>();
            final extHit = Completer<void>();
            final extReload = _startExternalReload(store, mode, extGate, extHit);
            await extHit.future;

            final prefs = await SharedPreferences.getInstance();
            if (clearViaRemove) {
              expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
              expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
            } else {
              expect(await prefs.clear(), isTrue);
            }
            expect(_backendRecentList(await store.getAll()), isEmpty);

            // Release stale snapshot -> cache equals lastConfirmedEncoded!
            extGate.complete();
            await extReload;
            expect(_backendRecentList(await store.getAll()), isEmpty);

            // Direct recordWatch(w@40000) WITHOUT calling loadEntries() first!
            await ctrl.recordWatch(w40);

            final backend = await store.getAll();
            expect(
              _backendRecentList(backend)
                  .map((e) => (e['media'] as Map)['ep_id'])
                  .toList(),
              ['w'],
            );
            expect(_backendActivitySig(backend, x30), isNull);

            final coldStore = _R18PrefsStore(Map<String, Object>.from(backend));
            _installPrefs(coldStore);
            final cold = await ctrl.loadEntries();
            expect(
              cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
              [('w', 40000)],
            );
          },
        );

        test(
          'Part 3 ($mode, $clearLabel): single-key deleted + stale snapshot -> loadRecord() & openAndPlaySolo(x@0) return [null, 0, 0]',
          () async {
            final x45 = _desc(epId: 'x', startPositionMs: 45000);
            final x0 = _desc(epId: 'x', startPositionMs: 0);

            final store = _R18PrefsStore({});
            _installPrefs(store);

            await LocalHistoryStore.saveWithAdult(x45, isAdult: false);

            final extGate = Completer<void>();
            final extHit = Completer<void>();
            final extReload = _startExternalReload(store, mode, extGate, extHit);
            await extHit.future;

            final prefs = await SharedPreferences.getInstance();
            if (clearViaRemove) {
              expect(await prefs.remove('cadence_solo_last_media'), isTrue);
            } else {
              expect(await prefs.clear(), isTrue);
            }
            expect((await store.getAll()).containsKey(_lastMediaKey), isFalse);

            extGate.complete();
            await extReload;
            expect((await store.getAll()).containsKey(_lastMediaKey), isFalse);

            final rec = await LocalHistoryStore.loadRecord();
            final player = FakePlayer(position: Duration.zero);
            final local = createTestLocalPlayer(player: player);
            addTearDown(() async {
              local.dispose();
              await player.dispose();
            });
            await local.openAndPlaySolo(x0);

            expect(
              [
                rec?.media.startPositionMs,
                local.currentMedia?.startPositionMs,
                player.state.position.inMilliseconds,
              ],
              [null, 0, 0],
            );
          },
        );
      }
    }

    for (final divergedCache in const [false, true]) {
      final label = divergedCache ? 'divergedCache' : 'cleanCache';
      test(
        'coordinated clearHistory during paused recordWatch(w@40000) internal getAll never resurrects x@30000/true ($label)',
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

          final store = _R18PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

          if (divergedCache) {
            await ctrl.recordWatch(x5);
            final extGate = Completer<void>();
            final extHit = Completer<void>();
            final extReload =
                _startExternalReload(store, 'directReload', extGate, extHit);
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

          await SoloHistoryController.clearHistory();
          expect(_backendRecentList(await store.getAll()), isEmpty);
          expect(_backendActivitySig(await store.getAll(), x30), isNull);

          intGate.complete();
          await futW;

          final backend = await store.getAll();
          expect(
            _backendRecentList(backend)
                .map((e) => (e['media'] as Map)['ep_id'])
                .toList(),
            ['w'],
          );
          expect(_backendActivitySig(backend, x30), isNull);

          final coldStore = _R18PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000)],
          );
        },
      );
    }
  });

  group(
      'R18 P0-2: Explicit clear/remove followed by unrelated in-flight VideoPreferencesStore.save never resurrects deleted history or single key (10 scenarios + 2 controls)',
      () {
    for (final clearViaRemove in const [false, true]) {
      final clearLabel = clearViaRemove ? 'perKeyRemove' : 'prefsClear';

      test(
        '$clearLabel + in-flight videoPrefs -> recordWatch(w@40000) keeps only [w@40000] and no x sig',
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

          final store = _R18PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const vPrefs = VideoPreferencesStore();

          await ctrl.recordWatch(x30, isAdult: true);
          final prefs = await SharedPreferences.getInstance();
          if (clearViaRemove) {
            expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
            expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
          } else {
            expect(await prefs.clear(), isTrue);
          }

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          final res = await ctrl.recordWatch(w40);
          vGate.complete();
          await futV;

          expect(res.map((e) => e.descriptor.epId).toList(), ['w']);
          final backend = await store.getAll();
          expect(
            _backendRecentList(backend)
                .map((e) => (e['media'] as Map)['ep_id'])
                .toList(),
            ['w'],
          );
          expect(_backendActivitySig(backend, x30), isNull);

          final coldStore = _R18PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final cold = await ctrl.loadEntries();
          expect(
            cold.map((e) => (e.descriptor.epId, e.descriptor.startPositionMs)).toList(),
            [('w', 40000)],
          );
        },
      );

      test(
        '$clearLabel + in-flight videoPrefs -> loadEntries() returns [] with 0 writes',
        () async {
          final x30 = _desc(epId: 'x', startPositionMs: 30000);
          final store = _R18PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          const vPrefs = VideoPreferencesStore();

          await ctrl.recordWatch(x30, isAdult: true);
          final prefs = await SharedPreferences.getInstance();
          if (clearViaRemove) {
            expect(await prefs.remove('cadence_solo_recent_history_v1'), isTrue);
            expect(await prefs.remove('cadence_recent_activity_v1'), isTrue);
          } else {
            expect(await prefs.clear(), isTrue);
          }

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          final loaded = await ctrl.loadEntries();
          vGate.complete();
          await futV;

          expect(loaded, isEmpty);
          expect(store.writeCounts[_recentListKey], 1);
          expect(store.writeCounts[_recentActivityKey], 1);
        },
      );

      test(
        '$clearLabel + in-flight videoPrefs -> loadRecord() returns null after single-key deletion',
        () async {
          final x45 = _desc(epId: 'x', startPositionMs: 45000);
          final store = _R18PrefsStore({});
          _installPrefs(store);
          const vPrefs = VideoPreferencesStore();

          await LocalHistoryStore.saveWithAdult(x45, isAdult: false);
          final prefs = await SharedPreferences.getInstance();
          if (clearViaRemove) {
            expect(await prefs.remove('cadence_solo_last_media'), isTrue);
          } else {
            expect(await prefs.clear(), isTrue);
          }

          final vGate = Completer<void>();
          final vHit = Completer<void>();
          store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
          final futV = vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          );
          await vHit.future;

          final rec = await LocalHistoryStore.loadRecord();
          vGate.complete();
          await futV;

          expect(rec, isNull);
          expect((await store.getAll()).containsKey(_lastMediaKey), isFalse);
        },
      );

      for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
        final rejectLabel =
            rejectKey == _recentListKey ? 'rejectFirstList' : 'rejectFirstActivity';
        test(
          '$rejectLabel + $clearLabel + in-flight videoPrefs -> loadEntries() returns [], cold [], writeCounts stay 1/1',
          () async {
            final x30 = _desc(epId: 'x', startPositionMs: 30000);
            final store = _R18PrefsStore({});
            _installPrefs(store);
            const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
            const vPrefs = VideoPreferencesStore();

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

            final vGate = Completer<void>();
            final vHit = Completer<void>();
            store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
            final futV = vPrefs.save(
              const VideoPreferences(
                defaultSpeed: 1.5,
                rememberSoloProgress: false,
              ),
            );
            await vHit.future;

            final loaded = await ctrl.loadEntries();
            vGate.complete();
            await futV;

            expect(loaded, isEmpty);
            expect(store.writeCounts[_recentListKey], 1);
            expect(store.writeCounts[_recentActivityKey], 1);

            final backend = await store.getAll();
            expect(_backendRecentList(backend), isEmpty);
            expect(_backendActivitySig(backend, x30), isNull);

            final coldStore = _R18PrefsStore(Map<String, Object>.from(backend));
            _installPrefs(coldStore);
            expect(await ctrl.loadEntries(), isEmpty);
          },
        );
      }
    }

    test(
      'control (R17 P0-1): stale non-null snapshot + x@45000/true + in-flight videoPrefs still preserves x@45000/true on recordWatch(w)',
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

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(base5);

        final extGate = Completer<void>();
        final extHit = Completer<void>();
        final extReload =
            _startExternalReload(store, 'directReload', extGate, extHit);
        await extHit.future;

        await ctrl.recordWatch(x45, isAdult: true);

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        extGate.complete();
        await extReload;

        await ctrl.recordWatch(w40);
        vGate.complete();
        await futV;

        final backend = await store.getAll();
        expect(_backendRecentPos(backend, 'x'), 45000);
        expect(_backendActivitySig(backend, x45), '0|x|45000');
      },
    );

    test(
      'control (R10 P1-1): empty-backend first list reject + plain reload (NO clear) still recovers x@30000/true',
      () async {
        final x30 = _desc(epId: 'x', startPositionMs: 30000);
        final store = _R18PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        store.armRejectNext(_recentListKey);
        await ctrl.recordWatch(x30, isAdult: true);

        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();

        final loaded = await ctrl.loadEntries();
        expect(loaded.length, 1);
        expect(loaded.single.descriptor.startPositionMs, 30000);
        expect(loaded.single.isAdult, isTrue);
      },
    );
  });

  group(
      'R18 P0-3: Failed LocalComicStore or VideoPreferencesStore finally recovery never clobbers the other store committed write (4 scenarios)',
      () {
    test(
      'comic second held before setValue + videoPrefs fails (StateError) -> comic keeps [third, second, first] & videoPrefs rolls back to 1.0/true',
      () async {
        final first = _comic('first');
        final second = _comic('second');
        final third = _comic('third');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const vPrefs = VideoPreferencesStore();

        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        final cGate = Completer<void>();
        final cHit = Completer<void>();
        store.armHoldBeforeWrite(_comicLibraryKey, cGate, hit: cHit);
        final futSecond = comic1.saveProgress(second);
        await cHit.future;

        store.armRejectNext(_videoPrefsKey);
        await expectLater(
          vPrefs.save(
            const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
          ),
          throwsStateError,
        );

        // Even before second finishes, failed videoPrefs must read rolled-back 1.0/true.
        final midV = await vPrefs.load();
        expect(midV.defaultSpeed, 1.0);
        expect(midV.rememberSoloProgress, isTrue);

        cGate.complete();
        await futSecond;

        final comic2 = LocalComicStore();
        await comic2.load();
        expect(
          comic2.history.map((e) => e.media.book.mediaId).toList(),
          ['second', 'first'],
        );
        await comic2.saveProgress(third);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final comicCold = LocalComicStore();
        await comicCold.load();
        expect(
          comicCold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'second', 'first'],
        );
        final vCold = await vPrefs.load();
        expect(vCold.defaultSpeed, 1.0);
        expect(vCold.rememberSoloProgress, isTrue);
      },
    );

    test(
      'videoPrefs fails & finally reload held + comic second succeeds -> release keeps [third, second, first] & videoPrefs 1.0/true',
      () async {
        final first = _comic('first');
        final second = _comic('second');
        final third = _comic('third');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const vPrefs = VideoPreferencesStore();

        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        final rGate = Completer<void>();
        final rHit = Completer<void>();
        store.armHoldGetAllSnapshot(rGate, hit: rHit);
        store.armRejectNext(_videoPrefsKey);
        final futFailV = vPrefs
            .save(
              const VideoPreferences(
                defaultSpeed: 1.5,
                rememberSoloProgress: false,
              ),
            )
            .then<void>(
              (_) => fail('Expected StateError'),
              onError: (Object err) {
                expect(err, isA<StateError>());
              },
            );
        await rHit.future;

        await comic1.saveProgress(second);

        rGate.complete();
        await futFailV;

        final comic2 = LocalComicStore();
        await comic2.load();
        expect(
          comic2.history.map((e) => e.media.book.mediaId).toList(),
          ['second', 'first'],
        );
        await comic2.saveProgress(third);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final comicCold = LocalComicStore();
        await comicCold.load();
        expect(
          comicCold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'second', 'first'],
        );
        final vCold = await vPrefs.load();
        expect(vCold.defaultSpeed, 1.0);
        expect(vCold.rememberSoloProgress, isTrue);
      },
    );

    test(
      'videoPrefs 1.5/false held before setValue + comic second fails (StateError) -> videoPrefs keeps 1.5/false & comic stays [first]',
      () async {
        final first = _comic('first');
        final second = _comic('second');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const vPrefs = VideoPreferencesStore();

        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        final vGate = Completer<void>();
        final vHit = Completer<void>();
        store.armHoldBeforeWrite(_videoPrefsKey, vGate, hit: vHit);
        final futV = vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );
        await vHit.future;

        store.armRejectNext(_comicLibraryKey);
        await expectLater(comic1.saveProgress(second), throwsStateError);

        vGate.complete();
        await futV;

        final sameV = await vPrefs.load();
        expect(sameV.defaultSpeed, 1.5);
        expect(sameV.rememberSoloProgress, isFalse);

        final comic2 = LocalComicStore();
        await comic2.load();
        expect(comic2.history.map((e) => e.media.book.mediaId).toList(), ['first']);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final coldV = await vPrefs.load();
        expect(coldV.defaultSpeed, 1.5);
        expect(coldV.rememberSoloProgress, isFalse);
      },
    );

    test(
      'comic second fails & finally reload held + videoPrefs 1.5/false succeeds -> release keeps videoPrefs 1.5/false & comic [first]',
      () async {
        final first = _comic('first');
        final second = _comic('second');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const vPrefs = VideoPreferencesStore();

        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        final rGate = Completer<void>();
        final rHit = Completer<void>();
        store.armHoldGetAllSnapshot(rGate, hit: rHit);
        store.armRejectNext(_comicLibraryKey);
        final futFailC = comic1.saveProgress(second).then<void>(
              (_) => fail('Expected StateError'),
              onError: (Object err) {
                expect(err, isA<StateError>());
              },
            );
        await rHit.future;

        await vPrefs.save(
          const VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        );

        rGate.complete();
        await futFailC;

        final sameV = await vPrefs.load();
        expect(sameV.defaultSpeed, 1.5);
        expect(sameV.rememberSoloProgress, isFalse);

        final comic2 = LocalComicStore();
        await comic2.load();
        expect(comic2.history.map((e) => e.media.book.mediaId).toList(), ['first']);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final coldV = await vPrefs.load();
        expect(coldV.defaultSpeed, 1.5);
        expect(coldV.rememberSoloProgress, isFalse);
      },
    );
  });

  group(
      'R18 P0-4: 6-round reload exhaustion on loadEntries never leaves LocalComicStore or VideoPreferencesStore stuck at round 5 (2 scenarios)',
      () {
    test(
      '6 consecutive comic commits (i1..i5, second) during loadEntries reload keep second in new store and [third, second, i5..i1, first] on cold read',
      () async {
        final x5 = _desc(epId: 'x', startPositionMs: 5000);
        final first = _comic('first');
        final second = _comic('second');
        final third = _comic('third');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x5);
        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        var gate = Completer<void>();
        var hit = Completer<void>();
        store.armHoldGetAllSnapshot(gate, hit: hit);
        final futLoad = ctrl.loadEntries();

        final rounds = [
          _comic('i1'),
          _comic('i2'),
          _comic('i3'),
          _comic('i4'),
          _comic('i5'),
          second,
        ];
        for (var i = 0; i < 6; i++) {
          await hit.future;
          await comic1.saveProgress(rounds[i]);
          final prevGate = gate;
          if (i < 5) {
            gate = Completer<void>();
            hit = Completer<void>();
            store.armHoldGetAllSnapshot(gate, hit: hit);
          }
          prevGate.complete();
        }
        await futLoad;

        final comic2 = LocalComicStore();
        await comic2.load();
        expect(
          comic2.history.map((e) => e.media.book.mediaId).toList(),
          ['second', 'i5', 'i4', 'i3', 'i2', 'i1', 'first'],
        );

        await comic2.saveProgress(third);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final comicCold = LocalComicStore();
        await comicCold.load();
        expect(
          comicCold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'second', 'i5', 'i4', 'i3', 'i2', 'i1', 'first'],
        );
      },
    );

    test(
      '6 consecutive videoPrefs commits (0.5, 0.75, 1.25, 2.0, 1.0, 1.5/false) during loadEntries reload keep 1.5/false on first & cold load',
      () async {
        final x5 = _desc(epId: 'x', startPositionMs: 5000);
        final first = _comic('first');

        final store = _R18PrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const vPrefs = VideoPreferencesStore();

        await ctrl.recordWatch(x5);
        final comic1 = LocalComicStore();
        await comic1.saveProgress(first);
        await vPrefs.save(const VideoPreferences());

        var gate = Completer<void>();
        var hit = Completer<void>();
        store.armHoldGetAllSnapshot(gate, hit: hit);
        final futLoad = ctrl.loadEntries();

        const roundValues = [
          VideoPreferences(defaultSpeed: 0.5),
          VideoPreferences(defaultSpeed: 0.75),
          VideoPreferences(defaultSpeed: 1.25),
          VideoPreferences(defaultSpeed: 2.0),
          VideoPreferences(defaultSpeed: 1.0),
          VideoPreferences(defaultSpeed: 1.5, rememberSoloProgress: false),
        ];
        for (var i = 0; i < 6; i++) {
          await hit.future;
          await vPrefs.save(roundValues[i]);
          final prevGate = gate;
          if (i < 5) {
            gate = Completer<void>();
            hit = Completer<void>();
            store.armHoldGetAllSnapshot(gate, hit: hit);
          }
          prevGate.complete();
        }
        await futLoad;

        final sameV = await vPrefs.load();
        expect(sameV.defaultSpeed, 1.5);
        expect(sameV.rememberSoloProgress, isFalse);

        final coldStore = _R18PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final coldV = await vPrefs.load();
        expect(coldV.defaultSpeed, 1.5);
        expect(coldV.rememberSoloProgress, isFalse);
      },
    );
  });
}
