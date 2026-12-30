import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { verifyPlugin, validateArchiveEntry, validateImageTransform } from '../../keiyoushi-converter/lib/verifier.mjs';

const fixture = name => JSON.parse(readFileSync(new URL('../fixtures/b4-' + name + '.json', import.meta.url)));
const mm = fixture('mangamillion');
const pc = fixture('pandachaika');
const api = 'https://api.mangamillion.shueisha.co.jp/api/';
const base = 'https://panda.chaika.moe';
const plain = value => JSON.parse(JSON.stringify(value));
const parseError = { code: 'parseError' };
const crypto = {
  base64UrlEncode: value => Buffer.from(value).toString('base64url'),
  base64UrlDecode: value => Buffer.from(value, 'base64url').toString(),
};

async function host(name, ...responses) {
  const { manifest, install } = await import('../sources/b4-' + name + '.js');
  const script = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n(' + install.toString() + ')();';
  const entry = verifyPlugin(script);
  const requests = [], archives = [], storage = new Map();
  function request(url, options, body) {
    requests.push({ url, ...options, body });
    assert.ok(responses.length, 'Unexpected ' + url);
    const next = responses.shift();
    if (typeof next === 'number') return { status: next };
    return { status: 200, body: typeof next === 'string' ? next : JSON.stringify(next) };
  }
  const app = { requests, archives, entry, storage, cadence: {
    source: { baseUrl: entry.baseUrl }, storage, crypto,
    error: code => Object.assign(Error(code), { code }),
    http: name === 'pandachaika' ? { get: request } :
      { getBytes: request, postBytes: (url, body, options) => request(url, options, body) },
    archive: { listZipEntries: options => { archives.push(options); return pc.entries; } },
  } };
  runInNewContext(script, app);
  return app;
}

for (const [lang, id, first] of [
  ['zh-TW', '5892305961700928875', 1],
  ['zh-CN', '1593100200301948195', 11],
  ['zh-HK', '4931345632004567033', 21],
]) {
  test('Manga Million ' + lang + ' verifies and preserves adjacent counters above 2^53', async () => {
    const app = await host('mangamillion-' + lang.slice(3).toLowerCase(), mm.token, mm.series, mm.series, mm.search);
    assert.equal(app.entry.id, 'kei.' + lang.toLowerCase() + '.mangamillion.' + id);
    assert.equal(app.entry.lang, lang);
    assert.equal(app.entry.sourceId, id);
    assert.equal(app.entry.nsfw, false);
    assert.equal(app.entry.contentWarning, 'safe');
    assert.equal(app.entry.baseUrl, 'https://mangamillion.shueisha.co.jp');
    assert.equal(app.entry.upstreamPackage, 'eu.kanade.tachiyomi.extension.all.mangamillion');
    const ids = result => Array.from(result.items, item => item.mediaId);
    assert.deepEqual(ids(await app.getPopular(1)), [first + 1, first, first + 2].map(String));
    assert.deepEqual(ids(await app.getLatest(1)), [first + 2, first, first + 1].map(String));
    const found = await app.search('书 &', 1);
    assert.deepEqual(ids(found), [first, first + 1, first + 2].map(String));
    assert.equal(found.items[0].title, lang + ' 测试📚0');
    assert.equal(found.hasNextPage, false);
    const sl = '?service_language=' + (lang === 'zh-CN' ? lang : 'en');
    const list = api + 'manga_list' + sl + '&avif_enable=true';
    assert.deepEqual(app.requests.map(r => r.url), [api + 'register' + sl, list, list,
      api + 'search' + sl + '&avif_enable=true&translated_language=' + lang + '&text=' + encodeURIComponent('书 &')]);
    assert.equal(app.requests[0].body, '');
    for (const [i, r] of app.requests.entries()) {
      assert.equal(r.headers['Accept-Language'], 'de-DE,de;q=0.9,en-US;q=0.8,en;q=0.7');
      assert.equal(r.headers['Access-Token'], i ? 'test-one' : undefined);
    }
  });
}

test('403 refreshes cached token once per request and never loops', async () => {
  const app = await host('mangamillion-cn', mm.token, 403, mm.refresh, mm.series, 403, mm.token, 403);
  await app.getPopular();
  assert.equal(app.storage.get('accessToken'), 'test-two');
  await assert.rejects(app.getLatest(), { code: 'networkError' });
  assert.deepEqual(app.requests.map(r => r.headers['Access-Token']),
    [undefined, 'test-one', undefined, 'test-two', 'test-two', undefined, 'test-one']);
});

test('detail, available chapters across groups and encrypted or plain viewer', async () => {
  const app = await host('mangamillion-hk', mm.token, mm.details, mm.chapters, mm.viewer, mm.plain);
  const detail = await app.getDetail('21');
  assert.equal(detail.title, '测试📚');
  assert.equal(detail.author, '作者');
  assert.equal(detail.cover, 'https://img.example/cover.jpg');
  assert.equal(detail.desc, '简介');
  assert.deepEqual(plain(detail.tags), ['科幻', '冒险']);
  assert.deepEqual(plain(detail.chapters), [
    { index: 0, title: '章节1', chapter_id: '91' }, { index: 1, title: '章节3', chapter_id: '93' },
  ]);
  const { pages } = await app.getChapterPages('21', '91');
  assert.equal(pages.length, 2);
  for (const [index, page] of pages.entries()) {
    assert.equal(page.index, index);
    assert.equal(page.url, 'https://img.example/' + (index + 1) + '.avif');
    assert.deepEqual(plain(page.httpHeaders), {});
    validateImageTransform(page.imageTransform);
    assert.deepEqual(plain(page.imageTransform), { type: 'aesDecrypt', cipher: 'CBC',
      key: '00112233445566778899aabbccddeeff', keyEncoding: 'hex',
      iv: 'ffeeddccbbaa99887766554433221100', ivEncoding: 'hex', padding: 'pkcs7' });
  }
  assert.ok(!('imageTransform' in (await app.getChapterPages('21', '93')).pages[0]));
  const opts = '?service_language=en&avif_enable=true&';
  assert.deepEqual(app.requests.slice(1).map(r => r.url), [
    api + 'title_detail' + opts + 'original_title_id=21',
    api + 'chapter_list' + opts + 'original_title_id=21&translated_language=zh-HK',
    ...[91, 93].map(id => api + 'viewer' + opts + 'translated_chapter_id=' + id + '&quality=middle'),
  ]);
});

