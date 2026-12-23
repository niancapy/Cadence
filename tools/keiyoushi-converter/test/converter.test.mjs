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
import { verifyPlugin } from '../lib/verifier.mjs';
import { exercise, scenarios, documentsFor, snapshots, crypto, dexResponse } from './fixtures/host.mjs';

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
  for (const [slug, [theme, code]] of Object.entries(sources)) {
    const dir = join(root, 'src/en', slug);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, 'build.gradle.kts'), 'keiyoushi { name = "test"\n' + (theme ? 'theme = "' + theme + '"' : '') + '\n}');
    writeFileSync(join(dir, 'Site.kt'), code);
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
    await assert.rejects(decodeKey('k1:' + crypto.base64UrlEncode(path)));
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
    ['"schemaVersion": 2', '"schemaVersion": 1'], ['"comic"', '"audio"'], ['"1.6.1"', '"unstable"'],
    ['kei.en.site', 'kei.en.png'], ['"nsfw": false', '"nsfw": 0'], ['"keiyoushi"', '"bad"'],
    ['globalThis.getDetail', 'globalThis.absent'], [base, 'file:///tmp'],
  ]) assert.throws(() => verifyPlugin(source.replace(from, to)));
  assert.throws(() => verifyPlugin(source + 'fetch("https://example.com")'), /Forbidden/);
  assert.throws(() => verifyPlugin(source + '}'), SyntaxError);
});
