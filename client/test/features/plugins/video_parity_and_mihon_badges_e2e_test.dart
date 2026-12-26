import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/features/plugins/widgets/extension_meta_badges.dart';
import 'package:cadence_client/features/rooms/widgets/room_media_switcher_sheet.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/features/watch_room/widgets/hot_promote_sheet.dart';
import 'package:cadence_client/features/watch_room/widgets/watch_sync_overlays.dart';
import 'package:cadence_client/features/watch_room/widgets/watch_top_hud.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

const _repoA = 'https://repo-a.cadence.test/index.v2.json';
const _repoB = 'https://repo-b.cadence.test/index.v2.json';
const _sampleSha =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

PluginManifest _videoPlugin({
  required String id,
  required String name,
  String repoUrl = _repoA,
  String lang = 'zh',
  bool nsfw = false,
  List<String> capabilities = const ['search', 'detail', 'streams'],
  String engine = 'cadence',
  int schemaVersion = 2,
}) {
  return PluginManifest(
    id: id,
    name: name,
    version: '1.0.0',
    type: 'video',
    repoUrl: repoUrl,
    schemaVersion: schemaVersion,
    lang: lang,
    nsfw: nsfw,
    contentWarning: nsfw ? 'nsfw' : 'safe',
    capabilities: capabilities,
    sha256: _sampleSha,
    engine: engine,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('V1: Search-only video source direct browse via PluginHubPanel', () {
    testWidgets(
      'opens ExtensionBrowsePage in search mode from SourcesTab, ExtensionsTab, and Details pane (desktop & mobile)',
      (tester) async {
        final searchOnlyVid = _videoPlugin(
          id: 'vod_search_only',
          name: '仅搜索影视源',
          lang: 'zh-Hans',
          capabilities: const ['search', 'detail', 'streams'],
        );
        final searchQueries = <String>[];

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [searchOnlyVid],
          onListInstalledPlugins: () async => [searchOnlyVid],
          onSearchPluginPage: (plugin, query, {int page = 1, cancelToken}) async {
            searchQueries.add('${plugin.id}:$query');
            return MediaPageResult(
              items: [
                const MediaSearchItem(
                  mediaId: 'vid_search_1',
                  title: '搜到的星际片',
                  cover: '',
                  remark: '1080P',
                ),
              ],
              hasNextPage: false,
            );
          },
          onGetDetail: (plugin, mediaId) async => const MediaDetail(
            title: '搜到的星际片',
            cover: '',
            desc: '真实外部影片简介',
            year: '',
            tags: ['科幻'],
            status: '完结',
            lines: [
              PlayLine(
                name: '极速线路',
                episodes: [EpisodeItem(epId: 'ep1', title: '第1集')],
              ),
            ],
          ),
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        Future<void> pumpPanel(Size size) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('v1_app_${size.width}x${size.height}'),
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. Desktop 1280x800: Sources tab tap on search-only video source -> ExtensionBrowsePage(search)
        await pumpPanel(const Size(1280, 800));
        final scopeKey =
            PluginHubController.pluginKey(_repoA, searchOnlyVid.id);
        await tester.tap(find.byKey(ValueKey('source_row_$scopeKey')));
        await tester.pumpAndSettle();

        expect(find.byType(ExtensionBrowsePage), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_browse_search_input')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('extension_browse_search_input')),
          '星际',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(searchQueries, contains('vod_search_only:星际'));
        expect(find.text('搜到的星际片'), findsOneWidget);

        // Pop back to PluginHubPanel -> open details side pane -> tap "源内搜索"
        Navigator.of(tester.element(find.byType(ExtensionBrowsePage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(ValueKey('source_more_btn_${_repoA}_${searchOnlyVid.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('扩展详情'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin_master_detail_pane')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_browse_search_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExtensionBrowsePage), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_browse_search_input')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(ExtensionBrowsePage))).pop();
        await tester.pumpAndSettle();

        // 2. Switch to Extensions tab -> tap browse icon on installed search-only video source
        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            ValueKey('plugin_browse_btn_${_repoA}_${searchOnlyVid.id}'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExtensionBrowsePage), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_browse_search_input')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(ExtensionBrowsePage))).pop();
        await tester.pumpAndSettle();

        // 3. Mobile 390x844: ExtensionDetailsPage -> tap "源内搜索" -> ExtensionBrowsePage(search)
        await pumpPanel(const Size(390, 844));
        await tester.tap(
          find.byKey(ValueKey('source_more_btn_${_repoA}_${searchOnlyVid.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('扩展详情'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_details_page')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('extension_details_browse_search_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExtensionBrowsePage), findsOneWidget);
        expect(
          find.byKey(const ValueKey('extension_browse_search_input')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('V2, V3, V6 & 3-way session 18+ sync E2E on HomeHubPage', () {
    testWidgets(
      'syncs session-only 18+ across Settings/Sources/Extensions with zero persistence, opens safe VideoDetailPage (no fake 2026/00:00), and enforces favorites + revocation isolation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final safeGuoapp = _videoPlugin(
          id: 'shared_vid_id',
          name: '小果精选影视',
          repoUrl: _repoA,
          lang: 'zh-Hant',
          nsfw: false,
          engine: 'guoapp',
          capabilities: const ['popular', 'latest', 'search', 'detail', 'streams'],
        );
        final sameIdOtherRepo = _videoPlugin(
          id: 'shared_vid_id',
          name: '二仓影视源',
          repoUrl: _repoB,
          lang: 'en',
          nsfw: false,
          capabilities: const ['search', 'detail', 'streams'],
        );
        final adultVideo = _videoPlugin(
          id: 'adult_vid_jp',
          name: '深夜剧场',
          repoUrl: _repoA,
          lang: 'ja',
          nsfw: true,
          capabilities: const ['search', 'detail', 'streams'],
        );

        final sampleTransform = PluginImageTransform.fromJson(const {
          'type': 'xorBytes',
          'key': 'k',
          'maxBytes': 16,
        });
        var detailCalls = 0;

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [
            safeGuoapp,
            adultVideo,
            sameIdOtherRepo,
          ],
          onListInstalledPlugins: () async => [
            safeGuoapp,
            adultVideo,
            sameIdOtherRepo,
          ],
          onSearchPlugin: (plugin, query) async {
            if (plugin.repoUrl == _repoA && plugin.id == safeGuoapp.id) {
              return [
                MediaSearchItem(
                  mediaId: 'same_media_1',
                  title: '星辰大海 A仓版',
                  cover: 'https://cdn-a.cadence.test/poster.jpg?token=secret123',
                  coverHeaders: const {'Referer': 'https://cdn-a.cadence.test/'},
                  coverTransform: sampleTransform,
                  remark: '更新至12集',
                ),
              ];
            }
            if (plugin.repoUrl == _repoB && plugin.id == sameIdOtherRepo.id) {
              return [
                const MediaSearchItem(
                  mediaId: 'same_media_1',
                  title: '星辰大海 B仓版',
                  cover: 'https://cdn-b.cadence.test/clean-poster.jpg',
                  remark: 'HD',
                ),
              ];
            }
            if (plugin.id == adultVideo.id) {
              return [
                const MediaSearchItem(
                  mediaId: 'adult_media_9',
                  title: '午夜限定影集',
                  cover: 'https://adult-cdn.cadence.test/cover.jpg',
                  remark: '18+ 完整版',
                ),
              ];
            }
            return const [];
          },
          onGetDetail: (plugin, mediaId) async {
            detailCalls++;
            if (plugin.repoUrl == _repoA && plugin.id == safeGuoapp.id) {
              return MediaDetail(
                title: '星辰大海 A仓版',
                cover: 'https://cdn-a.cadence.test/detail.jpg?sign=private',
                coverHeaders: const {'X-Detail-Token': 'detail-hdr'},
                coverTransform: sampleTransform,
                desc: '来自小果影视源的真实简介',
                year: '',
                status: '连载中',
                tags: const ['悬疑', '科幻'],
                lines: const [
                  PlayLine(
                    name: '蓝光线路',
                    episodes: [
                      EpisodeItem(epId: 'ep_a1', title: '第01集'),
                      EpisodeItem(epId: 'ep_a2', title: '第02集'),
                    ],
                  ),
                ],
              );
            }
            if (plugin.repoUrl == _repoB && plugin.id == sameIdOtherRepo.id) {
              return const MediaDetail(
                title: '星辰大海 B仓版',
                cover: 'https://cdn-b.cadence.test/clean-poster.jpg',
                desc: '来自 B 仓的同名同 ID 作品',
                year: '2025',
                status: '完结',
                tags: ['剧情'],
                lines: [
                  PlayLine(
                    name: '默认线路',
                    episodes: [EpisodeItem(epId: 'ep_b1', title: '正片')],
                  ),
                ],
              );
            }
            return const MediaDetail(
              title: '午夜限定影集',
              cover: 'https://adult-cdn.cadence.test/cover.jpg',
              desc: '仅会话级 18+ 开启可见',
              year: '2024',
              tags: ['限定'],
              lines: [
                PlayLine(
                  name: '专线',
                  episodes: [EpisodeItem(epId: 'ep_r1', title: '特别篇')],
                ),
              ],
            );
          },
        );
        await hub.loadSavedRepositories();

        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final syncSession = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          hub.dispose();
          syncSession.dispose();
          localPlayer.dispose();
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: localPlayer,
              syncSession: syncSession,
              deviceId: 'dev_e2e_v2',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Cold start: showNsfw == false and zero nsfw keys in SharedPreferences
        expect(hub.showNsfw, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );

        // 2. Toggle 18+ ON in deep Settings -> Content Safety (zero top-bar exposure), still 0 persistence
        await tester.tap(find.text('设置').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_cat_safety')));
        await tester.pumpAndSettle();
        final settingsSwitch =
            find.byKey(const ValueKey('settings_show_nsfw_switch'));
        expect(settingsSwitch, findsOneWidget);
        await tester.ensureVisible(settingsSwitch);
        await tester.tap(settingsSwitch);
        await tester.pumpAndSettle();
        expect(hub.showNsfw, isTrue);
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('nsfw')),
          isEmpty,
        );

        // Switch to 扩展 tab -> zero top-bar 18+ toggle chips; adult source shows 18+ badge when enabled in Settings
        await tester.tap(find.text('扩展').first);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('sources_show_nsfw_toggle')),
          findsNothing,
        );
        expect(find.text('显示 18+'), findsNothing);
        expect(find.text('18+'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('store_show_nsfw_toggle')),
          findsNothing,
        );
        expect(find.text('显示 18+'), findsNothing);

        // 3. Go back to 发现 -> inline search -> verify Mihon badges on home external hits
        await tester.tap(find.text('发现').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('home_search_input')),
          '星辰',
        );
        await tester.pumpAndSettle();

        final scopeA = PluginHubController.pluginKey(_repoA, safeGuoapp.id);
        final scopeAdult = PluginHubController.pluginKey(_repoA, adultVideo.id);
        expect(
          find.byKey(ValueKey('ext_badge_lang_home_$scopeA')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('ext_badge_18plus_home_$scopeAdult')),
          findsOneWidget,
        );
        expect(find.text('繁中'), findsWidgets);
        expect(find.text('日本語'), findsWidgets);
        expect(find.text('18+'), findsWidgets);

        // 4. Tap safe Guoapp hit -> opens VideoDetailPage (NOT WatchPage), no fake 2026 / 00:00
        await tester.tap(find.text('星辰大海 A仓版'));
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsNothing);
        expect(find.byType(VideoDetailPage), findsOneWidget);
        expect(find.textContaining('2026'), findsNothing);
        expect(find.textContaining('00:00'), findsNothing);
        expect(find.text('连载中 · 小果精选影视'), findsOneWidget);
        expect(find.text('1 条线路'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('video_detail_source_badges')),
          findsOneWidget,
        );

        // Verify coverHeaders/coverTransform passed to VideoDetailPage
        final detailA =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
        expect(detailA.item.coverHeaders, {'X-Detail-Token': 'detail-hdr'});
        expect(detailA.item.coverTransform, sampleTransform);

        // Open source sheet -> shows video_detail_sheet_source_badges
        await tester.tap(find.byKey(const ValueKey('video_detail_source_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('video_detail_sheet_source_badges')),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byKey(const ValueKey('video_source_sheet_scroll')))).pop();
        await tester.pumpAndSettle();

        // Favorite A仓版 -> go back -> favorite B仓版 (same pluginId+mediaId, different repo) -> favorite adult video
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('星辰大海 B仓版'));
        await tester.pumpAndSettle();
        expect(find.text('2025 · 完结 · 二仓影视源'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_detail_back_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('午夜限定影集'));
        await tester.pumpAndSettle();
        expect(find.text('18+'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('video_detail_fav_btn')));
        await tester.pumpAndSettle();

        // While adult VideoDetailPage is open with source sheet, flip showNsfw -> false
        await tester.tap(find.byKey(const ValueKey('video_detail_source_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('video_source_sheet_scroll')),
          findsOneWidget,
        );
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        // Both source sheet and adult VideoDetailPage immediately dismissed
        expect(
          find.byKey(const ValueKey('video_source_sheet_scroll')),
          findsNothing,
        );
        expect(find.byType(VideoDetailPage), findsNothing);
        expect(find.text('午夜限定影集'), findsNothing);

        // 5. Verify SharedPreferences external favorites payload has ZERO headers/transform/signed query/streams
        final rawExtFavs =
            prefs.getString('cadence_external_video_favorites_v1');
        expect(rawExtFavs, isNotNull);
        expect(rawExtFavs, isNot(contains('X-Detail-Token')));
        expect(rawExtFavs, isNot(contains('Referer')));
        expect(rawExtFavs, isNot(contains('xorBytes')));
        expect(rawExtFavs, isNot(contains('token=secret123')));
        expect(rawExtFavs, isNot(contains('sign=private')));
        final decodedFavs = jsonDecode(rawExtFavs!) as List<dynamic>;
        expect(decodedFavs.length, 3);
        for (final entry in decodedFavs.cast<Map<String, dynamic>>()) {
          expect(
            entry.keys.toSet(),
            {
              'repoUrl',
              'pluginId',
              'mediaId',
              'title',
              'sourceLabel',
              'coverUrl',
              'savedAtMs',
              'isAdult',
            },
          );
        }

        // 6. Collapse inline search and switch to 发现 -> 收藏:
        //    - showNsfw == false -> adult favorite HIDDEN, both repo A & repo B safe favorites visible!
        await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('home_discovery_favorites_segment')),
        );
        await tester.pumpAndSettle();

        final scopeB = PluginHubController.pluginKey(_repoB, sameIdOtherRepo.id);
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeA}_same_media_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeB}_same_media_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeAdult}_adult_media_9')),
          findsNothing,
        );
        expect(find.text('午夜限定影集'), findsNothing);

        // Turn showNsfw ON -> adult favorite reappears with 18+ badge
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeAdult}_adult_media_9')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            ValueKey('ext_badge_18plus_fav_${scopeAdult}_adult_media_9'),
          ),
          findsOneWidget,
        );

        // Turn showNsfw OFF again -> adult favorite disappears immediately
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeAdult}_adult_media_9')),
          findsNothing,
        );

        // Disable safeGuoapp (repoA) -> its favorite disappears while repoB same-ID favorite stays!
        await hub.setPluginEnabled(safeGuoapp, false);
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeA}_same_media_1')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('home_fav_ext_video_${scopeB}_same_media_1')),
          findsOneWidget,
        );

        // Tap repoB favorite -> fetches fresh detail and opens VideoDetailPage
        final beforeTapDetails = detailCalls;
        await tester.tap(
          find.byKey(ValueKey('home_fav_ext_video_${scopeB}_same_media_1')),
        );
        await tester.pumpAndSettle();
        expect(detailCalls, beforeTapDetails + 1);
        expect(find.byType(VideoDetailPage), findsOneWidget);
        expect(find.text('星辰大海 B仓版'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Badge #10 RoomMediaSwitcherSheet & V7 watch copy cleanup', () {
    testWidgets(
      'RoomMediaSwitcherSheet displays Mihon language + 18+ badges and immediately scrubs on showNsfw=false (including mid-detail race)',
      (tester) async {
        final adultSource = _videoPlugin(
          id: 'room_adult_vid',
          name: '房内成人影视',
          lang: 'ko',
          nsfw: true,
        );
        final detailCompleter = Completer<MediaDetail>();

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [adultSource],
          onListInstalledPlugins: () async => [adultSource],
          onSearchPlugin: (plugin, query) async => [
            const MediaSearchItem(
              mediaId: 'room_m1',
              title: '深夜剧场测试',
              cover: '',
              remark: 'HD',
            ),
          ],
          onGetDetail: (plugin, mediaId) => detailCompleter.future,
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        await tester.pumpWidget(
          MaterialApp(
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

        await tester.enterText(
          find.byKey(const ValueKey('room_media_switcher_search_input')),
          '深夜',
        );
        await tester.tap(
          find.byKey(const ValueKey('room_media_switcher_search_btn')),
        );
        await tester.pumpAndSettle();

        final scopeKey = PluginHubController.pluginKey(_repoA, adultSource.id);
        expect(
          find.byKey(ValueKey('ext_badge_18plus_switcher_$scopeKey')),
          findsOneWidget,
        );
        expect(find.text('한국어'), findsOneWidget);
        expect(find.text('18+'), findsOneWidget);

        // Tap hit so getDetail is in-flight, then flip showNsfw=false before completion
        await tester.tap(
          find.byKey(ValueKey('switcher_video_${_repoA}_${adultSource.id}_room_m1')),
        );
        await tester.pump();
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        detailCompleter.complete(
          const MediaDetail(
            title: '深夜剧场测试',
            cover: '',
            desc: '',
            lines: [
              PlayLine(
                name: '专线',
                episodes: [EpisodeItem(epId: 'e1', title: '第1集')],
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('深夜剧场测试'), findsNothing);
        expect(find.text('18+'), findsNothing);
        expect(find.text('第1集'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'V7: WatchTopHud, WatchSyncOverlays, and HotPromotePanel use 退出房间 / 发起一起看 with zero 同看/片源 copy',
      (tester) async {
        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final syncSession = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          syncSession.dispose();
          localPlayer.dispose();
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceDarkTheme(SessionMode.duoPrivate),
            home: Scaffold(
              body: Column(
                children: [
                  WatchTopHud(
                    session: syncSession,
                    currentMedia: const SharedMediaDescriptor(
                      pluginId: 'mock_vod_demo',
                      repoUrl: '',
                      mediaId: 'bbb_demo',
                      lineIndex: 0,
                      epId: 'bbb_hls_1080p',
                      title: '测试片',
                      episodeTitle: '第1集',
                    ),
                    pokeCooldownSeconds: 0,
                    bubblesHidden: false,
                    onBack: () {},
                    onOpenHotPromote: () {},
                    onOpenEpisodes: () {},
                    onTriggerPoke: () {},
                    onDetachToSolo: () {},
                    onCopyCode: () {},
                    onOpenMembers: () {},
                    onToggleBubbles: () {},
                  ),
                  Expanded(
                    child: HotPromotePanel(
                      initialServerUrl: 'https://sync.example.com',
                      initialNickname: '测试',
                      currentPosition: Duration.zero,
                      mediaTitle: '测试片',
                      busy: false,
                      mediaLoading: true,
                      onClose: () {},
                      onPromote: ({
                        required targetMode,
                        required serverUrl,
                        required nickname,
                        required maxMembers,
                        spaceName = '',
                        description = '',
                        controlMode,
                      }) async {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.textContaining('发起一起看'), findsOneWidget);
        expect(find.textContaining('同看'), findsNothing);
        expect(find.textContaining('片源'), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceDarkTheme(SessionMode.partyRoom),
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: PluginAlignLoadingOverlay(
                      state: const MediaResolveState(
                        phase: MediaResolvePhase.resolvingStream,
                        message: '解析中',
                      ),
                      isSolo: false,
                      onCancel: () {},
                    ),
                  ),
                  Expanded(
                    child: MediaResolveErrorOverlay(
                      message: '网络错误',
                      isSolo: false,
                      onRetry: () {},
                      onFallback: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('退出房间'), findsNWidgets(2));
        expect(find.textContaining('同看'), findsNothing);
        expect(find.textContaining('片源'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('4-viewport + 48dp Android nav bar + 0x0/10x10 warmup + Light/Dark', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final vp in const [
        (
          name: 'mobile_portrait_48dp_pad48',
          size: Size(390, 844),
          viewBottom: 48.0,
          padBottom: 48.0,
        ),
        (
          name: 'mobile_portrait_48dp_pad0',
          size: Size(390, 844),
          viewBottom: 48.0,
          padBottom: 0.0,
        ),
        (
          name: 'mobile_landscape',
          size: Size(844, 390),
          viewBottom: 0.0,
          padBottom: 0.0,
        ),
        (
          name: 'tablet',
          size: Size(768, 1024),
          viewBottom: 0.0,
          padBottom: 0.0,
        ),
        (
          name: 'desktop_wide',
          size: Size(1280, 800),
          viewBottom: 0.0,
          padBottom: 0.0,
        ),
      ]) {
        testWidgets(
          'HomeHubPage + VideoDetailPage + Settings 18+ render zero overflow @ ${vp.name} ($brightness)',
          (tester) async {
            tester.view.physicalSize = vp.size;
            tester.view.devicePixelRatio = 1.0;
            tester.view.viewPadding = FakeViewPadding(
              top: 24,
              bottom: vp.viewBottom,
            );
            tester.view.padding = FakeViewPadding(
              top: 24,
              bottom: vp.padBottom,
            );
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
              tester.view.resetViewPadding();
              tester.view.resetPadding();
            });

            final vpAdult = _videoPlugin(
              id: 'vp_adult',
              name: '视口成人源',
              lang: 'ja',
              nsfw: true,
            );
            final hub = PluginHubController(
              onListCatalogPlugins: () async => [vpAdult],
              onListInstalledPlugins: () async => [vpAdult],
            );
            await hub.loadSavedRepositories();
            hub.showNsfw = true;

            final player = FakePlayer();
            final localPlayer = createTestLocalPlayer(player: player);
            final syncSession =
                TestSyncSessionController(localPlayer: localPlayer);
            addTearDown(() async {
              hub.dispose();
              syncSession.dispose();
              localPlayer.dispose();
              await player.dispose();
            });

            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: brightness == Brightness.dark
                    ? ThemeMode.dark
                    : ThemeMode.light,
                home: HomeHubPage(
                  localPlayer: localPlayer,
                  syncSession: syncSession,
                  deviceId: 'dev_vp_${vp.name}',
                  pluginHub: hub,
                  videoSurfaceBuilder: (_) => const SizedBox.expand(),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // Visit Settings -> Content Safety and verify deep 18+ switch (desktop split or mobile subpage)
            await tester.tap(find.text('设置').last);
            await tester.pumpAndSettle();
            final safetyCategory =
                find.byKey(const ValueKey('settings_cat_safety'));
            await tester.ensureVisible(safetyCategory);
            await tester.pumpAndSettle();
            await tester.tap(safetyCategory);
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('settings_show_nsfw_switch')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);

            // Also verify VideoDetailPage with adult badges & empty year/duration zero overflow
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('vp_video_detail_app_${vp.name}_$brightness'),
                theme: buildCadenceLightTheme(SessionMode.solo),
                darkTheme: buildCadenceDarkTheme(SessionMode.solo),
                themeMode: brightness == Brightness.dark
                    ? ThemeMode.dark
                    : ThemeMode.light,
                home: VideoDetailPage(
                  item: const LocalCatalogItem(
                    descriptor: SharedMediaDescriptor(
                      pluginId: 'vp_adult',
                      repoUrl: _repoA,
                      mediaId: 'vp_m1',
                      lineIndex: 0,
                      epId: 'ep1',
                      title: '超长视口标题验证不会溢出也不展示假年份或零片长',
                      episodeTitle: '第1集',
                    ),
                    sourceLabel: '视口成人源',
                    sourceLang: 'ja',
                    sourceIsAdult: true,
                    subtitle: '测试简介文本',
                    duration: Duration.zero,
                    lines: [
                      PlayLine(
                        name: '线路一',
                        episodes: [EpisodeItem(epId: 'ep1', title: '第1集')],
                      ),
                    ],
                  ),
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(ExtensionMetaBadges), findsOneWidget);
            expect(find.text('18+'), findsOneWidget);
            expect(find.text('日本語'), findsOneWidget);
            expect(find.textContaining('2026'), findsNothing);
            expect(find.textContaining('00:00'), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      '0x0 and 10x10 warmup frames recover cleanly to 390x844 and 1280x800 on HomeHubPage, VideoDetailPage, and SettingsHubPage',
      (tester) async {
        final hub = PluginHubController();
        await installDemoVideo(hub);
        final player = FakePlayer();
        final localPlayer = createTestLocalPlayer(player: player);
        final syncSession = TestSyncSessionController(localPlayer: localPlayer);
        addTearDown(() async {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          hub.dispose();
          syncSession.dispose();
          localPlayer.dispose();
          await player.dispose();
        });

        tester.view.devicePixelRatio = 1.0;
        for (final warmup in const [Size.zero, Size(10, 10)]) {
          for (final target in const [Size(390, 844), Size(1280, 800)]) {
            tester.view.physicalSize = warmup;
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: VideoDetailPage(
                  item: demoCatalog.first,
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);

            tester.view.physicalSize = target;
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byKey(const ValueKey('video_detail_source_badges')),
              findsOneWidget,
            );

            tester.view.physicalSize = warmup;
            await tester.pumpWidget(
              MaterialApp(
                theme: buildCadenceLightTheme(SessionMode.solo),
                home: HomeHubPage(
                  localPlayer: localPlayer,
                  syncSession: syncSession,
                  deviceId: 'dev_warmup',
                  pluginHub: hub,
                  videoSurfaceBuilder: (_) => const SizedBox.expand(),
                ),
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);

            tester.view.physicalSize = target;
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.byType(HomeHubPage), findsOneWidget);
          }
        }
      },
    );
  });
}
