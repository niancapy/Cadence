import { createProbeHtml } from '../cadence-plugin-check.mjs';
import { createPlayerAaaaRuntime } from '../engines/drpy2/player-aaaa.mjs';
import { verifyVideoPlugin } from '../lib/verifier.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { createContext, Script } from 'node:vm';

import {
  BLOCKED_REASONS,
  compileDrpy2Site,
  extractDirectStreamFromPlayPage,
  MUBAN_CATALOG,
  MUBAN_NAMES,
  parseDrpy2Rule,
  validateDirectStreamUrl,
} from '../engines/drpy2/index.mjs';
import {
  compileClassParse,
  compileDetailRule,
  compileElementQuery,
  compileListRule,
  compileUrlTemplate,
  compileValueExtractor,
  normalizeCssSelector,
} from '../engines/drpy2/selector-compiler.mjs';
import {
  BLOCKED_RULES,
  buildPlayerAaaaHtml,
  CUSTOM_DIRECT_PLAY_FALSE_RULE_JS,
  DIRECT_PAGES,
  DUANSHI2_PAGES,
  DUANSHI2_RULE_JS,
  MXONE5_PAGES,
  MXONE5_RULE_JS,
  MXPRO_PAGES,
  MXPRO_RULE_JS,
  PURE_NSFW_RULE_JS,
  SHOUTU2_OBJECT_ASSIGN_RULE_JS,
  SHOUTU2_PAGES,
  VFED_PAGES,
  VFED_RULE_JS,
} from './fixtures/drpy2-fixtures.mjs';

const PROTOCOL_DEFS = JSON.parse(
  readFileSync(new URL('../../../shared/protocol/protocol.v1.json', import.meta.url), 'utf8'),
).$defs;
const INVALID_COMIC_KEY_RE = new RegExp(PROTOCOL_DEFS.ComicKey.not.pattern, 'u');
const COMIC_KEY_PATTERN = new RegExp(PROTOCOL_DEFS.ComicKey.pattern, 'u');
const INVALID_PLAIN_TEXT_RES = ['SafeText', 'DisplayText', 'PlainText'].map(
  k => new RegExp(PROTOCOL_DEFS[k].not.pattern, 'u'),
);

const FORBIDDEN_API_RE = /\b(?:eval|Function|require|import|process|sendMessage|fetch|XMLHttpRequest|WebSocket|setTimeout|setInterval|console|Deno|Bun)\b/;

function createMockCadenceHost(pagesMap, { maxDocs = 8 } = {}) {
  const requests = [];
  return {
    requests,
    cadence: {
      http: {
        get: async (url, options = {}) => {
          requests.push({ method: 'GET', url, options });
          if (Object.hasOwn(pagesMap, url)) {
            return { status: 200, url, body: pagesMap[url], headers: { 'content-type': 'text/html' } };
          }
          return { status: 404, url, body: 'Not Found', headers: {} };
        },
        post: async (url, body, options = {}) => {
          requests.push({ method: 'POST', url, body, options });
          if (Object.hasOwn(pagesMap, url)) {
            return { status: 200, url, body: pagesMap[url], headers: { 'content-type': 'text/html' } };
          }
          return { status: 404, url, body: 'Not Found', headers: {} };
        },
      },
      html: createProbeHtml(maxDocs),
      crypto: {
        base64UrlEncode: async text => Buffer.from(String(text), 'utf8').toString('base64url'),
        base64UrlDecode: async text => Buffer.from(String(text), 'base64url').toString('utf8'),
        // Strict Base64 padding check matching Dart's dart:convert base64Decode!
        base64Decode: async text => {
          const s = String(text);
          if (s.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(s)) {
            throw new Error('crypto.base64Decode failed (FormatException)');
          }
          return Buffer.from(s, 'base64').toString('utf8');
        },
      },
      storage: {
        get: async () => '',
        set: async () => 'ok',
        remove: async () => 'ok',
      },
    },
  };
}

