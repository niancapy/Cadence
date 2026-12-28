export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.mhkami",
  "name": "漫神",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://manshen.mikeno.xyz",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages",
    "lazyPages"
  ],
  "mirrors": [
    "https://manshen.kakeno.xyz",
    "https://manshen.rasoya.xyz",
    "https://manshen.ratuno.xyz",
    "https://manshen.tomoya.xyz",
    "https://m.mhkami.com",
    "https://2cycomic.com"
  ]
};

export function install() {
  const base = () => cadence.source.baseUrl;
  const enc = encodeURIComponent;
  async function request(path, body, headers = {}) {
    const url = path.startsWith('https://') ? path : base() + path;
    const options = { headers: { Referer: base() + '/', ...headers } };
    const result = body === undefined ? await cadence.http.get(url, options)
      : await cadence.http.post(url, body, options);
    if (result.status === 401) throw cadence.error('loginRequired', '请先登录');
    if ([403, 429].includes(result.status) || /cf-chl-|id=["']code-div["']/.test(result.body))
      throw cadence.error('challengeRequired', '请在内置浏览器中完成验证');
    if (result.status !== 200) throw Error('HTTP ' + result.status);
    return result.body;
  }
  const site = globalThis.manifest.id.split('.')[2];
  const absolute = url => url.startsWith('//') ? 'https:' + url : url.startsWith('/') ? base() + url : url;
  const doc = async path => cadence.html.parse(await request(path), absolute(path));
  const text = async (node, selector) => (await node.selectFirst(selector))?.text().trim();
  const key = async href => {
    const path = href.replace(base(), '');
    if (!/^\/(?!\/)/.test(path) || /[?#\\]|\.\./.test(path)) throw Error('Invalid path');
    return 'k1:' + (await cadence.crypto.base64UrlEncode(path)).replace(/=+$/, '');
  };
  async function path(id) {
    const value = await cadence.crypto.base64UrlDecode(id.slice(3));
    if (await key(value) !== id) throw Error('Invalid key');
    return value;
  }
  const amy = site === 'aymry';
  async function post(route, body, referer = base() + '/') {
    return JSON.parse(await request(route, body, {
      'Content-Type': 'application/x-www-form-urlencoded', Referer: referer,
    }));
  }
  async function list(page, query) {
    const items = [];
    if (amy) {
      const root = await doc(query ? '/search?searchkey=' + enc(query) : '/');
      for (const link of await root.select(query ? '.comic-item a' : '.card a')) {
        items.push({ mediaId: await key(link.attr('href')), title: await text(link, query ? '.title' : '.card-title'),
          cover: absolute((await link.selectFirst('img')).attr('src')) });
      }
      return { items, hasNextPage: false };
    }
    const result = query ? await post('/api/front/index/search', 'key=' + enc(query))
      : await post('/api/comic/index/lists', 'page=' + page);
    for (const row of result.data) {
      items.push({ mediaId: await key('/book/' + row.id), title: row.name, cover: absolute(row.cover) });
    }
    return { items, hasNextPage: !query && page < result.end };
  }
  globalThis.getPopular = async (page = 1) => list(page);
  globalThis.search = async (query, page = 1) => list(page, query);
  globalThis.getDetail = async id => {
    const root = await doc(await path(id));
    const chapters = [];
    for (const a of await root.select('a.comic-chapter-link')) {
      chapters.push({ chapter_id: await key(a.attr('href')), title: a.text(), index: chapters.length });
    }
    return { title: await text(root, '#js_comic-title'), desc: await text(root, '#js_desc_content'),
      cover: absolute((await root.selectFirst('.book-cover img')).attr('src')), chapters };
  };
  let reader;
  async function open(route) {
    const slots = await (await doc(route)).select('.reader-pic-slot');
    if (!slots.length || !slots[0].attr('data-ctok')) throw Error('Missing reader');
    reader = { route, token: slots[0].attr('data-ctok'), slots, images: [] };
    return reader;
  }
  globalThis.getChapterPages = async (_, chapter) => {
    const route = await path(chapter);
    if (!amy) return { pages: (await open(route)).slots.map((_, index) => ({ index, lazy: true, pageToken: String(index) })) };
    const pages = [];
    const html = await request(route);
    const [, size, count] = /num:'(\d+)',count:'(\d+)'/.exec(html);
    if (+size < 1 || +count > 10000) throw Error('Invalid page count');
    for (let i = 1; i <= Math.ceil(count / size); i++) {
      const root = i === 1 ? await cadence.html.parse(html, base() + route) : await doc(route.replace(/\.html$/, '_' + i + '.html'));
      for (const img of await root.select('.acgn-reader-chapter__item img[src^=http]')) {
        pages.push({ index: pages.length, url: img.attr('src') });
      }
    }
    return { pages };
  };
  if (!amy) globalThis.resolvePageUrl = async (_, chapter, token) => {
    const route = await path(chapter);
    const current = reader?.route === route ? reader : await open(route);
    const index = Number(token);
    if (!current.slots[index]) throw Error('Invalid page');
    if (!current.images[index]) {
      const [, aid, id] = /^\/chapter\/(\d+)\/(\d+)\.html$/.exec(route);
      const offset = index - index % 10;
      const data = await post('/api/comic/read/pics', 'id=' + id + '&aid=' + aid + '&offset=' + offset +
        '&limit=10&ctok=' + enc(current.token), base() + route);
      data.data.pic.forEach((row, i) => { current.images[offset + i] = row.pic; });
    }
    return { url: absolute(current.images[index]), httpHeaders: { Referer: base() + route } };
  };
}
