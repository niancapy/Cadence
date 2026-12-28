import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.bh3', name: '《崩坏3》IP站', baseUrl: 'https://comic.bh3.com',
}, zhTemplates.bh3, { latest: false });
