import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_runtime.dart';

const manifest = {
  'schemaVersion': 2,
  'id': 'kei.zh.demo',
  'name': 'Demo',
  'version': '1.2.3',
  'mediaType': 'comic',
  'lang': 'zh-Hans',
  'nsfw': false,
  'baseUrl': 'https://demo.test',
  'capabilities': ['popular', 'latest', 'search', 'detail', 'pages']
};

const source = r'''
  const html = `
    <main id="list">
      <div class="page-item-detail manga" data-id="one">
        <a href="../comic/one" title="One"> River <span>Story</span> </a>
        <img data-src="//cdn.test/one.jpg">
      </div>
      <div class="page-item-detail ad"></div>
      <div class="bs"><div class="bsx"><a href="/two"><div class="tt"> Two </div></a></div></div>
    </main>
    <ul><li class="wp-manga-chapter"><a href="/chapter/1">Start</a></li></ul>
    <script>reader({pages:["one","two"]})</script>
  `;
  const parse = () => cadence.html.parse(html,'https://demo.test/list/');
  globalThis.getPopular = async page => {
    const doc = await parse();
    const cards = await doc.select('main#list > div.page-item-detail[data-id=one]:not(.ad):first-child');
    const card = cards[0];
    const link = await card.selectFirst('a[title][href*="comic"][href^=".."][href$="one"]');
    const image = await card.selectFirst('img');
    return {items:[{mediaId:card.attr('data-id'),title:link.text(),cover:image.absUrl('data-src'),
      coverHeaders:{Referer:link.absUrl('href')},remark:JSON.stringify([link.ownText(),link.hasAttr('title'),
      link.attr('absent'),link.hasAttr('absent'),link.tag,link.outerHtml(),link.html(),await doc.selectFirst('aside')])}],
      hasNextPage:page === 1};
  };
  globalThis.getLatest = async () => {
    const doc = await parse();
    const rows = await doc.extract('.bs:last-child .bsx, .not-here',{
      title:{select:'.tt',attr:'text'},cover:{select:'a',attr:'href',absUrl:true}
    });
    return {items:rows.map(row=>({...row,mediaId:'two'})),hasNextPage:false};
  };
  globalThis.search = async (keyword,page,filters) => {
    const doc = await parse();
    const link = await doc.selectFirst('#list > div:nth-child(2n+1):contains(story) a:containsOwn(River)');
    const items = await doc.select('.manga, .bs:nth-child(3) .tt:matches(^Tw)');
    return {items:[{mediaId:'one',title:[keyword,page,filters.tag,link.text(),items.length].join('|')}],hasNextPage:false};
  };
  globalThis.getDetail = async id => {
    const doc = await parse();
    const rows = await doc.extract('.wp-manga-chapter a',{title:{},path:{attr:'href'}});
    return {title:id,chapters:[{title:rows[0].title,index:0,chapter_id:'k1:'+await cadence.crypto.base64UrlEncode(rows[0].path)}]};
  };
  globalThis.getChapterPages = async (comicId,chapterId) => {
    const doc = await parse();
    const data = (await doc.selectFirst('script')).data();
    const path = await cadence.crypto.base64UrlDecode(chapterId.slice(3));
    return {pages:JSON.parse(data.match(/\[.*\]/)[0]).map((file,index)=>({
      index,url:'https://cdn.test/'+file,httpHeaders:{Referer:manifest.baseUrl+path,'X-Page':comicId+index}
    }))};
  };
''';

