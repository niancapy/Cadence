import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/solo_history_controller.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _r4Repo = 'https://r4-review.cadence.test/index.v2.json';

PluginManifest _r4Manifest({required bool nsfw, required String version}) =>
    PluginManifest(
      id: 'film',
      repoUrl: _r4Repo,
      name: '测试影院',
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
  setUpAll(() => buildQuickJs(directory: 'review_r4_apple_hig'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R4 P0-1: Unfavoriting restricted favorite then switching episode retains adult rating',
      () {
    testWidgets(
      'unfavoriting restricted favorite and switching from episode x to y in WatchPage keeps is_adult=true on both episodes, hides title on showNsfw=false and remount',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final adultManifest = _r4Manifest(nsfw: true, version: '1.0');
        final safeManifest = _r4Manifest(nsfw: false, version: '2.0');
        var currentManifest = adultManifest;

        PluginHubController buildHub() {
          return PluginHubController(
            onListCatalogPlugins: () async => [currentManifest],
            onListInstalledPlugins: () async => [currentManifest],
            onSearchPlugin: (_, __) async => const [
              MediaSearchItem(
                mediaId: 'm1',
                title: 'ReviewFilm',
                cover: '',
                remark: 'HD',
              ),
            ],
            onGetDetail: (_, __) async => const MediaDetail(
              title: 'ReviewFilm',
              cover: '',
              desc: 'desc',
              lines: [
                PlayLine(
                  name: '主线路',
                  episodes: [
                    EpisodeItem(epId: 'x', title: '第1集'),
                    EpisodeItem(epId: 'y', title: '第2集'),
                  ],
                ),
              ],
            ),
            onResolveStream: (desc) async => PlayStreamSource(
              url: 'https://cdn.test/${desc.mediaId}/${desc.epId}.mp4',
              format: 'mp4',
            ),
          );
        }

        // 1. Favorite ReviewFilm while source is adult
        final hub1 = buildHub();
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

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local1,
              syncSession: session1,
              deviceId: 'dev_r4_p0_1a',
              pluginHub: hub1,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'ReviewFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        await tester.tap(find.text('ReviewFilm').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('cadence_external_video_favorites_v1'),
          contains('"isAdult":true'),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        session1.dispose();
        local1.dispose();
        hub1.dispose();
        await player1.dispose();

        // 2. Remount with BOTH catalog and installed marked SAFE
        currentManifest = safeManifest;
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

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r4_p0_1b',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Favorites -> hidden while showNsfw == false
        await tester.tap(find.text('收藏'));
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);

        // Enable showNsfw -> tap restricted fav -> UNFAVORITE -> play ep x -> switch to ep y
        hub2.showNsfw = true;
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('home_fav_ext_video_$_r4Repo::film_m1')),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<VideoDetailPage>(find.byType(VideoDetailPage))
              .item
              .sourceIsAdult,
          isTrue,
        );

        // Unfavorite BEFORE playing
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();

        // Play ep x
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(WatchPage), findsOneWidget);
        expect(local2.currentMedia?.epId, 'x');

        // Switch to ep y inside WatchPage
        await tester.tap(find.byKey(const ValueKey('watch_episodes_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('episode_item_y')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(local2.currentMedia?.epId, 'y');

        // Advance progress slightly so WatchPage persists ep y on exit
        await local2.seekByUser(const Duration(seconds: 30));
        await tester.pump();

        // Pop WatchPage & VideoDetailPage
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        nav.pop();
        await tester.pumpAndSettle();
        nav.pop();
        await tester.pumpAndSettle();

        // Both ep y (index 0) and ep x (index 1) MUST have is_adult == true!
        final historyRaw = prefs.getString('cadence_solo_recent_history_v1');
        expect(historyRaw, isNotNull);
        final historyList = jsonDecode(historyRaw!) as List;
        expect(historyList.length, greaterThanOrEqualTo(2));
        expect((historyList[0] as Map)['media']['ep_id'], 'y');
        expect((historyList[0] as Map)['is_adult'], isTrue);
        expect((historyList[1] as Map)['media']['ep_id'], 'x');
        expect((historyList[1] as Map)['is_adult'], isTrue);

        // Turn OFF via actual Settings switch
        await tester.tap(find.text('设置').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('settings_show_nsfw_switch')));
        await tester.pumpAndSettle();
        expect(hub2.showNsfw, isFalse);

        // Discover -> All MUST show 0 ReviewFilm titles
        await tester.tap(find.text('发现').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部').first);
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        session2.dispose();
        local2.dispose();
        hub2.dispose();
        await player2.dispose();

        // 3. Cold remount with same prefs -> ReviewFilm MUST STILL be 0
        final hub3 = buildHub();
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
              deviceId: 'dev_r4_p0_1c',
              pluginHub: hub3,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ReviewFilm'), findsNothing);
      },
    );
  });

  group('R4 P1-1: Hidden adult progress never triggers automatic resume seek', () {
    testWidgets(
      'full UI with real SyncSessionController & LocalPlayerController starts at 0ms with 0 seeks after source turns safe and showNsfw is false',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final adultManifest = _r4Manifest(nsfw: true, version: '1.0');
        final safeManifest = _r4Manifest(nsfw: false, version: '2.0');
        var currentManifest = adultManifest;

        PluginHubController buildHub() {
          return PluginHubController(
            onListCatalogPlugins: () async => [currentManifest],
            onListInstalledPlugins: () async => [currentManifest],
            onSearchPlugin: (_, __) async => const [
              MediaSearchItem(
                mediaId: 'm1',
                title: 'ResumeLeakFilm',
                cover: '',
                remark: 'HD',
              ),
            ],
            onGetDetail: (_, __) async => const MediaDetail(
              title: 'ResumeLeakFilm',
              cover: '',
              desc: 'desc',
              lines: [
                PlayLine(
                  name: '主线路',
                  episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
                ),
              ],
            ),
            onResolveStream: (_) async => const PlayStreamSource(
              url: 'https://cdn.test/m1/e1.mp4',
              format: 'mp4',
            ),
          );
        }

        // 1. Play under adult source and save 99,999ms progress
        final hub1 = buildHub();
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

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local1,
              syncSession: session1,
              deviceId: 'dev_r4_p1_1a',
              pluginHub: hub1,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'ResumeLeakFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('ResumeLeakFilm').last);
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await local1.seekByUser(const Duration(milliseconds: 99999));
        await tester.pump();

        final nav1 = tester.state<NavigatorState>(find.byType(Navigator));
        nav1.pop();
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        session1.dispose();
        local1.dispose();
        hub1.dispose();
        await player1.dispose();

        // 2. Remount with safe source and showNsfw == false
        currentManifest = safeManifest;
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
              deviceId: 'dev_r4_p1_1b',
              pluginHub: hub2,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeTitles = find.text('ResumeLeakFilm').evaluate().length;

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          'ResumeLeakFilm',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('ResumeLeakFilm').last);
        await tester.pumpAndSettle();

        final resumeBtn = find.text('继续观看').evaluate().length;
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final watch = tester.widget<WatchPage>(find.byType(WatchPage));
        final metrics = [
          homeTitles,
          resumeBtn,
          watch.pendingMedia?.startPositionMs ?? -1,
          local2.currentMedia?.startPositionMs ?? -1,
          player2.seekCalls,
          player2.state.position.inMilliseconds,
          player2.playCalls,
        ];
        expect(metrics, [0, 0, 0, 0, 0, 0, 1]);
      },
    );

    testWidgets(
      'dual-storage injection (recent history is_adult=true + raw LocalHistoryStore 99999ms) never auto-seeks while showNsfw=false, and resumes normally when showNsfw=true',
      (tester) async {
        const desc99k = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _r4Repo,
          mediaId: 'm1',
          lineIndex: 0,
          epId: 'e1',
          title: 'DualStoreFilm',
          episodeTitle: '第1集',
          startPositionMs: 99999,
        );
        const historyStore = LocalHistoryStore();
        const historyCtrl = SoloHistoryController(historyStore: historyStore);
        await historyCtrl.recordWatch(desc99k, isAdult: true);
        // Directly write raw cadence_solo_last_media without isAdult parameter
        await historyStore.save(desc99k);

        final safeManifest = _r4Manifest(nsfw: false, version: '2.0');
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safeManifest],
          onListInstalledPlugins: () async => [safeManifest],
          onResolveStream: (_) async => const PlayStreamSource(
            url: 'https://cdn.test/m1/e1.mp4',
            format: 'mp4',
          ),
        );
        await tester.runAsync(() => hub.loadSavedRepositories());
        final player = FakePlayer(position: Duration.zero);
        final local = LocalPlayerController(
          player: player,
          resolveStream: hub.resolveStream,
          historyStore: historyStore,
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

        const desc0 = SharedMediaDescriptor(
          pluginId: 'film',
          repoUrl: _r4Repo,
          mediaId: 'm1',
          lineIndex: 0,
          epId: 'e1',
          title: 'DualStoreFilm',
          episodeTitle: '第1集',
          startPositionMs: 0,
        );

        // showNsfw == false -> MUST NOT seek to 99,999ms
        await session.loadMedia(desc0);
        expect(player.seekCalls, 0);
        expect(player.state.position, Duration.zero);
        expect(local.currentMedia?.startPositionMs, 0);

        // Restore 99,999ms and enable showNsfw -> resumes normally
        await local.stopPlayback();
        await historyStore.save(desc99k);
        hub.showNsfw = true;
        await session.loadMedia(desc0);
        expect(player.seekCalls, 1);
        expect(player.state.position, const Duration(milliseconds: 99999));
        expect(local.currentMedia?.startPositionMs, 99999);
      },
    );

    testWidgets(
      'playback layer with real PluginRepositoryService + QuickJS never auto-seeks to adult 99999ms after replacing with safe v2.0 and disabling showNsfw',
      (tester) async {
        final dio = Dio();
        final storage = MemoryStorage();
        var isAdult = true;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              const scriptBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'RealQuickJsFilm',cover:'',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'RealQuickJsFilm',desc:'',cover:'',lines:[{name:'line',episodes:[{epId:'e1',title:'ep1'}]}]});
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
                'repo': {'id': 'r4qjs', 'name': 'R4QJS'},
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
          repoUrl: _r4Repo,
          mediaId: 'm1',
          lineIndex: 0,
          epId: 'e1',
          title: 'RealQuickJsFilm',
          episodeTitle: 'ep1',
          startPositionMs: 0,
        );

        await tester.runAsync(() async {
          // 1. Install adult v1.0, play, seek to 99,999ms, then stop
          repo.showNsfw = true;
          await repo.subscribe(_r4Repo);
          await repo.installPlugin(repoUrl: _r4Repo, pluginId: 'film');
          await session.loadMedia(desc0);
          await local.seekByUser(const Duration(milliseconds: 99999));
          await local.stopPlayback();

          // 2. Refresh to safe v2.0, uninstall adult v1.0, install safe v2.0, disable showNsfw
          isAdult = false;
          await repo.subscribe(_r4Repo);
          await repo.uninstallPlugin(repoUrl: _r4Repo, pluginId: 'film');
          await repo.installPlugin(repoUrl: _r4Repo, pluginId: 'film');
          repo.showNsfw = false;

          // 3. Play again with 0ms descriptor -> MUST NOT seek to 99,999ms!
          final seeksBefore = player.seekCalls;
          await session.loadMedia(desc0);
          expect(player.seekCalls - seeksBefore, 0);
          expect(local.currentMedia?.startPositionMs, 0);
          expect(player.state.position, Duration.zero);
        });
      },
    );
  });
}
