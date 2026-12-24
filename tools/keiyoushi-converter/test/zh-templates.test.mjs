import assert from 'node:assert/strict';
import { createCipheriv, createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { Script } from 'node:vm';
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { render } from '../engines/runtime.mjs';
import { transpile } from '../engines/declarative-transpiler.mjs';
import { zhTemplate, zhTemplates, tryConvertZhTemplate } from '../engines/zh-templates/index.mjs';
import { verifyPlugin } from '../lib/verifier.mjs';
import { crypto, htmlPool } from './fixtures/host.mjs';

const schema = name => JSON.parse(readFileSync(new URL('../../../shared/protocol/' + name + '.json', import.meta.url)));
const manifestSchema = schema('extension-manifest.v2.schema');
const accepts = fixtureMatcher(schema('extension-index.v2.schema').$defs);
const plain = fixtureMatcher(schema('protocol.v1').$defs);
const title = '龙 & 海';
const keyword = encodeURIComponent(title);
const cover = 'https://img.test/c.jpg';
const pages = ['https://img.test/1.jpg', 'https://img.test/2.jpg'];
const key = 'fixture-key-1234';
const code = 'val PARAMS_KEY = "' + key + '".encodeToByteArray()\nconst val KEY = "' + key + '"\nconst val API_KEY = "' + key + '"';

function encrypt(value, iv) {
  const cipher = createCipheriv('aes-128-cbc', key, iv);
  return Buffer.concat([cipher.update(JSON.stringify(value)), cipher.final()]);
}

function params(value) {
  const iv = Buffer.from('ff008099de0544778899aabbccddeeff', 'hex');
  return "params = '" + Buffer.concat([iv, encrypt(value, iv)]).toString('base64').replaceAll('/', '\\/') + "'";
}

// Exact CSS snapshots follow the converter's host fixture. Reject unregistered document and HTTP routes.
function node(label = '', attrs = {}, children = {}) {
  return {
    text: () => label, ownText: () => label, data: () => label,
    attr: name => attrs[name] ?? '', hasAttr: name => Object.hasOwn(attrs, name),
    absUrl: name => attrs[name] ?? '',
    async select(css) { return [children[css] ?? []].flat(); },
    async selectFirst(css) { return (await this.select(css))[0] ?? null; },
  };
}
const doc = children => node('', {}, children);
const link = (href, name = title) => node(name, { href, title: name });
const img = node('', { src: cover });
const chapter = link('/chapter/2', '第二话');
const card = (selector, path, fields) => doc({ [selector]: link(path), img, ...fields });
const detail = (header, thumb, chapters, row = chapter) => doc({ [header]: node(title), [thumb]: img, [chapters]: row });
const fixtures = {};

function fixture(slug, base, routes, options = {}) {
  fixtures[slug] = { base: 'https://' + base, routes, images: pages, ...options };
}

const packed = (source, dictionary = "'x'.split('|')") => "function(p,a,c,k,e,d){}('" + source + "',62,1," + dictionary + ')';
const nuxt = (data, children) => doc({ ...children, script: node('window.__NUXT__=(function(a){return {data:[a]}}(' + JSON.stringify(data) + '));') });

for (const copy of [true, false]) {
  const api = copy ? 'https://api.copy4000.com/api/v3/' : 'https://api.manga2026.xyz/api/v3/';
  const rank = api + 'comics?' + (copy ? '' : 'free_type=1&') + 'ordering=';
  const comic = { name: title, path_word: 'story', cover, author: [{ name: '作者' }], brief: '<p>故事\n简介</p>' };
  const result = results => ({ code: 200, results });
  const listing = result({ offset: 30, total: 32, list: [comic] });
  const chapters = api + 'comic/story/group/default/chapters?limit=500&offset=';
  const iv = 'example-iv-12345';
  const cipher = encrypt(pages.map(url => ({ url })), iv).toString('hex');
  const reader = '/comic/story/chapter/2';
  fixture(copy ? 'kaobeimanhua' : 'relamanhua', copy ? 'www.mangacopy.com' : 'm.2024manga.com', {
    [rank + '-popular&limit=30&offset=30']: listing,
    [rank + '-datetime_updated&limit=30&offset=30']: listing,
    [api + 'search/comic?platform=1&q=' + keyword + '&q_type=&limit=30&offset=30']: listing,
    [api + 'comic2/story?platform=1']: result({ comic, groups: { default: { path_word: 'default' } } }),
    [chapters + '0']: result({ list: [{ name: '第一话', uuid: '1' }], total: 2 }),
    [chapters + '1']: result({ list: [{ name: '第二话', uuid: '2' }], total: 2 }),
    [copy ? reader : api + reader.slice(1) + '?platform=1']: copy
      ? "var cct = '" + key + "';var contentKey = '" + iv + cipher + "'"
      : result({ is_lock: false, chapter: { contents: pages.map(url => ({ url })) } }),
  }, { warning: 'mixed', chapters: 2, next: [true, true, true] });
}

const listing = { has_more: true, rows: [{ url: '/book/1', name: title, image: cover }] };
fixture('manwame', 'manwame.com', {
  '/category/order/views/page/2?format=json': listing,
  '/category/order/update/page/2?format=json': listing,
  ['/search?q=' + keyword + '&format=json&page=2']: listing,
  '/book/1': detail('.comic-profile h1', '.comic-profile .profile-cover img', '[data-chapter-list] a'),
  '/chapter/2': params({ chapter_images: pages }),
}, { warning: 'mixed', next: [true, true, true] });

const ruList = doc({ 'ul.rankList > li': card('a', '/news/1', { '.title': node(title) }), 'a[href$="/page/3"]': link('/page/3') });
fixture('rumanhuaunoriginal', 'm.rumanhua.org', {
  '/custom/top/page/2': ruList, '/custom/update/page/2': ruList, ['/index.php/search?key=' + keyword]: ruList,
  '/news/1': detail('.detailTop .info .title', '.detailTop img.cover', 'ul.chapterList a'),
  '/chapter/2': params({ images: ['/1.jpg', pages[1]] }),
}, { images: ['https://img1.baipiaoguai.org/1.jpg', pages[1]], next: [true, true, true] });

const api = 'https://v4api.zaimanhua.com/app/v1';
const book = { title, id: 1, cover };
fixture('zaimanhua', 'manhua.zaimanhua.com', {
  [api + '/comic/rank/list?tag_id=0&page=2']: { data: [{ ...book, comic_id: 1 }] },
  [api + '/comic/update/list/0/2']: { data: [book] },
  [api + '/search/index?source=0&size=20&keyword=' + keyword + '&page=2']: { data: { list: [book], total: 39 } },
  [api + '/comic/detail/1?_v=2.2.5']: headers => ({ data: { data: headers.Platform === 'pc' ? { isHideChapter: 1, canRead: true } : book } }),
  '/api/v1/comic2/comic/detail?id=1': { data: { data: { chapterList: [{ data: [{ chapter_id: 2, chapter_title: '2' }] }] } } },
  [api + '/comic/chapter/1/2?_v=2.2.5']: headers => {
    assert.equal(headers.Platform, 'h5');
    return { data: { data: { canRead: true, page_url_hd: pages } } };
  },
}, { next: [true, true, false] });

const komiicBook = { id: '1', title, imageUrl: cover, authors: [{ name: '作者' }] };
fixture('komiic', 'komiic.com', {
  '/api/query': (headers, body, step) => {
    assert.equal(headers['Content-Type'], 'application/json');
    const { query, operationName, variables } = JSON.parse(body);
    assert.ok(query.startsWith('query ' + operationName));
    if (step < 2) {
      assert.ok(query.includes(step ? 'recentUpdate' : 'hotComics'));
      assert.equal(variables.pagination.orderBy, step ? 'DATE_UPDATED' : 'MONTH_VIEWS');
      assert.equal(variables.pagination.offset, 30);
      return { data: { comics: [komiicBook] } };
    }
    if (step === 2) {
      assert.equal(variables.keyword, title);
      return { data: { searchComicsAndAuthors: { comics: [komiicBook] } } };
    }
    if (step === 3) {
      assert.equal(variables.comicId, '1');
      return { data: { comicById: komiicBook, chaptersByComicId: [{ id: '2', serial: '2', type: 'chapter' }] } };
    }
    assert.equal(variables.chapterId, '2');
    return { data: { imagesByChapterId: [{ kid: 'a' }, { kid: 'b' }] } };
  },
}, { warning: 'mixed', images: ['https://komiic.com/api/image/a', 'https://komiic.com/api/image/b'] });

const iqiyi = 'https://comic.iqiyi.com';
const iqBook = { title, comicId: 1, pic: cover };
fixture('iqiyi', 'bud.m.iqiyi.com', {
  [iqiyi + '/views/1.0/classify/popularity_list?type=1&pageSize=100&pageNo=1']: { data: { popularityList: [iqBook] } },
  [iqiyi + '/views/1.0/search?key=' + keyword + '&page_num=2']: { data: { docinfos: [{}, { albumDocInfo: { comics: { id: 1, title, image_url: cover } } }] } },
  [iqiyi + '/views/1.0/comicDetail?comicId=1']: { data: { ...iqBook, episodes: [{ comicId: 1, episodeId: 2, episodeTitle: '第二话', episodeOrder: 2 }] } },
  [iqiyi + '/read/pcw/1.0/read?episodeId=2']: { data: { authPass: 1, content: pages.map(imageUrl => ({ imageUrl })) } },
}, { lang: 'zh-Hans' });

const kanList = { data: { data: [{ comic_id: 1, comic_name: title, cover_img: 'http://img.test/c.jpg' }] } };
fixture('kanman', 'www.kanman.com', {
  '/sort/all.html': doc({ 'div.J_pages a': node('7') }),
  ...Object.fromEntries(['click', 'date'].flatMap(sort => [4, 6, 7].map(n =>
    ['/api/getsortlist/?orderby=' + sort + '&search_key=&page=' + n + '&size=48', { data: { data: [] } }]))),
  '/api/getsortlist/?orderby=click&search_key=&page=5&size=48': kanList,
  '/api/getsortlist/?orderby=date&search_key=&page=5&size=48': kanList,
  ['/api/getsortlist/?orderby=click&search_key=' + keyword + '&page=1&size=48']: kanList,
  ['/api/getsortlist/?orderby=click&search_key=' + keyword + '&page=2&size=48']: { data: { data: [] } },
  '/1/': detail('div.description h1.title', 'meta[property="og:image"]', '#j_chapter_list > li.item:not(.lock)',
    doc({ a: link('/1/2.html'), 'p.name': node('第二话') })),
  '/api/getchapterinfov2?comic_id=1&chapter_newid=2': headers => {
    assert.equal(headers.Referer, 'https://www.kanman.com/1/2.html');
    return { data: { current_chapter: { chapter_img_list: pages } } };
  },
});

const hData = [{ comics: 7, pages: 8 }, { media_id: 2, comic_source: 3, title: 4, num_pages: 6, tags: 10 },
  'abc', 'demo', { display: 5 }, title, 2, [1], { pages: 9 }, 3, []];
const hList = { nodes: [null, { data: hData }] };
fixture('hcomic', 'h-comic.com', {
  '/random/__data.json': hList, '/__data.json?page=2': hList, ['/__data.json?tag=&q=' + keyword + '&page=2']: hList,
  ['/comics/' + keyword.replaceAll('%20', '+') + '/1/__data.json']: hList,
}, { warning: 'nsfw', cover: 'https://h-comic.link/api/demo/abc', next: [true, true, true],
  images: ['https://h-comic.link/api/demo/abc/pages/1', 'https://h-comic.link/api/demo/abc/pages/2'] });

fixture('terrahistoricus', 'comic.hypergryph.com', {
  '/api/comic?topicKey=talos-ii-historicus': { data: [{ cid: '1', title, cover }] },
  '/api/recentUpdate?topicKey=talos-ii-historicus': { data: [{ comicCid: '1', title, coverUrl: cover }] },
  '/api/comic/1': { data: { ...book, authors: ['作者'], episodes: [{ cid: '2', title: '第二话', type: 1 }] } },
  '/api/comic/1/episode/2': { data: { pageInfos: [{}, {}] } },
  '/api/comic/1/episode/2/page?pageNum=1': { data: { url: pages[0] } },
  '/api/comic/1/episode/2/page?pageNum=2': { data: { url: pages[1] } },
});

const guiList = doc({ 'ul#contList > li': card('a.bcover', '/comic/1/'), 'span.current + a': link('/next') });
const guiData = { path: '/series/', files: ['1.jpg', '2.jpg'], sl: { e: 1234, m: 'abc' } };
fixture('manhuagui', 'www.manhuagui.com', {
  '/list/view_p2.html': guiList, '/list/update_p2.html': guiList,
  ['/s/' + keyword + '_p2.html']: doc({ 'div.book-result > ul > li': card('div.book-detail dl > dt > a', '/comic/1/') }),
  '/comic/1/': doc({ 'div.book-title > h1:nth-child(1)': node(title), 'p.hcover > img': img,
    '[id^=chapter-list-]': doc({ ul: doc({ 'li > a.status0': chapter }) }) }),
  '/chapter/2': doc({ script: node(packed('SMH.imgData(' + JSON.stringify(guiData) + ');', "'B5A='['decode']('|')")) }),
}, { warning: 'mixed', next: [true, true, false], images: guiData.files.map(file => 'https://i.hamreus.com/series/' + file + '?e=1234&m=abc') });

const kkBook = { id: 1, title, vertical_image_url: cover };
const kkList = nuxt({ dataList: [kkBook] }, {
  'ul.pagination li': [doc({ a: link('/1') }), node('2', { class: 'itemBten active' }, { a: link('/2') }), doc({})],
});
fixture('kuaikanmanhua', 'www.kuaikanmanhua.com', {
  '/tag/0?region=1&pays=0&state=0&sort=2&page=2': kkList,
  '/tag/0?region=1&pays=0&state=0&sort=3&page=2': kkList,
  ['https://api.kkmh.com/v1/search/topic?q=' + keyword + '&since=10&size=10']: { data: { hit: [kkBook], since: 20 } },
  '/web/topic/1': nuxt({ topicInfo: { ...kkBook, user: { nickname: '作者' } }, comicList: [{ id: 2, title: '第二话' }] }),
  '/webs/comic-next/2': nuxt({ res: { data: { comic_info: { comic_images: [{ url1280: pages[0] }, { url: pages[1] }] } } } }),
}, { lang: 'zh-Hans', next: [false, false, true] });

const bzList = doc({ '.mh-list > *': card('a', '/1bz/', { h2: node(title) }), '.page-pagination a': node('>') });
fixture('mangabz', 'mangabz.com', {
  '/manga-list-p2/': bzList, '/manga-list-0-0-2-p2/': bzList, ['/search?title=' + keyword + '&page=2']: bzList,
  '/1bz/': detail('.detail-info-title', '.detail-info-cover', '#chapterlistload > a', link('/m2/', '第二话（2P）')),
  '/m2/chapterimage.ashx?cid=2&page=1': packed('var pix="https://img.test";var data=["/1.jpg","/2.jpg"];'),
}, { next: [true, true, true] });

const wnList = doc({ '.gallary_item': card('.title > a', '/photos-index-aid-1.html') });
fixture('wnacg', 'www.cloudwn.shop', {
  '/albums-favorite_ranking-page-2-type-week.html': wnList, '/albums-index-page-2.html': wnList,
  ['/search/index.php?s=create_time_DESC&q=' + keyword + '&p=2']: wnList,
  '/photos-index-aid-1.html': doc({ h2: node(title), 'div.uwthumb img': node('', { src: '///img.test/c.jpg' }),
    'div.f_left.paginator a[href]': link('/photos-index-aid-1-page-2.html') }),
  '/photos-index-aid-1-page-2.html': doc({ 'div.sr_compact a.tagshow[data-chid]': node('第二话', { 'data-chid': '2' }) }),
  '/photos-gallery-aid-2.html': '["//img.test/1.jpg","///img.test/2.jpg"]',
}, { warning: 'nsfw' });

function manbenList(headers, body, step) {
  assert.equal(headers['X-Requested-With'], 'XMLHttpRequest');
  assert.equal(headers['Content-Type'], 'application/x-www-form-urlencoded');
  assert.equal(body.pageindex, '2');
  if (step === 2) {
    assert.equal(body.title, title);
    assert.equal(body.t, '7');
  } else {
    assert.equal(body.tsort, step ? '2' : '4');
  }
  return [{ Title: title, BigPic: cover, Url: '/book/1' }];
}
fixture('manben', 'www.manben.com', {
  '/mh-list/pagerdata.ashx': manbenList, '/pagerdata.ashx': manbenList,
  '/book/1': detail('div.detailTop p.title', 'div.detailTop img.cover', 'div.chapter.swiper-slide', doc({ 'ul.chapterList > li > a': chapter })),
  '/chapter/2': doc({ script: node(packed('newImgs=' + JSON.stringify(pages) + ';')) }),
});

const mintList = doc({ '.comic-card': card('a.comic-card__link', '/book/1', { '.comic-card__title': node(title), 'img.comic-card__image': img }) });
fixture('mh1234', 'm.wmh1234.com', {
  '/category/order/hits/page/2': mintList, '/category/order/addtime/page/2': mintList, ['/search/' + keyword + '/page/2']: mintList,
  '/book/1': detail('#mintWorkTitle', 'meta[property="og:image"], .mint-work-cover img', '.mint-chapter-grid a', [link('/app', 'APP'), chapter]),
  '/chapter/2': 'location.replace("https://m.wmh1234.com/read/2")',
  '/read/2': doc({ 'img.reader-image': pages.map(url => node('', { 'data-src': url })) }),
});

const mobileList = doc({ '.itemBox': card('.itemTxt a.title', 'https://m.mh160mh.com/kanmanhua/1/', { '.itemImg img': img }) });
fixture('mh160', 'www.mh160mh.com', {
  'https://m.mh160mh.com/kanmanhua/zaixian_hit.html': mobileList,
  'https://m.mh160mh.com/kanmanhua/zaixian_recent.html': mobileList,
  ['/statics/searchelxt1e1.aspx?key=' + keyword + '&page=2']: doc({
    'ul.mh-search-list > li': card('.mh-works-title h4 a', '/kanmanhua/1/', { '.mh-nlook-w img': img }),
  }),
  '/kanmanhua/1/': detail('.mh-date-info-name h4 a, .txtItme.h1', '.mh-date-bgpic img, #Cover img',
    'ul[id^=mh-chapter-list-ol] li a, ul[id^=chapterList_ul] li a'),
  '/chapter/2': 'qTcms_S_p_id="542725";qTcms_S_m_murl_e="' + Buffer.from('/图 1.jpg$qingtiandy$' + pages[1]).toString('base64') + '"',
}, { images: ['https://mhpic5er.tgmhfc.uk/%E5%9B%BE%201.jpg', pages[1]] });

const goList = doc({ '.container > .cardlist .pb-2 a': node('', { href: '/manga/story/' }, { h3: node(title), img }) });
fixture('baozimhorg', 'baozimh.org', {
  '/hots/page/2': goList, '/newss/page/2': goList, ['/s/' + keyword + '?page=2']: goList,
  '/manga/story': doc({ 'main h1': node(title), 'main img.object-cover': img, '#mangachapters': node('', { 'data-mid': '1' }) }),
  'https://api-get-v3.mgsearcher.com/api/manga/get?mid=1&mode=all': { data: { id: 1, chapters: [{ id: 2, attributes: { title: '第二话' } }] } },
  'https://api-get-v3.mgsearcher.com/api/v2/chapter/getinfo?m=1&c=2': { data: { info: { images: {
    images: 'J7r3U390ADKnM2RpwG40X2ynl3wckDMjB3G3xp93U3wWMnKDA0M2XleW4skRGwpR2xcw3lny7G3BjMpLWwnQ',
  } } } },
}, { images: ['https://c-nd2-1.6wm.top/1.jpg', 'https://c-nd2-1.6wm.top/2.jpg'] });

function load(slug, fixture, adult = false) {
  const { base, routes, warning = 'safe', lang = 'zh' } = fixture;
  const profile = zhTemplate({ lang: 'zh', slug, code }, { lang, baseUrl: base });
  assert.equal(profile.tier, 'zh-template');
  if (['manwame', 'manhuagui', 'manben'].includes(slug)) profile.config.headers = {
    ...profile.config.headers, 'X-Requested-With': 'XMLHttpRequest',
  };
  const manifest = {
    schemaVersion: 2, id: 'kei.' + lang.toLowerCase() + '.' + slug, name: slug, mediaType: 'comic',
    lang, baseUrl: base, version: '1.6.1', nsfw: warning === 'nsfw', contentWarning: warning,
    origin: { provider: 'keiyoushi', pkg: 'eu.kanade.tachiyomi.extension.zh.' + slug, commit: '216ab6d4', convertedBy: 'fixture' },
  };
  const source = render(manifest, profile);
  assert.doesNotMatch(source, /\b(?:eval|Function)\b|[\x00-\x09\x0b\x0c\x0e-\x1f\x7f]/);
  const verified = verifyPlugin(source);
  assert.equal(verified.sha256, createHash('sha256').update(source).digest('hex'));
  const calls = [];
  const documents = new Map();
  async function request(url, { headers }, body) {
    const step = calls.length;
    calls.push(url);
    let route = url.startsWith(base + '/') ? url.slice(base.length) : url;
    if (slug === 'iqiyi') {
      const { pathname, search } = new URL(url);
      assert.match(search, /&qiyiId=[\da-f]{32}&timeStamp=\d+&srcPlatform=15&appVer=3.0.0&agentVersion=h5&agentType=115$/);
      assert.equal(headers.md5, createHash('md5').update(pathname + search.slice(1) + key).digest('hex'));
      route = route.split('&qiyiId=')[0];
    }
    if (slug === 'kaobeimanhua' && route.startsWith('https://api.copy4000.com/')) {
      assert.equal(headers.platform, '1');
      assert.equal(headers.version, '2026.10.16');
    }
    if (slug === 'manwame') assert.equal(headers['X-Requested-With'], route.includes('format=json') ? 'XMLHttpRequest' : undefined);
    if (slug === 'mangabz') assert.equal(headers.Cookie, 'mangabz_lang=2');
    if (slug === 'manhuagui') assert.equal(headers.Cookie, adult ? 'isAdult=1' : undefined);
    assert.ok(Object.hasOwn(routes, route), 'Unexpected request ' + route);
    const item = routes[route];
    const result = typeof item === 'function' ? item(headers, body, step) : item;
    if (result.select) documents.set(url, result);
    return { status: 200, url, body: result.select ? url : typeof result === 'string' ? result : JSON.stringify(result) };
  }
  const host = { cadence: {
    crypto, storage: { get: async () => adult },
    http: { get: request, post: (url, body, options) => request(url, options, body) },
    html: htmlPool(id => {
      assert.ok(documents.has(id), 'Missing document ' + id);
      const document = documents.get(id);
      documents.delete(id);
      return document;
    }),
  } };
  new Script(source).runInNewContext(host, { timeout: 500, contextCodeGeneration: { strings: false, wasm: false } });
  const actual = JSON.parse(JSON.stringify(host.manifest));
  assert.deepEqual(actual, manifest);
  assert.ok(accepts(manifestSchema, actual));
  assert.equal(actual.nsfw, warning === 'nsfw');
  assert.deepEqual(actual.capabilities, ['popular', 'latest', 'search', 'detail', 'pages']);
  return { host, calls };
}

for (const slug of ['kuaikanmanhua', 'zerobyw']) {
  test(slug + ' first page from reduced site markup includes both items and next page', async () => {
    const read = ext => readFileSync(new URL('./fixtures/' + slug + ext, import.meta.url), 'utf8');
    const html = read('.html');
    const source = { lang: 'zh', baseUrl: 'https://site.test' };
    const isZero = slug === 'zerobyw';
    const profile = isZero ? transpile({ code: read('.kt') }, source) : zhTemplate({ lang: 'zh', slug, code }, source);
    const snapshot = isZero ? doc({
      'a[href*="/details/?kuid="]': [...html.matchAll(/<a href="([^"]+)"><img src="([^"]+)"><h3>([^<]+)<\/h3>/g)]
        .map(([, href, src, label]) => node(label, { href }, { h3: node(label), img: node('', { src }) })),
      'a:contains(下一页)': node('下一页'),
    }) : doc({
      script: node(html.match(/<script>(.*)<\/script>/)[1]),
      'ul.pagination li': [...html.matchAll(/<li([^>]*)><a>(.*?)<\/a>/g)]
        .map(([, attrs, label]) => node(label, { class: attrs.match(/class="([^"]+)"/)?.[1] ?? '' }, { a: node(label) })),
    });
    const host = { cadence: { crypto, html: htmlPool(() => snapshot), http: { async get(url) {
      assert.equal(url, source.baseUrl + (isZero ? '/pc/pc/?page=1' : '/tag/0?region=1&pays=0&state=0&sort=2&page=1'));
      return { status: 200, url, body: html };
    } } } };
    new Script(render(source, profile)).runInNewContext(host, { timeout: 500, contextCodeGeneration: { strings: false, wasm: false } });
    const page = await host.getPopular(1);
    assert.deepEqual(Array.from(page.items, item => [item.title, item.cover]), [
      ['小龙', 'https://img.example/1.jpg'], ['山海', 'https://img.example/2.jpg'],
    ]);
    assert.equal(page.hasNextPage, true);
  });
}

test('zh registry has fixtures for every template and rejects blocked or unrelated sites', () => {
  assert.deepEqual(Object.keys(zhTemplates).sort(), Object.keys(fixtures).sort());
  for (const slug of ['baozimanhua', 'manwa', 'kutoon', 'tencentcomics', 'comicabc', 'picacomic', 'constructor']) {
    assert.equal(zhTemplate({ lang: 'zh', slug }, { lang: 'zh' }), null);
  }
  const site = { lang: 'zh', slug: 'manwame' };
  assert.equal(zhTemplate(site, { lang: 'zh' }), null);
  assert.equal(zhTemplate({ ...site, code }, { lang: 'en' }), null);
  assert.equal(zhTemplate({ ...site, code, problem: { reason: 'blocked_image_crypto' } }, { lang: 'zh' }), null);
  assert.equal(tryConvertZhTemplate({ site: { ...site, code }, source: { lang: 'zh' } }).tier, 'zh-template');
  assert.equal(accepts(manifestSchema, { schemaVersion: 2 }), false);
});

for (const [slug, fixture] of Object.entries(fixtures)) {
  test(slug + ' · Spec v2, five exports, headers and logical keys', async () => {
    const { host, calls } = load(slug, fixture);
    const lists = [await host.getPopular(2), await host.getLatest(2), await host.search(title, 2)];
    const id = lists[0].items[0].mediaId;
    assert.match(id, /^k1:[\w-]+$/);
    assert.deepEqual(lists.map(list => list.hasNextPage), fixture.next ?? [false, false, false]);
    for (const { items } of lists) {
      assert.equal(items.length, 1);
      assert.equal(items[0].mediaId, id);
      assert.equal(items[0].title, title);
      assert.equal(items[0].cover, fixture.cover ?? cover);
      assert.equal(items[0].coverHeaders.Referer, fixture.base + '/');
      assert.equal(items[0].coverHeaders.Cookie, undefined);
      assert.equal(items[0].coverHeaders['X-Requested-With'], undefined);
    }
    const detail = await host.getDetail(id);
    assert.equal(detail.title, title);
    assert.ok(plain({ $ref: '#/$defs/PlainText' }, detail.desc));
    assert.equal(detail.cover, fixture.cover ?? cover);
    assert.notEqual(detail.coverHeaders, lists[0].items[0].coverHeaders);
    assert.equal(detail.coverHeaders.Referer, fixture.base + '/');
    assert.equal(detail.chapters.length, fixture.chapters ?? 1);
    const chapter = detail.chapters[0];
    assert.equal(chapter.index, 0);
    if (slug === 'mangabz') assert.equal(await crypto.base64UrlDecode(chapter.chapter_id.slice(3)), '/m2/');
    assert.match(chapter.chapter_id, /^k1:[\w-]+$/);
    assert.ok(chapter.title && plain({ $ref: '#/$defs/PlainText' }, chapter.title));
    const result = await host.getChapterPages(id, chapter.chapter_id);
    assert.deepEqual(Array.from(result.pages, page => page.url), fixture.images);
    assert.notEqual(result.pages[0].httpHeaders, result.pages[1].httpHeaders);
    for (const [index, page] of result.pages.entries()) {
      assert.equal(page.index, index);
      const reader = slug === 'komiic' ? '/comic/1/chapter/2/page/' + (index + 1) : slug === 'manben' ? '/chapter/2' : '/';
      assert.equal(page.httpHeaders.Referer, fixture.base + reader);
      assert.equal(page.httpHeaders.Cookie, undefined);
      assert.equal(page.httpHeaders['X-Requested-With'], undefined);
      assert.equal(page.httpHeaders.md5, undefined);
    }
    const before = calls.length;
    for (const path of ['//evil.test/', '/%2e%2e/escape', '/book?sig=abc', '/book%0d%0a']) {
      const unsafe = 'k1:' + Buffer.from(path).toString('base64url');
      await assert.rejects(host.getDetail(unsafe), /Unsafe logical path/);
      await assert.rejects(host.getChapterPages(id, unsafe), /Unsafe logical path/);
      await assert.rejects(host.getChapterPages(unsafe, chapter.chapter_id), /Unsafe logical path/);
    }
    assert.equal(calls.length, before);
  });
}

test('HTML queries expire on the ninth parse, including queries on child nodes', async () => {
  const html = htmlPool(() => doc({ a: node('first') }));
  const first = await html.parse();
  const child = await first.selectFirst('a');
  for (let page = 2; page <= 8; page++) await html.parse();
  assert.equal((await first.selectFirst('a')).text(), 'first');
  await html.parse();
  await assert.rejects(first.select('a'), /Expired document/);
  await assert.rejects(child.selectFirst('img'), /Expired document/);
  assert.equal(child.text(), 'first');
});

test('wnacg preserves first-page metadata and all nine chapter groups', async () => {
  const routes = {};
  for (let page = 1; page <= 9; page++) {
    const path = '/photos-index-aid-1' + (page === 1 ? '' : '-page-' + page) + '.html';
    routes[path] = doc({
      ...(page === 1 && {
        h2: node(title), 'div.uwthumb img': img, 'div.uwuinfo p': node('作者'),
        'div.uwconn p:contains(簡介：)': node('簡介：故事'), 'div.uwconn label:contains(分類：)': node('分類：奇幻'),
        'div.addtags a.tagshow': [node('冒险'), node('奇幻')],
        'div.f_left.paginator a[href]': link('/photos-index-aid-1-page-9.html'),
      }),
      'div.sr_compact a.tagshow[data-chid]': node('第' + page + '话', { 'data-chid': String(page) }),
    });
  }
  const { host, calls } = load('wnacg', { ...fixtures.wnacg, routes });
  const detail = await host.getDetail('k1:' + await crypto.base64UrlEncode('/photos-index-aid-1.html'));
  assert.equal(calls.length, 9);
  assert.deepEqual([detail.title, detail.cover, detail.author, detail.desc], [title, cover, '作者', '故事']);
  assert.deepEqual([...detail.tags], ['奇幻', '冒险']);
  assert.deepEqual(Array.from(detail.chapters, ch => ch.title), Array.from({ length: 9 }, (_, i) => '第' + (9 - i) + '话'));
});

test('manhuagui restricts opt-in cookie to site requests', async () => {
  const { host } = load('manhuagui', fixtures.manhuagui, true);
  const { items } = await host.getPopular(2);
  assert.equal(items[0].coverHeaders.Cookie, undefined);
  const { chapters } = await host.getDetail(items[0].mediaId);
  const { pages } = await host.getChapterPages(items[0].mediaId, chapters[0].chapter_id);
  assert.equal(pages[0].httpHeaders.Cookie, undefined);
});

test('restricted and paid chapters do not yield image URLs', async () => {
  for (const [slug, route, response] of [
    ['manhuagui', '/chapter/2', doc({ '#erroraudit_show': node() })],
    ['zaimanhua', api + '/comic/chapter/1/2?_v=2.2.5', { data: { data: { canRead: false, page_url_hd: pages } } }],
    ['iqiyi', iqiyi + '/read/pcw/1.0/read?episodeId=2', { data: { authPass: 0, content: pages.map(imageUrl => ({ imageUrl })) } }],
    ['relamanhua', 'https://api.manga2026.xyz/api/v3/comic/story/chapter/2?platform=1',
      { code: 200, results: { is_lock: true, chapter: { contents: pages.map(url => ({ url })) } } }],
  ]) {
    const fixture = fixtures[slug];
    const { host } = load(slug, { ...fixture, routes: { ...fixture.routes, [route]: response } });
    const { items } = await host.getPopular(2);
    const { chapters } = await host.getDetail(items[0].mediaId);
    await assert.rejects(host.getChapterPages(items[0].mediaId, chapters[0].chapter_id), /Locked chapter|Restricted chapter/);
  }
});

test('reject foreign paths, signed labels, corrupted AES and cross-origin reader redirects', async () => {
  const fixture = fixtures.manwame;
  for (const [fields, error] of [
    [{ url: 'https://evil.test/book/1' }, /Foreign logical path/],
    [{ name: '签名 token=abc' }, /Invalid title/],
    [{ name: 'https://evil.test/' }, /Invalid title/],
    [{ url: '/news/1#fragment' }, /Invalid logical path/],
  ]) {
    const routes = { '/category/order/views/page/2?format=json': { rows: [{ ...listing.rows[0], ...fields }] } };
    const { host } = load('manwame', { ...fixture, routes });
    await assert.rejects(host.getPopular(2), error);
  }
  for (const [slug, body, error] of [
    ['manwame', "params = 'AA=='", /^Error: crypto\.aesDecrypt failed \(FormatException\)$/],
    ['mh1234', 'location.replace("https://evil.test/reader")', /Foreign logical path/],
  ]) {
    const entry = fixtures[slug];
    const { host, calls } = load(slug, { ...entry, routes: { ...entry.routes, '/chapter/2': body } });
    const { items } = await host.getPopular(2);
    const { chapters } = await host.getDetail(items[0].mediaId);
    await assert.rejects(host.getChapterPages(items[0].mediaId, chapters[0].chapter_id), error);
    assert.equal(calls.length, 3);
  }
});
