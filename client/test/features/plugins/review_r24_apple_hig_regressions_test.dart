import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR24 = 'https://r24-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _R24PrefsStore extends InMemorySharedPreferencesStore {
  bool holdNextGetAll = false;
  Completer<void>? holdGetAllGate;
  Completer<void>? holdGetAllHit;

  final List<
      ({
        String key,
        int? onCount,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdBeforeWrite = [];

  final List<
      ({
        String key,
        int? onCount,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdAfterWrite = [];

  final List<
      ({
        String key,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdBeforeRemove = [];

  final List<
      ({
        String key,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdAfterRemove = [];

  String? rejectWriteKey;
  int? rejectWriteOnCount;
  Completer<void>? holdGetAllAfterRejectGate;
  Completer<void>? holdGetAllAfterRejectHit;
  String? rejectNextRemoveKey;

  final Map<String, int> writeCounts = {};

  _R24PrefsStore(super.data) : super.withData();

  void armHoldNextGetAll(Completer<void> gate, {Completer<void>? hit}) {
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
    _holdBeforeWrite.add(
      (key: key, onCount: onWriteCount, gate: gate, hit: hit),
    );
  }

  void armHoldAfterWriteReceipt(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    _holdAfterWrite.add(
      (key: key, onCount: onWriteCount, gate: gate, hit: hit),
    );
  }

  void armHoldBeforeRemove(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    _holdBeforeRemove.add((key: key, gate: gate, hit: hit));
  }

  void armHoldAfterRemoveReceipt(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    _holdAfterRemove.add((key: key, gate: gate, hit: hit));
  }

  void armRejectWrite(
    String key, {
    int? onWriteCount,
    Completer<void>? holdGetAllGateAfterReject,
    Completer<void>? holdGetAllHitAfterReject,
  }) {
    rejectWriteKey = key;
    rejectWriteOnCount = onWriteCount;
    holdGetAllAfterRejectGate = holdGetAllGateAfterReject;
    holdGetAllAfterRejectHit = holdGetAllHitAfterReject;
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
    final count = (writeCounts[key] ?? 0) + 1;
    writeCounts[key] = count;

    final beforeIdx = _holdBeforeWrite.indexWhere(
      (h) => h.key == key && (h.onCount == null || h.onCount == count),
    );
    if (beforeIdx >= 0) {
      final hook = _holdBeforeWrite.removeAt(beforeIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }

    if (rejectWriteKey == key &&
        (rejectWriteOnCount == null || rejectWriteOnCount == count)) {
      rejectWriteKey = null;
      rejectWriteOnCount = null;
      final postGate = holdGetAllAfterRejectGate;
      final postHit = holdGetAllAfterRejectHit;
      holdGetAllAfterRejectGate = null;
      holdGetAllAfterRejectHit = null;
      if (postGate != null) {
        armHoldNextGetAll(postGate, hit: postHit);
      }
      return false;
    }

    final ok = await super.setValue(valueType, key, value);

    final afterIdx = _holdAfterWrite.indexWhere(
      (h) => h.key == key && (h.onCount == null || h.onCount == count),
    );
    if (afterIdx >= 0) {
      final hook = _holdAfterWrite.removeAt(afterIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }

    return ok;
  }

  @override
  Future<bool> remove(String key) async {
    final beforeIdx = _holdBeforeRemove.indexWhere((h) => h.key == key);
    if (beforeIdx >= 0) {
      final hook = _holdBeforeRemove.removeAt(beforeIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }
    if (rejectNextRemoveKey == key) {
      rejectNextRemoveKey = null;
      return false;
    }
    final ok = await super.remove(key);
    final afterIdx = _holdAfterRemove.indexWhere((h) => h.key == key);
    if (afterIdx >= 0) {
      final hook = _holdAfterRemove.removeAt(afterIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }
    return ok;
  }
}

void _installPrefs(_R24PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r24',
        repoUrl: _repoR24,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R24 P0-1: Concurrent Future.wait saves across 2/3/4 distinct LocalComicStore instances never drop intermediate books (6 groups, 10x default-backend stress)',
      () {
    for (final count in const [2, 3, 4]) {
      test(
        'default setMockInitialValues backend: $count concurrent LocalComicStore saves preserve all books across 10 rounds',
        () async {
          final ids = [for (var i = 0; i < count; i++) 'book$i'];
          final expected = ['base', ...ids];
          for (var round = 0; round < 10; round++) {
            SharedPreferences.setMockInitialValues({});
            await LocalComicStore().saveProgress(_comic('base', 'base'));
            await Future.wait([
              for (final id in ids)
                LocalComicStore().saveProgress(_comic(id, id)),
            ]);
            final same = LocalComicStore();
            await same.load();
            expect(
              same.history.map((e) => e.media.book.mediaId),
              unorderedEquals(expected),
              reason: 'same-instance round=$round count=$count',
            );
            // ignore: invalid_use_of_visible_for_testing_member
            SharedPreferences.resetStatic();
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId),
              unorderedEquals(expected),
              reason: 'cold round=$round count=$count',
            );
          }
        },
      );

      test(
        'independent InMemorySharedPreferencesStore: $count concurrent LocalComicStore saves preserve all books',
        () async {
          final ids = [for (var i = 0; i < count; i++) 'book$i'];
          final expected = ['base', ...ids];
          final store = _R24PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();

          await LocalComicStore().saveProgress(_comic('base', 'base'));
          await Future.wait([
            for (final id in ids)
              LocalComicStore().saveProgress(_comic(id, id)),
          ]);

          final same = LocalComicStore();
          await same.load();
          expect(
            same.history.map((e) => e.media.book.mediaId),
            unorderedEquals(expected),
          );

          final coldStore = _R24PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = LocalComicStore();
          await cold.load();
          expect(
            cold.history.map((e) => e.media.book.mediaId),
            unorderedEquals(expected),
          );
        },
      );
    }
  });

  group(
      'R24 P0-2: Failure recovery on comic/video/room never masks an already-committed comic A (good or reset) whose receipt is held (6 scenarios + 2 R23 Window-2 controls)',
      () {
    for (final aIsReset in const [false, true]) {
      final aLabel = aIsReset ? 'reset' : 'good';
      for (final bStore in const ['comic', 'video', 'room']) {
        test(
          'A($aLabel) committed with receipt held + B($bStore) rejected and paused in reloadAfterKeyFailure -> C.load & C.saveProgress(third) preserve $aLabel',
          () async {
            final store = _R24PrefsStore({});
            _installPrefs(store);
            await SharedPreferences.getInstance();

            final storeC = LocalComicStore();
            await storeC.saveProgress(_comic('base', 'Base'));
            await storeC.load();

            final aGate = Completer<void>();
            final aHit = Completer<void>();
            late final Future<void> futA;
            if (aIsReset) {
              store.armHoldAfterRemoveReceipt(_comicKey, aGate, hit: aHit);
              futA = LocalComicStore().reset();
            } else {
              store.armHoldAfterWriteReceipt(
                _comicKey,
                aGate,
                hit: aHit,
                onWriteCount: 2,
              );
              futA = LocalComicStore().saveProgress(_comic('good', 'Good'));
            }
            await aHit.future;

            final bReloadGate = Completer<void>();
            final bReloadHit = Completer<void>();
            late final Future<void> futB;
            if (bStore == 'comic') {
              store.armRejectWrite(
                _comicKey,
                onWriteCount: aIsReset ? 2 : 3,
                holdGetAllGateAfterReject: bReloadGate,
                holdGetAllHitAfterReject: bReloadHit,
              );
              futB = LocalComicStore().saveProgress(_comic('denied', 'Denied'));
            } else if (bStore == 'video') {
              store.armRejectWrite(
                _videoPrefsKey,
                holdGetAllGateAfterReject: bReloadGate,
                holdGetAllHitAfterReject: bReloadHit,
              );
              futB = const VideoPreferencesStore()
                  .save(const VideoPreferences(defaultSpeed: 1.5));
            } else {
              store.armRejectWrite(
                _roomNicknameKey,
                holdGetAllGateAfterReject: bReloadGate,
                holdGetAllHitAfterReject: bReloadHit,
              );
              futB = const RoomPreferencesStore()
                  .save(const RoomPreferences(nickname: 'denied'))
                  .then((_) {});
            }
            await bReloadHit.future;

            await storeC.load();
            expect(
              storeC.history.map((e) => e.media.book.mediaId).toList(),
              aIsReset ? isEmpty : ['good', 'base'],
            );

            await storeC.saveProgress(_comic('third', 'Third'));

            bReloadGate.complete();
            await expectLater(futB, throwsStateError);

            aGate.complete();
            await futA;

            final expected = aIsReset ? ['third'] : ['third', 'good', 'base'];
            final fresh = LocalComicStore();
            await fresh.load();
            expect(
              fresh.history.map((e) => e.media.book.mediaId).toList(),
              expected,
            );

            final coldStore = _R24PrefsStore(
              Map<String, Object>.from(await store.getAll()),
            );
            _installPrefs(coldStore);
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId).toList(),
              expected,
            );
          },
        );
      }
    }

    for (final bIsReset in const [false, true]) {
      final label = bIsReset ? 'reset' : 'saveProgress(denied)';
      test(
        'control (R23 P0-1 Window 2): rejected $label paused in reloadAfterKeyFailure (no A in flight) still keeps [third, base]',
        () async {
          final store = _R24PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();

          final storeC = LocalComicStore();
          await storeC.saveProgress(_comic('base', 'Base'));
          await storeC.load();

          final reloadGate = Completer<void>();
          final reloadHit = Completer<void>();
          store.armHoldNextGetAll(reloadGate, hit: reloadHit);
          late final Future<void> futB;
          if (bIsReset) {
            store.armRejectNextRemove(_comicKey);
            futB = LocalComicStore().reset();
          } else {
            store.armRejectWrite(_comicKey, onWriteCount: 2);
            futB = LocalComicStore().saveProgress(_comic('denied', 'Denied'));
          }
          await reloadHit.future;

          await storeC.load();
          expect(
            storeC.history.map((e) => e.media.book.mediaId).toList(),
            ['base'],
          );

          await storeC.saveProgress(_comic('third', 'Third'));

          reloadGate.complete();
          await expectLater(futB, throwsStateError);

          final coldStore = _R24PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = LocalComicStore();
          await cold.load();
          expect(
            cold.history.map((e) => e.media.book.mediaId).toList(),
            ['third', 'base'],
          );
        },
      );
    }
  });

  group(
      'R24 P0-3: Late-returning probeComicBackendRaw re-linearizes across anyStoreCommitEpoch so full cache converges for comic, room, and video prefs (6 scenarios)',
      () {
    for (final aIsReset in const [false, true]) {
      final aLabel = aIsReset ? 'reset' : 'good';
      for (final other in const ['none', 'room', 'video']) {
        test(
          'A($aLabel) held before platform -> C.load probe paused -> A succeeds + $other commits -> release C -> D.load & prefs & third stay converged',
          () async {
            final store = _R24PrefsStore({});
            _installPrefs(store);
            await SharedPreferences.getInstance();
            const rStore = RoomPreferencesStore();
            const vStore = VideoPreferencesStore();

            await LocalComicStore().saveProgress(_comic('base', 'Base'));
            if (other == 'room') {
              await rStore.save(const RoomPreferences(nickname: 'old'));
            } else if (other == 'video') {
              await vStore.save(const VideoPreferences(defaultSpeed: 1.25));
            }

            final aGate = Completer<void>();
            final aHit = Completer<void>();
            late final Future<void> futA;
            if (aIsReset) {
              store.armHoldBeforeRemove(_comicKey, aGate, hit: aHit);
              futA = LocalComicStore().reset();
            } else {
              store.armHoldBeforeWrite(
                _comicKey,
                aGate,
                hit: aHit,
                onWriteCount: 2,
              );
              futA = LocalComicStore().saveProgress(_comic('good', 'Good'));
            }
            await aHit.future;

            final probeGate = Completer<void>();
            final probeHit = Completer<void>();
            store.armHoldNextGetAll(probeGate, hit: probeHit);
            final storeC = LocalComicStore();
            final futC = storeC.load();
            await probeHit.future;

            aGate.complete();
            await futA;

            if (other == 'room') {
              await rStore.save(const RoomPreferences(nickname: 'new'));
            } else if (other == 'video') {
              await vStore.save(const VideoPreferences(defaultSpeed: 1.5));
            }

            probeGate.complete();
            await futC;

            final expectedAfterA = aIsReset ? <String>[] : ['good', 'base'];
            expect(
              storeC.history.map((e) => e.media.book.mediaId).toList(),
              expectedAfterA,
            );

            final storeD = LocalComicStore();
            await storeD.load();
            expect(
              storeD.history.map((e) => e.media.book.mediaId).toList(),
              expectedAfterA,
            );

            if (other == 'room') {
              final loadedRoom = await rStore.load();
              expect(loadedRoom.nickname, 'new');
              await rStore.save(
                loadedRoom.copyWith(duoIntimateEffectsEnabled: false),
              );
            } else if (other == 'video') {
              final loadedVideo = await vStore.load();
              expect(loadedVideo.defaultSpeed, 1.5);
              await vStore.save(
                loadedVideo.copyWith(rememberSoloProgress: false),
              );
            }

            await storeD.saveProgress(_comic('third', 'Third'));

            final coldStore = _R24PrefsStore(
              Map<String, Object>.from(await store.getAll()),
            );
            _installPrefs(coldStore);
            final coldComic = LocalComicStore();
            await coldComic.load();
            expect(
              coldComic.history.map((e) => e.media.book.mediaId).toList(),
              aIsReset ? ['third'] : ['third', 'good', 'base'],
            );
            if (other == 'room') {
              final coldRoom = await rStore.load();
              expect(coldRoom.nickname, 'new');
              expect(coldRoom.duoIntimateEffectsEnabled, isFalse);
            } else if (other == 'video') {
              final coldVideo = await vStore.load();
              expect(coldVideo.defaultSpeed, 1.5);
              expect(coldVideo.rememberSoloProgress, isFalse);
            }
          },
        );
      }
    }
  });
}
