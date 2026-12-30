export const manifest = {
  schemaVersion: 2,
  id: 'kei.zh.picacomic',
  name: '哔咔漫画',
  mediaType: 'comic',
  version: '2.0.0',
  lang: 'zh',
  nsfw: true,
  contentWarning: 'nsfw',
  baseUrl: 'https://manhuabika.com',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  origin: {
    provider: 'keiyoushi',
    pkg: 'eu.kanade.tachiyomi.extension.zh.picacomic',
    sourceId: '5768337869316468367',
    commit: 'b7e8d357b1ede708f592bac9c6256c49302af900',
    convertedBy: 'zh-manga-sources/handwritten',
  },
  preferences: [
    { key: 'username', label: '用户名', type: 'text' },
    { key: 'password', label: '密码', type: 'secret' },
    {
      key: 'imageQuality',
      label: '画质',
      type: 'select',
      defaultValue: 'original',
      options: [
        { value: 'original', label: '原图' },
        { value: 'high', label: '高清' },
        { value: 'medium', label: '中等' },
        { value: 'low', label: '低画质' },
      ],
    },
    {
      key: 'appChannel',
      label: '分流通道',
      type: 'select',
      defaultValue: '2',
      options: [
        { value: '2', label: '分流 2' },
        { value: '1', label: '分流 1' },
      ],
    },
    { key: 'blockGenres', label: '屏蔽分类/标签（逗号分隔）', type: 'text' },
  ],
};

