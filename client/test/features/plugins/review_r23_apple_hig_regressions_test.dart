import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR23 = 'https://r23-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';
const _lastMediaKey = 'flutter.cadence_solo_last_media';

class _R23PrefsStore extends InMemorySharedPreferencesStore {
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

  String? rejectWriteKey;
  int? rejectWriteOnCount;

  String? throwWriteKey;
  int? throwWriteOnCount;

  String? rejectNextRemoveKey;

  final Map<String, int> writeCounts = {};

  _R23PrefsStore(super.data) : super.withData();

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

  void armRejectWrite(String key, {int? onWriteCount}) {
    rejectWriteKey = key;
    rejectWriteOnCount = onWriteCount;
  }

  void armThrowWrite(String key, {int? onWriteCount}) {
    throwWriteKey = key;
    throwWriteOnCount = onWriteCount;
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

    if (throwWriteKey == key &&
        (throwWriteOnCount == null || throwWriteOnCount == count)) {
      throwWriteKey = null;
      throwWriteOnCount = null;
      throw StateError('Simulated platform write exception for $key');
    }

    if (rejectWriteKey == key &&
        (rejectWriteOnCount == null || rejectWriteOnCount == count)) {
      rejectWriteKey = null;
      rejectWriteOnCount = null;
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
    final idx = _holdBeforeRemove.indexWhere((h) => h.key == key);
    if (idx >= 0) {
      final hook = _holdBeforeRemove.removeAt(idx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }
    if (rejectNextRemoveKey == key) {
      rejectNextRemoveKey = null;
      return false;
    }
    return super.remove(key);
  }
}

void _installPrefs(_R23PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r23',
        repoUrl: _repoR23,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

SharedMediaDescriptor _desc({int startPositionMs = 10000}) =>
    SharedMediaDescriptor(
      pluginId: 'film',
      repoUrl: _repoR23,
      mediaId: 'mx',
      lineIndex: 0,
      epId: 'x',
      title: 'ReviewFilm',
      episodeTitle: 'EpX',
      startPositionMs: startPositionMs,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R23 P0-1: Rejected comic save/reset in both pre-platform and recovery-reload windows never pollutes C.load() or C.saveProgress(third) (4 scenarios + 4 controls)',
      () {
    test(
      'window 1 (saveProgress denied held before setValue): C.load() sees [base] and C.saveProgress(third) cold-reads [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));
        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        final deniedGate = Completer<void>();
        final deniedHit = Completer<void>();
        store.armHoldBeforeWrite(
          _comicKey,
          deniedGate,
          hit: deniedHit,
          onWriteCount: 2,
        );
        store.armRejectWrite(_comicKey, onWriteCount: 2);
        final futDenied =
            LocalComicStore().saveProgress(_comic('denied', 'Denied'));
        await deniedHit.future;

        expect((await store.getAll())[_comicKey] as String, contains('"base"'));
        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        deniedGate.complete();
        await expectLater(futDenied, throwsStateError);

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'base'],
        );

        final coldStore = _R23PrefsStore(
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

    test(
      'window 2 (saveProgress denied already returned false, reloadAfterKeyFailure getAll held): C.load() sees [base] and C.saveProgress(third) cold-reads [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));
        await storeC.load();

        store.armRejectWrite(_comicKey, onWriteCount: 2);
        final reloadGate = Completer<void>();
        final reloadHit = Completer<void>();
        store.armHoldNextGetAll(reloadGate, hit: reloadHit);
        final futDenied =
            LocalComicStore().saveProgress(_comic('denied', 'Denied'));
        await reloadHit.future;

        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        reloadGate.complete();
        await expectLater(futDenied, throwsStateError);

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'base'],
        );

        final coldStore = _R23PrefsStore(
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

    test(
      'window 1 (reset held before remove): C.load() sees [base] and C.saveProgress(third) cold-reads [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));
        await storeC.load();

        final rmGate = Completer<void>();
        final rmHit = Completer<void>();
        store.armHoldBeforeRemove(_comicKey, rmGate, hit: rmHit);
        store.armRejectNextRemove(_comicKey);
        final futReset = LocalComicStore().reset();
        await rmHit.future;

        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        rmGate.complete();
        await expectLater(futReset, throwsStateError);

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'base'],
        );

        final coldStore = _R23PrefsStore(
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

    test(
      'window 2 (reset already returned false, reloadAfterKeyFailure getAll held): C.load() sees [base] and C.saveProgress(third) cold-reads [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));
        await storeC.load();

        store.armRejectNextRemove(_comicKey);
        final reloadGate = Completer<void>();
        final reloadHit = Completer<void>();
        store.armHoldNextGetAll(reloadGate, hit: reloadHit);
        final futReset = LocalComicStore().reset();
        await reloadHit.future;

        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        reloadGate.complete();
        await expectLater(futReset, throwsStateError);

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'base'],
        );

        final coldStore = _R23PrefsStore(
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

    test(
      'control: waiting for rejected saveProgress(denied) to fully return then C.saveProgress(third) yields [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));

        store.armRejectWrite(_comicKey, onWriteCount: 2);
        await expectLater(
          LocalComicStore().saveProgress(_comic('denied', 'Denied')),
          throwsStateError,
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        final coldStore = _R23PrefsStore(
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

    test(
      'control: waiting for rejected reset() to fully return then C.saveProgress(third) yields [third, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        final storeC = LocalComicStore();
        await storeC.saveProgress(_comic('base', 'Base'));

        store.armRejectNextRemove(_comicKey);
        await expectLater(LocalComicStore().reset(), throwsStateError);

        await storeC.saveProgress(_comic('third', 'Third'));

        final coldStore = _R23PrefsStore(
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

    test(
      'control (R20 P0-1): A(good) already committed on platform with receipt held + B(bad) rejected -> C.saveProgress(third) yields [third, good, base]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        await LocalComicStore().saveProgress(_comic('base', 'Base'));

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

        store.armRejectWrite(_comicKey, onWriteCount: 3);
        await expectLater(
          LocalComicStore().saveProgress(_comic('bad', 'Bad')),
          throwsStateError,
        );

        await LocalComicStore().saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final coldStore = _R23PrefsStore(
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
      'control (R21/R22 P0-1): A(good) receipt held + B(reset) succeeds -> pre-loaded C.load() is [] and C.saveProgress(third) yields [third]',
      () async {
        final store = _R23PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        await LocalComicStore().saveProgress(_comic('base', 'Base'));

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

        final storeC = LocalComicStore();
        await storeC.load();

        await LocalComicStore().reset();

        await storeC.load();
        expect(storeC.history, isEmpty);

        await storeC.saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final coldStore = _R23PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = LocalComicStore();
        await cold.load();
        expect(
          cold.history.map((e) => e.media.book.mediaId).toList(),
          ['third'],
        );
      },
    );
  });

  group(
      'R23 P1-1: Failing last in-flight LocalHistoryStore.saveWithAdult still drains queued needsPostWriteCacheSync and notifies preference controllers (4 scenarios)',
      () {
    for (final throwDirectly in const [false, true]) {
      final mode = throwDirectly ? 'throwsStateError' : 'returnsFalse';

      test(
        'RoomPreferencesController: A(first) lands after B(second) while saveWithAdult is in flight -> saveWithAdult $mode drains sync and updates controller.value to first without store.load()',
        () async {
          final store = _R23PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();
          final controller = RoomPreferencesController();
          addTearDown(controller.dispose);

          await controller.update(const RoomPreferences(nickname: 'base'));
          final notifications = <String>[];
          controller.addListener(
            () => notifications.add(controller.value.nickname),
          );

          final aGate = Completer<void>();
          final aHit = Completer<void>();
          store.armHoldBeforeWrite(
            _roomNicknameKey,
            aGate,
            hit: aHit,
            onWriteCount: 2,
          );
          final futA =
              controller.update(const RoomPreferences(nickname: 'first'));
          await aHit.future;

          await controller.update(const RoomPreferences(nickname: 'second'));
          expect(controller.value.nickname, 'second');

          final hGate = Completer<void>();
          final hHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, hGate, hit: hHit);
          if (throwDirectly) {
            store.armThrowWrite(_lastMediaKey);
          } else {
            store.armRejectWrite(_lastMediaKey);
          }
          final futHist =
              LocalHistoryStore.saveWithAdult(_desc(), isAdult: false);
          await hHit.future;

          aGate.complete();
          await futA;
          expect((await store.getAll())[_roomNicknameKey], 'first');

          hGate.complete();
          await expectLater(futHist, throwsStateError);

          // Check controller.value & notifications directly WITHOUT calling store.load()!
          expect(controller.value.nickname, 'first');
          expect(notifications.last, 'first');

          await controller.update(
            controller.value.copyWith(duoIntimateEffectsEnabled: false),
          );

          final coldStore = _R23PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await const RoomPreferencesStore().load();
          expect(cold.nickname, 'first');
          expect(cold.duoIntimateEffectsEnabled, isFalse);
        },
      );

      test(
        'VideoPreferencesController: A(1.25) lands after B(1.5) while saveWithAdult is in flight -> saveWithAdult $mode drains sync and updates controller.value to 1.25 without store.load()',
        () async {
          final store = _R23PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();
          final controller = VideoPreferencesController();
          addTearDown(controller.dispose);

          await controller.update(const VideoPreferences(defaultSpeed: 1.0));
          final notifications = <double>[];
          controller.addListener(
            () => notifications.add(controller.value.defaultSpeed),
          );

          final aGate = Completer<void>();
          final aHit = Completer<void>();
          store.armHoldBeforeWrite(
            _videoPrefsKey,
            aGate,
            hit: aHit,
            onWriteCount: 2,
          );
          final futA =
              controller.update(const VideoPreferences(defaultSpeed: 1.25));
          await aHit.future;

          await controller.update(const VideoPreferences(defaultSpeed: 1.5));
          expect(controller.value.defaultSpeed, 1.5);

          final hGate = Completer<void>();
          final hHit = Completer<void>();
          store.armHoldBeforeWrite(_lastMediaKey, hGate, hit: hHit);
          if (throwDirectly) {
            store.armThrowWrite(_lastMediaKey);
          } else {
            store.armRejectWrite(_lastMediaKey);
          }
          final futHist =
              LocalHistoryStore.saveWithAdult(_desc(), isAdult: false);
          await hHit.future;

          aGate.complete();
          await futA;
          expect(
            (await store.getAll())[_videoPrefsKey] as String,
            contains('1.25'),
          );

          hGate.complete();
          await expectLater(futHist, throwsStateError);

          // Check controller.value & notifications directly WITHOUT calling store.load()!
          expect(controller.value.defaultSpeed, 1.25);
          expect(notifications.last, 1.25);

          await controller.update(
            controller.value.copyWith(rememberSoloProgress: false),
          );

          final coldStore = _R23PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await const VideoPreferencesStore().load();
          expect(cold.defaultSpeed, 1.25);
          expect(cold.rememberSoloProgress, isFalse);
        },
      );
    }
  });
}
