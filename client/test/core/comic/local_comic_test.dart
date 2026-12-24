import 'package:cadence_client/core/sync/comic_protocol.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/comic/local_comic_controller.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const book =
    (repoUrl: 'local://custom', pluginId: 'mock_comic_demo', mediaId: 'river');
ComicMedia chapter(int number, [int index = 0]) => ComicMedia(
    book: book, title: '沿河', position: ComicPosition('river:$number', index));
List<ComicPageSource> pages(int count) => List.generate(
    count,
    (i) => ComicPageSource(
        index: i,
        url: 'https://private.test/image.png',
        httpHeaders: {'Referer': 'private-$i'}));
const png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class FailingPreferences extends Fake implements SharedPreferences {
  bool fail = true;
  @override
  String? getString(String key) => null;
  @override
  bool? getBool(String key) => null;
  @override
  Future<bool> setString(String key, String text) async => !fail;
  @override
  Future<void> reload() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('legacy display text preserves favorites, progress and chapter names',
      () async {
    const title = 'A < B > C';
    final media = chapter(1, 2).toJson()
      ..['title'] = title
      ..['chapter_title'] = 'X-Api-Key: example';
    expect(() => ComicMedia.fromJson(media), throwsFormatException);
    expect(
        () => ComicMedia(
            book: book, position: ComicPosition('river:1', 2), title: title),
        throwsFormatException);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'cadence_comic_library',
        jsonEncode({
          'layout': 'rightToLeft',
          'fit': 'height',
          'single_cover': true,
          'books': [
            {
              'media': media,
              'favorite': true,
              'started': true,
              'read_chapter_ids': ['river:1'],
              'chapters': {'river:1': title, 'river:2': '下一章'},
            }
          ]
        }));
    final library = LocalComicStore();
    await library.load();
    final entry = library.favorites.single;
    expect(library.history.single, same(entry));
    expect(entry.media.book, book);
    expect(entry.media.position, chapter(1, 2).position);
    expect(entry.media.title, 'A ＜ B ＞ C');
    expect(entry.media.chapterTitle, isEmpty);
    expect(entry.chapters, {'river:1': 'A ＜ B ＞ C', 'river:2': '下一章'});
    expect(entry.readChapterIds, {'river:1'});
  });

  test('legacy badge migrates with the next library write and survives restart',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('cadence_default_corner_badge_v1', false);
    final empty = LocalComicStore();
    await empty.load();
    expect(empty.settings.showCornerPageBadge, isFalse);
    await prefs.setString(
        'cadence_comic_library',
        jsonEncode({
          'layout': 'rightToLeft',
          'fit': 'height',
          'single_cover': true,
          'books': [],
        }));
    final store = LocalComicStore();
    await store.load();
    expect(store.settings.showCornerPageBadge, isFalse);
    expect(store.settings.paperTheme, ComicPaperPreset.followTheme);
    await store.markRead(chapter(1));
    await store.setPreferences(store.settings.copyWith(
        showCornerPageBadge: true, paperTheme: ComicPaperPreset.warmSepia));
    final restart = LocalComicStore();
    await restart.load();
    expect(restart.settings.showCornerPageBadge, isTrue);
    expect(restart.settings.paperTheme, ComicPaperPreset.warmSepia);
    expect(restart.settings.layout, ComicLayout.rightToLeft);
    expect(restart.settings.fit, ComicFit.height);
    expect(restart.settings.singleCover, isTrue);
    expect(restart[book]!.readChapterIds, {'river:1'});
  });

  test('comic metadata matches the shared protocol contract', () {
    final samples = jsonDecode(
        File('../shared/protocol/media-examples.json').readAsStringSync());
    for (final row in samples['comicMetadata']) {
      final key = row[0] as String;
      final value = row[1] as String;
      final valid = row[2] as bool;
      if (key == 'sender_name') {
        final pin = ComicPinBubble.fromJson({
          'media_seq': 1,
          'chapter_id': 'river:1',
          'page_index': 0,
          'norm_x': 0,
          'norm_y': 1,
          'text': 'hello',
          'sender_id': 'p',
          'sender_name': value
        });
        expect(pin.senderName, valid ? value : '伙伴');
      } else {
        ComicMedia parse() => ComicMedia.fromJson(
            {...samples['comic'] as Map<String, dynamic>, key: value});
        if (valid) {
          expect(parse().toJson()[key], value);
        } else {
          expect(parse, throwsFormatException, reason: value);
        }
      }
    }
  });

  test('HUD, gaps, different heights, range clamp and cover spreads', () {
    const images = [
      ui.Rect.fromLTWH(0, 0, 400, 2000),
      ui.Rect.fromLTWH(0, 2004, 400, 100)
    ];
    final point =
        ComicPosition.strip('a', images, scrollOffset: 740, hudHeight: 60);
    expect(point.viewportRatio, .4);
    expect(
        point.scrollOffset(const ui.Rect.fromLTWH(0, 0, 300, 750),
            maxScrollExtent: 500),
        300);
    expect(
        point.scrollOffset(images.first, maxScrollExtent: 500, hudHeight: 60),
        500);
    for (final top in [2000.0, 2002.0, 2004.0]) {
      final gap = ComicPosition.strip('a', images, scrollOffset: top);
      expect((gap.pageIndex, gap.viewportRatio), (1, 0.0));
    }
    const spread =
        ComicPreferences(layout: ComicLayout.spread, singleCover: true);
    expect(spread.visiblePages(0, 4), [0]);
    expect(spread.visiblePages(2, 4), [1, 2]);
    expect(spread.visiblePages(3, 4), [3]);
    expect(
        const ComicPreferences(layout: ComicLayout.spread).visiblePages(3, 4),
        [2, 3]);
  });

  test('skip, reread, restart and directory changes count stable IDs only',
      () async {
    final store = LocalComicStore();
    final reader = LocalComicController(
        store: store,
        loadPages: (m) async => pages(4),
        loadImage: (_) => Future.error(const FormatException()));
    addTearDown(reader.dispose);
    await Future.wait([
      store.cacheBook(chapter(1), {'river:1': '第一话', 'river:2': '第二话'}),
      store.setFavorite(chapter(1), true)
    ]);
    await reader.openChapter(chapter(1));
    await reader.openChapter(chapter(2, 3));
    await reader.flush();
    expect(store[book]!.readChapterIds, isEmpty);
    reader.onUserViewport(ComicPosition('river:2', 3, .42));
    await reader.flush();
    await reader.setPreferences(const ComicPreferences(
        layout: ComicLayout.rightToLeft, fit: ComicFit.height));
    await reader.flush();
    final restart = LocalComicStore();
    await restart.load();
    expect(restart.favorites.single.readChapterIds, {'river:2'});
    expect(restart[book]!.unreadCount, 1);
    expect(restart.history.single.media.position.viewportRatio, .42);
    expect(restart.settings.layout, ComicLayout.rightToLeft);
    expect(restart.settings.fit, ComicFit.height);
    await restart.markRead(chapter(2));
    await restart.cacheBook(chapter(1), {'river:2': '改名', 'river:1': '第一话'});
    expect(restart[book]!.unreadCount, 1);
    await restart.cacheBook(chapter(1), {'river:1': '第一话'});
    expect(restart[book]!.unreadCount, 1);
    await restart.markRead(chapter(1));
    expect(restart[book]!.unreadCount, 0);
    final other = ComicMedia(book: (
      repoUrl: 'https://other.test/index.json',
      pluginId: book.pluginId,
      mediaId: book.mediaId
    ), position: ComicPosition('river:1', 0));
    await restart.setFavorite(other, true);
    expect(restart[other.book]!.readChapterIds, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('cadence_comic_library')!;
    expect(raw, isNot(contains('private')));
    expect(raw, isNot(contains('Referer')));
    final data = jsonDecode(raw);
    data['books'][0].remove('read_chapter_ids');
    await prefs.setString('cadence_comic_library', jsonEncode(data));
    final older = LocalComicStore();
    await older.load();
    expect(older[book]!.readChapterIds, isEmpty);
  });

  test('cold resume restores logical ratio and paged gestures report zero',
      () async {
    await LocalComicStore()
        .saveProgress(chapter(2).at(ComicPosition('river:2', 2, .6)));
    final reader = LocalComicController(
        store: LocalComicStore(),
        loadPages: (_) async => pages(4),
        loadImage: (_) => Future.error(const FormatException()));
    addTearDown(reader.dispose);
    await reader.openChapter(chapter(1), resume: true);
    expect(reader.current!.position.toJson(),
        {'chapter_id': 'river:2', 'page_index': 2, 'viewport_ratio': .6});
    await reader.setPreferences(
        const ComicPreferences(layout: ComicLayout.leftToRight));
    expect(reader.current!.position.viewportRatio, .6);
    reader.onUserViewport(ComicPosition('river:2', 1, .8));
    expect(reader.current!.position.viewportRatio, 0);
  });

  test(
      'bad data survives until reset, failed writes retain committed state and can retry',
      () async {
    SharedPreferences.setMockInitialValues(
        {'cadence_comic_library': '{broken'});
    final store = LocalComicStore();
    await expectLater(store.saveProgress(chapter(1)), throwsFormatException);
    expect(
        (await SharedPreferences.getInstance())
            .getString('cadence_comic_library'),
        '{broken');
    await store.reset();
    expect(store.favorites, isEmpty);
    final prefs = FailingPreferences();
    final failing = LocalComicStore(preferences: prefs);
    await expectLater(failing.setFavorite(chapter(1), true), throwsStateError);
    expect(failing.favorites, isEmpty);
    prefs.fail = false;
    await failing.setFavorite(chapter(1), true);
    expect(failing.favorites.single.media.title, '沿河');
  });

  test(
      'stale resolution, zero pages, revoked source and mismatch preserve readable pages',
      () async {
    final pending = Completer<List<ComicPageSource>>();
    final started = Completer<void>();
    var revoked = false;
    final reader = LocalComicController(
        store: LocalComicStore(),
        canReuse: (_) async => !revoked,
        loadImage: (_) => Future.error(const FormatException()),
        loadPages: (m) async {
          if (revoked) throw StateError('revoked');
          if (m.position.chapterId == 'river:1') {
            started.complete();
            return pending.future;
          }
          return m.position.chapterId == 'river:2' ? pages(4) : [];
        });
    addTearDown(reader.dispose);
    final stale = reader.openChapter(chapter(1));
    await started.future;
    expect(await reader.openChapter(chapter(2)), isTrue);
    pending.complete(pages(2));
    expect(await stale, isFalse);
    expect(await reader.openChapter(chapter(3)), isFalse);
    expect(await reader.openChapter(chapter(2, 4)), isFalse);
    revoked = true;
    expect(await reader.openChapter(chapter(2)), isFalse);
    expect(reader.current!.position.chapterId, 'river:2');
    expect(reader.pages.length, 4);
  });

  test(
      'real PNG decoding, visible priority, de-duplication and per-page headers',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <(String?, String?)>[];
    server.listen((req) async {
      seen.add((req.headers.value('Referer'), req.headers.value('User-Agent')));
      req.response.add(base64Decode(png));
      await req.response.close();
    });
    final images = ComicImagePreloader();
    addTearDown(images.dispose);
    final port = server.port;
    final list = List.generate(
        4,
        (i) => ComicPageSource(
            index: i,
            url: 'http://127.0.0.1:$port/same',
            httpHeaders: {'Referer': 'ref$i', 'User-Agent': 'ua$i'}));
    final done = Completer<void>();
    images.addListener(() {
      if (list
          .every((p) => images.image(p) != null || images.error(p) != null)) {
        done.complete();
      }
    });
    images.show(list, [1]);
    images.show(list, [1]);
    await done.future;
    expect(seen.first, ('ref1', 'ua1'));
    expect(
        seen, unorderedEquals([for (var i = 0; i < 4; i++) ('ref$i', 'ua$i')]));
    expect(images.image(list[1])?.width, 1);
    expect(images.image(list[3])?.width, 1);
    final offline =
        ComicPageSource(index: 0, url: 'data:image/png;base64,$png');
    final decoded = Completer<void>();
    images.addListener(() => decoded.complete());
    images.show([offline], [0]);
    await decoded.future;
    expect(images.image(offline)?.height, 1);
    expect(images.image(list[1]), isNull);
  });
}
