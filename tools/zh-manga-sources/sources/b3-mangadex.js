export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'MangaDex', version: '1.6.9.1.3.0',
  id: 'kei.zh-hans.mangadex.5148895169070562838', lang: 'zh-Hans',
  baseUrl: 'https://mangadex.org', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages', 'lazyPages'],
  rateLimit: { permits: 3, periodMs: 1000 },
  preferences: [
    { key: 'dataSaver', type: 'switch', label: '省流画质', defaultValue: false },
    { key: 'https443', type: 'switch', label: '使用标准 HTTPS 端口', defaultValue: false },
  ],
};

export function install() {
  const lang = globalThis.manifest.lang === 'zh-Hans' ? 'zh' : 'zh-hk';
  const headers = { Accept: 'application/json', 'User-Agent': 'Cadence/1.0 (MangaDex reader)' };
  async function api(path) {
    const response = await cadence.http.get('https://api.mangadex.org' + path, { headers });
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return JSON.parse(response.body);
  }
  const localized = value => value[lang] || value.en || Object.values(value)[0] || '';
  function card({ id, attributes, relationships }) {
    const file = relationships.find(rel => rel.type === 'cover_art')?.attributes?.fileName;
    return { mediaId: id, title: localized(attributes.title),
      cover: file ? 'https://uploads.mangadex.org/covers/' + id + '/' + file + '.256.jpg' : '' };
  }
  async function list(page, order, keyword = '') {
    const result = await api('/manga?limit=32&offset=' + (page - 1) * 32 +
      '&includes[]=cover_art&availableTranslatedLanguage[]=' + lang + '&order[' + order + ']=desc' +
      (keyword ? '&title=' + encodeURIComponent(keyword) : ''));
    return { items: result.data.map(card), hasNextPage: result.offset + result.limit < result.total };
  }
  globalThis.getPopular = async (page = 1) => list(page, 'followedCount');
  globalThis.getLatest = async (page = 1) => list(page, 'latestUploadedChapter');
  globalThis.search = async (keyword, page = 1) => list(page, 'relevance', keyword);
  async function key(id, prefix) {
    if (id.startsWith('k1:')) {
      const path = await cadence.crypto.base64UrlDecode(id.slice(3));
      if (!path.startsWith(prefix)) throw cadence.error('parseError');
      id = path.slice(prefix.length);
    }
    if (!/^[a-f0-9-]+$/i.test(id)) throw cadence.error('parseError');
    return id;
  }
  globalThis.getDetail = async id => {
    const path = '/manga/' + await key(id, '/manga/');
    const { data } = await api(path + '?includes[]=cover_art');
    const chapters = [];
    for (let offset = 0; ; offset += 500) {
      const batch = await api(path + '/feed?limit=500&offset=' + offset +
        '&order[volume]=desc&order[chapter]=desc&includeFuturePublishAt=0&includeUnavailable=0&translatedLanguage[]=' + lang);
      for (const { id, attributes } of batch.data) {
        if (attributes.pages && !attributes.externalUrl) chapters.push({
          chapter_id: id, index: chapters.length, title: [attributes.chapter, attributes.title].filter(Boolean).join(' · ') || '单话',
        });
      }
      if (!batch.data.length || offset + 500 >= batch.total) break;
    }
    return { ...card(data), desc: localized(data.attributes.description), chapters };
  };
  let current;
  async function atHome(id) {
    const query = await cadence.prefs.get('https443') ? '?forcePort443=true' : '';
    const { baseUrl, chapter } = await api('/at-home/server/' + await key(id, '/chapter/') + query);
    const saver = await cadence.prefs.get('dataSaver') && chapter.dataSaver?.length;
    const path = baseUrl + (saver ? '/data-saver/' : '/data/') + chapter.hash + '/';
    current = { id, path, files: saver ? chapter.dataSaver : chapter.data, expires: Date.now() + 300000 };
    return current;
  }
  globalThis.getChapterPages = async (_, id) => {
    const { files } = await atHome(id);
    return { pages: files.map((_, index) => ({ index, lazy: true, pageToken: String(index) })) };
  };
  globalThis.resolvePageUrl = async (_, id, token) => {
    const host = current?.id === id && Date.now() < current.expires ? current : await atHome(id);
    if (!/^\d+$/.test(token) || !host.files[token]) throw cadence.error('parseError');
    return { url: host.path + host.files[token] };
  };
}
