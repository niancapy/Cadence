import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:crypto/crypto.dart';

/// Purely sanitized `guoapp` test fixtures (no real third-party domains,
/// scripts, or secrets). Reusable across Track B and Track D tests.
class GuoappTestFixtures {
  static const String defaultRepoUrl = 'https://repo.example.com/index.json';
  static const String publicTestIp = '93.184.216.34';

  static Future<List<InternetAddress>> fakePublicDns(String host) async =>
      [InternetAddress(publicTestIp)];

  static GuoappModuleBundle buildBundle({
    required Map<String, dynamic> manifestJson,
    required String code,
  }) {
    final manifestBytes = Uint8List.fromList(utf8.encode(jsonEncode(manifestJson)));
    final codeBytes = Uint8List.fromList(utf8.encode(code));
    return GuoappModuleBundle.fromRawPair(
      manifestBytes: manifestBytes,
      codeBytes: codeBytes,
    );
  }

  /// Standard `api: 1` `guoapp` video source covering categories, pagination,
  /// latest auto-selection, search, multi-line detail, duplicate chapter ID
  /// disambiguation, HLS/MP4 + headers/variants resolution, playlist rewriting,
  /// and state persistence.
  static GuoappModuleBundle standardV1Module({
    required String baseUrl,
    String id = 'demo_vod',
    String name = '星河影视示例',
    String version = '1.2.0',
    bool adult = false,
    List<String> hosts = const ['127.0.0.1'],
    String description = '脱敏测试用标准影视模块',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': name,
      'version': version,
      'runtime': 'js',
      'api': 1,
      'adult': adult,
      'description': description,
      'baseUrl': baseUrl,
      'hosts': hosts,
      'capabilities': ['search'],
    };

    final code = '''
const BASE = ${jsonEncode(baseUrl)};

function categories(force) {
  return [
    { id: 'hot', name: '热门精选' },
    { id: 'latest', name: '最新更新' }
  ];
}

function catalogPage(page, category) {
  const cat = category || 'hot';
  const raw = host.fetchText(BASE + '/api/list?cat=' + encodeURIComponent(cat) + '&page=' + page, {
    headers: { 'X-Client-Source': host.source }
  });
  const preserved = host.preserveIntegers(raw);
  const parsed = JSON.parse(preserved);
  return {
    items: parsed.items.map(item => ({
      id: host.dramaId(item.id),
      sourceId: String(item.id),
      title: item.title,
      cover: item.cover,
      remark: item.remark,
      coverHeaders: { Referer: BASE + '/' }
    })),
    hasMore: Boolean(parsed.hasMore)
  };
}

function search(page, keyword) {
  const raw = host.fetchText(BASE + '/api/search?q=' + encodeURIComponent(keyword) + '&page=' + page);
  const parsed = JSON.parse(host.preserveIntegers(raw));
  return {
    items: parsed.items.map(item => ({
      id: host.dramaId(item.id),
      sourceId: String(item.id),
      title: item.title,
      cover: item.cover,
      remark: item.remark
    })),
    hasMore: Boolean(parsed.hasMore)
  };
}

function detail(sourceId) {
  const html = host.fetchText(BASE + '/drama/' + encodeURIComponent(sourceId));
  const doc = host.parseHtml(html, BASE + '/drama/');
  const title = doc.selectFirst('h1.title').text();
  const desc = doc.selectFirst('p.desc').text();
  const cover = doc.selectFirst('img.poster').absUrl('data-src');
  const epNodes = doc.select('ul.episodes li a');
  const chapters = epNodes.map((a, idx) => ({
    id: a.attr('data-ep-id'),
    title: a.text(),
    line: a.attr('data-line'),
    playPath: a.attr('href'),
    order: idx
  }));
  return {
    drama: {
      id: host.dramaId(sourceId),
      sourceId: String(sourceId),
      title,
      cover,
      description: desc
    },
    chapters
  };
}

function resolveMedia(task) {
  const path = task.chapter.playPath;
  const playUrl = host.resolveUrl(BASE + '/', path);
  const raw = host.fetchText(playUrl);
  const payload = JSON.parse(raw);
  if (payload.playlistUrl) {
    const m3u8 = host.fetchPlaylist(payload.playlistUrl);
    return host.finishMedia(host.prepareWebMedia({
      url: payload.playlistUrl,
      playlist: m3u8,
      referer: BASE + '/watch',
      credentials: {
        userAgent: 'CadenceTestAgent/1.0',
        origin: BASE,
        cookie: 'session=demo_cookie'
      }
    }));
  }
  if (payload.variants) {
    return host.finishMedia({
      variants: payload.variants,
      referer: BASE + '/watch'
    });
  }
  return host.finishMedia({
    url: payload.url,
    format: payload.format,
    referer: BASE + '/watch'
  });
}

module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Pure local host utility + crypto + HTML + cache + state module.
  static GuoappModuleBundle cryptoAndUtilityModule({
    String id = 'demo_utils',
    String name = '工具与加解密示例',
    List<String> hosts = const ['api.example.com'],
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': name,
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'baseUrl': 'https://api.example.com',
      'hosts': hosts,
      'capabilities': ['search'],
    };

    const code = r'''
function categories() {
  return [{ id: 'all', name: '全部' }];
}

function catalogPage(page, category) {
  const key = host.utf8Encode('0123456789abcdef');
  const iv16 = host.utf8Encode('abcdef0123456789');
  const iv12 = host.utf8Encode('123456789012');
  const aad = host.utf8Encode('cadence-aad');
  const plain = '你好 Cadence 影视';

  const cbcEnc = host.aesCbcEncrypt(plain, key, iv16);
  const cbcDec = host.utf8Decode(host.aesCbcDecrypt(cbcEnc, key, iv16));

  const gcmEnc = host.aesGcmEncrypt(plain, key, iv12, aad);
  const gcmDec = host.utf8Decode(host.aesGcmDecrypt(gcmEnc, key, iv12, aad));

  const gz = host.gzip(plain);
  const ungz = host.utf8Decode(host.gunzip(gz));

  const b64 = host.base64Encode(plain);
  const b64Dec = host.utf8Decode(host.base64Decode(b64));
  const hex = host.hexEncode('abc');
  const hexDec = host.utf8Decode(host.hexDecode(hex));

  const md5Hex = host.md5('abc');
  const sha1Hex = host.sha1('abc');
  const sha256Hex = host.sha256('abc');
  const hmac1 = host.hmacSha1('key', 'msg');
  const hmac256 = host.hmacSha256('key', 'msg');
  const rand = host.randomBytes(16);

  const parsedUrl = host.parseUrl('https://api.example.com:8443/v1/list?k=1&b=2#top');
  const resolved = host.resolveUrl('https://api.example.com/a/b/', '../c?x=1');

  const bigJson = '{"id":1845678901234567890,"small":42,"flt":3.14159265358979323}';
  const preserved = JSON.parse(host.preserveIntegers(bigJson));

  const doc = host.parseHtml('<div class="card"><a href="/v/99" data-k="ok">主文<span>副文</span></a></div>', 'https://api.example.com');
  const link = doc.selectFirst('.card a');

  host.cacheSet('ck', { hit: true }, 60);
  const cacheHit = host.cacheGet('ck');
  host.cacheDelete('ck');
  const cacheAfterDelete = host.cacheGet('ck');

  let retryCount = 0;
  const retryVal = host.retries(() => {
    retryCount++;
    if (retryCount < 2) throw new Error('transient');
    return 'ok:' + retryCount;
  }, { attempts: 3 });

  const exVal = host.exclusive('lock', () => 'ex_ok');

  const summary = {
    cbcDec,
    gcmDec,
    ungz,
    b64,
    b64Dec,
    hex,
    hexDec,
    md5Hex,
    sha1Hex,
    sha256Hex,
    hmac1,
    hmac256,
    randLen: rand.length,
    urlHost: parsedUrl.hostname,
    urlPort: parsedUrl.port,
    urlParamK: parsedUrl.params.k,
    resolved,
    bigId: preserved.id,
    smallNum: preserved.small,
    linkText: link.text(),
    linkOwn: link.ownText(),
    linkAbs: link.absUrl('href'),
    linkAttr: link.attr('data-k'),
    cacheHit: cacheHit && cacheHit.hit === true,
    cacheAfterDelete,
    retryVal,
    exVal,
    preferred: host.preferredSite(),
    noConsole: typeof console === 'undefined',
    noSendMessage: typeof sendMessage === 'undefined',
    noSetTimeout: typeof setTimeout === 'undefined',
  };

  return {
    items: [{
      sourceId: 'util_1',
      title: JSON.stringify(summary),
      cover: ''
    }],
    hasMore: false
  };
}

function search(page, keyword) {
  const prev = host.loadState(keyword);
  if (keyword === 'save_numeric_string') {
    host.saveState(keyword, '12345');
  } else if (keyword === 'clear_me') {
    host.saveState('saved_key', null);
  } else {
    host.saveState(keyword, { seen: (prev && prev.seen ? prev.seen : 0) + 1, tag: host.source });
  }
  const next = host.loadState(keyword);
  return {
    items: [{
      sourceId: 'state_1',
      title: JSON.stringify({ prev, next, typeofNext: typeof next })
    }],
    hasMore: false
  };
}

function detail(sourceId) {
  return {
    drama: { sourceId, title: 'Utility Drama' },
    chapters: [{ id: 'ep1', title: '第1集' }]
  };
}

function resolveMedia(task) {
  return { url: 'https://cdn.example.com/v.mp4', format: 'mp4' };
}

module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// `api: 2` module with `dynamicHosts.mode == 'discovered'`.
  static GuoappModuleBundle api2DiscoveredDynamicHostsModule({
    String id = 'demo_dyn_disc',
    String navHost = 'nav.example.com',
    String discoveredHost = 'mirror.example.org',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '动态发现示例',
      'version': '2.0.0',
      'runtime': 'js',
      'api': 2,
      'adult': false,
      'hosts': [navHost],
      'dynamicHosts': {
        'mode': 'discovered',
        'sources': ['https://$navHost/nav'],
        'max': 4,
        'httpsOnly': true,
        'includeSubdomains': false,
      },
      'capabilities': ['search'],
    };

    final code = '''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage(page, cat) {
  host.fetchText('https://$navHost/nav');
  const dyn = host.dynamicHosts();
  const data = host.fetchJson('https://$discoveredHost/api/items');
  return {
    items: [{ sourceId: 'dyn1', title: data.title, remark: dyn.join(',') }],
    hasMore: false
  };
}
function search(page, keyword) {
  return { items: [], hasMore: false };
}
function detail(sourceId) {
  return { drama: { sourceId, title: 'Dyn' }, chapters: [{ id: 'c1', title: '第1集' }] };
}
function resolveMedia(task) {
  return { url: 'https://$discoveredHost/play/1.m3u8' };
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// `api: 2` module with `dynamicHosts.mode == 'script'`.
  static GuoappModuleBundle api2ScriptDynamicHostsModule({
    String id = 'demo_dyn_script',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '脚本动态域名示例',
      'version': '2.0.0',
      'runtime': 'js',
      'api': 2,
      'adult': false,
      'hosts': [],
      'dynamicHosts': {
        'mode': 'script',
        'max': 2,
        'httpsOnly': true,
      },
      'capabilities': ['search'],
    };

    const code = r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage(page, cat) {
  const registered = host.setDynamicHosts(['edge.example.org']);
  const data = host.fetchJson('https://edge.example.org/list');
  return {
    items: [{ sourceId: 's1', title: data.title, remark: registered.join(',') }],
    hasMore: false
  };
}
function search(page, keyword) {
  // Attempt to register whatever host is passed in keyword (used to test private host rejection).
  host.setDynamicHosts([keyword]);
  return { items: [], hasMore: false };
}
function detail(sourceId) {
  return { drama: { sourceId, title: 'ScriptDyn' }, chapters: [{ id: 'c1', title: '第1集' }] };
}
function resolveMedia(task) {
  return { url: 'https://edge.example.org/play/1.m3u8' };
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Catalog-only module without `search` capability or export.
  static GuoappModuleBundle catalogOnlyNoSearchModule({
    String id = 'demo_catalog_only',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '纯目录示例源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.example.com'],
      'capabilities': [],
    };

    const code = r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage(page, cat) {
  return {
    items: [{ sourceId: 'only_1', title: '仅目录影片' }],
    hasMore: false
  };
}
function detail(sourceId) {
  return { drama: { sourceId, title: '仅目录影片' }, chapters: [{ id: 'c1', title: '第1集' }] };
}
function resolveMedia(task) {
  return { url: 'https://cdn.example.com/only.m3u8' };
}
module.exports = { categories, catalogPage, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Module throwing a `loginRequired: true` error containing sensitive markers.
  static GuoappModuleBundle loginRequiredModule({
    String id = 'demo_login_req',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '账号受限示例源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.example.com'],
      'capabilities': ['account', 'search'],
    };

    const code = r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() {
  const err = new Error('auth failed https://secret.example.com/login?token=private-token Cookie:sid=123');
  err.loginRequired = true;
  throw err;
}
function search() { return catalogPage(); }
function detail() { return catalogPage(); }
function resolveMedia() { return catalogPage(); }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Module returning CENC or HLS-Key encrypted streams.
  static GuoappModuleBundle encryptedStreamModule({
    String id = 'demo_encrypted',
    bool useHlsKey = false,
    bool inVariantsOnly = false,
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '加密流示例源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.example.com'],
      'capabilities': ['search'],
    };

    final mediaPayload = inVariantsOnly
        ? jsonEncode({
            'variants': [
              {
                'url': 'https://cdn.example.com/1080.m3u8',
                'quality': '1080p',
                if (useHlsKey) 'hlsKey': 'secret-hls-key' else 'cencKey': 'deadbeef',
              }
            ]
          })
        : jsonEncode({
            'url': 'https://cdn.example.com/stream.m3u8',
            if (useHlsKey) 'hlsKey': 'secret-hls-key' else 'cencKey': '0011223344556677',
          });

    final code = '''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [{ sourceId: 'enc1', title: '加密影片' }], hasMore: false }; }
function search() { return catalogPage(); }
function detail(sourceId) {
  return { drama: { sourceId, title: '加密影片' }, chapters: [{ id: 'ep1', title: '第1集' }] };
}
function resolveMedia() {
  return $mediaPayload;
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Module with controllable infinite loop on `search('hang')` and normal
  /// recovery on `getPopular()`.
  static GuoappModuleBundle infiniteLoopAndRecoveryModule({
    String id = 'demo_hang',
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '死循环恢复测试源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.example.com'],
      'capabilities': ['search'],
    };

    const code = r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage(page, cat) {
  return { items: [{ sourceId: 'ok1', title: '恢复后正常返回' }], hasMore: false };
}
function search(page, keyword) {
  if (keyword === 'hang') {
    while (true) {}
  }
  if (keyword === 'sleep') {
    host.sleep(25000);
  }
  return { items: [{ sourceId: 'ok2', title: '正常搜索:' + keyword }], hasMore: false };
}
function detail(sourceId) {
  return { drama: { sourceId, title: 'Ok' }, chapters: [{ id: 'ep1', title: '第1集' }] };
}
function resolveMedia() {
  return { url: 'https://cdn.example.com/ok.mp4', format: 'mp4' };
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Module used to probe SSRF, redirect stripping, slow HTTP cancellation,
  /// HTTP error status classification, and stream URL SSRF checks.
  static GuoappModuleBundle networkProbeModule({
    String id = 'demo_probe',
    List<String> hosts = const ['api.example.com', 'cdn.example.com'],
  }) {
    final manifestJson = <String, dynamic>{
      'id': id,
      'name': '网络探针示例源',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': hosts,
      'capabilities': ['search'],
    };

    const code = r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage(page, cat) {
  return { items: [], hasMore: false };
}
function search(page, keyword) {
  const body = host.fetchText(keyword, {
    headers: {
      'Authorization': 'Bearer private-token',
      'Cookie': 'sid=private-cookie',
      'X-Api-Key': 'private-api-key',
      'X-Auth-Token': 'private-auth-token',
      'X-Public-Trace': 'public-ok'
    }
  });
  return { items: [{ sourceId: 'probe1', title: body }], hasMore: false };
}
function detail(sourceId) {
  return {
    drama: { sourceId, title: 'Probe' },
    chapters: [{ id: 'ep1', title: '第1集', streamTarget: sourceId }]
  };
}
function resolveMedia(task) {
  return { url: task.chapter.streamTarget };
}
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';

    return buildBundle(manifestJson: manifestJson, code: code);
  }

  /// Builds a valid minimal ZIP archive (Stored or DEFLATE) in pure Dart for
  /// testing `.zip` import flows.
  static Uint8List buildZip(
    Map<String, Uint8List> files, {
    bool deflate = true,
  }) {
    final localParts = BytesBuilder(copy: false);
    final centralParts = BytesBuilder(copy: false);
    var entryCount = 0;

    for (final entry in files.entries) {
      final nameBytes = Uint8List.fromList(utf8.encode(entry.key));
      final rawBytes = entry.value;
      final crc = _crc32(rawBytes);
      final compressed = deflate
          ? Uint8List.fromList(ZLibEncoder(raw: true).convert(rawBytes))
          : rawBytes;
      final method = deflate ? 8 : 0;
      final localOffset = localParts.length;

      final localHeader = ByteData(30)
        ..setUint32(0, 0x04034b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 0, Endian.little)
        ..setUint16(8, method, Endian.little)
        ..setUint16(10, 0, Endian.little)
        ..setUint16(12, 0, Endian.little)
        ..setUint32(14, crc, Endian.little)
        ..setUint32(18, compressed.length, Endian.little)
        ..setUint32(22, rawBytes.length, Endian.little)
        ..setUint16(26, nameBytes.length, Endian.little)
        ..setUint16(28, 0, Endian.little);
      localParts.add(localHeader.buffer.asUint8List());
      localParts.add(nameBytes);
      localParts.add(compressed);

      final cdHeader = ByteData(46)
        ..setUint32(0, 0x02014b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 20, Endian.little)
        ..setUint16(8, 0, Endian.little)
        ..setUint16(10, method, Endian.little)
        ..setUint16(12, 0, Endian.little)
        ..setUint16(14, 0, Endian.little)
        ..setUint32(16, crc, Endian.little)
        ..setUint32(20, compressed.length, Endian.little)
        ..setUint32(24, rawBytes.length, Endian.little)
        ..setUint16(28, nameBytes.length, Endian.little)
        ..setUint16(30, 0, Endian.little)
        ..setUint16(32, 0, Endian.little)
        ..setUint16(34, 0, Endian.little)
        ..setUint16(36, 0, Endian.little)
        ..setUint32(38, 0, Endian.little)
        ..setUint32(42, localOffset, Endian.little);
      centralParts.add(cdHeader.buffer.asUint8List());
      centralParts.add(nameBytes);
      entryCount++;
    }

    final cdOffset = localParts.length;
    final cdBytes = centralParts.takeBytes();
    final eocd = ByteData(22)
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(4, 0, Endian.little)
      ..setUint16(6, 0, Endian.little)
      ..setUint16(8, entryCount, Endian.little)
      ..setUint16(10, entryCount, Endian.little)
      ..setUint32(12, cdBytes.length, Endian.little)
      ..setUint32(16, cdOffset, Endian.little)
      ..setUint16(20, 0, Endian.little);

    final out = BytesBuilder(copy: false)
      ..add(localParts.takeBytes())
      ..add(cdBytes)
      ..add(eocd.buffer.asUint8List());
    return out.takeBytes();
  }

  static String sha256Hex(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static int _crc32(Uint8List bytes) {
    var crc = 0xffffffff;
    for (final b in bytes) {
      crc ^= b;
      for (var k = 0; k < 8; k++) {
        crc = (crc & 1) != 0 ? (0xedb88320 ^ (crc >>> 1)) : (crc >>> 1);
      }
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }
}
