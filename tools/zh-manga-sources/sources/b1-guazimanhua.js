import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';

export const { manifest, install } = htmlSource({
  id: 'kei.zh.guazimanhua', name: '瓜子漫画', baseUrl: 'https://www.guazimanhua.com',
}, {}, {
  popular: '/category.php?sort=hits&page={page}', latest: '/category.php?sort=update&page={page}',
  search: '/category.php?keyword={q}&sort=hits&page={page}',
  items: 'article.card', link: 'a.cover-wrap', listTitle: 'h3 a', next: 'nav.pager a:contains(>)',
  title: '.mobile-comic-title, h1, meta[property="og:title"]', cover: 'img.mobile-comic-cover',
  desc: 'p.mobile-comic-desc', chapters: 'section.mobile-comic-all-chapters div.mobile-chapter-grid a',
  pages: 'section[data-reader-images] img', pageAttr: 'src',
}, function customize({ html, details }) {
  return {
    async detail(path) {
      const doc = await html(path);
      const book = await details(doc, path);
      if (!book.title) book.title = (await doc.selectFirst('img.mobile-comic-cover'))?.attr('alt');
      return book;
    },
  };
});
