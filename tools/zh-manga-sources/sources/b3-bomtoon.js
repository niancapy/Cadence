export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Bomtoon', version: '2.0.0',
  id: 'kei.zh.bomtoon.9207103068191035927', lang: 'zh',
  baseUrl: 'https://www.bomtoon.tw', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 2, periodMs: 1000 },
  preferences: [{ key: 'showPaid', type: 'switch', label: '显示付费章节', defaultValue: false }],
};

export function install() {
  async function api(path, body) {
    const url = cadence.source.baseUrl + '/api/balcony-api-v2' + path;
    const headers = { 'x-balcony-id': 'BOMTOON_TW', 'x-platform': 'WEB', 'Content-Type': 'application/json' };
    const response = body ? await cadence.http.post(url, JSON.stringify(body), { headers }) : await cadence.http.get(url, { headers });
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if ([402, 403].includes(response.status)) throw cadence.error('lockedChapter');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return JSON.parse(response.body).data;
  }
  const card = item => ({ mediaId: item.alias, title: item.title, cover: item.thumbnails[0]?.imagePath || '' });
  async function list(page, sort) {
    const ids = await api('/contents/tab/genre/COMIC?sort=' + sort);
    const slice = ids.slice((page - 1) * 100, page * 100);
    const data = slice.length ? await api('/contents/tab/details', {
      contentsIds: slice.join(','), contentsThumbnailType: 'MAIN', contentsType: 'COMIC',
    }) : [];
    return { items: data.map(card), hasNextPage: page * 100 < ids.length };
  }
  globalThis.getPopular = async (page = 1) => list(page, 'POPULAR');
  globalThis.getLatest = async (page = 1) => list(page, 'LATEST');
  const cursors = new Map();
  globalThis.search = async (query, page = 1) => {
    const data = await api('/search/all?searchText=' + encodeURIComponent(query) +
      '&isIncludeAdult=true&size=100&isCheckDevice=true&contentsThumbnailType=MAIN&sort=POPULAR&page=' +
      (page === 1 ? '0' : '1&nextPagination=' + cursors.get(query)));
    cursors.set(query, data.nextPagination);
    return { items: data.contents.filter(item => item.type !== 'NOVEL').map(card), hasNextPage: data.hasNext };
  };
  const content = id => api('/contents/' + encodeURIComponent(id) + '?isNotLoginAdult=true');
  const paid = episode => (episode.eventPossessionCoin ?? episode.possessionCoin) > 0;
  globalThis.getDetail = async id => {
    const data = await content(id);
    const show = await cadence.prefs.get('showPaid');
    const chapters = data.episodes.filter(ep => show || !paid(ep)).map((ep, index) => ({
      chapter_id: ep.alias, index, title: (paid(ep) ? '🔒 ' : '') + ep.title,
    }));
    if (!chapters.length && data.episodes.length) throw cadence.error('lockedChapter');
    return { ...card(data), desc: data.description || '', chapters };
  };
  globalThis.getChapterPages = async (id, chapter) => {
    const ep = (await content(id)).episodes.find(item => item.alias === chapter);
    if (!ep || paid(ep)) throw cadence.error('lockedChapter');
    if (ep.isLogin) throw cadence.error('loginRequired');
    const path = encodeURIComponent(id) + '/' + encodeURIComponent(chapter);
    const viewer = await api('/contents/viewer/' + path + '?isNotLoginAdult=true');
    if (viewer.isEncryptedImage) throw cadence.error('lockedChapter');
    const key = viewer.isScramble ? await api('/contents/images/' + path, { line: viewer.images[0].line }) : null;
    const pages = [];
    for (const image of viewer.images) {
      const page = { index: pages.length, url: image.imagePath };
      if (key) {
        const order = JSON.parse(await cadence.crypto.aesDecrypt({
          cipher: 'CBC', key, iv: key.slice(0, 16), ciphertext: image.point,
        }));
        if (order.length !== 16 || new Set(order).size !== 16) throw cadence.error('parseError');
        const mapping = Array.from({ length: 16 }, (_, dst) => order.indexOf(dst));
        if (mapping.includes(-1)) throw cadence.error('parseError');
        page.imageTransform = { type: 'tileGrid', cols: 4, rows: 4, mapping };
      }
      pages.push(page);
    }
    return { pages };
  };
}
