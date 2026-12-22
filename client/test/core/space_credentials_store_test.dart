import 'package:cadence_client/core/protocol/ws_models.dart';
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
