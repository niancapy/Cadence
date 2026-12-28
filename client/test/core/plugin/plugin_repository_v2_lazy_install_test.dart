import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart'
    show ComicMedia, ComicPosition;
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart'
    show resetPluginImageClient;
import 'image_fixture.dart';
import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/clock_sync.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart'
    show PluginHubController, PluginHubException;
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../loopback_server.dart';
import '../player/test_player.dart';
import '../sync/sync_session_controller_test.dart' show credentials;
import '../sync/test_socket.dart';
import 'test_runtime.dart';

const repo = 'https://repo.test/index.v2.json';
const id = 'kei.zh.demo';
const media = SharedMediaDescriptor(
    pluginId: id,
    repoUrl: repo,
    mediaId: 'show',
    lineIndex: 0,
    epId: 'ep',
    title: 'Demo');

class _Storage extends MemoryStorage {
  final failures = <String>{};
  final blocked = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<String?> getString(String key) async {
    if (key.startsWith('plugin.script:') && failures.remove('pauseCache')) {
      blocked.complete();
      await resume.future;
    }
    return super.getString(key);
  }

  @override
  Future<void> remove(String key) async {
    if (failures.contains('remove') && key.startsWith('plugin.script:')) {
      throw StateError('cache busy');
    }
    await super.remove(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    if (failures.contains('enable') && key == 'plugin.enabled:$id') {
      throw StateError('enablement busy');
    }
    if (failures.contains('commit') && key.startsWith('plugin.index:')) {
      throw StateError('index busy');
    }
    await super.setString(key, value);
  }
}

class _LoopbackHttp extends HttpOverrides {}

enum _HostReturn {
  uninterrupted,
  foreground,
  late,
  duringBarrier,
  afterBarrier,
  backgroundTwice,
  revokedBeforeReturn,
  afterPlayAt,
  delayedPlayAt,
  delayedPlayAtAfterSpeed,
  delayedPlayAtAfterLock,
  disabled,
}

enum _GuestResync { immediate, after600ms }

class _RoomSocket extends WsClient {
  _RoomSocket(SpaceCredentials creds)
      : super(
            wsUrl: AppConfig.toWebSocketUrl(
                httpBaseUrl: creds.serverBaseUrl,
                spaceId: creds.spaceId,
                deviceId: creds.deviceId,
                token: creds.token),
            spaceId: creds.spaceId,
            deviceId: creds.deviceId,
            clockSync: ClockSync());

  final statuses = <String>[];
  final ready = <String>[];
  final readySeqs = <int>[];
  final starts = <String>[];
  final startSeqs = <int>[];
  bool delayed = false;
  bool receivedPause = false;
  late int targetServerTs;
  int snapshots = 0;
  int resyncs = 0;

  // Start each frame's latency on arrival, then deliver in wire order.
  @override
  late final Stream<WsEnvelope> messages = () {
    final pending = StreamController<Future<WsEnvelope>>.broadcast();
    final sub = super.messages.listen((frame) {
      pending.add(Future.delayed(
          delayed ? const Duration(milliseconds: 1500) : Duration.zero,
          () => frame));
    }, onDone: pending.close);
    pending.onCancel = sub.cancel;
    return pending.stream.asyncMap((frame) => frame);
  }();

  @override
  void send(String type, Map<String, dynamic> payload, {int seq = 0}) {
    if (type == 'RESYNC_ME') resyncs++;
    if (type == 'PEER_STATUS') statuses.add(payload['state'] as String);
    if (type == 'CLIENT_READY') {
      ready.add(payload['ep_id'] as String);
      readySeqs.add(payload['media_seq'] as int);
    }
    super.send(type, payload, seq: seq);
  }
}

class _OpeningPlayer extends TestPlayer {
  Future<void> Function()? whileOpening;
  int plays = 0;
  int seeks = 0;

  @override
  Future<void> play() {
    plays++;
    return super.play();
  }

  @override
  Future<void> seek(Duration duration) {
    seeks++;
    return super.seek(duration);
  }

  void startBuffering() => bufferingController.add(true);

