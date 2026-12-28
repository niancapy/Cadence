export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Luscious', version: '2.0.0',
  id: 'kei.zh.luscious.5200417794129414472', lang: 'zh',
  baseUrl: 'https://www.luscious.net', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
  mirrors: ['https://members.luscious.net'],
  rateLimit: { permits: 2, periodMs: 1000 },
};

export function install() {
  async function graphql(operationName, query, variables) {
    const response = await cadence.http.post(cadence.source.baseUrl + '/graphql/nobatch/',
      JSON.stringify({ operationName, query, variables }), { headers: { 'Content-Type': 'application/json' } });
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    const result = JSON.parse(response.body);
    if (result.errors?.length) throw cadence.error('parseError');
    return result.data;
  }
  globalThis.search = async (query, page = 1) => {
    const filters = [{ name: 'language_ids', value: '+8' }];
    if (query) filters.push({ name: 'search_query', value: query });
    const data = await graphql('AlbumList',
      'query AlbumList($input: AlbumListInput!) { album { list(input: $input) { info { has_next_page } items } } }',
      { input: { display: 'date_trending', page, items_per_page: 50, filters } });
    const list = data.album.list;
    return { items: list.items.map(item => ({
      title: item.title, cover: item.cover.url, mediaId: item.url.match(/_(\d+)\/?$/)[1],
    })), hasNextPage: list.info.has_next_page };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  globalThis.getDetail = async id => {
    const data = await graphql('AlbumGet',
      'query AlbumGet($id: ID!) { album { get(id: $id) { ... on Album { title cover { url } } } } }', { id });
    const { title, cover } = data.album.get;
    return { title, cover: cover.url, desc: '仅显示原图，动画与视频请在官网查看。',
      chapters: [{ title, index: 0, chapter_id: id }] };
  };
  globalThis.getChapterPages = async (_, id) => {
    const pages = [];
    for (let page = 1; ; page++) {
      const data = await graphql('AlbumListOwnPictures',
        'query AlbumListOwnPictures($input: PictureListInput!) { picture { list(input: $input) { info { total_items } items { url_to_original thumbnails { url width } } } } }',
        { input: { page, items_per_page: 50, display: 'date_oldest', filters: [{ name: 'album_id', value: id }] } });
      const list = data.picture.list;
      for (const item of list.items) {
        const src = item.url_to_original || item.thumbnails.sort((a, b) => b.width - a.width)[0].url;
        const url = /^https?:/.test(src) ? src : 'https://ah-img.luscious.net/' + src.replace(/^\//, '');
        pages.push({ index: pages.length, url });
      }
      if (!list.items.length || pages.length >= list.info.total_items) break;
    }
    return { pages };
  };
}
