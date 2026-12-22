import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
