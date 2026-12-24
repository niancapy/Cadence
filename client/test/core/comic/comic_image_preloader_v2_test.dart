import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_disk_image_cache.dart';
import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../loopback_server.dart';
import '../plugin/image_fixture.dart';

class _Loopback extends HttpOverrides {}

List<ComicPageSource> _pages(int length) => List.generate(
    length, (i) => ComicPageSource(index: i, url: 'https://pages.test/$i'));

ui.Image _pixel() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(1, 1);
  } finally {
    picture.dispose();
  }
}

void main() {
  testWidgets(
      'short chapters wait for 75%, expire at ten minutes and require fresh resolution',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    ComicMedia chapter(String id) => ComicMedia(
        book: (repoUrl: 'local://custom', pluginId: 'test', mediaId: 'book'),
        position: ComicPosition(id, 0));
    var loads = 0;
    final reader = LocalComicController(
        store: LocalComicStore(),
        loadPages: (_) async {
          loads++;
          return _pages(3);
        },
        loadImage: (_) async => _pixel());
    addTearDown(reader.dispose);
    await reader.openChapter(chapter('one'));
    reader.setNextChapterHint(chapter('two'));
    reader.onUserViewport(ComicPosition('one', 1));
    await tester.pump();
    expect(loads, 1);
    reader.onUserViewport(ComicPosition('one', 2));
    await tester.pump();
    expect(reader.prefetchedNextChapterId, 'two');
    await tester.pump(const Duration(minutes: 9, seconds: 59));
    expect(reader.prefetchedNextChapterId, 'two');
    await tester.pump(const Duration(seconds: 1));
    expect(reader.prefetchedNextChapterId, isNull);
    expect(await reader.openChapter(chapter('two')), isTrue);
    expect(loads, 3);
  });

  test(
      'plain images hit disk, private cross-origin redirects and no-store never replay',
      () => HttpOverrides.runWithHttpOverrides(() async {
            final fixture = await imageFixture(2, 2);
            final origin =
                await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            final target =
                await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            addTearDown(() => origin.close(force: true));
            addTearDown(() => target.close(force: true));
            final counts = <String, int>{};
            final headers = <String?>[];
            origin.listen((request) async {
              final path = request.uri.path;
              counts[path] = (counts[path] ?? 0) + 1;
              if (path == '/redirect') {
                headers.add(request.headers.value('X-Private'));
                await request.response.redirect(
                    Uri.parse('http://127.0.0.1:${target.port}/page'));
              } else {
                if (path == '/private') {
                  request.response.headers.set('cache-control', 'no-store');
                }
                request.response.add(fixture.png);
                await request.response.close();
              }
            });
            target.listen((request) {
              headers.add(request.headers.value('X-Private'));
              request.response.add(fixture.png);
              request.response.close();
            });
            final disk = ComicDiskImageCache();
            final loader = ComicImagePreloader(disk: disk)
              ..setChapter(
                  ComicMedia(book: (
                    repoUrl: 'local://custom',
                    pluginId: 'id',
                    mediaId: 'book'
                  ), position: ComicPosition('one', 0)),
                  1,
                  spread: false)
              ..configure(maxEncodedBytes: 0);
            addTearDown(loader.dispose);
            for (final path in [
              'plain',
              'plain',
              'redirect',
              'redirect',
              'private',
              'private'
            ]) {
              if (path != 'plain') loader.configure(maxEncodedBytes: 1024);
              final page = ComicPageSource(
                  index: 0,
                  url: 'http://127.0.0.1:${origin.port}/$path',
                  httpHeaders:
                      path == 'redirect' ? {'X-Private': 'local'} : {});
              loader.show([page], [0]);
              await until('frame', () => loader.stateOf(page).isReady);
            }
            expect(counts, {'/plain': 1, '/redirect': 2, '/private': 2});
            expect(headers, ['local', null, 'local', null]);
            expect(disk.directory!.listSync(recursive: true).whereType<File>(),
                hasLength(1));
          }, _Loopback()));

  test('spread, forward chunk, previous spread, next chapter share three slots',
      () async {
    final pages = _pages(10);
    final next = _pages(3);
    final order = <ComicPageSource>[];
    final pending = <Completer<ui.Image>>[];
    final loader = ComicImagePreloader(load: (page) {
      order.add(page);
      pending.add(Completer());
      return pending.last.future;
    });
    addTearDown(loader.dispose);
    loader.show(pages, [2, 3]);
    loader.show(pages, [2, 3]);
    expect(order, pages.sublist(2, 5));
    expect(loader.stateOf(pages[6]).phase, ComicPageLoadPhase.queued);
    loader.warmNext(
        ComicMedia(book: (
          repoUrl: 'local://custom',
          pluginId: 'test',
          mediaId: 'book'
        ), position: ComicPosition('second', 0)),
        next);
    for (var i = 0; i < 10; i++) {
      expect(pending.length - i, inInclusiveRange(1, 3));
      pending[i].complete(_pixel());
      await Future<void>.delayed(Duration.zero);
    }
    expect(
        order, [...pages.sublist(2, 8), pages[1], pages[0], next[0], next[1]]);
    expect(loader.stateOf(next.last).phase, ComicPageLoadPhase.idle);
  });

  test('jump cancels every old transport and re-entry ignores late results',
      () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      request.cancelToken!.whenCancel.then(handler.reject);
    }));
    resetPluginImageClient(dio);
    addTearDown(resetPluginImageClient);
    final pages = _pages(30);
    final loader = ComicImagePreloader();
    addTearDown(loader.dispose);
    loader.show(pages, [0]);
    await until('first chunk', () => requests.length == 3);
    loader.show(pages, [20]);
    await until('jump', () => requests.length == 6);
    expect(requests.take(3).every((r) => r.cancelToken!.isCancelled), isTrue);
    for (final page in pages.take(5)) {
      expect(loader.stateOf(page).phase, ComicPageLoadPhase.idle);
      expect(loader.error(page), isNull);
    }
    loader.invalidate();
    await until(
        'invalidate', () => requests.every((r) => r.cancelToken!.isCancelled));
    final old = Completer<ui.Image>();
    final fresh = _pixel();
    var calls = 0;
    final another = ComicImagePreloader(load: (p) {
      if (p.index == 0 && calls++ == 0) return old.future;
      return Future.value(p.index == 0 ? fresh : _pixel());
    });
    addTearDown(another.dispose);
    another.show(pages, [0]);
    another.show(pages, [20]);
    another.show(pages, [0]);
    final stale = _pixel();
    old.complete(stale);
    await until('late decode', () => stale.debugDisposed);
    expect(another.image(pages.first), same(fresh));
  });

  testWidgets('retry budget is exactly 400 and 1200 ms, manual retry resets it',
      (tester) async {
    var calls = 0;
    final pages = _pages(1);
    final loader = ComicImagePreloader(load: (page) async {
      calls++;
      if (calls < 4) throw TimeoutException('secret');
      return _pixel();
    });
    addTearDown(loader.dispose);
    loader.show(pages, [0]);
    await tester.pump();
    for (final delay in [399, 1199]) {
      final before = calls;
      await tester.pump(Duration(milliseconds: delay));
      expect(calls, before);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, before + 1);
    }
    final failure = loader.stateOf(pages.first);
    expect(failure.attempt, 2);
    expect(failure.errorMessage, PluginFailure.timeout.message);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 3);
    loader.retry(pages.first);
    await tester.pump();
    expect(calls, 4);
    expect(loader.stateOf(pages.first).attempt, 0);
    expect(loader.stateOf(pages.first).isReady, isTrue);
  });

  test(
      '503 and 429 back off, 403/404 and decode failures stop, known length reports progress',
      () => HttpOverrides.runWithHttpOverrides(() async {
            final fixture = await imageFixture(2, 2);
            final server =
                await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            addTearDown(() => server.close(force: true));
            final counts = <int, int>{};
            server.listen((req) async {
              final status = int.parse(req.uri.pathSegments.first);
              final count = counts[status] = (counts[status] ?? 0) + 1;
              if (status == 200 || count == 3) {
                final bytes = status == 200 ? [1, 2, 3] : fixture.png;
                req.response.contentLength = bytes.length;
                req.response.add(bytes);
              } else {
                req.response.statusCode = status;
              }
              await req.response.close();
            });
            final loader = ComicImagePreloader();
            addTearDown(loader.dispose);
            final pages = [
              for (final (index, code) in [503, 429, 403, 404, 200].indexed)
                ComicPageSource(
                    index: index,
                    url: 'http://127.0.0.1:${server.port}/$code?secret')
            ];
            final phases = <ComicPageLoadState>[];
            loader.onStateChanged =
                () => phases.add(loader.stateOf(pages.first));
            loader.show(pages, [0]);
            await until('recovered',
                () => pages.every((p) => !loader.stateOf(p).isLoading));
            expect(counts, {503: 3, 429: 3, 403: 1, 404: 1, 200: 1});
            expect(phases.any((s) => s.progress == 1), isTrue);
            expect(phases.any((s) => s.phase == ComicPageLoadPhase.decoding),
                isTrue);
            expect(loader.stateOf(pages.first).isReady, isTrue);
            expect(loader.stateOf(pages[1]).isReady, isTrue);
            expect(loader.stateOf(pages[2]).errorMessage,
                PluginFailure.http403.message);
            expect(loader.stateOf(pages[3]).errorMessage,
                PluginFailure.http404.message);
            expect(loader.stateOf(pages[4]).errorMessage,
                PluginFailure.decode.message);
          }, _Loopback()));

  test(
      '50 pages release native handles and keep the visible pixel pinned under pressure',
      () async {
    final images = <ui.Image>[];
    final loader = ComicImagePreloader(load: (_) async {
      images.add(_pixel());
      return images.last;
    })
      ..configure(maxDecodedBytes: 8);
    final pages = _pages(50);
    for (var i = 0; i < 50; i++) {
      loader.show(pages, [i]);
      await Future<void>.delayed(Duration.zero);
      expect(loader.image(pages[i])?.debugDisposed, isFalse);
      expect(
          images.where((i) => !i.debugDisposed).length, lessThanOrEqualTo(2));
    }
    loader.dispose();
    expect(images.every((i) => i.debugDisposed), isTrue);
  });

  test(
      'transform and header identity, encoded LRU hits and forced refetch preserve pixels',
      () => HttpOverrides.runWithHttpOverrides(() async {
            final fixture = await imageFixture(4, 4);
            final server =
                await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            addTearDown(() => server.close(force: true));
            final seen = <String?>[];
            server.listen((req) {
              seen.add(req.headers.value('x-private'));
              req.response.add(fixture.png);
              req.response.close();
            });
            final loader = ComicImagePreloader()
              ..configure(maxEncodedBytes: fixture.png.length * 2);
            addTearDown(loader.dispose);
            ComicPageSource source(String header, String type) =>
                ComicPageSource(
                    index: 0,
                    url: 'http://127.0.0.1:${server.port}/asset',
                    httpHeaders: {'X-Private': header},
                    imageTransform: PluginImageTransform.fromJson(
                        {'type': type, 'count': 2}));
            Future<List<int>> display(ComicPageSource page,
                {bool force = false}) async {
              if (force) {
                loader.retry(page);
              } else {
                loader.show([page], [0]);
              }
              await until(
                  'decode',
                  () =>
                      loader.image(page) != null || loader.error(page) != null);
              return imageRgba(loader.image(page)!);
            }

            const vertical = 'reverseVerticalStrips';
            const horizontal = 'reverseHorizontalStrips';
            final pixels = await display(source('a', vertical));
            expect(await display(source('a', horizontal)),
                isNot(orderedEquals(pixels)));
            expect(await display(source('a', vertical)), orderedEquals(pixels));
            expect(seen, ['a', 'a']);
            await display(source('b', vertical));
            final last = source('a', horizontal);
            await display(last);
            expect(seen, ['a', 'a', 'b', 'a']);
            await display(last, force: true);
            expect(seen, hasLength(5));
          }, _Loopback()));
}
