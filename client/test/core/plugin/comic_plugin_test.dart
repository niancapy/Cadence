import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence_client/core/plugin/comic_demo.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_runtime.dart';

const repo = 'https://repo.test/plugins/comic-index.json';
const script = 'https://repo.test/plugins/examples/mock_comic_demo.js';
const local = PluginManifest.localRepoUrl;
const demo = 'mock_comic_demo';

class _CacheStorage extends MemoryStorage {
  final failedRemovals = <String>{};

  @override
  Future<void> remove(String key) async {
    if (failedRemovals.contains(key)) {
      throw StateError('script removal failed');
    }
    await super.remove(key);
  }
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'comic_quickjs_test'));

  late _CacheStorage storage;
  late PluginRepositoryService service;
  late Dio dio;
  late Map<String, String> files;
  late List<String> requests;
  setUp(() {
    storage = _CacheStorage();
    dio = Dio();
    service = PluginRepositoryService(dio: dio, storage: storage);
    requests = [];
    files = {
      repo: File('../plugins/repo/comic-index.json').readAsStringSync(),
      script: File('../plugins/repo/examples/mock_comic_demo.js')
          .readAsStringSync(),
    };
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final url = options.uri.toString();
      requests.add(url);
      handler.resolve(Response<String>(
        requestOptions: options,
        statusCode: files.containsKey(url) ? 200 : 404,
        data: files[url],
      ));
    }));
  });

  tearDown(() {
    service.dispose();
    dio.close(force: true);
  });

  Future<List<ComicPage>> pages([String source = repo]) =>
      service.resolveComicChapterPages(
          repoUrl: source,
          pluginId: demo,
          comicId: 'river',
          chapterId: 'river:2');

  String onePage(String source) => source.replaceFirst(
      'frames[chapterId].map', 'frames[chapterId].slice(0,1).map');

  test('late same-version download cannot execute or replace the new script',
      () async {
    await service.subscribe(repo);
    final old = '''
      ${files[script]}
      const getOldPages = globalThis.getChapterPages;
      globalThis.getChapterPages = async (...args) => {
        await sdk.storage.set("stale", "ran");
        return getOldPages(...args);
      };
    ''';
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      dio.interceptors.removeAt(0);
      expect(options.uri.toString(), script);
      await service.unsubscribe(repo);
      files[script] = onePage(files[script]!);
      await service.subscribe(repo);
      expect(await pages(), hasLength(1));
      handler.resolve(Response<String>(
          requestOptions: options, statusCode: 200, data: old));
    }));
    await expectLater(pages(), throwsStateError);
    expect(storage.values.containsValue('ran'), isFalse);
    expect(storage.values.containsValue(old), isFalse);
    expect(await pages(), hasLength(1));
    expect(requests, [repo, repo, script]);
  });

  for (final restart in [false, true]) {
    test(
        'partial script deletion revokes the catalog and cache (restart $restart)',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hub = PluginHubController(repositoryService: service);
      addTearDown(hub.dispose);
      await hub.subscribeRepository(repo);
      expect(await pages(), hasLength(4));
      storage.failedRemovals.add(storage.values.keys
          .singleWhere((key) => key.startsWith('plugin.script:')));
      await expectLater(
          hub.removeRepository(repo),
          throwsA(isA<PluginHubException>()
              .having((e) => e.message, 'message', contains('清理'))));
      expect(await service.listPlugins(), isEmpty);
      expect(hub.repositories, isEmpty);
      if (restart) {
        service.dispose();
        service = PluginRepositoryService(dio: dio, storage: storage);
      }
      requests.clear();
      files[script] = onePage(files[script]!);
      await service.subscribe(repo);
      expect(await pages(), hasLength(1));
      expect(await pages(), hasLength(1));
      expect(requests, [repo, script]);
    });
  }

  for (final change in ['unsubscribe', 'resubscribe', 'toggle']) {
    test('updates ignore an obsolete check after $change', () async {
      await service.subscribe(repo);
      await pages();
      files[repo] = files[repo]!.replaceFirst('1.0.0', '1.1.0');
      dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (options, handler) async {
        dio.interceptors.removeAt(0);
        if (change == 'toggle') {
          await service.setPluginEnabled(demo, false);
          await service.setPluginEnabled(demo, true);
        } else {
          await service.unsubscribe(repo);
          if (change == 'resubscribe') {
            final next = files[repo]!;
            files[repo] = next.replaceFirst('1.1.0', '1.0.0');
            await service.subscribe(repo);
            files[repo] = next;
          }
        }
        handler.next(options);
      }));
      expect(await service.checkForUpdates(), isEmpty);
    });
  }

  test('same ID reinstall invalidates old chapter pages', () async {
    SharedPreferences.setMockInitialValues({});
    await service.importComicDemo();
    final reader = createLocalComic(service);
    addTearDown(reader.dispose);
    final media = ComicMedia(
        book: (repoUrl: local, pluginId: demo, mediaId: 'river'),
        position: ComicPosition('river:2', 0));
    expect(await reader.openChapter(media), isTrue);
    expect(reader.pages, hasLength(4));
    final png = reader.pages.first.url;
    await service.removeLocalPlugin(demo);
    expect(await reader.openChapter(media), isFalse);
    await service.importLocalComicPlugin(
        id: demo, name: 'demo', version: '2.0.0', sourceCode: '''
      function search(){}
      function getDetail(){}
      function getChapterPages(){return {pages:[{index:0,url:'$png',width:160,height:280}]};}
    ''');
    expect(await reader.openChapter(media), isTrue);
    expect(reader.pages, hasLength(1));
  });

  test('unsubscribe and update revoke active remote page tables', () async {
    SharedPreferences.setMockInitialValues({});
    await service.subscribe(repo);
    final media = ComicMedia(
        book: (
          repoUrl: 'https://REPO.test:443/plugins/comic-index.json',
          pluginId: demo,
          mediaId: 'river'
        ),
        position: ComicPosition('river:2', 0));
    final reader = createLocalComic(service);
    addTearDown(reader.dispose);
    expect(await reader.openChapter(media), isTrue);
    final pages = reader.pages;
    await service.setPluginEnabled('another_source', false);
    expect(reader.pages, same(pages));
    files[repo] = files[repo]!.replaceFirst('1.0.0', '1.1.0');
    files[script] = files[script]!.replaceFirst('1.0.0', '1.1.0');
    await service.updatePlugin(demo, repoUrl: repo);
    expect(reader.pages, isEmpty);
    expect(await reader.openChapter(media), isTrue);
    expect(reader.pages, isNot(same(pages)));
    await service.unsubscribe(repo);
    expect(reader.pages, isEmpty);
    expect(await reader.openChapter(media), isFalse);
  });

  test('chapter timestamp must fit DateTime', () {
    final json = {
      'title': 'date',
      'chapter_id': 'date',
      'index': 0,
      'updated_at_ms': 8640000000000001
    };
    expect(() => ComicChapter.fromJson(json), throwsFormatException);
    json['updated_at_ms'] = 8640000000000000;
    expect(ComicChapter.fromJson(json).updatedAtMs, 8640000000000000);
  });

  test('embedded QuickJS demo reopens offline and decodes all ten pages',
      () async {
    final plugin = await service.importComicDemo();
    expect(plugin.type, 'comic');
    expect(plugin.repoUrl, local);
    service = PluginRepositoryService(dio: dio, storage: storage);
    final results = await service.searchComicsAcrossEnabledPlugins('');
    expect(results.items.map((hit) => hit.item.mediaId), ['river', 'train']);
    expect((await service.searchComicsAcrossEnabledPlugins('', page: 2)).items,
        isEmpty);
    expect((await service.searchAcrossEnabledPlugins('')).items, isEmpty);
    final sizes = <String, int>{};
    for (final hit in results.items) {
      final id = hit.item.mediaId;
      final detail = await service.getComicDetail(
          repoUrl: local, pluginId: demo, comicId: id);
      if (id == 'river') {
        expect(detail.title, '沿河');
        expect(
            detail.chapters.map((c) => c.updatedAtMs), [1767225600000, null]);
        expect(detail.chapters.map((c) => c.index), [0, 1]);
      }
      for (final chapter in detail.chapters) {
        final images = await service.resolveComicChapterPages(
            repoUrl: local,
            pluginId: demo,
            comicId: id,
            chapterId: chapter.chapterId);
        sizes[chapter.chapterId] = images.length;
        for (final page in images) {
          expect(page.httpHeaders, isEmpty);
          final codec = await ui.instantiateImageCodec(
              Uri.parse(page.url).data!.contentAsBytes());
          final frame = await codec.getNextFrame();
          expect([frame.image.width, frame.image.height], [160, 280]);
          frame.image.dispose();
          codec.dispose();
        }
      }
    }
    expect(sizes, {'river:1': 2, 'river:2': 4, 'train:1': 2, 'train:2': 2});
    await expectLater(
        service.resolveComicChapterPages(
            repoUrl: local,
            pluginId: demo,
            comicId: 'train',
            chapterId: 'river:2'),
        throwsStateError);
    await service.removeLocalPlugin(demo);
    await expectLater(pages(local), throwsStateError);
    expect(requests, isEmpty);
  });

  test(
      'only explicit subscriptions authorize cached comics, including after restart',
      () async {
    await expectLater(pages(), throwsA(isA<RepositoryNotSubscribedError>()));
    expect(requests, isEmpty);
    final manifest = (await service.subscribe(repo)).single;
    expect(manifest.type, 'comic');
    expect(manifest.repoUrl, repo);
    expect((await pages()).map((p) => p.index), [0, 1, 2, 3]);
    files.clear();
    service = PluginRepositoryService(dio: dio, storage: storage);
    expect((await pages()).length, 4);
    await service.setPluginEnabled(demo, false);
    expect((await service.searchComicsAcrossEnabledPlugins('')).items, isEmpty);
    await expectLater(pages(), throwsA(isA<PluginDisabledError>()));
    await service.setPluginEnabled(demo, true);
    await service.unsubscribe(repo);
    await expectLater(pages(), throwsA(isA<RepositoryNotSubscribedError>()));
    expect(storage.values.keys.where((key) => key.startsWith('plugin.script:')),
        isEmpty);
    expect(requests, [repo, script]);
  });

  test(
      'invalid coordinates fail before download and malformed page data stays local',
      () async {
    await service.subscribe(repo);
    await expectLater(
        service.resolveComicChapterPages(
          repoUrl: repo,
          pluginId: demo,
          comicId: 'river',
          chapterId: 'https://images.test/p',
        ),
        throwsFormatException);
    expect(requests, [repo]);
    files[script] = '''
      $comicDemoSource
      globalThis.getChapterPages = async () => ({
        pages: [{index:0, url:'data:image/png;base64,!!private!!'}]
      });
    ''';
    await expectLater(
        pages(),
        throwsA(isA<FormatException>().having((error) => error.toString(),
            'diagnostic', isNot(contains('private')))));
    await service.importComicDemo();
    await expectLater(
        service.importLocalComicPlugin(
          id: demo,
          name: '离线漫画演示源',
          version: '1.0.0',
          sourceCode:
              comicDemoSource.replaceFirst('getChapterPages', 'getPlayUrl'),
        ),
        throwsFormatException);
    expect((await pages(local)).length, 4);
  });

  test('comic updates are read only until verified and reject a change of type',
      () async {
    await service.subscribe(repo);
    await pages();
    final before = Map.of(storage.values);
    files[repo] = files[repo]!.replaceFirst('1.0.0', '1.1.0');
    expect((await service.checkForUpdates()).single.latestVersion, '1.1.0');
    expect(storage.values, before);
    final newer = comicDemoSource.replaceFirst('1.0.0', '1.1.0');
    for (final bad in [
      newer.replaceFirst('getChapterPages', 'getPlayUrl'),
      newer.replaceFirst(demo, 'other'),
      newer.replaceFirst("'comic'", "'video'"),
    ]) {
      files[script] = bad;
      await expectLater(service.updatePlugin(demo), throwsFormatException);
      await expectLater(service.subscribe(repo), throwsFormatException);
      expect(storage.values, before);
    }
    files[repo] = files[repo]!.replaceFirst('"comic"', '"video"');
    await expectLater(service.updatePlugin(demo), throwsFormatException);
    await expectLater(service.subscribe(repo), throwsFormatException);
    expect(storage.values, before);
    files[repo] = files[repo]!.replaceFirst('"video"', '"comic"');
    files[script] = newer;
    expect((await service.updatePlugin(demo)).version, '1.1.0');
    files.clear();
    expect((await pages()).length, 4);
    expect((await service.listPlugins()).single.version, '1.1.0');
  });

  test('a refresh racing unsubscribe cannot restore an installed comic',
      () async {
    await service.subscribe(repo);
    await pages();
    files[repo] = files[repo]!.replaceFirst('1.0.0', '1.1.0');
    files[script] = 'invalid syntax!';
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      if (options.uri.toString() == script) await service.unsubscribe(repo);
      handler.next(options);
    }));
    await expectLater(
        service.subscribe(repo), throwsA(isA<RepositoryNotSubscribedError>()));
    expect(storage.values, isEmpty);
    await expectLater(pages(), throwsA(isA<RepositoryNotSubscribedError>()));
  });

  test('a revoked in-flight page result cannot be reused by the reader',
      () async {
    await service.subscribe(repo);
    files[script] = '''
      $comicDemoSource
      globalThis.getChapterPages = async () => {
        await sdk.http.get('https://page.test/authorize');
        return {pages: [{index:0, url:'https://page.test/img'}]};
      };
    ''';
    files['https://page.test/authorize'] = 'ok';
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      if (options.uri.host == 'page.test') {
        await service.setPluginEnabled(demo, false);
      }
      handler.next(options);
    }));
    await expectLater(pages(), throwsA(isA<PluginDisabledError>()));
    expect(requests, [repo, script, 'https://page.test/authorize']);
  });

  test('registered comic storage is scoped by host even after script mutation',
      () async {
    const second = 'https://repo.test/second/comic-index.json';
    files[second] = files[repo]!;
    const source = '''
      $comicDemoSource
      globalThis.search = async (key) => {
        manifest.id = 'forged';
        manifest.repo_url = 'https://repo.test/forged';
        const prior = await sdk.storage.get(key);
        await sdk.storage.set(key, 'saved');
        return [{mediaId:'river', title:'prior=' + prior}];
      };
    ''';
    files[script] = source;
    files['https://repo.test/second/examples/mock_comic_demo.js'] = source;
    await service.subscribe(repo);
    await service.subscribe(second);
    Future<String> prior(String url) async => (await service.searchComics(
            repoUrl: url, pluginId: demo, keyword: 'key'))
        .single
        .title;
    expect(await prior(repo), 'prior=');
    expect(await prior(repo), 'prior=saved');
    expect(await prior(second), 'prior=');
    expect(storage.values[jsonEncode([repo, demo, 'key'])], 'saved');
    final standalone = JsPluginRuntime(dio: dio, storage: storage);
    addTearDown(standalone.dispose);
    await standalone.loadPluginScript(source, repoUrl: repo);
    expect((await standalone.search('key')).single.title, 'prior=');
    await expectLater(standalone.getDetail('river'), throwsStateError);
    await expectLater(standalone.getPlayUrl('river:1'), throwsStateError);
  });

  test('mixed catalog filters both kinds and attributes only comic failures',
      () async {
    final catalog = jsonDecode(files[repo]!);
    catalog['plugins'].add({
      'id': 'video',
      'name': 'Video',
      'version': '1',
      'type': 'video',
      'script_url': './video.js',
    });
    files[repo] = jsonEncode(catalog);
    files['https://repo.test/plugins/video.js'] = '''
      globalThis.manifest = {id:'video', name:'Video', version:'1', type:'video'};
      globalThis.search = async () => [{mediaId:'film', title:'Film'}];
      globalThis.getDetail = async () => ({lines:[]});
      globalThis.getPlayUrl = async () => ({url:'https://cdn.test/film.mp4'});
    ''';
    await service.subscribe(repo);
    await service.importLocalComicPlugin(
        id: 'broken', name: 'Broken', version: '1', sourceCode: '''
          globalThis.search = async () => {throw Error('https://private.test/image');};
          globalThis.getDetail = async () => ({});
          globalThis.getChapterPages = async () => ({});
        ''');
    final comics = await service.searchComicsAcrossEnabledPlugins('沿河');
    expect(comics.items.single.plugin.repoUrl, repo);
    expect(comics.items.single.item.mediaId, 'river');
    expect(comics.failures.single.pluginId, 'broken');
    expect(comics.failures.single.error.toString(),
        isNot(contains('private.test')));
    await expectLater(
        service.checkComicAuthorization(repoUrl: repo, pluginId: 'video'),
        throwsStateError);
    expect(requests, [repo, script]);
    final video = await service.searchAcrossEnabledPlugins('');
    expect(video.items.single.item.mediaId, 'film');
    expect(video.failures, isEmpty);
  });

  test('chapter-only SDK preserves per-page headers in real loopback requests',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <List<String?>>[];
    server.listen((request) {
      seen.add([
        request.headers.value('referer'),
        request.headers.value('user-agent')
      ]);
      request.response.write('ok');
      request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/image';
    await service.importLocalComicPlugin(
        id: 'loopback', name: 'Loop', version: '1', sourceCode: '''
          globalThis.search = async () => [];
          globalThis.getDetail = async () => ({});
          globalThis.getChapterPages = async (chapterId) => {
            if (chapterId !== 'river:2') throw Error('wrong chapter');
            return {pages: [
              {index:0, url:'$url', httpHeaders:{Referer:'https://source.test/0', 'User-Agent':'First'}},
              {index:1, url:'$url', headers:{Referer:'https://source.test/1', 'User-Agent':'Second'}}
            ]};
          };
        ''');
    final images = await service.resolveComicChapterPages(
        repoUrl: local,
        pluginId: 'loopback',
        comicId: 'river',
        chapterId: 'river:2');
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    for (final image in images) {
      expect(image.width, isNull);
      final request = await client.getUrl(Uri.parse(image.url));
      image.httpHeaders.forEach(request.headers.set);
      final response = await request.close();
      expect(await utf8.decoder.bind(response).join(), 'ok');
    }
    expect(seen, [
      ['https://source.test/0', 'First'],
      ['https://source.test/1', 'Second'],
    ]);
  });
}
