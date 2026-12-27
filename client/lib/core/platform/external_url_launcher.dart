import 'package:flutter/services.dart';

class ExternalUrlLauncher {
  const ExternalUrlLauncher();

  static const MethodChannel _channel = MethodChannel('cadence/external_url');
  static final _unsafe = RegExp(
    r'[\s\x00-\x1f\x7f-\x9f\\"]|%(?:0[0-9a-f]|1[0-9a-f]|7f|c2%[89][0-9a-f])',
    caseSensitive: false,
  );

  static bool isHttpsUrl(String url) {
    if (!url.startsWith('https://') || _unsafe.hasMatch(url)) return false;
    final authority = url.substring(8).split(RegExp(r'[/#?]')).first;
    if (authority.isEmpty ||
        authority.startsWith(':') ||
        authority.contains('@') ||
        authority.contains('%')) {
      return false;
    }
    final uri = Uri.tryParse(url);
    return uri != null && uri.host.isNotEmpty && uri.userInfo.isEmpty;
  }

  Future<bool> openHttpsUrl(String url) async {
    if (!isHttpsUrl(url)) return false;
    try {
      return await _channel.invokeMethod<bool>('openUrl', url) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