function loadAndVerifyGeneratedPlugin(code, pagesMap = {}, hostOpts = {}) {
  // 1. Forbidden API static scan (mirroring verifier.mjs)
  const stripped = code.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\//g, '');
  assert.equal(FORBIDDEN_API_RE.test(stripped), false, 'Generated code must not contain forbidden APIs');
  assert.equal(
    /\[\s*['"](?:eval|Function|require|process|sendMessage|fetch|XMLHttpRequest|WebSocket|setTimeout|setInterval|console)['"]\s*\]/.test(code),
    false,
    'Generated code must not index forbidden APIs',
  );

  // 2. Load inside sandboxed vm.Context with codeGeneration disabled (zero eval/Function)
  const host = createMockCadenceHost(pagesMap, hostOpts);
  const ctx = createContext(
    { cadence: host.cadence, console: undefined },
    { codeGeneration: { strings: false, wasm: false } },
  );
  new Script(code).runInContext(ctx, { timeout: 500 });

  // 3. Validate Spec v2.2 video manifest contract (serialize across VM realm boundary like QuickJS)
  const manifest = JSON.parse(new Script('JSON.stringify(globalThis.manifest)').runInContext(ctx, { timeout: 250 }));
  assert.equal(manifest.schemaVersion, 2);
  assert.equal(manifest.mediaType, 'video');
  assert.equal(manifest.origin, undefined, 'Video plugins must omit optional origin field');
  assert.match(manifest.id, /^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/);
  assert.equal(INVALID_COMIC_KEY_RE.test(manifest.id), false);
  assert.equal(INVALID_PLAIN_TEXT_RES.some(re => re.test(manifest.name)), false);
  assert.equal(INVALID_PLAIN_TEXT_RES.some(re => re.test(manifest.description || '')), false);
  assert.ok((manifest.description || '').length <= 240);
  assert.match(manifest.version, /^\d+(?:\.\d+)*$/);
  assert.match(manifest.lang, /^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$/);
  assert.equal(typeof manifest.nsfw, 'boolean');
  assert.equal(manifest.nsfw, manifest.contentWarning === 'nsfw');
  assert.deepEqual(manifest.capabilities, ['popular', 'latest', 'search', 'detail', 'streams']);

  // 4. Verify all 5 exports are genuine AsyncFunctions
  for (const fnName of ['getPopular', 'getLatest', 'search', 'getDetail', 'getStream']) {
    assert.equal(
      Object.prototype.toString.call(ctx[fnName]),
      '[object AsyncFunction]',
      `globalThis.${fnName} must be an AsyncFunction`,
    );
  }

  return { ctx, host };
}

function assertValidV1LogicalKey(key) {
  assert.equal(typeof key, 'string');
  assert.match(key, /^v1:[A-Za-z0-9_-]+$/);
  assert.match(key, COMIC_KEY_PATTERN);
  assert.equal(INVALID_COMIC_KEY_RE.test(key), false);
  assert.doesNotMatch(key, /https?:\/\/|\.m3u8|\.mp4|\.html/i);
}

// ===========================================================================
// 1. Muban Catalog & Static Rule Parser Tests (Zero eval)
// ===========================================================================
test('muban catalog covers all 10 standard drpy2 templates and compiles without raw jQuery pseudos', () => {
  const expected = ['mxpro', 'mxone5', '首图', '首图2', '短视', '短视2', '海螺2', '海螺3', 'vfed', '默认'];
  assert.deepEqual(MUBAN_NAMES, expected);

  for (const name of expected) {
    const rawRule = `var rule = { title: '测试_${name}', 模板: '${name}', host: 'https://${encodeURIComponent(name).replace(/%/g, '')}.example.test' };`;
    const compiled = compileDrpy2Site({ key: `t_${name}`, name: `站点 ${name}` }, rawRule);
    assert.equal(compiled.status, 'passed', `Template ${name} should compile`);
    assert.equal(compiled.tier, 'drpy2-muban');
    assert.equal(compiled.template, name);
    assert.equal(compiled.manifest.mediaType, 'video');
    assert.equal(compiled.manifest.origin, undefined);

    // Ensure every compiled CSS selector inside the template is valid for package:html
    const tpl = MUBAN_CATALOG[name];
    const detailPlan = compileDetailRule(tpl.二级);
    for (const alt of detailPlan.lists) {
      for (const step of alt) {
        assert.doesNotMatch(step.css, /:(?:eq|gt|lt)\(|:(?:first|last)(?![\w-])/i, `Template ${name} leaked raw pseudo in ${step.css}`);
      }
    }

    // Verify generated JS loads cleanly in sandboxed VM with zero forbidden APIs
    loadAndVerifyGeneratedPlugin(compiled.code);
  }
});

test('parseDrpy2Rule statically blocks malicious IIFEs, js: hooks, lazy/sniffers, CatVod ESM, and malformed rules without eval', () => {
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.maliciousIifeHost).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.maliciousIifeLazy).reason, BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.customLevel1JsHook).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.customDetailJsHook).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.customPreJsHook).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.customHostJsHook).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.leadingExecutableJs).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.protoPollution).reason, BLOCKED_REASONS.CUSTOM_JS_HOOK);

  assert.equal(parseDrpy2Rule(BLOCKED_RULES.customLazyJs).reason, BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.snifferEnabled).reason, BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.externalVipParser).reason, BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF);

  assert.equal(parseDrpy2Rule(BLOCKED_RULES.catvodEsm).reason, BLOCKED_REASONS.CATVOD_ESM);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.nonDrpyJson).reason, BLOCKED_REASONS.NON_DRPY);
  assert.equal(parseDrpy2Rule('').reason, BLOCKED_REASONS.NON_DRPY);

  assert.equal(parseDrpy2Rule(BLOCKED_RULES.missingHost).reason, BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS);
  assert.equal(parseDrpy2Rule(BLOCKED_RULES.missingSelectors).reason, BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS);
});

test('parseDrpy2Rule expands Object.assign(muban[...], {...}), UA constants, and static string concatenation', () => {
  const res = parseDrpy2Rule(SHOUTU2_OBJECT_ASSIGN_RULE_JS);
  assert.equal(res.status, 'ok');
  assert.equal(res.tier, 'drpy2-muban');
  assert.equal(res.template, '首图2');
  assert.equal(res.rule.host, 'https://shoutu2.example.test');
  assert.match(res.rule.headers['User-Agent'], /Mozilla\/5\.0/);

  const concatRule = `
    var rule = {
      模板: 'mxpro',
      host: 'https://' + 'concat.example.test',
      headers: { 'User-Agent': PC_UA },
    };
  `;
  const concatRes = parseDrpy2Rule(concatRule);
  assert.equal(concatRes.status, 'ok');
  assert.equal(concatRes.rule.host, 'https://concat.example.test');
  assert.match(concatRes.rule.headers['User-Agent'], /Windows NT/);
});

