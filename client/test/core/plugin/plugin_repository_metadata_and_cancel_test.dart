import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_disk_image_cache.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_runtime.dart';

String _v2Script({
  required String id,
  required String name,
  String version = '1.0.0',
  String mediaType = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
  String? fetchUrl,
}) {
  final targetUrl = fetchUrl ?? 'https://origin.test/$id/query';
  final extraExport = mediaType == 'comic'
      ? '''
globalThis.getChapterPages = async (comicId, chapterId) => ({
  pages: [{ index: 0, url: 'https://origin.test/p0.png' }]
});
'''
      : '''
globalThis.getStream = async (mediaId, epId) => ({
  url: 'https://origin.test/stream.m3u8',
  format: 'hls'
});
''';
  return '''
globalThis.manifest = {
  schemaVersion: 2,
  id: '$id',
  name: '$name',
  version: '$version',
  mediaType: '$mediaType',
  lang: '$lang',
  nsfw: $nsfw,
  capabilities: ['popular', 'latest', 'search', 'detail', '${mediaType == 'comic' ? 'pages' : 'streams'}']
};
globalThis.getPopular = async (page) => {
  await cadence.http.get('$targetUrl?mode=popular&page=' + page);
  return { items: [{ mediaId: 'm1', title: '$name Popular', cover: '' }], hasNextPage: false };
};
globalThis.getLatest = async (page) => {
  await cadence.http.get('$targetUrl?mode=latest&page=' + page);
  return { items: [{ mediaId: 'm2', title: '$name Latest', cover: '' }], hasNextPage: false };
};
globalThis.search = async (keyword, page) => {
  await cadence.http.get('$targetUrl?q=' + encodeURIComponent(keyword) + '&page=' + page);
  return { items: [{ mediaId: 'm3', title: '$name:' + keyword, cover: '' }], hasNextPage: false };
};
globalThis.getDetail = async (id) => ({
  title: '$name Detail',
  cover: '',
  desc: '',
  ${mediaType == 'comic' ? "chapters: [{ chapter_id: 'c1', title: 'Ch 1', index: 0 }]" : "lines: [{ name: 'Default', episodes: [{ epId: 'e1', title: 'Ep 1' }] }]"}
});
$extraExport
''';
}

Map<String, dynamic> _v2Entry({
  required String id,
  required String name,
  required String code,
  String version = '1.0.0',
  String mediaType = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
}) =>
    {
      'schemaVersion': 2,
      'id': id,
      'name': name,
      'version': version,
      'mediaType': mediaType,
      'lang': lang,
      'nsfw': nsfw,
      'capabilities': [
        'popular',
        'latest',
        'search',
        'detail',
        if (mediaType == 'comic') 'pages' else 'streams',
      ],
      'scriptUrl': './scripts/$id.js',
      'sha256': sha256.convert(utf8.encode(code)).toString(),
    };

