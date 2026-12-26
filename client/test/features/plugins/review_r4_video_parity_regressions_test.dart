import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoA = 'https://r4-a.cadence.test/index.v2.json';
const _repoB = 'https://r4-b.cadence.test/index.v2.json';
const _extFavPrefKey = 'cadence_external_video_favorites_v1';
const _persistFailureNotice = '收藏保存失败，将在后续状态同步时自动重试';

class _ControlledPrefsStore extends InMemorySharedPreferencesStore {
  final bool holdFirstWrite;
  final String failureMode; // 'false' | 'throw'
  final Completer<void> firstWriteGate = Completer<void>();
  int writes = 0;
  int activeWrites = 0;
  int maxConcurrentWrites = 0;

  _ControlledPrefsStore(
    String initialJson, {
    required this.failureMode,
    this.holdFirstWrite = false,
  }) : super.withData({'flutter.$_extFavPrefKey': initialJson});

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key != 'flutter.$_extFavPrefKey') {
      return super.setValue(valueType, key, value);
    }
    activeWrites++;
    if (activeWrites > maxConcurrentWrites) {
      maxConcurrentWrites = activeWrites;
    }
    writes++;
    final isFirst = writes == 1;
    try {
      if (isFirst && holdFirstWrite) {
        await firstWriteGate.future;
      }
      if (isFirst) {
        if (failureMode == 'throw') {
          throw StateError('controlled warmup write failure');
        }
        if (failureMode == 'false') {
          return false;
        }
      }
      return await super.setValue(valueType, key, value);
    } finally {
      activeWrites--;
    }
  }
}

