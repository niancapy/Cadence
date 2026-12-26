import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_hub_controller.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../../fixtures/comic_demo_fixture.dart';
import '../test_helpers.dart';
import '../../fixtures/demo_catalog_fixtures.dart';

void main() {
  const initialized = 'cadence_comic_demo_initialized';
  const cleaned = 'cadence_legacy_comic_demo_cleaned_v1';
  const titles = [
    '公开测试流演示源',
    '离线漫画演示源',
    'Big Buck Bunny',
    'Sintel',
    'Tears of Steel',
    '沿河',
    '星夜列车',
    '白昼钟楼',
  ];

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('production sources contain no bundled demo scripts or streams', () {
    expect(File('lib/core/plugin/comic_demo.dart').existsSync(), isFalse);
    for (final file
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final marker in [
        ...titles,
        'mock_vod_demo',
        'bbb_demo',
        'sintel_demo',
        'tos_demo',
        'mux.dev',
        'media.w3.org/2010/05/',
        'unified-streaming.com',
        'comicDemoSource',
        'builtInDemoManifest',
        'builtInDemoComics',
      ]) {
        expect(source.contains(marker), isFalse,
            reason: '${file.path} contains $marker');
      }
    }
  });

  testWidgets(
      'fresh discovery, bookshelf, sources and installed tabs are empty',
      (tester) async {
    final empty = PluginHubController();
    addTearDown(empty.dispose);
    expect(empty.installedPlugins, isEmpty);
    expect(empty.allPlugins, isEmpty);
    expect(LocalCatalogItem.builtInCatalog, isEmpty);
    final shelf = ComicHubController();
    addTearDown(shelf.dispose);
    expect(shelf.allComics, isEmpty);

    final repository = PluginRepositoryService(storage: MemoryStorage());
    addTearDown(repository.dispose);
    final plugins = createPluginHub(repository);
    addTearDown(plugins.dispose);
    await plugins.loadSavedRepositories();
    await cleanupLegacyAutoComicDemo(plugins);
    final reader = createLocalComic(repository);
    addTearDown(reader.dispose);
    final comics = createComicHub(repository, reader);
    addTearDown(comics.dispose);
    await restoreComicLibrary(comics, reader.store, repository);
    expect(comics.allComics, isEmpty);
    expect(comics.shelfComics, isEmpty);
    expect(plugins.enabledPlugins, isEmpty);
    expect(plugins.installedPlugins, isEmpty);
    expect(plugins.allPlugins, isEmpty);
    expect(await repository.listPlugins(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(initialized), isFalse);
    expect(prefs.containsKey(cleaned), isFalse);

    final player = FakePlayer();
    final local = createTestLocalPlayer(player: player);
    final session = TestSyncSessionController(localPlayer: local);
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildCadenceLightTheme(SessionMode.solo),
      home: HomeHubPage(
        localPlayer: local,
        syncSession: session,
        deviceId: 'fresh',
        pluginHub: plugins,
        comicHub: comics,
      ),
    ));
    await tester.pumpAndSettle();
    void expectNoDemos() {
      for (final label in [...titles, 'mock_vod_demo', 'mock_comic_demo']) {
        expect(find.textContaining(label, skipOffstage: false), findsNothing);
      }
      expect(find.byType(MihonPosterCard), findsNothing);
    }

    for (final tab in ['all', 'video', 'comic']) {
      await tester.tap(find.byKey(ValueKey('home_discovery_${tab}_segment')));
      await tester.pumpAndSettle();
      expect(find.text('还没有浏览或收藏的内容'), findsOneWidget);
      expectNoDemos();
    }
    await tester.tap(find.text('前往扩展探索'));
    await tester.pumpAndSettle();
    expect(find.text('暂无已启用的内容源'), findsOneWidget);
    expect(find.textContaining('图源'), findsNothing);
    expectNoDemos();
    await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
    await tester.pumpAndSettle();
    expect(find.text('订阅扩展仓库以探索更多影视与漫画源'), findsOneWidget);
    expect(find.text('已安装'), findsNothing);
    expectNoDemos();
  });

  testWidgets('an authorized video favorite replaces the empty discovery card',
      (tester) async {
    final hub = PluginHubController();
    addTearDown(hub.dispose);
    final plugin = await installDemoVideo(hub);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'cadence_external_video_favorites_v1',
        jsonEncode([
          {
            'pluginId': plugin.id,
            'repoUrl': plugin.repoUrl,
            'mediaId': 'saved',
            'title': '收藏的影片',
            'isAdult': false
          },
        ]));
    final player = FakePlayer();
    final local = createTestLocalPlayer(player: player);
    final session = TestSyncSessionController(localPlayer: local);
    addTearDown(() async {
      session.dispose();
      local.dispose();
      await player.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildCadenceLightTheme(SessionMode.solo),
      home: HomeHubPage(
          localPlayer: local,
          syncSession: session,
          deviceId: 'saved',
          pluginHub: hub),
    ));
    await tester.pumpAndSettle();
    for (final tab in ['all', 'video']) {
      await tester.tap(find.byKey(ValueKey('home_discovery_${tab}_segment')));
      await tester.pumpAndSettle();
      expect(find.text('收藏的影片'), findsOneWidget);
      expect(find.text('还没有浏览或收藏的内容'), findsNothing);
    }
    await hub.setPluginEnabled(plugin, false);
    await tester.pumpAndSettle();
    expect(find.text('收藏的影片'), findsNothing);
    expect(find.text('还没有浏览或收藏的内容'), findsOneWidget);
  });

  group('legacy auto-import cleanup', () {
    setUpAll(() => buildQuickJs(directory: 'legacy_demo_quickjs'));
    late PluginRepositoryService repository;
    late PluginHubController hub;
    setUp(() async {
      repository = PluginRepositoryService(storage: MemoryStorage());
      addTearDown(repository.dispose);
      hub = createPluginHub(repository);
      addTearDown(hub.dispose);
      await repository.importComicDemo();
    });

    test('removes only the old automatic copy, then permits manual reimport',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(initialized, true);
      await hub.loadSavedRepositories();
      expect(hub.localPlugins.single.manifest.id, 'mock_comic_demo');
      await cleanupLegacyAutoComicDemo(hub);
      expect(prefs.getBool(cleaned), isTrue);
      expect(hub.localPlugins, isEmpty);
      expect(await repository.listPlugins(), isEmpty);
      await hub.importLocalPlugin(
          id: 'mock_comic_demo', name: '离线漫画演示源', code: comicDemoSource);
      await hub.loadSavedRepositories();
      await cleanupLegacyAutoComicDemo(hub);
      expect(hub.installedPlugins.single.id, 'mock_comic_demo');
      expect((await repository.listPlugins()).single.id, 'mock_comic_demo');
    });

    test('preserves unmarked and user-edited copies of the same ID', () async {
      await hub.loadSavedRepositories();
      await cleanupLegacyAutoComicDemo(hub);
      expect(hub.installedPlugins.single.id, 'mock_comic_demo');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(cleaned), isFalse);
      await prefs.setBool(initialized, true);
      await repository.importLocalComicPlugin(
        id: 'mock_comic_demo',
        name: '离线漫画演示源',
        version: '1.0.0',
        sourceCode:
            '$comicDemoSource\nglobalThis.manifest ??= {};\n// my edits',
      );
      await hub.loadSavedRepositories();
      await cleanupLegacyAutoComicDemo(hub);
      expect(hub.localPlugins.single.code, contains('my edits'));
      expect(prefs.getBool(cleaned), isTrue);
    });

    test('corrupt storage leaves the source and cleanup marker untouched',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(initialized, true);
      await prefs.setString('cadence_local_plugins_v1', 'broken');
      await hub.loadSavedRepositories();
      await cleanupLegacyAutoComicDemo(hub);
      expect(prefs.getString('cadence_local_plugins_v1'), 'broken');
      expect(prefs.containsKey(cleaned), isFalse);
      expect((await repository.listPlugins()).single.id, 'mock_comic_demo');
    });
  });
}
