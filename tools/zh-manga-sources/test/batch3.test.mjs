import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { globSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildRepo } from '../../keiyoushi-converter/cli.mjs';
import { parseIndexPb } from '../../keiyoushi-converter/lib/index-pb.mjs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { verifyPlugin, validateImageTransform } from '../../keiyoushi-converter/lib/verifier.mjs';

const fixture = JSON.parse(readFileSync(new URL('../fixtures/b3-responses.json', import.meta.url)));
const sources = new Map();
for (const file of globSync('b3-*.js', { cwd: new URL('../sources/', import.meta.url) })) {
  const { manifest, install } = await import('../sources/' + file);
  const script = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n(' + install.toString() + ')();\n';
  const entry = verifyPlugin(script);
  assert.match(entry.lang, /^zh(?:-|$)/i);
  assert.equal(entry.id.split('.')[1], entry.lang.toLowerCase());
  assert.equal(entry.nsfw, entry.contentWarning === 'nsfw');
  assert(!sources.has(entry.id), entry.id);
  sources.set(entry.id, { entry, script });
}

const handwritten = new Set(sources.keys());
for (const file of globSync('b4-{mangamillion-*,pandachaika}.js', { cwd: new URL('../sources/', import.meta.url) })) {
  const { manifest } = await import('../sources/' + file);
  handwritten.add(manifest.id);
}

test('33 handwritten src/all variants with no binary host gaps', () => {
  assert.equal(sources.size, 29);
  assert.equal(handwritten.size, 33);
  assert.deepEqual(fixture.hostLimited, {});
});

const { CADENCE_ZH_UPSTREAM: root, CADENCE_ZH_INDEX_PB: indexPb } = process.env;
if (root && indexPb) {
  test('cover all 61 Chinese src/all variants', t => {
    const out = mkdtempSync(join(tmpdir(), 'cadence-b3-'));
    t.after(() => rmSync(out, { recursive: true, force: true }));
    const index = parseIndexPb(readFileSync(indexPb));
    const { rows } = buildRepo({ root, index, out, commit: 'offline', zhOnly: true });
    assert.equal(rows.length, 157);
    assert.ok(rows.every(row => /^zh(?:-|$)/i.test(row.lang)));
    const all = rows.filter(row => row.dir.startsWith('src/all/'));
    assert.equal(all.length, 61);
    const covered = new Set();
    const limited = [];
    for (const row of all) {
      const id = row.id || 'kei.' + row.lang.toLowerCase() + '.' + row.dir.slice(8) + '.' + row.sourceId;
      const kind = handwritten.has(id) ? 'handwritten' : row.status === 'passed' ? 'automatic' : 'host limited';
      t.diagnostic(id + ' ' + kind);
      if (kind === 'host limited') limited.push(row.sourceId);
      else covered.add(id);
    }
    assert.deepEqual(limited.sort(), Object.keys(fixture.hostLimited).sort());
    assert.equal(covered.size, 61);
    for (const id of handwritten) assert.ok(covered.has(id), id);
  });
}

const crypto = {
  base64UrlEncode: value => Buffer.from(value).toString('base64url'),
  base64UrlDecode: value => Buffer.from(value, 'base64url').toString(),
  base64Decode: value => Buffer.from(value, 'base64').toString(),
  sha256: value => createHash('sha256').update(value).digest('hex'),
};
const failure = code => error => error.code === code;
const img = 'https://img.example/1.jpg';
function element(text, attrs = {}, children = {}) {
  return {
    text: () => text, data: () => text,
    attr: key => attrs[key] || '', absUrl: key => attrs[key] || '',
    select: selector => [children[selector] || []].flat(),
    selectFirst: selector => [children[selector] || []].flat()[0] || null,
  };
}

function host(source, responses, prefs = {}) {
  const requests = [];
  async function request(url, options, body) {
    requests.push({ url, options, body });
    assert.ok(responses.length, 'Unexpected request ' + url);
    const next = responses.shift();
    return { url, status: next.statusCode ?? 200, body: typeof next === 'string' ? next : JSON.stringify(next) };
  }
  const documents = new Map();
  const context = { Date: { now: () => context.now }, now: 0, cadence: {
    source: { baseUrl: source.entry.baseUrl }, crypto: { ...crypto },
    error: (code, message) => Object.assign(Error(message || code), { code }),
    prefs: { get: key => prefs[key] },
    html: { parse: body => documents.get(body) },
    http: { get: request, post: (url, body, options) => request(url, options, body) },
  } };
  runInNewContext(source.script, context);
  return Object.assign(context, { requests, documents });
}

