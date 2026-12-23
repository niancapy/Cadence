import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/storage/local_comic_store.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player/test_player.dart';

class MemoryPreferences extends Fake implements SharedPreferences {
  final values = <String, String>{};

  @override
  String? getString(String key) => values[key];

  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async => values.remove(key) != null;
}

const server = 'https://relay.test';

SpaceCredentials member(String room,
        {String url = server,
        SessionMode mode = SessionMode.duoPrivate,
        String token = 'fixture'}) =>
    SpaceCredentials(
      serverBaseUrl: url,
      spaceId: room,
      spaceName: '影院',
      mode: mode,
      deviceId: 'phone',
      nickname: '甲',
      token: token,
      inviteCode: '012345',
    );

void main() {
  test('namespaced chapter survives a library restart and other room writes',
      () async {
    SharedPreferences.setMockInitialValues({});
    const chapter = 'book:ws:1';
    final media = ComicMedia(
      book: (repoUrl: 'local://custom', pluginId: 'demo', mediaId: 'book'),
      position: ComicPosition(chapter, 2, 0.3),
      title: 'Book',
    );
    final library = LocalComicStore();
    await library.cacheBook(media, {chapter: 'Chapter 1'});
    await library.saveProgress(media, reachedEnd: true);
    await library.setFavorite(media, true);
    const rooms = SpaceCredentialsStore();
    await rooms.save(member('comic'), lastComic: media);
    await rooms.save(member('safe', token: 'safe-fixture'));

    final restored = LocalComicStore();
    await restored.load();
    final entry = restored.favorites.single;
    expect(restored.history.single, same(entry));
    expect(entry.media.position, ComicPosition(chapter, 2, 0.3));
    expect(entry.media.toJson(), media.toJson());
    expect(entry.chapters, {chapter: 'Chapter 1'});
    expect(entry.readChapterIds, {chapter});
    expect((await rooms.listAll()).length, 2);
    final safe = await rooms.load(serverBaseUrl: server, spaceId: 'safe');
    expect(safe!.credentials.token, 'safe-fixture');
    await rooms.save(member('new'));
    final saved = await rooms.listAll();
    expect(saved.map((s) => s.credentials.spaceId), ['new', 'safe', 'comic']);
    expect(saved[1].credentials.token, 'safe-fixture');
    expect(saved.last.lastComic!.toJson(), media.toJson());
  });

  test('legacy comic titles preserve every room credential across a new save',
      () async {
    final prefs = MemoryPreferences();
    final store = SpaceCredentialsStore(preferences: prefs);
    const title = 'A < B > C';
    final comic = {
      'media_type': 'comic',
      'repo_url': 'local://custom',
      'plugin_id': 'demo',
      'comic_id': 'river',
      'chapter_id': 'ch1',
      'page_index': 2,
      'viewport_ratio': 0.3,
      'title': title,
      'chapter_title': title,
    };
    final rooms = [
      {
        ...SavedSpace(member('comic'), 2, null).toJson(),
        'spaceName': title,
        'description': 'X-Amz-Signature=example',
        'lastComic': comic,
      },
      SavedSpace(member('safe', token: 'safe-fixture'), 1, null).toJson(),
    ];
    const key = 'cadence_space_credentials';
    prefs.values[key] = jsonEncode(rooms);
    expect((await store.listAll()).length, 2);
    final safe = await store.load(serverBaseUrl: server, spaceId: 'safe');
    expect(safe!.credentials.token, 'safe-fixture');
    await store.save(member('new'));
    final saved = await store.listAll();
    expect(saved.map((s) => s.credentials.spaceId), ['new', 'comic', 'safe']);
    expect(saved.last.credentials.token, 'safe-fixture');
    final restored = saved[1];
    expect(restored.credentials.spaceName, 'A ＜ B ＞ C');
    expect(restored.credentials.description, isEmpty);
    expect(restored.credentials.token, 'fixture');
    expect(restored.lastComic!.toJson(),
        {...comic, 'title': 'A ＜ B ＞ C', 'chapter_title': 'A ＜ B ＞ C'});
    for (final keyName in ['comic_id', 'repo_url']) {
      comic[keyName] = 'https://cdn.invalid/page.jpg';
      prefs.values[key] = jsonEncode(rooms);
      await expectLater(store.listAll(), throwsFormatException);
      comic[keyName] = keyName == 'comic_id' ? 'river' : 'local://custom';
    }
  });

  test(
      'legacy aliases sort by activity and metadata edits preserve credentials and other rooms',
      () async {
    final prefs = MemoryPreferences();
    final store = SpaceCredentialsStore(preferences: prefs);
    const base = '$server/cadence';
    prefs.values['cadence_space_credentials'] = jsonEncode([
      for (final (url, id, timestamp) in [
        (base, 'a', 1),
        (server, 'b', 3),
        ('$base/', 'a', 2)
      ])
        {
          'serverBaseUrl': url,
          'spaceId': id,
          'spaceName': '旧房间',
          'deviceId': 'me',
          'nickname': '甲',
          'token': 'fixture-$timestamp',
          'kind': 'DUO_PRIVATE',
          'updatedAtMs': timestamp
        },
    ]);
    final legacy = await store.listSavedSpaces();
    expect(legacy.map((s) => s.credentials.spaceId), ['b', 'a']);
    expect(legacy.last.credentials.description, '');
    expect(legacy.last.maxMembers, 2);
    expect(legacy.last.memberCount, 1);
    expect(legacy.last.onlineCount, 0);
    expect(legacy.last.isLocked, isFalse);
    await store.save(member('p', url: base, mode: SessionMode.partyRoom),
        lastMedia: episode);
    await store.updateMetadata(
        serverBaseUrl: '$base/',
        spaceId: 'p',
        spaceName: '多人房',
        description: '周五',
        isLocked: true,
        controlMode: 'HOST_ONLY',
        ownerId: 'o',
        presenterId: 'b',
        presenterNickname: '乙',
        onlineCount: 2,
        memberCount: 3,
        maxMembers: 12);
    final party =
        (await store.listAll(serverBaseUrl: base, mode: SessionMode.partyRoom))
            .single;
    expect(party.credentials.spaceName, '多人房');
    expect(party.credentials.description, '周五');
    expect(party.credentials.controlMode, 'HOST_ONLY');
    expect(party.credentials.ownerId, 'o');
    expect(party.credentials.inviteCode, '012345');
    expect(party.lastMedia?.epId, 'ep1');
    expect((party.presenterId, party.presenterNickname, party.isLocked),
        ('b', '乙', true));
    expect(
        (party.onlineCount, party.memberCount, party.maxMembers), (2, 3, 12));
    await store.updateMetadata(
        serverBaseUrl: base, spaceId: 'a', spaceName: '双人房');
    final latest = (await store.listAll()).first;
    expect(latest.credentials.deviceId, 'me');
    expect(latest.credentials.token, 'fixture-2');
    await store.delete(serverBaseUrl: base, spaceId: 'a');
    await store.updateMetadata(
        serverBaseUrl: base, spaceId: 'a', description: '迟到的更新');
    expect(
        (await store.listAll()).map((s) => s.credentials.spaceId), ['p', 'b']);
    await store.clearAll();
    expect(await store.listAll(), isEmpty);
  });
  test(
      'preferences survive a restart with credentials and a logical resume summary',
      () async {
    SharedPreferences.setMockInitialValues({});
    const store = SpaceCredentialsStore();
    await store.save(member('a'),
        lastMedia: episode.copyWith(startPositionMs: 7200));
    final prefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in prefs.getKeys()) key: prefs.getString(key)!,
    });
    final saved = (await store.load(serverBaseUrl: server, spaceId: 'a'))!;
    expect(saved.updatedAtMs, greaterThan(0));
    expect(saved.credentials.serverBaseUrl, server);
    expect(saved.credentials.spaceId, 'a');
    expect(saved.credentials.spaceName, '影院');
    expect(saved.credentials.mode, SessionMode.duoPrivate);
    expect(saved.credentials.deviceId, 'phone');
    expect(saved.credentials.nickname, '甲');
    expect(saved.credentials.token, 'fixture');
    expect(saved.credentials.inviteCode, '012345');
    expect(saved.lastMedia?.episodeTitle, '第一集');
    expect(saved.lastMedia?.startPositionMs, 7200);
  });

  test(
      'latest Duo ignores Party, overwrites only the same relay and deletes cleanly',
      () async {
    const other = 'https://other.test';
    final prefs = MemoryPreferences();
    final store = SpaceCredentialsStore(preferences: prefs);
    expect(await store.loadLatestDuo(), isNull);
    await store.save(member('a'), lastMedia: episode);
    await store.save(member('a', url: other));
    await store.save(member('party', mode: SessionMode.partyRoom));
    expect((await store.loadLatestDuo())?.credentials.serverBaseUrl, other);
    expect(
        (await store.loadLatestDuo(serverBaseUrl: server))?.credentials.spaceId,
        'a');
    await store.save(member('a', token: 'updated'));
    final latest = await store.loadLatestDuo();
    expect(latest?.credentials.token, 'updated');
    expect(latest?.lastMedia?.epId, 'ep1');
    await store.delete(serverBaseUrl: server, spaceId: 'a');
    expect(await store.load(serverBaseUrl: server, spaceId: 'a'), isNull);
    expect((await store.loadLatestDuo())?.credentials.serverBaseUrl, other);
    await store.delete(serverBaseUrl: other, spaceId: 'a');
    expect(await store.loadLatestDuo(), isNull);
    expect(
        (await store.load(serverBaseUrl: server, spaceId: 'party'))
            ?.credentials
            .mode,
        SessionMode.partyRoom);
    await store.delete(serverBaseUrl: server, spaceId: 'party');
    expect(prefs.values, isEmpty);
  });

  test(
      'corrupt storage reports a sanitized failure and preserves previous data',
      () async {
    final prefs = MemoryPreferences();
    final store = SpaceCredentialsStore(preferences: prefs);
    await store.save(member('a'));
    prefs.values[prefs.values.keys.single] = '{"token":"fixture"';
    await expectLater(
        store.save(member('b')),
        throwsA(isA<FormatException>().having((error) => error.toString(),
            'diagnostic', isNot(contains('fixture')))));
    expect(prefs.values.values.single, '{"token":"fixture"');
  });
}
