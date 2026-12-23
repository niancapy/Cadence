import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
