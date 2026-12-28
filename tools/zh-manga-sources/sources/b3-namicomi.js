export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'NamiComi', version: '2.0.0',
  id: 'kei.zh-hans.namicomi.1163192659786040070', lang: 'zh-Hans',
  baseUrl: 'https://namicomi.com', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'search', 'detail', 'pages'],
  rateLimit: { permits: 3, periodMs: 1000 },
  preferences: [{ key: 'dataSaver', type: 'switch', label: '省流画质', defaultValue: false }],
};

export function install() {
  const lang = globalThis.manifest.lang.toLowerCase();
  async function api(path, body) {
    const url = 'https://api.namicomi.com' + path;
    const response = body ? await cadence.http.post(url, JSON.stringify(body), {
      headers: { 'Content-Type': 'application/json' },
    }) : await cadence.http.get(url);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if ([402, 403].includes(response.status)) throw cadence.error('lockedChapter');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return JSON.parse(response.body);
  }
  const localized = value => value[lang] || value[globalThis.manifest.lang] || value.en || Object.values(value)[0] || '';
  function card({ id, attributes, relationships }) {
    const file = relationships.find(rel => rel.type === 'cover_art')?.attributes?.fileName;
    return { mediaId: id, title: localized(attributes.title),
      cover: file ? 'https://uploads.namicomi.com/covers/' + id + '/' + file : '' };
  }
  globalThis.search = async (query, page = 1) => {
    const result = await api('/title/search?includes[]=cover_art&availableTranslatedLanguages[]=' + lang +
      '&limit=20&offset=' + (page - 1) * 20 + (query ? '&title=' + encodeURIComponent(query) : '&order[views]=desc'));
    return { items: result.data.map(card), hasNextPage: page * 20 < result.total };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const { data } = await api('/title/' + encodeURIComponent(id) + '?includes[]=cover_art');
    const chapters = [];
    for (let offset = 0; ; offset += 200) {
      const batch = await api('/chapter?titleId=' + encodeURIComponent(id) +
        '&limit=200&offset=' + offset + '&translatedLanguages[]=' + lang + '&order[volume]=desc&order[chapter]=desc');
      if (!batch.data.length) break;
      const check = await api('/gating/check', {
        entities: batch.data.map(ch => ({ entityId: ch.id, entityType: 'chapter' })),
      });
      for (const ch of batch.data) {
        const free = check.data.attributes.map[ch.id] === true;
        chapters.push({ chapter_id: (free ? '' : 'locked-') + ch.id, index: chapters.length,
          title: (free ? '' : '🔒 ') + (ch.attributes.name || ch.attributes.chapter || '单话') });
      }
      if (offset + 200 >= batch.total || batch.data.length < 200) break;
    }
    return { ...card(data), desc: localized(data.attributes.description), chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    if (id.startsWith('locked-')) throw cadence.error('lockedChapter');
    const { data } = await api('/images/chapter/' + encodeURIComponent(id) + '?newQualities=true');
    const quality = await cadence.prefs.get('dataSaver') ? 'low' : 'source';
    const prefix = data.baseUrl + '/chapter/' + id + '/' + data.hash + '/' + quality + '/';
    return { pages: data[quality].map(({ filename }, index) => ({ index, url: prefix + filename })) };
  };
}
