export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'DLsite', version: '2.0.0',
  id: 'kei.zh-hans.dlsite.4143192473289983105', lang: 'zh-Hans',
  baseUrl: 'https://www.dlsite.com', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
  rateLimit: { permits: 1, periodMs: 1000 },
};

export function install() {
  const traditional = globalThis.manifest.lang === 'zh-Hant';
  const locale = traditional ? 'zh_TW' : 'zh_CN';
  async function document(path, ajax = false) {
    const response = await cadence.http.get(cadence.source.baseUrl + path,
      { headers: ajax ? { 'X-Requested-With': 'XMLHttpRequest' } : {} });
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(ajax ? JSON.parse(response.body).search_result : response.body, response.url);
  }
  globalThis.search = async (query, page = 1) => {
    const path = '/maniax/fsr/ajax/=/language/jp/work_type_category[0]/comic/work_type_category[1]/illust/options[0]/' +
      (traditional ? 'CHI_HANT' : 'CHI_HANS') + (query ? '/keyword/' + encodeURIComponent(query) : '') +
      '/order[0]/trend/per_page/30/page/' + page + '/show_type/1/?locale=' + locale;
    const doc = await document(path, true);
    const items = [];
    for (const node of await doc.select('[data-list_item_product_id]')) {
      const link = await node.selectFirst('.work_name a[href]');
      const image = await node.selectFirst('img');
      items.push({ mediaId: await node.attr('data-list_item_product_id'), title: await link.text(),
        cover: image ? await image.absUrl('src') : '' });
    }
    return { items, hasNextPage: items.length === 30 };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    if (!/^[A-Z]+\d+$/.test(id)) throw cadence.error('parseError');
    const doc = await document('/maniax/work/=/product_id/' + id + '.html?locale=' + locale);
    const title = await (await doc.selectFirst('#work_name, title')).text();
    const image = await doc.selectFirst('meta[property="og:image"]');
    const trial = await doc.selectFirst('a[href*="trial"], a[href*="sample"]');
    return { title, cover: image ? await image.attr('content') : '',
      desc: trial ? '官网提供试阅，请在内置浏览器打开。' : '请在官网查看作品信息。',
      chapters: [{ index: 0, chapter_id: id, title: '官方阅读（DRM）' }] };
  };
  globalThis.getChapterPages = async () => {
    throw cadence.error('lockedChapter', '受商业 DRM 保护，请在内置浏览器中打开官方站点阅读');
  };
}
