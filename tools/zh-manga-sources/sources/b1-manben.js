import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.manben', name: '漫本', baseUrl: 'https://www.manben.com',
}, zhTemplates.manben, { lazyPages: true }, function customize(host, create) {
  const { html, pathOf, image, text, failure } = host;
  return {
    ...create(host),
    async pages(path) {
      const doc = await html(path);
      const count = (await doc.select('img.indexImg[id^="mangaImg_"]')).length;
      if (!count) return create({ ...host, html: async () => doc }).pages(path);
      const id = path.match(/^\/m(\d+)\/?$/)?.[1];
      if (!id || count > 10000) throw failure('parseError', '无效章节');
      const httpHeaders = { Referer: host.absolute(path) };
      // The desktop reader numbers spreads, including a possible single final page.
      const spreads = new Map();
      return Array.from({ length: count }, (_, index) => ({
        id, spread: Math.floor(index / 2) + 1, offset: index % 2, spreads, httpHeaders,
      }));
    },
    async resolve(page) {
      if (page.url) return page;
      const { id, spread, offset, spreads, httpHeaders } = page;
      if (!spreads.has(spread)) {
        const endpoint = '/imageshow.ashx?cid=' + id + '&page=' + spread + '&showtype=1&ispre=0';
        spreads.set(spread, host.request(endpoint, undefined, { ...httpHeaders, 'X-Requested-With': 'XMLHttpRequest' })
          .then(({ body }) => {
            const literal = body.match(/^\s*var\s+chapterimage\s*=\s*(\{[\s\S]*\})\s*;?\s*$/)?.[1];
            if (!literal) throw failure('parseError', '无效页图数据');
            return JSON.parse(literal);
          }).catch(error => {
            spreads.delete(spread);
            throw error;
          }));
      }
      const data = await spreads.get(spread);
      if (!data.Images[offset]) throw failure('parseError', '缺少页图');
      return { url: data.ImagePix + data.Images[offset], httpHeaders };
    },
    async detail(path) {
      let doc = await html(path);
      if (!await doc.selectFirst('div.detailTop, div.comicInfo')) {
        const redirect = (await doc.select('script')).map(s => s.data().match(/referUrl\s*=\s*"([^"]+)"/)?.[1]).find(Boolean);
        if (redirect) doc = await html(pathOf(redirect));
      }
      const chapters = [];
      const desktop = await doc.selectFirst('div.comicInfo .info > p.title');
      if (desktop) {
        for (const link of await doc.select('#chapterlistload .list > a[href^="/m"]')) {
          chapters.push({ title: link.text(), url: link.attr('href') });
        }
        return { title: desktop.ownText(), cover: image(await doc.selectFirst('div.comicInfo .cover img')), chapters };
      }
      const labels = await doc.select('ul.detailSelectBar > li');
      for (const [i, group] of (await doc.select('div.chapter.swiper-slide')).entries()) {
        for (const link of (await group.select('ul.chapterList > li > a')).reverse()) {
          chapters.push({ title: [labels[i]?.ownText(), link.text()].filter(Boolean).join(' '), url: link.attr('href') });
        }
      }
      if (!chapters.length) throw failure('parseError', '未找到漫画章节');
      return { title: await text(doc, 'div.detailTop p.title, h1, meta[property="og:title"]'),
        cover: image(await doc.selectFirst('div.detailTop img.cover')), desc: await text(doc, 'div.detailContent > p'), chapters };
    },
  };
});