for (const [id, source] of sources) {
  const slug = id.split('.')[2];
  const base = source.entry.baseUrl;
  test(id, async () => {
    const responses = [];
    const prefs = { dataSaver: true, showLocked: true, original: false };
    const app = host(source, responses, prefs);
    const { requests, documents } = app;
    function doc(name, selectors) {
      documents.set(name, element('', {}, selectors));
      responses.push(name);
    }
    const image = element('', { src: img, 'data-src': img, content: img });
    const title = element('漫画');
    const link = path => element('漫画', { href: base + path });
    const key = path => 'k1:' + crypto.base64UrlEncode(path);
    if (slug === 'mangadex') {
      const data = fixture.mangadex;
      responses.push({ data: [data], total: 1, limit: 32, offset: 0 }, { data },
        { data: [{ id: 'def', attributes: { pages: 1, chapter: '1' } }], total: 1 });
      const [book] = (await app.search('漫画')).items;
      assert.equal(book.title, id.includes('hans') ? '简体' : '繁體');
      assert.match(requests[0].url, /^https:\/\/api\.mangadex\.org\/manga\?/);
      assert.equal(requests[0].options.headers.Accept, 'application/json');
      const [ch] = (await app.getDetail(key('/manga/abc'))).chapters;
      for (const hash of ['first', 'renewed']) {
        responses.push({ baseUrl: 'https://img.example', chapter: { hash, data: ['1.jpg'], dataSaver: ['2.jpg'] } });
      }
      const [page] = (await app.getChapterPages(book.mediaId, ch.chapter_id)).pages;
      const resolve = () => app.resolvePageUrl(book.mediaId, ch.chapter_id, page.pageToken);
      assert.equal((await resolve()).url, 'https://img.example/data-saver/first/2.jpg');
      app.now = 300000;
      assert.equal((await resolve()).url, 'https://img.example/data-saver/renewed/2.jpg');
    } else if (slug === 'globalcomix') {
      const { manga, releases, page } = fixture.globalcomix;
      responses.push({ payload: { results: [manga], pagination: { total_pages: 1 } } },
        { payload: { results: manga } }, { payload: { results: releases } },
        { payload: { results: { page_objects: [page] } } });
      const [book] = (await app.getPopular()).items;
      assert.equal(book.mediaId, '42');
      const [free, locked] = (await app.getDetail(book.mediaId)).chapters;
      await assert.rejects(app.getChapterPages('42', locked.chapter_id), failure('lockedChapter'));
      assert.equal((await app.getChapterPages('42', free.chapter_id)).pages[0].url, page.mobile_image_url);
      for (const { options: { headers } } of requests) {
        assert.equal(headers['x-gc-identmode'], 'cookie');
        assert.ok(headers['x-gc-client']);
      }
      responses.push({ payload: { results: { page_objects: [{ ...page, is_page_paid: true }] } } });
      await assert.rejects(app.getChapterPages('42', 'one'), failure('lockedChapter'));
    } else if (slug === 'namicomi') {
      const data = fixture.namicomi;
      responses.push({ data: [data], total: 1 }, { data }, { data: [{ id: '1', attributes: { name: '漫画' } }], total: 1 },
        { data: { attributes: { map: { 1: true } } } },
        { data: { baseUrl: 'https://img.example', hash: 'h', low: [{ filename: '1.jpg' }] } });
      const [book] = (await app.search('漫画')).items;
      const [chapter] = (await app.getDetail(book.mediaId)).chapters;
      assert.equal((await app.getChapterPages(book.mediaId, chapter.chapter_id)).pages[0].url, 'https://img.example/chapter/1/h/low/1.jpg');
      responses.push({ statusCode: 401 }, 'cf-chl-');
      await assert.rejects(app.getPopular(), failure('loginRequired'));
      await assert.rejects(app.getPopular(), failure('challengeRequired'));
    } else if (slug === 'comicomoe') {
      const book = { id: '1', title: '漫画', coverUrl: img };
      responses.push({ items: [book], total: 1 }, book, [{ sourceId: 'public', readableChapterCount: 1 }],
        { items: [{ id: 'one', number: 1 }], total: 1 }, { token: 'fixture' }, fixture.comicomoe);
      const [item] = (await app.getPopular()).items;
      const [chapter] = (await app.getDetail(item.mediaId)).chapters;
      const [page] = (await app.getChapterPages(item.mediaId, chapter.chapter_id)).pages;
      assert.equal(page.url, base + '/img/one.jpg');
      assert.equal(validateImageTransform(page.imageTransform).type, 'stripMap');
      const read = () => app.getChapterPages(item.mediaId, chapter.chapter_id);
      const access = { token: 'fixture' };
      const direct = { browserSources: [{ readerSourceId: 'atsu', externalChapterId: 'm+1:c/2' }] };
      responses.push(access, { statusCode: 502 }, direct, { readChapter: { pages: [
        { number: 2, image: '/static/two.jpg' }, { number: 1, image: 'one.jpg' },
        { number: 3, image: 'https://cdn.atsu.moe/static/three.jpg' },
      ] } });
      const { pages } = await read();
      assert.equal(JSON.parse(requests.at(-2).body).proxyMethod, 'direct');
      assert.equal(requests.at(-1).url, 'https://atsu.moe/api/read/chapter?mangaId=m%2B1&chapterId=c%2F2');
      assert.deepEqual(Array.from(pages, p => [p.index, p.url, p.httpHeaders.Referer]), [
        [0, 'https://cdn.atsu.moe/static/one.jpg', 'https://atsu.moe/'],
        [1, 'https://cdn.atsu.moe/static/two.jpg', 'https://atsu.moe/'],
        [2, 'https://cdn.atsu.moe/static/three.jpg', 'https://atsu.moe/'],
      ]);
      for (const [response, code] of [
        [{ statusCode: 401 }, 'loginRequired'], [{ statusCode: 402 }, 'lockedChapter'],
        [{ statusCode: 403 }, 'lockedChapter'], [{ statusCode: 503, body: 'cf-chl-' }, 'challengeRequired'],
        ['null', 'parseError'], [{ pages: ['/img/one.jpg'], drmData: ['protected'] }, 'lockedChapter'],
      ]) {
        responses.push(access, response);
        await assert.rejects(read(), failure(code));
      }
      responses.push(access, { statusCode: 502 }, { browserSources: [] });
      await assert.rejects(read(), failure('networkError'));
      responses.push(access, { statusCode: 502 }, direct, { readChapter: { pages: [{ image: 'https://other.example/a' }] } });
      await assert.rejects(read(), failure('parseError'));
    } else if (slug === 'bomtoon') {
      const data = fixture.bomtoon;
      responses.push({ data: [1] }, { data: [data] }, { data }, { data }, { data });
      assert.equal((await app.getPopular()).items[0].title, data.title);
      assert.equal((await app.getDetail('book')).chapters.length, 2);
      await assert.rejects(app.getChapterPages('book', 'paid'), failure('lockedChapter'));
      await assert.rejects(app.getChapterPages('book', 'login'), failure('loginRequired'));
      responses.push({ data }, { data: { images: [{ imagePath: img }] } });
      assert.equal((await app.getChapterPages('book', 'free')).pages[0].url, img);
      const order = Array.from({ length: 16 }, (_, index) => (index + 1) % 16);
      app.cadence.crypto.aesDecrypt = options => {
        assert.equal(options.cipher, 'CBC');
        assert.equal(options.ciphertext, 'fixture');
        return JSON.stringify(order);
      };
      responses.push({ data }, { data: { isScramble: true, images: [{ imagePath: img, point: 'fixture', line: 'one' }] } },
        { data: 'offline-test-only' });
      const [page] = (await app.getChapterPages('book', 'free')).pages;
      assert.equal(validateImageTransform(page.imageTransform).mapping[0], 15);
    } else if (slug === 'pixiv') {
      const item = fixture.pixiv;
      responses.push({ body: { illusts: [item] } }, { body: item }, { body: [item] }, { statusCode: 401 });
      const [book] = (await app.search('漫画')).items;
      assert.equal((await app.getDetail(book.mediaId)).title, item.title);
      assert.equal((await app.getChapterPages('123', '123')).pages[0].url, item.urls.regular);
      await assert.rejects(app.getDetail('123'), failure('loginRequired'));
      prefs.authors = true;
      const pageProps = { userIds: [7], userData: { users: { 7: { name: '作者', imageBig: img } } } };
      doc('authors', { 'script#__NEXT_DATA__': element(JSON.stringify({ props: { pageProps } })) });
      responses.push({ body: { name: '作者', imageBig: img } }, { body: { illusts: [item] } }, { body: { illusts: [] } });
      const [author] = (await app.search('作者')).items;
      assert.equal((await app.getDetail(author.mediaId)).chapters[0].chapter_id, item.id);
    } else if (slug === 'luscious') {
      const item = fixture.luscious;
      responses.push({ data: { album: { list: { items: [item], info: { has_next_page: false } } } } },
        { data: { album: { get: item } } },
        { data: { picture: { list: { items: [{ url_to_original: img }], info: { total_items: 1 } } } } });
      const [book] = (await app.search('漫画')).items;
      assert.equal((await app.getDetail(book.mediaId)).title, item.title);
      assert.equal((await app.getChapterPages('42', '42')).pages[0].url, img);
      assert.equal(JSON.parse(requests[0].body).variables.input.filters[0].value, '+8');
    } else if (slug === 'coda') {
      const items = (await app.getPopular()).items;
      assert.equal(items.length, 16);
      assert.equal((await app.search(items[0].title)).items.length, 1);
      assert.equal((await app.getDetail('16')).chapters.length, 1);
      assert.equal((await app.getChapterPages('16', '16')).pages.at(-1).url, base + '/closed-assets/img/manga16_3_cn.jpg');
    } else if (slug === 'xkcd') {
      responses.push(fixture.xkcd);
      const [book] = (await app.search('漫画')).items;
      for (const name of ['detail', 'pages']) doc(name, { '#content > img:not([id])': element('', { src: img, title: '说明' }) });
      assert.equal((await app.getDetail(book.mediaId)).desc, '说明');
      assert.equal((await app.getChapterPages('1', '1')).pages[0].url, img);
    } else if (slug === 'cloudinsect') {
      const attr = 'data-' + source.entry.lang.toLowerCase();
      const row = element('', { style: 'url(/1.jpg)', href: base + '/one' }, { '.chapter-name': element('', { [attr]: '第一话' }) });
      const selectors = { '#site-title': element('', { [attr]: '漫画' }), 'a.chapter-row': row, 'nav.catalog a.chapter-row': row };
      doc('list', selectors);
      doc('detail', selectors);
      doc('pages', { 'main.comic': element('', {}, { 'img[src]': image }) });
      const [book] = (await app.search('漫画')).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      assert.equal((await app.getChapterPages(book.mediaId, ch.chapter_id)).pages[0].url, img);
    } else if (slug === 'dragonballmultiverse') {
      doc('list', { '#dbm-reads .dbm-read': element('', {}, { h3: title, a: link('/cn/book'), img: image }) });
      doc('detail', { title, '.cadrelect.chapter': element('', {}, { h4: title, 'a[href]': link('/cn/ch') }) });
      doc('pages', { '.pageslist a[href]': link('/cn/page') });
      doc('page', { '#balloonsimg': image });
      const [book] = (await app.getPopular()).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      const [page] = (await app.getChapterPages(book.mediaId, ch.chapter_id)).pages;
      assert.equal(page.lazy, true);
      assert.equal(requests.length, 3);
      assert.equal((await app.resolvePageUrl(book.mediaId, ch.chapter_id, page.pageToken)).url, img);
    } else if (slug === 'saymanhwa') {
      const prefix = id.includes('hans') ? '/zh-cn/' : '/zh-tw/';
      doc('list', { 'article.series-card': element('', {}, {
        '.series-card-body h2 a': link(prefix + 'series/book'), '.series-card-cover img, a img': image,
      }) });
      const chapter = locked => element('', { href: base + prefix + 'series/book/chapter-' + Number(locked) }, {
        '.chapter-mini-lock': locked ? title : [], '.series-chapter-number-text': title,
      });
      doc('detail', { h1: title, '.series-v72-cover img': image,
        '.series-v72-chapter-list > a.series-v72-chapter-row': [chapter(false), chapter(true)] });
      doc('pages', { '.reader-pages > img': image });
      const [book] = (await app.getPopular()).items;
      const [free, paid] = (await app.getDetail(book.mediaId)).chapters;
      await assert.rejects(app.getChapterPages(book.mediaId, paid.chapter_id), failure('lockedChapter'));
      assert.equal((await app.getChapterPages(book.mediaId, free.chapter_id)).pages[0].url, img);
      assert.equal(requests[0].url, base + prefix + 'popular?page=1');
    } else if (slug === 'webtoons') {
      doc('list', { '.webtoon_list li a, .challenge_lst li a': element('', {
        href: base + '/zh-hant/canvas/list?title_no=42',
      }, { '.title, .subj': title, img: image }) });
      doc('detail', { 'h1.subj, h3.subj': title, 'meta[property="og:image"]': image });
      responses.push(fixture.webtoons);
      doc('pages', { 'div#_imageList > img': element('', { 'data-url': img + '?type=q90&n=1' }) });
      const [book] = (await app.search('漫画')).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      assert.match(requests[2].url, /^https:\/\/m\.webtoons\.com\/api\/v1\/canvas\/42\/episodes/);
      assert.equal((await app.getChapterPages(book.mediaId, ch.chapter_id)).pages[0].url, img + '?n=1');
    } else if (slug === 'toomics') {
      const book = { title: '漫画', toon_idx: 42, image: { general_thumbnail: img } };
      responses.push({ searchResult: { hits: { hits: [{ _source: book }], total: { value: 1 } } } });
      const episode = element('', { onclick: 'location.href=', 'data-v': 'MQ==', 'data-c': 'Mg==', 'data-e': 'NDI=' });
      doc('detail', { 'li.normal_ep': element('', {}, { 'a.js-episode-link': episode, 'div.cell-title strong': title }),
        '#glo_contents section.relative:has(img[src*=thumb]) h2': title, 'meta[property="og:image"]': image });
      doc('recheck', { 'a.js-episode-link': episode });
      doc('pages', { 'div[id^=load_image_] img[data-src]': image });
      const [item] = (await app.search('漫画')).items;
      const [ch] = (await app.getDetail(item.mediaId)).chapters;
      assert.equal((await app.getChapterPages(item.mediaId, ch.chapter_id)).pages[0].url, img);
      doc('expired', { 'a.js-episode-link': element('', { 'data-v': 'MQ==' }) });
      await assert.rejects(app.getChapterPages(item.mediaId, '1'), failure('lockedChapter'));
    } else if (slug === 'toonlook') {
      doc('list', { '.manga-item': element('', {}, { 'img.mangora-flag--card[alt=中文]': image,
        'a.manga-item__link': link('/manhwa/book/'), 'img.manga-item__img-inner': image }) });
      doc('detail', { '.manga-titles h1': title, "img[src*='/img/cover/']": image,
        'a.chapter-item': element('', { 'data-langs': 'en zh', 'data-title-zh': '第一话', href: '/one/' }) });
      responses.push('chapterData = ' + JSON.stringify(fixture.toonlook) + ';');
      const [book] = (await app.getPopular()).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      const [page] = (await app.getChapterPages(book.mediaId, ch.chapter_id)).pages;
      assert.equal(page.imageTransform.seed, parseInt(crypto.sha256('fixture|500|zh/book/1/1.jpg').slice(0, 8), 16));
      assert.equal(page.imageTransform.prng, 'mulberry32');
    } else if (slug === 'akuma') {
      const meta = element('', { content: 'fixture' });
      doc('home', { 'head meta[name=csrf-token]': meta });
      doc('list', { '.post-loop li': element('', {}, { 'a[href*=/g/]': link('/g/42'), '.overlay-title': title, img: image }) });
      doc('detail', { '.entry-title': title });
      doc('rdr_ajx = "/reader"; img_prt = "https://img.example"', { 'head meta[name=csrf-token]': meta });
      responses.push(['1.jpg'], 'pow-challenge');
      const [book] = (await app.search('漫画')).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      assert.equal((await app.getChapterPages('42', ch.chapter_id)).pages[0].url, img);
      await assert.rejects(app.getPopular(), failure('challengeRequired'));
    } else if (slug === 'yaoime') {
      doc('list', { 'a.card-title': element('漫画', { href: '/series/42' }) });
      const stream = '1:' + JSON.stringify({ groups: fixture.yaoime });
      doc('self.__next_f.push([1,' + JSON.stringify(stream) + '])', {
        'script[type="application/ld+json"]': element(JSON.stringify([{ '@type': 'ComicSeries', name: '漫画', image: img }])),
      });
      const [book] = (await app.getPopular()).items;
      const chapters = (await app.getDetail(book.mediaId)).chapters;
      assert.equal(chapters.length, 1);
      await assert.rejects(app.getChapterPages('42', chapters[0].chapter_id), failure('lockedChapter'));
    } else {
      assert.ok(['dlsite', 'galleryepic'].includes(slug));
      if (slug === 'dlsite') {
        responses.push({ search_result: 'list' });
        documents.set('list', element('', {}, { '[data-list_item_product_id]': element('', { 'data-list_item_product_id': 'RJ42' },
          { '.work_name a[href]': title, img: image }) }));
        doc('detail', { '#work_name, title': title });
      } else {
        doc('list', { 'a[href^="/zh/cosplay/"]': element('', { href: '/zh/cosplay/42' }, { img: element('', { src: img, alt: '漫画' }) }) });
        doc('detail', { 'h1, title': title });
      }
      const [book] = (await app.search('漫画')).items;
      const [ch] = (await app.getDetail(book.mediaId)).chapters;
      await assert.rejects(app.getChapterPages(book.mediaId, ch.chapter_id),
        error => error.code === 'lockedChapter' && error.message === '受商业 DRM 保护，请在内置浏览器中打开官方站点阅读');
      assert.equal(requests.length, 2);
    }
    assert.equal(responses.length, 0);
  });
}
