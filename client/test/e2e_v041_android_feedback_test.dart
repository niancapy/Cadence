import 'dart:convert';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/update/app_update_service.dart';
import 'package:cadence_client/features/home/home_hub_page.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/settings/settings_hub_page.dart';
import 'package:cadence_client/features/settings/widgets/app_update_sheet.dart';
import 'package:cadence_client/main.dart' show CadenceApp, createPluginHub;
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/test_runtime.dart';
import 'features/test_helpers.dart';

const _fullRawUrl = DefaultExtensionRepos.fullCatalogUrl;
const _fullMirrorUrl =
    'https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/index.v2.json';
const _videoRawUrl = DefaultExtensionRepos.videoOnlyUrl;
const _currentVersion = 'v0.4.1';
const _releasePageUrl =
    'https://github.com/niancapy/Cadence/releases/tag/v0.5.0';
const _androidApkName = 'cadence-v0.5.0-android-universal.apk';
const _androidApkUrl =
    'https://github.com/niancapy/Cadence/releases/download/v0.5.0/$_androidApkName';
const _windowsZipName = 'cadence-v0.5.0-windows-x64.zip';
const _windowsZipUrl =
    'https://github.com/niancapy/Cadence/releases/download/v0.5.0/$_windowsZipName';

String _sha256Text(String value) => sha256.convert(utf8.encode(value)).toString();

Map<String, dynamic> _officialFullCatalogJson() => {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-keiyoushi',
        'name': 'Cadence Keiyoushi Converted Repo',
        'shortName': 'CADENCE',
        'website': 'https://github.com/niancapy/cadence-extensions',
      },
      'plugins': [
        {
          'schemaVersion': 2,
          'id': 'kei.zh.comic_a',
          'name': '官方漫源 A',
          'version': '1.0.0',
          'mediaType': 'comic',
          'lang': 'zh-Hans',
          'nsfw': false,
          'capabilities': ['popular', 'latest', 'search', 'detail', 'pages'],
          'scriptUrl': './plugins/kei.zh.comic_a.js',
          'sha256': _sha256Text('// comic a'),
        },
        {
          'schemaVersion': 2,
          'id': 'kei.zh.comic_b',
          'name': '官方漫源 B',
          'version': '1.0.0',
          'mediaType': 'comic',
          'lang': 'zh-Hant',
          'nsfw': false,
          'capabilities': ['popular', 'search', 'detail', 'pages'],
          'scriptUrl': './plugins/kei.zh.comic_b.js',
          'sha256': _sha256Text('// comic b'),
        },
        {
          'schemaVersion': 2,
          'id': 'kei.ja.nsfw_hidden',
          'name': '隐藏成人漫源',
          'version': '1.0.0',
          'mediaType': 'comic',
          'lang': 'ja',
          'nsfw': true,
          'capabilities': ['popular', 'search', 'detail', 'pages'],
          'scriptUrl': './plugins/kei.ja.nsfw_hidden.js',
          'sha256': _sha256Text('// comic nsfw'),
        },
        {
          'schemaVersion': 2,
          'id': 'vod.zh.site_a',
          'name': '官方影源 A',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
          'scriptUrl': './plugins/vod.zh.site_a.js',
          'sha256': _sha256Text('// vod a'),
        },
        {
          'schemaVersion': 2,
          'id': 'vod.zh.nsfw_hidden',
          'name': '隐藏成人影源',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': true,
          'capabilities': ['search', 'detail', 'streams'],
          'scriptUrl': './plugins/vod.zh.nsfw_hidden.js',
          'sha256': _sha256Text('// vod nsfw'),
        },
      ],
    };

Map<String, dynamic> _officialVideoOnlyJson() => {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-keiyoushi',
        'name': 'Cadence Keiyoushi Converted Repo',
        'shortName': 'CADENCE',
      },
      'plugins': [
        {
          'schemaVersion': 2,
          'id': 'vod.zh.site_a',
          'name': '官方影源 A',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
          'scriptUrl': './plugins/vod.zh.site_a.js',
          'sha256': _sha256Text('// vod a'),
        },
        {
          'schemaVersion': 2,
          'id': 'vod.zh.site_b',
          'name': '官方影源 B',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'capabilities': ['popular', 'search', 'detail', 'streams'],
          'scriptUrl': './plugins/vod.zh.site_b.js',
          'sha256': _sha256Text('// vod b'),
        },
      ],
    };

