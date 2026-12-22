import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'comic chapters require logical, unique IDs and continuous integer positions',
      () {
    const first = {'chapter_id': 'river:1', 'index': 0, 'title': '启航'};
    const second = {'chapter_id': 'river:2', 'index': 1, 'title': '渡口'};
    for (final invalid in [
      {...second, 'chapter_id': 'river:1'},
      {...second, 'chapter_id': 'https://cdn.test/page'},
      {...second, 'chapter_id': 'file:///private'},
      {...second, 'chapter_id': 'a.png'},
      {...second, 'chapter_id': 'data:image/png;base64,AAAA'},
      {...second, 'index': 2},
      {...second, 'index': 1.0},
      {...second, 'updated_at_ms': '2026-01-01'},
      {...second, 'updated_at_ms': 1.1},
    ]) {
      expect(
          () => ComicDetail.fromJson({
                'title': '沿河',
                'chapters': [first, invalid]
              }),
          throwsFormatException);
    }
  });

  test(
      'comic pages reject gaps, invalid dimensions, headers and unauthorized images',
      () {
    const page = {'index': 0, 'url': 'https://images.test/one'};
    for (final rows in [
      [],
      [page, page],
      [
        page,
        {...page, 'index': 2}
      ],
      [
        {...page, 'index': 0.0}
      ],
      [
        {...page, 'width': -1}
      ],
      [
        {...page, 'height': 1.5}
      ],
      [
        {...page, 'url': 'file:///private'}
      ],
      [
        {...page, 'url': 'data:image/png;base64,AAAA'}
      ],
      [
        {
          ...page,
          'headers': {'Bad Name': 'a'}
        }
      ],
      [
        {
          ...page,
          'httpHeaders': {'User-Agent': 'a\r\nX-Foo: b'}
        }
      ],
      [
        {
          ...page,
          'headers': {'Referer': 1}
        }
      ],
      [
        {...page, 'headers': {}, 'httpHeaders': {}}
      ],
    ]) {
      expect(() => ComicPage.parsePages({'pages': rows}, pluginId: 'other'),
          throwsFormatException);
    }
    for (final invalid in [
      'data:image/png;base64,AAAA',
      'data:image/png;base64,${'A' * 131072}',
      'data:image/svg+xml;base64,AAAA',
    ]) {
      expect(
          () => ComicPage.fromJson({...page, 'url': invalid},
              pluginId: 'mock_comic_demo'),
          throwsFormatException);
    }
  });

  test('manifest, search, detail and local playback keep SDK field names', () {
    const manifest = {
      'id': 'a',
      'name': 'A',
      'version': '1.1.0',
      'type': 'video',
      'repo_url': 'https://repo.test/index.json'
    };
    expect(PluginManifest.fromJson(manifest).toJson(), manifest);
    expect(MediaSearchItem.fromJson({'mediaId': 42, 'title': 'A'}).toJson(),
        {'mediaId': '42', 'title': 'A', 'cover': '', 'remark': ''});
    const detail = {
      'title': 'A',
      'cover': 'poster',
      'desc': 'intro',
      'lines': [
        {
          'name': 'HD',
          'episodes': [
            {'epId': '42:0:1', 'title': '二'}
          ]
        }
      ]
    };
    expect(MediaDetail.fromJson(detail).toJson(), detail);
    const source = {
      'url': 'https://cdn.test/a.m3u8',
      'format': 'hls',
      'headers': {'Referer': 'https://ref.test/', 'User-Agent': 'test'}
    };
    expect(PlayStreamSource.fromJson(source).toJson(), source);
  });

  test('details reject missing episodes and embedded playback URLs', () {
    for (final id in [
      null,
      '',
      '  ',
      'a:http://x',
      'HTTPS://x',
      'a.M3U8?x',
      'a.mp4'
    ]) {
      expect(
        () => MediaDetail.fromJson({
          'lines': [
            {
              'episodes': [
                {'epId': id}
              ]
            }
          ]
        }),
        throwsFormatException,
        reason: 'Invalid epId $id',
      );
    }
  });

  test('playback sources require an HTTP URL and string headers', () {
    for (final source in [
      {'url': 'file:///etc/hosts'},
      {'url': 'https://'},
      {
        'url': 'https://cdn.test/a',
        'headers': {'Referer': 123}
      },
    ]) {
      expect(() => PlayStreamSource.fromJson(source), throwsFormatException);
    }
  });
}
