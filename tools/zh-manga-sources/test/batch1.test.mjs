import assert from 'node:assert/strict';
import { globSync, readFileSync } from 'node:fs';
import test from 'node:test';
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { verifyPlugin } from '../../keiyoushi-converter/lib/verifier.mjs';
import { fixtureHost } from '../../keiyoushi-converter/test/fixtures/host.mjs';

const read = path => JSON.parse(readFileSync(new URL(path, import.meta.url)));
const schema = read('../../../shared/protocol/extension-manifest.v2.schema.json');
const accepts = fixtureMatcher(read('../../../shared/protocol/extension-index.v2.schema.json').$defs);
const sources = new Map();
for (const file of globSync('b1-*.js', { cwd: new URL('../sources/', import.meta.url) })) {
  const slug = file.slice(3, -3);
  const { manifest, install } = await import('../sources/' + file);
  const code = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n(' + install.toString() + ')();';
  sources.set(slug, { code, manifest, fixture: read('../fixtures/b1-' + slug + '.json') });
}

test('batch 1 preserves unique Chinese source IDs and validates serialized manifests', () => {
  const ids = new Set();
  for (const [slug, { code, manifest }] of sources) {
    const lang = ['dongmanmanhua', 'kuaikanmanhua', 'iqiyi'].includes(slug) ? 'zh-Hans' : 'zh';
    assert.equal(manifest.lang, lang);
    assert.equal(manifest.id, 'kei.' + lang.toLowerCase() + '.' + slug);
    assert.ok(accepts(schema, manifest), slug);
    assert.equal(manifest.capabilities.includes('latest'), !['bh3', 'iqiyi', 'zerobyw'].includes(slug));
    ids.add(verifyPlugin(code).id);
  }
  assert.equal(ids.size, 19);
});

// Selector snapshots use the exact strings sent to PluginHtml, without a browser or remote scripts.
function element(value, base) {
  const { css = {}, text = '', ...attrs } = typeof value === 'string' ? { text: value } : value;
  return {
    text: () => text, ownText: () => text, data: () => text,
    hasAttr: key => Object.hasOwn(attrs, key), attr: key => attrs[key] ?? '',
    absUrl: key => attrs[key] ? new URL(attrs[key], base).href : '',
    async select(selector) { return [css[selector] ?? []].flat().map(child => element(child, base)); },
    async selectFirst(selector) { return (await this.select(selector))[0] ?? null; },
  };
}

