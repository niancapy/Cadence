import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/video_detail_page.dart';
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

const _repoR8 = 'https://r8-review.cadence.test/index.v2.json';
const _lastMediaKey = 'flutter.cadence_solo_last_media';
const _recentListKey = 'flutter.cadence_solo_recent_history_v1';
const _recentActivityKey = 'flutter.cadence_recent_activity_v1';

class _HoldablePrefsStore extends InMemorySharedPreferencesStore {
  String? holdKey;
  Completer<void>? holdGate;
  final Map<String, int> writeCounts = {};

  _HoldablePrefsStore(super.data) : super.withData();

  void armHold(String key, Completer<void> gate) {
    holdKey = key;
    holdGate = gate;
  }

  void clearHold() {
    holdKey = null;
    holdGate = null;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    writeCounts[key] = (writeCounts[key] ?? 0) + 1;
    final ok = await super.setValue(valueType, key, value);
    if (ok && holdKey == key) {
      final gate = holdGate;
      if (gate != null) {
        holdKey = null;
        holdGate = null;
        await gate.future;
      }
    }
    return ok;
  }
}

void _installPrefs(_HoldablePrefsStore store) {
  SharedPreferencesStorePlatform.instance = store;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.resetStatic();
}

PluginManifest _safeManifest() => PluginManifest(
      id: 'film',
      repoUrl: _repoR8,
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

Map<String, dynamic> _mediaJson({
  required String mediaId,
  required String epId,
  required String title,
  required String epTitle,
  required int startPositionMs,
  bool isAdult = false,
}) =>
    {
      'plugin_id': 'film',
      'repo_url': _repoR8,
      'media_id': mediaId,
      'line_index': 0,
      'ep_id': epId,
      'title': title,
      'episode_title': epTitle,
      'start_position_ms': startPositionMs,
      'is_adult': isAdult,
    };

Map<String, dynamic> _recentEntryJson({
  required String mediaId,
  required String epId,
  required String title,
  required String epTitle,
  required int startPositionMs,
  required int updatedAtMs,
  int durationMs = 300000,
  bool isAdult = false,
}) =>
    {
      'media': {
        'plugin_id': 'film',
        'repo_url': _repoR8,
        'media_id': mediaId,
        'line_index': 0,
        'ep_id': epId,
        'title': title,
        'episode_title': epTitle,
        'start_position_ms': startPositionMs,
      },
      'duration_ms': durationMs,
      'updated_at_ms': updatedAtMs,
      'is_adult': isAdult,
    };

PluginHubController _buildHub() {
  final manifest = _safeManifest();
  return PluginHubController(
    onListCatalogPlugins: () async => [manifest],
    onListInstalledPlugins: () async => [manifest],
    onSearchPlugin: (_, query) async {
      const hits = <MediaSearchItem>[
        MediaSearchItem(
          mediaId: 'mx',
          title: 'ShowX',
          cover: '',
          remark: '',
        ),
        MediaSearchItem(
          mediaId: 'mw',
          title: 'ShowW',
          cover: '',
          remark: '',
        ),
      ];
      return hits.where((h) => h.title.contains(query)).toList();
    },
    onGetDetail: (_, mediaId) async {
      if (mediaId == 'mw') {
        return const MediaDetail(
          title: 'ShowW',
          desc: '',
          cover: '',
          lines: [
            PlayLine(
              name: 'line',
              episodes: [
                EpisodeItem(epId: 'w', title: 'W1'),
              ],
            ),
          ],
        );
      }
      return const MediaDetail(
        title: 'ShowX',
        desc: '',
        cover: '',
        lines: [
          PlayLine(
            name: 'line',
            episodes: [
              EpisodeItem(epId: 'x', title: 'EpX'),
              EpisodeItem(epId: 'y', title: 'EpY'),
            ],
          ),
        ],
      );
    },
    onResolveStream: (desc) async => PlayStreamSource(
      url: 'https://cdn.test/${desc.mediaId}/${desc.epId}.mp4',
      format: 'mp4',
    ),
  );
}

Future<void> _openDetailViaSearch(
  WidgetTester tester,
  String title,
) async {
  await tester.tap(find.byKey(const ValueKey('home_search_toggle_btn')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('home_search_input')),
    title,
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
  await tester.tap(find.text(title).last);
  await tester.pumpAndSettle();
}

Future<int?> _readRecentPos(String epId) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final raw = prefs.getString('cadence_solo_recent_history_v1');
  if (raw == null || raw.isEmpty) return null;
  final list = jsonDecode(raw) as List<dynamic>;
  for (final item in list) {
    final media = (item as Map<String, dynamic>)['media'] as Map<String, dynamic>;
    if (media['ep_id'] == epId) {
      return (media['start_position_ms'] as num?)?.toInt();
    }
  }
  return null;
}

Future<List<String>> _readRecentEpIds() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final raw = prefs.getString('cadence_solo_recent_history_v1');
  if (raw == null || raw.isEmpty) return const [];
  final list = jsonDecode(raw) as List<dynamic>;
  return list
      .map((e) =>
          ((e as Map<String, dynamic>)['media'] as Map<String, dynamic>)['ep_id']
              as String)
      .toList();
}

