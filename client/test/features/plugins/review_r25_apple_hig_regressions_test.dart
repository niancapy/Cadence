import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR25 = 'https://r25-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _R25PrefsStore extends InMemorySharedPreferencesStore {
  final List<({Completer<void> gate, Completer<void>? hit})> _getAllHooks = [];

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
        Completer<void> gate,
        Completer<void>? hit,
      })> _holdBeforeRemove = [];

  String? rejectWriteKey;
  int? rejectWriteOnCount;
  final Map<String, int> writeCounts = {};

  _R25PrefsStore(super.data) : super.withData();

  void armHoldNextGetAll(Completer<void> gate, {Completer<void>? hit}) {
    _getAllHooks.add((gate: gate, hit: hit));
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

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = Map<String, Object>.from(await super.getAll());
    if (_getAllHooks.isNotEmpty) {
      final hook = _getAllHooks.removeAt(0);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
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
      return false;
    }

    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    final beforeIdx = _holdBeforeRemove.indexWhere((h) => h.key == key);
    if (beforeIdx >= 0) {
      final hook = _holdBeforeRemove.removeAt(beforeIdx);
      if (hook.hit != null && !hook.hit!.isCompleted) hook.hit!.complete();
      await hook.gate.future;
    }
    return super.remove(key);
  }
}

/// Natural event-loop store with zero manual gates (`REVIEW-r25.md` repro).
class _EventLoopYieldStore extends InMemorySharedPreferencesStore {
  _EventLoopYieldStore(super.data) : super.withData();

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = Map<String, Object>.from(await super.getAll());
    await Future<void>.delayed(Duration.zero);
    return snapshot;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == _videoPrefsKey) return false;
    if (key == _comicKey) {
      await Future<void>.delayed(Duration.zero);
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _comicKey) {
      await Future<void>.delayed(Duration.zero);
    }
    return super.remove(key);
  }
}

