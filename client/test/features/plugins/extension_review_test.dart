import 'dart:async';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/mihon_poster_card.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const repo = 'https://repo.example/index.v2.json';
PluginManifest video(String version, {bool adult = false}) => PluginManifest(
    id: 'kei.en.probe',
    name: 'Probe',
    version: version,
    type: 'video',
    repoUrl: repo,
    schemaVersion: 2,
    nsfw: adult,
    capabilities: const ['search', 'popular', 'latest', 'detail', 'streams']);

MediaSearchItem item(String title) =>
    MediaSearchItem(mediaId: 'one', title: title, cover: '', remark: '');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
      'review P0-2 installed, store, browse and search respect NSFW opt-in',
      (tester) async {
    final plugin = video('1', adult: true);
    final lateResult = Completer<List<MediaSearchItem>>();
    var calls = 0;
    final hub = PluginHubController(
        onListCatalogPlugins: () async => [plugin],
        onListInstalledPlugins: () async => [plugin],
        onSearchPlugin: (p, query) async {
          if (!p.nsfw) return [];
          calls++;
          if (calls == 1) return [item('previous')];
          return lateResult.future;
        });
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: Scaffold(
            body: PluginHubPanel(pluginHub: hub, onPlayEpisode: (_, __) {}))));
    await tester.pumpAndSettle();
    Future<void> tap(String name) async {
      await tester.tap(find.byKey(ValueKey(name)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(find.text(plugin.name), findsNothing);
    await tap('plugin_tab_search');
    expect(find.text(plugin.name), findsNothing);
    expect(calls, 0);
    await tap('plugin_tab_store');
    expect(find.text(plugin.name), findsNothing);
    await tap('store_show_nsfw_toggle');
    await tap('plugin_tab_search');
    expect(find.byKey(ValueKey('explore_browse_chip_${repo}_${plugin.id}')),
        findsOneWidget);
    expect(calls, 1);
    await tap('plugin_source_chip_${repo}_${plugin.id}');
    expect(calls, 2);
    await tap('plugin_tab_store');
    await tap('store_show_nsfw_toggle');
    lateResult.complete([item('late result')]);
    await tap('plugin_tab_search');
    await tester.pumpAndSettle();
    expect(find.text(plugin.name), findsNothing);
    expect(find.text('previous'), findsNothing);
    expect(find.text('late result'), findsNothing);
    expect(calls, 2);
  });

  final plugin = video('1');
  Future<PluginHubController> browse(WidgetTester tester,
      {VoidCallback? onOpen, bool adult = false}) async {
    final plugin = video('1', adult: adult);
    final hub = PluginHubController(
        onListCatalogPlugins: () async => [plugin],
        onListInstalledPlugins: () async => [plugin],
        onApplyUpdates: (_) async => video('2'),
        onBrowsePopular: (p, {int page = 1}) async => MediaPageResult(
            items: [item('Version ${p.version}')], hasNextPage: false));
    addTearDown(hub.dispose);
    await hub.loadSavedRepositories();
    hub.showNsfw = adult;
    await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: ExtensionBrowsePage(
            plugin: plugin,
            pluginHub: hub,
            onPlayEpisode: (_, __) {},
            onOpenVideoDetail: (_, __) async => onOpen?.call())));
    await tester.pumpAndSettle();
    return hub;
  }

  testWidgets('R2 P1-C closing NSFW removes browse title and cards',
      (tester) async {
    final hub = await browse(tester, adult: true);
    expect(find.text(plugin.name), findsOneWidget);
    expect(find.text('Version 1'), findsOneWidget);
    hub.showNsfw = false;
    await tester.pumpAndSettle();
    expect(find.text(plugin.name), findsNothing);
    expect(find.byType(MihonPosterCard), findsNothing);
    expect(find.byKey(const ValueKey('extension_browse_revoked_notice')),
        findsOneWidget);
  });

  testWidgets(
      'review P1-4 update replaces old cards and invalidates captured taps',
      (tester) async {
    var opens = 0;
    final hub = await browse(tester, onOpen: () => opens++);
    expect(find.text('Version 1'), findsOneWidget);
    final oldTap =
        tester.widget<MihonPosterCard>(find.byType(MihonPosterCard)).onTap;
    await hub.updatePlugin(plugin);
    oldTap();
    await tester.pumpAndSettle();
    expect(opens, 0);
    expect(find.text('Version 1'), findsNothing);
    expect(find.text('Version 2'), findsOneWidget);
    await tester.tap(find.byType(MihonPosterCard));
    await tester.pump();
    expect(opens, 1);
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('review P1-5 browse warms up at 10x10 and restores to $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(10, 10);
      await browse(tester);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Version 1'), findsOneWidget);
    });
  }
}
