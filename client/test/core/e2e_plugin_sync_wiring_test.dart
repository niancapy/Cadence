import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player/test_player.dart';
import 'plugin/test_runtime.dart';
import 'sync/test_socket.dart';
import '../fixtures/demo_catalog_fixtures.dart';

const repo = 'https://example.org/index.json';
const other = 'https://z.test/index.json';
const script = 'https://example.org/video.js';
const relay = 'https://relay.test';
const coordinates = {
  'plugin_id': 'demo',
  'repo_url': repo,
  'media_id': 'series',
  'line_index': 1,
  'ep_id': 'ep1',
  'title': '示例',
  'episode_title': '第一集',
  'start_position_ms': 0,
};
const headers = {'Referer': 'https://ref.test/', 'User-Agent': 'Player 1.0'};
const room = SpaceCredentials(
  serverBaseUrl: relay,
  spaceId: 'room',
  spaceName: '影院',
  mode: SessionMode.duoPrivate,
  deviceId: 'me',
  nickname: '甲',
  token: 'fixture',
);

class _LazyHub extends PluginHubController {
  _LazyHub() : super(onResolveStream: (_) async => source);

  @override
  PluginRepositoryService createRepositoryService() =>
      PluginRepositoryService(storage: MemoryStorage());
}

class _PausedStorage extends MemoryStorage {
  final pauseWrite = <String>{};
  final pauseRead = <String>{};
  final writing = Completer<void>();
  final resumeWrite = Completer<void>();
  final reading = Completer<void>();
  final resumeRead = Completer<void>();

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async {
    if (pauseRead.remove('getKeys')) {
      reading.complete();
      await resumeRead.future;
    }
    return super.getKeys(allowList: allowList);
  }

  @override
  Future<void> setString(String key, String value) async {
    if (pauseWrite.remove(key)) {
      writing.complete();
      await resumeWrite.future;
    }
    await super.setString(key, value);
  }

  @override
  Future<String?> getString(String key) async {
    final value = await super.getString(key);
    if (pauseRead.remove(key)) {
      reading.complete();
      await resumeRead.future;
    }
    return value;
  }
}

class _GuardedPlayer extends TestPlayer {
  late LocalPlayerController controller;
  final guarded = <String>[];

  @override
  Future<void> open(Playable playable, {bool play = true}) {
    if (controller.inRemoteGuard) guarded.add('open');
    return super.open(playable, play: play);
  }

  @override
  Future<void> seek(Duration duration) {
    if (controller.inRemoteGuard) guarded.add('seek');
    return super.seek(duration);
  }
}

class _FullPreferences extends Fake implements SharedPreferences {
  final SharedPreferences? saved;
  _FullPreferences([this.saved]);

  @override
  String? getString(String key) => saved?.getString(key);

  @override
  List<String>? getStringList(String key) => saved?.getStringList(key);

  @override
  Future<bool> setString(String key, String value) async => false;
}