void _installPrefs(SharedPreferencesStorePlatform store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r25',
        repoUrl: _repoR25,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R25 P0-1: Nested syncWithBackend second-read window in reloadAfterKeyFailure keeps activeStaleReloadRetries active across all stores (10 scenarios + 2 controls)',
      () {
    for (final aIsReset in const [false, true]) {
      final aLabel = aIsReset ? 'reset' : 'good';
      final expectedAfterA = aIsReset ? <String>[] : ['good', 'base'];
      final expectedFinal = aIsReset ? ['third'] : ['third', 'good', 'base'];

      for (final bStore in const ['video', 'room']) {
        test(
          'single comic store A($aLabel) + B($bStore) rejected -> during B second getAll: load() + saveProgress(third) preserves $expectedFinal',
          () async {
            final store = _R25PrefsStore({});
            _installPrefs(store);
            await SharedPreferences.getInstance();

            final shared = LocalComicStore();
            await shared.saveProgress(_comic('base', 'Base'));

            final aGate = Completer<void>();
            final aHit = Completer<void>();
            late final Future<void> futA;
            if (aIsReset) {
              store.armHoldBeforeRemove(_comicKey, aGate, hit: aHit);
              futA = shared.reset();
            } else {
              store.armHoldBeforeWrite(
                _comicKey,
                aGate,
                hit: aHit,
                onWriteCount: 2,
              );
              futA = shared.saveProgress(_comic('good', 'Good'));
            }
            await aHit.future;

            final firstReadGate = Completer<void>();
            final firstReadHit = Completer<void>();
            final secondReadGate = Completer<void>();
            final secondReadHit = Completer<void>();
            store.armHoldNextGetAll(firstReadGate, hit: firstReadHit);
            store.armHoldNextGetAll(secondReadGate, hit: secondReadHit);

            late final Future<void> futB;
            if (bStore == 'video') {
              store.armRejectWrite(_videoPrefsKey);
              futB = const VideoPreferencesStore()
                  .save(const VideoPreferences(defaultSpeed: 1.5));
            } else {
              store.armRejectWrite(_roomNicknameKey);
              futB = const RoomPreferencesStore()
                  .save(const RoomPreferences(nickname: 'denied'))
                  .then((_) {});
            }
            await firstReadHit.future;

            aGate.complete();
            await futA;

            firstReadGate.complete();
            await secondReadHit.future;

            await shared.load();
            expect(
              shared.history.map((e) => e.media.book.mediaId).toList(),
              expectedAfterA,
            );

            await shared.saveProgress(_comic('third', 'Third'));

            secondReadGate.complete();
            await expectLater(futB, throwsStateError);

            final coldStore = _R25PrefsStore(
              Map<String, Object>.from(await store.getAll()),
            );
            _installPrefs(coldStore);
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId).toList(),
              expectedFinal,
            );
          },
        );
      }

      test(
        'single comic store A($aLabel) + B(video) rejected -> direct saveProgress(third) without intermediate load() during B second getAll preserves $expectedFinal',
        () async {
          final store = _R25PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();

          final shared = LocalComicStore();
          await shared.saveProgress(_comic('base', 'Base'));

          final aGate = Completer<void>();
          final aHit = Completer<void>();
          late final Future<void> futA;
          if (aIsReset) {
            store.armHoldBeforeRemove(_comicKey, aGate, hit: aHit);
            futA = shared.reset();
          } else {
            store.armHoldBeforeWrite(
              _comicKey,
              aGate,
              hit: aHit,
              onWriteCount: 2,
            );
            futA = shared.saveProgress(_comic('good', 'Good'));
          }
          await aHit.future;

          final firstReadGate = Completer<void>();
          final firstReadHit = Completer<void>();
          final secondReadGate = Completer<void>();
          final secondReadHit = Completer<void>();
          store.armHoldNextGetAll(firstReadGate, hit: firstReadHit);
          store.armHoldNextGetAll(secondReadGate, hit: secondReadHit);
          store.armRejectWrite(_videoPrefsKey);
          final futB = const VideoPreferencesStore()
              .save(const VideoPreferences(defaultSpeed: 1.5));
          await firstReadHit.future;

          aGate.complete();
          await futA;

          firstReadGate.complete();
          await secondReadHit.future;

          // Directly save third without calling load() first!
          await shared.saveProgress(_comic('third', 'Third'));

          secondReadGate.complete();
          await expectLater(futB, throwsStateError);

          final coldStore = _R25PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = LocalComicStore();
          await cold.load();
          expect(
            cold.history.map((e) => e.media.book.mediaId).toList(),
            expectedFinal,
          );
        },
      );

      test(
        'control: single comic store A($aLabel) + B(video) rejected -> wait for B StateError to finish completely then saveProgress(third) preserves $expectedFinal',
        () async {
          final store = _R25PrefsStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();

          final shared = LocalComicStore();
          await shared.saveProgress(_comic('base', 'Base'));

          final aGate = Completer<void>();
          final aHit = Completer<void>();
          late final Future<void> futA;
          if (aIsReset) {
            store.armHoldBeforeRemove(_comicKey, aGate, hit: aHit);
            futA = shared.reset();
          } else {
            store.armHoldBeforeWrite(
              _comicKey,
              aGate,
              hit: aHit,
              onWriteCount: 2,
            );
            futA = shared.saveProgress(_comic('good', 'Good'));
          }
          await aHit.future;

          final firstReadGate = Completer<void>();
          final firstReadHit = Completer<void>();
          store.armHoldNextGetAll(firstReadGate, hit: firstReadHit);
          store.armRejectWrite(_videoPrefsKey);
          final futB = const VideoPreferencesStore()
              .save(const VideoPreferences(defaultSpeed: 1.5));
          await firstReadHit.future;

          aGate.complete();
          await futA;

          firstReadGate.complete();
          await expectLater(futB, throwsStateError);

          await shared.saveProgress(_comic('third', 'Third'));

          final coldStore = _R25PrefsStore(
            Map<String, Object>.from(await store.getAll()),
          );
          _installPrefs(coldStore);
          final cold = LocalComicStore();
          await cold.load();
          expect(
            cold.history.map((e) => e.media.book.mediaId).toList(),
            expectedFinal,
          );
        },
      );
    }

    test(
      'swapped keys: Video A(1.25 -> 1.5) + Room B rejected -> during B second getAll: Video load() is 1.5 and toggle cold-reads 1.5/false',
      () async {
        final store = _R25PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();
        const rStore = RoomPreferencesStore();

        await vStore.save(const VideoPreferences(defaultSpeed: 1.25));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _videoPrefsKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        await aHit.future;

        final firstReadGate = Completer<void>();
        final firstReadHit = Completer<void>();
        final secondReadGate = Completer<void>();
        final secondReadHit = Completer<void>();
        store.armHoldNextGetAll(firstReadGate, hit: firstReadHit);
        store.armHoldNextGetAll(secondReadGate, hit: secondReadHit);
        store.armRejectWrite(_roomNicknameKey);
        final futB = rStore.save(const RoomPreferences(nickname: 'denied'));
        await firstReadHit.future;

        aGate.complete();
        await futA;

        firstReadGate.complete();
        await secondReadHit.future;

        final loaded = await vStore.load();
        expect(loaded.defaultSpeed, 1.5);
        await vStore.save(loaded.copyWith(rememberSoloProgress: false));

        secondReadGate.complete();
        await expectLater(futB, throwsStateError);

        final coldStore = _R25PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await vStore.load();
        expect(cold.defaultSpeed, 1.5);
        expect(cold.rememberSoloProgress, isFalse);
      },
    );

    test(
      'swapped keys: Room A(old -> new) + Video B rejected -> during B second getAll: Room load() is new and toggle cold-reads new/false',
      () async {
        final store = _R25PrefsStore({});
        _installPrefs(store);
        await SharedPreferences.getInstance();
        const vStore = VideoPreferencesStore();
        const rStore = RoomPreferencesStore();

        await rStore.save(const RoomPreferences(nickname: 'old'));

        final aGate = Completer<void>();
        final aHit = Completer<void>();
        store.armHoldBeforeWrite(
          _roomNicknameKey,
          aGate,
          hit: aHit,
          onWriteCount: 2,
        );
        final futA = rStore.save(const RoomPreferences(nickname: 'new'));
        await aHit.future;

        final firstReadGate = Completer<void>();
        final firstReadHit = Completer<void>();
        final secondReadGate = Completer<void>();
        final secondReadHit = Completer<void>();
        store.armHoldNextGetAll(firstReadGate, hit: firstReadHit);
        store.armHoldNextGetAll(secondReadGate, hit: secondReadHit);
        store.armRejectWrite(_videoPrefsKey);
        final futB = vStore.save(const VideoPreferences(defaultSpeed: 1.5));
        await firstReadHit.future;

        aGate.complete();
        await futA;

        firstReadGate.complete();
        await secondReadHit.future;

        final loaded = await rStore.load();
        expect(loaded.nickname, 'new');
        await rStore.save(loaded.copyWith(duoIntimateEffectsEnabled: false));

        secondReadGate.complete();
        await expectLater(futB, throwsStateError);

        final coldStore = _R25PrefsStore(
          Map<String, Object>.from(await store.getAll()),
        );
        _installPrefs(coldStore);
        final cold = await rStore.load();
        expect(cold.nickname, 'new');
        expect(cold.duoIntimateEffectsEnabled, isFalse);
      },
    );

    for (final reset in const [false, true]) {
      test(
        'event-loop auto-progression (zero manual gates): single comic store reset=$reset preserves ${reset ? ['third'] : ['third', 'good', 'base']}',
        () async {
          final store = _EventLoopYieldStore({});
          _installPrefs(store);
          await SharedPreferences.getInstance();

          final shared = LocalComicStore();
          await shared.saveProgress(_comic('base', 'base'));
          final a = reset
              ? shared.reset()
              : shared.saveProgress(_comic('good', 'good'));
          await Future<void>.value();
          final b = expectLater(
            const VideoPreferencesStore()
                .save(const VideoPreferences(defaultSpeed: 1.5)),
            throwsStateError,
          );
          await a;
          await Future<void>.delayed(Duration.zero);
          await shared.saveProgress(_comic('third', 'third'));
          await b;

          // ignore: invalid_use_of_visible_for_testing_member
          SharedPreferences.resetStatic();
          final cold = LocalComicStore();
          await cold.load();
          expect(
            cold.history.map((e) => e.media.book.mediaId).toList(),
            reset ? ['third'] : ['third', 'good', 'base'],
          );
        },
      );
    }
  });
}
