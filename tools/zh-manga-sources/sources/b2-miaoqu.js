export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.miaoqu",
  "name": "喵趣漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://www.miaoqumh.org",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "rateLimit": {
    "permits": 2,
    "periodMs": 1000
  }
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

  function miaoqu({ base, html, text, image, headers, config }) {
    return {
      async list(mode, page, keyword) {
        const route = mode === 'search' ? '/search/' + encodeURIComponent(keyword) + '/'
          : '/category/order/' + (mode === 'popular' ? 'hits' : 'addtime') + '/page/';
        const doc = await html(route + page);
        if (await doc.selectFirst('#code-div')) throw cadence.error('challengeRequired', '请在内置浏览器中完成验证');
        const rows = [];
        for (const item of await doc.select('#mangawrap > *')) {
          const link = await item.selectFirst('a[style]');
          const cover = link.attr('style').match(/url\(\s*['"]?([^'")]+)/)[1];
          rows.push({ url: link.attr('href'), title: await text(item, '.manga-name'), cover });
        }
        const next = (await doc.selectFirst('#next'))?.attr('href');
        return { rows, hasNextPage: !!next && next.split('/').pop() !== String(page) };
      },
      async detail(path) {
        const doc = await html(base.replace('//www.', '//m.') + path);
        const chapters = (await doc.select('ul.list > li a')).map(a => ({ title: a.text(), url: a.attr('href').replace(/^\/index\.php/, '') }));
        return {
          title: await text(doc, '.infobox .title'), cover: image(await doc.selectFirst('.infobox img')),
          desc: await text(doc, '.text'), chapters: chapters.reverse(),
        };
      },
      async pages(path) {
        // The reader can return the complete document with status 500.
        const { status, body } = await cadence.http.get(base + path, { headers });
        if (status !== 200 && status !== 500) throw Error('HTTP ' + status);
        const key = config.keys[path.match(/(\d)(?:\.html)?$/)[1]];
        const data = body.match(/var DATA='([^']+)'/)[1].replace(/\s/g, '');
        const inner = await cadence.crypto.xorBytes({ key, data: data.padEnd(Math.ceil(data.length / 4) * 4, '=') });
        return JSON.parse(await cadence.crypto.base64UrlDecode(inner)).map(img => img.url);
      },
    };
  }
  const adapter = miaoqu({ base: globalThis.manifest.baseUrl, html: doc, text, image: node => node.attr('src'), headers: { Referer: globalThis.manifest.baseUrl + '/' },
    config: { keys: ["8-bXd9iN","8-RXyjry","8-oYvwVy","8-4ZY57U","8-mbJpU7","8-6MM2Ei","8-54TiQr","8-Ph5xx9","8-bYgePR","8-Z9A3bW"] } });
  async function list(mode, page, query) {
    const { rows, hasNextPage } = await adapter.list(mode, page, query);
    const items = [];
    for (const row of rows) items.push({ mediaId: await key(row.url), title: row.title, cover: row.cover });
    return { items, hasNextPage };
  }
  globalThis.getPopular = async (page = 1) => list('popular', page, '');
  globalThis.search = async (query, page = 1) => list('search', page, query);
  globalThis.getDetail = async id => {
    const { chapters: rows, ...data } = await adapter.detail(await path(id));
    const chapters = [];
    for (const row of rows) chapters.push({ chapter_id: await key(row.url), title: row.title, index: chapters.length });
    return { ...data, chapters };
  };
  globalThis.getChapterPages = async (_, chapter) => {
    const urls = await adapter.pages(await path(chapter));
    return { pages: urls.map((url, index) => ({ index, url })) };
  };
}
