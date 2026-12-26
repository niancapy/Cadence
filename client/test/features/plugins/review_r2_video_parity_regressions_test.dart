import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoA = 'https://r2-a.cadence.test/index.v2.json';
const _repoB = 'https://r2-b.cadence.test/index.v2.json';
const _extFavPrefKey = 'cadence_external_video_favorites_v1';

PluginManifest _makeVideo({
  String repoUrl = _repoA,
  String id = 'film',
  bool adult = false,
  String version = '1.0.0',
  String lang = 'ja',
}) {
  return PluginManifest(
    id: id,
    repoUrl: repoUrl,
    name: 'Source $id ${Uri.parse(repoUrl).host}',
    version: version,
    type: 'video',
    schemaVersion: 2,
    lang: lang,
    nsfw: adult,
    contentWarning: adult ? 'nsfw' : 'safe',
    capabilities: const ['search', 'detail', 'streams'],
    sha256: 'a' * 64,
  );
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r2_video_parity'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('R2-P0: Legacy adult favorite stays monotonically hidden after both installed and catalog turn safe', () {
    testWidgets(
      'latches observed adult rating from installed 1.0 onto legacy favorite so subsequent upgrade to safe 2.0 and cold reboot keep A hidden while B stays visible',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const jsBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'月夜电影',cover:'https://cover.test/p.jpg',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'月夜电影',desc:'剧情',cover:'https://cover.test/p.jpg',lines:[{name:'线路',episodes:[{epId:'e1',title:'首集'}]}]});
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';

        var refreshed = false;
        final dio = Dio();
        final storage = MemoryStorage();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              final isRepoA = options.uri.host == 'r2-a.cadence.test';
              // Repo A starts adult 1.0, refreshes to safe 2.0; Repo B stays safe.
              final isAdult = isRepoA && !refreshed;
              final manifest = {
                'schemaVersion': 2,
                'id': 'film',
                'name': isRepoA ? '甲仓影院' : '乙仓影院',
                'version': refreshed ? '2.0' : '1.0',
                'mediaType': 'video',
                'lang': 'zh-Hans',
                'nsfw': isAdult,
                'contentWarning': isAdult ? 'nsfw' : 'mixed',
                'capabilities': ['search', 'detail', 'streams'],
              };
              final bytes = utf8.encode(
                'globalThis.manifest=${jsonEncode(manifest)};\n$jsBody',
              );
              final index = {
                'schemaVersion': 2,
                'repo': {'id': 'demo', 'name': 'Demo'},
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

        final setupService = PluginRepositoryService(
          dio: dio,
          storage: storage,
        );
        setupService.showNsfw = true;
        await tester.runAsync(() async {
          for (final url in [_repoA, _repoB]) {
            await setupService.subscribe(url);
            await setupService.installPlugin(repoUrl: url, pluginId: 'film');
          }
          refreshed = true;
          await setupService.subscribe(_repoA);
        });
        setupService.dispose();

        // Legacy payload captured before isAdult field existed (same pluginId+mediaId across repoA & repoB)
        SharedPreferences.setMockInitialValues({
          _extFavPrefKey: jsonEncode([
            {
              'repoUrl': _repoA,
              'pluginId': 'film',
              'mediaId': 'm1',
              'title': '海岸A',
              'sourceLabel': '甲仓影院',
              'coverUrl': 'https://cover.test/a.jpg',
              'savedAtMs': 1798257433783,
            },
            {
              'repoUrl': _repoB,
              'pluginId': 'film',
              'mediaId': 'm1',
              'title': '海岸B',
              'sourceLabel': '乙仓影院',
              'coverUrl': 'https://cover.test/b.jpg',
              'savedAtMs': 1798257433974,
            },
          ]),
        });

        final scopeA = PluginHubController.pluginKey(_repoA, 'film');
        final scopeB = PluginHubController.pluginKey(_repoB, 'film');

        // Restore #1: installed A is adult 1.0, catalog A is safe 2.0
        final service1 = PluginRepositoryService(dio: dio, storage: storage);
        final hub1 = createPluginHub(service1);
        await hub1.loadSavedRepositories();
        final player1 = FakePlayer();
        final local1 = createTestLocalPlayer(player: player1);
        final sync1 = SyncSessionController(localPlayer: local1);
        addTearDown(() async {
          hub1.dispose();
          service1.dispose();
          sync1.dispose();
          local1.dispose();
          await player1.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('r2_p0_run1'),
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              pluginHub: hub1,
              localPlayer: local1,
              syncSession: sync1,
              deviceId: 'dev_r2_p0_1',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(hub1.showNsfw, isFalse);
        await tester.tap(
          find.byKey(const ValueKey('home_discovery_favorites_segment')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')), findsNothing);
        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')), findsOneWidget);

        // Now uninstall A 1.0 (adult) and install A 2.0 (safe), so BOTH installed & catalog are safe
        await tester.runAsync(() async {
          hub1.showNsfw = true;
          service1.showNsfw = true;
          await service1.uninstallPlugin(repoUrl: _repoA, pluginId: 'film');
          await service1.installPlugin(repoUrl: _repoA, pluginId: 'film');
          hub1.showNsfw = false;
          service1.showNsfw = false;
        });
        await hub1.loadSavedRepositories();
        await tester.pumpAndSettle();

        expect(hub1.installedManifestFor(_makeVideo(repoUrl: _repoA))!.nsfw, isFalse);
        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')), findsNothing);
        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')), findsOneWidget);

        // Restore #2 (cold reboot with showNsfw=false): A MUST stay hidden, B stays visible
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        final service2 = PluginRepositoryService(dio: dio, storage: storage);
        final hub2 = createPluginHub(service2);
        await hub2.loadSavedRepositories();
        final player2 = FakePlayer();
        final local2 = createTestLocalPlayer(player: player2);
        final sync2 = SyncSessionController(localPlayer: local2);
        addTearDown(() async {
          hub2.dispose();
          service2.dispose();
          sync2.dispose();
          local2.dispose();
          await player2.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('r2_p0_run2'),
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              pluginHub: hub2,
              localPlayer: local2,
              syncSession: sync2,
              deviceId: 'dev_r2_p0_2',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(hub2.showNsfw, isFalse);
        await tester.tap(
          find.byKey(const ValueKey('home_discovery_favorites_segment')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')), findsNothing);
        expect(find.text('海岸A'), findsNothing);
        expect(
          tester
              .widgetList<VideoPosterArtwork>(find.byType(VideoPosterArtwork))
              .where((w) => w.coverUrl == 'https://cover.test/a.jpg'),
          isEmpty,
        );
        expect(find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
      },
    );
  });

  group('R2-P1-1: Catalog turns adult while installed is safe -> consistent search, hit badge, and detail gating', () {
    testWidgets(
      'hides source from searchEnabled and Home search when showNsfw=false, and shows consistent 18+ badge on both Home hit and VideoDetailPage when showNsfw=true',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final latestAdult = _makeVideo(
          repoUrl: _repoA,
          id: 'film',
          adult: true,
          version: '2.0.0',
          lang: 'ja',
        );
        final olderSafe = _makeVideo(
          repoUrl: _repoA,
          id: 'film',
          adult: false,
          version: '1.0.0',
          lang: 'ja',
        );
        final safeB = _makeVideo(
          repoUrl: _repoB,
          id: 'film',
          adult: false,
          version: '1.0.0',
          lang: 'en',
        );

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [latestAdult, safeB],
          onListInstalledPlugins: () async => [olderSafe, safeB],
          onSearchPlugin: (p, q) async => [
            MediaSearchItem(
              mediaId: 'm1',
              title: p.repoUrl == _repoA ? '甲仓升级成人片' : '乙仓常规片',
              cover: '',
              remark: '',
            ),
          ],
          onGetDetail: (p, id) async => MediaDetail(
            title: p.repoUrl == _repoA ? '甲仓升级成人片' : '乙仓常规片',
            cover: '',
            desc: '简介',
            lines: const [
              PlayLine(
                name: '线路',
                episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
              ),
            ],
          ),
        );
        await hub.loadSavedRepositories();

        final player = FakePlayer();
        final local = createTestLocalPlayer(player: player);
        final sync = SyncSessionController(localPlayer: local);
        addTearDown(() async {
          hub.dispose();
          sync.dispose();
          local.dispose();
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              pluginHub: hub,
              localPlayer: local,
              syncSession: sync,
              deviceId: 'dev_r2_p1_1',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. showNsfw == false: searchEnabled excludes A (effective adult), keeps B
        expect(hub.showNsfw, isFalse);
        final offRes = await hub.searchEnabled('片');
        expect(offRes.hits.where((h) => h.plugin.repoUrl == _repoA), isEmpty);
        expect(offRes.hits.where((h) => h.plugin.repoUrl == _repoB), hasLength(1));

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          '片',
        );
        await tester.pumpAndSettle();

        expect(find.text('甲仓升级成人片'), findsNothing);
        expect(find.text('乙仓常规片'), findsOneWidget);

        // 2. showNsfw == true: Home hit shows 18+ AND VideoDetailPage shows 18+
        hub.showNsfw = true;
        await tester.pumpAndSettle();

        expect(find.text('甲仓升级成人片'), findsOneWidget);
        expect(find.text('18+'), findsWidgets);

        await tester.tap(find.text('甲仓升级成人片'));
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage), findsOneWidget);
        expect(find.byKey(const ValueKey('video_detail_revoked_state')), findsNothing);
        expect(find.text('18+'), findsWidgets);
      },
    );
  });

  group('R2-P1-2: Unknown 3+ part BCP-47 tags preserve distinct filter keys', () {
    test(
      'normalizes ast-Latn-ES and ast-Latn-GB distinctly, persists across reload, and matches independently',
      () async {
        final prefs = SourcePreferencesController();
        await prefs.load();
        addTearDown(prefs.dispose);

        final tags = ['ast-Latn-ES', 'ast-Latn-GB'];
        final normalized =
            tags.map(ExtensionLanguageCatalog.tryNormalizeOptionalTag).toList();
        expect(normalized, ['ast-Latn-ES', 'ast-Latn-GB']);
        expect(
          ExtensionLanguageCatalog.tryNormalizeOptionalTag('ast_latn_gb'),
          'ast-Latn-GB',
        );

        await prefs.setEnabledLanguageKeys({tags.first});
        final reloaded = SourcePreferencesController();
        await reloaded.load();
        addTearDown(reloaded.dispose);

        expect(reloaded.enabledLanguageKeys, {'ast-Latn-ES'});
        expect(
          tags.map(ExtensionLanguageCatalog.mihonBadgeLabel).toSet(),
          {'其他语言'},
        );
        expect(
          tags
              .map(
                (t) => ExtensionLanguageCatalog.matchesSelection(
                  t,
                  reloaded.enabledLanguageKeys,
                ),
              )
              .toList(),
          [true, false],
        );
      },
    );
  });
}
