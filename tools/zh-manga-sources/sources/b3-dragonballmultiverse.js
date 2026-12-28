export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Dragon Ball Multiverse', version: '2.0.0',
  id: 'kei.zh.dragonballmultiverse.4903395296014438593', lang: 'zh',
  baseUrl: 'https://www.dragonball-multiverse.com', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'search', 'detail', 'pages', 'lazyPages'],
};

export function install() {
  async function document(path) {
    if (!path.startsWith('/cn/')) throw cadence.error('parseError');
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(response.body, response.url);
  }
  async function key(link) {
    const url = await link.absUrl('href');
    if (!url.startsWith(cadence.source.baseUrl + '/cn/')) throw cadence.error('parseError');
    return (await cadence.crypto.base64UrlEncode(url.slice(cadence.source.baseUrl.length))).replace(/=+$/, '');
  }
  globalThis.search = async (query, page = 1) => {
    const items = [];
    const doc = await document('/cn/read.html');
    for (const row of await doc.select('#dbm-reads .dbm-read')) {
      const title = await (await row.selectFirst('h3')).text();
      if (page === 1 && title.includes(query)) items.push({
        title, mediaId: await key(await row.selectFirst('a')), cover: await (await row.selectFirst('img')).absUrl('src'),
      });
    }
    return { items, hasNextPage: false };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const doc = await document(await cadence.crypto.base64UrlDecode(id));
    const chapters = [];
    for (const row of await doc.select('.cadrelect.chapter')) chapters.push({
      index: chapters.length, title: await (await row.selectFirst('h4')).text(),
      chapter_id: await key(await row.selectFirst('a[href]')),
    });
    return { title: await (await doc.selectFirst('title')).text(), desc: '仅显示原图，对话气泡请在官网查看。', cover: '', chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    const doc = await document(await cadence.crypto.base64UrlDecode(id));
    const pages = [];
    for (const link of await doc.select('.pageslist a[href]')) {
      pages.push({ index: pages.length, lazy: true, pageToken: await key(link) });
    }
    return { pages };
  };
  globalThis.resolvePageUrl = async (_, id, token) => {
    const doc = await document(await cadence.crypto.base64UrlDecode(token));
    const root = await doc.selectFirst('#balloonsimg');
    const img = await root.selectFirst('img') || root;
    const src = await img.absUrl('src');
    if (src) return { url: src };
    const value = (await root.attr('style')).match(/url\(['"]?([^'")]+)/)?.[1];
    if (!value) throw cadence.error('parseError');
    return { url: value.startsWith('/') ? cadence.source.baseUrl + value : value };
  };
}
