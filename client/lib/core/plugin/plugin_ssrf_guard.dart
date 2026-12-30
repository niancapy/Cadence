import 'dart:io';

final _controlOrBackslash = RegExp(r'[\x00-\x1f\x7f\\]');
final _dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _legacyIpv4Part = RegExp(r'^(?:0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)$');
final _rawAuthorityPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://([^/?#]*)');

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

abstract final class PluginSsrfGuard {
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
      if (raw[2] == 0x00 &&
          raw[3] == 0x02 &&
          raw[4] == 0x00 &&
          raw[5] == 0x00) {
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

  static void rejectRawAuthority(String rawUrl) {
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

  static String normalizeHostForCheck(String rawHost) {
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

  static void rejectMalformedAuthority(Uri uri) {
    if ((uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('%') ||
        uri.port <= 0 ||
        uri.port > 65535) {
      throw const FormatException('Unsafe HTTP URL authority');
    }
  }

  static Future<void> verifyPublicUri(
    Uri uri, {
    Future<List<InternetAddress>> Function(String host)? hostLookup,
    bool allowLoopbackForTest = false,
  }) async {
    rejectMalformedAuthority(uri);
    await verifyResolvedPublicIp(uri,
        hostLookup: hostLookup ?? InternetAddress.lookup,
        allowLoopbackForTest: allowLoopbackForTest);
  }

  static Future<void> verifyResolvedPublicIp(
    Uri uri, {
    required Future<List<InternetAddress>> Function(String host) hostLookup,
    required bool allowLoopbackForTest,
  }) async {
    final host = normalizeHostForCheck(uri.host);
    if (allowLoopbackForTest && (host == '127.0.0.1' || host == '::1')) {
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

    final addresses = await hostLookup(host);
    if (addresses.isEmpty) {
      throw const FormatException('DNS lookup returned no addresses');
    }
    for (final address in addresses) {
      if (!isPublicIpAddress(address)) {
        throw const FormatException('Host resolved to non-public IP address');
      }
    }
  }
}
