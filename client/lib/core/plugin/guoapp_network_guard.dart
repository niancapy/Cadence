import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'guoapp_models.dart';
import 'plugin_models.dart';
import 'plugin_ssrf_guard.dart';

typedef GuoappHostLookup = Future<List<InternetAddress>> Function(String host);

final _controlOrBackslash = RegExp(r'[\x00-\x1f\x7f\\]');
final _urlCandidatePattern = RegExp(
  r'''https?://[^\s"'<>`\\)\]]+''',
  caseSensitive: false,
);

class GuoappNetworkGuard {
  static const int maxRedirects = 5;

  /// Sensitive request headers that must be stripped on cross-origin redirects.
  static const Set<String> sensitiveCrossOriginHeaders = {
    'authorization',
    'cookie',
    'proxy-authorization',
    'x-api-key',
    'x-auth-token',
    'x-preview-token',
  };

  GuoappNetworkGuard({
    required this.manifest,
    GuoappHostLookup? hostLookup,
    @visibleForTesting this.allowLoopbackForTest = false,
  }) : _hostLookup = hostLookup ?? InternetAddress.lookup;

  final GuoappManifest manifest;
  final GuoappHostLookup _hostLookup;
  final bool allowLoopbackForTest;

  /// Removes sensitive credentials/tokens from [headers] after crossing origin.
  static Map<String, String> stripCrossOriginHeaders(
    Map<String, String> headers,
  ) {
    if (headers.isEmpty) return const {};
    return Map<String, String>.fromEntries(
      headers.entries.where(
        (entry) =>
            !sensitiveCrossOriginHeaders.contains(entry.key.toLowerCase()),
      ),
    );
  }

