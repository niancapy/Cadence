import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoR9 = 'https://r9-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';

enum _WriteFault { none, returnFalse, stateError, platformException }

class _ControllablePrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;

  String? faultKey;
  _WriteFault faultMode = _WriteFault.none;
  int rejectedWriteCount = 0;

  _ControllablePrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(String key, Completer<void> gate) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
  }

  void armSingleWriteFault(String key, _WriteFault mode) {
    faultKey = key;
    faultMode = mode;
    rejectedWriteCount = 0;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (holdBeforeWriteKey == key) {
      final gate = holdBeforeWriteGate;
      if (gate != null) {
        holdBeforeWriteKey = null;
        holdBeforeWriteGate = null;
        await gate.future;
      }
    }
    if (faultKey == key && faultMode != _WriteFault.none) {
      final mode = faultMode;
      faultKey = null;
      faultMode = _WriteFault.none;
      rejectedWriteCount++;
      switch (mode) {
        case _WriteFault.returnFalse:
          return false;
        case _WriteFault.stateError:
          throw StateError('injected backend write failure');
        case _WriteFault.platformException:
          throw PlatformException(
            code: 'WRITE_FAILED',
            message: 'injected platform write failure',
          );
        case _WriteFault.none:
          break;
      }
    }
    return super.setValue(valueType, key, value);
  }
}

