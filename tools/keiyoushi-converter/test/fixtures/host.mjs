import assert from 'node:assert/strict';
import { runInNewContext } from 'node:vm';

export const crypto = {
  base64UrlEncode: value => Buffer.from(value).toString('base64url'),
  base64UrlDecode: value => Buffer.from(value, 'base64url').toString('utf8'),
  base64Decode: value => Buffer.from(value, 'base64').toString('utf8'),
};

// Fixture DOM snapshots are keyed by the exact selectors requested through cadence.html.
function node(markup, base, children = {}) {
  const attrs = Object.fromEntries([...markup.matchAll(/\b([\w-]+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
  return {
    tag: markup.match(/^<(\w+)/)[1],
    text: () => markup.replace(/<[^>]*>/g, ''), data: () => markup,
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

export async function exercise(script, respond, documents = {}) {
  const calls = [];
  async function request(url, options, body) {
    calls.push({ url, options, body });
    const data = respond(new URL(url), body);
    return { status: 200, url, body: typeof data === 'string' ? data : JSON.stringify(data) };
  }
  const host = { cadence: {
    crypto, html: { parse: async key => documents[key] },
    http: { get: request, post: (url, body, options) => request(url, options, body) },
  } };
  runInNewContext(script, host, { timeout: 500 });
  const popular = await host.getPopular();
  const search = await host.search('龙 & sky', 2);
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
    assert.match(page.url, new RegExp('/' + (i + 1) + '\\.jpg$'));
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
