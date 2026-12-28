import assert from 'node:assert/strict';
import { createHash, createHmac, generateKeyPairSync, publicEncrypt, constants } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { verifyPlugin, validateImageTransform } from '../../keiyoushi-converter/lib/verifier.mjs';
import { crypto, htmlPool } from '../../keiyoushi-converter/test/fixtures/host.mjs';

const fixture = name => JSON.parse(readFileSync(new URL('../fixtures/b2-' + name + '.json', import.meta.url)));
const api = fixture('api');
const html = fixture('html');
const title = '样例';
const image = 'https://img.example/1.webp';
const publicKey = generateKeyPairSync('rsa', { modulusLength: 2048 }).publicKey;
const prefs = {
  user: 'test', password: 'fixture', apiKey: 'fixture', accessToken: 'fixture', readingKey: 'fixture',
  ticketKey: '01'.repeat(32), salt: 'fixture', readerSeed: '02'.repeat(32), line: 'line2',
  publicKey: publicKey.export({ type: 'spki', format: 'der' }).toString('base64'),
};
const sha512 = text => createHash('sha512').update(text).digest('hex');
const digest = sha512('fixture');
const wrapped = await crypto.aesEncrypt({ cipher: 'CBC', key: digest.slice(0, 64), iv: digest.slice(30, 62),
  keyEncoding: 'hex', ivEncoding: 'hex', plaintext: '01'.repeat(32) + ':' + '02'.repeat(16) });
const nonce = Buffer.alloc(12).toString('base64');
const ticket = await crypto.aesEncrypt({ cipher: 'GCM', key: prefs.ticketKey, keyEncoding: 'hex',
  iv: nonce, ivEncoding: 'base64', plaintext: '0123456789abcdef' });
api.hanabimanga['sd-image-url'].scrambleInfo = { ticket, nonce, rows: 4, cols: 5 };

function node(attrs = {}, children = {}, value = title) {
  return {
    attr: key => attrs[key] || '', text: () => value,
    select: async css => children[css] || [],
    selectFirst: async css => children[css]?.[0] || null,
  };
}

function documentFor(site, body) {
  const pic = node({ src: image, alt: title });
  const label = node();
  if (site === 'mkzhan') return node({}, { '.de-info__box .comic-title': [label] });
  if (site === 'yibenmanhua') return node({}, {
    '.title i': [label], 'img.cover': [pic], '.roll li a': [node({ href: '/chapter/comic/1/chapter/2' }, { '.name b': [label] })],
  });
  if (site === 'renta') {
    const props = data => node({ props: JSON.stringify(data) });
    return node({}, {
      'astro-island[component-url*=/TitleAndInfo.]': [props({ name: [0, title] })],
      'astro-island[component-url*=/TitleList2.]': [props({ itemTitles: [1, [[0, { id: [0, '2'], name: [0, title], is_free: [0, true] }]]] })],
    });
  }
  const f = html[site];
  const card = node({ href: f.href, title, style: 'url(' + image + ')' }, {
    img: [pic], '.card-title': [label], '.title': [label], '.cu-title': [label], 'h4': [label],
    'h1, h3, strong': [label], 'div > strong': [label], '.manga-name': [label],
    '[style*=background-image]': [node({ style: "url('" + image + "')" })],
    'a[style]': [node({ href: f.href, style: 'url(' + image + ')' })],
  });
  const chapter = node({ href: f.chapter, title, 'data-chid': '2',
    'x-data': 'chapters: [{"id":2,"title":"样例"}]' }, { a: [node({ href: f.chapter })] });
  const root = {
    [f.cards]: [card], [f.search || f.cards]: [card], [f.heading]: [label], [f.links]: [chapter],
    '.comic-profile [style*=background-image]': [node({ style: "url('" + image + "')" })],
    '.book-cover img': [pic], '.infobox img': [pic], 'img[src]': [pic], 'img[x-ref]': [pic],
    '.imagecontent': [pic], '.acgn-reader-chapter__item img[src^=http]': [pic],
    '.reader-pic-slot': [node({ 'data-ctok': 'fixture' })],
    '#app': [node({ 'data-page': JSON.stringify({ props: { productData: {
      product_name: title, product_big_image: image, is_preview_product: true,
    } } }) })],
  };
  if (body === 'captcha') root['form:has(img[src*=checkcode.php])'] = [node()];
  if (body === 'serial') root['h1.bookName'] = [label];
  if (body === 'paid') root[f.links] = [node({}, { a: [node({ href: f.chapter })], '.ui-icon-pay': [label] })];
  return node({}, root);
}

