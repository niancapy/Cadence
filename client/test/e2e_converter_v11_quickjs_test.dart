import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/test_runtime.dart';

const _repo = 'https://repo.example/index.v2.json';
const _keyword = '龙 & sky';
const _page = 'https://img.example/1.jpg';
const _title = '小龙';
const _book = {'id': '1', 'title': _title, 'authors': [], 'imageUrl': _page};

String _nuxt(Object data) =>
    '<script>window.__NUXT__=(function(a){return {data:[a]}}(${jsonEncode(data)}));</script>';

const _referers = {
  'inherited': '/',
  'privatehelper': '/',
  'localhelper': '/',
  'realoverride': '/preview/',
  'localpreview': '/',
  'nestedpreview': '/',
  'objectpreview': '/',
  'refdirect': '/read/',
  'refchinese': '/read/',
  'refjapanese': '/read/',
  'refescaped': '/read/',
  'reffactoryouter': '/read/',
  'reffactory': '/read/',
  'refchain': '/read/',
  'refapply': '/read/',
};

Future<Object> _reply(HttpRequest request, String slug, Map readers) async {
  final uri = request.uri;
  final query = uri.queryParameters;
  final type = request.headers.contentType?.mimeType;
  final body = await utf8.decoder.bind(request).join();
  final cookie = request.headers.value('cookie');
  if (slug == 'iqiyi') {
    final signed = '${uri.path}${uri.query}fixture-key-1234';
    expect(request.headers.value('md5'),
        md5.convert(utf8.encode(signed)).toString());
  }
  if (slug == 'kaobeimanhua' && uri.path == '/comic/story/chapter/2' ||
      slug == 'kuaikanmanhua' &&
          (uri.path.startsWith('/web') || uri.path == '/tag/0')) {
    expect(cookie, 'lang=zh');
  } else if (slug != 'parsed' && slug != 'themesia') {
    expect(cookie, isNull);
  }
  const link = '<a class="title" href="/book/1">$_title</a>';
  const chapter = '<a href="/chapter/2" title="第二话" class="status0">第二话</a>';
  const comic = {'name': _title, 'path_word': 'story', 'cover': _page};
  final album = RegExp(r'^/photos-index-aid-1(?:-page-(\d+))?\.html$')
      .firstMatch(uri.path);
  if (album != null) {
    final page = album[1] ?? '1';
    const metadata =
        '''<h2>$_title</h2><div class="uwthumb"><img src="$_page"></div>
      <div class="uwuinfo"><p>作者</p></div><div class="uwconn"><p>簡介：故事</p><label>分類：奇幻</label></div>
      <div class="addtags"><a class="tagshow">冒险</a></div>
      <div class="f_left paginator"><a href="/photos-index-aid-1-page-9.html">9</a></div>''';
    return '''${page == '1' ? metadata : ''}
      <div class="sr_compact"><a class="tagshow" data-chid="$page">第$page话</a></div>''';
  }
  switch (uri.path) {
    case '/pc/pc/':
    case '/tag/0':
      expect(
          uri.toString(),
          slug == 'zerobyw'
              ? '/pc/pc/?page=1'
              : '/tag/0?region=1&pays=0&state=0&sort=2&page=1');
      return File('../tools/keiyoushi-converter/test/fixtures/$slug.html')
          .readAsString();
    case '/search/index.php':
      expect(query['q'], _keyword);
      return '<div class="gallary_item"><div class="title"><a href="/photos-index-aid-1.html">$_title</a></div></div>';
    case '/photos-gallery-aid-9.html':
      return '["//img.example/1.jpg"]';
    case '/graphql':
      expect(type, 'application/json');
      final operation = jsonDecode(body)['query'] as String;
      const book = {
        'title': _title,
        'slug': 'story',
        'chapters': [
          {'number': 2}
        ]
      };
      if (operation.startsWith('{search')) {
        return {
          'data': {
            'search': {
              'rows': [book]
            }
          }
        };
      }
      if (operation.startsWith('{manga')) {
        return {
          'data': {'manga': book}
        };
      }
      expect(operation, startsWith('{chapter'));
      return {
        'data': {
          'chapter': {'pages': readers[slug]['pages']}
        }
      };
    case '/api/chapter-crypto':
      return {
        'keys': {'demo': readers[slug]['key']}
      };
    case '/search':
      expect(query['q'], _keyword);
      if (slug == 'manwame') {
        return {
          'rows': [
            {'name': _title, 'url': '/book/1', 'image': _page}
          ]
        };
      }
      return {
        'data': {
          'hit': [
            {'name': _title, 'slug': '1'}
          ]
        }
      };
    case '/find':
      if (slug == 'parsed' || _referers.containsKey(slug)) {
        expect(request.method, 'GET');
        expect(query['q'], _keyword);
        return '<article class="hit">$link</article>';
      }
      expect(request.method, 'POST');
      if (slug == 'form') {
        expect(type, 'application/x-www-form-urlencoded');
        expect(Uri.splitQueryString(body), {'q': _keyword, 'p': '1'});
      } else {
        expect(type, 'application/json');
        expect(jsonDecode(body), {'query': _keyword, 'page': 1});
      }
      return '<article class="hit">$link</article>';
    case '/api/comics':
      expect(query['languages[-2]'], '27');
      expect(query['q'], _keyword);
      return {
        'data': [
          {'title': _title, 'slug': 'story'}
        ]
      };
    case '/api/comics/story':
      return {'title': _title, 'slug': 'story'};
    case '/api/comics/story/images':
      return {
        'images': [
          {'source_url': _page}
        ]
      };
    case '/manga':
      expect(query['term'], _keyword);
      return '<div class="listupd"><div class="bs"><div class="bsx">$link</div></div></div>';
    case '/s':
      expect(Uri.splitQueryString(body), {'k': _keyword});
      return '<div class="item-data"><div>$link</div></div>';
    case '/api/v3/search/comic':
      expect(query['q'], _keyword);
      return {
        'code': 200,
        'results': {
          'list': [comic],
          'total': 1,
          'offset': 0
        }
      };
    case '/api/v3/comic2/story':
      return {
        'code': 200,
        'results': {
          'comic': comic,
          'groups': {
            'default': {'path_word': 'default'}
          }
        }
      };
    case '/api/v3/comic/story/group/default/chapters':
      return {
        'code': 200,
        'results': {
          'list': [
            {'uuid': '2', 'name': '第二话'}
          ],
          'total': 1
        }
      };
    case '/comic/story/chapter/2':
      return readers[slug];
    case '/v1/search/topic':
      expect(query['q'], _keyword);
      return {
        'data': {
          'hit': [_book]
        }
      };
    case '/web/topic/1':
      return _nuxt({
        'topicInfo': {
          ..._book,
          'user': {'nickname': '作者'}
        },
        'comicList': [
          {'id': 2, 'title': '第二话'}
        ]
      });
    case '/webs/comic-next/2':
      return _nuxt({
        'res': {
          'data': {
            'comic_info': {
              'comic_images': [
                {'url1280': _page}
              ]
            }
          }
        }
      });
    case '/views/1.0/search':
      expect(query['key'], _keyword);
      return {
        'data': {
          'docinfos': [
            {
              'albumDocInfo': {'comics': _book}
            }
          ]
        }
      };
    case '/views/1.0/comicDetail':
      return {
        'data': {
          'title': _title,
          'episodes': [
            {
              'episodeTitle': '第二话',
              'episodeOrder': 2,
              'comicId': 1,
              'episodeId': 2
            }
          ]
        }
      };
    case '/read/pcw/1.0/read':
      expect(query['episodeId'], '2');
      return {
        'data': {
          'authPass': 1,
          'content': [
            {'imageUrl': _page}
          ]
        }
      };
    case '/api/query':
      expect(request.method, 'POST');
      expect(type, 'application/json');
      final payload = jsonDecode(body);
      final operation = payload['operationName'];
      expect(payload['query'], startsWith('query $operation('));
      switch (operation) {
        case 'searchComicsAndAuthors':
          expect(payload['variables'], {'keyword': _keyword});
          return {
            'data': {
              'searchComicsAndAuthors': {
                'comics': [_book]
              }
            }
          };
        case 'mangaQuery':
          expect(payload['variables'], {'comicId': '1'});
          return {
            'data': {
              'comicById': _book,
              'chaptersByComicId': [
                {'id': '2', 'serial': '2', 'type': 'chapter'}
              ]
            }
          };
        case 'imagesByChapterId':
          expect(payload['variables'], {'chapterId': '2'});
          return {
            'data': {
              'imagesByChapterId': [
                {'kid': 'a'}
              ]
            }
          };
      }
    case '/book/1':
      if (slug == 'mmlook') {
        return '''<div class="comicInfo"><div class="detinfo"><h1>$_title</h1></div></div>
          <div class="chapterlistload"><div>$chapter</div></div>''';
      }
      return '''<div class="comic-profile de-info__box book-title">
        <h1 class="comic-title entry-title">$_title</h1></div>
        <div data-chapter-list id="chapter-list-1">
          <ul class="chapter__list-box" id="chapterlist"><li class="chapter">$chapter</li></ul>
        </div>''';
    case '/chapter/2':
      if (slug == 'directattr' || slug == 'directabs') {
        return '<img class="page" data-file="$_page"><img class="page" data-file="https://img.example/2.jpg">';
      }
      if (slug == 'manhuagui') {
        return """<script>function(p,a,c,k,e,d){}('SMH.imgData({"path":"/series/","files":["0.jpg"]});',62,1,'B5A='['decode']('|'))</script>""";
      }
      return readers[slug] ??
          '<div id="readerarea"><img class="page" data-file="$_page" src="$_page"></div>';
    default:
      if (uri.path.startsWith('/search/')) {
        expect(uri.pathSegments[1], _keyword);
        return '<div class="common-comic-item"><div class="comic__title">$link</div></div>';
      }
      if (uri.path.startsWith('/s/')) {
        expect(uri.pathSegments.last, '${_keyword}_p1.html');
        return '<div class="book-result"><ul><li><div class="book-detail"><dl><dt>$link</dt></dl></div></li></ul></div>';
      }
  }
  throw StateError('Unexpected request $uri');
}

