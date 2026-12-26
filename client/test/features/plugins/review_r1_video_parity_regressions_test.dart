import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/plugin/source_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_meta_badges.dart';
import 'package:cadence_client/features/plugins/widgets/guoapp_import_sheet.dart';
import 'package:cadence_client/features/rooms/widgets/room_media_switcher_sheet.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../test_helpers.dart';

const _repoA = 'https://review-a.cadence.test/index.v2.json';
const _repoB = 'https://review-b.cadence.test/index.v2.json';
const _extFavPrefKey = 'cadence_external_video_favorites_v1';

PluginManifest _makeVideo({
  required String id,
  required String name,
  String repoUrl = _repoA,
  bool nsfw = false,
  String version = '1.0.0',
  String lang = 'ja',
}) {
  return PluginManifest(
    id: id,
    repoUrl: repoUrl,
    name: name,
    version: version,
    type: 'video',
    schemaVersion: 2,
    lang: lang,
    nsfw: nsfw,
    contentWarning: nsfw ? 'nsfw' : 'safe',
    capabilities: const ['search', 'detail', 'streams'],
    sha256: 'a' * 64,
  );
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'review_r1_video_parity'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('P0: External favorites strict rating isolation across repo updates', () {
    testWidgets(
      'P0-A: hides legacy external favorite when catalog refreshes to safe 2.0 while installed 1.0 stays nsfw=true',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const scriptBody = '''
globalThis.search = async(q)=>({items:[{mediaId:'m1',title:'月夜电影',cover:'https://cover.test/p.jpg',remark:''}],hasNextPage:false});
globalThis.getDetail = async(id)=>({title:'月夜电影',desc:'剧情',cover:'https://cover.test/p.jpg',lines:[{name:'线路',episodes:[{epId:'e1',title:'首集'}]}]});
globalThis.getStream = async(m,e)=>({url:'https://cdn.test/'+m+'/'+e+'.mp4',format:'mp4'});
''';
        final dio = Dio();
        final storage = MemoryStorage();
        var isAdult = true;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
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
          await setupService.subscribe(_repoA);
          await setupService.installPlugin(repoUrl: _repoA, pluginId: 'film');
          isAdult = false;
          await setupService.subscribe(_repoA);
        });
        final pinned = (await setupService.listInstalledPlugins()).single;
        expect(pinned.nsfw, isTrue);
        setupService.dispose();

        // Legacy favorite persisted without historical isAdult field
        SharedPreferences.setMockInitialValues({
          _extFavPrefKey: jsonEncode([
            {
              'repoUrl': _repoA,
              'pluginId': 'film',
              'mediaId': 'm1',
              'title': '月夜电影',
              'sourceLabel': '影院',
              'coverUrl': 'https://cover.test/p.jpg',
              'savedAtMs': 1000,
            },
          ]),
        });

        final freshService = PluginRepositoryService(
          dio: dio,
          storage: storage,
        );
        final hub = createPluginHub(freshService);
        await hub.loadSavedRepositories();
        final player = FakePlayer();
        final local = createTestLocalPlayer(player: player);
        final sync = SyncSessionController(localPlayer: local);
        addTearDown(() async {
          hub.dispose();
          freshService.dispose();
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
              deviceId: 'dev_p0_a',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(hub.showNsfw, isFalse);
        expect(hub.installedManifestFor(pinned)!.nsfw, isTrue);
        expect(hub.allPlugins.singleWhere((p) => p.id == 'film').nsfw, isFalse);

        await tester.tap(
          find.byKey(const ValueKey('home_discovery_favorites_segment')),
        );
        await tester.pumpAndSettle();

        final scopeKey = PluginHubController.pluginKey(_repoA, 'film');
        expect(find.text('月夜电影'), findsNothing);
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeKey}_m1')),
          findsNothing,
        );
        expect(
          tester
              .widgetList<VideoPosterArtwork>(find.byType(VideoPosterArtwork))
              .where((w) => w.coverUrl == 'https://cover.test/p.jpg'),
          isEmpty,
        );
      },
    );

    testWidgets(
      'P0-B: hides favorite collected while source was nsfw=true even after both catalog and installed upgrade to safe 2.0, while keeping repo B safe favorite visible',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final adultA = _makeVideo(
          id: 'shared_id',
          name: '甲仓成人源',
          repoUrl: _repoA,
          nsfw: true,
          version: '1.0.0',
        );
        final safeB = _makeVideo(
          id: 'shared_id',
          name: '乙仓安全源',
          repoUrl: _repoB,
          nsfw: false,
          version: '1.0.0',
        );

        PluginHubController buildHub(List<PluginManifest> plugins) =>
            PluginHubController(
              onListCatalogPlugins: () async => plugins,
              onListInstalledPlugins: () async => plugins,
              onSearchPlugin: (p, q) async => [
                MediaSearchItem(
                  mediaId: 'm1',
                  title: p.repoUrl == _repoA ? '甲仓成人片' : '乙仓安全片',
                  cover: p.repoUrl == _repoA
                      ? 'https://cover.test/a.jpg'
                      : 'https://cover.test/b.jpg',
                  remark: '',
                ),
              ],
              onGetDetail: (p, id) async => MediaDetail(
                title: p.repoUrl == _repoA ? '甲仓成人片' : '乙仓安全片',
                cover: p.repoUrl == _repoA
                    ? 'https://cover.test/a.jpg'
                    : 'https://cover.test/b.jpg',
                desc: '简介',
                lines: const [
                  PlayLine(
                    name: '默认线路',
                    episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
                  ),
                ],
              ),
            );

        final hub1 = buildHub([adultA, safeB]);
        await hub1.loadSavedRepositories();
        final player1 = FakePlayer();
        final local1 = createTestLocalPlayer(player: player1);
        final sync1 = SyncSessionController(localPlayer: local1);
        addTearDown(() async {
          hub1.dispose();
          sync1.dispose();
          local1.dispose();
          await player1.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('p0b_run1'),
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              pluginHub: hub1,
              localPlayer: local1,
              syncSession: sync1,
              deviceId: 'dev_p0_b1',
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        hub1.showNsfw = true;
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          '片',
        );
        await tester.pumpAndSettle();

        // Favorite both repo A adult item and repo B safe item
        await tester.tap(find.text('甲仓成人片'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('乙仓安全片'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
        await tester.pumpAndSettle();

        final rawSaved =
            (await SharedPreferences.getInstance()).getString(_extFavPrefKey)!;

        // Cold restart: repo A same ID upgraded to safe 2.0 in BOTH catalog & installed
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        SharedPreferences.setMockInitialValues({_extFavPrefKey: rawSaved});

        final upgradedSafeA = _makeVideo(
          id: 'shared_id',
          name: '甲仓成人源',
          repoUrl: _repoA,
          nsfw: false,
          version: '2.0.0',
        );
        final hub2 = buildHub([upgradedSafeA, safeB]);
        await hub2.loadSavedRepositories();
        final player2 = FakePlayer();
        final local2 = createTestLocalPlayer(player: player2);
        final sync2 = SyncSessionController(localPlayer: local2);
        addTearDown(() async {
          hub2.dispose();
          sync2.dispose();
          local2.dispose();
          await player2.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('p0b_run2'),
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              pluginHub: hub2,
              localPlayer: local2,
              syncSession: sync2,
              deviceId: 'dev_p0_b2',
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

        final scopeA = PluginHubController.pluginKey(_repoA, 'shared_id');
        final scopeB = PluginHubController.pluginKey(_repoB, 'shared_id');

        // Repo A old adult favorite MUST stay hidden when showNsfw == false
        expect(find.text('甲仓成人片'), findsNothing);
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')),
          findsNothing,
        );
        // Repo B same-ID safe favorite MUST remain visible (triad isolation)
        expect(find.text('乙仓安全片'), findsOneWidget);
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')),
          findsOneWidget,
        );

        // Turning showNsfw ON restores Repo A adult favorite with 18+ badge
        hub2.showNsfw = true;
        await tester.pumpAndSettle();
        expect(find.text('甲仓成人片'), findsOneWidget);
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
      },
    );
  });

  group('P1-1: Guoapp list preserves validated coverTransform across search/popular/latest', () {
    test(
      'parses coverTransform in search, popular, and latest and supports same-origin inherit + cross-origin clear',
      () async {
        final store = MemoryStorage();
        final service = PluginRepositoryService(
          storage: store,
          allowGuoappLoopbackForTest: true,
        );
        addTearDown(service.dispose);

        final prepared = await service.prepareGuoappFromText(
          manifestJson: jsonEncode({
            'id': 'vod_transform',
            'name': '小果封面变换源',
            'lang': 'ja',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'runtime': 'js',
            'hosts': ['127.0.0.1'],
            'capabilities': ['search'],
          }),
          mainJs: '''
function categories(){return [{id:'c',name:'影院'}];}
function catalogPage(page){
  return {
    items:[
      {id:'m1',title:'同源继承片',cover:'https://127.0.0.1/p.jpg',coverReferer:'https://127.0.0.1/',coverTransform:{type:'xorBytes',key:'x',maxBytes:16}},
      {id:'m2',title:'跨源清空片',cover:'https://127.0.0.1/p2.jpg',coverTransform:{type:'xorBytes',key:'x',maxBytes:16}},
      {id:'m3',title:'非法变换片',cover:'https://127.0.0.1/p3.jpg',coverTransform:{type:'unknownOp'}}
    ],
    hasMore:false
  };
}
function latestPage(page){return catalogPage(page);}
function search(page,keyword){return catalogPage(page);}
function detail(id){
  if (id === 'm2') {
    return {drama:{id:'vod_transform:m2',title:'跨源清空片',cover:'https://other.cadence.test/d2.jpg'},chapters:[{id:'ep',title:'首集',line:'播放'}]};
  }
  return {drama:{id:'vod_transform:m1',title:'同源继承片',cover:'https://127.0.0.1/d.jpg',year:1995,tags:['海岛'],status:'已完结'},chapters:[{id:'ep',title:'首集',line:'播放'}]};
}
function resolveMedia(task){return host.finishMedia({url:'https://127.0.0.1/video.m3u8'});}
module.exports={categories,catalogPage,latestPage,search,detail,resolveMedia};
''',
        );

        final m = await service.importLocalGuoappModule(prepared.bundle);
        final expectedTransform = PluginImageTransform.fromJson(const {
          'type': 'xorBytes',
          'key': 'x',
          'maxBytes': 16,
        });

        for (final page in [
          await service.browsePopular(repoUrl: m.repoUrl, pluginId: m.id),
          await service.browseLatest(repoUrl: m.repoUrl, pluginId: m.id),
          await service.searchPluginPage(
            repoUrl: m.repoUrl,
            pluginId: m.id,
            keyword: '海',
          ),
        ]) {
          expect(page.items, hasLength(3));
          expect(page.items[0].coverTransform, expectedTransform);
          expect(page.items[1].coverTransform, expectedTransform);
          // Malformed transform safely ignored instead of crashing page parse
          expect(page.items[2].coverTransform, isNull);
        }

        final searchItems = (await service.searchPluginPage(
          repoUrl: m.repoUrl,
          pluginId: m.id,
          keyword: '海',
        ))
            .items;
        final dSame = await service.getDetail(
          repoUrl: m.repoUrl,
          pluginId: m.id,
          mediaId: searchItems[0].mediaId,
        );
        expect(
          dSame.coverTransform ??
              inheritedCoverTransform(
                searchItems[0].cover,
                dSame.cover,
                searchItems[0].coverTransform,
              ),
          expectedTransform,
        );

        final dCross = await service.getDetail(
          repoUrl: m.repoUrl,
          pluginId: m.id,
          mediaId: searchItems[1].mediaId,
        );
        expect(
          dCross.coverTransform ??
              inheritedCoverTransform(
                searchItems[1].cover,
                dCross.cover,
                searchItems[1].coverTransform,
              ),
          isNull,
        );
      },
    );
  });

  group('P1-2: RoomMediaSwitcherSheet zero overflow at 0x0 and 10x10 warmup', () {
    for (final screen in const [Size(390, 844), Size(844, 390)]) {
      testWidgets(
        'mobile modal sheet and direct mount survive 0x0 and 10x10 without overflow @ $screen and preserve search state',
        (tester) async {
          void applySize(Size s) {
            tester.view.devicePixelRatio = 1.0;
            tester.view.physicalSize = s;
            final pad = FakeViewPadding(
              top: s.height > 10 ? 24 : 0,
              bottom: s.width == 390 ? 48 : 0,
            );
            tester.view.viewPadding = pad;
            tester.view.padding = pad;
          }

          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            tester.view.resetViewPadding();
            tester.view.resetPadding();
          });

          final adultSrc = _makeVideo(
            id: 'room_src',
            name: '房内源',
            nsfw: true,
          );
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [adultSrc],
            onListInstalledPlugins: () async => [adultSrc],
            onSearchPlugin: (p, q) async => p.id == adultSrc.id
                ? const [
                    MediaSearchItem(
                      mediaId: 'm1',
                      title: '月夜电影',
                      cover: '',
                      remark: 'HD',
                    ),
                  ]
                : const [],
          );
          await hub.loadSavedRepositories();
          hub.showNsfw = true;

          final player = FakePlayer();
          final local = createTestLocalPlayer(player: player);
          final session = SyncSessionController(localPlayer: local);
          addTearDown(() async {
            hub.dispose();
            session.dispose();
            local.dispose();
            await player.dispose();
          });

          applySize(screen);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceDarkTheme(SessionMode.partyRoom),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => TextButton(
                    onPressed: () => showRoomMediaSwitcherSheet(
                      ctx,
                      session: session,
                      pluginHub: hub,
                    ),
                    child: const Text('打开切换器'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('打开切换器'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('room_media_switcher_search_input')),
            '月夜',
          );
          await tester.tap(
            find.byKey(const ValueKey('room_media_switcher_search_btn')),
          );
          await tester.pumpAndSettle();
          expect(find.text('月夜电影'), findsOneWidget);

          for (final warm in const [Size.zero, Size(10, 10)]) {
            applySize(warm);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: 'warm=$warm');
            applySize(screen);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'restore=$warm');
          }

          // Search results & input state preserved after warmup recovery
          expect(find.text('月夜电影'), findsOneWidget);
          expect(find.text('18+'), findsOneWidget);

          // Direct mount of RoomMediaSwitcherSheet also survives 0x0 and 10x10
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('direct_switcher_$screen'),
              theme: buildCadenceLightTheme(SessionMode.partyRoom),
              home: Scaffold(
                body: RoomMediaSwitcherSheet(
                  canControl: true,
                  pluginHub: hub,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final warm in const [Size.zero, Size(10, 10)]) {
            applySize(warm);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: 'direct warm=$warm');
            applySize(screen);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'direct restore=$warm');
          }
        },
      );
    }
  });

  group('P1-3: Minor valid BCP-47 languages render human-readable labels (zero raw uppercase codes)', () {
    testWidgets(
      'maps sw, ta-IN, is, ur and unknown valid BCP-47 tags to readable Chinese names while preserving normalized keys',
      (tester) async {
        final expectedKnown = <String, String>{
          'sw': '斯瓦希里语',
          'ta-IN': '泰米尔语',
          'is': '冰岛语',
          'ur': '乌尔都语',
        };
        for (final entry in expectedKnown.entries) {
          final m = PluginManifest.validated({
            'id': 'film',
            'name': '影片',
            'type': 'video',
            'version': '1',
            'lang': entry.key,
          }, repoUrl: _repoA);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ExtensionMetaBadges.fromManifest(m, showNsfw: true),
              ),
            ),
          );
          expect(ExtensionLanguageCatalog.displayName(entry.key), entry.value);
          expect(
            ExtensionLanguageCatalog.mihonBadgeLabel(entry.key),
            entry.value,
          );
          expect(find.text(entry.value), findsOneWidget);
          expect(find.text(entry.key.toUpperCase()), findsNothing);
        }

        // Unknown valid BCP-47 tag outside dictionary gets readable fallback,
        // while normalizeTag preserves the original filter key.
        expect(ExtensionLanguageCatalog.normalizeTag('zz-XY'), 'zz-XY');
        expect(ExtensionLanguageCatalog.displayName('zz-XY'), '其他语言');
        expect(ExtensionLanguageCatalog.mihonBadgeLabel('zz-XY'), '其他语言');
      },
    );
  });

  group('P1-4: Guoapp import preview strictly obeys showNsfw=false (zero 18+ capsule exception)', () {
    testWidgets(
      'hides 18+ capsule while showNsfw=false and shows only blocked notice; reveals 18+ capsule when showNsfw=true',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final preview = GuoappImportPreview(
          bundle: GuoappModuleBundle.fromRawPair(
            manifestBytes: Uint8List.fromList(
              utf8.encode(
                jsonEncode({
                  'id': 'demo_adult',
                  'name': '本机预览',
                  'version': '1.0.0',
                  'runtime': 'js',
                  'api': 1,
                  'adult': true,
                  'hosts': ['demo.test'],
                  'lang': 'ja-JP',
                }),
              ),
            ),
            codeBytes: Uint8List.fromList(
              utf8.encode('exports.categories=function(){return []};'),
            ),
          ),
          sourceHint: 'demo.test',
        );

        Widget buildPanel(bool showNsfw) => MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: GuoappImportPanel(
                  showNsfw: showNsfw,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({
                    required manifestJson,
                    required mainJs,
                  }) async =>
                      preview,
                  onCommitImport: (_) async => _makeVideo(
                    id: 'demo_adult',
                    name: '本机预览',
                    nsfw: true,
                  ),
                  onImported: (_) {},
                ),
              ),
            );

        await tester.pumpWidget(buildPanel(false));
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://demo.test/demo.zip',
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('guoapp_preview_lang_badge')),
          findsOneWidget,
        );
        expect(find.text('日本語'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_blocked_banner')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('guoapp_import_confirm_btn')),
              )
              .onPressed,
          isNull,
        );
        // Strict dual gate: NO 18+ capsule when showNsfw == false
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_badge')),
          findsNothing,
        );
        expect(find.text('18+'), findsNothing);

        // Flip showNsfw=true -> 18+ capsule renders and confirm button unlocks
        await tester.pumpWidget(buildPanel(true));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_badge')),
          findsOneWidget,
        );
        expect(find.text('18+'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('guoapp_import_confirm_btn')),
              )
              .onPressed,
          isNotNull,
        );
      },
    );
  });
}
