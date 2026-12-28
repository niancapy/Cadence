import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.manhuagui', name: '漫画柜', baseUrl: 'https://www.manhuagui.com', contentWarning: 'mixed',
  mirrors: ['https://tw.manhuagui.com', 'https://www.mhgui.com', 'https://tw.mhgui.com'],
  preferences: [{ key: 'showR18Default', label: '显示成人内容', type: 'switch', defaultValue: false }],
  rateLimit: { permits: 10, periodMs: 10000, hosts: {
    'i.hamreus.com': { permits: 4, periodMs: 1000 }, 'cf.hamreus.com': { permits: 4, periodMs: 1000 },
  } },
}, zhTemplates.manhuagui);
