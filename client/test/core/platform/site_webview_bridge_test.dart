import 'dart:io';

import 'package:cadence_client/core/platform/site_webview_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const request = SiteWebViewRequest(
    url: 'https://Example.org/path',
    title: 'Site',
    partitionKey: 'repo/plugin',
  );

  test('rejects unsafe input before calling native code', () async {
    final bridge = SiteWebViewBridge(delegate: (_, __) async => fail('called'));
    for (final url in [
      'http://example.org',
      'javascript:alert(1)',
      'file:///a',
      'https://',
      'https://a@b',
      'https://a%40b',
      'https://a:password@b',
      for (final ch in [
        ...List.generate(33, String.fromCharCode),
        ...List.generate(33, (i) => String.fromCharCode(127 + i)),
        '\ufeff',
        '\u00a0',
        '\u1680',
        '\u2002',
        '\u2028',
        '\u2029',
        '\u202f',
        '\u205f',
        '\u3000',
        '"',
        "'",
        '\\',
        '%00',
        '%1F',
        '%7f',
        '%c2%80',
        '%C2%9F',
      ])
        'https://example.org/a${ch}b',
    ]) {
      final reply = await bridge.openSiteSession(
          SiteWebViewRequest(url: url, title: '', partitionKey: 'repo/plugin'));
      expect(reply.errorCode, 'invalidRequest');
    }
    final clear = await bridge.clearSiteWebViewCookies(
        domains: ['example.org', 'a/b'], partitionKey: 'repo/plugin');
    expect(clear.errorCode, 'invalidRequest');
  });

  test('channel sends only presentation data and a host-scoped profile',
      () async {
    const channel = MethodChannel('cadence/site_webview');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {'status': 'completed'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const bridge = SiteWebViewBridge();
    expect((await bridge.openSiteSession(request)).status,
        SiteWebViewStatus.completed);
    for (final key in ['repo/plugin', 'other']) {
      await bridge.clearSiteWebViewCookies(
          domains: ['example.org', 'EXAMPLE.org', 'other.org'],
          partitionKey: key);
    }
    expect(calls.length, 5);
    expect(calls.first.method, 'openSiteSession');
    final profile = calls.first.arguments['partitionKey'];
    expect(profile, matches(r'^[a-f0-9]{64}$'));
    expect(calls.first.arguments,
        {'url': request.url, 'title': request.title, 'partitionKey': profile});
    expect(calls[1].arguments, {'partitionKey': profile});
    for (final call in calls.skip(1)) {
      expect(call.method, 'clearSiteWebViewCookies');
    }
    expect(calls.skip(1).map((c) => c.arguments['partitionKey']).toSet(),
        hasLength(4));
  });

  test(
      'handles cancellation, missing runtime, malformed replies and exceptions',
      () async {
    Future<SiteWebViewStatus> status(Object? value) async {
      final bridge = SiteWebViewBridge(delegate: (_, __) async {
        if (value is Exception) throw value;
        return value;
      });
      return (await bridge.openSiteSession(request)).status;
    }

    expect(await status({'status': 'cancelled'}), SiteWebViewStatus.cancelled);
    expect(
        await status({'status': 'unavailable'}), SiteWebViewStatus.unavailable);
    expect(
        await status(MissingPluginException()), SiteWebViewStatus.unavailable);
    expect(await status(PlatformException(code: 'failed')),
        SiteWebViewStatus.error);
    expect(await status({'status': 'completed', 'errorCode': 42}),
        SiteWebViewStatus.error);
    expect(await status(null), SiteWebViewStatus.error);
  });

  test('native entry points use the shared external URL rejection table', () {
    final android = File(
            'android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt')
        .readAsStringSync();
    final windows =
        File('windows/runner/flutter_window.cpp').readAsStringSync();
    final site =
        File('windows/runner/site_webview_window.cpp').readAsStringSync();
    expect(android, contains('!isHttpsUrl(url)'));
    expect(android, contains('url.any(::isUnsafeUrlChar)'));
    expect(site, contains('ValidateHttpsUrl(url, site->url)'));
    expect(windows, contains(r"url.find('\0')"));
    expect(windows, contains('url.data(), raw_len'));
    expect(windows, contains('HasPercentEncodedControl(url)'));
    for (final source in [android, windows]) {
      for (final code in [
        '0xFEFF',
        '0x00A0',
        '0x1680',
        '0x2000',
        '0x200A',
        '0x2028',
        '0x2029',
        '0x202F',
        '0x205F',
        '0x3000'
      ]) {
        expect(source, contains(code));
      }
    }
  });

  test('Android, macOS, and Windows site webview windows share valid Chinese button labels without mojibake', () {
    final android = File(
            'android/app/src/main/kotlin/dev/cadence/cadence_client/SiteWebViewActivity.kt')
        .readAsStringSync();
    final macos =
        File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
    final windowsRaw =
        File('windows/runner/site_webview_window.cpp').readAsStringSync();
    final windowsDecoded = windowsRaw.replaceAllMapped(
      RegExp(r'\\u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );

    const expectedLabels = ['刷新', '清除站点数据', '完成并返回'];
    for (final entry in {
      'SiteWebViewActivity.kt': android,
      'MainFlutterWindow.swift': macos,
      'site_webview_window.cpp': windowsDecoded,
    }.entries) {
      for (final label in expectedLabels) {
        expect(entry.value, contains('"$label"'),
            reason: '${entry.key} missing label "$label"');
      }
      expect(entry.value, isNot(contains('"??"')),
          reason: '${entry.key} contains mojibake "??"');
      expect(entry.value, isNot(contains('"?????"')),
          reason: '${entry.key} contains mojibake "?????"');
      expect(entry.value, isNot(contains('"??????"')),
          reason: '${entry.key} contains mojibake "??????"');
    }
  });
}