PluginManifest _makeVideo({
  required String repoUrl,
  required bool adult,
}) {
  return PluginManifest(
    id: 'film',
    repoUrl: repoUrl,
    name: 'Source film ${Uri.parse(repoUrl).host}',
    version: '1.0.0',
    type: 'video',
    schemaVersion: 2,
    lang: 'ja',
    nsfw: adult,
    contentWarning: adult ? 'nsfw' : 'safe',
    capabilities: const ['search', 'detail', 'streams'],
    sha256: 'a' * 64,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
    'R4-P0: Warm-up write failure never breaks external favorite persist queue',
    () {
      for (final deferred in const [false, true]) {
        for (final initialSize in const [Size.zero, Size(10, 10)]) {
          for (final failureMode in const ['false', 'throw']) {
            testWidgets(
              'recovers from $initialSize warm-up when first write returns $failureMode (deferred=$deferred)',
              (tester) async {
                tester.view.physicalSize = initialSize;
                tester.view.devicePixelRatio = 1.0;
                tester.view.viewPadding = const FakeViewPadding(bottom: 48);
                addTearDown(() {
                  tester.view.resetPhysicalSize();
                  tester.view.resetDevicePixelRatio();
                  tester.view.resetViewPadding();
                  SharedPreferences.setMockInitialValues({});
                });

                final safeA = _makeVideo(repoUrl: _repoA, adult: false);
                final adultA = _makeVideo(repoUrl: _repoA, adult: true);
                final safeB = _makeVideo(repoUrl: _repoB, adult: false);

                final seed = <Map<String, Object?>>[
                  {
                    'repoUrl': _repoA,
                    'pluginId': 'film',
                    'mediaId': 'm1',
                    'title': '暗流A',
                    'sourceLabel': safeA.name,
                    'coverUrl': 'https://cover.r4.test/a.jpg',
                    'savedAtMs': 1000,
                  },
                  {
                    'repoUrl': _repoB,
                    'pluginId': 'film',
                    'mediaId': 'm1',
                    'title': '暗流B',
                    'sourceLabel': safeB.name,
                    'coverUrl': 'https://cover.r4.test/b.jpg',
                    'savedAtMs': 1001,
                  },
                ];

                final backend = _ControlledPrefsStore(
                  jsonEncode(seed),
                  failureMode: failureMode,
                  holdFirstWrite: deferred,
                );
                SharedPreferencesStorePlatform.instance = backend;

                final hub1 = PluginHubController(
                  onListCatalogPlugins: () async => [adultA, safeB],
                  onListInstalledPlugins: () async => [safeA, safeB],
                );
                await hub1.loadSavedRepositories();
                final player1 = FakePlayer();
                final local1 = createTestLocalPlayer(player: player1);
                final sync1 = SyncSessionController(localPlayer: local1);
                addTearDown(() async {
                  hub1.dispose();
                  sync1.dispose();
                  local1.dispose();
                  await player1.dispose();
                });

                await tester.pumpWidget(
                  MaterialApp(
                    key: ValueKey(
                      'r4_p0_1_${deferred}_${initialSize.width}_$failureMode',
                    ),
                    theme: buildCadenceLightTheme(SessionMode.solo),
                    home: HomeHubPage(
                      pluginHub: hub1,
                      localPlayer: local1,
                      syncSession: sync1,
                      deviceId: 'dev_r4_p0_1',
                      videoSurfaceBuilder: (_) => const SizedBox.expand(),
                    ),
                  ),
                );
                await tester.pumpAndSettle();

                // Warm-up failure must never throw an uncaught ScaffoldMessenger assertion.
                expect(tester.takeException(), isNull);

                // Recover to normal mobile viewport with 48dp bottom inset.
                tester.view.physicalSize = const Size(390, 844);
                await tester.pumpAndSettle();
                expect(tester.takeException(), isNull);

                if (deferred) {
                  backend.firstWriteGate.complete();
                  await tester.pumpAndSettle();
                }
                expect(find.text(_persistFailureNotice), findsOneWidget);

                // Subsequent sync events must still retry through the unbroken queue.
                hub1.showNsfw = true;
                await tester.pumpAndSettle();
                hub1.showNsfw = false;
                await hub1.loadSavedRepositories();
                await tester.pumpAndSettle();

                await tester.pumpWidget(const SizedBox.shrink());
                await tester.pump(const Duration(seconds: 16));

                final disk = await backend.getAll();
                final entries =
                    (jsonDecode(disk['flutter.$_extFavPrefKey'] as String)
                            as List)
                        .cast<Map<String, dynamic>>();
                final latchA =
                    entries.singleWhere((e) => e['repoUrl'] == _repoA)['isAdult'];
                final flagB =
                    entries.singleWhere((e) => e['repoUrl'] == _repoB)['isAdult'];

                expect(backend.writes, greaterThanOrEqualTo(2));
                expect(backend.maxConcurrentWrites, 1);
                expect(latchA, isTrue);
                expect(flagB, isNot(isTrue));

                // Cold reboot with both manifests downgraded to safe.
                SharedPreferences.setMockInitialValues(disk);
                final hub2 = PluginHubController(
                  onListCatalogPlugins: () async => [safeA, safeB],
                  onListInstalledPlugins: () async => [safeA, safeB],
                );
                await hub2.loadSavedRepositories();
                final player2 = FakePlayer();
                final local2 = createTestLocalPlayer(player: player2);
                final sync2 = SyncSessionController(localPlayer: local2);
                addTearDown(() async {
                  hub2.dispose();
                  sync2.dispose();
                  local2.dispose();
                  await player2.dispose();
                });

                await tester.pumpWidget(
                  MaterialApp(
                    key: ValueKey(
                      'r4_p0_2_${deferred}_${initialSize.width}_$failureMode',
                    ),
                    theme: buildCadenceLightTheme(SessionMode.solo),
                    home: HomeHubPage(
                      pluginHub: hub2,
                      localPlayer: local2,
                      syncSession: sync2,
                      deviceId: 'dev_r4_p0_2',
                      videoSurfaceBuilder: (_) => const SizedBox.expand(),
                    ),
                  ),
                );
                await tester.pumpAndSettle();

                expect(hub2.showNsfw, isFalse);
                await tester.tap(
                  find.byKey(const ValueKey('home_discovery_favorites_segment')),
                );
                await tester.pumpAndSettle();

                final scopeA = PluginHubController.pluginKey(_repoA, 'film');
                final scopeB = PluginHubController.pluginKey(_repoB, 'film');
                expect(find.text('暗流A'), findsNothing);
                expect(
                  find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')),
                  findsNothing,
                );
                expect(
                  tester
                      .widgetList<VideoPosterArtwork>(
                        find.byType(VideoPosterArtwork),
                      )
                      .where((w) => w.coverUrl == 'https://cover.r4.test/a.jpg'),
                  isEmpty,
                );
                expect(
                  find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
              },
            );
          }
        }
      }
    },
  );
}
