export const manifest = {
  schemaVersion: 2,
  id: 'kei.zh.jinmantiantang',
  name: '禁漫天堂',
  mediaType: 'comic',
  version: '2.0.0',
  lang: 'zh',
  nsfw: true,
  contentWarning: 'nsfw',
  baseUrl: 'https://18comic.vip',
  mirrors: [
    'https://18comic.vip',
    'https://18comic.ink',
    'https://jmcomic-zzz.one',
    'https://jmcomic-zzz.org',
  ],
  rateLimit: { permits: 3, periodMs: 2000 },
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  origin: {
    provider: 'keiyoushi',
    pkg: 'eu.kanade.tachiyomi.extension.zh.jinmantiantang',
    sourceId: '6286738698187452081',
    commit: 'b7e8d357b1ede708f592bac9c6256c49302af900',
    convertedBy: 'zh-manga-sources/handwritten',
  },
  preferences: [
    {
      key: 'apiNode',
      label: 'API 节点',
      type: 'select',
      defaultValue: 'auto',
      options: [
        { value: 'auto', label: '自动发现' },
        { value: 'www.cdnhjk.net', label: 'www.cdnhjk.net' },
        { value: 'www.cdnutc.cc', label: 'www.cdnutc.cc' },
        { value: 'www.cdngwc.net', label: 'www.cdngwc.net' },
        { value: 'www.cdngwc.club', label: 'www.cdngwc.club' },
      ],
    },
    { key: 'username', label: '用户名', type: 'text' },
    { key: 'password', label: '密码', type: 'secret' },
    { key: 'blockGenres', label: '屏蔽词（空格分隔，// 后为注释）', type: 'text' },
  ],
};

