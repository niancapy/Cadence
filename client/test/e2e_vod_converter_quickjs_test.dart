import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/test_runtime.dart';

const repo = 'https://repo.example.test/index.v2.json';
const fixture = r'''
import { writeFileSync } from 'node:fs';
import { MXPRO_PAGES, MXPRO_RULE_JS, buildPlayerAaaaHtml } from './test/fixtures/drpy2-fixtures.mjs';
import { categories, movie, xml, blockedRows } from './test/fixtures/maccms-fixtures.mjs';

const root = process.argv[1];
const base = 'https://api.example.test/';
const sites = [
  { type: 0, name: 'XML', api: base+'xml' },
  { type: 1, name: 'JSON', api: base+'json', categories },
  { type: 1, name: 'NSFW', api: base+'restricted' },
  { type: 4, name: 'Remote', api: base+'remote' },
  { type: 3, name: 'App', api: 'csp_AppYsV2', ext: base+'xgapp.php/v2/' },
  { type: 3, name: 'Template', api: './drpy2.js', ext: './rule.js' },
];
writeFileSync(root+'/sources.json',JSON.stringify({sites}));
writeFileSync(root+'/rule.js',MXPRO_RULE_JS.replace(/^.*'Cookie'.*$/m,''));
const pages = { ...MXPRO_PAGES };
for (const [i, path] of ['1-1','1-2','2-1'].entries()) {
  pages['https://mxpro.example.test/vodplay/101-'+path+'.html'] =
    buildPlayerAaaaHtml({url:'https://cdn.example.test/'+i+'.mp4',encrypt:i});
}
writeFileSync(root+'/data.json',JSON.stringify({movie,xml,blockedRows,pages}));
''';