void main() {
  final slugs = [
    'directattr',
    'directabs',
    ..._referers.keys,
    'parsed',
    'hubstandard',
    'huburl',
    'wnacg',
    'hybrid',
    'form',
    'json',
    'catalog',
    'themesia',
    'mccms',
    'mmlook',
    'kaobeimanhua',
    'manwame',
    'manhuagui',
    'kuaikanmanhua',
    'zerobyw',
    'iqiyi',
    'komiic'
  ];
  late String base;
  late String out;
  late Map readers;
  late Map report;
  late HttpServer server;
  late Directory root;
  final scripts = <String>[];
  final cookies = <String?>[];
  String? chapterReferer;
  var active = '';
  var tamper = false;

  setUpAll(() async {
    await buildQuickJs(directory: 'converter_v11_quickjs_test');
    root = await Directory.systemTemp.createTemp('cadence-v11-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    final result = await Process.run('node', [
      '../tools/keiyoushi-converter/test/fixtures/wiring.mjs',
      root.path,
      base,
      'v11'
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    out = '${root.path}/out';
    readers =
        jsonDecode(await File('${root.path}/readers.json').readAsString());
    report =
        jsonDecode(await File('$out/conversion-report.json').readAsString());
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      try {
        if (path == '/index.v2.json' || path.startsWith('/plugins/')) {
          final file = File('$out$path');
          final bytes = await file.readAsBytes();
          if (path.endsWith('.js')) {
            scripts.add(path);
            expect(utf8.decode(bytes),
                isNot(matches(RegExp(r'\beval\b|\bnew\s+Function\b'))));
          }
          response.add(bytes);
          if (tamper && path.endsWith('.js')) response.add([32]);
        } else {
          cookies.add(request.headers.value('cookie'));
          if (path == '/chapter/2') {
            chapterReferer = request.headers.value('referer');
          }
          final data = await _reply(request, active, readers);
          response.add(utf8.encode(data is String ? data : jsonEncode(data)));
        }
      } finally {
        await response.close();
      }
    });
  });
  tearDownAll(() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  test(
      'only uniquely bound page overrides and supported headers enter the catalog',
      () async {
    const rejected = [
      'overload',
      'complexhelper',
      'modifier',
      'backticks',
      'refconditional',
      'refchineseconditional',
      'refconflict',
    ];
    for (final slug in rejected) {
      final row = (report['rows'] as List)
          .singleWhere((r) => r['dir'] == 'src/en/$slug');
      expect(row['status'], 'manual', reason: slug);
      expect(
          row['reason'],
          slug.startsWith('ref')
              ? 'custom_interceptor_or_protocol'
              : 'custom_kotlin_override');
      expect(await File('$out/plugins/kei.en.$slug.js').exists(), isFalse);
    }
    expect(report['stats']['tier1'], 8);
    expect(report['stats']['tier2'], 20);
    expect(report['stats']['tierZh'], 7);
    expect(report['rows'], hasLength(slugs.length + rejected.length));
  });

  for (final slug in slugs) {
    test('$slug installs once and reads through QuickJS', () async {
      SharedPreferences.setMockInitialValues({});
      active = slug;
      scripts.clear();
      cookies.clear();
      chapterReferer = null;
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final origin = options.uri.origin;
        expect(
            origin,
            isIn([
              base,
              'https://repo.example',
              'https://api.copy4000.com',
              'https://api.kkmh.com',
              'https://comic.iqiyi.com'
            ]));
        options.path = options.path.replaceFirst(origin, base);
        handler.next(options);
      }));
      final repository =
          PluginRepositoryService(dio: dio, storage: MemoryStorage());
      addTearDown(repository.dispose);
      final hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();
      final catalog = await hub.subscribeRepository(_repo);
      expect(catalog, hasLength(slugs.length));
      expect(scripts, isEmpty);
      expect(hub.enabledComicPlugins, isEmpty);
      final plugin =
          hub.catalogPlugins.singleWhere((p) => p.id.endsWith('.$slug'));
      final id = plugin.id;
      final path = '/plugins/$id.js';
      if (slug == 'kaobeimanhua') {
        tamper = true;
        try {
          await expectLater(
              hub.installPlugin(plugin),
              throwsA(isA<PluginHubException>()
                  .having((e) => e.message, 'message', contains('SHA-256'))));
          expect(await repository.isPluginInstalled(_repo, id), isFalse);
          expect(scripts, [path]);
        } finally {
          tamper = false;
          scripts.clear();
        }
      }
      await hub.installPlugin(plugin);
      expect(scripts, [path]);
      if (slug == 'zerobyw' || slug == 'kuaikanmanhua') {
        final popular = await hub.browsePopular(plugin);
        expect(popular.items.map((item) => item.title), [_title, '山海']);
        expect(popular.items.map((item) => item.cover),
            [_page, 'https://img.example/2.jpg']);
        expect(popular.items.map((item) => item.mediaId).toSet(), hasLength(2));
        expect(popular.hasNextPage, isTrue);
        if (slug == 'zerobyw') {
          await hub.uninstallPlugin(plugin);
          expect(hub.enabledComicPlugins, isEmpty);
          return;
        }
      }
      final hit = (await repository.searchComics(
              repoUrl: _repo, pluginId: id, keyword: _keyword))
          .single;
      expect(hit.title, _title);
      expect(hit.mediaId, startsWith('k1:'));
      final detail = await repository.getComicDetail(
          repoUrl: _repo, pluginId: id, comicId: hit.mediaId);
      expect(detail.title, _title);
      if (slug == 'wnacg') {
        expect(detail.chapters.map((c) => c.title),
            [for (var i = 9; i > 0; i--) '第$i话']);
        expect(detail.cover, _page);
        expect(detail.author, '作者');
        expect(detail.desc, '故事');
        expect(detail.tags, ['奇幻', '冒险']);
      } else {
        expect(detail.chapters, hasLength(1));
      }
      final chapter = detail.chapters.first.chapterId;
      expect(chapter, startsWith('k1:'));
      Future<List<ComicPage>> pages() => repository.resolveComicChapterPages(
          repoUrl: _repo,
          pluginId: id,
          comicId: hit.mediaId,
          chapterId: chapter);
      final images = await pages();
      if (slug == 'parsed' || slug == 'themesia') {
        expect(plugin.nsfw, isFalse);
        expect(cookies, [null, null, null]);
      }
      final referer = _referers[slug];
      if (referer != null) {
        expect([chapterReferer, images.single.httpHeaders['Referer']],
            ['$base$referer', '$base$referer']);
      }
      if (slug == 'hubstandard' ||
          slug == 'huburl' ||
          slug == 'directattr' ||
          slug == 'directabs') {
        expect(images.map((image) => image.url),
            [_page, 'https://img.example/2.jpg']);
      } else {
        expect(images, hasLength(1));
      }
      final page = images.first;
      expect(
          page.url,
          switch (slug) {
            'komiic' => '$base/api/image/a',
            'manhuagui' => 'https://i.hamreus.com/series/x.jpg',
            _ => _page,
          });
      for (final headers in [
        hit.coverHeaders,
        detail.coverHeaders,
        for (final image in images) image.httpHeaders
      ]) {
        expect(
            headers.keys,
            isNot(contains(matches(RegExp(
                r'cookie|authorization|token|api-key|secret',
                caseSensitive: false)))));
      }
      if (slug == 'komiic') {
        expect(page.httpHeaders['Referer'], '$base/comic/1/chapter/2/page/1');
      }
      if (slug == 'manwame') {
        await hub.setPluginEnabled(plugin, false);
        await expectLater(pages(), throwsA(isA<PluginDisabledError>()));
      } else {
        await hub.uninstallPlugin(plugin);
        await expectLater(
            pages(),
            throwsA(isA<StateError>()
                .having((e) => e.message, 'message', 'Plugin not installed')));
      }
      expect(hub.enabledComicPlugins, isEmpty);
      expect(scripts, [path]);
    });
  }
}
