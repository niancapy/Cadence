import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/comic_protocol.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/test_player.dart';
import 'test_socket.dart';

const media = <String, dynamic>{
  'media_type': 'comic',
  'repo_url': 'local://custom',
  'plugin_id': 'mock_comic_demo',
  'media_id': 'river',
  'chapter_id': 'river:2',
  'page_index': 1,
  'viewport_ratio': .42,
};

Map<String, dynamic> state(
        {int seq = 7,
        String chapter = 'river:2',
        int page = 1,
        String leader = 'other',
        String mode = 'VIEWPORT_FOLLOW',
        double ratio = .42}) =>
    {
      'media_seq': seq,
      'mode': mode,
      'leader_id': leader,
      'anchor': {
        'chapter_id': chapter,
        'page_index': page,
        'viewport_ratio': ratio
      },
      'members': [
        {
          'device_id': 'me',
          'chapter_id': chapter,
          'page_index': 0,
          'viewport_ratio': .5
        },
        {
          'device_id': 'other',
          'chapter_id': chapter,
          'page_index': 2,
          'viewport_ratio': .35
        },
      ],
    };

Map<String, dynamic> snapshot(
        {String leader = 'other',
        String mode = 'VIEWPORT_FOLLOW',
        bool party = false}) =>
    {
      'space_kind': party ? 'PARTY_ROOM' : 'DUO_PRIVATE',
      'comic': true,
      'host_device_id': 'host',
      'control_mode': 'CO_CONTROL',
      'media': media,
      'comic_state': state(leader: leader, mode: mode),
      'members': [
        for (final id in ['me', 'other', 'host'])
          {'device_id': id, 'state': 'ONLINE', 'is_online': true}
      ],
    };

class PendingAuthorization extends Fake implements PluginRepositoryService {
  final result = Completer<PluginManifest>();

  @override
  Future<PluginManifest> checkComicAuthorization(
          {required String repoUrl, required String pluginId}) =>
      result.future;
}

class RecordingSocket extends TestSocket {
  final progressSeq = <int>[];
  @override
  void send(String type, Map<String, dynamic> payload, {int seq = 0}) {
    if (type == 'COMIC_PROGRESS') progressSeq.add(seq);
    super.send(type, payload, seq: seq);
  }
}

const duo = SpaceCredentials(
    serverBaseUrl: 'https://relay.test/cadence/',
    spaceId: 'room',
    spaceName: 'Duo',
    mode: SessionMode.duoPrivate,
    deviceId: 'me',
    nickname: 'reader',
    token: 'fixture');

