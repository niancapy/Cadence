import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const json = {
    'name': '第1话/01.JPG',
    'offset': 0,
    'compressedSize': 1,
    'uncompressedSize': 16777216,
    'method': 8,
    'crc32': 0xffffffff,
    'lfhAllowance': 30,
  };
  const url = 'https://example.test/chapter.cbz';
  const page = {'index': 0, 'url': url};
  final invalid = throwsA(isA<FormatException>().having(
      (e) => e.toString(), 'error', 'FormatException: Invalid archive entry'));

  test('archive entries round trip with all seven fields in value equality',
      () {
    final entry = PluginArchiveEntry.fromJson(json);
    expect(entry.toJson(), json);
    final equal = PluginArchiveEntry.fromJson({...json});
    expect(equal, entry);
    expect(equal.hashCode, entry.hashCode);
    for (final change in {
      'name': '2.jpeg',
      'offset': 1,
      'compressedSize': 16777216,
      'uncompressedSize': 1,
      'method': 0,
      'crc32': 0,
      'lfhAllowance': 65536
    }.entries) {
      expect(PluginArchiveEntry.fromJson({...json, change.key: change.value}),
          isNot(entry));
    }
    for (final ext in ['png', 'webp', 'gif', 'avif', 'bmp']) {
      expect(PluginArchiveEntry.fromJson({...json, 'name': 'a.$ext'}).name,
          'a.$ext');
    }
  });

  test('rejects unsafe paths and non-images without reflecting input', () {
    for (final name in [
      '',
      '/x.jpg',
      r'a\b.jpg',
      'C:1.png',
      'a/d:/1.png',
      '../1.jpg',
      'a/./1.jpg',
      'a/../1.jpg',
      'a//1.jpg',
      'a\x00.jpg',
      'b\x7f.png',
      'c\u0085.gif',
      'x.jpg\n',
      'x.jpg.exe',
      'x.svg',
    ]) {
      expect(
          () => PluginArchiveEntry.fromJson({...json, 'name': name}), invalid);
    }
  });

  test('rejects extra, missing, mistyped and out-of-range fields', () {
    for (final raw in <Object?>[
      null,
      'invalid',
      [],
      {...json, 'other': 1},
      for (final key in json.keys) {...json}..remove(key),
      for (final key in json.keys) {...json, key: null},
      {...json, 'offset': -1},
      {...json, 'offset': 0.0},
      {...json, 'method': 8.0},
      {...json, 'method': 9},
      {...json, 'crc32': -1},
      {...json, 'crc32': 0x100000000},
      {...json, 'lfhAllowance': 29},
      {...json, 'lfhAllowance': 65537},
      for (final key in ['compressedSize', 'uncompressedSize'])
        for (final value in [0, 16777217]) {...json, key: value},
    ]) {
      expect(() => PluginArchiveEntry.fromJson(raw), invalid);
    }
  });

  test('only local archive pages carry the entry and explicit null is invalid',
      () {
    final original = ComicPage.fromJson(page, pluginId: 'demo');
    expect(original.archiveEntry, isNull);
    expect(original.toJson(), page);
    final archived =
        ComicPage.fromJson({...page, 'archiveEntry': json}, pluginId: 'demo');
    expect(archived.archiveEntry, PluginArchiveEntry.fromJson(json));
    expect(archived.toJson(), {...page, 'archiveEntry': json});
    expect(
        () => ComicPage.fromJson({...page, 'archiveEntry': null},
            pluginId: 'demo'),
        invalid);
    final lazy = ComicPage.lazy(index: 1, pageToken: 'next');
    expect(
        ComicPage.fromJson(lazy.toJson(), pluginId: 'demo').pageToken, 'next');
  });

  test('identical page requests keep independent preload and no-store state',
      () {
    final plain = ComicPageSource(index: 0, url: url);
    expect(plain.archiveEntry, isNull);
    expect(plain, isNot(ComicPageSource(index: 0, url: url)));

    final entry = PluginArchiveEntry.fromJson(json);
    final current = ComicPageSource(index: 0, url: url, archiveEntry: entry);
    final next = ComicPageSource(index: 0, url: url, archiveEntry: entry);
    expect(current.archiveEntry, same(entry));
    expect({current, next}, hasLength(2));
  });
}