  void publishDuration() {
    state = state.copyWith(duration: const Duration(hours: 1));
    durationController.add(state.duration);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    await super.open(playable, play: play);
    await whileOpening?.call();
  }
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'lazy_quickjs'));
  late _Storage storage;
  late Dio dio;
  late PluginRepositoryService service;
  late Map<String, dynamic> index;
  late Map<String, dynamic> entry;
  late List<int> bytes;
  late List<String> requests;

  void release(
      {String version = '1.0',
      bool comic = false,
      bool nsfw = false,
      String extra = ''}) {
    final meta = {
      'schemaVersion': 2,
      'id': id,
      'name': '测试',
      'version': version,
      'mediaType': comic ? 'comic' : 'video',
      'lang': 'zh-Hans',
      'nsfw': nsfw,
      'capabilities': [
        'search',
        'detail',
        'popular',
        'latest',
        comic ? 'pages' : 'streams'
      ]
    };
    bytes = utf8.encode('''
      globalThis.manifest=${jsonEncode(meta)};
      globalThis.search=async keyword=>({items:[{mediaId:'show',title:keyword}],hasNextPage:false});
      globalThis.getDetail=async()=>({});
      globalThis.getStream=async(media,ep)=>({url:'https://cdn.test/'+media+'/'+ep,format:'mp4',httpHeaders:{Referer:'v$version'}});
      globalThis.getChapterPages=async(book,ch)=>({pages:[{index:0,url:'https://cdn.test/'+book+'/'+ch}]});
      globalThis.getPopular=async page=>({items:[{mediaId:'show',title:String(page)}],hasNextPage:true});
      globalThis.getLatest=async()=>search('latest');
      $extra
    ''');
    entry = {
      ...meta,
      'iconUrl': './icon.png',
      'scriptUrl': './demo.js',
      'sha256': sha256.convert(bytes).toString()
    };
    index = {
      'schemaVersion': 2,
      'repo': {'id': 'demo', 'name': 'Demo'},
      'plugins': [entry],
      '_installed': {id: entry}
    };
  }

  setUp(() {
    storage = _Storage();
    dio = Dio();
    service = PluginRepositoryService(dio: dio, storage: storage);
    requests = [];
    release();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.followRedirects, isFalse);
      requests.add(options.uri.path);
      handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 200,
          data:
              options.uri.path.endsWith('.json') ? jsonEncode(index) : bytes));
    }));
  });
  for (final action in ['uninstall', 'unsubscribe', 'hide']) {
    test('v2.1 $action clears source cookies, cooldown and sealed settings',
        () async {
      SharedPreferences.setMockInitialValues({});
      service.dispose();
      final store = PluginSourceSettingsStore(
          await SharedPreferences.getInstance(),
          storage: storage,
          encrypt: (value) => 'sealed-$value',
          decrypt: (value) => value.substring(7));
      service = PluginRepositoryService(
          dio: dio, storage: storage, settingsStore: store)
        ..showNsfw = true;
      release(comic: true, nsfw: true);
      entry['preferences'] = [
        {'key': 'token', 'label': 'Token', 'type': 'secret'}
      ];
      final plugin = (await service.subscribe(repo)).single;
      await service.installPlugin(repoUrl: repo, pluginId: id);
      await store.write(plugin, 'token', 'demo');
      final uri = Uri.parse('https://demo.test');
      await service.cookieJar.saveFromResponseHeaders(
          repo, id, uri, ['sid=demo; Secure; HttpOnly']);
      expect(
          await service.cookieJar.buildCookieHeader(repo, id, uri), 'sid=demo');
      expect(
          storage.values.values.any((value) => value.contains('sealed-demo')),
          isTrue);
      final scope = jsonEncode([repo, id]);
      service.rateLimiter.recordRetryAfter(scope, uri.host, '60');
      switch (action) {
        case 'hide':
          await service.setShowNsfw(false);
        case 'unsubscribe':
          await service.unsubscribe(repo);
        default:
          await service.uninstallExtension(repo, id);
      }
      expect(await service.cookieJar.buildCookieHeader(repo, id, uri), isEmpty);
      expect(await store.read(plugin, 'token'), isNull);
      expect(
          storage.values.keys.where((key) => key.startsWith('plugin.prefs:')),
          isEmpty);
      await service.rateLimiter
          .acquire(scope, uri.host)
          .timeout(const Duration(seconds: 1));
    });
  }
  test('reader resolves lazy pages using repository mirror and network scope',
      () async {
    SharedPreferences.setMockInitialValues({});
    release(comic: true, extra: '''
      globalThis.getChapterPages=async()=>({pages:[{index:0,lazy:true,pageToken:'first'}]});
      globalThis.resolvePageUrl=async(b,c,t)=>({url:cadence.source.baseUrl+'/'+b+'/'+c+'/'+t});
    ''');
    entry['baseUrl'] = 'https://demo.test';
    entry['mirrors'] = ['https://mirror.test'];
    await service.subscribe(repo);
    final plugin = await service.installPlugin(repoUrl: repo, pluginId: id);
    await service.settingsStore.write(plugin, '_mirror', 'https://mirror.test');
    final reader = createLocalComic(service);
    addTearDown(reader.dispose);
    final media = ComicMedia(
        book: (repoUrl: repo, pluginId: id, mediaId: 'book'),
        position: ComicPosition('ch', 0));
    final pages = await reader.loadPages(media);
    expect(reader.images.cookieJar, same(service.cookieJar));
    expect(reader.images.rateLimiter, same(service.rateLimiter));
    expect(pages.single.isLazy, isTrue);
    final uri = Uri.parse('https://mirror.test/book/ch/first');
    await service.cookieJar
        .saveFromResponseHeaders(repo, id, uri, ['sid=demo; Secure']);
    final fixture = await imageFixture(2, 2);
    final images = Dio();
    late RequestOptions sent;
    images.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      sent = request;
      handler.resolve(Response(
          requestOptions: request,
          statusCode: 200,
          data: ResponseBody.fromBytes(fixture.png, 200)));
    }));
    resetPluginImageClient(images);
    addTearDown(resetPluginImageClient);
    final loaded = Completer<void>();
    reader.images.setChapter(media, service.registrationGeneration(repo, id),
        spread: false);
    reader.images.addListener(loaded.complete);
    reader.images.show(pages, [0]);
    await loaded.future.timeout(const Duration(seconds: 5));
    expect(reader.images.error(pages.single), isNull);
    expect(reader.images.image(pages.single), isNotNull);
    expect(sent.uri, uri);
    expect(sent.headers['cookie'], 'sid=demo');
  });
  test('v2.1 lazy pages enforce cancellation and revocation', () async {
    release(
        comic: true,
        extra:
            "globalThis.resolvePageUrl=async (b,c,t)=>({url:'https://cdn.test/'+t});");
    await service.subscribe(repo);
    await service.installPlugin(repoUrl: repo, pluginId: id);
    final page = ComicPage.lazy(index: 3, pageToken: 'page');
    Future<ComicPage> resolve([CancelToken? token]) =>
        service.resolveComicPageUrl(id, 'book', 'ch', page, cancelToken: token);
    expect((await resolve()).index, 3);
    await expectLater(resolve(CancelToken()..cancel()), throwsStateError);
    await service.uninstallExtension(repo, id);
    await expectLater(resolve(), throwsStateError);
  });
  tearDown(() {
    service.dispose();
    dio.close(force: true);
  });

  Future<PluginManifest> install() =>
      service.installPlugin(repoUrl: repo, pluginId: id);
  Future<void> uninstall() =>
      service.uninstallPlugin(repoUrl: repo, pluginId: id);
  Iterable<String> scripts() =>
      storage.values.keys.where((key) => key.startsWith('plugin.script:'));

  for (final scenario in [..._HostReturn.values, ..._GuestResync.values]) {
    final hostOnly = scenario is _GuestResync;
    final changeSpeed = scenario == _HostReturn.delayedPlayAtAfterSpeed;
    final lockRoom = scenario == _HostReturn.delayedPlayAtAfterLock;
    final delayed =
        scenario == _HostReturn.delayedPlayAt || changeSpeed || lockRoom;
    final revoke = scenario != _HostReturn.uninterrupted;
    final interrupted = scenario == _HostReturn.backgroundTwice ||
        scenario == _HostReturn.revokedBeforeReturn;
    final background = interrupted ||
        delayed ||
        scenario == _HostReturn.duringBarrier ||
        scenario == _HostReturn.afterBarrier ||
        scenario == _HostReturn.afterPlayAt;
    final holdOther = scenario == _HostReturn.foreground ||
        (background && scenario != _HostReturn.afterBarrier);
    test(
        hostOnly
            ? 'Go party HOST_ONLY resync with SPEED in flight ${scenario.name}'
            : 'Go party follows guest episode switch with host ${scenario.name}',
        () => HttpOverrides.runWithHttpOverrides(() async {
              SharedPreferences.setMockInitialValues({});
              final base = await startServer();
              final api = SpaceApiClient();
              final host = await api.createSpace(
                  serverBaseUrl: base,
                  mode: SessionMode.partyRoom,
                  controlMode: hostOnly ? 'HOST_ONLY' : 'CO_CONTROL',
                  deviceId: 'host',
                  nickname: 'Host');
              await service.subscribe(repo);
              await install();
              final sessions = <SyncSessionController>[];
              final ticks = <String, String>{};
              final players = <_OpeningPlayer>[];
              final sockets = <_RoomSocket>[];
              for (final device in ['host', 'guest', 'other']) {
                final owner = device == 'host';
                final identity = owner
                    ? host
                    : await api.joinSpaceByCode(
                        serverBaseUrl: base,
                        code: host.inviteCode!,
                        deviceId: device,
                        nickname: device);
                final platform = _OpeningPlayer();
                players.add(platform);
                final player = LocalPlayerController(
                    player: Player(platformPlayer: platform),
                    resolveStream:
                        owner ? service.resolve : (_) async => source);
                final room = SyncSessionController(
                    localPlayer: player,
                    pluginRepository: owner ? service : null,
                    createClient: (creds) {
                      final socket = _RoomSocket(creds);
                      sockets.add(socket);
                      socket.messages.listen((event) {
                        if (event.type == 'ROOM_SNAPSHOT') socket.snapshots++;
                        if (event.type == 'PLAY_AT') {
                          socket.starts.add(event.payload['ep_id'] as String);
                          socket.startSeqs.add(event.seq);
                          socket.targetServerTs =
                              event.payload['target_server_ts'] as int;
                        }
                        if (event.type == 'PLAY_STATE' &&
                            event.payload['action'] == 'PAUSE') {
                          socket.receivedPause = true;
                        }
                        if (event.type == 'SYNC_TICK') {
                          ticks[device] = event.senderId;
                        }
                      });
                      return socket;
                    });
                addTearDown(() async {
                  room.dispose();
                  player.dispose();
                  await player.player.dispose();
                });
                room.attachSpace(identity);
                sessions.add(room);
              }
              await until(
                  'three snapshots',
                  () => sessions.every(
                      (s) => s.hasRoomSnapshot && s.members.length == 3));
              final owner = sessions.first;
              await owner.loadMedia(media);
              await until('host ticks reach both guests',
                  () => ticks['guest'] == 'host' && ticks['other'] == 'host');
              expect(
                  sessions.every((s) =>
                      s.localPlayer.isPlaying && s.timekeeperId == 'host'),
                  isTrue);
              if (hostOnly) {
                final guest = sessions[1];
                final wire = sockets[1];
                final platform = players[1];
                final frames = <WsEnvelope>[];
                wire.messages.listen(frames.add);
                wire.delayed = true;
                expect(guest.canControlRoom, isFalse);
                await owner.localPlayer.setSpeedByUser(1.25);
                await until('other guest applied SPEED',
                    () => players.last.state.rate == 1.25);
                await guest.localPlayer.pauseByUser();
                expect(guest.isDetached, isTrue);
                await until(
                    'guest detached on server',
                    () => sessions.last.members.any(
                        (m) => m.deviceId == 'guest' && m.state == 'DETACHED'));
                if (scenario == _GuestResync.after600ms) {
                  await Future<void>.delayed(const Duration(milliseconds: 600));
                }
                expect(guest.localPlayer.baseSpeed, 1.0);
                final plays = platform.plays;
                final seeks = platform.seeks;
                guest.resyncToRoom();
                await until('directed PLAY_AT', () => wire.starts.length == 2);
                for (var i = 0; i < 2; i++) {
                  ticks.remove('guest');
                  await until('guest received host tick',
                      () => ticks['guest'] == 'host');
                }
                expect(wire.resyncs, 1);
                expect(wire.startSeqs, [2, 3]);
                expect(
                    frames
                        .where((e) =>
                            e.type == 'PLAY_STATE' || e.type == 'PLAY_AT')
                        .map((e) => (e.payload['action'] ?? e.type, e.seq)),
                    [('SPEED', 3), ('PLAY_AT', 3)]);
                expect(guest.localPlayer.baseSpeed, 1.25);
                expect(guest.isDetached, isFalse);
                expect(sessions.last.members.map((m) => m.state),
                    ['ONLINE', 'ONLINE', 'ONLINE']);
                expect(sessions.map((s) => s.localPlayer.isPlaying),
                    [true, true, true]);
                expect(platform.plays - plays, 1);
                expect(platform.seeks - seeks, 1);
                return;
              }
              final hostPlayer = players.first;
              final hostSocket = sockets.first;
              final guests = sessions.skip(1);
              bool playingNext(SyncSessionController s) =>
                  s.localPlayer.currentMedia?.epId == 'ep2' &&
                  s.localPlayer.isPlaying;
              if (revoke) {
                ticks.clear();
                await service.setPluginEnabled(id, false, repoUrl: repo);
                expect(hostPlayer.stops, 1);
                expect(owner.localPlayer.isPlaying, isFalse);
                expect(hostSocket.statuses, ['DETACHED']);
                expect(owner.mediaError?.code, MediaFailure.resolutionFailed);
                // Go excludes the new timekeeper itself from the broadcast.
                await until('new guest clock reaches host and other guest', () {
                  final clock = owner.timekeeperId;
                  return {'guest', 'other'}.contains(clock) &&
                      ticks['host'] == clock &&
                      ticks[clock == 'guest' ? 'other' : 'guest'] == clock;
                });
                for (final guest in guests) {
                  expect(guest.localPlayer.isPlaying, isTrue);
                  expect(guest.timekeeperId, owner.timekeeperId);
                  expect(
                      guest.members
                          .singleWhere((m) => m.deviceId == 'host')
                          .state,
                      'DETACHED');
                }
                expect(owner.isDetached, isTrue);
                expect(hostSocket.statuses, ['DETACHED']);
                if (scenario != _HostReturn.disabled) {
                  await service.setPluginEnabled(id, true, repoUrl: repo);
                }
                expect(owner.isDetached, isTrue);
              }
              if (background) owner.notifyAppLifecycle(inBackground: true);
              final releaseOther = Completer<void>();
              if (holdOther) {
                players.last.whileOpening = () => releaseOther.future;
              }
              if (scenario == _HostReturn.late) {
                // Force a late join after the guests have passed the barrier.
                hostPlayer.whileOpening = () => until(
                    'guests playing ep2 before host ready',
                    () => guests.every(playingNext));
              }
              final next = SharedMediaDescriptor.fromJson(
                  {...media.toJson(), 'ep_id': 'ep2'});
              expect(sessions[1].canControlRoom, isTrue);
              await sessions[1].loadMedia(next);
              if (scenario == _HostReturn.disabled) {
                await until(
                    'only guests playing ep2',
                    () =>
                        guests.every(playingNext) &&
                        owner.mediaError?.media.epId == 'ep2');
                expect(owner.isDetached, isTrue);
                expect(owner.localPlayer.isPlaying, isFalse);
                expect(owner.isWaitingRoomReady, isFalse);
                expect(owner.mediaError?.code, MediaFailure.resolutionFailed);
                expect(hostSocket.statuses, ['DETACHED', 'DETACHED']);
                expect(hostSocket.ready, ['ep']);
                expect(hostSocket.starts, ['ep']);
                expect(hostPlayer.stops, 1);
                return;
              }
              if (background) {
                await until(
                    'host prepared in background and guest ready',
                    () =>
                        owner.localPlayer.currentMedia?.epId == 'ep2' &&
                        owner.isDetached &&
                        !owner.isWaitingRoomReady &&
                        sockets[1].ready.contains('ep2'));
                if (!holdOther) {
                  await until('guests already playing ep2',
                      () => guests.every(playingNext));
                }
                expect(hostSocket.ready, ['ep']);
                expect(hostSocket.statuses, ['DETACHED', 'BACKGROUND']);
                owner.notifyAppLifecycle(inBackground: false);
                expect(owner.isDetached, isTrue);
                owner.resyncToRoom();
              }
              final startDelay = Stopwatch();
              if (holdOther) {
                await until(
                    'host back in active barrier',
                    () =>
                        sockets[1].ready.contains('ep2') &&
                        sessions.last.members.any(
                            (m) => m.deviceId == 'host' && m.state == 'READY'));
                expect(sockets.last.ready, ['ep']);
                if (interrupted) {
                  expect(hostSocket.ready, ['ep', 'ep2']);
                  expect(owner.isWaitingRoomReady, isTrue);
                  owner.notifyAppLifecycle(inBackground: true);
                  await until(
                      'host excluded before barrier release',
                      () => sessions.last.members.any((m) =>
                          m.deviceId == 'host' && m.state == 'BACKGROUND'));
                }
                startDelay.start();
                hostSocket.delayed = delayed;
                releaseOther.complete();
              }
              if (delayed) {
                final plays = hostPlayer.plays;
                final seeks = hostPlayer.seeks;
                await until(
                    'barrier PLAY_AT in flight to host',
                    () =>
                        sockets.skip(1).every((s) => s.starts.contains('ep2')));
                owner.notifyAppLifecycle(inBackground: true);
                await until('guests playing', () => guests.every(playingNext));
                if (changeSpeed) {
                  await sessions[1].localPlayer.setSpeedByUser(1.25);
                  await until('other guest applied SPEED',
                      () => players.last.state.rate == 1.25);
                }
                if (lockRoom) {
                  owner.toggleRoomLock();
                  await until('both guests saw ROOM_LOCK',
                      () => guests.every((s) => s.isRoomLocked));
                }
                await Future<void>.delayed(const Duration(milliseconds: 500));
                expect(hostSocket.starts, ['ep']);
                owner.notifyAppLifecycle(inBackground: false);
                expect(hostSocket.ready, ['ep', 'ep2', 'ep2']);
                expect(hostSocket.readySeqs.skip(1), [3, 3]);
                await until('first start', () => sessions.every(playingNext));
                await Future<void>.delayed(const Duration(milliseconds: 430));
                await owner.localPlayer.pauseByUser();
                await until(
                    'both guests applied PAUSE',
                    () =>
                        sockets.skip(1).every((s) => s.receivedPause) &&
                        sessions.every((s) => !s.localPlayer.isPlaying));
                expect(hostSocket.starts, ['ep', 'ep2']);
                await until('late directed PLAY_AT',
                    () => hostSocket.starts.length == 3);
                await Future<void>.delayed(const Duration(milliseconds: 100));
                expect(hostSocket.starts, ['ep', 'ep2', 'ep2']);
                expect(hostSocket.startSeqs.skip(1),
                    [4, changeSpeed || lockRoom ? 5 : 4]);
                expect(sessions.map((s) => s.localPlayer.isPlaying),
                    [false, false, false]);
                expect(hostPlayer.plays - plays, 1);
                expect(hostPlayer.seeks - seeks, 1);
                return;
              }
              if (interrupted) {
                await until('both guests started without host',
                    () => guests.every(playingNext));
                expect(hostSocket.starts, ['ep']);
                if (scenario == _HostReturn.revokedBeforeReturn) {
                  await service.setPluginEnabled(id, false, repoUrl: repo);
                  owner.notifyAppLifecycle(inBackground: false);
                  await until(
                      'revoked host remains detached',
                      () => sessions.last.members.any((m) =>
                          m.deviceId == 'host' && m.state == 'DETACHED'));
                  expect(hostPlayer.stops, 2);
                  expect(owner.localPlayer.isPlaying, isFalse);
                  expect(owner.isDetached, isTrue);
                  expect(owner.isWaitingRoomReady, isFalse);
                  expect(hostSocket.statuses, [
                    'DETACHED',
                    'BACKGROUND',
                    'ONLINE',
                    'BACKGROUND',
                    'DETACHED'
                  ]);
                  expect(hostSocket.ready, ['ep', 'ep2']);
                  expect(hostSocket.starts, ['ep']);
                  return;
                }
                owner.notifyAppLifecycle(inBackground: false);
              }
              if (scenario == _HostReturn.afterPlayAt) {
                await until('host received scheduled ep2 start',
                    () => hostSocket.starts.contains('ep2'));
                owner.notifyAppLifecycle(inBackground: true);
                owner.notifyAppLifecycle(inBackground: false);
              }
              await until(
                  'all three playing ep2 and ONLINE',
                  () => sessions.every((s) =>
                      playingNext(s) &&
                      !s.isDetached &&
                      !s.isWaitingRoomReady &&
                      s.members.length == 3 &&
                      s.members.every((m) => m.state == 'ONLINE')));
              if (holdOther && !interrupted) {
                expect(
                    startDelay.elapsed, lessThan(const Duration(seconds: 3)));
                expect(
                    sockets.map((s) => s.targetServerTs).toSet(), hasLength(1));
              }
              final rounds =
                  scenario == _HostReturn.duringBarrier || interrupted ? 2 : 1;
              for (var i = 0; i < rounds; i++) {
                ticks.clear();
                await until('ep2 host ticks reach both guests',
                    () => ticks['guest'] == 'host' && ticks['other'] == 'host');
              }
              expect(sockets, hasLength(3));
              for (final socket in sockets) {
                expect(socket.snapshots, 1);
                expect(socket.starts, ['ep', 'ep2']);
                expect(socket.ready, [
                  'ep',
                  'ep2',
                  if (interrupted && socket == hostSocket) 'ep2'
                ]);
              }
              expect(hostSocket.statuses.where((s) => s == 'DETACHED'),
                  hasLength(revoke ? 1 : 0));
              expect(hostPlayer.stops, revoke ? 1 : 0);
              expect(owner.mediaError, isNull);
            }, _LoopbackHttp()));
  }

  for (final legacy in [false, true]) {
    final first = SharedMediaDescriptor.fromJson(
        {...media.toJson(), if (legacy) 'repo_url': ''});
    const start = {'position_ms': 0, 'target_server_ts': 10000};
    late PluginHubController hub;
    late _OpeningPlayer platform;
    late LocalPlayerController local;
    late TestSocket socket;
    late SyncSessionController session;

    void createPlayer({bool adult = false}) {
      SharedPreferences.setMockInitialValues({});
      release(nsfw: adult);
      hub = createPluginHub(service)..showNsfw = adult;
      addTearDown(hub.dispose);
      platform = _OpeningPlayer();
      local = LocalPlayerController(
          player: Player(platformPlayer: platform),
          resolveStream: hub.resolveStream,
          videoCatalog: hub);
    }

    Future<void> startRoom() async {
      await hub.installPlugin((await hub.subscribeRepository(repo)).single);
      socket = TestSocket();
      session = SyncSessionController(
          localPlayer: local,
          pluginRepository: service,
          videoCatalog: hub,
          createClient: (_) => socket);
      addTearDown(() async {
        session.dispose();
        local.dispose();
        await local.player.dispose();
      });
      session.attachSpace(credentials(SessionMode.partyRoom));
      socket.receive(
          'ROSTER_UPDATE', {'timekeeper_id': 'me', 'host_device_id': 'me'});
      expect(
          await socket.exchange('LOAD_MEDIA', first.toJson()), 'CLIENT_READY');
      socket.receive('PLAY_AT', start, seq: 2);
      await pumpEventQueue();
      expect(session.timekeeperId, session.myDeviceId);
      expect(local.isPlaying, isTrue);
    }

    test('background readiness rechecks V2 authorization legacy=$legacy',
        () async {
      createPlayer();
      await startRoom();
      await service.setPluginEnabled(id, false, repoUrl: repo);
      await service.setPluginEnabled(id, true, repoUrl: repo);
      session.notifyAppLifecycle(inBackground: true);
      socket.receive('LOAD_MEDIA', {...first.toJson(), 'ep_id': 'ep2'}, seq: 3);
      await until('background ep2 prepared',
          () => local.currentMedia?.epId == 'ep2' && session.isDetached);
      socket.sent.clear();
      await service.setPluginEnabled(id, false, repoUrl: repo);
      expect(platform.stops, 2);
      session.notifyAppLifecycle(inBackground: false);
      session.resyncToRoom();
      expect(session.isDetached, isTrue);
      expect(session.isWaitingRoomReady, isFalse);
      expect(session.mediaError?.code, MediaFailure.resolutionFailed);
      expect(socket.sent.single.$2, {'state': 'DETACHED'});
      expect(local.isPlaying, isFalse);
    });

    Future<void> replaceSource() async {
      await service.importLocalPlugin(
          id: id, name: 'Local', version: '1', sourceCode: '''
            globalThis.search = async () => [];
            globalThis.getDetail = async () => ({});
            globalThis.getPlayUrl = async () => ({url:"https://cdn.test/local.mp4",format:"mp4"});
          ''');
      await hub.loadSavedRepositories();
      expect(hub.legacyVideoSource(id)?.repoUrl, PluginManifest.localRepoUrl);
    }

    for (final change in [
      'disable',
      'uninstall',
      'unsubscribe',
      'hide NSFW',
      if (legacy) 'replace',
      'control'
    ]) {
      test('active V2 clock after $change legacy=$legacy', () async {
        createPlayer(adult: change == 'hide NSFW');
        await startRoom();
        socket.sent.clear();
        switch (change) {
          case 'disable':
            await service.setPluginEnabled(id, false, repoUrl: repo);
          case 'uninstall':
            await uninstall();
          case 'unsubscribe':
            await service.unsubscribe(repo);
          case 'hide NSFW':
            hub.showNsfw = false;
          case 'replace':
            await replaceSource();
          case 'control':
            hub.showNsfw = true;
        }
        await pumpEventQueue();
        final allowed = change == 'control';
        expect(platform.stops, allowed ? 0 : 1);
        expect(local.currentStreamAuthorized, allowed);
        expect(platform.state.playing, allowed);
        expect(session.isDetached, !allowed);
        expect(session.mediaError?.code,
            allowed ? null : MediaFailure.resolutionFailed);
        if (!allowed) {
          expect(session.mediaError!.media.sameEpisode(first), isTrue);
          socket.receive('PLAY_AT', start, seq: 3);
          await pumpEventQueue();
          expect(await local.play(), isFalse);
          await local.player.play();
          await pumpEventQueue();
          expect(platform.state.playing, isFalse);
          expect(socket.sent.single.$1, 'PEER_STATUS');
          expect(socket.sent.single.$2['state'], 'DETACHED');
        } else {
          expect(socket.sent, isEmpty);
        }
      });
    }

    for (final command in ['PAUSE', 'SEEK', 'none', 'dispose', 'revoke']) {
      testWidgets('WatchPage V2 retry during $command legacy=$legacy',
          (tester) async {
        createPlayer();
        await tester.runAsync(startRoom);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(MaterialApp(
            theme: buildCadenceDarkTheme(session.mode),
            home: WatchPage(
                localPlayer: local,
                syncSession: session,
                deviceId: 'me',
                videoSurfaceBuilder: (_) => const SizedBox.expand())));
        await tester.pumpAndSettle();
        await platform.seek(const Duration(seconds: 60));
        platform.startBuffering();
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
        expect(local.isStalled, isTrue);
        platform.hasDuration = false;
        await tester.runAsync(() async {
          await tester
              .tap(find.byKey(const ValueKey('watch_buffering_retry_btn')));
          await until('QuickJS retry open', () => platform.opened.length == 2);
        });
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(platform.opened, hasLength(2));
        expect(platform.state.duration, Duration.zero);
        expect(local.currentStreamAuthorized, isTrue);
        socket.sent.clear();
        if (command == 'revoke') {
          await tester.runAsync(
              () => service.setPluginEnabled(id, false, repoUrl: repo));
          await tester.runAsync(pumpEventQueue);
          await tester.pump();
          expect(session.mediaError?.code, MediaFailure.resolutionFailed);
          expect(session.isDetached, isTrue);
          expect(socket.sent.where((entry) => entry.$2['state'] == 'DETACHED'),
              hasLength(1));
        }
        if (command == 'dispose' || command == 'revoke') {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(pumpEventQueue);
          await tester.pump(const Duration(milliseconds: 500));
          expect(platform.stops, 1);
          expect(local.currentStreamAuthorized, isFalse);
          return;
        }
        Future<void> remote(String action, int seq) async {
          socket.receive(
              'PLAY_STATE',
              {
                'action': action,
                'position_ms': 73000,
                'speed': 1.0,
                'is_playing': action != 'PAUSE'
              },
              seq: seq);
          await tester.runAsync(pumpEventQueue);
        }

        if (command != 'none') {
          await remote(command, 3);
          await tester.pump();
        }
        platform.publishDuration();
        await tester.runAsync(pumpEventQueue);
        await tester.pump(const Duration(milliseconds: 500));
        final position = local.currentPositionMs;
        final playing = local.isPlaying;
        expect(session.isDetached, isFalse);
        await remote('PLAY', 4);
        await tester.pump(const Duration(milliseconds: 500));
        expect(platform.stops, 0);
        expect(local.currentStreamAuthorized, isTrue);
        expect(local.isPlaying, isTrue);
        expect(session.isDetached, isFalse);
        expect(position, command == 'none' ? 60000 : 73000);
        expect(playing, command != 'PAUSE');
        expect(local.currentPositionMs, 73000);
        expect(platform.opened, hasLength(2));
        expect(session.mediaError, isNull);
        expect(socket.sent.where((e) => e.$2['state'] == 'DETACHED'), isEmpty);
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final reuse in [false, true]) {
      test('ordinary V2 after CLIENT_READY, legacy=$legacy reuse=$reuse',
          () async {
        createPlayer();
        await startRoom();
        final next = reuse
            ? first
            : SharedMediaDescriptor.fromJson(
                {...first.toJson(), 'ep_id': 'ep2'});
        await platform.seek(const Duration(minutes: 59));
        if (!reuse) await local.prefetchNextEpisode(next, repository: service);
        expect(local.hasPrefetchedNextEpisode, !reuse);
        final before = socket.sent.length;
        socket.receive('LOAD_MEDIA', next.toJson(), seq: 3);
        await until('second CLIENT_READY', () => socket.sent.length > before);
        expect(socket.sent.last.$1, 'CLIENT_READY');
        expect(platform.opened, hasLength(reuse ? 1 : 2));
        expect(local.hasPrefetchedNextEpisode, isFalse);
        expect(local.currentMedia?.epId, next.epId);
        expect(local.currentStreamAuthorized, isTrue);
        final source = hub.legacyVideoSource(id);
        hub.showNsfw = true;
        expect(hub.legacyVideoSource(id), source);
        socket.receive('PLAY_AT', start, seq: 4);
        await pumpEventQueue();
        expect([local.isPlaying, session.isDetached], [true, false]);
        hub.showNsfw = false;
        expect(local.currentStreamAuthorized, isTrue);
        expect(platform.stops, 0);
        if (legacy) {
          await replaceSource();
          expect(local.currentStreamAuthorized, isFalse);
          expect(platform.stops, 1);
          expect(await local.play(), isFalse);
        }
      });
    }
  }

  group('video playback authorization', () {
    late _OpeningPlayer platform;
    late LocalPlayerController local;
    late SyncSessionController session;
    late TestSocket socket;
    final next =
        SharedMediaDescriptor.fromJson({...media.toJson(), 'ep_id': 'ep2'});

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      platform = _OpeningPlayer();
      local = LocalPlayerController(
          player: Player(platformPlayer: platform),
          resolveStream: service.resolve);
      socket = TestSocket();
      session = SyncSessionController(
          localPlayer: local,
          pluginRepository: service,
          createClient: (_) => socket);
    });
    tearDown(() async {
      session.dispose();
      local.dispose();
      await local.player.dispose();
    });

    Future<void> mountWatch(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          theme: buildCadenceDarkTheme(SessionMode.solo),
          home: WatchPage(
              localPlayer: local,
              syncSession: session,
              deviceId: 'local',
              videoSurfaceBuilder: (_) => const SizedBox.expand())));
      await tester.pumpAndSettle();
    }

    for (final room in [false, true]) {
      testWidgets('revoked during first platform open, room=$room',
          (tester) async {
        await tester.runAsync(() async {
          await service.subscribe(repo);
          await install();
          platform.whileOpening =
              () => service.setPluginEnabled(id, false, repoUrl: repo);
          if (room) session.attachSpace(credentials(SessionMode.partyRoom));
        });
        expect(tester.takeException(), isNull);
        await mountWatch(tester);
        await tester.runAsync(() async {
          if (room) {
            expect(await socket.exchange('LOAD_MEDIA', media.toJson()),
                'PEER_STATUS');
            expect(socket.sent.single.$2['state'], 'DETACHED');
            expect(session.mediaError, isNotNull);
          } else {
            await expectLater(session.loadMedia(media), throwsStateError);
          }
          await expectLater(
              service.resolve(media), throwsA(isA<PluginDisabledError>()));
        });
        expect(tester.takeException(), isNull);
        expect(local.currentMedia, isNull);
        expect(local.isPlaying, isFalse);
        final stops = platform.stops;
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        final space = local.isPlaying;
        await local.player.pause();
        final controller = await local.play();
        await local.player.pause();
        await local.player.play();
        expect(
            [local.currentStreamAuthorized, space, controller, local.isPlaying],
            [false, false, false, false]);
        expect(stops, 1);
        expect(platform.opened, hasLength(1));
        expect(platform.state.playing, isFalse);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpWidget(const SizedBox());
      });
    }

    test('platform failure before commit unloads the accepted stream',
        () async {
      await service.subscribe(repo);
      await install();
      platform.whileOpening = () async => throw StateError('open failed');
      await expectLater(session.loadMedia(media), throwsStateError);
      expect(platform.stops, 1);
      expect(await local.play(), isFalse);
      await local.player.play();
      expect(platform.state.playing, isFalse);
    });

    test('late failed open leaves the newer platform stream alone', () async {
      await service.subscribe(repo);
      await install();
      final accepted = Completer<void>();
      final release = Completer<void>();
      platform.whileOpening = () {
        accepted.complete();
        return release.future;
      };
      final first = session.loadMedia(media);
      await accepted.future;
      platform.whileOpening = null;
      await session.loadMedia(next);
      release.completeError(StateError('late failure'));
      await expectLater(first, throwsStateError);
      expect(local.currentMedia?.epId, next.epId);
      expect(local.isPlaying, isTrue);
      expect(platform.stops, 0);
    });

    for (final change in [
      'disable',
      'uninstall',
      'unsubscribe',
      'hide NSFW',
      'reinstall',
      'control'
    ]) {
      testWidgets('consumed ep2 button, space and double tap after $change',
          (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.runAsync(() async {
          release(nsfw: change == 'hide NSFW');
          service.showNsfw = true;
          await service.subscribe(repo);
          await install();
          await session.loadMedia(media);
          await platform.seek(const Duration(minutes: 59));
          await local.prefetchNextEpisode(next);
          expect(local.hasPrefetchedNextEpisode, isTrue);
          await session.loadMedia(next);
          await local.player.pause();
        });
        expect(tester.takeException(), isNull);
        expect(local.currentMedia?.epId, 'ep2');
        await mountWatch(tester);
        await tester.runAsync(() async {
          switch (change) {
            case 'disable':
              await service.setPluginEnabled(id, false, repoUrl: repo);
            case 'uninstall':
              await uninstall();
            case 'unsubscribe':
              await service.unsubscribe(repo);
            case 'hide NSFW':
              service.showNsfw = false;
            case 'reinstall':
              await uninstall();
              await install();
          }
        });
        expect(tester.takeException(), isNull);
        final allowed = change == 'control';
        final stops = platform.stops;
        expect(local.currentStreamAuthorized, allowed);
        expect(local.isPlaying, isFalse);
        await tester.tap(find.byKey(const ValueKey('watch_play_pause_btn')));
        await tester.pump();
        final buttonPlayed = local.isPlaying;
        await local.player.pause();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump(const Duration(milliseconds: 350));
        final spacePlayed = local.isPlaying;
        await local.player.pause();
        await tester.pump();
        const center = Offset(640, 400);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 350));
        expect([buttonPlayed, spacePlayed, local.isPlaying],
            [allowed, allowed, allowed]);
        await local.player.pause();
        expect(await local.play(), allowed);
        await local.player.pause();
        await local.player.play();
        expect(platform.state.playing, allowed);
        expect(local.isPlaying, allowed);
        expect(stops, allowed ? 0 : 1);
        await tester.pump(const Duration(milliseconds: 350));
        expect(platform.opened, hasLength(2));
        if (!allowed) expect(find.textContaining('视频源不可用'), findsOneWidget);
        if (change == 'reinstall') {
          await tester.runAsync(() => session.loadMedia(next));
          expect(tester.takeException(), isNull);
          expect(platform.opened, hasLength(3));
          expect(local.currentStreamAuthorized, isTrue);
          expect(local.isPlaying, isTrue);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    test(
        'hiding an adult source invalidates its cached ep2 even after re-enabling visibility',
        () async {
      release(nsfw: true);
      service.showNsfw = true;
      await service.subscribe(repo);
      await install();
      await session.loadMedia(media);
      await platform.seek(const Duration(minutes: 59));
      await local.prefetchNextEpisode(next);
      expect(local.hasPrefetchedNextEpisode, isTrue);
      service.showNsfw = false;
      expect(local.hasPrefetchedNextEpisode, isFalse);
      service.showNsfw = true;
      expect(local.hasPrefetchedNextEpisode, isFalse);
      expect(local.currentStreamAuthorized, isFalse);
    });

    for (final adult in [false, true]) {
      test('visibility change after CLIENT_READY, adult=$adult', () async {
        release(nsfw: adult);
        service.showNsfw = adult;
        await service.subscribe(repo);
        await install();
        session.attachSpace(credentials(SessionMode.partyRoom));
        expect(await socket.exchange('LOAD_MEDIA', media.toJson()),
            'CLIENT_READY');
        service.showNsfw = !adult;
        socket.receive('PLAY_AT', {'position_ms': 0, 'target_server_ts': 10000},
            seq: 2);
        await pumpEventQueue();
        expect([local.isPlaying, session.isDetached], [!adult, adult]);
        service.showNsfw = adult;
        expect(local.currentStreamAuthorized, !adult);
      });
    }
  });

  for (final legacy in [false, true]) {
    test(
        'R2 P0-A installing B cannot re-enable the same ID in A (legacy=$legacy)',
        () async {
      SharedPreferences.setMockInitialValues({});
      const other = 'https://other.test/index.v2.json';
      final hub = createPluginHub(service);
      addTearDown(hub.dispose);
      final a =
          await hub.installPlugin((await hub.subscribeRepository(repo)).single);
      if (legacy) {
        await service.setPluginEnabled(id, false);
        await hub.loadSavedRepositories();
      } else {
        await hub.setPluginEnabled(a, false);
      }
      await expectLater(
          service.resolve(media), throwsA(isA<PluginDisabledError>()));
      final b = await hub
          .installPlugin((await hub.subscribeRepository(other)).single);
      final reopened = createPluginHub(service);
      addTearDown(reopened.dispose);
      await reopened.loadSavedRepositories();
      for (final view in [hub, reopened]) {
        final hits = (await view.searchEnabled('fixture')).hits;
        expect(
            hits.where((h) => h.plugin.id == id).map((h) => h.plugin.repoUrl),
            [other]);
        expect(view.isPluginEnabled(a), isFalse);
        expect(view.isPluginEnabled(b), isTrue);
      }
      expect(await service.isPluginEnabled(id), isFalse);
      expect(await service.isPluginEnabled(id, repoUrl: repo), isFalse);
      expect(await service.isPluginEnabled(id, repoUrl: other), isTrue);
      await expectLater(
          service.resolve(media), throwsA(isA<PluginDisabledError>()));
      await reopened.setPluginEnabled(b, false);
      await reopened.setPluginEnabled(a, true);
      expect(
          (await service.searchAcrossEnabledPlugins('fixture'))
              .items
              .single
              .plugin
              .repoUrl,
          repo);
      await reopened.uninstallPlugin(b);
      await reopened.installPlugin(b);
      expect((await service.searchAcrossEnabledPlugins('fixture')).items,
          hasLength(2));
    });
  }

  for (final reopen in [false, true]) {
    test(
        'R2 P0-B closing NSFW during cache lookup prevents script dispatch (reopen=$reopen)',
        () async {
      SharedPreferences.setMockInitialValues({});
      release(nsfw: true, extra: '''
        globalThis.search = async keyword => {
          await cadence.storage.set('observed',keyword);
          await cadence.http.get('https://probe.test/search/'+encodeURIComponent(keyword));
          return {items:[],hasNextPage:false};
        };
      ''');
      final hub = createPluginHub(service)..showNsfw = true;
      addTearDown(hub.dispose);
      final plugin =
          await hub.installPlugin((await hub.subscribeRepository(repo)).single);
      storage.failures.add('pauseCache');
      final response = hub.searchEnabled('synthetic', onlyPlugin: plugin);
      await storage.blocked.future.timeout(const Duration(seconds: 3));
      if (reopen) {
        final otherView = createPluginHub(service);
        addTearDown(otherView.dispose);
        otherView.showNsfw = false;
        otherView.showNsfw = true;
      } else {
        hub.showNsfw = false;
      }
      storage.resume.complete();
      expect((await response).hits, isEmpty);
      expect(requests, ['/index.v2.json', '/demo.js']);
      expect(storage.values.values, isNot(contains('synthetic')));
    });
  }

  test('R2 P1-B subscription rejects raw controls before transport', () async {
    SharedPreferences.setMockInitialValues({});
    final hub = createPluginHub(service);
    addTearDown(hub.dispose);
    final rejected = <int>[];
    for (final code in [0, 9, 10, 13, 127]) {
      try {
        await hub.subscribeRepository(
            'https://repo.test/a${String.fromCharCode(code)}b/index.v2.json');
      } on PluginHubException {
        rejected.add(code);
      }
    }
    expect(requests, isEmpty);
    expect(rejected, [0, 9, 10, 13, 127]);
    await hub.subscribeRepository('https://repo.test/漫画/index.v2.json');
    expect(requests.single, '/%E6%BC%AB%E7%94%BB/index.v2.json');
  });

  test(
      'review P1-2 a failed permission write keeps the source uninstalled and disabled',
      () async {
    await service.subscribe(repo);
    await install();
    await service.setPluginEnabled(id, false);
    await uninstall();
    storage.failures.add('enable');
    await expectLater(install(), throwsStateError);
    expect(await service.isPluginInstalled(repo, id), isFalse);
    expect(await service.isPluginEnabled(id), isFalse);
    await expectLater(
        service.resolve(media), throwsA(isA<PluginDisabledError>()));
    storage.failures.clear();
    await install();
    expect(await service.isPluginInstalled(repo, id), isTrue);
    expect(await service.isPluginEnabled(id), isTrue);
  });

  for (final update in [false, true]) {
    test(
        'review P1-1 refuses NSFW mismatch before registration (update=$update)',
        () async {
      if (update) {
        await service.subscribe(repo);
        await install();
      }
      release(version: '2', nsfw: true);
      entry['nsfw'] = false;
      if (!update) await service.subscribe(repo);
      final before = Map.of(storage.values);
      await expectLater(update ? service.updateExtension(repo, id) : install(),
          throwsFormatException);
      expect(storage.values, before);
    });
  }

  for (final comic in [false, true]) {
    test(
        'review P0-2 restart excludes NSFW from QuickJS aggregation (comic=$comic)',
        () async {
      SharedPreferences.setMockInitialValues({});
      release(comic: comic, nsfw: true, extra: '''
        const original = globalThis.search;
        globalThis.search = async key => {
          await cadence.storage.set('sent',key);
          return original(key);
        };
      ''');
      final initial = createPluginHub(service)..showNsfw = true;
      await initial
          .installPlugin((await initial.subscribeRepository(repo)).single);
      initial.dispose();
      final reopened = PluginRepositoryService(dio: dio, storage: storage);
      addTearDown(reopened.dispose);
      final hub = createPluginHub(reopened);
      addTearDown(hub.dispose);
      await hub.loadSavedRepositories();
      final plugin = hub.catalogPlugins.single;
      expect(hub.isPluginInstalled(plugin), isTrue);
      expect(hub.enabledPlugins.where((p) => p.id == id), isEmpty);
      expect((await hub.searchEnabled('private', onlyPlugin: plugin)).hits,
          isEmpty);
      expect(
          (await hub.searchEnabled('private'))
              .hits
              .where((h) => h.plugin.id == id),
          isEmpty);
      expect((await reopened.searchComicsAcrossEnabledPlugins('private')).items,
          isEmpty);
      expect((await reopened.searchAcrossEnabledPlugins('private')).items,
          isEmpty);
      expect(storage.values.values, isNot(contains('private')));
      hub.showNsfw = true;
      final allowed = comic
          ? await reopened.searchComicsAcrossEnabledPlugins('allowed')
          : await reopened.searchAcrossEnabledPlugins('allowed');
      expect(allowed.items.single.item.title, 'allowed');
      expect(storage.values.values, contains('allowed'));
      hub.showNsfw = false;
      expect(hub.enabledPlugins.where((p) => p.id == id), isEmpty);
      expect((await reopened.searchComicsAcrossEnabledPlugins('after')).items,
          isEmpty);
      expect(
          (await reopened.searchAcrossEnabledPlugins('after')).items, isEmpty);
      expect(storage.values.values, isNot(contains('after')));
    });
  }

  test('250 catalog entries fetch zero scripts until one explicit installation',
      () async {
    index['plugins'] = [
      entry,
      for (var i = 1; i < 250; i++)
        {...entry, 'id': 'kei.en.$i', 'lang': 'en', 'nsfw': i == 1}
    ];
    expect(await service.subscribe(repo), hasLength(250));
    expect(await service.listCatalogPlugins(), hasLength(250));
    expect(await service.listAvailableExtensions(), hasLength(249));
    expect(
        (await service.listAvailableExtensions(
                repoUrl: repo, lang: 'zh', query: 'DEMO', mediaType: 'video'))
            .single
            .iconUrl,
        'https://repo.test/icon.png');
    expect(await service.listInstalledPlugins(), isEmpty);
    expect(await service.isExtensionInstalled(repo, id), isFalse);
    expect((await service.searchAcrossEnabledPlugins('key')).items, isEmpty);
    expect(await service.checkForUpdates(), isEmpty);
    await expectLater(
        service.ensureInstalled(repoUrl: repo, pluginId: id), throwsStateError);
    await expectLater(
        service.checkPlaybackAuthorization(media), throwsStateError);
    expect(requests, ['/index.v2.json']);
    final installed = await service.installExtension(repo, id);
    expect(installed.supportsPopular && installed.supportsLatest, isTrue);
    expect((await service.listPlugins()).single.id, id);
    expect(
        (await service.searchAcrossEnabledPlugins('key'))
            .items
            .single
            .item
            .title,
        'key');
    expect(
        (await service.browsePopular(repoUrl: repo, pluginId: id, page: 2))
            .items
            .single
            .title,
        '2');
    expect(
        (await service.browseLatest(repoUrl: repo, pluginId: id))
            .items
            .single
            .title,
        'latest');
    expect((await service.resolve(media)).url, 'https://cdn.test/show/ep');
    expect(requests, ['/index.v2.json', '/demo.js']);
    await service.setPluginEnabled(id, false);
    expect((await service.searchAcrossEnabledPlugins('key')).items, isEmpty);
    await expectLater(
        service.resolve(media), throwsA(isA<PluginDisabledError>()));
    expect(await service.checkForUpdates(), isEmpty);
    expect(requests, hasLength(2));
  });

  test('invalid index and conflicting aliases preserve the previous catalog',
      () async {
    await service.subscribe(repo);
    for (final bad in [
      {'id': 'a'},
      {'id': 'abc.html'},
      {'id': 'www.site'},
      {'name': 'Cookie: private'},
      {'schemaVersion': 1},
      {'type': 'comic'},
      {'lang': ''},
      {'nsfw': 'yes'},
      {'contentWarning': 'nsfw'},
      {'version': 'v1'},
      {
        'capabilities': ['search', 'detail']
      },
      {'baseUrl': 'file:///bad'},
      {'iconUrl': 'http://cdn.test/path'},
      {
        'origin': {'provider': 'keiyoushi'}
      },
      {'sha256': 'A' * 64},
      {'sha256': null},
      {'scriptUrl': 'https://other.test/file.js'},
      {'scriptUrl': 'https://u@repo.test/file.js'},
      {'scriptUrl': 'a.js#foo'},
    ]) {
      index['plugins'] = [
        {...entry, ...bad}
      ];
      await expectLater(service.subscribe(repo), throwsFormatException,
          reason: bad.keys.first);
    }
    index['plugins'] = [entry, entry];
    await expectLater(service.subscribe(repo), throwsFormatException);
    index['schemaVersion'] = 3;
    await expectLater(service.subscribe(repo), throwsFormatException);
    expect((await service.listCatalogPlugins()).single.id, id);
    expect(scripts(), isEmpty);
  });

  test(
      'reserved types cannot run and hash mismatch precedes decoding and evaluation',
      () async {
    entry['mediaType'] = 'audio';
    await service.subscribe(repo);
    await expectLater(install(), throwsFormatException);
    expect(requests, hasLength(1));
    release();
    await service.unsubscribe(repo);
    await service.subscribe(repo);
    bytes = [0xff];
    await expectLater(
        install(),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'digest', contains('SHA-256'))));
    for (final extra in [
      "manifest.id='kei.zh.other';",
      "delete globalThis.getPopular;",
      "manifest.version='2';"
    ]) {
      release(extra: extra);
      await service.subscribe(repo);
      await expectLater(install(), throwsFormatException);
    }
    expect(scripts(), isEmpty);
    expect(await service.listInstalledPlugins(), isEmpty);
  });

  test(
      'a subscribed missing room source aligns once, uninstall persists despite a failed cache deletion',
      () async {
    await expectLater(
        service.resolve(media), throwsA(isA<RepositoryNotSubscribedError>()));
    await service.subscribe(repo);
    expect((await service.resolve(media)).headers, {'Referer': 'v1.0'});
    final previous = scripts().single;
    storage.failures.add('remove');
    await expectLater(uninstall(), throwsStateError);
    expect(scripts(), contains(previous));
    service.dispose();
    service = PluginRepositoryService(dio: dio, storage: storage);
    await service.subscribe(repo);
    await expectLater(service.resolve(media), throwsStateError);
    await expectLater(
        service.checkPlaybackAuthorization(media), throwsStateError);
    expect(await service.isPluginInstalled(repo, id), isFalse);
    expect(requests, ['/index.v2.json', '/demo.js', '/index.v2.json']);
    await install();
    expect(scripts(), hasLength(2));
    expect(requests.last, '/demo.js');
    storage.values[scripts().last] = 'tampered';
    await expectLater(service.resolve(media), throwsFormatException);
  });

  test('comic authorization and held runtime expire on uninstall', () async {
    release(comic: true);
    await service.subscribe(repo);
    Future<void> authorize() async {
      await service.checkComicAuthorization(repoUrl: repo, pluginId: id);
    }

    Future<List<ComicPage>> pages() => service.resolveComicChapterPages(
        repoUrl: repo, pluginId: id, comicId: 'book', chapterId: 'ch');
    await expectLater(authorize(), throwsStateError);
    expect((await pages()).single.url, 'https://cdn.test/book/ch');
    await authorize();
    final generation = service.registrationGeneration(repo, id);
    final held = await service.ensureInstalled(repoUrl: repo, pluginId: id);
    addTearDown(held.dispose);
    await service.uninstallExtension(repo, id);
    expect(service.registrationGeneration(repo, id), greaterThan(generation));
    await expectLater(authorize(), throwsStateError);
    await expectLater(pages(), throwsStateError);
    await install();
    await expectLater(held.search('stale'), throwsStateError);
    expect(
        (await service.searchComicsAcrossEnabledPlugins('ok'))
            .items
            .single
            .item
            .title,
        'ok');
  });

  test(
      'refresh pins installed code, checks are read-only, updates publish only verified code',
      () async {
    await service.subscribe(repo);
    await install();
    release(version: '1.10');
    await service.subscribe(repo);
    expect((await service.listCatalogPlugins()).single.version, '1.10');
    expect((await service.listInstalledPlugins()).single.version, '1.0');
    final before = Map.of(storage.values);
    expect((await service.checkForUpdates()).single.latest.version, '1.10');
    expect(storage.values, before);
    expect(requests.where((r) => r.endsWith('.js')), hasLength(1));
    final good = bytes;
    bytes = [...good, 0];
    await expectLater(service.updateExtension(repo, id), throwsFormatException);
    expect(storage.values, before);
    bytes = good;
    storage.failures.add('commit');
    await expectLater(service.updateExtension(repo, id), throwsStateError);
    expect((await service.resolve(media)).headers['Referer'], 'v1.0');
    storage.failures.clear();
    await service.updatePlugin(id, repoUrl: repo);
    expect((await service.resolve(media)).headers['Referer'], 'v1.10');
  });

  test(
      'v2 local imports preserve capabilities and host identity across restart',
      () async {
    Future<PluginManifest> importScript(String name) =>
        service.importLocalPlugin(
            id: id, name: name, version: '1.0', sourceCode: utf8.decode(bytes));
    final plugin = await importScript('测试');
    expect(plugin.schemaVersion, 2);
    expect(plugin.isLocalCustom, isTrue);
    expect(plugin.supportsLatest, isTrue);
    await expectLater(importScript('spoof'), throwsFormatException);
    service.dispose();
    service = PluginRepositoryService(dio: dio, storage: storage);
    final latest = await service.getLatest(PluginManifest.localRepoUrl, id);
    expect(latest.items.single.title, 'latest');
    expect(requests, isEmpty);
  });

  test('in-flight install cannot cross an uninstall or a disable/enable cycle',
      () async {
    await service.subscribe(repo);
    for (final revoke in ['uninstall', 'disable']) {
      dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (options, handler) async {
        dio.interceptors.removeAt(0);
        if (revoke == 'uninstall') {
          await uninstall();
        } else {
          await service.setPluginEnabled(id, false);
          await service.setPluginEnabled(id, true);
        }
        handler.next(options);
      }));
      await expectLater(install(), throwsStateError);
      expect(scripts(), isEmpty);
      expect(await service.isPluginInstalled(repo, id), isFalse);
    }
  });

  test('unsafe video coordinates never trigger a room download', () async {
    await service.subscribe(repo);
    for (final bad in [
      'file:secret',
      'art.jpg',
      'path/episode',
      'token=secret'
    ]) {
      final descriptor = SharedMediaDescriptor(
          pluginId: id,
          repoUrl: repo,
          mediaId: bad,
          epId: 'ep',
          lineIndex: 0,
          title: 'bad');
      await expectLater(service.resolve(descriptor), throwsFormatException);
    }
    expect(requests, ['/index.v2.json']);
  });

  for (final operation in ['install', 'update', 'check']) {
    test(
        'late $operation cannot cross unsubscribe and same-version registration',
        () async {
      await service.subscribe(repo);
      if (operation != 'install') {
        await install();
        release(version: '2');
      }
      final pending = Completer<void>();
      final resume = Completer<void>();
      dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (options, handler) async {
        if (operation != 'update' || options.uri.path.endsWith('.js')) {
          dio.interceptors.removeAt(0);
          pending.complete();
          await resume.future;
        }
        handler.next(options);
      }));
      final future = switch (operation) {
        'check' => expectLater(service.checkForUpdates(), completion(isEmpty)),
        'update' => expectLater(
            service.updatePlugin(id, repoUrl: repo), throwsStateError),
        _ => expectLater(install(), throwsStateError),
      };
      await pending.future;
      await service.unsubscribe(repo);
      await service.subscribe(repo);
      resume.complete();
      await future;
      expect(await service.isPluginInstalled(repo, id), isFalse);
      expect(scripts(), isEmpty);
    });
  }
}
