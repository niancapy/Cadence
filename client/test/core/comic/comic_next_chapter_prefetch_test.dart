import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_disk_image_cache.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../loopback_server.dart';
import '../plugin/image_fixture.dart';
import '../plugin/test_runtime.dart';

const _repo = 'https://repo.test/index.v2.json';
const _id = 'kei.zh.demo';
ComicMedia _chapter(String id, [int page = 0]) => ComicMedia(
    book: (repoUrl: _repo, pluginId: _id, mediaId: 'book'),
    position: ComicPosition(id, page));
List<ComicPageSource> _pages(String id, int count) => List.generate(
    count,
    (index) =>
        ComicPageSource(index: index, url: 'https://pages.test/$id/$index'));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('legacy defaults, strict fields and settings round trip', () async {
    final prefs = await SharedPreferences.getInstance();
    const key = 'cadence_comic_library';
    final data = <String, dynamic>{
      'books': [],
      'layout': 'strip',
      'fit': 'width',
      'single_cover': false,
    };
    await prefs.setString(key, jsonEncode(data));
    final store = LocalComicStore();
    await store.load();
    expect(store.settings.preloadAheadPages, 4);
    expect(store.settings.prefetchNextChapter, isTrue);
    await store.setPreferences(store.settings
        .copyWith(preloadAheadPages: 6, prefetchNextChapter: false));
    final restored = LocalComicStore();
    await restored.load();
    expect(restored.settings.preloadAheadPages, 6);
    expect(restored.settings.prefetchNextChapter, isFalse);
    for (final invalid in [
      {'preload_ahead_pages': 3},
      {'preload_ahead_pages': 4.0},
      {'prefetch_next_chapter': 'yes'},
      {'prefetch_next_chapter': null},
    ]) {
      await prefs.setString(key, jsonEncode({...data, ...invalid}));
      await expectLater(LocalComicStore().load(), throwsFormatException);
    }
    await expectLater(
        store.setPreferences(const ComicPreferences(preloadAheadPages: 8)),
        throwsFormatException);
  });

  test(
      'last three pages require ready viewport, then reuse the authorized table and two frames',
      () async {
    final fixture = await imageFixture(2, 2);
    final gate = Completer<void>();
    final loads = <String>[], decoded = <String>[], checks = <String>[];
    final reader = LocalComicController(
      store: LocalComicStore(),
      loadPages: (media) async {
        loads.add(media.position.chapterId);
        return _pages(media.position.chapterId, 8);
      },
      canReuse: (media) async {
        checks.add(media.position.chapterId);
        return true;
      },
      loadImage: (page) async {
        if (page.url.endsWith('one/5')) await gate.future;
        decoded.add(page.url);
        final codec = await ui.instantiateImageCodec(fixture.png);
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      },
    );
    addTearDown(reader.dispose);
    await reader.openChapter(_chapter('one', 4));
    reader.setNextChapterHint(_chapter('two'));
    await until('page 4', () => reader.pageState(4).isReady);
    expect(loads, ['one']);
    reader.onUserViewport(ComicPosition('one', 5));
    expect(reader.nextChapterPrefetchState, ComicNextChapterPrefetchState.idle);
    gate.complete();
    await until(
        'two warm pages', () => reader.prefetchedNextChapterId == 'two');
    expect(
        decoded.where((s) => s.contains('/two/')),
        unorderedEquals(
            ['https://pages.test/two/0', 'https://pages.test/two/1']));
    expect(await reader.openChapter(_chapter('two')), isTrue);
    expect(reader.pageState(0).isReady, isTrue);
    expect(reader.pageState(1).isReady, isTrue);
    expect(reader.prefetchedNextChapterId, isNull);
    expect(loads, ['one', 'two']);
    expect(checks, ['two', 'two']);
    expect(reader.store[reader.current!.book]!.readChapterIds, isEmpty);
  });

  test(
      'switch and close abort page table tokens, late completions cannot replace a new book',
      () async {
    final tokens = <CancelToken>[];
    final tables = <Completer<List<ComicPageSource>>>[];
    final reader = LocalComicController(
        store: LocalComicStore(),
        loadPages: (media, {CancelToken? cancelToken}) {
          tokens.add(cancelToken!);
          tables.add(Completer());
          return tables.last.future;
        },
        loadImage: (_) => Future.error(const FormatException()));
    addTearDown(reader.dispose);
    final old = reader.openChapter(_chapter('one'));
    await until('first', () => tables.isNotEmpty);
    final current = reader.openChapter(_chapter('two'));
    expect(tokens.first.isCancelled, isTrue);
    await until('second', () => tables.length == 2);
    tables[1].complete(_pages('two', 1));
    expect(await current, isTrue);
    tables.first.complete(_pages('one', 2));
    expect(await old, isFalse);
    final third = reader.openChapter(_chapter('three'));
    await until('third', () => tables.length == 3);
    reader.cancelPending();
    expect(tokens.last.isCancelled, isTrue);
    tables.last.complete(_pages('three', 1));
    expect(await third, isFalse);
    expect(reader.current!.position.chapterId, 'two');
  });

  group('QuickJS and real HTTP images', () {
    setUpAll(() => buildQuickJs(directory: 'prefetch_quickjs_test'));
    for (final change in [
      'disable',
      'uninstall',
      'unsubscribe',
      'hide NSFW',
      'closed reader',
      'preference'
    ]) {
      test('$change cancels speculation and blocks stale cache hits', () async {
        final fixture = await imageFixture(2, 2);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final base = 'http://127.0.0.1:${server.port}';
        final requests = <String>[];
        final held = <CancelToken>[];
        final images = Dio();
        images.interceptors
            .add(InterceptorsWrapper(onRequest: (request, handler) {
          if (request.uri.path.startsWith('/two')) {
            held.add(request.cancelToken!);
          }
          handler.next(request);
        }));
        resetPluginImageClient(images);
        addTearDown(resetPluginImageClient);
        server.listen((request) {
          requests.add(request.uri.path);
          if (request.uri.path.startsWith('/two')) return;
          request.response.add(fixture.png);
          request.response.close();
        });
        final manifest = {
          'schemaVersion': 2,
          'id': _id,
          'name': 'Comic',
          'version': '1.0',
          'mediaType': 'comic',
          'lang': 'zh-Hans',
          'nsfw': change == 'hide NSFW',
          'capabilities': ['search', 'detail', 'pages'],
        };
        final script = utf8.encode('''
          globalThis.manifest=${jsonEncode(manifest)};
          globalThis.search=async()=>({items:[],hasNextPage:false});
          globalThis.getDetail=async()=>({});
          globalThis.getChapterPages=async(book,id)=>{
            if (id==='two' && ${change == 'preference'}) await cadence.http.get('$base/table');
            return {pages:[0,1].map(index=>({index,url:'$base/'+id+'/'+index}))};
          };
        ''');
        final index = jsonEncode({
          'schemaVersion': 2,
          'repo': {'id': 'demo', 'name': 'Demo'},
          'plugins': [
            {
              ...manifest,
              'iconUrl': './icon.png',
              'scriptUrl': './demo.js',
              'sha256': sha256.convert(script).toString()
            }
          ],
        });
        final dio = Dio();
        dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
          if (request.uri.path == '/table') {
            held.add(request.cancelToken!);
            request.cancelToken!.whenCancel.then(handler.reject);
            return;
          }
          handler.resolve(Response<dynamic>(
              requestOptions: request,
              statusCode: 200,
              data: request.uri.path.endsWith('.json') ? index : script));
        }));
        addTearDown(() => dio.close(force: true));
        final service =
            PluginRepositoryService(dio: dio, storage: MemoryStorage())
              ..showNsfw = true;
        addTearDown(service.dispose);
        await service.subscribe(_repo);
        await service.installPlugin(repoUrl: _repo, pluginId: _id);
        final disk = ComicDiskImageCache();
        final reader = createLocalComic(service, disk: disk);
        addTearDown(reader.dispose);
        expect(await reader.openChapter(_chapter('one', 1)), isTrue);
        final first = reader.pages.last;
        await until('chapter ready',
            () => reader.pageState(1).isReady && reader.pageState(0).isReady);
        final key = comicImageKey(
            reader.current, service.registrationGeneration(_repo, _id), first);
        expect(await disk.read(key), fixture.png);
        final root = disk.directory!;
        final image = reader.images.image(first)!;
        if (change == 'closed reader') {
          reader.onViewportRequested = null;
          reader.setNextChapterHint(null);
          reader.cancelPending();
          await reader.flush();
          await until('image released', () => image.debugDisposed);
          expect(await disk.read(key), isNull);
          final before = List.of(requests);
          await reader
              .setPreferences(reader.settings.copyWith(preloadAheadPages: 6));
          await reader.setPreferences(
              reader.settings.copyWith(prefetchNextChapter: false));
          await Future<void>.delayed(const Duration(milliseconds: 250));
          expect(requests, before);
          expect(await disk.read(key), isNull);
          expect(root.existsSync(), isFalse);
          expect(await reader.openChapter(_chapter('one', 1)), isTrue);
          await until('reopened', () => reader.pageState(1).isReady);
          expect(reader.settings.preloadAheadPages, 6);
          expect(reader.settings.prefetchNextChapter, isFalse);
          expect(requests.length, greaterThan(before.length));
          return;
        }
        reader.setNextChapterHint(_chapter('two'));
        await until(
            'in-flight',
            () => change == 'preference'
                ? held.length == 1
                : requests.where((p) => p.startsWith('/two')).length == 2);
        expect(reader.nextChapterPrefetchState,
            ComicNextChapterPrefetchState.loading);
        final before = List.of(requests);
        switch (change) {
          case 'disable':
            await service.setPluginEnabled(_id, false, repoUrl: _repo);
          case 'uninstall':
            await service.uninstallExtension(_repo, _id);
          case 'unsubscribe':
            await service.unsubscribe(_repo);
          case 'hide NSFW':
            service.showNsfw = false;
          case 'preference':
            await reader.setPreferences(
                reader.settings.copyWith(prefetchNextChapter: false));
        }
        expect(held, isNotEmpty);
        await until(
            'cancelled', () => held.every((token) => token.isCancelled));
        expect(reader.nextChapterPrefetchState,
            ComicNextChapterPrefetchState.idle);
        if (change == 'preference') {
          expect(reader.images.image(first), same(image));
          expect(reader.pageState(1).isReady, isTrue);
        } else {
          expect(reader.pages, isEmpty);
          expect(image.debugDisposed, isTrue);
          expect(reader.images.image(first), isNull);
          expect(await disk.read(key), isNull);
          expect(root.existsSync(), isFalse);
          reader.retryPage(1);
          expect(await reader.openChapter(_chapter('one')), isFalse);
        }
        expect(requests, before);
      });
    }
  });
}
