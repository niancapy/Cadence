import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/guoapp_import_sheet.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const String _sampleMainJs = '''
exports.categories = function() { return [{ id: '1', name: '热门' }]; };
exports.catalogPage = function() { return { items: [], hasMore: false }; };
exports.detail = function() { return { drama: {}, chapters: [] }; };
exports.resolveMedia = function() { return { url: 'https://cdn.example/video.m3u8' }; };
''';

GuoappModuleBundle _makeBundle({
  String id = 'demo_vod',
  String name = '星河影视模块',
  String version = '1.2.0',
  int api = 1,
  bool adult = false,
  String? lang,
  List<String> hosts = const ['api.demo.invalid', '*.cdn.demo.invalid'],
  Map<String, dynamic>? dynamicHosts,
  List<String> capabilities = const ['search', 'rankings'],
  String description = '通用脱敏测试影视源',
}) {
  final manifestMap = <String, dynamic>{
    'id': id,
    'name': name,
    'version': version,
    'runtime': 'js',
    'api': api,
    'adult': adult,
    if (lang != null) 'lang': lang,
    'hosts': hosts,
    if (dynamicHosts != null) 'dynamicHosts': dynamicHosts,
    if (capabilities.isNotEmpty) 'capabilities': capabilities,
    if (description.isNotEmpty) 'description': description,
  };
  return GuoappModuleBundle.fromRawPair(
    manifestBytes: Uint8List.fromList(utf8.encode(jsonEncode(manifestMap))),
    codeBytes: Uint8List.fromList(utf8.encode(_sampleMainJs)),
  );
}

GuoappImportPreview _makePreview({
  GuoappModuleBundle? bundle,
  String sourceHint = 'demo-repo.invalid',
  bool willOverwriteExisting = false,
  String? existingVersion,
}) {
  return GuoappImportPreview(
    bundle: bundle ?? _makeBundle(),
    sourceHint: sourceHint,
    willOverwriteExisting: willOverwriteExisting,
    existingVersion: existingVersion,
  );
}

Widget _wrapApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  MediaQueryData? mediaQuery,
}) {
  final app = MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    darkTheme: buildCadenceDarkTheme(SessionMode.solo),
    themeMode:
        brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    home: child,
  );
  if (mediaQuery == null) return app;
  return MediaQuery(data: mediaQuery, child: app);
}

void _assertNoForbiddenCopy(WidgetTester tester) {
  for (final widget in tester.allWidgets) {
    if (widget is Text) {
      final text = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      expect(text, isNot(contains('片源')));
      expect(text, isNot(contains('同看')));
    } else if (widget is TextField) {
      final dec = widget.decoration;
      for (final field in [dec?.labelText, dec?.hintText, dec?.helperText, dec?.errorText]) {
        if (field != null) {
          expect(field, isNot(contains('片源')));
          expect(field, isNot(contains('同看')));
        }
      }
    }
  }
}

