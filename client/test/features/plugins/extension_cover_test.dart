import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/comic/widgets/comic_cover_art.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loopback extends HttpOverrides {}

void main() {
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