export function install() {
  const DISCOVERY_URL = 'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt';
  const DISCOVERY_SECRET = 'diosfjckwpqpdfjkvnqQjsik';
  const FALLBACK_SERVERS = [
    'www.cdnhjk.net',
    'www.cdnutc.cc',
    'www.cdngwc.net',
    'www.cdngwc.club',
  ];
  const APP_VERSION = '2.1.12';
  const TOKEN_SECRET = '185Hcomic3PAPP7R';
  const MAX_SWITCHES = 2;
  const JWT_KEY = 'jm_jwt_token';
  const JWT_HASH_KEY = 'jm_cred_hash';
  const BLOCKED_TLDS = new Set([
    'localhost', 'local', 'internal', 'lan', 'home', 'arpa', 'localdomain', 'intranet', 'corp', 'private',
  ]);
  const ALLOWED_MIRRORS = new Set([
    globalThis.manifest.baseUrl,
    ...(Array.isArray(globalThis.manifest.mirrors) ? globalThis.manifest.mirrors : []),
  ]);

  let discoveredNodes = null;
  let activeAutoNode = '';

  function isValidPublicDomain(raw) {
    if (typeof raw !== 'string') return false;
    const host = raw.trim().toLowerCase();
    if (!host || host.length > 253 || host.includes('..')) return false;
    if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$/.test(host)) {
      return false;
    }
    const labels = host.split('.');
    const tld = labels[labels.length - 1];
    if (!/^[a-z]{2,24}$/.test(tld)) return false;
    if (BLOCKED_TLDS.has(tld)) return false;
    if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.home.arpa')) return false;
    return true;
  }

  function decodeHtmlEntities(input) {
    const str = String(input ?? '');
    if (!str.includes('&')) return str;
    const named = {
      amp: '&',
      lt: '<',
      gt: '>',
      quot: '"',
      apos: "'",
      nbsp: ' ',
      hellip: '\u2026',
      mdash: '\u2014',
      ndash: '\u2013',
      copy: '\u00a9',
      reg: '\u00ae',
      times: '\u00d7',
    };
    return str.replace(/&(?:#(\d+)|#x([0-9a-fA-F]+)|([a-zA-Z]+));/g, (match, dec, hex, name) => {
      if (dec !== undefined || hex !== undefined) {
        const cp = parseInt(dec ?? hex, dec !== undefined ? 10 : 16);
        if (cp >= 0 && cp <= 0x10ffff && (cp < 0xd800 || cp > 0xdfff)) {
          return String.fromCodePoint(cp);
        }
        return match;
      }
      return Object.hasOwn(named, name) ? named[name] : match;
    });
  }

  function getHeader(headers, targetName) {
    if (!headers || typeof headers !== 'object') return '';
    const lower = targetName.toLowerCase();
    for (const [k, v] of Object.entries(headers)) {
      if (k.toLowerCase() === lower && v !== undefined && v !== null) return String(v);
    }
    return '';
  }

  async function storageGet(key) {
    if (!cadence.storage?.get) return '';
    const value = await cadence.storage.get(key);
    return typeof value === 'string' ? value : '';
  }

  async function storageSet(key, value) {
    if (cadence.storage?.set) await cadence.storage.set(key, String(value));
  }

  async function clearJwt() {
    if (cadence.storage?.remove) {
      await cadence.storage.remove(JWT_KEY);
      await cadence.storage.remove(JWT_HASH_KEY);
    } else if (cadence.storage?.set) {
      await cadence.storage.set(JWT_KEY, '');
      await cadence.storage.set(JWT_HASH_KEY, '');
    }
  }

  async function mirrorHost() {
    const mirrorPref = await cadence.prefs?.get?.('_mirror');
    let raw = '';
    if (typeof mirrorPref === 'string' && ALLOWED_MIRRORS.has(mirrorPref.trim())) {
      raw = mirrorPref.trim();
    } else if (typeof cadence.source?.baseUrl === 'string' && cadence.source.baseUrl.trim()) {
      raw = cadence.source.baseUrl.trim();
    } else {
      raw = globalThis.manifest.baseUrl;
    }
    const match = /^https?:\/\/([^/?#:]+)/i.exec(raw);
    return match ? match[1].toLowerCase() : '18comic.vip';
  }

  function coverUrl(id, host) {
    return 'https://cdn-msp.' + host + '/media/albums/' + encodeURIComponent(String(id)) + '_3x4.jpg';
  }

  async function discoverNodes() {
    if (discoveredNodes) return discoveredNodes;
    const valid = [];
    const seen = new Set();
    try {
      const res = await cadence.http.get(DISCOVERY_URL);
      if (res && res.status === 200 && typeof res.body === 'string' && res.body.length > 0) {
        const cleaned = res.body.replace(/^\uFEFF/, '').replace(/\s+/g, '');
        if (cleaned) {
          const key = await cadence.crypto.md5(DISCOVERY_SECRET);
          const plain = await cadence.crypto.aesDecrypt({
            cipher: 'ECB',
            key,
            keyEncoding: 'utf8',
            padding: 'pkcs7',
            ciphertext: cleaned,
            inputEncoding: 'base64',
            outputEncoding: 'utf8',
          });
          const parsed = JSON.parse(plain);
          if (Array.isArray(parsed?.Server)) {
            for (const entry of parsed.Server) {
              if (isValidPublicDomain(entry)) {
                const host = entry.trim().toLowerCase();
                if (!seen.has(host)) {
                  seen.add(host);
                  valid.push(host);
                }
              }
            }
          }
        }
      }
    } catch {
      // Fall back to built-in servers below.
    }
    for (const fallback of FALLBACK_SERVERS) {
      if (!seen.has(fallback)) {
        seen.add(fallback);
        valid.push(fallback);
      }
    }
    discoveredNodes = valid;
    return discoveredNodes;
  }

  async function candidateNodes() {
    const pref = String((await cadence.prefs?.get?.('apiNode')) || 'auto').trim();
    if (pref && pref !== 'auto' && isValidPublicDomain(pref)) {
      const selected = pref.toLowerCase();
      return [selected, ...FALLBACK_SERVERS.filter(h => h !== selected)];
    }
    const nodes = await discoverNodes();
    if (activeAutoNode && nodes.includes(activeAutoNode)) {
      return [activeAutoNode, ...nodes.filter(h => h !== activeAutoNode)];
    }
    return [...nodes];
  }

  function appendLangParam(path) {
    const normalized = path.startsWith('/') ? path : '/' + path;
    if (/(?:^|[?&])lang=/.test(normalized)) return normalized;
    return normalized + (normalized.includes('?') ? '&' : '?') + 'lang=CN';
  }

  async function readOptionalJwt() {
    const username = String((await cadence.prefs?.get?.('username')) || '').trim();
    const password = String((await cadence.prefs?.get?.('password')) || '');
    if (!username || !password) return '';
    const hash = await cadence.crypto.sha256(username + '\0' + password);
    const savedJwt = await storageGet(JWT_KEY);
    const savedHash = await storageGet(JWT_HASH_KEY);
    return savedJwt && savedHash === hash ? savedJwt : '';
  }

  async function tryOptionalLogin(nodeHost) {
    try {
      const username = String((await cadence.prefs?.get?.('username')) || '').trim();
      const password = String((await cadence.prefs?.get?.('password')) || '');
      if (!username || !password) return '';
      const ts = String(Math.floor(Date.now() / 1000));
      const token = await cadence.crypto.md5(ts + TOKEN_SECRET);
      const boundary = '----CadenceJmForm' + ts;
      const multipart = [
        '--' + boundary,
        'Content-Disposition: form-data; name="username"',
        '',
        username,
        '--' + boundary,
        'Content-Disposition: form-data; name="password"',
        '',
        password,
        '--' + boundary + '--',
        '',
      ].join('\r\n');
      const url = 'https://' + nodeHost + '/login?lang=CN';
      const res = await cadence.http.post(url, multipart, {
        headers: {
          Token: token,
          Tokenparam: ts + ',' + APP_VERSION,
          'Content-Type': 'multipart/form-data; boundary=' + boundary,
        },
      });
      if (res.status !== 200) return '';
      const data = await unwrapResponse(res.body, token);
      const jwt = typeof data?.jwttoken === 'string' ? data.jwttoken.trim() : '';
      if (!jwt) return '';
      const hash = await cadence.crypto.sha256(username + '\0' + password);
      await storageSet(JWT_KEY, jwt);
      await storageSet(JWT_HASH_KEY, hash);
      return jwt;
    } catch {
      return '';
    }
  }

  async function unwrapResponse(bodyText, aesKey) {
    let envelope;
    try {
      envelope = JSON.parse(bodyText);
    } catch {
      throw cadence.error('parseError', '禁漫接口响应解析失败');
    }
    if (Number(envelope?.code) === 401) {
      throw cadence.error('loginRequired', String(envelope.errorMsg || '请先登录禁漫天堂账号'));
    }
    if (envelope?.code !== undefined && Number(envelope.code) !== 200) {
      throw cadence.error('parseError', String(envelope.errorMsg || '禁漫接口返回异常'));
    }
    const rawData = envelope?.data;
    if (typeof rawData === 'string') {
      const cleaned = rawData.replace(/\s+/g, '');
      if (!cleaned) return {};
      let plain;
      try {
        plain = await cadence.crypto.aesDecrypt({
          cipher: 'ECB',
          key: aesKey,
          keyEncoding: 'utf8',
          padding: 'pkcs7',
          ciphertext: cleaned,
          inputEncoding: 'base64',
          outputEncoding: 'utf8',
        });
      } catch {
        throw cadence.error('parseError', '禁漫响应解密失败');
      }
      try {
        return JSON.parse(plain);
      } catch {
        throw cadence.error('parseError', '禁漫明文解析失败');
      }
    }
    return rawData ?? {};
  }

  async function requestApi(path, { retryOnEmptyImages = false } = {}) {
    const nodes = await candidateNodes();
    const prefAuto = String((await cadence.prefs?.get?.('apiNode')) || 'auto').trim() === 'auto';
    const maxAttempts = Math.min(nodes.length, MAX_SWITCHES + 1);
    const fullPath = appendLangParam(path);
    let jwt = await readOptionalJwt();
    let retriedAuth = false;
    let lastFailure = null;

    for (let attempt = 0; attempt < maxAttempts; attempt++) {
      const host = nodes[attempt];
      const ts = String(Math.floor(Date.now() / 1000));
      const token = await cadence.crypto.md5(ts + TOKEN_SECRET);
      const headers = {
        Token: token,
        Tokenparam: ts + ',' + APP_VERSION,
      };
      if (jwt) headers.Authorization = 'Bearer ' + jwt;
      const url = 'https://' + host + fullPath;

      let res;
      try {
        res = await cadence.http.get(url, { headers });
      } catch {
        lastFailure = { code: 'networkError', message: '禁漫 API 节点连接失败' };
        continue;
      }

      if (res.status === 503) {
        const retryAfter = getHeader(res.headers, 'retry-after').trim();
        const cfMitigated = getHeader(res.headers, 'cf-mitigated').trim().toLowerCase();
        if (retryAfter) {
          throw cadence.error('rateLimited', '站点限流，请稍后重试');
        }
        if (cfMitigated === 'challenge' || /cf-chl-|Just a moment/i.test(String(res.body || ''))) {
          throw cadence.error('challengeRequired', '站点需要安全验证，请在内置浏览器中完成验证');
        }
        lastFailure = { code: 'networkError', message: 'HTTP 503' };
        continue;
      }

      if (res.status === 429) {
        throw cadence.error('rateLimited', '请求过于频繁，请稍后重试');
      }
      if (res.status === 403) {
        throw cadence.error('challengeRequired', '站点需要安全验证，请在内置浏览器中完成验证');
      }
      if (res.status === 401) {
        await clearJwt();
        if (!retriedAuth) {
          retriedAuth = true;
          const fresh = await tryOptionalLogin(host);
          if (fresh) {
            jwt = fresh;
            attempt--;
            continue;
          }
        }
        throw cadence.error('loginRequired', '请先登录禁漫天堂账号');
      }
      if (res.status !== 200) {
        throw cadence.error('networkError', 'HTTP ' + res.status);
      }

      let decoded;
      try {
        decoded = await unwrapResponse(res.body, token);
      } catch (err) {
        if (err?.cadenceCode === 'loginRequired' && !retriedAuth) {
          await clearJwt();
          retriedAuth = true;
          const fresh = await tryOptionalLogin(host);
          if (fresh) {
            jwt = fresh;
            attempt--;
            continue;
          }
        }
        throw err;
      }

      if (retryOnEmptyImages && (!Array.isArray(decoded?.images) || decoded.images.length === 0)) {
        lastFailure = { code: 'parseError', message: '章节图片列表为空' };
        continue;
      }

      if (prefAuto) activeAutoNode = host;
      return decoded;
    }

    throw cadence.error(lastFailure?.code || 'networkError', lastFailure?.message || '禁漫 API 节点不可用');
  }

  async function getBlockedTerms() {
    const raw = String((await cadence.prefs?.get?.('blockGenres')) || '');
    const terms = [];
    for (const line of raw.split(/\r?\n/)) {
      const clean = line.replace(/\/\/.*$/, '').trim();
      if (!clean) continue;
      for (const word of clean.split(/\s+/)) {
        if (word) terms.push(word.toLowerCase());
      }
    }
    return terms;
  }

  function isBlockedItem(item, blockedTerms) {
    if (!blockedTerms.length) return false;
    const fields = [
      item?.name,
      item?.title,
      item?.category?.title,
      item?.category_sub?.title,
      ...(Array.isArray(item?.tags) ? item.tags : []),
    ]
      .filter(Boolean)
      .map(v => decodeHtmlEntities(String(v)).toLowerCase());
    return blockedTerms.some(term => fields.some(f => f.includes(term)));
  }

  function toListItem(item, host) {
    const id = String(item?.id ?? '').trim();
    const title = decodeHtmlEntities(String(item?.name || item?.title || '').trim());
    if (!id || !title) return null;
    const card = {
      mediaId: id,
      title,
      cover: coverUrl(id, host),
    };
    const cat = decodeHtmlEntities(String(item?.category?.title || '').trim());
    if (cat) card.remark = cat;
    return card;
  }

  function computeHasNextPage(rawItems, total, page) {
    if (!rawItems.length) return false;
    const totalNum = Number(total);
    if (Number.isFinite(totalNum) && totalNum > 0) {
      return (page - 1) * 80 + rawItems.length < totalNum;
    }
    return rawItems.length >= 80;
  }

  async function computeImageTransform(url) {
    if (!url.includes('media/photos') || url.includes('_3x4.jpg')) return null;
    const pathMatch = /^https?:\/\/[^/?#]+(\/[^?#]*)/i.exec(url);
    if (!pathMatch) return null;
    const segments = pathMatch[1].split('/').filter(Boolean);
    if (segments.length < 2) return null;
    const aidRaw = segments[segments.length - 2];
    if (!/^\d+$/.test(aidRaw)) return null;
    const aid = Number(aidRaw);
    if (!Number.isSafeInteger(aid) || aid < 220980) return null;

    const fileName = segments[segments.length - 1];
    const dotPos = fileName.indexOf('.');
    const imgIndex = dotPos >= 0 ? fileName.slice(0, dotPos) : fileName;

    let count;
    if (aid < 268850) {
      count = 10;
    } else if (aid < 421926) {
      const hex = await cadence.crypto.md5(String(aid) + imgIndex);
      count = 2 * (hex.charCodeAt(31) % 10) + 2;
    } else {
      const hex = await cadence.crypto.md5(String(aid) + imgIndex);
      count = 2 * (hex.charCodeAt(31) % 8) + 2;
    }

    return {
      type: 'reverseVerticalStrips',
      count,
      remainderMode: 'firstDest',
      skipGif: true,
    };
  }

  async function browseFilter(order, page = 1) {
    const p = Math.max(1, Number(page) || 1);
    const data = await requestApi('/categories/filter?page=' + p + '&c=0&o=' + order + '&lang=CN');
    const rawItems = Array.isArray(data?.content) ? data.content : [];
    const blocked = await getBlockedTerms();
    const host = await mirrorHost();
    const items = rawItems
      .filter(item => !isBlockedItem(item, blocked))
      .map(item => toListItem(item, host))
      .filter(Boolean);
    return { items, hasNextPage: computeHasNextPage(rawItems, data?.total, p) };
  }

  globalThis.getPopular = async function getPopular(page = 1) {
    return browseFilter('mv', page);
  };

  globalThis.getLatest = async function getLatest(page = 1) {
    return browseFilter('mr', page);
  };

  async function lookupDirectAlbum(aid) {
    const album = await requestApi('/album?id=' + encodeURIComponent(aid) + '&lang=CN');
    const id = String(album?.id ?? '').trim();
    const title = decodeHtmlEntities(String(album?.name || '').trim());
    if (!id || !title || isBlockedItem(album, await getBlockedTerms())) {
      return { items: [], hasNextPage: false };
    }
    const host = await mirrorHost();
    return {
      items: [{ mediaId: id, title, cover: coverUrl(id, host) }],
      hasNextPage: false,
    };
  }

  globalThis.search = async function search(keyword, page = 1) {
    const q = String(keyword || '').trim();
    const p = Math.max(1, Number(page) || 1);
    if (!q) return globalThis.getPopular(p);

    const directMatch = /^(?:jm)?(\d+)$/i.exec(q);
    if (directMatch) {
      return lookupDirectAlbum(directMatch[1]);
    }

    const data = await requestApi(
      '/search?search_query=' + encodeURIComponent(q) + '&o=mr&search_type=photos&page=' + p + '&lang=CN',
    );
    const redirectAid = String(data?.redirect_aid ?? '').trim();
    if (/^\d+$/.test(redirectAid)) {
      return lookupDirectAlbum(redirectAid);
    }

    const rawItems = Array.isArray(data?.content) ? data.content : [];
    const blocked = await getBlockedTerms();
    const host = await mirrorHost();
    const items = rawItems
      .filter(item => !isBlockedItem(item, blocked))
      .map(item => toListItem(item, host))
      .filter(Boolean);
    return { items, hasNextPage: computeHasNextPage(rawItems, data?.total, p) };
  };

  globalThis.getDetail = async function getDetail(comicId) {
    const id = String(comicId || '').trim();
    if (!/^\d+$/.test(id)) {
      throw cadence.error('parseError', '无效的作品标识');
    }
    const data = await requestApi('/album?id=' + encodeURIComponent(id) + '&lang=CN');
    const albumId = String(data?.id ?? id).trim();
    const title = decodeHtmlEntities(String(data?.name || '').trim());
    if (!title) {
      throw cadence.error('parseError', '未找到作品详情');
    }
    const host = await mirrorHost();
    const desc = decodeHtmlEntities(String(data?.description || '').trim());
    const rawAuthor = Array.isArray(data?.author) ? data.author.join(', ') : String(data?.author || '');
    const author = decodeHtmlEntities(rawAuthor.trim());
    const tags = Array.isArray(data?.tags)
      ? data.tags.map(t => decodeHtmlEntities(String(t || '').trim())).filter(Boolean)
      : [];

    let chapters;
    if (Array.isArray(data?.series) && data.series.length > 0) {
      chapters = [...data.series].reverse().map((ch, index) => {
        const chId = String(ch?.id ?? '').trim();
        const sort = String(ch?.sort ?? '').trim();
        const chName = decodeHtmlEntities(String(ch?.name || '').trim());
        const chTitle = sort ? (chName ? '第' + sort + '话 ' + chName : '第' + sort + '话') : (chName || '单章节');
        return { chapter_id: chId, title: chTitle, index };
      });
    } else {
      chapters = [{ chapter_id: albumId, title: '单章节', index: 0 }];
    }

    return {
      title,
      cover: coverUrl(albumId, host),
      desc,
      author,
      tags,
      chapters,
    };
  };

  globalThis.getChapterPages = async function getChapterPages(comicId, chapterId) {
    const cid = String(chapterId || '').trim();
    if (!/^\d+$/.test(cid)) {
      throw cadence.error('parseError', '无效的章节标识');
    }
    const data = await requestApi('/comic_read?id=' + encodeURIComponent(cid) + '&express=&lang=CN', {
      retryOnEmptyImages: true,
    });
    const images = Array.isArray(data?.images) ? data.images : [];
    if (!images.length) {
      throw cadence.error('parseError', '章节图片列表为空');
    }
    const host = await mirrorHost();
    const pages = [];
    for (let i = 0; i < images.length; i++) {
      const entry = String(images[i] || '').trim();
      if (!entry) continue;
      const url = /^https:\/\//i.test(entry)
        ? entry
        : 'https://cdn-msp.' + host + '/media/photos/' + encodeURIComponent(cid) + '/' + encodeURIComponent(entry);
      if (!/^https:\/\/[^\s\\#\x00-\x1f\x7f]+$/i.test(url)) {
        throw cadence.error('parseError', '章节图片地址无效');
      }
      const transform = await computeImageTransform(url);
      const page = { index: pages.length, url, httpHeaders: {} };
      if (transform) page.imageTransform = transform;
      pages.push(page);
    }
    if (!pages.length) {
      throw cadence.error('parseError', '章节图片列表为空');
    }
    return { pages };
  };
}
