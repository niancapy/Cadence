import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/plugins/widgets/plugin_network_image.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/image_fixture.dart';
import 'core/plugin/test_runtime.dart';

const _repo = 'https://repo.example/index.v2.json';
const _storage = 'https://storage.googleapis.com';
const _book = {
  'id': 1,
  'name': 'Story',
  'title': 'Story',
  'slug': 'story',
  'urlSlug': 'story',
};
const _chapter = {'id': 2, 'title': 'One', 'name': 'One', 'lang': 'zh-cn'};

class _Loopback extends HttpOverrides {}

Object _reply(Uri uri, String slug, String base, Map readers) {
  final path = uri.path;
  final query = uri.queryParameters;
  const link = '<a href="/book/1">Story</a>';
  const chapter = '<a href="/chapter/2">One</a>';
  const meta = {
    'pagination': {'pageCount': 1}
  };
  switch (slug) {
    case 'mangaball':
      switch (path) {
        case '/api/v1/title/search-advanced':
          expect(query['adult_mode'], 'no_18');
          expect(query['chapterLanguage'], 'zh,zh-cn');
          return {
            'data': [_book],
            'pagination': {'total_pages': 1}
          };
        case '/api/v1/title/detail/story':
          return {'data': _book};
        case '/api/v1/chapter/chapter-listing-by-title-id':
          return {
            'data': [_chapter]
          };
        case '/api/v1/chapter-detail':
          expect(query['chapter_id'], '2');
          return {
            'data': {
              'chapter': {
                'pages': ['$base/plain.png']
              }
            }
          };
      }
    case 'toonspace':
      expect(query['locale'], 'zh');
      switch (path) {
        case '/toons':
          return {
            'data': [
              {..._book, 'author': 'Artist'}
            ],
            'meta': meta
          };
        case '/episodes':
          return {
            'data': [
              {
                'toon': _book,
                'documentId': '2',
                'title': 'One',
                'pages': [{}]
              }
            ],
            'meta': meta
          };
        case '/episodes/2':
          return {
            'data': {
              'pages': [
                {'url': '$base/plain.png'}
              ]
            }
          };
      }
    case 'bakamh':
      switch (path) {
        case '/manhwa/':
        case '/':
          return '<article class="mkjp-sr__item"><div class="mkjp-sr__title">$link</div></article>';
        case '/book/1':
          return '<h1 class="mkjp-mh__title">Story</h1><ul class="version-chap"><li>$chapter</li></ul>';
        case '/chapter/2':
          return '<div class="reading-content"><img src="/plain.png"></div>';
      }
    case 'manwa':
      switch (path) {
        case '/search':
          return '<ul class="book-list"><li>$link</li></ul>';
        case '/book/1':
          return '<h1 class="detail-main-info-title">Story</h1><ul id="detail-list-select"><li>$chapter</li></ul>';
        case '/chapter/2':
          return '<div id="cp_img"><div class="img-content"><img data-r-src="/manwa.png?v=20220724"></div></div>';
      }
    case 'manwamanhua':
      switch (path) {
        case '/api/search':
          return {
            'data': {
              'list': [_book],
              'total': 1
            }
          };
        case '/api/comic/1':
          return {
            'data': {..._book, 'author': 'Artist'}
          };
        case '/api/comic/1/chapters':
          return {
            'data': {
              'list': [_chapter]
            }
          };
        case '/api/comic/image/2':
          return {
            'data': {
              'pagination': {'total_pages': 1},
              'images': [
                {'url': '/en_images/page.png'}
              ]
            }
          };
      }
    case 'kutoon':
      const cover = '<img data-src="/image/cover.png">';
      switch (path) {
        case '/category':
          return '<div id="grid"><a class="poster" href="/comic/story" title="Story"><div class="cv">$cover</div></a></div>';
        case '/search':
          return '<div class="sbox"><a class="res" href="/comic/story" title="Story"><div class="th">$cover</div></a></div>';
        case '/comic/story':
          return '<div class="cm_main"><h1>Story</h1></div><div class="cm_cover">$cover</div>'
              '<div id="eps"><a class="ep" href="/comic/story/2"><span class="tx"><b>One</b></span></a></div>';
        case '/comic/story/2':
          return '<div class="comic_chapter_box" code="0" data-k="${readers['kutoon']}"></div>'
              '<div id="content"><img data-src="/image/page.png"></div>';
      }
    case 'creativecomic':
      switch (path) {
        case '/book':
          return {
            'data': {
              'data': [_book],
              'total': 1
            }
          };
        case '/book/1/info':
          return {
            'data': {..._book, 'author': []}
          };
        case '/book/1/chapter':
          return {
            'data': {
              'chapters': [
                {..._chapter, 'vol_name': 'Vol', 'is_free': 1}
              ]
            }
          };
        case '/book/chapter/2':
          return {
            'data': {
              'chapter': {
                'proportion': [
                  {'id': 3}
                ]
              }
            }
          };
        case '/book/chapter/image/3':
          return {
            'data': {'key': readers['creativecomic']}
          };
      }
    case 'roumanwu':
      switch (path) {
        case '/search':
          return '<a class="site-comic" href="/book/1"><h3>Story</h3></a>';
        case '/book/1':
          return '<div class="site-book-info"><h1>Story</h1></div>'
              '<a class="site-chapter-link" href="/chapter/2"><span title="One"></span></a>';
        case '/chapter/2':
          return '{"imagePaths":["$base/sr:1/YQ.png"]}';
      }
    case 'boylove':
      switch (path) {
        case '/home/api/searchk':
          return {
            'result': {
              'list': [
                {..._book, 'image': '/cover.png'}
              ],
              'lastPage': true
            }
          };
        case '/home/book/index/id/1':
          return '<h1>Story</h1>';
        case '/home/api/chapter_list/tp/1':
          return {
            'result': {
              'list': [_chapter]
            }
          };
        case '/home/book/capter/id/2':
          return '<script>firstMergeImg(imageData); var randomClass = 7;</script>'
              '<section><img src="$base/boylove.png"></section>';
      }
  }
  throw StateError('Unexpected $slug route $uri');
}