Future<ui.Image> _makeTestImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 2, 2),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  picture.dispose();
  return image;
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'quickjs_meta_cancel_test'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Repository metadata preservation & 1,243 lazy-install invariant', () {
    test('subscribing 1,243 Spec v2 extensions makes 0 script downloads and preserves RepoMetadata with NSFW-safe count',
        () async {
      const repoUrl = 'https://catalog.cadence.test/index.v2.json';
      final requestedPaths = <String>[];
      final dummySha = sha256.convert(utf8.encode('// placeholder')).toString();
      final plugins = [
        for (var i = 0; i < 1243; i++)
          {
            'schemaVersion': 2,
            'id': 'kei.src.$i',
            'name': '扩展 $i',
            'version': '1.0.0',
            'mediaType': 'comic',
            'lang': i % 3 == 0 ? 'zh-Hans' : (i % 3 == 1 ? 'en' : 'ja'),
            'nsfw': i < 5, // 5 hidden NSFW entries
            'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
            'scriptUrl': './scripts/src_$i.js',
            'sha256': dummySha,
          },
      ];

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedPaths.add(options.uri.path);
            if (options.uri.toString() == repoUrl) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'schemaVersion': 2,
                    'repo': {
                      'id': 'cadence-keiyoushi',
                      'name': 'Keiyoushi 精选仓库',
                      'shortName': 'Keiyoushi',
                      'website': 'https://catalog.cadence.test',
                      'iconUrl': './icon.png',
                      'updatedAt': '2026-12-25T00:00:00Z',
                    },
                    'plugins': plugins,
                  }),
                ),
              );
              return;
            }
            handler.reject(
              DioException(
                requestOptions: options,
                error: 'Unexpected script download: ${options.uri}',
              ),
            );
          },
        ),
      );
      final storage = MemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = createPluginHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      final subscribed = await hub.subscribeRepository(repoUrl);
      expect(subscribed.length, 1243);
      // Zero script downloads invariant
      expect(requestedPaths, ['/index.v2.json']);

      final coreMeta = await service.repositoryMetadata(repoUrl);
      expect(coreMeta, isNotNull);
      expect(coreMeta!.schemaVersion, 2);
      expect(coreMeta.id, 'cadence-keiyoushi');
      expect(coreMeta.name, 'Keiyoushi 精选仓库');
      expect(coreMeta.displayName, 'Keiyoushi 精选仓库');
      expect(coreMeta.shortName, 'Keiyoushi');
      expect(coreMeta.website, 'https://catalog.cadence.test');
      expect(coreMeta.iconUrl, 'https://catalog.cadence.test/icon.png');
      expect(coreMeta.updatedAt, '2026-12-25T00:00:00Z');
      expect(coreMeta.lastRefreshedAtMs, greaterThan(0));
      // NSFW hidden by default -> pluginCount must exclude the 5 adult entries
      expect(coreMeta.pluginCount, 1238);
      expect(hub.metadataForRepo(repoUrl).displayName, 'Keiyoushi 精选仓库');
      expect(hub.metadataForRepo(repoUrl).pluginCount, 1238);

      // Showing NSFW exposes full 1,243 count; hiding NSFW immediately reverts
      hub.showNsfw = true;
      expect(hub.metadataForRepo(repoUrl).pluginCount, 1243);
      expect((await service.repositoryMetadata(repoUrl))!.pluginCount, 1243);
      hub.showNsfw = false;
      expect(hub.metadataForRepo(repoUrl).pluginCount, 1238);

      // Unsubscribing cleans metadata
      await hub.removeRepository(repoUrl);
      expect(await service.listRepositoryMetadata(), isEmpty);
    });
  });

  group('CancelToken propagation & bounded concurrency in PluginRepositoryService',
      () {
    test('propagates CancelToken through searchPluginPage / browsePopular / browseLatest and aborts underlying HTTP',
        () async {
      const repoUrl = 'https://cancel.cadence.test/index.v2.json';
      final scriptCode = _v2Script(id: 'kei.zh.slow', name: '慢速源');
      final indexJson = jsonEncode({
        'schemaVersion': 2,
        'repo': {'id': 'cancel-repo', 'name': 'Cancel Repo'},
        'plugins': [
          _v2Entry(id: 'kei.zh.slow', name: '慢速源', code: scriptCode),
        ],
      });

      final receivedTokens = <CancelToken>[];
      final requestStarted = Completer<void>();

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url == repoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: indexJson,
              ));
              return;
            }
            if (url.endsWith('/scripts/kei.zh.slow.js')) {
              handler.resolve(Response<List<int>>(
                requestOptions: options,
                statusCode: 200,
                data: utf8.encode(scriptCode),
              ));
              return;
            }
            // Hold origin request open until cancelled
            final token = options.cancelToken;
            if (token != null) {
              receivedTokens.add(token);
              token.whenCancel.then((err) {
                handler.reject(err);
              });
            }
            if (!requestStarted.isCompleted) requestStarted.complete();
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      addTearDown(() {
        service.dispose();
        dio.close(force: true);
      });

      await service.subscribe(repoUrl);
      await service.installPlugin(repoUrl: repoUrl, pluginId: 'kei.zh.slow');

      // Pre-cancelled token fires 0 HTTP requests
      final preCancelled = CancelToken()..cancel('already');
      await expectLater(
        service.searchPluginPage(
          repoUrl: repoUrl,
          pluginId: 'kei.zh.slow',
          keyword: 'test',
          cancelToken: preCancelled,
        ),
        throwsA(isA<StateError>()),
      );
      expect(receivedTokens, isEmpty);

      // In-flight cancel propagates to Dio CancelToken immediately
      final token = CancelToken();
      final pending = service.searchPluginPage(
        repoUrl: repoUrl,
        pluginId: 'kei.zh.slow',
        keyword: 'naruto',
        cancelToken: token,
      );
      await requestStarted.future;
      expect(receivedTokens, hasLength(1));
      expect(receivedTokens.single.isCancelled, isFalse);

      token.cancel('user_navigated');
      await expectLater(pending, throwsA(isA<StateError>()));
      expect(receivedTokens.single.isCancelled, isTrue);
    });

    test('searchComicsAcrossEnabledPlugins enforces bounded concurrency <= 4',
        () async {
      const repoUrl = 'https://bounded.cadence.test/index.v2.json';
      final scripts = <String, String>{};
      final entries = <Map<String, dynamic>>[];
      for (var i = 0; i < 10; i++) {
        final id = 'kei.zh.c$i';
        final code = _v2Script(id: id, name: '源 $i');
        scripts[id] = code;
        entries.add(_v2Entry(id: id, name: '源 $i', code: code));
      }

      var activeOriginRequests = 0;
      var maxConcurrentOriginRequests = 0;
      var totalOriginRequests = 0;

      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final url = options.uri.toString();
            if (url == repoUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'schemaVersion': 2,
                  'repo': {'id': 'bounded', 'name': 'Bounded'},
                  'plugins': entries,
                }),
              ));
              return;
            }
            for (final entry in scripts.entries) {
              if (url.endsWith('/scripts/${entry.key}.js')) {
                handler.resolve(Response<List<int>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: utf8.encode(entry.value),
                ));
                return;
              }
            }
            activeOriginRequests++;
            totalOriginRequests++;
            if (activeOriginRequests > maxConcurrentOriginRequests) {
              maxConcurrentOriginRequests = activeOriginRequests;
            }
            await Future<void>.delayed(const Duration(milliseconds: 25));
            activeOriginRequests--;
            handler.resolve(Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: 'ok',
            ));
          },
        ),
      );

      final service = PluginRepositoryService(
        dio: dio,
        storage: MemoryStorage(),
      );
      addTearDown(() {
        service.dispose();
        dio.close(force: true);
      });

      await service.subscribe(repoUrl);
      for (final id in scripts.keys) {
        await service.installPlugin(repoUrl: repoUrl, pluginId: id);
      }

      final result = await service.searchComicsAcrossEnabledPlugins('hero');
      expect(totalOriginRequests, 10);
      expect(result.items.length, 10);
      expect(result.failures, isEmpty);
      expect(
        maxConcurrentOriginRequests,
        lessThanOrEqualTo(PluginRepositoryService.maxConcurrentSearches),
      );
      expect(PluginRepositoryService.maxConcurrentSearches, 4);
    });
  });

  group('Single-source cache clearing isolation', () {
    test('clearSourceCache clears only (repoA, id1) disk/memory cache while preserving (repoB, id1) and authorization',
        () async {
      const repoA = 'https://repo-a.test/index.v2.json';
      const repoB = 'https://repo-b.test/index.v2.json';
      const sameId = 'kei.zh.shared';

      final disk = ComicDiskImageCache();
      addTearDown(disk.clear);

      final pageA = ComicPageSource(index: 0, url: 'https://img.test/a/0.png');
      final pageB = ComicPageSource(index: 0, url: 'https://img.test/b/0.png');
      final mediaA = ComicMedia(
        book: (repoUrl: repoA, pluginId: sameId, mediaId: 'bookA'),
        title: 'A',
        chapterTitle: 'Ch1',
        position: ComicPosition('ch1', 0),
      );
      final mediaB = ComicMedia(
        book: (repoUrl: repoB, pluginId: sameId, mediaId: 'bookB'),
        title: 'B',
        chapterTitle: 'Ch1',
        position: ComicPosition('ch1', 0),
      );
      final keyA = comicImageKey(mediaA, 1, pageA);
      final keyB = comicImageKey(mediaB, 1, pageB);

      await disk.write(keyA, utf8.encode('bytes-a'), current: () => true);
      await disk.write(keyB, utf8.encode('bytes-b'), current: () => true);
      expect(await disk.read(keyA), isNotNull);
      expect(await disk.read(keyB), isNotNull);

      final localComic = LocalComicController(
        store: LocalComicStore(),
        disk: disk,
        loadImage: (_) => _makeTestImage(),
        loadPages: (media) async =>
            media.book.repoUrl == repoA ? [pageA] : [pageB],
      );
      addTearDown(localComic.dispose);

      // Open source A so Tier-1 decoded image is also populated
      await localComic.openChapter(mediaA);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(localComic.images.image(pageA), isNotNull);

      // Wire through createPluginHub and clear ONLY (repoA, sameId)
      final service = PluginRepositoryService(storage: MemoryStorage());
      final hub = createPluginHub(service, localComic: localComic);
      addTearDown(() {
        hub.dispose();
        service.dispose();
      });

      const manifestA = PluginManifest(
        id: sameId,
        name: '源 A',
        version: '1.0.0',
        type: 'comic',
        repoUrl: repoA,
        schemaVersion: 2,
      );
      await hub.clearSourceCache(manifestA);

      // Source A memory & disk partition cleared
      expect(localComic.images.image(pageA), isNull);
      expect(await disk.read(keyA), isNull);
      final dirA = Directory('${disk.directory!.path}/${keyA.partition}');
      expect(await dirA.exists(), isFalse);

      // Source B (same pluginId in different repo) remains 100% intact
      expect(await disk.read(keyB), utf8.encode('bytes-b'));
      final dirB = Directory('${disk.directory!.path}/${keyB.partition}');
      expect(await dirB.exists(), isTrue);

      // Clearing cache never revokes enablement
      expect(hub.isPluginEnabled(manifestA), isTrue);
    });
  });
}
