import 'dart:convert';

import 'package:cadence_client/core/platform/site_webview_bridge.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:dio/dio.dart';
import 'package:cadence_client/features/plugins/widgets/extension_browse_page.dart';
import 'package:cadence_client/features/plugins/widgets/extension_details_panel.dart';
import 'package:cadence_client/features/plugins/widgets/extension_meta_badges.dart';
import 'package:cadence_client/features/plugins/widgets/extensions_tab_view.dart';
import 'package:cadence_client/features/plugins/widgets/site_challenge_banner.dart';
import 'package:cadence_client/features/plugins/widgets/source_settings_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/sources_tab_view.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

const _repoUrl = 'https://repo.cadence.test/index.v2.json';
const _sha = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

class _CountingStorage extends MemoryStorage {
  final removeCounts = <String, int>{};
  final _removeErrorSlot = <Object?>[null];

  Object? get removeError => _removeErrorSlot[0];
  set removeError(Object? error) => _removeErrorSlot[0] = error;

  @override
  Future<void> remove(String key) async {
    removeCounts[key] = (removeCounts[key] ?? 0) + 1;
    final error = removeError;
    if (error != null) {
      throw error;
    }
    await super.remove(key);
  }
}

PluginManifest _makeSource({
  required String id,
  required String name,
  String type = 'comic',
  String lang = 'zh-Hans',
  bool nsfw = false,
  String baseUrl = 'https://manga.example.com',
  List<String> mirrors = const [],
  List<PluginPreferenceSpec> preferences = const [],
  List<String>? capabilities,
  PluginVerificationInfo? verified,
}) {
  return PluginManifest(
    id: id,
    name: name,
    version: '1.2.0',
    type: type,
    repoUrl: _repoUrl,
    schemaVersion: 2,
    lang: lang,
    nsfw: nsfw,
    contentWarning: nsfw ? 'nsfw' : 'safe',
    baseUrl: baseUrl,
    mirrors: mirrors,
    preferences: preferences,
    capabilities: capabilities ??
        const ['popular', 'latest', 'search', 'detail', 'pages'],
    sha256: _sha,
    verified: verified,
  );
}

