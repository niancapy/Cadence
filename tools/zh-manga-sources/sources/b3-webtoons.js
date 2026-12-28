export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Webtoons.com', version: '2.0.0',
  id: 'kei.zh-hant.webtoons.2959982438613576472', lang: 'zh-Hant',
  baseUrl: 'https://www.webtoons.com', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  rateLimit: { permits: 1, periodMs: 1000 },
  preferences: [{ key: 'maxQuality', type: 'switch', label: '使用最高画质', defaultValue: true }],
};

export function install() {
  const mobile = 'https://m.webtoons.com';
  async function document(path) {
    if (!/^\/(?!\/)/.test(path)) throw cadence.error('parseError');
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(response.body, response.url);
  }
  async function key(url) {
    const path = url.replace(/^https:\/\/(?:www|m)\.webtoons\.com/, '');
    if (!/^\/(?!\/)/.test(path)) throw cadence.error('parseError');
    return 'k1:' + (await cadence.crypto.base64UrlEncode(path)).replace(/=+$/, '');
  }
  async function list(path, hasNext) {
    const doc = await document('/zh-hant/' + path);
    const items = [];
    for (const link of await doc.select('.webtoon_list li a, .challenge_lst li a')) {
      items.push({ mediaId: await key(await link.absUrl('href')),
        title: await (await link.selectFirst('.title, .subj')).text(), cover: await (await link.selectFirst('img')).absUrl('src') });
    }
    return { items, hasNextPage: hasNext ?? !!await doc.selectFirst('.paginate a[aria-current=true] + a') };
  }
  globalThis.getPopular = async (page = 1) => list('ranking/' + ['trending', 'popular', 'originals', 'canvas'][page - 1], page < 4);
  globalThis.getLatest = async () => list('originals/' +
    ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][new Date().getDay()] + '?sortOrder=UPDATE', false);
  globalThis.search = async (query, page = 1) => list('search?keyword=' + encodeURIComponent(query) + '&page=' + page);
  globalThis.getDetail = async id => {
    const path = await cadence.crypto.base64UrlDecode(id.slice(3));
    const titleNo = path.match(/[?&](?:title_no|titleNo)=(\d+)/)?.[1];
    if (!titleNo) throw cadence.error('parseError');
    const doc = await document(path);
    const type = /\/(?:canvas|challenge)\//.test(path) ? 'canvas' : 'webtoon';
    const response = await cadence.http.get(mobile + '/api/v1/' + type + '/' + titleNo + '/episodes?pageSize=99999' +
      (type === 'canvas' ? '&readingLanguageCode=zh-hant' : ''), { headers: { Referer: mobile + '/' } });
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    const chapters = [];
    for (const episode of JSON.parse(response.body).result.episodeList.reverse()) {
      chapters.push({ chapter_id: await key(episode.viewerLink), index: chapters.length, title: episode.episodeTitle,
        updated_at_ms: episode.exposureDateMillis });
    }
    return { title: await (await doc.selectFirst('h1.subj, h3.subj')).text(),
      cover: await (await doc.selectFirst('meta[property="og:image"]')).attr('content'),
      desc: await (await doc.selectFirst('#_asideDetail p.summary'))?.text() || '', chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    const doc = await document(await cadence.crypto.base64UrlDecode(id.slice(3)));
    const max = await cadence.prefs.get('maxQuality') !== false;
    const pages = [];
    for (const node of await doc.select('div#_imageList > img')) {
      const url = await node.attr('data-url');
      pages.push({ index: pages.length, httpHeaders: { Referer: cadence.source.baseUrl + '/' },
        url: max ? url.replace(/([?&])type=q90(&|$)/, (_, sep, tail) => tail ? sep : '') : url });
    }
    if (!pages.length) throw cadence.error('lockedChapter');
    return { pages };
  };
}
