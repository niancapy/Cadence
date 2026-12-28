import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('static and lazy requests validate both states and byte limits', () {
    ComicPage parse(Map<String, dynamic> row) =>
        ComicPage.fromJson({'index': 0, ...row}, pluginId: 'demo');
    expect(parse({'url': 'https://a.test'}).isLazy, false);
    final lazy = parse({
      'lazy': true,
      'pageToken': 'abc',
      'requestMethod': 'POST',
      'requestBody': 'x'
    });
    expect(lazy.pageToken, 'abc');
    expect(lazy.isLazy, true);
    for (final row in <Map<String, dynamic>>[
      {},
      {'url': 'file:///a'},
      {'lazy': true},
      {'pageToken': 'a'},
      for (final token in ['', 'a\n', 'x' * 2049])
        {'lazy': true, 'pageToken': token},
      {'url': 'https://a.test', 'requestMethod': 'PUT'},
      {'url': 'https://a.test', 'requestBody': '中' * 5500}
    ]) {
      expect(() => parse(row), throwsFormatException);
    }
  });
  test('index round trip and strict optional fields', () {
    final data = <String, dynamic>{
      'schemaVersion': 2,
      'mediaType': 'comic',
      'id': 'demo',
      'version': '1',
      'name': 'Demo',
      'lang': 'zh',
      'nsfw': false,
      'capabilities': ['search', 'detail', 'pages', 'lazyPages'],
      'scriptUrl': './demo.js',
      'sha256': 'a' * 64,
      'rateLimit': {'permits': 1, 'periodMs': 100},
      'verified': {'at': '2026-12-28', 'stage': 'pages'},
      'preferences': [
        {'key': 'x', 'type': 'switch', 'defaultValue': false, 'label': 'X'}
      ]
    };
    final entry = ExtensionIndexEntry.fromJson(data,
        repoUrl: 'https://repo.test/index.json');
    for (final field in ['verified', 'rateLimit', 'preferences', 'scriptUrl']) {
      expect(entry.toJson()[field], data[field]);
    }
    for (final patch in [
      {
        'rateLimit': {'permits': 0, 'periodMs': 100}
      },
      {
        'rateLimit': {'permits': 1, 'periodMs': 99}
      },
      {
        'verified': {'at': '2026-02-30', 'stage': 'pages'}
      },
      for (final type in ['bad', 'select'])
        {
          'preferences': [
            {'key': 'x', 'label': 'X', 'type': type}
          ]
        },
      {
        'preferences': List.generate(
            17, (i) => {'key': 'x$i', 'label': 'X', 'type': 'text'})
      }
    ]) {
      expect(() => PluginManifest.fromJson({...data, ...patch}),
          throwsFormatException);
    }
  });
}
