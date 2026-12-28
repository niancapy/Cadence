export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'xkcd', version: '2.0.0',
  id: 'kei.zh.xkcd.8162821425156695837', lang: 'zh',
  baseUrl: 'https://xkcd.tw', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'search', 'detail', 'pages'],
};

export function install() {
  async function get(path) {
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return response.body;
  }
  async function image(id) {
    if (!/^\d+$/.test(id)) throw cadence.error('parseError');
    const doc = await cadence.html.parse(await get('/' + id), cadence.source.baseUrl + '/' + id);
    const node = await doc.selectFirst('#content > img:not([id])');
    return { url: await node.absUrl('src'), alt: await node.attr('title') || await node.attr('alt') };
  }
  globalThis.search = async (query, page = 1) => {
    const strips = Object.values(JSON.parse(await get('/api/strips.json'))).sort((a, b) => b.id - a.id)
      .filter(strip => strip.title.includes(query) || String(strip.id) === query);
    return { items: strips.slice((page - 1) * 50, page * 50).map(strip => ({
      mediaId: String(strip.id), title: strip.title, cover: '',
    })), hasNextPage: page * 50 < strips.length };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const { url, alt } = await image(id);
    const title = 'xkcd #' + id;
    return { title, cover: url, desc: alt, chapters: [{ index: 0, chapter_id: id, title }] };
  };
  globalThis.getChapterPages = async (_, id) => ({ pages: [{ index: 0, url: (await image(id)).url }] });
}
