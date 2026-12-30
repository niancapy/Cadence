import assert from 'node:assert/strict';
import { runInNewContext } from 'node:vm';

import { createHash, createHmac, createCipheriv, createDecipheriv, pbkdf2Sync } from 'node:crypto';
import { gunzipSync, inflateRawSync } from 'node:zlib';

function bytes(value, encoding = 'utf8', max = 2097152) {
  if (typeof value !== 'string' || !['utf8', 'hex', 'base64'].includes(encoding) ||
      (encoding === 'hex' && (value.length % 2 || /[^a-f0-9]/i.test(value))) ||
      (encoding === 'base64' && !/^[A-Za-z0-9+/]*={0,2}$/.test(value))) throw Error('Invalid encoding');
  const result = Buffer.from(value, encoding);
  if (encoding === 'base64' && value !== result.toString('base64')) throw Error('Invalid base64');
  if (result.length > max) throw Error('Input too large');
  return result;
}

function output(data, encoding = 'utf8') {
  if (encoding === 'utf8') return new TextDecoder('utf8', { fatal: true }).decode(data);
  if (encoding !== 'base64' && encoding !== 'hex') throw Error('Invalid output encoding');
  return data.toString(encoding);
}

function aes(opts, encrypt) {
  const { cipher, keyEncoding, ivEncoding, tag, aad, inputEncoding = encrypt ? 'utf8' : 'base64',
    outputEncoding = encrypt ? 'base64' : 'utf8' } = opts;
  const blocks = cipher === 'CBC' || cipher === 'ECB';
  const { padding = blocks ? 'pkcs7' : 'none' } = opts;
  const key = bytes(opts.key, keyEncoding, 32);
  const iv = cipher === 'ECB' ? null : bytes(opts.iv, ivEncoding);
  if (!['CBC', 'ECB', 'GCM', 'CTR'].includes(cipher) || ![16, 24, 32].includes(key.length) ||
      (iv && iv.length !== (cipher === 'GCM' ? 12 : 16)) ||
      (cipher === 'ECB' && ('iv' in opts || 'ivEncoding' in opts)) ||
      (padding !== 'none' && !(blocks && padding === 'pkcs7')) ||
      ('tag' in opts && (cipher !== 'GCM' || encrypt)) || ('aad' in opts && cipher !== 'GCM') ||
      !['base64', 'hex'].includes(encrypt ? outputEncoding : inputEncoding)) throw Error('Invalid AES options');
  const mode = 'aes-' + key.length * 8 + '-' + cipher.toLowerCase();
  const transform = encrypt ? createCipheriv(mode, key, iv) : createDecipheriv(mode, key, iv);
  transform.setAutoPadding(padding !== 'none');
  const appended = cipher === 'GCM' && !encrypt && !('tag' in opts);
  let data = bytes(encrypt ? opts.plaintext : opts.ciphertext, inputEncoding, appended ? 2097168 : 2097152);
  if (cipher === 'GCM') {
    if ('aad' in opts) transform.setAAD(bytes(aad, inputEncoding));
    if (!encrypt) {
      const authTag = appended ? data.subarray(-16) : bytes(tag, inputEncoding, 16);
      if (authTag.length !== 16) throw Error('Invalid tag');
      transform.setAuthTag(authTag);
      if (appended) data = data.subarray(0, -16);
    }
  }
  const chunks = [transform.update(data), transform.final()];
  if (encrypt && cipher === 'GCM') chunks.push(transform.getAuthTag());
  return output(Buffer.concat(chunks), outputEncoding);
}

function decodeBase64(value, url = false) {
  const data = decodeURIComponent(value).replaceAll('-', '+').replaceAll('_', '/');
  const padded = url && !data.includes('=') ? data.padEnd(Math.ceil(data.length / 4) * 4, '=') : data;
  return output(bytes(padded, 'base64', Infinity));
}

