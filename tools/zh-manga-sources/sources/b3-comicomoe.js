export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Comico.moe', version: '2.0.1',
  id: 'kei.zh-hans.comicomoe.3362126562887981589', lang: 'zh-Hans',
  baseUrl: 'https://comico.moe', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 3, periodMs: 2000 },
  preferences: [{ key: 'provider', type: 'text', label: '限定来源 ID（留空显示全部）', defaultValue: '' }],
};

export function install() {
  const lang = globalThis.manifest.lang === 'zh-Hans' ? 'zh' : 'zh-hk';
  function json(response, proxy = false) {
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if ([402, 403].includes(response.status)) throw cadence.error('lockedChapter');
    if (proxy && [500, 502, 503, 504].includes(response.status)) return null;
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    const data = JSON.parse(response.body);
    if (data === null) throw cadence.error('parseError');
    return data;
  }
  async function api(path) {
    return json(await cadence.http.get(cadence.source.baseUrl + '/api' + path));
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
    const url = cadence.source.baseUrl + '/api/reader/chapters/' + id + '/open?d=' + encodeURIComponent(token);
    const open = proxyMethod => cadence.http.post(url, JSON.stringify({ proxyMethod, readerSourceId }), {
      headers: { 'Content-Type': 'application/json', Referer: cadence.source.baseUrl + '/reader/' + id },
    });
    const response = await open('all');
    const result = json(response, true);
    if (result === null) {
      const direct = json(await open('direct'));
      const atsu = direct.browserSources.find(s => s.readerSourceId === 'atsu');
      if (!atsu) throw cadence.error('networkError', String(response.status));
      const ids = /^([^:]+):([^:]+)$/.exec(atsu.externalChapterId);
      if (!ids) throw cadence.error('parseError');
      const { readChapter } = json(await cadence.http.get('https://atsu.moe/api/read/chapter?mangaId=' +
        encodeURIComponent(ids[1]) + '&chapterId=' + encodeURIComponent(ids[2])));
      const pages = readChapter.pages.sort((a, b) => (a.number ?? 0) - (b.number ?? 0));
      return { pages: pages.map(({ image }, index) => {
        const path = image.replace(/^https:\/\/cdn\.atsu\.moe\//, '/');
        if (!path || /^(?:\/\/|[a-z][\w+.-]*:)|[\\\x00-\x1f]/i.test(path)) throw cadence.error('parseError');
        const url = 'https://cdn.atsu.moe' + (path.startsWith('/') ? path : '/static/' + path);
        return { index, url, httpHeaders: { Referer: 'https://atsu.moe/' } };
      }) };
    }
    return { pages: result.pages.map((path, index) => {
      const url = path.startsWith('/') ? cadence.source.baseUrl + path : path;
      const strips = result.drmData?.[index];
      if (!strips) return { index, url };
      if (!Array.isArray(strips)) throw cadence.error('lockedChapter');
      return { index, url, imageTransform: { type: 'stripMap', axis: 'vertical', strips } };
    }) };
  };
}