Dio _createReleaseUpdateDio() {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) {
      if (options.uri.toString() == AppConfig.githubReleasesLatestApiUrl) {
        handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data: jsonEncode({
            'tag_name': 'v0.5.0',
            'html_url': _releasePageUrl,
            'body': '修复表单裁切、内置源镜像与签名门禁',
            'assets': [
              {
                'name': _androidApkName,
                'size': 24 * 1024 * 1024,
                'browser_download_url': _androidApkUrl,
              },
              {
                'name': _windowsZipName,
                'size': 36 * 1024 * 1024,
                'browser_download_url': _windowsZipUrl,
              },
            ],
          }),
        ));
        return;
      }
      handler.reject(DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<String>(requestOptions: options, statusCode: 404),
      ));
    },
  ));
  return dio;
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _assertChipConstrainedAndEllipsized(
  WidgetTester tester, {
  required String repoUrl,
  required String expectedLabel,
}) {
  final chipFinder = find.byKey(ValueKey('store_repo_filter_$repoUrl'));
  expect(chipFinder, findsOneWidget, reason: 'missing chip for $repoUrl');
  final chipRect = tester.getRect(chipFinder);
  expect(
    chipRect.width,
    lessThanOrEqualTo(180.0 + 0.5),
    reason: 'chip width ${chipRect.width} exceeded maxWidth 180 for $repoUrl',
  );

  final textFinder = find.descendant(
    of: chipFinder,
    matching: find.text(expectedLabel),
  );
  expect(textFinder, findsOneWidget, reason: 'expected label "$expectedLabel"');
  final textWidget = tester.widget<Text>(textFinder);
  expect(textWidget.maxLines, 1);
  expect(textWidget.overflow, TextOverflow.ellipsis);
  expect(textWidget.softWrap, isFalse);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('v0.4.1 Android feedback end-to-end integration', () {
    testWidgets(
      '1. 390x844 sync server & nickname bottom sheet has zero top clipping and zero divider strike-through',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final dio = Dio();
        addTearDown(() => dio.close(force: true));

        await tester.pumpWidget(CadenceApp(
          enableDefaultRepoSeeding: false,
          player: FakePlayer(),
          pluginRepository:
              PluginRepositoryService(dio: dio, storage: MemoryStorage()),
        ));
        await tester.pumpAndSettle();

        // Open Rooms tab -> tap server status capsule -> bottom sheet opens.
        await tester.tap(find.text('房间'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home_sync_status_capsule')));
        await tester.pumpAndSettle();

        expect(find.text('同步服务器与昵称'), findsOneWidget);

        final sectionFinder = find.byType(AppleGroupedSection);
        expect(sectionFinder, findsOneWidget);
        final cardFinder = find.descendant(
          of: sectionFinder,
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.clipBehavior == Clip.antiAlias,
          ),
        );
        expect(cardFinder, findsOneWidget);
        final cardRect = tester.getRect(cardFinder);

        final dividerFinder = find.descendant(
          of: sectionFinder,
          matching: find.byType(AppleHairlineDivider),
        );
        expect(dividerFinder, findsOneWidget);
        final dividerRect = tester.getRect(dividerFinder);

        final firstLabelRect = tester.getRect(find.text('同步服务器地址'));
        final secondLabelRect = tester.getRect(find.text('默认昵称'));

        // First label must sit cleanly inside the top of the rounded card.
        expect(firstLabelRect.top, greaterThanOrEqualTo(cardRect.top + 4));
        // Second label must sit cleanly below the hairline divider (zero overlap).
        expect(secondLabelRect.top, greaterThanOrEqualTo(dividerRect.bottom + 4));

        // Verify inputs remain directly editable via their stable field keys.
        await tester.enterText(
          find.byKey(const ValueKey('sync_server_url_input')),
          'https://sync.example.com/cadence',
        );
        await tester.enterText(
          find.byKey(const ValueKey('sync_nickname_input')),
          '测试昵称',
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '2a. Settings shows $_currentVersion, checks update v0.5.0 on Android, matches APK and opens HTTPS URL via cadence/external_url',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        const channel = MethodChannel('cadence/external_url');
        final messenger = TestWidgetsFlutterBinding.ensureInitialized()
            .defaultBinaryMessenger;
        final openedUrls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openUrl');
          openedUrls.add(call.arguments as String);
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final dio = _createReleaseUpdateDio();
        final videoPrefs = VideoPreferencesController();
        final roomPrefs = RoomPreferencesController();
        addTearDown(() {
          dio.close(force: true);
          videoPrefs.dispose();
          roomPrefs.dispose();
        });

        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: SettingsHubPage(
              isDesktop: false,
              isCompactLandscape: false,
              deviceId: 'dev_android_e2e',
              gridDensity: CadenceGridDensity.comfortable,
              onGridDensityChanged: (_) {},
              videoPreferences: videoPrefs,
              comicPreferences: const ComicPreferences(),
              onComicPreferencesChanged: (_) {},
              onResetComicPreferences: () {},
              roomPreferences: roomPrefs,
              effectiveServerUrl: '',
              effectiveNickname: '测试',
              onOpenSyncConnectionDialog: () {},
              appUpdateService: AppUpdateService(dio: dio),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        expect(AppConfig.displayVersion, _currentVersion);
        expect(find.textContaining('Cadence $_currentVersion ·'), findsOneWidget);
        expect(find.textContaining('v0.3'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('settings_cat_about')));
        await tester.pumpAndSettle();
        expect(find.text(_currentVersion), findsOneWidget);
        expect(find.text('v0.3'), findsNothing);

        await tester.tap(find.text('检查更新'));
        await tester.pumpAndSettle();
        expect(find.byType(AppUpdateSheet), findsOneWidget);
        expect(find.text('$_currentVersion → v0.5.0'), findsOneWidget);
        expect(find.textContaining(_androidApkName), findsOneWidget);
        expect(find.textContaining(_windowsZipName), findsNothing);

        await tester.tap(find.text('前往下载安装包'));
        await tester.pumpAndSettle();
        expect(openedUrls, [_androidApkUrl]);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      '2b. Settings checks update v0.5.0 on Windows, matches ZIP and opens HTTPS URL via cadence/external_url',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        const channel = MethodChannel('cadence/external_url');
        final messenger = TestWidgetsFlutterBinding.ensureInitialized()
            .defaultBinaryMessenger;
        final openedUrls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openUrl');
          openedUrls.add(call.arguments as String);
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final dio = _createReleaseUpdateDio();
        final videoPrefs = VideoPreferencesController();
        final roomPrefs = RoomPreferencesController();
        addTearDown(() {
          dio.close(force: true);
          videoPrefs.dispose();
          roomPrefs.dispose();
        });

        await tester.pumpWidget(MaterialApp(
          theme: buildCadenceLightTheme(SessionMode.solo),
          home: Scaffold(
            body: SettingsHubPage(
              isDesktop: true,
              isCompactLandscape: false,
              deviceId: 'dev_windows_e2e',
              gridDensity: CadenceGridDensity.comfortable,
              onGridDensityChanged: (_) {},
              videoPreferences: videoPrefs,
              comicPreferences: const ComicPreferences(),
              onComicPreferencesChanged: (_) {},
              onResetComicPreferences: () {},
              roomPreferences: roomPrefs,
              effectiveServerUrl: '',
              effectiveNickname: '测试',
              onOpenSyncConnectionDialog: () {},
              appUpdateService: AppUpdateService(dio: dio),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('settings_cat_about')));
        await tester.pumpAndSettle();
        expect(find.text(_currentVersion), findsOneWidget);
        expect(find.text('v0.3'), findsNothing);

        await tester.tap(find.text('检查更新'));
        await tester.pumpAndSettle();
        expect(find.byType(AppUpdateSheet), findsOneWidget);
        expect(find.text('$_currentVersion → v0.5.0'), findsOneWidget);
        expect(find.textContaining(_windowsZipName), findsOneWidget);
        expect(find.textContaining(_androidApkName), findsNothing);

        await tester.tap(find.text('前往下载安装包'));
        await tester.pumpAndSettle();
        expect(openedUrls, [_windowsZipUrl]);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '3. Mainland 5G raw timeout falls back to jsDelivr via main.dart runDefaultRepoSeeding, backfills legacy video-only users with comics, constrains chips and never mislabels video repo as Keiyoushi',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final storage = MemoryStorage();
        final requestedUrls = <String>[];

        // Step A: Simulate legacy v0.4.0 user who only succeeded in subscribing
        // to `video-index.v2.json` (which upstream mislabeled as Keiyoushi).
        final legacyDio = Dio();
        addTearDown(() => legacyDio.close(force: true));
        legacyDio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.toString() == _videoRawUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_officialVideoOnlyJson()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.connectionTimeout,
            ));
          },
        ));
        await tester.runAsync(() async {
          final legacyService =
              PluginRepositoryService(dio: legacyDio, storage: storage);
          final legacyHub = createPluginHub(legacyService);
          await legacyHub.loadSavedRepositories();
          await legacyHub.subscribeRepository(_videoRawUrl);
          expect(legacyHub.repositories.map((r) => r.repoUrl), [_videoRawUrl]);
          expect(
            legacyHub.allPlugins.where((p) => p.type == 'comic'),
            isEmpty,
            reason: 'legacy state before upgrade has video-only plugins',
          );
          legacyHub.dispose();
          legacyService.dispose();

          // Mark only `videoOnlyUrl` as previously seeded (user never deleted full catalog).
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList(
            DefaultExtensionRepos.seededUrlsStorageKey,
            [_videoRawUrl],
          );
        });

        // Step B: Launch real CadenceApp where raw.githubusercontent.com times out
        // and cdn.jsdelivr.net serves the official full catalog (comics + videos).
        final upgradeDio = Dio();
        addTearDown(() => upgradeDio.close(force: true));
        upgradeDio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            requestedUrls.add(url);
            if (url == _fullRawUrl) {
              handler.reject(DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
              ));
              return;
            }
            if (url == _fullMirrorUrl) {
              handler.resolve(Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_officialFullCatalogJson()),
              ));
              return;
            }
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<String>(requestOptions: options, statusCode: 404),
            ));
          },
        ));

        await tester.pumpWidget(CadenceApp(
          enableDefaultRepoSeeding: true,
          player: FakePlayer(),
          pluginRepository:
              PluginRepositoryService(dio: upgradeDio, storage: storage),
        ));
        await tester.pumpAndSettle();

        final home = tester.widget<HomeHubPage>(find.byType(HomeHubPage));
        final hub = home.pluginHub!;

        // Verify main.dart wired runDefaultRepoSeeding and CDN fallback succeeded.
        expect(hub.defaultRepoSeedState, DefaultRepoSeedState.ready);
        expect(requestedUrls, [_fullRawUrl, _fullMirrorUrl]);
        expect(
          hub.repositories.map((r) => r.repoUrl),
          unorderedEquals([_fullRawUrl, _videoRawUrl]),
        );

        // Zero scripts auto-downloaded, NSFW hidden, comic sources backfilled!
        expect(hub.installedPlugins, isEmpty);
        expect(hub.showNsfw, isFalse);
        expect(
          hub.allPlugins
              .where(hub.isVisible)
              .where((p) => p.type == 'comic')
              .map((p) => p.id),
          unorderedEquals(['kei.zh.comic_a', 'kei.zh.comic_b']),
        );

        // Canonical naming: video-only repo is NEVER mislabeled as Keiyoushi.
        expect(
          hub.metadataForRepo(_videoRawUrl).displayName,
          'Cadence 官方影视仓（纯视频）',
        );
        expect(
          hub.metadataForRepo(_fullRawUrl).displayName,
          'Cadence 官方扩展仓（全量）',
        );

        // Navigate to 扩展 -> 扩展库 and verify chip constraints, fade & labels.
        await tester.tap(find.text('扩展'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin_tab_extensions')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('store_filter_chips_fade')),
          findsOneWidget,
        );
        expect(find.textContaining('Keiyoushi'), findsNothing);
        _assertChipConstrainedAndEllipsized(
          tester,
          repoUrl: _fullRawUrl,
          expectedLabel: '官方扩展仓 (3)',
        );
        _assertChipConstrainedAndEllipsized(
          tester,
          repoUrl: _videoRawUrl,
          expectedLabel: '官方影视仓 (2)',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
