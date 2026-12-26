import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import protocol from '../../../shared/protocol/protocol.v1.json' with { type: 'json' };
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { parseTvboxBytes } from '../lib/config-loader.mjs';
import { KEY_PREFIX, decodeKey, encodeKey, makePluginId } from '../lib/key-codec.mjs';
import { classifySiteNsfw } from '../lib/nsfw-classifier.mjs';
import { validateVideoManifest, verifyIndexBundle, verifyVideoPlugin } from '../lib/verifier.mjs';
import { compileMacCmsSite, parseMacCmsXml } from '../engines/maccms.mjs';
import { compileType4Site } from '../engines/type4.mjs';
import { apiUrl, blockedRows, categories, movie, xml } from './fixtures/maccms-fixtures.mjs';

const site = { name: '示例', apiUrl, type: 1 };
const parse = config => parseTvboxBytes(Buffer.from(JSON.stringify(config)), { baseUrl: apiUrl });
const plain = value => JSON.parse(JSON.stringify(value));

function host(plugin, reply) {
  assert.equal(plugin.status, 'passed');
  const { sha256, ...manifest } = verifyVideoPlugin(plugin.code);
  assert.match(sha256, /^[a-f0-9]{64}$/);
  assert.deepEqual(manifest, plugin.manifest);
  const requests = [];
  const cadence = {
    crypto: {
      base64UrlEncode: async raw => Buffer.from(raw).toString('base64url'),
      base64UrlDecode: async key => new TextDecoder('utf8', { fatal: true }).decode(Buffer.from(key, 'base64url')),
    },
    http: {
      async request(options) {
        requests.push(plain(options));
        const body = reply(options.query, options.url);
        return { status: 200, body: typeof body === 'string' ? body : JSON.stringify(body) };
      },
    },
  };
  const context = { cadence, requests };
  runInNewContext(plugin.code, context, { timeout: 500 });
  return context;
}

test('single, commented JSON, image envelopes, escaped strings and lives isolation', () => {
  const text = [
    '{ // ignored', '  # ignored', '/* " */ "sites": [',
    String.raw`{"type":1,"name":"A \"/*#*/","api":"https://example.test/vod",},`,
    '], "lives": [{"type":1,"api":"https://mock.invalid/"}], } <html>tail</html>',
  ].join('\n');
  const input = Buffer.from(text);
  for (const bytes of [input, ...[[255, 216, 255], [137, 80, 78, 71]].map(magic =>
    Buffer.concat([Buffer.from(magic), Buffer.from('noise**' + input.toString('base64'))]))]) {
    const result = parseTvboxBytes(bytes);
    assert.equal(result.kind, 'single');
    assert.deepEqual(result.sites.map(s => s.apiUrl), ['https://example.test/vod']);
    assert.equal(result.sites[0].name, 'A "/*#*/');
    assert.deepEqual(result.skipped, []);
  }
  assert.deepEqual(parse({ lives: [{ type: 1, api: apiUrl }] }).sites, []);
  for (const invalid of ['encrypted', '/* open', '{"sites": [process.exit()]}', Buffer.from([255, 216, 42, 42, 63])]) {
    assert.deepEqual(parseTvboxBytes(invalid).skipped, [{ sourceLabel: '', reason: 'encrypted_unsupported' }]);
  }
});

test('multi routes and storeHouse resolve relative children only against a public base', () => {
  const routes = parse({ urls: [{ name: '甲', url: '/a.json' }, '../b.json', 'file:///bad'] });
  assert.equal(routes.kind, 'multi_route');
  assert.deepEqual(routes.routes, [
    { name: '甲', url: 'https://example.test/a.json' },
    { name: '', url: 'https://example.test/api.php/provide/b.json' },
  ]);
  assert.equal(routes.skipped[0].reason, 'invalid_url');
  const live = parse({ urls: ['https://example.test/list.m3u', { name: '直播', url: '/a.json' }] });
  assert.deepEqual(live.routes, []);
  assert.deepEqual(live.skipped.map(row => row.reason), ['live_unsupported', 'live_unsupported']);
  const repos = parse({ storeHouse: [{ sourceName: '乙', sourceUrl: '//mock.invalid/repo' }] });
  assert.equal(repos.kind, 'multi_repo');
  assert.deepEqual(repos.routes, [{ name: '乙', url: 'https://mock.invalid/repo' }]);
});

