import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'external_url_launcher.dart';

final class SiteWebViewRequest {
  const SiteWebViewRequest({
    required this.url,
    required this.title,
    required this.partitionKey,
  });

  final String url;
  final String title;
  final String partitionKey;
}

enum SiteWebViewStatus { completed, cancelled, unavailable, error }

final class SiteWebViewResult {
  const SiteWebViewResult(this.status, {this.errorCode, this.errorMessage});

  final SiteWebViewStatus status;
  final String? errorCode;
  final String? errorMessage;
}

typedef SiteWebViewDelegate = Future<Object?> Function(
  String method,
  Map<String, String> arguments,
);

class SiteWebViewBridge {
  const SiteWebViewBridge({SiteWebViewDelegate? delegate})
      : _delegate = delegate;

  final SiteWebViewDelegate? _delegate;
  static const _channel = MethodChannel('cadence/site_webview');
  static const _invalid =
      SiteWebViewResult(SiteWebViewStatus.error, errorCode: 'invalidRequest');

  // Each entry host owns its entire browser profile, including redirect data.
  String _profile(String key, String host) => sha256
      .convert(utf8.encode(jsonEncode([key, host.toLowerCase()])))
      .toString();

  Future<SiteWebViewResult> openSiteSession(SiteWebViewRequest request) async {
    if (request.partitionKey.trim().isEmpty ||
        request.url.contains("'") ||
        !ExternalUrlLauncher.isHttpsUrl(request.url)) {
      return _invalid;
    }
    return _invoke('openSiteSession', {
      'url': request.url,
      'title': request.title,
      'partitionKey':
          _profile(request.partitionKey, Uri.parse(request.url).host),
    });
  }

  Future<SiteWebViewResult> clearSiteWebViewCookies({
    required List<String> domains,
    required String partitionKey,
  }) async {
    final hosts = domains.map((domain) => domain.toLowerCase()).toSet();
    if (partitionKey.trim().isEmpty ||
        hosts.isEmpty ||
        hosts.any((host) =>
            !ExternalUrlLauncher.isHttpsUrl('https://$host') ||
            host.contains("'") ||
            Uri.parse('https://$host').host != host)) {
      return _invalid;
    }
    for (final host in hosts) {
      final result = await _invoke('clearSiteWebViewCookies', {
        'partitionKey': _profile(partitionKey, host),
      });
      if (result.status != SiteWebViewStatus.completed) return result;
    }
    return const SiteWebViewResult(SiteWebViewStatus.completed);
  }

  Future<SiteWebViewResult> _invoke(
      String method, Map<String, String> args) async {
    try {
      final delegate = _delegate;
      final reply = delegate == null
          ? await _channel.invokeMethod<Object?>(method, args)
          : await delegate(method, args);
      if (reply is Map &&
          (reply['errorCode'] == null || reply['errorCode'] is String) &&
          (reply['errorMessage'] == null || reply['errorMessage'] is String)) {
        for (final status in SiteWebViewStatus.values) {
          if (reply['status'] == status.name) {
            return SiteWebViewResult(
              status,
              errorCode: reply['errorCode'] as String?,
              errorMessage: reply['errorMessage'] as String?,
            );
          }
        }
      }
      return const SiteWebViewResult(SiteWebViewStatus.error,
          errorCode: 'invalidReply');
    } on MissingPluginException {
      return const SiteWebViewResult(SiteWebViewStatus.unavailable);
    } on PlatformException catch (e) {
      return SiteWebViewResult(SiteWebViewStatus.error, errorCode: e.code);
    }
  }
}
