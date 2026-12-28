import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';

export const { manifest, install } = htmlSource({
  id: 'kei.zh.jiulingmanhua', name: '90漫画网', baseUrl: 'https://www.90mh.cc', contentWarning: 'mixed',
  rateLimit: { permits: 2, periodMs: 1000 },
}, {}, {
  popular: '/list/click/?page={page}', latest: '/list/update/?page={page}', search: '/search/?keywords={q}&page={page}',
  items: '#contList > li, li.list-comic', link: 'p > a, h3 > a', next: 'ul.pagination > li.next:not(.disabled)',
  title: '.view-sub h1.title', chapters: 'ul.Drama li > a', cover: '#Cover mip-img',
  author: 'dl.pic_zi:has(dt:contains(作者)) dd', desc: 'p.txtDesc', lazyPages: true,
}, function customize(host) {
  const { config, failure, text, image, details, cards, format } = host;
  async function read(path) {
    try {
      return await host.html(path);
    } catch (error) {
      if (error.message === 'HTTP 403') throw failure('challengeRequired', '请在站点验证');
      throw error;
    }
  }
  async function picture(doc) {
    return image(await doc.selectFirst('#chapter-image img'));
  }
  return {
    async list(mode, page, keyword) {
      return cards(await read(format(config[mode], page, keyword)), mode);
    },
    async detail(path) { return details(await read(path), path); },
    async pages(path) {
      const doc = await read(path);
      const count = Number(await text(doc, '#k_total'));
      if (!Number.isInteger(count) || count < 1 || count > 10000 || !path.endsWith('.html')) {
        throw failure('parseError', '无效章节页数');
      }
      const first = await picture(doc);
      return Array.from({ length: count }, (_, i) => i ? { path: path.slice(0, -5) + '-' + (i + 1) + '.html' } : { url: first });
    },
    async resolve(page) { return page.path ? picture(await read(page.path)) : page.url; },
  };
});
