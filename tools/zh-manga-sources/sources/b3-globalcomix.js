export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'GlobalComix', version: '1.6.4.1.3.0',
  id: 'kei.zh-hans.globalcomix.7151191693036508367', lang: 'zh-Hans',
  baseUrl: 'https://globalcomix.com', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 3, periodMs: 1000 },
  preferences: [
    { key: 'dataSaver', type: 'switch', label: '省流画质', defaultValue: false },
    { key: 'showLocked', type: 'switch', label: '显示付费章节', defaultValue: false },
  ],
};

export function install() {
  async function api(path) {
    const headers = {
      Accept: 'application/json', 'x-gc-identmode': 'cookie',
      'x-gc-client': 'gck_d0f170d5729446dcb3b55e6b3ebc7bf6',
    };
    const response = await cadence.http.get('https://api.globalcomix.com/v1' + path, { headers });
    if (response.status === 401) throw cadence.error('loginRequired');
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 402 || response.status === 403) throw cadence.error('lockedChapter');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return JSON.parse(response.body).payload;
  }
  const card = manga => ({ mediaId: String(manga.id), title: manga.name, cover: manga.image_url || '' });
  async function list(page, params) {
    const data = await api('/comics?lang_id[]=cn&p=' + page + params);
    return { items: data.results.map(card), hasNextPage: page < data.pagination.total_pages };
  }
  globalThis.getPopular = async (page = 1) => list(page, '');
  globalThis.getLatest = async (page = 1) => list(page, '&sort=recent');
  globalThis.search = async (query, page = 1) => list(page, '&sort=relevance&q=' + encodeURIComponent(query));
  async function legacy(id, prefix) {
    const path = await cadence.crypto.base64UrlDecode(id.slice(3));
    if (!path.startsWith(prefix)) throw cadence.error('parseError');
    return encodeURIComponent(path.slice(prefix.length));
  }
  globalThis.getDetail = async id => {
    const path = id.startsWith('k1:') ? '/read/' + await legacy(id, '/c/') : '/comics/' + encodeURIComponent(id);
    const { results: manga } = await api(path);
    const { results } = await api('/comics/' + manga.id + '/releases?lang_id=cn&all=true');
    const showLocked = await cadence.prefs.get('showLocked');
    const chapters = results.filter(ch => showLocked || ch.premium_only !== 1).map((ch, index) => ({
      chapter_id: (ch.premium_only === 1 ? 'locked-' : '') + ch.key, index,
      title: (ch.premium_only === 1 ? '🔒 ' : '') + (ch.title || ch.chapter),
    }));
    if (!chapters.length && results.length) throw cadence.error('lockedChapter');
    return { ...card(manga), desc: manga.description || '', chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    if (id.startsWith('locked-')) throw cadence.error('lockedChapter');
    const key = id.startsWith('k1:') ? await legacy(id, '/read/') : encodeURIComponent(id);
    const { results } = await api('/readV2/' + key);
    if (results.premium_only === 1 || results.page_objects.some(p => p.is_page_paid)) throw cadence.error('lockedChapter');
    const saver = await cadence.prefs.get('dataSaver');
    return { pages: results.page_objects.map((p, index) => ({
      index, url: saver ? p.mobile_image_url : p.desktop_image_url,
    })) };
  };
}
