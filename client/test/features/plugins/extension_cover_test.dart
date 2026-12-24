import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_crypto.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/comic/widgets/comic_cover_art.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/plugins/widgets/plugin_network_image.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loopback extends HttpOverrides {}

Future<bool> _resolve(PluginNetworkImage provider) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final done = Completer<bool>();
  final listener = ImageStreamListener((info, _) {
    info.dispose();
    done.complete(true);
  }, onError: (_, __) => done.complete(false));
  stream.addListener(listener);
  try {
    return await done.future.timeout(const Duration(seconds: 5));
  } finally {
    stream.removeListener(listener);
  }
}

void main() {
  testWidgets('GIF magic keeps both frames in the reader and network provider',
      (tester) async {
    final loader = ComicImagePreloader();
    final frames = <int>[];
    final covers = <int>[];
    final transform = PluginImageTransform.fromJson({
      'type': 'stripMap',
      'axis': 'vertical',
      'strips': [
        [0, 3, 1]
      ]
    });
    late HttpServer server;
    late ImageStream stream;
    late ImageStreamListener listener;
    await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen((request) async {
            // Two opaque 1x1 frames, black then white.
            request.response.add(base64Decode(
                'R0lGODlhAQABAIAAAAAAAP///yH5BAAFAAAALAAAAAABAAEAAAICRAEAIfkEAAUAAAAsAAAAAAEAAQAAAgJMAQA7'));
            await request.response.close();
          });
          final url = 'http://127.0.0.1:${server.port}/asset';
          final page =
              ComicPageSource(index: 0, url: url, imageTransform: transform);
          loader.addListener(() async {
            final image = loader.image(page)!.clone();
            try {
              frames.add((await image.toByteData())!.getUint8(0));
            } finally {
              image.dispose();
            }
          });
          loader.show([page], [0]);
          stream = PluginNetworkImage(url, const {}, transform: transform)
              .resolve(ImageConfiguration.empty);
          listener = ImageStreamListener((info, _) async {
            try {
              covers.add((await info.image.toByteData())!.getUint8(0));
            } finally {
              info.dispose();
            }
          });
          stream.addListener(listener);
        }, _Loopback()));
    try {
      for (var i = 0;
          i < 100 && (frames.length < 2 || covers.length < 2);
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(frames, [0, 255]);
      expect(covers, [0, 255]);
    } finally {
      stream.removeListener(listener);
      loader.dispose();
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('R2 P1-A failed keys leave pending cache and retry independently',
      (tester) async {
    await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          final first = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final second = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final url = 'http://127.0.0.1:${first.port}';
          final cache = PaintingBinding.instance.imageCache;
          final seen = <String?>[];
          var requests = 0;
          var loops = 0;
          first.listen((request) async {
            if (request.uri.path == '/invalid') {
              request.response.write('broken image');
              await request.response.close();
              return;
            }
            if (request.uri.path == '/loop') {
              loops++;
              await request.response.redirect(Uri.parse('/loop'));
              return;
            }
            seen.add(request.headers.value('x-private'));
            await request.response
                .redirect(Uri.parse('http://127.0.0.1:${second.port}/image'));
          });
          second.listen((request) async {
            requests++;
            if (requests == 1) {
              request.response.statusCode = 503;
            } else {
              request.response.add(base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
            }
            await request.response.close();
          });
          try {
            PluginNetworkImage image(String token) =>
                PluginNetworkImage('$url/cover', {'X-Private': token});
            final failed = image('first');
            final loop = PluginNetworkImage('$url/loop', const {});
            expect(await _resolve(failed), isFalse);
            expect(cache.statusForKey(failed).pending, isFalse);
            expect(await _resolve(image('first')), isTrue);
            expect(requests, 2);
            expect(await _resolve(image('other')), isTrue);
            expect(await _resolve(image('first')), isTrue);
            expect(seen, ['first', 'first', 'other']);
            expect(await _resolve(loop), isFalse);
            expect(loops, 6);
            expect(cache.statusForKey(loop).pending, isFalse);
            final invalid = PluginNetworkImage('$url/invalid', const {});
            expect(await _resolve(invalid), isFalse);
            expect(cache.statusForKey(invalid).pending, isFalse);
          } finally {
            await first.close(force: true);
            await second.close(force: true);
          }
        }, _Loopback()));
  });

  testWidgets(
      'encrypted covers retry by full key without poisoning other transforms',
      (tester) async {
    await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final url = 'http://127.0.0.1:${server.port}/cover';
          const png =
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
          const params = {
            'type': 'aesDecrypt',
            'cipher': 'CBC',
            'key': '0123456789abcdef',
            'iv': 'fedcba9876543210'
          };
          final cipher = base64Decode(pluginCrypto('crypto.aesEncrypt',
              {...params, 'plaintext': png, 'inputEncoding': 'base64'}));
          var calls = 0;
          server.listen((request) async {
            calls++;
            request.response.add(switch (calls) {
              1 => [1, 2, 3],
              2 || 3 => cipher,
              4 => [0, 1, 2, 3],
              _ => base64Decode(png),
            });
            await request.response.close();
          });
          PluginNetworkImage provider(Map<String, dynamic> json) =>
              PluginNetworkImage(url, const {'X-Private': 'fixture'},
                  transform: PluginImageTransform.fromJson(json));
          final encrypted = provider(params);
          final other = provider({...params, 'key': 'abcdefghijklmnop'});
          final pixel = provider({
            'type': 'tileGrid',
            'rows': 1,
            'cols': 2,
            'mapping': [0, 1]
          });
          final cache = PaintingBinding.instance.imageCache;
          try {
            expect(await _resolve(encrypted), isFalse);
            expect(cache.statusForKey(encrypted).pending, isFalse);
            expect(await _resolve(provider(params)), isTrue);
            expect(await _resolve(other), isFalse);
            expect(cache.statusForKey(other).pending, isFalse);
            expect(await _resolve(encrypted), isTrue);
            expect(calls, 3);
            expect(await _resolve(pixel), isFalse);
            expect(cache.statusForKey(pixel).pending, isFalse);
            expect(await _resolve(pixel), isTrue);
            expect(
                await _resolve(provider({
                  'mapping': [0, 1],
                  'type': 'tileGrid',
                  'cols': 2,
                  'rows': 1
                })),
                isTrue);
            expect(calls, 5);
          } finally {
            cache.evict(encrypted);
            cache.evict(pixel);
            await server.close(force: true);
          }
        }, _Loopback()));
  });

  test(
      'deep cache keys snapshot mutable nested JSON and inherit covers only within origin',
      () {
    final row = [0, 0, 1];
    final t = PluginImageTransform.fromJson({
      'type': 'stripMap',
      'axis': 'vertical',
      'strips': [row]
    });
    row[2] = 3;
    final copy = PluginImageTransform.fromJson({
      'strips': [
        [0, 0, 1]
      ],
      'type': 'stripMap',
      'axis': 'vertical'
    });
    const url = 'https://cover.test/start';
    final a = PluginNetworkImage(url, const {'A': '1', 'B': '2'}, transform: t);
    final b =
        PluginNetworkImage(url, const {'B': '2', 'A': '1'}, transform: copy);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(PluginNetworkImage(url, a.headers)));
    expect(a, isNot(PluginNetworkImage(url, const {'A': '1'}, transform: t)));
    final entry = ComicShelfEntry(
        pluginId: 'test',
        repoUrl: '',
        mediaId: 'one',
        title: 'One',
        coverUrl: url,
        coverTransform: t);
    expect(entry.copyWith(title: 'Two').coverTransform, t);
    expect(
        entry.copyWith(coverUrl: 'https://cover.test/new').coverTransform, t);
    expect(
        entry.copyWith(coverUrl: 'https://cover.test:8443/new').coverTransform,
        isNull);
    expect(
        entry
            .copyWith(coverUrl: 'https://cdn.test/new', coverTransform: copy)
            .coverTransform,
        same(copy));
  });

  test('review P0-1 only inherit headers for same-origin detail covers', () {
    const original = 'https://cover.test/old';
    const headers = {'X-Private': 'fixture'};
    expect(inheritedCoverHeaders(original, '', headers), headers);
    expect(inheritedCoverHeaders(original, 'https://cover.test/new', headers),
        headers);
    expect(
        inheritedCoverHeaders(original, 'https://cover.test:8443/new', headers),
        isEmpty);
    expect(inheritedCoverHeaders(original, 'https://cdn.test/new', headers),
        isEmpty);
  });
  for (final comic in [false, true]) {
    testWidgets(
        'review P0-1 keeps same-origin cover headers and drops them across 302 (comic=$comic)',
        (tester) async {
      final received = await tester
          .runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
                final first =
                    await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
                final second =
                    await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
                final seen = <String?>[];
                const headers = {'X-Private': 'fixture'};
                final url = 'http://127.0.0.1:${first.port}/start';
                try {
                  first.listen((r) async {
                    seen.add(r.headers.value('X-Private'));
                    await r.response.redirect(Uri.parse(r.uri.path == '/start'
                        ? '/next'
                        : 'http://127.0.0.1:${second.port}/cover.png'));
                  });
                  second.listen((r) async {
                    seen.add(r.headers.value('X-Private'));
                    r.response.add(base64Decode(
                        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
                    await r.response.close();
                  });
                  final artwork = comic
                      ? ComicCoverArtwork(
                          comic: ComicShelfEntry(
                              pluginId: 'test',
                              repoUrl: '',
                              mediaId: 'one',
                              title: 'One',
                              coverUrl: url,
                              coverHeaders: headers))
                      : VideoPosterArtwork(
                          mediaId: 'one', coverUrl: url, coverHeaders: headers);
                  await tester.pumpWidget(MaterialApp(home: artwork));
                  final image = tester.widget<Image>(find.byType(Image));
                  final stream = image.image.resolve(ImageConfiguration.empty);
                  final done = Completer<void>();
                  final listener = ImageStreamListener((info, _) {
                    info.dispose();
                    done.complete();
                  }, onError: done.completeError);
                  stream.addListener(listener);
                  try {
                    await done.future.timeout(const Duration(seconds: 5));
                  } finally {
                    stream.removeListener(listener);
                  }
                  return seen;
                } finally {
                  await first.close(force: true);
                  await second.close(force: true);
                }
              }, _Loopback()));
      expect(received, ['fixture', 'fixture', null]);
    });
  }
}
