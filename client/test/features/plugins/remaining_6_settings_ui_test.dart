import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:cadence_client/core/platform/site_webview_bridge.dart';
import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/source_settings_sheet.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';

const _repoUrl = 'https://repo.cadence.test/index.v2.json';
const _sha =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

PluginManifest _makePicacomicManifest() {
  return PluginManifest(
    id: 'kei.zh.picacomic',
    name: '哔咔漫画',
    version: '1.6.15',
    type: 'comic',
    repoUrl: _repoUrl,
    schemaVersion: 2,
    lang: 'zh',
    nsfw: true,
    contentWarning: 'nsfw',
    baseUrl: 'https://manhuabika.com',
    capabilities: const ['popular', 'latest', 'search', 'detail', 'pages'],
    sha256: _sha,
    preferences: [
      PluginPreferenceSpec.fromJson({
        'key': 'username',
        'type': 'text',
        'label': '用户名',
        'description': '哔咔登录邮箱或账号',
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'password',
        'type': 'secret',
        'label': '密码',
        'description': '仅通过系统密文通道本机加密存储',
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'imageQuality',
        'type': 'select',
        'label': '图片画质',
        'defaultValue': 'original',
        'options': [
          {'value': 'original', 'label': '原图'},
          {'value': 'high', 'label': '高清'},
          {'value': 'medium', 'label': '标准'},
          {'value': 'low', 'label': '省流'},
        ],
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'appChannel',
        'type': 'select',
        'label': '分流通道',
        'defaultValue': '2',
        'options': [
          {'value': '2', 'label': '分流 2（推荐）'},
          {'value': '1', 'label': '分流 1'},
        ],
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'blockGenres',
        'type': 'text',
        'label': '屏蔽分类/标签',
        'description': '多个关键词请使用英文逗号分隔',
      }),
    ],
  );
}

PluginManifest _makeJinmantiantangManifest() {
  return PluginManifest(
    id: 'kei.zh.jinmantiantang',
    name: '禁漫天堂',
    version: '1.6.66',
    type: 'comic',
    repoUrl: _repoUrl,
    schemaVersion: 2,
    lang: 'zh',
    nsfw: true,
    contentWarning: 'nsfw',
    baseUrl: 'https://18comic.vip',
    mirrors: const [
      'https://18comic.ink',
      'https://jmcomic-zzz.one',
      'https://jmcomic-zzz.org',
    ],
    capabilities: const ['popular', 'latest', 'search', 'detail', 'pages'],
    sha256: _sha,
    preferences: [
      PluginPreferenceSpec.fromJson({
        'key': 'apiNode',
        'type': 'select',
        'label': 'API 节点',
        'defaultValue': 'auto',
        'options': [
          {'value': 'auto', 'label': '自动发现（推荐）'},
          {'value': 'www.cdnhjk.net', 'label': '节点 1 (cdnhjk)'},
          {'value': 'www.cdnutc.cc', 'label': '节点 2 (cdnutc)'},
          {'value': 'www.cdngwc.net', 'label': '节点 3 (cdngwc.net)'},
          {'value': 'www.cdngwc.club', 'label': '节点 4 (cdngwc.club)'},
        ],
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'username',
        'type': 'text',
        'label': '站点账号',
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'password',
        'type': 'secret',
        'label': '站点密码',
        'description': '仅本机加密存储，绝不上传或写入日志',
      }),
      PluginPreferenceSpec.fromJson({
        'key': 'blockGenres',
        'type': 'text',
        'label': '屏蔽标签',
        'description': '空格分隔，忽略 // 后注释',
      }),
    ],
  );
}

PluginManifest _makePandaChaikaManifest() {
  return PluginManifest(
    id: 'kei.zh.pandachaika.7139811400769884559',
    name: 'PandaChaika',
    version: '1.6.4',
    type: 'comic',
    repoUrl: _repoUrl,
    schemaVersion: 2,
    lang: 'zh',
    nsfw: true,
    contentWarning: 'nsfw',
    baseUrl: 'https://panda.chaika.moe',
    capabilities: const ['popular', 'latest', 'search', 'detail', 'pages'],
    sha256: _sha,
  );
}

