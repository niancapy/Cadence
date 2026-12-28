import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { dm5 } from '../../keiyoushi-converter/engines/multisrc/html.mjs';

export function dm5Source(metadata) {
  return htmlSource({
    ...metadata, contentWarning: 'mixed', preferences: [
      { key: 'showR18Default', label: '显示成人内容', type: 'switch', defaultValue: false },
      { key: 'sortChapter', label: '按章节编号倒序', type: 'switch', defaultValue: false },
    ],
  }, { create: dm5, codecs: ['unpackPackedJs'] }, {
    headers: { 'Accept-Language': 'zh-TW', 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:143.0) Gecko/20100101 Firefox/143.0' },
    popular: '/manhua-list-p{page}/', latest: '/manhua-list-s2-p{page}/',
    search: '/search?title={q}&language=1&page={page}',
    items: 'ul.mh-list > li > div.mh-item', searchSelector: 'ul.mh-list > li, div.banner_detail_form',
    link: '.title > a', next: '.page-pagination a:contains(>)',
    pages: 'div#barChapter > img.load-src', pageAttr: 'data-src', locked: 'div.view-pay-form',
    lazyPages: true, optInCookie: 'isAdult=1',
  }, function customize(host, create) {
    const { html, text, image, failure } = host;
    return {
      ...create(host),
      async detail(path) {
        let doc = await html(path);
        if (!await doc.selectFirst('div.banner_detail_form')) {
          const back = await doc.selectFirst('a.back');
          if (back) doc = await html(host.pathOf(back.attr('href')));
        }
        const warning = await text(doc, '.warning-bar');
        if (warning) throw failure('challengeRequired', warning);
        const groups = await doc.select('div#chapterlistload > ul');
        if (!groups.length) throw failure('challengeRequired', '请在站点确认访问');
        const labels = await doc.select('.detail-list-title > a.block');
        const chapters = [];
        for (const [i, group] of groups.entries()) {
          const label = labels[i]?.text().split('（')[0];
          for (const link of await group.select('li > a')) {
            const title = await text(link, 'p.title') || link.text();
            const locked = await link.selectFirst('.detail-lock, .view-lock');
            chapters.push({ url: link.attr('href'), title: [locked && '🔒', label, title].filter(Boolean).join(' ') });
          }
        }
        if (await cadence.prefs.get('sortChapter')) {
          const id = row => Number(row.url.match(/(\d+)\/?$/)?.[1] || 0);
          chapters.sort((a, b) => id(b) - id(a));
        }
        const banner = await doc.selectFirst('div.banner_detail_form');
        return { title: (await banner.selectFirst('p.title')).ownText(), chapters,
          cover: image(await banner.selectFirst('img')), author: await text(banner, 'p.subtitle > a'),
          desc: await text(banner, 'p.content') };
      },
    };
  });
}

export const { manifest, install } = dm5Source({
  id: 'kei.zh.dm5', name: '动漫屋', baseUrl: 'https://www.dm5.com', mirrors: ['https://www.dm5.cn'],
});