// ===========================================================================
// 2. Selector Compiler Unit Tests
// ===========================================================================
test('selector-compiler normalizes Jsoup unquoted attrs while preserving nth-child and compiles :eq/:gt/:lt/--exclude', () => {
  assert.equal(normalizeCssSelector('a[href*=/voddetail/]'), 'a[href*="/voddetail/"]');
  assert.equal(normalizeCssSelector('li:nth-child(2n + 1)'), 'li:nth-child(2n + 1)');

  const q = compileElementQuery('.fed-play-item:eq(#id)&&ul:eq(1)&&li a');
  assert.equal(q.length, 1);
  assert.deepEqual(q[0], [
    { css: '.fed-play-item', filters: [{ op: 'eq', value: '#id' }], excludes: [] },
    { css: 'ul', filters: [{ op: 'eq', value: 1 }], excludes: [] },
    { css: 'li a', filters: [], excludes: [] },
  ]);

  const sliced = compileElementQuery('.navbar-items li:gt(1):lt(8)');
  assert.deepEqual(sliced[0], [
    { css: '.navbar-items li', filters: [{ op: 'gt', value: 1 }, { op: 'lt', value: 8 }], excludes: [] },
  ]);

  const ext = compileValueExtractor('.slide-info:eq(2)--strong&&Text');
  assert.deepEqual(ext.alternatives[0].excludes, ['strong']);
  assert.deepEqual(ext.alternatives[0].attrs, ['Text']);

  const imgFallbacks = compileValueExtractor('img&&data-original||data-src||src', { isUrl: true, isImage: true });
  assert.deepEqual(imgFallbacks.alternatives[0].attrs, ['data-original', 'data-src', 'src']);

  const cls = compileClassParse('.nav li:gt(0);a&&Text;a&&href;/(\\d+).html');
  assert.equal(cls.idRegex, '/(\\d+).html');

  const tpl = compileUrlTemplate('/cat/fyclass-fypage.html[/cat/fyclass.html]');
  assert.equal(tpl.url, '/cat/fyclass-fypage.html');
  assert.equal(tpl.firstPageUrl, '/cat/fyclass.html');

  const postTpl = compileUrlTemplate('/search.php;post;wd=**&page=fypage');
  assert.equal(postTpl.method, 'POST');
  assert.equal(postTpl.postBody, 'wd=**&page=fypage');

  const doubleList = compileListRule('.outer;.item;a&&title;img&&src;.note&&Text;a&&href', { double: true, isRecommend: true });
  assert.ok(doubleList.outer && doubleList.outer.length === 1);
});

// ===========================================================================
// 3. player_aaaa Pure-Data Extractor & SSRF Guard Tests
// ===========================================================================
test('player_aaaa extracts direct streams for encrypt 0, 1, and 2 (including unpadded base64)', async () => {
  const s0 = await extractDirectStreamFromPlayPage(
    buildPlayerAaaaHtml({ url: 'https://cdn.example.test/v/ep1.m3u8?k=1', encrypt: 0 }),
  );
  assert.deepEqual(s0, { url: 'https://cdn.example.test/v/ep1.m3u8?k=1', format: 'hls' });

  const s1 = await extractDirectStreamFromPlayPage(
    buildPlayerAaaaHtml({ url: 'https://cdn.example.test/v/ep2.mp4', encrypt: 1 }),
  );
  assert.deepEqual(s1, { url: 'https://cdn.example.test/v/ep2.mp4', format: 'mp4' });

  // Manually strip trailing '=' padding to verify unpadded Base64 normalization
  const unpaddedB64 = Buffer.from(encodeURIComponent('https://cdn.example.test/v/ep3.m3u8'), 'utf8')
    .toString('base64')
    .replace(/=+$/, '');
  const html2 = `<script>window.player_aaaa = {"encrypt":2,"url":"${unpaddedB64}"}</script>`;
  const s2 = await extractDirectStreamFromPlayPage(html2);
  assert.deepEqual(s2, { url: 'https://cdn.example.test/v/ep3.m3u8', format: 'hls' });
});