test('only public REST spiders and rule scripts survive extraction with accurate skip counts', () => {
  const { sites, skipped } = parse({ sites: [
    { type: 3, api: 'csp_Private', ext: apiUrl },
    { type: 3, api: 'https://example.test/x.jar' },
    { type: 3, api: 'https://example.test/x.py?x=1' },
    { type: 3, api: 'csp_AppYsV2', ext: 'https://example.test/other' },
    { type: 3, api: 'csp_AppYsV2', ext: 'https://example.test/api.php/app/' },
    { type: 3, api: 'csp_MacCMS', ext: '{"site":["https://mock.invalid"]}' },
    { type: 3, api: './drpy2.js', ext: '/rule.js' },
    { type: 1, api: apiUrl, playUrl: 'https://example.test/parse' },
    { type: 4, api: apiUrl, webview: 1 },
    { type: 1, api: 'https://example.test/live.m3u' },
  ] });
  assert.deepEqual(sites.map(s => [s.type, s.engine, s.apiUrl]), [
    [1, 'appysv2', 'https://example.test/api.php/app/'],
    [1, 'maccms', 'https://mock.invalid/api.php/provide/vod/'],
    [3, 'drpy2', 'https://example.test/rule.js'],
  ]);
  assert.deepEqual(skipped.map(s => s.reason), [
    'jar_spider', 'jar_spider', 'py_spider', 'invalid_url', 'webview_or_sniff', 'webview_or_sniff', 'live_unsupported',
  ]);
});

test('URL checks precede normalization and cover compiler, routes, sites and streams', async () => {
  const urls = [
    'http://localhost', 'http://127.0.0.1', 'http://0177.0.0.1', 'http://0x7f000001', 'http://2130706433',
    'http://[::1]', 'http://[::ffff:127.0.0.1]', 'http://10.0.0.1', 'http://169.254.169.254',
    'http://192.168.0.1', 'http://172.16.0.1', 'http://100.64.0.1', 'http://host.local',
    'http://%65xample.test', 'https://example.test:65536', 'https://user@example.test',
    'https://exa\nmple.test', 'https://example.test/%zz', 'https://example.test/%ff', 'file:///x', 'javascript:alert(1)',
  ];
  const result = parse({ urls, sites: urls.map(api => ({ api, type: 1 })) });
  assert.deepEqual([result.sites, result.routes], [[], []]);
  assert.equal(result.skipped.filter(s => s.reason === 'invalid_url').length, urls.length * 2);
  assert.deepEqual(compileMacCmsSite({ ...site, apiUrl: urls[0] }), { status: 'blocked', reason: 'invalid_url' });
  const row = { ...movie, vod_pic: urls[0], vod_play_url: urls.map(url => '片$' + url + '/v.mp4').join('#') };
  const runtime = host(compileMacCmsSite(site), () => ({ list: [row] }));
  assert.equal((await runtime.search('片')).items[0].cover, '');
  await assert.rejects(runtime.getDetail('v1:NDI'), /No direct video stream/);
});

test('canonical UTF-8 keys and collision-safe plugin ids meet ComicKey', () => {
  assert.equal(KEY_PREFIX, 'v1:');
  assert.equal(encodeKey('片'), 'v1:54mH');
  assert.equal(decodeKey('v1:NDI'), '42');
  for (const key of ['k1:NDI', 'v1:', 'v1:NDI=', 'v1:NDJ', 'v1:_w', 'v1:Cg', 'v1:A']) {
    assert.throws(() => decodeKey(key), /Invalid logical key|encoded data/);
  }
  const usedIds = new Set();
  const args = { name: 'A Film', apiUrl, usedIds };
  assert.equal(makePluginId(args), 'vod.zh.a-film');
  assert.match(makePluginId(args), /^vod\.zh\.a-film-[a-f0-9]{6}$/);
  for (const name of ['mp4', '中文', 'A'.repeat(128)]) makePluginId({ ...args, name });
  assert.equal(usedIds.size, 5);
  const accepts = fixtureMatcher(protocol.$defs);
  for (const id of [...usedIds, 'v1:NDI', 'v1:MDow']) {
    assert.equal(accepts(protocol.$defs.ComicKey, id), true);
    assert.ok(id.length <= 64);
  }
});

