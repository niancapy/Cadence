import 'dart:convert';

import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PluginHubPanel subscription dialog, validation, search & detail', () {
    testWidgets(
        'opens Add Subscription dialog from top-right button and validates non-HTTPS input',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dio = Dio();
      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = PluginHubController(repositoryService: repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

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

      // Built-in demo source row is cleanly listed; URL input is tucked in dialog
      expect(
        find.byKey(const ValueKey('plugin_builtin_demo_card')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('plugin_repo_url_input')), findsNothing);

      // Open Add Subscription dialog
      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        findsOneWidget,
      );

      // Empty submit shows validation error
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_repo_error_banner')),
        findsOneWidget,
      );
      expect(find.text('请输入 HTTPS 插件仓库 index.json 地址'), findsOneWidget);

      // Non-HTTPS URL rejected
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        'http://insecure.example/plugins/index.json',
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_repo_error_banner')),
        findsOneWidget,
      );
      expect(find.text('仅支持 HTTPS 插件仓库地址（安全校验未通过）'), findsOneWidget);
    });

    testWidgets(
        'subscribes to a valid HTTPS index.json via dialog and displays repository cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const repoUrl = 'https://plugins.cadence.test/index.json';
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == repoUrl) {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'repo_name': 'Cadence Demo Repo',
                    'plugins': [
                      {
                        'id': 'mock_vod_demo',
                        'name': '公开测试流联调源',
                        'version': '1.1.0',
                        'type': 'video',
                        'script_url': './examples/mock_vod_demo.js',
                      },
                      {
                        'id': 'maccms_v10_template',
                        'name': '通用影视模板源',
                        'version': '2.0.0',
                        'type': 'video',
                        'script_url': './templates/maccms_v10_template.js',
                      },
                    ],
                  }),
                ),
              );
              return;
            }
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 404,
                data: 'not found',
              ),
            );
          },
        ),
      );

      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = PluginHubController(repositoryService: repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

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

      await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_repo_url_input')),
        repoUrl,
      );
      await tester.tap(find.byKey(const ValueKey('plugin_repo_subscribe_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin_repo_error_banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin_repo_success_banner')),
        findsOneWidget,
      );
      expect(find.text('订阅成功，已加载 2 个扩展'), findsOneWidget);
      expect(find.text('通用影视模板源'), findsWidgets);
      expect(hub.repositories.length, 1);
      expect(hub.repositories.first.plugins.length, 2);

      // Verify repository card inside dedicated Repositories Manager sheet
      await tester.tap(find.byKey(const ValueKey('plugin_open_repos_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_repo_card_$repoUrl')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin_repo_card_$repoUrl')),
          matching: find.textContaining('plugins.cadence.test'),
        ),
        findsAtLeastNWidgets(1),
      );
    });

    testWidgets(
        'searches built-in source, handles empty search, opens detail/lines, and plays selected episode',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dio = Dio();
      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = PluginHubController(repositoryService: repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      SharedMediaDescriptor? playedDescriptor;
      List<PlayLine>? playedLines;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: PluginHubPanel(
              pluginHub: hub,
              onPlayEpisode: (desc, lines) {
                playedDescriptor = desc;
                playedLines = lines;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Mihon Global Search page
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global_search_page')), findsOneWidget);

      // Unmatched keyword renders clean empty result inside source section
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '不存在的剧集XYZ',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('global_search_card_::mock_vod_demo::bbb_demo')),
        findsNothing,
      );
      expect(find.textContaining('未找到匹配结果'), findsOneWidget);

      // Search Big Buck Bunny -> open VideoDetailPage -> switch play line -> tap episode
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Big Buck',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('video_detail_line_chip_1')),
      );
      await tester.tap(find.byKey(const ValueKey('video_detail_line_chip_1')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('video_episode_row_bbb_backup_720p')),
      );
      await tester
          .tap(find.byKey(const ValueKey('video_episode_row_bbb_backup_720p')));
      await tester.pumpAndSettle();

      expect(playedDescriptor, isNotNull);
      expect(playedDescriptor!.pluginId, 'mock_vod_demo');
      expect(playedDescriptor!.mediaId, 'bbb_demo');
      expect(playedDescriptor!.lineIndex, 1);
      expect(playedDescriptor!.epId, 'bbb_backup_720p');
      expect(playedLines, isNotNull);
      expect(playedLines!.length, 2);
    });

    testWidgets(
        'plugin Switch toggle disables a source and filters it out of search immediately',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final hub = PluginHubController();
      addTearDown(hub.dispose);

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

      // Open Global Search -> built-in movies are returned
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Big Buck',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // Switch to 扩展 tab and toggle built-in demo Switch OFF
      await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
      await tester.pumpAndSettle();
      final toggleFinder = find.byKey(
        const ValueKey('plugin_switch__mock_vod_demo'),
      );
      expect(toggleFinder, findsOneWidget);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();

      expect(
        hub.isPluginEnabled(PluginHubController.builtInDemoManifest),
        isFalse,
      );
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Big Buck',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // Toggle back ON -> results immediately restored
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Big Buck',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'Import Local Plugin dialog blocks empty/invalid script and imports valid JS plugin cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final hub = PluginHubController();
      addTearDown(hub.dispose);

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

      // Progressive disclosure: local import form is NOT on the main canvas
      expect(find.byKey(const ValueKey('local_plugin_code_input')), findsNothing);

      // Open Import Local Plugin dialog
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_local_import_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local_plugin_safety_hint')),
        findsOneWidget,
      );

      // Fill name & id but leave code empty -> intercepted with clear error
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_name_input')),
        '我的测试片源',
      );
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_id_input')),
        'my_local_vod',
      );
      await tester
          .tap(find.byKey(const ValueKey('local_plugin_import_submit_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local_plugin_error_banner')),
        findsOneWidget,
      );
      expect(find.text('请粘贴插件脚本代码'), findsOneWidget);

      // Enter valid JS plugin script -> imports cleanly and renders row
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_code_input')),
        '''
globalThis.manifest = { id: 'my_local_vod', name: '我的测试片源', version: '1.0.0', type: 'video' };
async function search(k) { return []; }
async function getDetail(id) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(ep) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''',
      );
      await tester
          .tap(find.byKey(const ValueKey('local_plugin_import_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('local_plugin_code_input')), findsNothing);
      expect(
        find.byKey(const ValueKey('plugin_local_card_my_local_vod')),
        findsOneWidget,
      );
      expect(find.text('我的测试片源'), findsWidgets);
      expect(hub.localPlugins.length, 1);
    });

    testWidgets(
        'partial search failure displays soft dismissible notice bar with retry while keeping healthy results',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var failSecondary = true;
      final hub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'flaky_local') {
            if (failSecondary) {
              throw StateError('网络超时');
            }
            return const [
              MediaSearchItem(
                mediaId: 'remote_99',
                title: '星际迷航示例片',
                cover: '',
                remark: 'HD',
              ),
            ];
          }
          return const [
            MediaSearchItem(
              mediaId: 'bbb_demo',
              title: 'Big Buck Bunny 开源测试片',
              cover: '',
              remark: '第01集 · 1080P 正片',
            ),
          ];
        },
      );
      addTearDown(hub.dispose);

      await hub.importLocalPlugin(
        name: '波动片源',
        id: 'flaky_local',
        code:
            "globalThis.manifest = { id: 'flaky_local', name: '波动片源', version: '1.0.0', type: 'video' };\n"
            'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );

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

      await tester
          .tap(find.byKey(const ValueKey('plugin_open_global_search_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '星际',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Healthy source carousel renders normally; failing source shows sanitized error + per-source retry
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::flaky_local'),
        ),
        findsOneWidget,
      );

      // Retry single failed source after recovery without affecting healthy source
      failSecondary = false;
      await tester.tap(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::flaky_local'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('global_search_source_retry_local://custom::flaky_local'),
        ),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey(
            'global_search_card_local://custom::flaky_local::remote_99',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('global_search_card_::mock_vod_demo::bbb_demo'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'header Check Updates shows up-to-date toast when clean and subtle badge/dialog when updates exist',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var failCheck = true;
      var simulateUpdate = false;
      final hub = PluginHubController(
        onCheckUpdates: (_) async {
          if (failCheck) throw StateError('插件仓库不可用');
          if (!simulateUpdate) return const PluginUpdateCheckResult();
          return const PluginUpdateCheckResult(
            updates: [
              PluginUpdateItem(
                repoUrl: 'https://plugins.cadence.test/index.json',
                current: PluginManifest(
                  id: 'vod_x',
                  name: '精选测试源',
                  version: '1.0.0',
                  type: 'video',
                  repoUrl: 'https://plugins.cadence.test/index.json',
                ),
                latest: PluginManifest(
                  id: 'vod_x',
                  name: '精选测试源',
                  version: '2.0.0',
                  type: 'video',
                  repoUrl: 'https://plugins.cadence.test/index.json',
                ),
              ),
            ],
          );
        },
        onApplyUpdates: (update) async => update.latest,
      );
      addTearDown(hub.dispose);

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

      await tester.tap(find.byKey(const ValueKey('plugin_check_updates_btn')));
      await tester.pumpAndSettle();
      expect(find.text('插件仓库不可用'), findsOneWidget);

      // No updates -> quiet toast "已是最新"
      failCheck = false;
      await tester.tap(find.byKey(const ValueKey('plugin_check_updates_btn')));
      await tester.pumpAndSettle();
      expect(find.text('已是最新'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin_updates_badge')), findsNothing);

      // Now updates exist -> dialog opens with version diff and badge appears
      simulateUpdate = true;
      await tester.tap(find.byKey(const ValueKey('plugin_check_updates_btn')));
      await tester.pumpAndSettle();
      expect(find.text('扩展更新'), findsOneWidget);
      expect(find.text('v1.0.0 → v2.0.0'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin_updates_badge')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plugin_apply_updates_btn')));
      await tester.pumpAndSettle();
      expect(find.text('已更新 1 个扩展'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin_updates_badge')), findsNothing);
    });

    testWidgets('after rollback both update actions rescan other repositories',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const first = 'https://first.test/index.json';
      const second = 'https://second.test/index.json';
      final versions = {first: '1', second: '1'};
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final version = versions[options.uri.toString()]!;
        handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: '{"plugins":[{"id":"demo","name":"Demo","version":"$version",'
              '"type":"video","script_url":"demo.js"}]}',
        ));
      }));
      final service = PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = PluginHubController(
        repositoryService: service,
        readOnlyHttpClient: dio,
        onApplyUpdates: (item) =>
            service.updatePlugin(item.latest.id, repoUrl: item.repoUrl),
      );
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });
      await tester.runAsync(() async {
        await hub.subscribeRepository(first);
        await hub.subscribeRepository(second);
      });
      await tester.pumpWidget(MaterialApp(
        theme: buildCadenceLightTheme(SessionMode.solo),
        home: Scaffold(
          body: PluginHubPanel(pluginHub: hub, onPlayEpisode: (_, __) {}),
        ),
      ));
      final check = find.byKey(const ValueKey('plugin_check_updates_btn'));
      versions[first] = '2';
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.text('v1 → v2'), findsOneWidget);
      versions[first] = '1';
      await tester.tap(find.byKey(const ValueKey('plugin_apply_updates_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('不高于已安装版本'), findsOneWidget);
      expect(hub.availableUpdates, isEmpty);
      expect(find.text('所有扩展均为最新版本'), findsNothing);

      versions[second] = '3';
      await tester.tap(find.text('重新检查'));
      await tester.pumpAndSettle();
      expect(find.text('v1 → v3'), findsOneWidget);
      expect(hub.availableUpdates.single.repoUrl, second);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      versions[second] = '4';
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.text('v1 → v4'), findsOneWidget);
      expect(find.text('v1 → v3'), findsNothing);
    });

    testWidgets(
        'Import Local Plugin dialog blocks mismatched manifest.id and corrupted storage banner requires explicit reset',
        (tester) async {
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({
        'cadence_local_plugins_v1': '{invalid-json',
        'cadence_subscribed_plugin_repos_v1': '[invalid-json',
      });
      final repository = PluginRepositoryService(storage: MemoryStorage());
      addTearDown(repository.dispose);
      final hub = PluginHubController(repositoryService: repository);
      await hub.loadSavedRepositories();
      addTearDown(hub.dispose);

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

      // Corrupted storage banner is shown and raw key is preserved
      expect(
        find.byKey(const ValueKey('plugin_corrupted_storage_banner')),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_local_plugins_v1'), '{invalid-json');
      expect(prefs.getString('cadence_subscribed_plugin_repos_v1'), '[invalid-json');
      final subscribe = find.byKey(const ValueKey('plugin_open_subscribe_btn'));
      expect(tester.widget<FilledButton>(subscribe).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('plugin_reset_corrupted_repos_btn')));
      await tester.pumpAndSettle();
      expect(prefs.getString('cadence_subscribed_plugin_repos_v1'), isNull);
      expect(tester.widget<FilledButton>(subscribe).onPressed, isNotNull);
      expect(prefs.getString('cadence_local_plugins_v1'), '{invalid-json');

      // Explicit reset clears the banner
      await tester
          .tap(find.byKey(const ValueKey('plugin_reset_corrupted_storage_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_corrupted_storage_banner')),
        findsNothing,
      );

      // Mismatched manifest.id is rejected in Import Local Plugin dialog
      await tester
          .tap(find.byKey(const ValueKey('plugin_open_local_import_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_name_input')),
        '越权测试源',
      );
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_id_input')),
        'alias_id',
      );
      await tester.enterText(
        find.byKey(const ValueKey('local_plugin_code_input')),
        "globalThis.manifest = { id: 'real_target_id', name: '越权测试源', version: '1.0.0', type: 'video' };\n"
        'async function search(){} async function getDetail(){} async function getPlayUrl(){}',
      );
      await tester
          .tap(find.byKey(const ValueKey('local_plugin_import_submit_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('local_plugin_error_banner')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('local_plugin_error_banner')),
          matching: find.textContaining('real_target_id'),
        ),
        findsOneWidget,
      );
      expect(hub.localPlugins, isEmpty);
    });
  });
}
