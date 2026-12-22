import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_api_client.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/core/sync/ws_client.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/connected_comic_reader.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'e2e_comic_sync_wiring_test.dart' show startServer, until;
import 'features/test_helpers.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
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