class _ThrowingPreferences extends _FullPreferences {
  @override
  Future<bool> setString(String key, String value) async =>
      throw StateError('disk full');
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'quickjs_wiring_test'));

  late Dio dio;
  late PluginRepositoryService repository;
  late _PausedStorage storage;
  late String version;
  late String pluginId;
  late List<String> requests;
  late _GuardedPlayer platform;
  late TestSocket socket;
  late LocalPlayerController local;
  late SyncSessionController session;
  const store = SpaceCredentialsStore();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = [];
    version = '1';
    pluginId = 'demo';
    dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final url = options.uri.toString();
      requests.add(url);
      final data = switch (url) {
        repo =>
          '''{"plugins":[{"id":"$pluginId","name":"Demo","version":"$version","type":"video","script_url":"video.js"}]}''',
        script => '''
          globalThis.manifest = {id:"$pluginId",name:"Demo",version:"$version",type:"video"};
          globalThis.search = async () => [];
          globalThis.getDetail = async () => ({});
          globalThis.getPlayUrl = async id => {
            if (id !== "ep1") throw Error("private plugin detail");
            return {url:"https://cdn.test/movie.m3u8",format:"hls",
              headers:{"Referer":"https://ref.test/","User-Agent":"Player 1.0"}};
          };
        ''',
        '$relay/api/v1/space/create' => <String, dynamic>{
            'space_id': 'party',
            'kind': 'PARTY_ROOM',
            'token': 'host-fixture',
            'code': '111111',
          },
        '$relay/api/v1/space/join' => <String, dynamic>{
            'space_id': 'room',
            'kind': 'DUO_PRIVATE',
            'token': 'member-fixture',
            'last_media': coordinates,
            'last_pos_ms': 2500,
          },
        _ => fail('Unexpected network request'),
      };
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
    storage = _PausedStorage();
    repository = PluginRepositoryService(dio: dio, storage: storage);
    platform = _GuardedPlayer();
    socket = TestSocket();
  });

  void start(
      {bool useRepository = true,
      PluginHubController? hub,
      SpaceCredentialsStore credentialsStore = store}) {
    local = LocalPlayerController(
      player: Player(platformPlayer: platform),
      resolveStream: hub?.resolveStream ??
          ((_) async =>
              useRepository ? fail('Unexpected legacy resolver') : source),
    );
    platform.controller = local;
    session = SyncSessionController(
      localPlayer: local,
      createClient: (_) => socket,
      pluginRepository: useRepository ? repository : null,
      videoCatalog: hub,
      credentialsStore: credentialsStore,
    );
  }

  Future<void> finish() async {
    session.dispose();
    local.dispose();
    await local.player.dispose();
  }

  tearDown(() {
    repository.dispose();
    dio.close(force: true);
  });

  test('unsubscribing during refresh invalidates the late index and UI write',
      () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.subscribeRepository(repo);
    await repository.resolve(episode);
    final started = Completer<void>();
    final resume = Completer<void>();
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      started.complete();
      await resume.future;
      handler.next(options);
    }));
    final refresh =
        hub.subscribeRepository('https://EXAMPLE.org:443/index.json');
    await started.future;
    expect(hub.isSubscribing(repo), isTrue);
    await expectLater(
        hub.subscribeRepository(repo),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'already refreshing', contains('正在刷新'))));
    await hub.removeRepository(repo);
    resume.complete();
    await expectLater(
        refresh,
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'revoked', contains('订阅'))));
    expect(hub.repositories, isEmpty);
    expect(hub.isSubscribing(repo), isFalse);
    await hub.loadSavedRepositories();
    expect(hub.repositories, isEmpty);
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
  });

  test('a newer subscription supersedes an older in-flight index', () async {
    final started = Completer<void>();
    final resume = Completer<void>();
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) async {
      if (started.isCompleted) return handler.next(options);
      started.complete();
      await resume.future;
      handler.resolve(Response(
          requestOptions: options, statusCode: 200, data: '{"plugins":[]}'));
    }));
    final old = repository.subscribe('https://EXAMPLE.org:443/index.json');
    await started.future;
    await repository.subscribe(repo);
    resume.complete();
    await expectLater(old, throwsA(isA<RepositoryNotSubscribedError>()));
    expect((await repository.listPlugins()).single.id, 'demo');
  });

  test('thrown preference errors revoke subscriptions before propagating',
      () async {
    final hub = PluginHubController(
      repositoryService: repository,
      onUnsubscribeRepo: repository.unsubscribe,
      prefsProvider: () async => _ThrowingPreferences(),
    );
    addTearDown(hub.dispose);
    await expectLater(
        hub.subscribeRepository(repo),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('disk full'))));
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
    expect(hub.repositories, isEmpty);
  });

  test('failed subscription persistence revokes the real repository', () async {
    final hub = PluginHubController(
      repositoryService: repository,
      onUnsubscribeRepo: repository.unsubscribe,
      prefsProvider: () async => _FullPreferences(),
    );
    addTearDown(hub.dispose);
    await expectLater(
        hub.subscribeRepository(repo),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('保存订阅'))));
    expect(hub.repositories, isEmpty);
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
    expect(requests, [repo]);
  });

  test('failed refresh persistence keeps authorization and cached playback',
      () async {
    final prefs = await SharedPreferences.getInstance();
    var full = false;
    final hub = PluginHubController(
      repositoryService: repository,
      onUnsubscribeRepo: repository.unsubscribe,
      prefsProvider: () async => full ? _FullPreferences(prefs) : prefs,
    );
    addTearDown(hub.dispose);
    await hub.subscribeRepository(repo);
    await repository.resolve(episode);
    full = true;
    await expectLater(
        hub.subscribeRepository('https://EXAMPLE.org:443/index.json'),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('保存订阅'))));
    expect(hub.repositories.single.repoUrl, repo);
    expect((await repository.resolve(episode)).headers, headers);
    expect(requests, [repo, script, repo]);
  });

  test('startup replaces removed A with B after refresh preferences fail',
      () async {
    const key = 'cadence_subscribed_plugin_repos_v1';
    final prefs = await SharedPreferences.getInstance();
    var full = false;
    final hub = PluginHubController(
      repositoryService: repository,
      prefsProvider: () async => full ? _FullPreferences(prefs) : prefs,
    );
    addTearDown(hub.dispose);
    pluginId = 'A';
    await hub.subscribeRepository(repo);
    final subscribedAt = hub.repositories.single.subscribedAtMs;
    pluginId = 'B';
    full = true;
    await expectLater(
        hub.subscribeRepository(repo),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('保存订阅'))));
    expect(prefs.getString(key), contains('"id":"A"'));
    expect((await repository.listPlugins()).single.id, 'B');

    final reopened = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(reopened.dispose);
    final restored = createPluginHub(reopened);
    addTearDown(restored.dispose);
    await restored.loadSavedRepositories();
    final saved = restored.repositories.single;
    expect(saved.repoUrl, repo);
    expect(saved.subscribedAtMs, subscribedAt);
    expect(saved.plugins.single.id, 'B');
    expect(prefs.getString(key), contains('"id":"B"'));
    expect(prefs.getString(key), isNot(contains('"id":"A"')));
    expect(requests, [repo, repo]);
  });

  test('failed local persistence revokes the real QuickJS registration',
      () async {
    final wired = createPluginHub(repository);
    addTearDown(wired.dispose);
    final hub = PluginHubController(
      repositoryService: repository,
      onImportLocalPlugin: wired.onImportLocalPlugin,
      onRemoveLocalPlugin: wired.onRemoveLocalPlugin,
      prefsProvider: () async => _FullPreferences(),
    );
    addTearDown(hub.dispose);
    await expectLater(
        hub.importLocalPlugin(id: 'demo', name: 'Demo', code: '''
      globalThis.manifest = {id:"demo",name:"Demo",version:"1",type:"video"};
      async function search() {}
      async function getDetail() {}
      async function getPlayUrl() { return {url:"https://cdn.test/a.mp4",format:"mp4"}; }
    '''),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('保存本地'))));
    expect(hub.localPlugins, isEmpty);
    final media = SharedMediaDescriptor.fromJson(
        {...coordinates, 'repo_url': 'local://custom'});
    await expectLater(
        repository.resolve(media),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'revoked', contains('本机导入'))));
  });

  test('corrupt subscription JSON blocks authorization and writes until reset',
      () async {
    const key = 'cadence_subscribed_plugin_repos_v1';
    SharedPreferences.setMockInitialValues({key: '[broken'});
    await repository.subscribe(repo);
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    expect(hub.hasCorruptedReposStorage, isTrue);
    await expectLater(
        hub.subscribeRepository(repo),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'corruption', contains('损坏'))));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), '[broken');
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
    expect(requests, [repo]);
    await hub.resetCorruptedReposStorage();
    expect(prefs.getString(key), isNull);
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
    await hub.subscribeRepository(repo);
    expect((await repository.resolve(episode)).headers, headers);
  });

  for (final revoke in ['disable', 'unsubscribe']) {
    test('same-episode LOAD_MEDIA rechecks authorization after $revoke',
        () async {
      start();
      addTearDown(finish);
      final hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      final plugin = (await hub.subscribeRepository(repo)).single;
      session.attachSpace(room);
      expect(await socket.exchange('LOAD_MEDIA', coordinates), 'CLIENT_READY');
      if (revoke == 'disable') {
        await hub.setPluginEnabled(plugin, false);
      } else {
        await hub.removeRepository(repo);
      }
      expect(session.isDetached, isTrue);
      expect(session.mediaError?.code, MediaFailure.resolutionFailed);
      expect(socket.sent.map((event) => event.$1),
          ['CLIENT_READY', 'PEER_STATUS']);
      expect(socket.sent.last.$2['state'], 'DETACHED');

      // A new barrier for the same episode must independently recheck access.
      socket.receive('LOAD_MEDIA', coordinates, seq: 2);
      await pumpEventQueue();
      expect(
          session.mediaError?.cause,
          revoke == 'disable'
              ? PluginDisabledError
              : RepositoryNotSubscribedError);
      expect(socket.sent.map((event) => event.$1),
          ['CLIENT_READY', 'PEER_STATUS', 'PEER_STATUS']);
      expect(socket.sent.last.$2['state'], 'DETACHED');
      expect(platform.opened, hasLength(1));
      expect(requests, [repo, script]);
    });
  }

  test('disabled cached entries are excluded from update checks', () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    await repository.resolve(episode);
    await hub.setPluginEnabled(plugin, false);
    version = '2';
    expect((await hub.checkForUpdates()).updates, isEmpty);
    expect(requests, [repo, script]);
  });

  test('hub disable blocks cached LOAD_MEDIA until re-enabled', () async {
    start();
    addTearDown(finish);
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    expect((await hub.resolveStream(episode)).headers, headers);
    await hub.setPluginEnabled(plugin, false);
    await expectLater(
        repository.resolve(episode), throwsA(isA<PluginDisabledError>()));
    session.attachSpace(room);
    await socket.exchange('LOAD_MEDIA', coordinates);
    expect(session.mediaError?.cause, PluginDisabledError);
    expect(platform.opened, isEmpty);
    await hub.setPluginEnabled(plugin, true);
    expect((await repository.resolve(episode)).headers, headers);
    expect(requests, [repo, script]);
  });

  test('hub unsubscribe revokes cached LOAD_MEDIA', () async {
    start();
    addTearDown(finish);
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.subscribeRepository(repo);
    expect((await repository.resolve(episode)).headers, headers);
    await hub.removeRepository(repo);
    await expectLater(repository.resolve(episode),
        throwsA(isA<RepositoryNotSubscribedError>()));
    session.attachSpace(room);
    await socket.exchange('LOAD_MEDIA', coordinates);
    expect(session.mediaError?.code, MediaFailure.repositoryNotSubscribed);
    expect(platform.opened, isEmpty);
    expect(requests, [repo, script]);
  });

  test('hub carries forward disables saved before the repository bridge',
      () async {
    final oldHub = PluginHubController(repositoryService: repository);
    addTearDown(oldHub.dispose);
    final plugin = (await oldHub.subscribeRepository(repo)).single;
    await oldHub.setPluginEnabled(plugin, false);
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    expect(hub.isPluginEnabled(plugin), isFalse);
    await expectLater(
        repository.resolve(episode), throwsA(isA<PluginDisabledError>()));
    expect(requests, [repo]);
  });

  test('hub keeps the disabled ID across unsubscribe and restart', () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    await hub.setPluginEnabled(plugin, false);
    await hub.removeRepository(repo);
    final restored = createPluginHub(repository);
    addTearDown(restored.dispose);
    await restored.loadSavedRepositories();
    final resubscribed = (await restored.subscribeRepository(repo)).single;
    expect(restored.isPluginEnabled(resubscribed), isFalse);
    await restored.setPluginEnabled(resubscribed, true);
    expect((await repository.resolve(episode)).headers, headers);
  });

  test('hub local import and removal share the room registration', () async {
    start();
    addTearDown(finish);
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin =
        await hub.importLocalPlugin(id: 'demo', name: 'Demo', code: '''
      globalThis.manifest = {id:"demo",name:"Demo",version:"2.3",type:"video"};
      globalThis.search = async key => [{mediaId:"series", title:key}];
      globalThis.getDetail = async id => ({title:id});
      globalThis.getPlayUrl = async id => ({url:"https://cdn.test/"+id+".mp4",format:"mp4"});
    ''');
    final media = SharedMediaDescriptor.fromJson(
        {...coordinates, 'repo_url': 'local://custom'});
    expect((await repository.resolve(media)).url, 'https://cdn.test/ep1.mp4');
    expect(plugin.version, '2.3');
    final hit = (await hub.search('Demo', plugin: plugin)).single;
    expect(hit.item.title, 'Demo');
    expect((await hub.getDetail(plugin, hit.item.mediaId)).title, 'series');
    expect((await hub.resolveStream(media)).url, 'https://cdn.test/ep1.mp4');
    session.attachSpace(room);
    expect(await socket.exchange('LOAD_MEDIA', media.toJson()), 'CLIENT_READY');
    await hub.removeLocalPlugin('demo');
    expect(await socket.exchange('LOAD_MEDIA', media.toJson()), 'PEER_STATUS');
    expect(session.mediaError?.cause, StateError);
    await expectLater(
        repository.resolve(media),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'missing local plugin', contains('本机导入'))));
    expect(requests, isEmpty);
  });

  test('startup repairs stale preferences after a committed upgrade', () async {
    const key = 'cadence_subscribed_plugin_repos_v1';
    final prefs = await SharedPreferences.getInstance();
    final wired = createPluginHub(repository);
    addTearDown(wired.dispose);
    var full = false;
    final hub = PluginHubController(
      repositoryService: repository,
      onCheckUpdates: wired.onCheckUpdates,
      onApplyUpdates: wired.onApplyUpdates,
      prefsProvider: () async => full ? _FullPreferences(prefs) : prefs,
    );
    addTearDown(hub.dispose);
    await hub.subscribeRepository(repo);
    await repository.resolve(episode);
    version = '2';
    await hub.checkForUpdates();
    full = true;
    await expectLater(
        hub.applyAvailableUpdates(),
        throwsA(isA<PluginHubException>()
            .having((e) => e.message, 'write', contains('保存订阅'))));
    expect((await repository.listPlugins()).single.version, '2');
    await hub.loadSavedRepositories();
    expect(hub.repositories.single.plugins.single.version, '2');
    expect(hub.reposStorageError, contains('保存订阅'));
    expect(hub.hasCorruptedReposStorage, isFalse);
    expect(prefs.getString(key), contains('"version":"1"'));

    final reopened = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(reopened.dispose);
    final restored = createPluginHub(reopened);
    addTearDown(restored.dispose);
    await restored.loadSavedRepositories();
    expect(restored.repositories.single.plugins.single.version, '2');
    expect(prefs.getString(key), contains('"version":"2"'));
    expect(requests, [repo, script, repo, repo, script]);
    expect((await restored.checkForUpdates()).updates, isEmpty);
  });

  void serveV2Video() {
    final manifest = {
      'schemaVersion': 2,
      'id': pluginId,
      'name': 'Demo',
      'version': '1.0',
      'mediaType': 'video',
      'lang': 'en',
      'nsfw': false,
      'capabilities': ['search', 'detail', 'streams'],
    };
    final bytes = utf8.encode('''
      globalThis.manifest = ${jsonEncode(manifest)};
      globalThis.search = async () => ({items:[],hasNextPage:false});
      globalThis.getDetail = async () => ({});
      globalThis.getStream = async () => ({url:"https://cdn.test/movie.m3u8",
        format:"hls",httpHeaders:${jsonEncode(headers)}});
    ''');
    final index = jsonEncode({
      'schemaVersion': 2,
      'repo': {'id': 'test', 'name': 'Test'},
      'plugins': [
        {
          ...manifest,
          'scriptUrl': 'video.js',
          'sha256': sha256.convert(bytes).toString()
        },
      ],
    });
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) {
      final url = options.uri.toString();
      requests.add(url);
      final data = switch (url) {
        repo => index,
        script => bytes,
        _ => fail('Unexpected network request: $url'),
      };
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
  }

  final legacy = SharedMediaDescriptor.fromJson(
      Map<String, dynamic>.from(coordinates)..remove('repo_url'));
  const unavailable = '视频源不可用，请检查订阅或启用该扩展';

  test('legacy video uses core permission even with a stale catalog snapshot',
      () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    await hub.setPluginEnabled(plugin, false);
    final reopened = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(reopened.dispose);
    await reopened.setPluginEnabled(pluginId, true, repoUrl: repo);
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    await session.loadMedia(legacy);
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    await reopened.setPluginEnabled(pluginId, false, repoUrl: repo);
    await session.loadMedia(legacy);
    expect(socket.sent.length, 1);
    expect(session.latestNotice, unavailable);
  });

  test('late catalog read cannot undo a committed toggle from another hub',
      () async {
    final primary = createPluginHub(repository);
    addTearDown(primary.dispose);
    final plugin = (await primary.subscribeRepository(repo)).single;
    final second = createPluginHub(repository);
    addTearDown(second.dispose);
    await second.loadSavedRepositories();
    // Persist an initial enablement record so batch `readAllEnablements()`
    // performs `getString('plugin.enabled:demo')` and pauses with stale `true`.
    await repository.setPluginEnabled(plugin.id, true, repoUrl: plugin.repoUrl);
    storage.pauseRead.add('plugin.enabled:demo');
    final loading = primary.loadSavedRepositories();
    await storage.reading.future;
    await second.setPluginEnabled(plugin, false);
    storage.resumeRead.complete();
    await loading;
    expect(primary.isPluginEnabled(plugin), isFalse);
  });

  for (final schema in [1, 2]) {
    test('legacy video v$schema follows committed toggles across shared hubs',
        () async {
      if (schema == 2) serveV2Video();
      final primary = createPluginHub(repository);
      addTearDown(primary.dispose);
      final plugin = (await primary.subscribeRepository(repo)).single;
      if (schema == 2) await primary.installPlugin(plugin);
      start(hub: primary);
      addTearDown(finish);
      session.attachSpace(room);
      await primary.setPluginEnabled(plugin, false);
      await session.loadMedia(legacy);
      expect(socket.sent, isEmpty);
      expect(session.latestNotice, unavailable);

      final second = createPluginHub(repository);
      try {
        await second.loadSavedRepositories();
        expect(second.isPluginEnabled(plugin), isFalse);
        await second.setPluginEnabled(plugin, true);
      } finally {
        second.dispose();
      }
      expect(await repository.isPluginEnabled(pluginId, repoUrl: repo), isTrue);
      expect((await primary.resolveStream(legacy)).headers, headers);
      await session.loadMedia(episode);
      expect(socket.sent.single.$1, 'LOAD_MEDIA');
      socket.sent.clear();
      await session.loadMedia(legacy);
      await session.loadMedia(legacy);
      expect(
          socket.sent.map((event) => event.$1), ['LOAD_MEDIA', 'LOAD_MEDIA']);
      expect(primary.isPluginEnabled(plugin), isTrue);
    });

    test('legacy video v$schema invalidates sends queued during shared toggles',
        () async {
      if (schema == 2) serveV2Video();
      final primary = createPluginHub(repository);
      addTearDown(primary.dispose);
      final plugin = (await primary.subscribeRepository(repo)).single;
      if (schema == 2) await primary.installPlugin(plugin);
      final second = createPluginHub(repository);
      addTearDown(second.dispose);
      await second.loadSavedRepositories();
      start(hub: primary);
      addTearDown(finish);
      session.attachSpace(room);
      await second.setPluginEnabled(plugin, false);
      await session.loadMedia(legacy);
      expect(socket.sent, isEmpty);
      expect(session.latestNotice, unavailable);
      expect(primary.isPluginEnabled(plugin), isFalse);

      storage.pauseWrite.add('plugin.enabled:demo');
      final enabling = second.setPluginEnabled(plugin, true);
      await storage.writing.future;
      final pending = session.loadMedia(legacy);
      expect(primary.isPluginEnabled(plugin), isFalse);
      storage.resumeWrite.complete();
      await enabling;
      await pending;
      expect(socket.sent, isEmpty);
      expect(session.latestNotice, unavailable);
      expect(primary.isPluginEnabled(plugin), isTrue);
      await session.loadMedia(legacy);
      expect(socket.sent.single.$1, 'LOAD_MEDIA');
    });

    for (final promote in [false, true]) {
      test(
          'legacy video v$schema blocks disabled source on ${promote ? "promotion" : "direct load"}',
          () async {
        if (schema == 2) serveV2Video();
        final hub = createPluginHub(repository);
        addTearDown(hub.dispose);
        start(hub: hub);
        addTearDown(finish);
        final plugin = (await hub.subscribeRepository(repo)).single;
        if (schema == 2) await hub.installPlugin(plugin);
        if (promote) {
          await session.loadMedia(legacy);
          expect(platform.opened.single.httpHeaders, headers);
          expect(local.currentMedia!.repoUrl, isEmpty);
        } else {
          expect((await hub.resolveStream(legacy)).headers, headers);
        }
        await hub.setPluginEnabled(plugin, false);
        await expectLater(
            hub.resolveStream(legacy), throwsA(isA<PluginDisabledError>()));
        session.attachSpace(room, promoteCurrentPlayback: promote);
        socket.receive('ROOM_SNAPSHOT', {'space_kind': 'DUO_PRIVATE'});
        await Future<void>.delayed(Duration.zero);
        expect(session.canControlRoom, isTrue);
        if (!promote) await session.loadMedia(legacy);
        expect(socket.sent.where((event) => event.$1 == 'LOAD_MEDIA'), isEmpty);
        expect(session.latestNotice, unavailable);
        await hub.setPluginEnabled(plugin, true);
        await session.loadMedia(legacy);
        expect(socket.sent.single.$1, 'LOAD_MEDIA');
        expect(requests, [repo, script]);
      });
    }
  }

  test('legacy video uses the local source before a same-ID subscription',
      () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    await session.loadMedia(legacy);
    expect(socket.sent, isEmpty);
    expect(session.latestNotice, unavailable);
    final remote = (await hub.subscribeRepository(repo)).single;
    final imported =
        await hub.importLocalPlugin(id: 'demo', name: 'Demo', code: '''
      globalThis.manifest = {id:"demo",name:"Demo",version:"1",type:"video"};
      globalThis.search = async () => [];
      globalThis.getDetail = async () => ({});
      globalThis.getPlayUrl = async () => ({url:"https://cdn.test/local.mp4",format:"mp4"});
    ''');
    await hub.setPluginEnabled(imported, false);
    await expectLater(
        hub.resolveStream(legacy), throwsA(isA<PluginDisabledError>()));
    await session.loadMedia(legacy);
    expect(socket.sent, isEmpty);
    await hub.setPluginEnabled(imported, true);
    await hub.setPluginEnabled(remote, false);
    expect((await hub.resolveStream(legacy)).url, 'https://cdn.test/local.mp4');
    await session.loadMedia(legacy);
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    expect(requests, [repo]);
  });

  void serveOther() {
    dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (options, handler) {
      if (options.uri.host != 'z.test') return handler.next(options);
      final data = switch (options.uri.path) {
        '/index.json' =>
          '{"plugins":[{"id":"demo","name":"Other","version":"1","type":"video","script_url":"video.js"}]}',
        '/video.js' => '''
          globalThis.manifest={id:'demo',name:'Other',version:'1',type:'video'};
          globalThis.search=async()=>[];
          globalThis.getDetail=async()=>({});
          globalThis.getPlayUrl=async()=>({url:'https://cdn.test/other.mp4',format:'mp4'});
        ''',
        _ => fail('Unexpected network request: ${options.uri}'),
      };
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
  }

  for (final schema in [1, 2]) {
    for (final pauseRead in [false, true]) {
      test(
          'legacy video v$schema rejects a disabled source promoted during authorization (paused read: $pauseRead)',
          () async {
        if (schema == 2) serveV2Video();
        serveOther();
        final hub = createPluginHub(repository);
        addTearDown(hub.dispose);
        final disabled = (await hub.subscribeRepository(other)).single;
        await hub.setPluginEnabled(disabled, false);
        final allowed = (await hub.subscribeRepository(repo)).single;
        if (schema == 2) await hub.installPlugin(allowed);
        expect((await hub.resolveStream(legacy)).headers, headers);
        start(hub: hub);
        addTearDown(finish);
        session.attachSpace(room);

        storage.pauseWrite.add('plugin.index:$other');
        final refresh = hub.subscribeRepository(other);
        await storage.writing.future;
        expect(hub.repositories.first.repoUrl, repo);
        if (pauseRead) storage.pauseRead.add('plugin.enabled:demo');
        final pending = session.loadMedia(legacy);
        storage.resumeWrite.complete();
        if (pauseRead) await storage.reading.future;
        await refresh;
        expect(hub.repositories.first.repoUrl, other);
        expect(hub.isPluginEnabled(disabled), isFalse);
        if (pauseRead) {
          expect(socket.sent, isEmpty);
          storage.resumeRead.complete();
        }
        await pending;
        await expectLater(
            hub.resolveStream(legacy), throwsA(isA<PluginDisabledError>()));
        expect(socket.sent, isEmpty);
        expect(session.latestNotice, unavailable);
      });
    }
  }

  for (final queued in [false, true]) {
    test(
        'legacy video cancels a pending send even when both sources are enabled (queued: $queued)',
        () async {
      serveOther();
      final hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      await hub.subscribeRepository(other);
      await hub.subscribeRepository(repo);
      final second = createPluginHub(repository);
      addTearDown(second.dispose);
      await second.loadSavedRepositories();
      await second.subscribeRepository(other);
      start(hub: hub);
      addTearDown(finish);
      session.attachSpace(room);
      expect(hub.repositories.first.repoUrl, repo);
      Future<void>? blocker;
      if (queued) {
        storage.pauseWrite.add('plugin.enabled:unrelated');
        blocker = repository.setPluginEnabled('unrelated', false);
        await storage.writing.future;
      } else {
        storage.pauseRead.add('plugin.enabled:demo');
      }
      final pending = session.loadMedia(legacy);
      if (!queued) await storage.reading.future;
      await hub.loadSavedRepositories();
      expect(hub.repositories.first.repoUrl, other);
      if (queued) {
        storage.resumeWrite.complete();
        await blocker;
      } else {
        storage.resumeRead.complete();
      }
      await pending;
      expect(socket.sent, isEmpty);
      expect(session.latestNotice, unavailable);
      await session.loadMedia(legacy);
      expect(socket.sent.single.$1, 'LOAD_MEDIA');
    });
  }

  for (final explicit in [false, true]) {
    for (final revoke in [false, true]) {
      test(
          'legacy video rechecks authorization after offline-pause listeners run (explicit: $explicit, revoke: $revoke)',
          () async {
        final hub = createPluginHub(repository);
        addTearDown(hub.dispose);
        await hub.subscribeRepository(repo);
        start(hub: hub);
        addTearDown(finish);
        session.attachSpace(room);
        final ready = Completer<void>();
        void onSnapshot() {
          if (session.latestNotice?.contains('00:12') == true) {
            session.removeListener(onSnapshot);
            ready.complete();
          }
        }

        session.addListener(onSnapshot);
        socket.receive('ROOM_SNAPSHOT', {
          'space_kind': 'DUO_PRIVATE',
          'pause_reason': 'ALL_OFFLINE',
          'media': coordinates,
          'media_seq': 4,
          'position_ms': 12000,
          'is_playing': false,
        });
        await ready.future.timeout(const Duration(seconds: 3));
        expect(session.pauseReason, 'ALL_OFFLINE');
        void invalidate() {
          session.removeListener(invalidate);
          repository.quarantineSubscriptions();
        }

        if (revoke) session.addListener(invalidate);
        await session.loadMedia(SharedMediaDescriptor.fromJson({
          ...legacy.toJson(),
          if (explicit) 'repo_url': repo,
          'media_id': 'otherSeries',
        }));
        expect(local.currentMedia?.mediaId, 'series');
        expect(local.isPlaying, isFalse);
        if (revoke) {
          expect(socket.sent.single.$1, 'PEER_STATUS');
          expect(socket.sent.single.$2['state'], 'DETACHED');
          expect(session.mediaError?.code, MediaFailure.resolutionFailed);
          expect(session.mediaError?.media.mediaId, 'series');
          expect(session.latestNotice, unavailable);
          expect(session.pauseReason, 'ALL_OFFLINE');
        } else {
          expect(socket.sent.single.$1, 'LOAD_MEDIA');
          expect(session.pauseReason, isEmpty);
          expect(session.latestNotice, isNull);
        }
      });
    }
  }

  test(
      'legacy video rejects a source whose registration changed while reading the index',
      () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await hub.subscribeRepository(repo);
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    storage.pauseRead.add('plugin.index:$repo');
    final pending = session.loadMedia(legacy);
    await storage.reading.future;
    repository.quarantineSubscriptions();
    storage.resumeRead.complete();
    await pending;
    expect(socket.sent, isEmpty);
    expect(session.latestNotice, unavailable);
  });

  for (final disableFirst in [false, true]) {
    test(
        'legacy video keeps the primary hub selection across secondary refresh and disposal (disabled: $disableFirst)',
        () async {
      serveOther();
      final hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      await hub.subscribeRepository(repo);
      final preferred = (await hub.subscribeRepository(other)).single;
      if (disableFirst) await hub.setPluginEnabled(preferred, false);
      start(hub: hub);
      addTearDown(finish);
      session.attachSpace(room);
      await session.loadMedia(legacy);
      expect(socket.sent.length, disableFirst ? 0 : 1);
      socket.sent.clear();
      final second = createPluginHub(repository);
      try {
        await second.loadSavedRepositories();
        await second.subscribeRepository(repo);
        expect(hub.repositories.first.repoUrl, other);
        expect(second.repositories.first.repoUrl, repo);
        expect((await second.resolveStream(legacy)).headers, headers);
        await session.loadMedia(legacy);
        expect(socket.sent.length, disableFirst ? 0 : 1);
        if (disableFirst) expect(session.latestNotice, unavailable);
        socket.sent.clear();
      } finally {
        second.dispose();
      }
      if (disableFirst) await hub.setPluginEnabled(preferred, true);
      expect(
          (await hub.resolveStream(legacy)).url, 'https://cdn.test/other.mp4');
      await session.loadMedia(legacy);
      expect(socket.sent.single.$1, 'LOAD_MEDIA');
    });
  }

  test(
      'legacy video follows subscription order when two repositories share an ID',
      () async {
    serveOther();
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    await hub.subscribeRepository(repo);
    final latest = (await hub.subscribeRepository(other)).single;
    await hub.setPluginEnabled(latest, false);
    final standalone = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(standalone.dispose);
    await expectLater(standalone.checkPlaybackAuthorization(legacy),
        throwsA(isA<RepositoryNotSubscribedError>()));
    await expectLater(
        hub.resolveStream(legacy), throwsA(isA<PluginDisabledError>()));
    await session.loadMedia(legacy);
    expect(socket.sent, isEmpty);
    expect(session.latestNotice, unavailable);
    await hub.removeRepository(other);
    await standalone.checkPlaybackAuthorization(legacy);
    await session.loadMedia(legacy);
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    expect(requests, [repo]);
  });

  group('local disable migration', () {
    final demo = legacyDemoVideo;
    const disabledKey = 'cadence_disabled_plugins_v1';
    final key = PluginHubController.pluginKey(demoVideo.repoUrl, demoVideo.id);
    final disabled = throwsA(isA<PluginDisabledError>());

    setUp(() async {
      final seed = createPluginHub(repository);
      await installDemoVideo(seed);
      seed.dispose();
    });

    for (final recorded in <bool?>[null, false, true]) {
      test('resolving while the catalog loads honors core setting $recorded',
          () async {
        final old = PluginHubController();
        await old.setPluginEnabled(demoVideo, false);
        old.dispose();
        if (recorded != null) {
          await repository.setPluginEnabled(demoVideo.id, recorded,
              repoUrl: demoVideo.repoUrl);
        }
        final hub = createPluginHub(repository);
        addTearDown(hub.dispose);
        storage.pauseRead.add('getKeys');
        final loading = hub.loadSavedRepositories();
        await storage.reading.future;
        final prefs = await SharedPreferences.getInstance();
        try {
          expect(hub.isPluginEnabled(demoVideo), isFalse);
          if (recorded == true) {
            expect((await hub.resolveStream(demo)).url, isNotEmpty);
          } else {
            await expectLater(hub.resolveStream(demo), disabled);
            expect(prefs.getStringList(disabledKey), contains(key));
          }
          expect(hub.isPluginEnabled(demoVideo), recorded == true);
        } finally {
          storage.resumeRead.complete();
          await loading;
        }
        expect(
            await repository.hasEnablementSetting(demoVideo.id,
                repoUrl: demoVideo.repoUrl),
            isTrue);
        expect(
            await repository.isPluginEnabled(demoVideo.id,
                repoUrl: demoVideo.repoUrl),
            recorded == true);
        expect(
            prefs.getStringList(disabledKey)!.contains(key), recorded != true);
        final restarted = createPluginHub(repository);
        addTearDown(restarted.dispose);
        await restarted.loadSavedRepositories();
        expect(restarted.isPluginEnabled(demoVideo), recorded == true);
      });
    }

    test('resolution preserves a disable restored during the core read',
        () async {
      final old = PluginHubController();
      await old.setPluginEnabled(demoVideo, false);
      old.dispose();
      final readingCatalog = Completer<void>();
      final resumeCatalog = Completer<void>();
      final hub = PluginHubController(
        repositoryService: repository,
        onResolveStream: repository.resolve,
        onListCatalogPlugins: () async {
          readingCatalog.complete();
          await resumeCatalog.future;
          return repository.listCatalogPlugins();
        },
      );
      addTearDown(hub.dispose);
      await installDemoVideo(hub);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(disabledKey, [key]);
      storage.pauseRead.add('plugin.enabled:${demoVideo.id}');
      final pending = hub.resolveStream(demo);
      await storage.reading.future;
      final loading = hub.loadSavedRepositories();
      await readingCatalog.future;
      storage.resumeRead.complete();
      try {
        await expectLater(pending, disabled);
        expect(hub.isPluginEnabled(demoVideo), isFalse);
      } finally {
        resumeCatalog.complete();
        await loading;
      }
      expect(
          await repository.isPluginEnabled(demoVideo.id,
              repoUrl: demoVideo.repoUrl),
          isFalse);
    });

    test(
        'room checks the old disable before migration and skips same-ID remote',
        () async {
      final old = PluginHubController();
      await old.setPluginEnabled(demoVideo, false);
      old.dispose();
      await repository.setPluginEnabled(demoVideo.id, true, repoUrl: repo);
      final hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      start(hub: hub);
      addTearDown(finish);
      session.attachSpace(room);
      storage.pauseRead.add('getKeys');
      final loading = hub.loadSavedRepositories();
      await storage.reading.future;
      try {
        await session.loadMedia(demo);
        expect(socket.sent, isEmpty);
        expect(session.latestNotice, unavailable);
      } finally {
        storage.resumeRead.complete();
        await loading;
      }
      expect(
          await repository.isPluginEnabled(demoVideo.id,
              repoUrl: demoVideo.repoUrl),
          isFalse);
    });

    test(
        'lazy repository creation preserves the preference until explicitly enabled',
        () async {
      final hub = _LazyHub();
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();
      expect(hub.localPlugins.single.manifest.id, demoVideo.id);
      await hub.setPluginEnabled(demoVideo, false);
      await expectLater(hub.resolveStream(demo), disabled);
      final core = hub.repositoryService;
      await core.listPlugins();
      await expectLater(hub.resolveStream(demo), disabled);
      expect(hub.isPluginEnabled(demoVideo), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(disabledKey), contains(key));
      expect(
          await core.isPluginEnabled(demoVideo.id, repoUrl: demoVideo.repoUrl),
          isFalse);
      await core.setPluginEnabled(demoVideo.id, true,
          repoUrl: demoVideo.repoUrl);
      expect((await hub.resolveStream(demo)).url, isNotEmpty);
      expect(hub.isPluginEnabled(demoVideo), isTrue);
    });
  });

  test(
      'an already open second hub rechecks local permission before skipping a toggle',
      () async {
    final primary = createPluginHub(repository);
    addTearDown(primary.dispose);
    await installDemoVideo(primary);
    final reopened = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(reopened.dispose);
    final second = createPluginHub(reopened);
    addTearDown(second.dispose);
    await second.loadSavedRepositories();
    await primary.setPluginEnabled(demoVideo, false);
    await second.setPluginEnabled(demoVideo, true);
    expect(
        await repository.isPluginEnabled(demoVideo.id,
            repoUrl: demoVideo.repoUrl),
        isTrue);
    await primary.setPluginEnabled(demoVideo, false);
    expect(
        await reopened.isPluginEnabled(demoVideo.id,
            repoUrl: demoVideo.repoUrl),
        isFalse);
  });

  test('local toggle reaches an attached repository without a toggle bridge',
      () async {
    final hub = PluginHubController(
      repositoryService: repository,
      onResolveStream: repository.resolve,
    );
    await installDemoVideo(hub);
    await repository.importLocalPlugin(
      id: demoVideo.id,
      name: demoVideo.name,
      version: demoVideo.version,
      sourceCode: demoVideoScript,
    );
    addTearDown(hub.dispose);
    final demo = SharedMediaDescriptor.fromJson({
      ...legacy.toJson(),
      'plugin_id': demoVideo.id,
      'ep_id': 'bbb_demo_ep1',
    });
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    await hub.setPluginEnabled(demoVideo, false);
    await session.loadMedia(demo);
    expect(socket.sent, isEmpty);
    expect(session.latestNotice, unavailable);
    await expectLater(
        hub.resolveStream(demo), throwsA(isA<PluginDisabledError>()));
    await hub.setPluginEnabled(demoVideo, true);
    await session.loadMedia(demo);
    expect(await socket.exchange('LOAD_MEDIA', socket.sent.single.$2),
        'CLIENT_READY');
  });

  for (final withRemote in [false, true]) {
    for (final viaHub in [false, true]) {
      test(
          'local room echo uses shared storage after external toggles (same-ID remote: $withRemote, secondary hub: $viaHub)',
          () async {
        pluginId = demoVideo.id;
        final primary = createPluginHub(repository);
        addTearDown(primary.dispose);
        await installDemoVideo(primary);
        if (withRemote) await primary.subscribeRepository(repo);
        final reopened = PluginRepositoryService(dio: dio, storage: storage);
        addTearDown(reopened.dispose);
        Future<void> toggle(bool enabled) async {
          if (!viaHub) {
            return reopened.setPluginEnabled(pluginId, enabled,
                repoUrl: demoVideo.repoUrl);
          }
          final second = createPluginHub(reopened);
          try {
            await second.loadSavedRepositories();
            await second.setPluginEnabled(demoVideo, enabled);
          } finally {
            second.dispose();
          }
        }

        start(hub: primary);
        addTearDown(finish);
        session.attachSpace(room);
        final demo = SharedMediaDescriptor.fromJson({
          ...legacy.toJson(),
          'plugin_id': pluginId,
          'ep_id': 'bbb_demo_ep1',
        });
        await primary.setPluginEnabled(demoVideo, false);
        await toggle(true);
        await session.loadMedia(demo);
        expect(socket.sent.single.$1, 'LOAD_MEDIA');
        final reply =
            await socket.exchange('LOAD_MEDIA', socket.sent.single.$2);
        expect(reply, 'CLIENT_READY');
        expect(session.isDetached, isFalse);
        expect(session.mediaError, isNull);
        expect(primary.isPluginEnabled(demoVideo), isTrue);

        socket.sent.clear();
        await toggle(false);
        await session.loadMedia(demo);
        expect(socket.sent, isEmpty);
        expect(session.latestNotice, unavailable);
        await expectLater(
            primary.resolveStream(demo), throwsA(isA<PluginDisabledError>()));
        expect(primary.isPluginEnabled(demoVideo), isFalse);
        if (withRemote) {
          expect(
              primary.isPluginEnabled(primary.catalogPlugins.single), isTrue);
        }
        expect(requests, [if (withRemote) repo]);
      });
    }
  }

  test(
      'legacy video ID-only enablement includes the local source across restart',
      () async {
    pluginId = demoVideo.id;
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    await installDemoVideo(hub);
    final remote = (await hub.subscribeRepository(repo)).single;
    await hub.setPluginEnabled(demoVideo, false);
    final reopened = PluginRepositoryService(dio: dio, storage: storage);
    addTearDown(reopened.dispose);
    for (final service in [repository, reopened]) {
      expect(
          await service.isPluginEnabled(pluginId, repoUrl: demoVideo.repoUrl),
          isFalse);
      expect(await service.isPluginEnabled(pluginId, repoUrl: repo), isTrue);
      expect(await service.isPluginEnabled(pluginId), isFalse);
    }
    start(hub: hub);
    addTearDown(finish);
    session.attachSpace(room);
    final demo = SharedMediaDescriptor.fromJson({
      ...legacy.toJson(),
      'plugin_id': pluginId,
      'ep_id': 'bbb_demo_ep1',
    });
    await session.loadMedia(demo);
    expect(socket.sent, isEmpty);
    await hub.setPluginEnabled(demoVideo, true);
    await hub.setPluginEnabled(remote, false);
    expect(await reopened.isPluginEnabled(pluginId), isFalse);
    await hub.resolveStream(demo);
    await session.loadMedia(demo);
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    await hub.setPluginEnabled(remote, true);
    expect(await reopened.isPluginEnabled(pluginId), isTrue);
    await hub.setPluginEnabled(remote, false);
    await hub.removeRepository(repo);
    expect(await reopened.isPluginEnabled(pluginId), isTrue);
  });

  test('room submission rejects unregistered and disabled video sources',
      () async {
    start();
    await repository.subscribe(repo);
    session.attachSpace(room);
    await repository.setPluginEnabled('mock_vod_demo', false);
    await session.switchToVideo(SharedMediaDescriptor.fromJson({
      ...coordinates,
      'repo_url': '',
      'plugin_id': 'mock_vod_demo',
    }));
    await repository.setPluginEnabled('demo', false);
    await session.switchToVideo(episode);
    expect(socket.sent, isEmpty);
    await repository.setPluginEnabled('demo', true);
    await session.switchToVideo(episode);
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    await finish();
  });

  test('hub updates only the installed version after confirmation', () async {
    final hub = createPluginHub(repository);
    addTearDown(hub.dispose);
    final plugin = (await hub.subscribeRepository(repo)).single;
    await hub.search('Demo', plugin: plugin);
    expect(hub.isPluginInstalled(plugin), isTrue);
    version = '2';
    final result = await hub.checkForUpdates();
    expect(result.updates.single.latest.version, '2');
    expect((await repository.listPlugins()).single.version, '1');
    expect(await hub.applyAvailableUpdates(), 1);
    expect((await repository.listPlugins()).single.version, '2');
    expect(hub.repositories.single.plugins.single.version, '2');
    expect(requests, [repo, script, repo, repo, script]);
  });

  test(
      'Solo resolves, saves at zero and promotes only logical coordinates on the same player',
      () async {
    start();
    await repository.subscribe(repo);
    final player = local.player;
    await session.loadMedia(episode);
    expect(platform.opened.single.uri, 'https://cdn.test/movie.m3u8');
    expect(platform.opened.single.httpHeaders, headers);
    expect(local.isPlaying, isTrue);
    expect((await local.loadSavedSoloProgress())?.toJson(), coordinates);
    await local.seekByUser(const Duration(milliseconds: 4321));
    session.attachSpace(room, promoteCurrentPlayback: true);
    await socket.exchange('ROOM_SNAPSHOT', {'space_kind': 'DUO_PRIVATE'});
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    expect(socket.sent.single.$2, {...coordinates, 'start_position_ms': 4321});
    await socket.exchange('LOAD_MEDIA', socket.sent.single.$2);
    expect(local.player, same(player));
    expect(platform.opened, hasLength(1));
    expect(local.currentPositionMs, 4321);
    expect(socket.sent.last.$1, 'CLIENT_READY');
    expect(requests, [repo, script]);
    await finish();
  });

  test(
      'remote LOAD_MEDIA installs a missing plugin and prepares inside the guard',
      () async {
    start();
    await repository.subscribe(repo);
    session.attachSpace(room);
    await socket
        .exchange('LOAD_MEDIA', {...coordinates, 'start_position_ms': 6510});
    expect(requests, [repo, script]);
    expect(platform.opened.single.uri, 'https://cdn.test/movie.m3u8');
    expect(platform.opened.single.httpHeaders, headers);
    expect(local.currentMedia?.episodeTitle, '第一集');
    expect(local.currentPositionMs, 6510);
    expect(platform.guarded, ['open', 'seek']);
    expect(local.isPlaying, isFalse);
    expect(socket.sent.single.$1, 'CLIENT_READY');
    expect(socket.sent.single.$2,
        {'media_seq': 1, 'ep_id': 'ep1', 'position_ms': 6510});
    expect((await store.loadLatestDuo())?.lastMedia?.startPositionMs, 6510);
    await finish();
  });

  testWidgets('remote preparation suppresses playback events through 350 ms',
      (tester) async {
    start(useRepository: false);
    session.attachSpace(room);
    socket.receive('LOAD_MEDIA', {...coordinates, 'start_position_ms': 6510});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 349));
    expect(local.inRemoteGuard, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.inRemoteGuard, isFalse);
    expect(socket.sent.map((m) => m.$1), ['CLIENT_READY']);
    socket.receive('PLAY_AT', {'target_server_ts': 10000, 'position_ms': 6800});
    await tester.pump(Duration.zero);
    await local.seekByUser(const Duration(milliseconds: 8100));
    await tester.pump();
    expect(socket.sent.last.$1, 'PLAY_STATE');
    expect(socket.sent.last.$2['position_ms'], 8100);
    expect((await store.loadLatestDuo())?.lastMedia?.startPositionMs, 8100);
    socket.receive('PLAY_STATE',
        {'action': 'PAUSE', 'position_ms': 9200, 'is_playing': false},
        seq: 3);
    await tester.pump();
    expect((await store.loadLatestDuo())?.lastMedia?.startPositionMs, 9200);
    await finish();
  });

  testWidgets('promotion rejects a legacy direct URL in a logical identifier',
      (tester) async {
    start(useRepository: false);
    await local.openAndPlaySolo(SharedMediaDescriptor.fromJson({
      ...coordinates,
      'ep_id': 'https://cdn.test/old.m3u8',
    }));
    session.attachSpace(room, promoteCurrentPlayback: true);
    socket.receive('ROOM_SNAPSHOT', {'space_kind': 'DUO_PRIVATE'});
    await tester.pump();
    expect(socket.sent, isEmpty);
    expect(session.latestNotice, contains('重新选集'));
    await finish();
  });

  test(
      'failed storage keeps the granted membership available without another join',
      () async {
    final failing = SpaceCredentialsStore(preferences: _FullPreferences());
    final api = SpaceApiClient(dio: dio, credentialsStore: failing);
    await expectLater(
        api.joinSpaceByCode(
            serverBaseUrl: relay,
            code: '012345',
            deviceId: 'me',
            nickname: '甲'),
        throwsA(isA<SpaceSaveException>()
            .having((e) => e.credentials.token, 'recoverable token',
                'member-fixture')
            .having((e) => e.cause, 'write error', isA<StateError>())));
    expect(requests, ['$relay/api/v1/space/join']);
  });

  testWidgets('attach reports a storage failure without disconnecting',
      (tester) async {
    start(
        credentialsStore:
            SpaceCredentialsStore(preferences: _FullPreferences()));
    session.attachSpace(room);
    await tester.pump();
    expect(session.credentialsSaveError, StateError);
    expect(session.latestNotice, contains('凭证保存失败'));
    expect(socket.connected, isTrue);
    await finish();
  });

  test(
      'unsubscribed source and rejected plugin promise detach with distinct safe errors',
      () async {
    start();
    session.attachSpace(room);
    await socket.exchange('LOAD_MEDIA', coordinates);
    expect(session.mediaError?.code, MediaFailure.repositoryNotSubscribed);
    expect(session.mediaError?.media.repoUrl, repo);
    expect(session.isDetached, isTrue);
    expect(requests, isEmpty);
    await repository.subscribe(repo);
    await socket.exchange('LOAD_MEDIA', {...coordinates, 'ep_id': 'bad'});
    expect(session.mediaError?.code, MediaFailure.resolutionFailed);
    expect(session.latestNotice, isNot(contains('private plugin detail')));
    expect(session.isWaitingRoomReady, isFalse);
    expect(platform.opened, isEmpty);
    expect(socket.sent.map((m) => m.$1), ['PEER_STATUS', 'PEER_STATUS']);
    expect(socket.sent.last.$2, {'state': 'DETACHED'});
    await socket.exchange('LOAD_MEDIA', coordinates);
    expect(session.mediaError, isNull);
    expect(session.latestNotice, isNull);
    expect(session.isDetached, isFalse);
    expect(socket.sent[2].$1, 'PEER_STATUS');
    expect(socket.sent[2].$2, {'state': 'ONLINE'});
    expect(socket.sent.last.$1, 'CLIENT_READY');
    await finish();
  });

  test(
      'create and join persist before attach, Duo resumes by its original WS identity',
      () async {
    final api = SpaceApiClient(dio: dio, credentialsStore: store);
    await api.createSpace(
        serverBaseUrl: relay,
        mode: SessionMode.partyRoom,
        deviceId: 'host',
        nickname: '乙');
    final party = await store.load(serverBaseUrl: relay, spaceId: 'party');
    expect(party?.credentials.inviteCode, '111111');
    expect(party?.credentials.token, 'host-fixture');
    await api.joinSpaceByCode(
        serverBaseUrl: relay, code: ' 012345 ', deviceId: 'me', nickname: '甲');
    final saved = await store.loadLatestDuo();
    expect(saved?.credentials.inviteCode, '012345');
    expect(saved?.lastMedia?.startPositionMs, 2500);
    start();
    expect(await session.reconnectLatestDuo(serverBaseUrl: relay), isTrue);
    expect(socket.connected, isTrue);
    expect(session.isDuoPrivate, isTrue);
    final ws = WsClient.forSpace(session.activeCredentials!);
    expect(Uri.parse(ws.wsUrl).queryParameters, {
      'space_id': 'room',
      'device_id': 'me',
      'token': 'member-fixture',
    });
    ws.dispose();
    await repository.subscribe(repo);
    await socket.exchange('ROOM_SNAPSHOT', {
      'space_kind': 'DUO_PRIVATE',
      'media': coordinates,
      'position_ms': 9012,
      'is_playing': true,
    });
    expect(local.currentPositionMs, 9012);
    expect((await store.loadLatestDuo())?.lastMedia?.startPositionMs, 9012);
    expect(requests, [
      '$relay/api/v1/space/create',
      '$relay/api/v1/space/join',
      repo,
      script
    ]);
    await finish();
  });
}
