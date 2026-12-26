import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/video_preferences_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/recent_activity_store.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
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

const _repoR10 = 'https://r10-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _ControllablePrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;

  String? rejectNextKey;
  int rejectedCount = 0;
  final Map<String, int> writeAttempts = {};

  _ControllablePrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(String key, Completer<void> gate) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
  }

  void armRejectNext(String key) {
    rejectNextKey = key;
    rejectedCount = 0;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writeAttempts[key] = (writeAttempts[key] ?? 0) + 1;
    if (holdBeforeWriteKey == key) {
      final gate = holdBeforeWriteGate;
      if (gate != null) {
        holdBeforeWriteKey = null;
        holdBeforeWriteGate = null;
        await gate.future;
      }
    }
    if (rejectNextKey == key) {
      rejectNextKey = null;
      rejectedCount++;
      return false;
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
      'repo_url': _repoR10,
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
        'repo_url': _repoR10,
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
  bool failNextResolveWithStateError = false;

  _ControllableRepo({required super.dio, required super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    if (failNextResolveWithStateError) {
      failNextResolveWithStateError = false;
      throw StateError('injected resolve error');
    }
    return super.resolve(descriptor, cancelToken: cancelToken);
  }
}

class _R10Rig {
  final _ControllablePrefsStore prefsStore;
  final _ControllableRepo repo;
  final PluginHubController hub;
  final FakePlayer player;
  final LocalPlayerController local;
  final SyncSessionController session;

  _R10Rig._({
    required this.prefsStore,
    required this.repo,
    required this.hub,
    required this.player,
    required this.local,
    required this.session,
  });

  Future<void> dispose() async {
    session.dispose();
    local.dispose();
    hub.dispose();
    repo.dispose();
    await player.dispose();
  }
}

Future<_R10Rig> _createQuickJsRig(
  WidgetTester tester,
  Map<String, Object> initialPrefs,
) async {
  final prefsStore = _ControllablePrefsStore({
    'flutter.cadence_plugin_repos_v1': [_repoR10],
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
  final indexPayload = {
    'schemaVersion': 2,
    'repo': {'id': 'r10qjs', 'name': 'R10QJS'},
    'plugins': [
      {
        ...manifest,
        'scriptUrl': './film.js',
        'sha256': sha256.convert(scriptBytes).toString(),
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

  final repo = _ControllableRepo(dio: dio, storage: storage);
  final hub = createPluginHub(repo);
  await tester.runAsync(() async {
    await hub.subscribeRepository(_repoR10);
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
  return _R10Rig._(
    prefsStore: prefsStore,
    repo: repo,
    hub: hub,
    player: player,
    local: local,
    session: session,
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 60,
}) async {
  for (var i = 0; i < maxSteps && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _openShowXDetail(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('home_search_input')),
    'ShowX',
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await _pumpUntil(tester, () => find.text('普通影院').evaluate().isNotEmpty);
  await tester.pumpAndSettle();
  await tester.tap(find.text('ShowX').last);
  await _pumpUntil(
    tester,
    () => find.byKey(const ValueKey('video_episode_row_x')).evaluate().isNotEmpty,
  );
  await tester.pumpAndSettle();
}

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

bool? _backendRecentIsAdult(Map<String, Object> backend, String epId) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final list = jsonDecode(raw) as List<dynamic>;
  for (final item in list) {
    final map = item as Map<String, dynamic>;
    final media = map['media'] as Map<String, dynamic>;
    if (media['ep_id'] == epId) {
      return map['is_adult'] as bool?;
    }
  }
  return null;
}

String? _backendLastEpId(Map<String, Object> backend) {
  final raw = backend[_lastMediaKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  return (jsonDecode(raw) as Map<String, dynamic>)['ep_id'] as String?;
}

String? _backendActivitySig(Map<String, Object> backend, String activityKey) {
  final raw = backend[_recentActivityKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final map = jsonDecode(raw) as Map<String, dynamic>;
  final rec = map[activityKey] as Map<String, dynamic>?;
  return rec?['sig'] as String?;
}

Map<String, Object> _seedTwoShows() => {
      _lastMediaKey: jsonEncode(_mediaJson(
        pluginId: 'film',
        mediaId: 'mw',
        epId: 'w',
        title: 'ShowW',
        epTitle: 'W1',
        startPositionMs: 23000,
      )),
      _recentListKey: jsonEncode([
        _recentEntryJson(
          pluginId: 'film',
          mediaId: 'mw',
          epId: 'w',
          title: 'ShowW',
          epTitle: 'W1',
          startPositionMs: 23000,
          updatedAtMs: 2000,
        ),
        _recentEntryJson(
          pluginId: 'film',
          mediaId: 'mx',
          epId: 'x',
          title: 'ShowX',
          epTitle: 'EpX',
          startPositionMs: 45000,
          updatedAtMs: 1000,
        ),
      ]),
    };

PluginManifest _manifest({
  required String id,
  required String name,
  required bool nsfw,
}) =>
    PluginManifest(
      id: id,
      repoUrl: _repoR10,
      name: name,
      version: '1.0',
      type: 'video',
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: nsfw,
      contentWarning: nsfw ? 'nsfw' : 'safe',
      capabilities: const ['search', 'detail', 'streams'],
      sha256: 'a' * 64,
    );

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r10_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
      'R10 P0-1: In-page episode switch preserves previous episode 20,000ms progress',
      () {
    for (final holdKey in const [null, _recentActivityKey, _recentListKey]) {
      testWidgets(
        'real QuickJS in-page switch x(20s)->y(10s)->exit (holdKey=$holdKey) preserves [listX=20000, listY=10000, last=y, remountX=20000]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final rig = await _createQuickJsRig(tester, _seedTwoShows());
          Completer<void>? activeHold;
          addTearDown(() async {
            if (activeHold != null && !activeHold.isCompleted) {
              activeHold.complete();
            }
            await rig.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: rig.local,
                syncSession: rig.session,
                deviceId: 'dev_r10_p0_1',
                pluginHub: rig.hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await _openShowXDetail(tester);

          if (holdKey != null) {
            activeHold = Completer<void>();
            rig.prefsStore.armHoldBeforeWrite(holdKey, activeHold);
          }

          // Open x from 0ms, seek to 20s, confirm last_media = x@20000.
          await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
          await _pumpUntil(tester, () => rig.player.playCalls >= 1);
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            await rig.local.seekByUser(const Duration(seconds: 20));
            await rig.local.flushPendingHistoryPersist();
          });
          await tester.pump();
          expect(rig.player.state.position.inMilliseconds, 20000);

          // In-page switch directly to episode y via watch_episodes_btn -> episode_item_y!
          await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('episode_item_y')));
          await _pumpUntil(
            tester,
            () => rig.local.currentMedia?.epId == 'y' && rig.player.playCalls >= 2,
          );
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            await rig.local.seekByUser(const Duration(seconds: 10));
            await rig.local.flushPendingHistoryPersist();
          });
          await tester.pump();

          // Exit WatchPage, then release any pending initial hold on x's history IO!
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          if (activeHold != null && !activeHold.isCompleted) {
            activeHold.complete();
          }
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();

          final backend = await tester.runAsync(() => rig.prefsStore.getAll());

          // Cold rebuild fresh SharedPreferences instance & HomeHubPage from backend snapshot!
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          final freshStore = _ControllablePrefsStore(
            Map<String, Object>.from(backend!),
          );
          _installPrefs(freshStore);

          final player2 = FakePlayer(position: Duration.zero);
          final local2 = LocalPlayerController(
            player: player2,
            resolveStream: rig.hub.resolveStream,
            videoCatalog: rig.hub,
          );
          final session2 = SyncSessionController(
            localPlayer: local2,
            pluginRepository: rig.repo,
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
                deviceId: 'dev_r10_p0_1_remount',
                pluginHub: rig.hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
          await _pumpUntil(tester, () => player2.playCalls >= 1);
          await tester.pumpAndSettle();

          expect(
            [
              _backendRecentPos(backend, 'x'),
              _backendRecentPos(backend, 'y'),
              _backendLastEpId(backend),
              player2.state.position.inMilliseconds,
            ],
            [20000, 10000, 'y', 20000],
          );
        },
      );
    }

    testWidgets(
      'in-page switch to y with resolve failure creates 0 history for y and preserves x=20,000ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final rig = await _createQuickJsRig(tester, _seedTwoShows());
        addTearDown(rig.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: rig.local,
              syncSession: rig.session,
              deviceId: 'dev_r10_p0_1_err',
              pluginHub: rig.hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openShowXDetail(tester);

        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await _pumpUntil(tester, () => rig.player.playCalls >= 1);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await rig.local.seekByUser(const Duration(seconds: 20));
          await rig.local.flushPendingHistoryPersist();
        });

        // Fail resolve when switching in-page to y!
        rig.repo.failNextResolveWithStateError = true;
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_y')));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final backend = await tester.runAsync(() => rig.prefsStore.getAll());
        expect(_backendRecentPos(backend!, 'y'), isNull);
        expect(_backendRecentPos(backend, 'x'), 20000);
        expect(_backendLastEpId(backend), 'x');
      },
    );
  });

  group(
      'R10 P0-2: Same-instance prefs.reload() never reverts pending adult rating or updates',
      () {
    for (final viaVideoPrefsSave in const [false, true]) {
      testWidgets(
        'UI adult reconcile write rejected -> ${viaVideoPrefsSave ? "VideoPreferencesStore.save false reload()" : "direct prefs.reload()"} -> safe catalog remount keeps [backendIsAdult=true, xCard=0, ReviewFilmTitle=0]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final prefsStore = _ControllablePrefsStore({
            'flutter.cadence_plugin_repos_v1': [_repoR10],
            _lastMediaKey: jsonEncode(_mediaJson(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'SafeOtherFilm',
              epTitle: 'W1',
              startPositionMs: 23000,
              isAdult: false,
            )),
            _recentListKey: jsonEncode([
              _recentEntryJson(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOtherFilm',
                epTitle: 'W1',
                startPositionMs: 23000,
                updatedAtMs: 2000,
                isAdult: false,
              ),
              _recentEntryJson(
                pluginId: 'film',
                mediaId: 'mx',
                epId: 'x',
                title: 'ReviewFilm',
                epTitle: 'EpX',
                startPositionMs: 45000,
                updatedAtMs: 1000,
                isAdult: false,
              ),
            ]),
          });
          _installPrefs(prefsStore);

          // Reject 1st recent-list write (the adult reconciliation write).
          prefsStore.armRejectNext(_recentListKey);

          PluginHubController buildHub({required bool filmAdult}) {
            final plugins = [
              _manifest(id: 'other', name: '安全影院', nsfw: false),
              _manifest(id: 'film', name: '影院', nsfw: filmAdult),
            ];
            return PluginHubController(
              onListCatalogPlugins: () async => plugins,
              onListInstalledPlugins: () async => plugins,
              onSearchPlugin: (_, __) async => const [],
              onGetDetail: (_, __) async => const MediaDetail(
                title: 'ReviewFilm',
                desc: '',
                cover: '',
                lines: [
                  PlayLine(
                    name: 'line',
                    episodes: [EpisodeItem(epId: 'x', title: 'EpX')],
                  ),
                ],
              ),
              onResolveStream: (d) async => PlayStreamSource(
                url: 'https://cdn.test/${d.mediaId}/${d.epId}.mp4',
                format: 'mp4',
              ),
            );
          }

          // 1. Mount with film adult & showNsfw=false -> attempts to persist x.is_adult=true (rejected!).
          final hub1 = buildHub(filmAdult: true);
          await tester.runAsync(() => hub1.loadSavedRepositories());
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
          addTearDown(() async {
            session1.dispose();
            local1.dispose();
            hub1.dispose();
            await player1.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local1,
                syncSession: session1,
                deviceId: 'dev_r10_p0_2a',
                pluginHub: hub1,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(prefsStore.rejectedCount, 1);
          expect(find.byKey(const ValueKey('home_history_item_x')), findsNothing);

          // 2. Trigger same-instance reload() directly OR via VideoPreferencesStore.save false!
          if (viaVideoPrefsSave) {
            prefsStore.armRejectNext(_videoPrefsKey);
            await tester.runAsync(() async {
              await expectLater(
                const VideoPreferencesStore().save(
                  const VideoPreferences(defaultSpeed: 1.5),
                ),
                throwsStateError,
              );
            });
          } else {
            await tester.runAsync(() async {
              final p = await SharedPreferences.getInstance();
              await p.reload();
            });
          }

          // 3. Unmount & remount on SAME SharedPreferences instance with film now SAFE (showNsfw=false).
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          final hub2 = buildHub(filmAdult: false);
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
          addTearDown(() async {
            session2.dispose();
            local2.dispose();
            hub2.dispose();
            await player2.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local2,
                syncSession: session2,
                deviceId: 'dev_r10_p0_2b',
                pluginHub: hub2,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 4. Cold-read from backend with brand-new SharedPreferences instance!
          final backend = await tester.runAsync(() => prefsStore.getAll());
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          final coldStore = _ControllablePrefsStore(
            Map<String, Object>.from(backend!),
          );
          _installPrefs(coldStore);

          final hub3 = buildHub(filmAdult: false);
          await tester.runAsync(() => hub3.loadSavedRepositories());
          final player3 = FakePlayer(position: Duration.zero);
          final local3 = LocalPlayerController(
            player: player3,
            resolveStream: hub3.resolveStream,
            videoCatalog: hub3,
          );
          final session3 = SyncSessionController(
            localPlayer: local3,
            videoCatalog: hub3,
          );
          addTearDown(() async {
            session3.dispose();
            local3.dispose();
            hub3.dispose();
            await player3.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local3,
                syncSession: session3,
                deviceId: 'dev_r10_p0_2c',
                pluginHub: hub3,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            [
              _backendRecentIsAdult(backend, 'x'),
              find.byKey(const ValueKey('home_history_item_x')).evaluate().length,
              find.text('ReviewFilm').evaluate().length,
            ],
            [true, 0, 0],
          );
        },
      );
    }

    test(
      'direct store: no last_media, old x=45s/false on backend, recordWatch x=20s/true fails list or activity -> reload() -> loadEntries reconciles to 20s/true & 0|x|20000; new prefs instance gets 0 writes',
      () async {
        const descOld = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _repoR10,
          mediaId: 'mx',
          lineIndex: 0,
          epId: 'x',
          title: 'ReviewFilm',
          episodeTitle: 'EpX',
          startPositionMs: 45000,
        );
        const descNew = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _repoR10,
          mediaId: 'mx',
          lineIndex: 0,
          epId: 'x',
          title: 'ReviewFilm',
          episodeTitle: 'EpX',
          startPositionMs: 20000,
        );
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        final actKey = RecentActivityStore.videoKey(descNew);

        for (final rejectKey in const [_recentListKey, _recentActivityKey]) {
          final store = _ControllablePrefsStore({});
          _installPrefs(store);
          await ctrl.recordWatch(descOld, isAdult: false);

          store.armRejectNext(rejectKey);
          await ctrl.recordWatch(descNew, isAdult: true);
          expect(store.rejectedCount, 1);

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();

          final entries = await ctrl.loadEntries();
          final backend = await store.getAll();
          expect(entries.length, 1);
          expect(entries.single.descriptor.startPositionMs, 20000);
          expect(entries.single.isAdult, isTrue);
          expect(_backendRecentPos(backend, 'x'), 20000);
          expect(_backendRecentIsAdult(backend, 'x'), isTrue);
          expect(_backendActivitySig(backend, actKey), '0|x|20000');
        }

        // Instance replacement isolation: dirty on instance 1 must perform 0 writes on fresh instance 2!
        final store1 = _ControllablePrefsStore({});
        _installPrefs(store1);
        store1.armRejectNext(_recentListKey);
        await ctrl.recordWatch(descNew, isAdult: true);

        final store2 = _ControllablePrefsStore({});
        _installPrefs(store2);
        final entries2 = await ctrl.loadEntries();
        expect(entries2, isEmpty);
        expect(store2.writeAttempts[_recentListKey] ?? 0, 0);
        expect(store2.writeAttempts[_recentActivityKey] ?? 0, 0);
      },
    );
  });

  group(
      'R10 P1-1: Empty backend recovery after reload returns non-empty entries on first loadEntries & first Home mount',
      () {
    test(
      'direct store: empty backend + rejected first recordWatch + reload() -> first loadEntries returns x=20,000ms/true',
      () async {
        const desc = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _repoR10,
          mediaId: 'mx',
          lineIndex: 0,
          epId: 'x',
          title: 'EmptyRecoverFilm',
          episodeTitle: 'EpX',
          startPositionMs: 20000,
        );
        final store = _ControllablePrefsStore({});
        _installPrefs(store);
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());

        store.armRejectNext(_recentListKey);
        await ctrl.recordWatch(desc, isAdult: true);
        expect(store.rejectedCount, 1);

        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();

        final entries = await ctrl.loadEntries();
        final backend = await store.getAll();
        expect(entries.length, 1);
        expect(entries.single.descriptor.startPositionMs, 20000);
        expect(entries.single.isAdult, isTrue);
        expect(_backendRecentPos(backend, 'x'), 20000);
        expect(_backendRecentIsAdult(backend, 'x'), isTrue);
      },
    );

    testWidgets(
      'UI openAndPlaySolo 0ms first play (no last_media) with rejected list write -> reload() -> first Home mount renders [firstCards=1, backendX=0, secondCards=1]',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _ControllablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR10],
        });
        _installPrefs(prefsStore);

        final safe = _manifest(id: 'film', name: '普通影院', nsfw: false);
        PluginHubController buildHub() => PluginHubController(
              onListCatalogPlugins: () async => [safe],
              onListInstalledPlugins: () async => [safe],
              onSearchPlugin: (_, __) async => const [
                MediaSearchItem(
                  mediaId: 'mx',
                  title: 'ShowX',
                  cover: '',
                  remark: '',
                ),
              ],
              onGetDetail: (_, __) async => const MediaDetail(
                title: 'ShowX',
                desc: '',
                cover: '',
                lines: [
                  PlayLine(
                    name: 'line',
                    episodes: [EpisodeItem(epId: 'x', title: 'EpX')],
                  ),
                ],
              ),
              onResolveStream: (_) async => const PlayStreamSource(
                url: 'https://cdn.test/mx/x.mp4',
                format: 'mp4',
              ),
            );

        final hub1 = buildHub();
        await tester.runAsync(() => hub1.loadSavedRepositories());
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
        addTearDown(() async {
          session1.dispose();
          local1.dispose();
          hub1.dispose();
          await player1.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local1,
              syncSession: session1,
              deviceId: 'dev_r10_p1_1a',
              pluginHub: hub1,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Reject first recent-list write on 0ms openAndPlaySolo (no last_media written!).
        prefsStore.armRejectNext(_recentListKey);
        await tester.runAsync(() async {
          await local1.openAndPlaySolo(
            const SharedMediaDescriptor(
              pluginId: 'film',
              repoUrl: _repoR10,
              mediaId: 'mx',
              lineIndex: 0,
              epId: 'x',
              title: 'ShowX',
              episodeTitle: 'EpX',
              startPositionMs: 0,
            ),
          );
          await local1.stopPlayback();
        });
        await tester.pumpAndSettle();
        expect(prefsStore.rejectedCount, 1);

        // Reload SAME prefs instance (reverts cache to empty!), unmount, mount fresh HomeHubPage!
        await tester.runAsync(() async {
          final p = await SharedPreferences.getInstance();
          await p.reload();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final hub2 = buildHub();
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
        addTearDown(() async {
          session2.dispose();
          local2.dispose();
          hub2.dispose();
          await player2.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r10_p1_1b',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final firstCards =
            find.byKey(const ValueKey('home_history_item_x')).evaluate().length;
        final backend = await tester.runAsync(() => prefsStore.getAll());
        final backendX = _backendRecentPos(backend!, 'x');

        // Reload & remount a second time to verify persistence!
        await tester.runAsync(() async {
          final p = await SharedPreferences.getInstance();
          await p.reload();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r10_p1_1c',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final secondCards =
            find.byKey(const ValueKey('home_history_item_x')).evaluate().length;

        expect([firstCards, backendX, secondCards], [1, 0, 1]);
      },
    );
  });
}
