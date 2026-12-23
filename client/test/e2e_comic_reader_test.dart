import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/connected_comic_reader.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'features/test_helpers.dart';
import 'loopback_server.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
  testWidgets('live room list preserves the Duo invitation recipient',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const store = SpaceCredentialsStore();
    final api = SpaceApiClient(supportsComics: true);
    final player = FakePlayer();
    final video = createTestLocalPlayer(player: player);
    final image = (await tester
        .runAsync(() => createTestImage(width: 200, height: 400)))!;
    final reader = LocalComicController(
      store:
          LocalComicStore(preferences: await SharedPreferences.getInstance()),
      loadPages: (_) async => [
        ComicPageSource(
            index: 0, url: 'https://example.test/page', width: 200, height: 400)
      ],
      loadImage: (_) async => image.clone(),
    );
    final session = SyncSessionController(
        localPlayer: video, localComic: reader, credentialsStore: store);
    final hub = ComicHubController(initialComics: const []);
    addTearDown(() async {
      hub.dispose();
      session.dispose();
      reader.dispose();
      video.dispose();
      image.dispose();
      await player.dispose();
    });
    final media = ComicMedia(
        book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
        position: ComicPosition('river:1', 0),
        title: '沿河',
        chapterTitle: '第一话');
    await reader.store.cacheBook(media, {'river:1': '第一话'});
    final rooms = <SpaceCredentials>[];
    late String base;
    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
            base = await startServer();
            for (final title in ['first', 'second']) {
              final room = await api.createSpace(
                  serverBaseUrl: base,
                  mode: SessionMode.duoPrivate,
                  deviceId: 'me',
                  nickname: '我',
                  name: title);
              rooms.add(room);
              await store.save(room.copyWith(spaceName: '旧名称'));
            }
          }, _LoopbackHttp()));
      final before = await store.listSavedSpaces();
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: HomeHubPage(
            localPlayer: video,
            syncSession: session,
            deviceId: 'me',
            initialServerUrl: base,
            apiClient: api,
            comicHub: hub),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('房间'));
      Future<void> pumpUntil(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 8));
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(ready(), isTrue);
      }

      await pumpUntil(() => find.text('second').evaluate().isNotEmpty);
      expect(
          (await store.loadLatestDuo(serverBaseUrl: base))!.credentials.spaceId,
          rooms.last.spaceId);
      expect(
          (await store.listSavedSpaces())
              .map((s) => (s.credentials.spaceId, s.updatedAtMs)),
          before.map((s) => (s.credentials.spaceId, s.updatedAtMs)));
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ConnectedComicReader(
            session: session,
            hub: hub,
            api: api,
            deviceId: 'me',
            serverUrl: base,
            nickname: '我',
            media: media,
            initialMode: SessionMode.duoPrivate,
            onOpenSources: () {}),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('「second」'), findsOneWidget);
      expect(session.isSolo, isTrue);
      await tester.tap(find.text('分享'));
      await pumpUntil(() => session.comic.active);
      expect(session.activeCredentials!.spaceId, rooms.last.spaceId);
      await tester.runAsync(() async {
        final summaries =
            await api.fetchRoomSummaries(serverBaseUrl: base, spaces: rooms);
        final first = summaries[rooms.first.spaceId]!;
        expect(first.status, RoomSummaryStatus.ok);
        expect(first.lastComic, isNull);
        expect(first.lastMedia, isNull);
        expect(summaries[rooms.last.spaceId]!.lastComic!.position.chapterId,
            'river:1');
      });
      await tester.pumpWidget(const SizedBox());
    }, _LoopbackHttp());
  });

  testWidgets(
      'real Go WS chapter switch restores the previous reader on button tap',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final image =
        await tester.runAsync(() => createTestImage(width: 200, height: 400));
    addTearDown(image!.dispose);
    final player = FakePlayer();
    final video = createTestLocalPlayer(player: player);
    late LocalComicController reader;
    await tester.runAsync(() async {
      reader = LocalComicController(
          store: LocalComicStore(
              preferences: await SharedPreferences.getInstance()),
          loadPages: (_) async => [
                for (var i = 0; i < 4; i++)
                  ComicPageSource(
                      index: i,
                      url: 'https://example.test/page',
                      width: 200,
                      height: 400)
              ],
          loadImage: (_) async => image.clone());
    });
    final session =
        SyncSessionController(localPlayer: video, localComic: reader);
    final hub = ComicHubController(initialComics: const []);
    addTearDown(() async {
      hub.dispose();
      session.dispose();
      reader.dispose();
      video.dispose();
      await player.dispose();
    });
    final media = ComicMedia(
        book: (pluginId: 'demo', repoUrl: 'local://custom', mediaId: 'river'),
        position: ComicPosition('river:1', 1, .25),
        title: '沿河',
        chapterTitle: '第一话');

    final api = SpaceApiClient(supportsComics: true);
    late WsClient host;
    late String base;
    await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          await reader.store
              .cacheBook(media, {'river:1': '第一话', 'river:2': '第二话'});
          base = await startServer();
          final credentials = await api.createSpace(
              serverBaseUrl: base,
              mode: SessionMode.duoPrivate,
              deviceId: 'host',
              nickname: '甲');
          host = WsClient.forSpace(credentials);
          addTearDown(host.dispose);
          host.connect();
          await host.messages.firstWhere((e) => e.type == 'ROOM_SNAPSHOT');
          host.send('LOAD_MEDIA', media.toJson());
          await host.messages.firstWhere((e) => e.type == 'LOAD_MEDIA');
          final peer = await api.joinSpaceByCode(
              serverBaseUrl: base,
              code: credentials.inviteCode!,
              deviceId: 'peer',
              nickname: '乙');
          session.attachSpace(peer);
          await until('reader joined',
              () => reader.current?.position == media.position);
        }, _LoopbackHttp()));
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.duoPrivate),
        home: ConnectedComicReader(
            session: session,
            hub: hub,
            api: api,
            deviceId: 'peer',
            serverUrl: base,
            nickname: '乙',
            media: media,
            onOpenSources: () {})));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      host.send('LOAD_MEDIA', {
        ...media.toJson(),
        'chapter_id': 'river:2',
        'chapter_title': '第二话',
        'page_index': 0,
        'viewport_ratio': 0
      });
      await until('WS load',
          () => session.comic.media?.position.chapterId == 'river:2');
    });
    // The prior viewport save completes on the widget clock.
    await tester.pump();
    await tester.runAsync(() => until(
        'new chapter', () => reader.current?.position.chapterId == 'river:2'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('comic_stay_old_chapter_btn')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(session.isSolo, isTrue);
    final scroll = tester.state<ScrollableState>(find
        .descendant(
            of: find.byKey(const ValueKey('comic_webtoon_canvas')),
            matching: find.byType(Scrollable))
        .first);
    expect(scroll.position.pixels, closeTo(2004, .01));
    expect(reader.current!.position, ComicPosition('river:1', 1, .25));
    expect(
        find.byKey(const ValueKey('comic_stay_old_chapter_btn')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