Future<Uint8List> _pixels(PluginNetworkImage provider) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final done = Completer<ImageInfo>();
  final listener = ImageStreamListener((info, _) => done.complete(info),
      onError: (error, stack) => done.completeError(error, stack));
  stream.addListener(listener);
  try {
    final info = await done.future.timeout(const Duration(seconds: 5));
    try {
      return await imageRgba(info.image);
    } finally {
      info.dispose();
    }
  } finally {
    stream.removeListener(listener);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String base;
  late Uint8List original;
  late Uint8List scrambled;
  final assets = <String, Uint8List>{};
  final seen = <String?>[];
  var active = '';
  var traditional = false;
  final cache = PaintingBinding.instance.imageCache;

  setUpAll(() async {
    await buildQuickJs(directory: 'converter_v12_quickjs_test');
    final root = await Directory.systemTemp.createTemp('cadence-v12-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    addTearDown(() => cdn.close(force: true));
    base = 'http://127.0.0.1:${server.port}';
    final pattern = await imageFixture(15, 25);
    original = pattern.pixels;
    await File('${root.path}/original.png').writeAsBytes(pattern.png);
    final result = await Process.run('node', [
      '../tools/keiyoushi-converter/test/fixtures/wiring.mjs',
      root.path,
      base,
      'v12'
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final readers =
        jsonDecode(await File('${root.path}/readers.json').readAsString())
            as Map;
    for (final entry in const {
      '/manwa.png': 'manwa',
      '/en_images/page.png': 'manwamanhua',
      '/image/cover.png': 'cover',
      '/image/page.png': 'kutoon',
      '/ccc-www/fs/chapter_content/encrypt/3/2': 'creativecomic',
    }.entries) {
      assets[entry.key] =
          await File('${root.path}/${entry.value}.bin').readAsBytes();
    }
    assets['/plain.png'] = pattern.png;
    // Twelve rows and seven columns, with the extra pixel at opposite ends.
    assets['/sr:1/YQ.png'] = (await imageFixture(15, 25, ys: [
      for (var y = 23; y >= 3; y -= 2) ...[y, y + 1],
      0,
      1,
      2
    ]))
        .png;
    final horizontal = await imageFixture(15, 25,
        xs: [12, 13, 14, 10, 11, 8, 9, 6, 7, 4, 5, 2, 3, 0, 1]);
    assets['/boylove.png'] = horizontal.png;
    scrambled = horizontal.pixels;
    server.listen((request) async {
      final uri = request.uri;
      final path = uri.path;
      final response = request.response;
      await request.drain<void>();
      if (assets.containsKey(path)) {
        seen.add(request.headers.value('X-Private'));
        await response.redirect(Uri.parse('http://127.0.0.1:${cdn.port}$path'),
            status: HttpStatus.found);
        return;
      }
      try {
        if (path == '/index.v2.json' || path.startsWith('/plugins/')) {
          response.add(await File('${root.path}/out$path').readAsBytes());
        } else {
          if (active == 'kutoon') {
            expect(path.startsWith('/zh-hant/'), traditional);
          }
          final route = traditional
              ? uri.replace(path: path.substring('/zh-hant'.length))
              : uri;
          final reply = _reply(route, active, base, readers);
          response
              .add(utf8.encode(reply is String ? reply : jsonEncode(reply)));
        }
      } finally {
        await response.close();
      }
    });
    cdn.listen((request) async {
      seen.add(request.headers.value('X-Private'));
      request.response.add(assets[request.uri.path]!);
      await request.response.close();
    });
  });

  setUp(() {
    seen.clear();
    cache.clear();
  });

  const plain = {'mangaball', 'toonspace', 'bakamh'};
  for (final name in [
    'manwa',
    'manwamanhua',
    'kutoon',
    'kutoon-hant',
    'creativecomic',
    'roumanwu',
    'boylove',
    ...plain
  ]) {
    test(
        '$name converts, installs and reads through QuickJS and Flutter',
        () => HttpOverrides.runWithHttpOverrides(() async {
              active = name.split('-').first;
              traditional = name == 'kutoon-hant';
              SharedPreferences.setMockInitialValues({});
              final dio = Dio();
              addTearDown(() => dio.close(force: true));
              dio.interceptors
                  .add(InterceptorsWrapper(onRequest: (options, handler) {
                final origin = options.uri.origin;
                expect(
                    origin,
                    isIn([
                      base,
                      'https://repo.example',
                      'https://api.creative-comic.tw'
                    ]));
                options.path = options.path.replaceFirst(origin, base);
                handler.next(options);
              }));
              final service =
                  PluginRepositoryService(dio: dio, storage: MemoryStorage());
              addTearDown(service.dispose);
              final hub = createPluginHub(service);
              addTearDown(hub.dispose);
              await hub.loadSavedRepositories();
              await hub.subscribeRepository(_repo);
              final plugin = hub.catalogPlugins.singleWhere((p) =>
                  p.id.split('.')[2] == active &&
                  (active != 'kutoon' ||
                      p.id.startsWith('kei.zh-hant.') == traditional));
              await hub.installPlugin(plugin);
              final id = plugin.id;
              final hit = (await service.searchComics(
                      repoUrl: _repo, pluginId: id, keyword: 'Story'))
                  .single;
              expect(hit.title, 'Story');
              if (plain.contains(active) || active == 'kutoon') {
                for (final result in [
                  await service.getPopular(_repo, id),
                  await service.getLatest(_repo, id)
                ]) {
                  expect(result.items.single.mediaId, hit.mediaId);
                  expect(
                      result.items.single.coverTransform, hit.coverTransform);
                }
              }
              final detail = await service.getComicDetail(
                  repoUrl: _repo, pluginId: id, comicId: hit.mediaId);
              expect(detail.title, 'Story');
              final reader = createLocalComic(service);
              addTearDown(reader.dispose);
              final chapter = detail.chapters.single;
              final media = ComicMedia(
                book: (repoUrl: _repo, pluginId: id, mediaId: hit.mediaId),
                title: detail.title,
                chapterTitle: chapter.title,
                position: ComicPosition(chapter.chapterId, 0),
              );
              final pages = await reader.loadPages(media);
              reader.images.setChapter(
                  media, service.registrationGeneration(_repo, id),
                  spread: false);
              final page = pages.single;
              if (active == 'kutoon') {
                expect(hit.coverTransform?.type, 'aesDecrypt');
                expect(detail.coverTransform, hit.coverTransform);
                expect(detail.cover, hit.cover);
                expect(detail.cover, '$base/image/cover.png');
                expect(page.imageTransform, isNot(hit.coverTransform));
                final cover = PluginNetworkImage(
                    detail.cover, detail.coverHeaders,
                    transform: detail.coverTransform);
                expect(await _pixels(cover), orderedEquals(original));
                seen.clear();
              }
              expect(
                  page.imageTransform?.type,
                  switch (active) {
                    'roumanwu' => 'reverseVerticalStrips',
                    'boylove' => 'reverseHorizontalStrips',
                    _ => plain.contains(active) ? null : 'aesDecrypt',
                  });
              if (active == 'creativecomic') {
                expect(page.url,
                    '$_storage/ccc-www/fs/chapter_content/encrypt/3/2');
              } else {
                expect(page.url, startsWith('$base/'));
                final loader = reader.images;
                final loaded = Completer<void>();
                loader.addListener(loaded.complete);
                loader.show(pages, [0]);
                await loaded.future.timeout(const Duration(seconds: 5));
                expect(loader.error(page), isNull);
                expect(await imageRgba(loader.image(page)!),
                    orderedEquals(original));
                expect(seen, [null, null]);
                seen.clear();
              }
              final url = page.url.replaceFirst(_storage, base);
              expect(url, startsWith('$base/'));
              final provider = PluginNetworkImage(
                  url, {...page.httpHeaders, 'X-Private': 'fixture'},
                  transform: page.imageTransform);
              if (active == 'manwamanhua') {
                final path = Uri.parse(url).path;
                final cipher = assets[path]!;
                assets[path] = cipher.sublist(0, cipher.length - 1);
                try {
                  await expectLater(_pixels(provider), throwsFormatException);
                  expect(cache.statusForKey(provider).untracked, isTrue);
                  expect(seen, ['fixture', null]);
                  seen.clear();
                } finally {
                  assets[path] = cipher;
                }
              }
              expect(await _pixels(provider), orderedEquals(original));
              expect(seen, ['fixture', null]);
              if (active == 'boylove') {
                final identity = PluginNetworkImage(url, provider.headers,
                    transform: PluginImageTransform.fromJson({
                      'type': 'tileGrid',
                      'cols': 2,
                      'rows': 1,
                      'mapping': [0, 1]
                    }));
                expect(await _pixels(identity), orderedEquals(scrambled));
                expect(await _pixels(provider), orderedEquals(original));
                expect(seen, ['fixture', null, 'fixture', null]);
              }
            }, _Loopback()));
  }

  test(
      'out-of-bounds strip evicts the failed key and retries after image correction',
      () => HttpOverrides.runWithHttpOverrides(() async {
            final provider = PluginNetworkImage('$base/retry.png', const {},
                transform: PluginImageTransform.fromJson({
                  'type': 'stripMap',
                  'axis': 'vertical',
                  'strips': [
                    [0, 0, 25]
                  ]
                }));
            assets['/retry.png'] = (await imageFixture(15, 24)).png;
            await expectLater(_pixels(provider), throwsFormatException);
            expect(cache.statusForKey(provider).untracked, isTrue);
            assets['/retry.png'] = assets['/plain.png']!;
            expect(await _pixels(provider), orderedEquals(original));
            expect(seen, hasLength(4));
          }, _Loopback()));
}
