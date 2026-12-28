export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'ToonLook', version: '2.0.0',
  id: 'kei.zh.toonlook.5303680762449162883', lang: 'zh',
  baseUrl: 'https://toonlook.com', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
};

export function install() {
  async function get(path) {
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return response;
  }
  async function document(path) {
    const response = await get(path);
    return cadence.html.parse(response.body, response.url);
  }
  const slug = href => href.split('?')[0].split('/').filter(Boolean).pop();
  globalThis.search = async (query, page = 1) => {
    const doc = await document((query ? '/' : '/manhwa/') + (page > 1 ? 'page/' + page + '/' : '') +
      (query ? '?s=' + encodeURIComponent(query) : '?sortby=popular'));
    const items = [];
    for (const row of await doc.select('.manga-item')) {
      if (!await row.selectFirst('img.mangora-flag--card[alt=中文]')) continue;
      const link = await row.selectFirst('a.manga-item__link');
      items.push({ mediaId: slug(await link.attr('href')), title: await link.text(),
        cover: await (await row.selectFirst('img.manga-item__img-inner')).absUrl('src') });
    }
    return { items, hasNextPage: !!await doc.selectFirst('a.next') };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const doc = await document('/manhwa/' + encodeURIComponent(id) + '/');
    const chapters = [];
    for (const row of await doc.select('a.chapter-item')) {
      if (!(await row.attr('data-langs')).split(' ').includes('zh')) continue;
      chapters.push({ index: chapters.length, chapter_id: slug(await row.attr('href')),
        title: await row.attr('data-title-zh') || await (await row.selectFirst('.chapter-item__name')).text() });
    }
    return { chapters, title: await (await doc.selectFirst('.manga-titles h1')).text(),
      cover: await (await doc.selectFirst("img[src*='/img/cover/']")).absUrl('src'),
      desc: await (await doc.selectFirst('.manga-desc__content'))?.text() || '' };
  };
  globalThis.getChapterPages = async (_, id) => {
    const response = await get('/' + encodeURIComponent(id) + '?lang=zh');
    const raw = response.body.match(/chapterData\s*=\s*(\{[\s\S]*?\})\s*;/)?.[1];
    if (!raw) throw cadence.error('parseError');
    const data = JSON.parse(raw);
    const pages = [];
    for (const item of JSON.parse(await cadence.crypto.base64Decode(data.data))) {
      const url = data.base + '/' + item.src;
      const page = { index: pages.length, url };
      if (data.imageScramble?.enabled) {
        const { salt, stripHeight = 500 } = data.imageScramble;
        const parts = url.split('?')[0].toLowerCase().split('/').slice(3).filter(Boolean);
        const start = parts.indexOf(data.lang.toLowerCase());
        const key = (start >= 0 && parts.length >= start + 4 ? parts.slice(start, start + 4) : parts.slice(-4)).join('/');
        const digest = await cadence.crypto.sha256(salt + '|' + stripHeight + '|' + key);
        page.imageTransform = { type: 'shuffledStrips', stripHeight, prng: 'mulberry32', seed: parseInt(digest.slice(0, 8), 16) };
      }
      pages.push(page);
    }
    return { pages };
  };
}
