import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/player/test_player.dart';
import 'core/plugin/test_runtime.dart';
import 'core/sync/test_socket.dart';

const repo = 'https://repo.example/index.v2.json';
const keyword = '龙 & sky';
const title = '小龙';
const manga = {
  'id': 'book',
  'relationships': [],
  'attributes': {
    'title': {'en': title},
    'description': {'en': 'Story'}
  }
};

Object siteResponse(Uri uri, String base) {
  const link = '<a href="/book" class="title">$title</a><img src="/cover.jpg">';
  const chapter =
      '<a href="/chapter">Chapter 1</a><span class="chapter-release-date chapterdate">23/12/2026</span>';
  switch (uri.path) {
    case '/wp-admin/admin-ajax.php':
      return '<div class="page-item-detail"><div class="post-title">$link</div></div><div id="navigation-ajax"></div>';
    case '/manga':
      if (uri.queryParameters.containsKey('limit')) {
        return {
          'data': [manga],
          'offset': 0,
          'limit': 32,
          'total': 33
        };
      }
      return '<div class="listupd"><div class="bs"><div class="bsx">$link</div></div></div>';
    case '/top/1':
    case '/new/1':
    case '/find':
      return '<article class="new hit">$link</article>';
    case '/book':
      return '''<div class="post-title"><h1 class="entry-title">$title</h1></div>
        <div class="summary_image thumb cover"><img src="/cover.jpg"></div>
        <ul id="chapterlist"><li class="wp-manga-chapter chapter">$chapter</li></ul>''';
    case '/chapter':
      return '''<div id="readerarea" class="reading-content">
        <img class="page" data-file="/1.png" src="/1.png">
        <img class="page" data-file="/2.png" src="/2.png"></div>''';
    case '/manga/book':
      return {'data': manga};
    case '/manga/book/feed':
      return {
        'data': [
          {
            'id': '2',
            'attributes': {'pages': 2, 'chapter': '1'}
          }
        ],
        'total': 1
      };
    case '/at-home/server/2':
      return {
        'baseUrl': base,
        'chapter': {
          'hash': 'test',
          'data': ['1.png', '2.png']
        }
      };
    case '/api/data/comic':
      return {
        'data': [
          {'name': title, 'url': '/index.php/comic/11', 'pic': '/cover.jpg'}
        ]
      };
    case '/index.php/api/data/comicinfo':
      return {
        'data': {'name': title}
      };
    case '/api/comic/chapter':
      return {
        'data': [
          {'link': '/chapter/22', 'name': 'Chapter 1'}
        ]
      };
    case '/index.php/api/data/pic':
      return {
        'data': [
          {'xid': 2, 'img': '/2.png'},
          {'xid': 1, 'img': '/1.png'}
        ]
      };
    default:
      throw StateError('Unexpected fixture request $uri');
  }
}

