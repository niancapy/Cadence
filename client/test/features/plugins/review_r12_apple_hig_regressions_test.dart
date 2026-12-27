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

const _repoR12 = 'https://r12-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';
const _videoPrefsKey = 'flutter.cadence_video_preferences_v1';

class _R12PrefsStore extends InMemorySharedPreferencesStore {
  String? holdBeforeWriteKey;
  Completer<void>? holdBeforeWriteGate;
  Completer<void>? holdBeforeWriteHit;

  String? holdAfterWriteKey;
  Completer<void>? holdAfterWriteGate;
  Completer<void>? holdAfterWriteHit;
  bool Function(Object value)? holdAfterWriteMatch;

  String? rejectNextKey;
  final Map<String, int> writeCounts = {};

  _R12PrefsStore(super.data) : super.withData();

  void armHoldBeforeWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
  }) {
    holdBeforeWriteKey = key;
    holdBeforeWriteGate = gate;
    holdBeforeWriteHit = hit;
  }

  void armHoldAfterWrite(
    String key,
    Completer<void> gate, {
    Completer<void>? hit,
    bool Function(Object value)? matchValue,
  }) {
    holdAfterWriteKey = key;
    holdAfterWriteGate = gate;
    holdAfterWriteHit = hit;
    holdAfterWriteMatch = matchValue;
  }

  void armRejectNext(String key) {
    rejectNextKey = key;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writeCounts[key] = (writeCounts[key] ?? 0) + 1;
    if (holdBeforeWriteKey == key) {
      final gate = holdBeforeWriteGate;
      final hit = holdBeforeWriteHit;
      holdBeforeWriteKey = null;
      holdBeforeWriteGate = null;
      holdBeforeWriteHit = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }
    if (rejectNextKey == key) {
      rejectNextKey = null;
      return false;
    }
    final ok = await super.setValue(valueType, key, value);
    if (ok &&
        holdAfterWriteKey == key &&
        (holdAfterWriteMatch == null || holdAfterWriteMatch!(value))) {
      final gate = holdAfterWriteGate;
      final hit = holdAfterWriteHit;
      holdAfterWriteKey = null;
      holdAfterWriteGate = null;
      holdAfterWriteHit = null;
      holdAfterWriteMatch = null;
      if (hit != null && !hit.isCompleted) hit.complete();
      if (gate != null) await gate.future;
    }
    return ok;
  }
}

