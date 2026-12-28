import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.baozimhorg', name: 'GoDa漫画', baseUrl: 'https://baozimh.org',
  mirrors: ['https://godamh.com', 'https://m.baozimh.one', 'https://bzmh.org', 'https://g-mh.org', 'https://m.g-mh.org'],
}, zhTemplates.baozimhorg, {}, function customize(host, create) {
  async function read(path) {
    try {
      const response = await host.request(path);
      if (/cf-turnstile|cf-chl-|Just a moment/i.test(response.body)) {
        throw host.failure('challengeRequired', '请在站点验证');
      }
      return response;
    } catch (error) {
      if (error.message === 'HTTP 403') throw host.failure('challengeRequired', '请在站点验证');
      throw error;
    }
  }
  return create({
    ...host,
    async html(path) {
      const response = await read(path);
      return cadence.html.parse(response.body, response.url || host.absolute(path));
    },
    async json(path) { return JSON.parse((await read(path)).body); },
  });
});
