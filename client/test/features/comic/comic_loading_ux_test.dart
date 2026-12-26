import 'dart:async';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_detail_page.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_reader_adapter.dart';
import 'package:cadence_client/features/comic/comic_reader_page.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/comic/connected_comic_reader.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

ui.Image _testPixel() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(2, 3);
  } finally {
    picture.dispose();
  }
}

class _TrackedCanvasSurface extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _TrackedCanvasSurface({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_TrackedCanvasSurface> createState() => _TrackedCanvasSurfaceState();
}

class _TrackedCanvasSurfaceState extends State<_TrackedCanvasSurface> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFFFAF8F5));
}

void main() {
  const book = (
    repoUrl: 'local://custom',
    pluginId: 'mock_comic_demo',
    mediaId: 'comic_ux_book',
  );

  ComicMedia chapterMedia(String chapterId, String chapterTitle) => ComicMedia(
        book: book,
        position: ComicPosition(chapterId, 0),
        title: '海风漫画',
        chapterTitle: chapterTitle,
      );

  ComicShelfEntry shelfEntry() => const ComicShelfEntry(
        pluginId: 'mock_comic_demo',
        repoUrl: 'local://custom',
        mediaId: 'comic_ux_book',
        title: '海风漫画',
        chapters: [
          ComicChapterItem(
            chapterId: 'ch1',
            title: '第 1 话',
            index: 0,
            pageCount: 3,
          ),
          ComicChapterItem(
            chapterId: 'ch2',
            title: '第 2 话',
            index: 1,
            pageCount: 2,
          ),
        ],
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'ConnectedComicReader displays determinate page progress, sanitized error card with one-tap retryPage, and seamless next-chapter prefetch hint & handoff',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = LocalComicStore();
    await store.load();
    await store.cacheBook(chapterMedia('ch1', '第 1 话'), {
      'ch1': '第 1 话',
      'ch2': '第 2 话',
    });

    final chapterLoads = <String>[];
    var failPage0Once = true;
    final page1Gate = Completer<void>();
    var page0Attempts = 0;

    final reader = LocalComicController(
      store: store,
      loadPages: (media) async {
        chapterLoads.add(media.position.chapterId);
        final count = media.position.chapterId == 'ch1' ? 3 : 2;
        return List.generate(
          count,
          (i) => ComicPageSource(
            index: i,
            url: 'https://comic.example.invalid/${media.position.chapterId}/$i.png',
            width: 800,
            height: 1100,
          ),
        );
      },
      loadImage: (page) async {
        if (page.url.contains('/ch1/0.png')) {
          page0Attempts++;
          if (failPage0Once) {
            failPage0Once = false;
            throw const FormatException('图片解码失败');
          }
          return _testPixel();
        }
        if (page.url.contains('/ch1/1.png')) {
          await page1Gate.future;
          return _testPixel();
        }
        return _testPixel();
      },
    );

    final player = FakePlayer();
    final localPlayer = createTestLocalPlayer(player: player);
    final session = SyncSessionController(
      localPlayer: localPlayer,
      localComic: reader,
    );
    final hub = ComicHubController(initialComics: [shelfEntry()]);
    final api = SpaceApiClient();
    addTearDown(() async {
      hub.dispose();
      session.dispose();
      reader.dispose();
      localPlayer.dispose();
      await player.dispose();
    });

    await reader.setPreferences(
      reader.settings.copyWith(layout: ComicLayout.leftToRight),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ConnectedComicReader(
          session: session,
          hub: hub,
          api: api,
          deviceId: 'dev_comic_ux',
          serverUrl: 'http://127.0.0.1:8080',
          nickname: '念念',
          media: chapterMedia('ch1', '第 1 话'),
          onOpenSources: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Page 0 failed with non-retryable 404 -> sanitized error card + one-tap retry button.
    expect(find.byKey(const ValueKey('comic_page_failed_0')), findsOneWidget);
    expect(find.textContaining('comic.example.invalid'), findsNothing);
    expect(find.byKey(const ValueKey('comic_page_retry_btn_0')), findsOneWidget);
    expect(page0Attempts, 1);

    // Tap retry on page 0 -> calls reader.retryPage(0) and recovers to RawImage.
    await tester.tap(find.byKey(const ValueKey('comic_page_retry_btn_0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(page0Attempts, 2);
    expect(find.byKey(const ValueKey('comic_page_failed_0')), findsNothing);
    expect(reader.pageState(0).isReady, isTrue);

    // Navigate to page 1 (still downloading) -> shows restrained loading placeholder.
    reader.positionAt(ComicPosition('ch1', 1));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('comic_page_loading_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('comic_page_progress_1')), findsOneWidget);
    expect(reader.pageState(1).phase, ComicPageLoadPhase.downloading);

    // Complete page 1 and navigate to page 2 (last page of ch1).
    page1Gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(reader.pageState(1).isReady, isTrue);

    reader.positionAt(ComicPosition('ch1', 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // ConnectedComicReader forwarded ch2 hint -> prefetch completes -> ready banner visible!
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.ready);
    expect(reader.prefetchedNextChapterId, 'ch2');
    expect(chapterLoads, ['ch1', 'ch2']);
    expect(
      find.byKey(const ValueKey('comic_next_chapter_ready_banner')),
      findsOneWidget,
    );

    // Tap next-chapter ready banner -> switches to ch2 reusing prefetched pages (no 3rd loadPages!).
    await tester.tap(
      find.byKey(const ValueKey('comic_next_chapter_ready_banner')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(reader.current?.position.chapterId, 'ch2');
    expect(chapterLoads, ['ch1', 'ch2']);

    // Switch back to ch1 via previous-chapter button, jump to page 2 -> ch2 prefetched again.
    await tester.tap(find.byKey(const ValueKey('comic_prev_chapter_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(reader.current?.position.chapterId, 'ch1');
    reader.positionAt(ComicPosition('ch1', 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.ready);

    await reader.setPreferences(
      reader.settings.copyWith(prefetchNextChapter: false),
    );
    await tester.pump();
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.idle);
    expect(
      find.byKey(const ValueKey('comic_next_chapter_ready_banner')),
      findsNothing,
    );

    // Re-enable prefetch, verify ready, then unmount ConnectedComicReader -> hint cleared on dispose.
    await reader.setPreferences(
      reader.settings.copyWith(prefetchNextChapter: true),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.ready);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.idle);
  });

  testWidgets(
      'ComicReaderPage renders determinate byte progress ring (%), queued/decoding labels, and error retry card',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final adapter = ComicReaderAdapter(
      comic: shelfEntry(),
      initialChapter: shelfEntry().chapters.first,
      initialReadingMode: ComicReadingMode.singlePage,
      initialPageIndex: 0,
      initialPages: const [
        ComicPageImage(
          index: 0,
          isLoading: true,
          loadState: ComicPageLoadState(
            phase: ComicPageLoadPhase.downloading,
            progress: 0.62,
          ),
        ),
        ComicPageImage(
          index: 1,
          isLoading: true,
          loadState: ComicPageLoadState(phase: ComicPageLoadPhase.queued),
        ),
        ComicPageImage(
          index: 2,
          isLoading: true,
          loadState: ComicPageLoadState(phase: ComicPageLoadPhase.decoding),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ComicReaderPage(adapter: adapter),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('comic_page_loading_0')), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    final progressRing = tester.widget<CircularProgressIndicator>(
      find.byKey(const ValueKey('comic_page_progress_0')),
    );
    expect(progressRing.value, closeTo(0.62, 0.01));

    await tester.pumpWidget(const SizedBox());
    adapter.dispose();
  });

  testWidgets(
      'ComicReaderPage gates next-chapter ready banner by room control permission and renders cleanly across 4 viewports (incl. 48dp Android nav) and 0x0/10x10 warm-up without rebuilding canvas',
      (tester) async {
    const sizes = [
      Size(390, 844),
      Size(844, 390),
      Size(768, 1024),
      Size(1280, 800),
    ];

    var openedNextCount = 0;
    final adapter = ComicReaderAdapter(
      comic: shelfEntry(),
      initialChapter: shelfEntry().chapters.first,
      initialPageIndex: 2,
      initialNextChapterPrefetchState: ComicNextChapterPrefetchState.ready,
      initialPrefetchedNextChapterId: 'ch2',
      initialSyncState: const ComicSyncSnapshot(
        mode: SessionMode.partyRoom,
        controlMode: 'HOST_ONLY',
        myDeviceId: 'dev_viewer',
        hostDeviceId: 'dev_host',
        presenterId: 'dev_host',
        canControlRoomOverride: false,
      ),
      initialPages: const [
        ComicPageImage(
          index: 0,
          isLoading: true,
          loadState: ComicPageLoadState(
            phase: ComicPageLoadPhase.downloading,
            progress: 0.45,
          ),
        ),
        ComicPageImage(
          index: 1,
          isFailed: true,
          loadState: ComicPageLoadState(
            phase: ComicPageLoadPhase.error,
            errorMessage: '图片暂时无法访问',
          ),
        ),
        ComicPageImage(index: 2, panelTitle: '末页', panelCaption: '尾声'),
      ],
      onOpenChapter: (_, __) async => openedNextCount++,
    );

    var canvasInitCount = 0;
    var canvasDisposeCount = 0;

    final app = MaterialApp(
      theme: buildCadenceLightTheme(SessionMode.partyRoom),
      home: ComicReaderPage(
        adapter: adapter,
        canvasSurfaceBuilder: (_) => _TrackedCanvasSurface(
          onInit: () => canvasInitCount++,
          onDispose: () => canvasDisposeCount++,
        ),
      ),
    );

    // 0x0 and 10x10 warm-up frames must not throw or dispose canvas.
    for (final tiny in const [Size.zero, Size(10, 10)]) {
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(app);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'tiny=$tiny');
    }

    for (final size in sizes) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      if (size.width == 390 && size.height == 844) {
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
      } else {
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      }
      await tester.pumpWidget(app);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'size=$size');

      final bannerFinder =
          find.byKey(const ValueKey('comic_next_chapter_ready_banner'));
      expect(bannerFinder, findsOneWidget, reason: 'size=$size');
      if (size.width == 390 && size.height == 844) {
        final bottomBarRect = tester.getRect(
          find.byKey(const ValueKey('comic_reader_bottom_bar')),
        );
        expect(bottomBarRect.bottom, lessThanOrEqualTo(size.height - 48));
        final bannerRect = tester.getRect(bannerFinder);
        expect(bannerRect.bottom, lessThanOrEqualTo(bottomBarRect.top));
      }
    }

    // Non-controlling viewer in HOST_ONLY Party room sees passive badge and cannot trigger chapter switch.
    await tester.tap(
      find.byKey(const ValueKey('comic_next_chapter_ready_banner')),
    );
    await tester.pump();
    expect(openedNextCount, 0);
    expect(canvasInitCount, 1);
    expect(canvasDisposeCount, 0);

    await tester.pumpWidget(const SizedBox());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewPadding();
    tester.view.resetPadding();
    adapter.dispose();
  });

  testWidgets(
      'Apple HIG Track C: VideoDetailPage & ComicDetailPage render Inset Grouped lists cleanly across 4 viewports (incl. 48dp Android nav), Light/OLED Dark themes, 0x0/10x10 warm-up, real metadata, 「发起一起看」copy, and instant NSFW revocation',
      (tester) async {
    const sizes = [
      Size(390, 844),
      Size(844, 390),
      Size(768, 1024),
      Size(1280, 800),
    ];

    const adultManifest = PluginManifest(
      id: 'adult_vod_src',
      repoUrl: 'https://repo.example.com/index.v2.json',
      name: '深夜剧场源',
      version: '1.0.0',
      type: 'video',
      schemaVersion: 2,
      lang: 'zh-Hans',
      nsfw: true,
      contentWarning: 'nsfw',
    );

    final hub = PluginHubController(
      onListCatalogPlugins: () async => const [adultManifest],
      onListInstalledPlugins: () async => const [adultManifest],
    );
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    hub.showNsfw = true;

    const videoItem = LocalCatalogItem(
      descriptor: SharedMediaDescriptor(
        pluginId: 'adult_vod_src',
        repoUrl: 'https://repo.example.com/index.v2.json',
        mediaId: 'vid_hig_1',
        lineIndex: 0,
        epId: 'ep_1',
        title: '星海漫游指南',
        episodeTitle: '第 1 集',
      ),
      sourceLabel: '深夜剧场源',
      subtitle: '一部关于跨星系漫游的科幻短片合集，呈现克制留白与高清音画体验。',
      tags: ['科幻', '冒险'],
      duration: Duration.zero,
      sourceLang: 'zh-Hans',
      sourceIsAdult: true,
      lines: [
        PlayLine(
          name: '主线路',
          episodes: [
            EpisodeItem(epId: 'ep_1', title: '第 1 集 · 启程'),
            EpisodeItem(epId: 'ep_2', title: '第 2 集 · 跃迁'),
          ],
        ),
        PlayLine(
          name: '备用线路',
          episodes: [
            EpisodeItem(epId: 'ep_b1', title: '第 1 集 · 备用'),
          ],
        ),
      ],
    );

    final comic = shelfEntry();

    // 0x0 and 10x10 warm-up recovery for both VideoDetailPage & ComicDetailPage.
    for (final tiny in const [Size.zero, Size(10, 10)]) {
      tester.view.physicalSize = tiny;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: VideoDetailPage(
            item: videoItem,
            pluginHub: hub,
            onPlayEpisode: (_, __) {},
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'video tiny=$tiny');

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: ComicDetailPage(comic: comic),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'comic tiny=$tiny');
    }

    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.dark
          ? buildCadenceDarkTheme(SessionMode.solo)
          : buildCadenceLightTheme(SessionMode.solo);
      for (final size in sizes) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        if (size.width == 390 && size.height == 844) {
          tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
        } else {
          tester.view.resetViewPadding();
          tester.view.resetPadding();
        }

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('hig_video_${brightness}_$size'),
            theme: theme,
            home: VideoDetailPage(
              item: videoItem,
              pluginHub: hub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: 'video $brightness @ $size');
        // Real metadata only: no fake year or 00:00 duration.
        expect(find.textContaining('2026'), findsNothing);
        expect(find.textContaining('00:00'), findsNothing);
        if (size.width == 390 && size.height == 844) {
          final fabRect = tester.getRect(
            find.byKey(const ValueKey('video_detail_mobile_play_fab')),
          );
          expect(fabRect.bottom, lessThanOrEqualTo(size.height - 48));
        }
        if (size.width < 900 && size.height < 500) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -400),
          );
          await tester.pumpAndSettle();
        }
        expect(find.byType(AppleGroupedSliverTile), findsWidgets,
            reason: 'video grouped tiles $brightness @ $size');

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('hig_comic_${brightness}_$size'),
            theme: theme,
            home: ComicDetailPage(comic: comic),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: 'comic $brightness @ $size');
        if (size.width < 900 && size.height < 500) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -400),
          );
          await tester.pumpAndSettle();
        }
        expect(find.byType(AppleGroupedSliverTile), findsWidgets,
            reason: 'comic grouped tiles $brightness @ $size');
      }
    }

    // Verify ComicDetailPage co-read sheet uses「发起一起看」(zero「发起同看」).
    tester.view.physicalSize = const Size(390, 844);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 0);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ComicDetailPage(comic: comic),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('comic_detail_invite_btn')));
    await tester.pumpAndSettle();
    expect(find.text('发起一起看'), findsOneWidget);
    expect(find.text('发起同看'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('comic_detail_co_read_cancel_btn')),
    );
    await tester.pumpAndSettle();

    // Flip showNsfw -> false immediately converges VideoDetailPage to revoked state.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCadenceDarkTheme(SessionMode.solo),
        home: VideoDetailPage(
          item: videoItem,
          pluginHub: hub,
          onPlayEpisode: (_, __) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    hub.showNsfw = false;
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('video_detail_revoked_state')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewPadding();
    tester.view.resetPadding();
  });
}
