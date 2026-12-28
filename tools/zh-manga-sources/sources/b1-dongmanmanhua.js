import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';

export const { manifest, install } = htmlSource({
  id: 'kei.zh-hans.dongmanmanhua', name: 'Dongman Manhua', lang: 'zh-Hans', baseUrl: 'https://www.dongmanmanhua.cn',
}, {}, {
  popular: '/dailySchedule', latest: '/dailySchedule?sortOrder=UPDATE&webtoonCompleteType=ONGOING',
  search: '/search?keyword={q}{paged:&page={page}}',
  items: 'div#dailyList .daily_section li a[href], div.daily_lst.comp li a[href]',
  searchSelector: '#content > div.card_wrap.search ul:not(#filterLayer) li a[href]',
  searchNext: 'div.more_area, div.paginate a[onclick] + a',
  chapters: 'ul#_listUl li', chapterLink: 'a', chapterName: 'span.subj span',
  chapterNext: 'div.paginate a[onclick] + a', title: 'h1.subj, h3.subj',
  cover: '.detail_header > span.thmb img, meta[property="og:image"]', desc: 'p.summary',
  pages: 'div#_imageList > img', pageAttr: 'data-url',
}, function customize({ html, text, config, format }) {
  return {
    async list(mode, page, keyword) {
      const doc = await html(format(config[mode], page, keyword));
      let selector = mode === 'search' ? config.searchSelector : config.items;
      if (mode === 'latest') {
        const days = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY'];
        const day = new Date(Date.now() + 8 * 3600000).getUTCDay();
        selector = 'div#dailyList > div._list_' + days[day] + ' li > a[href]';
      }
      const rows = [];
      for (const link of await doc.select(selector)) {
        const title = await text(link, 'p.subj');
        const href = link.attr('href');
        if (!title || !href || /[\x00-\x1f\x7f]/.test(href)) continue;
        const img = await link.selectFirst('img');
        rows.push({ url: link.absUrl('href'), title, cover: img?.absUrl('src') });
      }
      return { rows, hasNextPage: mode === 'search' && !!await doc.selectFirst(config.searchNext) };
    },
  };
});
