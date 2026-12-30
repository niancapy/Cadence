import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { buildRepo, verifyRepo } from '../cli.mjs';
import { parseIndexPb } from '../lib/index-pb.mjs';
import { parseGradle, blocker } from '../lib/source-scanner.mjs';
import { keyCodec } from '../lib/key-codec.mjs';
import { verifyPlugin, validateImageTransform } from '../lib/verifier.mjs';
import { parseQwikState, unpackPackedJs, parseNuxtIife, lzDecompressBase64 } from '../engines/codecs.mjs';
import { render } from '../engines/runtime.mjs';
import { overrideSites } from './fixtures/overrides.mjs';
import { node, fixtureHost, exercise, scenarios, documentsFor, snapshots, crypto, dexResponse } from './fixtures/host.mjs';

function varint(value) {
  let n = BigInt(value);
  const bytes = [];
  while (n >= 128n) {
    bytes.push(Number(n & 127n) | 128);
    n >>= 7n;
  }
  return Buffer.from([...bytes, Number(n)]);
}

function field(key, value) {
  if (typeof value === 'number' || typeof value === 'bigint') return Buffer.concat([varint(key * 8), varint(value)]);
  const bytes = Buffer.from(value);
  return Buffer.concat([varint(key * 8 + 2), varint(bytes.length), bytes]);
}

const base = 'https://library.example';
const fixture = name => readFileSync(new URL('./fixtures/' + name + '.kt', import.meta.url), 'utf8');

function index(slugs) {
  const entries = slugs.map((slug, n) => {
    const source = (lang, id) => field(8, Buffer.concat([field(1, id), field(2, slug), field(3, lang), field(4, base)]));
    const fields = [
      field(1, slug), field(2, 'eu.kanade.tachiyomi.extension.en.' + slug),
      field(3, field(2, base + '/icon.png')), field(4, '1.6'), field(5, 106001), field(6, '1.6.1'), field(7, n % 3 + 1),
      source('en', 9007199254740993n),
    ];
    if (slug === 'multi') fields.push(source('zh', 2));
    return field(1, Buffer.concat(fields));
  });
  return parseIndexPb(gzipSync(Buffer.concat([field(1, 'KEI'), field(101, Buffer.concat(entries))])));
}

function convert(t, sources, langs) {
  const root = mkdtempSync(join(tmpdir(), 'kei-test-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const [slug, [theme, code, baseClass]] of Object.entries(sources)) {
    const dir = join(root, 'src/en', slug);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, 'build.gradle.kts'), 'keiyoushi { name = "test"\n' + (theme ? 'theme = "' + theme + '"' : '') + '\n}');
    writeFileSync(join(dir, 'Site.kt'), code);
    if (baseClass) writeFileSync(join(dir, 'Types.kt'), baseClass);
  }
  const out = join(root, 'out');
  const report = buildRepo({ root, out, index: index(Object.keys(sources)), commit: 'a'.repeat(40), langs });
  const script = id => readFileSync(join(out, 'plugins', id + '.js'), 'utf8');
  return { report, out, script };
}

test('gzip protobuf preserves 64-bit source IDs and ratings, rejects invalid framing', () => {
  const { extensions } = index(['one', 'two', 'multi']);
  assert.deepEqual(extensions.map(x => x.contentWarning), ['safe', 'mixed', 'nsfw']);
  assert.equal(extensions[2].nsfw, true);
  assert.equal(extensions[2].sources[0].id, '9007199254740993');
  assert.equal(extensions[2].sources[1].lang, 'zh');
  assert.equal(extensions[0].iconUrl, base + '/icon.png');
  for (const bytes of [[128], [10, 8, 1], [0], [15], Array(11).fill(255)]) {
    assert.throws(() => parseIndexPb(gzipSync(Buffer.from(bytes))), /protobuf/);
  }
});

test('v1.6 DSL, aliases, mirrors and optional native code', () => {
  const module = parseGradle('keiyoushi { name = "Site"; pkgName = "en.old"; versionCode = 0; contentWarning = ContentWarning.MIXED\n' +
    'theme = "madara"; source { name = "中文"; lang = "zh"; id = 111L; baseUrl { mirrors("https://a.test","https://b.test") } } }');
  assert.equal(module.versionCode, 0);
  assert.equal(module.pkgName, 'en.old');
  assert.equal(module.name, 'Site');
  assert.equal(module.sources[0].name, '中文');
  assert.equal(module.sources[0].id, '111');
  assert.equal(module.sources[0].mirrors.length, 2);
  const custom = parseGradle('keiyoushi { source { baseUrl { custom("https://site.test") } } }');
  assert.equal(custom.sources[0].baseUrl, 'https://site.test');
  const old = parseGradle('ext { extName = "Old"; extClass = ".Old"; isNsfw = true; themePkg = "mccms"; overrideVersionCode = 7 }');
  assert.deepEqual([old.name, old.extClass, old.nsfw, old.theme, old.versionCode], ['Old', '.Old', true, 'mccms', 7]);
  assert.equal(blocker('error("open in WebView") // runWebView()', 'x.kt'), undefined);
  assert.equal(blocker('import android.graphics.Bitmap', 'CommentsInterceptor.kt'), undefined);
  assert.equal(blocker('fun renderChapterDocument() = runWebView { }\n    protected fun fetch() = get()', 'MadaraBase.kt', 'madara'), undefined);
  for (const expression of ['runWebView<List<String>> { }', 'runWebViewBlocking<Unit>(call)', 'renderChapterDocument()']) {
    assert.equal(blocker(expression, 'x.kt').reason, 'blocked_webview');
  }
});

test('only verified plugins enter index, blocked and manual sources retain locations', t => {
  const { out, report, script } = convert(t, {
    multi: ['madara', 'class Multi : Madara()'],
    native: ['madara', 'import android.graphics.Canvas'],
    web: ['', 'runWebView { }'], jni: ['', 'external fun reader()'],
    binary: ['', 'Cipher.getInstance("AES")'], unknown: ['custom', 'class Unknown'],
    override: ['madara', 'override suspend fun getPageList() = special()'],
  });
  assert.equal(report.stats.scannedPackages, 7);
  assert.equal(report.stats.passed, 2);
  assert.equal(report.stats.zh.passed, 1);
  assert.equal(report.stats.blocked.native_bitmap_descramble, 1);
  assert.equal(report.stats.blocked.binary_crypto, 1);
  assert.equal(report.stats.blocked.native_jni, 1);
  assert.equal(report.stats.blocked.blocked_webview, 1);
  assert.equal(report.stats.manual.custom_kotlin_override, 1);
  assert.equal(report.stats.manual.unsupported_theme, 1);
  assert.equal(readdirSync(join(out, 'plugins')).length, 2);
  assert.equal(verifyRepo(out).verified, 2);
  const schema = JSON.parse(readFileSync(new URL('../../../shared/protocol/extension-index.v2.schema.json', import.meta.url)));
  const accepts = fixtureMatcher(schema.$defs);
  const catalog = JSON.parse(readFileSync(join(out, 'index.v2.json')));
  assert.ok(accepts(schema, catalog));
  const entry = catalog.plugins[0];
  assert.equal(entry.version, '1.6.1.1.2.0');
  assert.equal(entry.origin.convertedBy, 'keiyoushi-converter@1.2.0');
  assert.ok(!accepts(schema, { ...catalog, plugins: [{ ...entry, sha256: 'invalid' }] }));
  assert.ok(!accepts(schema, { ...catalog, plugins: [{ ...entry, capabilities: ['search', 'detail'] }] }));
  assert.equal(entry.sha256, createHash('sha256').update(script(entry.id)).digest('hex'));
  writeFileSync(join(out, entry.scriptUrl), script(entry.id) + '\n');
  assert.throws(() => verifyRepo(out), /mismatch/);
  const filtered = convert(t, { multi: ['madara', 'class Multi : Madara()'] }, ['zh']);
  assert.equal(filtered.report.stats.passed, 1);
  assert.equal(filtered.report.rows[0].id, 'kei.zh.multi.2');
});

test('review P1-8 verify-only rejects missing or invalid repo metadata', t => {
  const { out } = convert(t, { site: ['madara', 'class Site'] });
  const path = join(out, 'index.v2.json');
  const catalog = JSON.parse(readFileSync(path));
  const cli = fileURLToPath(new URL('../cli.mjs', import.meta.url));
  for (const repo of [undefined, null, {}, { id: 'x' }, { name: 'x' }, { id: ' ', name: 'x' },
    { ...catalog.repo, iconUrl: 'http://bad.test' }, { ...catalog.repo, updatedAt: 1 }]) {
    writeFileSync(path, JSON.stringify({ ...catalog, repo }));
    const result = spawnSync(process.execPath, [cli, '--verify-only', '--out-dir', out], { encoding: 'utf8' });
    assert.equal(result.status, 1, result.stdout);
    assert.match(result.stderr, /Invalid (index|repo)/);
  }
});

test('k1 logical paths reject cross-site, traversal, signed and malformed coordinates', async () => {
  const { encodeKey, decodeKey } = keyCodec(crypto);
  assert.equal(await encodeKey('/manga/one-piece/'), 'k1:L21hbmdhL29uZS1waWVjZS8');
  assert.equal(await decodeKey(await encodeKey('/漫画/1?p=2')), '/漫画/1?p=2');
  for (const path of ['https://evil', '//evil', '/a//b', '/a\r\nb', '/../bad', '/%2e%2e/evil', '/%252fhost', '/\\evil', '/c?token=x']) {
    await assert.rejects(decodeKey('k1:' + await crypto.base64UrlEncode(path)));
  }
});

for (const [theme, selectors] of Object.entries(scenarios)) {
  test(theme + ' offline popular/search/detail/pages with independent headers', async t => {
    const site = theme === 'parsed' ? ['', fixture('parsed')] : [theme, 'class Site'];
    const { script } = convert(t, { site });
    const { calls, pages } = await exercise(script('kei.en.site'), documentsFor, snapshots(base, selectors));
    assert.equal(calls[2].url, base + '/book/1');
    assert.equal(calls[3].url, base + '/reader/2?p=1');
    if (theme === 'madara') assert.equal(calls[1].body['vars[s]'], '龙 & sky');
    else assert.match(calls[1].url, /%E9%BE%99%20%26%20sky/);
    if (theme === 'parsed') assert.equal(pages[0].httpHeaders.Referer, base + '/read/');
  });
}

test('Jsoup URL attributes are quoted only in selectors, including chapter and list paths', t => {
  const { script } = convert(t, { zerobyw: ['', fixture('zerobyw')] });
  const source = script('kei.en.zerobyw');
  assert.ok(source.includes(JSON.stringify('a[href*="/details/?kuid="]')));
  assert.ok(source.includes(JSON.stringify('div.grid a[href*="/view/index.php"]')));
  const items = String.raw`a[a=/x][b^=https://example.org][c$=.jpg i][d~=/a?q=b&c=d s][e|=/x][f*=/a\"b][g='[href=/x]'][h="ok"][i=plain]`;
  const normalized = String.raw`a[a="/x"][b^="https://example.org"][c$=".jpg" i][d~="/a?q=b&c=d" s][e|="/x"][f*="/a\"b"][g='[href=/x]'][h="ok"][i=plain]`;
  const output = render({}, { config: { items, headers: { test: items } } });
  assert.ok(output.includes('"items": ' + JSON.stringify(normalized)));
  assert.ok(output.includes('"test": ' + JSON.stringify(items)));
});

test('Nuxt bindings accept bounded index assignments and reject executable statements', () => {
  const parse = statement => parseNuxtIife('window.__NUXT__=(function(a,b,c){' + statement +
    'return {tags:a,meta:b};})([],{},"冒险");');
  const data = parse('a[0]=c;a[1]="亲情";b["category"]=c;');
  assert.deepEqual(data.tags, ['冒险', '亲情']);
  assert.equal(data.meta.category, '冒险');
  assert.throws(() => parseNuxtIife('window.__NUXT__=(function(a){a[2]=1;return a})(Array(2));'), /Nuxt index/);
  for (const size of ['-1', '1.5', '10000', 'run()', '1,2']) {
    assert.throws(() => parseNuxtIife('window.__NUXT__=(function(a){return a})(Array(' + size + '));'), /Nuxt/);
  }
  for (const statement of ['unknown[0]=c;', 'c[0]=a;', 'a[999999999]=c;', 'a[-1]=c;',
    'a[1]=c;', 'a[0]=run();', 'a[0]=a;', 'a[0]=missing;', 'b["__proto__"]=c;',
    'b["constructor"]=a;', 'b["prototype"]=a;', 'a.length=3;', 'while(true){}']) {
    assert.throws(() => parse(statement), /Nuxt/, statement);
  }
});

test('declarative form search uses unescaped values and sends the selected page', async t => {
  const code = fixture('parsed').replace(/fun searchMangaRequest[^\n]+/, [
    'fun searchMangaRequest(page: Int, query: String): Request {',
    'val body = FormBody.Builder().add("q", query).add("p", page.toString()).build()',
    'return POST("$baseUrl/find", headers, body)',
    '}',
  ].join('\n'));
  const { script } = convert(t, { site: ['', code] });
  const { calls } = await exercise(script('kei.en.site'), documentsFor, snapshots(base, scenarios.parsed));
  assert.equal(calls[1].body.q, '龙 & sky');
  assert.equal(calls[1].body.p, '2');
  assert.equal(calls[1].url, base + '/find');
});

test('generic JSON DTO mapping and multi-language feed profile', async t => {
  const { script } = convert(t, {
    rest: ['', fixture('rest')],
    feed: ['', 'const val API_URL = "https://api.example"\nval routes = listOf("/at-home/server/", "availableTranslatedLanguage[]", "/feed")'],
  });
  await exercise(script('kei.en.rest'), url => {
    if (url.pathname === '/book') return { name: 'Story', parts: [{ link: '/chapter', caption: 'Chapter 1' }] };
    if (url.pathname === '/chapter') return { images: [{ file: '/1.jpg' }, { file: '/2.jpg' }] };
    return { books: [{ name: 'Story', link: '/book', art: '/poster.jpg' }] };
  });
  await exercise(script('kei.en.feed'), dexResponse);
});