test('player_aaaa rejects injected JS, VIP parser pages, unsupported encrypt, and SSRF/private URLs', async () => {
  const injectedJs = `<script>var player_aaaa = { encrypt: 0, url: (() => "https://cdn.example.test/a.m3u8")() };</script>`;
  await assert.rejects(() => extractDirectStreamFromPlayPage(injectedJs));

  const vipPage = buildPlayerAaaaHtml({ url: 'https://vip.example.test/watch/123.html', encrypt: 0 });
  await assert.rejects(() => extractDirectStreamFromPlayPage(vipPage), /direct m3u8\/mp4/i);

  const enc3 = `<script>var player_aaaa = {"encrypt":3,"url":"https://cdn.example.test/a.m3u8"}</script>`;
  await assert.rejects(() => extractDirectStreamFromPlayPage(enc3), /Unsupported/);

  const badUrls = [
    'javascript:alert(1)//.m3u8',
    'file:///etc/passwd.m3u8',
    'http://127.0.0.1/live.m3u8',
    'http://169.254.169.254/latest.m3u8',
    'http://10.0.0.2/internal.mp4',
    'http://172.16.5.1/internal.m3u8',
    'http://192.168.1.10/lan.mp4',
    'http://[::1]/loopback.m3u8',
    'http://[fe80::1]/link.m3u8',
    'http://localhost/local.m3u8',
    'http://2130706433/intip.m3u8',
    'http://0x7f000001/hexip.m3u8',
    'http://user:pass@cdn.example.test/a.m3u8',
    'http://cdn%2eexample.test/a.m3u8',
    'https://cdn.example.test/a.m3u8#frag',
    'https://cdn.example.test/page.html',
  ];
  for (const bad of badUrls) {
    assert.throws(() => validateDirectStreamUrl(bad), `Should reject dangerous/non-direct URL: ${bad}`);
  }
});

// ===========================================================================
// 4. End-to-End Generated Plugin Execution in Sandboxed VM (Mock Cadence Host)
// ===========================================================================
test('mxpro compiled plugin runs full lifecycle, filters mixed adult items, strips cross-origin Cookie, and validates v1: keys', async () => {
  const compiled = compileDrpy2Site({ key: 'mxpro_demo', name: '极光影视 https://ignore.example.test' }, MXPRO_RULE_JS);
  assert.equal(compiled.status, 'passed');
  assert.equal(compiled.tier, 'drpy2-muban');
  assert.equal(compiled.manifest.nsfw, false);
  assert.equal(compiled.manifest.contentWarning, 'mixed');
  assert.equal(compiled.manifest.name, '极光影视');

  const { ctx, host } = loadAndVerifyGeneratedPlugin(compiled.code, MXPRO_PAGES);

  // getPopular(1): uses double:true recommend, filters out adult item '午夜伦理剧场'
  const pop = await ctx.getPopular(1);
  assert.equal(pop.items.length, 1);
  assert.equal(pop.items[0].title, '星际漫游');
  assert.equal(pop.items[0].remark, 'HD中字');
  assertValidV1LogicalKey(pop.items[0].mediaId);
  // Cover is cross-origin (cdn.example.test): Cookie MUST be stripped!
  assert.equal(pop.items[0].coverHeaders.Cookie, undefined);
  assert.equal(pop.items[0].coverHeaders.Referer, 'https://mxpro.example.test/');

  // getLatest(1): skips blocked category 19 (伦理片) and uses category 1 (电影); filters out '港台三级合集'
  const latest1 = await ctx.getLatest(1);
  assert.equal(latest1.items.length, 1);
  assert.equal(latest1.items[0].title, '深空回响');
  assert.equal(latest1.hasNextPage, true);
  assert.ok(host.requests.some(r => r.url === 'https://mxpro.example.test/vodshow/1--------1---.html'));
  assert.ok(!host.requests.some(r => r.url.includes('/vodshow/19')));

  // getLatest(2): pagination with fypage=2
  const latest2 = await ctx.getLatest(2);
  assert.equal(latest2.items.length, 1);
  assert.equal(latest2.items[0].title, '第二页影片');
  assert.equal(latest2.hasNextPage, false);

  // search: filters out adult item '星际福利番'
  const found = await ctx.search('星际', 1);
  assert.equal(found.items.length, 1);
  assert.equal(found.items[0].title, '星际漫游');
  assertValidV1LogicalKey(found.items[0].mediaId);

  // getDetail: multi-line tabs with :eq(#id)
  const detail = await ctx.getDetail(pop.items[0].mediaId);
  assert.equal(detail.title, '星际漫游');
  assert.match(detail.desc, /导演：林远/);
  assert.match(detail.desc, /跨越光年的深空探索旅程/);
  assert.equal(detail.lines.length, 2);
  assert.equal(detail.lines[0].name, '极速线路');
  assert.equal(detail.lines[0].episodes.length, 2);
  assert.equal(detail.lines[1].name, '备用线路');
  assert.equal(detail.lines[1].episodes.length, 1);
  assertValidV1LogicalKey(detail.lines[0].episodes[0].epId);

  // getStream: decodes player_aaaa encrypt=2 via cadence.crypto.base64Decode and strips Cookie on cross-origin stream
  const stream = await ctx.getStream(pop.items[0].mediaId, detail.lines[0].episodes[0].epId);
  assert.equal(stream.url, 'https://stream.example.test/hls/101/ep1/index.m3u8?v=1');
  assert.equal(stream.format, 'hls');
  assert.equal(stream.httpHeaders.Cookie, undefined);
  assert.equal(stream.httpHeaders.Referer, 'https://mxpro.example.test/');

  // getStream on non-direct VIP parser page must reject cleanly!
  await assert.rejects(() => ctx.getStream(pop.items[0].mediaId, detail.lines[1].episodes[0].epId));

  // Direct bypass attempt to adult detail (/voddetail/999.html) MUST be blocked!
  const adultMediaId = 'v1:' + Buffer.from('/voddetail/999.html', 'utf8').toString('base64url');
  await assert.rejects(() => ctx.getDetail(adultMediaId), /Content unavailable/);

  // Path traversal logical key MUST be rejected!
  const traversalId = 'v1:' + Buffer.from('/../etc/passwd', 'utf8').toString('base64url');
  await assert.rejects(() => ctx.getDetail(traversalId));
});

