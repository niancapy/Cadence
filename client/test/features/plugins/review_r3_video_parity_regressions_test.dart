import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/sync_session_controller.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/language_filter_sheet.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../test_helpers.dart';

const _repoA = 'https://r3-a.cadence.test/index.v2.json';
const _repoB = 'https://r3-b.cadence.test/index.v2.json';
const _extFavPrefKey = 'cadence_external_video_favorites_v1';

class _FlakyPrefsStore extends InMemorySharedPreferencesStore {
  final String mode; // 'false' | 'throw'
  int writes = 0;

  _FlakyPrefsStore(this.mode, String initialJson)
      : super.withData({'flutter.$_extFavPrefKey': initialJson});

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.$_extFavPrefKey' && ++writes == 1) {
      if (mode == 'throw') {
        throw StateError('transient write error');
      }
      if (mode == 'false') {
        return false;
      }
    }
    return super.setValue(valueType, key, value);
  }
}

PluginManifest _makeVideo({
  String repoUrl = _repoA,
  String id = 'film',
  bool adult = false,
  String version = '1.0.0',
  String lang = 'ja',
}) {
  return PluginManifest(
    id: id,
    repoUrl: repoUrl,
    name: 'Source $id ${Uri.parse(repoUrl).host}',
    version: version,
    type: 'video',
    schemaVersion: 2,
    lang: lang,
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

  group('R3-P0: External favorite adult latch retries after SharedPreferences failure (false & throw)', () {
    for (final failureMode in const ['false', 'throw']) {
      for (final legacy in const [true, false]) {
        for (final direction in const ['installed', 'catalog']) {
          testWidgets(
            'retries and persists isAdult=true when first write returns $failureMode (legacy=$legacy, $direction adult)',
            (tester) async {
              tester.view.physicalSize = const Size(1280, 800);
              tester.view.devicePixelRatio = 1.0;
              addTearDown(() {
                tester.view.resetPhysicalSize();
                tester.view.resetDevicePixelRatio();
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
                  'title': '海岸A',
                  'sourceLabel': safeA.name,
                  'coverUrl': 'https://cover.test/a.jpg',
                  'savedAtMs': 1000,
                  if (!legacy) 'isAdult': false,
                },
                {
                  'repoUrl': _repoB,
                  'pluginId': 'film',
                  'mediaId': 'm1',
                  'title': '海岸B',
                  'sourceLabel': safeB.name,
                  'coverUrl': 'https://cover.test/b.jpg',
                  'savedAtMs': 1001,
                  if (!legacy) 'isAdult': false,
                },
              ];

              final backend = _FlakyPrefsStore(failureMode, jsonEncode(seed));
              SharedPreferencesStorePlatform.instance = backend;

              final hub1 = PluginHubController(
                onListCatalogPlugins: () async => [
                  direction == 'catalog' ? adultA : safeA,
                  safeB,
                ],
                onListInstalledPlugins: () async => [
                  direction == 'installed' ? adultA : safeA,
                  safeB,
                ],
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
                  key: ValueKey('r3_p0_1_${failureMode}_${legacy}_$direction'),
                  theme: buildCadenceLightTheme(SessionMode.solo),
                  home: HomeHubPage(
                    pluginHub: hub1,
                    localPlayer: local1,
                    syncSession: sync1,
                    deviceId: 'dev_r3_p0_1',
                    videoSurfaceBuilder: (_) => const SizedBox.expand(),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              // First write failed; subsequent sync events MUST retry and persist isAdult=true
              hub1.showNsfw = true;
              await tester.pumpAndSettle();
              hub1.showNsfw = false;
              await hub1.loadSavedRepositories();
              await tester.pumpAndSettle();

              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(seconds: 16));

              final disk = await backend.getAll();
              final rawDisk = disk['flutter.$_extFavPrefKey'] as String;
              final entries =
                  (jsonDecode(rawDisk) as List).cast<Map<String, dynamic>>();
              final latchedA =
                  entries.singleWhere((e) => e['repoUrl'] == _repoA)['isAdult'];
              final flagB =
                  entries.singleWhere((e) => e['repoUrl'] == _repoB)['isAdult'];
              expect(backend.writes, greaterThanOrEqualTo(2));
              expect(latchedA, isTrue);
              expect(flagB, isNot(isTrue));

              // Cold reboot with rebuilt SharedPreferences cache and BOTH manifests safe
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
                  key: ValueKey('r3_p0_2_${failureMode}_${legacy}_$direction'),
                  theme: buildCadenceLightTheme(SessionMode.solo),
                  home: HomeHubPage(
                    pluginHub: hub2,
                    localPlayer: local2,
                    syncSession: sync2,
                    deviceId: 'dev_r3_p0_2',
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
              expect(find.text('海岸A'), findsNothing);
              expect(
                find.byKey(ValueKey('home_fav_ext_video_${scopeA}_m1')),
                findsNothing,
              );
              expect(
                tester
                    .widgetList<VideoPosterArtwork>(
                      find.byType(VideoPosterArtwork),
                    )
                    .where((w) => w.coverUrl == 'https://cover.test/a.jpg'),
                isEmpty,
              );
              expect(
                find.byKey(ValueKey('home_fav_ext_video_${scopeB}_m1')),
                findsOneWidget,
              );

              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(seconds: 16));
            },
          );
        }
      }
    }
  });

  group('R3-P1: Extensions installed/update tiles and LanguageFilterSheet use effective adult rating', () {
    for (final installedAdult in const [false, true]) {
      testWidgets(
        'Extensions installed tile & LanguageFilterSheet expanded row show 18+ when installedAdult=$installedAdult and catalogAdult=${!installedAdult}',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final installed = _makeVideo(
            id: 'secret',
            adult: installedAdult,
            version: '1.0.0',
            lang: 'ja',
          );
          final catalog = _makeVideo(
            id: 'secret',
            adult: !installedAdult,
            version: '2.0.0',
            lang: 'ja',
          );
          final hub = PluginHubController(
            onListCatalogPlugins: () async => [catalog],
            onListInstalledPlugins: () async => [installed],
          );
          await hub.loadSavedRepositories();
          addTearDown(hub.dispose);
          hub.showNsfw = true;

          // 1. Extensions tab installed row
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('r3_p1_ext_$installedAdult'),
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('plugin_tab_extensions')),
            warnIfMissed: false,
          );
          await tester.pumpAndSettle();

          final scopeKey = PluginHubController.pluginKey(_repoA, 'secret');
          final installedTile =
              find.byKey(ValueKey('store_ext_tile_$scopeKey'));
          expect(installedTile, findsOneWidget);
          expect(
            find.descendant(of: installedTile, matching: find.text('18+')),
            findsOneWidget,
          );

          // 2. LanguageFilterSheet expanded source row
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('r3_p1_lang_$installedAdult'),
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => TextButton(
                    onPressed: () => showLanguageFilterSheet(
                      ctx,
                      pluginHub: hub,
                      mode: LanguageFilterMode.sources,
                    ),
                    child: const Text('筛选语言'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('筛选语言'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('language_expand_ja')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(ValueKey('ext_badge_18plus_langsheet_$scopeKey')),
            findsOneWidget,
          );
          expect(find.text('18+'), findsOneWidget);
        },
      );

      testWidgets(
        'Extensions update tile shows 18+ when installedAdult=$installedAdult and update candidate is ${!installedAdult}',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final current = _makeVideo(
            repoUrl: _repoA,
            id: 'film',
            adult: installedAdult,
            version: '1.0.0',
            lang: 'ja',
          );
          final latest = _makeVideo(
            repoUrl: _repoA,
            id: 'film',
            adult: !installedAdult,
            version: '2.0.0',
            lang: 'ja',
          );
          final safeB = _makeVideo(
            repoUrl: _repoB,
            id: 'film',
            adult: false,
            version: '1.0.0',
            lang: 'en',
          );

          final hub = PluginHubController(
            onListCatalogPlugins: () async => [latest, safeB],
            onListInstalledPlugins: () async => [current, safeB],
            onCheckUpdates: (_) async => PluginUpdateCheckResult(
              updates: [
                PluginUpdateItem(
                  repoUrl: _repoA,
                  current: current,
                  latest: latest,
                ),
              ],
            ),
          );
          await hub.loadSavedRepositories();
          addTearDown(hub.dispose);
          hub.showNsfw = true;
          await hub.checkForUpdates();
          expect(hub.availableUpdates, hasLength(1));

          await tester.pumpWidget(
            MaterialApp(
              theme: buildCadenceLightTheme(SessionMode.solo),
              home: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('plugin_tab_extensions')),
            warnIfMissed: false,
          );
          await tester.pumpAndSettle();

          final scopeA = PluginHubController.pluginKey(_repoA, 'film');
          final scopeB = PluginHubController.pluginKey(_repoB, 'film');
          final tileA = find.byKey(ValueKey('store_ext_tile_$scopeA'));
          expect(tileA, findsOneWidget);
          expect(
            find.descendant(of: tileA, matching: find.text('18+')),
            findsOneWidget,
          );

          hub.showNsfw = false;
          await tester.pumpAndSettle();
          expect(tileA, findsNothing);
          expect(
            find.byKey(ValueKey('store_ext_tile_$scopeB')),
            findsOneWidget,
          );
        },
      );
    }
  });
}
