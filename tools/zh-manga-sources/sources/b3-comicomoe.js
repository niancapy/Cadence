export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Comico.moe', version: '2.0.0',
  id: 'kei.zh-hans.comicomoe.3362126562887981589', lang: 'zh-Hans',
  baseUrl: 'https://comico.moe', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 3, periodMs: 2000 },
  preferences: [{ key: 'provider', type: 'text', label: '限定来源 ID（留空显示全部）', defaultValue: '' }],
};

export function install() {
  const lang = globalThis.manifest.lang === 'zh-Hans' ? 'zh' : 'zh-hk';
  async function api(path, body, referer) {
    const url = cadence.source.baseUrl + '/api' + path;
    const response = body ? await cadence.http.post(url, JSON.stringify(body), {
      headers: { 'Content-Type': 'application/json', Referer: cadence.source.baseUrl + referer },
    }) : await cadence.http.get(url);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if ([402, 403].includes(response.status)) throw cadence.error('lockedChapter');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return JSON.parse(response.body);
  }
  const card = item => ({ mediaId: String(item.id), title: item.title, cover: item.coverUrl });
  async function list(page, route, latest = false) {
    const result = await api(route + '&contentRating=safe&limit=24&offset=' + (page - 1) * 24);
    const items = (latest ? result : result.items).map(card);
    return { items, hasNextPage: latest ? items.length === 24 : page * 24 < result.total };
  }
  globalThis.getPopular = async (page = 1) => list(page, '/manga?source=all&sort=popular');
  globalThis.getLatest = async (page = 1) => list(page, '/stats/titles?sort=latest&language=' + lang + '&languages=' + lang, true);
  globalThis.search = async (query, page = 1) => list(page, '/manga?source=all&q=' + encodeURIComponent(query));
  globalThis.getDetail = async id => {
    if (id.startsWith('k1:')) id = (await cadence.crypto.base64UrlDecode(id.slice(3))).split('/').pop();
    const path = '/manga/' + encodeURIComponent(id);
    const book = await api(path);
    const providers = await api(path + '/sources');
    const selected = await cadence.prefs.get('provider');
    const chapters = [];
    for (const { sourceId, readableChapterCount } of providers) {
      if (readableChapterCount <= 0 || (selected && selected !== sourceId)) continue;
      for (let offset = 0; ; offset += 100) {
        const result = await api(path + '/chapters?source=' + encodeURIComponent(sourceId) +
          '&language=' + lang + '&limit=100&offset=' + offset);
        for (const ch of result.items) {
          const key = await cadence.crypto.base64UrlEncode('/reader/' + sourceId + '/' + ch.id);
          chapters.push({ chapter_id: 'k1:' + key.replace(/=+$/, ''), index: chapters.length, title: ch.title || '第 ' + ch.number + ' 话' });
        }
        if (!result.items.length || offset + 100 >= result.total) break;
      }
    }
    return { ...card(book), desc: book.description || '', chapters };
  };
  globalThis.getChapterPages = async (_, key) => {
    const path = await cadence.crypto.base64UrlDecode(key.slice(3));
    const match = path.match(/^\/reader\/([\w.-]+)\/([\w.-]+)$/);
    if (!match) throw cadence.error('parseError');
    const [, readerSourceId, id] = match;
    const { token } = await api('/reader/access/' + id);
    const result = await api('/reader/chapters/' + id + '/open?d=' + encodeURIComponent(token),
      { proxyMethod: 'all', readerSourceId }, '/reader/' + id);
    return { pages: result.pages.map((path, index) => {
      const url = path.startsWith('/') ? cadence.source.baseUrl + path : path;
      const strips = result.drmData?.[index];
      if (!strips) return { index, url };
      if (!Array.isArray(strips)) throw cadence.error('lockedChapter');
      return { index, url, imageTransform: { type: 'stripMap', axis: 'vertical', strips } };
    }) };
  };
}