test('首图2, mxone5, 短视2 (--exclude), and vfed templates compile and execute accurately', async () => {
  // 首图2 (Object.assign + negative :eq(-2) + comma union search + encrypt=1)
  const st2 = compileDrpy2Site({ key: 'st2_demo', name: '星辰影院' }, SHOUTU2_OBJECT_ASSIGN_RULE_JS);
  assert.equal(st2.status, 'passed');
  const { ctx: st2Ctx } = loadAndVerifyGeneratedPlugin(st2.code, SHOUTU2_PAGES);
  const st2Latest = await st2Ctx.getLatest(1);
  assert.equal(st2Latest.items[0].title, '首图科幻片');
  const st2Search = await st2Ctx.search('科幻', 1);
  assert.equal(st2Search.items[0].title, '首图科幻片');
  const st2Detail = await st2Ctx.getDetail(st2Latest.items[0].mediaId);
  assert.equal(st2Detail.title, '首图科幻片');
  assert.match(st2Detail.desc, /分类：科幻/);
  const st2Stream = await st2Ctx.getStream(st2Latest.items[0].mediaId, st2Detail.lines[0].episodes[0].epId);
  assert.equal(st2Stream.url, 'https://media.example.test/v/301/main.m3u8');
  assert.equal(st2Stream.format, 'hls');

  // mxone5 (encrypt=0 .mp4)
  const mx5 = compileDrpy2Site({ key: 'mx5_demo', name: '蓝鲸点播' }, MXONE5_RULE_JS);
  assert.equal(mx5.status, 'passed');
  const { ctx: mx5Ctx } = loadAndVerifyGeneratedPlugin(mx5.code, MXONE5_PAGES);
  const mx5Pop = await mx5Ctx.getPopular(1);
  assert.equal(mx5Pop.items[0].title, '蓝鲸物语');
  const mx5Detail = await mx5Ctx.getDetail(mx5Pop.items[0].mediaId);
  const mx5Stream = await mx5Ctx.getStream(mx5Pop.items[0].mediaId, mx5Detail.lines[0].episodes[0].epId);
  assert.equal(mx5Stream.url, 'https://media.example.test/mp4/whale501.mp4');
  assert.equal(mx5Stream.format, 'mp4');

  // 短视2 (--strong child text exclusion)
  const ds2 = compileDrpy2Site({ key: 'ds2_demo', name: '云端短视' }, DUANSHI2_RULE_JS);
  assert.equal(ds2.status, 'passed');
  const { ctx: ds2Ctx } = loadAndVerifyGeneratedPlugin(ds2.code, DUANSHI2_PAGES);
  const ds2Id = 'v1:' + Buffer.from('/voddetail/601.html', 'utf8').toString('base64url');
  const ds2Detail = await ds2Ctx.getDetail(ds2Id);
  assert.equal(ds2Detail.title, '云端奇遇');
  assert.match(ds2Detail.desc, /奇幻 冒险/);
  assert.doesNotMatch(ds2Detail.desc, /类型：/);
  assert.equal(ds2Detail.lines[0].name, '极速源');

  // vfed (multi-stage && + :eq(#id) + ul:eq(1))
  const vfed = compileDrpy2Site({ key: 'vfed_demo', name: '极速影库' }, VFED_RULE_JS);
  assert.equal(vfed.status, 'passed');
  const { ctx: vfedCtx } = loadAndVerifyGeneratedPlugin(vfed.code, VFED_PAGES);
  const vfedId = 'v1:' + Buffer.from('/detail/701.html', 'utf8').toString('base64url');
  const vfedDetail = await vfedCtx.getDetail(vfedId);
  assert.equal(vfedDetail.title, '极速战纪');
  assert.equal(vfedDetail.lines.length, 2);
  assert.equal(vfedDetail.lines[0].name, '线路A');
  assert.equal(vfedDetail.lines[0].episodes.length, 1);
  assert.equal(vfedDetail.lines[1].name, '线路B');
  assert.equal(vfedDetail.lines[1].episodes.length, 2);
});

