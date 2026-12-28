export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.manmanapp",
  "name": "漫漫漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://www.manmanapp.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "token",
      "label": "可选登录凭证",
      "type": "secret"
    }
  ]
};

export function install() {
  const base = () => cadence.source.baseUrl;
  const enc = encodeURIComponent;
  async function request(path, body, headers = {}) {
    const url = path.startsWith('https://') ? path : base() + path;
    const options = { headers: { Referer: base() + '/', ...headers } };
    const result = body === undefined ? await cadence.http.get(url, options)
      : await cadence.http.post(url, body, options);
    if (result.status === 401) throw cadence.error('loginRequired', '请先登录');
    if ([403, 429].includes(result.status) || /cf-chl-|id=["']code-div["']/.test(result.body))
      throw cadence.error('challengeRequired', '请在内置浏览器中完成验证');
    if (result.status !== 200) throw Error('HTTP ' + result.status);
    return result.body;
  }
  function base64(bytes) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    let result = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const n = bytes[i] << 16 | bytes[i + 1] << 8 | bytes[i + 2];
      result += chars[n >>> 18] + chars[n >>> 12 & 63];
      result += i + 1 < bytes.length ? chars[n >>> 6 & 63] : '=';
      result += i + 2 < bytes.length ? chars[n & 63] : '=';
    }
    return result;
  }
  const site = globalThis.manifest.id.split('.')[2];
  const encode = value => enc(value).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase());
  const query = params => Object.entries(params).map(([k, v]) => k + '=' + encode(v)).join('&');
  const login = () => cadence.error('loginRequired', '请配置官方授权信息');
  const locked = () => cadence.error('lockedChapter', '该章节需要购买');
  async function device() {
    let id = await cadence.storage.get('device');
    if (!id) {
      id = (await cadence.crypto.sha256(Date.now() + ':' + Math.random())).slice(0, 32);
      await cadence.storage.set('device', id);
    }
    return id;
  }
  async function manman(api, params) {
    const token = await cadence.prefs.get('token');
    const info = '5.2.53^^^android^^^^^tmp' + await device();
    const content = JSON.stringify({ api, info, ...(token ? { token } : {}), ...params }) + '3' + Math.floor(Date.now() / 1000);
    const bytes = enc(content).replace(/%([a-f0-9]{2})/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)));
    const body = base64([...bytes].map((c, i) => {
      const n = c.charCodeAt(0);
      const shift = i % 5 + 1;
      return n >= 127 ? n - 125 : n + 110 + (Math.floor(i / 5) % 2 ? -shift : shift);
    }));
    const result = JSON.parse(await request('https://api.tmanga.com/v3', body, { 'User-Agent': 'okhttp/3.14.9' }));
    if ([12002, 12004, 41001].includes(result.code)) return { works: [], search: [] };
    if (!result.data && /登录|认证|token|授权/i.test(result.msg)) throw login();
    if (!result.data) throw Error('API ' + result.code);
    return result.data;
  }
  const rotate = (n, shift) => (n << shift) | (n >>> (32 - shift));
  let bearer;
  async function vomic(route, params, post = false) {
    const salt = await cadence.prefs.get('salt');
    if (!salt) throw login();
    const t = String(Math.floor(Date.now() / 1000));
    const payload = Object.keys(params).sort().filter(k => params[k]).map(k => k + '=' + params[k]).join('&');
    const data = await cadence.crypto.base64Encode(payload + t + salt);
    let hash = -1640531527;
    for (const c of salt) hash = rotate(hash ^ c.charCodeAt(0), 7);
    const message = data + t + salt;
    for (let i = 0; i < message.length; i++) {
      const k = salt.charCodeAt(i % salt.length);
      hash = rotate(hash ^ message.charCodeAt(i), 5) ^ (i % 2 ? k >> 1 : k * 8);
    }
    for (const c of salt) hash = rotate(hash ^ (c.charCodeAt(0) * 16), 9);
    const headers = { t, s: (hash >>> 0).toString(16).padStart(8, '0') };
    if (bearer) headers.Authorization = 'Bearer ' + bearer;
    const url = 'https://api.vomicmh.com/pics_new/pics/' + route + (post ? '' : '?' + query(params));
    const result = JSON.parse(await request(url, post ? params : undefined, headers));
    if (result.code === 401) throw login();
    if (result.code !== 200) throw Error('API ' + result.code);
    return post ? result.token : result.data;
  }
  let account;
  async function manhuaren(route, params, body) {
    const salt = await cadence.prefs.get('salt');
    if (!salt) throw login();
    const id = await device();
    const digits = [...id.slice(0, 14)].map(c => parseInt(c, 16) % 10);
    const sum = digits.reduce((acc, v, i) => acc + (i % 2 ? v * 2 - (v > 4 ? 9 : 0) : v), 0);
    const imei = digits.join('') + (10 - sum % 10) % 10;
    if (!account && !body) {
      const publicKeyBase64 = await cadence.prefs.get('publicKey');
      if (!publicKeyBase64) throw login();
      const keys = [];
      for (const [keyType, plaintext] of [['0', imei], ['2', id.slice(0, 16)], ['-1', id.replace(/(.{8})(.{4})(.{4})(.{4})(.+)/, '$1-$2-$3-$4-$5')]]) {
        const key = await cadence.crypto.rsaEncrypt({ publicKeyBase64, padding: 'pkcs1', plaintext });
        keys.push({ key, keyType });
      }
      account = await manhuaren('/v1/user/createAnonyUser2', {}, JSON.stringify({ keys }));
    }
    const user = String(account?.userId ?? -1);
    const now = new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 19).replace('T', '+');
    const last = String(Math.floor(Date.now() / 1000) * 1000);
    const fields = { ...params, gsm: 'md5', gft: 'json', gak: 'android_manhuaren2', gat: '', gui: user, gts: now,
      gut: '0', gem: '1', gaui: user, gln: '', gcy: 'US', gle: 'zh', gcl: 'dm5', gos: '1', gov: '33_13',
      gav: '7.0.1', gdi: imei, gfcl: 'dm5', gfut: last, glut: last, gpt: 'com.ilike.cartoon', gciso: 'us',
      glot: '', glat: '', gflot: '', gflat: '', glbsaut: '0', gac: '', gcut: 'GMT+8', gfcc: '', gflg: '', glcn: '', glcc: '', gflcc: '' };
    const signed = body ? { ...fields, body } : fields;
    const content = Object.keys(signed).sort().map(k => k + encode(signed[k])).join('');
    fields.gsn = await cadence.crypto.md5(salt + (body ? 'POST' : 'GET') + content + salt);
    const headers = body ? { 'Content-Type': 'application/json' }
      : { Authorization: account.tokenResult.scheme + ' ' + account.tokenResult.parameter };
    const data = JSON.parse(await request(route + '?' + query(fields), body, headers));
    if (!data.response) throw login();
    return data.response;
  }
  async function browse(page, keyword = '') {
    let items;
    let limit = 20;
    if (site === 'manmanapp') {
      limit = 50;
      const result = await manman(keyword ? 'search/index' : 'filter/cate-list',
        { ...(keyword ? { keyword } : {}), page: String(page), limit: String(limit) });
      items = (keyword ? result.search : result.works).map(r => ({ mediaId: String(r.id), title: r.title, cover: r.vertical_image_url }));
    } else if (site === 'vomic') {
      limit = keyword ? 10 : 20;
      const data = await vomic('c/getCartoonList', { page, limit, ...(keyword ? { keyword } : {}) });
      items = data.map(r => ({ mediaId: String(r.id), title: r.name, cover: r.cover }));
    } else {
      const params = { start: (page - 1) * limit, limit };
      const data = keyword ? await manhuaren('/v1/search/getSearchManga', { ...params, keywords: keyword })
        : await manhuaren('/v2/manga/getCategoryMangas', { ...params, subCategoryType: 0, subCategoryId: 0, sort: 0 });
      items = (data.result || data.mangas).map(r => ({ mediaId: String(r.mangaId), title: r.mangaName, cover: r.mangaCoverimageUrl }));
    }
    return { items, hasNextPage: items.length === limit };
  }
  globalThis.getPopular = async (page = 1) => browse(page);
  globalThis.search = async (query, page = 1) => browse(page, query);
  globalThis.getDetail = async id => {
    const chapters = [];
    function add(id, title, paid) {
      chapters.push({ chapter_id: (paid ? 'locked:' : '') + id, title, index: chapters.length });
    }
    if (site === 'manmanapp') {
      const data = await manman('works/index', { worksId: id });
      for (const c of await manman('works/comic-list', { worksId: id, limit: '9999' })) add(c.id, c.title, c.is_read !== 1);
      return { title: data.title, cover: data.cover_image_url, desc: data.description, chapters };
    }
    if (site === 'vomic') {
      const data = await vomic('c/getCartoonInfoV1', { car_id: id });
      for (const group of data.chapter_list) for (const c of group.values) add(c.id, c.name);
      return { title: data.name, cover: data.cover, desc: data.intro, chapters };
    }
    const data = await manhuaren('/v1/manga/getDetail', { mangaId: id });
    for (const rows of [data.mangaEpisode, data.mangaWords, data.mangaRolls])
      for (const c of rows || []) add(c.sectionId, c.sectionName || c.sectionTitle, c.isMustPay === 1);
    return { title: data.mangaName, cover: data.mangaCoverimageUrl, desc: data.mangaIntro, chapters };
  };
  globalThis.getChapterPages = async (id, chapter) => {
    if (chapter.startsWith('locked:')) throw locked();
    let urls;
    if (site === 'manmanapp') {
      const data = await manman('comic/detail', { comic_id: chapter });
      if (data.is_read !== 1) throw locked();
      urls = data.content.map(image => image.u);
    } else if (site === 'vomic') {
      const identity = await cadence.prefs.get('user');
      if (identity && !bearer) bearer = await vomic('login', { identity, password: await cadence.prefs.get('password') }, true);
      urls = (await vomic('c/getChapterInfo', { c_id: chapter })).img_list.map(i => i.url).filter(Boolean);
    } else {
      if (!(await globalThis.getDetail(id)).chapters.some(c => c.chapter_id === chapter)) throw locked();
      const data = await manhuaren('/v1/manga/getRead', { mangaSectionId: chapter, netType: 4, loadreal: 1, imageQuality: 2 });
      urls = data.mangaSectionImages.map(file => data.hostList[0] + file + data.query);
    }
    return { pages: urls.map((url, index) => ({ index, url })) };
  };
}
