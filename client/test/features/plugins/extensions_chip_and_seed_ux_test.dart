import 'dart:convert';

import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/extensions_tab_view.dart';
import 'package:cadence_client/features/plugins/widgets/sources_tab_view.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

const _fullRawUrl = DefaultExtensionRepos.fullCatalogUrl;
const _fullMirrorUrl =
    'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/index.v2.json';
const _videoRawUrl = DefaultExtensionRepos.videoOnlyUrl;
const _thirdPartyUrl = 'https://thirdparty.example/custom/index.v2.json';
const _validScript =
    'globalThis.manifest={schemaVersion:2,id:"kei.zh.demo",name:"演示漫画",version:"1.0.0",mediaType:"comic",lang:"zh-Hans",nsfw:false,capabilities:["search","detail","pages"]};'
    'async function search(){return[];}'
    'async function getDetail(){return{title:"",cover:"",chapters:[]};}'
    'async function getChapterPages(){return[];}';

String _sha256Text(String text) => sha256.convert(utf8.encode(text)).toString();

/// Counting storage wrapper to verify batch `readAllEnablements()` performs
/// zero `getString('plugin.enabled:*')` reads for fresh users.
class _CountingMemoryStorage extends MemoryStorage {
  final List<String> enablementGetStringKeys = <String>[];

  int get enablementGetStringCalls => enablementGetStringKeys.length;

  @override
  Future<String?> getString(String key) async {
    if (key.startsWith('plugin.enabled:')) {
      enablementGetStringKeys.add(key);
    }
    return super.getString(key);
  }
}

Map<String, dynamic> _buildFull1276Index({String? demoScriptSha}) {
  final plugins = <Map<String, dynamic>>[];
  final placeholderSha = _sha256Text('// placeholder');

  // 844 safe comics + 399 NSFW comics = 1,243 comics
  for (var i = 0; i < 844; i++) {
    final id = i == 0 ? 'kei.zh.demo' : 'kei.zh.safe_${i.toString().padLeft(4, '0')}';
    plugins.add({
      'schemaVersion': 2,
      'id': id,
      'name': i == 0 ? '演示漫画' : '漫源 $i',
      'version': '1.0.0',
      'mediaType': 'comic',
      'lang': 'zh-Hans',
      'nsfw': false,
      'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
      'scriptUrl': './plugins/$id.js',
      'sha256': i == 0 && demoScriptSha != null ? demoScriptSha : placeholderSha,
    });
  }
  for (var i = 0; i < 399; i++) {
    final id = 'kei.ja.nsfw_${i.toString().padLeft(4, '0')}';
    plugins.add({
      'schemaVersion': 2,
      'id': id,
      'name': '成人漫源 $i',
      'version': '1.0.0',
      'mediaType': 'comic',
      'lang': 'ja',
      'nsfw': true,
      'capabilities': ['popular', 'search', 'detail', 'pages'],
      'scriptUrl': './plugins/$id.js',
      'sha256': placeholderSha,
    });
  }

  // 32 safe videos + 1 NSFW video = 33 videos
  for (var i = 0; i < 32; i++) {
    final id = 'vod.zh.safe_${i.toString().padLeft(2, '0')}';
    plugins.add({
      'schemaVersion': 2,
      'id': id,
      'name': '影源 $i',
      'version': '1.0.0',
      'mediaType': 'video',
      'lang': 'zh',
      'nsfw': false,
      'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
      'scriptUrl': './plugins/$id.js',
      'sha256': placeholderSha,
    });
  }
  plugins.add({
    'schemaVersion': 2,
    'id': 'vod.zh.ckzy',
    'name': '隐藏影源',
    'version': '1.0.0',
    'mediaType': 'video',
    'lang': 'zh',
    'nsfw': true,
    'capabilities': ['search', 'detail', 'streams'],
    'scriptUrl': './plugins/vod.zh.ckzy.js',
    'sha256': placeholderSha,
  });

  return {
    'schemaVersion': 2,
    'repo': {
      'id': 'cadence-keiyoushi',
      'name': 'Cadence Keiyoushi Converted Repo',
      'shortName': 'CADENCE',
      'website': 'https://github.com/niancapy/cadence-extensions',
    },
    'plugins': plugins,
  };
}

