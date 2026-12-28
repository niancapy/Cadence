export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.xipimanhua",
  "name": "嬉皮漫畫",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://m.hipmh.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "rateLimit": {
    "permits": 4,
    "periodMs": 1000
  },
  "preferences": [
    {
      "key": "line",
      "label": "图片线路",
      "type": "select",
      "options": [
        {
          "value": "line1",
          "label": "线路一"
        },
        {
          "value": "line2",
          "label": "线路二"
        }
      ],
      "defaultValue": "line1"
    }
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

  function xipimanhua({ request, json }) {
    const api = 'https://hipapi1.s3file.top';
    const cover = book => book.vertical_image_url && 'https://cover.s3imgs.top' + book.vertical_image_url;
    async function decodeImages(encoded) {
      const body = encoded.replace(/^qM9|Z7$/g, '');
      const tail = Math.floor((body.length - 5) / 3);
      const head = Math.floor((body.length - 5 - tail) / 2);
      const blocks = body.slice(-tail) + body.slice(0, head) + body.slice(head + 2, -3 - tail);
      const src = '_-9876543210abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
      const dst = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
      const value = blocks.match(/.{1,7}/g).map((part, i) => i % 2 ? [...part].reverse().join('') : part).join('');
      return JSON.parse(await cadence.crypto.base64UrlDecode(value.replace(/./g, ch => dst[src.indexOf(ch)])));
    }
    return {
      async list(mode, page, keyword) {
        const route = mode === 'search' ? '/v1/search?q=' + encodeURIComponent(keyword.trim()) + '&page=' + page + '&page_size=20'
          : '/v1/mangas?sort=' + (mode === 'popular' ? 'popular' : 'updated') + '&page=' + page + '&per_page=18' + (mode === 'latest' ? '&_=' + Date.now() : '');
        const { data } = await json(api + route);
        const rows = (data.items || data.data).map(b => ({ title: b.title, url: '/works/' + (b.mid || b.id).split('-')[0], cover: cover(b) }));
        return { rows, hasNextPage: data.page < data.total_pages };
      },
      async detail(path) {
        const mid = encodeURIComponent(path.split('/')[2]);
        const { data } = await json(api + '/v1/manga?mid=' + mid);
        const chapters = [], now = Date.now();
        let total = 1;
        for (let i = 1; i <= total; i++) {
          const result = await json(api + '/v1/manga/chapters?mid=' + mid + '&page=' + i + '&per_page=50&order=desc&_=' + now);
          if (i === 1) total = result.data.total_pages;
          for (const c of result.data.items) chapters.push({ title: c.title, url: '/chapter/' + c.hid });
        }
        return { title: data.title, cover: cover(data), desc: data.description, author: data.authors?.map(a => a.name).join(', '), chapters };
      },
      async pages(path) {
        const hid = path.split('/')[2];
        const ids = await cadence.crypto.base64UrlDecode(hid.split('-')[0]);
        const id = await cadence.crypto.base64UrlEncode(ids.slice(ids.indexOf('-') + 1));
        const apiHid = id.replace(/=+$/, '') + '-' + hid.slice(hid.indexOf('-') + 1);
        const { body } = await request(api + '/v2/chapter?hid=' + encodeURIComponent(apiHid));
        // Preserve 64-bit IDs before JSON.parse can round them.
        const { data } = JSON.parse(body.replace(/("(?:order_id|sid)"\s*:\s*)(\d+)/g, '$1"$2"'));
        const images = Array.isArray(data.images) ? data.images : await decodeImages(data.images);
        if (!images.length) return [];
        const size = BigInt(images.length);
        const mask = (BigInt(data.sid) * 0x9e3779b1n ^ size * 0x85ebca6bn) % size;
        const decoy = BigInt(data.order_id) ^ mask;
        if (decoy >= 0n && decoy < size) images.splice(Number(decoy), 1);
        const cdn = await cadence.prefs.get('line') === 'line2' ? 'cf' : 'tx';
        const host = 'https://hip-' + cdn + (data.line === 9 ? '-s1' : '-1') + '.s3imgs.top';
        return images.map(url => /^https?:\/\//.test(url) ? url : host + '/' + url.replace(/^\//, ''));
      },
    };
  }
  const adapter = xipimanhua({ request: async url => ({ body: await request(url) }), json: async url => JSON.parse(await request(url)) });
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
