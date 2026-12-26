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

const _repoR7 = 'https://r7-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';

class _HoldablePrefsStore extends InMemorySharedPreferencesStore {
  Completer<void>? holdNextLastMediaWrite;
  int? heldPosMs;

  _HoldablePrefsStore(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final ok = await super.setValue(valueType, key, value);
    if (ok && key == _lastMediaKey && value is String) {
      final gate = holdNextLastMediaWrite;
      if (gate != null) {
        final decoded = jsonDecode(value) as Map<String, dynamic>;
        heldPosMs = (decoded['start_position_ms'] as num?)?.toInt();
        holdNextLastMediaWrite = null;
        await gate.future;
      }
    }
    return ok;
  }
}

void _installPrefs(_HoldablePrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

PluginManifest _safeManifest() => PluginManifest(
      id: 'film',
      repoUrl: _repoR7,
      name: '普通影院',
      version: '1.0',
      type: 'video',
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: false,
      contentWarning: 'safe',
      capabilities: const ['search', 'detail', 'streams'],
      sha256: 'a' * 64,
    );

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r7_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R7 P0-1: Turning showNsfw off during flush aborts pending history open',
      () {
    for (final returnToDiscover in const [false, true]) {
      testWidgets(
        'real QuickJS adult v1.0 -> safe v2.0: turning showNsfw off while flush is held aborts pending open (returnToDiscover=$returnToDiscover)',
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
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'R7PrivateFilm',cover:'',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'R7PrivateFilm',desc:'',cover:'',lines:[{name:'line',episodes:[{epId:'e1',title:'ep1'}]}]});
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
                  'repo': {'id': 'r7qjs', 'name': 'R7QJS'},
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

          final store = _HoldablePrefsStore({});
          _installPrefs(store);

          final repo = PluginRepositoryService(dio: dio, storage: storage);
          final hub = createPluginHub(repo);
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
          final exitHold = Completer<void>();
          addTearDown(() async {
            if (!exitHold.isCompleted) exitHold.complete();
            session.dispose();
            local.dispose();
            hub.dispose();
            repo.dispose();
            dio.close(force: true);
            await player.dispose();
          });

          const desc0 = SharedMediaDescriptor(
            pluginId: 'film',
            repoUrl: _repoR7,
            mediaId: 'm1',
            lineIndex: 0,
            epId: 'e1',
            title: 'R7PrivateFilm',
            episodeTitle: 'ep1',
            startPositionMs: 0,
          );

          // 1. Install adult v1.0, play, seek 99,999ms, stop, then replace with safe v2.0
          await tester.runAsync(() async {
            hub.showNsfw = true;
            await hub.subscribeRepository(_repoR7);
            await hub.installPlugin(hub.allPlugins.single);
            await session.loadMedia(desc0);
            await local.seekByUser(const Duration(milliseconds: 99999));
            await local.stopPlayback();
            await local.flushPendingHistoryPersist();

            isAdult = false;
            await hub.subscribeRepository(_repoR7);
            await hub.uninstallPlugin(hub.installedPlugins.single);
            await hub.installPlugin(hub.allPlugins.single);
            hub.showNsfw = false;
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_r7_p0_$returnToDiscover',
                pluginHub: hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('home_history_item_e1')), findsNothing);

          // 2. Enable 18+ via Settings switch -> return to Discover -> tap history card
          await tester.tap(find.text('设置').last);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
          await tester.pumpAndSettle();
          await tester
              .tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
          await tester.pumpAndSettle();

          await tester.tap(find.text('发现').last);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('home_history_item_e1')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const ValueKey('home_history_item_e1')));
          for (var i = 0; i < 40 && player.playCalls < 2; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();
          expect(find.byType(WatchPage), findsOneWidget);
          expect(player.state.position.inMilliseconds, 99999);
          expect(player.playCalls, 2);

          // Hold exit write when popping WatchPage
          store.holdNextLastMediaWrite = exitHold;
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(WatchPage), findsNothing);
          expect(player.state.playing, isFalse);

          // 3. Tap the history card again while exit write is still held!
          await tester.tap(find.byKey(const ValueKey('home_history_item_e1')));
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(WatchPage), findsNothing);

          // Go to Settings and turn 18+ OFF
          await tester.tap(find.text('设置').last);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
          await tester.pumpAndSettle();
          await tester
              .tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
          await tester.pumpAndSettle();
          expect(hub.showNsfw, isFalse);
          expect(repo.showNsfw, isFalse);

          if (returnToDiscover) {
            await tester.tap(find.text('发现').last);
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('home_history_item_e1')),
              findsNothing,
            );
          }

          // 4. Release held exit write -> MUST NOT push WatchPage or seek/play!
          final seeksBefore = player.seekCalls;
          exitHold.complete();
          for (var i = 0; i < 20; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();

          expect(
            [
              find.byType(WatchPage, skipOffstage: false).evaluate().length,
              player.playCalls,
              player.state.playing,
              find.text('R7PrivateFilm').evaluate().length,
              player.seekCalls - seeksBefore,
            ],
            [0, 2, false, 0, 0],
          );
        },
      );
    }
  });

  group('R7 P1-1: Early resume before flush settles keeps latest forward & backward position',
      () {
    testWidgets(
      'clicking Detail resume (10s->20s) and Home history (20s->10s backward) BEFORE releasing held write preserves 20s and 10s respectively',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _HoldablePrefsStore({});
        _installPrefs(store);
        final safe = _safeManifest();
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safe],
          onListInstalledPlugins: () async => [safe],
          onSearchPlugin: (_, __) async => const [
            MediaSearchItem(
              mediaId: 'm1',
              title: 'EarlyResumeFilm',
              cover: '',
              remark: 'HD',
            ),
          ],
          onGetDetail: (_, __) async => const MediaDetail(
            title: 'EarlyResumeFilm',
            cover: '',
            desc: 'desc',
            lines: [
              PlayLine(
                name: '主线路',
                episodes: [EpisodeItem(epId: 'x', title: '第1集')],
              ),
            ],
          ),
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/m1/x.mp4',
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) {
            hold.complete();
          }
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
              deviceId: 'dev_r7_p1_1',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // First watch: search -> detail -> play -> ArrowRight (10s) -> pop
        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'EarlyResumeFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('EarlyResumeFilm').last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        expect(player.state.position.inMilliseconds, 10000);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Second watch: resume (10s) -> ArrowRight (20s, held!) -> pop
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(player.state.position.inMilliseconds, 10000);

        final hold20 = activeHold = Completer<void>();
        store.holdNextLastMediaWrite = hold20;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        expect(player.state.position.inMilliseconds, 20000);
        expect(store.heldPosMs, 20000);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Click Detail Continue Watching BEFORE releasing hold20!
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        hold20.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 200));

        var watch = tester.widget<WatchPage>(find.byType(WatchPage));
        var backendAll = await store.getAll();
        var backendLast = jsonDecode(backendAll[_lastMediaKey] as String)
            as Map<String, dynamic>;
        expect(
          [
            watch.pendingMedia?.startPositionMs ?? -1,
            local.currentMedia?.startPositionMs ?? -1,
            player.state.position.inMilliseconds,
            (backendLast['start_position_ms'] as num?)?.toInt() ?? -1,
          ],
          [20000, 20000, 20000, 20000],
        );

        // Backward seek: 20s -> ArrowLeft (10s, held!) -> pop to Home -> tap history BEFORE release
        final hold10 = activeHold = Completer<void>();
        store.holdNextLastMediaWrite = hold10;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump(const Duration(milliseconds: 50));
        expect(player.state.position.inMilliseconds, 10000);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pump(const Duration(milliseconds: 50));
        hold10.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 200));

        watch = tester.widget<WatchPage>(find.byType(WatchPage));
        backendAll = await store.getAll();
        backendLast = jsonDecode(backendAll[_lastMediaKey] as String)
            as Map<String, dynamic>;
        expect(
          [
            watch.pendingMedia?.startPositionMs ?? -1,
            local.currentMedia?.startPositionMs ?? -1,
            player.state.position.inMilliseconds,
            (backendLast['start_position_ms'] as num?)?.toInt() ?? -1,
          ],
          [10000, 10000, 10000, 10000],
        );
      },
    );
  });

  group('R7 P1-2: Single-flight guard prevents stacked WatchPage & late pop-after-back playback',
      () {
    testWidgets(
      'double-tapping Detail play during held flush pushes only 1 WatchPage and popping leaves 0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _HoldablePrefsStore({});
        _installPrefs(store);
        final safe = _safeManifest();
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safe],
          onListInstalledPlugins: () async => [safe],
          onSearchPlugin: (_, __) async => const [
            MediaSearchItem(
              mediaId: 'm1',
              title: 'DoubleTapFilm',
              cover: '',
              remark: 'HD',
            ),
          ],
          onGetDetail: (_, __) async => const MediaDetail(
            title: 'DoubleTapFilm',
            cover: '',
            desc: 'desc',
            lines: [
              PlayLine(
                name: '主线路',
                episodes: [EpisodeItem(epId: 'x', title: '第1集')],
              ),
            ],
          ),
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/m1/x.mp4',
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
        final hold = Completer<void>();
        addTearDown(() async {
          if (!hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r7_p1_2a',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'DoubleTapFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('DoubleTapFilm').last);
        await tester.pumpAndSettle();

        // First play, seek to 10s (held!), pop WatchPage
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        store.holdNextLastMediaWrite = hold;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Tap twice 350ms apart while flush is held, then release
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        hold.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byType(WatchPage, skipOffstage: false),
          findsOneWidget,
        );

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));

        expect(
          find.byType(WatchPage, skipOffstage: false),
          findsNothing,
        );
        expect(local.currentMedia, isNull);
        expect(player.state.playing, isFalse);
      },
    );

    testWidgets(
      'backing out of VideoDetailPage while play request is awaiting flush cancels push and keeps player stopped',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _HoldablePrefsStore({});
        _installPrefs(store);
        final safe = _safeManifest();
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safe],
          onListInstalledPlugins: () async => [safe],
          onSearchPlugin: (_, __) async => const [
            MediaSearchItem(
              mediaId: 'm1',
              title: 'BackCancelFilm',
              cover: '',
              remark: 'HD',
            ),
          ],
          onGetDetail: (_, __) async => const MediaDetail(
            title: 'BackCancelFilm',
            cover: '',
            desc: 'desc',
            lines: [
              PlayLine(
                name: '主线路',
                episodes: [EpisodeItem(epId: 'x', title: '第1集')],
              ),
            ],
          ),
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/m1/x.mp4',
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
        final hold = Completer<void>();
        addTearDown(() async {
          if (!hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r7_p1_2b',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'BackCancelFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('BackCancelFilm').last);
        await tester.pumpAndSettle();

        // First play, seek to 10s (held!), pop WatchPage
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        store.holdNextLastMediaWrite = hold;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final playsAfterFirstExit = player.playCalls;

        // Tap play once during held flush, then Back out of VideoDetailPage!
        await tester.tap(
          find.byKey(const ValueKey('video_detail_primary_play_btn')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Now release held write -> MUST NOT push WatchPage or start playback!
        hold.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);
        expect(player.state.playing, isFalse);
        expect(player.playCalls, playsAfterFirstExit);
      },
    );
  });
}