Widget _wrapApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  EdgeInsets? padding,
  EdgeInsets? viewPadding,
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
          padding: padding ?? mq.padding,
          viewPadding: viewPadding ?? mq.viewPadding,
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

  group('Remaining 6 zh manga sources: Picacomic & Jinmantiantang secret form UX',
      () {
    testWidgets(
      'Picacomic 5-field config enforces AppleGroupedTextField geometry, accessible secret toggle semantics, and sealed persistence',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final semanticsHandle = tester.ensureSemantics();
        try {
        final prefs = await SharedPreferences.getInstance();
        final storage = MemoryStorage();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: storage,
          encrypt: (plain) => 'v1:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(3))),
        );
        final picacomic = _makePicacomicManifest();
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          onListCatalogPlugins: () async => [picacomic],
          onListInstalledPlugins: () async => [picacomic],
        );
        addTearDown(hub.dispose);
        hub.showNsfw = true;
        await hub.loadSavedRepositories();

        final feedbacks = <(String, bool)>[];
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(
              plugin: picacomic,
              pluginHub: hub,
              onStatusFeedback: ({
                required String message,
                required bool isError,
              }) =>
                  feedbacks.add((message, isError)),
            ),
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        // All 5 preference fields render cleanly without geometry clipping
        expect(
          find.byKey(const ValueKey('source_pref_text_username')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('source_pref_secret_password')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('source_pref_select_imageQuality')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('source_pref_select_appChannel')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('source_pref_text_blockGenres')),
          findsOneWidget,
        );

        _assertGroupedTextFieldGeometry(
          tester,
          sectionFinder:
              find.byKey(const ValueKey('source_settings_prefs_section')),
          expectedLabels: const ['用户名', '密码', '屏蔽分类/标签'],
          contextLabel: 'Picacomic 390x844 1.3x',
        );

        // Secret field defaults to obscured with explicit accessibility label & toggled=false
        final passwordField =
            find.byKey(const ValueKey('source_pref_secret_password'));
        final toggleBtn =
            find.byKey(const ValueKey('source_pref_secret_toggle_password'));
        expect(tester.widget<TextField>(passwordField).obscureText, isTrue);
        expect(
          tester.widget<IconButton>(toggleBtn).tooltip,
          '显示密码',
        );
        final hiddenSemantics = tester.getSemantics(toggleBtn);
        expect(hiddenSemantics.flagsCollection.isToggled, Tristate.isFalse);

        // Toggle to reveal plaintext -> toggled=true & tooltip updates
        await tester.tap(toggleBtn);
        await tester.pump();
        expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
        expect(
          tester.widget<IconButton>(toggleBtn).tooltip,
          '隐藏密码',
        );
        final revealedSemantics = tester.getSemantics(toggleBtn);
        expect(revealedSemantics.flagsCollection.isToggled, Tristate.isTrue);

        // Toggle back to obscured
        await tester.tap(toggleBtn);
        await tester.pump();
        expect(tester.widget<TextField>(passwordField).obscureText, isTrue);

        // Enter credentials & preferences, save, and verify sealed persistence without plaintext leak
        await tester.enterText(
          find.byKey(const ValueKey('source_pref_text_username')),
          'pica_reader@example.com',
        );
        await tester.enterText(passwordField, 'PicaSecret#2026!');
        await tester.enterText(
          find.byKey(const ValueKey('source_pref_text_blockGenres')),
          'BL,重口',
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('source_settings_save_btn')));
        await tester.pumpAndSettle();

        expect(
          await settingsStore.read(picacomic, 'username'),
          'pica_reader@example.com',
        );
        expect(
          await settingsStore.read(picacomic, 'password'),
          'PicaSecret#2026!',
        );
        expect(
          await settingsStore.read(picacomic, 'blockGenres'),
          'BL,重口',
        );
        expect(
          storage.values.values.single,
          isNot(contains('PicaSecret#2026!')),
        );
        expect(
          feedbacks.any((f) => f.$1.contains('PicaSecret#2026!')),
          isFalse,
        );
        final saveBanner =
            find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(saveBanner, findsOneWidget);
        expect(
          find.descendant(
            of: saveBanner,
            matching: find.textContaining('PicaSecret#2026!'),
          ),
          findsNothing,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text && (w.data?.contains('PicaSecret#2026!') ?? false),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Jinmantiantang renders _mirror above apiNode and shows sanitized Chinese feedback for Secret storage unavailable & Secret storage failed without leaking secrets',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final jm = _makeJinmantiantangManifest();
        const plainSecret = 'JM-UltraSecret-9988';

        // 1. Secret storage unavailable (encrypt == null)
        final prefs1 = await SharedPreferences.getInstance();
        final unavailableStore = PluginSourceSettingsStore(
          prefs1,
          storage: MemoryStorage(),
        );
        final unavailableHub = PluginHubController(
          sourceSettingsStore: unavailableStore,
          onListCatalogPlugins: () async => [jm],
          onListInstalledPlugins: () async => [jm],
        );
        addTearDown(unavailableHub.dispose);
        unavailableHub.showNsfw = true;
        await unavailableHub.loadSavedRepositories();

        final unavailableFeedbacks = <(String, bool)>[];
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(
              plugin: jm,
              pluginHub: unavailableHub,
              onStatusFeedback: ({
                required String message,
                required bool isError,
              }) =>
                  unavailableFeedbacks.add((message, isError)),
            ),
            brightness: Brightness.dark,
          ),
        );
        await tester.pumpAndSettle();

        final mirrorRow =
            find.byKey(const ValueKey('source_pref_select__mirror'));
        final apiNodeRow =
            find.byKey(const ValueKey('source_pref_select_apiNode'));
        expect(mirrorRow, findsOneWidget);
        expect(apiNodeRow, findsOneWidget);
        expect(
          tester.getTopLeft(mirrorRow).dy,
          lessThan(tester.getTopLeft(apiNodeRow).dy),
        );

        _assertGroupedTextFieldGeometry(
          tester,
          sectionFinder:
              find.byKey(const ValueKey('source_settings_prefs_section')),
          expectedLabels: const ['站点账号', '站点密码', '屏蔽标签'],
          contextLabel: 'Jinmantiantang dark 390x844',
        );

        final pwField =
            find.byKey(const ValueKey('source_pref_secret_password'));
        await tester.ensureVisible(pwField);
        await tester.enterText(pwField, plainSecret);
        await tester.pump();

        final saveBtn = find.byKey(const ValueKey('source_settings_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final unavailableBanner =
            find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(unavailableBanner, findsOneWidget);
        expect(
          find.descendant(
            of: unavailableBanner,
            matching: find.textContaining('当前设备未启用密文安全存储'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: unavailableBanner,
            matching: find.textContaining(plainSecret),
          ),
          findsNothing,
        );
        expect(
          unavailableFeedbacks.any((f) => f.$1.contains(plainSecret)),
          isFalse,
        );

        // 2. Secret storage failed (encrypt throws with sensitive payload in error message)
        SharedPreferences.setMockInitialValues({});
        final prefs2 = await SharedPreferences.getInstance();
        final failingStore = PluginSourceSettingsStore(
          prefs2,
          storage: MemoryStorage(),
          encrypt: (plain) =>
              throw Exception('Keystore error for $plain sealed:abc123'),
          decrypt: (_) => throw StateError('Secret storage failed'),
        );
        final failingHub = PluginHubController(
          sourceSettingsStore: failingStore,
          onListCatalogPlugins: () async => [jm],
          onListInstalledPlugins: () async => [jm],
        );
        addTearDown(failingHub.dispose);
        failingHub.showNsfw = true;
        await failingHub.loadSavedRepositories();

        final failedFeedbacks = <(String, bool)>[];
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(
              key: const ValueKey('jm_failing_secret_page'),
              plugin: jm,
              pluginHub: failingHub,
              onStatusFeedback: ({
                required String message,
                required bool isError,
              }) =>
                  failedFeedbacks.add((message, isError)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(pwField);
        await tester.enterText(pwField, plainSecret);
        await tester.pump();
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final failedBanner =
            find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(failedBanner, findsOneWidget);
        expect(
          find.descendant(
            of: failedBanner,
            matching: find.textContaining('密文安全存储加解密失败'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: failedBanner,
            matching: find.textContaining(plainSecret),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: failedBanner,
            matching: find.textContaining('sealed:abc123'),
          ),
          findsNothing,
        );
        expect(
          failedFeedbacks.any(
            (f) => f.$1.contains(plainSecret) || f.$1.contains('sealed:abc123'),
          ),
          isFalse,
        );

        // 3. Non-Exception Error (e.g. UnsupportedError containing plaintext) is also redacted
        SharedPreferences.setMockInitialValues({});
        final prefs3 = await SharedPreferences.getInstance();
        final rawErrorStore = PluginSourceSettingsStore(
          prefs3,
          storage: MemoryStorage(),
          encrypt: (plain) =>
              throw UnsupportedError('raw_secret_echo:$plain:cipher_xyz'),
          decrypt: (_) => throw StateError('Secret storage failed'),
        );
        final rawErrorHub = PluginHubController(
          sourceSettingsStore: rawErrorStore,
          onListCatalogPlugins: () async => [jm],
          onListInstalledPlugins: () async => [jm],
        );
        addTearDown(rawErrorHub.dispose);
        rawErrorHub.showNsfw = true;
        await rawErrorHub.loadSavedRepositories();

        final rawErrorFeedbacks = <(String, bool)>[];
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(
              key: const ValueKey('jm_raw_error_secret_page'),
              plugin: jm,
              pluginHub: rawErrorHub,
              onStatusFeedback: ({
                required String message,
                required bool isError,
              }) =>
                  rawErrorFeedbacks.add((message, isError)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(pwField);
        await tester.enterText(pwField, plainSecret);
        await tester.pump();
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final rawErrorBanner =
            find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(
          find.descendant(
            of: rawErrorBanner,
            matching: find.textContaining('密文安全存储加解密失败'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: rawErrorBanner,
            matching: find.textContaining(plainSecret),
          ),
          findsNothing,
        );
        expect(
          rawErrorFeedbacks.any(
            (f) => f.$1.contains(plainSecret) || f.$1.contains('cipher_xyz'),
          ),
          isFalse,
        );
      },
    );
  });

  group('Clear site data copy, secret memory scrub on clear/close/NSFW revoke',
      () {
    testWidgets(
      'PandaChaika and Picacomic clear-site-data copy covers cookies, session tokens, and archive cache; tapping clears form state & secret memory',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final prefs = await SharedPreferences.getInstance();
        final cookieJar = PluginCookieJar(MemoryStorage());
        final bridgeCalls = <String>[];
        final bridge = SiteWebViewBridge(
          delegate: (method, args) async {
            bridgeCalls.add(method);
            return {'status': 'completed'};
          },
        );
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
          encrypt: (plain) => 'v1:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(3))),
        );
        final panda = _makePandaChaikaManifest();
        final picacomic = _makePicacomicManifest();
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          cookieJar: cookieJar,
          siteWebViewBridge: bridge,
          onListCatalogPlugins: () async => [panda, picacomic],
          onListInstalledPlugins: () async => [panda, picacomic],
        );
        addTearDown(hub.dispose);
        hub.showNsfw = true;
        await hub.loadSavedRepositories();

        // 1. PandaChaika (no custom preferences) clearly documents Cookie, session token & archive cache partition
        await tester.pumpWidget(
          _wrapApp(SourceSettingsPage(plugin: panda, pluginHub: hub)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('source_settings_prefs_section')),
          findsNothing,
        );
        final clearRow =
            find.byKey(const ValueKey('source_settings_clear_site_data_row'));
        expect(clearRow, findsOneWidget);
        expect(
          find.descendant(
            of: clearRow,
            matching: find.textContaining('Cookie'),
          ),
          findsAtLeastNWidgets(1),
        );
        expect(
          find.descendant(
            of: clearRow,
            matching: find.textContaining('登录会话令牌'),
          ),
          findsAtLeastNWidgets(1),
        );
        expect(
          find.descendant(
            of: clearRow,
            matching: find.textContaining('归档缓存分区'),
          ),
          findsAtLeastNWidgets(1),
        );

        await tester.tap(clearRow);
        await tester.pumpAndSettle();
        final pandaBanner =
            find.byKey(const ValueKey('source_settings_feedback_banner'));
        expect(
          find.descendant(
            of: pandaBanner,
            matching: find.textContaining('归档缓存'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pandaBanner,
            matching: find.textContaining('登录会话令牌'),
          ),
          findsOneWidget,
        );

        // 2. Picacomic: enter & reveal password + edit unsaved username -> tap Clear Site Data ->
        // secret controller text immediately cleared, reveal toggle reset, unsaved form state cleared
        await settingsStore.write(picacomic, 'username', 'saved_user');
        await settingsStore.write(picacomic, 'password', 'SavedSecret#1');
        await tester.pumpWidget(
          _wrapApp(
            SourceSettingsPage(
              key: const ValueKey('pica_clear_test_page'),
              plugin: picacomic,
              pluginHub: hub,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final usernameFinder =
            find.byKey(const ValueKey('source_pref_text_username'));
        final passwordFinder =
            find.byKey(const ValueKey('source_pref_secret_password'));
        final toggleFinder =
            find.byKey(const ValueKey('source_pref_secret_toggle_password'));

        await tester.enterText(usernameFinder, 'unsaved_edited_user');
        await tester.enterText(passwordFinder, 'TypedInMemorySecret#2');
        await tester.tap(toggleFinder);
        await tester.pump();

        final pwController =
            tester.widget<TextField>(passwordFinder).controller!;
        final userController =
            tester.widget<TextField>(usernameFinder).controller!;
        expect(pwController.text, 'TypedInMemorySecret#2');
        expect(tester.widget<TextField>(passwordFinder).obscureText, isFalse);

        await tester.ensureVisible(clearRow);
        await tester.tap(clearRow);
        await tester.pumpAndSettle();

        expect(pwController.text, isEmpty);
        expect(tester.widget<TextField>(passwordFinder).obscureText, isTrue);
        expect(userController.text, 'saved_user');
        expect(bridgeCalls, contains('clearSiteWebViewCookies'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'closing SourceSettingsSheet scrubs secret TextEditingController before dispose, and disabling NSFW immediately scrubs memory and closes sheet',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final prefs = await SharedPreferences.getInstance();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
          encrypt: (plain) => 'v1:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(3))),
        );
        final picacomic = _makePicacomicManifest();
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          onListCatalogPlugins: () async => [picacomic],
          onListInstalledPlugins: () async => [picacomic],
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
                    key: const ValueKey('open_pica_settings'),
                    onPressed: () => showSourceSettingsSheet(
                      ctx,
                      plugin: picacomic,
                      pluginHub: hub,
                    ),
                    child: const Text('打开哔咔设置'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open sheet, type secret, close via back button -> controller cleared before dispose
        await tester.tap(find.byKey(const ValueKey('open_pica_settings')));
        await tester.pumpAndSettle();

        final passwordFinder =
            find.byKey(const ValueKey('source_pref_secret_password'));
        await tester.enterText(passwordFinder, 'DisposeScrubSecret!1');
        await tester.pump();

        final observedTexts = <String>[];
        final firstController =
            tester.widget<TextField>(passwordFinder).controller!;
        firstController.addListener(() {
          observedTexts.add(firstController.text);
        });
        expect(firstController.text, 'DisposeScrubSecret!1');

        await tester.tap(find.byKey(const ValueKey('source_settings_back_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('source_settings_sheet')), findsNothing);
        expect(observedTexts, isNotEmpty);
        expect(observedTexts.last, isEmpty);
        expect(firstController.text, isEmpty);

        // 2. Re-open sheet, type secret, disable NSFW -> immediately scrubbed synchronously & closed
        await tester.tap(find.byKey(const ValueKey('open_pica_settings')));
        await tester.pumpAndSettle();
        await tester.enterText(passwordFinder, 'NsfwRevokeSecret!2');
        await tester.pump();

        final secondController =
            tester.widget<TextField>(passwordFinder).controller!;
        expect(secondController.text, 'NsfwRevokeSecret!2');

        hub.showNsfw = false;
        // Synchronous scrub on listener notification before next frame settles
        expect(secondController.text, isEmpty);

        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('source_settings_page')), findsNothing);
        expect(find.byKey(const ValueKey('source_settings_sheet')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('48dp Android 3-button nav bar safe area, narrow & desktop layouts', () {
    testWidgets(
      'standalone SourceSettingsSheet and SourceSettingsPage clear MediaQueryData(padding: bottom 48) without overflow or clipping on 390x844 and narrow 320x640',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
          encrypt: (plain) => 'v1:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(3))),
        );
        final jm = _makeJinmantiantangManifest();
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          onListCatalogPlugins: () async => [jm],
          onListInstalledPlugins: () async => [jm],
        );
        addTearDown(hub.dispose);
        hub.showNsfw = true;
        await hub.loadSavedRepositories();

        for (final size in const [Size(390, 844), Size(320, 640)]) {
          _setViewport(tester, size);

          // A. Standalone SourceSettingsSheet with MediaQueryData(padding: EdgeInsets.only(bottom: 48))
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: SourceSettingsSheet(plugin: jm, pluginHub: hub),
              ),
              padding: const EdgeInsets.only(bottom: 48),
              viewPadding: EdgeInsets.zero,
              textScale: 1.2,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'standalone $size');

          final scrollFinder = find.byType(SingleChildScrollView);
          await tester.drag(scrollFinder, const Offset(0, -1200));
          await tester.pumpAndSettle();

          final actionsSection = find.byKey(
            const ValueKey('source_settings_actions_section'),
          );
          final resetRow =
              find.byKey(const ValueKey('source_settings_reset_row'));
          expect(resetRow, findsOneWidget, reason: 'standalone $size reset row');
          final actionsRect = tester.getRect(actionsSection);
          final resetRect = tester.getRect(resetRow);
          expect(
            actionsRect.bottom,
            lessThanOrEqualTo(size.height - 48),
            reason:
                'standalone $size actions section (including footer) must clear 48dp nav bar padding',
          );
          expect(
            resetRect.bottom,
            lessThanOrEqualTo(size.height - 48),
            reason:
                'standalone $size bottom action must clear 48dp nav bar padding',
          );
          expect(
            resetRect.right,
            lessThanOrEqualTo(size.width),
            reason: 'standalone $size horizontal clipping check',
          );

          // B. SourceSettingsPage with MediaQueryData(padding: EdgeInsets.only(bottom: 48))
          await tester.pumpWidget(
            _wrapApp(
              SourceSettingsPage(
                key: ValueKey('page_$size'),
                plugin: jm,
                pluginHub: hub,
              ),
              padding: const EdgeInsets.only(bottom: 48),
              viewPadding: EdgeInsets.zero,
              textScale: 1.2,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'page $size');

          await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1200));
          await tester.pumpAndSettle();
          final pageActionsRect = tester.getRect(actionsSection);
          final pageResetRect = tester.getRect(resetRow);
          expect(
            pageActionsRect.bottom,
            lessThanOrEqualTo(size.height - 48),
            reason:
                'page $size actions section (including footer) must clear 48dp nav bar padding',
          );
          expect(
            pageResetRect.bottom,
            lessThanOrEqualTo(size.height - 48),
            reason: 'page $size bottom action must clear 48dp nav bar padding',
          );
        }
      },
    );

    testWidgets(
      'desktop wide (1024x720 and 840x540) modal Dialog renders Jinmantiantang without overflow or button clipping',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final settingsStore = PluginSourceSettingsStore(
          prefs,
          storage: MemoryStorage(),
          encrypt: (plain) => 'v1:${base64Encode(utf8.encode(plain))}',
          decrypt: (sealed) => utf8.decode(base64Decode(sealed.substring(3))),
        );
        final jm = _makeJinmantiantangManifest();
        final hub = PluginHubController(
          sourceSettingsStore: settingsStore,
          onListCatalogPlugins: () async => [jm],
          onListInstalledPlugins: () async => [jm],
        );
        addTearDown(hub.dispose);
        hub.showNsfw = true;
        await hub.loadSavedRepositories();

        for (final size in const [Size(1024, 720), Size(840, 540)]) {
          _setViewport(tester, size);
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: FilledButton(
                      key: ValueKey('open_desktop_$size'),
                      onPressed: () => showSourceSettingsSheet(
                        ctx,
                        plugin: jm,
                        pluginHub: hub,
                      ),
                      child: const Text('打开桌面设置'),
                    ),
                  ),
                ),
              ),
              padding: const EdgeInsets.only(bottom: 48),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(ValueKey('open_desktop_$size')));
          await tester.pumpAndSettle();

          expect(find.byType(Dialog), findsOneWidget, reason: 'desktop $size');
          expect(
            find.byKey(const ValueKey('source_settings_sheet')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull, reason: 'desktop $size');

          final dialogRect = tester.getRect(find.byType(Dialog));
          expect(dialogRect.bottom, lessThanOrEqualTo(size.height - 48));
          expect(dialogRect.right, lessThanOrEqualTo(size.width));

          final scrollFinder = find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(SingleChildScrollView),
          );
          await tester.drag(scrollFinder, const Offset(0, -1000));
          await tester.pumpAndSettle();

          final resetRow =
              find.byKey(const ValueKey('source_settings_reset_row'));
          final resetRect = tester.getRect(resetRow);
          expect(resetRect.bottom, lessThanOrEqualTo(dialogRect.bottom));
          expect(tester.takeException(), isNull);

          Navigator.of(tester.element(find.byType(Dialog))).pop();
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