test('localized REST lists and flattened route data with deferred slots', async t => {
  const { script } = convert(t, { localized: ['', 'val routes = listOf("/chapters/list", "/api/search", "manga_list", "/images")'] });
  const result = await exercise(script('kei.en.localized'), url => {
    if (url.pathname === '/api/search') {
      assert.equal(url.searchParams.get('lang'), 'en');
      return { results: [{ manga_id: 3, title: 'Story' }] };
    }
    if (url.pathname === '/manga/3.data') {
      const table = [{ _1: 2 }, 'pages/MangaDetailPage', { _3: 4 }, 'data', { _5: 6 }, 'mangaData', { _7: 8 }, 'manga', ['P', 6]];
      return JSON.stringify(table) + '\nP6:' + JSON.stringify([{ _10: 11 }, 'title', 'Story']);
    }
    if (url.pathname === '/api/manga/3/chapters/list') return [{ id: 7, source: 'user', chapter_number: 3, language: 'en' }];
    assert.equal(url.pathname, '/api/uploads/7/images');
    return { images: [{ url: '/1.jpg' }, { url: '/2.jpg' }] };
  });
  assert.equal(result.calls.length, 5);
});

test('MCCMS JSON API paths and page order are derived from the two IDs', async t => {
  const { script } = convert(t, { site: ['mccms',
    'class Site : MCCMS() { val api = listOf("/api/data/pic?cid=", "/api/data/comicinfo?cid=") }'] });
  await exercise(script('kei.en.site'), url => {
    if (url.pathname === '/api/data/comic') return { data: [{ name: 'Story', url: '/index.php/comic/11', pic: '/cover.jpg' }] };
    if (url.pathname === '/index.php/api/data/comicinfo') {
      assert.equal(url.searchParams.get('cid'), '11');
      return { data: { name: 'Story' } };
    }
    if (url.pathname === '/api/comic/chapter') return { data: [{ link: '/chapter/22', name: 'Chapter' }] };
    assert.equal(url.searchParams.get('cid'), '22');
    return { data: [{ xid: 2, img: '/2.jpg' }, { xid: 1, img: '/1.jpg' }] };
  });
});

test('subclass selectors, POST form, directory, date and AJAX chapter overrides', async t => {
  const { script } = convert(t, { site: ['madara', [
    'class Site : MadaraNoAjax() {',
    'override val mangaSubString = "books"',
    'override val useNewChapterEndpoint = true',
    'override val chapterDateFormat = SimpleDateFormat("dd/MM/yyyy")',
    'override fun chapterListSelector() = "li.custom"',
    '}',
  ].join('\n')] });
  const source = script('kei.en.site');
  assert.match(source, /"dateFormat": "dd\/MM\/yyyy"/);
  const docs = snapshots(base, { ...scenarios.madara, chapters: 'li.custom' });
  const { calls } = await exercise(source, url => url.pathname.endsWith('/ajax/chapters/') ? 'detail' : documentsFor(url), docs);
  assert.equal(calls[0].url, base + '/books/?m_orderby=views');
  assert.equal(calls[3].url, base + '/book/1/ajax/chapters/');
  assert.equal(calls[3].options.headers['Content-Type'], 'application/x-www-form-urlencoded');
});

test('bad manifests, syntax, API use and missing methods fail closed', t => {
  const { script } = convert(t, { site: ['madara', 'class Site'] });
  const source = script('kei.en.site');
  for (const [from, to] of [
    ['"schemaVersion": 2', '"schemaVersion": 1'], ['"comic"', '"audio"'], [/"version": "[\d.]+"/, '"version": "unstable"'],
    ['kei.en.site', 'kei.en.png'], ['"nsfw": false', '"nsfw": 0'], ['"keiyoushi"', '"bad"'],
    ['globalThis.getDetail', 'globalThis.absent'], [base, 'file:///tmp'],
  ]) assert.throws(() => verifyPlugin(source.replace(from, to)));
  assert.throws(() => verifyPlugin(source + 'fetch("https://example.com")'), /Forbidden/);
  assert.throws(() => verifyPlugin(source + '}'), SyntaxError);
});

const requestFixture = body => fixture('parsed').replace(/fun searchMangaRequest[^\n]+/, () =>
  'fun searchMangaRequest(page: Int, query: String): Request {\n' + body + '\n}');
const runParsed = script => exercise(script, documentsFor, snapshots(base, scenarios.parsed));

test('HttpUrl builder resolves constants, encoded fields, conditional offset and query branches', async t => {
  const code = requestFixture(`
    val q = query.trim()
    if (query.isNotBlank()) {
      val builder = endpoint.toHttpUrl().newBuilder().apply {
        addPathSegments("find/books")
        addPathSegment(q)
        addEncodedQueryParameter("q", q)
        if (page > 1) addQueryParameter("start", ((page - 1) * SIZE + 1).toString())
        filters.forEach { addQueryParameter("optional", it.value) }
      }
      return GET(builder.build())
    } else { return GET("$baseUrl/default") }
  `) + `
    const val SIZE = 12
    val api = "$baseUrl/api"
    val endpoint = api + "/v2"
  `;
  const { script, out } = convert(t, { routes: ['', code] });
  const { calls, host } = await runParsed(script('kei.en.routes'));
  assert.equal(calls[1].url, base + '/api/v2/find/books/%E9%BE%99%20%26%20sky?q=%E9%BE%99%20%26%20sky&start=13');
  await host.search(' $&/#? ', 1);
  assert.equal(calls.at(-1).url, base + '/api/v2/find/books/%24%26%2F%23%3F?q=%24%26%2F%23%3F');
  assert.equal(verifyRepo(out).verified, 1);
});

test('HttpUrl.Builder, buildString and templates keep page zero and offsets', async t => {
  const cases = [
    ['return GET(HttpUrl.Builder().scheme("https").host("api.example").addPathSegment("find").addQueryParameter("q", query).build())',
      'https://api.example/find?q='],
    ['val path = buildString { append(baseUrl); append("/"); append(page - 1); append("?q="); append(query) }\nreturn GET(path)', base + '/1?q='],
    ['return GET(baseUrl + "/${(page - 1) * 25}?q=$query")', base + '/25?q='],
  ];
  for (const [body, expected] of cases) {
    const { script } = convert(t, { path: ['', requestFixture(body)] });
    const { calls } = await runParsed(script('kei.en.path'));
    assert.equal(calls[1].url, expected + encodeURIComponent('龙 & sky'));
  }
});

for (const [name, expression] of [
  ['buildJsonObject', 'buildJsonObject { put("query", query.trim()); put("page", page); put("limit", 15) }.toJsonRequestBody()'],
  ['JSONObject', 'JSONObject().put("query", query).put("page", page).put("limit", 15).toString().toRequestBody(media)'],
  ['RequestBody', 'RequestBody.create(media, """{"query":"$query","page":$page,"limit":15}""")'],
  ['SearchBody', 'SearchBody(query, page, 15).toJsonRequestBody()'],
]) {
  test(name + ' serializes JSON with original keyword and numeric pagination', async t => {
    const code = requestFixture('val body = ' + expression + '\nreturn POST("$baseUrl/find", headers, body)') +
      '\ndata class SearchBody(val query: String, val page: Int, val limit: Int)';
    const { script } = convert(t, { post: ['', code] });
    const { host, calls } = await runParsed(script('kei.en.post'));
    const query = '字"&$&/{page}\\';
    await host.search(query, 4);
    const call = calls.at(-1);
    assert.equal(call.options.headers['Content-Type'], 'application/json');
    assert.equal(call.url, base + '/find');
    assert.deepEqual(JSON.parse(call.body), { query, page: 4, limit: 15 });
  });
}

test('FormBody keeps arbitrary characters and computes the zero-based offset', async t => {
  const code = requestFixture(`
    val payload = FormBody.Builder().apply {
      add("q", query.trim())
      add("p", "$page")
      add("offset", ((page - 1) * 12).toString())
    }.build()
    return POST("$baseUrl/find", headers, payload)
  `);
  const { script } = convert(t, { form: ['', code] });
  const { calls } = await runParsed(script('kei.en.form'));
  assert.deepEqual({ ...calls[1].body }, { q: '龙 & sky', p: '2', offset: '12' });
  assert.equal(calls[1].options.headers['Content-Type'], 'application/x-www-form-urlencoded');
});

const hybrid = fixture('hybrid');
const hybridDocs = () => snapshots(base, { ...scenarios.parsed, title: 'h1', link: 'a[href]' });

test('JSON search and HTML details follow two helpers, multiline selectors and attribute fallbacks', async t => {
  for (const array of [false, true]) {
    const code = array ? hybrid.replace('parseAs<Search>()', 'parseAs<List<Entry>>()').replace('dto.data.hit', 'dto') : hybrid;
    const { script, out } = convert(t, { hybrid: ['', code] });
    const books = [{ slug: '1', name: 'Story' }];
    const { calls } = await exercise(script('kei.en.hybrid'), url =>
      url.pathname === '/search' ? array ? books : { data: { hit: books } } : documentsFor(url), hybridDocs());
    assert.equal(calls[2].url, base + '/book/1');
    assert.equal(verifyRepo(out).verified, 1);
  }
});

test('HTML search and JSON page arrays run independently', async t => {
  const code = fixture('parsed').replace(/fun pageListParse[^]*?    }/, 'fun pageListParse() = response.parseAs<List<String>>().mapIndexed { i, url -> Page(i, imageUrl = url) }');
  const { script } = convert(t, { mixed: ['', code] });
  await exercise(script('kei.en.mixed'), url => url.pathname === '/reader/2' ? ['/1.jpg', '/2.jpg'] : documentsFor(url), snapshots(base, scenarios.parsed));
});

test('dynamic requests, authentication and response mutation fail closed', t => {
  const { report } = convert(t, {
    unknown: ['', requestFixture('return GET("$baseUrl/find?q=$query&x=$unknown")')],
    signature: ['', requestFixture('val url = baseUrl.toHttpUrl().newBuilder().addQueryParameter("sig", sign(query)).addQueryParameter("q", query)\nreturn GET(url)')],
    body: ['', requestFixture('POST("$baseUrl/find", headers, FormBody.Builder().add("q", query).add("k", secret()).build())')],
    unsafe: ['', fixture('parsed') + '\naddInterceptor { chain -> refreshToken(); chain.proceed(request) }'],
    mutated: ['', fixture('parsed') + '\naddInterceptor { chain -> rewrite(chain.proceed(request)) }'],
    unknownOverride: ['madara', 'override fun parsePages() = executeRemote()'],
    encrypted: ['', 'class Library : KeiSource() { fun read() = data.aesDecrypt(cipher) }'],
  });
  assert.equal(report.stats.passed, 0);
  assert.equal(report.stats.manual.unresolved_search_request, 2);
  assert.equal(report.stats.manual.custom_post_body, 1);
  assert.equal(report.stats.manual.custom_interceptor_or_protocol, 2);
  assert.equal(report.stats.manual.unsupported_crypto_flow, 1);
  assert.equal(report.stats.manual.custom_kotlin_override, 1);
});

test('hard blockers take precedence over supported themes and text codecs', t => {
  const { report } = convert(t, {
    image: ['mmlook', 'val x = response.aesDecrypt(cipher)'],
    binary: ['mccms', 'val b = response.body.bytes()\nval data = b.aesDecrypt(cipher)'],
    gate: ['hentaihand', 'addInterceptor(GatekeeperInterceptor())'],
    sucuri: ['madara', 'sucuriInterceptor()'],
    script: ['mangaverse', 'QuickJs.create().use { it.evaluate(script) }'],
    bitmap: ['guya', 'Bitmap.createBitmap()'], drm: ['guya', 'MediaDrm()'], webview: ['guya', 'WebView()'],
  });
  assert.equal(report.stats.passed, 0);
  assert.equal(report.stats.blocked.blocked_image_crypto, 2);
  assert.equal(report.stats.blocked.blocked_antibot_pow, 2);
  assert.equal(report.stats.blocked.blocked_dynamic_js, 1);
  assert.equal(report.rows.filter(row => row.status === 'blocked').length, 8);
});

const themeHeaders = body => 'class Site : MangaThemesia() { override fun headersBuilder() = ' + body + ' }';

for (const theme of ['', 'mangathemesia']) {
  test((theme || 'parsed') + ' keeps the adult cookie off until explicit opt-in', async t => {
    const builder = 'super.headersBuilder().apply { if (showR18Default) add("Cookie", "isAdult=1") }';
    const code = theme ? themeHeaders(builder) : fixture('parsed').replace('super.headersBuilder()', builder);
    const { script } = convert(t, { safe: [theme, code] });
    const { calls, pages, host } = await exercise(script('kei.en.safe'), documentsFor, snapshots(base, scenarios[theme || 'parsed']));
    assert.equal(host.manifest.nsfw, false);
    assert.deepEqual(calls.map(call => call.options.headers.Cookie), [undefined, undefined, undefined, undefined]);
    assert.equal(pages[0].httpHeaders.Cookie, undefined);
    host.cadence.storage.get = async key => key === 'showR18Default';
    const result = await host.search('book');
    assert.equal(calls.at(-1).options.headers.Cookie, 'isAdult=1');
    assert.equal(result.items[0].coverHeaders.Cookie, undefined);
  });
}