void _installPrefs(_R12PrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

SharedMediaDescriptor _desc({
  String pluginId = 'film',
  String mediaId = 'mx',
  String epId = 'x',
  String title = 'ReviewFilm',
  String epTitle = 'EpX',
  int startPositionMs = 0,
}) =>
    SharedMediaDescriptor(
      pluginId: pluginId,
      repoUrl: _repoR12,
      mediaId: mediaId,
      lineIndex: 0,
      epId: epId,
      title: title,
      episodeTitle: epTitle,
      startPositionMs: startPositionMs,
    );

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
      'repo_url': _repoR12,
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
        'repo_url': _repoR12,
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

class _ControllableQuickJsRepo extends PluginRepositoryService {
  bool failNextResolve = false;
  int resolveFailures = 0;

  _ControllableQuickJsRepo({required super.dio, required super.storage});

  @override
  Future<PlayStreamSource> resolve(
    SharedMediaDescriptor descriptor, {
    CancelToken? cancelToken,
  }) async {
    if (failNextResolve) {
      failNextResolve = false;
      resolveFailures++;
      throw StateError('injected resolve error');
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

class _QuickJsFixtureRig {
  final _R12PrefsStore prefsStore;
  final _ControllableQuickJsRepo repo;
  final PluginHubController hub;
  final _ResettingFakePlayer player;
  final LocalPlayerController local;
  final SyncSessionController session;

  _QuickJsFixtureRig._({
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

Future<_QuickJsFixtureRig> _createQuickJsRig(
  WidgetTester tester,
  Map<String, Object> initialPrefs,
) async {
  final prefsStore = _R12PrefsStore({
    'flutter.cadence_plugin_repos_v1': [_repoR12],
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
      {mediaId:'mx',title:'ReviewFilm',cover:'',remark:''}
    ].filter(i=>!s || i.title.indexOf(s)>=0),
    hasNextPage:false
  };
};
globalThis.getDetail = async(arg)=>{
  return {
    title:'ReviewFilm',
    desc:'',
    cover:'',
    lines:[{name:'line',episodes:[
      {epId:'x',title:'EpX'},
      {epId:'y',title:'EpY'}
    ]}]
  };
};
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
  final manifest = {
    'schemaVersion': 2,
    'id': 'film',
    'name': 'ReviewFilmSource',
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
    'repo': {'id': 'r12qjs', 'name': 'R12QJS'},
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

  final repo = _ControllableQuickJsRepo(dio: dio, storage: storage);
  final hub = createPluginHub(repo);
  await tester.runAsync(() async {
    await hub.subscribeRepository(_repoR12);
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
  return _QuickJsFixtureRig._(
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
  int maxSteps = 80,
}) async {
  for (var i = 0; i < maxSteps && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

List<Map<String, dynamic>> _backendRecentList(Map<String, Object> backend) {
  final raw = backend[_recentListKey] as String?;
  if (raw == null || raw.isEmpty) return const [];
  return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
}

Map<String, dynamic>? _backendRecentEntry(
  Map<String, Object> backend,
  String epId,
) {
  for (final item in _backendRecentList(backend)) {
    final media = item['media'] as Map<String, dynamic>?;
    if (media?['ep_id'] == epId) return item;
  }
  return null;
}

int? _backendRecentPos(Map<String, Object> backend, String epId) {
  final entry = _backendRecentEntry(backend, epId);
  return ((entry?['media'] as Map<String, dynamic>?)?['start_position_ms']
          as num?)
      ?.toInt();
}

bool? _backendRecentAdult(Map<String, Object> backend, String epId) {
  final entry = _backendRecentEntry(backend, epId);
  return entry?['is_adult'] as bool?;
}

int? _backendLastPos(Map<String, Object> backend) {
  final raw = backend[_lastMediaKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  return (decoded['start_position_ms'] as num?)?.toInt();
}

String? _backendActivitySig(
  Map<String, Object> backend,
  SharedMediaDescriptor d,
) {
  final raw = backend[_recentActivityKey] as String?;
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  final rec = decoded[RecentActivityStore.videoKey(d)] as Map<String, dynamic>?;
  return rec?['sig'] as String?;
}

PluginManifest _manifest({
  required String id,
  required String name,
  required bool nsfw,
}) =>
    PluginManifest(
      id: id,
      repoUrl: _repoR12,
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

PluginHubController _makeHub({required bool filmAdult}) {
  final plugins = [
    _manifest(id: 'other', name: '安全影院', nsfw: false),
    _manifest(id: 'film', name: 'ReviewFilmSource', nsfw: filmAdult),
  ];
  return PluginHubController(
    onListCatalogPlugins: () async => plugins,
    onListInstalledPlugins: () async => plugins,
    onSearchPlugin: (manifest, query) async {
      if (manifest.id != 'film') return const [];
      return const [
        MediaSearchItem(
          mediaId: 'mx',
          title: 'ReviewFilm',
          cover: '',
          remark: '',
        ),
      ];
    },
    onGetDetail: (_, __) async => const MediaDetail(
      title: 'ReviewFilm',
      desc: '',
      cover: '',
      lines: [
        PlayLine(
          name: 'line',
          episodes: [
            EpisodeItem(epId: 'x', title: 'EpX'),
            EpisodeItem(epId: 'y', title: 'EpY'),
          ],
        ),
      ],
    ),
    onResolveStream: (d) async => PlayStreamSource(
      url: 'https://cdn.test/${d.mediaId}/${d.epId}.mp4',
      format: 'mp4',
    ),
  );
}

Future<void> _openReviewFilmDetail(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('home_search_input')),
    'ReviewFilm',
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await _pumpUntil(
    tester,
    () => find.text('ReviewFilmSource').evaluate().isNotEmpty,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('ReviewFilm').last);
  await _pumpUntil(
    tester,
    () => find.byKey(const ValueKey('video_episode_row_x')).evaluate().isNotEmpty,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r12_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
      'R12 P0-1: Overlapping older write landing before newer receipt triggers convergence rewrite (0 rejections)',
      () {
    for (final mode in const ['directCold', 'reloadCold', 'videoPrefsFalseCold']) {
      testWidgets(
        'UI A(24s held before write) -> B(25s ok) -> C(x adult committed, receipt held) -> release A then C -> $mode remount yields [true, 0, 0]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final seed = <String, Object>{
            _lastMediaKey: jsonEncode(
              _mediaJson(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOther',
                epTitle: 'EpW',
                startPositionMs: 24000,
                isAdult: false,
              ),
            ),
            _recentListKey: jsonEncode([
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
              _recentEntryJson(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOther',
                epTitle: 'EpW',
                startPositionMs: 23000,
                updatedAtMs: 900,
                isAdult: false,
              ),
            ]),
          };
          final store = _R12PrefsStore(seed);
          _installPrefs(store);

          final player = FakePlayer();
          final local = LocalPlayerController(
            player: player,
            resolveStream: (_) async => const PlayStreamSource(
              url: 'https://r12.test/a.mp4',
              format: 'mp4',
            ),
          );
          final session = SyncSessionController(localPlayer: local);
          addTearDown(() async {
            session.dispose();
            local.dispose();
            await player.dispose();
          });

          // 1. Mount HomeHubPage A (normal), hold BEFORE list write, unmount A.
          final hubA = _makeHub(filmAdult: false);
          addTearDown(hubA.dispose);
          await tester.runAsync(() => hubA.loadSavedRepositories());
          final gateA = Completer<void>();
          final hitA = Completer<void>();
          store.armHoldBeforeWrite(_recentListKey, gateA, hit: hitA);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                key: const ValueKey('home_a'),
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_a',
                pluginHub: hubA,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await _pumpUntil(tester, () => hitA.isCompleted);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // 2. Update last_media -> w=25000, mount HomeHubPage B (normal), complete & unmount B.
          await tester.runAsync(() async {
            await LocalHistoryStore.saveWithAdult(
              _desc(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'SafeOther',
                epTitle: 'EpW',
                startPositionMs: 25000,
              ),
              isAdult: false,
            );
          });
          final hubB = _makeHub(filmAdult: false);
          addTearDown(hubB.dispose);
          await tester.runAsync(() => hubB.loadSavedRepositories());
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                key: const ValueKey('home_b'),
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_b',
                pluginHub: hubB,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          // 3. Mount HomeHubPage C (adult catalog + installed): allow C's list write to
          // commit x.is_adult=true to backend, but hold C's success receipt!
          final hubC = _makeHub(filmAdult: true);
          addTearDown(hubC.dispose);
          await tester.runAsync(() => hubC.loadSavedRepositories());
          final gateC = Completer<void>();
          final hitC = Completer<void>();
          store.armHoldAfterWrite(
            _recentListKey,
            gateC,
            hit: hitC,
            matchValue: (v) => v is String && v.contains('"is_adult":true'),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                key: const ValueKey('home_c'),
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_c',
                pluginHub: hubC,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await _pumpUntil(tester, () => hitC.isCompleted);
          await tester.pump();

          final midBackend = await tester.runAsync(() => store.getAll());
          expect(_backendRecentAdult(midBackend!, 'x'), isTrue);
          expect(find.byKey(const ValueKey('home_history_item_x')), findsNothing);

          // 4. Release A (write + receipt) BEFORE releasing C's receipt! (0 rejections)
          gateA.complete();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          gateC.complete();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pumpAndSettle();

          // Unmount C.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();

          if (mode == 'reloadCold') {
            await tester.runAsync(() async {
              final p = await SharedPreferences.getInstance();
              await p.reload();
            });
          } else if (mode == 'videoPrefsFalseCold') {
            store.armRejectNext(_videoPrefsKey);
            await tester.runAsync(() async {
              var threw = false;
              try {
                await const VideoPreferencesStore()
                    .save(const VideoPreferences());
              } on StateError {
                threw = true;
              }
              expect(threw, isTrue);
            });
          }

          // 5. Cold-remount from real backend snapshot with a fresh SharedPreferences instance
          // and normal catalog (no same-instance refresh!).
          final snapshot = await tester.runAsync(() => store.getAll());
          final coldStore = _R12PrefsStore(Map<String, Object>.from(snapshot!));
          _installPrefs(coldStore);

          final hubCold = _makeHub(filmAdult: false);
          addTearDown(hubCold.dispose);
          await tester.runAsync(() => hubCold.loadSavedRepositories());
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                key: const ValueKey('home_cold'),
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_cold',
                pluginHub: hubCold,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final finalBackend = await tester.runAsync(() => coldStore.getAll());
          expect(
            [
              _backendRecentAdult(finalBackend!, 'x'),
              find
                  .byKey(const ValueKey('home_history_item_x'))
                  .evaluate()
                  .length,
              find.text('ReviewFilm').evaluate().length,
            ],
            [true, 0, 0],
          );
        },
      );
    }

    test(
      'direct persistEntries, RecentActivityStore.record, and public recordWatch (both keys) converge on overlapping receipt without same-instance refresh',
      () async {
        // 1. SoloHistoryController.persistEntries
        {
          final store = _R12PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          final gateA = Completer<void>();
          final hitA = Completer<void>();
          final gateC = Completer<void>();
          final hitC = Completer<void>();

          store.armHoldBeforeWrite(_recentListKey, gateA, hit: hitA);
          final futA = ctrl.persistEntries([
            SoloHistoryEntry(
              descriptor: _desc(startPositionMs: 10000),
              updatedAtMs: 100,
              isAdult: false,
            ),
          ]);
          await hitA.future;

          await ctrl.persistEntries([
            SoloHistoryEntry(
              descriptor: _desc(startPositionMs: 20000),
              updatedAtMs: 200,
              isAdult: false,
            ),
          ]);

          store.armHoldAfterWrite(_recentListKey, gateC, hit: hitC);
          final futC = ctrl.persistEntries([
            SoloHistoryEntry(
              descriptor: _desc(startPositionMs: 30000),
              updatedAtMs: 300,
              isAdult: true,
            ),
          ]);
          await hitC.future;

          gateA.complete();
          await futA;
          gateC.complete();
          await futC;

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendRecentAdult(backend, 'x'), isTrue);

          final coldStore = _R12PrefsStore(Map<String, Object>.from(backend));
          _installPrefs(coldStore);
          final loaded = await ctrl.loadEntries();
          expect(loaded.first.descriptor.startPositionMs, 30000);
          expect(loaded.first.isAdult, isTrue);
        }

        // 2. RecentActivityStore.record
        {
          final store = _R12PrefsStore({});
          _installPrefs(store);
          const act = RecentActivityStore();
          final key = RecentActivityStore.videoKey(_desc());
          final gateA = Completer<void>();
          final hitA = Completer<void>();
          final gateC = Completer<void>();
          final hitC = Completer<void>();

          store.armHoldBeforeWrite(_recentActivityKey, gateA, hit: hitA);
          final futA = act.record(
            key,
            RecentActivityStore.videoSignature(_desc(startPositionMs: 10000)),
          );
          await hitA.future;

          await act.record(
            key,
            RecentActivityStore.videoSignature(_desc(startPositionMs: 20000)),
          );

          store.armHoldAfterWrite(_recentActivityKey, gateC, hit: hitC);
          final futC = act.record(
            key,
            RecentActivityStore.videoSignature(_desc(startPositionMs: 30000)),
          );
          await hitC.future;

          gateA.complete();
          await futA;
          gateC.complete();
          await futC;

          final backend = await store.getAll();
          expect(_backendActivitySig(backend, _desc()), '0|x|30000');
        }

        // 3 & 4. Public SoloHistoryController.recordWatch holding list key OR activity key
        for (final targetKey in const [_recentListKey, _recentActivityKey]) {
          final store = _R12PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          final gateA = Completer<void>();
          final hitA = Completer<void>();
          final gateC = Completer<void>();
          final hitC = Completer<void>();

          store.armHoldBeforeWrite(targetKey, gateA, hit: hitA);
          final futA = ctrl.recordWatch(
            _desc(startPositionMs: 10000),
            isAdult: false,
          );
          await hitA.future;

          await ctrl.recordWatch(
            _desc(startPositionMs: 20000),
            isAdult: false,
          );

          store.armHoldAfterWrite(targetKey, gateC, hit: hitC);
          final futC = ctrl.recordWatch(
            _desc(startPositionMs: 30000),
            isAdult: true,
          );
          await hitC.future;

          gateA.complete();
          await futA;
          gateC.complete();
          await futC;

          final backend = await store.getAll();
          expect(
            [
              _backendRecentPos(backend, 'x'),
              _backendRecentAdult(backend, 'x'),
              _backendActivitySig(backend, _desc()),
            ],
            [30000, true, '0|x|30000'],
            reason: 'targetKey=$targetKey',
          );
        }
      },
    );
  });

  group(
      'R12 P0-2: recordWatch freezes monotonic call order before awaiting previousMedia activity',
      () {
    test(
      'in-session: held w activity receipt in A(x@10000, prev:w@5000) cannot roll back B(x@20000)->C(x@30000) or reorder behind C(z@30000)',
      () async {
        // Case A: B=x@20000, C=x@30000
        {
          final store = _R12PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          final gateW = Completer<void>();
          final hitW = Completer<void>();

          store.armHoldAfterWrite(_recentActivityKey, gateW, hit: hitW);
          final futA = ctrl.recordWatch(
            _desc(epId: 'x', startPositionMs: 10000),
            previousMedia: _desc(epId: 'w', startPositionMs: 5000),
            isAdult: false,
          );
          await hitW.future;

          await ctrl.recordWatch(
            _desc(epId: 'x', startPositionMs: 20000),
            isAdult: true,
          );
          await ctrl.recordWatch(
            _desc(epId: 'x', startPositionMs: 30000),
            isAdult: true,
          );

          gateW.complete();
          await futA;

          final backend = await store.getAll();
          expect(_backendRecentPos(backend, 'x'), 30000);
          expect(_backendRecentAdult(backend, 'x'), isTrue);
          expect(_backendActivitySig(backend, _desc(epId: 'x')), '0|x|30000');
        }

        // Case B: B=x@20000, C=same-show z@30000
        {
          final store = _R12PrefsStore({});
          _installPrefs(store);
          const ctrl = SoloHistoryController(historyStore: LocalHistoryStore());
          final gateW = Completer<void>();
          final hitW = Completer<void>();

          store.armHoldAfterWrite(_recentActivityKey, gateW, hit: hitW);
          final futA = ctrl.recordWatch(
            _desc(epId: 'x', startPositionMs: 10000),
            previousMedia: _desc(epId: 'w', startPositionMs: 5000),
            isAdult: false,
          );
          await hitW.future;

          await ctrl.recordWatch(
            _desc(epId: 'x', startPositionMs: 20000),
            isAdult: true,
          );
          await ctrl.recordWatch(
            _desc(epId: 'z', epTitle: 'EpZ', startPositionMs: 30000),
            isAdult: true,
          );

          gateW.complete();
          await futA;

          final backend = await store.getAll();
          final list = _backendRecentList(backend);
          expect((list.first['media'] as Map)['ep_id'], 'z');
          expect(_backendRecentPos(backend, 'x'), 20000);
          expect(_backendRecentPos(backend, 'z'), 30000);
          expect(_backendRecentAdult(backend, 'x'), isTrue);
          expect(_backendRecentAdult(backend, 'z'), isTrue);
        }
      },
    );

    for (final sameShowPrev in const [true, false]) {
      for (final targetXPos in const [30000, 3000]) {
        test(
          'cold read: prev=${sameShowPrev ? "sameShow" : "crossShow"} targetX=$targetXPos then otherShow z@7000 keeps x=$targetXPos & z=7000 after releasing held A',
          () async {
            final store = _R12PrefsStore({});
            _installPrefs(store);
            const ctrl =
                SoloHistoryController(historyStore: LocalHistoryStore());
            final prevW = sameShowPrev
                ? _desc(epId: 'w', epTitle: 'EpW', startPositionMs: 5000)
                : _desc(
                    pluginId: 'other',
                    mediaId: 'mw',
                    epId: 'w',
                    title: 'PrevOther',
                    epTitle: 'EpW',
                    startPositionMs: 5000,
                  );
            final zDesc = _desc(
              pluginId: 'other2',
              mediaId: 'mz',
              epId: 'z',
              title: 'ZShow',
              epTitle: 'EpZ',
              startPositionMs: 7000,
            );

            final gateW = Completer<void>();
            final hitW = Completer<void>();
            store.armHoldAfterWrite(_recentActivityKey, gateW, hit: hitW);
            final futA = ctrl.recordWatch(
              _desc(epId: 'x', startPositionMs: 10000),
              previousMedia: prevW,
            );
            await hitW.future;

            // Advance x to 20000 then to targetXPos (30000 forward OR 3000 user backward seek).
            await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: 20000));
            await ctrl.recordWatch(_desc(epId: 'x', startPositionMs: targetXPos));
            await ctrl.recordWatch(zDesc);
            await LocalHistoryStore.saveWithAdult(zDesc, isAdult: false);

            // Confirm x already reached target before releasing A.
            final preBackend = await store.getAll();
            expect(_backendRecentPos(preBackend, 'x'), targetXPos);

            gateW.complete();
            await futA;

            // Cold rebuild prefs + loadEntries.
            final snapshot = await store.getAll();
            final coldStore = _R12PrefsStore(Map<String, Object>.from(snapshot));
            _installPrefs(coldStore);
            final loaded = await ctrl.loadEntries();

            final zEntry =
                loaded.firstWhere((e) => e.descriptor.epId == 'z');
            final xEntry =
                loaded.firstWhere((e) => e.descriptor.epId == 'x');
            final finalBackend = await coldStore.getAll();
            expect(zEntry.descriptor.startPositionMs, 7000);
            expect(xEntry.descriptor.startPositionMs, targetXPos);
            expect(
              _backendActivitySig(finalBackend, _desc(epId: 'x')),
              '0|x|$targetXPos',
            );
          },
        );
      }
    }
  });

  group(
      'R12 P0-3: Concurrent Future.wait recordWatch across independent controllers preserves all distinct episodes',
      () {
    for (final count in const [2, 3, 12]) {
      test(
        'Future.wait of $count distinct episodes retains ${count > 10 ? 10 : count} entries newest-first after cold prefs rebuild',
        () async {
          final store = _R12PrefsStore({});
          _installPrefs(store);

          await Future.wait([
            for (var i = 0; i < count; i++)
              const SoloHistoryController(historyStore: LocalHistoryStore())
                  .recordWatch(
                _desc(
                  epId: 'e$i',
                  epTitle: 'Ep$i',
                  startPositionMs: (i + 1) * 1000,
                ),
              ),
          ]);

          final snapshot = await store.getAll();
          final coldStore = _R12PrefsStore(Map<String, Object>.from(snapshot));
          _installPrefs(coldStore);
          const coldCtrl =
              SoloHistoryController(historyStore: LocalHistoryStore());
          final loaded = await coldCtrl.loadEntries();

          final expectedLen = count > 10 ? 10 : count;
          expect(loaded.length, expectedLen);
          final expectedEpIds = [
            for (var i = count - 1; i >= count - expectedLen; i--) 'e$i',
          ];
          expect(
            loaded.map((e) => e.descriptor.epId).toList(),
            expectedEpIds,
          );
          expect(loaded.first.descriptor.startPositionMs, count * 1000);
        },
      );
    }

    test(
      'concurrent same-episode recordWatch deduplicates and preserves monotonic isAdult=true',
      () async {
        final store = _R12PrefsStore({});
        _installPrefs(store);

        await Future.wait([
          const SoloHistoryController(historyStore: LocalHistoryStore())
              .recordWatch(_desc(epId: 'x', startPositionMs: 1000),
                  isAdult: true),
          const SoloHistoryController(historyStore: LocalHistoryStore())
              .recordWatch(_desc(epId: 'x', startPositionMs: 2000),
                  isAdult: false),
          const SoloHistoryController(historyStore: LocalHistoryStore())
              .recordWatch(_desc(epId: 'x', startPositionMs: 3000),
                  isAdult: false),
        ]);

        final snapshot = await store.getAll();
        final coldStore = _R12PrefsStore(Map<String, Object>.from(snapshot));
        _installPrefs(coldStore);
        final loaded =
            await const SoloHistoryController(historyStore: LocalHistoryStore())
                .loadEntries();
        expect(loaded.length, 1);
        expect(loaded.first.descriptor.startPositionMs, 3000);
        expect(loaded.first.isAdult, isTrue);
      },
    );
  });

  group(
      'R12 P1-1: Retrying a failed explicit 0ms episode re-selection keeps allowAutoResume=false while history card retry still resumes',
      () {
    for (final failType in const ['resolveError', 'openError']) {
      testWidgets(
        're-selecting episode_item_x with $failType then tapping Retry plays & persists [0, 0, 0]',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final rig = await _createQuickJsRig(tester, {
            _lastMediaKey: jsonEncode(
              _mediaJson(
                pluginId: 'film',
                mediaId: 'mx',
                epId: 'x',
                title: 'ReviewFilm',
                epTitle: 'EpX',
                startPositionMs: 20000,
              ),
            ),
            _recentListKey: jsonEncode([
              _recentEntryJson(
                pluginId: 'film',
                mediaId: 'mx',
                epId: 'x',
                title: 'ReviewFilm',
                epTitle: 'EpX',
                startPositionMs: 20000,
                updatedAtMs: 1000,
              ),
            ]),
          });
          addTearDown(rig.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: rig.local,
                syncSession: rig.session,
                deviceId: 'dev_r12_p1_1_$failType',
                pluginHub: rig.hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Open via VideoDetailPage so WatchPage has full episode drawer [EpX, EpY],
          // then seek x to 20,000ms and flush to persistence.
          await _openReviewFilmDetail(tester);
          await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
          await _pumpUntil(tester, () => rig.player.playCalls >= 1);
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            await rig.local.seekByUser(const Duration(milliseconds: 20000));
            await rig.local.flushPendingHistoryPersist();
          });
          expect(rig.player.state.position.inMilliseconds, 20000);

          // Inject fault on explicit re-selection of episode_item_x.
          if (failType == 'resolveError') {
            rig.repo.failNextResolve = true;
          } else {
            rig.player.failNextOpen = true;
          }

          await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('episode_item_x')));
          await _pumpUntil(
            tester,
            () => failType == 'resolveError'
                ? rig.repo.resolveFailures >= 1
                : rig.player.openFailures >= 1,
          );
          await tester.pumpAndSettle();

          // Tap Retry button on MediaResolveErrorOverlay.
          final retryBtn = find.text('重试');
          expect(retryBtn, findsOneWidget);
          final playsBeforeRetry = rig.player.playCalls;
          await tester.tap(retryBtn);
          await _pumpUntil(
            tester,
            () => rig.player.playCalls > playsBeforeRetry,
          );
          await tester.pumpAndSettle();

          final currentPos = rig.player.state.position.inMilliseconds;

          // Exit WatchPage and VideoDetailPage back to HomeHubPage and check backend list + single key.
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.runAsync(() => rig.local.flushPendingHistoryPersist());
          await tester.pumpAndSettle();

          final backend = await tester.runAsync(() => rig.prefsStore.getAll());
          expect(
            [
              currentPos,
              _backendRecentPos(backend!, 'x'),
              _backendLastPos(backend),
            ],
            [0, 0, 0],
          );
        },
      );
    }

    testWidgets(
      'control: Home history card launch failing resolve then tapping Retry still resumes 20,000ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final rig = await _createQuickJsRig(tester, {
          _lastMediaKey: jsonEncode(
            _mediaJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
            ),
          ),
          _recentListKey: jsonEncode([
            _recentEntryJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
              updatedAtMs: 1000,
            ),
          ]),
        });
        addTearDown(rig.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: rig.local,
              syncSession: rig.session,
              deviceId: 'dev_r12_p1_1_ctrl',
              pluginHub: rig.hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        rig.repo.failNextResolve = true;
        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await _pumpUntil(tester, () => rig.repo.resolveFailures >= 1);
        await tester.pumpAndSettle();

        await tester.tap(find.text('重试'));
        await _pumpUntil(tester, () => rig.player.playCalls >= 1);
        await tester.pumpAndSettle();

        expect(rig.player.state.position.inMilliseconds, 20000);
      },
    );
  });

  group(
      'R12 P1-2: Swapping SharedPreferences platform backend and resetStatic aborts stale in-flight self-heal with 0 writes to new backend',
      () {
    for (final populated in const [false, true]) {
      for (final isListKey in const [true, false]) {
        test(
          'key=${isListKey ? "list" : "activity"} newBackend=${populated ? "w=50000" : "empty"} receives 0 stale self-heal writes',
          () async {
            final oldStore = _R12PrefsStore({});
            _installPrefs(oldStore);

            final gateA = Completer<void>();
            final hitA = Completer<void>();
            final key = isListKey ? _recentListKey : _recentActivityKey;

            late final Future<void> futA;
            if (isListKey) {
              const ctrl =
                  SoloHistoryController(historyStore: LocalHistoryStore());
              oldStore.armHoldBeforeWrite(key, gateA, hit: hitA);
              futA = ctrl.persistEntries([
                SoloHistoryEntry(
                  descriptor: _desc(startPositionMs: 10000),
                  updatedAtMs: 100,
                  isAdult: false,
                ),
              ]);
              await hitA.future;
              await ctrl.persistEntries([
                SoloHistoryEntry(
                  descriptor: _desc(startPositionMs: 30000),
                  updatedAtMs: 300,
                  isAdult: true,
                ),
              ]);
            } else {
              const act = RecentActivityStore();
              final vKey = RecentActivityStore.videoKey(_desc());
              oldStore.armHoldBeforeWrite(key, gateA, hit: hitA);
              futA = act
                  .record(
                    vKey,
                    RecentActivityStore.videoSignature(
                        _desc(startPositionMs: 10000)),
                  )
                  .then((_) {});
              await hitA.future;
              await act.record(
                vKey,
                RecentActivityStore.videoSignature(
                    _desc(startPositionMs: 30000)),
              );
            }

            // Swap platform backend and resetStatic!
            final newStore = _R12PrefsStore({});
            _installPrefs(newStore);
            if (populated) {
              final wDesc = _desc(
                pluginId: 'other',
                mediaId: 'mw',
                epId: 'w',
                title: 'NewShow',
                epTitle: 'EpW',
                startPositionMs: 50000,
              );
              if (isListKey) {
                await const SoloHistoryController(
                        historyStore: LocalHistoryStore())
                    .persistEntries([
                  SoloHistoryEntry(
                    descriptor: wDesc,
                    updatedAtMs: 500,
                    isAdult: false,
                  ),
                ]);
              } else {
                await const RecentActivityStore().record(
                  RecentActivityStore.videoKey(wDesc),
                  RecentActivityStore.videoSignature(wDesc),
                );
              }
            }
            final writesBeforeRelease = newStore.writeCounts[key] ?? 0;

            // Release stale A on old instance.
            gateA.complete();
            await futA;
            await Future<void>.delayed(const Duration(milliseconds: 50));

            expect(newStore.writeCounts[key] ?? 0, writesBeforeRelease);
            final newBackend = await newStore.getAll();
            if (!populated) {
              expect(newBackend.containsKey(key), isFalse);
            } else {
              if (isListKey) {
                expect(_backendRecentPos(newBackend, 'w'), 50000);
                expect(_backendRecentEntry(newBackend, 'x'), isNull);
              } else {
                final wDesc = _desc(
                  pluginId: 'other',
                  mediaId: 'mw',
                  epId: 'w',
                  title: 'NewShow',
                  epTitle: 'EpW',
                  startPositionMs: 50000,
                );
                expect(_backendActivitySig(newBackend, wDesc), '0|w|50000');
                expect(_backendActivitySig(newBackend, _desc()), isNull);
              }
            }
          },
        );
      }
    }
  });

  group(
      'R12 P1-3: No-repository local solo explicit 0ms re-selection persists 0ms across exit and remount',
      () {
    testWidgets(
      'pluginRepository == null: x@20000 re-selected via episode_item_x resets current, last_media, recent list, and remount playback to 0ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _R12PrefsStore({
          _lastMediaKey: jsonEncode(
            _mediaJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
            ),
          ),
          _recentListKey: jsonEncode([
            _recentEntryJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
              updatedAtMs: 1000,
            ),
          ]),
        });
        _installPrefs(store);

        final player1 = _ResettingFakePlayer();
        final hub1 = _makeHub(filmAdult: false);
        final local1 = LocalPlayerController(
          player: player1,
          resolveStream: (d) async => PlayStreamSource(
            url: 'https://local.r12.test/${d.epId}.mp4',
            format: 'mp4',
          ),
          videoCatalog: hub1,
        );
        // Explicitly leave pluginRepository == null!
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

        await tester.runAsync(() => hub1.loadSavedRepositories());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local1,
              syncSession: session1,
              deviceId: 'dev_r12_p1_3_a',
              pluginHub: hub1,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open via VideoDetailPage so episode drawer has [EpX, EpY], seek x to 20,000ms.
        await _openReviewFilmDetail(tester);
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await _pumpUntil(tester, () => player1.playCalls >= 1);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await local1.seekByUser(const Duration(milliseconds: 20000));
          await local1.flushPendingHistoryPersist();
        });
        expect(player1.state.position.inMilliseconds, 20000);

        // Explicitly re-select episode_item_x from WatchPage episode drawer.
        final playsBefore = player1.playCalls;
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_x')));
        await _pumpUntil(tester, () => player1.playCalls > playsBefore);
        await tester.pumpAndSettle();
        expect(player1.state.position.inMilliseconds, 0);

        // Pop WatchPage then pop VideoDetailPage back to HomeHubPage.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.runAsync(() => local1.flushPendingHistoryPersist());
        await tester.pumpAndSettle();

        final backend = await tester.runAsync(() => store.getAll());
        expect(_backendLastPos(backend!), 0);
        expect(_backendRecentPos(backend, 'x'), 0);

        // Cold remount and tap Home history card -> starts at 0ms!
        final coldStore = _R12PrefsStore(Map<String, Object>.from(backend));
        _installPrefs(coldStore);
        final player2 = _ResettingFakePlayer();
        final hub2 = _makeHub(filmAdult: false);
        await tester.runAsync(() => hub2.loadSavedRepositories());
        final local2 = LocalPlayerController(
          player: player2,
          resolveStream: (d) async => PlayStreamSource(
            url: 'https://local.r12.test/${d.epId}.mp4',
            format: 'mp4',
          ),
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
              key: const ValueKey('home_p1_3_cold'),
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r12_p1_3_b',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await _pumpUntil(tester, () => player2.playCalls >= 1);
        await tester.pumpAndSettle();
        expect(player2.state.position.inMilliseconds, 0);
      },
    );

    testWidgets(
      'control (pluginRepository == null): switching x@20000 -> y@10000 preserves x=20000 and y=10000',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _R12PrefsStore({
          _lastMediaKey: jsonEncode(
            _mediaJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
            ),
          ),
          _recentListKey: jsonEncode([
            _recentEntryJson(
              pluginId: 'film',
              mediaId: 'mx',
              epId: 'x',
              title: 'ReviewFilm',
              epTitle: 'EpX',
              startPositionMs: 20000,
              updatedAtMs: 1000,
            ),
          ]),
        });
        _installPrefs(store);

        final player = _ResettingFakePlayer();
        final hub = _makeHub(filmAdult: false);
        final local = LocalPlayerController(
          player: player,
          resolveStream: (d) async => PlayStreamSource(
            url: 'https://local.r12.test/${d.epId}.mp4',
            format: 'mp4',
          ),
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

        await tester.runAsync(() => hub.loadSavedRepositories());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'dev_r12_p1_3_ctrl',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openReviewFilmDetail(tester);
        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await _pumpUntil(tester, () => player.playCalls >= 1);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await local.seekByUser(const Duration(milliseconds: 20000));
          await local.flushPendingHistoryPersist();
        });

        final playsBefore = player.playCalls;
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_y')));
        await _pumpUntil(tester, () => player.playCalls > playsBefore);
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await local.seekByUser(const Duration(milliseconds: 10000));
          await local.flushPendingHistoryPersist();
        });
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final backend = await tester.runAsync(() => store.getAll());
        expect(_backendRecentPos(backend!, 'x'), 20000);
        expect(_backendRecentPos(backend, 'y'), 10000);
        expect(_backendLastPos(backend), 10000);
      },
    );
  });
}
