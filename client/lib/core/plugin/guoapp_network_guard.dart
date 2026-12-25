import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'guoapp_models.dart';
import 'plugin_models.dart';

typedef GuoappHostLookup = Future<List<InternetAddress>> Function(String host);

final _controlOrBackslash = RegExp(r'[\x00-\x1f\x7f\\]');
final _dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _legacyIpv4Part = RegExp(r'^(?:0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)$');
final _rawAuthorityPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://([^/?#]*)');
final _urlCandidatePattern = RegExp(
  r'''https?://[^\s"'<>`\\)\]]+''',
  caseSensitive: false,
);

const _blockedHostSuffixes = <String>{
  'localhost',
  'local',
  'localdomain',
  'internal',
  'intranet',
  'corp',
  'home',
  'lan',
  'arpa',
  'invalid',
  'test',
  'example',
};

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
    _rejectEncodedOrMalformedAuthority(rawUrl);
    final uri = pluginHttpUri(rawUrl);
    if (uri.scheme != 'https' || uri.hasFragment || uri.userInfo.isNotEmpty) {
      throw const FormatException('URL must be strict HTTPS without fragment');
    }
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw const FormatException('Invalid URL port');
    }
    final host = _normalizeHostForCheck(uri.host);
    final isAllowedTestLoopback =
        allowLoopbackForTest && (host == '127.0.0.1' || host == '::1');
    if (!isAllowedTestLoopback && isBlockedHostname(host)) {
      throw const FormatException('URL host blocked by SSRF policy');
    }
    return uri;
  }

  static bool isPublicIpAddress(InternetAddress address) {
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _isPublicIpv4Bytes(raw[0], raw[1], raw[2], raw[3]);
    }
    if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
      return _isPublicIpv6Bytes(raw);
    }
    return false;
  }

  static bool _isPublicIpv4Bytes(int b0, int b1, int b2, int b3) {
    if (b0 == 0) return false; // 0.0.0.0/8
    if (b0 == 10) return false; // 10.0.0.0/8
    if (b0 == 100 && (b1 & 0xc0) == 64) return false; // 100.64.0.0/10 (CGNAT)
    if (b0 == 127) return false; // 127.0.0.0/8 (loopback)
    if (b0 == 169 && b1 == 254) return false; // 169.254.0.0/16 (link-local)
    if (b0 == 172 && (b1 & 0xf0) == 16) return false; // 172.16.0.0/12
    if (b0 == 192 && b1 == 0 && b2 == 0) return false; // 192.0.0.0/24
    if (b0 == 192 && b1 == 0 && b2 == 2) return false; // 192.0.2.0/24
    if (b0 == 192 && b1 == 88 && b2 == 99) return false; // 192.88.99.0/24
    if (b0 == 192 && b1 == 168) return false; // 192.168.0.0/16
    if (b0 == 198 && (b1 & 0xfe) == 18) return false; // 198.18.0.0/15
    if (b0 == 198 && b1 == 51 && b2 == 100) return false; // 198.51.100.0/24
    if (b0 == 203 && b1 == 0 && b2 == 113) return false; // 203.0.113.0/24
    if (b0 >= 224) return false; // 224.0.0.0/4 multicast & 240.0.0.0/4 reserved
    return true;
  }

  static bool _isPublicIpv6Bytes(List<int> raw) {
    // Only allocated global unicast 2000::/3 is eligible to be public.
    // This automatically blocks ::, ::1, ::ffff:0:0/96 (IPv4-mapped IPv6),
    // 64:ff9b::/96 (NAT64), 100::/64, fc00::/7 (ULA), fe80::/10 (link-local),
    // fec0::/10, and ff00::/8 (multicast).
    if ((raw[0] & 0xe0) != 0x20) return false;

    // Special-purpose allocations inside 2000::/3:
    if (raw[0] == 0x20 && raw[1] == 0x01) {
      // 2001:0000::/32 (Teredo)
      if (raw[2] == 0x00 && raw[3] == 0x00) return false;
      // 2001:0002::/48 (Benchmarking)
      if (raw[2] == 0x00 && raw[3] == 0x02 && raw[4] == 0x00 && raw[5] == 0x00) {
        return false;
      }
      // 2001:0010::/28 & 2001:0020::/28 (ORCHID / ORCHIDv2)
      if (raw[2] == 0x00 &&
          ((raw[3] & 0xf0) == 0x10 || (raw[3] & 0xf0) == 0x20)) {
        return false;
      }
      // 2001:0db8::/32 (Documentation)
      if (raw[2] == 0x0d && raw[3] == 0xb8) return false;
    }
    // 2002::/16 (6to4 deprecated; can embed private IPv4)
    if (raw[0] == 0x20 && raw[1] == 0x02) return false;

    return true;
  }

  static bool isBlockedHostname(String hostname) {
    if (hostname.isEmpty ||
        hostname != hostname.trim() ||
        _controlOrBackslash.hasMatch(hostname) ||
        hostname.contains(RegExp(r'[\s/?#@%]'))) {
      return true;
    }

    var h = hostname.toLowerCase();
    // Handle bracketed IPv6 literals.
    if (h.startsWith('[') || h.endsWith(']')) {
      if (!h.startsWith('[') || !h.endsWith(']')) return true;
      h = h.substring(1, h.length - 1);
      final parsed = InternetAddress.tryParse(h);
      if (parsed == null || parsed.type != InternetAddressType.IPv6) {
        return true;
      }
      return !isPublicIpAddress(parsed);
    }

    // Bare IPv6 literal.
    if (h.contains(':')) {
      final parsed = InternetAddress.tryParse(h);
      if (parsed == null || parsed.type != InternetAddressType.IPv6) {
        return true;
      }
      return !isPublicIpAddress(parsed);
    }

    // Strip at most one trailing DNS root dot (e.g. `localhost.` -> `localhost`).
    if (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    if (h.isEmpty ||
        h.startsWith('.') ||
        h.endsWith('.') ||
        h.contains('..') ||
        h.length > 253) {
      return true;
    }

    // Detect decimal/octal/hex/shorthand numeric IPv4 encodings
    // (e.g. `2130706433`, `0x7f000001`, `0177.0.0.1`, `127.1`).
    final labels = h.split('.');
    if (labels.length <= 4 &&
        labels.every((part) => _legacyIpv4Part.hasMatch(part))) {
      // Only canonical 4-octet decimal IPv4 without leading zeros may be public.
      final isCanonical = labels.length == 4 &&
          labels.every(
            (part) =>
                !part.startsWith('0x') &&
                !part.startsWith('0X') &&
                (part == '0' || !part.startsWith('0')),
          );
      if (!isCanonical) return true;
      final parsed = InternetAddress.tryParse(h);
      if (parsed == null || parsed.type != InternetAddressType.IPv4) {
        return true;
      }
      return !isPublicIpAddress(parsed);
    }

    // Reject single-label hostnames (e.g. `localhost`, `intranet`, `metadata`)
    // and any reserved/internal/local TLD or suffix.
    if (labels.length < 2) return true;
    for (final label in labels) {
      if (!_dnsLabel.hasMatch(label)) return true;
    }
    final tld = labels.last;
    if (_blockedHostSuffixes.contains(tld) ||
        _blockedHostSuffixes.contains(h)) {
      return true;
    }
    // Reject all-numeric TLDs (RFC 1123 / ICANN).
    if (RegExp(r'^[0-9]+$').hasMatch(tld)) return true;

    return false;
  }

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

  static void _rejectEncodedOrMalformedAuthority(String rawUrl) {
    final match = _rawAuthorityPattern.firstMatch(rawUrl);
    if (match == null) {
      throw const FormatException('Invalid HTTP URL authority');
    }
    final authority = match.group(1) ?? '';
    if (authority.isEmpty ||
        authority.contains('@') ||
        authority.contains('%')) {
      throw const FormatException('Unsafe HTTP URL authority');
    }
  }

  static String _normalizeHostForCheck(String rawHost) {
    var host = rawHost.toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty || host.endsWith('.')) {
      throw const FormatException('Invalid URL host');
    }
    return host;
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
    _rejectEncodedOrMalformedAuthority(rawUrl);
    final uri = pluginHttpUri(rawUrl);
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
      throw const FormatException('Invalid guoapp request port');
    }

    final host = _normalizeHostForCheck(uri.host);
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
        final matched = host == dyn ||
            (policy.includeSubdomains && host.endsWith('.$dyn'));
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

  /// Performs DNS lookup and asserts every resolved IP is public (anti-rebinding).
  Future<void> verifyResolvedPublicIp(Uri uri) async {
    final host = _normalizeHostForCheck(uri.host);
    if (_isAllowedTestLoopback(host)) {
      return;
    }
    if (isBlockedHostname(host)) {
      throw const FormatException('Host blocked by SSRF policy');
    }
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      if (!isPublicIpAddress(literal)) {
        throw const FormatException('Target IP is not public');
      }
      return;
    }

    final addresses = await _hostLookup(host);
    if (addresses.isEmpty) {
      throw const FormatException('DNS lookup returned no addresses');
    }
    for (final address in addresses) {
      if (!isPublicIpAddress(address)) {
        throw const FormatException('Host resolved to non-public IP address');
      }
    }
  }

  /// Validates a final playback stream URL using strict raw-input authority
  /// checks (rejecting percent-encoded or malformed authorities, userInfo,
  /// control characters, invalid ports, and private/loopback/DNS-rebinding IPs).
  Future<Uri> validatePublicStreamUrl(String rawUrl) async {
    if (_controlOrBackslash.hasMatch(rawUrl)) {
      throw const FormatException('Invalid stream URL');
    }
    _rejectEncodedOrMalformedAuthority(rawUrl);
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
    if (locationHeader.isEmpty || _controlOrBackslash.hasMatch(locationHeader)) {
      throw const FormatException('Invalid redirect Location header');
    }
    if (locationHeader.contains('://')) {
      _rejectEncodedOrMalformedAuthority(locationHeader);
    } else if (locationHeader.startsWith('//')) {
      _rejectEncodedOrMalformedAuthority('${currentUri.scheme}:$locationHeader');
    }

    final nextUri = pluginHttpUri(locationHeader, base: currentUri);
    _rejectEncodedOrMalformedAuthority(nextUri.toString());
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
        _rejectEncodedOrMalformedAuthority(raw);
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
