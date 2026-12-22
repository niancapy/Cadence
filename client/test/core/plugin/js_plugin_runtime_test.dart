import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_runtime.dart';

class _FailingIndexStorage extends MemoryStorage {
  @override
  Future<void> setString(String key, String value) async {
    if (key.startsWith('plugin.index:')) {
      throw const FileSystemException('write failed');
    }
    await super.setString(key, value);
  }
}

const fixture = '''
  globalThis.manifest = {id: 'a', name: 'Test', version: '1.0.0', type: 'video'};
  globalThis.search = async (key) => {
    const prior = await sdk.storage.get(key);
    await sdk.storage.set(key, 'saved');
    return [{mediaId: '42', title: prior}];
  };
  globalThis.getDetail = async () => ({lines: [{episodes: [{epId: 'https://x.test/a.m3u8'}]}]});
  globalThis.getPlayUrl = async (id) => ({url: 'https://cdn.test/a.mp4', format: 'mp4'});
''';

void main() {
  setUpAll(buildQuickJs);

  late MemoryStorage storage;
  late JsPluginRuntime runtime;
  late Dio dio;
  setUp(() {
    storage = MemoryStorage();
    dio = Dio();
    runtime = JsPluginRuntime(dio: dio, storage: storage);
  });
  tearDown(() {
    runtime.dispose();
    dio.close(force: true);
  });

  test(
      'script and storage are isolated across plugin switches and repositories',
      () async {
    await runtime.loadPluginScript(fixture, repoUrl: 'https://one.test');
    expect((await runtime.search('b_key')).single.title, '');
    expect((await runtime.search('b_key')).single.title, 'saved');
    await runtime.loadPluginScript(fixture.replaceFirst("id: 'a'", "id: 'a_b'"),
        repoUrl: 'https://one.test');
    expect((await runtime.search('key')).single.title, '');
    await runtime.loadPluginScript(fixture, repoUrl: 'https://two.test');
    expect((await runtime.search('b_key')).single.title, '');
    await runtime.loadPluginScript(fixture, repoUrl: 'https://one.test');
    expect((await runtime.search('b_key')).single.title, 'saved');
  });

  test('QuickJS SDK resolves HTTP, XPath and UTF-8 crypto promises', () async {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response<String>(
        requestOptions: options,
        statusCode: 206,
        headers: Headers.fromMap({
          'x-test': ['one', 'two']
        }),
        data: jsonEncode([
          options.method,
          options.uri.toString(),
          options.headers['Referer'],
          options.data
        ]),
      ));
    }));
    await runtime.loadPluginScript('''
      $fixture
      globalThis.search = async (keyword, page) => {
        const resp = await sdk.http.request({url:'https://api.test/v', query: {page},
          headers: {Referer:'https://ref.test/'}});
        const post = await sdk.http.post('https://api.test/v', keyword);
        const get = await sdk.http.get('https://api.test/g');
        const attrs = await sdk.html.xpath('<a href="link">text</a>', '//a/@href');
        const data = await sdk.crypto.base64Encode('中文');
        return [{mediaId:'7', title:JSON.stringify([resp.status, JSON.parse(resp.body),
          resp.headers['x-test'], JSON.parse(post.body), JSON.parse(get.body), attrs,
          await sdk.crypto.md5('abc'), data, await sdk.crypto.base64Decode(data),
          typeof sendMessage, typeof XMLHttpRequest])}];
      };
    ''');
    final item = (await runtime.search("a'b", page: 3)).single;
    expect(jsonDecode(item.title), [
      206,
      ['GET', 'https://api.test/v?page=3', 'https://ref.test/', null],
      'one,two',
      ['POST', 'https://api.test/v', null, "a'b"],
      ['GET', 'https://api.test/g', null, null],
      ['link'],
      '900150983cd24fb0d6963f7d28e17f72',
      '5Lit5paH',
      '中文',
      'undefined',
      'undefined',
    ]);
  });

  test('standalone scripts cannot claim another repository storage scope',
      () async {
    await runtime.loadPluginScript(fixture, repoUrl: 'https://one.test');
    await runtime.search('key');
    await runtime
        .loadPluginScript("$fixture\nmanifest.repo_url = 'https://one.test';");
    expect((await runtime.search('key')).single.title, '');
    expect(runtime.manifest!.repoUrl, '');
  });

  test('bad exports, rejected promises and playback links fail at the boundary',
      () async {
    await runtime.loadPluginScript(fixture);
    await expectLater(runtime.getDetail('42'), throwsFormatException);
    await expectLater(
        runtime.getPlayUrl('HTTP://x.test/direct'), throwsFormatException);
    await runtime.loadPluginScript('''
      $fixture
      globalThis.search = async () => sdk.http.get('file:///private');
    ''');
    await expectLater(
        runtime.search('x'),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'method', contains('http.request'))));
    await expectLater(runtime.loadPluginScript('globalThis.manifest = {};'),
        throwsFormatException);
    expect(runtime.manifest, isNull);
    await expectLater(runtime.search('x'), throwsStateError);
  });

  test('invalid plugin data and SDK arguments are reported to the caller',
      () async {
    await runtime.loadPluginScript('''
      $fixture
      globalThis.search = async () => [{title: 'no id'}];
      globalThis.getDetail = async () => ({lines: 'bad'});
      globalThis.getPlayUrl = async () => sdk.crypto.base64Decode('%%%');
    ''');
    await expectLater(runtime.search('x'), throwsFormatException);
    await expectLater(runtime.getDetail('42'), throwsFormatException);
    await expectLater(
        runtime.getPlayUrl('42:0:0'),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'method', contains('crypto.base64Decode'))));
    await expectLater(
        runtime.loadPluginScript(
            fixture.replaceFirst("type: 'video'", "type: 'audio'")),
        throwsFormatException);
    expect(runtime.manifest, isNull);
  });

  group('subscribed repositories', () {
    const repo = 'https://repo.test/plugins/index.json';
    const demo = 'https://repo.test/plugins/examples/mock_vod_demo.js';
    const template =
        'https://repo.test/plugins/templates/maccms_v10_template.js';
    final media = SharedMediaDescriptor.fromJson({
      'plugin_id': 'mock_vod_demo',
      'repo_url': repo,
      'ep_id': 'bbb_demo_ep1',
      'media_id': 'bbb_demo',
      'line_index': 0,
      'title': 'Big Buck Bunny',
    });
    late PluginRepositoryService service;
    late Map<String, String> files;
    late List<String> requests;

    setUp(() {
      service = PluginRepositoryService(dio: dio, storage: storage);
      requests = [];
      files = {
        repo: File('../plugins-repo/index.json').readAsStringSync(),
        demo: File('../plugins-repo/examples/mock_vod_demo.js')
            .readAsStringSync(),
        template: File('../plugins-repo/templates/maccms_v10_template.js')
            .readAsStringSync(),
      };
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final key = options.uri.toString();
        requests.add(key);
        handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: files.containsKey(key) ? 200 : 404,
          data: files[key],
        ));
      }));
    });

    test(
        'disabled plugins stay off across restarts and explain blocked playback',
        () async {
      await service.subscribe(repo);
      expect(await service.isPluginEnabled('mock_vod_demo'), isTrue);
      await service.setPluginEnabled('mock_vod_demo', false);
      await service.setPluginEnabled('maccms_v10_template', false);
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      expect(await reopened.isPluginEnabled('mock_vod_demo'), isFalse);
      final result = await reopened.searchAcrossEnabledPlugins('test');
      expect(result.items, isEmpty);
      expect(result.failures, isEmpty);
      await expectLater(
          reopened.resolve(media),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('已禁用'))));
      expect(requests, [repo]);
      await reopened.setPluginEnabled('mock_vod_demo', true);
      expect((await reopened.resolve(media)).format, 'hls');
    });

    test(
        'the registration key owns storage even if a stored local record is swapped',
        () async {
      final local = await service.importLocalPlugin(
          id: 'a', name: 'Test', version: '1.0.0', sourceCode: fixture);
      final registered =
          await service.ensureInstalled(repoUrl: local.repoUrl, pluginId: 'a');
      addTearDown(registered.dispose);
      await registered.search('private');
      final original = Map.of(storage.values);
      await expectLater(
          service.importLocalPlugin(
              id: 'b', name: 'Test', version: '1.0.0', sourceCode: fixture),
          throwsFormatException);
      expect(storage.values, original);
      storage.values['plugin.local:b'] = storage.values['plugin.local:a']!;
      await expectLater(
          service.ensureInstalled(repoUrl: local.repoUrl, pluginId: 'b'),
          throwsFormatException);
      expect((await registered.search('private')).single.title, 'saved');
    });

    test('standalone code cannot reuse a registered plugin storage key',
        () async {
      final local = await service.importLocalPlugin(
          id: 'a', name: 'Test', version: '1.0.0', sourceCode: fixture);
      final registered =
          await service.ensureInstalled(repoUrl: local.repoUrl, pluginId: 'a');
      addTearDown(registered.dispose);
      await registered.search('private');
      await runtime.loadPluginScript(fixture.replaceFirst("'saved'", "'other'"),
          repoUrl: local.repoUrl);
      expect((await runtime.search('private')).single.title, '');
      expect((await registered.search('private')).single.title, 'saved');
    });

    test('disabling during download rejects the script before evaluation',
        () async {
      await service.subscribe(repo);
      files[demo] = 'invalid syntax!';
      dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (options, handler) async {
        await service.setPluginEnabled('mock_vod_demo', false);
        handler.next(options);
      }));
      await expectLater(
          service.resolve(media), throwsA(isA<PluginDisabledError>()));
      expect(storage.values.keys.where((k) => k.startsWith('plugin.script:')),
          isEmpty);
    });

    test(
        'unsubscribe revokes cached room playback across restarts and deletes all versions',
        () async {
      await service.subscribe(repo);
      await service.resolve(media);
      files[repo] = files[repo]!.replaceFirst('1.2.0', '1.3.0');
      files[demo] = files[demo]!.replaceFirst('1.2.0', '1.3.0');
      await service.updatePlugin(media.pluginId);
      const otherRepo = 'https://repo.test/plugins/index.json.bak';
      files[otherRepo] = files[repo]!;
      await service.subscribe(otherRepo);
      final other = SharedMediaDescriptor.fromJson(
          {...media.toJson(), 'repo_url': otherRepo});
      await service.resolve(other);
      await service.unsubscribe(repo);
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      requests.clear();
      files.clear();
      await expectLater(reopened.resolve(media),
          throwsA(isA<RepositoryNotSubscribedError>()));
      await expectLater(
          reopened.ensureInstalled(repoUrl: repo, pluginId: media.pluginId),
          throwsA(isA<RepositoryNotSubscribedError>()));
      expect((await reopened.resolve(other)).format, 'hls');
      expect((await reopened.listPlugins()).map((m) => m.repoUrl),
          [otherRepo, otherRepo]);
      expect(storage.values.keys.where((k) => k.startsWith('plugin.script:')),
          ['plugin.script:["$otherRepo","mock_vod_demo","1.3.0","$demo"]']);
      expect(requests, isEmpty);
    });

    test('an in-flight update cannot reinstall after unsubscribe', () async {
      await service.subscribe(repo);
      await service.resolve(media);
      files[repo] = files[repo]!.replaceFirst('1.2.0', '1.3.0');
      files[demo] = 'invalid syntax!';
      dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (options, handler) async {
        if (options.uri.toString() == demo) await service.unsubscribe(repo);
        handler.next(options);
      }));
      await expectLater(service.updatePlugin(media.pluginId),
          throwsA(isA<RepositoryNotSubscribedError>()));
      expect(await service.listPlugins(), isEmpty);
      expect(storage.values.keys.where((k) => k.startsWith('plugin.script:')),
          isEmpty);
    });

    test(
        'local playback requires an enabled installation for both solo and room requests',
        () async {
      final local = await service.importLocalPlugin(
          id: 'a', name: 'Test', version: '1.0.0', sourceCode: fixture);
      expect(local.repoUrl, 'local://custom');
      final request = SharedMediaDescriptor.fromJson(
          {...media.toJson(), 'repo_url': 'local://custom', 'plugin_id': 'a'});
      final solo =
          await service.ensureInstalled(repoUrl: local.repoUrl, pluginId: 'a');
      addTearDown(solo.dispose);
      expect(
          (await solo.getPlayUrl(request.epId)).url, 'https://cdn.test/a.mp4');
      expect((await service.resolve(request)).url, 'https://cdn.test/a.mp4');
      await service.setPluginEnabled('a', false);
      await expectLater(
          service.resolve(request), throwsA(isA<PluginDisabledError>()));
      await service.setPluginEnabled('a', true);
      await service.removeLocalPlugin('a');
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      await expectLater(
          reopened.resolve(request),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('导入插件「a」'))));
      expect(await reopened.listPlugins(), isEmpty);
      expect(requests, isEmpty);
    });

    test('local imports validate before replacement and reopen offline',
        () async {
      const script = '''
        function search(key) { return [{mediaId: '42', title: key}]; }
        function getDetail() { return {title: 'Local'}; }
        function getPlayUrl() { return {url: 'https://cdn.test/a.mp4', headers: {Referer: 'local'}}; }
      ''';
      final local = await service.importLocalPlugin(
          id: 'my.source-1',
          name: 'Local',
          version: '1.0.0',
          sourceCode: script);
      expect(local.isLocalCustom, isTrue);
      for (final invalid in [
        '',
        '  ',
        'function (',
        script.replaceFirst('search', 'other'),
        script.replaceFirst('getDetail', 'detail'),
        script.replaceFirst('getPlayUrl', 'play'),
        fixture
      ]) {
        await expectLater(
            service.importLocalPlugin(
                id: 'my.source-1',
                name: 'Local',
                version: '1.0.0',
                sourceCode: invalid),
            throwsFormatException);
      }
      for (final id in ['', '../bad', 'http://cdn', 'bad id', 'movie.mp4']) {
        await expectLater(
            service.importLocalPlugin(
                id: id, name: 'Local', version: '1.0.0', sourceCode: script),
            throwsFormatException);
      }
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      final hit =
          (await reopened.searchAcrossEnabledPlugins('hello')).items.single;
      expect(hit.plugin.isLocalCustom, isTrue);
      expect(hit.plugin.id, 'my.source-1');
      expect(hit.item.title, 'hello');
      final stream = await reopened.resolve(SharedMediaDescriptor.fromJson({
        ...media.toJson(),
        'repo_url': local.repoUrl,
        'plugin_id': local.id
      }));
      expect(stream.headers, {'Referer': 'local'});
      expect(await reopened.checkForUpdates(), isEmpty);
      expect(requests, isEmpty);
    });

    test('aggregate search retains successful sources and attributes failures',
        () async {
      await service.subscribe(repo);
      await service.importLocalPlugin(
          id: 'a', name: 'Test', version: '1.0.0', sourceCode: fixture);
      final result = await service.searchAcrossEnabledPlugins('Sintel');
      expect(result.items.map((hit) => hit.item.mediaId),
          unorderedEquals(['sintel_demo', '42']));
      expect(
          result.items
              .singleWhere((hit) => hit.item.mediaId == 'sintel_demo')
              .plugin
              .repoUrl,
          repo);
      expect(result.failures.single.pluginId, 'maccms_v10_template');
      expect(result.failures.single.error, isA<StateError>());
    });

    testWidgets('a stalled script download is reported after the deadline',
        (tester) async {
      await tester.runAsync(() => service.subscribe(repo));
      await service.setPluginEnabled('mock_vod_demo', false);
      dio.interceptors.clear();
      dio.interceptors
          .add(InterceptorsWrapper(onRequest: (options, handler) {}));
      final search = service.searchAcrossEnabledPlugins('test');
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      final result = await search;
      expect(result.failures.single.pluginId, 'maccms_v10_template');
      expect(result.failures.single.error, isA<TimeoutException>());
    });

    test(
        'batch persists the actual advanced version and rejects a reverted candidate',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hub = createPluginHub(service);
      addTearDown(hub.dispose);
      await hub.subscribeRepository(repo);
      await service.resolve(media);
      (await service.ensureInstalled(
              repoUrl: repo, pluginId: 'maccms_v10_template'))
          .dispose();
      final original = files[repo]!;
      files[repo] = original
          .replaceFirst('1.2.0', '1.3.0')
          .replaceFirst('2.1.0', '2.2.0');
      final candidates = await hub.checkForUpdates();
      expect(
          candidates.updates.map((u) => u.latest.version), ['1.3.0', '2.2.0']);
      files[repo] = original.replaceFirst('1.2.0', '1.4.0');
      files[demo] = files[demo]!.replaceFirst('1.2.0', '1.4.0');
      await expectLater(
          hub.applyAvailableUpdates(),
          throwsA(isA<PluginHubException>()
              .having((e) => e.message, 'installed', contains('1.4.0'))
              .having(
                  (e) => e.message, 'failed', contains('maccms_v10_template'))
              .having((e) => e.message, 'reason', contains('版本'))));
      expect(hub.availableUpdates, isEmpty);
      expect((await service.listPlugins()).map((p) => p.version),
          ['1.4.0', '2.1.0']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_subscribed_plugin_repos_v1'),
          contains('"version":"1.4.0"'));
      final restored = createPluginHub(service);
      addTearDown(restored.dispose);
      await restored.loadSavedRepositories();
      expect(restored.repositories.single.plugins.map((p) => p.version),
          ['1.4.0', '2.1.0']);
      files[repo] = files[repo]!.replaceFirst('2.1.0', '2.3.0');
      files[template] = files[template]!.replaceFirst('2.1.0', '2.3.0');
      expect(
          (await hub.checkForUpdates()).updates.single.latest.version, '2.3.0');
      expect(await hub.applyAvailableUpdates(), 1);
      expect(hub.availableUpdates, isEmpty);
      expect(hub.repositories.single.plugins.map((p) => p.version),
          ['1.4.0', '2.3.0']);
    });

    test(
        'concurrent upgrades in one subscription retain both verified versions',
        () async {
      await service.subscribe(repo);
      await service.resolve(media);
      (await service.ensureInstalled(
              repoUrl: repo, pluginId: 'maccms_v10_template'))
          .dispose();
      files[repo] = files[repo]!
          .replaceFirst('1.2.0', '1.3.0')
          .replaceFirst('2.1.0', '2.2.0');
      files[demo] = files[demo]!.replaceFirst('1.2.0', '1.3.0');
      files[template] = files[template]!.replaceFirst('2.1.0', '2.2.0');
      await Future.wait([
        service.updatePlugin('mock_vod_demo'),
        service.updatePlugin('maccms_v10_template'),
      ]);
      expect((await service.listPlugins()).map((p) => p.version),
          ['1.3.0', '2.2.0']);
    });

    test(
        'update checks are read-only and a broken release cannot activate a stale cached copy',
        () async {
      await service.subscribe(repo);
      await service.resolve(media);
      final newer = files[demo]!
          .replaceFirst('1.2.0', '1.3.0')
          .replaceFirst('Cadence Client', 'Updated');
      files[repo] = files[repo]!.replaceFirst('1.2.0', '1.3.0');
      final failing = _FailingIndexStorage()..values.addAll(storage.values);
      final updating = PluginRepositoryService(dio: dio, storage: failing);
      expect((await updating.checkForUpdates()).single.latestVersion, '1.3.0');
      expect(requests, [repo, demo, repo]);
      expect(failing.values, storage.values);
      files[demo] = newer;
      await expectLater(updating.updatePlugin(media.pluginId),
          throwsA(isA<FileSystemException>()));
      final afterFailure = Map.of(failing.values);
      for (final broken in [
        'function (',
        newer.replaceFirst('mock_vod_demo', 'other')
      ]) {
        files[demo] = broken;
        await expectLater(
            updating.updatePlugin('mock_vod_demo'), throwsFormatException);
        expect(failing.values, afterFailure);
      }
      files.clear();
      final offline = PluginRepositoryService(dio: dio, storage: failing);
      expect((await offline.listPlugins()).first.version, '1.2.0');
      expect((await offline.resolve(media)).headers['User-Agent'],
          'Mozilla/5.0 (Cadence Client)');
    });

    test(
        'updates compare installed versions numerically and commit only verified scripts',
        () async {
      await service.subscribe(repo);
      await service.resolve(media);
      final oldIndex = files[repo]!;
      final oldScript = files[demo]!;
      files[repo] = oldIndex
          .replaceFirst('1.2.0', '1.10.0')
          .replaceFirst('2.1.0', '3.0.0');
      final updates = await service.checkForUpdates();
      expect(updates.single.pluginId, 'mock_vod_demo');
      expect(updates.single.currentVersion, '1.2.0');
      expect(updates.single.latestVersion, '1.10.0');
      await expectLater(
          service.updatePlugin('mock_vod_demo'), throwsFormatException);
      expect((await service.resolve(media)).headers['User-Agent'],
          'Mozilla/5.0 (Cadence Client)');
      files[demo] = oldScript
          .replaceFirst('1.2.0', '1.10.0')
          .replaceFirst('Cadence Client', 'Updated');
      await service.updatePlugin('mock_vod_demo');
      files[repo] = oldIndex;
      expect(await service.checkForUpdates(), isEmpty);
      files.clear();
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      expect((await reopened.resolve(media)).headers['User-Agent'],
          'Mozilla/5.0 (Updated)');
      expect(
          (await reopened.listPlugins())
              .singleWhere((m) => m.id == 'maccms_v10_template')
              .version,
          '2.1.0');
    });

    test(
        'LOAD_MEDIA installs a missing demo and reopens the validated version offline',
        () async {
      final available = await service.subscribe(repo);
      expect(available.map((m) => m.version), ['1.2.0', '2.1.0']);
      expect(available.first.repoUrl, repo);
      final stream = await service.resolve(media);
      expect(stream.toJson(), {
        'url': 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
        'format': 'hls',
        'headers': {'User-Agent': 'Mozilla/5.0 (Cadence Client)'},
      });
      files.clear();
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      final cached = await reopened.resolve(media);
      expect(cached.url, 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8');
      expect(requests, [repo, demo]);
    });

    test(
        'failed installs never replace the cache and a refreshed version is revalidated',
        () async {
      final original = files[demo]!;
      await service.subscribe(repo);
      files.remove(demo);
      await expectLater(service.resolve(media), throwsStateError);
      files[demo] = original.replaceFirst('mock_vod_demo', 'other');
      await expectLater(service.resolve(media), throwsFormatException);
      files[demo] = original;
      await service.resolve(media);
      files[repo] = files[repo]!.replaceFirst('1.2.0', '1.3.0');
      await service.subscribe(repo);
      await expectLater(service.resolve(media), throwsFormatException);
      files[demo] = original
          .replaceFirst('1.2.0', '1.3.0')
          .replaceFirst('Cadence Client', 'New Client');
      expect((await service.resolve(media)).headers['User-Agent'],
          'Mozilla/5.0 (New Client)');
      expect(requests, [repo, demo, demo, demo, repo, demo, demo]);
    });

    test('only explicit subscriptions and same-origin scripts can install',
        () async {
      await expectLater(service.resolve(media), throwsStateError);
      await expectLater(service.subscribe('http://repo.test/index.json'),
          throwsFormatException);
      expect(requests, isEmpty);
      final valid = files[repo]!;
      await service.subscribe(repo);
      final direct = SharedMediaDescriptor.fromJson({
        ...media.toJson(),
        'ep_id': 'HTTPS://cdn.test/url',
      });
      await expectLater(service.resolve(direct), throwsFormatException);
      await expectLater(
          service.ensureInstalled(repoUrl: repo, pluginId: 'unknown'),
          throwsStateError);
      for (final invalid in [
        '{"plugins":{}}',
        valid.replaceFirst('1.2.0', ''),
        valid.replaceFirst('maccms_v10_template', 'mock_vod_demo'),
        valid.replaceFirst('./examples/', 'https://other.test/'),
        valid.replaceFirst('./examples/', 'file:///'),
      ]) {
        files[repo] = invalid;
        await expectLater(service.subscribe(repo), throwsFormatException);
      }
      expect((await service.resolve(media)).format, 'hls');
      expect(requests, [repo, repo, repo, repo, repo, repo, demo]);
    });

    test(
        'MacCMS executes search, details and fresh local resolution in QuickJS',
        () async {
      files['https://example-vod-site.com/api.php/provide/vod/?ac=detail&wd=test&pg=1'] =
          '{"list":[{"vod_id":42,"vod_name":"test"}]}';
      const api =
          'https://example-vod-site.com/api.php/provide/vod/?ac=detail&ids=42';
      files[api] =
          '{"list":[{"vod_id":42,"vod_play_url":"https://cdn.test/first.m3u8"}]}';
      await service.subscribe(repo);
      final plugin = await service.ensureInstalled(
          repoUrl: repo, pluginId: 'maccms_v10_template');
      addTearDown(plugin.dispose);
      expect((await plugin.search('test')).single.mediaId, '42');
      expect((await plugin.getDetail('42')).lines.single.episodes.single.epId,
          '42:0:0');
      files[api] =
          '{"list":[{"vod_id":42,"vod_play_url":"https://cdn.test/new.m3u8"}]}';
      final stream = await plugin.getPlayUrl('42:0:0');
      expect(stream.url, 'https://cdn.test/new.m3u8');
      expect(stream.headers['Referer'], 'https://example-vod-site.com/');
    });
  });
}