test('rating uses station signals, sample titles and the inclusive half threshold', () => {
  assert.equal(classifySiteNsfw({}).contentWarning, 'safe');
  const mixed = classifySiteNsfw({ categories });
  assert.equal(mixed.contentWarning, 'mixed');
  assert.deepEqual(mixed.blockedCategoryIds, ['19']);
  assert.equal(classifySiteNsfw({ sampleTitles: ['福利'] }).contentWarning, 'mixed');
  for (const input of [{ name: '成人' }, { url: 'https://example.test/adult' }, { categories: categories.slice(1) }]) {
    assert.equal(classifySiteNsfw(input).contentWarning, 'nsfw');
    assert.equal(classifySiteNsfw(input).nsfw, true);
  }
});

test('Type 0 XML, CDATA, entities, multiple lines and cold getStream', async () => {
  const parsed = parseMacCmsXml(xml);
  assert.equal(parsed.class[2].type_name, '福利');
  const plugin = compileMacCmsSite({ ...site, type: 0 }, { categories: parsed.class });
  const runtime = host(plugin, () => xml);
  const page = await runtime.getPopular(1);
  assert.equal(page.hasNextPage, true);
  assert.deepEqual(plain(page.items), [{ mediaId: 'v1:NDI', title: '晨光 <A>', cover: '', remark: '甲 & 乙 · 电影' }]);
  await runtime.getLatest(2);
  await runtime.search('一 & 二');
  const detail = await runtime.getDetail('v1:NDI');
  assert.equal(detail.desc, '电影 · 小宇 · 初雪');
  assert.deepEqual(plain(detail.lines), [
    { name: '一号', episodes: [{ title: '第一集', epId: 'v1:MDow' }, { title: '第二集', epId: 'v1:MDox' }] },
    { name: '备用', episodes: [{ title: '原声', epId: 'v1:MTow' }] },
  ]);
  assert.deepEqual(runtime.requests.map(r => r.query), [
    { ac: 'videolist', pg: 1 }, { ac: 'videolist', pg: 2 },
    { ac: 'videolist', pg: 1, wd: '一 & 二' }, { ac: 'videolist', ids: '42' },
  ]);
  assert.deepEqual(plain(await host(plugin, () => xml).getStream('v1:NDI', 'v1:MTow')),
    { url: 'https://mock.invalid/c.mp4?a=1&b=2', format: 'mp4', httpHeaders: {} });
  for (const invalid of ['<!DOCTYPE rss><rss/>', '<rss><video></rss>', '<rss><![CDATA[' + '<'.repeat(50000)]) {
    assert.throws(() => parseMacCmsXml(invalid), /Invalid XML/);
  }
});

test('mixed blocks ids and new adult fields in every listing, detail and direct stream entry', async () => {
  const plugin = compileMacCmsSite(site, { categories });
  assert.equal(plugin.manifest.contentWarning, 'mixed');
  assert.equal(plugin.manifest.nsfw, false);
  const runtime = host(plugin, () => ({ list: [movie, ...blockedRows] }));
  for (const page of [await runtime.getPopular(), await runtime.getLatest(), await runtime.search('片')]) {
    assert.deepEqual(plain(page.items.map(item => item.mediaId)), ['v1:NDI']);
    assert.equal(page.hasNextPage, false);
  }
  for (const key of ['v1:NTE', 'v1:NTI', 'v1:NTM', 'v1:NTQ', 'v1:NTU']) {
    await assert.rejects(runtime.getDetail(key), /Video unavailable/);
    await assert.rejects(runtime.getStream(key, 'v1:MTow'), /Video unavailable/);
  }
  const safe = host(compileMacCmsSite(site), () => ({ class: categories, list: blockedRows }));
  assert.deepEqual(plain(await safe.search('片')), { items: [], hasNextPage: false });
  const adult = host(compileMacCmsSite({ ...site, name: '成人' }), () => ({ list: blockedRows }));
  assert.equal(adult.manifest.nsfw, true);
  assert.equal((await adult.getPopular()).items.length, 5);
});

