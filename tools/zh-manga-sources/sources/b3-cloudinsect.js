export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'CloudInsect', version: '2.0.0',
  id: 'kei.zh.cloudinsect.2427108159055219287', lang: 'zh',
  baseUrl: 'https://cloudinsect.com', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'search', 'detail', 'pages'],
};

export function install() {
  const lang = globalThis.manifest.lang;
  const attr = 'data-' + lang.toLowerCase();
  async function document(path) {
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(response.body, response.url);
  }
  async function card(doc) {
    const style = await (await doc.selectFirst('a.chapter-row')).attr('style');
    const url = style.match(/url\(['"]?([^'")]+)/)?.[1] || '';
    return { mediaId: 'cloudinsect', title: await (await doc.selectFirst('#site-title')).attr(attr),
      cover: url.startsWith('/') ? cadence.source.baseUrl + url : url };
  }
  globalThis.search = async (query, page = 1) => {
    const item = await card(await document('/'));
    return { items: page === 1 && item.title.includes(query) ? [item] : [], hasNextPage: false };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async () => {
    const doc = await document('/');
    const chapters = [];
    for (const row of await doc.select('nav.catalog a.chapter-row')) {
      const path = (await row.absUrl('href')).slice(cadence.source.baseUrl.length);
      const title = await (await row.selectFirst('.chapter-name')).attr(attr);
      chapters.push({ index: chapters.length, title, chapter_id: await cadence.crypto.base64UrlEncode(path) });
    }
    return { ...await card(doc), desc: '仅显示原图，文字排版请在官网查看。', chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    const path = await cadence.crypto.base64UrlDecode(id);
    if (!/^\/(?!\/)/.test(path)) throw cadence.error('parseError');
    const doc = await document(path);
    const main = await doc.selectFirst('main.comic[data-lang-page=' + lang.replace('-', '') + ']') ||
      await doc.selectFirst('main.comic');
    const pages = [];
    for (const img of await main.select('img[src]')) pages.push({ index: pages.length, url: await img.absUrl('src') });
    return { pages };
  };
}