Future<Map<String, dynamic>?> _readLastMedia() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final raw = prefs.getString('cadence_solo_last_media');
  if (raw == null || raw.isEmpty) return null;
  return jsonDecode(raw) as Map<String, dynamic>;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R8 P0-1a: Pre-open cancel never mutates saved 45,000ms history', () {
    for (final holdKey in const [_recentActivityKey, _recentListKey]) {
      testWidgets(
        'holding $holdKey on episode tap never yields cancelled WatchPage=0 with xPos clobbered to 0ms',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final prefsStore = _HoldablePrefsStore({
            'flutter.cadence_plugin_repos_v1': [_repoR8],
            _lastMediaKey: jsonEncode(_mediaJson(
              mediaId: 'mw',
              epId: 'w',
              title: 'ShowW',
              epTitle: 'W1',
              startPositionMs: 23000,
            )),
            _recentListKey: jsonEncode([
              _recentEntryJson(
                mediaId: 'mw',
                epId: 'w',
                title: 'ShowW',
                epTitle: 'W1',
                startPositionMs: 23000,
                updatedAtMs: 2000,
              ),
              _recentEntryJson(
                mediaId: 'mx',
                epId: 'x',
                title: 'ShowX',
                epTitle: 'EpX',
                startPositionMs: 45000,
                updatedAtMs: 1000,
              ),
            ]),
          });
          _installPrefs(prefsStore);

          final hub = _buildHub();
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
          Completer<void>? activeHold;
          addTearDown(() async {
            final hold = activeHold;
            if (hold != null && !hold.isCompleted) hold.complete();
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
                deviceId: 'dev_r8_p0_1a',
                pluginHub: hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await _openDetailViaSearch(tester, 'ShowX');
          expect(await tester.runAsync(() => _readRecentPos('x')), 45000);

          final hold = Completer<void>();
          activeHold = hold;
          prefsStore.armHold(holdKey, hold);

          await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
          await tester.pump(const Duration(milliseconds: 350));

          final watchCountAt350 =
              find.byType(WatchPage, skipOffstage: false).evaluate().length;
          if (watchCountAt350 == 0) {
            // Pre-open was still waiting before pushing WatchPage: user backs out!
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byType(VideoDetailPage), findsNothing);

            hold.complete();
            await tester.pump(const Duration(seconds: 2));
            await tester.pumpAndSettle();

            final last = await tester.runAsync(_readLastMedia);
            final xPos = await tester.runAsync(() => _readRecentPos('x'));
            expect(
              [
                find.byType(WatchPage, skipOffstage: false).evaluate().length,
                player.openCalls,
                player.playCalls,
                last?['ep_id'],
                xPos,
              ],
              [0, 0, 0, 'w', 45000],
            );
          } else {
            // Committed immediately without a cancellable pre-open recordWatch window:
            // must actually open and play episode x from 0ms.
            hold.complete();
            await tester.pumpAndSettle();
            expect(watchCountAt350, 1);
            expect(player.openCalls, 1);
            expect(player.playCalls, 1);
            expect(local.currentMedia?.epId, 'x');
            expect(player.state.position.inMilliseconds, 0);
          }
        },
      );
    }

    testWidgets(
      'cancelling episode x (0ms) during held pre-open exit flush preserves w as latest, keeps x at 45,000ms after reload/remount, and resumes x at 45,000ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
          _lastMediaKey: jsonEncode(_mediaJson(
            mediaId: 'mw',
            epId: 'w',
            title: 'ShowW',
            epTitle: 'W1',
            startPositionMs: 23000,
          )),
          _recentListKey: jsonEncode([
            _recentEntryJson(
              mediaId: 'mw',
              epId: 'w',
              title: 'ShowW',
              epTitle: 'W1',
              startPositionMs: 23000,
              updatedAtMs: 2000,
            ),
            _recentEntryJson(
              mediaId: 'mx',
              epId: 'x',
              title: 'ShowX',
              epTitle: 'EpX',
              startPositionMs: 45000,
              updatedAtMs: 1000,
            ),
          ]),
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p0_1a_flush',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Play ShowW so exiting ShowW creates a real pending flush window on last_media.
        await tester.tap(find.byKey(const ValueKey('home_history_item_w')));
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsOneWidget);
        final baseOpens = player.openCalls;
        final basePlays = player.playCalls;

        final exitHold = Completer<void>();
        activeHold = exitHold;
        prefsStore.armHold(_lastMediaKey, exitHold);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsNothing);

        // Open ShowX detail while exit flush is still held, then tap episode x (0ms).
        await _openDetailViaSearch(tester, 'ShowX');
        final actWritesBefore = prefsStore.writeCounts[_recentActivityKey] ?? 0;
        final histWritesBefore = prefsStore.writeCounts[_recentListKey] ?? 0;

        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);

        // Back out of ShowX detail BEFORE releasing flush.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage), findsNothing);

        // Release flush and settle.
        exitHold.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final last = await tester.runAsync(_readLastMedia);
        final xPos = await tester.runAsync(() => _readRecentPos('x'));
        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            player.openCalls - baseOpens,
            player.playCalls - basePlays,
            last?['ep_id'],
            xPos,
          ],
          [0, 0, 0, 'w', 45000],
        );
        // Cancelled episode x must NOT have invoked recordWatch (0 extra writes for x).
        expect(prefsStore.writeCounts[_recentActivityKey] ?? 0,
            lessThanOrEqualTo(actWritesBefore + 1));
        expect(prefsStore.writeCounts[_recentListKey] ?? 0,
            lessThanOrEqualTo(histWritesBefore + 1));

        // Unmount, prefs.reload(), remount, and tap home_history_item_x -> resumes at 45,000ms!
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final player2 = FakePlayer(position: Duration.zero);
        final local2 = LocalPlayerController(
          player: player2,
          resolveStream: hub.resolveStream,
          videoCatalog: hub,
        );
        final session2 = SyncSessionController(
          localPlayer: local2,
          videoCatalog: hub,
        );
        addTearDown(() async {
          session2.dispose();
          local2.dispose();
          await player2.dispose();
        });

        await tester.runAsync(() async {
          final p = await SharedPreferences.getInstance();
          await p.reload();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: HomeHubPage(
              localPlayer: local2,
              syncSession: session2,
              deviceId: 'dev_r8_p0_1a_remount',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsOneWidget);
        expect(local2.currentMedia?.epId, 'x');
        expect(player2.state.position.inMilliseconds, 45000);
      },
    );
  });

  group('R8 P0-1b: Empty & full 10-item history untouched on pre-open cancel',
      () {
    testWidgets(
      'empty history never creates a ghost card on cancelled episode tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p0_1b_empty',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');

        final hold = Completer<void>();
        activeHold = hold;
        prefsStore.armHold(_recentListKey, hold);

        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump(const Duration(milliseconds: 350));

        final watchCount =
            find.byType(WatchPage, skipOffstage: false).evaluate().length;
        if (watchCount == 0) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          hold.complete();
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();

          expect(player.openCalls, 0);
          expect(player.playCalls, 0);
          expect(await tester.runAsync(_readRecentEpIds), isEmpty);
        } else {
          hold.complete();
          await tester.pumpAndSettle();
          expect(watchCount, 1);
          expect(player.openCalls, 1);
          expect(player.playCalls, 1);
        }
      },
    );

    testWidgets(
      'full 10-item history [w9..w0] never evicts w0 (15,000ms) on cancelled episode tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tenEntries = List.generate(10, (i) {
          final idx = 9 - i;
          return _recentEntryJson(
            mediaId: 'mw$idx',
            epId: 'w$idx',
            title: 'ShowW$idx',
            epTitle: 'W$idx',
            startPositionMs: idx == 0 ? 15000 : 10000 + idx * 1000,
            updatedAtMs: 1000 + idx * 100,
          );
        });
        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
          _lastMediaKey: jsonEncode(_mediaJson(
            mediaId: 'mw9',
            epId: 'w9',
            title: 'ShowW9',
            epTitle: 'W9',
            startPositionMs: 19000,
          )),
          _recentListKey: jsonEncode(tenEntries),
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p0_1b_full',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');

        final hold = Completer<void>();
        activeHold = hold;
        prefsStore.armHold(_recentListKey, hold);

        await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
        await tester.pump(const Duration(milliseconds: 350));

        final watchCount =
            find.byType(WatchPage, skipOffstage: false).evaluate().length;
        if (watchCount == 0) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          hold.complete();
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();

          expect(player.openCalls, 0);
          expect(player.playCalls, 0);
          expect(
            await tester.runAsync(_readRecentEpIds),
            ['w9', 'w8', 'w7', 'w6', 'w5', 'w4', 'w3', 'w2', 'w1', 'w0'],
          );
          expect(await tester.runAsync(() => _readRecentPos('w0')), 15000);
        } else {
          hold.complete();
          await tester.pumpAndSettle();
          expect(watchCount, 1);
          expect(player.openCalls, 1);
          expect(player.playCalls, 1);
        }
      },
    );
  });

  group(
      'R8 P0-1c: Slow recordWatch never overwrites 20,000ms playback progress back to 0ms',
      () {
    for (final holdKey in const [_recentListKey, _recentActivityKey]) {
      testWidgets(
        'delaying recordWatch ($holdKey) while seeking to 20s and exiting preserves 20,000ms everywhere',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final prefsStore = _HoldablePrefsStore({
            'flutter.cadence_plugin_repos_v1': [_repoR8],
          });
          _installPrefs(prefsStore);

          final hub = _buildHub();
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
          Completer<void>? activeHold;
          addTearDown(() async {
            final hold = activeHold;
            if (hold != null && !hold.isCompleted) hold.complete();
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
                deviceId: 'dev_r8_p0_1c',
                pluginHub: hub,
                videoSurfaceBuilder: (_) => const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await _openDetailViaSearch(tester, 'ShowX');

          final hold = Completer<void>();
          activeHold = hold;
          prefsStore.armHold(holdKey, hold);

          await tester.tap(find.byKey(const ValueKey('video_episode_row_x')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));

          // WatchPage MUST open immediately without being blocked by slow recordWatch!
          expect(find.byType(WatchPage), findsOneWidget);
          expect(local.currentMedia?.epId, 'x');
          expect(player.state.playing, isTrue);

          // Seek twice (+10s -> +20s) while recordWatch(0ms) is still held!
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 200));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 200));
          expect(player.state.position.inMilliseconds, 20000);

          // Exit WatchPage while recordWatch(0ms) is STILL held.
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(WatchPage), findsNothing);

          // Now release slow recordWatch(0ms) and let exit refresh reconcile!
          hold.complete();
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();

          final last = await tester.runAsync(_readLastMedia);
          final xPos = await tester.runAsync(() => _readRecentPos('x'));
          expect(last?['start_position_ms'], 20000);
          expect(xPos, 20000);

          // Resume from Detail primary button -> must seek to 20,000ms (never 0ms)!
          await tester.tap(
            find.byKey(const ValueKey('video_detail_primary_play_btn')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(WatchPage), findsOneWidget);
          expect(local.currentMedia?.epId, 'x');
          expect(player.state.position.inMilliseconds, 20000);
        },
      );
    }
  });

  group(
      'R8 P1-1a: Stale pending open releases ownership across Back/re-enter/tab-switch',
      () {
    testWidgets(
      'during held exit persist (10s): Back from Detail -> close search -> tap Home history card opens 1 WatchPage at 10,000ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p1_1a_1',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsOneWidget);

        // Seek to 10s, hold its write, exit WatchPage.
        final hold = Completer<void>();
        activeHold = hold;
        prefsStore.armHold(_lastMediaKey, hold);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        expect(player.state.position.inMilliseconds, 10000);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage), findsNothing);

        // Tap Detail primary (blocked on hold), wait 400ms, pop Detail, close search, tap Home history card!
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage), findsNothing);

        // Close search bar so home_history_item_x is visible.
        await tester.tap(find.byKey(const ValueKey('home_search_close_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home_history_item_x')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pump(const Duration(milliseconds: 100));

        // Release hold!
        hold.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            local.currentMedia?.epId,
            player.state.playing,
            player.state.position.inMilliseconds,
          ],
          [1, 'x', true, 10000],
        );
      },
    );

    testWidgets(
      'during held exit persist (10s): Back from old Detail -> re-enter Detail -> tap episode y opens 1 WatchPage playing y at 0ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p1_1a_2',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();

        final hold = Completer<void>();
        activeHold = hold;
        prefsStore.armHold(_lastMediaKey, hold);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // First tap on old Detail (blocked on hold).
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 350));

        // Back out of old Detail, then re-enter Detail and tap episode y!
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage, skipOffstage: false), findsNothing);

        await tester.tap(find.text('ShowX').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('video_episode_row_y')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('video_episode_row_y')));
        await tester.pump(const Duration(milliseconds: 100));

        hold.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            local.currentMedia?.epId,
            player.state.playing,
            player.state.position.inMilliseconds,
          ],
          [1, 'y', true, 0],
        );
      },
    );

    testWidgets(
      'during held exit persist (10s): Home tap history -> switch Settings -> back Discover -> tap history opens 1 WatchPage at 10,000ms',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
          _lastMediaKey: jsonEncode(_mediaJson(
            mediaId: 'mx',
            epId: 'x',
            title: 'ShowX',
            epTitle: 'EpX',
            startPositionMs: 0,
          )),
          _recentListKey: jsonEncode([
            _recentEntryJson(
              mediaId: 'mx',
              epId: 'x',
              title: 'ShowX',
              epTitle: 'EpX',
              startPositionMs: 0,
              updatedAtMs: 1000,
            ),
          ]),
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p1_1a_3',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pumpAndSettle();

        final hold = Completer<void>();
        activeHold = hold;
        prefsStore.armHold(_lastMediaKey, hold);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Tap history card (blocked on hold), switch to Settings, switch back to Discover, tap card again!
        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.text('设置').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('发现').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home_history_item_x')));
        await tester.pump(const Duration(milliseconds: 100));

        hold.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            local.currentMedia?.epId,
            player.state.playing,
            player.state.position.inMilliseconds,
          ],
          [1, 'x', true, 10000],
        );
      },
    );
  });

  group(
      'R8 P1-1b: Explicit episode switch on same Detail supersedes pending open; same-button double-tap stays single-flight',
      () {
    testWidgets(
      'same Detail during held flush: tap primary x then explicitly tap episode y plays y (0ms) in 1 WatchPage; same-button 350ms double-tap still pushes 1 WatchPage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p1_1b',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();

        final hold1 = Completer<void>();
        activeHold = hold1;
        prefsStore.armHold(_lastMediaKey, hold1);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Same Detail: tap x primary, then explicitly tap episode y!
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 150));
        await tester.tap(find.byKey(const ValueKey('video_episode_row_y')));
        await tester.pump(const Duration(milliseconds: 150));

        hold1.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            local.currentMedia?.epId,
            player.state.playing,
            player.state.position.inMilliseconds,
          ],
          [1, 'y', true, 0],
        );

        // Exit y with a held write, then test same-button 350ms double-tap -> still 1 WatchPage!
        final hold2 = Completer<void>();
        activeHold = hold2;
        prefsStore.armHold(_lastMediaKey, hold2);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 100));

        hold2.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(find.byType(WatchPage, skipOffstage: false), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);
        expect(player.state.playing, isFalse);
      },
    );

    testWidgets(
      'during held recent-list refresh write: Back from old Detail -> re-enter Detail -> tap y opens 1 WatchPage playing y (0ms); pure Back control leaves 0 WatchPages',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final prefsStore = _HoldablePrefsStore({
          'flutter.cadence_plugin_repos_v1': [_repoR8],
        });
        _installPrefs(prefsStore);

        final hub = _buildHub();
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
        Completer<void>? activeHold;
        addTearDown(() async {
          final hold = activeHold;
          if (hold != null && !hold.isCompleted) hold.complete();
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
              deviceId: 'dev_r8_p1_1b_recent',
              pluginHub: hub,
              videoSurfaceBuilder: (_) => const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openDetailViaSearch(tester, 'ShowX');
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pumpAndSettle();

        // Seek to 10s, then arm hold on recent-history list write during exit refresh!
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        final hold1 = Completer<void>();
        activeHold = hold1;
        prefsStore.armHold(_recentListKey, hold1);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // Tap primary x while recent-history refresh is held -> Back -> re-enter Detail -> tap y!
        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(VideoDetailPage, skipOffstage: false), findsNothing);

        await tester.tap(find.text('ShowX').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('video_episode_row_y')));
        await tester.pump(const Duration(milliseconds: 100));

        hold1.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(
          [
            find.byType(WatchPage, skipOffstage: false).evaluate().length,
            local.currentMedia?.epId,
            player.state.playing,
            player.state.position.inMilliseconds,
          ],
          [1, 'y', true, 0],
        );

        // Pure Back control: exit y with held recent-list write, tap x, Back without second tap -> 0 WatchPages.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        final hold2 = Completer<void>();
        activeHold = hold2;
        prefsStore.armHold(_recentListKey, hold2);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester
            .tap(find.byKey(const ValueKey('video_detail_primary_play_btn')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        hold2.complete();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(find.byType(WatchPage, skipOffstage: false), findsNothing);
        expect(player.state.playing, isFalse);
      },
    );
  });
}
