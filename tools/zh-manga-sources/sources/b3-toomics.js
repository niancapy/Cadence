export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Toomics', version: '2.0.0',
  id: 'kei.zh-hans.toomics.2191753978421234924', lang: 'zh-Hans',
  baseUrl: 'https://global.toomics.com', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 2, periodMs: 1000 },
  preferences: [{ key: 'showLocked', type: 'switch', label: '显示付费章节', defaultValue: false }],
};

export function install() {
  const prefix = globalThis.manifest.lang === 'zh-Hans' ? '/sc/webtoon/' : '/tc/webtoon/';
  async function get(path, options) {
    const response = await cadence.http.get(cadence.source.baseUrl + path, options);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return response;
  }
  async function document(path) {
    const response = await get(path);
    return cadence.html.parse(response.body, response.url);
  }
  async function list(path) {
    const doc = await document(prefix + path);
    const items = [];
    for (const row of await doc.select('li > div.visual a[href^=/]:has(img)')) {
      const image = await row.selectFirst('img');
      const id = (await row.attr('href')).match(/\/(\d+)\/?$/)?.[1];
      if (id) items.push({ mediaId: id, title: await (await row.selectFirst('h4.title')).text(),
        cover: await image.absUrl('data-original') || await image.absUrl('src') });
    }
    return { items, hasNextPage: false };
  }
  globalThis.getPopular = async () => list('ranking');
  globalThis.getLatest = async () => list('new_comics');
  globalThis.search = async (query, page = 1) => {
    const response = await get(prefix + 'get_search_data_v2?keyword=' + encodeURIComponent(query) + '&page=' + page,
      { headers: { 'X-Requested-With': 'XMLHttpRequest' } });
    const hits = JSON.parse(response.body).searchResult.hits;
    return { items: hits.hits.map(({ _source: book }) => ({ mediaId: String(book.toon_idx), title: book.title,
      cover: book.image.general_thumbnail || book.image.adult_thumbnail })), hasNextPage: page * 20 < hits.total.value };
  };
  async function series(id) {
    if (id.startsWith('k1:')) id = (await cadence.crypto.base64UrlDecode(id.slice(3))).match(/\/toon\/(\d+)/)?.[1];
    if (!/^\d+$/.test(id)) throw cadence.error('parseError');
    return document(prefix + 'episode/toon/' + id + '/search/Y');
  }
  globalThis.getDetail = async id => {
    const doc = await series(id);
    const show = await cadence.prefs.get('showLocked');
    const chapters = [];
    const rows = await doc.select('li.normal_ep');
    for (const row of rows) {
      const link = await row.selectFirst('a.js-episode-link');
      const locked = !(await link.attr('onclick')).includes('location.href=');
      if (locked && !show) continue;
      const number = await cadence.crypto.base64Decode(await link.attr('data-v'));
      chapters.push({ index: chapters.length, chapter_id: number,
        title: (locked ? '🔒 ' : '') + await (await row.selectFirst('div.cell-title strong')).text() });
    }
    if (rows.length && !chapters.length) throw cadence.error('lockedChapter');
    return { title: await (await doc.selectFirst('#glo_contents section.relative:has(img[src*=thumb]) h2')).text(),
      cover: await (await doc.selectFirst('meta[property="og:image"]')).attr('content'),
      desc: await (await doc.selectFirst('.break-noraml.text-xs'))?.text() || '', chapters };
  };
  globalThis.getChapterPages = async (id, chapter) => {
    const doc = await series(id);
    if (chapter.startsWith('k1:')) chapter = (await cadence.crypto.base64UrlDecode(chapter.slice(3))).match(/\/ep\/(\d+)/)?.[1];
    // Recheck access before every viewer request because a pass may expire.
    for (const link of await doc.select('a.js-episode-link')) {
      const decode = async name => cadence.crypto.base64Decode(await link.attr(name));
      if (await decode('data-v') !== chapter) continue;
      if (!(await link.attr('onclick')).includes('location.href=')) throw cadence.error('lockedChapter');
      const viewer = await document(prefix + 'detail/code/' + encodeURIComponent(await decode('data-c')) +
        '/ep/' + encodeURIComponent(chapter) + '/toon/' + encodeURIComponent(await decode('data-e')));
      if (await viewer.selectFirst('div.section_age_verif')) throw cadence.error('loginRequired');
      const pages = [];
      for (const img of await viewer.select('div[id^=load_image_] img[data-src]')) {
        pages.push({ index: pages.length, url: await img.absUrl('data-src') });
      }
      if (!pages.length) throw cadence.error('lockedChapter');
      return { pages };
    }
    throw cadence.error('lockedChapter');
  };
}
