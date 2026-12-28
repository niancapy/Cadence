import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.terrahistoricus', name: '泰拉记事社', baseUrl: 'https://comic.hypergryph.com',
}, zhTemplates.terrahistoricus, { lazyPages: true }, function customize(host, create) {
  return {
    ...create(host),
    async pages(path) {
      const { data } = await host.json(path);
      return data.pageInfos.map((_, index) => path + '/page?pageNum=' + (index + 1));
    },
    async resolve(path) {
      return (await host.json(path)).data.url;
    },
  };
});
