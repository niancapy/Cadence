import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoR5 = 'https://r5-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _legacyAdultKey = 'flutter.cadence_solo_last_media_adult';

class _FaultyPrefsStore extends InMemorySharedPreferencesStore {
  bool failAdultKeyWrites;
  bool failLastMediaWrites;
  bool failAdultKeyRemovals;
  Completer<void>? holdNextLastMediaWrite;
  void Function(Map<String, Object> snapshot)? onLastMediaAccepted;
  final Map<String, Object> mirror;

  _FaultyPrefsStore(
    super.data, {
    this.failAdultKeyWrites = false,
    this.failLastMediaWrites = false,
    this.failAdultKeyRemovals = false,
  })  : mirror = Map<String, Object>.from(data),
        super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == _legacyAdultKey && failAdultKeyWrites) {
      return false;
    }
    if (key == _lastMediaKey && failLastMediaWrites) {
      return false;
    }
    final ok = await super.setValue(valueType, key, value);
    if (ok) {
      mirror[key] = value;
      if (key == _lastMediaKey) {
        onLastMediaAccepted?.call(Map<String, Object>.from(mirror));
        final gate = holdNextLastMediaWrite;
        if (gate != null) {
          holdNextLastMediaWrite = null;
          await gate.future;
        }
      }
    }
    return ok;
  }

  @override
  Future<bool> remove(String key) async {
    if (key == _legacyAdultKey && failAdultKeyRemovals) {
      return false;
    }
    final ok = await super.remove(key);
    if (ok) mirror.remove(key);
    return ok;
  }
}

