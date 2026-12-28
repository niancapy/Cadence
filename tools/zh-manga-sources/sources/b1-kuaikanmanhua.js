import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh-hans.kuaikanmanhua', name: '快看漫画', lang: 'zh-Hans', baseUrl: 'https://www.kuaikanmanhua.com',
}, zhTemplates.kuaikanmanhua, {}, function customize(host, create) {
  const { html, failure } = host;
  async function payload(path) {
    const doc = await html(path);
    const script = (await doc.select('script')).map(node => node.data()).find(s => /__NUXT__\s*=/.test(s));
    if (!script) throw failure('parseError', '未找到漫画数据');
    if (script.length > 4194304) throw failure('parseError', '页面数据过大');
    // Nuxt also emits a.name=value. Normalize only outside string literals.
    const normalized = script.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|([\w$]+)\.([\w$]+)\s*=/g,
      (raw, name, key) => name && key !== '__NUXT__' ? name + '[' + JSON.stringify(key) + ']=' : raw);
    return host.parseNuxtIife(normalized).data[0];
  }
  const site = create(host);
  return {
    async list(mode, page, keyword) {
      if (keyword) return site.list(mode, page, keyword);
      const data = await payload('/tag/0?region=1&pays=0&state=0&sort=' + (mode === 'latest' ? 3 : 2) + '&page=' + page);
      const rows = data.dataList.map(book => ({
        url: '/web/topic/' + book.id, title: book.title, cover: book.vertical_image_url,
      }));
      return { rows, hasNextPage: page * data.count < data.total };
    },
    async detail(path) {
      const data = await payload(path);
      const book = data.topicInfo ?? data.res.data.topic_info;
      const parseDate = value => {
        if (typeof value === 'number' && Number.isFinite(value) && value > 0) {
          return value > 1e11 ? Math.trunc(value) : Math.trunc(value * 1000);
        }
        const match = typeof value === 'string' && value.trim().match(/^(\d{2,4})-(\d{1,2})-(\d{1,2})$/);
        if (!match) return undefined;
        const year = Number(match[1]) < 100 ? 2000 + Number(match[1]) : Number(match[1]);
        return Date.UTC(year, Number(match[2]) - 1, Number(match[3]));
      };
      const chapters = (data.comicList ?? data.comics ?? book.comics).map(ch => {
        const updated = parseDate(ch.created_at);
        return {
          title: ch.title, url: '/web/comic/' + ch.id,
          ...(updated !== undefined ? { updated_at_ms: updated } : {}),
        };
      }).reverse();
      return { title: book.title, cover: book.vertical_image_url, author: book.user?.nickname, desc: book.description, chapters };
    },
    async pages(path) {
      const data = await payload(path.replace('/web/comic/', '/webs/comic-next/'));
      const info = data.comicInfo ?? data.res?.data?.comic_info;
      if (!info) throw failure('parseError', '未找到章节图片');
      if (info.locked || info.is_pay_comic || info.need_vip) throw failure('lockedChapter', '付费章节');
      const images = info.comicImages ?? info.comic_images ?? [];
      return images.map(image => image.url1280 || image.url).filter(Boolean);
    },
  };
});