test('reject malformed base64, invalid UTF-8, truncated fields, overflow and excessive group depth', async () => {
  const groups = n => [...Array(n).fill(11), ...Array(n).fill(12)];
  const token = Buffer.from(mm.token, 'base64');
  const encode = bytes => Buffer.from(bytes).toString('base64');
  const valid = encode([...groups(8), ...token]);
  await (await host('mangamillion-cn', valid, mm.series)).getPopular();
  for (const bad of ['!!!!', encode([...groups(10000), ...token]), encode(token.subarray(0, -1)),
    encode([...token.subarray(0, -1), 255]), ...[[128], [9, 0], [13], [14], [8, ...Array(10).fill(255)]]
      .map(bytes => encode([...token, ...bytes]))]) {
    await assert.rejects((await host('mangamillion-cn', bad)).getPopular(), parseError);
  }
});

test('PandaChaika verifies, paginates and resolves duplicate titles by id', async () => {
  const app = await host('pandachaika', pc.list, pc.list, pc.list, pc.detail, pc.list);
  assert.equal(app.entry.id, 'kei.zh.pandachaika.7139811400769884559');
  assert.equal(app.entry.sourceId, '7139811400769884559');
  assert.equal(app.entry.lang, 'zh');
  assert.equal(app.entry.upstreamPackage, 'eu.kanade.tachiyomi.extension.all.pandachaika');
  assert.equal(app.entry.nsfw, true);
  assert.equal(app.entry.contentWarning, 'nsfw');
  assert.equal((await app.getPopular(2)).hasNextPage, true);
  assert.equal((await app.getLatest()).items[0].cover, pc.list.archives[0].thumbnail);
  assert.equal((await app.search('书 &', 3)).items.length, 2);
  const found = await app.search('id:34');
  assert.deepEqual(Array.from(found.items, x => x.mediaId), ['34']);
  assert.equal(found.hasNextPage, false);
  assert.deepEqual(app.requests.map(r => r.url), [
    '/search/?tags=chinese&sort=rating&apply=&json=&page=2',
    '/search/?tags=chinese&sort=public_date&apply=&json=&page=1',
    '/search/?title=' + encodeURIComponent('书 &') + '&tags=chinese&filecount_from=1&filecount_to=9999&reason=&uploader=&page=3&apply=&json=',
    '/api?archive=34', '/search/?qsearch=' + encodeURIComponent(pc.detail.title) + '&json=',
  ].map(path => base + path));
});

test('PandaChaika direct prefixes search one escaped source URL', async () => {
  for (const [query, url] of [
    ['ehentai:123/abc', 'https://e-hentai.org/g/123/abc'],
    ['fakku:https://fakku.net/hentai/book', 'https://www.fakku.net/hentai/book'],
    ['source:https://example.org/?a=1&b=2', 'https://example.org/?a=1&b=2'],
  ]) {
    const app = await host('pandachaika', pc.list);
    assert.equal((await app.search(query)).items.length, 1);
    assert.equal(app.requests[0].url, base + '/search/?qsearch=' + encodeURIComponent(url) + '&json=');
  }
});

test('PandaChaika returns only lazy descriptors and rejects empty directories', async () => {
  const app = await host('pandachaika', pc.detail);
  const detail = await app.getDetail('34');
  const id = 'k1:' + crypto.base64UrlEncode('/archive/34/abc');
  assert.equal(detail.chapters.length, 1);
  assert.equal(detail.chapters[0].chapter_id, id);
  assert.equal(detail.chapters[0].updated_at_ms, pc.detail.posted * 1000);
  assert.equal(app.requests[0].url, base + '/api?archive=34');
  assert.equal(app.archives.length, 0);
  const url = base + pc.detail.download;
  const result = await app.getChapterPages('34', id);
  assert.deepEqual(plain(app.archives), [{ url, headers: {} }]);
  assert.deepEqual(plain(result.pages), pc.entries.map((archiveEntry, index) => ({ index, url, httpHeaders: {}, archiveEntry })));
  for (const page of result.pages) validateArchiveEntry(page.archiveEntry);
  app.cadence.archive.listZipEntries = async () => [];
  await assert.rejects(app.getChapterPages('34', id), parseError);
});

test('PandaChaika validates incoming and restored paths before ZIP access', async () => {
  for (const path of ['//evil.example', 'https://evil.example/archive/34', '/archive/', '/archive/../x',
    '/archive/%2e%2e/x', '/archive/34\\x', '/archive/34\n', '/archive/34?x', '/archive/34#x']) {
    const app = await host('pandachaika', { ...pc.detail, download: path + '/download/' });
    await assert.rejects(app.getDetail('34'), parseError);
    await assert.rejects(app.getChapterPages('34', 'k1:' + crypto.base64UrlEncode(path)), parseError);
    assert.equal(app.archives.length, 0);
  }
});
