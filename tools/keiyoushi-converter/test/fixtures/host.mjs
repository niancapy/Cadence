import assert from 'node:assert/strict';
import { runInNewContext } from 'node:vm';

import { createHash, createHmac, createCipheriv, createDecipheriv, pbkdf2Sync } from 'node:crypto';
import { gunzipSync, inflateRawSync } from 'node:zlib';

function bytes(value, encoding = 'utf8', max = 2097152) {
  if (typeof value !== 'string' || !['utf8', 'hex', 'base64', 'base64url'].includes(encoding) ||
      (encoding === 'hex' && (value.length % 2 || /[^a-f0-9]/i.test(value))) ||
      (encoding.startsWith('base64') && (!/^[\w+/-]*={0,2}$/.test(value) || value.length % 4 === 1))) throw Error('Invalid encoding');
  const result = Buffer.from(value, encoding);
  if (result.length > max) throw Error('Input too large');
  return result;
}

function output(data, encoding = 'utf8') {
  if (encoding === 'utf8') return new TextDecoder('utf8', { fatal: true }).decode(data);
  if (encoding !== 'base64' && encoding !== 'hex') throw Error('Invalid output encoding');
  return data.toString(encoding);
}

function aes(opts, encrypt) {
  const { cipher, keyEncoding, ivEncoding, padding, tag, aad } = opts;
  const key = bytes(opts.key, keyEncoding);
  const iv = cipher === 'ECB' ? null : bytes(opts.iv, ivEncoding);
  if (!['CBC', 'ECB', 'GCM', 'CTR'].includes(cipher) || ![16, 24, 32].includes(key.length) ||
      (iv && iv.length !== (cipher === 'GCM' ? 12 : 16)) || ![undefined, 'pkcs7', 'none'].includes(padding)) throw Error('Invalid AES options');
  const mode = 'aes-' + key.length * 8 + '-' + cipher.toLowerCase();
  const transform = encrypt ? createCipheriv(mode, key, iv) : createDecipheriv(mode, key, iv);
  transform.setAutoPadding(padding !== 'none');
  let data = bytes(encrypt ? opts.plaintext : opts.ciphertext, opts.inputEncoding || (encrypt ? 'utf8' : 'base64'));
  if (cipher === 'GCM') {
    if (aad) transform.setAAD(bytes(aad));
    if (!encrypt) {
      const authTag = tag ? bytes(tag, opts.inputEncoding || 'base64') : data.subarray(-16);
      if (authTag.length !== 16) throw Error('Invalid tag');
      transform.setAuthTag(authTag);
      if (!tag) data = data.subarray(0, -16);
    }
  }
  const chunks = [transform.update(data), transform.final()];
  if (encrypt && cipher === 'GCM') chunks.push(transform.getAuthTag());
  return output(Buffer.concat(chunks), opts.outputEncoding || (encrypt ? 'base64' : 'utf8'));
}

export const crypto = {
  md5: async value => createHash('md5').update(bytes(value)).digest('hex'),
  sha1: async value => createHash('sha1').update(bytes(value)).digest('hex'),
  sha256: async value => createHash('sha256').update(bytes(value)).digest('hex'),
  hmacSha1: async (key, value) => createHmac('sha1', bytes(key)).update(bytes(value)).digest('hex'),
  hmacSha256: async (key, value) => createHmac('sha256', bytes(key)).update(bytes(value)).digest('hex'),
  hexEncode: async value => bytes(value).toString('hex'),
  hexDecode: async value => output(bytes(value, 'hex')),
  base64Encode: async value => bytes(value).toString('base64'),
  aesDecrypt: async opts => aes(opts, false),
  aesEncrypt: async opts => aes(opts, true),
  async pbkdf2({ password, salt, saltEncoding, iterations, keyLength, hash = 'sha256' }) {
    if (!Number.isInteger(iterations) || iterations < 1 || iterations > 200000 || !Number.isInteger(keyLength) ||
        keyLength < 1 || keyLength > 64 || !['sha256', 'sha1'].includes(hash)) throw Error('Invalid PBKDF2 options');
    return pbkdf2Sync(bytes(password), bytes(salt, saltEncoding, 1024), iterations, keyLength, hash).toString('hex');
  },
  async xorBytes({ data, dataEncoding = 'base64', key, keyEncoding, outputEncoding }) {
    const raw = bytes(data, dataEncoding);
    const mask = bytes(key, keyEncoding);
    if (!mask.length) throw Error('Empty XOR key');
    return output(raw.map((byte, i) => byte ^ mask[i % mask.length]), outputEncoding);
  },
  async gunzip({ data, inputEncoding = 'base64', rawDeflate, outputEncoding }) {
    const unzip = rawDeflate ? inflateRawSync : gunzipSync;
    return output(unzip(bytes(data, inputEncoding), { maxOutputLength: 4194304 }), outputEncoding);
  },
  base64UrlEncode: value => Buffer.from(value).toString('base64url'),
  base64UrlDecode: value => Buffer.from(value, 'base64url').toString('utf8'),
  base64Decode: value => Buffer.from(value, 'base64').toString('utf8'),
};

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

export async function exercise(script, respond, documents = {}, keyword = '龙 & sky', expectedPages) {
  const calls = [];
  async function request(url, options, body) {
    calls.push({ url, options, body });
    const data = await respond(new URL(url), body);
    return { status: 200, url, body: typeof data === 'string' ? data : JSON.stringify(data) };
  }
  const host = { cadence: {
    crypto, html: { parse: async key => documents[key] },
    http: { get: request, post: (url, body, options) => request(url, options, body) },
  } };
  runInNewContext(script, host, { timeout: 500, contextCodeGeneration: { strings: false, wasm: false } });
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
  await assert.rejects(host.getDetail('k1:' + crypto.base64UrlEncode('//evil.test/')));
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
