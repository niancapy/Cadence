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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoR11 = 'https://r11-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _R11PrefsStore extends InMemorySharedPreferencesStore {
  String? holdAfterWriteKey;
  Completer<void>? holdAfterWriteGate;

  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;

  String? rejectNextKey;
  int rejectedCount = 0;
  final Map<String, int> writeCounts = {};

  _R11PrefsStore(super.data) : super.withData();

  void armHoldAfterWrite(String key, Completer<void> gate) {
    holdAfterWriteKey = key;
    holdAfterWriteGate = gate;
  }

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
    writeCounts[key] = (writeCounts[key] ?? 0) + 1;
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
    final ok = await super.setValue(valueType, key, value);
    if (ok && holdAfterWriteKey == key) {
      final gate = holdAfterWriteGate;
      if (gate != null) {
        holdAfterWriteKey = null;
        holdAfterWriteGate = null;
        await gate.future;
      }
    }
    return ok;
  }
}

void _installPrefs(_R11PrefsStore store) {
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
      'repo_url': _repoR11,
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
        'repo_url': _repoR11,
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
  Completer<void>? holdNextResolve;
  String? holdResolveEpId;

  _ControllableRepo({required super.dio, required super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    final gate = holdNextResolve;
    if (gate != null &&
        (holdResolveEpId == null || descriptor.epId == holdResolveEpId)) {
      holdNextResolve = null;
      holdResolveEpId = null;
      await gate.future;
    }
    return super.resolve(descriptor, cancelToken: cancelToken);
  }
}

class _ResettingFakePlayer extends FakePlayer {
  bool failNextOpen = false;
  int openFailures = 0;

  _ResettingFakePlayer({super.position});

  @override
  Future<void> open(dynamic playable, {bool play = true}) async {
    if (failNextOpen) {
      failNextOpen = false;
      openFailures++;
      throw StateError('injected native open error');
    }
    await super.open(playable, play: play);
    await seek(Duration.zero);
    seekCalls = seekCalls > 0 ? seekCalls - 1 : 0;
  }
}

class _R11Rig {
  final _R11PrefsStore prefsStore;
  final _ControllableRepo repo;
  final PluginHubController hub;
  final _ResettingFakePlayer player;
  final LocalPlayerController local;
  final SyncSessionController session;

  _R11Rig._({
    required this.prefsStore,
    required this.repo,
    required this.hub,
    required this.player,
    required this.local,
    required this.session,
  });

  Future<void> dispose() async {
    final gate = repo.holdNextResolve;
    if (gate != null && !gate.isCompleted) gate.complete();
    session.dispose();
    local.dispose();
    hub.dispose();
    repo.dispose();
    await player.dispose();
  }
}

Future<_R11Rig> _createQuickJsRig(
  WidgetTester tester,
  Map<String, Object> initialPrefs,
) async {
  final prefsStore = _R11PrefsStore({
    'flutter.cadence_plugin_repos_v1': [_repoR11],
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
    : ({title:'ShowX',desc:'',cover:'',lines:[{name:'line',episodes:[
        {epId:'x',title:'EpX'},
        {epId:'y',title:'EpY'},
        {epId:'z',title:'EpZ'}
      ]}]});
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
    'repo': {'id': 'r11qjs', 'name': 'R11QJS'},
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
    await hub.subscribeRepository(_repoR11);
    await hub.installPlugin(hub.allPlugins.single);
    await hub.loadSavedRepositories();
  });

  final player = _ResettingFakePlayer(position: Duration.zero);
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
  return _R11Rig._(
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

int? _backendLastPos(Map<String, Object> backend) {
  final raw = backend[_lastMediaKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  return ((jsonDecode(raw) as Map<String, dynamic>)['start_position_ms']
          as num?)
      ?.toInt();
}

String? _backendActivitySig(Map<String, Object> backend, String activityKey) {
  final raw = backend[_recentActivityKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final map = jsonDecode(raw) as Map<String, dynamic>;
  final rec = map[activityKey] as Map<String, dynamic>?;
  return rec?['sig'] as String?;
}

PluginManifest _manifest({
  required String id,
  required String name,
  required bool nsfw,
}) =>
    PluginManifest(
      id: id,
      repoUrl: _repoR11,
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

PluginHubController _buildMultiPageHub({required bool filmAdult}) {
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

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r11_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
      'R11 P0-1: Final live position of outgoing episode x during slow y resolve is captured on handoff (forward & backward)',
      () {
    for (final mode in const [
      ('seek27s', 27000),
      ('timer28s', 28000),
      ('arrowRight30s', 30000),
      ('arrowLeft10s', 10000),
    ]) {
      testWidgets(
        'during held y resolve: $mode preserves x=${mode.$2}ms in backend & remounted playback',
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
                deviceId: 'dev_r11_p0_1_${mode.$1}',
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
          await tester.pump();

          // Hold y resolve while initiating in-page switch to y.
          final resolveGate = Completer<void>();
          rig.repo.holdResolveEpId = 'y';
          rig.repo.holdNextResolve = resolveGate;

          await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('episode_item_y')));
          await tester.pump(const Duration(milliseconds: 200));

          // While y is resolving, x is STILL playing and moves forward OR backward!
          switch (mode.$1) {
            case 'seek27s':
              await tester.runAsync(() async {
                await rig.local.seekByUser(const Duration(milliseconds: 27000));
                await rig.local.flushPendingHistoryPersist();
              });
              break;
            case 'timer28s':
              await tester.runAsync(() async {
                await rig.player.seek(const Duration(milliseconds: 28000));
              });
              await tester.pump(const Duration(seconds: 8));
              await tester.runAsync(
                () => rig.local.flushPendingHistoryPersist(),
              );
              break;
            case 'arrowRight30s':
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
              await tester.pump(const Duration(milliseconds: 200));
              await tester.runAsync(
                () => rig.local.flushPendingHistoryPersist(),
              );
              break;
            case 'arrowLeft10s':
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
              await tester.pump(const Duration(milliseconds: 200));
              await tester.runAsync(
                () => rig.local.flushPendingHistoryPersist(),
              );
              break;
          }
          expect(rig.player.state.position.inMilliseconds, mode.$2);

          // Release y resolve, seek y to 10s, exit!
          resolveGate.complete();
          await _pumpUntil(
            tester,
            () =>
                rig.local.currentMedia?.epId == 'y' &&
                rig.player.playCalls >= 2,
          );
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            await rig.local.seekByUser(const Duration(seconds: 10));
            await rig.local.flushPendingHistoryPersist();
          });
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();

          final backend = await tester.runAsync(() => rig.prefsStore.getAll());
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          final coldStore = _R11PrefsStore(Map<String, Object>.from(backend!));
          _installPrefs(coldStore);
          final player2 = _ResettingFakePlayer(position: Duration.zero);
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
                deviceId: 'dev_r11_p0_1_cold_${mode.$1}',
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
            [mode.$2, 10000, 'y', mode.$2],
          );
        },
      );
    }

    testWidgets(
      'native open(y) failure after clearing currentMedia still preserves x=27,000ms when subsequently switching to z',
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
              deviceId: 'dev_r11_p0_1_open_fail',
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
          await rig.local.seekByUser(const Duration(milliseconds: 27000));
          await rig.local.flushPendingHistoryPersist();
        });

        // Native open(y) fails!
        rig.player.failNextOpen = true;
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_y')));
        await _pumpUntil(tester, () => rig.player.openFailures >= 1);
        await tester.pumpAndSettle();
        expect(rig.local.currentMedia, isNull);

        // Now switch to z (succeeds!) via session.loadMedia while error overlay is up.
        await tester.runAsync(
          () => rig.session.loadMedia(
            const SharedMediaDescriptor(
              pluginId: 'film',
              repoUrl: _repoR11,
              mediaId: 'mx',
              lineIndex: 0,
              epId: 'z',
              title: 'ShowX',
              episodeTitle: 'EpZ',
              startPositionMs: 0,
            ),
            allowAutoResume: false,
          ),
        );
        await _pumpUntil(tester, () => rig.local.currentMedia?.epId == 'z');
        await tester.pumpAndSettle();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final backend = await tester.runAsync(() => rig.prefsStore.getAll());
        expect(_backendRecentPos(backend!, 'y'), isNull);
        expect(_backendRecentPos(backend, 'x'), 27000);
        expect(_backendLastEpId(backend), 'z');
      },
    );
  });

  group(
      'R11 P0-2: Non-reusable writeId prevents late receipt A from clearing C dirty flag',
      () {
    for (final viaVideoPrefsSave in const [false, true]) {
      testWidgets(
        'UI A(24s held receipt) -> B(25s ok) -> C(x adult rejected) -> release A -> ${viaVideoPrefsSave ? "VideoPreferencesStore.save false reload" : "direct reload"} retries once and keeps [isAdult=true, card=0, title=0]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final prefsStore = _R11PrefsStore({
            'flutter.cadence_plugin_repos_v1': [_repoR11],
            _lastMediaKey: jsonEncode(_mediaJson(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'SafeOtherFilm',
              epTitle: 'W1',
              startPositionMs: 24000,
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

          Future<void> mountPage({
            required bool filmAdult,
            required String id,
            bool settle = true,
          }) async {
            final hub = _buildMultiPageHub(filmAdult: filmAdult);
            await tester.runAsync(() => hub.loadSavedRepositories());
            final player = _ResettingFakePlayer(position: Duration.zero);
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
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: HomeHubPage(
                  localPlayer: local,
                  syncSession: session,
                  deviceId: id,
                  pluginHub: hub,
                  videoSurfaceBuilder: (_) => const SizedBox.expand(),
                ),
              ),
            );
            if (settle) {
              await tester.pumpAndSettle();
            } else {
              await tester.pump(const Duration(milliseconds: 200));
            }
          }

          // Page A: w=24s list write succeeds on backend, hold receipt!
          final gateA = Completer<void>();
          addTearDown(() {
            if (!gateA.isCompleted) gateA.complete();
          });
          prefsStore.armHoldAfterWrite(_recentListKey, gateA);
          await mountPage(filmAdult: false, id: 'dev_r11_p0_2_A', settle: false);

          // Unmount A while A's receipt is still held!
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // Page B: update last_media to w=25s, mount B and let it succeed completely!
          await tester.runAsync(() async {
            final p = await SharedPreferences.getInstance();
            await p.setString(
              'cadence_solo_last_media',
              jsonEncode(_mediaJson(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOtherFilm',
                epTitle: 'W1',
                startPositionMs: 25000,
                isAdult: false,
              )),
            );
          });
          await mountPage(filmAdult: false, id: 'dev_r11_p0_2_B');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // Page C: x is now adult, reject C's adult list write -> dirty!
          prefsStore.armRejectNext(_recentListKey);
          await mountPage(filmAdult: true, id: 'dev_r11_p0_2_C');
          expect(prefsStore.rejectedCount, 1);
          expect(find.byKey(const ValueKey('home_history_item_x')), findsNothing);

          // Now release late receipt A! MUST NOT clear C's dirty flag!
          gateA.complete();
          await tester.pumpAndSettle();

          // Trigger reload directly or via VideoPreferencesStore.save false.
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

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // Remount with safe catalog -> MUST retry exactly once and write x.is_adult=true!
          final writesBeforeRetry = prefsStore.writeCounts[_recentListKey] ?? 0;
          await mountPage(filmAdult: false, id: 'dev_r11_p0_2_retry');
          final retryWrites =
              (prefsStore.writeCounts[_recentListKey] ?? 0) - writesBeforeRetry;
          expect(retryWrites, 1);

          // Cold read with brand-new SharedPreferences instance!
          final backend = await tester.runAsync(() => prefsStore.getAll());
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          _installPrefs(_R11PrefsStore(Map<String, Object>.from(backend!)));
          await mountPage(filmAdult: false, id: 'dev_r11_p0_2_cold');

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
      'direct store A(10s held receipt)->B(20s ok)->C(30s rejected)->release A->reload->refresh preserves 30s/true & 0|x|30000 across persistEntries, activity.record & recordWatch',
      () async {
        SharedMediaDescriptor desc(int ms) => SharedMediaDescriptor(
              pluginId: 'film',
              repoUrl: _repoR11,
              mediaId: 'mx',
              lineIndex: 0,
              epId: 'x',
              title: 'ReviewFilm',
              episodeTitle: 'EpX',
              startPositionMs: ms,
            );
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const actStore = RecentActivityStore();
        final actKey = RecentActivityStore.videoKey(desc(0));

        // 1. SoloHistoryController.persistEntries
        {
          final store = _R11PrefsStore({});
          _installPrefs(store);
          final gateA = Completer<void>();
          store.armHoldAfterWrite(_recentListKey, gateA);
          final futA = ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(10000), isAdult: false),
          ]);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(20000), isAdult: false),
          ]);
          store.armRejectNext(_recentListKey);
          await ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(30000), isAdult: true),
          ]);
          gateA.complete();
          await futA;
          await (await SharedPreferences.getInstance()).reload();
          await ctrl.loadEntries();
          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendRecentIsAdult(backend, 'x'), isTrue);
        }

        // 2. RecentActivityStore.record
        {
          final store = _R11PrefsStore({});
          _installPrefs(store);
          final gateA = Completer<void>();
          store.armHoldAfterWrite(_recentActivityKey, gateA);
          final futA = actStore.record(actKey, '0|x|10000');
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await actStore.record(actKey, '0|x|20000');
          store.armRejectNext(_recentActivityKey);
          await actStore.record(actKey, '0|x|30000');
          gateA.complete();
          await futA;
          await (await SharedPreferences.getInstance()).reload();
          await actStore.flushPendingPersist();
          final backend = await store.getAll();
          expect(_backendActivitySig(backend, actKey), '0|x|30000');
        }

        // 3. Public recordWatch holding list OR activity receipt
        for (final holdKey in const [_recentListKey, _recentActivityKey]) {
          final store = _R11PrefsStore({});
          _installPrefs(store);
          final gateA = Completer<void>();
          store.armHoldAfterWrite(holdKey, gateA);
          final futA = ctrl.recordWatch(desc(10000), isAdult: false);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await ctrl.recordWatch(desc(20000), isAdult: false);
          store.armRejectNext(_recentListKey);
          await ctrl.recordWatch(desc(30000), isAdult: true);
          gateA.complete();
          await futA;
          await (await SharedPreferences.getInstance()).reload();
          await ctrl.loadEntries();
          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendRecentIsAdult(backend, 'x'), isTrue);
          expect(_backendActivitySig(backend, actKey), '0|x|30000');
        }
      },
    );
  });

  group(
      'R11 P0-3: Zero-rejection cross-HomeHubPage stale reads & out-of-order writes never clobber newer adult/progress state',
      () {
    for (final holdBeforeListWrite in const [false, true]) {
      testWidgets(
        'UI 0-rejection A(${holdBeforeListWrite ? "held before list write" : "held after activity syncSingle"}) -> B(25s) -> C(x adult) -> release A keeps [isAdult=true, card=0, title=0]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final prefsStore = _R11PrefsStore({
            'flutter.cadence_plugin_repos_v1': [_repoR11],
            _lastMediaKey: jsonEncode(_mediaJson(
              pluginId: 'other',
              mediaId: 'mw',
              epId: 'w',
              title: 'SafeOtherFilm',
              epTitle: 'W1',
              startPositionMs: 24000,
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

          Future<void> mountPage({
            required bool filmAdult,
            required String id,
            bool settle = true,
          }) async {
            final hub = _buildMultiPageHub(filmAdult: filmAdult);
            await tester.runAsync(() => hub.loadSavedRepositories());
            final player = _ResettingFakePlayer(position: Duration.zero);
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
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: HomeHubPage(
                  localPlayer: local,
                  syncSession: session,
                  deviceId: id,
                  pluginHub: hub,
                  videoSurfaceBuilder: (_) => const SizedBox.expand(),
                ),
              ),
            );
            if (settle) {
              await tester.pumpAndSettle();
            } else {
              await tester.pump(const Duration(milliseconds: 200));
            }
          }

          final gateA = Completer<void>();
          addTearDown(() {
            if (!gateA.isCompleted) gateA.complete();
          });
          if (holdBeforeListWrite) {
            prefsStore.armHoldBeforeWrite(_recentListKey, gateA);
          } else {
            prefsStore.armHoldAfterWrite(_recentActivityKey, gateA);
          }

          await mountPage(filmAdult: false, id: 'dev_r11_p0_3_A', settle: false);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // Page B updates w to 25s (succeeds, 0 rejections).
          await tester.runAsync(() async {
            final p = await SharedPreferences.getInstance();
            await p.setString(
              'cadence_solo_last_media',
              jsonEncode(_mediaJson(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOtherFilm',
                epTitle: 'W1',
                startPositionMs: 25000,
                isAdult: false,
              )),
            );
          });
          await mountPage(filmAdult: false, id: 'dev_r11_p0_3_B');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // Page C confirms x is adult (succeeds, 0 rejections).
          await mountPage(filmAdult: true, id: 'dev_r11_p0_3_C');
          expect(prefsStore.rejectedCount, 0);
          final midBackend = await tester.runAsync(() => prefsStore.getAll());
          expect(_backendRecentIsAdult(midBackend!, 'x'), isTrue);

          // Now release A! Must NOT overwrite C's adult rating!
          gateA.complete();
          await tester.pumpAndSettle();

          final backend = await tester.runAsync(() => prefsStore.getAll());
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          _installPrefs(_R11PrefsStore(Map<String, Object>.from(backend!)));
          await mountPage(filmAdult: false, id: 'dev_r11_p0_3_cold');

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
      'direct store out-of-order backend commit (A=10s lands after B=20s & C=30s succeed) self-heals backend to 30,000ms & 0|x|30000',
      () async {
        SharedMediaDescriptor desc(int ms) => SharedMediaDescriptor(
              pluginId: 'film',
              repoUrl: _repoR11,
              mediaId: 'mx',
              lineIndex: 0,
              epId: 'x',
              title: 'ReviewFilm',
              episodeTitle: 'EpX',
              startPositionMs: ms,
            );
        const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
        const actStore = RecentActivityStore();
        final actKey = RecentActivityStore.videoKey(desc(0));

        // 1. Recent list out-of-order commit
        {
          final store = _R11PrefsStore({});
          _installPrefs(store);
          final gateA = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateA);
          final futA = ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(10000), isAdult: false),
          ]);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(20000), isAdult: false),
          ]);
          await ctrl.persistEntries([
            SoloHistoryEntry(descriptor: desc(30000), isAdult: true),
          ]);
          gateA.complete();
          await futA;
          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendRecentIsAdult(backend, 'x'), isTrue);
        }

        // 2. Activity map out-of-order commit
        {
          final store = _R11PrefsStore({});
          _installPrefs(store);
          final gateA = Completer<void>();
          store.armHoldBeforeWrite(_recentActivityKey, gateA);
          final futA = actStore.record(actKey, '0|x|10000');
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await actStore.record(actKey, '0|x|20000');
          await actStore.record(actKey, '0|x|30000');
          gateA.complete();
          await futA;
          final backend = await store.getAll();
          expect(_backendActivitySig(backend, actKey), '0|x|30000');
        }
      },
    );
  });

  group(
      'R11 P1-1: Explicit in-page re-selection of current episode x starts at 0ms even when rememberSoloProgress is enabled',
      () {
    testWidgets(
      're-selecting episode_item_x from WatchPage episode drawer resets position, last_media, recent list & remount playback to 0ms while Home history card still resumes',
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
              deviceId: 'dev_r11_p1_1',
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
        expect(rig.player.state.position.inMilliseconds, 20000);

        // Explicitly re-select current episode x from WatchPage episode drawer!
        final opensBefore = rig.player.openCalls;
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_x')));
        await _pumpUntil(tester, () => rig.player.openCalls > opensBefore);
        await tester.pumpAndSettle();

        expect(rig.player.openCalls, opensBefore + 1);
        expect(rig.local.currentMedia?.epId, 'x');
        expect(rig.local.currentMedia?.startPositionMs, 0);
        expect(rig.player.state.position.inMilliseconds, 0);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final backend0 = await tester.runAsync(() => rig.prefsStore.getAll());
        expect(_backendLastPos(backend0!), 0);
        expect(_backendRecentPos(backend0, 'x'), 0);

        // Cold remount & tap home_history_item_x -> plays from 0ms!
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        _installPrefs(_R11PrefsStore(Map<String, Object>.from(backend0)));
        final player2 = _ResettingFakePlayer(position: Duration.zero);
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
              deviceId: 'dev_r11_p1_1_remount',
              pluginHub: rig.hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await _pumpUntil(tester, () => player2.playCalls >= 1);
        await tester.pumpAndSettle();
        expect(player2.state.position.inMilliseconds, 0);

        // Control: seek to 15s, exit, tap home_history_item_x -> STILL resumes at 15,000ms!
        await tester.runAsync(() async {
          await local2.seekByUser(const Duration(seconds: 15));
          await local2.flushPendingHistoryPersist();
        });
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await _pumpUntil(tester, () => player2.playCalls >= 2);
        await tester.pumpAndSettle();
        expect(player2.state.position.inMilliseconds, 15000);
      },
    );
  });
}
