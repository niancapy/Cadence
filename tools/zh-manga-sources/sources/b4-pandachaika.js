export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'PandaChaika', version: '2.0.0',
  id: 'kei.zh.pandachaika.7139811400769884559', lang: 'zh',
  upstreamPackage: 'eu.kanade.tachiyomi.extension.all.pandachaika', sourceId: '7139811400769884559',
  baseUrl: 'https://panda.chaika.moe', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
};

export function install() {
  const base = globalThis.manifest.baseUrl;
  async function get(path) {
    const response = await cadence.http.get(base + path);
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    try { return JSON.parse(response.body); }
    catch (error) {
      if (error instanceof SyntaxError) throw cadence.error('parseError');
      throw error;
    }
  }
  async function archive(id) {
    if (!/^\d+$/.test(id)) throw cadence.error('parseError');
    return get('/api?archive=' + id);
  }
  async function list(query, direct = false, id) {
    const data = await get('/search/?' + query);
    if (!Array.isArray(data.archives)) throw cadence.error('parseError');
    const rows = direct ? data.archives.filter(row => !id || String(row.id) === id).slice(0, 1) : data.archives;
    const items = rows.map(row => ({ mediaId: String(row.id), title: row.title, cover: row.thumbnail }));
    return { items, hasNextPage: !direct && data.has_next };
  }
  globalThis.getPopular = async (page = 1) => list('tags=chinese&sort=rating&apply=&json=&page=' + page);
  globalThis.getLatest = async (page = 1) => list('tags=chinese&sort=public_date&apply=&json=&page=' + page);
  globalThis.search = async (query, page = 1) => {
    const match = /^(id|ehentai|fakku|source):(.+)$/.exec(query);
    if (!match) return list('title=' + encodeURIComponent(query) +
      '&tags=chinese&filecount_from=1&filecount_to=9999&reason=&uploader=&page=' + page + '&apply=&json=');
    const [, prefix, value] = match;
    let term = value;
    if (prefix === 'id') term = (await archive(value)).title;
    if (prefix === 'ehentai') term = 'https://e-hentai.org/g/' + value.replace(/^(?:https?:\/\/)?e-hentai\.org\/g\//, '');
    if (prefix === 'fakku') term = 'https://www.fakku.net/hentai/' + value.replace(/^(?:https?:\/\/)?(?:www\.)?fakku\.net\/hentai\//, '');
    return list('qsearch=' + encodeURIComponent(term) + '&json=', true, prefix === 'id' ? value : undefined);
  };

  function archivePath(path) {
    if (!/^\/archive\/[\w.-]+(?:\/[\w.-]+)*$/.test(path) || path.includes('..') || path.split('/').includes('.')) {
      throw cadence.error('parseError');
    }
    return path;
  }
  globalThis.getDetail = async id => {
    const { download, title, posted } = await archive(id);
    if (typeof download !== 'string' || !download.includes('/download/')) throw cadence.error('parseError');
    const path = archivePath(download.split('/download/')[0]);
    const chapter_id = 'k1:' + await cadence.crypto.base64UrlEncode(path);
    return { title, cover: '', desc: '', chapters: [{ index: 0, title, chapter_id, updated_at_ms: posted * 1000 }] };
  };
  globalThis.getChapterPages = async (_, chapterId) => {
    if (!/^k1:[\w-]+$/.test(chapterId)) throw cadence.error('parseError');
    const path = archivePath(await cadence.crypto.base64UrlDecode(chapterId.slice(3)));
    const url = base + path + '/download/';
    const entries = await cadence.archive.listZipEntries({ url, headers: {} });
    if (!entries.length) throw cadence.error('parseError');
    return { pages: entries.map((archiveEntry, index) => ({ index, url, httpHeaders: {}, archiveEntry })) };
  };
}
