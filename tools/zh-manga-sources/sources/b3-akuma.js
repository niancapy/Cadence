export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Akuma', version: '2.0.0',
  id: 'kei.zh.akuma.7558912456429140642', lang: 'zh',
  baseUrl: 'https://akuma.moe', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
  rateLimit: { permits: 1, periodMs: 2100 },
  preferences: [{ key: 'fullTitle', type: 'switch', label: '保留完整标题', defaultValue: true }],
};

export function install() {
  const cursors = new Map();
  async function request(path, csrf, body) {
    const url = cadence.source.baseUrl + path;
    const response = csrf ? await cadence.http.post(url, body, { headers: {
      'X-CSRF-TOKEN': csrf, 'X-Requested-With': 'XMLHttpRequest', Referer: cadence.source.baseUrl + '/',
    } }) : await cadence.http.get(url);
    if ([403, 503].includes(response.status) || /cf-chl-|Just a moment|proof.of.work|pow-challenge|captcha/i.test(response.body)) {
      throw cadence.error('challengeRequired');
    }
    if (response.status === 401 || /Login required for more/.test(response.body)) throw cadence.error('loginRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return response;
  }
  async function token(response) {
    const doc = await cadence.html.parse(response.body, response.url);
    const meta = await doc.selectFirst('head meta[name=csrf-token]');
    if (!meta) throw cadence.error('challengeRequired');
    return meta.attr('content');
  }
  globalThis.search = async (query, page = 1) => {
    const path = '/?q=' + encodeURIComponent(('language:chinese$ ' + query).trim()) +
      (page > 1 ? '&cursor=' + encodeURIComponent(cursors.get(query)) : '');
    const response = await request(path, await token(await request('/')), { view: '3' });
    const doc = await cadence.html.parse(response.body, response.url);
    const items = [];
    const full = await cadence.prefs.get('fullTitle') !== false;
    for (const row of await doc.select('.post-loop li')) {
      const link = await row.selectFirst('a[href*=/g/]');
      const title = await (await row.selectFirst('.overlay-title')).text();
      items.push({ mediaId: (await link.attr('href')).split('/g/')[1].split('/')[0],
        title: full ? title : title.split('|')[0].trim(), cover: await (await row.selectFirst('img')).absUrl('src') });
    }
    const next = await doc.selectFirst('.page-item a[rel=next]');
    if (next) cursors.set(query, decodeURIComponent((await next.attr('href')).match(/[?&]cursor=([^&]+)/)[1]));
    return { items, hasNextPage: !!next };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const response = await request('/g/' + encodeURIComponent(id));
    const doc = await cadence.html.parse(response.body, response.url);
    const title = await (await doc.selectFirst('.entry-title')).text();
    const image = await doc.selectFirst('meta[property="og:image"]');
    return { title, cover: image ? await image.attr('content') : '', desc: '',
      chapters: [{ index: 0, title, chapter_id: id }] };
  };
  globalThis.getChapterPages = async (_, id) => {
    const response = await request('/g/' + encodeURIComponent(id) + '/1');
    const endpoint = response.body.match(/\brdr_ajx\s*=\s*"([^"]+)"/)?.[1];
    const base = response.body.match(/\bimg_prt\s*=\s*"([^"]+)"/)?.[1];
    if (!endpoint || !base) throw cadence.error('challengeRequired');
    const path = endpoint.startsWith(cadence.source.baseUrl + '/') ? endpoint.slice(cadence.source.baseUrl.length) : endpoint;
    if (!/^\/(?!\/)/.test(path)) throw cadence.error('parseError');
    const result = await request(path, await token(response), '');
    return { pages: JSON.parse(result.body).map((name, index) => ({ index, url: base + '/' + name })) };
  };
}