void _installPrefsStore(_FaultyPrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // Reset cached SharedPreferences singleton so the new store takes effect.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

PluginManifest _manifest({
  required String id,
  required bool nsfw,
  String version = '1.0',
}) =>
    PluginManifest(
      id: id,
      repoUrl: _repoR5,
      name: '源 $id',
      version: version,
      type: 'video',
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: nsfw,
      contentWarning: nsfw ? 'nsfw' : 'safe',
      capabilities: const ['search', 'detail', 'streams'],
      sha256: 'a' * 64,
    );

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r5_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R5 P0-1: Atomic single-key storage prevents split-write adult leak', () {
    testWidgets(
      'failing legacy adult key write or mid-write snapshot never leaks adult title or auto-seeks 99999ms after restart on safe manifest',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Map<String, Object>? midWriteSnapshot;
        final store1 = _FaultyPrefsStore(
          {},
          failAdultKeyWrites: true,
        );
        store1.onLastMediaAccepted = (snap) {
          midWriteSnapshot ??= snap;
        };
        _installPrefsStore(store1);

        final adultM = _manifest(id: 'priv', nsfw: true, version: '1.0');
        final hub1 = PluginHubController(
          onListCatalogPlugins: () async => [adultM],
          onListInstalledPlugins: () async => [adultM],
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/priv/e1.mp4',
            format: 'mp4',
          ),
        );
        await tester.runAsync(() => hub1.loadSavedRepositories());
        hub1.showNsfw = true;

        final player1 = FakePlayer(position: Duration.zero);
        final local1 = LocalPlayerController(
          player: player1,
          resolveStream: hub1.resolveStream,
          videoCatalog: hub1,
        );
        final session1 = SyncSessionController(
          localPlayer: local1,
          videoCatalog: hub1,
        );

        const adultDesc99k = SharedMediaDescriptor(
          pluginId: 'priv',
          repoUrl: _repoR5,
          mediaId: 'm_priv',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitlePrivate',
          episodeTitle: '第1集',
          startPositionMs: 99999,
        );
        await session1.loadMedia(adultDesc99k);
        await local1.stopPlayback();
        session1.dispose();
        local1.dispose();
        hub1.dispose();
        await player1.dispose();

        expect(midWriteSnapshot, isNotNull);

        // Rebuild prefs from the exact mid-write snapshot (before any 2nd key could exist)
        // AND also test the final store1 mirror.
        for (final snapshot in [midWriteSnapshot!, store1.mirror]) {
          _installPrefsStore(_FaultyPrefsStore(snapshot));

          final safeM = _manifest(id: 'priv', nsfw: false, version: '2.0');
          final hub2 = PluginHubController(
            onListCatalogPlugins: () async => [safeM],
            onListInstalledPlugins: () async => [safeM],
            onResolveStream: (_) async => const PlayStreamSource(
              url: 'https://cdn.test/priv/e1.mp4',
              format: 'mp4',
            ),
          );
          await tester.runAsync(() => hub2.loadSavedRepositories());
          final player2 = FakePlayer(position: Duration.zero);
          final local2 = LocalPlayerController(
            player: player2,
            resolveStream: hub2.resolveStream,
            videoCatalog: hub2,
          );
          final session2 = SyncSessionController(
            localPlayer: local2,
            videoCatalog: hub2,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local2,
                syncSession: session2,
                deviceId: 'dev_r5_p0_1',
                pluginHub: hub2,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('TitlePrivate'), findsNothing);

          // Direct playback with 0ms MUST NOT seek to 99,999ms
          await session2.loadMedia(adultDesc99k.copyWith(startPositionMs: 0));
          expect(player2.seekCalls, 0);
          expect(player2.state.position, Duration.zero);
          expect(local2.currentMedia?.startPositionMs, 0);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          session2.dispose();
          local2.dispose();
          hub2.dispose();
          await player2.dispose();
        }
      },
    );

    testWidgets(
      'real QuickJS PluginRepositoryService: failing adult key write or failed single-key write never leaks title or seeks 99999ms after reinstall as safe v2.0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final dio = Dio();
        final storage = MemoryStorage();
        var isAdult = true;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              const scriptBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'TitlePrivateQJS',cover:'',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'TitlePrivateQJS',desc:'',cover:'',lines:[{name:'line',episodes:[{epId:'e1',title:'ep1'}]}]});
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
              final manifest = {
                'schemaVersion': 2,
                'id': 'film',
                'name': '影院',
                'version': isAdult ? '1.0' : '2.0',
                'mediaType': 'video',
                'lang': 'zh-Hans',
                'nsfw': isAdult,
                'contentWarning': isAdult ? 'nsfw' : 'safe',
                'capabilities': ['search', 'detail', 'streams'],
              };
              final bytes = utf8.encode(
                'globalThis.manifest=${jsonEncode(manifest)};\n$scriptBody',
              );
              final index = {
                'schemaVersion': 2,
                'repo': {'id': 'r5qjs', 'name': 'R5QJS'},
                'plugins': [
                  {
                    ...manifest,
                    'scriptUrl': './film.js',
                    'sha256': sha256.convert(bytes).toString(),
                  },
                ],
              };
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: options.uri.path.endsWith('.json')
                      ? jsonEncode(index)
                      : bytes,
                ),
              );
            },
          ),
        );

        final store = _FaultyPrefsStore({}, failAdultKeyWrites: true);
        _installPrefsStore(store);

        final repo = PluginRepositoryService(dio: dio, storage: storage);
        final player = FakePlayer(position: Duration.zero);
        final local = LocalPlayerController(
          player: player,
          resolveStream: (_) async => throw UnimplementedError(),
        );
        final session = SyncSessionController(
          localPlayer: local,
          pluginRepository: repo,
        );
        addTearDown(() async {
          session.dispose();
          local.dispose();
          repo.dispose();
          dio.close(force: true);
          await player.dispose();
        });

        const desc0 = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _repoR5,
          mediaId: 'm1',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitlePrivateQJS',
          episodeTitle: 'ep1',
          startPositionMs: 0,
        );

        await tester.runAsync(() async {
          repo.showNsfw = true;
          await repo.subscribe(_repoR5);
          await repo.installPlugin(repoUrl: _repoR5, pluginId: 'film');
          await session.loadMedia(desc0);
          await local.seekByUser(const Duration(milliseconds: 99999));
          await local.stopPlayback();

          // Cold-reload prefs from disk (mirror of persisted store)
          _installPrefsStore(_FaultyPrefsStore(store.mirror));

          isAdult = false;
          await repo.subscribe(_repoR5);
          await repo.uninstallPlugin(repoUrl: _repoR5, pluginId: 'film');
          await repo.installPlugin(repoUrl: _repoR5, pluginId: 'film');
          repo.showNsfw = false;

          final seeksBefore = player.seekCalls;
          await session.loadMedia(desc0);
          expect(player.seekCalls - seeksBefore, 0);
          expect(local.currentMedia?.startPositionMs, 0);
          expect(player.state.position, Duration.zero);
        });
      },
    );

    testWidgets(
      'single-key setString failure throws StateError on direct save, writes zero partial data, and never leaks or crashes playback',
      (tester) async {
        final store = _FaultyPrefsStore({}, failLastMediaWrites: true);
        _installPrefsStore(store);

        const adultDesc = SharedMediaDescriptor(
          pluginId: 'priv',
          repoUrl: _repoR5,
          mediaId: 'm_fail',
          lineIndex: 0,
          epId: 'e1',
          title: 'FailedWritePrivate',
          episodeTitle: '第1集',
          startPositionMs: 99999,
        );
        await expectLater(
          LocalHistoryStore.saveWithAdult(adultDesc, isAdult: true),
          throwsStateError,
        );
        expect(store.mirror[_lastMediaKey], isNull);
        expect(store.mirror[_legacyAdultKey], isNull);

        // Subsequent normal write succeeds cleanly (queue is NOT poisoned by failed write)
        store.failLastMediaWrites = false;
        await LocalHistoryStore.saveWithAdult(adultDesc, isAdult: true);
        final record = await LocalHistoryStore.loadRecord();
        expect(record, isNotNull);
        expect(record!.media.title, 'FailedWritePrivate');
        expect(record.isAdult, isTrue);
      },
    );
  });

  group('R5 P1-1: Overlapping read & stale legacy marker never contaminate normal video',
      () {
    testWidgets(
      'overlapping SoloHistoryController.loadEntries while switching from adult A to safe B never marks B adult and preserves 8500ms normal resume',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _FaultyPrefsStore({});
        _installPrefsStore(store);

        final adultA = _manifest(id: 'adult_a', nsfw: true);
        final safeB = _manifest(id: 'safe_b', nsfw: false);
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adultA, safeB],
          onListInstalledPlugins: () async => [adultA, safeB],
          onResolveStream: (desc) async => PlayStreamSource(
            url: 'https://cdn.test/${desc.pluginId}/${desc.epId}.mp4',
            format: 'mp4',
          ),
        );
        await tester.runAsync(() => hub.loadSavedRepositories());
        hub.showNsfw = true;

        final player = FakePlayer(position: Duration.zero);
        final local = LocalPlayerController(
          player: player,
          resolveStream: hub.resolveStream,
          videoCatalog: hub,
        );
        final session = SyncSessionController(
          localPlayer: local,
          videoCatalog: hub,
        );
        addTearDown(() async {
          session.dispose();
          local.dispose();
          hub.dispose();
          await player.dispose();
        });

        const descA = SharedMediaDescriptor(
          pluginId: 'adult_a',
          repoUrl: _repoR5,
          mediaId: 'm_a',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitleAdultA',
          episodeTitle: '第1集',
          startPositionMs: 12000,
        );
        const descB = SharedMediaDescriptor(
          pluginId: 'safe_b',
          repoUrl: _repoR5,
          mediaId: 'm_b',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitleNormal',
          episodeTitle: '第1集',
          startPositionMs: 0,
        );

        // 1. Play adult A and persist
        await session.loadMedia(descA);
        await local.seekByUser(const Duration(seconds: 15));
        await local.stopPlayback();

        // 2. Open safe B and hold right after backend accepts B's last_media write
        final holdGate = Completer<void>();
        final acceptedB = Completer<void>();
        store.holdNextLastMediaWrite = holdGate;
        store.onLastMediaAccepted = (snap) {
          final raw = snap[_lastMediaKey] as String?;
          if (raw != null && raw.contains('TitleNormal') && !acceptedB.isCompleted) {
            acceptedB.complete();
          }
        };

        final openB = session.loadMedia(descB.copyWith(startPositionMs: 1000));
        await acceptedB.future;

        // Overlapping reader runs while B's write Future is still held!
        const historyCtrl =
            SoloHistoryController(historyStore: LocalHistoryStore());
        final overlappingEntries = await historyCtrl.loadEntries();
        final overlappingB = overlappingEntries
            .where((e) => e.descriptor.mediaId == 'm_b')
            .firstOrNull;
        expect(overlappingB, isNotNull);
        expect(overlappingB!.isAdult, isNot(isTrue));

        // Release write, advance B to 8,500ms, stop, turn OFF showNsfw
        holdGate.complete();
        await openB;
        await local.seekByUser(const Duration(milliseconds: 8500));
        await local.stopPlayback();
        hub.showNsfw = false;

        // Home MUST show TitleNormal (1) and hide TitleAdultA (0)
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'dev_r5_p1_1a',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TitleNormal'), findsOneWidget);
        expect(find.text('TitleAdultA'), findsNothing);

        // Re-opening safe B at 0ms MUST resume to 8,500ms!
        final seeksBefore = player.seekCalls;
        final playsBefore = player.playCalls;
        await session.loadMedia(descB);
        expect(
          [
            player.seekCalls - seeksBefore,
            player.state.position.inMilliseconds,
            player.playCalls - playsBefore,
          ],
          [1, 8500, 1],
        );
      },
    );

    testWidgets(
      'unremovable legacy cadence_solo_last_media_adult=true never contaminates subsequent normal video B or blocks 8500ms resume',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const descA = SharedMediaDescriptor(
          pluginId: 'adult_a',
          repoUrl: _repoR5,
          mediaId: 'm_a',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitleAdultA',
          episodeTitle: '第1集',
          startPositionMs: 20000,
        );
        const descB = SharedMediaDescriptor(
          pluginId: 'safe_b',
          repoUrl: _repoR5,
          mediaId: 'm_b',
          lineIndex: 0,
          epId: 'e1',
          title: 'TitleNormalLegacy',
          episodeTitle: '第1集',
          startPositionMs: 0,
        );

        // Seed legacy split-key format on disk and make remove(_legacyAdultKey) ALWAYS return false!
        final store = _FaultyPrefsStore(
          {
            _lastMediaKey: jsonEncode(descA.toJson()),
            _legacyAdultKey: true,
          },
          failAdultKeyRemovals: true,
        );
        _installPrefsStore(store);

        final adultA = _manifest(id: 'adult_a', nsfw: true);
        final safeB = _manifest(id: 'safe_b', nsfw: false);
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adultA, safeB],
          onListInstalledPlugins: () async => [adultA, safeB],
          onResolveStream: (desc) async => PlayStreamSource(
            url: 'https://cdn.test/${desc.pluginId}/${desc.epId}.mp4',
            format: 'mp4',
          ),
        );
        await tester.runAsync(() => hub.loadSavedRepositories());
        final player = FakePlayer(position: Duration.zero);
        final local = LocalPlayerController(
          player: player,
          resolveStream: hub.resolveStream,
          videoCatalog: hub,
        );
        final session = SyncSessionController(
          localPlayer: local,
          videoCatalog: hub,
        );
        addTearDown(() async {
          session.dispose();
          local.dispose();
          hub.dispose();
          await player.dispose();
        });

        // Play safe B to 8,500ms, stop, then cold-reload prefs from persisted store
        await session.loadMedia(descB);
        await local.seekByUser(const Duration(milliseconds: 8500));
        await local.stopPlayback();
        _installPrefsStore(
          _FaultyPrefsStore(store.mirror, failAdultKeyRemovals: true),
        );

        // Mount Home with showNsfw == false -> TitleNormalLegacy MUST be visible!
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'dev_r5_p1_1b',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TitleNormalLegacy'), findsOneWidget);

        // Re-open safe B at 0ms -> MUST resume cleanly to 8,500ms!
        final seeksBefore = player.seekCalls;
        final playsBefore = player.playCalls;
        await session.loadMedia(descB);
        expect(
          [
            player.seekCalls - seeksBefore,
            player.state.position.inMilliseconds,
            player.playCalls - playsBefore,
          ],
          [1, 8500, 1],
        );
      },
    );
  });
}
