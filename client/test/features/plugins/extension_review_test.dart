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
      'review P0-2 sources, extensions, details, language count, browse and search respect NSFW opt-in',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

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

    // 1. Default NSFW OFF: hidden in Sources, Global Search, Extensions, and Language Filter counts.
    expect(find.text(plugin.name), findsNothing);
    await tap('plugin_open_lang_filter_btn');
    expect(find.byKey(const ValueKey('language_toggle_en')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tap('plugin_open_global_search_btn');
    await tester.enterText(
      find.byKey(const ValueKey('plugin_hub_search_input')),
      'query',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text(plugin.name), findsNothing);
    expect(calls, 0);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    // 2. Top-level 显示 18+ toggle is removed; enabling showNsfw via Settings/hub reveals in Extensions, Sources, Master-Detail & Global Search.
    await tap('plugin_tab_extensions');
    expect(find.text(plugin.name), findsNothing);
    expect(find.byKey(const ValueKey('store_show_nsfw_toggle')), findsNothing);
    expect(find.textContaining('显示 18+'), findsNothing);
    hub.showNsfw = true;
    await tester.pumpAndSettle();
    expect(find.text(plugin.name), findsOneWidget);

    // Open desktop Master-Detail pane & record lastUsed on the adult source.
    await tester.tap(find.text(plugin.name));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plugin_master_detail_pane')), findsOneWidget);
    expect(find.byKey(const ValueKey('extension_details_panel')), findsOneWidget);
    await hub.recordSourceUsed(plugin);
    await tester.pumpAndSettle();
    expect(hub.lastUsedVisibleSource?.id, plugin.id);

    // Run global search #1 (completes) and #2 (suspended late result).
    await tap('plugin_open_global_search_btn');
    await tester.enterText(
      find.byKey(const ValueKey('plugin_hub_search_input')),
      'first',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('previous'), findsOneWidget);
    expect(calls, 1);

    await tester.enterText(
      find.byKey(const ValueKey('plugin_hub_search_input')),
      'second',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(calls, 2);

    // 3. Close NSFW while second search is suspended -> clears search, late result, lastUsed & detail pane.
    hub.showNsfw = false;
    await tester.pump();
    lateResult.complete([item('late result')]);
    await tester.pumpAndSettle();
    expect(find.text(plugin.name), findsNothing);
    expect(find.text('previous'), findsNothing);
    expect(find.text('late result'), findsNothing);
    expect(calls, 2);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(hub.lastUsedVisibleSource, isNull);
    expect(find.byKey(const ValueKey('plugin_master_detail_pane')), findsNothing);
    expect(find.text(plugin.name), findsNothing);
  });

  final plugin = video('1');
  Future<PluginHubController> browse(WidgetTester tester,
      {VoidCallback? onOpen, bool adult = false}) async {
    final plugin = video('1', adult: adult);
    final hub = PluginHubController(
        onListCatalogPlugins: () async => [plugin],
        onListInstalledPlugins: () async => [plugin],
        onApplyUpdates: (_) async => video('2'),
        onBrowsePopular: (p, {int page = 1, cancelToken}) async => MediaPageResult(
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