const primitives = {
  md5: value => createHash('md5').update(bytes(value, 'utf8', Infinity)).digest('hex'),
  sha1: value => createHash('sha1').update(bytes(value)).digest('hex'),
  sha256: value => createHash('sha256').update(bytes(value, 'utf8', Infinity)).digest('hex'),
  hmacSha1: (key, value) => createHmac('sha1', bytes(key)).update(bytes(value)).digest('hex'),
  hmacSha256: (key, value) => createHmac('sha256', bytes(key, 'utf8', Infinity)).update(bytes(value, 'utf8', Infinity)).digest('hex'),
  hexEncode: value => bytes(value).toString('hex'),
  hexDecode: value => output(bytes(value, 'hex')),
  base64Encode: value => bytes(value, 'utf8', Infinity).toString('base64'),
  aesDecrypt: opts => aes(opts, false),
  aesEncrypt: opts => aes(opts, true),
  pbkdf2({ password, salt, saltEncoding, iterations, keyLength, hash = 'sha256' }) {
    if (!Number.isInteger(iterations) || iterations < 1 || iterations > 200000 || !Number.isInteger(keyLength) ||
        keyLength < 1 || keyLength > 64 || !['sha256', 'sha1'].includes(hash)) throw Error('Invalid PBKDF2 options');
    return pbkdf2Sync(bytes(password), bytes(salt, saltEncoding, 1024), iterations, keyLength, hash).toString('hex');
  },
  xorBytes({ data, dataEncoding = 'base64', key, keyEncoding, outputEncoding }) {
    const raw = bytes(data, dataEncoding);
    const mask = bytes(key, keyEncoding);
    if (!mask.length) throw Error('Empty XOR key');
    return output(raw.map((byte, i) => byte ^ mask[i % mask.length]), outputEncoding);
  },
  gunzip({ data, inputEncoding = 'base64', rawDeflate = false, outputEncoding = 'utf8' }) {
    if (typeof rawDeflate !== 'boolean' || !['base64', 'hex'].includes(inputEncoding) ||
        !['base64', 'utf8'].includes(outputEncoding)) throw Error('Invalid gunzip options');
    const unzip = rawDeflate ? inflateRawSync : gunzipSync;
    return output(unzip(bytes(data, inputEncoding), { maxOutputLength: 4194304 }), outputEncoding);
  },
  base64UrlEncode: value => bytes(value, 'utf8', Infinity).toString('base64url'),
  base64UrlDecode: value => decodeBase64(value, true),
  base64Decode: value => decodeBase64(value),
};

export const crypto = Object.fromEntries(Object.entries(primitives).map(([name, run]) => [
  name, async (...args) => {
    try {
      return await run(...args);
    } catch {
      throw Error('crypto.' + name + ' failed (FormatException)');
    }
  },
]));

