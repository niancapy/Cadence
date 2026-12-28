export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Pixiv', version: '2.0.0',
  id: 'kei.zh.pixiv.6934645150441404855', lang: 'zh',
  baseUrl: 'https://www.pixiv.net', nsfw: false, contentWarning: 'mixed',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  preferences: [
    { key: 'original', type: 'switch', label: '原图', defaultValue: true },
    { key: 'authors', type: 'switch', label: '按作者搜索', defaultValue: false },
  ],
};

export function install() {
  const lang = globalThis.manifest.lang;
  const headers = { Referer: 'https://www.pixiv.net/', 'Accept-Language': lang };
  async function api(path) {
    const url = cadence.source.baseUrl + path + (path.includes('?') ? '&' : '?') + 'lang=' + lang;
    const response = await cadence.http.get(url, { headers: { ...headers, Accept: 'application/json' } });
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if ([401, 403].includes(response.status) || /\/login/.test(response.url)) throw cadence.error('loginRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    const json = JSON.parse(response.body);
    if (json.error) throw cadence.error(/login|ログイン|登录|登入/i.test(json.message) ? 'loginRequired' : 'parseError');
    return json.body;
  }
  const card = item => ({ mediaId: String(item.id), title: item.title,
    cover: item.url || item.urls?.regular || '', coverHeaders: headers });
  async function list(path) {
    const { illusts } = await api(path);
    const items = illusts.filter(item => item.is_ad_container !== 1 && item.type !== '2').map(card);
    return { items, hasNextPage: illusts.length > 0 };
  }
  globalThis.getLatest = async (page = 1) => list('/touch/ajax/latest?type=manga&p=' + page);
  globalThis.search = async (query, page = 1) => {
    if (!await cadence.prefs.get('authors')) {
      return list('/touch/ajax/search/illusts?word=' + encodeURIComponent(query) + '&s_mode=s_tag&type=manga&p=' + page);
    }
    const url = cadence.source.baseUrl + '/search/users?s_mode=s_usr&nick=' + encodeURIComponent(query) + '&i=1&comment=&p=' + page;
    const response = await cadence.http.get(url, { headers: {
      ...headers, 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36',
    } });
    if ([401, 403].includes(response.status) || /\/login/.test(response.url)) throw cadence.error('loginRequired');
    const doc = await cadence.html.parse(response.body, response.url);
    const script = await doc.selectFirst('script#__NEXT_DATA__');
    if (!script) throw cadence.error('parseError');
    const { userIds, userData } = JSON.parse(script.data()).props.pageProps;
    return { items: userIds.map(id => ({
      mediaId: 'user-' + id, title: userData?.users[id]?.name || '作者 ' + id,
      cover: userData?.users[id]?.imageBig || '', coverHeaders: headers,
    })), hasNextPage: userIds.length > 0 };
  };
  globalThis.getPopular = async (page = 1) => {
    const { ranking } = await api('/touch/ajax/ranking/illust?mode=daily&type=manga&page=' + page);
    if (!ranking.length) return { items: [], hasNextPage: false };
    const params = ranking.map(item => 'illust_ids[]=' + encodeURIComponent(item.illustId)).join('&');
    const { illust_details } = await api('/touch/ajax/illust/details/many?' + params);
    return { items: illust_details.map(card), hasNextPage: true };
  };
  globalThis.getDetail = async id => {
    if (/^user-\d+$/.test(id)) {
      const user = id.slice(5);
      const info = await api('/ajax/user/' + user + '?full=1');
      const chapters = [];
      for (let page = 1; ; page++) {
        const { illusts } = await api('/touch/ajax/user/illusts?type=manga&id=' + user + '&p=' + page);
        if (!illusts.length) break;
        for (const item of illusts) {
          if (item.is_ad_container !== 1) chapters.push({ chapter_id: String(item.id), title: item.title, index: chapters.length });
        }
      }
      return { title: info.name, cover: info.imageBig, coverHeaders: headers, desc: info.comment || '', chapters };
    }
    const item = await api('/ajax/illust/' + encodeURIComponent(id));
    return { ...card(item), desc: item.description || '', author: item.userName,
      chapters: [{ chapter_id: id, title: item.title, index: 0 }] };
  };
  globalThis.getChapterPages = async (_, id) => {
    const data = await api('/ajax/illust/' + encodeURIComponent(id) + '/pages');
    const original = await cadence.prefs.get('original') !== false;
    return { pages: data.map(({ urls }, index) => ({
      index, url: original ? urls.original : urls.regular, httpHeaders: headers,
    })) };
  };
}
