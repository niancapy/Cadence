import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/comic/comic_models.dart' show comicId;
import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/guoapp_zip_reader.dart';
import 'package:cadence_client/core/plugin/plugin_crypto.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _hexBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _toHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

final Uint32List _testCrc32Table = () {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c;
  }
  return table;
}();

int _crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    crc = _testCrc32Table[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

class _ZipSpecEntry {
  _ZipSpecEntry({
    required this.name,
    required this.data,
    this.deflate = false,
    this.flags = 0,
    this.externalAttrs = 0,
    this.overrideCrc32,
    this.overrideUncompressedSize,
    this.overrideLfhName,
    this.overrideRawCompressedData,
    this.zeroLfhSizes = false,
  });

  final String name;
  final Uint8List data;
  final bool deflate;
  final int flags;
  final int externalAttrs;
  final int? overrideCrc32;
  final int? overrideUncompressedSize;
  final String? overrideLfhName;
  final Uint8List? overrideRawCompressedData;
  final bool zeroLfhSizes;
}

Uint8List _buildZip(
  List<_ZipSpecEntry> entries, {
  bool addZip64Locator = false,
}) {
  final out = BytesBuilder(copy: false);
  final cd = BytesBuilder(copy: false);

  for (final entry in entries) {
    final cdNameBytes = utf8.encode(entry.name);
    final lfhNameBytes = utf8.encode(entry.overrideLfhName ?? entry.name);
    final method = entry.deflate ? 8 : 0;
    final compressed = entry.overrideRawCompressedData ??
        (entry.deflate
            ? Uint8List.fromList(
                ZLibEncoder(raw: true, gzip: false).convert(entry.data),
              )
            : entry.data);
    final crc = entry.overrideCrc32 ?? _crc32(entry.data);
    final uncompSize = entry.overrideUncompressedSize ?? entry.data.length;
    final lfhOffset = out.length;

    final lfh = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, entry.flags, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(14, entry.zeroLfhSizes ? 0 : crc, Endian.little)
      ..setUint32(18, entry.zeroLfhSizes ? 0 : compressed.length, Endian.little)
      ..setUint32(22, entry.zeroLfhSizes ? 0 : uncompSize, Endian.little)
      ..setUint16(26, lfhNameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    out.add(lfh.buffer.asUint8List());
    out.add(lfhNameBytes);
    out.add(compressed);
    if ((entry.flags & 0x0008) != 0) {
      final dd = ByteData(16)
        ..setUint32(0, 0x08074b50, Endian.little)
        ..setUint32(4, crc, Endian.little)
        ..setUint32(8, compressed.length, Endian.little)
        ..setUint32(12, uncompSize, Endian.little);
      out.add(dd.buffer.asUint8List());
    }

    final cdh = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, (3 << 8) | 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, entry.flags, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, compressed.length, Endian.little)
      ..setUint32(24, uncompSize, Endian.little)
      ..setUint16(28, cdNameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, entry.externalAttrs, Endian.little)
      ..setUint32(42, lfhOffset, Endian.little);
    cd.add(cdh.buffer.asUint8List());
    cd.add(cdNameBytes);
  }

  final cdOffset = out.length;
  final cdBytes = cd.takeBytes();
  out.add(cdBytes);

  if (addZip64Locator) {
    final loc = ByteData(20)..setUint32(0, 0x07064b50, Endian.little);
    out.add(loc.buffer.asUint8List());
  }

  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little)
    ..setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());

  return out.takeBytes();
}

String _sampleManifestJson({
  String id = 'demo_vod',
  String name = '示例影视',
  String version = '1.2.3',
  String runtime = 'js',
  Object api = 1,
  Object adult = false,
  List<Object> hosts = const ['api.example.test', '*.cdn.example.test'],
  Map<String, dynamic>? dynamicHosts,
  List<Object> capabilities = const ['search', 'metadata'],
  String? baseUrl,
  String? description,
}) =>
    jsonEncode({
      'id': id,
      'name': name,
      'version': version,
      'runtime': runtime,
      'api': api,
      'adult': adult,
      'hosts': hosts,
      'capabilities': capabilities,
      if (dynamicHosts != null) 'dynamicHosts': dynamicHosts,
      if (baseUrl != null) 'baseUrl': baseUrl,
      if (description != null) 'description': description,
    });

