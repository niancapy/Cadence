import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR22 = 'https://r22-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _R22PrefsStore extends InMemorySharedPreferencesStore {
  final List<
      ({
        String key,
        int? onCount,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdBefore = [];

  final List<
      ({
        String key,
        int? onCount,
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdAfter = [];

  String? rejectWriteKey;
  int? rejectWriteOnCount;

  String? throwWriteKey;
  int? throwWriteOnCount;

  final Map<String, int> writeCounts = {};

  _R22PrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    _holdBefore.add((key: key, onCount: onWriteCount, gate: gate, hit: hit));
  }

  void armHoldAfterWriteReceipt(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    _holdAfter.add((key: key, onCount: onWriteCount, gate: gate, hit: hit));
  }

  void armRejectWrite(String key, {int? onWriteCount}) {
    rejectWriteKey = key;
    rejectWriteOnCount = onWriteCount;
  }

  void armThrowWrite(String key, {int? onWriteCount}) {
    throwWriteKey = key;
    throwWriteOnCount = onWriteCount;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final count = (writeCounts[key] ?? 0) + 1;
    writeCounts[key] = count;

    final beforeIdx = _holdBefore.indexWhere(
      (h) => h.key == key && (h.onCount == null || h.onCount == count),
    );
    if (beforeIdx >= 0) {
      final hook = _holdBefore.removeAt(beforeIdx);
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

    final afterIdx = _holdAfter.indexWhere(
      (h) => h.key == key && (h.onCount == null || h.onCount == count),
    );
    if (afterIdx >= 0) {
      final hook = _holdAfter.removeAt(afterIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }

    return ok;
  }
}

void _installPrefs(_R22PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r22',
        repoUrl: _repoR22,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R22 P0-1: Already-loaded LocalComicStore refreshes to coordinator effective snapshot on load() and save, and stale receipt A never overwrites its _entries (4 scenarios)',
      () {
    test(
      'pre-loaded store C + B saves bad -> C.load() sees [bad, good, base] and C.saveProgress(third) cold-reads [third, bad, good, base]',
      () async {
        final store = _R22PrefsStore({});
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
        final storeA = LocalComicStore();
        final futA = storeA.saveProgress(_comic('good', 'Good'));
        await aHit.future;

        final storeC = LocalComicStore();
        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['good', 'base'],
        );

        await LocalComicStore().saveProgress(_comic('bad', 'Bad'));
        expect((await store.getAll())[_comicKey] as String, contains('"bad"'));

        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['bad', 'good', 'base'],
        );

        await storeC.saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'bad', 'good', 'base'],
        );

        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = LocalComicStore();
        await cold.load();
        expect(
          cold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'bad', 'good', 'base'],
        );
      },
    );

    test(
      'pre-loaded store C + B calls reset() -> C.load() sees [] and C.saveProgress(third) cold-reads [third]',
      () async {
        final store = _R22PrefsStore({});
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
        final storeA = LocalComicStore();
        final futA = storeA.saveProgress(_comic('good', 'Good'));
        await aHit.future;

        final storeC = LocalComicStore();
        await storeC.load();
        expect(
          storeC.history.map((e) => e.media.book.mediaId).toList(),
          ['good', 'base'],
        );

        await LocalComicStore().reset();
        expect((await store.getAll()).containsKey(_comicKey), isFalse);

        await storeC.load();
        expect(storeC.history, isEmpty);

        await storeC.saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third'],
        );

        final coldStore = _R22PrefsStore(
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

    test(
      'reusing store A after B saves bad and A receipt releases -> A.load() sees [bad, good, base] and A.saveProgress(third) cold-reads [third, bad, good, base]',
      () async {
        final store = _R22PrefsStore({});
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
        final storeA = LocalComicStore();
        final futA = storeA.saveProgress(_comic('good', 'Good'));
        await aHit.future;

        await LocalComicStore().saveProgress(_comic('bad', 'Bad'));

        aGate.complete();
        await futA;

        await storeA.load();
        expect(
          storeA.history.map((e) => e.media.book.mediaId).toList(),
          ['bad', 'good', 'base'],
        );

        await storeA.saveProgress(_comic('third', 'Third'));

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'bad', 'good', 'base'],
        );

        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = LocalComicStore();
        await cold.load();
        expect(
          cold.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'bad', 'good', 'base'],
        );
      },
    );

    test(
      'reusing store A after B calls reset() and A receipt releases -> A.load() sees [] and A.saveProgress(third) cold-reads [third]',
      () async {
        final store = _R22PrefsStore({});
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
        final storeA = LocalComicStore();
        final futA = storeA.saveProgress(_comic('good', 'Good'));
        await aHit.future;

        await LocalComicStore().reset();

        aGate.complete();
        await futA;

        await storeA.load();
        expect(storeA.history, isEmpty);

        await storeA.saveProgress(_comic('third', 'Third'));

        final fresh = LocalComicStore();
        await fresh.load();
        expect(
          fresh.history.map((e) => e.media.book.mediaId).toList(),
          ['third'],
        );

        final coldStore = _R22PrefsStore(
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
      'R22 P1-1: Newer update(B) failing last still publishes earlier succeeded update(A) and preserves B StateError (6 scenarios)',
      () {
    test(
      'RoomPreferencesController: Future.wait([update(first), update(second)]) with B returning false throws StateError and publishes first',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = RoomPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const RoomPreferences(nickname: 'base'));
        final notifications = <String>[];
        controller.addListener(() => notifications.add(controller.value.nickname));

        store.armRejectWrite(_roomNicknameKey, onWriteCount: 3);
        Object? caughtB;
        await Future.wait([
          controller.update(const RoomPreferences(nickname: 'first')),
          controller
              .update(const RoomPreferences(nickname: 'second'))
              .catchError((Object e) {
            caughtB = e;
          }),
        ]);

        expect(caughtB, isA<StateError>());
        expect(controller.value.nickname, 'first');
        expect(notifications, contains('first'));

        await controller.update(
          controller.value.copyWith(duoIntimateEffectsEnabled: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const RoomPreferencesStore().load();
        expect(cold.nickname, 'first');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesController: Future.wait([update(1.25), update(1.5)]) with B returning false throws StateError and publishes 1.25',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = VideoPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const VideoPreferences(defaultSpeed: 1.0));
        final notifications = <double>[];
        controller.addListener(
          () => notifications.add(controller.value.defaultSpeed),
        );

        store.armRejectWrite(_videoPrefsKey, onWriteCount: 3);
        Object? caughtB;
        await Future.wait([
          controller.update(const VideoPreferences(defaultSpeed: 1.25)),
          controller
              .update(const VideoPreferences(defaultSpeed: 1.5))
              .catchError((Object e) {
            caughtB = e;
          }),
        ]);

        expect(caughtB, isA<StateError>());
        expect(controller.value.defaultSpeed, 1.25);
        expect(notifications, contains(1.25));

        await controller.update(
          controller.value.copyWith(rememberSoloProgress: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const VideoPreferencesStore().load();
        expect(cold.defaultSpeed, 1.25);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );

    for (final throwDirectly in const [false, true]) {
      final mode = throwDirectly ? 'throwsStateError' : 'returnsFalse';

      test(
        'RoomPreferencesController: A(first) released first + B(second) $mode -> publishes first and switch toggle cold-reads first',
        () async {
          final store = _R22PrefsStore({});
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
          store.armHoldAfterWriteReceipt(
            _roomNicknameKey,
            aGate,
            hit: aHit,
            onWriteCount: 2,
          );
          final futA =
              controller.update(const RoomPreferences(nickname: 'first'));
          await aHit.future;

          final bGate = Completer<void>();
          final bHit = Completer<void>();
          store.armHoldBeforeWrite(
            _roomNicknameKey,
            bGate,
            hit: bHit,
            onWriteCount: 3,
          );
          if (throwDirectly) {
            store.armThrowWrite(_roomNicknameKey, onWriteCount: 3);
          } else {
            store.armRejectWrite(_roomNicknameKey, onWriteCount: 3);
          }
          final futB =
              controller.update(const RoomPreferences(nickname: 'second'));
          await bHit.future;

          aGate.complete();
          await futA;

          bGate.complete();
          await expectLater(futB, throwsStateError);

          expect(controller.value.nickname, 'first');
          expect(notifications, contains('first'));

          await controller.update(
            controller.value.copyWith(duoIntimateEffectsEnabled: false),
          );
          final coldStore = _R22PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = await const RoomPreferencesStore().load();
          expect(cold.nickname, 'first');
          expect(cold.duoIntimateEffectsEnabled, isFalse);
        },
      );

      test(
        'VideoPreferencesController: A(1.25) released first + B(1.5) $mode -> publishes 1.25 and switch toggle cold-reads 1.25',
        () async {
          final store = _R22PrefsStore({});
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
          store.armHoldAfterWriteReceipt(
            _videoPrefsKey,
            aGate,
            hit: aHit,
            onWriteCount: 2,
          );
          final futA =
              controller.update(const VideoPreferences(defaultSpeed: 1.25));
          await aHit.future;

          final bGate = Completer<void>();
          final bHit = Completer<void>();
          store.armHoldBeforeWrite(
            _videoPrefsKey,
            bGate,
            hit: bHit,
            onWriteCount: 3,
          );
          if (throwDirectly) {
            store.armThrowWrite(_videoPrefsKey, onWriteCount: 3);
          } else {
            store.armRejectWrite(_videoPrefsKey, onWriteCount: 3);
          }
          final futB =
              controller.update(const VideoPreferences(defaultSpeed: 1.5));
          await bHit.future;

          aGate.complete();
          await futA;

          bGate.complete();
          await expectLater(futB, throwsStateError);

          expect(controller.value.defaultSpeed, 1.25);
          expect(notifications, contains(1.25));

          await controller.update(
            controller.value.copyWith(rememberSoloProgress: false),
          );
          final coldStore = _R22PrefsStore(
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

  group(
      'R22 P1-2: Both writes succeed and A lands last on platform -> controller converges to A across late-B receipt and cross-key delayed sync (4 scenarios)',
      () {
    test(
      'RoomPreferencesController: A(first) held before write + B(second) held receipt -> release A then release B converges controller to first',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = RoomPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const RoomPreferences(nickname: 'base'));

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

        final bGate = Completer<void>();
        final bHit = Completer<void>();
        store.armHoldAfterWriteReceipt(
          _roomNicknameKey,
          bGate,
          hit: bHit,
          onWriteCount: 3,
        );
        final futB =
            controller.update(const RoomPreferences(nickname: 'second'));
        await bHit.future;

        aGate.complete();
        await futA;

        bGate.complete();
        await futB;

        expect((await const RoomPreferencesStore().load()).nickname, 'first');
        expect(controller.value.nickname, 'first');

        await controller.update(
          controller.value.copyWith(duoIntimateEffectsEnabled: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const RoomPreferencesStore().load();
        expect(cold.nickname, 'first');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesController: A(1.25) held before write + B(1.5) held receipt -> release A then release B converges controller to 1.25',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = VideoPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const VideoPreferences(defaultSpeed: 1.0));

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

        final bGate = Completer<void>();
        final bHit = Completer<void>();
        store.armHoldAfterWriteReceipt(
          _videoPrefsKey,
          bGate,
          hit: bHit,
          onWriteCount: 3,
        );
        final futB =
            controller.update(const VideoPreferences(defaultSpeed: 1.5));
        await bHit.future;

        aGate.complete();
        await futA;

        bGate.complete();
        await futB;

        expect((await const VideoPreferencesStore().load()).defaultSpeed, 1.25);
        expect(controller.value.defaultSpeed, 1.25);

        await controller.update(
          controller.value.copyWith(rememberSoloProgress: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const VideoPreferencesStore().load();
        expect(cold.defaultSpeed, 1.25);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );

    test(
      'RoomPreferencesController: A(first) held before write + B(second) succeeds + comic write in flight delays sync -> after comic finishes controller converges to first',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = RoomPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const RoomPreferences(nickname: 'base'));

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

        final cGate = Completer<void>();
        final cHit = Completer<void>();
        store.armHoldBeforeWrite(_comicKey, cGate, hit: cHit);
        final futComic =
            LocalComicStore().saveProgress(_comic('other', 'Other'));
        await cHit.future;

        aGate.complete();
        await futA;

        cGate.complete();
        await futComic;

        expect((await const RoomPreferencesStore().load()).nickname, 'first');
        expect(controller.value.nickname, 'first');

        await controller.update(
          controller.value.copyWith(duoIntimateEffectsEnabled: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const RoomPreferencesStore().load();
        expect(cold.nickname, 'first');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesController: A(1.25) held before write + B(1.5) succeeds + comic write in flight delays sync -> after comic finishes controller converges to 1.25',
      () async {
        final store = _R22PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = VideoPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const VideoPreferences(defaultSpeed: 1.0));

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

        final cGate = Completer<void>();
        final cHit = Completer<void>();
        store.armHoldBeforeWrite(_comicKey, cGate, hit: cHit);
        final futComic =
            LocalComicStore().saveProgress(_comic('other', 'Other'));
        await cHit.future;

        aGate.complete();
        await futA;

        cGate.complete();
        await futComic;

        expect((await const VideoPreferencesStore().load()).defaultSpeed, 1.25);
        expect(controller.value.defaultSpeed, 1.25);

        await controller.update(
          controller.value.copyWith(rememberSoloProgress: false),
        );
        final coldStore = _R22PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const VideoPreferencesStore().load();
        expect(cold.defaultSpeed, 1.25);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );
  });
}