void main() {
  late RecordingSocket socket;
  late LocalComicController reader;
  late SyncSessionController session;
  late ComicSyncController comic;
  const credentials = SpaceCredentialsStore();
  late ComicChapterPagesLoader loader;
  List<ComicPageSource> pages() => List.generate(
      4,
      (i) => ComicPageSource(
          index: i,
          url: 'https://private.test/signed',
          httpHeaders: {'Secret': 'private-header'}));

  Future<void> start(WidgetTester tester,
      {String leader = 'other',
      String mode = 'VIEWPORT_FOLLOW',
      bool party = false,
      PluginRepositoryService? repository,
      bool attach = true}) async {
    SharedPreferences.setMockInitialValues({});
    socket = RecordingSocket();
    final player = Player(platformPlayer: TestPlayer());
    final video = LocalPlayerController(
        player: player, resolveStream: (_) async => source);
    loader = (_) async => pages();
    reader = LocalComicController(
        store: LocalComicStore(),
        loadPages: (m) => loader(m),
        loadImage: (_) => Future.error(const FormatException()));
    session = SyncSessionController(
        localPlayer: video,
        pluginRepository: repository,
        localComic: reader,
        credentialsStore: credentials,
        createClient: (_) => socket);
    comic = session.comic;
    addTearDown(() async {
      session.dispose();
      reader.dispose();
      video.dispose();
      await player.dispose();
    });
    if (!attach) return;
    session.attachSpace(duo);
    socket.receive(
        'ROOM_SNAPSHOT', snapshot(leader: leader, mode: mode, party: party),
        seq: 10);
    await tester.pump();
    expect(reader.current!.position.viewportRatio, .42);
  }

  Future<void> tick(WidgetTester tester, int ms) =>
      tester.pump(Duration(milliseconds: ms));
  void move(int page, [double ratio = 0]) =>
      reader.onUserViewport(ComicPosition('river:2', page, ratio));

  for (final frame in ['ROOM_SNAPSHOT', 'COMIC_SYNC_STATE']) {
    testWidgets('$frame preserves separate lifetimes for identical pins',
        (tester) async {
      await start(tester);
      const pin = {
        'media_seq': 7,
        'chapter_id': 'river:2',
        'page_index': 1,
        'norm_x': .5,
        'norm_y': .5,
        'text': 'hi',
        'sender_id': 'other',
        'sender_name': 'reader.png'
      };
      socket.receive('COMIC_PIN_BUBBLE', pin, seq: 11);
      await tick(tester, 8000);
      if (frame == 'ROOM_SNAPSHOT') {
        socket.receive('COMIC_PIN_BUBBLE', pin, seq: 12);
        await tester.pump();
        expect(comic.pins, hasLength(2));
      }
      final update = {
        ...state(),
        'pins': [
          {...pin, 'remaining_ms': 2000},
          {...pin, 'remaining_ms': 10000}
        ]
      };
      socket.receive(
          frame,
          frame == 'ROOM_SNAPSHOT'
              ? {...snapshot(), 'comic_state': update}
              : update,
          seq: 13);
      await tester.pump();
      expect(comic.pins, hasLength(2));
      if (frame == 'ROOM_SNAPSHOT') {
        expect(comic.pins.map((p) => p.remainingMs), [2000, 10000]);
      }
      final newer = comic.pins.last;
      await tick(tester, 1000);
      socket.receive('COMIC_SYNC_STATE', update, seq: 14);
      await tester.pump();
      expect(comic.pins, hasLength(2));
      await tick(tester, 1100);
      expect(comic.pins.single, same(newer));
      await tick(tester, 7899);
      expect(comic.pins.single, same(newer));
      await tick(tester, 1);
      expect(comic.pins, isEmpty);
    });
  }

  for (final frame in ['COMIC_SYNC_STATE', 'ROOM_SNAPSHOT']) {
    testWidgets('$frame isolates stale pins from the new anchor and valid pins',
        (tester) async {
      await start(tester);
      final pin = {
        'media_seq': 7,
        'chapter_id': 'river:2',
        'page_index': 2,
        'norm_x': 0,
        'norm_y': 1,
        'text': 'hello',
        'sender_id': 'other',
        'sender_name': 'reader.png',
        'remaining_ms': 500
      };
      final update = {
        ...state(page: 2),
        'pins': [
          {...pin, 'chapter_id': 'river:1'},
          {...pin, 'remaining_ms': 0},
          {...pin, 'media_seq': 6},
          {...pin, 'text': null},
          {...pin, 'page_index': 4},
          pin,
        ]
      };
      socket.receive(
          frame,
          frame == 'ROOM_SNAPSHOT'
              ? {...snapshot(), 'comic_state': update}
              : update,
          seq: 11);
      await tester.pump();
      expect(session.isDetached, isFalse);
      expect(socket.sent, isEmpty);
      expect(comic.anchor!.pageIndex, 2);
      expect(comic.members['other'], ComicPosition('river:2', 2, .35));
      expect(comic.pins.single.text, 'hello');
      await tick(tester, 250);
      socket.receive('COMIC_SYNC_STATE', update, seq: 12);
      await tester.pump();
      expect(comic.pins, hasLength(1));
      await tick(tester, 250);
      expect(comic.pins, isEmpty);
    });
  }

  testWidgets('invalid pin metadata is isolated in snapshots and deltas',
      (tester) async {
    await start(tester);
    final pin = {
      'media_seq': comic.mediaSeq,
      'chapter_id': comic.media!.position.chapterId,
      'page_index': 0,
      'norm_x': 0,
      'norm_y': 1,
      'text': 'hello',
      'sender_id': 'other',
      'sender_name': 'https://bad.test/photo.png'
    };
    socket.receive('COMIC_PIN_BUBBLE', pin, seq: 11);
    await tester.pump();
    expect(session.isDetached, isFalse);
    expect(comic.pins.single.senderName, '伙伴');
    final data = snapshot();
    data['comic_state']['pins'] = [
      {...pin, 'sender_name': 42},
      {...pin, 'media_seq': 4},
      {...pin, 'text': null}
    ];
    socket.receive('ROOM_SNAPSHOT', data, seq: 12);
    await tester.pump();
    expect(session.isDetached, isFalse);
    expect(comic.pins.single.senderName, '伙伴');
  });

  testWidgets(
      'takeover waits exactly 180 ms from last real same-page scroll, with original state seq',
      (tester) async {
    await start(tester);
    await tick(tester, 350);
    move(2, .2);
    await tick(tester, 170);
    socket.receive('COMIC_SYNC_STATE', state(page: 0), seq: 11);
    await tester.pump();
    expect(reader.current!.position.pageIndex, 2);
    move(2, .65);
    await tick(tester, 179);
    expect(socket.sent, isEmpty);
    await tick(tester, 1);
    expect(socket.sent, hasLength(1));
    expect(socket.sent.single.$1, 'COMIC_PROGRESS');
    expect(socket.sent.single.$2, {
      'media_seq': 7,
      'chapter_id': 'river:2',
      'page_index': 2,
      'viewport_ratio': .65
    });
    expect(socket.progressSeq, [10]);
    expect(comic.leaderId, 'other');
    socket.receive('COMIC_SYNC_STATE', state(page: 2, ratio: .65, leader: 'me'),
        seq: 12);
    await tester.pump();
    expect(comic.isLeader, isTrue);
    expect(comic.inRemoteGuard, isFalse);
    await tick(tester, 600);
    expect(socket.sent.length, 1);
    session.detachToSoloMode();
    await tick(tester, 3000);
  });

  testWidgets(
      'overlap and stale completion keep the guard through 349 ms, last pending gesture fires once',
      (tester) async {
    await start(tester);
    final requests = <ComicViewportRequest>[];
    reader.onViewportRequested = requests.add;
    socket.receive('COMIC_SYNC_STATE', state(page: 2), seq: 11);
    await tester.pump();
    comic.jumpToMember('me');
    expect(requests.length, 2);
    reader.onViewportApplied(
        requests.first.generation, requests.first.position);
    await tick(tester, 600);
    expect(comic.inRemoteGuard, isTrue);
    expect(socket.sent, isEmpty);
    reader.onViewportApplied(requests.last.generation, requests.last.position);
    await tick(tester, 30);
    move(1);
    await tick(tester, 50);
    move(1, .77);
    await tick(tester, 269);
    expect(socket.sent, isEmpty);
    expect(comic.pendingLocalGesture!.viewportRatio, .77);
    await tick(tester, 1);
    expect(socket.sent.single.$2['viewport_ratio'], .77);
    await tick(tester, 600);
    expect(socket.sent.length, 1);
    expect(comic.pendingLocalGesture, isNull);
  });

  testWidgets(
      'gesture near cooldown end still gets a full 180 ms settle, programmatic actions stay silent',
      (tester) async {
    await start(tester);
    await tick(tester, 340);
    move(2);
    await tick(tester, 179);
    expect(socket.sent, isEmpty);
    await tick(tester, 1);
    expect(socket.sent.length, 1);
    comic.jumpToMember('other');
    socket.receive('COMIC_SYNC_STATE', state(page: 0), seq: 11);
    await tester.pump();
    await tick(tester, 600);
    expect(socket.sent.length, 1);
  });

  testWidgets(
      'leader sends first and last values, relinquishing cancels the tail',
      (tester) async {
    await start(tester, leader: 'me');
    await tick(tester, 350);
    move(0);
    move(1);
    move(2);
    await tick(tester, 179);
    expect(socket.sent.length, 1);
    await tick(tester, 1);
    expect(socket.sent.map((p) => p.$2['page_index']), [0, 2]);
    move(3);
    socket.receive('COMIC_SYNC_STATE', state(page: 1), seq: 11);
    await tester.pump();
    await tick(tester, 500);
    expect(socket.sent.length, 2);
    expect(reader.current!.position.pageIndex, 1);
  });

  testWidgets(
      'FREE_READ retains personal progress, updates tracks, and saves only a valid duo leader anchor',
      (tester) async {
    await start(tester, mode: 'FREE_READ');
    await tick(tester, 350);
    move(2, .65);
    expect(socket.sent.single.$1, 'COMIC_PROGRESS');
    socket.receive('COMIC_SYNC_STATE', state(mode: 'FREE_READ', page: 0),
        seq: 11);
    await tester.pump();
    expect(comic.members['me']?.viewportRatio, .5);
    expect(comic.duoSnapshot?.position.pageIndex, 0);
    expect(reader.current!.position.viewportRatio, .65);
    for (final id in ['', 'missing']) {
      socket.receive(
          'COMIC_SYNC_STATE', state(mode: 'FREE_READ', page: 3, leader: id),
          seq: id.isEmpty ? 12 : 13);
      await tester.pump();
      expect(comic.duoSnapshot?.position.pageIndex, 0);
    }
    expect(
        (await credentials.loadLatestDuo())!.lastComic!.position.pageIndex, 0);
    await tick(tester, 350);
    expect(reader.store.history.single.media.position.viewportRatio, .65);
    comic.jumpToMember('me');
    expect(reader.current!.position.viewportRatio, .5);
    await tick(tester, 500);
    expect(socket.sent.length, 1);
    socket.receive('ROSTER_UPDATE', {'members': []}, seq: 13);
    await tester.pump();
    expect(comic.members, isEmpty);
  });

  testWidgets(
      'same-ID reload and snapshot invalidate queued progress, tracks and pin confirmations',
      (tester) async {
    await start(tester);
    move(2);
    comic.sendPin(pageIndex: 1, normX: 0, normY: 1, text: '  wow  ');
    expect(comic.pins, isEmpty);
    final pin = socket.sent.single.$2;
    expect(pin, {
      'media_seq': 7,
      'chapter_id': 'river:2',
      'page_index': 1,
      'norm_x': 0.0,
      'norm_y': 1.0,
      'text': 'wow'
    });
    final confirmed = {...pin, 'sender_id': 'other', 'sender_name': '甲'};
    socket.receive('COMIC_PIN_BUBBLE', confirmed, seq: 11);
    socket.receive('COMIC_PIN_BUBBLE', confirmed, seq: 11);
    await tester.pump();
    expect(comic.pins.single.normY, 1);
    expect(comic.visiblePins, isEmpty);
    socket.receive('LOAD_MEDIA', media, seq: 12);
    await tester.pump();
    expect(comic.mediaSeq, 12);
    expect(comic.members, isEmpty);
    expect(comic.pins, isEmpty);
    socket.receive('COMIC_SYNC_STATE', state(seq: 12), seq: 13);
    socket.receive('COMIC_PIN_BUBBLE', confirmed, seq: 14);
    socket.receive('COMIC_PIN_BUBBLE',
        {...confirmed, 'media_seq': 12, 'chapter_id': 'river:1'},
        seq: 15);
    await tester.pump();
    expect(comic.pins, isEmpty);
    move(2);
    socket.receive('ROOM_SNAPSHOT', snapshot(), seq: 10);
    await tester.pump();
    await tick(tester, 500);
    expect(socket.sent.length, 1);
    expect(comic.mediaSeq, 7);
    expect(comic.pendingLocalGesture, isNull);
  });

  testWidgets(
      'invite samples current page once on capability handshake, switching chapter is server-confirmed',
      (tester) async {
    await start(tester, attach: false);
    await reader.openChapter(ComicMedia.fromJson(media));
    final oldPages = reader.pages;
    final images = reader.images;
    session.attachSpace(duo, promoteCurrentComic: true);
    move(2, .66);
    expect(socket.sent, isEmpty);
    socket.receive('ROOM_SNAPSHOT', snapshot(), seq: 10);
    await tester.pump();
    expect(socket.sent.single.$1, 'LOAD_MEDIA');
    expect(socket.sent.single.$2,
        {...media, 'page_index': 2, 'viewport_ratio': .66});
    expect(reader.current!.position.viewportRatio, .66);
    socket.receive('LOAD_MEDIA', socket.sent.first.$2, seq: 11);
    socket.receive('COMIC_SYNC_STATE',
        state(seq: 11, page: 2, leader: 'me', ratio: .66, mode: 'FREE_READ'),
        seq: 12);
    await tester.pump();
    expect(reader.pages, same(oldPages));
    final next = {
      ...media,
      'chapter_id': 'river:1',
      'page_index': 0,
      'viewport_ratio': 0.0
    };
    comic.loadMedia(ComicMedia.fromJson(next));
    expect(socket.sent.last.$1, 'LOAD_MEDIA');
    expect(socket.sent.last.$2, next);
    expect(reader.current!.position.chapterId, 'river:2');
    socket.receive('LOAD_MEDIA', next, seq: 13);
    await tester.pump();
    expect(reader.current!.position.chapterId, 'river:1');
    expect(comic.members, isEmpty);
    expect(comic.anchor?.pageIndex, 0);
    session.detachToSoloMode();
    expect(reader.images, same(images));
    expect(socket.connected, isFalse);
    expect(socket.sent.toString(), isNot(contains('private')));
    await tick(tester, 3000);
  });

  testWidgets(
      'party presenter may change leader and chapter while ordinary members cannot',
      (tester) async {
    await start(tester, party: true);
    socket.receive('ROOM_SETTINGS_UPDATE', {
      'control_mode': 'HOST_ONLY',
      'owner_id': 'host',
      'presenter_id': 'other'
    });
    await tester.pump();
    final next = ComicMedia.fromJson({...media, 'chapter_id': 'river:1'});
    comic.requestFollowMode(ComicFollowMode.viewportFollow, leaderId: 'me');
    await comic.loadMedia(next);
    expect(socket.sent, isEmpty);
    socket.receive(
        'TRANSFER_PRESENTER', {'presenter_id': 'me', 'owner_id': 'host'});
    await tester.pump();
    comic.requestFollowMode(ComicFollowMode.viewportFollow, leaderId: 'me');
    expect(socket.sent.single.$1, 'COMIC_FOLLOW_MODE');
    expect(socket.sent.single.$2['leader_id'], 'me');
    await comic.loadMedia(next);
    expect(socket.sent.last.$1, 'LOAD_MEDIA');
    expect(socket.sent.last.$2['chapter_id'], 'river:1');
    await tick(tester, 3000);
  });

  testWidgets(
      'losing the presenter role during authorization cancels a pending chapter change',
      (tester) async {
    final repository = PendingAuthorization();
    await start(tester, party: true, repository: repository);
    socket.receive('ROOM_SETTINGS_UPDATE', {
      'control_mode': 'HOST_ONLY',
      'owner_id': 'host',
      'presenter_id': 'me'
    });
    await tester.pump();
    expect(session.canControlRoom, isTrue);
    final pending = comic
        .loadMedia(ComicMedia.fromJson({...media, 'chapter_id': 'river:1'}));
    socket.receive(
        'TRANSFER_PRESENTER', {'owner_id': 'host', 'presenter_id': 'other'});
    await tester.pump();
    expect(session.canControlRoom, isFalse);
    repository.result.complete(const PluginManifest(
        id: 'mock_comic_demo', name: '漫画', version: '1', type: 'comic'));
    await pending;
    expect(socket.sent, isEmpty);
    expect(reader.current!.position.chapterId, 'river:2');
  });

  testWidgets(
      'invalid room display data and reactions leave the comic anchor live',
      (tester) async {
    await start(tester);
    final events = <DuoReactionEvent>[];
    session.incomingDuoReactions.listen(events.add);
    socket.receive(
        'ROOM_SNAPSHOT',
        {
          ...snapshot(),
          'space_name': 42,
          'description': [],
          'members': [
            {
              'device_id': 'other',
              'is_online': true,
              'state': 'ONLINE',
              'nickname': {}
            },
          ]
        },
        seq: 11);
    socket.receive('DUO_REACTION', {'reaction': 'WHISPER', 'text': 7},
        seq: 900);
    socket.receive('DUO_REACTION', {
      'reaction': 'HUG',
      'sender_name': '乙',
      'sender_id': 'other',
      'color_hex': '#F472B6',
      'sent_ts': 10000
    });
    socket.receive('COMIC_SYNC_STATE', state(page: 2), seq: 12);
    await tester.pump();
    expect(events.single.kind, DuoReactionKind.hug);
    expect(session.isDetached, isFalse);
    expect(comic.anchor!.pageIndex, 2);
    expect(
        (await credentials.loadLatestDuo())!.lastComic!.position.pageIndex, 2);
    expect(socket.sent, isEmpty);
  });

  testWidgets(
      'plain duo reconnect ignores preview, solo downgrade keeps canvas, last program page stays unread',
      (tester) async {
    await start(tester, attach: false);
    await credentials.save(duo,
        lastComic: ComicMedia.fromJson({...media, 'page_index': 2}));
    expect(await session.reconnectLatestDuo(), isTrue);
    socket.receive('ROOM_SNAPSHOT', snapshot(), seq: 10);
    await tester.pump();
    expect(reader.current!.position.pageIndex, 1);
    final pages = reader.pages;
    final delayed = Completer<List<ComicPageSource>>();
    loader = (_) => delayed.future;
    socket.receive('COMIC_SYNC_STATE', state(page: 3), seq: 11);
    await tester.pump();
    socket.receive('LOAD_MEDIA', {...media, 'chapter_id': 'river:1'}, seq: 12);
    await tester.pump();
    session.detachToSoloMode();
    delayed.complete([]);
    await tick(tester, 3000);
    expect(session.isSolo, isTrue);
    expect(reader.pages, same(pages));
    expect(reader.current!.position.pageIndex, 3);
    expect(reader.store.history.single.readChapterIds, isEmpty);
    expect(socket.sent, isEmpty);
  });

  for (final reason in ['old', 'permission', 'rejected']) {
    testWidgets(
        'mixed room failure $reason preserves local solo and clears invite',
        (tester) async {
      await start(tester, attach: false);
      await reader.openChapter(ComicMedia.fromJson(media));
      final pages = reader.pages;
      session.attachSpace(duo, promoteCurrentComic: true);
      socket.receive('ROOM_SNAPSHOT', {
        'space_kind': 'DUO_PRIVATE',
        'host_device_id': 'host',
        if (reason != 'old') 'comic': true,
        if (reason == 'permission') 'control_mode': 'HOST_ONLY',
        'media': episode.toJson(),
      });
      await tester.pump();
      if (reason == 'rejected') {
        expect(socket.sent.single.$1, 'LOAD_MEDIA');
        socket.receive('ERROR', {'message': '旧版成员在线，无法切漫画'});
        await tester.pump();
        expect(session.latestNotice, contains('旧版成员'));
      } else {
        expect(socket.sent, isEmpty);
      }
      expect(session.isSolo, isTrue);
      expect(session.latestNotice, isNotEmpty);
      expect(reader.pages, same(pages));
      await tick(tester, 3000);
    });
  }

  testWidgets(
      'Party follower detaches, rejoining asks for snapshot and aligns to non-host leader',
      (tester) async {
    await start(tester, party: true);
    await tick(tester, 350);
    move(2);
    expect(comic.mode, ComicFollowMode.detached);
    expect(socket.sent.single.$1, 'PEER_STATUS');
    expect(socket.sent.single.$2, {'state': 'DETACHED'});
    socket.receive('COMIC_SYNC_STATE', state(page: 3), seq: 11);
    await tester.pump();
    expect(reader.current!.position.pageIndex, 2);
    expect(comic.anchor?.pageIndex, 3);
    session.resyncToRoom();
    expect(socket.sent.last.$1, 'RESYNC_ME');
    socket.receive('ROOM_SNAPSHOT',
        {...snapshot(party: true), 'comic_state': state(page: 3)},
        seq: 11);
    await tester.pump();
    expect(reader.current!.position.pageIndex, 3);
    expect(comic.leaderId, 'other');
    expect(comic.duoSnapshot, isNull);
    expect(session.isDetached, isFalse);
    await tick(tester, 3000);
    expect(socket.sent.length, 2);
  });

  testWidgets(
      'follow changes wait for confirmation, missed load requests one snapshot, ignores video hooks',
      (tester) async {
    await start(tester);
    comic.requestFollowMode(ComicFollowMode.freeRead, leaderId: 'other');
    expect(socket.sent.single.$1, 'COMIC_FOLLOW_MODE');
    expect(socket.sent.single.$2,
        {'media_seq': 7, 'mode': 'FREE_READ', 'leader_id': 'other'});
    expect(comic.mode, ComicFollowMode.following);
    socket.receive('COMIC_FOLLOW_MODE',
        {'media_seq': 7, 'mode': 'FREE_READ', 'leader_id': 'other'},
        seq: 11);
    await tester.pump();
    expect(comic.mode, ComicFollowMode.freeRead);
    session.localPlayer.onUserSeek!(2500);
    socket.receive('PLAY_AT', {});
    socket.receive('COMIC_SYNC_STATE', state(seq: 12), seq: 13);
    socket.receive('COMIC_SYNC_STATE', state(seq: 12), seq: 14);
    await tester.pump();
    expect(socket.sent.map((e) => e.$1), ['COMIC_FOLLOW_MODE', 'RESYNC_ME']);
    await tick(tester, 500);
  });

  testWidgets(
      'personal modes are confirmed independently, snapshot pins expire and a peer detaching leaves me online',
      (tester) async {
    await start(tester, attach: false);
    session.attachSpace(duo);
    final current = state();
    current['members'][0]['mode'] = 'FREE_READ';
    current['members'][1]['mode'] = 'FOLLOWING';
    current['pins'] = [
      {
        'media_seq': 7,
        'chapter_id': 'river:2',
        'page_index': 1,
        'norm_x': .32,
        'norm_y': .67,
        'text': '图',
        'sender_id': 'other',
        'sender_name': '伙伴'
      }
    ];
    socket.receive('ROOM_SNAPSHOT', {...snapshot(), 'comic_state': current},
        seq: 10);
    await tester.pump();
    expect(comic.visiblePins.single.normY, .67);
    current['pins'][0]['remaining_ms'] = 430;
    socket.receive('ROOM_SNAPSHOT', {...snapshot(), 'comic_state': current},
        seq: 10);
    await tester.pump();
    await tick(tester, 429);
    expect(comic.pins.single.remainingMs, 430);
    await tick(tester, 1);
    expect(comic.pins, isEmpty);
    current['pins'][0].remove('remaining_ms');
    socket.receive('ROOM_SNAPSHOT', {...snapshot(), 'comic_state': current},
        seq: 10);
    await tester.pump();
    expect(comic.roomMode, ComicFollowMode.viewportFollow);
    expect(comic.mode, ComicFollowMode.freeRead);
    comic.requestFollowMode(ComicFollowMode.following);
    expect(socket.sent.single.$2,
        {'mode': 'FOLLOWING', 'media_seq': 7, 'leader_id': ''});
    expect(comic.mode, ComicFollowMode.freeRead);
    socket.receive('COMIC_FOLLOW_MODE',
        {'media_seq': 7, 'mode': 'DETACHED', 'leader_id': 'me'},
        seq: 11);
    await tester.pump();
    expect(session.isDetached, isFalse);
    expect(comic.memberModes['other'], ComicFollowMode.detached);
    await tick(tester, 9999);
    expect(comic.pins.length, 1);
    await tick(tester, 1);
    expect(comic.pins, isEmpty);
  });

  testWidgets(
      'background and host-only transition discard pending takeover, foreground keeps personal history',
      (tester) async {
    await start(tester);
    move(2, .33);
    session.notifyAppLifecycle(inBackground: true);
    await tick(tester, 500);
    expect(reader.store.history.single.media.position.viewportRatio, .33);
    session.notifyAppLifecycle(inBackground: false);
    move(2, .41);
    socket.receive(
        'ROOM_MODE', {'control_mode': 'HOST_ONLY', 'host_device_id': 'other'},
        seq: 11);
    await tester.pump();
    await tick(tester, 3000);
    expect(socket.sent.map((e) => e.$1), ['PEER_STATUS', 'PEER_STATUS']);
    expect(comic.pendingLocalGesture, isNull);
  });

  testWidgets(
      'reconnect renegotiates capability and rejects stale progress before snapshot',
      (tester) async {
    await start(tester);
    move(2);
    socket.onDisconnect!();
    await tick(tester, 500);
    expect(socket.sent, isEmpty);
    expect(comic.supported, isFalse);
    socket.receive('ROOM_SNAPSHOT', {'space_kind': 'DUO_PRIVATE'}, seq: 1);
    await tester.pump();
    expect(session.isSolo, isTrue);
    expect(reader.current!.position.pageIndex, 2);
    await tick(tester, 3000);
  });

  testWidgets(
      'pending and rejected switches keep the video session interactive',
      (tester) async {
    await start(tester, attach: false);
    session.attachSpace(duo);
    final next = ComicMedia.fromJson(media);
    await session.switchToComic(next);
    expect(socket.connected, isTrue);
    expect(socket.sent, isEmpty);
    socket.receive('ROOM_SNAPSHOT', {
      'comic': true,
      'media': episode.toJson(),
      'pause_reason': 'ALL_OFFLINE',
    });
    await tester.pump();
    expect(session.pauseReason, 'ALL_OFFLINE');
    await session.switchToComic(next);
    expect(session.pauseReason, isEmpty);
    expect(session.activeMediaKind, ActiveRoomMediaKind.video);
    expect(comic.promoting, isFalse);
    session.localPlayer.onUserSeek!(2300);
    expect(socket.sent.map((e) => e.$1), ['LOAD_MEDIA', 'PLAY_STATE']);
    socket.receive('ERROR', {'code': 'COMIC_CAPABILITY_REQUIRED'});
    await tester.pump();
    expect(session.latestNotice, contains('旧版'));
    expect(session.activeCredentials, same(duo));
    expect(socket.connected, isTrue);
    await session.switchToComic(next);
    socket.onDisconnect!();
    expect(session.isSolo, isFalse);
    expect(session.activeMediaKind, ActiveRoomMediaKind.video);
    expect(comic.supported, isFalse);
    socket.receive('ROOM_SNAPSHOT', {'comic': true, 'media': episode.toJson()});
    await tester.pump();
    expect(socket.sent.where((e) => e.$1 == 'LOAD_MEDIA'), hasLength(2));
  });

  testWidgets('a newer video invalidates an in-flight comic authorization',
      (tester) async {
    final repository = PendingAuthorization();
    await start(tester, repository: repository, attach: false);
    session.attachSpace(duo);
    socket.receive('ROOM_SNAPSHOT', {'comic': true});
    await tester.pump();
    final attempt = session.switchToComic(ComicMedia.fromJson(media));
    socket.receive('LOAD_MEDIA', {...episode.toJson(), 'repo_url': ''}, seq: 2);
    await tester.pump();
    repository.result.complete(const PluginManifest(
        id: 'mock_comic_demo', name: '漫画', version: '1', type: 'comic'));
    await attempt;
    expect(session.activeMediaKind, ActiveRoomMediaKind.video);
    expect(socket.sent.map((event) => event.$1), ['CLIENT_READY']);
  });

  testWidgets('missing local permission cannot evict the sender or a receiver',
      (tester) async {
    final repository = PendingAuthorization();
    await start(tester, repository: repository, attach: false);
    session.attachSpace(duo);
    socket.receive('ROOM_SNAPSHOT', {'comic': true});
    await tester.pump();
    expect(session.activeMediaKind, ActiveRoomMediaKind.none);
    final attempt = session.switchToComic(ComicMedia.fromJson(media));
    repository.result.completeError(StateError('disabled'));
    await attempt;
    expect(session.latestNotice, contains('漫画源不可用'));
    expect(socket.sent, isEmpty);
    expect(session.activeCredentials, same(duo));
    loader = (_) async => throw StateError('disabled');
    socket.receive('LOAD_MEDIA', media, seq: 2);
    await tester.pump();
    expect(session.activeMediaKind, ActiveRoomMediaKind.comic);
    expect(session.isDetached, isTrue);
    expect(session.latestNotice, isNotEmpty);
    expect(socket.sent.single.$1, 'PEER_STATUS');
    expect(socket.sent.single.$2, {'state': 'DETACHED'});
    expect(socket.connected, isTrue);
  });

  testWidgets('confirmed comic cancels scheduled play and stale detached state',
      (tester) async {
    await start(tester, attach: false);
    session.attachSpace(duo);
    socket.receive('ROOM_SNAPSHOT', {'comic': true});
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 2);
    await tester.pump();
    final player = session.localPlayer.player;
    await player.setVolume(42);
    socket.receive('PLAY_AT', {'target_server_ts': 10200, 'position_ms': 0},
        seq: 3);
    await tester.pump();
    session.isDetached = true;
    socket.receive('LOAD_MEDIA', media, seq: 4);
    await tester.pump();
    await tick(tester, 500);
    expect(session.isDetached, isFalse);
    expect(session.isWaitingRoomReady, isFalse);
    expect(session.roomMedia, isNull);
    expect(player.state.volume, 0);
    expect(player.state.playing, isFalse);
    expect((await credentials.loadLatestDuo())?.lastMedia, isNull);
    expect(
        (await credentials.loadLatestDuo())?.lastComic?.position.pageIndex, 1);
    await session.switchToVideo(episode);
    socket.receive('ERROR', {'message': '写入失败'}, seq: 4);
    await tester.pump();
    expect(comic.active, isTrue);
    expect(player.state.volume, 0);
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 5);
    await tester.pump();
    expect(player.state.volume, 42);
    expect(session.isWaitingRoomReady, isTrue);
    expect(socket.sent.last.$1, 'CLIENT_READY');
  });

  testWidgets(
      'switching from playing video to comic pauses audio without sending a playback command',
      (tester) async {
    await start(tester, attach: false);
    await session.localPlayer.player.play();
    session.attachSpace(duo);
    socket.receive('ROOM_SNAPSHOT', snapshot(), seq: 10);
    await tester.pump();
    expect(session.localPlayer.isPlaying, isFalse);
    expect(comic.active, isTrue);
    expect(socket.sent, isEmpty);
  });

  testWidgets(
      'switching to video cancels comic takeover and restores the V1 barrier',
      (tester) async {
    await start(tester);
    move(2);
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 11);
    await tester.pump();
    await tick(tester, 500);
    expect(comic.active, isFalse);
    expect(comic.members, isEmpty);
    expect(comic.duoSnapshot, isNull);
    expect(session.isWaitingRoomReady, isTrue);
    expect(socket.sent.single.$1, 'CLIENT_READY');
    expect((await credentials.loadLatestDuo())?.lastMedia?.epId, 'ep1');
    expect((await credentials.loadLatestDuo())?.lastComic, isNull);
  });

  testWidgets(
      'duplicate leader positions do not create a trailing report and a same-seq correction restores the anchor',
      (tester) async {
    await start(tester, leader: 'me');
    await tick(tester, 350);
    move(2, .35);
    move(2, .35);
    await tick(tester, 180);
    expect(socket.sent, hasLength(1));
    socket.receive('ERROR', {'message': '写入失败'}, seq: 10);
    socket.receive('COMIC_SYNC_STATE', state(leader: 'me'), seq: 10);
    await tester.pump();
    expect(reader.current!.position.pageIndex, 1);
    await tick(tester, 3000);
    expect(socket.sent, hasLength(1));
  });

  testWidgets(
      'async chapter resolution applies the newest anchor once, out-of-range page detaches',
      (tester) async {
    await start(tester, attach: false);
    final pending = Completer<List<ComicPageSource>>();
    loader = (_) => pending.future;
    final targets = <ComicViewportRequest>[];
    reader.onViewportRequested = targets.add;
    session.attachSpace(duo);
    socket.receive('ROOM_SNAPSHOT', snapshot(), seq: 10);
    socket.receive('COMIC_SYNC_STATE', state(page: 2), seq: 11);
    socket.receive('COMIC_SYNC_STATE', state(page: 3), seq: 12);
    await tester.pump();
    expect(targets, isEmpty);
    pending.complete(pages());
    await tester.pump();
    expect(targets.single.position.pageIndex, 3);
    socket.receive('COMIC_SYNC_STATE', state(page: 9), seq: 13);
    await tester.pump();
    expect(session.isDetached, isTrue);
    expect(socket.sent.single.$1, 'PEER_STATUS');
    expect(socket.sent.single.$2, {'state': 'DETACHED'});
    await tick(tester, 3000);
  });
}
