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

class _InMemoryPrefsAsync extends Fake implements SharedPreferencesAsync {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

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
      final storage = _InMemoryPrefsAsync();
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

      final storage = _InMemoryPrefsAsync();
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
      expect(find.text('订阅成功，已加载 2 个片源'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin_repo_card_$repoUrl')),
        findsOneWidget,
      );
      expect(find.text('plugins.cadence.test'), findsOneWidget);
      expect(find.text('通用影视模板源'), findsWidgets);
      expect(hub.repositories.length, 1);
      expect(hub.repositories.first.plugins.length, 2);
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
      final storage = _InMemoryPrefsAsync();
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

      // Unmatched keyword renders clean empty search state
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        '不存在的剧集XYZ',
      );
      await tester.tap(find.byKey(const ValueKey('plugin_hub_search_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_hub_empty_search')),
        findsOneWidget,
      );
      expect(find.text('未搜索到匹配影片'), findsOneWidget);

      // Search Big Buck Bunny -> open detail -> switch play line -> tap episode
      await tester.enterText(
        find.byKey(const ValueKey('plugin_hub_search_input')),
        'Big Buck',
      );
      await tester.tap(find.byKey(const ValueKey('plugin_hub_search_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_search_hit_bbb_demo')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('plugin_search_hit_bbb_demo')),
      );
      await tester.tap(find.byKey(const ValueKey('plugin_search_hit_bbb_demo')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin_hub_detail_panel')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('plugin_detail_line_1')),
      );
      await tester.tap(find.byKey(const ValueKey('plugin_detail_line_1')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('plugin_detail_ep_bbb_backup_720p')),
      );
      await tester
          .tap(find.byKey(const ValueKey('plugin_detail_ep_bbb_backup_720p')));
      await tester.pumpAndSettle();

      expect(playedDescriptor, isNotNull);
      expect(playedDescriptor!.pluginId, 'mock_vod_demo');
      expect(playedDescriptor!.mediaId, 'bbb_demo');
      expect(playedDescriptor!.lineIndex, 1);
      expect(playedDescriptor!.epId, 'bbb_backup_720p');
      expect(playedLines, isNotNull);
      expect(playedLines!.length, 2);
    });
  });
}