test('unmodelled cookie preferences require manual conversion', t => {
  const { report } = convert(t, {
    age: ['mangathemesia', themeHeaders('super.headersBuilder().add("Cookie", "age_verified=1")')],
    when: ['', fixture('parsed').replace('super.headersBuilder()', 'super.headersBuilder().apply { when (lang) { "en" -> add("Cookie", "lang=en") } }')],
    other: ['mangathemesia', 'if (optIn) addHeader("cookie", "locale=en")'],
    ternary: ['', fixture('parsed') + '\nval h = enabled ? builder.set("Cookie", "lang=en") : builder'],
    dynamic: ['mangathemesia', themeHeaders('super.headersBuilder().add("Cookie", preference)')],
    nested: ['mangathemesia', themeHeaders('if (enabled) super.headersBuilder().add("Cookie", "lang=en") else super.headersBuilder()')],
  });
  assert.equal(report.stats.manual.custom_interceptor_or_protocol, 6);
});

test('conditional and request-specific constants do not become default headers', async t => {
  const code = fixture('parsed').replace('super.headersBuilder()', 'super.headersBuilder().add("Accept", "text/html")') + `
    override fun Headers.Builder.configureHeaders() = apply { if (flag) set("User-Agent", "conditional") }
    fun xhr() = request.newBuilder().header("X-Requested-With", "XMLHttpRequest").build()
    override fun getImageRequest(page: Page) = super.getImageRequest(page).newBuilder().removeHeader("Referer").build()
  `;
  const { script } = convert(t, { headers: ['', code] });
  const { calls, pages } = await runParsed(script('kei.en.headers'));
  assert.deepEqual(Object.keys(calls[0].options.headers), ['Referer', 'Accept']);
  assert.equal(pages[0].httpHeaders.Accept, 'text/html');
  assert.equal(pages[0].httpHeaders.Referer, undefined);
});

test('known header interceptors are applied only to matching origins', async t => {
  const code = fixture('parsed') + `
    override fun OkHttpClient.Builder.configureClient() = addInterceptor { chain ->
      chain.proceed(chain.request().newBuilder().header("Cookie", "lang=en").removeHeader("X-Requested-With").build())
    }
    addInterceptor(acceptHeaderInterceptor())
  `;
  const { script } = convert(t, { headers: ['', code] });
  const { calls, pages } = await runParsed(script('kei.en.headers'));
  assert.equal(calls[0].options.headers.Cookie, 'lang=en');
  assert.equal(pages[0].httpHeaders.Cookie, undefined);
  assert.equal(pages[0].httpHeaders.Referer, base + '/read/');
});

for (const [slug, site] of Object.entries(overrideSites)) {
  test('Kotlin override binding and headers: ' + slug, async t => {
    const { report, script, out } = convert(t, { [slug]: site });
    if (['overload', 'complexhelper', 'modifier', 'backticks', 'refconditional', 'refchineseconditional', 'refconflict'].includes(slug)) {
      const [row] = report.rows;
      assert.equal(row.status, 'manual');
      assert.equal(row.reason, slug.startsWith('ref') ? 'custom_interceptor_or_protocol' : 'custom_kotlin_override');
      assert.deepEqual(readdirSync(join(out, 'plugins')), []);
    } else if (!site[0]) {
      const { calls, pages } = await runParsed(script('kei.en.' + slug));
      const path = slug === 'realoverride' ? '/preview/' : slug.startsWith('ref') ? '/read/' : '/';
      assert.deepEqual([calls.at(-1).options.headers.Referer, ...pages.map(page => page.httpHeaders.Referer)],
        [base + path, base + path, base + path]);
      if (slug === 'refchain' || slug === 'refapply') assert.equal(pages[0].httpHeaders.Accept, 'text/html');
    } else {
      const docs = snapshots(base, { ...scenarios.mangathemesia, pages: 'img.page', attr: 'data-file' });
      await exercise(script('kei.en.' + slug), documentsFor, docs);
    }
  });
}

test('only the source member override can change the inherited Referer', async t => {
  const preview = 'super.headersBuilder().add("Referer", "$baseUrl/preview/")';
  const member = (declaration, source = overrideSites.inherited[1]) =>
    ['', source.replace('class Library : ParsedHttpSource() {', '$&\n    ' + declaration)];
  const { script } = convert(t, {
    parameter: member('override fun headersBuilder(page: Page) = ' + preview),
    nested: member('fun preview() = object : Source() { override fun headersBuilder() = ' + preview + ' }'),
    localclass: member('fun preview() { class Preview : Source() { override fun headersBuilder() = ' + preview + ' } }'),
    overload: member('private fun headersBuilder(debug: Boolean) = ' + preview, fixture('parsed')),
    singleton: ['', fixture('parsed').replace('abstract class Library', 'object 图书馆 /* } */').replace(
      'override fun headersBuilder', 'val marker = "} }"\n    override fun headersBuilder')],
  });
  for (const [slug, path] of Object.entries({ parameter: '/', nested: '/', localclass: '/', overload: '/read/', singleton: '/read/' })) {
    const { calls, pages } = await runParsed(script('kei.en.' + slug));
    const expected = base + path;
    assert.equal(calls.at(-1).options.headers.Referer, expected);
    assert.equal(pages[0].httpHeaders.Referer, expected);
  }
});

test('header ownership follows module inheritance and excludes unrelated clients', async t => {
  const source = fixture('parsed');
  const { script } = convert(t, {
    inheritedchain: ['', source.replace('ParsedHttpSource()', '中间层(1, 2), Marker'),
      'abstract class 中间层(a: Int, b: Int) : `基 类`()\nabstract class `基 类` : pkg.ParsedHttpSource()'],
    basebuilder: ['', overrideSites.inherited[1].replace('ParsedHttpSource()', 'Shared()'),
      'abstract class Shared : HttpSource() { override fun headersBuilder() = super.headersBuilder().add("Referer", "$baseUrl/read/") }'],
    both: ['', overrideSites.nestedpreview[1].replace('private class Preview',
      'override fun headersBuilder() = super.headersBuilder().add("Referer", "$baseUrl/read/")\n    private class Preview')],
    externalhelper: ['', source + '\nclass Helper : Client() { override fun headersBuilder() = super.headersBuilder() }',
      'open class Client { open fun headersBuilder() = Headers.Builder() }'],
  });
  for (const slug of ['inheritedchain', 'basebuilder', 'both', 'externalhelper']) {
    const { calls, pages } = await runParsed(script('kei.en.' + slug));
    assert.equal(calls.at(-1).options.headers.Referer, base + '/read/');
    assert.equal(pages[0].httpHeaders.Referer, base + '/read/');
  }
});

test('unresolved or conflicting source ownership requires manual conversion', t => {
  const inherited = overrideSites.inherited[1];
  const override = 'override fun headersBuilder() = super.headersBuilder()';
  const { report, out } = convert(t, {
    unknownbase: ['', inherited + '\nclass Other : ExternalBase() { ' + override + ' }'],
    cycle: ['', inherited + '\nclass Other : Base() { ' + override + ' }\nclass Base : Other()'],
    multiple: ['', fixture('parsed') + '\nclass Other : HttpSource()'],
  });
  assert.equal(report.stats.manual.custom_interceptor_or_protocol, 3);
  assert.deepEqual(readdirSync(join(out, 'plugins')), []);
});

test('ambiguous methods and unresolved header values require manual conversion', t => {
  const [theme, direct] = overrideSites.directabs;
  const { report } = convert(t, {
    reversed: [theme, 'protected fun `pageListParse`(response: Response) = response.asJsoup()\n' + direct],
    unsupported: [theme, direct + '\nprivate fun pageListParse(doc: Document = cached()) = doc'],
    helperonly: [theme, direct.replace('override open', 'private')],
    continued: [theme, overrideSites.directattr[1] + '\n// Skip the preview\n.drop(1)'],
    unbound: ['', overrideSites.inherited[1] + '\noverride fun headersBuilder() = super.headersBuilder()'],
    unknown: ['', overrideSites.inherited[1].replace('class Library : ParsedHttpSource() {',
      'class Library : ParsedHttpSource() { init { override fun headersBuilder() = super.headersBuilder() }')],
    invalidlocal: ['', overrideSites.localhelper[1].replace('fun headersBuilder()', 'override fun headersBuilder()')],
    dynamicreferer: ['', fixture('parsed').replace('$baseUrl/read/', '$baseUrl/$mode/')],
  });
  assert.equal(report.stats.manual.custom_kotlin_override, 4);
  assert.equal(report.stats.manual.custom_interceptor_or_protocol, 4);
});

test('theme page overrides require the selected node attribute as the entire image URL', t => {
  const override = expression => ['mangathemesia', 'override fun pageListParse(document: Document) = ' +
    'document.select("img.page").mapIndexed { i, node -> Page(i, imageUrl = ' + expression + ') }'];
  const { report, out } = convert(t, {
    direct: override('node.attr("abs:src")'),
    joined: override('"https://cdn.example/" + node.attr("data-id") + ".jpg"'),
    suffix: override('node.absUrl("data-id") + ".jpg"'),
    interpolated: override('"https://cdn.example/${node.attr("data-id")}"'),
    fallback: override('node.absUrl("data-src").ifEmpty { node.absUrl("src") }'),
    different: override('other.attr("src")'),
    mccms: ['mccms', 'class Site : MCCMS() { val paths = "/api/data/pic?cid=/api/data/comicinfo?cid="\n' +
      override('node.attr("data-id") + ".jpg"')[1] + '\n}'],
    duplicate: ['mangathemesia', override('node.attr("data-id") + ".jpg"')[1] + '\n' + override('node.attr("src")')[1]],
  });
  assert.deepEqual(readdirSync(join(out, 'plugins')), ['kei.en.direct.js']);
  assert.equal(report.stats.manual.custom_kotlin_override, 7);
});

test('white-listed theme overrides alter search, chapters and image attributes', async t => {
  const code = `
    override val searchQueryParameter = "term"
    override fun getSearchMangaList() = super.getSearchMangaList(page, query, filters)
    override fun parseChapterList() = super.parseChapterList(document, url.replace("/reader/", "/read/"))
    override fun pageListParse(response: Response) = response.asJsoup().select("img.custom").mapIndexed { i, node ->
      Page(i, imageUrl = node.absUrl("data-image"))
    }
  `;
  const { script } = convert(t, { css: ['mangathemesia', code] });
  const docs = snapshots(base, { ...scenarios.mangathemesia, pages: 'img.custom', attr: 'data-image' });
  (await docs.reader.select('img.custom')).push(node('<img src="/unrelated.jpg">', base));
  const { calls } = await exercise(script('kei.en.css'), url => url.pathname.startsWith('/read/') ? 'reader' : documentsFor(url), docs);
  assert.equal(new URL(calls[1].url).searchParams.get('term'), '龙 & sky');
  assert.equal(calls.at(-1).url, base + '/read/2?p=1');
});

test('packed literals, LZ Base64 and Nuxt IIFEs decode without executing input', () => {
  assert.equal(unpackPackedJs("function(p,a,c,k,e,d){}('0 1',2,2,'one|two'.split('|'),0,{})"), 'one two');
  assert.equal(lzDecompressBase64('BIUwNmD2AEDukCcwBMg='), 'Hello world');
  const data = parseNuxtIife(`window.__NUXT__=(function(a,b,c){return {title:a,items:[b,{item:'ok',flag:c}],__proto__:{bad:true}}}("龙\\u0026",2,!0));`);
  assert.equal(data.title, '龙&');
  assert.equal(data.items[1].flag, true);
  assert.equal(data.bad, undefined);
  assert.throws(() => unpackPackedJs('arbitrary()'));
  assert.throws(() => lzDecompressBase64('Z'));
  assert.throws(() => parseNuxtIife('window.__NUXT__=(function(a){return {x:a()}}(1))'));
  assert.throws(() => parseNuxtIife('window.__NUXT__=(function(a){return {x:a}}(run()))'));
});

test('render inlines only declared codecs and passes VM and digest verification', t => {
  const { script } = convert(t, { plain: ['madara', ''] });
  assert.doesNotMatch(script('kei.en.plain'), /unpackPackedJs|lzDecompressBase64|parseNuxtIife/);
  const { sha256, ...manifest } = verifyPlugin(script('kei.en.plain'));
  const code = render(manifest, { config: {}, codecs: ['unpackPackedJs', 'lzDecompressBase64', 'parseNuxtIife'] });
  assert.doesNotMatch(code, /\beval\b|\bFunction\b/);
  assert.notEqual(verifyPlugin(code).sha256, sha256);
  assert.throws(() => render(manifest, { config: {}, codecs: ['constructor'] }));
});