void main() {
  setUpAll(() => buildQuickJs(directory: 'extension_quickjs'));
  late JsPluginRuntime runtime;
  late MemoryStorage storage;
  setUp(() {
    storage = MemoryStorage();
    runtime = JsPluginRuntime(storage: storage);
  });
  tearDown(() => runtime.dispose());

  Future<PluginManifest> load(
          [String extra = '',
          Map<String, Object> meta = manifest,
          String? repo]) =>
      runtime.loadPluginScript(
          'globalThis.manifest=${jsonEncode(meta)};\n$source\n$extra',
          registration: repo == null
              ? null
              : PluginManifest.validated(meta, repoUrl: repo));

  test('v2.1 isolates broken cards and reports skippedCount', () async {
    await load('''globalThis.search = async (q,page,filters) => ({items:[
      {mediaId:'bad'}, {mediaId:'bad2',title:'bad',cover:'file:///local'},
      {mediaId:'ok',title:filters.tag}],hasNextPage:true});''');
    final result = await runtime.searchPage('q', filters: {'tag': 'ok'});
    expect(result.items.single.title, 'ok');
    expect(result.hasNextPage, isTrue);
    expect(runtime.skippedCount, 2);
  });

  group('plugin failure diagnostics', () {
    const secret =
        'private-token X-Custom:private-header Cookie:private-cookie '
        '-----BEGIN PRIVATE KEY----- private-body #0 secret.dart:42';
    const parse = '站点页面解析失败，该扩展源可能已改版';
    const timeout = '连接站点超时，请检查网络或代理设置';
    const connect = '无法连接到站点服务器，请检查网络或代理设置';
    const tls = '与站点建立安全连接失败，请检查站点地址或网络';
    const dns = '站点域名解析失败，该扩展源可能已更换域名或停服';
    const get =
        """cadence.http.get('https://demo.test/private?token=private-token',
      {headers:{'X-Custom':'private-header',Cookie:'private-cookie'}})""";
    late Dio dio;
    setUp(() {
      runtime.dispose();
      dio = Dio();
      runtime = JsPluginRuntime(storage: storage, dio: dio);
    });
    tearDown(() => dio.close(force: true));

    Future<void> fails(String expected, [PluginFailure? category]) async {
      try {
        await runtime.getPopular();
        fail('Expected a plugin failure');
      } on PluginCallError catch (error) {
        if (category != null) expect(error.failure, category);
        expect(error.message, expected);
        final message = PluginHubController.formatPluginError(error);
        expect(message, expected);
        for (final marker in [
          'private-',
          'demo.test',
          '?token',
          'X-Custom',
          'Cookie',
          'PRIVATE KEY',
          'secret.dart',
          '#0',
          'package:'
        ]) {
          expect('$error $message', isNot(contains(marker)));
        }
      }
    }

    for (final (type, cause, expected) in [
      (DioExceptionType.unknown, const HandshakeException(secret), tls),
      (DioExceptionType.badCertificate, secret, tls),
      (
        DioExceptionType.connectionError,
        const SocketException('Failed host lookup: $secret'),
        dns
      ),
      (
        DioExceptionType.connectionError,
        const SocketException(secret, osError: OSError(secret, 11001)),
        dns
      ),
      (
        DioExceptionType.connectionError,
        const SocketException(secret),
        connect
      ),
      (DioExceptionType.connectionTimeout, secret, timeout),
      (DioExceptionType.sendTimeout, secret, timeout),
      (DioExceptionType.receiveTimeout, secret, timeout),
      (DioExceptionType.cancel, 'HTTP timeout', timeout),
    ]) {
      final code = cause is SocketException ? cause.osError?.errorCode : null;
      test('$type ${cause.runtimeType} ${code ?? ""} maps to $expected',
          () async {
        dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          handler.reject(DioException(
              requestOptions: options,
              type: type,
              message: secret,
              error: cause));
        }));
        await load('globalThis.getPopular = async () => $get;');
        await fails(expected);
      });
    }

    for (final entry in const {
      403: '站点拒绝访问（HTTP 403），可能需要更换网络或站点开启了防爬',
      404: '站点页面不存在（HTTP 404），扩展源可能已改版',
      429: '请求过于频繁被站点限流（HTTP 429），请稍后重试',
      503: '站点服务器暂时异常（HTTP 5xx），请稍后重试',
      200: parse,
    }.entries) {
      test('HTTP ${entry.key} and invalid UTF-8 stay redacted', () async {
        final status = entry.key;
        dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          handler.resolve(Response<ResponseBody>(
              requestOptions: options,
              statusCode: status,
              data: ResponseBody.fromBytes(
                  [...utf8.encode(secret), if (status == 200) 255], status)));
        }));
        await load('''globalThis.getPopular = async () => {
          const response = await $get;
          throw Error(response.body);
        };''');
        await fails(entry.value, status == 200 ? PluginFailure.decode : null);
      });
    }

    for (final (status, failure) in [
      (403, PluginFailure.http403),
      (404, PluginFailure.http404),
      (429, PluginFailure.http429),
      (503, PluginFailure.http5xx),
    ]) {
      for (final retry in [false, true]) {
        test('non-UTF-8 HTTP $status preserves status (retry: $retry)',
            () async {
          var requests = 0;
          dio.interceptors
              .add(InterceptorsWrapper(onRequest: (options, handler) {
            final code = ++requests == 1 ? status : 200;
            handler.resolve(Response<ResponseBody>(
              requestOptions: options,
              statusCode: code,
              data: ResponseBody.fromBytes(
                  code == 200 ? utf8.encode('ok') : [0xC4, 0xE3], code),
            ));
          }));
          await load('''
            globalThis.getPopular = async () => {
              const response = await $get;
              if ($retry && response.status === $status) {
                const next = await $get;
                return {items:[],hasNextPage:next.status === 200 && next.body === 'ok'};
              }
              throw Error(response.body);
            };
          ''');
          if (retry) {
            expect((await runtime.getPopular()).hasNextPage, isTrue);
          } else {
            await fails(failure.message, failure);
          }
          expect(requests, retry ? 2 : 1);
        });
      }
    }

    test('selector errors and arbitrary rejection values never reach the UI',
        () async {
      for (final statement in [
        "return (await parse()).select('a[href*=]');",
        "throw Error('HTTP 403 $secret');",
        "throw '$secret';",
        "throw {message:'$secret'};",
      ]) {
        await load('globalThis.getPopular = async () => { $statement };');
        await fails(
            parse,
            statement.startsWith('return')
                ? PluginFailure.selector
                : PluginFailure.script);
      }
    });

    test('malformed plugin output keeps its format exception boundary',
        () async {
      await load("globalThis.getPopular = async () => ({items: '$secret'});");
      await expectLater(
          runtime.getPopular(),
          throwsA(isA<FormatException>().having(
              PluginHubController.formatPluginError, 'message', parse)));
    });

    test('a recovered transport error does not leak into a later call',
        () async {
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.reject(DioException(
            requestOptions: options, error: const HandshakeException(secret)));
      }));
      await load('''
        let first = true;
        globalThis.getPopular = async () => {
          if (first) {
            first = false;
            try { await $get; }
            catch { return {items:[],hasNextPage:true}; }
          }
          throw Error('$secret');
        };
      ''');
      expect((await runtime.getPopular()).hasNextPage, isTrue);
      await fails(parse, PluginFailure.script);
    });

    test('scripts can handle status, retry and clear stale error categories',
        () async {
      var count = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final status = ++count == 1 ? 429 : 200;
        handler.resolve(Response<ResponseBody>(
            requestOptions: options,
            statusCode: status,
            data: ResponseBody.fromString('', status)));
      }));
      await load('''
        globalThis.getPopular = async page => {
          if (page === 1 && (await $get).status === 429 && (await $get).status === 200)
            return {items:[],hasNextPage:true};
          throw Error('$secret');
        };
      ''');
      expect((await runtime.getPopular()).hasNextPage, isTrue);
      await fails(parse);
      expect(count, 3);
    });
  });

  test('R2 P1-B absUrl rejects raw controls before resolving relative links',
      () async {
    await load('''
      globalThis.search=async()=>{
        const doc=await cadence.html.parse('<a href="a&#9;b">bad</a><a href="漫画?q=1#page">ok</a>','https://a.test/path/');
        const [bad,ok]=await doc.select('a');
        return {items:[{mediaId:'ok',title:JSON.stringify([bad.attr('href').charCodeAt(1),bad.absUrl('href'),ok.absUrl('href')])}],hasNextPage:false};
      };
    ''');
    expect(jsonDecode((await runtime.search('probe')).single.title),
        [9, '', 'https://a.test/path/%E6%BC%AB%E7%94%BB?q=1#page']);
  });

  test('Madara, MangaThemesia and ParsedHttpSource use real QuickJS and HTML5',
      () async {
    await load();
    final popular = await runtime.getPopular();
    expect(popular.hasNextPage, isTrue);
    final hit = popular.items.single;
    expect(hit.title, 'River Story');
    expect(hit.cover, 'https://cdn.test/one.jpg');
    expect(hit.coverHeaders, {'Referer': 'https://demo.test/comic/one'});
    expect(jsonDecode(hit.remark), [
      'River',
      true,
      '',
      false,
      'a',
      '<a href="../comic/one" title="One"> River <span>Story</span> </a>',
      ' River <span>Story</span> ',
      null
    ]);
    final latest = (await runtime.getLatest()).items.single;
    expect(latest.title, 'Two');
    expect(latest.cover, 'https://demo.test/two');
    expect(
        (await runtime.searchPage('key', page: 2, filters: {'tag': 'blue'}))
            .items
            .single
            .title,
        'key|2|blue|River Story|2');
    final detail = await runtime.getComicDetail(hit.mediaId);
    expect(detail.chapters.single.title, 'Start');
    final pages = await runtime.getChapterPages(
        hit.mediaId, detail.chapters.single.chapterId);
    expect(pages.map((e) => e.httpHeaders['X-Page']), ['one0', 'one1']);
    expect(pages.first.httpHeaders['Referer'], 'https://demo.test/chapter/1');
  });

  test(
      'registered storage cannot follow script-supplied identity, crypto is UTF-8',
      () async {
    const extra = '''
      globalThis.search = async key => {
        manifest.id = 'spoof';
        const before = await cadence.storage.get('x');
        if (key) await cadence.storage.set('x',key);
        else await cadence.storage.remove('x');
        return {items:[{mediaId:'ok',title:before,remark:JSON.stringify([
          await cadence.crypto.sha256('中文'),await cadence.crypto.hmacSha256('key','中文'),
          await cadence.crypto.base64UrlEncode('/manga/one-piece/')
        ])}],hasNextPage:false};
      };
    ''';
    const repo = 'https://a.test/index.json';
    await load(extra, manifest, repo);
    final hit = (await runtime.search('abc')).single;
    expect(jsonDecode(hit.remark), [
      sha256.convert(utf8.encode('中文')).toString(),
      Hmac(sha256, utf8.encode('key')).convert(utf8.encode('中文')).toString(),
      'L21hbmdhL29uZS1waWVjZS8'
    ]);
    await load(extra, manifest, 'https://b.test/index.json');
    expect((await runtime.search('xyz')).single.title, '');
    await load(extra, {...manifest, 'id': 'kei.zh.another'}, repo);
    expect((await runtime.search('other')).single.title, '');
    await load(extra, manifest, repo);
    expect((await runtime.search('')).single.title, 'abc');
    expect((await runtime.search('')).single.title, '');
  });

  test('QuickJS crypto v2.1 works with legacy codecs and the sandbox',
      () async {
    await load(r'''
      globalThis.search = async () => {
        const c = cadence.crypto;
        const key = await c.pbkdf2({password:'fixture',salt:'salt',iterations:1000,keyLength:32});
        const opts = {cipher:'CBC',key,keyEncoding:'hex',iv:'0123456789abcdef'};
        const text = await c.aesDecrypt({...opts,ciphertext:'cu32vdqFa0pMAcQAOc4gAQ=='});
        const doc = await cadence.html.parse(text);
        await cadence.storage.set('value',(await doc.selectFirst('p')).text());
        const result = [
          await c.aesEncrypt({...opts,plaintext:text}), await sdk.storage.get('value'),
          await c.md5('abc'),await c.sha1('abc'),await c.hmacSha1('Jefe','what do ya want for nothing?'),
          await c.hexEncode('中'),await c.hexDecode('E4B8AD'),
          await c.base64Decode(await c.xorBytes({data:'CCI/BT8hJlg=',key:'key'})),
          await c.gunzip({data:'H4sIAAAAAAAACitITE8tBgB15XQgBQAAAA=='}),
          await c.gunzip({data:'2b484c4f2d0600',inputEncoding:'hex',rawDeflate:true,outputEncoding:'base64'}),
          await c.base64UrlDecode(await c.base64UrlEncode('中文')),
          await c.base64Encode('pages'),typeof sendMessage,typeof XMLHttpRequest,typeof console,typeof setTimeout
        ];
        return {items:[{mediaId:'ok',title:JSON.stringify(result)}],hasNextPage:false};
      };
    ''');
    expect(jsonDecode((await runtime.search('probe')).single.title), [
      'cu32vdqFa0pMAcQAOc4gAQ==',
      'ok',
      '900150983cd24fb0d6963f7d28e17f72',
      'a9993e364706816aba3e25717850c26c9cd0d89d',
      'effcdf6ae5eb2fa2d27416d5f184df9c259a7c79',
      'e4b8ad',
      '中',
      'pages',
      'pages',
      'cGFnZXM=',
      '中文',
      'cGFnZXM=',
      'undefined',
      'undefined',
      'undefined',
      'undefined'
    ]);
  });

  test('QuickJS AES vectors cover ECB, CTR and authenticated GCM', () async {
    await load(r'''
      globalThis.search = async () => {
        const c = cadence.crypto;
        const opts = {keyEncoding:'hex',inputEncoding:'hex',outputEncoding:'hex'};
        const ecb = {...opts,cipher:'ECB',padding:'none',key:'000102030405060708090a0b0c0d0e0f'};
        const ctr = {...opts,cipher:'CTR',key:'2b7e151628aed2a6abf7158809cf4f3c',
          ivEncoding:'hex',iv:'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff'};
        const gcm = {...opts,cipher:'GCM',key:'feffe9928665731c6d6a8f9467308308',
          ivEncoding:'hex',iv:'cafebabefacedbaddecaf888'};
        const result = await Promise.all([
          c.aesEncrypt({...ecb,plaintext:'00112233445566778899aabbccddeeff'}),
          c.aesDecrypt({...ecb,ciphertext:'69c4e0d86a7b0430d8cdb78070b4c55a'}),
          c.aesEncrypt({...ctr,plaintext:'6bc1bee2'}), c.aesDecrypt({...ctr,ciphertext:'874d6191'}),
          c.aesEncrypt({...gcm,plaintext:''}),
          c.aesDecrypt({...gcm,ciphertext:'',tag:'3247184b3c4f69a44dbcd22887bbb418'})
        ]);
        return {items:[{mediaId:'ok',title:JSON.stringify(result)}],hasNextPage:false};
      };
    ''');
    expect(jsonDecode((await runtime.search('probe')).single.title), [
      '69c4e0d86a7b0430d8cdb78070b4c55a',
      '00112233445566778899aabbccddeeff',
      '874d6191',
      '6bc1bee2',
      '3247184b3c4f69a44dbcd22887bbb418',
      ''
    ]);
  });

  test('QuickJS crypto rejects malformed and oversized inputs without secrets',
      () async {
    final bomb = base64Encode(gzip.encode(Uint8List(4 * 1024 * 1024 + 1)));
    await load(r'''
      globalThis.search = async bomb => {
        const c = cadence.crypto;
        const key = 'example-key-1234';
        const errors = [];
        const calls = [
          () => c.sha1('a'.repeat(2097153)), () => c.hmacSha1(key,null),
          () => c.hexEncode(1), () => c.hexDecode('0g'),
          () => c.aesEncrypt({cipher:'CBC',plaintext:'secret',key,iv:'bad'}),
          () => c.aesDecrypt({cipher:'ECB',key:'bad',ciphertext:'HumSTA4QehPCtbNl7tr/kw=='}),
          () => c.aesDecrypt({cipher:'CBC',key,iv:'0123456789abcdff',ciphertext:'HumSTA4QehPCtbNl7tr/kw=='}),
          () => c.aesDecrypt({cipher:'GCM',key,iv:'0123456789ab',ciphertext:'',tag:'AAAAAAAAAAAAAAAAAAAAAA=='}),
          () => c.pbkdf2({password:key,salt:'salt',iterations:200001,keyLength:32}),
          () => c.xorBytes({data:'YQ==',key:''}), () => c.gunzip({data:bomb}),
          () => c.gunzip({rawDeflate:true,data:bomb}), () => c.aesDecrypt(null)
        ];
        for (const run of calls) {
          try { await run(); } catch (error) { errors.push(error.message); }
        }
        return {items:[{mediaId:'ok',title:JSON.stringify(errors)}],hasNextPage:false};
      };
    ''');
    expect(jsonDecode((await runtime.search(bomb)).single.title), [
      for (final method in [
        'sha1',
        'hmacSha1',
        'hexEncode',
        'hexDecode',
        'aesEncrypt',
        'aesDecrypt',
        'aesDecrypt',
        'aesDecrypt',
        'pbkdf2',
        'xorBytes',
        'gunzip',
        'gunzip',
        'aesDecrypt'
      ])
        'crypto.$method failed (FormatException)'
    ]);
  });

  test('review P1-6 POST keeps business query and page in the JSON body',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = server.first.then((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response.write('ok');
      await request.response.close();
      return (request.uri, body);
    });
    await load('''
      globalThis.getLatest=async()=>{
        await cadence.http.post('http://127.0.0.1:${server.port}/api',{query:{q:'sample'},page:2});
        return {items:[],hasNextPage:false};
      };
    ''');
    await runtime.getLatest();
    final (uri, body) = await seen;
    expect(uri.toString(), '/api');
    expect(jsonDecode(body), {
      'query': {'q': 'sample'},
      'page': 2
    });
  });

  test('review P1-7 rejects ASCII controls before Dio normalizes paths',
      () async {
    final dio = Dio();
    addTearDown(dio.close);
    final sent = <Uri>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      sent.add(options.uri);
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: 'ok'));
    }));
    final plugin = await load();
    final rejected = <int>[];
    for (final code in [0, 9, 10, 13, 31, 127]) {
      try {
        await pluginRequest(dio, plugin,
            {'url': 'https://demo.test/${String.fromCharCode(code)}'});
      } on FormatException {
        rejected.add(code);
      }
    }
    expect(sent, isEmpty);
    expect(rejected, [0, 9, 10, 13, 31, 127]);
  });

  test(
      'HTTP sends per-request headers, follows redirects manually and strips cross-origin secrets',
      () async {
    final dio = Dio(BaseOptions(headers: {'X-Auth-Token': 'default'}));
    addTearDown(() => dio.close(force: true));
    runtime.dispose();
    runtime = JsPluginRuntime(storage: storage, dio: dio);
    final first = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final second = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await first.close(force: true);
      await second.close(force: true);
    });
    final base = 'http://127.0.0.1:${first.port}';
    final target = 'http://127.0.0.1:${second.port}/final';
    final observed = <HttpRequest>[];
    first.listen((request) async {
      observed.add(request);
      if (request.method == 'POST') {
        request.response.write(await utf8.decoder.bind(request).join());
      } else {
        request.response.statusCode = 302;
        request.response.headers
            .set('Location', request.uri.path == '/start' ? '/next' : target);
      }
      await request.response.close();
    });
    second.listen((request) async {
      observed.add(request);
      request.response.statusCode = 403;
      request.response.headers.set('X-Test', 'result');
      request.response.write('blocked');
      await request.response.close();
    });
    await load('''
      globalThis.getLatest=async()=>{
        const r=await cadence.http.get('$base/start',{headers:{Authorization:'token',Cookie:'cookie','X-Private':'secret','X-Api-Key':'api','User-Agent':'Custom','Referer':'$base/custom'},timeoutMs:5000});
        const post=await cadence.http.post('$base/post',{body:'sent',headers:{'X-Post':'yes'}});
        return {items:[{mediaId:'ok',title:JSON.stringify([r.status,r.url,r.body,r.headers['x-test'],post.body])}],hasNextPage:false};
      };
    ''', {...manifest, 'baseUrl': base});
    expect(jsonDecode((await runtime.getLatest()).items.single.title),
        [403, target, 'blocked', 'result', 'sent']);
    expect(observed, hasLength(4));
    expect(observed[1].headers.value('Authorization'), 'token');
    expect(observed[1].headers.value('Referer'), '$base/custom');
    expect(observed[1].headers.value('User-Agent'), 'Custom');
    for (final name in [
      'authorization',
      'cookie',
      'x-private',
      'x-auth-token',
      'x-api-key',
      'referer'
    ]) {
      expect(observed[2].headers.value(name), isNull);
    }
    expect(observed.last.headers.value('Referer'), '$base/');
    expect(observed.last.headers.value('User-Agent'), contains('Mozilla'));
    expect(observed.last.headers.value('X-Post'), 'yes');
  });

  test('response limit, manual redirect cap and no-follow option are enforced',
      () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    runtime.dispose();
    runtime = JsPluginRuntime(storage: storage, dio: dio);
    var calls = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      calls++;
      final large = options.uri.path == '/large';
      final data = large
          ? ResponseBody.fromBytes(List.filled(8 * 1024 * 1024 + 1, 0), 200)
          : ResponseBody.fromString('', 307);
      handler.resolve(Response<ResponseBody>(
          requestOptions: options,
          data: data,
          statusCode: large ? 200 : 307,
          headers: Headers.fromMap({
            'location': ['/loop']
          })));
    }));
    await load('''
      globalThis.search=async key=>{
        const result=await cadence.http.get('https://demo.test/'+key,{followRedirects:key!=='stop'});
        return {items:[{mediaId:'ok',title:String(result.status)}],hasNextPage:false};
      };
    ''');
    expect((await runtime.search('stop')).single.title, '307');
    expect(calls, 1);
    await expectLater(runtime.search('loop'), throwsStateError);
    expect(calls, 7);
    await expectLater(runtime.search('large'), throwsStateError);
  });

  test(
      'rejects malformed pages, missing capabilities, URLs and expired handles',
      () async {
    await expectLater(
        load('delete globalThis.getLatest;'), throwsFormatException);
    await load('''
      globalThis.search=async()=>({items:[{mediaId:'cover.html'}],hasNextPage:false});
      globalThis.getPopular=async()=>[];
      globalThis.getLatest=async()=>{
        const doc=await parse();
        for(let i=0;i<8;i++) await parse();
        return doc.select('a');
      };
    ''');
    await expectLater(runtime.search(''), throwsFormatException);
    await expectLater(runtime.getPopular(), throwsFormatException);
    await expectLater(runtime.getLatest(), throwsStateError);
    await expectLater(runtime.searchPage('x', page: 0), throwsFormatException);
    await expectLater(runtime.getChapterPages('book', 'auth?token=private'),
        throwsFormatException);
  });
}
