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
      slug == 'kuaikanmanhua' && uri.path.startsWith('/web')) {
    expect(cookie, 'lang=zh');
  } else {
    expect(cookie, isNull);
  }
  const link = '<a class="title" href="/book/1">$_title</a>';
  const chapter = '<a href="/chapter/2" title="第二话" class="status0">第二话</a>';
  const comic = {'name': _title, 'path_word': 'story', 'cover': _page};
  switch (uri.path) {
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
  const slugs = [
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
    'iqiyi',
    'komiic'
  ];
  late String base;
  late String out;
  late Map readers;
  late HttpServer server;
  late Directory root;
  final scripts = <String>[];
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
    final report =
        jsonDecode(await File('$out/conversion-report.json').readAsString());
    expect(report['stats']['tier1'], 4);
    expect(report['stats']['tier2'], 3);
    expect(report['stats']['tierZh'], 6);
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

  for (final slug in slugs) {
    test('$slug installs once and reads through QuickJS', () async {
      SharedPreferences.setMockInitialValues({});
      active = slug;
      scripts.clear();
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
      final hit = (await repository.searchComics(
              repoUrl: _repo, pluginId: id, keyword: _keyword))
          .single;
      expect(hit.title, _title);
      expect(hit.mediaId, startsWith('k1:'));
      final detail = await repository.getComicDetail(
          repoUrl: _repo, pluginId: id, comicId: hit.mediaId);
      expect(detail.title, _title);
      final chapter = detail.chapters.single.chapterId;
      expect(chapter, startsWith('k1:'));
      Future<List<ComicPage>> pages() => repository.resolveComicChapterPages(
          repoUrl: _repo,
          pluginId: id,
          comicId: hit.mediaId,
          chapterId: chapter);
      final page = (await pages()).single;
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
        page.httpHeaders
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