  /// Validates a strict HTTPS URL for online repository index or `.zip` fetch.
  static Uri validateStrictHttpsUrl(
    String rawUrl, {
    @visibleForTesting bool allowLoopbackForTest = false,
  }) {
    if (_controlOrBackslash.hasMatch(rawUrl)) {
      throw const FormatException('Invalid HTTPS URL');
    }
    PluginSsrfGuard.rejectRawAuthority(rawUrl);
    final uri = pluginHttpUri(rawUrl);
    if (uri.scheme != 'https' || uri.hasFragment || uri.userInfo.isNotEmpty) {
      throw const FormatException('URL must be strict HTTPS without fragment');
    }
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw const FormatException('Invalid URL port');
    }
    final host = PluginSsrfGuard.normalizeHostForCheck(uri.host);
    final isAllowedTestLoopback =
        allowLoopbackForTest && (host == '127.0.0.1' || host == '::1');
    if (!isAllowedTestLoopback && isBlockedHostname(host)) {
      throw const FormatException('URL host blocked by SSRF policy');
    }
    return uri;
  }

  static bool isPublicIpAddress(InternetAddress address) =>
      PluginSsrfGuard.isPublicIpAddress(address);

  static bool isBlockedHostname(String hostname) =>
      PluginSsrfGuard.isBlockedHostname(hostname);

  static String normalizePublicDynamicHost(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        _controlOrBackslash.hasMatch(trimmed) ||
        trimmed.contains(RegExp(r'[\s/?#@:%*]'))) {
      throw const FormatException('Invalid dynamic host');
    }
    var lower = trimmed.toLowerCase();
    if (lower.endsWith('.')) {
      lower = lower.substring(0, lower.length - 1);
    }
    if (lower.isEmpty ||
        lower.startsWith('.') ||
        lower.endsWith('.') ||
        lower.contains('..') ||
        InternetAddress.tryParse(lower) != null ||
        isBlockedHostname(lower)) {
      throw const FormatException('Blocked or non-public dynamic host');
    }
    return lower;
  }

  bool _isAllowedTestLoopback(String host) =>
      allowLoopbackForTest && (host == '127.0.0.1' || host == '::1');

  /// Validates static/dynamic host allowlist + scheme/port/userInfo/SSRF.
  /// Returns `({Uri uri, bool isDynamic})` or throws `FormatException`.
  ({Uri uri, bool isDynamic}) checkAllowedUrl(
    String rawUrl, {
    Iterable<String> activeDynamicHosts = const [],
  }) {
    if (_controlOrBackslash.hasMatch(rawUrl)) {
      throw const FormatException('Invalid guoapp request URL');
    }
    PluginSsrfGuard.rejectRawAuthority(rawUrl);
    final uri = pluginHttpUri(rawUrl);
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw const FormatException('Invalid guoapp request port');
    }

    final host = PluginSsrfGuard.normalizeHostForCheck(uri.host);
    if (!_isAllowedTestLoopback(host) && isBlockedHostname(host)) {
      throw const FormatException('Host blocked by SSRF policy');
    }

    if (manifest.matchesStaticHost(host)) {
      return (uri: uri, isDynamic: false);
    }

    final policy = manifest.dynamicHosts;
    if (manifest.api == 2 && policy != null) {
      for (final rawDyn in activeDynamicHosts) {
        final String dyn;
        try {
          dyn = normalizePublicDynamicHost(rawDyn);
        } on FormatException {
          continue;
        }
        final matched =
            host == dyn || (policy.includeSubdomains && host.endsWith('.$dyn'));
        if (matched) {
          if (policy.httpsOnly && uri.scheme != 'https') {
            throw const FormatException('Dynamic host requires HTTPS');
          }
          return (uri: uri, isDynamic: true);
        }
      }
    }

    throw const FormatException('Host not allowed by guoapp manifest');
  }

  Future<void> verifyResolvedPublicIp(Uri uri) =>
      PluginSsrfGuard.verifyResolvedPublicIp(uri,
          hostLookup: _hostLookup, allowLoopbackForTest: allowLoopbackForTest);

  /// Validates a final playback stream URL using strict raw-input authority
  /// checks (rejecting percent-encoded or malformed authorities, userInfo,
  /// control characters, invalid ports, and private/loopback/DNS-rebinding IPs).
  Future<Uri> validatePublicStreamUrl(String rawUrl) async {
    if (_controlOrBackslash.hasMatch(rawUrl)) {
      throw const FormatException('Invalid stream URL');
    }
    PluginSsrfGuard.rejectRawAuthority(rawUrl);
    final uri = pluginHttpUri(rawUrl);
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw const FormatException('Invalid stream port');
    }
    await verifyResolvedPublicIp(uri);
    return uri;
  }

  bool _matchesDiscoverySource(Uri startUri, Uri currentUri) {
    final policy = manifest.dynamicHosts;
    if (manifest.api != 2 || policy == null || !policy.isDiscovered) {
      return false;
    }
    bool matches(Uri candidate, Uri source) {
      if (candidate.origin != source.origin) return false;
      final candPath = candidate.path.isEmpty ? '/' : candidate.path;
      final srcPath = source.path.isEmpty ? '/' : source.path;
      return candPath == srcPath;
    }

    for (final rawSource in policy.sources) {
      final srcUri = Uri.tryParse(rawSource);
      if (srcUri == null) continue;
      if (matches(startUri, srcUri) || matches(currentUri, srcUri)) {
        return true;
      }
    }
    return false;
  }

  /// Validates a redirect target hop & returns whether cross-origin headers must be stripped.
  Future<({Uri nextUri, bool crossedOrigin, String? discoveredHost})>
      validateRedirectHop({
    required Uri startUri,
    required Uri currentUri,
    required String locationHeader,
    required int hopIndex,
    Iterable<String> activeDynamicHosts = const [],
  }) async {
    if (hopIndex < 0 || hopIndex >= maxRedirects) {
      throw const FormatException('Too many redirects');
    }
    if (locationHeader.isEmpty ||
        _controlOrBackslash.hasMatch(locationHeader)) {
      throw const FormatException('Invalid redirect Location header');
    }
    if (locationHeader.contains('://')) {
      PluginSsrfGuard.rejectRawAuthority(locationHeader);
    } else if (locationHeader.startsWith('//')) {
      PluginSsrfGuard.rejectRawAuthority(
          '${currentUri.scheme}:$locationHeader');
    }

    final nextUri = pluginHttpUri(locationHeader, base: currentUri);
    PluginSsrfGuard.rejectRawAuthority(nextUri.toString());
    final crossedOrigin = nextUri.origin != startUri.origin ||
        nextUri.origin != currentUri.origin;

    try {
      checkAllowedUrl(
        nextUri.toString(),
        activeDynamicHosts: activeDynamicHosts,
      );
      await verifyResolvedPublicIp(nextUri);
      return (
        nextUri: nextUri,
        crossedOrigin: crossedOrigin,
        discoveredHost: null,
      );
    } on FormatException {
      final policy = manifest.dynamicHosts;
      if (manifest.api == 2 &&
          policy != null &&
          policy.isDiscovered &&
          _matchesDiscoverySource(startUri, currentUri)) {
        if (policy.httpsOnly && nextUri.scheme != 'https') {
          throw const FormatException('Discovered dynamic host requires HTTPS');
        }
        final candidateHost = normalizePublicDynamicHost(nextUri.host);
        await verifyResolvedPublicIp(nextUri);
        return (
          nextUri: nextUri,
          crossedOrigin: crossedOrigin,
          discoveredHost: candidateHost,
        );
      }
      rethrow;
    }
  }

  /// Extracts candidate public hosts from discovered navigation responses.
  List<String> extractDiscoveredHosts(String body, String contentType) {
    final policy = manifest.dynamicHosts;
    if (manifest.api != 2 ||
        policy == null ||
        !policy.isDiscovered ||
        body.isEmpty) {
      return const [];
    }

    final unescaped = body.replaceAll(r'\/', '/');
    final results = <String>[];
    final seen = <String>{};

    for (final match in _urlCandidatePattern.allMatches(unescaped)) {
      if (results.length >= policy.max) break;
      var raw = match.group(0)!;
      // Trim common trailing punctuation in HTML/JSON/plain text.
      raw = raw.replaceFirst(RegExp(r'''[.,;!?'"}\]]+$'''), '');
      final Uri uri;
      try {
        PluginSsrfGuard.rejectRawAuthority(raw);
        uri = pluginHttpUri(raw);
      } on FormatException {
        continue;
      }
      if (policy.httpsOnly && uri.scheme != 'https') continue;
      final String host;
      try {
        host = normalizePublicDynamicHost(uri.host);
      } on FormatException {
        continue;
      }
      if (manifest.matchesStaticHost(host)) continue;
      if (seen.add(host)) {
        results.add(host);
      }
    }

    return List.unmodifiable(results);
  }
}
