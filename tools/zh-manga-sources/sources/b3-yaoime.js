export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Yaoi.me', version: '2.0.0',
  id: 'kei.zh.yaoime.5795748004620209296', lang: 'zh',
  baseUrl: 'https://yaoi.me', nsfw: true, contentWarning: 'nsfw',
  capabilities: ['popular', 'search', 'detail', 'pages'],
  preferences: [{ key: 'dedupe', type: 'switch', label: '每章仅显示一个中文版本', defaultValue: false }],
};

export function install() {
  async function get(path) {
    const response = await cadence.http.get(cadence.source.baseUrl + path);
    if (/cf-chl-|Just a moment/.test(response.body)) throw cadence.error('challengeRequired');
    if (response.status === 401) throw cadence.error('loginRequired');
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return { doc: await cadence.html.parse(response.body, response.url), body: response.body };
  }
  globalThis.search = async (query, page = 1) => {
    const { doc } = await get('/browse?langs=zh&page=' + page + '&q=' + encodeURIComponent(query));
    const covers = new Map();
    for (const tile of await doc.select('a.tile:has(img)')) {
      covers.set(await tile.attr('href'), await (await tile.selectFirst('img')).absUrl('src'));
    }
    const items = [];
    for (const link of await doc.select('a.card-title')) {
      const href = await link.attr('href');
      items.push({ mediaId: href.split('/')[2], title: await link.text(), cover: covers.get(href) || '' });
    }
    return { items, hasNextPage: !!await doc.selectFirst('nav a[rel=next]') };
  };
  globalThis.getPopular = async page => globalThis.search('', page);
  function groups(body) {
    const stream = [...body.matchAll(/self\.__next_f\.push\(\[1,\s*("(?:[^"\\]|\\.)*")\]\)/g)]
      .map(match => JSON.parse(match[1])).join('');
    for (const line of stream.split('\n')) {
      const record = line.match(/^[\da-f]+:([\[{].*)$/i);
      if (!record) continue;
      const stack = [JSON.parse(record[1])];
      while (stack.length) {
        const node = stack.pop();
        if (Array.isArray(node.groups)) return node.groups;
        for (const value of Object.values(node)) if (value && typeof value === 'object') stack.push(value);
      }
    }
    throw cadence.error('parseError');
  }
  globalThis.getDetail = async id => {
    const { doc, body } = await get('/series/' + encodeURIComponent(id));
    const schema = await doc.select('script[type="application/ld+json"]');
    const series = schema.flatMap(node => JSON.parse(node.data())).find(node => node['@type'] === 'ComicSeries');
    const dedupe = await cadence.prefs.get('dedupe');
    const chapters = [];
    for (const group of groups(body)) {
      for (const variant of group.variants) {
        if (variant.lang !== 'zh') continue;
        chapters.push({ chapter_id: variant.s + '-' + variant.id, title: group.label, index: chapters.length });
        if (dedupe) break;
      }
    }
    return { title: series.name, cover: series.image, desc: series.description || '', chapters };
  };
  globalThis.getChapterPages = async () => {
    throw cadence.error('lockedChapter', '阅读接口需要站点专用签名，请在官方站点阅读');
  };
}