test('live catalogue records and playback requiring an external parser stay unavailable', async () => {
  const live = { ...movie, type_name: '直播' };
  const runtime = host(compileMacCmsSite(site), () => ({ list: [live] }));
  assert.deepEqual(plain(await runtime.getLatest()), { items: [], hasNextPage: false });
  await assert.rejects(runtime.getDetail('v1:NDI'), /Video unavailable/);
  const sniff = host(compileMacCmsSite(site), () => ({ list: [{ ...movie, parse: 1 }] }));
  await assert.rejects(sniff.getDetail('v1:NDI'), /Playback requires external parsing/);
  await assert.rejects(sniff.getStream('v1:NDI', 'v1:MTow'), /Playback requires external parsing/);
});

test('Type 1 preserves original line numbers, signed direct links stay local, invalid keys fail before HTTP', async () => {
  const runtime = host(compileMacCmsSite(site), () => ({ list: [movie], pagecount: '2' }));
  await assert.rejects(runtime.getDetail('v1:NDJ'), /Invalid logical key/);
  await assert.rejects(runtime.getStream('v1:NDI', 'v1:NDI'), /Invalid episode/);
  assert.deepEqual(runtime.requests, []);
  const page = await runtime.search('空 格', 2);
  assert.deepEqual(runtime.requests[0].query, { ac: 'detail', pg: 2, wd: '空 格' });
  assert.equal(page.hasNextPage, false);
  const detail = await runtime.getDetail(page.items[0].mediaId);
  assert.deepEqual(runtime.requests[1].query, { ac: 'detail', ids: '42' });
  assert.deepEqual(plain(detail.lines.map(line => line.name)), ['线路二', '线路三']);
  assert.equal(detail.lines[0].episodes[0].epId, 'v1:MTow');
  assert.doesNotMatch(JSON.stringify(detail.lines), /https?:|m3u8|mp4|token/);
  assert.deepEqual(plain(await runtime.getStream('v1:NDI', 'v1:MTow')),
    { url: 'https://mock.invalid/a.m3u8?token=a$b', format: 'hls', httpHeaders: {} });
  await assert.rejects(runtime.getStream('v1:NDI', 'v1:MDow'), /Episode unavailable/);
});

test('Type 4 direct and API playback, safe headers, push-only and sniffing rejection', async () => {
  const plugin = compileType4Site({ ...site, type: 4 });
  const row = { ...movie, vod_play_from: '远程', vod_play_url: '正片$clip42#花絮$https://example.test/x.mp4' };
  let result = { url: 'https://mock.invalid/a.m3u8', header: { Referer: apiUrl, Cookie: 'private', Origin: 'x\ny' } };
  const runtime = host(plugin, query => query.play ? result : { list: [row] });
  assert.equal((await runtime.getPopular()).items[0].title, '晨光');
  await runtime.getLatest(3);
  await runtime.search('雨');
  assert.equal((await runtime.getDetail('v1:NDI')).lines[0].episodes.length, 2);
  assert.equal((await runtime.getStream('v1:NDI', 'v1:MDox')).format, 'mp4');
  assert.deepEqual(plain(await runtime.getStream('v1:NDI', 'v1:MDow')),
    { url: 'https://mock.invalid/a.m3u8', format: 'hls', httpHeaders: { Referer: apiUrl } });
  assert.deepEqual(runtime.requests.map(r => r.query), [
    { pg: 1 }, { pg: 3 }, { wd: '雨', pg: 1 }, { ids: '42' }, { ids: '42' }, { ids: '42' },
    { play: 'clip42', flag: '远程' },
  ]);
  result = { ...result, parse: '1' };
  await assert.rejects(runtime.getStream('v1:NDI', 'v1:MDow'), /^Error: Playback requires external parsing$/);
  for (const url of ['http://127.0.0.1/file.mp4', 'https://example.test/watch?secret=1.mp4']) {
    result = { url };
    await assert.rejects(runtime.getStream('v1:NDI', 'v1:MDow'), /^Error: No direct video stream$/);
  }
  await assert.rejects(host(plugin, () => ({ list: [] })).getPopular(), /empty_or_push_only_type4/);
  await assert.rejects(host(plugin, () => 'bad response with private data').getPopular(), /^Error: Invalid video response$/);
});

