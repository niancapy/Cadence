import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR21 = 'https://r21-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _R21PrefsStore extends InMemorySharedPreferencesStore {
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

  String? rejectNextRemoveKey;

  final Map<String, int> writeCounts = {};

  _R21PrefsStore(super.data) : super.withData();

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

  void armRejectNextRemove(String key) {
    rejectNextRemoveKey = key;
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

  @override
  Future<bool> remove(String key) async {
    if (rejectNextRemoveKey == key) {
      rejectNextRemoveKey = null;
      return false;
    }
    return super.remove(key);
  }
}

void _installPrefs(_R21PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r21',
        repoUrl: _repoR21,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R21 P0-1: Newer committed write B (including reset) takes precedence over older delayed-receipt token A (4 scenarios + 2 controls)',
      () {
    test(
      'LocalComicStore: A(good) receipt held + B(bad) succeeds + C(third) preserves [third, bad, good, base]',
      () async {
        final store = _R21PrefsStore({});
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
        expect((await store.getAll())[_comicKey] as String, contains('"good"'));

        await LocalComicStore().saveProgress(_comic('bad', 'Bad'));
        expect((await store.getAll())[_comicKey] as String, contains('"bad"'));

        final sCheck = LocalComicStore();
        await sCheck.load();
        expect(
          sCheck.history.map((e) => e.media.book.mediaId).toList(),
          ['bad', 'good', 'base'],
        );

        await LocalComicStore().saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final same = LocalComicStore();
        await same.load();
        expect(
          same.history.map((e) => e.media.book.mediaId).toList(),
          ['third', 'bad', 'good', 'base'],
        );

        final coldStore = _R21PrefsStore(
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
      'LocalComicStore: A(good) receipt held + B(reset) succeeds + C(third) yields [third]',
      () async {
        final store = _R21PrefsStore({});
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

        await LocalComicStore().reset();
        expect((await store.getAll()).containsKey(_comicKey), isFalse);

        final sCheck = LocalComicStore();
        await sCheck.load();
        expect(sCheck.history, isEmpty);

        await LocalComicStore().saveProgress(_comic('third', 'Third'));

        aGate.complete();
        await futA;

        final same = LocalComicStore();
        await same.load();
        expect(
          same.history.map((e) => e.media.book.mediaId).toList(),
          ['third'],
        );

        final coldStore = _R21PrefsStore(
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
      'RoomPreferencesStore: A(good) receipt held + B(bad) succeeds + toggle effects keeps bad on same instance and cold read',
      () async {
        final store = _R21PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const rStore = RoomPreferencesStore();

        await rStore.save(const RoomPreferences(nickname: 'init'));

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

        await rStore.save(const RoomPreferences(nickname: 'bad'));
        expect((await store.getAll())[_roomNicknameKey], 'bad');

        final cur = await rStore.load();
        expect(cur.nickname, 'bad');

        await rStore.save(cur.copyWith(duoIntimateEffectsEnabled: false));

        aGate.complete();
        await futA;

        final same = await rStore.load();
        expect(same.nickname, 'bad');
        expect(same.duoIntimateEffectsEnabled, isFalse);

        final coldStore = _R21PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await rStore.load();
        expect(cold.nickname, 'bad');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesStore: A(1.25) receipt held + B(1.5) succeeds + toggle rememberSoloProgress keeps 1.5 on same instance and cold read',
      () async {
        final store = _R21PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();

        await vStore.save(const VideoPreferences(defaultSpeed: 1.0));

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

        await vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        expect((await store.getAll())[_videoPrefsKey] as String, contains('1.5'));

        final cur = await vStore.load();
        expect(cur.defaultSpeed, 1.5);

        await vStore.save(cur.copyWith(rememberSoloProgress: false));

        aGate.complete();
        await futA;

        final same = await vStore.load();
        expect(same.defaultSpeed, 1.5);
        expect(same.rememberSoloProgress, isFalse);

        final coldStore = _R21PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await vStore.load();
        expect(cold.defaultSpeed, 1.5);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );

    test(
      'control (R20 P0-1): B(bad) rejected while A(good) receipt held still preserves [third, good, base]',
      () async {
        final store = _R21PrefsStore({});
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

        final coldStore = _R21PrefsStore(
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
      'control (R20 P1-3): A(1.25) held before write commits after B(1.5) -> both same-instance and cold read converge to 1.25',
      () async {
        final store = _R21PrefsStore({});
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

        final same = await vStore.load();
        final coldStore = _R21PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await vStore.load();

        expect(cold.defaultSpeed, 1.25);
        expect(same.defaultSpeed, 1.25);
      },
    );
  });

  group(
      'R21 P0-2: Rejected LocalComicStore.reset() restores cache via reloadAfterKeyFailure so next save keeps [third, base] (1 scenario)',
      () {
    test(
      'remove(comic_library) returning false throws StateError, preserves [base] on load, and saveProgress(third) yields [third, base]',
      () async {
        final store = _R21PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();

        await LocalComicStore().saveProgress(_comic('base', 'Base'));

        store.armRejectNextRemove(_comicKey);
        await expectLater(LocalComicStore().reset(), throwsStateError);
        expect((await store.getAll())[_comicKey] as String, contains('"base"'));

        final check = LocalComicStore();
        await check.load();
        expect(
          check.history.map((e) => e.media.book.mediaId).toList(),
          ['base'],
        );

        await LocalComicStore().saveProgress(_comic('third', 'Third'));

        final coldStore = _R21PrefsStore(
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
  });

  group(
      'R21 P1-1: Late older receipt A in RoomPreferencesController / VideoPreferencesController never overwrites newer B or corrupts next copyWith save (2 scenarios)',
      () {
    test(
      'RoomPreferencesController: A(first) receipt held + B(second) succeeds -> release A keeps controller.value == second and next effects toggle cold-reads second',
      () async {
        final store = _R21PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = RoomPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const RoomPreferences(nickname: 'init'));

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

        await controller.update(const RoomPreferences(nickname: 'second'));
        expect(controller.value.nickname, 'second');
        expect((await store.getAll())[_roomNicknameKey], 'second');

        aGate.complete();
        await futA;

        expect((await const RoomPreferencesStore().load()).nickname, 'second');
        expect(controller.value.nickname, 'second');

        await controller.update(
          controller.value.copyWith(duoIntimateEffectsEnabled: false),
        );

        final coldStore = _R21PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const RoomPreferencesStore().load();
        expect(cold.nickname, 'second');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    test(
      'VideoPreferencesController: A(1.25) receipt held + B(1.5) succeeds -> release A keeps controller.value == 1.5 and next rememberSoloProgress toggle cold-reads 1.5',
      () async {
        final store = _R21PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        final controller = VideoPreferencesController();
        addTearDown(controller.dispose);

        await controller.update(const VideoPreferences(defaultSpeed: 1.0));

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

        await controller.update(const VideoPreferences(defaultSpeed: 1.5));
        expect(controller.value.defaultSpeed, 1.5);
        expect((await store.getAll())[_videoPrefsKey] as String, contains('1.5'));

        aGate.complete();
        await futA;

        expect((await const VideoPreferencesStore().load()).defaultSpeed, 1.5);
        expect(controller.value.defaultSpeed, 1.5);

        await controller.update(
          controller.value.copyWith(rememberSoloProgress: false),
        );

        final coldStore = _R21PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await const VideoPreferencesStore().load();
        expect(cold.defaultSpeed, 1.5);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );
  });
}
