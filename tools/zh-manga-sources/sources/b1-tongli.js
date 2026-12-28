import { htmlSource } from '../../keiyoushi-converter/engines/zh-templates/html-sites.mjs';
import { zhTemplates } from '../../keiyoushi-converter/engines/zh-templates/index.mjs';
export const { manifest, install } = htmlSource({
  id: 'kei.zh.tongli', name: '東立', baseUrl: 'https://ebook.tongli.com.tw', contentWarning: 'mixed',
  preferences: [
    { key: 'firebaseKey', label: '官方授权 Firebase API 密钥', type: 'secret' },
    { key: 'email', label: '邮箱（留空匿名阅读）', type: 'text' },
    { key: 'password', label: '密码', type: 'secret' },
  ],
}, zhTemplates.tongli, {}, function customize(host, create) {
  const api = 'https://api.tongli.tw';
  let session;
  async function authorize() {
    const key = await cadence.prefs.get('firebaseKey');
    const email = await cadence.prefs.get('email');
    const password = email && await cadence.prefs.get('password');
    if (!key || (email && !password)) throw host.failure('loginRequired', '请填写官方授权配置');
    if (session?.key === key && session.email === email && session.password === password && session.until > Date.now()) {
      return session.token;
    }
    const operation = email ? 'verifyPassword' : 'signupNewUser';
    const url = 'https://www.googleapis.com/identitytoolkit/v3/relyingparty/' + operation + '?key=' + encodeURIComponent(key);
    const body = email ? { email, password, returnSecureToken: true } : { returnSecureToken: true };
    const response = await cadence.http.post(url, JSON.stringify(body), { headers: { 'Content-Type': 'application/json' } });
    if (response.status === 400) throw host.failure('loginRequired', '登录或授权失败');
    if (response.status !== 200) throw host.failure('networkError', '登录服务异常');
    const { idToken, expiresIn } = JSON.parse(response.body);
    if (!idToken) throw host.failure('loginRequired', '会话无效');
    session = { key, email, password, token: idToken, until: Date.now() + (Number(expiresIn) - 60) * 1000 };
    return idToken;
  }
  async function authorized(path) {
    const token = await authorize();
    const response = await cadence.http.get(api + path, {
      headers: { Authorization: 'Bearer ' + token, 'X-Requested-With': 'XMLHttpRequest' },
    });
    if (response.status === 401) {
      session = undefined;
      throw host.failure('loginRequired', '请重新登录');
    }
    if (response.status === 404 && path.startsWith('/Comic/sas/')) throw host.failure('lockedChapter', '未购买章节');
    if (response.status === 400) throw host.failure('networkError', JSON.parse(response.body).Error || '区域限制');
    if (response.status !== 200) throw host.failure('networkError', 'HTTP ' + response.status);
    return JSON.parse(response.body);
  }
  return {
    list: create(host).list,
    async detail(path) {
      const [, , id, serial] = path.split('/').map(encodeURIComponent);
      const book = await host.json(api + '/Book?bookGroupID=' + id + '&isSerial=' + serial);
      const volumes = await authorized('/Book/BookVol/' + id + '?bookID=null&isSerial=' + serial);
      const chapters = volumes.filter(v => !v.IsUpcoming).map(v => ({
        url: '/volume/' + v.BookID, title: (v.IsFree ? '' : '🔒 ') + v.Vol,
      })).reverse();
      return { title: book.BookTitle || book.Title, cover: book.BookCoverURL || book.CoverURL,
        author: book.Authors.map(a => a.Name).join(', '), desc: book.Introduction, chapters };
    },
    async pages(path, comic) {
      const [, , id, serial] = comic.split('/').map(encodeURIComponent);
      const volumes = await authorized('/Book/BookVol/' + id + '?bookID=null&isSerial=' + serial);
      const volume = volumes.find(v => '/volume/' + v.BookID === path);
      if (!volume?.IsFree || volume.IsUpcoming) throw host.failure('lockedChapter', '受限章节');
      const result = await authorized('/Comic/sas/' + encodeURIComponent(volume.BookID));
      return result.Pages.map(page => page.ImageURL);
    },
  };
});
