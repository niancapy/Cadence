export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.dingmanhua",
  "name": "顶漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.dingmanhua.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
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
  const absolute = url => url.startsWith('//') ? 'https:' + url : url.startsWith('/') ? base() + url : url;
  const doc = async path => cadence.html.parse(await request(path), absolute(path));
  const text = async (node, selector) => (await node.selectFirst(selector))?.text().trim();
  const key = async href => {
    const path = href.replace(base(), '');
    if (!/^\/(?!\/)/.test(path) || /[#\\]|\.\.|[?&](?:token|sig|signature|access_token|api_key)=/i.test(decodeURIComponent(path))) throw Error('Invalid path');
    return 'k1:' + (await cadence.crypto.base64UrlEncode(path)).replace(/=+$/, '');
  };
  async function path(id) {
    const value = await cadence.crypto.base64UrlDecode(id.slice(3));
    if (await key(value) !== id) throw Error('Invalid key');
    return value;
  }
  const desktop = 'https://ac.qq.com';
  const profiles = {
    dingmanhua: ['.manga-card, .update-item, .all-rank-winner, .all-rank-row, .rank-row', 'a', '#mangaTitle', '#mangaCover', 'a.pagination-btn[href]:contains(下一页)'],
    wmanhua: ['.rank-winner, .rank-row[href], .rising-list a', 'a', '.comic-profile h1', '.comic-profile .profile-cover img', '.pager a[href]:contains(下一页)'],
    bilimanga: ['.book-layout', '', '.book-title', '.book-cover', '.pagination a.next', '.chapter-li-a'],
    comicabc: ['div.cu-grid .cu-card', 'a.cu-title, a.cu-cover', '.item_content_box .h2', '.item-cover img', 'div.pager a span.mdi-skip-next', '#chapters a, .comic_chapters a'],
    tencentcomics: ['ul.ret-search-list.clearfix > li', 'div > a', '.works-intro-title > strong', 'div.works-cover.ui-left > a > img', '.mod-page-next', '.chapter-page-all .works-chapter-item'],
    guoman8: ['#contList a.bcover, .book-result a.bcover', '', '.book-title h1', '.hcover img', '.pager a:contains(下一页)', '.chapter-list ul a'],
    laimanhua: ['.itemBox', 'a.title', '.intro_l h1', '.info_cover img', '.NewPages a:contains(下一页)', '.plist li a'],
    mycomic: ['div.grid > div.group', 'a', 'div[data-flux-card] div[data-flux-heading]', 'img.object-cover', 'nav[role=navigation] a[rel=next]'],
    wnacg: ['.gallary_item', '.title > a', 'h2', 'div.uwthumb img', 'span.thispage + a'],
    yiqiqimanhua: ['#main article', '.entry-title a', '', '', 'a.next.page-numbers'],
    bookwalkertw: ['.bw_searchbox, .bwbookitem', 'a', '', '', 'a[rel=next]'],
  };
  const [cards, anchor, heading, poster, next, links] = profiles[site];
  const img = node => {
    const src = node?.attr('data-src') || node?.attr('data-original') || node?.attr('data-cc-src') || node?.attr('src');
    return src && absolute(src.split('@!')[0]);
  };
  async function route(page, query) {
    const q = enc(query);
    switch (site) {
      case 'dingmanhua':
      case 'wmanhua': return query ? '/search?query=' + q + '&page=' + page : '/hot';
      case 'bilimanga': return query ? '/search/' + q + '_' + page + '.html'
        : '/top/' + (await cadence.prefs.get('ranking') || 'weekvisit') + '/' + page + '.html';
      case 'comicabc': return query ? '/member/search.aspx?key=' + q + '&page=' + page : '/comic/h-' + page + '.html';
      case 'tencentcomics': return query ? '/search/result?word=' + q + '&page=' + page : desktop + '/Comic/all/search/hot/page/' + page;
      case 'guoman8': return (query ? '/search/q_' + q : '/list/order-hits') + '-p-' + page;
      case 'laimanhua': return query ? '/statics/search.aspx?key=' + q + '&page=' + page
        : 'https://m.laimanhua88.com/kanmanhua/zaixian_hit.html';
      case 'mycomic': {
        const lang = await cadence.prefs.get('language');
        return (lang === 'cn' ? '/cn' : '') + '/comics?' + (query ? 'q=' + q : 'sort=-views') + '&page=' + page;
      }
      case 'wnacg': return query ? '/search/index.php?s=create_time_DESC&q=' + q + '&p=' + page
        : '/albums-favorite_ranking-page-' + page + '-type-week.html';
      case 'yiqiqimanhua': return (page > 1 ? '/page/' + page + '/' : '/') + (query ? '?s=' + q : '');
      case 'bookwalkertw': return '/search?m=2&series_display=1&order=rank&page=' + page + (query ? '&w=' + q : '');
    }
  }
  async function list(page, query = '') {
    const root = await doc(await route(page, query));
    if (site === 'bilimanga' && await root.selectFirst('form:has(img[src*=checkcode.php])'))
      throw cadence.error('challengeRequired', '请在内置浏览器中完成验证码');
    const blocked = site === 'wnacg' ? (await cadence.prefs.get('blocked') || '').split(/[,，\n]/).filter(Boolean) : [];
    const searchCards = { wmanhua: 'a.book', laimanhua: '#dmList li', tencentcomics: 'ul > li.comic-item > a' };
    const items = new Map();
    for (const row of await root.select(query && searchCards[site] || cards)) {
      const selector = query && site === 'laimanhua' ? 'a.pic' : anchor;
      const a = row.attr('href') || !selector ? row : await row.selectFirst(selector);
      const image = await row.selectFirst('img');
      let title = a.attr('title') || image?.attr('alt') || a.text();
      let cover = img(image);
      let href = a.attr('href').replace('https://m.laimanhua88.com', '');
      if (site === 'wmanhua') {
        title = await text(row, 'h1, h3, strong');
        cover = absolute((await row.selectFirst('[style*=background-image]')).attr('style').split("'")[1]);
      }
      if (site === 'comicabc') title = await text(row, '.cu-title');
      if (site === 'bookwalkertw') title = await text(row, 'h4');
      if (site === 'tencentcomics') {
        href = href.replace(desktop, '').replace('/Comic/comicInfo/', '/comic/index/');
        if (query) title = await text(row, 'div > strong');
      }
      if (site === 'yiqiqimanhua') title = a.text();
      if (blocked.some(word => title.includes(word))) continue;
      const mediaId = await key(href);
      items.set(mediaId, { mediaId, title, cover });
    }
    return { items: [...items.values()], hasNextPage: !!await root.selectFirst(next) };
  }
  globalThis.getPopular = async (page = 1) => list(page);
  globalThis.search = async (query, page = 1) => list(page, query);
  async function post(route) {
    const id = /(?:\/|[?&]p=)(\d+)(?:\.html)?\/?$/.exec(route)[1];
    return JSON.parse(await request('/?rest_route=/wp/v2/posts/' + id + '&_fields=title,date_gmt,categories,content'));
  }
  globalThis.getDetail = async mediaId => {
    let route = await path(mediaId);
    const chapters = [];
    async function add(href, title, locked = false) {
      chapters.push({ chapter_id: (locked ? 'locked:' : '') + await key(href), title, index: chapters.length });
    }
    if (site === 'yiqiqimanhua') {
      const data = await post(route);
      const title = await text(await cadence.html.parse(data.title.rendered, base()), 'body');
      await add(route, title);
      return { title, chapters, cover: img(await (await cadence.html.parse(data.content.rendered, base())).selectFirst('img[src]')) };
    }
    if (site === 'tencentcomics') route = desktop + route.replace('/comic/index/', '/Comic/comicInfo/');
    const root = await doc(route);
    if (site === 'bookwalkertw') {
      const series = /[?&]series=(\d+)/.exec(route);
      let product = root;
      if (series) {
        const serial = await text(root, 'h1.bookName');
        if (serial) {
          let last = 1;
          for (let page = 1; page <= last; page++) {
            const response = JSON.parse(await request('/serial/next/' + series[1] + '?page=' + page + '&page_type=pc'));
            last = response.last_page;
            for (const episode of response.data)
              await add('/product/' + episode.product_id, (episode.is_preview ? '可试阅 · ' : '') + episode.product_name, true);
          }
          return { title: serial, chapters };
        }
        const first = await (await root.selectFirst(cards)).selectFirst('a');
        const volume = /\/product\/(\d+)/.exec(first.attr('href'))[1];
        product = await doc('/product/' + volume);
      }
      const data = JSON.parse((await product.selectFirst('#app')).attr('data-page')).props.productData;
      if (series) {
        for (const volume of data.product_series_list)
          await add('/product/' + volume.id, (volume.is_preview_series_product ? '可试阅 · ' : '') + volume.name, true);
        return { title: data.product_series_name, cover: data.product_big_image, chapters };
      }
      await add(route, (data.is_preview_product ? '可试阅 · ' : '') + data.product_name, true);
      return { title: data.product_name, cover: data.product_big_image, chapters };
    }
    const result = { title: await text(root, heading), cover: img(await root.selectFirst(poster)), chapters };
    if (site === 'wmanhua') {
      const cover = await root.selectFirst('.comic-profile [style*=background-image]');
      result.cover = absolute(cover.attr('style').split("'")[1]);
    }
    if (site === 'dingmanhua' || site === 'wmanhua') {
      const data = JSON.parse(await request(route.replace(/\.html$/, ''), '', { Referer: base() + route }));
      for (const c of data.data.chapters) await add('/chapter/' + c.contentId + '-' + c.id + '.html', c.chapterName);
    } else if (site === 'mycomic') {
      for (const node of await root.select('div[data-flux-card] + div div[x-data]')) {
        const data = /\bchapters\s*:\s*(\[(?:[^\]"\\]|"(?:\\.|[^"\\])*")*\])/.exec(node.attr('x-data'));
        if (data) for (const c of JSON.parse(data[1])) await add('/chapters/' + c.id, c.title);
      }
    } else if (site === 'wnacg') {
      const aid = /photos-index-aid-(\d+)/.exec(route)[1];
      const pager = await root.select('div.f_left.paginator a[href]');
      const last = Math.max(1, ...pager.map(a => Number(/-page-(\d+)\.html/.exec(a.attr('href'))?.[1] || 1)));
      const seen = new Set();
      for (let page = 1; page <= last; page++) {
        const current = page === 1 ? root : await doc('/photos-index-aid-' + aid + '-page-' + page + '.html');
        for (const a of await current.select('div.sr_compact a.tagshow[data-chid]')) {
          const id = a.attr('data-chid');
          if (seen.has(id)) continue;
          seen.add(id);
          await add('/photos-index-aid-' + id + '.html', a.text());
        }
      }
      if (!chapters.length) await add(route, result.title);
    } else {
      if (site === 'guoman8') result.author = await text(root, '.detail-list span:has(> strong:contains(漫画作者)) a');
      const catalog = site === 'bilimanga' ? await doc('/read/' + /detail\/(\d+)/.exec(route)[1] + '/catalog') : root;
      for (const row of await catalog.select(links)) {
        const a = site === 'tencentcomics' ? await row.selectFirst('a') : row;
        let href = a.attr('href').replace(desktop, '');
        const onclick = /cview\('(\d+)-(\d+)/.exec(row.attr('onclick'));
        if (site === 'comicabc') href = href.replace('https://articles.onemoreplace.tw', '');
        if (site === 'comicabc' && onclick) href = '/online/new-' + onclick[1] + '.html?ch=' + onclick[2];
        if (site === 'bilimanga' && href.startsWith('javascript:')) continue;
        await add(href, a.attr('title') || a.text(), site === 'tencentcomics' && !!await row.selectFirst('.ui-icon-pay'));
      }
    }
    return result;
  };
  // Same bounded dictionary expansion as the converter, bundled for standalone QuickJS.
  function unpackPackedJs(source) {
    if (source.length > 2097152) throw Error('Packed input too large');
    const signature = /function\s*\(\s*p\s*,\s*a\s*,\s*c\s*,\s*k\s*,\s*e\s*,\s*\w+\s*\)/.exec(source);
    if (!signature) throw Error('Unknown packed format');
    const args = /}\s*\(?\s*\(\s*('(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*('(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")\s*\.split\(\s*['"]\|['"]\s*\)/.exec(source.slice(signature.index));
    if (!args) throw Error('Invalid packed arguments');
    const literal = value => value.slice(1, -1).replace(/\\(['"\\\/]|x[\da-f]{2}|u[\da-f]{4}|[nrt])/gi, (_, part) =>
      part.length > 1 ? String.fromCharCode(parseInt(part.slice(1), 16)) : ({ n: '\n', r: '\r', t: '\t' })[part] || part);
    const radix = Number(args[2]);
    const words = literal(args[4]).split('|');
    if (radix < 2 || radix > 62 || words.length !== Number(args[3])) throw Error('Invalid packed dictionary');
    const digits = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    let length = 0;
    return literal(args[1]).replace(/\b[0-9a-zA-Z]+\b/g, token => {
      let index = 0;
      for (const digit of token) {
        const value = digits.indexOf(digit);
        index = index * radix + value;
        if (value >= radix || index >= words.length) return token;
      }
      const word = words[index] || token;
      length += word.length;
      if (length > 4194304) throw Error('Packed output too large');
      return word;
    });
  }
  async function images(route) {
    if (site === 'yiqiqimanhua') {
      const data = await post(route);
      const root = await cadence.html.parse(data.content.rendered, base());
      return (await root.select('img[src]')).map(img);
    }
    if (site === 'wnacg') {
      const html = await request(route.replace('-index-', '-gallery-'));
      return [...html.matchAll(/\/\/[^\s"'\\]+\.(?:jpeg|jpg|png|webp|gif)(?:\?[^\s"'\\]*)?/gi)].map(m => 'https:' + m[0]);
    }
    if (site === 'mycomic' || site === 'bilimanga') {
      const root = await doc(route);
      const pages = await root.select(site === 'mycomic' ? 'img[x-ref]' : '.imagecontent');
      if (site === 'bilimanga' && pages.length > 1)
        throw cadence.error('challengeRequired', '请在内置浏览器中确认阅读顺序');
      return pages.map(img);
    }
    if (site === 'comicabc') {
      const html = await request('https://articles.onemoreplace.tw' + route);
      const data = /(?:var\s+)?(?:images|pages)\s*=\s*(\[[^\]]+\])/.exec(html);
      if (!data) throw cadence.error('challengeRequired', '请使用内置浏览器阅读动态页面');
      return JSON.parse(data[1]);
    }
    if (site === 'tencentcomics') {
      const html = await request(desktop + route);
      let raw = /var DATA\s*=\s*'([^']+)'/.exec(html)[1];
      const nonce = /window\[[^\]]+\]\s*=\s*['"]([\da-zA-Z]+)['"]\s*;?\s*<\/script>/.exec(html);
      if (!nonce && html.includes('window[')) throw cadence.error('challengeRequired', '请在内置浏览器中打开');
      for (const match of [...(nonce?.[1] || '').matchAll(/(\d+)([A-Za-z]+)/g)].reverse()) {
        const offset = Number(match[1]) & 255;
        raw = raw.slice(0, offset) + raw.slice(offset + match[2].length);
      }
      const data = JSON.parse(await cadence.crypto.base64Decode(raw));
      if (!data.chapter.canRead) throw cadence.error('lockedChapter', '付费章节');
      return data.picture.map(row => row.url);
    }
    const html = await request(route);
    if (site === 'guoman8') {
      const data = unpackPackedJs(html);
      return JSON.parse(/"fs"\s*:\s*(\[[^\]]+\])/.exec(data)[1]).filter(Boolean)
        .map(file => file.startsWith('/') ? 'https://images.tingliu.cc' + file : file);
    }
    if (site === 'laimanhua') {
      const data = await cadence.crypto.base64Decode(/qTcms_S_m_murl_e\s*=\s*"([^"]+)"/.exec(html)[1]);
      const id = Number(/qTcms_S_p_id\s*=\s*"(\d+)"/.exec(html)[1]);
      const hosts = ['5er', '789-5', '7fr', 'wt', 'wx'];
      const host = 'https://mhpic' + (id > 542724 ? hosts[id % hosts.length] : '6') + '.tgmhfc.uk';
      return data.split('$qingtiandy$').filter(Boolean).map(file => {
        if (file.startsWith('http')) return file;
        if (file.startsWith('/')) return host + file;
        return base() + '/statics/pic/?p=' + enc(file);
      });
    }
    let folder, count;
    if (site === 'dingmanhua') {
      count = /var num\s*=\s*\w+\("(\d+)"\)/.exec(html)[1];
      folder = /var pasd\s*=\s*"([^"]+)"/.exec(html)[1];
    } else {
      count = /totalPages = parseInt\('(\d+)'\)/.exec(html)[1];
      const [, prefix, id, name] = /imgBaseUrl = '(.+?)' \+ \('(.*?)' \|\| '(.*?)'\)/.exec(html);
      folder = prefix.replace(/\/$/, '') + '/' + enc(id || name) + '/';
    }
    if (+count > 10000) throw Error('Invalid page count');
    return Array.from({ length: +count }, (_, i) => folder + (i + 1) + '.webp');
  }
  globalThis.getChapterPages = async (id, chapter) => {
    if (site === 'bookwalkertw') throw cadence.error('lockedChapter', '受商业 DRM 保护，请在内置浏览器中打开官方站点阅读');
    if (chapter.startsWith('locked:')) throw cadence.error('lockedChapter', '付费章节');
    if (site === 'tencentcomics' && !(await globalThis.getDetail(id)).chapters.some(row => row.chapter_id === chapter))
      throw cadence.error('lockedChapter', '付费章节');
    const urls = await images(await path(chapter));
    if (!urls.length) throw Error('Missing pages');
    return { pages: urls.map((url, index) => ({ index, url: absolute(url), httpHeaders: { Referer: base() + '/' } })) };
  };
}
