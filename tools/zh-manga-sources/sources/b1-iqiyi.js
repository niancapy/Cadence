import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh-hans.iqiyi', name: '爱奇艺叭嗒', lang: 'zh-Hans', baseUrl: 'https://bud.m.iqiyi.com',
  preferences: [{ key: 'apiKey', label: '官方授权 API 密钥', type: 'secret' }],
}, zhTemplates.iqiyi, { latest: false }, function customize(host, create) {
  async function site() {
    const key = await cadence.prefs.get('apiKey');
    if (!key) throw host.failure('loginRequired', '需要官方 API 授权');
    return create({ ...host, config: { ...host.config, key } });
  }
  return {
    async list(...args) { return (await site()).list(...args); },
    async detail(path) { return (await site()).detail(path); },
    async pages(path) {
      try {
        const pages = await (await site()).pages(path);
        if (!pages.length) throw host.failure('lockedChapter', '受限章节');
        return pages;
      } catch (error) {
        if (error.message === 'Locked chapter') throw host.failure('lockedChapter', '受限章节');
        throw error;
      }
    },
  };
});