test('custom declarative rule with play_parse: false supports direct stream hrefs and <video><source> play pages', async () => {
  const compiled = compileDrpy2Site({ key: 'direct_demo', name: '直链测试站' }, CUSTOM_DIRECT_PLAY_FALSE_RULE_JS);
  assert.equal(compiled.status, 'passed');
  assert.equal(compiled.tier, 'drpy2-selector');
  assert.equal(compiled.manifest.nsfw, false);
  assert.equal(compiled.manifest.contentWarning, 'safe');

  const { ctx, host } = loadAndVerifyGeneratedPlugin(compiled.code, DIRECT_PAGES);

  // Page 1 uses bracket firstPageUrl `/cat/doc.html`
  const list = await ctx.getLatest(1);
  assert.equal(list.items.length, 1);
  assert.equal(list.items[0].title, '自然纪实');
  assert.ok(host.requests.some(r => r.url === 'https://direct.example.test/cat/doc.html'));

  const detail = await ctx.getDetail(list.items[0].mediaId);
  assert.equal(detail.lines.length, 2);
  const directEpId = detail.lines[0].episodes[0].epId;
  const htmlEpId = detail.lines[1].episodes[0].epId;
  assertValidV1LogicalKey(directEpId);
  assertValidV1LogicalKey(htmlEpId);

  // A direct episode still rechecks membership but does not fetch the play page.
  const reqCountBefore = host.requests.length;
  const s1 = await ctx.getStream(list.items[0].mediaId, directEpId);
  assert.equal(host.requests.length, reqCountBefore + 1);
  assert.equal(host.requests.at(-1).url, host.requests[reqCountBefore - 1].url);
  assert.equal(s1.url, 'https://cdn.example.test/direct/801.m3u8');
  assert.equal(s1.format, 'hls');

  // Line 1 episode href is a play page with <video><source src="...mp4">
  const s2 = await ctx.getStream(list.items[0].mediaId, htmlEpId);
  assert.equal(s2.url, 'https://cdn.example.test/direct/801-2.mp4');
  assert.equal(s2.format, 'mp4');
});

test('pure adult drpy2 site is classified as nsfw: true with contentWarning: nsfw', () => {
  const compiled = compileDrpy2Site({ key: 'adult_demo', name: '成人伦理影院' }, PURE_NSFW_RULE_JS);
  assert.equal(compiled.status, 'passed');
  assert.equal(compiled.manifest.nsfw, true);
  assert.equal(compiled.manifest.contentWarning, 'nsfw');
  loadAndVerifyGeneratedPlugin(compiled.code);
});

test('generated plugin respects QuickJS 8-document FIFO eviction window across 12+ sequential calls', async () => {
  const compiled = compileDrpy2Site({ key: 'mxpro_window', name: '窗口测试站' }, MXPRO_RULE_JS);
  assert.equal(compiled.status, 'passed');
  const { ctx } = loadAndVerifyGeneratedPlugin(compiled.code, MXPRO_PAGES, { maxDocs: 8 });

  // Run 14 HTML-parsing calls (> 8 doc limit) sequentially; none should hit Expired document
  for (let i = 0; i < 6; i++) {
    const pop = await ctx.getPopular(1);
    assert.equal(pop.items.length, 1);
    const det = await ctx.getDetail(pop.items[0].mediaId);
    assert.equal(det.title, '星际漫游');
    const latest = await ctx.getLatest(1);
    assert.equal(latest.items.length, 1);
  }
});

test('compileDrpy2Site generates unique deterministic IDs when usedIds set has collisions', () => {
  const usedIds = new Set();
  const a = compileDrpy2Site({ key: 'same', name: '同源A' }, MXPRO_RULE_JS, { usedIds });
  const b = compileDrpy2Site({ key: 'same', name: '同源B' }, SHOUTU2_OBJECT_ASSIGN_RULE_JS, { usedIds });
  assert.equal(a.status, 'passed');
  assert.equal(b.status, 'passed');
  assert.notEqual(a.manifest.id, b.manifest.id);
  assert.equal(usedIds.size, 2);
});

