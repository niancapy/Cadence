import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';

export const { manifest, install } = htmlSource({
  id: 'kei.zh.baozimanhua', name: '包子漫画', baseUrl: 'https://cn.baozimh.com',
  mirrors: ['https://tw.baozimh.com', 'https://www.baozimh.com', 'https://cn.webmota.com', 'https://tw.webmota.com'],
  rateLimit: { permits: 2, periodMs: 1000 },
  preferences: [{ key: 'sortChapters', label: '按章节数字倒序排列', type: 'switch', defaultValue: false }],
}, {}, {}, function customize(host) {
  const { text, image, failure, pathOf } = host;
  async function read(path) {
    let response;
    try {
      response = await host.request(path);
    } catch (error) {
      if (/^HTTP (403|503)$/.test(error.message)) throw failure('challengeRequired', '请在站点验证');
      throw error;
    }
    if (/gatekeeper|cf-turnstile|cf-chl-|Just a moment/i.test(response.body)) {
      throw failure('challengeRequired', '请在站点验证');
    }
    return cadence.html.parse(response.body, response.url || host.absolute(path));
  }
  return {
    async list(mode, page, keyword) {
      const path = keyword ? '/search?q=' + encodeURIComponent(keyword)
        : mode === 'latest' ? '/list/new' : '/classify?page=' + page;
      const doc = await read(path);
      const rows = [];
      for (const card of await doc.select('div.comics-card')) {
        const link = await card.selectFirst('.comics-card__poster');
        const title = await text(card, '.comics-card__title');
        if (!link || !title) continue;
        const slug = link.attr('onclick').match(/\['comic',\s*'([^']+)'/)?.[1];
        const url = link.attr('href') || (slug && '/comic/' + slug);
        if (url) rows.push({ title, url, cover: image(await card.selectFirst('amp-img, img')) });
      }
      return { rows, hasNextPage: mode === 'popular' && rows.length >= 36 };
    },
    async detail(path) {
      const doc = await read(path);
      let elements = (await doc.select('#chapter-items .comics-chapters, #chapters_other_list .comics-chapters')).reverse();
      if (!elements.length) elements = await doc.select('.comics-chapters');
      const chapters = [];
      for (const element of elements) {
        const link = await element.selectFirst('a[href]');
        if (link) chapters.push({ url: pathOf(link.attr('href')), title: element.text() });
      }
      if (await cadence.prefs.get('sortChapters')) {
        const number = ch => Number(ch.title.match(/\d+(?:\.\d+)?/)?.[0]);
        if (chapters.every(ch => Number.isFinite(number(ch)))) chapters.sort((a, b) => number(b) - number(a));
      }
      return { title: await text(doc, 'h1.comics-detail__title'), cover: image(await doc.selectFirst('meta[name="og:image"]')),
        author: await text(doc, 'h2.comics-detail__author'), desc: await text(doc, 'p.comics-detail__desc'), chapters };
    },
    async pages(path) {
      const id = path.match(/[?&]comic_id=([\w-]+)/)?.[1];
      const section = path.match(/[?&]section_slot=(\d+)/)?.[1];
      const chapter = path.match(/[?&]chapter_slot=(\d+)/)?.[1];
      const route = id && section && chapter ? '/comic/chapter/' + id + '/' + section + '_' + chapter + '.html' : path;
      if (!/^\/comic\/chapter\/[\w-]+\/\d+_\d+\.html$/.test(route)) throw failure('parseError', '章节路径无效');
      const doc = await read('https://appcn.baozimh.com/baozimhapp' + route);
      return (await doc.select('.comic-contain img[data-src]')).map(img => image(img));
    },
  };
});