function open(slug, settings = {}) {
  const { code, manifest, fixture } = sources.get(slug);
  const baseUrl = manifest.mirrors?.[0] ?? manifest.baseUrl;
  const documents = {};
  for (const [key, value] of Object.entries(fixture)) {
    if (value.css) documents[key] = element(value, baseUrl);
  }
  let stage = 'list';
  const { host, calls } = fixtureHost(code, url => {
    if (url.pathname === '/sort/all.html') return 'sort';
    if (url.pathname === '/api/getsortlist/' && url.searchParams.get('page') !== '1') return fixture.empty;
    if (/get_chapter|\/manga\/get|\/Book\/BookVol\//.test(url.pathname)) return fixture.chapters;
    if (url.hostname === 'www.googleapis.com') return { idToken: 'sample', expiresIn: 3600 };
    const name = typeof fixture[stage] === 'string' && Object.hasOwn(fixture, fixture[stage]) ? fixture[stage] : stage;
    return documents[name] ? name : fixture[name] ?? name;
  }, documents);
  host.cadence.prefs = { get: async key => settings[key] };
  host.cadence.source = { baseUrl };
  host.cadence.error = (code, message) => Object.assign(Error(message), { code });
  return { host, calls, baseUrl, stage: value => { stage = value; } };
}

for (const [slug, { fixture, manifest }] of sources) {
  test(slug + ' catalog, search, detail and reader', async () => {
    const { host, calls, stage, baseUrl } = open(slug, {
      chapterType: 'chapter', firebaseKey: 'sample', apiKey: 'sample', traditional: true,
    });
    const { items } = await host.getPopular();
    assert.equal(items.length, 1);
    assert.equal(items[0].title, '样本');
    if (manifest.mirrors) assert.equal(new URL(calls[0].url).origin, baseUrl);
    stage('search');
    const search = await host.search('样本');
    const id = items[0].mediaId;
    assert.equal(search.items[0].mediaId, id);
    stage('detail');
    const detail = await host.getDetail(id);
    assert.equal(detail.title, '样本');
    assert.equal(detail.chapters.length, 1);
    const chapter = detail.chapters[0].chapter_id;
    stage('reader');
    const start = calls.length;
    const { pages } = await host.getChapterPages(id, chapter);
    let first = pages[0];
    if (slug === 'manben') first = await host.resolvePageUrl(id, chapter, first.pageToken);
    if (fixture.count) {
      assert.equal(calls.length - start, 1);
      assert.equal(pages.length, fixture.count);
      assert.ok(pages.every(page => page.lazy && !page.url));
      stage('resolve');
      const last = pages.at(-1);
      first = await host.resolvePageUrl(id, chapter, last.pageToken);
      assert.equal(calls.length - start, 2);
      const url = new URL(calls.at(-1).url);
      if (slug === 'jiulingmanhua') assert.equal(url.pathname, '/chapter/2-8.html');
      else assert.equal(url.searchParams.get(slug === 'terrahistoricus' ? 'pageNum' : 'page'), String(fixture.count));
      await assert.rejects(host.resolvePageUrl(id, chapter, '0'), /Invalid page token/);
    }
    assert.equal(first.url, fixture.image ?? 'https://img.test/1.jpg');
    if (slug === 'mangabz') assert.equal(calls.at(-1).options.headers.Cookie, 'xmanhua_lang=1');
  });
}

const key = path => 'k1:' + Buffer.from(path).toString('base64url');
test('DM5 warning and paid preview are not readable chapters', async () => {
  const { host } = open('dm5', { showR18Default: true });
  host.cadence.html.parse = async () => element({ css: { '.warning-bar': '需要确认' } });
  await assert.rejects(host.getDetail(key('/book/')), { code: 'challengeRequired' });
  host.cadence.html.parse = async () => element({ css: {
    'div.view-pay-form': '购买', 'div#barChapter > img.load-src': { 'data-src': 'https://img.test/sample.jpg' },
  } });
  await assert.rejects(host.getChapterPages(key('/book/'), key('/m2/')), { code: 'lockedChapter' });
});

test('Zaimanhua account is only used when the public chapter needs login', async () => {
  const { host, calls, stage } = open('zaimanhua', { username: 'fixture', password: 'fixture' });
  stage('reader');
  await host.getChapterPages(key('/1'), key('/1/2'));
  assert.equal(calls.length, 1);
  const responses = [{ errmsg: '请登录' }, { data: { data: { canRead: true, page_url_hd: ['https://img.test/1.jpg'] } } }];
  host.cadence.http.get = async (url, options) => {
    assert.equal(new URL(url).hostname, 'v4api.zaimanhua.com');
    assert.equal(options.headers.Authorization, responses.length === 2 ? undefined : 'Bearer sample');
    return { status: 200, body: JSON.stringify(responses.shift()) };
  };
  host.cadence.http.post = async (url, body) => {
    assert.equal(new URL(url).hostname, 'account-api.zaimanhua.com');
    assert.notEqual(body.passwd, 'fixture');
    return { status: 200, body: JSON.stringify({ data: { user: { token: 'sample' } } }) };
  };
  await host.getChapterPages(key('/1'), key('/1/2'));
  assert.equal(responses.length, 0);
});

test('Manben desktop resolves a spread once and supports the odd final page', async () => {
  const { host, calls, stage } = open('manben');
  const id = key('/mh-book/');
  const chapter = key('/m2/');
  stage('desktop');
  assert.equal((await host.getDetail(id)).chapters[0].chapter_id, chapter);
  stage('desktopReader');
  const { pages } = await host.getChapterPages(id, chapter);
  assert.equal(pages.length, 3);
  stage('spread');
  const resolve = page => host.resolvePageUrl(id, chapter, page.pageToken);
  const [first, second] = await Promise.all(pages.slice(0, 2).map(resolve));
  assert.equal(first.url, 'https://img.test/1.jpg');
  assert.equal(second.url, 'https://img.test/2.jpg');
  assert.equal(calls.length, 3);
  stage('last');
  assert.equal((await resolve(pages[2])).url, 'https://img.test/3.jpg');
  assert.equal(new URL(calls.at(-1).url).searchParams.get('page'), '2');
});
for (const slug of ['baozimanhua', 'baozimhorg', 'jiulingmanhua']) {
  test(slug + ' browser challenge', async () => {
    const { host, stage } = open(slug);
    stage({ status: 403, body: 'Forbidden' });
    await assert.rejects(host.getPopular(), { code: 'challengeRequired' });
  });
}
test('Gatekeeper stays interactive even on HTTP 200', async () => {
  const { host, stage } = open('baozimanhua');
  stage('Gatekeeper');
  await assert.rejects(host.getPopular(), { code: 'challengeRequired' });
});

test('Nuxt accepts literal assignments and rejects executable arguments', async () => {
  const { host, stage } = open('kuaikanmanhua');
  stage('locked');
  await assert.rejects(host.getChapterPages(key('/1'), key('/web/comic/2')), { code: 'lockedChapter' });
  host.cadence.html.parse = async () => element({ css: {
    script: 'window.__NUXT__=(function(a){return {data:[a]}}(attack()));',
  } });
  await assert.rejects(host.getPopular(), /Nuxt/);
});

test('authorization, locked and regional failures remain distinct', async () => {
  await assert.rejects(open('iqiyi').host.getPopular(), { code: 'loginRequired' });
  const cases = [
    ['iqiyi', '/reader/1_2.html', { data: { authPass: 0 } }, 'lockedChapter'],
    ['zaimanhua', '/1/2', { data: { data: { canRead: false } } }, 'lockedChapter'],
    ['zaimanhua', '/1/2', { errno: 1, errmsg: '请登录' }, 'loginRequired'],
    ['kanman', '/1/2.html', { msg: '需要购买' }, 'lockedChapter'],
    ['tongli', '/volume/2', { status: 400, body: '{"Error":"区域限制"}' }, 'networkError'],
    ['tongli', '/volume/2', { status: 404, body: '' }, 'lockedChapter'],
  ];
  for (const [slug, chapter, response, code] of cases) {
    const { host, stage } = open(slug, { apiKey: 'sample', firebaseKey: 'sample' });
    stage(response);
    await assert.rejects(host.getChapterPages(key('/book/1/true'), key(chapter)), { code });
  }
});