Map<String, dynamic> _buildVideoOnly32Index() => {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-keiyoushi',
        'name': 'Cadence Keiyoushi Converted Repo',
        'shortName': 'CADENCE',
      },
      'plugins': [
        for (var i = 0; i < 32; i++)
          {
            'schemaVersion': 2,
            'id': 'vod.zh.safe_${i.toString().padLeft(2, '0')}',
            'name': '影视源 $i',
            'version': '1.0.0',
            'mediaType': 'video',
            'lang': 'zh',
            'nsfw': false,
            'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
            'scriptUrl': './plugins/vod.zh.safe_${i.toString().padLeft(2, '0')}.js',
            'sha256': _sha256Text('// vod $i'),
          },
      ],
    };

PluginHubController _wiredHub(PluginRepositoryService service) =>
    PluginHubController(
      repositoryService: service,
      onPluginToggle: (plugin, enabled) => service.setPluginEnabled(
        plugin.id,
        enabled,
        repoUrl: plugin.repoUrl,
      ),
      onListCatalogPlugins: service.listCatalogPlugins,
      onListInstalledPlugins: service.listInstalledPlugins,
      onListRepoMetadata: service.listRepositoryMetadata,
      onInstallPlugin: (p) =>
          service.installPlugin(repoUrl: p.repoUrl, pluginId: p.id),
      onUninstallPlugin: (p) =>
          service.uninstallPlugin(repoUrl: p.repoUrl, pluginId: p.id),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CDN mirror fallback, SHA-256 tamper rejection & third-party isolation',
      () {
    test(
        'falls back from raw.githubusercontent.com timeout to jsDelivr for 1,276 index & Spec v2 scripts while keeping logical repoUrl unchanged and 0 enablement getString reads',
        () async {
      final validSha = _sha256Text(_validScript);
      final fullPayload = jsonEncode(_buildFull1276Index(demoScriptSha: validSha));
      final requestedUrls = <String>[];
      const rawScriptUrl =
          'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/plugins/kei.zh.demo.js';
      const mirrorScriptUrl =
          'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/plugins/kei.zh.demo.js';

      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        requestedUrls.add(url);
        if (url == _fullRawUrl) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
            error: 'Simulated China 5G timeout on raw.githubusercontent.com',
          ));
          return;
        }
        if (url == _fullMirrorUrl) {
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: fullPayload,
          ));
          return;
        }
        if (url == rawScriptUrl) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
            error: 'Simulated timeout on raw script',
          ));
          return;
        }
        if (url == mirrorScriptUrl) {
          handler.resolve(Response<List<int>>(
            requestOptions: options,
            statusCode: 200,
            data: utf8.encode(_validScript),
          ));
          return;
        }
        handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response<void>(requestOptions: options, statusCode: 404),
        ));
      }));

      final storage = _CountingMemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _wiredHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      final report = await hub.runDefaultRepoSeeding();

      expect(report.hasFailures, isFalse);
      expect(report.subscribedUrls, [_fullRawUrl]);
      expect(hub.defaultRepoSeedState, DefaultRepoSeedState.ready);

      // Transparent fallback: raw failed -> jsDelivr succeeded; 0 script downloads during subscribe.
      expect(requestedUrls, [_fullRawUrl, _fullMirrorUrl]);

      // Logical repoUrl key remains canonical raw.githubusercontent.com URL.
      expect(hub.repositories.single.repoUrl, _fullRawUrl);
      expect(hub.catalogPlugins, hasLength(1276));
      expect(hub.installedPlugins, isEmpty);

      // NSFW strictly hidden: 844 safe comics + 32 safe videos = 876 visible.
      expect(hub.showNsfw, isFalse);
      final visible = hub.catalogPlugins.where(hub.isVisible).toList();
      expect(visible.where((p) => p.type == 'comic'), hasLength(844));
      expect(visible.where((p) => p.type == 'video'), hasLength(32));
      expect(hub.metadataForRepo(_fullRawUrl).pluginCount, 876);

      // Batch readAllEnablements(): fresh user incurs ZERO `plugin.enabled:*` getString calls
      // across all 1,276 plugins (eliminating 1,276 serial DataStore reads!).
      expect(storage.enablementGetStringCalls, 0);

      // Cold restart with 1,276 stored plugins still incurs 0 enablement getString calls.
      final hub2 = _wiredHub(service);
      addTearDown(hub2.dispose);
      await hub2.loadSavedRepositories();
      expect(storage.enablementGetStringCalls, 0);

      // Spec v2 script download also transparently falls back raw -> jsDelivr and validates SHA-256.
      requestedUrls.clear();
      final downloaded = await service.downloadPluginScriptForTest(
        repoUrl: _fullRawUrl,
        pluginId: 'kei.zh.demo',
      );
      expect(requestedUrls, [rawScriptUrl, mirrorScriptUrl]);
      expect(downloaded, _validScript);
    });

    test(
        'rejects mirror script tampered by 1 byte via SHA-256 with zero disk writes',
        () async {
      final validSha = _sha256Text(_validScript);
      final fullPayload = jsonEncode(_buildFull1276Index(demoScriptSha: validSha));
      final tamperedBytes = List<int>.from(utf8.encode(_validScript));
      tamperedBytes[tamperedBytes.length - 1] ^= 0x01; // flip 1 bit / alter 1 byte

      final requestedUrls = <String>[];
      const rawScriptUrl =
          'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/plugins/kei.zh.demo.js';
      const mirrorScriptUrl =
          'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/plugins/kei.zh.demo.js';

      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        requestedUrls.add(url);
        if (url == _fullRawUrl) {
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: fullPayload,
          ));
          return;
        }
        if (url == rawScriptUrl) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: 'Primary unreachable',
          ));
          return;
        }
        if (url == mirrorScriptUrl) {
          handler.resolve(Response<List<int>>(
            requestOptions: options,
            statusCode: 200,
            data: tamperedBytes,
          ));
          return;
        }
        handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        ));
      }));

      final storage = _CountingMemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      addTearDown(() {
        service.dispose();
        dio.close(force: true);
      });

      await service.subscribe(_fullRawUrl);
      requestedUrls.clear();

      await expectLater(
        () => service.installPlugin(
          repoUrl: _fullRawUrl,
          pluginId: 'kei.zh.demo',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );
      expect(requestedUrls, [rawScriptUrl, mirrorScriptUrl]);
      // Zero script cache written & plugin remains uninstalled.
      expect(
        storage.values.keys.where((k) => k.startsWith('plugin.script:')),
        isEmpty,
      );
      expect(
        await service.isPluginInstalled(_fullRawUrl, 'kei.zh.demo'),
        isFalse,
      );
    });

    test(
        'never rewrites third-party repo URLs and never falls back on 4xx client errors',
        () async {
      final requestedUrls = <String>[];
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        requestedUrls.add(url);
        if (url == _thirdPartyUrl) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
            error: 'Third-party timeout',
          ));
          return;
        }
        if (url == _fullRawUrl) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response<String>(
              requestOptions: options,
              statusCode: 404,
              data: 'Not found',
            ),
          ));
          return;
        }
        handler.reject(DioException(requestOptions: options));
      }));

      final service =
          PluginRepositoryService(dio: dio, storage: MemoryStorage());
      addTearDown(() {
        service.dispose();
        dio.close(force: true);
      });

      await expectLater(
        () => service.subscribe(_thirdPartyUrl),
        throwsA(isA<DioException>()),
      );
      expect(requestedUrls, [_thirdPartyUrl]);

      // HTTP 404 on official raw must NOT fallback to mirror (only network/5xx).
      requestedUrls.clear();
      await expectLater(
        () => service.subscribe(_fullRawUrl),
        throwsA(isA<DioException>()),
      );
      expect(requestedUrls, [_fullRawUrl]);
    });

    test(
        'readAllEnablements reads only persisted override keys instead of all 1,276 plugins',
        () async {
      final storage = _CountingMemoryStorage();
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data: jsonEncode(_buildFull1276Index()),
        ));
      }));
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _wiredHub(service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      await hub.subscribeRepository(_fullRawUrl);
      expect(storage.enablementGetStringCalls, 0);

      // Disable 2 plugins out of 1,276 -> cold restart reads ONLY 2 keys!
      final p0 = hub.catalogPlugins.firstWhere((p) => p.id == 'kei.zh.demo');
      final p1 = hub.catalogPlugins.firstWhere((p) => p.id == 'vod.zh.safe_00');
      await hub.setPluginEnabled(p0, false);
      await hub.setPluginEnabled(p1, false);

      storage.enablementGetStringKeys.clear();
      final hub2 = _wiredHub(service);
      addTearDown(hub2.dispose);
      await hub2.loadSavedRepositories();

      expect(storage.enablementGetStringCalls, 2);
      expect(hub2.isPluginEnabled(p0), isFalse);
      expect(hub2.isPluginEnabled(p1), isFalse);
      expect(
        hub2.isPluginEnabled(
          hub2.catalogPlugins.firstWhere((p) => p.id == 'vod.zh.safe_01'),
        ),
        isTrue,
      );
    });
  });

  group('Screenshot 2 regression: chip ellipsis, naming & seed retry/restore UX',
      () {
    testWidgets(
        'single video-only repo never shows Keiyoushi and 390dp chip bar enforces maxWidth 180 + ellipsis with 0 overflow',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const longThirdPartyUrl =
          'https://very-long-third-party-repo.example/index.v2.json';
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        if (url == _videoRawUrl) {
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_buildVideoOnly32Index()),
          ));
          return;
        }
        if (url == longThirdPartyUrl) {
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'schemaVersion': 2,
              'repo': {
                'id': 'super-long',
                'name':
                    'Super Extremely Long Community Repository Name That Would Clip Hard',
              },
              'plugins': [
                {
                  'schemaVersion': 2,
                  'id': 'third.zh.one',
                  'name': '第三方测试源',
                  'version': '1.0.0',
                  'mediaType': 'video',
                  'lang': 'zh',
                  'nsfw': false,
                  'capabilities': ['search', 'detail', 'streams'],
                  'scriptUrl': './plugins/third.zh.one.js',
                  'sha256': _sha256Text('// third'),
                },
              ],
            }),
          ));
          return;
        }
        handler.reject(DioException(requestOptions: options));
      }));

      final service =
          PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = _wiredHub(service);
      final filterCtrl = TextEditingController();
      final filterFocus = FocusNode();
      addTearDown(() {
        filterCtrl.dispose();
        filterFocus.dispose();
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_videoRawUrl);
        await hub.subscribeRepository(longThirdPartyUrl);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: ExtensionsTabView(
              pluginHub: hub,
              sidePad: 16,
              filterController: filterCtrl,
              filterFocusNode: filterFocus,
              onSelectExtension: (_) {},
              onBrowseExtension: (_) {},
              onOpenLanguageFilter: () {},
              onOpenRepos: () {},
              onOpenAddSubscription: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Video-only official repo chip shows 「官方影视仓 (32)」, NEVER Keiyoushi!
      expect(find.textContaining('Keiyoushi'), findsNothing);
      final videoChipFinder =
          find.byKey(const ValueKey('store_repo_filter_$_videoRawUrl'));
      expect(videoChipFinder, findsOneWidget);
      final videoChipText = tester.widget<Text>(
        find.descendant(of: videoChipFinder, matching: find.byType(Text)),
      );
      expect(videoChipText.data, '官方影视仓 (32)');
      expect(videoChipText.maxLines, 1);
      expect(videoChipText.overflow, TextOverflow.ellipsis);
      expect(tester.getSize(videoChipFinder).width, lessThanOrEqualTo(180));

      // Long third-party repo chip is strictly capped at <= 180dp with ellipsis.
      final longChipFinder =
          find.byKey(const ValueKey('store_repo_filter_$longThirdPartyUrl'));
      expect(longChipFinder, findsOneWidget);
      final longChipText = tester.widget<Text>(
        find.descendant(of: longChipFinder, matching: find.byType(Text)),
      );
      expect(longChipText.maxLines, 1);
      expect(longChipText.overflow, TextOverflow.ellipsis);
      expect(tester.getSize(longChipFinder).width, lessThanOrEqualTo(180));

      // Right-side fade ShaderMask exists and maintains clean spacing from count label.
      final fadeFinder = find.byKey(const ValueKey('store_filter_chips_fade'));
      final countFinder = find.byKey(const ValueKey('store_filtered_count'));
      expect(fadeFinder, findsOneWidget);
      expect(countFinder, findsOneWidget);
      expect(
        tester.getRect(countFinder).left,
        greaterThanOrEqualTo(tester.getRect(fadeFinder).right + 7.5),
      );
    });

    testWidgets(
        'offline seed shows retry banner, one-tap retry loads 844 comics + 32 videos, SourcesTabView shows ready counts, and ExtensionReposPanel restores deleted official repo',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var isOffline = true;
      final fullPayload = jsonEncode(_buildFull1276Index());
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        if (isOffline) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: 'Offline',
          ));
          return;
        }
        if (url == _fullRawUrl || url == _fullMirrorUrl) {
          handler.resolve(Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: fullPayload,
          ));
          return;
        }
        handler.reject(DioException(requestOptions: options));
      }));

      final storage = _CountingMemoryStorage();
      final service = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _wiredHub(service);
      final filterCtrl = TextEditingController();
      final filterFocus = FocusNode();
      addTearDown(() {
        filterCtrl.dispose();
        filterFocus.dispose();
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      // Step 1: Offline seed -> state becomes failed and ExtensionsTabView renders retry banner.
      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await hub.runDefaultRepoSeeding();
      });
      expect(hub.defaultRepoSeedState.isFailed, isTrue);
      expect(hub.repositories, isEmpty);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: ExtensionsTabView(
              pluginHub: hub,
              sidePad: 16,
              filterController: filterCtrl,
              filterFocusNode: filterFocus,
              onSelectExtension: (_) {},
              onBrowseExtension: (_) {},
              onOpenLanguageFilter: () {},
              onOpenRepos: () {},
              onOpenAddSubscription: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('extensions_seed_failed_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('extensions_seed_retry_btn')),
        findsOneWidget,
      );

      // ExtensionReposPanel also exposes the official seed failure banner & retry button.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: ExtensionReposPanel(
              pluginHub: hub,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('extension_repos_seed_failed_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('extension_repos_seed_retry_btn')),
        findsOneWidget,
      );

      // Return to ExtensionsTabView, come back online and tap「立即重试」-> loads all 844 comics + 32 videos.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: ExtensionsTabView(
              pluginHub: hub,
              sidePad: 16,
              filterController: filterCtrl,
              filterFocusNode: filterFocus,
              onSelectExtension: (_) {},
              onBrowseExtension: (_) {},
              onOpenLanguageFilter: () {},
              onOpenRepos: () {},
              onOpenAddSubscription: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      isOffline = false;
      await tester.tap(find.byKey(const ValueKey('extensions_seed_retry_btn')));
      await tester.pumpAndSettle();

      expect(hub.defaultRepoSeedState.isReady, isTrue);
      expect(
        find.byKey(const ValueKey('extensions_seed_failed_banner')),
        findsNothing,
      );
      expect(hub.isOfficialRepoSubscribed, isTrue);
      expect(hub.metadataForRepo(_fullRawUrl).pluginCount, 876);

      // Official repo chip shows 「官方扩展仓 (876)」.
      final officialChip =
          find.byKey(const ValueKey('store_repo_filter_$_fullRawUrl'));
      expect(officialChip, findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: officialChip, matching: find.byType(Text)),
            )
            .data,
        '官方扩展仓 (876)',
      );

      // Step 3: SourcesTabView empty state clearly shows ready counts when 0 installed.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: SourcesTabView(
              pluginHub: hub,
              sidePad: 16,
              onBrowsePopular: (_) {},
              onBrowseLatest: (_) {},
              onOpenDetails: (_) {},
              onOpenLanguageFilter: () {},
              onOpenExtensionsTab: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('官方扩展仓已就绪（含 844 个漫画源、32 个影视源），前往扩展库一键按需安装'),
        findsOneWidget,
      );

      // Step 4: User deletes official repo -> cold restart does NOT bounce back,
      // and ExtensionReposPanel offers「一键恢复官方扩展仓」to restore it on demand.
      await tester.runAsync(() => hub.removeRepository(_fullRawUrl));
      expect(hub.isOfficialRepoSubscribed, isFalse);

      await tester.runAsync(() => hub.runDefaultRepoSeeding());
      expect(hub.isOfficialRepoSubscribed, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: ExtensionReposPanel(
              pluginHub: hub,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('extension_repos_restore_official_btn')),
        findsOneWidget,
      );
      expect(find.text('一键恢复官方扩展仓'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('extension_repos_restore_official_btn')),
      );
      await tester.pumpAndSettle();

      expect(hub.isOfficialRepoSubscribed, isTrue);
      expect(hub.defaultRepoSeedState.isReady, isTrue);
      expect(
        find.byKey(const ValueKey('extension_repos_restore_official_btn')),
        findsNothing,
      );
      expect(find.textContaining('已恢复官方扩展仓，索引到 876 个可见扩展'), findsOneWidget);
    });
  });
}