void _installPrefs(_ControllablePrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

Map<String, dynamic> _mediaJson({
  required String mediaId,
  required String epId,
  required String title,
  required String epTitle,
  required int startPositionMs,
  bool isAdult = false,
}) =>
    {
      'plugin_id': 'film',
      'repo_url': _repoR9,
      'media_id': mediaId,
      'line_index': 0,
      'ep_id': epId,
      'title': title,
      'episode_title': epTitle,
      'start_position_ms': startPositionMs,
      'is_adult': isAdult,
    };

Map<String, dynamic> _recentEntryJson({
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
        'plugin_id': 'film',
        'repo_url': _repoR9,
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

class _ControllableRepo extends PluginRepositoryService {
  int resolveCalls = 0;
  Completer<void>? holdNextResolve;
  bool failNextResolveWithStateError = false;

  _ControllableRepo({required super.dio, required super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    resolveCalls++;
    final gate = holdNextResolve;
    if (gate != null) {
      holdNextResolve = null;
      await gate.future;
    }
    if (failNextResolveWithStateError) {
      failNextResolveWithStateError = false;
      throw StateError('injected resolve failure');
    }
    return super.resolve(descriptor, cancelToken: cancelToken);
  }
}

class _R9Rig {
  final _ControllablePrefsStore prefsStore;
  final _ControllableRepo repo;
  final PluginHubController hub;
  final FakePlayer player;
  final LocalPlayerController local;
  final SyncSessionController session;

  int get resolveCalls => repo.resolveCalls;
  set holdNextResolve(Completer<void>? value) => repo.holdNextResolve = value;
  set failNextResolveWithStateError(bool value) =>
      repo.failNextResolveWithStateError = value;

  _R9Rig._({
    required this.prefsStore,
    required this.repo,
    required this.hub,
    required this.player,
    required this.local,
    required this.session,
  });

  Future<void> dispose() async {
    final hold = repo.holdNextResolve;
    if (hold != null && !hold.isCompleted) hold.complete();
    session.dispose();
    local.dispose();
    hub.dispose();
    repo.dispose();
    await player.dispose();
  }
}

Future<_R9Rig> _createRealRepoRig(
  WidgetTester tester,
  Map<String, Object> initialPrefs,
) async {
  final prefsStore = _ControllablePrefsStore({
    'flutter.cadence_plugin_repos_v1': [_repoR9],
    ...initialPrefs,
  });
  _installPrefs(prefsStore);

  final dio = Dio();
  final storage = MemoryStorage();
  const scriptBody = '''
globalThis.search = async(q)=>{
  const s = typeof q === 'string' ? q : ((q && q.query) || '');
  return {
    items:[
      {mediaId:'mx',title:'ShowX',cover:'',remark:''},
      {mediaId:'mw',title:'ShowW',cover:'',remark:''}
    ].filter(i=>!s || i.title.indexOf(s)>=0),
    hasNextPage:false
  };
};
globalThis.getDetail = async(arg)=>{
  const id = typeof arg === 'string' ? arg : ((arg && arg.mediaId) || '');
  return id==='mw'
    ? ({title:'ShowW',desc:'',cover:'',lines:[{name:'line',episodes:[{epId:'w',title:'W1'}]}]})
    : ({title:'ShowX',desc:'',cover:'',lines:[{name:'line',episodes:[{epId:'x',title:'EpX'},{epId:'y',title:'EpY'}]}]});
};
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
  final manifest = {
    'schemaVersion': 2,
    'id': 'film',
    'name': '普通影院',
    'version': '1.0',
    'mediaType': 'video',
    'lang': 'zh-Hans',
    'nsfw': false,
    'contentWarning': 'safe',
    'capabilities': ['search', 'detail', 'streams'],
  };
  final scriptBytes = utf8.encode(
    'globalThis.manifest=${jsonEncode(manifest)};\n$scriptBody',
  );
  final scriptDigest = sha256.convert(scriptBytes).toString();
  final indexPayload = {
    'schemaVersion': 2,
    'repo': {'id': 'r9qjs', 'name': 'R9QJS'},
    'plugins': [
      {
        ...manifest,
        'scriptUrl': './film.js',
        'sha256': scriptDigest,
      },
    ],
  };

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: options.uri.path.endsWith('.json')
                ? jsonEncode(indexPayload)
                : scriptBytes,
          ),
        );
      },
    ),
  );

  final repo = _ControllableRepo(
    dio: dio,
    storage: storage,
  );
  final hub = createPluginHub(repo);
  await tester.runAsync(() async {
    await hub.subscribeRepository(_repoR9);
    await hub.installPlugin(hub.allPlugins.single);
    await hub.loadSavedRepositories();
  });

  final player = FakePlayer(position: Duration.zero);
  final local = LocalPlayerController(
    player: player,
    resolveStream: hub.resolveStream,
    videoCatalog: hub,
  );
  final session = SyncSessionController(
    localPlayer: local,
    pluginRepository: repo,
    videoCatalog: hub,
  );
  return _R9Rig._(
    prefsStore: prefsStore,
    repo: repo,
    hub: hub,
    player: player,
    local: local,
    session: session,
  );
}

Future<void> _mountHome(
  WidgetTester tester,
  _R9Rig rig, {
  String deviceId = 'dev_r9',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildCadenceLightTheme(SessionMode.solo),
      home: HomeHubPage(
        localPlayer: rig.local,
        syncSession: rig.session,
        deviceId: deviceId,
        pluginHub: rig.hub,
        videoSurfaceBuilder: (_) => const SizedBox.expand(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openShowXDetailViaSearch(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('home_search_input')),
    'ShowX',
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  for (var i = 0; i < 60 && find.text('普通影院').evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
  await tester.tap(find.text('ShowX').last);
  for (var i = 0;
      i < 60 &&
          find.byKey(const ValueKey('video_episode_row_x')).evaluate().isEmpty;
      i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 40,
}) async {
  for (var i = 0; i < maxSteps && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<Map<String, Object>> _readBackendAll(_ControllablePrefsStore store) =>
    store.getAll();

int? _backendRecentPos(Map<String, Object> backend, String epId) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final list = jsonDecode(raw) as List<dynamic>;
  for (final item in list) {
    final media =
        (item as Map<String, dynamic>)['media'] as Map<String, dynamic>;
    if (media['ep_id'] == epId) {
      return (media['start_position_ms'] as num?)?.toInt();
    }
  }
  return null;
}

List<String> _backendRecentEpIds(Map<String, Object> backend) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return const [];
  final list = jsonDecode(raw) as List<dynamic>;
  return list
      .map((e) => ((e as Map<String, dynamic>)['media']
          as Map<String, dynamic>)['ep_id'] as String)
      .toList();
}

Map<String, dynamic>? _backendLastMedia(Map<String, Object> backend) {
  final raw = backend[_lastMediaKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  return jsonDecode(raw) as Map<String, dynamic>;
}

Map<String, Object> _seedTwoShows() => {
      _lastMediaKey: jsonEncode(_mediaJson(
        mediaId: 'mw',
        epId: 'w',
        title: 'ShowW',
        epTitle: 'W1',
        startPositionMs: 23000,
      )),
      _recentListKey: jsonEncode([
        _recentEntryJson(
          mediaId: 'mw',
          epId: 'w',
          title: 'ShowW',
          epTitle: 'W1',
          startPositionMs: 23000,
          updatedAtMs: 2000,
        ),
        _recentEntryJson(
          mediaId: 'mx',
          epId: 'x',
          title: 'ShowX',
          epTitle: 'EpX',
          startPositionMs: 45000,
          updatedAtMs: 1000,
        ),
      ]),
      _recentActivityKey: jsonEncode({
        'v:film|$_repoR9|mw': {'ts': 2000, 'sig': '0|w|23000'},
        'v:film|$_repoR9|mx': {'ts': 1000, 'sig': '0|x|45000'},
      }),
    };

Map<String, Object> _seedTenShows() {
  final entries = List.generate(10, (i) {
    final idx = 9 - i;
    return _recentEntryJson(
      mediaId: 'mw$idx',
      epId: 'w$idx',
      title: 'ShowW$idx',
      epTitle: 'W$idx',
      startPositionMs: idx == 0 ? 15000 : 10000 + idx * 1000,
      updatedAtMs: 1000 + idx * 100,
    );
  });
  return {
    _lastMediaKey: jsonEncode(_mediaJson(
      mediaId: 'mw9',
      epId: 'w9',
      title: 'ShowW9',
      epTitle: 'W9',
      startPositionMs: 19000,
    )),
    _recentListKey: jsonEncode(entries),
  };
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r9_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
      'R9 P0-1a: Backing out while WatchPage stream resolve is pending leaves history completely untouched',
      () {
    for (final delayKey in const [null, _recentActivityKey, _recentListKey]) {
      testWidgets(
        'saved 45,000ms x + latest w: Back during resolve (delayKey=$delayKey) preserves x=45,000ms on backend and remounted resume',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final rig = await _createRealRepoRig(tester, _seedTwoShows());
          Completer<void>? prefsHold;
          addTearDown(() async {
            if (prefsHold != null && !prefsHold.isCompleted) {
              prefsHold.complete();
            }
            await rig.dispose();
          });
          await _mountHome(tester, rig, deviceId: 'dev_r9_p0_1a_45k');
          await _openShowXDetailViaSearch(tester);

          final resolveGate = Completer<void>();
          rig.holdNextResolve = resolveGate;
          if (delayKey != null) {
            prefsHold = Completer<void>();
            rig.prefsStore.armHoldBeforeWrite(delayKey, prefsHold);
          }

          await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));

          expect(find.byType(WatchPage), findsOneWidget);
          expect(rig.resolveCalls, 1);
          expect(rig.player.openCalls, 0);

          // Press system Back while resolve is still pending (open=0)!
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(WatchPage, skipOffstage: false), findsNothing);

          // Release resolve and any prefs delay, settle completely.
          resolveGate.complete();
          if (prefsHold != null && !prefsHold.isCompleted) {
            prefsHold.complete();
          }
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();

          final backend = await tester.runAsync(
            () => _readBackendAll(rig.prefsStore),
          );
          expect(
            [
              find.byType(WatchPage, skipOffstage: false).evaluate().length,
              rig.player.openCalls,
              rig.player.playCalls,
              _backendLastMedia(backend!)?['ep_id'],
              _backendRecentPos(backend, 'x'),
            ],
            [0, 0, 0, 'w', 45000],
          );

          // Unmount, prefs.reload(), remount fresh HomeHubPage, tap x -> resumes at 45,000ms!
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(() async {
            final p = await SharedPreferences.getInstance();
            await p.reload();
          });

          final player2 = FakePlayer(position: Duration.zero);
          final local2 = LocalPlayerController(
            player: player2,
            resolveStream: (desc) async => PlayStreamSource(
              url: 'https://cdn.test/${desc.mediaId}/${desc.epId}.mp4',
              format: 'mp4',
            ),
            videoCatalog: rig.hub,
          );
          final session2 = SyncSessionController(
            localPlayer: local2,
            videoCatalog: rig.hub,
          );
          addTearDown(() async {
            session2.dispose();
            local2.dispose();
            await player2.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local2,
                syncSession: session2,
                deviceId: 'dev_r9_p0_1a_remount',
                pluginHub: rig.hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
          await _pumpUntil(tester, () => player2.playCalls >= 1);
          await tester.pumpAndSettle();
          expect(local2.currentMedia?.epId, 'x');
          expect(player2.state.position.inMilliseconds, 45000);
        },
      );
    }

    testWidgets(
      'empty history & full 10-item [w9..w0]: Back during pending resolve creates 0 ghost cards and preserves w0 (15,000ms)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // 1. Empty history
        final rigEmpty = await _createRealRepoRig(tester, const {});
        addTearDown(rigEmpty.dispose);
        await _mountHome(tester, rigEmpty, deviceId: 'dev_r9_p0_1a_empty');
        await _openShowXDetailViaSearch(tester);

        final gateEmpty = Completer<void>();
        rigEmpty.holdNextResolve = gateEmpty;
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(WatchPage), findsOneWidget);
        expect(rigEmpty.player.openCalls, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        gateEmpty.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final emptyBackend = await tester.runAsync(
          () => _readBackendAll(rigEmpty.prefsStore),
        );
        expect(rigEmpty.player.openCalls, 0);
        expect(rigEmpty.player.playCalls, 0);
        expect(_backendLastMedia(emptyBackend!), isNull);
        expect(_backendRecentEpIds(emptyBackend), isEmpty);

        // 2. Full 10-item history [w9..w0]
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final rigTen = await _createRealRepoRig(tester, _seedTenShows());
        addTearDown(rigTen.dispose);
        await _mountHome(tester, rigTen, deviceId: 'dev_r9_p0_1a_ten');
        await _openShowXDetailViaSearch(tester);

        final gateTen = Completer<void>();
        rigTen.holdNextResolve = gateTen;
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(WatchPage), findsOneWidget);
        expect(rigTen.player.openCalls, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        gateTen.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final tenBackend = await tester.runAsync(
          () => _readBackendAll(rigTen.prefsStore),
        );
        expect(rigTen.player.openCalls, 0);
        expect(rigTen.player.playCalls, 0);
        expect(
          _backendRecentEpIds(tenBackend!),
          ['w9', 'w8', 'w7', 'w6', 'w5', 'w4', 'w3', 'w2', 'w1', 'w0'],
        );
        expect(_backendRecentPos(tenBackend, 'w0'), 15000);
      },
    );
  });

  group(
      'R9 P0-1b: Resolve StateError leaves history untouched while successful 0ms selection commits normally',
      () {
    testWidgets(
      'StateError on resolve preserves x=45,000ms, empty history, and full 10-item [w9..w0]; successful resolve plays 0ms and updates list',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // A. Saved 45,000ms + StateError
        final rig = await _createRealRepoRig(tester, _seedTwoShows());
        addTearDown(rig.dispose);
        await _mountHome(tester, rig, deviceId: 'dev_r9_p0_1b_45k');
        await _openShowXDetailViaSearch(tester);

        rig.failNextResolveWithStateError = true;
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(WatchPage), findsOneWidget);
        expect(rig.player.openCalls, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final errBackend = await tester.runAsync(
          () => _readBackendAll(rig.prefsStore),
        );
        expect(
          [
            rig.player.openCalls,
            rig.player.playCalls,
            _backendLastMedia(errBackend!)?['ep_id'],
            _backendRecentPos(errBackend, 'x'),
          ],
          [0, 0, 'w', 45000],
        );

        // B. Control: now allow resolve to succeed -> plays x at 0ms and updates list to x=0ms!
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await _pumpUntil(tester, () => rig.player.playCalls >= 1);
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsOneWidget);
        expect(rig.player.openCalls, 1);
        expect(rig.player.playCalls, 1);
        expect(rig.local.currentMedia?.epId, 'x');
        expect(rig.player.state.position.inMilliseconds, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final okBackend = await tester.runAsync(
          () => _readBackendAll(rig.prefsStore),
        );
        expect(_backendRecentPos(okBackend!, 'x'), 0);

        // C. Empty history + StateError -> still 0 cards
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        final rigEmpty = await _createRealRepoRig(tester, const {});
        addTearDown(rigEmpty.dispose);
        await _mountHome(tester, rigEmpty, deviceId: 'dev_r9_p0_1b_empty');
        await _openShowXDetailViaSearch(tester);
        rigEmpty.failNextResolveWithStateError = true;
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final emptyBackend = await tester.runAsync(
          () => _readBackendAll(rigEmpty.prefsStore),
        );
        expect(_backendRecentEpIds(emptyBackend!), isEmpty);

        // D. Full 10-item + StateError -> w0 preserved at 15,000ms
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        final rigTen = await _createRealRepoRig(tester, _seedTenShows());
        addTearDown(rigTen.dispose);
        await _mountHome(tester, rigTen, deviceId: 'dev_r9_p0_1b_ten');
        await _openShowXDetailViaSearch(tester);
        rigTen.failNextResolveWithStateError = true;
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final tenBackend = await tester.runAsync(
          () => _readBackendAll(rigTen.prefsStore),
        );
        expect(
          _backendRecentEpIds(tenBackend!),
          ['w9', 'w8', 'w7', 'w6', 'w5', 'w4', 'w3', 'w2', 'w1', 'w0'],
        );
        expect(_backendRecentPos(tenBackend, 'w0'), 15000);
      },
    );
  });

  group(
      'R9 P1-1a: History write faults emit sanitized diagnostics and auto-reconcile backend on exit without wedging queue',
      () {
    for (final targetKey in const [_recentListKey, _recentActivityKey]) {
      for (final fault in const [
        _WriteFault.none,
        _WriteFault.returnFalse,
        _WriteFault.stateError,
        _WriteFault.platformException,
      ]) {
        testWidgets(
          'key=$targetKey fault=${fault.name}: emits sanitized diagnostic on fault, reconciles backend==cache on exit, and preserves subsequent 20s/10s progress',
          (tester) async {
            tester.view.physicalSize = const Size(1280, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final logs = <String>[];
            final prevDebugPrint = debugPrint;
            debugPrint = (String? message, {int? wrapWidth}) {
              if (message != null) logs.add(message);
            };
            addTearDown(() => debugPrint = prevDebugPrint);

            final rig = await _createRealRepoRig(tester, _seedTwoShows());
            addTearDown(rig.dispose);
            await _mountHome(
              tester,
              rig,
              deviceId: 'dev_r9_p1_${fault.name}',
            );
            await _openShowXDetailViaSearch(tester);

            if (fault != _WriteFault.none) {
              rig.prefsStore.armSingleWriteFault(targetKey, fault);
            }

            // Open x from 0ms via WatchPage (uses real PluginRepositoryService play path).
            await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
            await _pumpUntil(tester, () => rig.player.playCalls >= 1);
            await tester.pumpAndSettle();
            expect(find.byType(WatchPage), findsOneWidget);
            expect(rig.local.currentMedia?.epId, 'x');
            expect(rig.player.state.position.inMilliseconds, 0);

            // Exit WatchPage -> exit refresh MUST reconcile dirty store back to backend!
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            await tester.runAsync(() => rig.local.flushPendingHistoryPersist());
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            final backend = await tester.runAsync(
              () => _readBackendAll(rig.prefsStore),
            );
            final prefs = await tester.runAsync(SharedPreferences.getInstance);
            final keyNoPrefix = targetKey.replaceFirst('flutter.', '');

            if (fault != _WriteFault.none) {
              expect(rig.prefsStore.rejectedWriteCount, 1);
              final diagLines =
                  logs.where((l) => l.contains(keyNoPrefix)).toList();
              expect(
                diagLines,
                isNotEmpty,
                reason: 'Expected sanitized diagnostic for $keyNoPrefix',
              );
              for (final line in diagLines) {
                expect(line, isNot(contains('ShowX')));
                expect(line, isNot(contains('https://')));
              }
            }

            // Backend MUST match SharedPreferences cache 100% for both keys!
            expect(
              backend![_recentListKey],
              prefs!.getString('cadence_solo_recent_history_v1'),
            );
            expect(
              backend[_recentActivityKey],
              prefs.getString('cadence_recent_activity_v1'),
            );
            expect(_backendRecentPos(backend, 'x'), 0);

            // Continue after fault: play x -> seek 20s -> exit -> play y -> seek 10s -> exit!
            await tester.tap(
              find.byKey(const ValueKey('video_detail_primary_play_btn')),
            );
            await _pumpUntil(tester, () => rig.player.playCalls >= 2);
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump(const Duration(milliseconds: 150));
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump(const Duration(milliseconds: 150));
            expect(rig.player.state.position.inMilliseconds, 20000);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();

            await tester.tap(find.byKey(const ValueKey('video_episode_row_y')));
            await _pumpUntil(tester, () => rig.player.playCalls >= 3);
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump(const Duration(milliseconds: 150));
            expect(rig.player.state.position.inMilliseconds, 10000);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();

            final finalBackend = await tester.runAsync(
              () => _readBackendAll(rig.prefsStore),
            );
            expect(_backendRecentPos(finalBackend!, 'x'), 20000);
            expect(_backendRecentPos(finalBackend, 'y'), 10000);
          },
        );
      }
    }
  });
}
