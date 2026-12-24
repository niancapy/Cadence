import 'package:dio/dio.dart' show CancelToken;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/comic/comic_disk_image_cache.dart';
import '../../core/comic/comic_models.dart';
import '../../core/comic/local_comic_controller.dart';
import '../../core/plugin/comic_demo.dart';
import '../../core/plugin/plugin_models.dart' show inheritedCoverHeaders;
import '../../core/plugin/plugin_repository_service.dart';
import '../../core/storage/local_comic_store.dart';
import '../home/recent_activity_store.dart';
import '../plugins/plugin_hub_controller.dart';
import 'comic_hub_controller.dart';
import 'comic_ui_models.dart';

Future<void> initializeComicDemo(PluginHubController plugins) async {
  const key = 'cadence_comic_demo_initialized';
  const id = 'mock_comic_demo';
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(key) == true || plugins.hasCorruptedLocalPluginsStorage) {
    return;
  }
  final repository = plugins.repositoryService;
  final installed = await repository.listPlugins();
  if (!installed.any((p) => p.id == id && p.repoUrl == 'local://custom') &&
      !plugins.localPlugins.any((p) => p.manifest.id == id) &&
      await repository.isPluginEnabled(id,
          repoUrl: PluginHubController.localPluginRepoUrl)) {
    await plugins.importLocalPlugin(
        id: id, name: '离线漫画演示源', code: comicDemoSource);
  }
  if (!await prefs.setBool(key, true)) throw StateError('漫画演示源初始化记录保存失败');
}

LocalComicController createLocalComic(PluginRepositoryService repository,
        {ComicDiskImageCache? disk}) =>
    LocalComicController(
      store: LocalComicStore(),
      disk: disk,
      registrations: repository,
      registrationGeneration: (book) =>
          repository.registrationGeneration(book.repoUrl, book.pluginId),
      canReuse: (media) async {
        await repository.checkComicAuthorization(
            repoUrl: media.book.repoUrl, pluginId: media.book.pluginId);
        return true;
      },
      loadPages: (media, {CancelToken? cancelToken}) async {
        final pages = await repository.resolveComicChapterPages(
          repoUrl: media.book.repoUrl,
          pluginId: media.book.pluginId,
          comicId: media.book.mediaId,
          chapterId: media.position.chapterId,
          cancelToken: cancelToken,
        );
        return [
          for (final page in pages)
            ComicPageSource(
                index: page.index,
                url: page.url,
                httpHeaders: page.httpHeaders,
                imageTransform: page.imageTransform,
                width: page.width,
                height: page.height),
        ];
      },
    );

extension ComicSelection on ComicShelfEntry {
  ComicBookKey get book =>
      (repoUrl: repoUrl, pluginId: pluginId, mediaId: mediaId);

  ComicMedia mediaFor(ComicChapterItem chapter,
          [int page = 0, double ratio = 0]) =>
      ComicMedia(
          book: book,
          title: title,
          chapterTitle: chapter.title,
          position: ComicPosition(chapter.chapterId, page, ratio));
}

ComicShelfEntry comicFromMedia(
  ComicMedia media,
  ComicEntry? entry, {
  int lastReadAtMs = 0,
}) {
  final chapters = {...?entry?.chapters};
  chapters.putIfAbsent(media.position.chapterId, () => media.chapterTitle);
  return ComicShelfEntry(
    pluginId: media.book.pluginId,
    repoUrl: media.book.repoUrl,
    mediaId: media.book.mediaId,
    title: media.title,
    sourceLabel: media.book.pluginId,
    isFavorited: entry?.favorite ?? false,
    chapters: [
      for (final (index, chapter) in chapters.entries.indexed)
        ComicChapterItem(
            chapterId: chapter.key, title: chapter.value, index: index),
    ],
    readChapterIds: entry?.readChapterIds ?? const {},
    lastChapterId:
        entry?.started == true ? entry!.media.position.chapterId : null,
    lastPageIndex: entry?.media.position.pageIndex ?? 0,
    lastViewportRatio: entry?.media.position.viewportRatio ?? 0,
    lastReadAtMs: lastReadAtMs,
  );
}