void main() {
  late String base;
  late PluginRepositoryService repository;
  late PluginHubController hub;
  late Map<String, dynamic> index;
  final scripts = <String>[];
  final requests = <Uri>[];
  final forms = <Map<String, String>>[];
  var tamper = false;

  setUpAll(() => buildQuickJs(directory: 'converter_quickjs_test'));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    scripts.clear();
    requests.clear();
    forms.clear();
    tamper = false;
    final root = await Directory.systemTemp.createTemp('cadence-converter-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    base = 'http://127.0.0.1:${server.port}';
    final result = await Process.run('node', [
      '../tools/keiyoushi-converter/test/fixtures/wiring.mjs',
      root.path,
      base
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final out = '${root.path}/out';
    index = jsonDecode(await File('$out/index.v2.json').readAsString());
    server.listen((request) async {
      final uri = request.uri;
      final response = request.response;
      if (uri.path == '/index.v2.json' || uri.path.startsWith('/plugins/')) {
        response.add(await File('$out${uri.path}').readAsBytes());
        if (uri.path.endsWith('.js')) {
          scripts.add(uri.path);
          if (tamper) response.add([32]);
        }
      } else if (uri.path.endsWith('.png')) {
        response.add(base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
      } else {
        requests.add(uri);
        if (request.method == 'POST') {
          expect(request.headers.contentType?.mimeType,
              'application/x-www-form-urlencoded');
          expect(request.headers.value('X-Requested-With'), 'XMLHttpRequest');
          forms.add(
              Uri.splitQueryString(await utf8.decoder.bind(request).join()));
        }
        final data = siteResponse(uri, base);
        response.add(utf8.encode(data is String ? data : jsonEncode(data)));
      }
      await response.close();
    });

    // Preserve the HTTPS repository identity and route only the transport to loopback.
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      options.path = options.path
          .replaceFirst('https://repo.example/', '$base/')
          .replaceFirst('https://api.example/', '$base/');
      expect(options.uri.origin, base);
      handler.next(options);
    }));
    repository = PluginRepositoryService(dio: dio, storage: MemoryStorage());
    addTearDown(repository.dispose);
    hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    final catalog = await hub.subscribeRepository(repo);
    expect(catalog, hasLength(5));
    expect(hub.enabledComicPlugins, isEmpty);
    expect(await repository.listInstalledPlugins(), isEmpty);
    expect(scripts, isEmpty);
  });

  test(
      'review P1-2 only explicit verified reinstall restores a disabled source',
      () async {
    final plugin = await hub.installPlugin(hub.catalogPlugins.first);
    await hub.setPluginEnabled(plugin, false);
    await hub.uninstallPlugin(plugin);
    final fresh = createPluginHub(repository);
    addTearDown(fresh.dispose);
    await fresh.loadSavedRepositories();
    await expectLater(
        repository.resolveComicChapterPages(
            repoUrl: repo,
            pluginId: plugin.id,
            comicId: 'book',
            chapterId: 'chapter'),
        throwsA(isA<PluginDisabledError>()));
    expect(scripts, hasLength(1));
    tamper = true;
    await expectLater(
        repository.installPlugin(repoUrl: repo, pluginId: plugin.id),
        throwsFormatException);
    expect(await repository.isPluginEnabled(plugin.id), isFalse);
    expect(await repository.isPluginInstalled(repo, plugin.id), isFalse);
    tamper = false;
    await fresh.installPlugin(plugin);
    expect(scripts, hasLength(3));
    expect(await repository.isPluginEnabled(plugin.id), isTrue);
    expect(fresh.enabledComicPlugins.single.id, plugin.id);
  });

  test('review P1-3 room comic auto-install immediately becomes manageable',
      () async {
    final plugin =
        hub.catalogPlugins.singleWhere((p) => p.id == 'kei.en.parsed');
    String encode(String value) =>
        'k1:${base64Url.encode(utf8.encode(value)).replaceAll('=', '')}';
    final media = ComicMedia(
        book: (repoUrl: repo, pluginId: plugin.id, mediaId: encode('/book')),
        position: ComicPosition(encode('/chapter'), 0, 0));
    final reader = createLocalComic(repository);
    addTearDown(reader.dispose);
    final revision = hub.catalogRevision;
    expect(await reader.openChapter(media), isTrue);
    expect(reader.pages, hasLength(2));
    expect(await repository.isPluginInstalled(repo, plugin.id), isTrue);
    expect(hub.isPluginInstalled(plugin), isTrue);
    expect(hub.catalogRevision, greaterThan(revision));
    expect(hub.enabledComicPlugins.single.id, plugin.id);
    await hub.setPluginEnabled(plugin, false);
    expect(reader.pages, isEmpty);
    await hub.uninstallPlugin(plugin);
    expect(await repository.isPluginInstalled(repo, plugin.id), isFalse);
  });

  test('one added byte fails SHA-256 before registration or caching', () async {
    final id = hub.catalogPlugins.first.id;
    tamper = true;
    await expectLater(
        repository.installPlugin(repoUrl: repo, pluginId: id),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('SHA-256'))));
    expect(scripts, ['/plugins/$id.js']);
    expect(await repository.isPluginInstalled(repo, id), isFalse);
    expect(await repository.listInstalledPlugins(), isEmpty);
    tamper = false;
    await hub.installPlugin(hub.catalogPlugins.first);
    expect(scripts, ['/plugins/$id.js', '/plugins/$id.js']);
  });

  for (final id in [
    'kei.en.madara',
    'kei.en.mangathemesia',
    'kei.zh.mccms',
    'kei.en.mangadex',
    'kei.en.parsed'
  ]) {
    test('$id converts, installs and reads through the store and QuickJS',
        () async {
      final plugin = hub.catalogPlugins.singleWhere((p) => p.id == id);
      final row = (index['plugins'] as List).singleWhere((p) => p['id'] == id);
      expect(plugin.origin, row['origin']);
      expect(plugin.schemaVersion, 2);
      expect(plugin.mediaType, 'comic');
      expect(plugin.lang, id.split('.')[1]);
      expect(plugin.nsfw, isFalse);
      expect(plugin.capabilities,
          ['popular', 'latest', 'search', 'detail', 'pages']);
      final installed = await hub.installPlugin(plugin);
      expect(installed.sha256, row['sha256']);
      expect(hub.enabledComicPlugins.single.id, id);
      expect(scripts, [Uri.parse(repo).resolve(row['scriptUrl']).path]);
      final popular = await hub.browsePopular(plugin);
      final latest = await hub.browseLatest(plugin);
      final hit = (await repository.searchComics(
              repoUrl: repo, pluginId: id, keyword: keyword))
          .single;
      final dex = id == 'kei.en.mangadex';
      final mccms = id == 'kei.zh.mccms';
      final madara = id == 'kei.en.madara';
      expect(popular.hasNextPage, madara || dex);
      expect(latest.hasNextPage, popular.hasNextPage);
      expect(hit.mediaId, startsWith('k1:'));
      for (final item in [popular.items.single, latest.items.single, hit]) {
        expect(item.mediaId, hit.mediaId);
        expect(item.title, title);
        expect(item.coverHeaders['Referer'],
            id == 'kei.en.parsed' ? '$base/read/' : '$base/');
        if (!dex) expect(item.cover, '$base/cover.jpg');
      }
      if (madara) {
        expect(forms[0]['vars[meta_key]'], '_wp_manga_views');
        expect(forms[1]['vars[meta_key]'], '_latest_update');
        expect(forms[2]['vars[s]'], keyword);
      } else {
        expect(requests.last.queryParameters.values, contains(keyword));
      }
      final detail = await repository.getComicDetail(
          repoUrl: repo, pluginId: id, comicId: hit.mediaId);
      expect(detail.title, title);
      expect(detail.coverHeaders, hit.coverHeaders);
      final chapter = detail.chapters.single;
      expect(chapter.chapterId, startsWith('k1:'));
      expect(chapter.index, 0);
      expect(chapter.title, dex ? '1' : 'Chapter 1');
      if (madara || id == 'kei.en.mangathemesia') {
        expect(chapter.updatedAtMs,
            DateTime.utc(2026, 12, 23).millisecondsSinceEpoch);
      }
      final pages = await repository.resolveComicChapterPages(
          repoUrl: repo,
          pluginId: id,
          comicId: hit.mediaId,
          chapterId: chapter.chapterId);
      final prefix = dex ? '$base/data/test' : base;
      expect(pages.map((p) => p.index), [0, 1]);
      expect(pages.map((p) => p.url), ['$prefix/1.png', '$prefix/2.png']);
      for (final page in pages) {
        if (mccms) {
          expect(
              page.httpHeaders, {'User-Agent': hit.coverHeaders['User-Agent']});
        } else {
          expect(page.httpHeaders, hit.coverHeaders);
        }
      }
      expect(scripts, hasLength(1));
    });
  }

  for (final action in ['disable', 'uninstall']) {
    test('$action revokes room LOAD_MEDIA and same-chapter reuse', () async {
      final plugin = await hub.installPlugin(
          hub.catalogPlugins.singleWhere((p) => p.id == 'kei.en.madara'));
      final hit = (await hub.browsePopular(plugin)).items.single;
      final detail = await repository.getComicDetail(
          repoUrl: repo, pluginId: plugin.id, comicId: hit.mediaId);
      final media = ComicMedia(
          book: (repoUrl: repo, pluginId: plugin.id, mediaId: hit.mediaId),
          position: ComicPosition(detail.chapters.single.chapterId, 0, 0));
      final reader = createLocalComic(repository);
      final socket = TestSocket();
      final player = Player(platformPlayer: TestPlayer());
      final video = LocalPlayerController(
          player: player, resolveStream: (_) async => source);
      final session = SyncSessionController(
          localPlayer: video,
          localComic: reader,
          pluginRepository: repository,
          createClient: (_) => socket);
      addTearDown(() async {
        session.dispose();
        reader.dispose();
        video.dispose();
        await player.dispose();
      });
      expect(await reader.openChapter(media), isTrue);
      expect(await reader.openChapter(media), isTrue);
      expect(requests.where((u) => u.path == '/chapter'), hasLength(1));
      session.attachSpace(const SpaceCredentials(
          serverBaseUrl: 'https://relay.test',
          spaceId: 'room',
          spaceName: 'Duo',
          mode: SessionMode.duoPrivate,
          deviceId: 'me',
          nickname: 'reader',
          token: 'fixture'));
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'comic': true,
        'control_mode': 'CO_CONTROL'
      });
      await Future<void>.delayed(Duration.zero);
      await session.comic.loadMedia(media);
      expect(socket.sent.where((m) => m.$1 == 'LOAD_MEDIA').single.$2,
          media.toJson());
      socket.sent.clear();
      final previous = requests.length;
      if (action == 'disable') {
        await hub.setPluginEnabled(plugin, false);
      } else {
        await hub.uninstallPlugin(plugin);
      }
      expect(hub.enabledComicPlugins, isEmpty);
      expect(reader.pages, isEmpty);
      await session.comic.loadMedia(media);
      expect(socket.sent.where((m) => m.$1 == 'LOAD_MEDIA'), isEmpty);
      expect(await reader.openChapter(media), isFalse);
      expect(requests, hasLength(previous));
      expect(scripts, hasLength(1));
    });
  }
}
