import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/platform/site_webview_bridge.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_library.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/features/plugins/widgets/site_challenge_banner.dart';
import 'package:cadence_client/features/plugins/widgets/source_settings_sheet.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/plugin/image_fixture.dart';
import 'core/plugin/test_runtime.dart';

const _repoUrl = 'https://repo.zh.test/index.v2.json';
const _primaryBase = 'https://primary.zh.test';
const _mirrorBase = 'https://mirror.zh.test';
const _nsfwBase = 'https://nsfw.zh.test';

String _sha256Of(String text) => sha256.convert(utf8.encode(text)).toString();

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    darkTheme: buildCadenceDarkTheme(SessionMode.solo),
    home: child,
  );
}

Dio _loopbackDio(String loopbackBase) {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    final uri = options.uri;
    if (const {'repo.zh.test', 'primary.zh.test', 'mirror.zh.test', 'nsfw.zh.test'}
        .contains(uri.host)) {
      options.headers['x-routed-host'] = uri.host;
      options.path = options.path
          .replaceFirst('https://repo.zh.test', loopbackBase)
          .replaceFirst('https://primary.zh.test', loopbackBase)
          .replaceFirst('https://mirror.zh.test', loopbackBase)
          .replaceFirst('https://nsfw.zh.test', loopbackBase);
    }
    handler.next(options);
  }));
  return dio;
}

String _buildDemoScript(Map<String, dynamic> manifest) {
  return '''
globalThis.manifest = ${jsonEncode(manifest)};
globalThis.getLatest = async (page = 1) => {
  const quality = (await cadence.prefs.get('quality')) || 'sd';
  const showPaid = (await cadence.prefs.get('show_paid')) ? '1' : '0';
  const res = await cadence.http.get(
    cadence.source.baseUrl + '/latest?page=' + page + '&quality=' + quality + '&showPaid=' + showPaid
  );
  if (res.status === 403) throw cadence.error('challengeRequired', '站点需要安全验证');
  return JSON.parse(res.body);
};
globalThis.search = async (query, page = 1) => {
  const res = await cadence.http.get(
    cadence.source.baseUrl + '/search?q=' + encodeURIComponent(query) + '&page=' + page
  );
  return JSON.parse(res.body);
};
globalThis.getDetail = async (id) => {
  const res = await cadence.http.get(cadence.source.baseUrl + '/detail/' + id);
  return JSON.parse(res.body);
};
globalThis.getChapterPages = async (comicId, chapterId) => {
  if (chapterId === 'ch_locked') {
    throw cadence.error('lockedChapter', 'VIP 付费章节，无法跳过锁章');
  }
  const pages = [];
  for (let i = 0; i < 60; i++) {
    pages.push({ index: i, lazy: true, pageToken: 'tok_' + i });
  }
  return { pages };
};
globalThis.resolvePageUrl = async (comicId, chapterId, token) => {
  const res = await cadence.http.get(
    cadence.source.baseUrl + '/resolve?chapter=' + chapterId + '&token=' + token
  );
  const data = JSON.parse(res.body);
  return { url: data.url, headers: { 'Referer': cadence.source.baseUrl + '/' } };
};
''';
}

String _buildNsfwScript(Map<String, dynamic> manifest) {
  return '''
globalThis.manifest = ${jsonEncode(manifest)};
globalThis.getPopular = async () => ({ items: [{ mediaId: 'n1', title: '成人示例', cover: '' }], hasNextPage: false });
globalThis.search = async () => ({ items: [], hasNextPage: false });
globalThis.getDetail = async () => ({ title: '成人示例', cover: '', chapters: [{ index: 0, chapter_id: 'c1', title: '第一话' }] });
globalThis.getChapterPages = async () => ({ pages: [{ index: 0, url: '$_nsfwBase/img/0.png' }] });
''';
}

class _LoopbackHttpOverrides extends HttpOverrides {}