test('dynamic class_parse skips adult category, POST search works, forged SSRF epId and unlisted safe-site adult detail are blocked', async () => {
  // 1. Dynamic class_parse (no class_name/class_url) skips discovered adult category 99 and picks category 5
  const mx5 = compileDrpy2Site({ key: 'mx5_cls', name: '蓝鲸点播' }, MXONE5_RULE_JS);
  assert.equal(mx5.status, 'passed');
  assert.equal(mx5.manifest.contentWarning, 'safe');
  const { ctx: mx5Ctx, host: mx5Host } = loadAndVerifyGeneratedPlugin(mx5.code, MXONE5_PAGES);
  const mx5Latest = await mx5Ctx.getLatest(1);
  assert.equal(mx5Latest.items.length, 1);
  assert.equal(mx5Latest.items[0].title, '深海来信');
  assert.ok(mx5Host.requests.some(r => r.url === 'https://mxone5.example.test/show/5--------1---.html'));
  assert.ok(!mx5Host.requests.some(r => r.url.includes('/show/99')));

  // 2. Forged direct-stream epId targeting private loopback IP MUST be blocked in getStream
  const validMediaId = mx5Latest.items[0].mediaId;
  const forgedSsrfEpId = 'v1:' + Buffer.from('u:http://127.0.0.1/secret.m3u8', 'utf8').toString('base64url');
  await assert.rejects(() => mx5Ctx.getStream(validMediaId, forgedSsrfEpId), /Blocked stream host/);

  // 3. POST searchUrl + unlisted adult category returned in getDetail on a 'safe' site is still blocked
  const postRule = `
    var rule = {
      title: '海报检索站',
      模板: 'mxpro',
      host: 'https://post.example.test',
      searchUrl: '/search.php;post;wd=**&page=fypage',
    };
  `;
  const postCompiled = compileDrpy2Site({ key: 'post_demo', name: '海报检索站' }, postRule, {
    makePluginId: () => 'vod.zh.custom_post_demo',
    classifySiteNsfw: () => ({ nsfw: false, contentWarning: 'safe', blockedCategoryIds: [], blockedCategoryPattern: '(?:伦理|福利|三级)' }),
  });
  assert.equal(postCompiled.status, 'passed');
  assert.equal(postCompiled.manifest.id, 'vod.zh.custom_post_demo');
  assert.equal(postCompiled.manifest.contentWarning, 'safe');

  const postPages = {
    'https://post.example.test/search.php': `
      <html><body>
        <div class="module-item">
          <div class="module-card-item-title">安全影片</div>
          <img class="lazyload" data-original="https://cdn.example.test/s.jpg" />
          <div class="module-item-note">HD</div>
          <a href="/voddetail/1.html">播放</a>
        </div>
      </body></html>
    `,
    'https://post.example.test/voddetail/404.html': `
      <html><body>
        <h1>突发未登记成人片</h1>
        <div class="module-info-tag">三级片</div>
        <div class="module-tab-item">线路1</div>
        <div class="module-play-list"><a href="/vodplay/404-1.html">第1集</a></div>
      </body></html>
    `,
  };
  const { ctx: postCtx, host: postHost } = loadAndVerifyGeneratedPlugin(postCompiled.code, postPages);
  const res = await postCtx.search('安全', 2);
  assert.equal(res.items.length, 1);
  assert.equal(postHost.requests[0].method, 'POST');
  assert.equal(postHost.requests[0].options.followRedirects, false);
  assert.equal(postHost.requests[0].body, 'wd=%E5%AE%89%E5%85%A8&page=2');

  const unlistedAdultId = 'v1:' + Buffer.from('/voddetail/404.html', 'utf8').toString('base64url');
  await assert.rejects(() => postCtx.getDetail(unlistedAdultId), /Content unavailable/);

  // 4. Legacy %uXXXX unescape in player_aaaa encrypt=1
  const unicodeHtml = `<script>var player_aaaa={"encrypt":1,"url":"https%3A//cdn.example.test/%u4e2d%u6587/ep1.m3u8"}</script>`;
  const decoded = await extractDirectStreamFromPlayPage(unicodeHtml);
  assert.equal(decoded.url, 'https://cdn.example.test/中文/ep1.m3u8');
  assert.equal(decoded.format, 'hls');
});

const mxBase = 'https://mxpro.example.test';
const keyFor = path => 'v1:' + Buffer.from(path).toString('base64url');

test('drpy2 rejects unsafe hosts, request templates and first-page overrides before installation', () => {
  const invalid = [
    MXPRO_RULE_JS.replace(mxBase, 'http://127.0.0.1:8080'),
    ...["homeUrl: 'http://169.254.169.254/'", "url: '//127.1/internal'",
      "url: '/list[http://10.0.0.1/first]'", "searchUrl: 'https://other.example.test/?q=**'",
      "url: 'http://%31%32%37.0.0.1/list'"].map(field => MXPRO_RULE_JS.replace('lazy:', field + ', lazy:')),
  ];
  assert.deepEqual(invalid.map(raw => compileDrpy2Site({}, raw).status), invalid.map(() => 'blocked'));
});

test('verifyVideoPlugin rejects tampered embedded request targets', () => {
  const { code } = compileDrpy2Site({}, MXPRO_RULE_JS);
  verifyVideoPlugin(code);
  for (const field of ['"homeUrl": "/"', '"/vodshow/fyclass--------fypage---.html"',
    '"/vodsearch/**----------fypage---.html"']) {
    assert.ok(code.includes(field));
    assert.throws(() => verifyVideoPlugin(code.replace(field, field.replace('"/', '"http://127.1/'))),
      /Invalid request URL/);
  }
});

test('drpy2 blocks private covers and disables redirects on page requests', async () => {
  const pages = { ...MXPRO_PAGES };
  for (const path of ['/', '/voddetail/101.html']) {
    pages[mxBase + path] = pages[mxBase + path].replace('https://cdn.example.test', 'http://169.254.169.254');
  }
  const { ctx, host } = loadAndVerifyGeneratedPlugin(compileDrpy2Site({}, MXPRO_RULE_JS).code, pages);
  const { items } = await ctx.getPopular();
  const detail = await ctx.getDetail(items[0].mediaId);
  assert.deepEqual([items[0].cover, detail.cover], ['', '']);
  assert.ok(host.requests.every(r => r.options.followRedirects === false));
});