export function install() {
  const API_BASE = 'https://picaapi.picacomic.com';
  const API_KEY = 'C69BAF41DA5ABD1FFEDC6D2FEA56B';
  const HMAC_KEY = '~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn';
  const NONCE_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  const TOKEN_KEY = 'pica_token';
  const CRED_HASH_KEY = 'pica_cred_hash';
  const MAX_PAGES = 30;
  const VALID_QUALITIES = new Set(['original', 'high', 'medium', 'low']);
  const VALID_CHANNELS = new Set(['1', '2']);

  function makeNonce() {
    let out = '';
    for (let i = 0; i < 32; i++) {
      out += NONCE_CHARS[Math.floor(Math.random() * NONCE_CHARS.length)];
    }
    return out;
  }

  async function storageGet(key) {
    if (!cadence.storage?.get) return '';
    const value = await cadence.storage.get(key);
    return typeof value === 'string' ? value : '';
  }

  async function storageSet(key, value) {
    if (cadence.storage?.set) await cadence.storage.set(key, String(value));
  }

  async function clearToken() {
    if (cadence.storage?.remove) {
      await cadence.storage.remove(TOKEN_KEY);
      await cadence.storage.remove(CRED_HASH_KEY);
    } else if (cadence.storage?.set) {
      await cadence.storage.set(TOKEN_KEY, '');
      await cadence.storage.set(CRED_HASH_KEY, '');
    }
  }

  async function getCredentials() {
    const email = String((await cadence.prefs.get('username')) || '').trim();
    const password = String((await cadence.prefs.get('password')) || '');
    if (!email || !password) {
      throw cadence.error('loginRequired', '请在图源设置中填写哔咔账号和密码');
    }
    const fingerprint = await cadence.crypto.sha256(email + '\0' + password);
    return { email, password, fingerprint };
  }

  async function buildSignedHeaders(fullUrl, method, token) {
    const rawChannel = String((await cadence.prefs.get('appChannel')) || '2').trim();
    const channel = VALID_CHANNELS.has(rawChannel) ? rawChannel : '2';
    const rawQuality = String((await cadence.prefs.get('imageQuality')) || 'original').trim();
    const quality = VALID_QUALITIES.has(rawQuality) ? rawQuality : 'original';

    const time = String(Math.floor(Date.now() / 1000));
    const nonce = makeNonce();
    const path = fullUrl.slice((API_BASE + '/').length);
    const raw = (path + time + nonce + method + API_KEY).toLowerCase();
    const signature = await cadence.crypto.hmacSha256(HMAC_KEY, raw);

    const headers = {
      'api-key': API_KEY,
      'app-channel': channel,
      'app-version': '2.2.1.3.3.4',
      'app-uuid': 'defaultUuid',
      'app-platform': 'android',
      'app-build-version': '44',
      'User-Agent': 'okhttp/3.8.1',
      accept: 'application/vnd.picacomic.com.v1+json',
      'image-quality': quality,
      'Content-Type': 'application/json; charset=UTF-8',
      time,
      nonce,
      signature,
    };
    if (token) headers.authorization = token;
    return headers;
  }

  async function sendSigned(relPath, method, body, token) {
    const normalized = relPath.startsWith('/') ? relPath : '/' + relPath;
    const fullUrl = API_BASE + normalized;
    const headers = await buildSignedHeaders(fullUrl, method, token);
    if (method === 'POST') {
      return cadence.http.post(fullUrl, JSON.stringify(body ?? {}), { headers });
    }
    return cadence.http.get(fullUrl, { headers });
  }

  function parseJson(text) {
    try {
      return JSON.parse(text);
    } catch {
      throw cadence.error('parseError', '哔咔接口响应解析失败');
    }
  }

  async function signIn(creds) {
    const res = await sendSigned('/auth/sign-in', 'POST', {
      email: creds.email,
      password: creds.password,
    }, '');
    if (res.status === 400 || res.status === 401) {
      await clearToken();
      throw cadence.error('loginRequired', '哔咔账号或密码错误，请检查图源设置');
    }
    if (res.status === 429) throw cadence.error('rateLimited', '请求过于频繁，请稍后重试');
    if (res.status === 403) throw cadence.error('challengeRequired', '站点拒绝访问，请稍后重试');
    if (res.status !== 200) throw cadence.error('networkError', 'HTTP ' + res.status);
    const json = parseJson(res.body);
    const token = json?.data?.token;
    if (typeof token !== 'string' || !token.trim()) {
      await clearToken();
      throw cadence.error('loginRequired', '哔咔登录失败，请检查账号和密码');
    }
    await storageSet(TOKEN_KEY, token);
    await storageSet(CRED_HASH_KEY, creds.fingerprint);
    return token;
  }

  async function ensureToken(creds) {
    const savedToken = await storageGet(TOKEN_KEY);
    const savedHash = await storageGet(CRED_HASH_KEY);
    if (savedToken && savedHash === creds.fingerprint) return savedToken;
    if (savedToken) await clearToken();
    return signIn(creds);
  }

  async function api(relPath, method = 'GET', body) {
    const creds = await getCredentials();
    let token = await ensureToken(creds);
    let retried = false;

    while (true) {
      const res = await sendSigned(relPath, method, body, token);
      if (res.status === 401) {
        await clearToken();
        if (retried) {
          throw cadence.error('loginRequired', '哔咔登录态已过期，请检查账号和密码');
        }
        retried = true;
        token = await signIn(creds);
        continue;
      }
      if (res.status === 429) throw cadence.error('rateLimited', '请求过于频繁，请稍后重试');
      if (res.status === 403) throw cadence.error('challengeRequired', '站点拒绝访问');
      if (res.status !== 200) throw cadence.error('networkError', 'HTTP ' + res.status);
      const json = parseJson(res.body);
      if (json?.code !== undefined && Number(json.code) !== 200) {
        if (Number(json.code) === 401) {
          await clearToken();
          if (retried) {
            throw cadence.error('loginRequired', '哔咔登录态已过期，请检查账号和密码');
          }
          retried = true;
          token = await signIn(creds);
          continue;
        }
        throw cadence.error('parseError', String(json.message || '接口返回错误'));
      }
      return json?.data ?? {};
    }
  }

  function buildMediaUrl(media) {
    if (!media || typeof media !== 'object') return '';
    const server = String(media.fileServer || '').trim().replace(/\/+$/, '');
    const rel = String(media.path || '').trim().replace(/^\/+/, '');
    if (!server || !rel) return '';
    const url = server + '/static/' + rel;
    if (!/^https:\/\/[^\s\\#\x00-\x1f\x7f]+$/i.test(url)) return '';
    return url;
  }

  async function getBlockedGenres() {
    const raw = String((await cadence.prefs.get('blockGenres')) || '');
    return new Set(
      raw
        .split(/[,，]/)
        .map(item => item.trim().toLowerCase())
        .filter(Boolean),
    );
  }

  function isBlockedComic(doc, blocked) {
    if (!blocked.size) return false;
    const labels = [
      ...(Array.isArray(doc?.categories) ? doc.categories : []),
      ...(Array.isArray(doc?.tags) ? doc.tags : []),
    ];
    return labels.some(label => blocked.has(String(label || '').trim().toLowerCase()));
  }

  function toCard(doc) {
    const id = String(doc?._id || doc?.id || '').trim();
    const title = String(doc?.title || '').trim();
    if (!id || !title) return null;
    const card = {
      mediaId: id,
      title,
      cover: buildMediaUrl(doc?.thumb),
    };
    if (doc?.epsCount) card.remark = String(doc.epsCount) + ' 话';
    return card;
  }

  function assertComicId(comicId) {
    const id = String(comicId || '').trim();
    if (!/^[a-zA-Z0-9_-]{1,64}$/.test(id)) {
      throw cadence.error('parseError', '无效的作品标识');
    }
    return id;
  }

  globalThis.getPopular = async function getPopular(page = 1) {
    const p = Math.max(1, Number(page) || 1);
    const data = await api('/comics?page=' + p + '&s=dd', 'GET');
    const comics = data?.comics || {};
    const docs = Array.isArray(comics.docs) ? comics.docs : [];
    const blocked = await getBlockedGenres();
    const items = docs.filter(doc => !isBlockedComic(doc, blocked)).map(toCard).filter(Boolean);
    const current = Number(comics.page) || p;
    const totalPages = Number(comics.pages) || current;
    return { items, hasNextPage: current < totalPages };
  };

  globalThis.getLatest = async function getLatest() {
    const data = await api('/comics/random', 'GET');
    const docs = Array.isArray(data?.comics) ? data.comics : [];
    const blocked = await getBlockedGenres();
    const items = docs.filter(doc => !isBlockedComic(doc, blocked)).map(toCard).filter(Boolean);
    return { items, hasNextPage: true };
  };

  globalThis.search = async function search(keyword, page = 1) {
    const q = String(keyword || '').trim();
    const p = Math.max(1, Number(page) || 1);
    if (!q) return globalThis.getPopular(p);
    const data = await api('/comics/advanced-search?page=' + p, 'POST', { keyword: q, sort: 'dd' });
    const comics = data?.comics || {};
    const docs = Array.isArray(comics.docs) ? comics.docs : [];
    const blocked = await getBlockedGenres();
    const items = docs.filter(doc => !isBlockedComic(doc, blocked)).map(toCard).filter(Boolean);
    const current = Number(comics.page) || p;
    const totalPages = Number(comics.pages) || current;
    return { items, hasNextPage: current < totalPages };
  };

  globalThis.getDetail = async function getDetail(comicId) {
    const id = assertComicId(comicId);
    const infoData = await api('/comics/' + encodeURIComponent(id), 'GET');
    const comic = infoData?.comic;
    if (!comic || typeof comic !== 'object') {
      throw cadence.error('parseError', '未找到作品详情');
    }

    const byOrder = new Map();
    for (let p = 1; p <= MAX_PAGES; p++) {
      const epsData = await api('/comics/' + encodeURIComponent(id) + '/eps?page=' + p, 'GET');
      const eps = epsData?.eps || {};
      const docs = Array.isArray(eps.docs) ? eps.docs : [];
      for (const ep of docs) {
        const order = Number(ep?.order);
        if (!Number.isInteger(order) || order < 1) continue;
        if (!byOrder.has(order)) {
          byOrder.set(order, {
            order,
            chapter_id: 'ep_' + order,
            title: String(ep?.title || '第 ' + order + ' 话').trim(),
          });
        }
      }
      const current = Number(eps.page) || p;
      const totalPages = Number(eps.pages) || current;
      if (!docs.length || current >= totalPages) break;
    }

    const chapters = [...byOrder.values()]
      .sort((a, b) => a.order - b.order)
      .map((ep, index) => ({
        chapter_id: ep.chapter_id,
        title: ep.title,
        index,
      }));

    const tags = [...new Set([
      ...(Array.isArray(comic.categories) ? comic.categories : []),
      ...(Array.isArray(comic.tags) ? comic.tags : []),
    ].map(t => String(t || '').trim()).filter(Boolean))];

    return {
      title: String(comic.title || '').trim(),
      cover: buildMediaUrl(comic.thumb),
      desc: String(comic.description || '').trim(),
      author: String(comic.author || comic.chineseTeam || '').trim(),
      status: comic.finished ? '已完结' : '连载中',
      tags,
      chapters,
    };
  };

  globalThis.getChapterPages = async function getChapterPages(comicId, chapterId) {
    const id = assertComicId(comicId);
    const match = /^ep_(\d+)$/.exec(String(chapterId || '').trim());
    if (!match) {
      throw cadence.error('parseError', '无效的章节标识');
    }
    const order = match[1];
    const pages = [];
    for (let p = 1; p <= MAX_PAGES; p++) {
      const data = await api(
        '/comics/' + encodeURIComponent(id) + '/order/' + encodeURIComponent(order) + '/pages?page=' + p,
        'GET',
      );
      const pageWrap = data?.pages || {};
      const docs = Array.isArray(pageWrap.docs) ? pageWrap.docs : [];
      for (const doc of docs) {
        const url = buildMediaUrl(doc?.media);
        if (!url) {
          throw cadence.error('parseError', '章节图片地址无效');
        }
        pages.push({ index: pages.length, url, httpHeaders: {} });
      }
      const current = Number(pageWrap.page) || p;
      const totalPages = Number(pageWrap.pages) || current;
      if (!docs.length || current >= totalPages) break;
    }
    if (!pages.length) {
      throw cadence.error('parseError', '章节图片列表为空');
    }
    return { pages };
  };
}
