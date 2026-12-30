import 'dart:async';

import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/config/app_config.dart';
import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/platform/external_url_launcher.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/update/app_update_service.dart';
import 'package:cadence_client/features/settings/settings_hub_page.dart';
import 'package:cadence_client/features/settings/widgets/app_update_sheet.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = 'https://github.com/niancapy/Cadence/releases/tag/v0.5.2';
const _apk = 'cadence-v0.5.2-android-universal.apk';
const _download =
    'https://github.com/niancapy/Cadence/releases/download/v0.5.2/$_apk';
const _update = AppUpdateCheckResult(
  AppUpdateCheckStatus.updateAvailable,
  AppReleaseInfo(
    tagName: 'v0.5.2',
    htmlUrl: _page,
    body: '修复播放问题',
    assets: [
      AppReleaseAsset(name: _apk, size: 1572864, downloadUrl: _download)
    ],
  ),
);

class _Service implements AppUpdateService {
  final Future<AppUpdateCheckResult> Function() check;
  _Service(this.check);

  @override
  Future<AppUpdateCheckResult> checkForUpdate() => check();
}

Future<void> _about(
  WidgetTester tester,
  AppUpdateService service, {
  bool desktop = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize =
      desktop ? const Size(1280, 800) : const Size(390, 844);
  addTearDown(tester.view.reset);
  final video = VideoPreferencesController();
  final rooms = RoomPreferencesController();
  addTearDown(video.dispose);
  addTearDown(rooms.dispose);
  await tester.pumpWidget(MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    home: Scaffold(
      body: SettingsHubPage(
        appUpdateService: service,
        isDesktop: desktop,
        isCompactLandscape: false,
        deviceId: 'test',
        gridDensity: CadenceGridDensity.comfortable,
        onGridDensityChanged: (_) {},
        videoPreferences: video,
        comicPreferences: const ComicPreferences(),
        onComicPreferencesChanged: (_) {},
        onResetComicPreferences: () {},
        roomPreferences: rooms,
        effectiveServerUrl: '',
        effectiveNickname: 'test',
        onOpenSyncConnectionDialog: () {},
      ),
    ),
  ));
  expect(find.textContaining('Cadence ${AppConfig.displayVersion} ·'),
      findsOneWidget);
  expect(find.textContaining('v0.3'), findsNothing);
  await tester.tap(find.byKey(const ValueKey('settings_cat_about')));
  await tester.pumpAndSettle();
  expect(find.text(AppConfig.displayVersion), findsOneWidget);
  expect(find.text('v0.3'), findsNothing);
}

void main() {
  const channel = MethodChannel('cadence/external_url');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final opened = <String>[];
  final copied = <String>[];
  bool canOpen = true;

  setUp(() {
    opened.clear();
    copied.clear();
    canOpen = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openUrl');
      opened.add(call.arguments as String);
      return canOpen;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(call.arguments['text'] as String);
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('checks once while busy and shows the configured version',
      (tester) async {
    final pending = Completer<AppUpdateCheckResult>();
    var calls = 0;
    await _about(tester, _Service(() {
      calls++;
      return pending.future;
    }));
    await tester.tap(find.text('检查更新'));
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending.complete(
        const AppUpdateCheckResult(AppUpdateCheckStatus.upToDate, null));
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新版本 ${AppConfig.displayVersion}'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('opens Android package and page, copies explicitly or on failure',
      (tester) async {
    await _about(tester, _Service(() async => _update));
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdateSheet), findsOneWidget);
    expect(find.text('${AppConfig.displayVersion} → v0.5.2'), findsOneWidget);
    expect(find.text('修复播放问题'), findsOneWidget);
    expect(find.text('$_apk · 1.5 MB'), findsOneWidget);
    await tester.tap(find.text('前往下载安装包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看发布页'));
    await tester.pumpAndSettle();
    expect(opened, [_download, _page]);
    expect(copied, isEmpty);
    await tester.tap(find.text('复制下载链接'));
    await tester.pumpAndSettle();
    expect(copied, [_download]);
    canOpen = false;
    await tester.tap(find.text('前往下载安装包'));
    await tester.pumpAndSettle();
    expect(copied, [_download, _download]);
    expect(find.text('无法打开浏览器，已复制链接'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('desktop error offers release page and a working retry',
      (tester) async {
    var calls = 0;
    await _about(tester, _Service(() async {
      calls++;
      return calls == 1
          ? const AppUpdateCheckResult.error('检查更新超时，请稍后重试。')
          : _update;
    }), desktop: true);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('检查更新超时'), findsOneWidget);
    await tester.tap(find.text('打开发布页'));
    await tester.pumpAndSettle();
    expect(opened, [AppConfig.githubReleasesPageUrl]);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    await tester.tap(find.text('前往发布页下载'));
    await tester.pumpAndSettle();
    expect(opened.last, _page);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('leaving About discards a late update', (tester) async {
    final pending = Completer<AppUpdateCheckResult>();
    await _about(tester, _Service(() => pending.future));
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    pending.complete(_update);
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdateSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'invalid URLs never reach the channel and missing handlers fail closed',
      (tester) async {
    const launcher = ExternalUrlLauncher();
    for (final url in [
      'http://example.org',
      'file:///tmp',
      'intent://host',
      'cmd:open',
      'javascript:alert(1)',
      'https:///path',
      'https://@example.org',
      'https://user:pass@example.org',
      'https://example.org/\n',
      'https://example.org/\x00',
      'https://example.org/%0d',
    ]) {
      expect(await launcher.openHttpsUrl(url), isFalse, reason: url);
    }
    expect(opened, isEmpty);
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'failed'));
    expect(await launcher.openHttpsUrl(_page), isFalse);
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw MissingPluginException());
    expect(await launcher.openHttpsUrl(_page), isFalse);
  });
}
