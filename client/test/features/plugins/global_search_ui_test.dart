import 'dart:async';

import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/global_search_page.dart';
import 'package:cadence_client/features/plugins/widgets/plugin_network_image.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repoUrl = 'https://search.cadence.test/index.v2.json';

PluginManifest _plugin({
  required String id,
  required String name,
  String type = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
}) =>
    PluginManifest(
      id: id,
      name: name,
      version: '1.0.0',
      type: type,
      repoUrl: _repoUrl,
      schemaVersion: 2,
      lang: lang,
      nsfw: nsfw,
      contentWarning: nsfw ? 'nsfw' : 'safe',
      capabilities: type == 'comic'
          ? const ['popular', 'latest', 'search', 'detail', 'pages']
          : const ['popular', 'latest', 'search', 'detail', 'streams'],
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('GlobalSearchPage carousels, filters, retry & cancellation', () {
    testWidgets(
      'renders per-source horizontal poster carousels, linear progress bar, pinned priority, only-has-results collapse & source header tap',
      (tester) async {
        final comicA = _plugin(id: 'comic_a', name: '国漫源甲', lang: 'zh-Hans');
        final comicPinned =
            _plugin(id: 'comic_pin', name: '置顶漫源', lang: 'zh-Hans');
        final comicEmpty = _plugin(id: 'comic_empty', name: '空结果源', lang: 'en');
        final videoSrc = _plugin(
          id: 'video_v1',
          name: '高清影视源',
          type: 'video',
          lang: 'zh',
        );

        final gateA = Completer<MediaPageResult>();
        final coverTransform = PluginImageTransform.fromJson({
          'type': 'stripMap',
          'axis': 'vertical',
          'strips': [
            [0, 1, 1],
          ],
        });

        final hub = PluginHubController(
          onListCatalogPlugins: () async =>
              [comicA, comicPinned, comicEmpty, videoSrc],
          onListInstalledPlugins: () async =>
              [comicA, comicPinned, comicEmpty, videoSrc],
          onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
            if (plugin.id == 'comic_a') return gateA.future;
            if (plugin.id == 'comic_pin') {
              return MediaPageResult(
                items: [
                  MediaSearchItem(
                    mediaId: 'pin_1',
                    title: '置顶命中漫画',
                    cover: 'https://img.cadence.test/pin1.png',
                    remark: '更新至120话',
                    coverHeaders: const {'X-Private': 'secret-token'},
                    coverTransform: coverTransform,
                  ),
                ],
                hasNextPage: true,
              );
            }
            if (plugin.id == 'comic_empty') {
              return const MediaPageResult(items: [], hasNextPage: false);
            }
            return MediaPageResult(
              items: [
                MediaSearchItem(
                  mediaId: 'vid_1',
                  title: '命中剧集 $keyword',
                  cover: 'https://vid.cadence.test/v1.jpg',
                  remark: '全12集',
                ),
              ],
              hasNextPage: false,
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
        await hub.togglePluginPin(comicPinned);

        final openedComics = <ComicShelfEntry>[];
        final openedSourceSearches = <(PluginManifest, String)>[];

        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: GlobalSearchPage(
              pluginHub: hub,
              initialQuery: '海贼',
              onPlayEpisode: (_, __) {},
              onOpenComicDetail: openedComics.add,
              onOpenSourceSearch: (plugin, query) =>
                  openedSourceSearches.add((plugin, query)),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        // Linear progress bar visible while comic_a is still in flight
        expect(
          find.byKey(const ValueKey('global_search_progress_bar')),
          findsOneWidget,
        );

        // Complete comic_a
        gateA.complete(
          const MediaPageResult(
            items: [
              MediaSearchItem(
                mediaId: 'a_1',
                title: '源甲作品',
                cover: 'https://img.cadence.test/a1.png',
              ),
            ],
            hasNextPage: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('global_search_progress_bar')),
          findsNothing,
        );
        expect(find.textContaining('片源'), findsNothing);
        expect(find.textContaining('同看'), findsNothing);

        // Pinned source with results renders above non-pinned sources
        final pinnedRect = tester.getRect(
          find.byKey(ValueKey('global_search_source_$_repoUrl::comic_pin')),
        );
        final aRect = tester.getRect(
          find.byKey(ValueKey('global_search_source_$_repoUrl::comic_a')),
        );
        expect(pinnedRect.top, lessThan(aRect.top));

        // All poster images use PluginNetworkImage
        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images, isNotEmpty);
        for (final img in images) {
          expect(img.image, isA<PluginNetworkImage>());
        }

        // Scroll down to verify empty source is present, then toggle "仅显示有结果" -> collapses
        final emptySourceFinder = find.byKey(
          ValueKey('global_search_source_$_repoUrl::comic_empty'),
        );
        await tester.scrollUntilVisible(
          emptySourceFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(emptySourceFinder, findsOneWidget);

        // Scroll back to top so filter chips and pinned source are in view
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, 600),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('global_search_only_results_chip')),
        );
        await tester.pumpAndSettle();
        expect(emptySourceFinder, findsNothing);

        // Tap comic card -> passes coverHeaders & coverTransform intact
        await tester.tap(
          find.byKey(ValueKey('global_search_card_$_repoUrl::comic_pin::pin_1')),
        );
        await tester.pumpAndSettle();
        expect(openedComics, hasLength(1));
        expect(openedComics.single.coverHeaders, {'X-Private': 'secret-token'});
        expect(openedComics.single.coverTransform, coverTransform);

        // Tap source header -> delegates to onOpenSourceSearch & records lastUsed
        await tester.tap(
          find.byKey(ValueKey('global_search_source_header_$_repoUrl::comic_pin')),
        );
        await tester.pumpAndSettle();
        expect(openedSourceSearches, hasLength(1));
        expect(openedSourceSearches.single.$1.id, 'comic_pin');
        expect(openedSourceSearches.single.$2, '海贼');
        expect(hub.lastUsedVisibleSource?.id, 'comic_pin');

        // Scope filter "仅置顶" restricts results strictly to pinned source
        await tester.tap(
          find.byKey(const ValueKey('global_search_scope_pinned')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('global_search_source_$_repoUrl::comic_pin')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('global_search_source_$_repoUrl::video_v1')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'displays sanitized error and supports single-source retry without re-querying healthy sources',
      (tester) async {
        final okSrc = _plugin(id: 'ok_src', name: '健康漫源');
        final flakySrc = _plugin(id: 'flaky_src', name: '波动漫源');
        var okCalls = 0;
        var flakyCalls = 0;

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [okSrc, flakySrc],
          onListInstalledPlugins: () async => [okSrc, flakySrc],
          onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
            if (plugin.id == 'ok_src') {
              okCalls++;
              return const MediaPageResult(
                items: [
                  MediaSearchItem(
                    mediaId: 'ok_1',
                    title: '健康命中',
                    cover: '',
                  ),
                ],
                hasNextPage: false,
              );
            }
            flakyCalls++;
            if (flakyCalls == 1) {
              throw DioException(
                requestOptions: RequestOptions(
                  path: 'https://secret-internal.test/api?token=TOP_SECRET_999',
                ),
                type: DioExceptionType.connectionTimeout,
              );
            }
            return const MediaPageResult(
              items: [
                MediaSearchItem(
                  mediaId: 'flaky_recovered',
                  title: '重试恢复作品',
                  cover: '',
                ),
              ],
              hasNextPage: false,
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);

        await tester.binding.setSurfaceSize(const Size(900, 760));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: GlobalSearchPage(
              pluginHub: hub,
              initialQuery: '火影',
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(okCalls, 1);
        expect(flakyCalls, 1);
        expect(find.text('健康命中'), findsOneWidget);
        // Raw secret URL / token MUST NOT leak into error banner
        expect(find.textContaining('TOP_SECRET_999'), findsNothing);
        expect(find.textContaining('secret-internal.test'), findsNothing);
        expect(
          find.byKey(ValueKey('global_search_source_retry_$_repoUrl::flaky_src')),
          findsOneWidget,
        );

        // Tap single-source retry -> ONLY flakySrc runs again
        await tester.tap(
          find.byKey(ValueKey('global_search_source_retry_$_repoUrl::flaky_src')),
        );
        await tester.pumpAndSettle();

        expect(okCalls, 1);
        expect(flakyCalls, 2);
        expect(find.text('重试恢复作品'), findsOneWidget);
        expect(
          find.byKey(ValueKey('global_search_source_retry_$_repoUrl::flaky_src')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'cancels in-flight CancelTokens on exit & hides NSFW / revoked sources immediately',
      (tester) async {
        final safeSrc = _plugin(id: 'safe_src', name: '常规漫源');
        final adultSrc = _plugin(id: 'adult_src', name: '成人漫源', nsfw: true);
        final tokens = <CancelToken>[];
        final pending = Completer<MediaPageResult>();

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [safeSrc, adultSrc],
          onListInstalledPlugins: () async => [safeSrc, adultSrc],
          onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async {
            if (cancelToken != null) tokens.add(cancelToken);
            if (keyword == 'hang') return pending.future;
            return MediaPageResult(
              items: [
                MediaSearchItem(
                  mediaId: '${plugin.id}_1',
                  title: '${plugin.name}结果',
                  cover: '',
                ),
              ],
              hasNextPage: false,
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);

        // 1. Default showNsfw == false: adult source NEVER queried or displayed
        await tester.binding.setSurfaceSize(const Size(900, 760));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: GlobalSearchPage(
              pluginHub: hub,
              initialQuery: '冒险',
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('常规漫源结果'), findsOneWidget);
        expect(find.text('成人漫源结果'), findsNothing);
        final adultBadge = find
            .byKey(const ValueKey('ext_badge_18plus_gs_$_repoUrl::adult_src'));
        expect(adultBadge, findsNothing);

        // 2. Enable NSFW, re-search -> adult source appears; disable NSFW -> immediately vanishes
        hub.showNsfw = true;
        await tester.enterText(
          find.byKey(const ValueKey('plugin_hub_search_input')),
          '冒险2',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('成人漫源结果'), findsOneWidget);
        expect(adultBadge, findsOneWidget);
        expect(find.text('18+'), findsOneWidget);

        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.text('成人漫源结果'), findsNothing);
        expect(adultBadge, findsNothing);

        hub.showNsfw = true;
        tokens.clear();
        await tester.enterText(
            find.byKey(const ValueKey('plugin_hub_search_input')), 'hang');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(tokens, hasLength(2));
        expect(adultBadge, findsOneWidget);
        hub.showNsfw = false;
        expect(tokens.every((token) => token.isCancelled), isTrue);
        await tester.pump();
        expect(adultBadge, findsNothing);
        expect(find.text('成人漫源'), findsNothing);

        // 3. Start hanging search -> dispose page -> CancelToken cancelled immediately
        tokens.clear();
        await tester.enterText(
          find.byKey(const ValueKey('plugin_hub_search_input')),
          'hang',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        expect(tokens, isNotEmpty);
        expect(tokens.every((t) => !t.isCancelled), isTrue);

        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump();
        expect(tokens.every((t) => t.isCancelled), isTrue);
      },
    );

    testWidgets(
      'video detail fallback inherits coverTransform & coverHeaders on same origin and clears across origins',
      (tester) async {
        const vidSrc = PluginManifest(
          id: 'vid_t',
          name: '测试影视源',
          type: 'video',
          version: '1.0',
          schemaVersion: 2,
          repoUrl: _repoUrl,
          lang: 'ja',
          engine: 'guoapp',
          nsfw: true,
        );
        final transform = PluginImageTransform.fromJson({
          'type': 'stripMap',
          'axis': 'vertical',
          'strips': [
            [0, 1, 1],
          ],
        });
        var detailCoverUrl = 'https://img.cadence.test/detail_same_origin.png';
        var explicitCover = false;

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [vidSrc],
          onListInstalledPlugins: () async => [vidSrc],
          onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async =>
              MediaPageResult(
            items: [
              MediaSearchItem(
                mediaId: 'v_same',
                title: '同源测试影片',
                cover: 'https://img.cadence.test/list_cover.png',
                coverHeaders: const {'X-Private': 'list-token'},
                coverTransform: transform,
              ),
            ],
            hasNextPage: false,
          ),
          onGetDetail: (plugin, mediaId) async => MediaDetail(
            title: '同源测试影片',
            cover: detailCoverUrl,
            coverHeaders: explicitCover
                ? const {'Referer': 'https://other-cdn.cadence.test/'}
                : const {},
            coverTransform: explicitCover ? transform : null,
            year: '2024',
            tags: const ['科幻'],
            desc: '简介',
            lines: const [
              PlayLine(
                name: '默认线路',
                episodes: [EpisodeItem(epId: 'ep1', title: '第1集')],
              ),
            ],
          ),
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);

        await tester.binding.setSurfaceSize(const Size(1000, 760));
        hub.showNsfw = true;
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: GlobalSearchPage(
              pluginHub: hub,
              initialQuery: '测试',
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Same-origin detail cover -> inherits coverHeaders & coverTransform
        expect(find.byKey(const ValueKey('ext_badge_lang_gs_$_repoUrl::vid_t')),
            findsOneWidget);
        expect(find.text('日本語'), findsOneWidget);
        expect(find.text('18+'), findsOneWidget);
        await tester.tap(
          find.byKey(ValueKey('global_search_card_$_repoUrl::vid_t::v_same')),
        );
        await tester.pumpAndSettle();
        final sameDetail =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
        expect(sameDetail.item.coverHeaders, {'X-Private': 'list-token'});
        expect(sameDetail.item.coverTransform, transform);

        // Pop back and switch detail cover to a different origin -> clears inherited headers/transform
        Navigator.of(tester.element(find.byType(VideoDetailPage))).pop();
        await tester.pumpAndSettle();
        detailCoverUrl = 'https://other-cdn.cadence.test/cross_origin.png';

        await tester.tap(
          find.byKey(ValueKey('global_search_card_$_repoUrl::vid_t::v_same')),
        );
        await tester.pumpAndSettle();
        final crossDetail =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
        expect(crossDetail.item.coverHeaders, isEmpty);
        expect(crossDetail.item.coverTransform, isNull);

        Navigator.of(tester.element(find.byType(VideoDetailPage))).pop();
        await tester.pumpAndSettle();
        explicitCover = true;
        await tester.tap(find.byKey(
            const ValueKey('global_search_card_$_repoUrl::vid_t::v_same')));
        await tester.pumpAndSettle();
        final item =
            tester.widget<VideoDetailPage>(find.byType(VideoDetailPage)).item;
        expect(
            item.coverHeaders, {'Referer': 'https://other-cdn.cadence.test/'});
        expect(item.coverTransform, transform);
        expect(item.year, '2024');
        expect(item.tags, ['科幻']);
        expect(item.sourceLang, 'ja');
        expect(item.sourceIsAdult, isTrue);
        await tester.tap(find.byKey(const ValueKey('video_detail_source_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('video_source_sheet_scroll')),
            findsOneWidget);
        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('video_source_sheet_scroll')),
            findsNothing);
        expect(find.byType(VideoDetailPage), findsNothing);
        expect(find.text('测试影视源'), findsNothing);
        expect(find.text('18+'), findsNothing);
      },
    );
  });

  group('GlobalSearchPage multi-viewport, themes & <260x120 guard', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final viewport in const [
        (name: 'mobile_portrait_48dp_nav', size: Size(390, 844), navPad: 48.0),
        (name: 'mobile_landscape', size: Size(844, 390), navPad: 0.0),
        (name: 'tablet', size: Size(768, 1024), navPad: 0.0),
        (name: 'desktop_wide', size: Size(1280, 800), navPad: 0.0),
      ]) {
        testWidgets(
          'renders cleanly with zero overflow (${brightness.name}, ${viewport.name})',
          (tester) async {
            final src = _plugin(
                id: 'src_v', name: '超长名称跨语言漫画源样本', lang: 'en', nsfw: true);
            final hub = PluginHubController(
              onListCatalogPlugins: () async => [src],
              onListInstalledPlugins: () async => [src],
              onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) async =>
                  const MediaPageResult(
                items: [
                  MediaSearchItem(mediaId: 'm1', title: '测试标题', cover: ''),
                ],
                hasNextPage: false,
              ),
            );
            addTearDown(hub.dispose);
            await hub.loadSavedRepositories();
            hub.showNsfw = true;
            await hub.togglePluginPin(src);

            await tester.binding.setSurfaceSize(viewport.size);
            addTearDown(() => tester.binding.setSurfaceSize(null));

            await tester.pumpWidget(
              MaterialApp(
                theme: brightness == Brightness.dark
                    ? buildCadenceDarkTheme(SessionMode.solo)
                    : buildCadenceLightTheme(SessionMode.solo),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport.size,
                    viewPadding: EdgeInsets.only(bottom: viewport.navPad),
                    viewInsets: EdgeInsets.only(
                        bottom: viewport.size.height == 390 ? 180 : 0),
                  ),
                  child: GlobalSearchPage(
                    pluginHub: hub,
                    initialQuery: '测试',
                    onPlayEpisode: (_, __) {},
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
                find.byKey(
                    const ValueKey('ext_badge_lang_gs_$_repoUrl::src_v')),
                findsOneWidget);
            expect(
                find.byKey(
                    const ValueKey('ext_badge_18plus_gs_$_repoUrl::src_v')),
                findsOneWidget);
            expect(find.text('English'), findsNWidgets(2));
            if (viewport.size.height >= 760) {
              expect(
                  find.byKey(
                      const ValueKey('ext_badge_lang_gs_::mock_vod_demo')),
                  findsOneWidget);
              expect(find.text('多语言'), findsNWidgets(2));
            }
          },
        );
      }
    }

    testWidgets(
      'delays full Scaffold during 0x0 and 10x10 cold-start warmup and recovers at 390x844',
      (tester) async {
        final hub = PluginHubController();
        addTearDown(hub.dispose);

        for (final tiny in const [Size.zero, Size(10, 10)]) {
          await tester.binding.setSurfaceSize(tiny);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: GlobalSearchPage(
                pluginHub: hub,
                onPlayEpisode: (_, __) {},
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('global_search_page')),
            findsNothing,
          );
        }

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('global_search_page')),
          findsOneWidget,
        );
      },
    );
  });
}