void main() {
  group('Form validation across 3 import modes', () {
    testWidgets(
      'rejects non-HTTPS, malformed, userInfo, and fragment URLs without invoking prepare callback',
      (tester) async {
        var zipCalls = 0;
        String? preparedUrl;
        final preview = _makePreview();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  onPrepareZipUrl: (url) async {
                    zipCalls++;
                    preparedUrl = url;
                    return preview;
                  },
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onPrepareLocalPath: (_) async => preview,
                  onCommitImport: (b) async => b.manifest.toPluginManifest(
                    repoUrl: PluginHubController.localPluginRepoUrl,
                    mainJsSha256: b.mainJsSha256,
                  ),
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );

        // 1. Empty submit rejected.
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(zipCalls, 0);
        expect(
          find.byKey(const ValueKey('guoapp_import_error_banner')),
          findsOneWidget,
        );
        expect(find.text('请输入 HTTPS .zip 模块包链接'), findsAtLeastNWidgets(1));

        // 2. Non-HTTPS URL rejected in real time and on submit.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'http://insecure.invalid/demo.zip',
        );
        await tester.pump();
        expect(find.text('仅支持 HTTPS 链接（已拒绝非加密协议）'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(zipCalls, 0);
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsNothing);

        // 3. Credentials in URL rejected.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://user:pass@cdn.invalid/demo.zip',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(zipCalls, 0);
        expect(find.text('链接不允许包含账号或凭证信息'), findsAtLeastNWidgets(1));

        // 4. Fragment in URL rejected.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://cdn.invalid/demo.zip#section',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(zipCalls, 0);
        expect(find.text('链接不允许包含 # 锚点片段'), findsAtLeastNWidgets(1));

        // 5. Valid HTTPS URL with outer spaces trims and succeeds.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          '  https://cdn.invalid/modules/demo.zip  ',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        expect(zipCalls, 1);
        expect(preparedUrl, 'https://cdn.invalid/modules/demo.zip');
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);
        expect(find.byKey(const ValueKey('guoapp_import_confirm_btn')), findsOneWidget);
        _assertNoForbiddenCopy(tester);
      },
    );

    testWidgets(
      'validates pasted manifest.json and main.js in real time and rejects invalid JSON or missing fields',
      (tester) async {
        var pasteCalls = 0;
        String? gotManifest;
        String? gotMainJs;
        final preview = _makePreview();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({required manifestJson, required mainJs}) async {
                    pasteCalls++;
                    gotManifest = manifestJson;
                    gotMainJs = mainJs;
                    return preview;
                  },
                  onPrepareLocalPath: (_) async => preview,
                  onCommitImport: (b) async => b.manifest.toPluginManifest(
                    repoUrl: PluginHubController.localPluginRepoUrl,
                    mainJsSha256: b.mainJsSha256,
                  ),
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('guoapp_mode_paste')));
        await tester.pumpAndSettle();

        // 1. Invalid JSON shows real-time error and blocks submit.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_manifest_input')),
          '{bad json',
        );
        await tester.pump();
        expect(
          find.text('manifest.json 不是合法的 JSON 对象，请检查语法'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(pasteCalls, 0);

        // 2. Valid JSON missing boolean adult flag is rejected.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_manifest_input')),
          jsonEncode({
            'id': 'demo_vod',
            'name': '星河影视模块',
            'version': '1.2.0',
            'runtime': 'js',
            'api': 1,
            'hosts': ['api.demo.invalid'],
          }),
        );
        await tester.pump();
        expect(
          find.text('manifest.json 缺少合法的 adult 布尔分级标记'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(pasteCalls, 0);

        // 3. Valid manifest.json with empty main.js is rejected.
        final validManifestJson = jsonEncode({
          'id': 'demo_vod',
          'name': '星河影视模块',
          'version': '1.2.0',
          'runtime': 'js',
          'api': 1,
          'adult': false,
          'hosts': ['api.demo.invalid'],
        });
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_manifest_input')),
          validManifestJson,
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(pasteCalls, 0);
        expect(find.text('请粘贴 main.js 脚本代码'), findsAtLeastNWidgets(1));

        // 4. Fill valid main.js and submit -> succeeds.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_main_js_input')),
          _sampleMainJs,
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        expect(pasteCalls, 1);
        expect(gotManifest, validManifestJson);
        expect(gotMainJs, _sampleMainJs);
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);
        _assertNoForbiddenCopy(tester);
      },
    );

    testWidgets(
      'validates desktop local .zip path mode, strips quotes, and hides mode when disabled',
      (tester) async {
        var localCalls = 0;
        String? capturedPath;
        final preview = _makePreview(sourceHint: 'demo.zip');

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  enableLocalPathMode: true,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onPrepareLocalPath: (path) async {
                    localCalls++;
                    capturedPath = path;
                    return preview;
                  },
                  onCommitImport: (b) async => b.manifest.toPluginManifest(
                    repoUrl: PluginHubController.localPluginRepoUrl,
                    mainJsSha256: b.mainJsSha256,
                  ),
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('guoapp_mode_local_path')));
        await tester.pumpAndSettle();

        // 1. Empty path rejected.
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(localCalls, 0);
        expect(find.text('请输入本机 .zip 模块包路径'), findsAtLeastNWidgets(1));

        // 2. Non-.zip path rejected.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_local_path_input')),
          r'D:\downloads\demo.tar.gz',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(localCalls, 0);
        expect(find.text('仅支持 .zip 后缀的模块压缩包路径'), findsAtLeastNWidgets(1));

        // 3. HTTPS URL pasted in local path directs user to HTTPS mode.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_local_path_input')),
          'https://cdn.invalid/demo.zip',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pump();
        expect(localCalls, 0);
        expect(
          find.text('检测到网络链接，请切换至「HTTPS 链接」模式导入'),
          findsAtLeastNWidgets(1),
        );

        // 4. Quoted Windows path strips quotes and succeeds.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_local_path_input')),
          r'"D:\downloads\demo-module.zip"',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();
        expect(localCalls, 1);
        expect(capturedPath, r'D:\downloads\demo-module.zip');
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);

        // 5. Rebuilding with enableLocalPathMode: false hides local path segment
        //    and falls back safely to zipUrl mode.
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  enableLocalPathMode: false,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onPrepareLocalPath: (_) async => preview,
                  onCommitImport: (b) async => b.manifest.toPluginManifest(
                    repoUrl: PluginHubController.localPluginRepoUrl,
                    mainJsSha256: b.mainJsSha256,
                  ),
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('guoapp_mode_local_path')), findsNothing);
        expect(find.byKey(const ValueKey('guoapp_zip_url_input')), findsOneWidget);
      },
    );
  });

  group('Security preview, dynamicHosts risk, and NSFW hard blocking', () {
    testWidgets(
      'displays hosts, dynamicHosts warning, overwrite hint, and blocks adult import when showNsfw is false',
      (tester) async {
        final adultBundle = _makeBundle(
          id: 'night_vod',
          name: '午夜影院模块',
          lang: 'zh-TW',
          version: '2.1.0',
          api: 2,
          adult: true,
          hosts: const ['nav.night.invalid'],
          dynamicHosts: {
            'mode': 'discovered',
            'sources': ['https://nav.night.invalid/nav'],
            'max': 4,
            'httpsOnly': true,
            'includeSubdomains': false,
          },
          capabilities: const ['search', 'account'],
        );
        final preview = _makePreview(
          bundle: adultBundle,
          sourceHint: 'night.invalid',
          willOverwriteExisting: true,
          existingVersion: '2.0.0',
        );

        var commitCalls = 0;
        var importedCalls = 0;

        Widget buildHarness({required bool showNsfw}) {
          return _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: showNsfw,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onCommitImport: (b) async {
                    commitCalls++;
                    return b.manifest.toPluginManifest(
                      repoUrl: PluginHubController.localPluginRepoUrl,
                      mainJsSha256: b.mainJsSha256,
                    );
                  },
                  onImported: (_) => importedCalls++,
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHarness(showNsfw: false));
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://night.invalid/mod.zip',
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);
        expect(find.text('午夜影院模块'), findsOneWidget);
        expect(find.text('小果 API v2'), findsOneWidget);
        expect(find.byKey(const ValueKey('guoapp_preview_hosts_list')), findsOneWidget);
        expect(find.text('nav.night.invalid'), findsOneWidget);
        // Strict 10-surface dual gate: 18+ capsule stays hidden when showNsfw == false;
        // only the blocked notice and disabled confirm button are shown.
        expect(find.byKey(const ValueKey('guoapp_preview_nsfw_badge')), findsNothing);
        expect(find.byKey(const ValueKey('guoapp_preview_lang_badge')), findsOneWidget);
        expect(find.text('繁中'), findsOneWidget);
        expect(find.text('18+'), findsNothing);
        expect(find.textContaining('显示 18+'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('guoapp_preview_dynamic_warning')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('guoapp_preview_overwrite_hint')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_blocked_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('暂不支持站点账号登录'), findsOneWidget);

        // Confirm button MUST be strictly disabled while showNsfw == false.
        final confirmBtnFinder =
            find.byKey(const ValueKey('guoapp_import_confirm_btn'));
        final confirmButton = tester.widget<FilledButton>(confirmBtnFinder);
        expect(confirmButton.onPressed, isNull);
        await tester.ensureVisible(confirmBtnFinder);
        await tester.tap(confirmBtnFinder, warnIfMissed: false);
        await tester.pump();
        expect(commitCalls, 0);
        expect(importedCalls, 0);

        // Flip showNsfw to true -> block banner disappears, 18+ capsule appears & import succeeds.
        await tester.pumpWidget(buildHarness(showNsfw: true));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_badge')),
          findsOneWidget,
        );
        expect(find.text('18+'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_blocked_banner')),
          findsNothing,
        );
        final enabledButton = tester.widget<FilledButton>(confirmBtnFinder);
        expect(enabledButton.onPressed, isNotNull);

        await tester.ensureVisible(confirmBtnFinder);
        await tester.tap(confirmBtnFinder);
        await tester.pumpAndSettle();

        expect(commitCalls, 1);
        expect(importedCalls, 1);
        _assertNoForbiddenCopy(tester);
      },
    );

    testWidgets(
      'aborts in-flight adult commit if showNsfw turns false before commit completes',
      (tester) async {
        final adultBundle = _makeBundle(
          id: 'race_adult',
          name: '竞态成人源',
          adult: true,
        );
        final preview = _makePreview(bundle: adultBundle);
        final commitCompleter = Completer<PluginManifest>();
        var importedCalls = 0;

        Widget buildHarness({required bool showNsfw}) {
          return _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: showNsfw,
                  onPrepareZipUrl: (_) async => preview,
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onCommitImport: (_) => commitCompleter.future,
                  onImported: (_) => importedCalls++,
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHarness(showNsfw: true));
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://cdn.invalid/race.zip',
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        final confirmFinder =
            find.byKey(const ValueKey('guoapp_import_confirm_btn'));
        await tester.ensureVisible(confirmFinder);
        await tester.tap(confirmFinder);
        await tester.pump();

        // Turn off showNsfw while commit is still pending.
        await tester.pumpWidget(buildHarness(showNsfw: false));
        await tester.pump();

        commitCompleter.complete(
          adultBundle.manifest.toPluginManifest(
            repoUrl: PluginHubController.localPluginRepoUrl,
            mainJsSha256: adultBundle.mainJsSha256,
          ),
        );
        await tester.pumpAndSettle();

        expect(importedCalls, 0);
        expect(
          find.byKey(const ValueKey('guoapp_import_error_banner')),
          findsOneWidget,
        );
      },
    );
  });

  group('Double-submit protection, cancellation, invalidation & sanitized errors', () {
    testWidgets(
      'prevents duplicate prepare and commit calls while busy and ignores cancelled prepare results',
      (tester) async {
        final bundle = _makeBundle();
        final preview = _makePreview(bundle: bundle);
        final firstPrepare = Completer<GuoappImportPreview>();
        final commitCompleter = Completer<PluginManifest>();
        var prepareCalls = 0;
        var commitCalls = 0;
        var cancelCalls = 0;
        PluginManifest? importedResult;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  onPrepareZipUrl: (_) {
                    prepareCalls++;
                    if (prepareCalls == 1) return firstPrepare.future;
                    return Future.value(preview);
                  },
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onCommitImport: (_) {
                    commitCalls++;
                    return commitCompleter.future;
                  },
                  onImported: (m) => importedResult = m,
                  onCancel: () => cancelCalls++,
                ),
              ),
            ),
          ),
        );

        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://cdn.invalid/demo.zip',
        );
        await tester.pump();

        final parseBtn = find.byKey(const ValueKey('guoapp_parse_preview_btn'));
        await tester.tap(parseBtn);
        await tester.pump();

        // Second tap while preparing must be ignored.
        expect(tester.widget<FilledButton>(parseBtn).onPressed, isNull);
        await tester.tap(parseBtn, warnIfMissed: false);
        await tester.pump();
        expect(prepareCalls, 1);

        // Cancel during in-flight prepare invalidates late completion.
        await tester.tap(find.byKey(const ValueKey('guoapp_import_cancel_btn')));
        await tester.pump();
        expect(cancelCalls, 1);

        firstPrepare.complete(preview);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsNothing);

        // Second prepare succeeds and shows preview.
        await tester.tap(parseBtn);
        await tester.pumpAndSettle();
        expect(prepareCalls, 2);
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsOneWidget);

        // Editing input invalidates stale preview.
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://cdn.invalid/demo-v2.zip',
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('guoapp_preview_card')), findsNothing);
        expect(find.byKey(const ValueKey('guoapp_import_confirm_btn')), findsNothing);

        // Re-parse and commit with double-tap guard.
        await tester.tap(parseBtn);
        await tester.pumpAndSettle();

        final confirmBtn =
            find.byKey(const ValueKey('guoapp_import_confirm_btn'));
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pump();

        expect(tester.widget<FilledButton>(confirmBtn).onPressed, isNull);
        await tester.tap(confirmBtn, warnIfMissed: false);
        await tester.pump();
        expect(commitCalls, 1);

        final expectedManifest = bundle.manifest.toPluginManifest(
          repoUrl: PluginHubController.localPluginRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );
        commitCompleter.complete(expectedManifest);
        await tester.pumpAndSettle();

        expect(importedResult, isNotNull);
        expect(importedResult!.id, 'demo_vod');
        expect(importedResult!.engine, 'guoapp');
      },
    );

    testWidgets(
      'sanitizes prepare and commit errors without leaking URLs, paths, cookies, or tokens',
      (tester) async {
        final preview = _makePreview();
        Object nextError = Exception(
          'GET https://secret.invalid/private.zip?token=super_secret_999 '
          r'Cookie: sid=abc123 C:\Users\admin\secret.zip',
        );
        var failCommit = false;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: GuoappImportPanel(
                  showNsfw: false,
                  onPrepareZipUrl: (_) async {
                    if (!failCommit) throw nextError;
                    return preview;
                  },
                  onPreparePaste: ({required manifestJson, required mainJs}) async =>
                      preview,
                  onCommitImport: (_) async => throw nextError,
                  onImported: (_) {},
                ),
              ),
            ),
          ),
        );

        await tester.enterText(
          find.byKey(const ValueKey('guoapp_zip_url_input')),
          'https://cdn.invalid/demo.zip',
        );

        // 1. Raw exception containing URL/token/cookie/path is fully sanitized.
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        final bannerFinder =
            find.byKey(const ValueKey('guoapp_import_error_banner'));
        expect(bannerFinder, findsOneWidget);
        final bannerText1 = tester
            .widget<Text>(
              find.descendant(of: bannerFinder, matching: find.byType(Text)),
            )
            .data!;
        expect(bannerText1, '导入失败，请检查模块内容或网络状态后重试');
        expect(bannerText1, isNot(contains('secret.invalid')));
        expect(bannerText1, isNot(contains('super_secret_999')));
        expect(bannerText1, isNot(contains('sid=abc123')));
        expect(bannerText1, isNot(contains(r'C:\Users')));

        // 2. DioException HTTP 404 shows clean status without URL.
        nextError = DioException(
          requestOptions: RequestOptions(path: 'https://secret.invalid/a.zip'),
          response: Response(
            requestOptions:
                RequestOptions(path: 'https://secret.invalid/a.zip'),
            statusCode: 404,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();
        expect(
          find.text('下载模块包失败（HTTP 404），请确认链接可访问'),
          findsOneWidget,
        );

        // 3. Zip-Slip / FileSystemException / SHA-256 / Commit failure sanitization.
        expect(
          sanitizeGuoappImportError(
            const FileSystemException('Cannot open', r'C:\Users\admin\x.zip'),
          ),
          '无法读取本机压缩包文件，请检查路径是否存在及访问权限',
        );
        expect(
          sanitizeGuoappImportError(
            const FormatException('Zip-Slip path traversal detected'),
          ),
          '模块压缩包格式无效或未通过安全校验（需包含 manifest.json 与 main.js）',
        );
        expect(
          sanitizeGuoappImportError(
            const FormatException('manifest.json SHA-256 verification failed'),
          ),
          '模块完整性校验失败（SHA-256 不匹配），已阻止导入',
        );
        expect(
          sanitizeGuoappImportError(
            const PluginHubException(
              'Failed https://leak.invalid/a.zip Authorization: Bearer xyz',
            ),
          ),
          '导入失败，请检查模块内容后重试',
        );

        // 4. Commit error surfaces sanitized message on error banner.
        failCommit = true;
        nextError = const FormatException('URL host blocked by SSRF policy');
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();
        final confirmBtn =
            find.byKey(const ValueKey('guoapp_import_confirm_btn'));
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        expect(find.text('目标地址未通过安全策略校验，已拦截访问'), findsOneWidget);
      },
    );
  });

  group('4 viewports, 48dp Android nav bar, warm-up protection & light/dark themes', () {
    final viewports = <({
      String name,
      Size size,
      EdgeInsets viewPadding,
      EdgeInsets padding,
      EdgeInsets viewInsets,
    })>[
      (
        name: 'mobile portrait 390x844 (48dp nav bar, padding=48)',
        size: const Size(390, 844),
        viewPadding: const EdgeInsets.only(bottom: 48),
        padding: const EdgeInsets.only(bottom: 48),
        viewInsets: EdgeInsets.zero,
      ),
      (
        name: 'mobile portrait 390x844 (48dp nav bar, consumed padding=0)',
        size: const Size(390, 844),
        viewPadding: const EdgeInsets.only(bottom: 48),
        padding: EdgeInsets.zero,
        viewInsets: EdgeInsets.zero,
      ),
      (
        name: 'mobile landscape 844x390 (with 180dp keyboard)',
        size: const Size(844, 390),
        viewPadding: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        viewInsets: const EdgeInsets.only(bottom: 180),
      ),
      (
        name: 'tablet 768x1024',
        size: const Size(768, 1024),
        viewPadding: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        viewInsets: EdgeInsets.zero,
      ),
      (
        name: 'desktop 1280x800',
        size: const Size(1280, 800),
        viewPadding: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        viewInsets: EdgeInsets.zero,
      ),
    ];

    for (final vp in viewports) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        testWidgets(
          'zero overflow on ${vp.name} (${brightness.name}) across paste mode and preview',
          (tester) async {
            tester.view.physicalSize = vp.size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final dynamicPreview = _makePreview(
              bundle: _makeBundle(
                api: 2,
                adult: true,
                hosts: const ['api.demo.invalid', 'cdn.demo.invalid'],
                dynamicHosts: {
                  'mode': 'script',
                  'max': 4,
                  'httpsOnly': true,
                  'includeSubdomains': true,
                },
              ),
              willOverwriteExisting: true,
              existingVersion: '1.0.0',
            );

            final mq = MediaQueryData(
              size: vp.size,
              viewPadding: vp.viewPadding,
              padding: vp.padding,
              viewInsets: vp.viewInsets,
            );

            await tester.pumpWidget(
              _wrapApp(
                Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: GuoappImportPanel(
                      showNsfw: true,
                      onPrepareZipUrl: (_) async => dynamicPreview,
                      onPreparePaste: ({
                        required manifestJson,
                        required mainJs,
                      }) async =>
                          dynamicPreview,
                      onPrepareLocalPath: (_) async => dynamicPreview,
                      onCommitImport: (b) async => b.manifest.toPluginManifest(
                        repoUrl: PluginHubController.localPluginRepoUrl,
                        mainJsSha256: b.mainJsSha256,
                      ),
                      onImported: (_) {},
                      onCancel: () {},
                    ),
                  ),
                ),
                brightness: brightness,
                mediaQuery: mq,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // Switch to paste mode, fill valid manifest & main.js, and parse preview.
            await tester.tap(find.byKey(const ValueKey('guoapp_mode_paste')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            await tester.enterText(
              find.byKey(const ValueKey('guoapp_manifest_input')),
              jsonEncode(dynamicPreview.bundle.manifest.toJson()),
            );
            await tester.enterText(
              find.byKey(const ValueKey('guoapp_main_js_input')),
              _sampleMainJs,
            );
            await tester.pump();

            final parseBtn =
                find.byKey(const ValueKey('guoapp_parse_preview_btn'));
            await tester.ensureVisible(parseBtn);
            await tester.tap(parseBtn);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            expect(
              find.byKey(const ValueKey('guoapp_preview_card')),
              findsOneWidget,
            );
            final language =
                find.byKey(const ValueKey('guoapp_preview_lang_badge'));
            final adult =
                find.byKey(const ValueKey('guoapp_preview_nsfw_badge'));
            expect(find.descendant(of: language, matching: find.text('中文')),
                findsOneWidget);
            expect(find.descendant(of: adult, matching: find.text('18+')),
                findsOneWidget);
            final cs = Theme.of(tester.element(adult)).colorScheme;
            expect(cs.brightness, brightness);
            expect(tester.widget<Text>(find.text('18+')).style!.color,
                cs.onErrorContainer);
            expect(tester.widget<Text>(find.text('中文')).style!.color,
                cs.onSecondaryContainer);
            expect(tester.widget<Text>(find.text('影视')).style!.color,
                cs.onPrimaryContainer);

            // Verify bottom clearance against Android 48dp 3-button nav bar.
            if (vp.viewPadding.bottom > 0) {
              final panelScroll = tester.getRect(
                find.byKey(const ValueKey('guoapp_import_panel')),
              );
              expect(
                panelScroll.bottom,
                lessThanOrEqualTo(vp.size.height - vp.viewPadding.bottom),
              );
            }

            _assertNoForbiddenCopy(tester);
          },
        );
      }
    }

    testWidgets(
      'recovers cleanly from 0x0 and 10x10 warm-up viewports without layout errors',
      (tester) async {
        final preview = _makePreview();

        Widget buildAt(Size size) {
          return _wrapApp(
            Scaffold(
              body: GuoappImportPanel(
                showNsfw: false,
                onPrepareZipUrl: (_) async => preview,
                onPreparePaste: ({required manifestJson, required mainJs}) async =>
                    preview,
                onCommitImport: (b) async => b.manifest.toPluginManifest(
                  repoUrl: PluginHubController.localPluginRepoUrl,
                  mainJsSha256: b.mainJsSha256,
                ),
                onImported: (_) {},
              ),
            ),
            mediaQuery: MediaQueryData(size: size),
          );
        }

        // 0x0 warm-up frame
        tester.view.physicalSize = Size.zero;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildAt(Size.zero));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('guoapp_import_panel')), findsNothing);

        // 10x10 tiny positive warm-up frame
        tester.view.physicalSize = const Size(10, 10);
        await tester.pumpWidget(buildAt(const Size(10, 10)));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('guoapp_import_panel')), findsNothing);

        // Recover to normal mobile portrait viewport
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(buildAt(const Size(390, 844)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('guoapp_import_panel')), findsOneWidget);
        expect(find.byKey(const ValueKey('guoapp_zip_url_input')), findsOneWidget);
      },
    );

    testWidgets(
      'showGuoappImportSheet works cleanly as dialog on desktop and bottom sheet on mobile',
      (tester) async {
        final bundle = _makeBundle();
        final preview = _makePreview(bundle: bundle);
        final expectedManifest = bundle.manifest.toPluginManifest(
          repoUrl: PluginHubController.localPluginRepoUrl,
          mainJsSha256: bundle.mainJsSha256,
        );

        for (final size in [const Size(1280, 800), const Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          PluginManifest? modalResult;
          await tester.pumpWidget(
            _wrapApp(
              Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () async {
                        modalResult = await showGuoappImportSheet(
                          context,
                          showNsfw: false,
                          onPrepareZipUrl: (_) async => preview,
                          onPreparePaste: ({
                            required manifestJson,
                            required mainJs,
                          }) async =>
                              preview,
                          onPrepareLocalPath: (_) async => preview,
                          onCommitImport: (_) async => expectedManifest,
                        );
                      },
                      child: const Text('打开导入'),
                    ),
                  ),
                ),
              ),
              mediaQuery: MediaQueryData(
                size: size,
                viewPadding: size.width < 680
                    ? const EdgeInsets.only(bottom: 48)
                    : EdgeInsets.zero,
                padding: size.width < 680
                    ? const EdgeInsets.only(bottom: 48)
                    : EdgeInsets.zero,
              ),
            ),
          );

          await tester.tap(find.text('打开导入'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          if (size.width >= 680) {
            expect(find.byType(AlertDialog), findsOneWidget);
          } else {
            expect(find.byType(AlertDialog), findsNothing);
          }

          await tester.enterText(
            find.byKey(const ValueKey('guoapp_zip_url_input')),
            'https://cdn.invalid/demo.zip',
          );
          await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
          await tester.pumpAndSettle();

          final confirmBtn =
              find.byKey(const ValueKey('guoapp_import_confirm_btn'));
          await tester.ensureVisible(confirmBtn);
          await tester.tap(confirmBtn);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(modalResult?.id, 'demo_vod');
          expect(modalResult?.engine, 'guoapp');
        }
        addTearDown(tester.view.reset);
      },
    );
  });
}
