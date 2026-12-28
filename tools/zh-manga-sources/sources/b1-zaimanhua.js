import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.zaimanhua', name: '再漫画', baseUrl: 'https://manhua.zaimanhua.com', rateLimit: { permits: 5, periodMs: 1000 },
  preferences: [
    { key: 'username', label: '账号', type: 'text' },
    { key: 'password', label: '密码', type: 'secret' },
  ],
}, zhTemplates.zaimanhua, {}, function customize(host, create) {
  async function chapter(path, headers) {
    const result = await host.json(path, undefined, headers);
    if (result.data?.data?.canRead || /购买|付费/.test(result.errmsg)) return result;
    const username = await cadence.prefs.get('username');
    if (!username) return result;
    const password = await cadence.prefs.get('password');
    if (!password) throw host.failure('loginRequired', '请填写密码');
    const login = await host.json('https://account-api.zaimanhua.com/v1/login/passwd', {
      username, passwd: await cadence.crypto.md5(password),
    });
    const token = login.data?.user?.token;
    if (!token) throw host.failure('loginRequired', '登录失败');
    const response = await cadence.http.get(path, { headers: { ...headers, Authorization: 'Bearer ' + token } });
    if (response.status === 401) throw host.failure('loginRequired', '请重新登录');
    if (response.status !== 200) throw host.failure('networkError', 'HTTP ' + response.status);
    return JSON.parse(response.body);
  }
  return create({
    ...host,
    async json(path, body, headers) {
      const result = path.startsWith('https://v4api.zaimanhua.com/app/v1/comic/chapter/')
        ? await chapter(path, headers) : await host.json(path, body, headers);
      if (/登录|登入/.test(result.errmsg)) throw host.failure('loginRequired', '请登录');
      if (/购买|付费|权限|等级/.test(result.errmsg) || [false, 0].includes(result.data?.data?.canRead)) {
        throw host.failure('lockedChapter', '受限章节');
      }
      return result;
    },
  });
});