Future<T> _runInRealZone<T>(Future<T> Function() action) {
  final completer = Completer<T>();
  Zone.root.run(() {
    action().then(completer.complete, onError: completer.completeError);
  });
  return completer.future;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 80,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    await tester.pump();
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  await tester.pump();
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'route_b_zh_e2e'));

  testWidgets(
    'Route B Chinese manga end-to-end wiring: subscribe, settings/mirror, capability tabs & verified badge, challenge WebView recovery, lazy 60-page decode & lockedChapter, uninstall & NSFW cascade cleanup',
    (tester) async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = _LoopbackHttpOverrides();
      addTearDown(() => HttpOverrides.global = previousOverrides);
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({});
      final pngFixture = await tester.runAsync(() => imageFixture(4, 6));
      expect(pngFixture, isNotNull);
      final pngBytes = pngFixture!.png;

      final demoManifest = <String, dynamic>{
        'schemaVersion': 2,
        'id': 'kei.zh-hans.route_b_demo',
        'name': '路线B演练源',
        'mediaType': 'comic',
        'version': '2.1.0',
        'lang': 'zh-Hans',
        'nsfw': false,
        'contentWarning': 'safe',
        'baseUrl': _primaryBase,
        'mirrors': [_mirrorBase],
        'capabilities': ['latest', 'search', 'detail', 'pages', 'lazyPages'],
        'verified': {
          'at': '2026-12-28T00:00:00Z',
          'stage': 'first_image',
          'region': 'CN',
        },
        'preferences': [
          {
            'key': 'quality',
            'type': 'select',
            'label': '画质档位',
            'defaultValue': 'sd',
            'options': [
              {'value': 'sd', 'label': '标清省流'},
              {'value': 'hd', 'label': '高清原图'},
            ],
          },
          {
            'key': 'show_paid',
            'type': 'switch',
            'label': '显示付费章节',
            'defaultValue': false,
          },
        ],
      };
      final nsfwManifest = <String, dynamic>{
        'schemaVersion': 2,
        'id': 'kei.zh.route_b_nsfw',
        'name': '成人演练源',
        'mediaType': 'comic',
        'version': '2.1.0',
        'lang': 'zh',
        'nsfw': true,
        'contentWarning': 'nsfw',
        'baseUrl': _nsfwBase,
        'capabilities': ['popular', 'search', 'detail', 'pages'],
        'preferences': [
          {
            'key': 'line',
            'type': 'text',
            'label': '线路标识',
            'defaultValue': 'default',
          },
        ],
      };

      final demoScript = _buildDemoScript(demoManifest);
      final nsfwScript = _buildNsfwScript(nsfwManifest);
      final demoSha = _sha256Of(demoScript);
      final nsfwSha = _sha256Of(nsfwScript);

      final indexPayload = jsonEncode({
        'schemaVersion': 2,
        'repo': {
          'id': 'cadence-zh-test',
          'name': 'Cadence 官方扩展仓',
          'updatedAt': '2026-12-28T00:00:00Z',
        },
        'plugins': [
          {
            ...demoManifest,
            'sha256': demoSha,
            'scriptUrl': './plugins/kei.zh-hans.route_b_demo.js',
          },
          {
            ...nsfwManifest,
            'sha256': nsfwSha,
            'scriptUrl': './plugins/kei.zh.route_b_nsfw.js',
          },
        ],
      });

      final fetchedScripts = <String>[];
      final latestRequests = <(String host, Uri uri)>[];
      final resolvedTokens = <String>[];
      final imageRequests = <String>[];
      var challengeActive = true;

      final server = await tester.runAsync(() async {
        final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        s.listen((request) async {
          final host = request.headers.value('x-routed-host') ?? '';
          final uri = request.uri;
          final res = request.response;
          if (uri.path == '/index.v2.json') {
            res.headers.contentType = ContentType.json;
            res.write(indexPayload);
          } else if (uri.path == '/plugins/kei.zh-hans.route_b_demo.js') {
            fetchedScripts.add(uri.path);
            res.write(demoScript);
          } else if (uri.path == '/plugins/kei.zh.route_b_nsfw.js') {
            fetchedScripts.add(uri.path);
            res.write(nsfwScript);
          } else if (uri.path == '/latest') {
            latestRequests.add((host, uri));
            if (challengeActive) {
              res.statusCode = 403;
              res.headers.set('cf-mitigated', 'challenge');
              res.write('<html>Just a moment...</html>');
            } else {
              res.headers.contentType = ContentType.json;
              res.write(jsonEncode({
                'items': [
                  {'mediaId': 'book_1', 'title': '过盾后漫画', 'cover': ''},
                ],
                'hasNextPage': false,
              }));
            }
          } else if (uri.path == '/resolve') {
            final token = uri.queryParameters['token'] ?? '';
            resolvedTokens.add(token);
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({
              'url': 'https://$host/img/$token.png',
            }));
          } else if (uri.path.startsWith('/img/')) {
            imageRequests.add('$host${uri.path}');
            res.headers.contentType = ContentType('image', 'png');
            res.add(pngBytes);
          } else {
            res.statusCode = 404;
            res.write('not found');
          }
          await res.close();
        });
        return s;
      });
      expect(server, isNotNull);
      addTearDown(() => server!.close(force: true));
      final loopbackBase = 'http://127.0.0.1:${server!.port}';

      final dio = _loopbackDio(loopbackBase);
      final imageDio = _loopbackDio(loopbackBase);
      resetPluginImageClient(imageDio);
      addTearDown(() {
        resetPluginImageClient();
        dio.close(force: true);
        imageDio.close(force: true);
      });

      final webViewCalls = <(String method, Map<String, dynamic> args)>[];
      final webViewBridge = SiteWebViewBridge(
        delegate: (method, args) async {
          webViewCalls.add((method, Map<String, dynamic>.from(args)));
          if (method == 'openSiteSession') {
            challengeActive = false;
            return {'status': 'completed'};
          }
          return {'status': 'completed'};
        },
      );

      final storage = MemoryStorage();
      final prefs = await SharedPreferences.getInstance();
      final settingsStore = PluginSourceSettingsStore(prefs, storage: storage);
      final repository = PluginRepositoryService(
        dio: dio,
        storage: storage,
        settingsStore: settingsStore,
        siteWebViewBridge: webViewBridge,
      );
      addTearDown(repository.dispose);

      final localComic = createLocalComic(repository);
      addTearDown(localComic.dispose);

      final hub = createPluginHub(
        repository,
        localComic: localComic,
        sourceSettingsStore: repository.settingsStore,
        cookieJar: repository.cookieJar,
        siteWebViewBridge: repository.siteWebViewBridge,
      );
      addTearDown(hub.dispose);

      // Widget-bound hub forwarding real QuickJS browse calls to Zone.root so
      // QuickJsRuntime2 ReceivePorts run on the real event loop inside testWidgets.
      final uiHub = PluginHubController(
        repositoryService: repository,
        sourceSettingsStore: repository.settingsStore,
        cookieJar: repository.cookieJar,
        siteWebViewBridge: repository.siteWebViewBridge,
        onListCatalogPlugins: repository.listCatalogPlugins,
        onListInstalledPlugins: repository.listInstalledPlugins,
        onBrowseLatest: (plugin, {int page = 1, cancelToken}) => _runInRealZone(
          () => repository.browseLatest(
            repoUrl: plugin.repoUrl,
            pluginId: plugin.id,
            page: page,
            cancelToken: cancelToken,
          ),
        ),
        onSearchPluginPage: (plugin, keyword, {int page = 1, cancelToken}) =>
            _runInRealZone(
          () => repository.searchPluginPage(
            repoUrl: plugin.repoUrl,
            pluginId: plugin.id,
            keyword: keyword,
            page: page,
            cancelToken: cancelToken,
          ),
        ),
      );
      addTearDown(uiHub.dispose);

      // 1. Subscribe Chinese-only index -> zero scripts fetched -> install safe source
      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        final subscribed = await hub.subscribeRepository(_repoUrl);
        expect(subscribed, hasLength(2));
      });
      expect(fetchedScripts, isEmpty);
      expect(hub.catalogPlugins.where(hub.isVisible), hasLength(1));

      final demoPlugin = hub.catalogPlugins
          .singleWhere((p) => p.id == 'kei.zh-hans.route_b_demo');
      expect(demoPlugin.verified?.stage, 'first_image');

      await tester.runAsync(() => hub.installPlugin(demoPlugin));
      expect(fetchedScripts, ['/plugins/kei.zh-hans.route_b_demo.js']);
      expect(hub.isPluginInstalled(demoPlugin), isTrue);

      // 2. Open SourceSettingsPage, switch mirror & save preferences
      await tester.pumpWidget(
        _wrapApp(SourceSettingsPage(plugin: demoPlugin, pluginHub: hub)),
      );
      await tester.pumpAndSettle();

      final mirrorRow = find.byKey(const ValueKey('source_pref_select__mirror'));
      expect(mirrorRow, findsOneWidget);
      await tester.tap(mirrorRow);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('source_pref_option__mirror_$_mirrorBase')),
      );
      await tester.pumpAndSettle();

      final qualityRow = find.byKey(const ValueKey('source_pref_select_quality'));
      await tester.tap(qualityRow);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('source_pref_option_quality_hd')),
      );
      await tester.pumpAndSettle();

      final paidSwitch = find.byKey(const ValueKey('source_pref_switch_show_paid'));
      await tester.tap(paidSwitch);
      await tester.pumpAndSettle();

      expect(await settingsStore.read(demoPlugin, '_mirror'), _mirrorBase);
      expect(await settingsStore.read(demoPlugin, 'quality'), 'hd');
      expect(await settingsStore.read(demoPlugin, 'show_paid'), isTrue);

      // 3. ExtensionBrowsePage: capability-adaptive tabs + verified badge + challenge banner -> WebView -> auto retry
      await tester.runAsync(() => uiHub.loadSavedRepositories());
      await tester.pumpWidget(
        _wrapApp(
          ExtensionBrowsePage(
            plugin: demoPlugin,
            pluginHub: uiHub,
            initialMode: ExtensionBrowseMode.popular,
            onPlayEpisode: (_, __) {},
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('site_challenge_banner_challengeRequired'))
            .evaluate()
            .isNotEmpty,
      );

      // Capability-adaptive: no popular tab; latest & search tabs present; verified badge shown
      expect(
        find.byKey(const ValueKey('extension_browse_tab_popular')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('extension_browse_tab_latest')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('extension_browse_tab_search')),
        findsOneWidget,
      );
      expect(find.text('已验证 · 12-28'), findsOneWidget);

      // Mirror & preferences were actually applied on the QuickJS HTTP request
      expect(latestRequests, hasLength(1));
      expect(latestRequests.first.$1, 'mirror.zh.test');
      expect(latestRequests.first.$2.queryParameters['quality'], 'hd');
      expect(latestRequests.first.$2.queryParameters['showPaid'], '1');

      // 403 cf-mitigated -> SiteChallengeBanner shown (never generic parse error)
      expect(
        find.byKey(const ValueKey('site_challenge_banner_challengeRequired')),
        findsOneWidget,
      );

      // Tap open in native WebView -> bridge invoked on mirror URL -> auto-retry succeeds
      await tester.tap(
        find.byKey(const ValueKey('site_challenge_open_webview_btn')),
      );
      await _pumpUntil(
        tester,
        () => find.text('过盾后漫画').evaluate().isNotEmpty,
      );

      expect(
        webViewCalls.where((c) => c.$1 == 'openSiteSession'),
        hasLength(1),
      );
      expect(webViewCalls.first.$2['url'], _mirrorBase);
      expect(latestRequests, hasLength(2));
      expect(find.text('过盾后漫画'), findsOneWidget);

      // 4. Lazy 60-page long chapter open, first-image decode, page turn lazy resolution & lockedChapter
      final media = ComicMedia(
        book: (repoUrl: _repoUrl, pluginId: demoPlugin.id, mediaId: 'book_1'),
        position: ComicPosition('ch_long', 0, 0),
      );
      await tester.runAsync(() async {
        expect(await localComic.openChapter(media), isTrue);
        expect(localComic.pages, hasLength(60));
        expect(localComic.pages.every((p) => p.isLazy), isTrue);

        // Wait until first page image is decoded
        final firstReady = Completer<void>();
        void checkFirst() {
          if (localComic.images.image(localComic.pages.first) != null &&
              !firstReady.isCompleted) {
            firstReady.complete();
          }
        }

        localComic.images.addListener(checkFirst);
        checkFirst();
        await firstReady.future.timeout(const Duration(seconds: 5));
        localComic.images.removeListener(checkFirst);

        final firstImage = localComic.images.image(localComic.pages.first);
        expect(firstImage, isNotNull);
        expect(firstImage!.width, 4);
        expect(firstImage.height, 6);
        // Only initial window was resolved, far fewer than 60 pages!
        expect(resolvedTokens.length, lessThanOrEqualTo(6));
        expect(resolvedTokens, contains('tok_0'));
        expect(resolvedTokens, isNot(contains('tok_20')));
        expect(resolvedTokens, isNot(contains('tok_45')));

        // Turn to page 20 -> lazily resolves tok_20 and decodes 4x6 image
        localComic.positionAt(ComicPosition('ch_long', 20, 0));
        final page20Ready = Completer<void>();
        void checkPage20() {
          if (localComic.images.image(localComic.pages[20]) != null &&
              !page20Ready.isCompleted) {
            page20Ready.complete();
          }
        }

        localComic.images.addListener(checkPage20);
        checkPage20();
        await page20Ready.future.timeout(const Duration(seconds: 5));
        localComic.images.removeListener(checkPage20);

        final page20Image = localComic.images.image(localComic.pages[20]);
        expect(page20Image, isNotNull);
        expect(page20Image!.width, 4);
        expect(page20Image.height, 6);
        expect(resolvedTokens, contains('tok_20'));
        expect(resolvedTokens, isNot(contains('tok_45')));
        expect(
          imageRequests.every((r) => r.startsWith('mirror.zh.test/img/')),
          isTrue,
        );

        // Locked chapter classified cleanly as lockedChapter
        await expectLater(
          repository.resolveComicChapterPages(
            repoUrl: _repoUrl,
            pluginId: demoPlugin.id,
            comicId: 'book_1',
            chapterId: 'ch_locked',
          ),
          throwsA(
            isA<PluginCallError>()
                .having((e) => e.failure, 'failure', PluginFailure.lockedChapter),
          ),
        );
      });

      // Render SiteChallengeBanner for lockedChapter and verify compliant copy without bypass actions
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: Center(
              child: SiteChallengeBanner(
                failure: PluginFailure.lockedChapter,
                sourceName: '路线B演练源',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('site_challenge_banner_lockedChapter')),
        findsOneWidget,
      );
      expect(find.textContaining('无法跳过锁章'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('site_challenge_open_webview_btn')),
        findsNothing,
      );

      // 5. Uninstall cascades CookieJar + preferences cleanup
      await tester.runAsync(() async {
        await repository.cookieJar.saveFromResponseHeaders(
          _repoUrl,
          demoPlugin.id,
          Uri.parse('$_mirrorBase/'),
          const ['sid=demo_cookie; Path=/; Secure; HttpOnly'],
        );
        expect(
          await repository.cookieJar.buildCookieHeader(
            _repoUrl,
            demoPlugin.id,
            Uri.parse('$_mirrorBase/'),
          ),
          contains('sid=demo_cookie'),
        );

        await hub.uninstallPlugin(demoPlugin);
        expect(
          await repository.cookieJar.buildCookieHeader(
            _repoUrl,
            demoPlugin.id,
            Uri.parse('$_mirrorBase/'),
          ),
          isEmpty,
        );
        expect(await settingsStore.read(demoPlugin, '_mirror'), _primaryBase);
        expect(await settingsStore.read(demoPlugin, 'quality'), 'sd');
        expect(await settingsStore.read(demoPlugin, 'show_paid'), isFalse);
        expect(
          prefs.getKeys().where((k) => k.contains(demoPlugin.id)),
          isEmpty,
        );

        // 6. Enable showNsfw -> install NSFW source -> persist cookie & preference -> disable showNsfw -> cascading cleanup
        hub.showNsfw = true;
        await repository.setShowNsfw(true);
        final nsfwPlugin = hub.catalogPlugins
            .singleWhere((p) => p.id == 'kei.zh.route_b_nsfw');
        expect(hub.isVisible(nsfwPlugin), isTrue);

        await hub.installPlugin(nsfwPlugin);
        await repository.cookieJar.saveFromResponseHeaders(
          _repoUrl,
          nsfwPlugin.id,
          Uri.parse('$_nsfwBase/'),
          const ['adult_sid=secret_18; Path=/; Secure'],
        );
        await settingsStore.write(nsfwPlugin, 'line', 'vip');
        expect(
          await repository.cookieJar.buildCookieHeader(
            _repoUrl,
            nsfwPlugin.id,
            Uri.parse('$_nsfwBase/'),
          ),
          contains('adult_sid=secret_18'),
        );
        expect(await settingsStore.read(nsfwPlugin, 'line'), 'vip');

        // Disable showNsfw -> immediate visibility revocation + cascading CookieJar & settings cleanup
        hub.showNsfw = false;
        await repository.setShowNsfw(false);
        expect(hub.isVisible(nsfwPlugin), isFalse);
        expect(
          await repository.cookieJar.buildCookieHeader(
            _repoUrl,
            nsfwPlugin.id,
            Uri.parse('$_nsfwBase/'),
          ),
          isEmpty,
        );
        expect(await settingsStore.read(nsfwPlugin, 'line'), 'default');
        expect(
          prefs.getKeys().where((k) => k.contains(nsfwPlugin.id)),
          isEmpty,
        );
      });

      expect(tester.takeException(), isNull);
    },
  );
}