Widget _wrapApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  EdgeInsets? viewPadding,
  EdgeInsets? padding,
}) {
  return MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    darkTheme: buildCadenceDarkTheme(SessionMode.solo),
    themeMode:
        brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, appChild) {
      final mq = MediaQuery.of(context);
      return MediaQuery(
        data: mq.copyWith(
          textScaler: TextScaler.linear(textScale),
          viewPadding: viewPadding ?? mq.viewPadding,
          padding: padding ?? mq.padding,
        ),
        child: appChild!,
      );
    },
    home: child,
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _assertGroupedTextFieldGeometry(
  WidgetTester tester, {
  required Finder sectionFinder,
  required List<String> expectedLabels,
  required String contextLabel,
}) {
  expect(sectionFinder, findsOneWidget, reason: contextLabel);

  final cardMaterialFinder = find.descendant(
    of: sectionFinder,
    matching: find.byWidgetPredicate(
      (w) => w is Material && w.clipBehavior == Clip.antiAlias,
    ),
  );
  expect(cardMaterialFinder, findsOneWidget, reason: contextLabel);
  final cardRect = tester.getRect(cardMaterialFinder);

  final fieldFinders = find.descendant(
    of: sectionFinder,
    matching: find.byType(AppleGroupedTextField),
  );
  expect(
    fieldFinders,
    findsNWidgets(expectedLabels.length),
    reason: '$contextLabel grouped field count',
  );

  final dividerFinder = find.descendant(
    of: sectionFinder,
    matching: find.byType(AppleHairlineDivider),
  );
  final dividerRects = [
    for (var i = 0; i < dividerFinder.evaluate().length; i++)
      tester.getRect(dividerFinder.at(i)),
  ];

  for (var i = 0; i < expectedLabels.length; i++) {
    final fieldFinder = fieldFinders.at(i);
    final labelTextFinder = find.descendant(
      of: fieldFinder,
      matching: find.text(expectedLabels[i]),
    );
    expect(
      labelTextFinder,
      findsOneWidget,
      reason: '$contextLabel label "${expectedLabels[i]}"',
    );
    final labelRect = tester.getRect(labelTextFinder);
    expect(
      labelRect.top,
      greaterThanOrEqualTo(cardRect.top + 4),
      reason: '$contextLabel field #$i label clipped at top',
    );
    expect(
      labelRect.bottom,
      lessThanOrEqualTo(cardRect.bottom),
      reason: '$contextLabel field #$i label exceeds card bottom',
    );
    for (final dividerRect in dividerRects) {
      final intersects = labelRect.top < dividerRect.bottom + 3 &&
          labelRect.bottom > dividerRect.top - 3;
      expect(
        intersects,
        isFalse,
        reason: '$contextLabel field #$i label intersects hairline divider',
      );
    }

    final innerTextField = tester.widget<TextField>(
      find.descendant(of: fieldFinder, matching: find.byType(TextField)),
    );
    final decoration = innerTextField.decoration!;
    expect(decoration.filled, isFalse, reason: '$contextLabel filled:false');
    expect(decoration.border, InputBorder.none, reason: '$contextLabel border');
    expect(
      decoration.enabledBorder,
      InputBorder.none,
      reason: '$contextLabel enabledBorder',
    );
    expect(
      decoration.focusedBorder,
      InputBorder.none,
      reason: '$contextLabel focusedBorder',
    );
    expect(decoration.labelText, isNull, reason: '$contextLabel no labelText');
    expect(
      decoration.floatingLabelBehavior,
      FloatingLabelBehavior.never,
      reason: '$contextLabel floatingLabelBehavior.never',
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SourceSettingsSheet: Apple HIG grouped form, _mirror, secret masking & persistence', () {
    testWidgets(
      'renders _mirror at top, all 4 preference types with AppleGroupedTextField geometry, secret masking toggle, persistence & reset',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final prefs = await SharedPreferences.getInstance();
        final storage = MemoryStorage();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: storage,
          encrypt: (plain) => 'sealed:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(7))),
        );
        final source = _makeSource(
          id: 'kei.zh.mirror_demo',
          name: '镜像漫源',
          baseUrl: 'https://primary.manga.test',
          mirrors: const ['https://backup.manga.test'],
          preferences: [
            PluginPreferenceSpec.fromJson({
              'key': 'quality',
              'type': 'select',
              'label': '画质档位',
              'defaultValue': 'hd',
              'options': [
                {'value': 'sd', 'label': '省流标准'},
                {'value': 'hd', 'label': '高清原图'},
              ],
            }),
            PluginPreferenceSpec.fromJson({
              'key': 'show_paid',
              'type': 'switch',
              'label': '显示付费章节',
              'description': '仅展示目录，不跳过锁章',
              'defaultValue': false,
            }),
            PluginPreferenceSpec.fromJson({
              'key': 'username',
              'type': 'text',
              'label': '站点账号',
              'description': '用于自动登录同步书架',
            }),
            PluginPreferenceSpec.fromJson({
              'key': 'token',
              'type': 'secret',
              'label': '访问令牌',
              'description': '仅本机加密存储',
            }),
          ],
        );

        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(plugin: source, pluginHub: hub),
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        // 1. _mirror auto-synthesized at top above other preferences
        final mirrorFinder = find.byKey(const ValueKey('source_pref_select__mirror'));
        final qualityFinder = find.byKey(const ValueKey('source_pref_select_quality'));
        expect(mirrorFinder, findsOneWidget);
        expect(find.text('站点镜像域名'), findsOneWidget);
        expect(qualityFinder, findsOneWidget);
        expect(
          tester.getTopLeft(mirrorFinder).dy,
          lessThan(tester.getTopLeft(qualityFinder).dy),
        );

        // 2. AppleGroupedTextField geometric invariants: zero clipping & zero hairline crossing
        _assertGroupedTextFieldGeometry(
          tester,
          sectionFinder: find.byKey(const ValueKey('source_settings_prefs_section')),
          expectedLabels: const ['站点账号', '访问令牌'],
          contextLabel: 'SourceSettingsPage 390x844 1.3x',
        );

        // 3. Select _mirror option and persist
        await tester.tap(mirrorFinder);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            const ValueKey('source_pref_option__mirror_https://backup.manga.test'),
          ),
        );
        await tester.pumpAndSettle();
        expect(await settingsStore.read(source, '_mirror'), 'https://backup.manga.test');

        // 4. Toggle switch and persist
        final switchFinder = find.byKey(const ValueKey('source_pref_switch_show_paid'));
        await tester.ensureVisible(switchFinder);
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
        expect(await settingsStore.read(source, 'show_paid'), isTrue);

        // 5. Secret field defaults to obscureText: true, toggles visibility with eye button, and persists without leaking plaintext in banners
        final secretFieldFinder = find.byKey(const ValueKey('source_pref_secret_token'));
        await tester.ensureVisible(secretFieldFinder);
        expect(tester.widget<TextField>(secretFieldFinder).obscureText, isTrue);

        await tester.tap(find.byKey(const ValueKey('source_pref_secret_toggle_token')));
        await tester.pump();
        expect(tester.widget<TextField>(secretFieldFinder).obscureText, isFalse);

        await tester.tap(find.byKey(const ValueKey('source_pref_secret_toggle_token')));
        await tester.pump();
        expect(tester.widget<TextField>(secretFieldFinder).obscureText, isTrue);

        await tester.enterText(
          find.byKey(const ValueKey('source_pref_text_username')),
          'reader_01',
        );
        await tester.enterText(secretFieldFinder, 'super-secret-xyz');
        await tester.pump();

        final saveBtn = find.byKey(const ValueKey('source_settings_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(await settingsStore.read(source, 'username'), 'reader_01');
        expect(await settingsStore.read(source, 'token'), 'super-secret-xyz');
        expect(storage.values.values.single, isNot(contains('super-secret-xyz')));
        expect(
          storage.values.values.single,
          contains('sealed:${base64Encode(utf8.encode('super-secret-xyz'))}'),
        );

        // Feedback banner must never print plaintext secret
        final feedback = find.byKey(const ValueKey('source_settings_feedback_banner'));
        if (feedback.evaluate().isNotEmpty) {
          expect(
            find.descendant(of: feedback, matching: find.textContaining('super-secret-xyz')),
            findsNothing,
          );
        }

        // 6. Reset restores defaults
        final resetRow = find.byKey(const ValueKey('source_settings_reset_row'));
        await tester.ensureVisible(resetRow);
        await tester.tap(resetRow);
        await tester.pumpAndSettle();
        expect(await settingsStore.read(source, '_mirror'), 'https://primary.manga.test');
        expect(await settingsStore.read(source, 'show_paid'), isFalse);
        expect(await settingsStore.read(source, 'token'), isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'handles fail-closed secret storage gracefully without uncaught StateError',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final prefs = await SharedPreferences.getInstance();
        final lockedStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
        );
        final source = _makeSource(
          id: 'kei.zh.secret_locked',
          name: '加密源',
          preferences: [
            PluginPreferenceSpec.fromJson({
              'key': 'password',
              'type': 'secret',
              'label': '站点密码',
            }),
          ],
        );
        final hub = PluginHubController(
          sourceSettingsStore: lockedStore,
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(SourceSettingsPage(plugin: source, pluginHub: hub)),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('source_pref_secret_password')),
          'my-pass-999',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('source_settings_save_btn')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final banner = find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(banner, findsOneWidget);
        expect(
          find.descendant(of: banner, matching: find.textContaining('密文')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: banner, matching: find.textContaining('my-pass-999')),
          findsNothing,
        );
      },
    );
  });

  group('SiteChallengeBanner & WebView / CookieJar dual-clear interactions', () {
    testWidgets(
      'renders structured Apple HIG copy and actions for challenge, login, lockedChapter, rateLimited, http429, and non-red emptyCatalog',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        var openedWebView = 0;
        var openedSettings = 0;
        var retried = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    SiteChallengeBanner(
                      failure: PluginFailure.challengeRequired,
                      onOpenWebView: () => openedWebView++,
                      onRetry: () => retried++,
                    ),
                    const SizedBox(height: 12),
                    SiteChallengeBanner(
                      failure: PluginFailure.loginRequired,
                      onOpenSettings: () => openedSettings++,
                      onOpenWebView: () => openedWebView++,
                    ),
                    const SizedBox(height: 12),
                    const SiteChallengeBanner(
                      failure: PluginFailure.lockedChapter,
                    ),
                    const SizedBox(height: 12),
                    SiteChallengeBanner(
                      failure: PluginFailure.http429,
                      onRetry: () => retried++,
                    ),
                    const SizedBox(height: 12),
                    const SiteChallengeBanner(
                      failure: PluginFailure.emptyCatalog,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('站点触发安全验证'), findsOneWidget);
        expect(find.textContaining('该图源需要登录站点账号'), findsOneWidget);
        expect(find.textContaining('该章节为站点付费/受限章节，无法跳过锁章'), findsOneWidget);
        expect(find.textContaining('请求过于频繁已被站点限流'), findsOneWidget);

        // emptyCatalog banner must not use errorContainer red background
        final emptyBannerFinder =
            find.byKey(const ValueKey('site_challenge_banner_emptyCatalog'));
        expect(emptyBannerFinder, findsOneWidget);
        final emptyContainer = tester.widget<Container>(emptyBannerFinder);
        final emptyDeco = emptyContainer.decoration! as BoxDecoration;
        final cs = Theme.of(tester.element(emptyBannerFinder)).colorScheme;
        expect(emptyDeco.color, isNot(cs.errorContainer));
        expect(emptyDeco.color, isNot(cs.error));

        // Tap actions
        await tester.tap(find.byKey(const ValueKey('site_challenge_open_webview_btn')).first);
        await tester.tap(find.byKey(const ValueKey('site_challenge_open_settings_btn')));
        await tester.tap(find.byKey(const ValueKey('site_challenge_retry_btn')).first);
        await tester.pump();

        expect(openedWebView, 1);
        expect(openedSettings, 1);
        expect(retried, 1);
      },
    );

    testWidgets(
      'WebView button calls SiteWebViewBridge.openSiteSession and Clear Site Data clears both CookieJar and WebView cookies',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final cookieStorage = MemoryStorage();
        final cookieJar = PluginCookieJar(cookieStorage);
        final bridgeCalls = <(String, Map<String, String>)>[];
        final bridge = SiteWebViewBridge(
          delegate: (method, args) async {
            bridgeCalls.add((method, Map<String, String>.from(args)));
            return {'status': 'completed'};
          },
        );
        final source = _makeSource(
          id: 'kei.zh.baozimanhua',
          name: '包子漫画',
          baseUrl: 'https://www.baozimh.com',
          mirrors: const ['https://cn.baozimh.com'],
        );
        await cookieJar.saveFromResponseHeaders(
          source.repoUrl,
          source.id,
          Uri.parse('https://www.baozimh.com/'),
          const ['cf_clearance=abc123; Path=/; HttpOnly; Secure'],
        );
        expect(
          await cookieJar.buildCookieHeader(
            source.repoUrl,
            source.id,
            Uri.parse('https://www.baozimh.com/'),
          ),
          contains('cf_clearance=abc123'),
        );

        final prefs = await SharedPreferences.getInstance();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
        );
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          cookieJar: cookieJar,
          siteWebViewBridge: bridge,
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(SourceSettingsPage(plugin: source, pluginHub: hub)),
        );
        await tester.pumpAndSettle();

        // Tap open in WebView
        final openWebViewRow =
            find.byKey(const ValueKey('source_settings_open_webview_row'));
        await tester.ensureVisible(openWebViewRow);
        await tester.tap(openWebViewRow);
        await tester.pumpAndSettle();

        expect(
          bridgeCalls.where((c) => c.$1 == 'openSiteSession'),
          hasLength(1),
        );
        expect(bridgeCalls.first.$2['url'], 'https://www.baozimh.com');

        // Tap clear cookies & browser data
        final clearRow =
            find.byKey(const ValueKey('source_settings_clear_site_data_row'));
        await tester.ensureVisible(clearRow);
        await tester.tap(clearRow);
        await tester.pumpAndSettle();

        expect(
          await cookieJar.buildCookieHeader(
            source.repoUrl,
            source.id,
            Uri.parse('https://www.baozimh.com/'),
          ),
          isEmpty,
        );
        expect(
          bridgeCalls.where((c) => c.$1 == 'clearSiteWebViewCookies').length,
          2, // primary + mirror host profiles cleared
        );
      },
    );

    testWidgets(
      'ExtensionBrowsePage shows SiteChallengeBanner on challengeRequired, opens WebView and auto-retries on completed, and opens source settings from AppBar & details panel',
      (tester) async {
        _setViewport(tester, const Size(1024, 720));
        var popularAttempts = 0;
        final bridgeCalls = <String>[];
        final bridge = SiteWebViewBridge(
          delegate: (method, args) async {
            bridgeCalls.add(method);
            return {'status': 'completed'};
          },
        );
        final source = _makeSource(
          id: 'kei.zh.cf_source',
          name: '需过盾图源',
          baseUrl: 'https://cf.manga.test',
        );
        final prefs = await SharedPreferences.getInstance();
        final hub = PluginHubController(
          sourceSettingsStore: PluginSourceSettingsStore(
            prefs,
            storage: MemoryStorage(),
          ),
          siteWebViewBridge: bridge,
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
          onBrowsePopular: (plugin, {int page = 1, cancelToken}) async {
            popularAttempts++;
            if (popularAttempts == 1) {
              throw PluginCallError(PluginFailure.challengeRequired);
            }
            return const MediaPageResult(
              items: [
                MediaSearchItem(
                  mediaId: 'm1',
                  title: '验证后恢复的漫画',
                  cover: '',
                ),
              ],
              hasNextPage: false,
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: source,
              pluginHub: hub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Challenge banner appears instead of generic parse error
        expect(
          find.byKey(const ValueKey('site_challenge_banner_challengeRequired')),
          findsOneWidget,
        );
        expect(popularAttempts, 1);

        // Tap open in WebView -> completes -> auto retries -> renders recovered comic
        await tester.tap(
          find.byKey(const ValueKey('site_challenge_open_webview_btn')),
        );
        await tester.pumpAndSettle();

        expect(bridgeCalls, contains('openSiteSession'));
        expect(popularAttempts, 2);
        expect(find.text('验证后恢复的漫画'), findsOneWidget);

        // Entry #2: Browse page AppBar settings button opens SourceSettingsSheet (dialog on >= 840dp)
        await tester.tap(
          find.byKey(const ValueKey('extension_browse_settings_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsOneWidget);
        expect(find.byType(Dialog), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const ValueKey('source_settings_sheet')))).pop();
        await tester.pumpAndSettle();

        // Entry #1: ExtensionDetailsPanel source settings row opens SourceSettingsSheet
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: ExtensionDetailsPanel(
                plugin: source,
                pluginHub: hub,
                isSidePane: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final detailsSettingsRow =
            find.byKey(const ValueKey('extension_details_source_settings_btn'));
        expect(detailsSettingsRow, findsOneWidget);
        await tester.ensureVisible(detailsSettingsRow);
        await tester.tap(detailsSettingsRow);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const ValueKey('source_settings_sheet')))).pop();
        await tester.pumpAndSettle();

        // Entry #3: SiteChallengeBanner loginRequired opens SourceSettingsSheet
        final loginHub = PluginHubController(
          sourceSettingsStore: PluginSourceSettingsStore(
            prefs,
            storage: MemoryStorage(),
          ),
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
          onBrowsePopular: (plugin, {int page = 1, cancelToken}) async {
            throw const PluginStructuredError(PluginFailureCode.loginRequired);
          },
        );
        addTearDown(loginHub.dispose);
        await loginHub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              key: const ValueKey('login_browse_page'),
              plugin: source,
              pluginHub: loginHub,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('site_challenge_banner_loginRequired')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('site_challenge_open_settings_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsOneWidget);
      },
    );
  });

  group('Capability-adaptive tabs, Verified badge & Uninstalled search hint', () {
    testWidgets(
      'source without popular capability auto-opens Latest (or Search) and never calls browsePopular',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        var popularCalls = 0;
        var latestCalls = 0;

        final latestOnlySource = _makeSource(
          id: 'kei.zh.acgn',
          name: 'ACGN 无热门源',
          capabilities: const ['latest', 'search', 'detail', 'pages'],
        );
        final searchOnlySource = _makeSource(
          id: 'kei.zh.iqiyi',
          name: '爱奇艺仅搜索源',
          capabilities: const ['search', 'detail', 'pages'],
        );

        final hub = PluginHubController(
          onListCatalogPlugins: () async => [latestOnlySource, searchOnlySource],
          onListInstalledPlugins: () async => [latestOnlySource, searchOnlySource],
          onBrowsePopular: (plugin, {int page = 1, cancelToken}) async {
            popularCalls++;
            return const MediaPageResult(items: [], hasNextPage: false);
          },
          onBrowseLatest: (plugin, {int page = 1, cancelToken}) async {
            latestCalls++;
            return const MediaPageResult(
              items: [
                MediaSearchItem(mediaId: 'l1', title: '最新上架漫画', cover: ''),
              ],
              hasNextPage: false,
            );
          },
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        // Even when initialMode requests popular, lack of capability falls back to latest without calling popular
        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: latestOnlySource,
              pluginHub: hub,
              initialMode: ExtensionBrowseMode.popular,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(popularCalls, 0);
        expect(latestCalls, 1);
        expect(find.byKey(const ValueKey('extension_browse_tab_popular')), findsNothing);
        expect(find.byKey(const ValueKey('extension_browse_tab_latest')), findsOneWidget);
        expect(find.byKey(const ValueKey('extension_browse_tab_search')), findsOneWidget);
        expect(find.text('最新上架漫画'), findsOneWidget);

        // Search-only source never calls popular or latest
        await tester.pumpWidget(
          _wrapApp(
            ExtensionBrowsePage(
              plugin: searchOnlySource,
              pluginHub: hub,
              initialMode: ExtensionBrowseMode.popular,
              onPlayEpisode: (_, __) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(popularCalls, 0);
        expect(latestCalls, 1);
        expect(find.byKey(const ValueKey('extension_browse_search_input')), findsOneWidget);
      },
    );

    testWidgets(
      'renders Apple green verified badge with MM-DD, preserves dual-gated 18+ badge, and shows uninstalled search hint',
      (tester) async {
        _setViewport(tester, const Size(480, 844));
        final verifiedInstalled = _makeSource(
          id: 'kei.zh.komiic',
          name: 'Komiic 已验证',
          verified: PluginVerificationInfo.fromJson({
            'at': '2026-12-28',
            'stage': 'first_image',
            'region': 'CN',
          }),
        );
        final uninstalledCatalog = _makeSource(
          id: 'kei.zh.uninstalled',
          name: '未安装漫源',
          verified: PluginVerificationInfo.fromJson({
            'at': '2026-12-27',
            'stage': 'pages',
          }),
        );
        final adultVerified = _makeSource(
          id: 'kei.zh.adult_verified',
          name: '成人已验证源',
          nsfw: true,
          verified: PluginVerificationInfo.fromJson({
            'at': '2026-12-28',
            'stage': 'first_image',
          }),
        );

        // 1. ExtensionMetaBadges dual-gate & verified badge check
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Column(
                children: [
                  ExtensionMetaBadges.fromManifest(
                    adultVerified,
                    showNsfw: false,
                    keyPrefix: 'hidden_adult',
                  ),
                  ExtensionMetaBadges.fromManifest(
                    adultVerified,
                    showNsfw: true,
                    keyPrefix: 'shown_adult',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('ext_badge_18plus_hidden_adult')), findsNothing);
        expect(find.byKey(const ValueKey('ext_badge_18plus_shown_adult')), findsOneWidget);
        expect(find.byKey(const ValueKey('ext_badge_verified_shown_adult')), findsOneWidget);
        expect(find.text('已验证 · 12-28'), findsNWidgets(2));

        // 2. ExtensionsTabView shows uninstalled hint "安装后加入搜索" & verified badge
        final hub = PluginHubController(
          onListCatalogPlugins: () async => [verifiedInstalled, uninstalledCatalog],
          onListInstalledPlugins: () async => [verifiedInstalled],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        final filterCtrl = TextEditingController();
        final filterFocus = FocusNode();
        addTearDown(() {
          filterCtrl.dispose();
          filterFocus.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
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
          find.byKey(
            ValueKey('store_uninstalled_search_hint_$_repoUrl::${uninstalledCatalog.id}'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('安装后加入搜索'), findsAtLeastNWidgets(1));
        expect(find.text('已验证 · 12-28'), findsOneWidget);
        expect(find.text('已验证 · 12-27'), findsOneWidget);

        // 3. SourcesTabView shows uninstalled subscribed sources hint banner alongside enabled sources
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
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
          find.byKey(const ValueKey('sources_uninstalled_hint_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('安装后加入搜索'), findsOneWidget);
      },
    );
  });

  group('NSFW auto-close, 48dp safe area & < 260x120 warm-up protection', () {
    testWidgets(
      'auto-closes 18+ SourceSettingsPage when showNsfw turns false',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final adultSource = _makeSource(
          id: 'kei.zh.adult_demo',
          name: '成人图源',
          nsfw: true,
          baseUrl: 'https://adult.manga.test',
        );
        final prefs = await SharedPreferences.getInstance();
        final hub = PluginHubController(
          sourceSettingsStore: PluginSourceSettingsStore(
            prefs,
            storage: MemoryStorage(),
          ),
          onListCatalogPlugins: () async => [adultSource],
          onListInstalledPlugins: () async => [adultSource],
        );
        addTearDown(hub.dispose);
        hub.showNsfw = true;
        await hub.loadSavedRepositories();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    key: const ValueKey('open_adult_settings_btn'),
                    onPressed: () => showSourceSettingsSheet(
                      ctx,
                      plugin: adultSource,
                      pluginHub: hub,
                    ),
                    child: const Text('打开成人源设置'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('open_adult_settings_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source_settings_page')), findsOneWidget);
        expect(find.textContaining('成人图源'), findsOneWidget);

        // Turn off NSFW -> page must immediately close & scrub adult content
        hub.showNsfw = false;
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('source_settings_page')), findsNothing);
        expect(find.textContaining('成人图源'), findsNothing);
        expect(find.byKey(const ValueKey('open_adult_settings_btn')), findsOneWidget);

        // Desktop wide (>= 840dp) dialog also auto-closes on showNsfw: true -> false
        _setViewport(tester, const Size(1024, 720));
        hub.showNsfw = true;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('open_adult_settings_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsOneWidget);

        hub.showNsfw = false;
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsNothing);
      },
    );

    testWidgets(
      'respects 48dp Android 3-button nav bar and has zero overflow in < 260x120 warm-up viewports',
      (tester) async {
        final source = _makeSource(
          id: 'kei.zh.safe_layout',
          name: '安全区测试源',
          mirrors: const ['https://m2.manga.test'],
          preferences: [
            PluginPreferenceSpec.fromJson({
              'key': 'u',
              'type': 'text',
              'label': '用户名',
            }),
          ],
        );
        final prefs = await SharedPreferences.getInstance();
        final hub = PluginHubController(
          sourceSettingsStore: PluginSourceSettingsStore(
            prefs,
            storage: MemoryStorage(),
          ),
          onListCatalogPlugins: () async => [source],
          onListInstalledPlugins: () async => [source],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();

        // 1. 48dp bottom viewPadding (Android 3-button nav bar)
        _setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(plugin: source, pluginHub: hub),
            viewPadding: const EdgeInsets.only(bottom: 48),
            padding: EdgeInsets.zero,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final scrollFinder = find.byType(SingleChildScrollView);
        expect(scrollFinder, findsOneWidget);
        await tester.drag(scrollFinder, const Offset(0, -600));
        await tester.pumpAndSettle();
        final resetRect = tester.getRect(
          find.byKey(const ValueKey('source_settings_reset_row')),
        );
        expect(resetRect.bottom, lessThanOrEqualTo(844 - 48));

        // 2. Warm-up tiny viewports (< 260x120) produce zero overflow/exceptions
        for (final tiny in const [Size.zero, Size(10, 10), Size(200, 100)]) {
          tester.view.physicalSize = tiny;
          await tester.pumpWidget(
            _wrapApp(
              Column(
                children: [
                  Expanded(
                    child: SourceSettingsPage(plugin: source, pluginHub: hub),
                  ),
                  const SiteChallengeBanner(
                    failure: PluginFailure.challengeRequired,
                  ),
                ],
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'tiny viewport $tiny');
        }
      },
    );
  });

  group('P1-1 review regression: single-owner adult revocation & error delivery', () {
    test(
      'disabling showNsfw with shared repositoryService triggers strictly one settings and cookie deletion per adult source',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repoStorage = MemoryStorage();
        final settingsStorage = _CountingStorage();
        final cookieStorage = _CountingStorage();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: settingsStorage,
        );
        final cookieJar = PluginCookieJar(cookieStorage);

        final adultJson = {
          'schemaVersion': 2,
          'id': 'kei.zh.adult_once',
          'name': '单次清理成人源',
          'mediaType': 'comic',
          'version': '1.0.0',
          'lang': 'zh',
          'nsfw': true,
          'contentWarning': 'nsfw',
          'baseUrl': 'https://adult.once.test',
          'capabilities': ['popular', 'search', 'detail', 'pages'],
          'sha256': _sha,
          'scriptUrl': './plugins/kei.zh.adult_once.js',
          'preferences': [
            {
              'key': 'line',
              'type': 'text',
              'label': '线路',
              'defaultValue': 'default',
            },
          ],
        };
        final dio = Dio()
          ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
            handler.resolve(Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'schemaVersion': 2,
                'repo': {'id': 'test', 'name': 'Test Repo'},
                'plugins': [adultJson],
              }),
            ));
          }));
        addTearDown(() => dio.close(force: true));

        final service = PluginRepositoryService(
          dio: dio,
          storage: repoStorage,
          settingsStore: settingsStore,
          cookieJar: cookieJar,
        );
        addTearDown(service.dispose);
        final hub = createPluginHub(
          service,
          sourceSettingsStore: service.settingsStore,
          cookieJar: service.cookieJar,
        );
        addTearDown(hub.dispose);

        await hub.loadSavedRepositories();
        await hub.subscribeRepository(_repoUrl);
        hub.showNsfw = true;
        final adult = hub.catalogPlugins.single;
        await settingsStore.write(adult, 'line', 'mirror1');
        await cookieJar.saveFromResponseHeaders(
          adult.repoUrl,
          adult.id,
          Uri.parse('https://adult.once.test/'),
          const ['sid=18plus; Path=/; Secure'],
        );

        settingsStorage.removeCounts.clear();
        cookieStorage.removeCounts.clear();

        await hub.setShowNsfw(false);

        expect(hub.showNsfw, isFalse);
        expect(hub.lastAdultRevocationError, isNull);
        expect(
          settingsStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          1,
          reason: 'settingsStore.remove must be called strictly once per adult source',
        );
        expect(
          cookieStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          greaterThanOrEqualTo(1),
          reason: 'cookieJar must actually remove persisted adult cookie keys',
        );
        expect(
          cookieStorage.removeCounts.values
              .where((count) => count > 0)
              .every((count) => count == 1),
          isTrue,
          reason: 'cookieJar keys must each be removed strictly once per adult source',
        );

        // Concurrent double-call on settings remove failure: BOTH waiters receive the exact StateError and delete runs strictly once
        await hub.setShowNsfw(true);
        await settingsStore.write(adult, 'line', 'mirror2');
        await cookieJar.saveFromResponseHeaders(
          adult.repoUrl,
          adult.id,
          Uri.parse('https://adult.once.test/'),
          const ['sid=18plus2; Path=/; Secure'],
        );
        settingsStorage.removeCounts.clear();
        cookieStorage.removeCounts.clear();
        settingsStorage.removeError = StateError('settings_disk_fail');

        final firstSettingsFail = hub.setShowNsfw(false);
        final secondSettingsFail = hub.setShowNsfw(false);
        expect(hub.showNsfw, isFalse);
        await Future.wait([
          expectLater(
            firstSettingsFail,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'settings_disk_fail',
            )),
          ),
          expectLater(
            secondSettingsFail,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'settings_disk_fail',
            )),
          ),
        ]);
        expect(hub.lastAdultRevocationError, isA<StateError>());
        expect(
          settingsStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          1,
        );
        expect(
          cookieStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          greaterThanOrEqualTo(1),
        );
        expect(
          cookieStorage.removeCounts.values
              .where((count) => count > 0)
              .every((count) => count == 1),
          isTrue,
        );

        // Concurrent double-call on cookie remove failure: BOTH waiters receive the exact StateError and delete runs strictly once
        settingsStorage.removeError = null;
        await hub.setShowNsfw(true);
        await settingsStore.write(adult, 'line', 'mirror3');
        await cookieJar.saveFromResponseHeaders(
          adult.repoUrl,
          adult.id,
          Uri.parse('https://adult.once.test/'),
          const ['sid=18plus3; Path=/; Secure'],
        );
        settingsStorage.removeCounts.clear();
        cookieStorage.removeCounts.clear();
        cookieStorage.removeError = StateError('cookie_disk_fail');

        final firstCookieFail = hub.setShowNsfw(false);
        final secondCookieFail = hub.setShowNsfw(false);
        expect(hub.showNsfw, isFalse);
        await Future.wait([
          expectLater(
            firstCookieFail,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'cookie_disk_fail',
            )),
          ),
          expectLater(
            secondCookieFail,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'cookie_disk_fail',
            )),
          ),
        ]);
        expect(hub.lastAdultRevocationError, isA<StateError>());
        expect(
          settingsStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          1,
        );
        expect(
          cookieStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          greaterThanOrEqualTo(1),
        );
        expect(
          cookieStorage.removeCounts.values
              .where((count) => count > 0)
              .every((count) => count == 1),
          isTrue,
        );
      },
    );

    test(
      'standalone PluginHubController without repositoryService revokes once and delivers storage errors to all concurrent waiters',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final settingsStorage = _CountingStorage();
        final cookieStorage = _CountingStorage();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: settingsStorage,
        );
        final cookieJar = PluginCookieJar(cookieStorage);
        final adult = _makeSource(
          id: 'kei.zh.standalone_adult',
          name: '独立成人源',
          nsfw: true,
          preferences: [
            PluginPreferenceSpec.fromJson({
              'key': 'line',
              'type': 'text',
              'label': '线路',
              'defaultValue': 'default',
            }),
          ],
        );
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          cookieJar: cookieJar,
          onListCatalogPlugins: () async => [adult],
          onListInstalledPlugins: () async => [adult],
        );
        addTearDown(hub.dispose);
        await hub.loadSavedRepositories();
        await hub.setShowNsfw(true);
        await settingsStore.write(adult, 'line', 'v1');
        await cookieJar.saveFromResponseHeaders(
          adult.repoUrl,
          adult.id,
          Uri.parse('https://manga.example.com/'),
          const ['sid=solo18; Path=/; Secure'],
        );
        settingsStorage.removeCounts.clear();
        cookieStorage.removeCounts.clear();
        cookieStorage.removeError = StateError('cookie_disk_fail');

        final first = hub.setShowNsfw(false);
        final second = hub.setShowNsfw(false);
        expect(hub.showNsfw, isFalse);
        await Future.wait([
          expectLater(
            first,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'cookie_disk_fail',
            )),
          ),
          expectLater(
            second,
            throwsA(isA<StateError>().having(
              (e) => e.message,
              'message',
              'cookie_disk_fail',
            )),
          ),
        ]);
        expect(hub.lastAdultRevocationError, isA<StateError>());
        expect(
          settingsStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          1,
        );
        expect(
          cookieStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
          greaterThanOrEqualTo(1),
        );
        expect(
          cookieStorage.removeCounts.values
              .where((count) => count > 0)
              .every((count) => count == 1),
          isTrue,
        );
      },
    );

    test(
      'standalone PluginHubController registers revocation Future before clearing lastUsed so synchronous listeners re-entering setShowNsfw(false) receive the same StateError',
      () async {
        for (final failTarget in ['settings', 'cookie']) {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final settingsStorage = _CountingStorage();
          final cookieStorage = _CountingStorage();
          final settingsStore = PluginSourceSettingsStore(
            prefs,
            storage: settingsStorage,
          );
          final cookieJar = PluginCookieJar(cookieStorage);
          final adult = _makeSource(
            id: 'kei.zh.reentrant_$failTarget',
            name: '同步监听成人源',
            nsfw: true,
            preferences: [
              PluginPreferenceSpec.fromJson({
                'key': 'line',
                'type': 'text',
                'label': '线路',
                'defaultValue': 'default',
              }),
            ],
          );
          final hub = PluginHubController(
            sourceSettingsStore: settingsStore,
            cookieJar: cookieJar,
            onListCatalogPlugins: () async => [adult],
            onListInstalledPlugins: () async => [adult],
          );
          addTearDown(hub.dispose);

          await hub.loadSavedRepositories();
          await hub.setShowNsfw(true);
          await hub.recordSourceUsed(adult);
          await settingsStore.write(adult, 'line', 'v1');
          await cookieJar.saveFromResponseHeaders(
            adult.repoUrl,
            adult.id,
            Uri.parse('https://manga.example.com/'),
            const ['sid=reentrant18; Path=/; Secure'],
          );
          settingsStorage.removeCounts.clear();
          cookieStorage.removeCounts.clear();

          final injected = StateError('${failTarget}_reentrant_fail');
          if (failTarget == 'settings') {
            settingsStorage.removeError = injected;
          } else {
            cookieStorage.removeError = injected;
          }

          Future<void>? during;
          Future<void>? second;
          hub.addListener(() {
            if (!hub.showNsfw && second == null) {
              during = hub.lastAdultRevocationFuture;
              second = hub.setShowNsfw(false);
            }
          });

          final first = hub.setShowNsfw(false);
          expect(hub.showNsfw, isFalse, reason: failTarget);
          expect(second, isNotNull, reason: 'listener must have fired ($failTarget)');
          expect(
            identical(during, hub.lastAdultRevocationFuture),
            isTrue,
            reason: 'revocation Future must be registered before lastUsed listener fires ($failTarget)',
          );

          await Future.wait([
            expectLater(first, throwsA(same(injected))),
            expectLater(second!, throwsA(same(injected))),
          ]);
          expect(hub.lastAdultRevocationError, same(injected));
          expect(
            settingsStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
            1,
            reason: 'settings remove strictly once ($failTarget)',
          );
          expect(
            cookieStorage.removeCounts.values.fold<int>(0, (a, b) => a + b),
            greaterThanOrEqualTo(1),
            reason: 'cookie remove attempted ($failTarget)',
          );
          expect(
            cookieStorage.removeCounts.values
                .where((count) => count > 0)
                .every((count) => count == 1),
            isTrue,
            reason: 'cookie keys removed strictly once ($failTarget)',
          );
        }
      },
    );
  });
}