// Fixture DOM snapshots are keyed by the exact selectors requested through cadence.html.
export function node(markup, base, children = {}) {
  const attrs = Object.fromEntries([...markup.matchAll(/\b([\w-]+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
  return {
    tag: markup.match(/^<(\w+)/)[1],
    text: () => markup.replace(/<[^>]*>/g, ''), data: () => markup.replace(/^<script[^>]*>|<\/script>$/g, ''),
    attr: key => attrs[key] || '', hasAttr: key => key in attrs,
    absUrl: key => attrs[key] ? new URL(attrs[key], base).href : '',
    select: async css => children[css] || [],
    selectFirst: async css => children[css]?.[0] || null,
  };
}

export function snapshots(base, selectors) {
  const link = node('<a href="/book/1">Story</a>', base);
  const cover = node('<img src="/cover.jpg">', base);
  const card = node('<article></article>', base, { [selectors.link]: [link], img: [cover] });
  const chapter = node('<a href="/reader/2?p=1">Chapter 2</a>', base);
  const img = n => node('<img ' + selectors.attr + '="https://img.example/' + n + '.jpg">', base);
  return {
    list: node('<main></main>', base, { [selectors.items]: [card], [selectors.search || selectors.items]: [card] }),
    detail: node('<main></main>', base, {
      [selectors.title]: [node('<h1>Story</h1>', base)],
      [selectors.chapters]: [chapter, chapter],
    }),
    reader: node('<main></main>', base, { [selectors.pages]: [img(1), img(2)] }),
  };
}

// PluginHtml expires queries on a document and its descendants after eight newer parses.
export function htmlPool(resolve) {
  let serial = 0;
  return {
    async parse(key) {
      const document = resolve(key);
      const id = ++serial;
      function snapshot(element) {
        return {
          ...element,
          async select(css) {
            if (serial - id >= 8) throw Error('Expired document');
            return (await element.select(css)).map(snapshot);
          },
          async selectFirst(css) {
            if (serial - id >= 8) throw Error('Expired document');
            const child = await element.selectFirst(css);
            return child && snapshot(child);
          },
        };
      }
      return snapshot(document);
    },
  };
}

export function fixtureHost(script, respond, documents = {}, archiveFixtures) {
  const calls = [];
  async function request(url, options, body) {
    if (options?.bodyEncoding === 'base64') bytes(body, 'base64');
    calls.push({ url, options, body });
    const data = await respond(new URL(url), body, options);
    if (options?.responseType === 'base64') {
      const response = data?.status ? data : { status: 200, body: data };
      const raw = response.body;
      const buffer = response.bodyEncoding === 'base64' ? bytes(raw, 'base64', 8 * 1024 * 1024) :
        Buffer.from(typeof raw === 'string' || raw instanceof Uint8Array ? raw : JSON.stringify(raw));
      return { url, headers: {}, ...response, body: buffer.toString('base64'), bodyEncoding: 'base64', byteLength: buffer.length };
    }
    if (data?.status && typeof data.body === 'string') return { url, ...data };
    return { status: 200, url, body: typeof data === 'string' ? data : JSON.stringify(data) };
  }
  const host = { cadence: {
    crypto, html: htmlPool(key => documents[key]), storage: { get: async () => false },
    http: { get: request, post: (url, body, options) => request(url, options, body),
      getBytes: (url, options) => request(url, { ...options, method: 'GET', responseType: 'base64' }),
      postBytes: (url, body, options) => request(url, { ...options, method: 'POST', responseType: 'base64' }, body),
      request: ({ url, body, ...options }) => request(url, options, body) },
    archive: { listZipEntries: async opts => archiveFixtures ? archiveFixtures(opts) : respond(new URL(opts.url), undefined, opts) },
  } };
  runInNewContext(script, host, { timeout: 500, contextCodeGeneration: { strings: false, wasm: false } });
  return { host, calls };
}

export async function exercise(script, respond, documents = {}, keyword = '龙 & sky', expectedPages) {
  const { host, calls } = fixtureHost(script, respond, documents);
  const popular = await host.getPopular();
  const search = await host.search(keyword, 2);
  assert.equal(popular.items.length, 1);
  assert.equal(typeof search.hasNextPage, 'boolean');
  const id = search.items[0].mediaId;
  assert.match(id, /^k1:[\w-]+$/);
  assert.equal(id, popular.items[0].mediaId);
  assert.equal(search.items[0].title, 'Story');
  const detail = await host.getDetail(id);
  assert.equal(detail.title, 'Story');
  assert.equal(detail.chapters.length, 1);
  const chapter = detail.chapters[0];
  assert.equal(chapter.index, 0);
  assert.match(chapter.chapter_id, /^k1:[\w-]+$/);
  const { pages } = await host.getChapterPages(id, chapter.chapter_id);
  assert.equal(pages.length, 2);
  assert.notEqual(pages[0].httpHeaders, pages[1].httpHeaders);
  for (const [i, page] of pages.entries()) {
    assert.equal(page.index, i);
    if (expectedPages) assert.equal(page.url, expectedPages[i]);
    else assert.match(page.url, new RegExp('/' + (i + 1) + '\\.jpg$'));
    assert.ok(Object.keys(page.httpHeaders).length);
  }
  await assert.rejects(host.getDetail('k1:' + await crypto.base64UrlEncode('//evil.test/')));
  return { calls, pages, host };
}

export const scenarios = {
  mccms: {
    items: '.common-comic-item', link: '.comic__title a', title: '.de-info__box .comic-title',
    chapters: '.chapter__list-box > li', pages: 'img[data-original]', attr: 'data-original',
  },
  madara: {
    items: 'div.page-item-detail, .manga__item, .c-tabs-item__content', link: '.post-title a',
    title: 'div.post-title h3, div.post-title h1, #manga-title > h1', chapters: 'li.wp-manga-chapter',
    pages: '.page-break img, li.blocks-gallery-item img, .reading-content img', attr: 'data-src',
  },
  mangathemesia: {
    items: '.utao .uta .imgu, .listupd .bs .bsx, .listo .bs .bsx', link: 'a[href]',
    title: '.entry-title, .ts-breadcrumb li:last-child span', chapters: 'div.bxcl li, div.cl li, #chapterlist li, li .chbox',
    pages: 'div#readerarea img', attr: 'src',
  },
  parsed: {
    items: 'article', search: 'article.hit', link: 'a.title', title: 'h1, meta[property="og:title"]',
    chapters: '.chapter', pages: 'img.page', attr: 'data-file',
  },
};

export function documentsFor(url) {
  if (url.pathname === '/book/1') return 'detail';
  if (url.pathname === '/reader/2') return 'reader';
  return 'list';
}

export function dexResponse(url) {
  const data = { id: 'book', relationships: [], attributes: { title: { en: 'Story' }, description: { en: 'Desc' } } };
  if (url.pathname === '/manga') return { data: [data], offset: 0, limit: 32, total: 1 };
  if (url.pathname === '/manga/book') return { data };
  if (url.pathname === '/manga/book/feed') return { data: [{ id: '2', attributes: { pages: 2, chapter: '2' } }], total: 1 };
  assert.equal(url.pathname, '/at-home/server/2');
  return { baseUrl: 'https://img.example', chapter: { hash: 'hash', data: ['1.jpg', '2.jpg'] } };
}
