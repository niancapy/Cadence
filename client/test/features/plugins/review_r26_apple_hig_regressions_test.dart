import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _repoR26 = 'https://r26-review.cadence.test/index.v2.json';
const _comicKey = 'flutter.cadence_comic_library';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';
const _roomNicknameKey = 'flutter.cadence_sync_nickname_v1';

class _MicrotaskStore extends InMemorySharedPreferencesStore {
  final int getAllYields;
  final int writeYields;

  _MicrotaskStore({
    this.getAllYields = 1,
    this.writeYields = 3,
  }) : super.withData({});

  Future<void> _yieldTicks(int count) async {
    for (var i = 0; i < count; i++) {
      await Future<void>.value();
    }
  }

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = Map<String, Object>.from(await super.getAll());
    await _yieldTicks(getAllYields);
    return snapshot;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == _videoPrefsKey) return false;
    await _yieldTicks(writeYields);
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    await _yieldTicks(writeYields);
    return super.remove(key);
  }
}

class _HeldReceiptControlStore extends InMemorySharedPreferencesStore {
  final List<({Completer<void> gate, Completer<void>? hit})> _getAllHooks = [];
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
      })> _holdAfterRemove = [];

  String? rejectWriteKey;
  int? rejectWriteOnCount;
  ({Completer<void> gate, Completer<void>? hit})? _holdGetAllAfterReject;
  final Map<String, int> writeCounts = {};

  _HeldReceiptControlStore(super.data) : super.withData();

  void armHoldNextGetAll(Completer<void> gate, {Completer<void>? hit}) {
    _getAllHooks.add((gate: gate, hit: hit));
  }

  void armHoldAfterWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    int? onWriteCount,
  }) {
    _holdAfterWrite.add(
      (key: key, onCount: onWriteCount, gate: gate, hit: hit),
    );
  }

  void armHoldAfterRemove(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    _holdAfterRemove.add((key: key, gate: gate, hit: hit));
  }

  void armRejectWrite(
    String key, {
    int? onWriteCount,
    Completer<void>? holdNextGetAllGate,
    Completer<void>? holdNextGetAllHit,
  }) {
    rejectWriteKey = key;
    rejectWriteOnCount = onWriteCount;
    if (holdNextGetAllGate != null) {
      _holdGetAllAfterReject = (
        gate: holdNextGetAllGate,
        hit: holdNextGetAllHit,
      );
    }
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

    if (rejectWriteKey == key &&
        (rejectWriteOnCount == null || rejectWriteOnCount == count)) {
      rejectWriteKey = null;
      rejectWriteOnCount = null;
      final afterReject = _holdGetAllAfterReject;
      _holdGetAllAfterReject = null;
      if (afterReject != null) {
        _getAllHooks.add(afterReject);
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

void _installPrefs(SharedPreferencesStorePlatform store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

ComicMedia _comic(String id, String title) => ComicMedia(
      book: (
        pluginId: 'comic_r26',
        repoUrl: _repoR26,
        mediaId: id,
      ),
      position: ComicPosition('ch1', 0),
      title: title,
      chapterTitle: 'Ch 1',
    );

List<String> _decodePlatformComicIds(Map<String, Object> rawMap) {
  final raw = rawMap[_comicKey] as String?;
  if (raw == null) return const [];
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  final books = (decoded['books'] as List).cast<Map<String, dynamic>>();
  return books
      .map((entry) => ComicEntry.fromJson(entry).media.book.mediaId)
      .toList()
      .reversed
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
      'R26 P0-1: Zero-gate microtask gap across isBoundPrefsActive in SharedPrefsSyncCoord',
      () {
    for (final reset in const [false, true]) {
      final expected = reset ? const ['third'] : const ['third', 'good', 'base'];

      test(
        'REVIEW-r26 minimal repro (10 rounds, reset=$reset): A commits during B isBoundPrefsActive -> immediate saveProgress(third) preserves $expected',
        () async {
          for (var round = 0; round < 10; round++) {
            final backend = _MicrotaskStore(getAllYields: 1, writeYields: 3);
            _installPrefs(backend);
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
            await shared.saveProgress(_comic('third', 'third'));
            await b;

            final platformIds = _decodePlatformComicIds(await backend.getAll());
            expect(
              platformIds,
              expected,
              reason: 'round=$round reset=$reset platform raw mismatch',
            );

            // ignore: invalid_use_of_visible_for_testing_member
            SharedPreferences.resetStatic();
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId).toList(),
              expected,
              reason: 'round=$round reset=$reset cold read mismatch',
            );
          }
        },
      );
    }

    test(
      '320-combination scheduling matrix (getAllYields 1..4 x writeYields 0..7 x postAYields 0..4 x good/reset): 320/320 zero failures',
      () async {
        final failures = <String>[];
        var total = 0;

        for (final reset in const [false, true]) {
          final expected =
              reset ? const ['third'] : const ['third', 'good', 'base'];
          for (var getAllYields = 1; getAllYields <= 4; getAllYields++) {
            for (var writeYields = 0; writeYields <= 7; writeYields++) {
              for (var postAYields = 0; postAYields <= 4; postAYields++) {
                total++;
                final backend = _MicrotaskStore(
                  getAllYields: getAllYields,
                  writeYields: writeYields,
                );
                _installPrefs(backend);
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
                for (var y = 0; y < postAYields; y++) {
                  await Future<void>.value();
                }
                await shared.saveProgress(_comic('third', 'third'));
                await b;

                final platformIds =
                    _decodePlatformComicIds(await backend.getAll());
                // ignore: invalid_use_of_visible_for_testing_member
                SharedPreferences.resetStatic();
                final cold = LocalComicStore();
                await cold.load();
                final coldIds =
                    cold.history.map((e) => e.media.book.mediaId).toList();

                if (platformIds.join(',') != expected.join(',') ||
                    coldIds.join(',') != expected.join(',')) {
                  failures.add(
                    'reset=$reset getAll=$getAllYields write=$writeYields '
                    'postA=$postAYields platform=$platformIds cold=$coldIds',
                  );
                }
              }
            }
          }
        }

        expect(total, 320);
        expect(
          failures,
          isEmpty,
          reason:
              '${failures.length}/$total combinations failed; sample: ${failures.take(8).join(' | ')}',
        );
      },
    );

    for (final reset in const [false, true]) {
      final expected = reset ? const ['third'] : const ['third', 'good', 'base'];

      test(
        'control (10 rounds, reset=$reset): waiting for B recovery before saveProgress(third) preserves $expected',
        () async {
          for (var round = 0; round < 10; round++) {
            final backend = _MicrotaskStore(getAllYields: 1, writeYields: 3);
            _installPrefs(backend);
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
            await b;
            await shared.saveProgress(_comic('third', 'third'));

            final platformIds = _decodePlatformComicIds(await backend.getAll());
            expect(platformIds, expected);

            // ignore: invalid_use_of_visible_for_testing_member
            SharedPreferences.resetStatic();
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId).toList(),
              expected,
            );
          }
        },
      );
    }

    for (final reset in const [false, true]) {
      final expectedFirstRead = reset ? const <String>[] : const ['good', 'base'];
      final expectedFinal =
          reset ? const ['third'] : const ['third', 'good', 'base'];

      for (final bStore in const ['comic', 'video', 'room']) {
        test(
          'R24 P0-2 control (reset=$reset, B=$bStore): held-receipt committed A still probes real platform backend ahead of activeStaleReloadRetries',
          () async {
            final store = _HeldReceiptControlStore({});
            _installPrefs(store);
            await SharedPreferences.getInstance();

            final storeA = LocalComicStore();
            await storeA.saveProgress(_comic('base', 'Base'));

            final aReceiptGate = Completer<void>();
            final aCommittedOnPlatform = Completer<void>();
            late final Future<void> futA;
            if (reset) {
              store.armHoldAfterRemove(
                _comicKey,
                aReceiptGate,
                hit: aCommittedOnPlatform,
              );
              futA = storeA.reset();
            } else {
              store.armHoldAfterWrite(
                _comicKey,
                aReceiptGate,
                hit: aCommittedOnPlatform,
                onWriteCount: 2,
              );
              futA = storeA.saveProgress(_comic('good', 'Good'));
            }
            await aCommittedOnPlatform.future;

            final bReloadGate = Completer<void>();
            final bReloadHit = Completer<void>();

            late final Future<void> futB;
            if (bStore == 'comic') {
              store.armRejectWrite(
                _comicKey,
                onWriteCount: reset ? 2 : 3,
                holdNextGetAllGate: bReloadGate,
                holdNextGetAllHit: bReloadHit,
              );
              final storeB = LocalComicStore();
              futB = storeB.saveProgress(_comic('rejected', 'Rejected'));
            } else if (bStore == 'video') {
              store.armRejectWrite(
                _videoPrefsKey,
                holdNextGetAllGate: bReloadGate,
                holdNextGetAllHit: bReloadHit,
              );
              futB = const VideoPreferencesStore()
                  .save(const VideoPreferences(defaultSpeed: 1.5));
            } else {
              store.armRejectWrite(
                _roomNicknameKey,
                holdNextGetAllGate: bReloadGate,
                holdNextGetAllHit: bReloadHit,
              );
              futB = const RoomPreferencesStore()
                  .save(const RoomPreferences(nickname: 'denied'))
                  .then((_) {});
            }
            await bReloadHit.future;

            final storeC = LocalComicStore();
            await storeC.load();
            expect(
              storeC.history.map((e) => e.media.book.mediaId).toList(),
              expectedFirstRead,
            );
            await storeC.saveProgress(_comic('third', 'Third'));

            bReloadGate.complete();
            await expectLater(futB, throwsStateError);

            aReceiptGate.complete();
            await futA;

            final platformIds = _decodePlatformComicIds(await store.getAll());
            expect(platformIds, expectedFinal);

            // ignore: invalid_use_of_visible_for_testing_member
            SharedPreferences.resetStatic();
            final cold = LocalComicStore();
            await cold.load();
            expect(
              cold.history.map((e) => e.media.book.mediaId).toList(),
              expectedFinal,
            );
          },
        );
      }
    }
  });
}