test('player_aaaa Node and serialized runtime enforce the same public authority rules', async () => {
  const hosts = ['127.1', '127.0.1', '0177.0.0.1', '012.0.0.1', '0x7f.0.0.1', '127.0.0.1.', 'localhost.',
    '198.18.0.1', '198.19.255.254', '192.0.2.1', '[0::1]', '[::0:1]', '[0000:0000:0000:0000:0000:0000:0000:0001]',
    '[0:0:0:0:0:ffff:127.0.0.1]', '[0::ffff:169.254.169.254]', '[2002:7f00:1::1]', '[64:ff9b::127.0.0.1]',
    'foo.lan', 'foo.home', 'foo.localdomain', '1.0.0.127.in-addr.arpa', '%31%32%37.0.0.1', 'cdn.example.test:0'];
  const runtime = createPlayerAaaaRuntime();
  for (const check of [validateDirectStreamUrl, runtime.validateDirectStream]) {
    for (const host of hosts) assert.throws(() => check('http://' + host + '/a.m3u8'), /stream/i, host);
  }
  const pages = { ...MXPRO_PAGES };
  const { ctx } = loadAndVerifyGeneratedPlugin(compileDrpy2Site({}, MXPRO_RULE_JS).code, pages);
  for (const host of hosts) {
    pages[mxBase + '/vodplay/101-1-1.html'] = buildPlayerAaaaHtml({ encrypt: 2, url: 'http://' + host + '/a.mp4' });
    await assert.rejects(ctx.getStream(keyFor('/voddetail/101.html'), keyFor('p:/vodplay/101-1-1.html')), /stream/i);
  }
});

test('cold drpy2 stream checks detail and membership before resolving either form of episode', async () => {
  const { ctx, host } = loadAndVerifyGeneratedPlugin(compileDrpy2Site({}, MXPRO_RULE_JS).code, MXPRO_PAGES);
  const ep = keyFor('p:/vodplay/101-1-1.html');
  await assert.rejects(ctx.getStream(keyFor('/voddetail/999.html'), ep), /Content unavailable/);
  await assert.rejects(ctx.getStream(keyFor('/voddetail/101.html'), keyFor('u:https://cdn.example.test/a.mp4')),
    /Episode unavailable/);
  assert.ok(host.requests.every(r => r.url.includes('/voddetail/')));
});

test('drpy2 filters tabs and episodes and refuses their logical keys', async () => {
  const path = '/voddetail/101.html';
  const pages = { ...MXPRO_PAGES, [mxBase + path]: MXPRO_PAGES[mxBase + path]
    .replace('备用线路', '伦理福利专线').replace('第01集', '擦边短剧') };
  const { ctx } = loadAndVerifyGeneratedPlugin(compileDrpy2Site({}, MXPRO_RULE_JS).code, pages);
  const { lines } = await ctx.getDetail(keyFor(path));
  assert.equal(lines.length, 1);
  assert.deepEqual(Array.from(lines[0].episodes, ep => ep.title), ['第02集']);
  await assert.rejects(ctx.getStream(keyFor(path), keyFor('p:/vodplay/101-1-1.html')), /Episode unavailable/);
});

test('standalone drpy2 compiler strips sensitive headers before serialization', () => {
  const rule = MXPRO_RULE_JS.replace("'Cookie':", "'Authorization':'hidden', 'Proxy-Authorization':'hidden', 'cOoKiE':");
  const result = compileDrpy2Site({}, rule);
  assert.equal(result.status, 'passed');
  assert.equal(/secret_session_value|hidden/.test(result.code), false);
  assert.ok(result.code.includes('"User-Agent"'));
});

test('probe HTML distinguishes direct children from descendants and preserves quoted values', async () => {
  const doc = await createProbeHtml().parse('<ul><li title="a&gt;b">first</li><div><li>nested</li></div></ul>', mxBase);
  assert.equal((await doc.select('ul li')).length, 2);
  for (const css of ['ul > li', 'ul>li', 'ul > li[title="a>b"]']) {
    assert.deepEqual((await doc.select(css)).map(node => node.text()), ['first']);
  }
});

test('static leading muban spread and compact boolean flags retain hook restrictions', () => {
  const rule = "var rule = {...muban.mxpro, host:'https://mxpro.example.test', play_parse:!0, double:!1};";
  const parsed = parseDrpy2Rule(rule);
  assert.equal(parsed.status, 'ok');
  assert.equal(parsed.template, 'mxpro');
  assert.equal(parsed.rule.play_parse, true);
  assert.equal(parsed.rule.double, false);
  for (const replacement of ['...getTemplate()', '...muban[key]', '...muban.mxpro, sniffer:!0',
    '...muban.mxpro, lazy:!hook()']) {
    assert.equal(parseDrpy2Rule(rule.replace('...muban.mxpro', replacement)).status, 'blocked');
  }
});

test('old scripts cannot register private embedded JSON targets through verify-only', () => {
  const { manifest } = compileDrpy2Site({}, MXPRO_RULE_JS);
  const source = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n' +
    'globalThis.getPopular = globalThis.getLatest = globalThis.search = globalThis.getDetail = ' +
    'globalThis.getStream = async () => config.homeUrl;';
  assert.throws(() => verifyVideoPlugin(source + 'const config = {"homeUrl":"//127.1/"};'), /Invalid request URL/);
});

test('drpy2 checks raw cover authority before the HTML host normalizes it', async () => {
  const pages = { ...MXPRO_PAGES };
  pages[mxBase + '/'] = pages[mxBase + '/'].replace('cdn.example.test', '%63dn.example.test');
  const { ctx } = loadAndVerifyGeneratedPlugin(compileDrpy2Site({}, MXPRO_RULE_JS).code, pages);
  assert.equal((await ctx.getPopular()).items[0].cover, '');
});
