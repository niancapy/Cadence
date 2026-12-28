export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Gallery Epic', version: '2.0.0',
  id: 'kei.zh.galleryepic.4370512651306488776', lang: 'zh',
  baseUrl: 'https://galleryepic.com', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
};

export function install() {
  async function document(path) {
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return cadence.html.parse(response.body, response.url);
  }
  globalThis.search = async (query, page = 1) => {
    const doc = await document('/zh/cosplays/' + page);
    const items = [];
    for (const row of await doc.select('a[href^="/zh/cosplay/"]')) {
      const image = await row.selectFirst('img');
      if (!image) continue;
      const title = await image.attr('alt');
      if (!title.includes(query)) continue;
      const path = await row.attr('href');
      items.push({ title, mediaId: (await cadence.crypto.base64UrlEncode(path)).replace(/=+$/, ''),
        cover: await image.absUrl('src') });
    }
    return { items, hasNextPage: !!await doc.selectFirst('a[href="/zh/cosplays/' + (page + 1) + '"]') };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const path = await cadence.crypto.base64UrlDecode(id);
    if (!path.startsWith('/zh/cosplay/')) throw cadence.error('parseError');
    const doc = await document(path);
    const title = await (await doc.selectFirst('h1, title')).text();
    const image = await doc.selectFirst('meta[property="og:image"]');
    return { title, cover: image ? await image.attr('content') : '', desc: '请在官网查看公开预览。',
      chapters: [{ index: 0, chapter_id: id, title: '官方阅读（DRM）' }] };
  };
  globalThis.getChapterPages = async () => {
    throw cadence.error('lockedChapter', '受商业 DRM 保护，请在内置浏览器中打开官方站点阅读');
  };
}
