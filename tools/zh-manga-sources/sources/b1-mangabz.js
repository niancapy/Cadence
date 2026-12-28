import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.mangabz', name: 'Mangabz', baseUrl: 'https://mangabz.com',
  mirrors: ['https://xmanhua.com', 'https://yymanhua.com'], rateLimit: { permits: 5, periodMs: 1000 },
  preferences: [{ key: 'traditional', label: '繁体中文', type: 'switch', defaultValue: false }],
}, zhTemplates.mangabz, { lazyPages: true }, function customize(host, create) {
  const { base, request, failure } = host;
  const cookie = base.match(/\/\/(\w+)\./)[1] + '_lang=';
  async function language() {
    return { Cookie: cookie + (await cadence.prefs.get('traditional') ? '1' : '2') };
  }
  const site = create({ ...host, html: async path => host.html(path, undefined, await language()) });
  return {
    ...site,
    async pages(path, comic) {
      const chapter = (await site.detail(comic)).chapters.find(row => row.url === path);
      const count = Number(chapter?.title.match(/[（(]\s*(\d+)\s*P\s*[）)]/i)?.[1]);
      const id = path.match(/^\/m(\d+)\/$/)?.[1];
      if (!id || !count || count > 10000) throw failure('parseError', '无法确定页数');
      return Array.from({ length: count }, (_, i) => path + 'chapterimage.ashx?cid=' + id + '&page=' + (i + 1));
    },
    async resolve(endpoint) {
      const headers = { ...await language(), Referer: base + endpoint.split('chapterimage.')[0] };
      const script = host.unpackPackedJs((await request(endpoint, undefined, headers)).body);
      const prefix = JSON.parse(script.match(/pix\s*=\s*("(?:\\.|[^"\\])*")/)[1]);
      const files = JSON.parse(script.match(/\[\s*"[^\]]*\]/)[0]);
      if (!files[0]) throw failure('parseError', '图片地址为空');
      return { url: prefix + files[0], httpHeaders: { Referer: headers.Referer } };
    },
  };
});
