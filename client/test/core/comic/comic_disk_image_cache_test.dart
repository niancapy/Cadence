import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/comic/comic_disk_image_cache.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ComicDiskImageCache disk;
  late DateTime now;
  final bytes = Uint8List.fromList([1, 2, 3]);
  ComicImageKey key(int index,
          {String id = 'plugin',
          String repo = 'local://custom',
          int generation = 1,
          Map<String, String> headers = const {},
          PluginImageTransform? transform,
          String? url}) =>
      comicImageKey(
          ComicMedia(
              book: (repoUrl: repo, pluginId: id, mediaId: 'book'),
              position: ComicPosition('chapter', 0)),
          generation,
          ComicPageSource(
              index: index,
              url: url ?? 'https://private.test/image?token=secret',
              imageTransform: transform,
              httpHeaders: headers));
  Future<void> put(ComicImageKey k) =>
      disk.write(k, bytes, current: () => true);

  setUp(() {
    now = DateTime.utc(2026);
    disk = ComicDiskImageCache(now: () => now, maxBytes: 6);
  });
  tearDown(() => disk.clear());

  test('read bumps LRU but cannot extend the six-hour write TTL', () async {
    await Future.wait([put(key(0)), put(key(1))]);
    now = now.add(const Duration(hours: 5));
    expect(await disk.read(key(0)), bytes);
    await put(key(2));
    expect(await disk.read(key(1)), isNull);
    expect(await disk.read(key(0)), bytes);
    expect(
        disk.directory!
            .listSync(recursive: true)
            .whereType<File>()
            .fold<int>(0, (size, file) => size + file.lengthSync()),
        6);
    now = now.add(const Duration(hours: 1));
    expect(await disk.read(key(0)), isNull);
    expect(await disk.read(key(2)), bytes);
    await disk.write(key(3), Uint8List(7), current: () => true);
    expect(await disk.read(key(3)), isNull);
    expect(await disk.read(key(2)), bytes);
  });

  test(
      'digests partition by registration and canonical request, purge only the revoked source',
      () async {
    final a = key(0, headers: {'Accept': 'a', 'User-Agent': 'ua'});
    final b = key(0, repo: 'https://other.test/index.json');
    await put(a);
    await put(b);
    expect(
        await disk.read(key(0, headers: {'user-agent': 'ua', 'accept': 'a'})),
        bytes);
    for (final other in [
      key(0, headers: {'Accept': 'b', 'User-Agent': 'ua'}),
      key(0, headers: {'Accept': 'a', 'User-Agent': 'ua'}, generation: 2),
      key(0, headers: {'Accept': 'a', 'User-Agent': 'ua'}, id: 'other'),
    ]) {
      expect(await disk.read(other), isNull);
    }
    final files =
        disk.directory!.listSync(recursive: true).whereType<File>().toList();
    expect(files, hasLength(2));
    for (final file in files) {
      expect(file.uri.pathSegments.reversed.take(2),
          everyElement(matches(RegExp(r'^[a-f0-9]{64}$'))));
    }
    await disk.clearPartition(a.partition);
    expect(await disk.read(a), isNull);
    expect(await disk.read(b), bytes);
    expect(disk.directory!.listSync(), hasLength(1));
  });

  test('offline, transformed, private and cancelled images never reach disk',
      () async {
    for (final item in [
      key(0, url: 'data:image/png;base64,AAAA'),
      key(0, headers: {'Cookie': 'private'}),
      key(0,
          transform: PluginImageTransform.fromJson(
              {'type': 'reverseVerticalStrips', 'count': 2})),
    ]) {
      await put(item);
      expect(await disk.read(item), isNull);
    }
    await disk.write(key(1), bytes, current: () => false);
    expect(disk.directory, isNull);
    await put(key(2));
    await disk.directory!
        .listSync(recursive: true)
        .whereType<File>()
        .single
        .writeAsBytes([1]);
    expect(await disk.read(key(2)), isNull);
    expect(
        disk.directory!.listSync(recursive: true).whereType<File>(), isEmpty);
  });
}
