export const manifest = {
  "schemaVersion": 2,
  "description": "仅支持公开免费章节。受保护的响应请使用官方浏览器阅读。",
  "id": "kei.zh.bilibilimanga",
  "name": "哔哩哔哩漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://manga.bilibili.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages",
    "lazyPages"
  ],
  "rateLimit": {
    "permits": 2,
    "periodMs": 1000
  },
  "preferences": [
    {
      "key": "quality",
      "label": "画质",
      "type": "select",
      "options": [
        {
          "value": "avif",
          "label": "标准"
        },
        {
          "value": "original",
          "label": "原图"
        }
      ],
      "defaultValue": "avif"
    },
    {
      "key": "showLocked",
      "label": "显示锁章",
      "type": "switch"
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
  const site = globalThis.manifest.id.split('.')[2];
  const json = async (...args) => JSON.parse(await request(...args));
  const form = { 'Content-Type': 'application/x-www-form-urlencoded' };
  const mojo = 'https://mojoin-api.com/comics';
  const ccc = 'https://api.creative-comic.tw/book';
  const mk = 'https://comic.mkzcdn.com';
  const renta = 'https://re-reader.myrenta.com';
  const secret = async name => {
    const value = await cadence.prefs.get(name);
    if (!value) throw cadence.error('loginRequired', '请先配置官方授权信息');
    return value;
  };
  const locked = () => cadence.error('lockedChapter', '请在官方站点阅读受限章节');
  const book = (id, title, cover) => ({ mediaId: String(id), title, cover: cover?.replace(/^\/\//, 'https://') });
  const list = (items, hasNextPage = false) => ({ items, hasNextPage });
  async function bili(method, body) {
    const result = await json('/twirp/comic.v1.Comic/' + method + '?device=pc&platform=web&nov=27&a=810', body);
    if (result.code === -101) throw cadence.error('loginRequired', '请登录哔哩哔哩');
    if (result.bytes_data || result.bytesData || result.code !== 0) {
      if (/付费|购买|锁定|VIP/.test(result.msg)) throw locked();
      throw cadence.error('challengeRequired', '该请求需要官方浏览器授权');
    }
    return result.data;
  }
  async function noya(route, body) {
    const user = await cadence.prefs.get('user');
    if (user && !loggedIn) {
      const reply = await json('https://noymanga.com/api/login', 'user=' + enc(user) + '&pass=' + enc(await secret('password')), form);
      if (reply.status !== 'login') throw cadence.error('loginRequired', '请检查账号');
      loggedIn = true;
    }
    return json(route, body, { ...form, Referer: 'https://noymanga.com/' });
  }
  let loggedIn = false;
  let imageIndex;
  const noyaImage = id => base().replace('api.', 'img.') + '/' + id;
  async function hanabi(route, body) {
    const headers = { apikey: await secret('apiKey') };
    const token = await cadence.prefs.get('accessToken');
    if (token) headers.Authorization = 'Bearer ' + token;
    return json('/rest/v1/' + route, body, headers);
  }
  async function browse(page, query = '') {
    const q = enc(query);
    switch (site) {
      case 'bilibilimanga': {
        const rows = query ? (await bili('Search', { key_word: query, page_num: page, page_size: 15 })).list
          : await bili('ClassPage', { style_id: -1, area_id: -1, is_finish: -1, order: 0, special_tag: -1, page_num: page, page_size: 15, is_free: -1 });
        return list(rows.map(r => book(r.season_id ?? r.id, r.real_title || r.title.replace(/<[^>]+>/g, ''), r.vertical_cover)), rows.length === 15);
      }
      case 'hikarinagi': {
        const { list: data } = await json('/api/pages/mangas/browse?page=' + page + '&page_size=24' + (query ? '&search=' + q : ''));
        return list(data.items.map(r => book(r.id, r.name_cn || r.name, hikariCover(r))), page < data.meta.total_pages);
      }
      case 'hanabimanga': {
        const rows = query ? await hanabi('rpc/search_comics_pgroonga', { search_term: query, items_per_page: '20', page_number: String(page) })
          : await hanabi('comics?order=popularity_daily.desc.nullslast&offset=' + (page - 1) * 20 + '&limit=20');
        return list(rows.map(r => book(r.id, r.title, r.cover_url)), rows.length === 20);
      }
      case 'noyacg': {
        const data = query ? await noya('/api/v4/search/fetch', 'value=' + q + '&page=' + page + '&type=book')
          : await noya('/api/readLeaderboard', 'type=day&page=' + page);
        return list((data.info || data.data).map(r => {
          const id = r.Bid ?? r.id;
          return book(id, r.Bookname || r.name, noyaImage(id + '/m1.webp'));
        }), page * 20 < (data.len ?? data.count));
      }
      case 'mojoin': {
        const { data } = await json(mojo + (query ? '/search/page?keyword=' + q + '&subtype=1&page=' + page + '&rows_per_page=30' : '/rank'));
        return list((query ? data.data : data.pop).map(r => book(r.id, r.name, r.small_cover || r.cover)), !!query && page < data.last_page);
      }
      case 'creativecomic': {
        const size = query ? 12 : 24;
        const { data } = await json(ccc + '?page=' + page + '&rows_per_page=' + size + '&class=2&sort_by=' +
          (query ? 'updated_at&category=all&keyword=' + q : 'like_count'));
        return list(data.data.map(r => book(r.id, r.name, r.image1)), page * size < data.total);
      }
      case 'mkzhan': {
        const { data } = await json(mk + '/search/' + (query ? 'keyword/?keyword=' + q : 'filter/?order=1') + '&page_num=' + page + '&page_size=30');
        return list(data.list.map(r => book(r.comic_id, r.title, r.cover)), page * 30 < data.count);
      }
      case 'renta': {
        const data = await json('https://bff.myrenta.com/search', { page, query_string: query, sort: [{ sales: 'desc' }],
          price_status: [], category_group: '漫畫', adult: [0, 1], fields: ['sid', 'tid', 'name', 'author', 'instalment_status', 'is_adult'] });
        return list(data.records.map(r => book(r.sid, r.name, 'https://cover.myrenta.com/' + r.tid + '.jpg')), data.from + data.records.length < data.total_hits);
      }
      case 'yibenmanhua': {
        const { data } = query ? await json('/api/cartoon/searchResult?keyword=' + q + '&page=' + page + '&pagesize=20')
          : await json('/api/cartoon/list', 'page=' + page + '&pagesize=20&cartoon_category_id=0&is_pay=0&is_end=0&order=0', form);
        return list(data.list.map(r => book(r.id, r.title, r.pc_v_cover)), page < data.max_page);
      }
    }
  }
  globalThis.getPopular = async (page = 1) => browse(page);
  globalThis.search = async (query, page = 1) => browse(page, query);
  function hikariCover(row) {
    const src = row.covers[0]?.media.src;
    return src?.startsWith('/') ? 'https://imagesp.yurari.moe' + src : src;
  }
  function unwrap([, value]) {
    if (Array.isArray(value)) return value.map(unwrap);
    if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, unwrap(v)]));
    return value;
  }
  async function detail(id) {
    const chapters = [];
    function add(value, title, paid = false, count) {
      const chapter_id = (paid ? 'locked:' : '') + value;
      chapters.push({ chapter_id, title, index: chapters.length, count });
    }
    switch (site) {
      case 'bilibilimanga': {
        const data = await bili('ComicDetail', { comic_id: Number(id) });
        const show = await cadence.prefs.get('showLocked');
        for (const c of data.ep_list) if (show !== false || !c.is_locked) add(c.id, c.title || c.short_title, c.is_locked);
        return { title: data.title, cover: data.vertical_cover, desc: data.introduction, chapters };
      }
      case 'hikarinagi': {
        const { manga, chapters: rows } = await json('/api/pages/mangas/' + enc(id));
        for (const c of rows) add(c.id, c.title || c.chapter_number);
        return { title: manga.name_cn || manga.name, cover: hikariCover(manga), desc: manga.summary, chapters };
      }
      case 'hanabimanga': {
        const [data] = await hanabi('comics?select=id,title,summary,cover_url,chapters(id,idx,title,image_count)&id=eq.' + enc(id));
        for (const c of data.chapters) add(c.id, c.title || String(c.idx), !!data.lock_status, c.image_count);
        return { title: data.title, desc: data.summary, cover: data.cover_url, chapters };
      }
      case 'noyacg': {
        const data = await noya('/api/v4/book/' + enc(id) + '?comment=false');
        const info = data.book.info;
        for (const [k, rows] of Object.entries(data.chapters?.data || {})) {
          if (/^\d+$/.test(k)) for (const c of rows) add(c.id, c.name, false, c.count);
        }
        if (!chapters.length) add(id, info.name, false, info.Len);
        return { title: info.Bookname || info.name, desc: info.Description || info.description, cover: noyaImage(id + '/m1.webp'), chapters };
      }
      case 'mojoin': {
        const { data } = await json(mojo + '/book/info/' + enc(id));
        const result = await json(mojo + '/book/' + enc(id) + '/chapter?page=1&rows_per_page=9999');
        for (const c of result.data.data) add(c.customized_number, c.name, c.is_free !== 1);
        return { title: data.name, cover: data.cover, desc: data.intro, chapters };
      }
      case 'creativecomic': {
        const { data } = await json(ccc + '/' + enc(id) + '/info');
        const result = await json(ccc + '/' + enc(id) + '/chapter');
        for (const c of result.data.chapters) add(c.id, c.name, c.is_free !== 1 && c.sales_plan !== 0);
        return { title: data.name, cover: data.image1, desc: data.description, chapters };
      }
      case 'mkzhan': {
        const root = await cadence.html.parse(await request('/' + enc(id) + '/'), base());
        const result = await json(mk + '/chapter/v1/?comic_id=' + enc(id));
        for (const c of result.data) add(c.chapter_id, c.title, c.price > 0);
        return { title: (await root.selectFirst('.de-info__box .comic-title')).text(),
          cover: (await root.selectFirst('.de-info__cover img'))?.attr('data-src').split('!')[0], chapters };
      }
      case 'renta': {
        const root = await cadence.html.parse(await request('/item/' + enc(id)), base());
        async function island(name) {
          const element = await root.selectFirst('astro-island[component-url*=/' + name + '.]');
          return unwrap([0, JSON.parse(element.attr('props'))]);
        }
        const info = await island('TitleAndInfo');
        const { itemTitles } = await island('TitleList2');
        const show = await cadence.prefs.get('showLocked');
        for (const c of itemTitles) {
          const paid = !c.provide_free_reading && !c.is_free;
          if (!paid || show !== false) add(c.id, c.name, paid);
        }
        return { title: info.name, cover: 'https://cover.myrenta.com/' + itemTitles[0].id + '.jpg', chapters };
      }
      case 'yibenmanhua': {
        const root = await cadence.html.parse(await request('/comic/id/' + enc(id)), base());
        for (const link of await root.select('.roll li a'))
          add(link.attr('href').split('/').pop(), (await link.selectFirst('.name b')).text(), !!await link.selectFirst('img.lk'));
        return { title: (await root.selectFirst('.title i')).text(), cover: (await root.selectFirst('img.cover')).attr('src'), chapters };
      }
    }
  }
  globalThis.getDetail = detail;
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
  async function transformed(url, ciphertext, credential) {
    const digest = await cadence.crypto.sha512(credential);
    const plaintext = await cadence.crypto.aesDecrypt({ cipher: 'CBC', ciphertext,
      key: digest.slice(0, 64), iv: digest.slice(30, 62), keyEncoding: 'hex', ivEncoding: 'hex' });
    const [key, iv] = plaintext.split(':');
    return { url, imageTransform: { type: 'aesDecrypt', cipher: 'CBC', key, iv,
      keyEncoding: 'hex', ivEncoding: 'hex', outputFormat: 'dataUri' } };
  }
  async function tileGrid({ ticket, nonce, cols, rows }) {
    const size = cols * rows;
    if (![cols, rows].every(n => Number.isInteger(n) && n >= 1 && n <= 64) || size < 2 || size > 256)
      throw Error('Invalid tile grid');
    const key = await secret('ticketKey');
    if (!/^[a-f0-9]{64}$/i.test(key)) throw Error('Invalid ticket key');
    const seed = await cadence.crypto.aesDecrypt({ cipher: 'GCM', key, keyEncoding: 'hex',
      iv: nonce, ivEncoding: 'base64', ciphertext: ticket });
    const digest = await cadence.crypto.sha256(seed);
    const words = digest.match(/.{8}/g).map(word => parseInt(word.match(/../g).reverse().join(''), 16));
    const state = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574, ...words, 0, 0, 0, 0];
    const rotate = (n, shift) => n << shift | n >>> (32 - shift);
    let block, pos = 16;
    function quarter(a, b, c, d) {
      block[a] += block[b];
      block[d] = rotate(block[d] ^ block[a], 16);
      block[c] += block[d];
      block[b] = rotate(block[b] ^ block[c], 12);
      block[a] += block[b];
      block[d] = rotate(block[d] ^ block[a], 8);
      block[c] += block[d];
      block[b] = rotate(block[b] ^ block[c], 7);
    }
    function next() {
      if (pos === 16) {
        block = new Uint32Array(state);
        for (let i = 0; i < 4; i++) {
          for (let j = 0; j < 4; j++) quarter(j, j + 4, j + 8, j + 12);
          for (let j = 0; j < 4; j++) quarter(j, 4 + (j + 1) % 4, 8 + (j + 2) % 4, 12 + (j + 3) % 4);
        }
        for (let i = 0; i < 16; i++) block[i] += state[i];
        state[12]++;
        pos = 0;
      }
      return block[pos++];
    }
    const destinations = Array.from({ length: size }, (_, i) => i);
    for (let i = size - 1; i > 0; i--) {
      const j = next() % (i + 1);
      [destinations[i], destinations[j]] = [destinations[j], destinations[i]];
    }
    const mapping = [];
    destinations.forEach((dest, source) => { mapping[dest] = source; });
    return { type: 'tileGrid', rows, cols, mapping };
  }
  async function pages(id, chapter, entry) {
    const cid = enc(chapter);
    switch (site) {
      case 'bilibilimanga': {
        const data = await bili('GetImageIndex', { ep_id: Number(chapter) });
        imageIndex = { id, chapter, images: data.images };
        return data.images.map((_, i) => ({ lazy: true, pageToken: String(i) }));
      }
      case 'hikarinagi': {
        const data = await json('/api/pages/mangas/reader/' + enc(id) + '/' + cid);
        const seed = await secret('readerSeed');
        if (!/^[a-f0-9]{64}$/i.test(seed)) throw Error('Invalid reader seed');
        const output = [];
        for (const page of data.manifest.pages) {
          const aad = 'manga:page:' + id + ':' + chapter + ':' + page.id;
          const hex = await cadence.crypto.hmacSha512(aad + ':' + Date.now() + ':' + output.length, seed);
          const bytes = hex.match(/../g).map(v => parseInt(v, 16));
          const key = bytes.slice(0, 32).map((v, i) => v ^ bytes[i + 32]);
          const p = base64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
          output.push({ url: base() + '/api/v3/reader/mangas/' + enc(id) + '/chapters/' + cid + '/pages/' + enc(page.id) + '/content',
            requestMethod: 'POST', requestBody: JSON.stringify({ p }), httpHeaders: { Origin: base(), 'Content-Type': 'application/json' },
            imageTransform: { type: 'aesDecrypt', cipher: 'GCM', key: base64(key), keyEncoding: 'base64', prependedIvLength: 12, aad } });
        }
        return output;
      }
      case 'hanabimanga': {
        if (!(entry.count > 0 && entry.count <= 10000)) throw Error('Invalid page count');
        const headers = { apikey: await secret('apiKey'), Authorization: 'Bearer ' + await secret('accessToken') };
        const output = [];
        for (let offset = 0; offset < entry.count; offset += 30) {
          const pages = Array.from({ length: Math.min(30, entry.count - offset) }, (_, i) => String(offset + i + 1).padStart(3, '0'));
          const data = await json('/functions/v1/sd-image-url', { comic_id: Number(id), chapter_id: chapter, pages }, headers);
          const imageTransform = data.scrambleInfo ? await tileGrid(data.scrambleInfo) : undefined;
          for (const { url } of data.urls) output.push({ url, imageTransform });
        }
        return output;
      }
      case 'noyacg': {
        const folder = id === chapter ? id : id + '/' + chapter;
        if (!(entry.count > 0 && entry.count <= 10000)) throw Error('Invalid page count');
        return Array.from({ length: entry.count }, (_, i) => ({ url: noyaImage(folder + '/' + (i + 1) + '.webp') }));
      }
      case 'mojoin': {
        const { data } = await json(mojo + '/book/' + enc(id) + '/chapter/' + cid);
        if (!data?.content) throw locked();
        const credential = await secret('readingKey');
        const output = [];
        for (const image of data.content) output.push(await transformed(image.url, image.key, credential));
        return output;
      }
      case 'creativecomic': {
        const credential = await secret('accessToken');
        const { data } = await json(ccc + '/chapter/' + cid, undefined, { device: 'web_desktop', Authorization: 'Bearer ' + credential });
        return data.chapter.proportion.map(p => ({ lazy: true, pageToken: String(p.id) }));
      }
      case 'mkzhan': {
        const { data } = await json(mk + '/chapter/content/v1/?comic_id=' + enc(id) + '&chapter_id=' + cid + '&format=1&quality=1&type=1');
        if (!data?.page) throw locked();
        return data.page.map(p => ({ url: p.image.replace(/^https?:\/\/[^/]+/, 'https://oss.mkzcdn.com').split('!')[0] }));
      }
      case 'renta': {
        const token = await request(renta + '/auth/free-token/' + cid, undefined, { Referer: renta + '/viewer/' + cid });
        if (!token || /<html|登录|登入/i.test(token)) throw cadence.error('loginRequired', '请登录 Renta!');
        const data = await json(renta + '/epub/' + cid + '?caps=avif,webp,jpeg', undefined, { Authorization: 'Bearer ' + token });
        return data.pages.map(p => ({ url: p.src }));
      }
      case 'yibenmanhua': {
        const timestamp = Math.floor(Date.now() / 1000);
        const sign = await cadence.crypto.md5('cartoon_id' + id + 'chapter_id' + chapter + 'modesupppertimestamp' + timestamp);
        const { data } = await json('/api/chapter/index?cartoon_id=' + enc(id) + '&chapter_id=' + cid +
          '&mode=suppper&timestamp=' + timestamp + '&sign=' + sign.toUpperCase());
        return (data.type === '3' ? data.japan_list : data.list).map(p => ({ url: p.img }));
      }
    }
  }
  async function check(id, chapter) {
    if (chapter.startsWith('locked:')) throw locked();
    const entry = (await detail(id)).chapters.find(c => c.chapter_id === chapter);
    if (!entry) throw locked();
    return entry;
  }
  globalThis.getChapterPages = async (id, chapter) => {
    const entries = await pages(id, chapter, await check(id, chapter));
    return { pages: entries.map((p, index) => ({ ...p, index })) };
  };
  if (site === 'creativecomic' || site === 'bilibilimanga') globalThis.resolvePageUrl = async (id, chapter, token) => {
    if (site === 'creativecomic') {
      const rows = await pages(id, chapter, await check(id, chapter));
      if (!rows.some(r => r.pageToken === token)) throw Error('Invalid page');
      const credential = await secret('accessToken');
      const { data } = await json(ccc + '/chapter/image/' + enc(token), undefined, { device: 'web_desktop', Authorization: 'Bearer ' + credential });
      return transformed('https://storage.googleapis.com/ccc-www/fs/chapter_content/encrypt/' + enc(token) + '/2', data.key, credential);
    }
    if (imageIndex?.id !== id || imageIndex.chapter !== chapter) await pages(id, chapter, await check(id, chapter));
    const image = imageIndex.images[Number(token)];
    if (!image) throw Error('Invalid page');
    const quality = await cadence.prefs.get('quality') === 'original' ? '' : '@1100w.avif';
    const [result] = await bili('ImageToken', { urls: JSON.stringify([image.path + quality]) });
    return { url: result.complete_url };
  };
}