test('v2.1 crypto host covers codecs, authentication, limits and binary IVs', async () => {
  assert.equal(await crypto.hexDecode(await crypto.hexEncode('中文')), '中文');
  assert.equal(await crypto.sha1('abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
  assert.equal(await crypto.hmacSha1('key', 'abc'), '4fd0b215276ef12f2b3e4c8ecac2811498b656fc');
  assert.equal(await crypto.gunzip({ data: gzipSync('龙').toString('base64') }), '龙');
  assert.equal(await crypto.pbkdf2({ password: 'password', salt: 'salt', hash: 'sha1', keyLength: 20, iterations: 1 }),
    '0c60c80f961f0e71f3a9b524af6012062fe037a6');
  await assert.rejects(crypto.hexDecode('abc'));
  await assert.rejects(crypto.xorBytes({ key: '', data: '' }));
  await assert.rejects(crypto.pbkdf2({ password: '', salt: '', keyLength: 32, iterations: 200001 }));
  await assert.rejects(crypto.gunzip({ data: gzipSync(Buffer.alloc(4194305)).toString('base64') }));
  for (const cipher of ['CBC', 'CTR', 'ECB', 'GCM']) {
    const opts = { cipher, key: '0123456789abcdef' };
    if (cipher !== 'ECB') opts.iv = cipher === 'GCM' ? 'abcdefghijkl' : 'abcdefghijklmnop';
    const ciphertext = await crypto.aesEncrypt({ ...opts, plaintext: '龙' });
    assert.equal(await crypto.aesDecrypt({ ...opts, ciphertext }), '龙');
    if (cipher === 'GCM') await assert.rejects(crypto.aesDecrypt({ ...opts, ciphertext, tag: Buffer.alloc(16).toString('base64') }));
  }
  const gcm = { cipher: 'GCM', key: '0123456789abcdef', iv: 'abcdefghijkl' };
  const ciphertext = await crypto.aesEncrypt({ ...gcm, plaintext: '文', aad: 'meta', outputEncoding: 'hex' });
  assert.equal(await crypto.aesDecrypt({ ...gcm, ciphertext: ciphertext.slice(0, -32), tag: ciphertext.slice(-32),
    inputEncoding: 'hex', aad: '6d657461' }), '文');
  for (const opts of [{ cipher: 'ECB' }, { padding: 'pkcs7' }, { tag: '' }, { outputEncoding: 'utf8' },
    { cipher: 'CTR', iv: '0123456789abcdef', aad: 'meta' }]) {
    await assert.rejects(crypto.aesEncrypt({ ...gcm, plaintext: '文', ...opts }),
      { message: 'crypto.aesEncrypt failed (FormatException)' });
  }
  await assert.rejects(crypto.gunzip({ data: gzipSync('x').toString('base64'), rawDeflate: 0 }));
  await assert.rejects(crypto.xorBytes({ data: '_w==', key: 'a', outputEncoding: 'hex' }));
  await assert.rejects(crypto.base64UrlDecode('_w'));
});

test('hentaihand anonymous REST uses language IDs and rejects unsafe display text', async t => {
  const { script } = convert(t, { catalog: ['hentaihand', 'override val chapters = false\nval hhLangId = when (lang) { "en" -> listOf(2, 27) }'] });
  let title = 'Story';
  const respond = url => {
    const item = { title, slug: 'book', image_url: '/cover.jpg' };
    if (url.pathname === '/api/comics') return { data: [item] };
    if (url.pathname === '/api/comics/book') return item;
    assert.equal(url.pathname, '/api/comics/book/images');
    return { images: [1, 2].map(n => ({ source_url: '/' + n + '.jpg' })) };
  };
  const { calls, host } = await exercise(script('kei.en.catalog'), respond);
  assert.equal(new URL(calls[1].url).searchParams.get('languages[-2]'), '27');
  assert.equal(new URL(calls[1].url).searchParams.get('q'), '龙 & sky');
  for (title of ['https://evil.example', 'token=abc', 'Cookie: test', 'image.png']) await assert.rejects(host.search('test'), /Missing title/);
});

test('mangaverse reads localized HTML and subsequent AJAX fragments', async t => {
  const { script } = convert(t, { wp: ['mangaverse', ''] });
  const selectors = { items: '.series-card a.series-card-link', link: 'a[href]', search: '.search-series-results .series-card a.series-card-link',
    title: 'h1.series-title', chapters: 'article.chapter-item a.chapter-link', pages: '.entry-content figure > img', attr: 'data-src' };
  const docs = snapshots(base, selectors);
  const selectFirst = docs.list.selectFirst;
  docs.list.selectFirst = async css => css === 'script#mangaverse-load-more-js-extra' ? node('<script>var ajax={"nonce":"demo"};</script>', base) : selectFirst(css);
  const { host } = await exercise(script('kei.en.wp'), (url, body) => {
    if (url.pathname === '/wp-admin/admin-ajax.php') {
      assert.equal(body.lang, 'en');
      assert.equal(body.nonce, 'demo');
      if (body.type === 'series') {
        assert.equal(body.category_id, '7');
        const key = 'group' + body.page;
        docs[key] = node('<main>', base, {
          [selectors.chapters]: [node('<a href="/chapter/' + body.page + '">Chapter ' + body.page + '</a>', base)],
        });
        return { data: { html: key, has_more: Number(body.page) < 10 } };
      }
      assert.equal(body.page, '2');
      return { data: { html: 'list', has_more: true } };
    }
    return documentsFor(url);
  }, docs);
  assert.equal((await host.getPopular(2)).hasNextPage, true);
  docs.detail = node('<main>', base, {
    [selectors.title]: [node('<h1>Story</h1>', base)],
    [selectors.chapters]: [node('<a href="/chapter/1">Chapter 1</a>', base)],
    '#load-more-series': [node('<button data-category="7">', base)],
    'script#mangaverse-load-more-js-extra': [node('<script>var ajax={"nonce":"demo"};</script>', base)],
  });
  const detail = await host.getDetail('k1:' + await crypto.base64UrlEncode('/book/1'));
  assert.equal(detail.chapters.length, 10);
  assert.equal(detail.chapters.at(-1).title, 'Chapter 10');
});

test('MCCMS reads CBC page JSON prefixed by a 16-byte IV', async t => {
  const key = '0123456789abcdef';
  const { script, out } = convert(t, { enc: ['mccms', 'val encryptedPageList = true\nconst val PARAMS_KEY = "' + key + '"'] });
  const iv = 'ffeeddccbbaa99887766554433221100';
  const data = await crypto.aesEncrypt({ cipher: 'CBC', key, iv, ivEncoding: 'hex', outputEncoding: 'hex',
    plaintext: JSON.stringify({ images: ['/1.jpg', '/2.jpg'] }) });
  const params = Buffer.from(iv + data, 'hex').toString('base64');
  const docs = snapshots(base, scenarios.mccms);
  docs.reader = node('<main>', base, { script: [node("<script>params = '" + params + "'</script>", base)] });
  await exercise(script('kei.en.enc'), documentsFor, docs);
  assert.equal(verifyRepo(out).verified, 1);
});

test('mmlook unpacks a static table and decodes Base64 / XOR / Base64 pages', async t => {
  const code = 'fun decrypt() { val key = when (index) { 0 -> "test" } }';
  const { script } = convert(t, { packed: ['mmlook', code] });
  const data = await crypto.base64Encode(JSON.stringify(['/1.jpg', '/2.jpg']));
  const cipher = await crypto.xorBytes({ data, dataEncoding: 'utf8', key: 'test', outputEncoding: 'base64' });
  const docs = snapshots(base, { items: '.likedata', search: '.item-data > div', link: 'a[href]', title: '.comicInfo .detinfo h1',
    chapters: '.chapterlistload > :first-child a[href]' });
  docs.reader = node('<main>', base, {
    '.readerContainer': [node('<div data-id="0">', base)],
    script: [node(`<script>function(p,a,c,k,e,d){}('0 1="${cipher}"',2,2,'var|data'.split('|'),0,{})</script>`, base)],
  });
  const generated = script('kei.en.packed');
  assert.doesNotMatch(generated, /\beval\b|\bFunction\b/);
  await exercise(generated, documentsFor, docs);
});

test('koi PBKDF2 and CBC yield an HTML image fragment', async t => {
  const { script } = convert(t, { koi: ['koi', ''] });
  const salt = '01020304';
  const iv = '00'.repeat(16);
  const key = await crypto.pbkdf2({ password: 'abc', salt, saltEncoding: 'hex', iterations: 999, keyLength: 32 });
  const ciphertext = await crypto.aesEncrypt({ cipher: 'CBC', iv, ivEncoding: 'hex', key, keyEncoding: 'hex', plaintext: 'fragment' });
  const docs = snapshots(base, { items: 'ul.most-views.single-list-comic li.position-relative', link: 'a[href]',
    title: 'h2.info-title', chapters: '.chapter-table table tbody tr a.text-capitalize[href]', pages: 'img', attr: 'src' });
  docs.fragment = docs.reader;
  const html = JSON.stringify(JSON.stringify({ salt, iv, ciphertext }));
  docs.reader = node('<main>', base, { script: [node('<script>secretOne="a";secretTwo="b";secretThree="c";htmlContent=' + html + ';</script>', base)] });
  await exercise(script('kei.en.koi'), url => url.pathname.endsWith('admin-ajax.php') ?
    { data: [{ title: 'Story', link: '/book/1' }] } : documentsFor(url), docs);
});

test('standard base64 requires padding while base64url permits its omission', async () => {
  assert.equal(await crypto.base64UrlDecode('YQ'), 'a');
  assert.equal(await crypto.base64Decode('YQ=='), 'a');
  await assert.rejects(crypto.base64Decode('YQ'), { message: 'crypto.base64Decode failed (FormatException)' });
  await assert.rejects(crypto.xorBytes({ data: 'YQ', key: 'A', outputEncoding: 'hex' }),
    { message: 'crypto.xorBytes failed (FormatException)' });
});

for (const encoding of ['base64', 'base64url']) {
  test('mangahub checks GCM and escapes GraphQL variables using ' + encoding, async t => {
    const { script } = convert(t, { hub: ['mangahub', 'override val mangaSource = "example"'] });
    const key = Buffer.alloc(16, 255).toString('base64');
    const iv = Buffer.alloc(12, 251).toString('base64');
    const bytes = Buffer.from(await crypto.aesEncrypt({ cipher: 'GCM', key, keyEncoding: 'base64', iv, ivEncoding: 'base64',
      plaintext: JSON.stringify({ p: '/', i: ['1.jpg', '2.jpg'] }) }), 'base64');
    const pages = ['enc', 'v1', 'demo', Buffer.from(iv, 'base64').toString(encoding),
      bytes.subarray(-16).toString(encoding), bytes.subarray(0, -16).toString(encoding)].join(':');
    const { calls, host } = await exercise(script('kei.en.hub'), (url, body) => {
      if (url.pathname === '/api/chapter-crypto') return { keys: { demo: Buffer.from(key, 'base64').toString(encoding) } };
      const query = JSON.parse(body).query;
      const book = { title: 'Story', slug: 'slug', chapters: [{ number: 2 }] };
      if (query.startsWith('{search')) return { data: { search: { rows: [book] } } };
      if (query.startsWith('{manga')) return { data: { manga: book } };
      return { data: { chapter: { pages } } };
    });
    await host.search('x")');
    assert.ok(JSON.parse(calls.at(-1).body).query.includes(JSON.stringify('x")')));
  });
}

test('declarative JSON page lists support explicit text codecs and reject unresolved keys', async t => {
  const plain = JSON.stringify(['/1.jpg', '/2.jpg']);
  const key = '0123456789abcdef';
  const iv = 'fedcba9876543210';
  for (const xor of [true, false]) {
    const operation = xor ? 'xorBytes(KEY.encodeToByteArray())' : 'aesDecrypt(aesCbc(KEY.encodeToByteArray(), IV.encodeToByteArray()))';
    const code = fixture('rest').replace('data.images.mapIndexed', 'data.payload.decodeBase64().' + operation +
      '.decodeToString().parseAs<List<String>>().mapIndexed').replace('imageUrl = img.file', 'imageUrl = img') +
      '\nconst val KEY = "' + key + '"\nconst val IV = "' + iv + '"';
    const { script, report } = convert(t, { text: ['', code], missing: ['', code.replace('val KEY =', 'val OTHER =')] });
    assert.equal(report.stats.manual.unsupported_crypto_flow, 1);
    const payload = xor ? await crypto.xorBytes({ data: plain, dataEncoding: 'utf8', key, outputEncoding: 'base64' }) :
      await crypto.aesEncrypt({ cipher: 'CBC', plaintext: plain, key, iv });
    await exercise(script('kei.en.text'), url => {
      if (url.pathname === '/book') return { name: 'Story', parts: [{ link: '/chapter', caption: 'Chapter' }] };
      if (url.pathname === '/chapter') return { payload };
      return { books: [{ name: 'Story', link: '/book' }] };
    });
  }
});

test('mangotheme decodes JSON responses, sorts pages and excludes locked chapters', async t => {
  const { script } = convert(t, { title: ['mangotheme', 'override val encryptionKey = "demo"'] });
  const key = await crypto.sha256('demosalt');
  const iv = '11'.repeat(16);
  const book = { id: 1, nome: 'Story', capitulos: [{ numero: 1 }, { numero: 2, paywall: true }] };
  await exercise(script('kei.en.title'), async url => {
    const data = url.pathname.endsWith('/capitulos/1') ? { paginas: [{ numero: 2, imagem: '/2.jpg' }, { numero: 1, imagem: '/1.jpg' }] } :
      url.pathname.endsWith('/obras/1') ? book : [book];
    const ciphertext = await crypto.aesEncrypt({ cipher: 'CBC', plaintext: JSON.stringify({ dados: data }),
      key, keyEncoding: 'hex', iv, ivEncoding: 'hex', outputEncoding: 'hex' });
    return iv + ':' + ciphertext;
  });
});

test('Aurora JSON page data decodes URL-safe Base64 and XOR', async t => {
  const { script } = convert(t, { aurora: ['aurora', ''] });
  const book = { title: 'Story', type: 'book', slug: '1', chapters: [{ id: '2', number: 2 }] };
  const pages = await Promise.all(['/1.jpg', '/2.jpg'].map(async data => ({
    url: await crypto.base64UrlEncode(await crypto.xorBytes({ key: 'demo', data, dataEncoding: 'utf8', outputEncoding: 'base64' })),
  })));
  await exercise(script('kei.en.aurora'), url => {
    if (url.pathname === '/book/1') return book;
    if (url.pathname === '/book/1/2') return { key: 'demo', pages };
    return { series: [book] };
  }, {}, 'Story');
});

const pageUrls = ['/1.jpg', '/2.jpg'];
const rawBook = { manga_id: 1, manga_name: 'Story' };
const rawPages = { fragment: node('<main>', base, {
  'img[data-src]': pageUrls.map(path => node('<img data-src="' + path + '">', base)),
}) };
const themeCases = {
  bakkin: {
    '/main.php': { book: { name: 'Story', dir: 'book', volumes: [{ dir: 'v1', chapters: [{ dir: 'c1', pages: pageUrls }] }] } },
  },
  guya: {
    '/api/get_all_series/': { 'Story': { slug: 'book' } },
    '/api/series/book/': { title: 'Story', chapters: { 2: { folder: 'chapter', groups: { a: ['1.jpg', '2.jpg'] } } } },
  },
  rawspa: {
    '/spa/genre/all': { manga_list: [rawBook], pagi: { button: { next: 0 } } },
    '/spa/search': { manga_list: [rawBook], pagi: { button: { next: 0 } } },
    '/spa/manga/1': { detail: rawBook, chapters: [{ chapter_number: 2 }] },
    '/spa/manga/1/2': { chapter_detail: { chapter_content: 'fragment' } },
  },
  fansubscat: {
    '/manga/popular/1': { result: [{ slug: 'book', name: 'Story' }] },
    '/manga/search/2': { result: [{ slug: 'book', name: 'Story' }] },
    '/manga/details/book': { result: { slug: 'book', name: 'Story' } },
    '/manga/chapters/book': { result: [{ id: '2', title: 'Chapter' }] },
    '/manga/pages/2': { result: pageUrls.map(url => ({ url })) },
  },
  mangadventure: {
    '/api/v2/series': { results: [{ slug: 'book', title: 'Story' }], last: true },
    '/api/v2/series/book': { slug: 'book', title: 'Story' },
    '/api/v2/series/book/chapters': { results: [{ id: 2, full_title: 'Chapter' }] },
    '/api/v2/chapters/2/pages': { results: pageUrls.map(image => ({ image })) },
  },
};
for (const [theme, data] of Object.entries(themeCases)) {
  test(theme + ' list, chapter and page mappings exercise the complete VM contract', async t => {
    const { script } = convert(t, { fixture: [theme, ''] });
    await exercise(script('kei.en.fixture'), url => {
      assert.ok(Object.hasOwn(data, url.pathname), url.pathname);
      return data[url.pathname];
    }, rawPages, 'Story');
  });
}

test('new theme registrations compile and verify offline with no hidden dynamic execution', t => {
  const themes = ['hentaihand', 'mangaverse', 'guya', 'solomanga', 'zmanga', 'mangareader', 'vercomics',
    'rawspa', 'gattsu', 'multichan', 'fansubscat', 'mangadventure', 'monochrome', 'bakkin'];
  const { out, script, report } = convert(t, Object.fromEntries(themes.map(theme => [theme, [theme, '']])));
  assert.equal(report.stats.tier1, themes.length);
  assert.equal(verifyRepo(out).verified, themes.length);
  for (const theme of themes) assert.doesNotMatch(script('kei.en.' + theme), /\beval\b|\bFunction\b/);
});

test('paged paths and optional leading parameters keep a valid first-page URL', async t => {
  const code = requestFixture(`
    val url = baseUrl.toHttpUrl().newBuilder().apply {
      if (page > 1) addPathSegment("page").addPathSegment(page.toString())
      if (page > 1) addQueryParameter("p", page.toString())
      addQueryParameter("q", query)
    }.build()
    return GET(url)
  `);
  const { script } = convert(t, { paged: ['', code] });
  const { calls, host } = await runParsed(script('kei.en.paged'));
  assert.equal(calls[1].url, base + '/page/2?q=' + encodeURIComponent('龙 & sky') + '&p=2');
  await host.search('A/B', 1);
  assert.equal(calls.at(-1).url, base + '/?q=A%2FB');
});

test('chapter ranges replay the original form on the same origin only', async t => {
  const code = hybrid.replace('return SMangaUpdate', `
    val targets = doc.select("a.range").map { REGEX.find(it.attr("href"))!!.groupValues[1] }
    targets.map { postBack(doc, it) }
    return SMangaUpdate`) + `
    private fun postBack(doc: Document, target: String) {
      val form = doc.selectFirst("form#reader")!!
      val body = FormBody.Builder().add("__EVENTTARGET", target)
    }
    val REGEX = "__doPostBack"
  `;
  const { script } = convert(t, { ranged: ['', code] });
  const docs = hybridDocs();
  docs.range = docs.detail;
  const form = action => node('<main></main>', base, {
    h1: [node('<h1>Story</h1>', base)],
    'a.range': [node(`<a href="javascript:__doPostBack('group2','')"></a>`, base)],
    'form#reader': [node('<form action="' + action + '"></form>', base, {
      'input[name]': [node('<input name="state" value="a&amp;">', base), node('<input name="btn" type="submit">', base)],
    })],
  });
  docs.detail = form('/book/1');
  const { calls, host } = await exercise(script('kei.en.ranged'), (url, body) => {
    if (url.pathname === '/search') return { data: { hit: [{ slug: '1', name: 'Story' }] } };
    return body ? 'range' : documentsFor(url);
  }, docs);
  assert.deepEqual({ ...calls[3].body }, { state: 'a&amp;', __EVENTTARGET: 'group2' });
  docs.detail = form('https://other.example/submit');
  await assert.rejects(host.getDetail('k1:' + await crypto.base64UrlEncode('/book/1')), /Foreign logical path/);
  assert.equal(calls.at(-1).url, base + '/book/1');
});

test('language suffix filtering is applied to the theme results', async t => {
  const code = `
    override fun getSearchMangaList() = super.getSearchMangaList(page, query, filters).filterByLanguage()
    fun MangasPage.filterByLanguage() = MangasPage(mangas.filter { it.matchesLanguage() }, hasNextPage)
    fun SManga.matchesLanguage() = when (lang) {
      "en" -> !title.endsWith(" Raw")
      else -> true
    }
  `;
  const { script } = convert(t, { suffix: ['mangathemesia', code] });
  const theme = scenarios.mangathemesia;
  const docs = snapshots(base, theme);
  const cards = await docs.list.select(theme.items);
  cards.unshift(node('<a href="/raw">Story Raw</a>', base));
  const { host } = await exercise(script('kei.en.suffix'), documentsFor, docs);
  assert.equal((await host.search('Story')).items.length, 1);
});

test('unresolved builder mutations and mixed dynamic scripts cannot generate plugins', t => {
  const { report } = convert(t, {
    port: ['', requestFixture('return GET(baseUrl.toHttpUrl().newBuilder().port(dynamic()).addQueryParameter("q", query).build())')],
    auth: ['', fixture('parsed') + '\nval headers = headersBuilder().add("Authorization", provider())'],
    token: ['', requestFixture('POST("$baseUrl/find", headers, FormBody.Builder().add("q", query).add("token", "constant").build())')],
    unknown: ['madara', 'addInterceptor(unknown())\nval x = Interceptor { chain -> request().header("Accept", "text/html") }'],
    dynamic: ['guya', 'val nuxtDefinition = selectFirst("script:containsData(__NUXT__)")!!.data()\nQuickJs.create().use { it.evaluate(otherScript) }'],
  });
  assert.equal(report.stats.passed, 0);
  assert.equal(report.stats.blocked.blocked_dynamic_js, 1);
  assert.equal(report.stats.manual.unresolved_search_request, 1);
  assert.equal(report.stats.manual.custom_post_body, 1);
  assert.equal(report.stats.manual.custom_interceptor_or_protocol, 1);
  assert.equal(report.stats.manual.custom_kotlin_override, 1);
});

test('monochrome retains the media version and starts pages at one', async t => {
  const { script } = convert(t, { mono: ['monochrome', ''] });
  const book = { title: 'Story', id: 'abc', version: 5 };
  await exercise(script('kei.en.mono'), url => {
    assert.equal(url.host, 'api.library.example');
    if (url.pathname === '/manga') return { results: [book], total: 1, offset: 0 };
    if (url.pathname === '/manga/abc') return book;
    assert.equal(url.pathname, '/manga/abc/chapters');
    return [{ id: 'def', version: 3, name: 'Chapter', length: 2 }];
  }, {}, 'Story', [1, 2].map(i => 'https://api.library.example/media/def/' + i + '.jpg?version=3'));
});

test('mangareader uses the chapter data ID for its AJAX image request', async t => {
  const { script } = convert(t, { reader: ['mangareader', ''] });
  const docs = snapshots(base, { items: '.manga_list-sbs .manga-poster', link: 'a[href]',
    pages: '.container-reader-chapter > div > img', attr: 'src' });
  docs.detail = node('<main>', base, {
    '.manga-name': [node('<h1>Story</h1>', base)],
    '#en-chapters > li.chapter-item': [node('<li data-id="91">', base, { a: [node('<a>Chapter</a>', base)] })],
  });
  const { calls } = await exercise(script('kei.en.reader'), url =>
    url.pathname === '/ajax/image/list/91' ? { html: 'reader' } : documentsFor(url), docs);
  assert.equal(calls.at(-1).options.headers['X-Requested-With'], 'XMLHttpRequest');
});

test('solomanga matches its configured single title and loads widget chapters', async t => {
  const { script } = convert(t, { solo: ['solomanga', 'override val mangaTitle = "Story"'] });
  const docs = snapshots(base, { chapters: '#ceo_latest_comics_widget-3 a', pages: '.entry-content img, .post-single-content img', attr: 'src' });
  const { host } = await exercise(script('kei.en.solo'), url => url.pathname === '/' ? 'detail' : documentsFor(url), docs, 'story');
  assert.equal((await host.search('unknown')).items.length, 0);
});

test('multichan parses image array literals with a trailing comma', async t => {
  const { script } = convert(t, { multihtml: ['multichan', ''] });
  const docs = snapshots(base, { items: 'div.content_row', link: 'h2 > a', title: 'title', chapters: 'table.table_cha tr:nth-child(n+3) a[href]' });
  await exercise(script('kei.en.multihtml'), url => url.pathname === '/reader/2' ?
    '"fullimg": ["/1.jpg","/2.jpg",]' : documentsFor(url), docs);
});

test('zmanga extracts lazy images and a custom search directory', async t => {
  const { script } = convert(t, { zm: ['zmanga', 'override val searchPath = "lookup"'] });
  const docs = snapshots(base, { items: 'div.flexbox2-item', link: 'div.flexbox2-content a', title: scenarios.parsed.title,
    chapters: 'ul.series-chapterlist div.flexch-infoz a', pages: 'div.reader-area img', attr: 'data-lazy-src' });
  const { calls } = await exercise(script('kei.en.zm'), documentsFor, docs);
  assert.equal(new URL(calls[1].url).pathname, '/lookup/page/2/');
});

for (const [theme, items, link, title, pages] of [
  ['vercomics', 'header:has(h1) ~ * .entry', 'a.popimg', scenarios.parsed.title, 'div.wp-content img'],
  ['gattsu', 'div.meio div.lista ul li a[href]', 'a[href]', 'h1.post-titulo',
    'div.meio div.post-box ul.post-fotos li a > img, div.meio div.post-box.listaImagens div.galeriaHtml img'],
]) {
  test(theme + ' opens the single chapter on the book URL', async t => {
    const { script } = convert(t, { single: [theme, ''] });
    const docs = snapshots(base, { items, link });
    const suffix = theme === 'gattsu' ? '-100x200' : '';
    docs.detail = node('<main>', base, {
      [title]: [node('<h1>Story</h1>', base)],
      [pages]: [1, 2].map(i => node('<img src="/' + i + suffix + '.jpg">', base)),
    });
    const { calls } = await exercise(script('kei.en.single'), documentsFor, docs);
    assert.equal(calls.at(-1).url, base + '/book/1');
  });
}

const element = (markup, children) => node(markup, base, children);
const document = children => element('<main></main>', children);
const picture = n => 'https://images.example/' + n + '.jpg';
const pictures = [picture(1), picture(2)];

test('nullable map and when branches fold path, let, buildList and the single-chapter fallback', async t => {
  const body = `
    val tags = buildList { languageTag?.let(::add) }
    return baseUrl.toHttpUrl().newBuilder().apply {
      languageTag?.let { addPathSegments("tag/$it/") }
      addQueryParameter("s", query)
      languageTag?.let { addQueryParameter("lang", it) }
      if (tags.isNotEmpty()) addQueryParameter("tag", tags.joinToString("+"))
    }.build()`;
  const code = requestFixture(body) + `
    val languageTag get() = LANGUAGE_TAGS[lang]
    val LANGUAGE_TAGS = mapOf("en" to "english")
    fun chapterListParse(document: Document) {
      return chapters.ifEmpty { listOf(SChapter.create().apply {
        name = "Chapter"
        url = document.location().toHttpUrl().encodedPath
      }) }
    }`;
  const alternate = code.replace('LANGUAGE_TAGS[lang]', 'when (lang) { "en" -> "english" else -> null }');
  const { script } = convert(t, { multi: ['', code], alternate: ['', alternate] });
  for (const id of ['kei.en.multi.9007199254740993', 'kei.zh.multi.2', 'kei.en.alternate']) {
    const docs = snapshots(base, scenarios.parsed);
    const { host, calls } = fixtureHost(script(id), () => 'detail', docs);
    await host.search('abc');
    assert.equal(calls[0].url, base + (id.includes('.zh.') ? '?s=abc' : '/tag/english/?s=abc&lang=english&tag=english'));
    docs.detail = document({ 'h1, meta[property="og:title"]': [element('<h1>Story</h1>')] });
    const key = await keyCodec(crypto).encodeKey('/book');
    assert.equal((await host.getDetail(key)).chapters[0].chapter_id, key);
  }
});

test('non-primary image Accept stays off the main request and data-total leaves page one unsuffixed', async t => {
  const code = fixture('parsed') + `
    override fun OkHttpClient.Builder.configureClient() = addInterceptor { chain ->
      val request = chain.request()
      if (request.url.host == baseUrl.toHttpUrl().host) {
        chain.proceed(request)
      } else {
        chain.proceed(request.newBuilder().header("Accept", "image/avif,image/webp,*/*").build())
      }
    }
    fun chapterListParse(document: Document) {
      val count = document.selectFirst("form[data-page-jump]")?.attr("data-total")?.toIntOrNull() ?: 1
      return (count downTo 1).map { page -> SChapter.create() }
    }`;
  const { script, report } = convert(t, { site: ['', code], unsafe: ['', code.replace('"Accept"', '"Cookie"')] });
  assert.equal(report.stats.passed, 1);
  const doc = document({
    'h1, meta[property="og:title"]': [element('<h1>Story</h1>')],
    'form[data-page-jump]': [element('<form data-total="3">')],
    'img.page': [element('<img data-file="/same.jpg">'), element('<img data-file="https://cdn.test/image.jpg">')],
  });
  const { host, calls } = fixtureHost(script('kei.en.site'), () => 'doc', { doc });
  const codec = keyCodec(crypto);
  const id = await codec.encodeKey('/photo/9');
  const { chapters } = await host.getDetail(id);
  assert.equal(chapters.length, 3);
  assert.equal(await codec.decodeKey(chapters[0].chapter_id), '/photo/9/3');
  assert.equal(chapters[2].chapter_id, id);
  const { pages } = await host.getChapterPages(id, id);
  assert.equal(calls[0].options.headers.Accept, undefined);
  assert.equal(pages[0].httpHeaders.Accept, undefined);
  assert.equal(pages[1].httpHeaders.Accept, 'image/avif,image/webp,*/*');
});

test('MadaraNoAjax accepts filter-only search, lowercase update and lock checks only', async t => {
  const code = `class Site : MadaraNoAjax() {
    override suspend fun getSearchMangaList(page: Int, query: String, filters: FilterList): MangasPage {
      val url = searchUrlBuilder(page, query).apply {
        filters.firstInstanceOrNull<TagFilter>()?.let { addQueryParameter("tag", it.value()) }
      }.build()
      val document = client.get(url, Fetch.DOCUMENT).asJsoup()
      return MangasPage(parseArchive(document), document.selectFirst(nextPageSelector()) != null)
    }
    override suspend fun getMangaUpdate(manga: SManga) = super.getMangaUpdate(
      manga.apply { url = url.lowercase() }, chapters, fetchDetails, fetchChapters)
    override fun parsePages(document: Document): List<Page> {
      document.selectFirst(".locked")?.let { error(it.text()) }
      return super.parsePages(document)
    }
  }`;
  const { report, script } = convert(t, { site: ['madara', code],
    altered: ['madara', code.replace('super.parsePages(document)', 'super.parsePages(document).drop(1)')],
    overloaded: ['madara', code + '\noverride fun `getMangaUpdate`(a: Int) = a'] });
  assert.equal(report.stats.passed, 1);
  const docs = snapshots(base, scenarios.madara);
  docs.reader = document({ '.locked': [element('<span>Locked</span>')] });
  const { host } = fixtureHost(script('kei.en.site'), documentsFor, docs);
  const id = (await host.search('Story')).items[0].mediaId;
  const chapter = (await host.getDetail(id)).chapters[0];
  await assert.rejects(host.getChapterPages(id, chapter.chapter_id), /Restricted chapter/);
});

test('Gallery language constant, read path normalization and sequential cover directory pages', async t => {
  const code = `class Site : GalleryAdults() {
    override val mangaLang = when (lang) { "en" -> LANGUAGE_ENGLISH }
    override val supportsLatest = false
    override fun basicSearchUrl(page: Int, query: String) = "$baseUrl/search".toHttpUrl().newBuilder().addQueryParameter("q", query).build()
    override fun parseChapterList(document: Document, url: String) = super.parseChapterList(document, url.replace("/read/", "/g/"))
    override fun Element.totalPages() = selectFirst("#info > div:matchesOwn(pages)")?.ownText()
    override suspend fun pageListParse(document: Document): List<Page> {
      val imagesUrl = document.selectFirst("#cover img")!!.imgAttr().substringBeforeLast('/')
      return (1..document.totalPages().toInt()).map { Page(it - 1, imageUrl = "$imagesUrl/$it.webp") }
    }
  }`;
  const { script } = convert(t, { site: ['galleryadults', code] });
  const doc = document({
    'div.thumb': [element('<a href="/read/1" title="Story"></a>')],
    'h1, .gallery_title': [element('<h1>Story</h1>')],
    '#cover img': [element('<img src="/books/cover.jpg">')],
    '#info > div': [element('<div>2 pages</div>')],
  });
  const { calls, host } = fixtureHost(script('kei.en.site'), () => 'doc', { doc });
  const id = (await host.getPopular()).items[0].mediaId;
  assert.equal((await host.search('term', 2)).items[0].mediaId, id);
  const detail = await host.getDetail(id);
  assert.equal(detail.title, 'Story');
  assert.equal(detail.chapters.length, 1);
  const chapter = detail.chapters[0].chapter_id;
  const { pages } = await host.getChapterPages(id, chapter);
  assert.equal(pages.length, 2);
  for (const [i, page] of pages.entries()) {
    assert.deepEqual({ ...page }, { index: i, lazy: true, pageToken: String(i + 1) });
    const resolved = await host.resolvePageUrl(id, chapter, page.pageToken);
    assert.equal(resolved.url, base + '/books/' + (i + 1) + '.webp');
    assert.equal(resolved.httpHeaders.Referer, base + '/');
  }
  await assert.rejects(host.resolvePageUrl(id, chapter, '3'), /Invalid page token/);
  assert.equal(calls[0].url, base + '/language/english/?page=1');
  assert.equal(calls[1].url, base + '/search?q=term&page=2');
  assert.equal(calls[2].url, base + '/g/1');
});

test('Qwik typed roots inline nested references, constants, stores and cycles without running strings', () => {
  const input = [5, [3, 20, 0, 'name', 0, 'array', 4, [3, 2, 3, 3]], 1, '0 3', 35, [1, 0], 1, 3, 0, 'throw Error()'];
  const roots = parseQwikState(input);
  assert.equal(roots[0].id, 'name');
  assert.equal(roots[0].array, roots[1]);
  assert.deepEqual(roots[1], [true, false]);
  assert.equal(roots[2], roots[0]);
  assert.equal(roots[3], null);
  assert.equal(roots[4], 'throw Error()');
  assert.equal(input[1][6], 4);
  for (const bad of [[1], [1, 3], [1, '3 2'], [4, [0]]]) assert.throws(() => parseQwikState(bad), /Invalid Qwik/);
});

test('six transform types enforce encoding, bounds, permutations and cipher parameters with redacted errors', () => {
  const key = '0123456789abcdef';
  const aes = { type: 'aesDecrypt', key, cipher: 'CBC', prependedIvLength: 16 };
  const grid = { type: 'tileGrid', cols: 2, rows: 1, mapping: [1, 0] };
  for (const valid of [aes, { ...aes, cipher: 'GCM', prependedIvLength: 12, aad: 'a' },
    { type: 'aesDecrypt', key, cipher: 'ECB' }, { type: 'xorBytes', key: 'YQ==', keyEncoding: 'base64' },
    { type: 'reverseVerticalStrips', count: 256 }, { type: 'reverseHorizontalStrips', count: 2, maxHeight: 1 },
    grid, { type: 'stripMap', strips: [[1, 0, 2]], axis: 'vertical' }]) assert.equal(validateImageTransform(valid), valid);
  for (const invalid of [null, {}, { ...aes, iv: key }, { ...aes, cipher: 'ECB', iv: key }, { ...aes, key: undefined },
    { ...aes, cipher: 'CTR', padding: 'pkcs7' }, { ...aes, keyEncoding: 'hex' }, { ...aes, aad: 'x' },
    { type: 'xorBytes', key: 'YQ', keyEncoding: 'base64' }, { type: 'xorBytes', key: 'a'.repeat(4097) },
    { type: 'reverseVerticalStrips', count: 1 }, { type: 'reverseHorizontalStrips', count: 500 },
    { ...grid, mapping: [0, 0] }, { ...grid, mapping: [2, 0] }, { ...grid, skipGif: 1 },
    { type: 'stripMap', strips: [[0, 0, 0]], axis: 'horizontal' }]) {
    assert.throws(() => validateImageTransform(invalid), { message: 'Invalid image transform' });
  }
});

const archivePlugin = `
  globalThis.manifest = { schemaVersion: 2, mediaType: 'comic', id: 'kei.zh.archive', name: 'Archive',
    version: '1', lang: 'zh', nsfw: false, baseUrl: 'https://library.example', capabilities: ['search', 'detail', 'pages'] };
  globalThis.search = async () => ({ items: [] });
  globalThis.getDetail = async () => ({});
  globalThis.getChapterPages = async () => {
    const url = 'https://library.example/book.cbz';
`;
const entry = { name: '卷一/01.JpG', offset: 0, compressedSize: 1, uncompressedSize: 1, method: 0, crc32: 0, lfhAllowance: 30 };

test('binary HTTP and archive probe resumes page validation after all awaits', () => {
  const source = archivePlugin + `
    const results = [
      await cadence.http.getBytes(url),
      await cadence.http.postBytes(url, '/w==', { bodyEncoding: 'base64' }),
      await cadence.http.request({ url, method: 'POST', body: 'test', bodyEncoding: 'utf8', responseType: 'base64' }),
    ];
    const text = await cadence.http.request({ url, responseType: 'text' });
    const entries = await cadence.archive.listZipEntries({ url });
    const ok = text.body === '' && Array.isArray(entries) && entries.length === 0 && results.every(r => r.status === 200 && r.url === url &&
      r.body === '' && r.bodyEncoding === 'base64' && r.byteLength === 0 && Object.keys(r.headers).length === 0);
    return { pages: [{ url, archiveEntry: ok ? ${JSON.stringify(entry)} : null }] };
  };`;
  assert.equal(verifyPlugin(source).id, 'kei.zh.archive');
  assert.throws(() => verifyPlugin(source.replace('01.JpG', '01.txt')), { message: 'Invalid archive entry' });
  assert.throws(() => verifyPlugin(source.replace('book.cbz', 'book.cbz?adult_mode=all')), /Invalid default adult/);
});

test('archiveEntry requires exactly seven fields, a relative image path and bounded integers', () => {
  const verify = value => verifyPlugin(archivePlugin + `return { pages: [{ url }, { url, archiveEntry: ${value} }] }; };`);
  const max = 16 * 1024 * 1024;
  for (const ext of ['jpg', 'jpeg', 'PNG', 'webp', 'gif', 'avif', 'bmp']) {
    assert.equal(verify(JSON.stringify({ name: 'a.' + ext, offset: Number.MAX_SAFE_INTEGER, compressedSize: max,
      uncompressedSize: max, method: 8, crc32: 0xffffffff, lfhAllowance: 65536 })).id, 'kei.zh.archive');
  }
  const invalid = { message: 'Invalid archive entry' };
  for (const [key, values] of Object.entries({
    name: [0, '', '../a.jpg', 'dir/../a.jpg', './a.jpg', 'a/./b.jpg', '/a.jpg', 'C:/a.jpg', 'c:a.jpg',
      'a\\b.jpg', 'a\x00.jpg', 'a\x1f.jpg', 'a\x7f.jpg', 'a.exe', 'a.txt'],
    offset: [-1, 0.5, 2 ** 53], compressedSize: [0, 1.5, max + 1], uncompressedSize: [0, '1', max + 1],
    method: [99, '8'], crc32: [-1, 1.5, 2 ** 32], lfhAllowance: [29, 30.5, 65537],
  })) {
    for (const value of [undefined, ...values]) {
      assert.throws(() => verify(JSON.stringify({ ...entry, [key]: value })), invalid, key + '=' + value);
    }
  }
  const valid = JSON.stringify(entry);
  for (const value of ['null', 'undefined', '[]', '1', 'Object.assign(new Date(), ' + valid + ')',
    '({ ...' + valid + ', extra: true })', '({ ...' + valid + ', extra: undefined })']) {
    assert.throws(() => verify(value), invalid);
  }
});

test('fixture host routes binary responses and ZIP entries without changing text requests', async () => {
  const url = base + '/book.cbz';
  const { host: { cadence }, calls } = fixtureHost('', route => {
    if (route.pathname === '/book.cbz') return [entry];
    if (route.pathname === '/raw') return Buffer.from([0, 255]);
    if (route.pathname === '/encoded') return { status: 206, body: '/w==', bodyEncoding: 'base64', headers: { test: 'ok' } };
    return '书';
  });
  assert.deepEqual(await cadence.http.getBytes(base + '/raw'), {
    status: 200, url: base + '/raw', body: 'AP8=', bodyEncoding: 'base64', byteLength: 2, headers: {},
  });
  assert.deepEqual(await cadence.http.postBytes(base + '/encoded', 'AA==', { bodyEncoding: 'base64' }), {
    status: 206, url: base + '/encoded', body: '/w==', bodyEncoding: 'base64', byteLength: 1, headers: { test: 'ok' },
  });
  assert.equal(calls[1].body, 'AA==');
  assert.equal(calls[1].options.bodyEncoding, 'base64');
  assert.equal(calls[1].options.responseType, 'base64');
  await assert.rejects(cadence.http.postBytes(base, 'AA', { bodyEncoding: 'base64' }), /Invalid base64/);
  assert.equal((await cadence.http.request({ url: base, responseType: 'base64' })).body, '5Lmm');
  assert.deepEqual(await cadence.http.request({ url: base, responseType: 'text' }), { status: 200, url: base, body: '书' });
  assert.deepEqual(await cadence.archive.listZipEntries({ url }), [entry]);
  const { host } = fixtureHost('', undefined, {}, opts => opts.url === url ? [entry] : []);
  assert.deepEqual(await host.cadence.archive.listZipEntries({ url }), [entry]);
});

test('runtime validates local page and cover transforms, strips foreign credentials and rejects raw control characters', async t => {
  const { script } = convert(t, { site: ['', fixture('parsed')] });
  const { sha256, ...manifest } = verifyPlugin(script('kei.en.site'));
  const adapter = () => {
    const cover = { title: 'Story', url: '/item', cover: '/poster', coverTransform: { type: 'reverseVerticalStrips', count: 2 } };
    return {
      list: async () => ({ rows: [cover, { ...cover, url: '/other', cover: '' }] }),
      detail: async () => ({ ...cover, chapters: [{ title: 'One', url: '/one' }] }),
      pages: async path => [{ url: path === '/bad' ? '/a\x00b' : 'https://img.test/a',
        httpHeaders: { Cookie: 'private', Referer: 'https://example.org/' },
        imageTransform: { type: 'reverseHorizontalStrips', count: 2 } }],
    };
  };
  const source = render(manifest, { config: {}, adapter, imageTransform: true, ownsHeaders: true });
  verifyPlugin(source);
  const { host } = fixtureHost(source);
  const { items } = await host.search('Story');
  assert.equal(items[0].coverTransform.count, 2);
  assert.ok(!('coverTransform' in items[1]));
  const id = items[0].mediaId;
  const detail = await host.getDetail(id);
  assert.equal(detail.coverTransform.count, 2);
  const { pages } = await host.getChapterPages(id, detail.chapters[0].chapter_id);
  assert.equal(pages[0].imageTransform.count, 2);
  assert.equal(pages[0].httpHeaders.Cookie, undefined);
  assert.equal(pages[0].httpHeaders.Referer, 'https://example.org/');
  await assert.rejects(host.getChapterPages(id, await keyCodec(crypto).encodeKey('/bad')), /Invalid media URL/);
  assert.throws(() => verifyPlugin(source.replaceAll('count: 2', 'count: 1')), /Invalid image transform/);
  for (const key of ['imageTransform', 'coverTransform']) {
    assert.throws(() => verifyPlugin(source + '\nglobalThis.search = async () => ({ items: [{ ' + key + ': { type: "invalid" } }] });'), /Invalid image transform/);
  }
  assert.throws(() => verifyPlugin(source + '\nglobalThis.search = async () => cadence.http.get("/?adult_mode=all");'), /Invalid default adult/);
});

const api = 'https://api.example';
const story = { title: 'Story', id: '1' };
const next = { pageCount: 1 };
const thumb = element('<img src="/thumb.jpg">');
const titleNode = element('<h1>Story</h1>');
const oneLink = element('<a href="/one">One</a>');
const providerCode = 'reader/access reader/chapters readerSourceId drmData readableChapterCount stats/titles';

async function protocol(t, code, respond, documents, options = {}) {
  const site = ['', 'class Site : KeiSource() {\n' + code + '\n}'];
  const { report, script } = convert(t, { multi: site });
  assert.equal(report.stats.passed, 2, JSON.stringify(report.rows));
  const plugin = script('kei.zh.multi.2');
  const result = await exercise(plugin, respond, documents, options.keyword || 'Story', pictures);
  assert.equal(result.host.manifest.lang, 'zh');
  return result;
}

test('GraphQL browsing resolves Qwik nested title and live language editions before paging chapters', async t => {
  const state = [4, [0, { ...story, comic_ids: ['a', 'b', 'c'] }, 0, { id: 'a', chaps_normal: 1, translatedLanguage: 'zh' },
    0, { id: 'b', chaps_normal: 4, translatedLanguage: 'ja' }, 0, { id: 'c', chaps_normal: 2, translatedLanguage: 'zh', isPublic: false }]];
  const docs = { title: document({ 'script[type="qwik/state"]': [element('<script>' + JSON.stringify(state) + '</script>')] }) };
  await protocol(t, 'get_title_browse_items get_comic_chapterList_fullList get_chapterNode qwik/state', (url, body) => {
    if (url.pathname === '/title/1') return 'title';
    assert.equal(url.pathname, '/query/');
    const { query, variables } = JSON.parse(body);
    if (query.includes('get_title_browse_items')) {
      assert.deepEqual(variables.select.incTLangs, ['zh']);
      return { data: { get_title_browse_items: [{ id: '1', data: story }], get_title_browse_pager: { next: 0 } } };
    }
    if (query.includes('get_comic_chapterList_fullList')) {
      assert.equal(variables.select.comic_id, 'a');
      return { data: { get_comic_chapterList_fullList: { items: [{ data: { id: '2', dname: 'One' } }], paging: { next: 0 } } } };
    }
    assert.equal(variables.id, '2');
    return { data: { get_chapterNode: { data: { imageUrls: pictures } } } };
  }, docs);
});

test('advanced title search uses strict opt-in and filters language variants after JSON POST', async t => {
  const code = '/api/v1/title/search-advanced /chapter-listing-by-title-id /api/v1/chapter-detail chapterLanguage\n' +
    'val langs = when (lang) { "zh" -> listOf("zh", "zh-cn") }';
  const { host, calls } = await protocol(t, code, (url, body) => {
    if (url.pathname.endsWith('search-advanced')) {
      assert.equal(url.searchParams.get('chapterLanguage'), 'zh,zh-cn');
      return { data: [{ name: 'Story', slug: 'book' }], pagination: { total_pages: 3 } };
    }
    if (url.pathname.endsWith('/book')) return { data: { id: '1', name: 'Story' } };
    if (body) {
      assert.deepEqual(JSON.parse(body), { title_id: '1' });
      return { data: [{ id: '2', lang: 'zh-cn', number: 1 }, { id: '3', lang: 'en', number: 1 }] };
    }
    assert.equal(url.searchParams.get('chapter_id'), '2');
    return { data: { chapter: { pages: pictures } } };
  });
  assert.equal(new URL(calls[0].url).searchParams.get('adult_mode'), 'no_18');
  host.cadence.storage.get = async () => 'true';
  await host.getLatest();
  assert.match(calls.at(-1).url, /adult_mode=no_18/);
  host.cadence.storage.get = async key => key === 'showR18Default';
  await host.search('Story');
  assert.match(calls.at(-1).url, /adult_mode=all/);
});

test('RSC titles keep adult flags off, filter chapters and encrypt a fresh request with the host', async t => {
  const code = '/api/analytics/popular /api/sp PagesPayloadDto chapterId extractNextJs aesCbc(PAYLOAD_SECRET.sha256(), iv)\n' +
    'val PAYLOAD_SECRET = "fixture"';
  const book = { ...story, url: 'story' };
  const { host, calls } = await protocol(t, code, async (url, body) => {
    if (url.pathname === '/comic/story') return '1:{"manga":"$2","chapters":"$L3:list"}\n2:' +
      JSON.stringify(book) + '\n3:' + JSON.stringify({ list: [{ id: 'c', number: 1, lang: 'zh' }] });
    if (url.pathname === '/api/sp') {
      const [iv, ciphertext] = JSON.parse(body).payload.split(':');
      const text = await crypto.aesDecrypt({ cipher: 'CBC', key: await crypto.sha256('fixture'), keyEncoding: 'hex',
        iv, ivEncoding: 'hex', ciphertext, inputEncoding: 'hex' });
      assert.deepEqual(JSON.parse(text), { chapterId: 'c' });
      return { chapter: { data: pictures } };
    }
    return { data: [book, { ...book, nsfw: true, url: 'adult' }] };
  });
  assert.match(calls[0].url, /nsfw=false&suggestive=false/);
  assert.match(calls[1].url, /nsfw=false&suggestive=false/);
  host.cadence.storage.get = async key => key === 'showR18Default';
  assert.equal((await host.getLatest()).items.length, 2);
  assert.match(calls.at(-1).url, /nsfw=true&suggestive=true/);
});

test('localized toon API skips locked episodes and respects server pagination', async t => {
  const code = 'apiUrl("toons") apiUrl("episodes") urlSlug viewsCount:desc\nval API_URL = "' + api + '"';
  await protocol(t, code, url => {
    assert.equal(url.searchParams.get('locale'), 'zh');
    if (url.pathname === '/episodes/open') return { data: { pages: pictures.map(url => ({ url })) } };
    const episodes = [{ documentId: 'open', title: 'One', pages: [{}] }, { title: 'Locked', pages: [] }];
    return { data: url.pathname === '/toons' ? [{ ...story, urlSlug: 'book' }] : episodes, meta: { pagination: next } };
  });
});

test('album lists, nested search and full resolution pages share one logical id', async t => {
  const code = '/tag/$langName /search/complex filter[language][0] SHAlbumPages\nval apiUrl = "' + api +
    '"\nval langName = when (lang) { "zh" -> "chinese" }';
  const book = { ...story, series: { slug: 'series' }, slug: 'slug', preview: { sizes: { thumb: '/cover' } } };
  await protocol(t, code, url => {
    if (url.pathname === '/tag/chinese') return { data: { albums: [book] }, pagination: {} };
    if (url.pathname === '/search/complex') {
      assert.equal(url.searchParams.get('filter[language][0]'), 'Chinese');
      return { data: [{ object: book }], pagination: {} };
    }
    if (url.pathname === '/manga/slug') return { data: book };
    assert.equal(url.pathname, '/manga/slug/pages');
    return { data: { pages: pictures.map(full => ({ sizes: { full } })) } };
  });
});

test('gallery book search encodes language in path and sends Origin for CDN images', async t => {
  const code = 'addPathSegment("search") popular-today /book/$id num_pages\nval API_URL = "' + api + '"\nval tags = mapOf("zh" to "chinese")';
  const book = { id: 1, title: { english: 'Story' }, images: { pages: pictures.map(t => ({ t })) } };
  const { pages } = await protocol(t, code, url => {
    if (url.pathname === '/book/1') return book;
    assert.match(decodeURIComponent(url.pathname), /language:"chinese"/);
    return { result: [book], num_pages: 2 };
  });
  assert.equal(pages[0].httpHeaders.Origin, base);
});

test('gallery script data and language cookie stay local to the gallery origin', async t => {
  const code = 'comic_data Image_List IMAGE_SERVER lang_filter comic/list\nval siteLanguage = when (lang) { "zh" -> "Chinese" }';
  const reader = ['var IMAGE_SERVER = {"1":["https://images.example"]};', 'var image_server_id = 1;',
    'var IMAGE_FOLDER = "/";', 'Image_List = [{"sort":"1","extension":"jpg"},{"sort":"2","extension":"jpg"}];'].join('\n');
  const docs = {
    list: document({ '.gallery-group': [document({ 'h5.title a': [element('<a href="/book" title="Story"></a>')] })] }),
    book: document({ script: [element('<script>var comic_data = {"title":"Story"};</script>')],
      'a[href*="route=comic/reader"]': [element('<a href="/read"></a>')] }),
    read: document({ script: [element('<script>' + reader + '</script>')] }),
  };
  const { calls, pages } = await protocol(t, code, url => url.pathname === '/index.php' ? 'list' : url.pathname.slice(1), docs);
  assert.equal(calls[0].options.headers.Cookie, 'lang_filter=Chinese');
  assert.equal(pages[0].httpHeaders.Cookie, undefined);
});

test('localized photos use offset JSON lists, language cookie, HTML metadata and page links', async t => {
  const code = '/popular/api/galleries/list/ /search/srch.php pp_lang g_url t_url\nval mangaSelector = "a.photo"';
  const doc = document({ '.gallery-title h1': [titleNode], 'a.photo': pictures.map(url => element('<a href="' + url + '"></a>')) });
  const { calls, pages } = await protocol(t, code, url => url.pathname === '/book' ? 'book' :
    [{ desc: 'Story', g_url: '/book', t_url: '/poster' }], { book: doc });
  assert.match(calls[1].url, /offset=20/);
  assert.equal(calls[0].options.headers.Cookie, 'pp_lang=');
  assert.equal(pages[0].httpHeaders.Cookie, undefined);
});

test('cartoon catalog and search sign locale API queries and emit free episodes only', async t => {
  const code = '/api/content/detail /api/content/episodes /api/cartoons/pictures is_fee SIGN_KEY).md5()\n' +
    'val API_URL = "' + api + '"\nval H5_URL = "' + base + '"\nval SIGN_KEY = "fixture"';
  const link = element('<a href="/cn/detail/1"></a>', { 'div.content-title': [titleNode] });
  const doc = document({ 'div.genre-content div.items a': [link],
    'div.comics-result div.recommend-item': [document({ a: [link], 'div.recommend-comics-title': [titleNode] })] });
  await protocol(t, code, async url => {
    if (url.origin === base) return 'list';
    const query = url.search.slice(url.search.indexOf('&') + 1);
    assert.equal(url.searchParams.get('sign'), await crypto.md5(url.pathname + query + 'fixture'));
    assert.equal(url.searchParams.get('_language'), 'cn');
    if (url.pathname.endsWith('detail')) return { data: story };
    if (url.pathname.endsWith('episodes')) return { data: [{ is_fee: true }, { title: 'One', id: 2, is_fee: false }] };
    assert.equal(url.searchParams.get('id'), '2');
    return { data: pictures.map(url => ({ url })) };
  }, { list: doc });
});

test('mobile episodes query canvas language and collect HTML page URLs', async t => {
  const code = 'readingLanguageCode viewerLink episodeList div#_imageList > img webtoon_list';
  const doc = document({
    '.webtoon_list li a': [element('<a title="Story" href="/zh/canvas/list?title_no=1"></a>')],
    'h1.subj, h3.subj': [titleNode],
    'div#_imageList > img': pictures.map(url => element('<img data-url="' + url + '">')),
  });
  const { calls } = await protocol(t, code, url => {
    if (!url.pathname.endsWith('/episodes')) return 'doc';
    assert.equal(url.searchParams.get('readingLanguageCode'), 'zh');
    return { result: { episodeList: [{ episodeTitle: 'One', viewerLink: '/read' }] } };
  }, { doc });
  assert.equal(calls[0].options.headers.Cookie, 'locale=zh');
});

test('static catalog filters locally and sorts pages by numeric image suffix', async t => {
  const code = 'catalogPages pg-episodesList pg-works__wrap img_comic_\nval AWARD_PATH = "/award/"\n' +
    'val DREAMERS_PATH = "/books/"\nval COMIC_PATH = "/comics/"';
  const doc = document({ title: [titleNode], 'ul.pg-episodesList a': [oneLink],
    'img[src*="/img_comic_"]': [2, 1].map(i => element('<img src="/img_comic_' + i + '.jpg">')) });
  const { script } = convert(t, { multi: ['', code] });
  const { calls, host } = await exercise(script('kei.zh.multi.2'), () => 'doc', { doc }, 'sto',
    [base + '/img_comic_1.jpg', base + '/img_comic_2.jpg']);
  assert.equal(calls[0].url, base + '/books/cn/');
  assert.equal((await host.search('missing')).items.length, 0);
});

test('ranked episodes select free links and require explicit preference before display cookie exchange', async t => {
  const code = 'get_search_data_v2 index/set_display/ js-episode-link load_image_ normal_ep';
  const episode = element('<a onclick="location.href=x" data-c="YQ==" data-e="MQ==" data-v="Mg=="></a>');
  const doc = document({
    'li > div.visual a[href]': [element('<a href="/toon/1"></a>', { 'h4.title': [titleNode], img: [thumb] })],
    '#glo_contents section.relative h2': [titleNode],
    'li.normal_ep': [document({ 'a.js-episode-link': [episode], 'div.cell-title strong': [titleNode] }),
      document({ 'a.js-episode-link': [oneLink] })],
    'div[id^=load_image_] img[data-src]': pictures.map(url => element('<img data-src="' + url + '">')),
    'a[onclick*="setFamilyMode(\'N\'"]': [oneLink],
  });
  const { script } = convert(t, { first: ['', code], second: ['', code], adult: ['', code] });
  const { host, calls } = await exercise(script('kei.en.adult'), url => {
    if (url.pathname.includes('set_display')) return { status: 302, headers: { 'set-cookie': 'display=A; Path=/' }, body: 'doc' };
    if (!url.pathname.includes('get_search_data')) return 'doc';
    return { searchResult: { hits: { total: { value: 1 }, hits: [{ _source: { ...story, toon_idx: 1, image: {} } }] } } };
  }, { doc }, 'Story', pictures);
  assert.ok(calls.every(call => !call.options.headers.Cookie && !call.url.includes('display=A')));
  host.cadence.storage.get = async () => true;
  await host.getPopular();
  assert.equal(calls.at(-2).options.followRedirects, false);
  assert.equal(calls.at(-1).options.headers.Cookie, 'display=A');
});

test('archive reads first-screen metadata before nine pages and confirms warnings only after opt-in', async t => {
  const code = '/search.php div.webcomic-result archive-comic is--image-segment View Webcomic';
  const list = document({ 'div.webcomic-result': [document({
    'div.webcomic-result-avatar a': [element('<a href="/comic?url=story"></a>')],
    'div.webcomic-result-title': [element('<div title="Story"></div>')],
  })] });
  const docs = { list, book: document({ 'h1, meta[property="og:title"], title': [titleNode] }),
    reader: document({ 'div.is--comic-page div.is--image-segment div img, #comicimage': pictures.map(url => element('<img src="' + url + '">')) }),
    warning: document({ title: [element('<title>Content Warning</title>')], 'input[name=proceed][value="View Webcomic"]': [oneLink],
      'input[name=token]': [element('<input value="fixture">')] }) };
  for (let i = 1; i <= 9; ++i) docs[i] = document({
    'a[href]': [element('<a href="/reader"></a>', { '.archive-comic-title': [titleNode] })],
    'span.vfpagecurrent + a.vfpage': i < 9 ? [element('<a href="/archive/' + (i + 1) + '"></a>')] : [],
  });
  let warning = false;
  const { host, calls } = await protocol(t, code, (url, body) => {
    if (url.pathname === '/search.php') return warning && !body ? 'warning' : 'list';
    if (url.pathname === '/comic') return 'book';
    if (url.pathname.endsWith('archive')) return '1';
    return url.pathname.split('/').pop();
  }, docs);
  warning = true;
  await assert.rejects(host.getPopular(), /Content warning/);
  host.cadence.storage.get = async () => true;
  await host.getPopular();
  assert.equal(calls.at(-1).body.proceed, 'View Webcomic');
  assert.equal(calls.at(-1).options.headers.Origin, base);
});

test('only an explicit image profile may claim bitmap sources, retaining hard blockers and opaque page errors', async t => {
  const code = 'import android.graphics.Bitmap\n' + providerCode;
  const { report, script } = convert(t, { multi: ['', code], unknown: ['', 'import android.graphics.Bitmap'],
    challenge: ['', code, 'class GatekeeperInterceptor'], dynamic: ['', code + '\neval(script)'] });
  assert.equal(report.stats.imageTransform, 2);
  assert.equal(report.stats.blocked.native_bitmap_descramble, 3);
  assert.equal(report.rows.find(row => row.dir.endsWith('/challenge')).hardBlock, 'blocked_antibot_pow');
  assert.equal(report.rows.find(row => row.dir.endsWith('/dynamic')).hardBlock, 'blocked_dynamic_js');
  let metadata = [[[0, 1, 1], [1, 0, 1]], null];
  const { host, pages } = await exercise(script('kei.zh.multi.2'), url => {
    if (url.pathname === '/api/manga') return { items: [story], total: 1 };
    if (url.pathname === '/api/manga/1') return story;
    if (url.pathname.endsWith('/sources')) return [{ sourceId: 'public', readableChapterCount: 1 }];
    if (url.pathname.endsWith('/chapters')) return { items: [{ id: 'a', title: 'One' }], total: 1 };
    if (url.pathname.endsWith('/access/a')) return { token: 'fixture' };
    assert.equal(url.searchParams.get('d'), 'fixture');
    return { pages: pictures, drmData: metadata };
  }, {}, 'Story', pictures);
  assert.equal(pages[0].imageTransform.type, 'stripMap');
  assert.equal(pages[1].imageTransform, undefined);
  metadata = ['protected'];
  await assert.rejects(host.getChapterPages(await keyCodec(crypto).encodeKey('/manga/1'),
    await keyCodec(crypto).encodeKey('/reader/public/a')), /Unsupported protected/);
});

test('gallery search keeps its language and retries an alternate cover only for a 404', async t => {
  const code = `class Site : GalleryAdults() {
    override val mangaLang = when (lang) { "en" -> LANGUAGE_ENGLISH }
    override fun OkHttpClient.Builder.configureClient() = apply {
      addInterceptor { chain ->
        val request = chain.request()
        val frag = request.url.fragment.orEmpty()
        var response = chain.proceed(request)
        if (!frag.startsWith("fallback") || response.isRealSuccess()) { return@addInterceptor response }
        frag.substringAfter("fallback").parseAs<List<String>>().forEach {
          response.close()
          response = chain.proceed(request.newBuilder().url(it).build())
          if (response.isRealSuccess()) return@addInterceptor response
        }
        response
      }
    }
    override fun getSortOrderURIs() = listOf("Relevance" to "relevance", "Newest" to "newest", "Best" to "top")
    override fun basicSearchUrl(page: Int, query: String, filters: FilterList): String {
      return "$baseUrl/search".toHttpUrl().newBuilder().apply {
        addQueryParameter("q", query.ifEmpty { "*" })
        addQueryParameter("lang", mangaLang)
      }.build().toString()
    }
    override suspend fun getSearchMangaList(page: Int, query: String, filters: FilterList): MangasPage {
      val isSpecialPath = query.toIntOrNull() != null ||
        filters.firstInstanceOrNull<RandomEntryFilter>()?.state == true ||
        (supportSpeechless && filters.firstInstanceOrNull<SpeechlessFilter>()?.state == true)
      if (isSpecialPath) return super.getSearchMangaList(page, query, filters)
      return parseSearchManga(client.get(basicSearchUrl(page, query, filters).addPageUri(page), Fetch.DOCUMENT))
    }
  }`;
  const { script, report } = convert(t, { site: ['galleryadults', code],
    unsafe: ['galleryadults', code.replace('.url(it)', '.header("Cookie", "unsafe")')] });
  assert.equal(report.stats.passed, 1);
  const cover = { ...thumb, attr: key => key === 'data-fallbacks' ? JSON.stringify([picture(1)]) : thumb.attr(key) };
  const doc = document({ 'div.thumb': [element('<a href="/g/1" title="Story"></a>', { img: [cover] })] });
  let status = 404;
  const { host, calls } = fixtureHost(script('kei.en.site'), (url, body, options) => {
    if (!options.method) return 'doc';
    assert.equal(options.method, 'HEAD');
    return { status: url.origin === base ? status : 200, body: '' };
  }, { doc });
  const { items } = await host.search('Story', 2);
  assert.equal(calls[0].url, base + '/search?q=Story&lang=english&page=2');
  assert.equal(items[0].cover, picture(1));
  status = 403;
  assert.equal((await host.getLatest()).items[0].cover, base + '/thumb.jpg');
  assert.equal(calls.filter(call => call.url === picture(1)).length, 1);
});

test('Gradle language loops preserve paired IDs, conditional IDs and sibling sources', () => {
  const { sources } = parseGradle(`keiyoushi {
    val languages = listOf("en", "zh")
    languages.forEach { language ->
      source { lang = language
        when(language) { "en" -> id = 123L }
      }
    }
    val oldIds = listOf("zh-Hant" to 456L)
    oldIds.forEach { (langCode, oldId) -> source { lang = langCode
      id = oldId } }
    mapOf("zh-Hans" to 789L).forEach { (lang, sourceId) -> source { lang = lang
      id = sourceId } }
    listOf("zh-Hans","zh-Hant").forEach {
      source { lang = it
        if (it == "zh-Hans") { id = 987L } }
      source { lang = it }
    }
    source { lang = "zh" }
    source { lang = "zh" }
  }`);
  assert.deepEqual(sources.map(s => [s.lang, s.id]), [
    ['en', '123'], ['zh', undefined], ['zh-Hant', '456'], ['zh-Hans', '789'],
    ['zh-Hans', '987'], ['zh-Hant', undefined], ['zh-Hans', undefined], ['zh-Hant', undefined],
    ['zh', undefined], ['zh', undefined],
  ]);
});

test('mixed cards preserve valid rows, mirror, filters, preferences and structured errors', async t => {
  const { script, out } = convert(t, { site: ['madara', 'class Site'] });
  assert.throws(() => verifyRepo(out, true), /Non-Chinese/);
  const { sha256, ...manifest } = verifyPlugin(script('kei.en.site'));
  const mirror = 'https://mirror.example.org';
  manifest.mirrors = [mirror];
  const code = render(manifest, {
    config: { optInCookie: 'isAdult=1' },
    adapter: function ({ base, request }) {
      return {
        async list(mode, page, keyword, filters) {
          await request('/search');
          return { rows: [
            { title: 'token=bad', url: '/bad' }, { title: 'Bad', url: 'javascript:void(0)' },
            { title: 'Foreign', url: 'https://foreign.test/1' }, { title: 'Bad', url: '/%' },
            { title: filters.tag, url: base + '/ok' },
          ] };
        },
      };
    },
  });
  let status = 200;
  const { host, calls } = fixtureHost(code, () => ({ status, body: 'cf-turnstile' }));
  host.cadence.source = { baseUrl: mirror };
  host.cadence.prefs = { get: async key => key === 'showR18Default' };
  host.cadence.error = code => Error(code);
  const result = await host.search('x', 1, { tag: 'Valid' });
  assert.deepEqual(Array.from(result.items, row => row.title), ['Valid']);
  assert.equal(calls[0].url, mirror + '/search');
  assert.equal(calls[0].options.headers.Cookie, 'isAdult=1');
  status = 401;
  await assert.rejects(host.search('x'), /loginRequired/);
  status = 403;
  await assert.rejects(host.search('x'), /challengeRequired/);
});

test('v2.1 optional fields require valid limits, preferences, date and lazy export', t => {
  const { script } = convert(t, { site: ['madara', 'class Site'] });
  const source = script('kei.en.site');
  const pref = { key: 'mode', label: 'Mode', type: 'select', options: [{ value: 'a', label: 'A' }] };
  const valid = { preferences: [pref], rateLimit: { permits: 2, periodMs: 1000 },
    verified: { at: '2026-12-28', stage: 'first_image' } };
  const check = fields => verifyPlugin(source + '\nObject.assign(globalThis.manifest,' + JSON.stringify(fields) + ');');
  assert.deepEqual(check(valid).verified, valid.verified);
  for (const invalid of [
    { preferences: [pref, pref] }, { preferences: [{ ...pref, defaultValue: 'b' }] },
    { preferences: [{ ...pref, options: [...pref.options, ...pref.options] }] },
    { rateLimit: { permits: 0, periodMs: 1000 } },
    { rateLimit: { ...valid.rateLimit, hosts: { site: { permits: 1, periodMs: 99 } } } },
    { verified: { at: '2026-02-30', stage: 'pages' } },
    { capabilities: ['search', 'detail', 'pages', 'lazyPages'] },
  ]) assert.throws(() => check(invalid));
});

test('DM5 requests only the selected page and carries the chapter referer', async t => {
  const { script } = convert(t, { site: ['dm5', 'class Site'] });
  const doc = document({ script: [{ data: () => 'var DM5_MID=3;var DM5_CID=5;var DM5_IMAGE_COUNT=4;' +
    'var DM5_VIEWSIGN_DT="date";var DM5_VIEWSIGN="sample";' }] });
  const { calls, host } = fixtureHost(script('kei.en.site'), url => {
    if (url.pathname === '/chapter/') return 'doc';
    assert.equal(url.pathname, '/chapter/chapterfun.ashx');
    assert.equal(url.searchParams.get('page'), '3');
    const body = 'var pix="https://images.example/";var pvalue=["third.jpg"];pix+pvalue[i]+"?ok"';
    return "function(p,a,c,k,e,d){}('" + body + "',2,2,'one|two'.split('|'),0,{})";
  }, { doc });
  const key = await keyCodec(crypto).encodeKey('/chapter/');
  const { pages } = await host.getChapterPages(key, key);
  assert.equal(pages.length, 4);
  assert.equal(calls.length, 1);
  const resolved = await host.resolvePageUrl(key, key, pages[2].pageToken);
  assert.equal(resolved.url, 'https://images.example/third.jpg?ok');
  assert.equal(resolved.httpHeaders.Referer, base + '/chapter/');
  assert.equal(calls.length, 2);
});