function decodeManman(body) {
  const bytes = Buffer.from(body, 'base64').map((byte, i) => {
    const shift = i % 5 + 1;
    if (byte < 110) return byte + 125;
    return byte - 110 - (Math.floor(i / 5) % 2 ? -shift : shift);
  });
  return JSON.parse(bytes.toString().replace(/3\d{10}$/, ''));
}

function respond(site, url, body) {
  const f = html[site];
  if (f) {
    if (site.startsWith('mhkami')) {
      if (url.includes('/api/comic/read/pics')) {
        assert.match(body, /id=2&aid=1&offset=0&limit=10&ctok=fixture/);
        return { data: { pic: [{ pic: image }] } };
      }
      if (url.includes(f.cards) || url.includes(f.search)) return { end: 1, data: [{ id: 1, name: title, cover: image }] };
    }
    if (url.includes('/wp/v2/posts/')) return { title: { rendered: title }, content: { rendered: 'image' } };
    if (body === '' && url.endsWith('/comic/1')) return { data: { chapters: [{ contentId: 1, id: 2, chapterName: title }] } };
    if (f.chapter && url.includes(f.chapter)) {
      if (site === 'tencentcomics') {
        const data = { chapter: { canRead: true }, picture: [{ url: image }] };
        return "var DATA = '" + Buffer.from(JSON.stringify(data)).toString('base64') + "';";
      }
      return f.reader;
    }
    return 'document';
  }
  if (site === 'manmanapp') {
    const data = decodeManman(body);
    assert.equal(data.token, undefined);
    assert.match(data.info, /tmp[0-9a-f]{32}$/);
    return { data: api[site][data.api] };
  }
  const route = Object.keys(api[site]).find(key => url.includes(key));
  assert.ok(route, site + ' unexpected endpoint');
  return JSON.parse(JSON.stringify(api[site][route]), (_, v) => v === 'wrapped' ? wrapped : v);
}

function load(site, source, manifest, handler = respond) {
  const calls = [];
  const storage = new Map();
  async function request(url, body, options) {
    calls.push({ url, body, options });
    const value = handler(site, url, body);
    if (typeof value === 'number') return { status: value, body: '' };
    return { status: 200, body: typeof value === 'string' ? value : JSON.stringify(value) };
  }
  const host = { cadence: {
    source: { baseUrl: manifest.baseUrl }, prefs: { get: async key => prefs[key] },
    storage: { get: async key => storage.get(key), set: async (k, v) => storage.set(k, v) },
    html: htmlPool(body => documentFor(site, body)),
    crypto: { ...crypto, sha512, hmacSha512: (text, key) => createHmac('sha512', key).update(text).digest('hex'),
      rsaEncrypt({ publicKeyBase64, padding, plaintext }) {
        assert.equal(padding, 'pkcs1');
        assert.equal(publicKeyBase64, prefs.publicKey);
        return publicEncrypt({ key: publicKey, padding: constants.RSA_PKCS1_PADDING }, Buffer.from(plaintext)).toString('base64');
      } },
    error(code, message) { throw Object.assign(Error(message), { cadenceCode: code }); },
    http: { get: (url, options) => request(url, undefined, options), post: request },
  } };
  runInNewContext(source, host, { codeGeneration: { strings: false, wasm: false } });
  return { host, calls };
}