test('AppYsV2 REST adapter uses the public base, search and video_detail endpoints', async () => {
  const ext = 'https://example.test/xgapp.php/v2/';
  const { sites } = parse({ sites: [{ type: 3, api: 'csp_AppYsV2', ext }] });
  const data = { ...movie, vod_url_with_player: [{ code: '备用', url: '电影$https://mock.invalid/full.mp4' }] };
  const runtime = host(compileMacCmsSite(sites[0]), query => ({ data: query.id ? data : [movie] }));
  assert.equal((await runtime.getLatest()).items[0].title, '晨光');
  await runtime.search('秋天');
  assert.equal((await runtime.getDetail('v1:NDI')).lines[0].name, '备用');
  assert.equal((await runtime.getStream('v1:NDI', 'v1:MDow')).url, 'https://mock.invalid/full.mp4');
  assert.deepEqual(runtime.requests.map(r => [r.url, r.query]), [
    [ext, { pg: 1, tid: 0 }], [ext + 'search', { text: '秋天', pg: 1 }],
    [ext + 'video_detail', { id: '42' }], [ext + 'video_detail', { id: '42' }],
  ]);
});

test('manifest text, schema, capabilities, forbidden APIs and actual async exports', () => {
  const { code, manifest } = compileMacCmsSite({
    ...site, name: '🎬 影视 https://example.test/inject', lang: 'zh-Hans', description: '电影'.repeat(200),
  });
  assert.equal(manifest.name, '影视');
  assert.equal(manifest.lang, 'zh-Hans');
  assert.equal(manifest.description.length, 240);
  assert.equal('origin' in manifest, false);
  assert.equal(verifyVideoPlugin(code).mediaType, 'video');
  for (const patch of [
    { schemaVersion: 1 }, { mediaType: 'comic' }, { type: 'comic' }, { id: 'v.mp4' }, { id: 'www.bad' },
    { name: 'token=test' }, { description: 'https://mock.invalid/' }, { name: 'X\nY' }, { lang: '123' },
    { nsfw: true }, { contentWarning: 'nsfw' }, { baseUrl: 'http://127.0.0.1' }, { origin: {} }, { engine: 'guoapp' },
    { capabilities: ['search', 'streams', 'detail'] }, { version: '1.x' },
  ]) assert.throws(() => validateVideoManifest({ ...manifest, ...patch }), /Invalid video manifest/);
  for (const expr of ['eval("")', 'new Function()', 'require()', 'fetch()', 'setTimeout()', 'console.log()',
    'globalThis["eval"]()', 'globalThis.f\\u0065tch()', '(() => {}).constructor("x")']) {
    assert.throws(() => verifyVideoPlugin(code + 'async function bad(){' + expr + '}'), /Forbidden API/);
  }
  assert.throws(() => verifyVideoPlugin(code + 'globalThis.getStream = () => 1'), /Missing async getStream/);
  assert.throws(() => verifyVideoPlugin(code + 'globalThis.search = async function*(){}'), /Missing async search/);
});

