import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_history_store.dart';
import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/watch_room/watch_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoR6 = 'https://r6-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';

class _DelayedFirstSeekWriteStore extends InMemorySharedPreferencesStore {
  Completer<void>? holdFirstPositiveLastMediaWrite;
  int? heldStartPositionMs;

  _DelayedFirstSeekWriteStore(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final ok = await super.setValue(valueType, key, value);
    if (ok && key == _lastMediaKey && value is String) {
      final gate = holdFirstPositiveLastMediaWrite;
      if (gate != null) {
        final decoded = jsonDecode(value) as Map<String, dynamic>;
        final pos = (decoded['start_position_ms'] as num?)?.toInt() ?? 0;
        if (pos > 0) {
          heldStartPositionMs = pos;
          holdFirstPositiveLastMediaWrite = null;
          await gate.future;
        }
      }
    }
    return ok;
  }
}

void _installPrefsStore(_DelayedFirstSeekWriteStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R6 P1-1: Queued exit progress is flushed before history refresh', () {
    for (final resumeVia in const ['detail', 'home']) {
      testWidgets(
        'two rapid ArrowRight seeks (10s -> 20s) with delayed first write do not overwrite 20s back to 10s when resuming via $resumeVia',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final firstWriteGate = Completer<void>();
          final store = _DelayedFirstSeekWriteStore({});
          _installPrefsStore(store);

          final safeManifest = PluginManifest(
            id: 'film',
            repoUrl: _repoR6,
            name: '普通影院',
            version: '1.0',
            type: 'video',
            schemaVersion: 2,
            lang: 'zh-Hans',
            nsfw: false,
            contentWarning: 'safe',
            capabilities: const ['search', 'detail', 'streams'],
            sha256: 'a' * 64,
          );
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [safeManifest],
            onListInstalledPlugins: () async => [safeManifest],
            onSearchPlugin: (_, __) async => const [
              MediaSearchItem(
                mediaId: 'm1',
                title: 'NormalResumeFilm',
                cover: '',
                remark: 'HD',
              ),
            ],
            onGetDetail: (_, __) async => const MediaDetail(
              title: 'NormalResumeFilm',
              cover: '',
              desc: 'desc',
              lines: [
                PlayLine(
                  name: '主线路',
                  episodes: [EpisodeItem(epId: 'x', title: '第1集')],
                ),
              ],
            ),
            onResolveStream: (_) async => const PlayStreamSource(
              url: 'https://cdn.test/m1/x.mp4',
              format: 'mp4',
            ),
          );
          await tester.runAsync(() => hub.loadSavedRepositories());
          final player = FakePlayer(position: Duration.zero);
          final local = LocalPlayerController(
            player: player,
            resolveStream: hub.resolveStream,
            videoCatalog: hub,
          );
          final session = SyncSessionController(
            localPlayer: local,
            videoCatalog: hub,
          );
          addTearDown(() async {
            if (!firstWriteGate.isCompleted) firstWriteGate.complete();
            session.dispose();
            local.dispose();
            hub.dispose();
            await player.dispose();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: HomeHubPage(
                localPlayer: local,
                syncSession: session,
                deviceId: 'dev_r6_p1_1_$resumeVia',
                pluginHub: hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Discover -> Search -> Detail -> Play
          await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('home_search_input')),
            'NormalResumeFilm',
          );
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pumpAndSettle();
          await tester.tap(find.text('NormalResumeFilm').last);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('video_detail_primary_play_btn')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.byType(WatchPage), findsOneWidget);

          // Hold the first positive seek write after backend accepts it
          store.holdFirstPositiveLastMediaWrite = firstWriteGate;
          final seeksBefore = player.seekCalls;

          // Two rapid ArrowRight presses -> 10,000ms then 20,000ms
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 16));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 16));

          expect(player.seekCalls - seeksBefore, 2);
          expect(player.state.position.inMilliseconds, 20000);
          expect(store.heldStartPositionMs, 10000);

          // 2. Pop WatchPage via handlePopRoute(), pump 1 frame, then release first write
          await tester.binding.handlePopRoute();
          await tester.pump();
          firstWriteGate.complete();
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 2));

          expect(player.stopCalls, greaterThanOrEqualTo(1));
          expect((await const LocalHistoryStore().load())?.startPositionMs, 20000);

          final rawStore = await store.getAll();
          final recentRaw = rawStore[_recentListKey] as String?;
          expect(recentRaw, isNotNull);
          final recentList = jsonDecode(recentRaw!) as List;
          expect(
            ((recentList.first as Map)['media'] as Map)['start_position_ms'],
            20000,
          );

          // 3. Resume via Detail Continue Watching OR Home history tile
          if (resumeVia == 'detail') {
            await tester.tap(
              find.byKey(const ValueKey('video_detail_primary_play_btn')),
            );
          } else {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('home_history_item_x')),
            );
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          final watch = tester.widget<WatchPage>(find.byType(WatchPage));
          final afterAll = await store.getAll();
          final backendLast = jsonDecode(afterAll[_lastMediaKey] as String)
              as Map<String, dynamic>;
          expect(
            [
              watch.pendingMedia?.startPositionMs ?? -1,
              local.currentMedia?.startPositionMs ?? -1,
              player.state.position.inMilliseconds,
              (backendLast['start_position_ms'] as num?)?.toInt() ?? -1,
            ],
            [20000, 20000, 20000, 20000],
          );
        },
      );
    }
  });
}