void main() {
  setUpAll(() => buildQuickJs(directory: 'vod_converter_quickjs'));
  late PluginRepositoryService repository;
  late Map<String, dynamic> data;
  final scripts = <String>[];
  final requests = <Uri>[];

  Object respond(Uri uri) {
    final query = uri.queryParameters;
    final movie = data['movie'] as Map<String, dynamic>;
    switch (uri.path) {
      case '/xml':
        return data['xml'];
      case '/json':
        return {
          'list': [movie, ...data['blockedRows'] as List]
        };
      case '/remote':
        if (query.containsKey('play')) {
          expect(query['flag'], 'Main');
          return {
            'url': 'https://cdn.example.test/video.mp4',
            'parse': query['play'] == 'refused' ? 1 : 0
          };
        }
        return {
          'list': [
            {
              ...movie,
              'vod_play_from': 'Main',
              'vod_play_url': r'One$ok#Two$refused'
            }
          ]
        };
      case '/xgapp.php/v2/search':
      case '/xgapp.php/v2/':
        return {
          'data': [movie]
        };
      case '/xgapp.php/v2/video_detail':
        expect(query['id'], '42');
        return {'data': movie};
      default:
        return data['pages']['https://mxpro.example.test$uri'] as String;
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    scripts.clear();
    requests.clear();
    final root = await Directory.systemTemp.createTemp('cadence-vod-');
    addTearDown(() => root.delete(recursive: true));
    final out = '${root.path}/out';
    for (final args in [
      ['--input-type=module', '-e', fixture, root.path],
      ['cli.mjs', '${root.path}/sources.json', '--out-dir', out],
    ]) {
      final result = await Process.run('node', args,
          workingDirectory: '../tools/vod-converter');
      expect(result.exitCode, 0, reason: result.stderr.toString());
    }
    data = jsonDecode(await File('${root.path}/data.json').readAsString());
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final uri = request.uri;
      final response = request.response;
      if (uri.path == '/index.v2.json' || uri.path.startsWith('/plugins/')) {
        if (uri.path.endsWith('.js')) scripts.add(uri.path);
        response.add(await File('$out${uri.path}').readAsBytes());
      } else {
        requests.add(uri);
        final body = respond(uri);
        response.add(utf8.encode(body is String ? body : jsonEncode(body)));
      }
      await response.close();
    });
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final uri = options.uri;
      expect(
          uri.host,
          isIn(
              ['repo.example.test', 'api.example.test', 'mxpro.example.test']));
      options.extra['originalPath'] = options.path;
      options.path = options.path
          .replaceFirst(uri.origin, 'http://127.0.0.1:${server.port}');
      handler.next(options);
    }, onResponse: (response, handler) {
      // Relative detail and play links must resolve against the original HTML origin.
      final options = response.requestOptions;
      options.path = options.extra['originalPath'] as String;
      handler.next(response);
    }));
    repository = PluginRepositoryService(dio: dio, storage: MemoryStorage());
    addTearDown(repository.dispose);
    await repository.subscribe(repo);
    expect(await repository.listInstalledPlugins(), isEmpty);
    expect(scripts, isEmpty);
  });

  test(
      'subscription hides adult sources and blocks their installation before download',
      () async {
    expect(repository.showNsfw, isFalse);
    final all = await repository.listAvailableExtensions(includeNsfw: true);
    expect(all, hasLength(6));
    final restricted = all.singleWhere((p) => p.nsfw);
    expect(restricted.contentWarning, 'nsfw');
    expect((await repository.listAvailableExtensions()).map((p) => p.name),
        isNot(contains('NSFW')));
    await expectLater(
        repository.installPlugin(repoUrl: repo, pluginId: restricted.id),
        throwsA(isA<PluginDisabledError>()));
    expect(scripts, isEmpty);
  });

  for (final name in ['XML', 'JSON', 'Remote', 'App', 'Template']) {
    test('$name uses the CLI bundle through the QuickJS video lifecycle',
        () async {
      final plugin = (await repository.listAvailableExtensions())
          .singleWhere((p) => p.name == name);
      await repository.installPlugin(repoUrl: repo, pluginId: plugin.id);
      final runtime =
          await repository.ensureInstalled(repoUrl: repo, pluginId: plugin.id);
      addTearDown(runtime.dispose);
      expect(scripts, ['/plugins/${plugin.id}.js']);
      final popular = (await runtime.getPopular()).items.single;
      final latest = (await runtime.getLatest()).items.single;
      final hit = (await runtime.searchPage('星际')).items.single;
      expect(hit.mediaId, popular.mediaId);
      expect(latest.title, name == 'Template' ? '深空回响' : popular.title);
      final logical = matches(RegExp(r'^v1:[a-zA-Z0-9_-]+$'));
      expect(popular.mediaId, logical);
      final detail = await runtime.getDetail(popular.mediaId);
      expect(detail.title, popular.title);
      final episodes = detail.lines.expand((line) => line.episodes).toList();
      expect(episodes.map((e) => e.epId), everyElement(logical));
      final stream =
          await runtime.getStream(popular.mediaId, episodes.first.epId);
      if (name == 'Template') {
        expect(plugin.contentWarning, 'mixed');
        expect(episodes, hasLength(3));
        for (var i = 0; i < episodes.length; i++) {
          final media =
              await runtime.getStream(popular.mediaId, episodes[i].epId);
          expect(media.url, 'https://cdn.example.test/$i.mp4');
          expect(media.format, 'mp4');
        }
      } else if (name == 'Remote') {
        expect(stream.url, 'https://cdn.example.test/video.mp4');
        await expectLater(
            runtime.getStream(popular.mediaId, episodes.last.epId),
            throwsStateError);
        expect(requests.last.queryParameters['play'], 'refused');
      } else {
        expect(detail.lines, hasLength(2));
        expect(episodes, hasLength(3));
        expect(stream.format, 'hls');
        expect(stream.url, startsWith('https://mock.invalid/a.m3u8'));
        if (name == 'XML') {
          expect(detail.title, '晨光 <A>');
          expect(popular.remark, contains('甲 & 乙'));
        }
        if (name == 'JSON') {
          expect(plugin.contentWarning, 'mixed');
          for (final id in [51, 52, 53, 54, 55]) {
            final key =
                base64Url.encode(utf8.encode('$id')).replaceAll('=', '');
            await expectLater(runtime.getDetail('v1:$key'), throwsStateError);
          }
        }
        if (name == 'App') {
          expect(
              requests
                  .singleWhere((u) => u.path.endsWith('/search'))
                  .queryParameters['text'],
              '星际');
        }
      }
    });
  }
}