ComicHubController createComicHub(
    PluginRepositoryService repository, LocalComicController reader) {
  final store = reader.store;
  final hub = ComicHubController(
    initialComics: const [],
    onSearchComicsDetailed: (query) async {
      final result = await repository.searchComicsAcrossEnabledPlugins(query);
      return ComicSearchResult(
        items: [
          for (final hit in result.items)
            ComicShelfEntry(
              pluginId: hit.plugin.id,
              repoUrl: hit.plugin.repoUrl,
              mediaId: hit.item.mediaId,
              title: hit.item.title,
              coverUrl: hit.item.cover,
              coverHeaders: hit.item.coverHeaders,
              coverTransform: hit.item.coverTransform,
              statusText: hit.item.remark,
              sourceLabel: hit.plugin.name,
              isFavorited: false,
            ),
        ],
        failureCount: result.failures.length,
        errorMessage: result.items.isEmpty && result.failures.isNotEmpty
            ? '请检查漫画扩展授权与网络连接'
            : null,
      );
    },
    onLoadComicDetail: (comic) async {
      final detail = await repository.getComicDetail(
          repoUrl: comic.repoUrl,
          pluginId: comic.pluginId,
          comicId: comic.mediaId);
      final chapters = [
        for (final chapter in detail.chapters)
          ComicChapterItem(
              chapterId: chapter.chapterId,
              title: chapter.title,
              index: chapter.index,
              updatedAtMs: chapter.updatedAtMs),
      ];
      final updated = comic.copyWith(
          title: detail.title,
          coverUrl: detail.cover.isNotEmpty ? detail.cover : comic.coverUrl,
          coverTransform: detail.coverTransform,
          coverHeaders: detail.coverHeaders.isNotEmpty
              ? detail.coverHeaders
              : inheritedCoverHeaders(
                  comic.coverUrl, detail.cover, comic.coverHeaders),
          author: detail.author ?? comic.author,
          statusText: detail.status ?? comic.statusText,
          tags: detail.tags.isNotEmpty ? detail.tags : comic.tags,
          description: detail.desc,
          chapters: chapters);
      await store.cacheBook(updated.mediaFor(chapters.first),
          {for (final chapter in chapters) chapter.chapterId: chapter.title});
      final saved = store[comic.book]!;
      return updated.copyWith(
        isFavorited: saved.favorite,
        readChapterIds: saved.readChapterIds,
        lastChapterId: saved.started ? saved.media.position.chapterId : null,
        lastPageIndex: saved.media.position.pageIndex,
        lastViewportRatio: saved.media.position.viewportRatio,
      );
    },
    onToggleFavorite: (comic, favorite) =>
        store.setFavorite(comic.mediaFor(comic.resumeChapter!), favorite),
    onRecordReadProgress: (
        {required comic,
        required chapterId,
        required pageIndex,
        required pageTotal,
        required viewportRatio,
        required markChapterRead}) async {
      reader.onUserViewport(ComicPosition(chapterId, pageIndex, viewportRatio));
    },
  );
  reader.onProgressSaved = (entry) => hub.applySavedProgress(
      comicFromMedia(entry.media, entry), reader.pages.length);
  hub.onDispose = () => reader.onProgressSaved = null;
  return hub;
}

Future<void> restoreComicLibrary(ComicHubController hub, LocalComicStore store,
    PluginRepositoryService repository) async {
  await store.load();
  const activityStore = RecentActivityStore();
  final historyList = store.history.toList();
  final activityTimestamps = await activityStore.syncBatchOrdered([
    for (final entry in historyList)
      (
        key: RecentActivityStore.comicKey(entry.media.book),
        signature: RecentActivityStore.comicSignature(
          chapterId: entry.media.position.chapterId,
          pageIndex: entry.media.position.pageIndex,
          viewportRatio: entry.media.position.viewportRatio,
          readCount: entry.readChapterIds.length,
        ),
      ),
  ]);
  final entries = {...historyList, ...store.favorites};
  final books = [
    for (final entry in entries)
      comicFromMedia(
        entry.media,
        entry,
        lastReadAtMs:
            activityTimestamps[RecentActivityStore.comicKey(entry.media.book)] ??
                0,
      ),
  ];
  hub.replaceComics(books);
  final plugins = await repository.listPlugins();
  final enabledComicKeys = <(String, String)>{};
  for (final plugin in plugins) {
    if (plugin.type == 'comic' &&
        (repository.showNsfw || !plugin.nsfw) &&
        await repository.isPluginEnabled(plugin.id, repoUrl: plugin.repoUrl)) {
      enabledComicKeys.add((plugin.repoUrl, plugin.id));
    }
  }
  hub.pruneRemoteResults(
    (entry) => enabledComicKeys.contains((entry.repoUrl, entry.pluginId)),
  );
  if (!enabledComicKeys.contains(('local://custom', 'mock_comic_demo'))) {
    return;
  }
  final demo = await repository.searchComics(
      repoUrl: 'local://custom', pluginId: 'mock_comic_demo', keyword: '');
  hub.replaceComics([
    ...books,
    for (final item in demo)
      if (!entries.any((e) =>
          e.media.book ==
          (
            pluginId: 'mock_comic_demo',
            repoUrl: 'local://custom',
            mediaId: item.mediaId
          )))
        ComicShelfEntry(
            pluginId: 'mock_comic_demo',
            repoUrl: 'local://custom',
            mediaId: item.mediaId,
            title: item.title,
            coverUrl: item.cover,
            coverHeaders: item.coverHeaders,
            coverTransform: item.coverTransform,
            statusText: item.remark,
            isFavorited: false),
  ]);
}