void main() {
  group('PluginManifest.engine & RepoMetadata.repoFormat compatibility', () {
    test('default cadence engine and repoFormat preserve legacy JSON bytes', () {
      const legacyV1 = {
        'id': 'demo',
        'name': 'Demo',
        'version': '1.0.0',
        'type': 'video',
        'repo_url': 'https://repo.example.test/index.json',
      };
      final parsedV1 = PluginManifest.fromJson(legacyV1);
      expect(parsedV1.engine, 'cadence');
      expect(parsedV1.isGuoapp, isFalse);
      expect(parsedV1.toJson(), legacyV1);
      expect(parsedV1.toJson().containsKey('engine'), isFalse);

      final legacyRepo = RepoMetadata.fromJson(const {
        'repoUrl': 'https://repo.example.test/index.v2.json',
        'schemaVersion': 2,
        'name': 'Legacy',
      });
      expect(legacyRepo.repoFormat, 'cadence');
      expect(legacyRepo.isGuoapp, isFalse);
      expect(legacyRepo.toJson().containsKey('repoFormat'), isFalse);

      final unknownRepo = RepoMetadata.fromJson(const {
        'repoUrl': 'https://repo.example.test/index.json',
        'repoFormat': 'future_format',
      });
      expect(unknownRepo.repoFormat, 'cadence');
    });

    test('guoapp engine and repoFormat serialize and validate cleanly', () {
      final guoappManifest = PluginManifest.validated(
        const {
          'schemaVersion': 2,
          'id': 'x',
          'name': '单字标识源',
          'version': '1.0.0',
          'mediaType': 'video',
          'lang': 'zh',
          'nsfw': false,
          'contentWarning': 'safe',
          'capabilities': ['popular', 'latest', 'search', 'detail', 'streams'],
          'engine': 'guoapp',
        },
        repoUrl: 'https://repo.example.test/index.json',
      );
      expect(guoappManifest.engine, 'guoapp');
      expect(guoappManifest.isGuoapp, isTrue);
      final encoded = guoappManifest.toJson();
      expect(encoded['engine'], 'guoapp');
      expect(PluginManifest.fromJson(encoded).engine, 'guoapp');

      expect(
        () => PluginManifest.fromJson(const {
          'id': 'demo',
          'name': 'Demo',
          'version': '1.0.0',
          'type': 'video',
          'engine': 'unknown',
        }),
        throwsFormatException,
      );

      const repo = RepoMetadata(
        repoUrl: 'https://repo.example.test/index.json',
        schemaVersion: 2,
        name: '小果源仓',
        repoFormat: 'guoapp',
      );
      expect(repo.isGuoapp, isTrue);
      expect(repo.toJson()['repoFormat'], 'guoapp');
      expect(RepoMetadata.fromJson(repo.toJson()).repoFormat, 'guoapp');
      expect(repo.copyWith(repoFormat: 'cadence').isGuoapp, isFalse);
    });
  });

  group('plugin_crypto raw byte AES helpers', () {
    test('aesCbcEncryptRawBytes and aesCbcDecryptRawBytes match SP 800-38A', () {
      final key = _hexBytes('2b7e151628aed2a6abf7158809cf4f3c');
      final iv = _hexBytes('000102030405060708090a0b0c0d0e0f');
      final plain = _hexBytes(
        '6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51',
      );
      final plainBefore = Uint8List.fromList(plain);
      final ivBefore = Uint8List.fromList(iv);

      final rawCipher = aesCbcEncryptRawBytes(
        plain,
        key: key,
        iv: iv,
        padded: false,
      );
      expect(
        _toHex(rawCipher),
        '7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2',
      );
      expect(plain, plainBefore);
      expect(iv, ivBefore);

      final rawDecrypted = aesCbcDecryptRawBytes(
        rawCipher,
        key: key,
        iv: iv,
        padded: false,
      );
      expect(rawDecrypted, plainBefore);

      final msg = Uint8List.fromList(utf8.encode('cadence-guoapp-cbc'));
      final paddedCipher = aesCbcEncryptRawBytes(msg, key: key, iv: iv);
      expect(paddedCipher.length % 16, 0);
      expect(aesCbcDecryptRawBytes(paddedCipher, key: key, iv: iv), msg);

      expect(
        () => aesCbcEncryptRawBytes(msg, key: Uint8List(15), iv: iv),
        throwsFormatException,
      );
      expect(
        () => aesCbcDecryptRawBytes(paddedCipher, key: key, iv: Uint8List(12)),
        throwsFormatException,
      );
    });

    test('aesGcmEncryptRawBytes and aesGcmDecryptRawBytes authenticate tag/AAD', () {
      final key = _hexBytes('feffe9928665731c6d6a8f9467308308');
      final iv = _hexBytes('cafebabefacedbaddecaf888');
      final aad = _hexBytes('3ad77bb40d7a3660a89ecaf32466ef97f5d3d585');
      final plain = _hexBytes(
        'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
        '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
      );
      final plainCopy = Uint8List.fromList(plain);

      final sealed = aesGcmEncryptRawBytes(plain, key: key, iv: iv, aad: aad);
      expect(plain, plainCopy);
      expect(
        _toHex(sealed),
        '42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e'
        '21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091'
        'f07c2528eea2fca1211f905e1b6a881b',
      );
      expect(
        aesGcmDecryptRawBytes(sealed, key: key, iv: iv, aad: aad),
        plainCopy,
      );

      final ct = sealed.sublist(0, sealed.length - 16);
      final tag = sealed.sublist(sealed.length - 16);
      expect(
        aesGcmDecryptRawBytes(ct, key: key, iv: iv, aad: aad, tag: tag),
        plainCopy,
      );

      final badTag = Uint8List.fromList(tag)..[0] ^= 0x01;
      expect(
        () => aesGcmDecryptRawBytes(ct, key: key, iv: iv, aad: aad, tag: badTag),
        throwsFormatException,
      );
      expect(
        () => aesGcmDecryptRawBytes(
          sealed,
          key: key,
          iv: iv,
          aad: Uint8List.fromList([0]),
        ),
        throwsFormatException,
      );
    });
  });

  group('GuoappKeyCodec', () {
    test('encodes arbitrary source/URL IDs into protocol-safe g1: logical keys', () {
      const samples = [
        'drama-123',
        'https://secret.example.test/play/999.m3u8?token=abc&sig=xyz',
        '剧集/第一话#1?a=b',
        'ep_01.mp4',
      ];
      for (final raw in samples) {
        final encoded = GuoappKeyCodec.encode(raw);
        expect(encoded.startsWith('g1:'), isTrue);
        expect(encoded.contains('='), isFalse);
        expect(encoded.contains('://'), isFalse);
        expect(encoded.toLowerCase().contains('.m3u8'), isFalse);
        expect(encoded.toLowerCase().contains('.mp4'), isFalse);
        // Must satisfy Cadence's cross-platform logical ID validators.
        expect(comicId(encoded), encoded);
        expect(logicalEpisodeId(encoded), encoded);
        expect(logicalComicId(encoded), encoded);
        expect(GuoappKeyCodec.decode(encoded), raw);
      }
    });

    test('enforces byte limit and rejects malformed/non-canonical encodings', () {
      final exactMax = 'a' * GuoappKeyCodec.maxDecodedBytes;
      final encodedMax = GuoappKeyCodec.encode(exactMax);
      expect(GuoappKeyCodec.decode(encodedMax), exactMax);

      expect(
        () => GuoappKeyCodec.encode('a' * (GuoappKeyCodec.maxDecodedBytes + 1)),
        throwsFormatException,
      );
      expect(() => GuoappKeyCodec.encode(''), throwsFormatException);

      for (final bad in [
        '',
        'g1:',
        'g2:YWJj',
        'g1:YWJj=', // padding not allowed
        'g1:YWJj+', // non-url-safe char
        'g1:YWJj/', // non-url-safe char
        'g1:A', // invalid base64 length % 4 == 1
        'g1:AB', // non-zero trailing pad bits (non-canonical)
        'g1:__8', // invalid UTF-8 bytes 0xff 0xff
      ]) {
        expect(
          () => GuoappKeyCodec.decode(bad),
          throwsFormatException,
          reason: 'Should reject $bad',
        );
      }
    });
  });

  group('GuoappManifest & GuoappDynamicHostPolicy', () {
    test('parses valid api:1 and api:2 manifests and maps adult <-> nsfw', () {
      final m1 = GuoappManifest.parse(
        _sampleManifestJson(
          id: 'safe_source_1',
          api: 1,
          adult: false,
          baseUrl: 'https://api.example.test',
          description: '安全影视模块',
        ),
      );
      expect(m1.id, 'safe_source_1');
      expect(m1.api, 1);
      expect(m1.adult, isFalse);
      expect(m1.supportsSearch, isTrue);
      expect(m1.requiresAccount, isFalse);
      expect(m1.matchesStaticHost('api.example.test'), isTrue);
      expect(m1.matchesStaticHost('img.cdn.example.test'), isTrue);
      expect(m1.matchesStaticHost('cdn.example.test'), isFalse);

      final sha = 'a' * 64;
      final plugin = m1.toPluginManifest(
        repoUrl: 'https://repo.example.test/index.json',
        mainJsSha256: sha,
      );
      expect(plugin.engine, 'guoapp');
      expect(plugin.nsfw, isFalse);
      expect(plugin.contentWarning, 'safe');
      expect(plugin.schemaVersion, 2);
      expect(plugin.type, 'video');
      expect(plugin.sha256, sha);
      // Must round-trip through PluginManifest.fromJson / validated.
      final roundTripped = PluginManifest.fromJson(plugin.toJson());
      expect(roundTripped.engine, 'guoapp');
      expect(roundTripped.nsfw, isFalse);

      final m2 = GuoappManifest.parse(
        _sampleManifestJson(
          id: 'adult_v2',
          api: 2,
          adult: true,
          hosts: const ['nav.example.test'],
          dynamicHosts: const {
            'mode': 'discovered',
            'sources': ['https://nav.example.test/enter'],
            'max': 6,
            'httpsOnly': true,
            'includeSubdomains': true,
          },
          capabilities: const ['search', 'account', 'mediaAuth'],
          description: 'https://should-be-sanitized.example.test/a.mp4 ' * 20,
        ),
      );
      expect(m2.api, 2);
      expect(m2.adult, isTrue);
      expect(m2.requiresAccount, isTrue);
      expect(m2.usesMediaAuth, isTrue);
      expect(m2.dynamicHosts!.isDiscovered, isTrue);
      expect(m2.dynamicHosts!.max, 6);
      expect(m2.dynamicHosts!.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));

      final adultPlugin = m2.toPluginManifest(
        repoUrl: PluginManifest.localRepoUrl,
        mainJsSha256: sha,
      );
      expect(adultPlugin.nsfw, isTrue);
      expect(adultPlugin.contentWarning, 'nsfw');
      expect(PluginManifest.fromJson(adultPlugin.toJson()).nsfw, isTrue);

      // Re-parsing toJson() round-trips identically.
      expect(GuoappManifest.parse(jsonEncode(m2.toJson())), m2);
    });

    test('rejects invalid manifest fields and dynamicHosts violations', () {
      for (final bad in [
        _sampleManifestJson(id: 'BadUpper'),
        _sampleManifestJson(id: '-starts-dash'),
        _sampleManifestJson(id: 'a' * 33),
        _sampleManifestJson(version: '1.0'),
        _sampleManifestJson(version: 'v1.0.0'),
        _sampleManifestJson(runtime: 'wasm'),
        _sampleManifestJson(api: 3),
        _sampleManifestJson(api: '1'),
        _sampleManifestJson(adult: 'false'),
        _sampleManifestJson(hosts: const []),
        _sampleManifestJson(hosts: const ['https://api.example.test']),
        _sampleManifestJson(hosts: const ['*.com']),
        _sampleManifestJson(hosts: const ['*.*.example.test']),
        _sampleManifestJson(capabilities: const ['nonexistent_cap']),
        // dynamicHosts requires api 2
        _sampleManifestJson(
          api: 1,
          dynamicHosts: const {'mode': 'script'},
        ),
        // discovered requires non-empty sources
        _sampleManifestJson(
          api: 2,
          dynamicHosts: const {'mode': 'discovered', 'sources': []},
        ),
        // discovered source host must be in static hosts
        _sampleManifestJson(
          api: 2,
          hosts: const ['api.example.test'],
          dynamicHosts: const {
            'mode': 'discovered',
            'sources': ['https://other.example.test/nav'],
          },
        ),
        // max out of 1..8
        _sampleManifestJson(
          api: 2,
          dynamicHosts: const {'mode': 'script', 'max': 9},
        ),
        _sampleManifestJson(
          api: 2,
          dynamicHosts: const {'mode': 'script', 'max': 0},
        ),
      ]) {
        expect(() => GuoappManifest.parse(bad), throwsFormatException, reason: bad);
      }

      // Script mode may omit static hosts.
      final scriptOnly = GuoappManifest.parse(
        _sampleManifestJson(
          api: 2,
          hosts: const [],
          dynamicHosts: const {'mode': 'script', 'max': 4},
        ),
      );
      expect(scriptOnly.dynamicHosts!.isScript, isTrue);
      expect(scriptOnly.hosts, isEmpty);
    });
  });

  group('GuoappIndexParser & GuoappIndexEntry', () {
    final shaA = 'a' * 64;
    final shaB = 'b' * 64;
    final shaC = 'c' * 64;

    test('selects highest supported api and newest version per id', () {
      final raw = jsonEncode({
        'format': 1,
        'modules': [
          {
            'id': 'alpha',
            'name': 'Alpha v1 old',
            'version': '1.0.0',
            'api': 1,
            'adult': false,
            'repo': 'demo-org/alpha-mod',
            'tag': 'v1.0.0',
            'sha256': {'manifest.json': shaA, 'main.js': shaB},
          },
          {
            'id': 'alpha',
            'name': 'Alpha v2 new',
            'version': '1.2.0',
            'api': 2,
            'adult': false,
            'repo': 'demo-org/alpha-mod',
            'tag': 'v1.2.0',
            'sha256': {'manifest.json': shaB, 'main.js': shaC},
          },
          {
            'id': 'alpha',
            'name': 'Alpha future v3',
            'version': '3.0.0',
            'api': 3,
            'adult': false,
            'repo': 'demo-org/alpha-mod',
            'tag': 'v3.0.0',
            'sha256': {'manifest.json': shaC, 'main.js': shaA},
          },
          {
            'id': 'beta',
            'name': 'Beta 1.1',
            'version': '1.1.0',
            'api': 1,
            'adult': true,
            'repo': 'demo-org/beta-mod',
            'tag': 'v1.1.0',
            'sha256': {'manifest.json': shaA, 'main.js': shaB},
          },
          {
            'id': 'beta',
            'name': 'Beta 1.10',
            'version': '1.10.0',
            'api': 1,
            'adult': true,
            'repo': 'demo-org/beta-mod',
            'tag': 'v1.10.0',
            'sha256': {'manifest.json': shaB, 'main.js': shaC},
          },
        ],
      });

      expect(
        GuoappIndexParser.isGuoappIndex(jsonDecode(raw) as Map<String, dynamic>),
        isTrue,
      );
      expect(
        GuoappIndexParser.isGuoappIndex(const {'schemaVersion': 2, 'plugins': []}),
        isFalse,
      );

      final entries = GuoappIndexParser.parse(raw);
      expect(entries.length, 2);
      expect(entries[0].id, 'alpha');
      expect(entries[0].api, 2);
      expect(entries[0].version, '1.2.0');
      expect(entries[1].id, 'beta');
      expect(entries[1].version, '1.10.0');
      expect(entries[1].adult, isTrue);
    });

    test('rejects adult rating conflict, missing dual sha256, and traversal repo/tag', () {
      expect(
        () => GuoappIndexParser.parse(jsonEncode({
          'format': 1,
          'modules': [
            {
              'id': 'conflict',
              'name': 'A',
              'version': '1.0.0',
              'api': 1,
              'adult': false,
              'repo': 'org/mod',
              'tag': 'v1.0.0',
              'sha256': {'manifest.json': shaA, 'main.js': shaB},
            },
            {
              'id': 'conflict',
              'name': 'A',
              'version': '2.0.0',
              'api': 2,
              'adult': true,
              'repo': 'org/mod',
              'tag': 'v2.0.0',
              'sha256': {'manifest.json': shaA, 'main.js': shaB},
            },
          ],
        })),
        throwsFormatException,
      );

      for (final badModule in [
        {
          'id': 'm1',
          'name': 'M',
          'version': '1.0.0',
          'api': 1,
          'adult': false,
          'repo': 'org/mod',
          'tag': 'v1.0.0',
          'sha256': {'manifest.json': shaA}, // missing main.js
        },
        {
          'id': 'm1',
          'name': 'M',
          'version': '1.0.0',
          'api': 1,
          'adult': false,
          'repo': '../evil',
          'tag': 'v1.0.0',
          'sha256': {'manifest.json': shaA, 'main.js': shaB},
        },
        {
          'id': 'm1',
          'name': 'M',
          'version': '1.0.0',
          'api': 1,
          'adult': false,
          'repo': 'org/mod',
          'tag': '..',
          'sha256': {'manifest.json': shaA, 'main.js': shaB},
        },
      ]) {
        expect(
          () => GuoappIndexParser.parse(jsonEncode({
            'format': 1,
            'modules': [badModule],
          })),
          throwsFormatException,
        );
      }
    });

    test('resolveFileUri enforces same-origin HTTPS for GitHub, jsDelivr, and mirror', () {
      final entry = GuoappIndexEntry(
        id: 'demo',
        name: 'Demo',
        version: '1.0.0',
        api: 1,
        adult: false,
        repo: 'demo-org/vod-mod',
        tag: 'v1.0.0',
        manifestSha256: shaA,
        mainJsSha256: shaB,
      );

      expect(
        entry
            .resolveFileUri(
              Uri.parse('https://raw.githubusercontent.com/org/idx/main/index.json'),
              'manifest.json',
            )
            .toString(),
        'https://raw.githubusercontent.com/demo-org/vod-mod/v1.0.0/manifest.json',
      );
      expect(
        entry
            .resolveFileUri(
              Uri.parse('https://cdn.jsdelivr.net/gh/org/idx@main/index.json'),
              'main.js',
            )
            .toString(),
        'https://cdn.jsdelivr.net/gh/demo-org/vod-mod@v1.0.0/main.js',
      );
      expect(
        entry
            .resolveFileUri(
              Uri.parse('https://mirror.example.test/guoapp/index.json'),
              'main.js',
            )
            .toString(),
        'https://mirror.example.test/guoapp/demo-org/vod-mod/v1.0.0/main.js',
      );

      for (final badUri in [
        Uri.parse('http://raw.githubusercontent.com/org/idx/main/index.json'),
        Uri.parse('https://user:pass@mirror.example.test/index.json'),
        Uri.parse('https://mirror.example.test/index.json#frag'),
      ]) {
        expect(
          () => entry.resolveFileUri(badUri, 'manifest.json'),
          throwsFormatException,
        );
      }
      expect(
        () => entry.resolveFileUri(
          Uri.parse('https://mirror.example.test/index.json'),
          'other.js',
        ),
        throwsFormatException,
      );
    });
  });

  group('GuoappModuleBundle', () {
    test('verifies dual SHA-256 and round-trips encoded bundle', () {
      final manifestBytes = Uint8List.fromList(utf8.encode(_sampleManifestJson()));
      final codeBytes = Uint8List.fromList(
        utf8.encode('exports.categories = function() { return []; };'),
      );
      final manifestSha = sha256.convert(manifestBytes).toString();
      final codeSha = sha256.convert(codeBytes).toString();

      final bundle = GuoappModuleBundle.fromRawPair(
        manifestBytes: manifestBytes,
        codeBytes: codeBytes,
        expectedManifestSha256: manifestSha,
        expectedMainJsSha256: codeSha,
      );
      final encoded = bundle.encode();
      expect(GuoappModuleBundle.isEncodedBundle(encoded), isTrue);
      expect(
        GuoappModuleBundle.isEncodedBundle('const x = "guoapp-bundle-v1";'),
        isFalse,
      );
      expect(GuoappModuleBundle.decode(encoded), bundle);

      // Flipping 1 byte in manifest or code fails verification.
      final badManifest = Uint8List.fromList(manifestBytes)..[0] ^= 0x20;
      expect(
        () => GuoappModuleBundle.fromRawPair(
          manifestBytes: badManifest,
          codeBytes: codeBytes,
          expectedManifestSha256: manifestSha,
          expectedMainJsSha256: codeSha,
        ),
        throwsFormatException,
      );
      final badCode = Uint8List.fromList(codeBytes)..[0] ^= 0x20;
      expect(
        () => GuoappModuleBundle.fromRawPair(
          manifestBytes: manifestBytes,
          codeBytes: badCode,
          expectedManifestSha256: manifestSha,
          expectedMainJsSha256: codeSha,
        ),
        throwsFormatException,
      );

      // Tampering with serialized bundle code fails decode().
      final tampered = jsonDecode(encoded) as Map<String, dynamic>;
      tampered['code'] = '${tampered['code']} // tampered';
      expect(
        () => GuoappModuleBundle.decode(jsonEncode(tampered)),
        throwsFormatException,
      );
    });
  });

  group('GuoappZipReader security & correctness', () {
    final manifestBytes = Uint8List.fromList(utf8.encode(_sampleManifestJson()));
    final mainJsBytes = Uint8List.fromList(
      utf8.encode('exports.detail = function(id) { return { drama: {}, chapters: [] }; };'),
    );

    test('extracts valid Stored and DEFLATE ZIPs from root or single subdir', () {
      for (final deflate in [false, true]) {
        final rootZip = _buildZip([
          _ZipSpecEntry(name: 'README.md', data: Uint8List.fromList([65, 66]), deflate: deflate),
          _ZipSpecEntry(name: '__MACOSX/._manifest.json', data: Uint8List.fromList([0, 1]), deflate: deflate),
          _ZipSpecEntry(name: 'manifest.json', data: manifestBytes, deflate: deflate),
          _ZipSpecEntry(name: 'main.js', data: mainJsBytes, deflate: deflate),
        ]);
        final extractedRoot = GuoappZipReader.extractModule(rootZip);
        expect(extractedRoot.manifestBytes, manifestBytes);
        expect(extractedRoot.mainJsBytes, mainJsBytes);

        final subZip = _buildZip([
          _ZipSpecEntry(name: 'my_mod/', data: Uint8List(0)),
          _ZipSpecEntry(name: 'my_mod/manifest.json', data: manifestBytes, deflate: deflate),
          _ZipSpecEntry(name: 'my_mod/main.js', data: mainJsBytes, deflate: deflate),
        ]);
        final extractedSub = GuoappZipReader.extractModule(subZip);
        expect(extractedSub.manifestBytes, manifestBytes);
        expect(extractedSub.mainJsBytes, mainJsBytes);
      }

      // Supports streaming-created ZIPs using Data Descriptor (flag bit 3)
      // and exact maxManifestBytes (64 KiB) inclusive boundary.
      final exactMaxManifest = Uint8List(GuoappZipReader.maxManifestBytes)
        ..fillRange(0, GuoappZipReader.maxManifestBytes, 0x20);
      final ddZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: exactMaxManifest,
          deflate: true,
          flags: 0x0008,
          zeroLfhSizes: true,
        ),
        _ZipSpecEntry(
          name: 'main.js',
          data: mainJsBytes,
          deflate: true,
          flags: 0x0008,
          zeroLfhSizes: true,
        ),
      ]);
      final extractedDd = GuoappZipReader.extractModule(ddZip);
      expect(extractedDd.manifestBytes.length, GuoappZipReader.maxManifestBytes);
      expect(extractedDd.mainJsBytes, mainJsBytes);
    });

    test('blocks Zip-Slip, backslash, absolute path, drive letters, and symlinks', () {
      for (final badName in [
        '../manifest.json',
        'sub/../../manifest.json',
        r'..\manifest.json',
        r'sub\manifest.json',
        '/manifest.json',
        'C:/manifest.json',
        'sub/./manifest.json',
        'manifest\x00.json',
      ]) {
        final zip = _buildZip([
          _ZipSpecEntry(name: badName, data: manifestBytes),
          _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
        ]);
        expect(
          () => GuoappZipReader.extractModule(zip),
          throwsFormatException,
          reason: 'Should reject path $badName',
        );
      }

      // Symlink (S_IFLNK = 0xA000 in upper 16 bits of externalAttrs).
      final symlinkZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: manifestBytes,
          externalAttrs: 0xa1ff << 16,
        ),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(symlinkZip), throwsFormatException);
    });

    test('blocks Zip-Bomb with lying header, entry cap, archive size, CRC, and encryption', () {
      // Zip-Bomb: header claims 64 bytes, real DEFLATE stream inflates to 65 KiB (> 64 KiB manifest limit).
      final bombPlain = Uint8List(GuoappZipReader.maxManifestBytes + 1024);
      final bombZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: bombPlain,
          deflate: true,
          overrideUncompressedSize: 64,
        ),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes, deflate: true),
      ]);
      expect(() => GuoappZipReader.extractModule(bombZip), throwsFormatException);

      // Zip-Bomb on main.js: header claims 32 bytes, real DEFLATE stream > 4 MiB.
      final mainBombPlain = Uint8List(GuoappZipReader.maxMainJsBytes + 1024);
      final mainBombZip = _buildZip([
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes, deflate: true),
        _ZipSpecEntry(
          name: 'main.js',
          data: mainBombPlain,
          deflate: true,
          overrideUncompressedSize: 32,
        ),
      ]);
      expect(
        () => GuoappZipReader.extractModule(mainBombZip),
        throwsFormatException,
      );

      // Too many entries (> 128).
      final manyEntries = <_ZipSpecEntry>[
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
        for (var i = 0; i < GuoappZipReader.maxEntries - 1; i++)
          _ZipSpecEntry(name: 'extra_$i.txt', data: Uint8List.fromList([65])),
      ];
      expect(
        () => GuoappZipReader.extractModule(_buildZip(manyEntries)),
        throwsFormatException,
      );

      // Oversized archive (> 8 MiB).
      expect(
        () => GuoappZipReader.extractModule(
          Uint8List(GuoappZipReader.maxArchiveBytes + 1),
        ),
        throwsFormatException,
      );

      // Corrupted CRC32.
      final badCrcZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: manifestBytes,
          deflate: true,
          overrideCrc32: _crc32(manifestBytes) ^ 0x01,
        ),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes, deflate: true),
      ]);
      expect(() => GuoappZipReader.extractModule(badCrcZip), throwsFormatException);

      // Truncated DEFLATE stream.
      final deflated = Uint8List.fromList(
        ZLibEncoder(raw: true, gzip: false).convert(manifestBytes),
      );
      final truncatedZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: manifestBytes,
          deflate: true,
          overrideRawCompressedData: deflated.sublist(0, deflated.length - 2),
        ),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes, deflate: true),
      ]);
      expect(() => GuoappZipReader.extractModule(truncatedZip), throwsFormatException);

      // Encrypted entry.
      final encryptedZip = _buildZip([
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes, flags: 0x0001),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(encryptedZip), throwsFormatException);

      // ZIP64 locator.
      final zip64 = _buildZip(
        [
          _ZipSpecEntry(name: 'manifest.json', data: manifestBytes),
          _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
        ],
        addZip64Locator: true,
      );
      expect(() => GuoappZipReader.extractModule(zip64), throwsFormatException);
    });

    test('blocks duplicate/nested/mismatched/missing files and LFH spoofing', () {
      // Duplicate manifest.json (root + subdir).
      final dupZip = _buildZip([
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes),
        _ZipSpecEntry(name: 'sub/manifest.json', data: manifestBytes),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(dupZip), throwsFormatException);

      // Nested too deep (a/b/manifest.json).
      final deepZip = _buildZip([
        _ZipSpecEntry(name: 'a/b/manifest.json', data: manifestBytes),
        _ZipSpecEntry(name: 'a/b/main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(deepZip), throwsFormatException);

      // Mismatched directories.
      final mismatchZip = _buildZip([
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes),
        _ZipSpecEntry(name: 'sub/main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(mismatchZip), throwsFormatException);

      // Missing main.js.
      final missingZip = _buildZip([
        _ZipSpecEntry(name: 'manifest.json', data: manifestBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(missingZip), throwsFormatException);

      // LFH filename spoofing.
      final spoofedZip = _buildZip([
        _ZipSpecEntry(
          name: 'manifest.json',
          data: manifestBytes,
          overrideLfhName: 'decoy.json',
        ),
        _ZipSpecEntry(name: 'main.js', data: mainJsBytes),
      ]);
      expect(() => GuoappZipReader.extractModule(spoofedZip), throwsFormatException);
    });
  });
}
