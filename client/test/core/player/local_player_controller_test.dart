import 'dart:async';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_player.dart';

class MemoryHistory implements LocalHistoryStore {
  SharedMediaDescriptor? saved;

  @override
  Future<SharedMediaDescriptor?> load() async => saved;

  @override
  Future<void> save(SharedMediaDescriptor media) async => saved = media;
}

void main() {
  testWidgets('guard lasts until 350 ms after the last overlapping action',
      (tester) async {
    final player = Player(platformPlayer: TestPlayer());
    final local = LocalPlayerController(
        player: player, resolveStream: (_) async => source);
    final events = <bool>[];
    local.onUserPlayPause = events.add;
    final pending = Completer<void>();
    final first = local.runRemoteAction(() => pending.future);
    await local.runRemoteAction(player.play);
    await tester.pump(const Duration(seconds: 1));
    await player.pause();
    await tester.pump();
    expect(local.inRemoteGuard, isTrue);
    pending.complete();
    await first;
    await tester.pump(const Duration(milliseconds: 349));
    await player.play();
    await tester.pump();
    expect(events, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await player.pause();
    await tester.pump();
    expect(events, [false]);
    local.dispose();
    await player.dispose();
  });

  testWidgets(
      'offline MP4 passes headers, saves at 8 s and resumes only the same source',
      (tester) async {
    final platform = TestPlayer();
    final player = Player(platformPlayer: platform);
    final history = MemoryHistory();
    final local = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
      historyStore: history,
    );
    await local.openAndPlaySolo(episode);
    expect(platform.opened.single.uri, contains('episode.mp4'));
    expect(platform.opened.single.httpHeaders,
        {'Referer': 'https://example.org/', 'X-Custom': 'One Two'});
    expect(player.state.playing, isTrue);
    await local.setSpeedByUser(1.5);
    expect(player.state.rate, 1.5);
    await player.seek(const Duration(milliseconds: 754000));
    await tester.pump(const Duration(milliseconds: 7999));
    expect(history.saved, isNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect((await local.loadSavedSoloProgress())?.startPositionMs, 754000);
    local.dispose();

    final next = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
      historyStore: history,
    );
    await next.openAndPlaySolo(episode);
    expect(player.state.position, const Duration(milliseconds: 754000));
    await next.openAndPlaySolo(episode.copyWith(startPositionMs: 123));
    expect(player.state.position, const Duration(milliseconds: 123));
    await next.seekByUser(Duration.zero);
    expect(history.saved?.startPositionMs, 0);
    await next.seekByUser(const Duration(seconds: 10));
    expect(history.saved?.startPositionMs, 10000);
    await next.openAndPlaySolo(
        SharedMediaDescriptor.fromJson({...episode.toJson(), 'line_index': 2}));
    expect(player.state.position, Duration.zero);
    next.dispose();
    await player.dispose();
  });

  test('malformed local JSON cannot block a fresh Solo stream', () async {
    SharedPreferences.setMockInitialValues({'cadence_solo_last_media': '{'});
    final player = Player(platformPlayer: TestPlayer()..hasDuration = false);
    final local = LocalPlayerController(
      player: player,
      resolveStream: (_) async => source,
    );
    await local.openAndPlaySolo(episode);
    expect(player.state.playing, isTrue);
    expect(local.currentPositionMs, 0);
    local.dispose();
    await player.dispose();
  });

  test('preferences retain the legacy key and logical coordinates only',
      () async {
    SharedPreferences.setMockInitialValues({
      'cadence_solo_last_media':
          '{"plugin_id":"p","media_id":"m","ep_id":"1","start_position_ms":345}',
    });
    const store = LocalHistoryStore();
    expect((await store.load())?.startPositionMs, 345);
    await store.save(episode.copyWith(startPositionMs: 678));
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getString('cadence_solo_last_media'), isNot(contains('Referer')));
    expect((await store.load())?.startPositionMs, 678);
    expect((await store.load())?.episodeTitle, '第一集');
  });
}
