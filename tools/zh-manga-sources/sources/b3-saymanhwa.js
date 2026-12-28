export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'SayManhwa', version: '2.0.0',
  id: 'kei.zh-hans.saymanhwa.6326978194357900073', lang: 'zh-Hans',
  baseUrl: 'https://saymanhwa.net', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 1, periodMs: 6000 },
};

export function install() {
  const prefix = globalThis.manifest.lang === 'zh-Hans' ? '/zh-cn/' : '/zh-tw/';
  async function document(path) {
    if (!path.startsWith(prefix)) throw cadence.error('parseError');
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if ([402, 403].includes(response.status)) throw cadence.error('lockedChapter');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(response.body, response.url);
  }
  async function key(link) {
    const path = (await link.absUrl('href')).slice(cadence.source.baseUrl.length);
    return 'k1:' + await cadence.crypto.base64UrlEncode(path);
  }
  async function list(route) {
    const doc = await document(prefix + route);
    const items = [];
    for (const row of await doc.select('article.series-card')) {
      const link = await row.selectFirst('.series-card-body h2 a');
      const cover = await row.selectFirst('.series-card-cover img, a img');
      items.push({ mediaId: await key(link), title: await link.text(), cover: cover ? await cover.absUrl('src') : '' });
    }
    return { items, hasNextPage: !!await doc.selectFirst('nav.pagination > span + a') };
  }
  globalThis.getPopular = async (page = 1) => list('popular?page=' + page);
  globalThis.getLatest = async (page = 1) => list('latest?page=' + page);
  globalThis.search = async (query, page = 1) => list('series?q=' + encodeURIComponent(query) + '&page=' + page);
  globalThis.getDetail = async id => {
    const doc = await document(await cadence.crypto.base64UrlDecode(id.slice(3)));
    const chapters = [];
    for (const row of await doc.select('.series-v72-chapter-list > a.series-v72-chapter-row')) {
      const locked = await row.selectFirst('.chapter-mini-lock');
      chapters.push({ index: chapters.length, chapter_id: (locked ? 'locked-' : '') + await key(row),
        title: (locked ? '🔒 ' : '') + await (await row.selectFirst('.series-chapter-number-text')).text() });
    }
    return { chapters, title: await (await doc.selectFirst('h1')).text(),
      cover: await (await doc.selectFirst('.series-v72-cover img')).absUrl('src'),
      desc: await (await doc.selectFirst('.series-v72-description'))?.text() || '' };
  };
  globalThis.getChapterPages = async (_, id) => {
    if (id.startsWith('locked-')) throw cadence.error('lockedChapter');
    const doc = await document(await cadence.crypto.base64UrlDecode(id.slice(3)));
    const pages = [];
    for (const img of await doc.select('.reader-pages > img')) pages.push({ index: pages.length, url: await img.absUrl('src') });
    if (!pages.length) throw cadence.error('lockedChapter');
    return { pages };
  };
}