test('verify-only checks repo, duplicate ids, path, byte digest and exact manifest', t => {
  const dir = mkdtempSync(join(tmpdir(), 'vod-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, 'plugins'));
  const { code } = compileMacCmsSite({ ...site, name: 'film' });
  const entry = { ...verifyVideoPlugin(code), scriptUrl: './plugins/vod.zh.film.js' };
  const index = { schemaVersion: 2, repo: { id: 'vod', name: '示例' }, plugins: [entry] };
  const write = obj => writeFileSync(join(dir, 'index.v2.json'), JSON.stringify(obj));
  writeFileSync(join(dir, entry.scriptUrl), code);
  write(index);
  assert.deepEqual(verifyIndexBundle(dir), { verified: 1 });
  for (const repo of [undefined, {}, { id: 'a', name: ' ' }, { name: 'b' }, { ...index.repo, website: 'file:///x' }]) {
    write({ ...index, repo });
    assert.throws(() => verifyIndexBundle(dir), /Invalid index/);
  }
  for (const plugins of [[entry, entry], [{ ...entry, scriptUrl: '../bad.js' }]]) {
    write({ ...index, plugins });
    assert.throws(() => verifyIndexBundle(dir), /Invalid script path or duplicate/);
  }
  write({ ...index, plugins: [{ ...entry, name: '修改' }] });
  assert.throws(() => verifyIndexBundle(dir), /Manifest mismatch/);
  write(index);
  writeFileSync(join(dir, entry.scriptUrl), code + ' ');
  assert.throws(() => verifyIndexBundle(dir), /Digest mismatch/);
});

test('mixed category ids and descriptions cover restricted material even on cold joins', async () => {
  const restricted = ['写真热舞', '两性课堂', '擦边短剧', '擦边剧', '偷拍', '自拍', '约炮', '情欲', '黄片', '爆乳', '人妻', '乱伦'];
  for (const type_name of restricted) {
    const rating = classifySiteNsfw({ categories: [...categories.slice(0, 2), { type_id: 61, type_name }] });
    assert.deepEqual(rating.blockedCategoryIds, ['61'], type_name);
    assert.equal(rating.contentWarning, 'mixed');
  }
});

test('mixed runtime filters descriptions, lines and episode titles without renumbering', async () => {
  const row = { ...movie, vod_content: '日本无码AV色情成人影片' };
  const runtime = host(compileMacCmsSite(site, { categories }), () => ({ list: [row] }));
  assert.equal((await runtime.getPopular()).items.length, 0);
  await assert.rejects(runtime.getStream('v1:NDI', 'v1:MTow'), /Video unavailable/);
  row.vod_content = '普通剧情';
  row.vod_play_from = '首页$$$线路二$$$两性课堂';
  row.vod_play_url = movie.vod_play_url.replace('正片', '擦边剧');
  const { lines } = await runtime.getDetail('v1:NDI');
  assert.deepEqual(plain(lines.map(l => l.episodes.map(e => decodeKey(e.epId)))), [['1:1']]);
  await assert.rejects(runtime.getStream('v1:NDI', 'v1:MTow'), /Episode unavailable/);
});

test('AppYsV2 skips malformed lines while keeping the original playable coordinate', async () => {
  const data = { ...movie, vod_url_with_player: [{ url: null }, { url: 7 }, null,
    { name: 'Good', url: 'EP1$https://mock.invalid/full.mp4' }] };
  const runtime = host(compileMacCmsSite({ ...site, engine: 'appysv2' }), () => ({ data }));
  const { lines } = await runtime.getDetail('v1:NDI');
  assert.equal(lines[0].name, 'Good');
  assert.equal(decodeKey(lines[0].episodes[0].epId), '3:0');
  assert.equal((await runtime.getStream('v1:NDI', lines[0].episodes[0].epId)).format, 'mp4');
});

test('MacCMS XML rejects overlapping comment and PI delimiters', () => {
  for (const raw of ['<!-->', '<!--->', '<?>', '<!--x--y-->']) {
    assert.throws(() => parseMacCmsXml('<rss>' + raw + '</rss>'), /Invalid XML/);
  }
});

test('MacCMS XML preserves enclosing attributes and decodes upper-case hex entities', () => {
  const data = parseMacCmsXml('<rss><!--ok--><?pi test?><ty id="19"><span id="8"/>福&#X5229;</ty>' +
    '<video><dd flag="&#X41;" other=\' flag="wrong"\'><span flag="wrong">ignored</span>EP1$https://mock.invalid/v.mp4</dd></video></rss>');
  assert.deepEqual(data.class, [{ type_id: '19', type_name: '福利' }]);
  assert.deepEqual(data.list[0].lines, [{ name: 'A', urls: 'EP1$https://mock.invalid/v.mp4' }]);
});
