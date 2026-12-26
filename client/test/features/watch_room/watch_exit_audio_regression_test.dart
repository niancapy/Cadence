import 'dart:async';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/space_credentials_store.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/player/test_player.dart';
import '../../core/sync/test_socket.dart';
import '../test_helpers.dart';

class _Fullscreen extends PlayerFullscreenAdapter {
  @override
  bool isFullscreen = true;

  @override
  Future<void> enterFullscreen() async => isFullscreen = true;

  @override
  Future<void> exitFullscreen() async => isFullscreen = false;
}

void main() {
  const store = SpaceCredentialsStore();
  const lines = [
    PlayLine(name: '线路', episodes: []),
    PlayLine(name: '备用', episodes: [
      EpisodeItem(epId: 'ep1', title: '第一集'),
      EpisodeItem(epId: 'ep2', title: '第二集'),
    ]),
  ];
  late FakePlayer player;
  late LocalPlayerController local;
  late SyncSessionController session;
  late TestSocket socket;
  late NavigatorState navigator;
  late Future<void> popped;

  Future<void> mount(
    WidgetTester tester, {
    bool room = false,
    bool pending = false,
    ResolveStreamCallback? resolve,
    PlayerFullscreenAdapter? fullscreen,
  }) async {
    SharedPreferences.setMockInitialValues({});
    player = FakePlayer(playing: !pending && !room, volume: 34);
    local = LocalPlayerController(
        player: player, resolveStream: resolve ?? (_) async => source);
    socket = TestSocket();
    session = SyncSessionController(
        localPlayer: local,
        createClient: (_) => socket,
        credentialsStore: store);
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    if (room) {
      session.attachSpace(const SpaceCredentials(
        serverBaseUrl: 'http://localhost',
        spaceId: 'room',
        spaceName: 'Test',
        mode: SessionMode.partyRoom,
        deviceId: 'me',
        nickname: '我',
        token: 'fixture',
      ));
      socket.receive('LOAD_MEDIA', episode.toJson(), seq: 2);
      await tester.pump();
      expect(socket.sent.single.$1, 'CLIENT_READY');
      socket.sent.clear();
    } else if (!pending) {
      local.currentMedia = episode;
    }
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceDarkTheme(session.mode), home: const Scaffold()));
    navigator = tester.state<NavigatorState>(find.byType(Navigator));
    popped = navigator.push(MaterialPageRoute<void>(
        builder: (_) => WatchPage(
            localPlayer: local,
            syncSession: session,
            deviceId: 'me',
            pendingMedia: pending ? episode : null,
            availableLines: lines,
            fullscreenAdapter: fullscreen,
            videoSurfaceBuilder: (_) => const SizedBox.expand())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
      'back button stops before the first exit frame and old dispose spares re-entry',
      (tester) async {
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('watch_back_btn')));
    await tester.idle();
    expect(find.byType(WatchPage), findsOneWidget);
    expect(local.isPlaying, isFalse);
    expect([player.pauseCalls, player.stopCalls], [1, 1]);
    expect(player.volumeChanges, [0, 34]);
    expect([player.openCalls, player.playCalls], [0, 0]);
    await local.openAndPlaySolo(episode);
    await tester.pumpAndSettle();
    expect(find.byType(WatchPage), findsNothing);
    expect(player.stopCalls, 1);
    expect(local.isPlaying, isTrue);
    expect(player.state.volume, 34);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('route owner can retain unsaved credentials before silent detach',
      (tester) async {
    await mount(tester, room: true);
    session.credentialsSaveError = StateError;
    final retained = popped.then((_) => session.credentialsSaveError == null
        ? null
        : session.activeCredentials);
    navigator.pop();
    expect((await retained)?.spaceId, 'room');
    await tester.pumpAndSettle();
    expect(session.isSolo, isTrue);
    expect(socket.connected, isFalse);
    expect(player.stopCalls, 1);
  });

  testWidgets('system back exits fullscreen first, then stops on maybePop',
      (tester) async {
    final fullscreen = _Fullscreen();
    await mount(tester, fullscreen: fullscreen);
    await navigator.maybePop();
    await tester.pump();
    expect(fullscreen.isFullscreen, isFalse);
    expect(local.isPlaying, isTrue);
    expect(player.stopCalls, 0);
    await navigator.maybePop();
    await tester.idle();
    expect([player.pauseCalls, player.stopCalls], [1, 1]);
    await tester.pumpAndSettle();
    expect([player.openCalls, player.playCalls, player.stopCalls], [0, 0, 1]);
  });

  testWidgets(
      'cancel loading ignores a late stream before the route is disposed',
      (tester) async {
    final resolving = Completer<PlayStreamSource>();
    await mount(tester, pending: true, resolve: (_) => resolving.future);
    await tester.tap(find.text('取消'));
    await tester.idle();
    expect(player.stopCalls, 1);
    resolving.complete(source);
    await tester.pumpAndSettle();
    expect([player.openCalls, player.playCalls], [0, 0]);
  });

  testWidgets('a stream resolving in background stays paused on resume',
      (tester) async {
    final resolving = Completer<PlayStreamSource>();
    await mount(tester, pending: true, resolve: (_) => resolving.future);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    resolving.complete(source);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(player.openCalls, 1);
    expect(player.playCalls, 0);
    expect(local.isPlaying, isFalse);
    await navigator.maybePop();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'late prefetch and completion cannot start the next episode during pop',
      (tester) async {
    final next = Completer<PlayStreamSource>();
    final requests = <String>[];
    await mount(tester, resolve: (media) {
      requests.add(media.epId);
      return next.future;
    });
    await player.seek(const Duration(minutes: 9));
    await tester.pump();
    expect(requests, ['ep2']);
    await navigator.maybePop();
    next.complete(source);
    (player.stream as FakePlayerStream).completedCtrl.add(true);
    await tester.pumpAndSettle();
    expect(requests, ['ep2']);
    expect(local.hasPrefetchedNextEpisode, isFalse);
    expect([player.openCalls, player.playCalls, player.stopCalls], [0, 0, 1]);
  });

  testWidgets(
      'room pop cancels PLAY_AT and queued commands but keeps the saved room',
      (tester) async {
    await mount(tester, room: true);
    socket.receive('PLAY_AT', {'position_ms': 900, 'target_server_ts': 10300},
        seq: 3);
    await tester.pump();
    final pauses = player.pauseCalls;
    socket.receive('PLAY_STATE',
        {'action': 'PLAY', 'is_playing': true, 'position_ms': 100},
        seq: 4);
    socket.receive(
        'SYNC_TICK', {'position_ms': 7500, 'anchor_server_ts': 10000},
        seq: 5);
    socket.receive('LOAD_MEDIA', episode.toJson(), seq: 6);
    navigator.pop();
    expect(session.isSolo, isTrue);
    expect(session.latestNotice, isNull);
    expect(socket.connected, isFalse);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect((await store.loadLatestParty())?.credentials.spaceId, 'room');
    expect(player.pauseCalls, pauses + 1);
    expect([
      player.openCalls,
      player.playCalls,
      player.seekCalls,
      player.stopCalls
    ], [
      1,
      0,
      0,
      1
    ]);
  });

  testWidgets('PLAY_AT expiring in background re-enters the barrier on resume',
      (tester) async {
    await mount(tester, room: true);
    socket.receive('PLAY_AT', {'position_ms': 200, 'target_server_ts': 10300},
        seq: 3);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 1));
    expect([player.playCalls, player.seekCalls], [0, 0]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(socket.sent.map((m) => m.$2['state'] ?? m.$1),
        ['BACKGROUND', 'ONLINE', 'CLIENT_READY']);
    socket.receive('PLAY_AT', {'position_ms': 800, 'target_server_ts': 10000},
        seq: 4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.playCalls, 1);
    await navigator.maybePop();
    await tester.pumpAndSettle();
  });

  for (final room in [false, true]) {
    testWidgets(
        'inactive keeps playback, Android background pauses without user actions (room=$room)',
        (tester) async {
      await mount(tester, room: room);
      if (room) {
        socket.receive('PLAY_AT', {'position_ms': 0, 'target_server_ts': 10000},
            seq: 3);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      final pauses = player.pauseCalls;
      final plays = player.playCalls;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(local.isPlaying, isTrue);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
        expect(local.isPlaying, isFalse);
      }
      if (room) {
        // A delayed platform pause event can outlive the remote guard cooldown.
        await tester.pump(const Duration(seconds: 1));
        (player.stream as FakePlayerStream).playingCtrl.add(false);
        await tester.pump();
        socket.receive('PLAY_STATE',
            {'action': 'PLAY', 'is_playing': true, 'position_ms': 100},
            seq: 4);
        await tester.pump();
        expect(socket.sent.map((m) => m.$2['state'] ?? m.$1), ['BACKGROUND']);
      }
      expect(player.pauseCalls, pauses + 1);
      expect(player.playCalls, plays);
      expect(player.stopCalls, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      if (room) {
        expect(socket.sent.map((m) => m.$2['state'] ?? m.$1),
            ['BACKGROUND', 'ONLINE']);
      }
      await tester.pumpWidget(const SizedBox());
      expect(player.stopCalls, 1);
    });
  }
}
