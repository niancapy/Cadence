import 'dart:io';

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/guoapp_network_guard.dart';
import 'package:flutter_test/flutter_test.dart';

GuoappManifest _manifest({
  int api = 1,
  List<String> hosts = const ['api.video-cdn.org', '*.edge.video-cdn.org'],
  GuoappDynamicHostPolicy? dynamicHosts,
}) =>
    GuoappManifest(
      id: 'demo_guard',
      name: '安全守卫夹具',
      version: '1.0.0',
      api: api,
      adult: false,
      hosts: hosts,
      dynamicHosts: dynamicHosts,
    );

void main() {
  group('GuoappNetworkGuard.isPublicIpAddress', () {
    test('accepts public IPv4 and global unicast IPv6', () {
      for (final ip in [
        '1.1.1.1',
        '8.8.8.8',
        '93.184.216.34',
        '172.15.255.254',
        '172.32.0.1',
        '2606:4700:4700::1111',
        '2001:4860:4860::8888',
      ]) {
        expect(
          GuoappNetworkGuard.isPublicIpAddress(InternetAddress(ip)),
          isTrue,
          reason: '$ip should be public',
        );
      }
    });

    test('rejects loopback, RFC1918, CGNAT, link-local, ULA, IPv4-mapped IPv6, multicast', () {
      for (final ip in [
        '0.0.0.0',
        '0.10.20.30',
        '10.0.0.1',
        '10.255.255.254',
        '100.64.0.1',
        '100.127.255.254',
        '127.0.0.1',
        '127.255.255.254',
        '169.254.169.254',
        '172.16.0.1',
        '172.31.255.254',
        '192.0.0.1',
        '192.0.2.1',
        '192.168.0.1',
        '192.168.1.100',
        '198.18.0.1',
        '198.51.100.1',
        '203.0.113.1',
        '224.0.0.1',
        '240.0.0.1',
        '255.255.255.255',
        '::',
        '::1',
        'fe80::1',
        'fc00::1',
        'fd12:3456:789a::1',
        'ff02::1',
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '::ffff:7f00:1',
        '::ffff:93.184.216.34',
        '64:ff9b::93.184.216.34',
        '2001:db8::1',
        '2002:7f00:1::',
      ]) {
        expect(
          GuoappNetworkGuard.isPublicIpAddress(InternetAddress(ip)),
          isFalse,
          reason: '$ip must be blocked',
        );
      }
    });
  });

  group('GuoappNetworkGuard.isBlockedHostname & normalizePublicDynamicHost', () {
    test('blocks reserved suffixes, trailing dots, and alternate numeric IP encodings', () {
      for (final host in [
        'localhost',
        'localhost.',
        'LOCALHOST.',
        'sub.localhost',
        'printer.local',
        'box.localdomain',
        'metadata.google.internal',
        'portal.intranet',
        'ad.corp',
        'nas.home',
        'router.lan',
        '1.0.0.127.in-addr.arpa',
        'mock.invalid',
        'example.test',
        'sub.example',
        'intranet',
        'api.video-cdn.org..',
        '127.0.0.1',
        '10.0.0.1',
        '169.254.169.254',
        '0177.0.0.1',
        '0x7f000001',
        '0x7f.0.0.1',
        '2130706433',
        '127.1',
        '127.0.1',
        '[::1]',
        '::1',
        '[::ffff:127.0.0.1]',
        '[::ffff:7f00:1]',
        '[fe80::1%25eth0]',
      ]) {
        expect(
          GuoappNetworkGuard.isBlockedHostname(host),
          isTrue,
          reason: '$host must be blocked',
        );
      }

      expect(GuoappNetworkGuard.isBlockedHostname('api.video-cdn.org'), isFalse);
      expect(GuoappNetworkGuard.isBlockedHostname('api.video-cdn.org.'), isFalse);
      expect(GuoappNetworkGuard.isBlockedHostname('cdn.example.com'), isFalse);
    });

    test('normalizePublicDynamicHost normalizes public domains and rejects IPs/wildcards', () {
      expect(
        GuoappNetworkGuard.normalizePublicDynamicHost('  CDN2.Video-Cdn.Org. '),
        'cdn2.video-cdn.org',
      );
      for (final bad in [
        '',
        'localhost',
        'localhost.',
        'mock.invalid',
        'api.example.test',
        '1.1.1.1',
        '93.184.216.34',
        '::1',
        '*.video-cdn.org',
        'https://cdn2.video-cdn.org',
        'cdn2.video-cdn.org:443',
        'cdn2.video-cdn.org/path',
      ]) {
        expect(
          () => GuoappNetworkGuard.normalizePublicDynamicHost(bad),
          throwsFormatException,
          reason: 'Should reject dynamic host $bad',
        );
      }
    });
  });

  group('GuoappNetworkGuard.checkAllowedUrl & verifyResolvedPublicIp', () {
    test('enforces static allowlist, wildcards, and SSRF defense-in-depth', () {
      final guard = GuoappNetworkGuard(manifest: _manifest());

      final exact = guard.checkAllowedUrl('https://api.video-cdn.org/v1/list');
      expect(exact.isDynamic, isFalse);
      expect(exact.uri.host, 'api.video-cdn.org');

      final wild = guard.checkAllowedUrl('https://s1.edge.video-cdn.org/a.m3u8');
      expect(wild.isDynamic, isFalse);

      // Apex does not match `*.edge.video-cdn.org`; unlisted public host rejected.
      expect(
        () => guard.checkAllowedUrl('https://edge.video-cdn.org/a.m3u8'),
        throwsFormatException,
      );
      expect(
        () => guard.checkAllowedUrl('https://other.public-cdn.org/a.m3u8'),
        throwsFormatException,
      );

      // Even if a malicious manifest lists internal hosts, SSRF guard blocks them.
      final evilManifest = _manifest(
        hosts: const [
          'localhost',
          '127.0.0.1',
          '10.0.0.1',
          '169.254.169.254',
          '::1',
          '::ffff:127.0.0.1',
          'mock.invalid',
          'api.example.test',
        ],
      );
      final evilGuard = GuoappNetworkGuard(manifest: evilManifest);
      for (final url in [
        'http://localhost/admin',
        'http://localhost./admin',
        'http://127.0.0.1/admin',
        'http://127.0.0.%31/admin',
        'http://0177.0.0.1/admin',
        'http://0x7f000001/admin',
        'http://2130706433/admin',
        'http://10.0.0.1/internal',
        'http://169.254.169.254/latest/meta-data',
        'http://[::1]/admin',
        'http://[::ffff:127.0.0.1]/admin',
        'http://[::ffff:7f00:1]/admin',
        'https://mock.invalid/v1',
        'https://api.example.test/v1',
        'file:///etc/passwd',
        'https://user:pass@api.video-cdn.org/v1',
      ]) {
        expect(
          () => evilGuard.checkAllowedUrl(url),
          throwsFormatException,
          reason: 'SSRF guard must block $url',
        );
      }
    });

    test('allowLoopbackForTest only permits declared 127.0.0.1 / ::1', () {
      final guard = GuoappNetworkGuard(
        manifest: _manifest(hosts: const ['127.0.0.1', '::1', '10.0.0.1']),
        allowLoopbackForTest: true,
      );
      expect(
        guard.checkAllowedUrl('http://127.0.0.1:18080/api').isDynamic,
        isFalse,
      );
      expect(
        guard.checkAllowedUrl('http://[::1]:18080/api').isDynamic,
        isFalse,
      );
      // Non-loopback private IP is STILL blocked even in test mode.
      expect(
        () => guard.checkAllowedUrl('http://10.0.0.1/api'),
        throwsFormatException,
      );
    });

    test('api:2 dynamicHosts enforces httpsOnly and includeSubdomains', () {
      final guard = GuoappNetworkGuard(
        manifest: _manifest(
          api: 2,
          hosts: const ['nav.video-cdn.org'],
          dynamicHosts: const GuoappDynamicHostPolicy(
            mode: 'script',
            httpsOnly: true,
            includeSubdomains: false,
          ),
        ),
      );

      final hit = guard.checkAllowedUrl(
        'https://mirror2.public-stream.org/play',
        activeDynamicHosts: const ['mirror2.public-stream.org', '127.0.0.1'],
      );
      expect(hit.isDynamic, isTrue);

      // HTTP rejected when httpsOnly: true.
      expect(
        () => guard.checkAllowedUrl(
          'http://mirror2.public-stream.org/play',
          activeDynamicHosts: const ['mirror2.public-stream.org'],
        ),
        throwsFormatException,
      );
      // Subdomain rejected when includeSubdomains: false.
      expect(
        () => guard.checkAllowedUrl(
          'https://cdn.mirror2.public-stream.org/play',
          activeDynamicHosts: const ['mirror2.public-stream.org'],
        ),
        throwsFormatException,
      );

      final subGuard = GuoappNetworkGuard(
        manifest: _manifest(
          api: 2,
          hosts: const ['nav.video-cdn.org'],
          dynamicHosts: const GuoappDynamicHostPolicy(
            mode: 'script',
            httpsOnly: true,
            includeSubdomains: true,
          ),
        ),
      );
      expect(
        subGuard
            .checkAllowedUrl(
              'https://cdn.mirror2.public-stream.org/play',
              activeDynamicHosts: const ['mirror2.public-stream.org'],
            )
            .isDynamic,
        isTrue,
      );
    });

    test('verifyResolvedPublicIp blocks DNS rebinding and empty answers', () async {
      final okGuard = GuoappNetworkGuard(
        manifest: _manifest(),
        hostLookup: (_) async => [
          InternetAddress('93.184.216.34'),
          InternetAddress('2606:4700:4700::1111'),
        ],
      );
      await okGuard.verifyResolvedPublicIp(
        Uri.parse('https://api.video-cdn.org/list'),
      );

      // Mixed public + private IP (DNS rebinding) must fail.
      final rebindGuard = GuoappNetworkGuard(
        manifest: _manifest(),
        hostLookup: (_) async => [
          InternetAddress('93.184.216.34'),
          InternetAddress('10.0.0.5'),
        ],
      );
      await expectLater(
        rebindGuard.verifyResolvedPublicIp(
          Uri.parse('https://api.video-cdn.org/list'),
        ),
        throwsFormatException,
      );

      // Empty DNS response must fail.
      final emptyGuard = GuoappNetworkGuard(
        manifest: _manifest(),
        hostLookup: (_) async => const [],
      );
      await expectLater(
        emptyGuard.verifyResolvedPublicIp(
          Uri.parse('https://api.video-cdn.org/list'),
        ),
        throwsFormatException,
      );
    });
  });

  group('validateRedirectHop, header stripping, discovery, and strict HTTPS', () {
    test('handles same-origin, cross-origin, hop cap, SSRF, and discovery redirects', () async {
      final guard = GuoappNetworkGuard(
        manifest: _manifest(
          api: 2,
          hosts: const ['nav.video-cdn.org', 'api.video-cdn.org'],
          dynamicHosts: const GuoappDynamicHostPolicy(
            mode: 'discovered',
            sources: ['https://nav.video-cdn.org/enter'],
            max: 4,
            httpsOnly: true,
          ),
        ),
        hostLookup: (host) async {
          if (host == 'rebind.public-cdn.org') {
            return [InternetAddress('192.168.1.10')];
          }
          return [InternetAddress('93.184.216.34')];
        },
      );

      final start = Uri.parse('https://api.video-cdn.org/v1');
      final sameOrigin = await guard.validateRedirectHop(
        startUri: start,
        currentUri: start,
        locationHeader: '/v2',
        hopIndex: 0,
      );
      expect(sameOrigin.nextUri.toString(), 'https://api.video-cdn.org/v2');
      expect(sameOrigin.crossedOrigin, isFalse);
      expect(sameOrigin.discoveredHost, isNull);

      final crossAllowed = await guard.validateRedirectHop(
        startUri: start,
        currentUri: start,
        locationHeader: 'https://nav.video-cdn.org/home',
        hopIndex: 4,
      );
      expect(crossAllowed.crossedOrigin, isTrue);
      expect(crossAllowed.discoveredHost, isNull);

      // Hop index 5 exceeds maxRedirects (5).
      await expectLater(
        guard.validateRedirectHop(
          startUri: start,
          currentUri: start,
          locationHeader: '/v3',
          hopIndex: 5,
        ),
        throwsFormatException,
      );

      // Non-discovery URL redirecting to unlisted host is blocked.
      await expectLater(
        guard.validateRedirectHop(
          startUri: start,
          currentUri: start,
          locationHeader: 'https://new-mirror.public-cdn.org/',
          hopIndex: 0,
        ),
        throwsFormatException,
      );

      // Discovery source redirecting to a new public HTTPS host discovers it.
      final navStart = Uri.parse('https://nav.video-cdn.org/enter');
      final discovered = await guard.validateRedirectHop(
        startUri: navStart,
        currentUri: navStart,
        locationHeader: 'https://new-mirror.public-cdn.org/home',
        hopIndex: 0,
      );
      expect(discovered.crossedOrigin, isTrue);
      expect(discovered.discoveredHost, 'new-mirror.public-cdn.org');

      // Discovery redirect to HTTP (when httpsOnly) or private IP / DNS rebind is blocked.
      for (final badLoc in [
        'http://new-mirror.public-cdn.org/home',
        'http://169.254.169.254/latest/meta-data',
        'https://localhost./secret',
        'https://rebind.public-cdn.org/home',
        'http://127.0.0.%31/admin',
      ]) {
        await expectLater(
          guard.validateRedirectHop(
            startUri: navStart,
            currentUri: navStart,
            locationHeader: badLoc,
            hopIndex: 0,
          ),
          throwsFormatException,
          reason: 'Redirect to $badLoc must be blocked',
        );
      }
    });

    test('stripCrossOriginHeaders removes sensitive credentials and keeps public headers', () {
      final stripped = GuoappNetworkGuard.stripCrossOriginHeaders(const {
        'Authorization': 'Bearer secret',
        'cookie': 'sid=123',
        'Proxy-Authorization': 'Basic xxx',
        'X-Api-Key': 'k1',
        'X-Auth-Token': 't1',
        'X-Preview-Token': 'p1',
        'User-Agent': 'Cadence/1.0',
        'Accept': 'application/json',
      });
      expect(stripped, const {
        'User-Agent': 'Cadence/1.0',
        'Accept': 'application/json',
      });
    });

    test('extractDiscoveredHosts extracts deduplicated public hosts up to policy max', () {
      final guard = GuoappNetworkGuard(
        manifest: _manifest(
          api: 2,
          hosts: const ['nav.video-cdn.org'],
          dynamicHosts: const GuoappDynamicHostPolicy(
            mode: 'discovered',
            sources: ['https://nav.video-cdn.org/enter'],
            max: 2,
            httpsOnly: true,
          ),
        ),
      );
      const body = r'''
        <a href="http://insecure.public-cdn.org/">http</a>
        <a href="https://127.0.0.1/bad">loopback</a>
        <a href="https://nav.video-cdn.org/self">static</a>
        <a href="https://first.public-cdn.org/watch">first</a>
        {"mirror": "https:\/\/second.public-cdn.org\/api", "dup": "https://first.public-cdn.org/2"}
        <a href="https://third.public-cdn.org/">capped</a>
      ''';
      expect(
        guard.extractDiscoveredHosts(body, 'text/html'),
        const ['first.public-cdn.org', 'second.public-cdn.org'],
      );

      final v1Guard = GuoappNetworkGuard(manifest: _manifest(api: 1));
      expect(v1Guard.extractDiscoveredHosts(body, 'text/html'), isEmpty);
    });

    test('validateStrictHttpsUrl enforces HTTPS, no fragment/userInfo, and SSRF rules', () {
      expect(
        GuoappNetworkGuard.validateStrictHttpsUrl(
          'https://repo.video-cdn.org/modules/index.json',
        ).host,
        'repo.video-cdn.org',
      );
      expect(
        GuoappNetworkGuard.validateStrictHttpsUrl(
          'https://127.0.0.1:8443/index.json',
          allowLoopbackForTest: true,
        ).port,
        8443,
      );
      for (final bad in [
        'http://repo.video-cdn.org/index.json',
        'https://repo.video-cdn.org/index.json#frag',
        'https://user:pass@repo.video-cdn.org/index.json',
        'https://localhost/index.json',
        'https://127.0.0.1/index.json',
        'https://10.0.0.1/index.json',
        'https://mock.invalid/index.json',
      ]) {
        expect(
          () => GuoappNetworkGuard.validateStrictHttpsUrl(bad),
          throwsFormatException,
          reason: 'Should reject $bad',
        );
      }
    });
  });
}