const ids = new Set();
const dir = new URL('../sources/', import.meta.url);
for (const file of readdirSync(dir).filter(name => /^b2-.*\.js$/.test(name))) {
  const site = file.slice(3, -3);
  const { manifest, install } = await import(new URL(file, dir));
  const source = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n(' + install.toString() + ')();';
  test(site, async () => {
    const { id, lang } = verifyPlugin(source);
    assert.match(lang, /^zh(?:-Hans|-Hant)?$/);
    assert.equal(id, 'kei.' + lang.toLowerCase() + '.' + site);
    assert.ok(!ids.has(id));
    ids.add(id);
    assert.equal(manifest.nsfw, ['wnacg', 'yiqiqimanhua', 'yibenmanhua'].includes(site));
    assert.doesNotMatch(source, /\beval\s*\(|new\s+Function\b/);
    const { host, calls } = load(site, source, manifest);
    const popular = await host.getPopular(1);
    const search = await host.search('漫画', 1);
    assert.equal(popular.items[0].title, title);
    const id1 = popular.items[0].mediaId;
    assert.equal(search.items[0].mediaId, id1);
    const detail = await host.getDetail(id1);
    assert.equal(detail.title, title);
    const chapter = detail.chapters[0].chapter_id;
    for (const c of detail.chapters.filter(c => c.chapter_id.startsWith('locked:'))) {
      const before = calls.length;
      await assert.rejects(host.getChapterPages(id1, c.chapter_id), { cadenceCode: 'lockedChapter' });
      assert.equal(calls.length, before);
    }
    if (site === 'bookwalkertw') {
      assert.match(detail.chapters[0].title, /可试阅/);
      const serial = load(site, source, manifest, (_, url) => url.includes('/serial/next/')
        ? { data: [{ product_id: 2, is_preview: 1, product_name: title }], last_page: 1 } : 'serial');
      const key = 'k1:' + Buffer.from('/search?series=1').toString('base64url');
      const result = await serial.host.getDetail(key);
      assert.match(result.chapters[0].title, /可试阅/);
      await assert.rejects(serial.host.getChapterPages(key, result.chapters[0].chapter_id), {
        cadenceCode: 'lockedChapter', message: '受商业 DRM 保护，请在内置浏览器中打开官方站点阅读',
      });
      assert.equal(serial.calls.length, 2);
      return;
    }
    if (site === 'tencentcomics') {
      const paid = load(site, source, manifest, () => 'paid');
      const result = await paid.host.getDetail(id1);
      await assert.rejects(paid.host.getChapterPages(id1, result.chapters[0].chapter_id), { cadenceCode: 'lockedChapter' });
      assert.equal(paid.calls.length, 1);
    }
    const { pages } = await host.getChapterPages(id1, chapter);
    assert.equal(pages.length, 1);
    assert.equal(!!pages[0].lazy, manifest.capabilities.includes('lazyPages'));
    if (site === 'bilibilimanga') assert.ok(!calls.some(call => call.url.includes('ImageToken')));
    const page = pages[0].lazy ? await host.resolvePageUrl(id1, chapter, pages[0].pageToken) : pages[0];
    assert.match(page.url, /^https:\/\//);
    if (['hikarinagi', 'hanabimanga', 'creativecomic', 'mojoin'].includes(site)) validateImageTransform(page.imageTransform);
    if (site === 'hikarinagi') {
      assert.equal(page.requestMethod, 'POST');
      const bytes = Buffer.from(JSON.parse(page.requestBody).p, 'base64url');
      assert.equal(bytes.length, 64);
      assert.equal(page.imageTransform.key, bytes.subarray(0, 32).map((v, i) => v ^ bytes[i + 32]).toString('base64'));
      assert.equal(page.imageTransform.prependedIvLength, 12);
      assert.equal(page.imageTransform.aad, 'manga:page:1:2:3');
    }
    if (site === 'hanabimanga') {
      assert.deepEqual([...page.imageTransform.mapping], [9, 7, 19, 3, 11, 13, 17, 15, 4, 14, 2, 6, 1, 16, 12, 8, 0, 5, 18, 10]);
    }
    if (site === 'mojoin' || site === 'creativecomic') {
      assert.equal(page.imageTransform.outputFormat, 'dataUri');
      assert.equal(page.imageTransform.key, '01'.repeat(32));
    }
    if (site === 'bilibilimanga') assert.deepEqual(JSON.parse(calls.at(-1).body.urls), ['/free@1100w.avif']);
    if (site === 'manmanapp') {
      const authenticated = load(site, source, manifest, (_, url, body) => {
        assert.equal(decodeManman(body).token, 'fixture');
        return { code: 401, msg: '登录失效' };
      });
      authenticated.host.cadence.prefs.get = async () => 'fixture';
      await assert.rejects(authenticated.host.getPopular(), { cadenceCode: 'loginRequired' });
    }
    if (site === 'wnacg') {
      host.cadence.prefs.get = async () => title;
      assert.equal((await host.search('漫画')).items.length, 0);
    }
    if (site === 'comicabc' || site === 'tencentcomics') {
      const dynamic = load(site, source, manifest, (slug, url, body) => {
        if (url.includes(html[slug].chapter)) return "var DATA = 'AA=='; window['nonce'] = arbitraryCall();</script>";
        return respond(slug, url, body);
      });
      await assert.rejects(dynamic.host.getChapterPages(id1, chapter), { cadenceCode: 'challengeRequired' });
    }
    if (site === 'noyacg') assert.match(page.url, /\/1\/2\/1.webp$/);
    if (site === 'xipimanhua') assert.match(page.url, /hip-cf-s1/);
    if (site === 'bilimanga') await assert.rejects(load(site, source, manifest, () => 'captcha').host.search('漫画'), { cadenceCode: 'challengeRequired' });
    for (const [status, cadenceCode] of [[401, 'loginRequired'], [403, 'challengeRequired']])
      await assert.rejects(load(site, source, manifest, () => status).host.getPopular(1), { cadenceCode });
  });
}
test('28 independent Chinese IDs', () => {
  assert.equal(ids.size, 28);
  assert.deepEqual([...ids].map(id => id.split('.').slice(2).join('.')).sort(), [...Object.keys(api), ...Object.keys(html)].sort());
});
