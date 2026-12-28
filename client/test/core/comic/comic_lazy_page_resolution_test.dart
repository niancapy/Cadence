import 'dart:async';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../plugin/image_fixture.dart';

class _Loopback extends HttpOverrides {}

void main() {
  final pages = List.generate(
      200, (i) => ComicPageSource(index: i, isLazy: true, pageToken: 'p$i'));

  testWidgets('200 pages open with only the first five resolutions',
      (tester) async {
    final calls = <int>[];
    final loader =
        ComicImagePreloader(pageUrlResolver: (page, {cancelToken}) async {
      calls.add(page.index);
      throw const PluginStructuredError(PluginFailureCode.lockedChapter);
    });
    addTearDown(loader.dispose);
    loader.show(pages, [0]);
    await tester.pump();
    expect(calls, [0, 1, 2, 3, 4]);
  });

  testWidgets('only resolve the window, cancel stale work and cap concurrency',
      (tester) async {
    final tokens = <int, CancelToken>{};
    final gate = Completer<void>();
    var active = 0;
    final concurrency = <int>[];
    final pageTokens = <String?>[];
    final loader =
        ComicImagePreloader(pageUrlResolver: (page, {cancelToken}) async {
      tokens[page.index] = cancelToken!;
      pageTokens.add(page.pageToken);
      concurrency.add(++active);
      await gate.future;
      active--;
      throw const PluginStructuredError(PluginFailureCode.lockedChapter);
    });
    addTearDown(loader.dispose);
    loader.show(pages, [0]);
    expect(tokens.keys, [0, 1]);
    loader.show(pages, [100]);
    expect(tokens.values.every((token) => token.isCancelled), isTrue);
    gate.complete();
    await tester.pump();
    expect(concurrency, everyElement(lessThanOrEqualTo(2)));
    expect(pageTokens, tokens.keys.map((i) => 'p$i'));
    expect(tokens.keys, unorderedEquals([0, 1, 99, 100, 101, 102, 103, 104]));
  });

  for (final code in [
    PluginFailureCode.challengeRequired,
    PluginFailureCode.loginRequired,
    PluginFailureCode.lockedChapter
  ]) {
    testWidgets('terminal $code is classified once', (tester) async {
      var calls = 0;
      final loader =
          ComicImagePreloader(pageUrlResolver: (page, {cancelToken}) async {
        calls++;
        throw PluginStructuredError(code);
      });
      addTearDown(loader.dispose);
      loader.show([pages.first], [0]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(calls, 1);
      expect(loader.stateOf(pages.first).failure,
          PluginFailure.values.byName(code.name));
    });
  }

  for (final status in [403, 410]) {
    test(
        'refresh HTTP $status once and resolve again on manual retry',
        () => HttpOverrides.runWithHttpOverrides(() async {
              final fixture = await imageFixture(2, 2);
              final server =
                  await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
              addTearDown(() => server.close(force: true));
              final paths = <String>[];
              server.listen((request) async {
                paths.add(request.uri.path);
                if (paths.length == 1) {
                  request.response.statusCode = status;
                } else {
                  request.response.add(fixture.png);
                }
                await request.response.close();
              });
              var calls = 0;
              final loader = ComicImagePreloader(
                  pageUrlResolver: (page, {cancelToken}) async => ComicPage(
                      index: page.index,
                      url: 'http://127.0.0.1:${server.port}/${++calls}'));
              addTearDown(loader.dispose);
              final page = pages.first;
              for (var i = 0; i < 2; i++) {
                final done = Completer<void>();
                void check() {
                  if (!loader.stateOf(page).isLoading) done.complete();
                }

                loader.addListener(check);
                if (i == 0) {
                  loader.show([page], [0]);
                } else {
                  loader.retry(page);
                }
                await done.future.timeout(const Duration(seconds: 5));
                loader.removeListener(check);
                expect(loader.image(page)?.width, 2);
              }
              expect(paths, ['/1', '/2', '/3']);
            }, _Loopback()));
  }
}
