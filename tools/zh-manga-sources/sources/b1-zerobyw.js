import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';

export const { manifest, install } = htmlSource({
  id: 'kei.zh.zerobyw', name: 'zero搬运网', baseUrl: 'http://www.zerobyw33.com', contentWarning: 'mixed',
  mirrors: ['https://www.zerobyw33.com'],
}, {}, {
  popular: '/pc/pc/?page={page}', latest: false, search: '/pc/pc/?keyword={q}&page={page}',
  items: 'a[href*="/details/?kuid="]', next: 'a:contains(下一页)', listTitle: 'h3',
  chapters: 'div.grid a[href*="/view/index.php"]', title: 'main h1', cover: 'main img.object-contain',
  desc: 'p[x-ref=summaryText]', pages: '#image-container img.manga-image', pageAttr: 'src',
}, function customize({ html, text, images, failure }) {
  return {
    async pages(path) {
      const doc = await html(path);
      const pages = await images(doc, path);
      if (pages.length) return pages;
      const message = await text(doc, 'div#messagetext > p, main + div p');
      if (/登录|登入/.test(message)) throw failure('loginRequired', '请登录');
      if (/付费|购买|VIP/i.test(message)) throw failure('lockedChapter', '付费章节');
      throw failure('parseError', '未找到章节图片');
    },
  };
});
