import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/comic_protocol.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/player/test_player.dart';
import 'core/plugin/test_runtime.dart';
import 'loopback_server.dart';
import 'fixtures/comic_demo_fixture.dart';

SyncSessionController participant(PluginRepositoryService repository,
    {SpaceCredentialsStore? credentials}) {
  final player = Player(platformPlayer: TestPlayer());
  final video =
      LocalPlayerController(player: player, resolveStream: (_) async => source);
  final reader = createLocalComic(repository);
  final session = SyncSessionController(
      localPlayer: video,
      localComic: reader,
      pluginRepository: repository,
      credentialsStore: credentials);
  addTearDown(() async {
    session.dispose();
    reader.dispose();
    video.dispose();
    await player.dispose();
  });
  return session;
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'wiring_quickjs_test'));
  late PluginRepositoryService repository;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repository = PluginRepositoryService(storage: MemoryStorage());
    addTearDown(repository.dispose);
    final plugins = createPluginHub(repository);
    addTearDown(plugins.dispose);
    await plugins.loadSavedRepositories();
    await repository.importComicDemo();
  });

  test(
      'first offline read decodes PNGs, persists read IDs and respects source removal',
      () async {
    final reader = createLocalComic(repository);
    addTearDown(reader.dispose);
    final hub = createComicHub(repository, reader);
    addTearDown(hub.dispose);
    await restoreComicLibrary(hub, reader.store, repository);
    expect(hub.allComics, isEmpty);
    final available = await repository.searchComics(
        repoUrl: 'local://custom', pluginId: 'mock_comic_demo', keyword: '');
    expect(available.map((book) => book.mediaId), ['river', 'train']);
    await hub.search('沿河');
    final book = await hub.loadDetail(hub.resultsForQuery('沿河').single);
    expect(book.unreadCount, 2);
    await hub.toggleFavorite(book);
    expect(
        await reader.openChapter(book.mediaFor(book.chapters.first)), isTrue);
    await until(
        'decoded PNG', () => reader.images.image(reader.pages.first) != null);
    expect(reader.pages.length, 2);
    hub.recordReadingProgress(
        comic: book,
        chapterId: 'river:1',
        pageIndex: 1,
        pageTotal: 2,
        viewportRatio: .25,
        markChapterRead: true);
    await reader.flush();
    final prefs = await SharedPreferences.getInstance();
    final json = jsonDecode(prefs.getString('cadence_comic_library')!);
    expect(json['books'].single['read_chapter_ids'], ['river:1']);
    final restored = LocalComicStore();
    await restored.load();
    expect(restored.favorites.single.unreadCount, 1);
    expect(restored.history.single.media.position,
        ComicPosition('river:1', 1, .25));
    final plugins = createPluginHub(repository);
    addTearDown(plugins.dispose);
    await plugins.loadSavedRepositories();
    final demo = plugins.localPlugins.single.manifest;
    expect(demo.type, 'comic');
    expect(plugins.enabledVideoPlugins.map((p) => p.id),
        isNot(contains('mock_comic_demo')));
    await plugins.setPluginEnabled(demo, false);
    await cleanupLegacyAutoComicDemo(plugins);
    expect(await repository.isPluginEnabled(demo.id), isFalse);
    expect(await reader.openChapter(reader.current!), isFalse);
    await plugins.removeLocalPlugin(demo.id);
    await cleanupLegacyAutoComicDemo(plugins);
    expect(await repository.listPlugins(), isEmpty);
  });

  test(
      'real page loader sends isolated headers when decoding and prefetching the same URL',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final demo = await repository.resolveComicChapterPages(
        repoUrl: 'local://custom',
        pluginId: 'mock_comic_demo',
        comicId: 'river',
        chapterId: 'river:1');
    final requests = <String?>[];
    server.listen((request) {
      final referer = request.headers.value('referer');
      requests.add(referer);
      final page = referer == 'https://books.test/0' ? demo.first : demo.last;
      request.response.add(base64Decode(page.url.split(',').last));
      request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/image';
    await repository.importLocalComicPlugin(
        id: 'test_pages', name: 'Pages', version: '1', sourceCode: '''
          globalThis.search = async () => [];
          globalThis.getDetail = async () => ({});
          globalThis.getChapterPages = async () => ({pages: [
            {index: 0, url: '$url', httpHeaders: {Referer: 'https://books.test/0'}},
            {index: 1, url: '$url', httpHeaders: {Referer: 'https://books.test/1'}}
          ]});
        ''');
    final reader = createLocalComic(repository);
    addTearDown(reader.dispose);
    expect(
        await reader.openChapter(ComicMedia(book: (
          repoUrl: 'local://custom',
          pluginId: 'test_pages',
          mediaId: 'river'
        ), position: ComicPosition('river:1', 0))),
        isTrue);
    await until(
        'second image', () => reader.images.image(reader.pages.last) != null);
    expect(requests, ['https://books.test/0', 'https://books.test/1']);
    expect(reader.images.image(reader.pages.first),
        isNot(same(reader.images.image(reader.pages.last))));
  });

  test(
      'Go relay and Flutter clients promote, follow, pin, change chapter, revoke and reconnect',
      () async {
    final base = await startServer();
    const store = SpaceCredentialsStore();
    final api = SpaceApiClient(credentialsStore: store, supportsComics: true);
    final host = participant(repository, credentials: store);
    final reader = host.localComic!;
    final hub = createComicHub(repository, reader);
    addTearDown(hub.dispose);
    await hub.search('river');
    final book = await hub.loadDetail(hub.resultsForQuery('river').single);
    expect(await reader.openChapter(book.mediaFor(book.chapters.last)), isTrue);
    final pages = reader.pages;
    final credentials = await api.createSpace(
        serverBaseUrl: base,
        mode: SessionMode.duoPrivate,
        deviceId: 'host',
        nickname: 'https://unsafe.test/cover.jpg');
    host.attachSpace(credentials, promoteCurrentComic: true);
    await until('Duo promotion',
        () => host.comic.leaderId == 'host' && !reader.loading);
    expect(identical(reader.pages, pages), isTrue);
    expect(host.comic.roomMode, ComicFollowMode.viewportFollow);

    final oldSocket = WsClient.forSpace(credentials);
    addTearDown(oldSocket.dispose);
    try {
      final legacy = await WebSocket.connect(oldSocket.wsUrl);
      await legacy.close();
      fail('Legacy socket replaced the comic-capable host');
    } on WebSocketException catch (error) {
      expect(error.httpStatusCode, 400);
    }

    await expectLater(
        SpaceApiClient(supportsComics: false).joinSpaceByCode(
            serverBaseUrl: base,
            code: credentials.inviteCode!,
            deviceId: 'legacy',
            nickname: '旧端'),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'upgrade', contains('升级'))));
    final peerApi = SpaceApiClient(supportsComics: true);
    final peerCredentials = await peerApi.joinSpaceByCode(
        serverBaseUrl: base,
        code: credentials.inviteCode!,
        deviceId: 'peer',
        nickname: 'reader.png');
    final otherRepository = PluginRepositoryService(storage: MemoryStorage());
    addTearDown(otherRepository.dispose);
    final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => source.close(force: true));
    final png = base64Decode(reader.pages.first.url.split(',').last);
    final requests = <String>[];
    source.listen((request) {
      expect(request.headers.value('referer'), 'https://reader.test/');
      requests.add(request.uri.path);
      request.response.add(png);
      request.response.close();
    });
    await otherRepository.importLocalComicPlugin(
        id: 'mock_comic_demo', name: 'demo', version: '2', sourceCode: '''
      function search(){}
      function getDetail(){}
      function getChapterPages(id){
        const indices = id === 'river:2' ? [0,1,2,3] : [0,1];
        return {pages:indices.map(index=>({index,url:'http://127.0.0.1:${source.port}/'+index,
          headers:{Referer:'https://reader.test/'}}))};
      }
    ''');
    final peer = participant(otherRepository);
    peer.attachSpace(peerCredentials);
    final second = peer.localComic!;
    await until(
        'second seat', () => second.pages.length == 4 && host.isRoomLocked);
    expect(host.members.map((member) => member.deviceId),
        unorderedEquals(['host', 'peer']));
    expect(peer.comic.mode, ComicFollowMode.following);
    await until(
        'initial window',
        () =>
            second.pages.length == 4 &&
            second.pages.every((page) => second.images.image(page) != null));
    expect(requests.first, '/0');
    expect(requests, unorderedEquals(['/0', '/1', '/2', '/3']));
    final beforeRevocation = List.of(requests);
    peer.comic.sendPin(pageIndex: 0, normX: .3, normY: .75, text: '这里');
    await until(
        'pin',
        () =>
            host.comic.pins.isNotEmpty && peer.comic.pins.isNotEmpty ||
            host.isDetached);
    for (final client in [host, peer]) {
      expect(client.isDetached, isFalse);
      expect(client.comic.pins.single.senderName, 'reader.png');
    }
    expect(host.comic.pins.single.senderId, 'peer');
    expect(host.comic.pins.single.normY, .75);
    peer.resyncToRoom();
    await until(
        'snapshot pin',
        () =>
            peer.comic.pins.firstOrNull?.remainingMs != null &&
            !second.loading);
    expect(peer.comic.pins.single.remainingMs, inInclusiveRange(1, 10000));
    expect(peer.comic.pins.single.senderName, 'reader.png');
    host.comic.sendPin(pageIndex: 0, normX: .1, normY: .2, text: '收到');
    await until('safe host name', () => peer.comic.pins.length == 2);
    expect(peer.comic.pins.last.senderName, '伙伴');
    await otherRepository.setPluginEnabled('mock_comic_demo', false);
    reader.onUserViewport(ComicPosition('river:2', 3, .27));
    await until(
        'remote after disable', () => peer.comic.anchor?.pageIndex == 3);
    await until(
        'end of prefetch or revoked',
        () =>
            peer.isDetached || second.images.image(second.pages.last) != null);
    expect(requests, beforeRevocation);
    expect(peer.isDetached, isTrue);
    expect(second.pages, isEmpty);
    second.retryPage(3);
    second.positionAt(ComicPosition('river:2', 2));
    await until('relay acknowledged detachment',
        () => host.comic.memberModes['peer'] == ComicFollowMode.detached);
    expect(requests, beforeRevocation);
    await otherRepository.setPluginEnabled('mock_comic_demo', true);
    peer.resyncToRoom();
    await until(
        'restored follower',
        () =>
            !peer.isDetached &&
            second.current?.position.pageIndex == 3 &&
            second.pages.length == 4);
    reader.onUserViewport(ComicPosition('river:2', 2, .42));
    await until('viewport', () => second.current?.position.pageIndex == 2);
    expect(second.current!.position.viewportRatio, .42);
    peer.comic.requestFollowMode(ComicFollowMode.freeRead);
    await until(
        'personal mode', () => peer.comic.mode == ComicFollowMode.freeRead);
    expect(peer.comic.roomMode, ComicFollowMode.viewportFollow);
    second.onUserViewport(ComicPosition('river:2', 3, .71));
    await until(
        'independent track', () => host.comic.members['peer']?.pageIndex == 3);
    expect(host.comic.anchor!.pageIndex, 2);
    await repository.setPluginEnabled('mock_comic_demo', false);
    final originalSeq = host.comic.mediaSeq;
    await host.comic.loadMedia(book.mediaFor(book.chapters.first));
    expect(host.latestNotice, contains('漫画源不可用'));
    expect(await reader.openChapter(reader.current!), isFalse);
    host.resyncToRoom();
    await until('revoked reuse', () => host.isDetached);
    expect(host.comic.mediaSeq, originalSeq);
    expect(peer.comic.media!.position.chapterId, 'river:2');
    await repository.setPluginEnabled('mock_comic_demo', true);
    host.resyncToRoom();
    await until('restore access',
        () => !host.isDetached && reader.error == null && !reader.loading);
    await host.comic.loadMedia(book.mediaFor(book.chapters.first, 1, .5));
    await until('chapter switch',
        () => second.current?.position.chapterId == 'river:1');
    expect(peer.comic.pins, isEmpty);
    expect(host.comic.pins, isEmpty);
    expect(host.comic.duoSnapshot?.position, ComicPosition('river:1', 1, .5));
    host.detachToSoloMode();
    final saved = await store.loadLatestDuo(serverBaseUrl: base);
    expect(saved!.lastComic!.position, ComicPosition('river:1', 1, .5));
    expect(saved.lastMedia, isNull);
    expect(await host.reconnectLatestDuo(serverBaseUrl: base), isTrue);
    await until(
        'reconnected snapshot', () => host.comic.active && !reader.loading);
    expect(reader.current!.position, ComicPosition('river:1', 1, .5));
    expect(host.comic.anchor, ComicPosition('river:1', 1, .5));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
