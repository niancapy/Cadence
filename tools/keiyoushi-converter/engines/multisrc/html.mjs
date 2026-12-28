export function madara({ base, config, html, request, cards, details, chapters }) {
  const xhr = { 'X-Requested-With': 'XMLHttpRequest' };
  const ajax = base + '/wp-admin/admin-ajax.php';
  return {
    async list(mode, page, keyword) {
      if (config.noAjax) {
        const path = page > 1 ? 'page/' + page + '/' : '';
        const route = mode === 'search' ? '/' + path + '?' + (config.searchParam || 's') + '=' + encodeURIComponent(keyword) + '&post_type=wp-manga'
          : '/' + config.directory + '/' + path + '?m_orderby=' + (mode === 'latest' ? 'latest' : 'views');
        return cards(await html(base + route), mode);
      }
      const body = {
        action: 'madara_load_more', page: String(page - 1), template: config.ajaxTemplate,
        'vars[paged]': '1', 'vars[template]': 'archive', 'vars[posts_per_page]': String(config.size),
        'vars[post_type]': 'wp-manga', 'vars[post_status]': 'publish',
        'vars[manga_archives_item_layout]': 'big_thumbnail',
      };
      if (mode === 'search') body['vars[' + (config.searchParam || 's') + ']'] = keyword;
      else {
        body['vars[orderby]'] = 'meta_value_num';
        body['vars[order]'] = 'DESC';
        body['vars[meta_key]'] = mode === 'latest' ? '_latest_update' : '_wp_manga_views';
      }
      return cards(await html(ajax, body, xhr), mode);
    },
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      const mode = config.chapterMode;
      if (mode === 'MangaPage' && result.chapters.length) return result;
      if (mode.startsWith('AdminAjax')) {
        const node = await doc.selectFirst('[id^=manga-chapters-holder], input.rating-post-id, a[data-post], [data-post-id]');
        const id = node?.attr('data-id') || node?.attr('value') || node?.attr('data-post') || node?.attr('data-post-id') || (await doc.selectFirst('body'))?.attr('class').match(/postid-(\d+)/)?.[1];
        if (!id) throw Error('Missing manga id');
        if (mode === 'AdminAjaxGetChapters') {
          const data = await request(ajax, { action: 'wp-manga-get-chapters', manga_id: id, offset: '0' }, xhr);
          result.chapters = await chapters(await cadence.html.parse(JSON.parse(data.body).data.html, base));
        } else result.chapters = await chapters(await html(ajax, { action: 'manga_get_chapters', manga: id }, xhr));
      } else {
        const url = path.replace(/\/$/, '') + '/ajax/chapters/';
        result.chapters = [];
        for (let page = 1; ; page++) {
          const paged = mode === 'MangaAjaxPaginated';
          const rows = await chapters(await html(paged ? url + '?' + config.pageParam + '=' + page : url, '', xhr));
          if (!rows.length || rows.at(-1).url === result.chapters.at(-1)?.url) break;
          result.chapters.push(...rows);
          if (!paged) break;
        }
      }
      return result;
    },
  };
}

export function themesia({ html, images }) {
  return {
    async pages(path) {
      const doc = await html(path);
      const list = await images(doc);
      if (list.length) return list;
      for (const script of await doc.select('script')) {
        const match = script.data().match(/["']?(?:images|imageUrls)["']?\s*[:=]\s*(\[[^\]]*\])/);
        if (match) return JSON.parse(match[1]);
      }
      throw Error('Missing TS reader data');
    },
  };
}

export function zeist({ base, config, html, json, cards, details }) {
  const feed = base + '/feeds/posts/default/';
  async function entries(url) {
    const { feed } = await json(url);
    return (feed.entry || []).map(item => ({
      title: item.title.$t, url: item.link.find(link => link.rel === 'alternate').href,
      cover: item.media$thumbnail?.url,
    }));
  }
  return {
    async list(mode, page, keyword) {
      if (mode === 'popular') return cards(await html(base), mode);
      const query = '{label:"Series" label:"Manga" label:"Manhwa" label:"Manhua" label:"Doujinshi"} -label:"' +
        config.chapterCategory + '" ' + keyword;
      const rows = await entries(feed + '?alt=json&max-results=26&start-index=' + ((page - 1) * 25 + 1) + '&q=' + encodeURIComponent(query));
      return { rows: rows.slice(0, 25), hasNextPage: rows.length > 25 };
    },
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      for (const script of await doc.select('script')) {
        const data = script.data();
        const label = data.match(/(?:clwd\.run\(|\blabel\s*=\s*)['"]([^"']+)/)?.[1];
        const old = data.match(/['"](\/feeds\/posts\/default\/-\/[^?'"]+)\?/i)?.[1];
        if (!label && !old) continue;
        const category = config.useNewChapterFeed || /\blabel\s*=/.test(data) ? '' : encodeURIComponent(config.chapterCategory) + '/';
        const url = old ? base + old : feed + '-/' + category + encodeURIComponent(label);
        const rows = [];
        for (;;) {
          const batch = await entries(url + '?alt=json&max-results=150&start-index=' + (rows.length + 1));
          if (!batch.length || batch.at(-1).url === rows.at(-1)?.url) break;
          rows.push(...batch);
          if (batch.length < 150) break;
        }
        result.chapters = rows;
        break;
      }
      return result;
    },
  };
}

export function catalog({ config }) {
  return {
    async list(mode, page, keyword) {
      return { rows: config.series.filter(row => row.title.toLowerCase().includes(keyword.toLowerCase())) };
    },
  };
}

export function keyo({ base, config, json, html, cards, chapters, details, images, format }) {
  return {
    async list(mode, page, keyword) {
      if (config.variant === 'v2') {
        const data = await json(base + '/?_ajax=search&offset=' + ((page - 1) * 20) +
          '&q=' + encodeURIComponent(keyword) + (mode === 'popular' ? '&sort=popular' : ''));
        const result = await cards(await cadence.html.parse(data.html, base), mode);
        return { ...result, hasNextPage: data.has_more };
      }
      const result = await cards(await html(base + format(config[mode], page, keyword)), mode);
      if (mode === 'search') result.rows = result.rows.filter(row => row.title.toLowerCase().includes(keyword.toLowerCase()));
      return result;
    },
    async detail(path) {
      const result = await details(await html(path), path);
      if (config.variant === 'v2') {
        const data = await json(base + '/?_chapters_html=1&series_slug=' + encodeURIComponent(path.split('/').filter(Boolean).at(-1)));
        result.chapters = await chapters(await cadence.html.parse(data.rows_html, base));
      }
      return result;
    },
    async pages(path) {
      const doc = await html(path);
      if (config.variant === 'livewire') {
        const value = (await doc.selectFirst('[x-data^=immersiveReader]')).attr('x-data').split("JSON.parse('")[1].split("')")[0];
        return JSON.parse(JSON.parse('"' + value + '"')).map(item => item.path);
      }
      const ids = (await doc.select('#pages > img[uid]')).map(img => img.attr('uid')).filter(Boolean);
      if (!ids.length) return images(doc);
      const host = (await doc.select('script')).map(script => script.data().match(/realUrl\s*=\s*[^\n]+?\/\/([^/]+)/)?.[1]).find(Boolean);
      if (!host) throw Error('Missing CDN');
      return ids.map(id => 'https://' + host + '/uploads/' + id);
    },
  };
}

export function foolslide({ base, config, cards, html, request, format }) {
  return {
    async list(mode, page, keyword) {
      const url = base + format(config[mode], page, keyword);
      return cards(await html(url, mode === 'search' ? { search: keyword } : undefined), mode);
    },
    async pages(path) {
      const { body } = await request(path, { adult: 'true' });
      return JSON.parse(body.match(/\bvar pages\s*=\s*(\[[\s\S]*?\])\s*;/)[1]).map(page => page.url);
    },
  };
}

export function gallery({ html, images, image, config, origin, cards, format, base, details, absolute }) {
  async function withFallback(node) {
    const primary = image(node);
    const list = node?.attr('data-fallbacks');
    if (!primary || !list) return primary;
    const alternatives = JSON.parse(list);
    if (!Array.isArray(alternatives)) throw Error('Invalid gallery alternatives');
    for (const candidate of [primary, ...alternatives]) {
      const url = absolute(candidate);
      const response = await cadence.http.request({ method: 'HEAD', url });
      if (response.status !== 404) return url;
    }
    throw Error('Missing gallery image');
  }
  return {
    async list(mode, page, keyword) {
      const route = format(config[mode], page, keyword);
      const doc = await html(route.startsWith('/') ? base + route : route);
      const result = await cards(doc, mode, config.fallback ? withFallback : image);
      if (config.chapterUrlReplace && config.countSelector) {
        for (const row of result.rows) row.url = row.url.replace(...config.chapterUrlReplace);
      }
      return result;
    },
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      if (config.fallback) result.cover = await withFallback(await doc.selectFirst(config.cover));
      return result;
    },
    async pages(path) {
      const doc = await html(path);
      if (config.countSelector) {
        const cover = image(await doc.selectFirst(config.cover));
        const nodes = await doc.select(config.countSelector);
        const count = Number(nodes.map(node => node.text().trim()).find(text => /^\d+ pages$/.test(text))?.split(' ')[0]);
        if (!cover || !Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid gallery count');
        const prefix = cover.slice(0, cover.lastIndexOf('/') + 1);
        return Array.from({ length: count }, (_, i) => prefix + (i + 1) + '.' + config.extension);
      }
      for (const script of await doc.select('script')) {
        const serialized = script.data().match(/\$\.parseJSON\('(\{[^']+\})'\)/)?.[1];
        if (!serialized) continue;
        const value = async id => (await doc.selectFirst('input#' + id))?.attr('value');
        const server = await value('load_server');
        const dir = await value('load_dir');
        const id = await value('load_id');
        if (!server || !dir || !id) break;
        const host = config.serverPrefix + server + '.' + origin.split('//')[1];
        const extensions = { p: 'png', b: 'bmp', g: 'gif', w: 'webp', j: 'jpg' };
        return Object.entries(JSON.parse(serialized)).map(([n, meta]) =>
          'https://' + host + '/' + dir + '/' + id + '/' + n + '.' + extensions[meta[0]]);
      }
      const urls = await images(doc);
      const count = (await doc.selectFirst('input#load_pages'))?.attr('value');
      if (Number(count) > urls.length) throw Error('Missing gallery pages');
      return urls.map(url => url.replace(/t\.(\w+)$/, '.$1'));
    },
  };
}

export function crunchyscanst({ html, image }) {
  return {
    async pages(path) {
      const first = await html(path + '/1');
      const count = JSON.parse((await first.selectFirst('script#reader-history')).data()).pages;
      const urls = [];
      for (let n = 1; n <= count; n++) {
        const doc = n === 1 ? first : await html(path + '/' + n);
        urls.push(image(await doc.selectFirst('img[data-page-img]')));
      }
      return urls;
    },
  };
}

export function goda({ html, details }) {
  return {
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      const mid = (await doc.selectFirst('#mangachapters')).attr('data-mid');
      const list = await html('/manga/get?mid=' + encodeURIComponent(mid) + '&mode=all');
      result.chapters = (await list.select('.chapteritem a')).reverse().map(node => ({
        title: node.attr('data-ct') || node.text(),
        url: '/chapter/getcontent?m=' + encodeURIComponent(mid) + '&c=' + encodeURIComponent(node.attr('data-cs')),
      }));
      return result;
    },
  };
}

export function sinmh({ base, config, request, html, text, image, details }) {
  const mobile = base.replace('www.', 'm.');
  if (config.pageCount) return {
    async detail(path) {
      const result = await details(await html(mobile + path), path);
      for (const chapter of result.chapters) {
        if (chapter.url.startsWith(mobile + '/')) chapter.url = chapter.url.slice(mobile.length);
      }
      return result;
    },
    async pages(path) {
      const doc = await html(mobile + path);
      const count = Number(await text(doc, config.pageCount));
      if (!Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid page count');
      const pages = [];
      for (let n = 1; n <= count; n++) {
        const part = n === 1 ? doc : await html(mobile + path.replace(/\.html$/, '-' + n + '.html'));
        pages.push(image(await part.selectFirst(config.pages)));
      }
      return pages;
    },
  };
  return {
    async pages(path) {
      const host = (await request(base + '/js/config.js')).body.match(/resHost:[\s\S]*?domain"?\s*:\s*\["([^"]+)/)?.[1];
      const { body } = await request((config.desktop ? base : mobile) + path);
      const prefix = body.match(/chapterPath\s*=\s*"([^"]*)"/)?.[1] || '';
      const items = JSON.parse(body.match(/chapterImages\s*=\s*(\[[^\]]+\])/)[1]);
      return items.map(item => /^https?:/.test(item) ? item : host + (item.startsWith('/') ? item : '/' + prefix + item));
    },
  };
}

export function manga18({ request }) {
  return {
    async pages(path) {
      const { body } = await request(path);
      const items = body.match(/slides_p_path\s*=\s*(\[[^\]]+\])/)[1].replace(/,\s*]/, ']');
      return Promise.all(JSON.parse(items).map(value => cadence.crypto.base64Decode(value)));
    },
  };
}

export function mangaverse({ config, origin, base, html, json, cards, chapters, details }) {
  const home = base + '/' + config.locale + '/';
  async function readNonce(doc) {
    const script = await doc.selectFirst('script#mangaverse-load-more-js-extra');
    const data = script.data();
    return JSON.parse(data.slice(data.indexOf('=') + 1).trim().replace(/;$/, '')).nonce;
  }
  async function more(nonce, from, params) {
    const response = await json(origin + '/wp-admin/admin-ajax.php', {
      action: 'mangaverse_load_more', nonce, lang: config.locale, ...params,
    }, { Referer: from, 'X-Requested-With': 'XMLHttpRequest' });
    return { doc: await cadence.html.parse(response.data.html, home), next: response.data.has_more };
  }
  return {
    async list(mode, page, query) {
      if (mode === 'search') return cards(await html(home + '?s=' + encodeURIComponent(query.trim()) + '&lang=' + config.locale), mode);
      const doc = await html(home);
      if (page === 1) return cards(doc, mode);
      const result = await more(await readNonce(doc), home, { type: 'series_grid', page: String(page) });
      return { ...await cards(result.doc, mode), hasNextPage: result.next };
    },
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      const button = await doc.selectFirst('#load-more-series');
      if (button) {
        const nonce = await readNonce(doc);
        const category = button.attr('data-category');
        for (let page = 2; ; page++) {
          const extra = await more(nonce, origin + path, {
            type: 'series', page: String(page), category_id: category, order: 'desc',
          });
          const rows = await chapters(extra.doc);
          if (!rows.length || rows.at(-1).url === result.chapters.at(-1)?.url) throw Error('Invalid chapter pagination');
          result.chapters.push(...rows);
          if (!extra.next) break;
        }
      }
      return result;
    },
  };
}

export function solomanga({ config, html, details }) {
  return {
    async list(mode, page, query) {
      return { rows: config.name.toLowerCase().includes(query.toLowerCase()) ? [{ url: '/', title: config.name }] : [] };
    },
    async detail(path) {
      return { ...await details(await html(path), path), title: config.name };
    },
  };
}

export function mangareader({ base, config, html, json, details, images }) {
  return {
    async detail(path) {
      const doc = await html(path);
      const result = await details(doc, path);
      const rows = [];
      for (const node of await doc.select(config.chapters)) {
        const link = await node.selectFirst('a');
        const id = node.attr('data-id');
        if (id && link) rows.push({ url: '/chapter/' + id, title: link.attr('title') || link.text() });
      }
      return { ...result, chapters: rows };
    },
    async pages(path) {
      const id = encodeURIComponent(path.slice('/chapter/'.length));
      const result = await json(base + config.ajax.replace('{id}', id), undefined, { 'X-Requested-With': 'XMLHttpRequest' });
      return images(await cadence.html.parse(result.html, base));
    },
  };
}

export function multichan({ request }) {
  return {
    async pages(path) {
      const data = (await request(path)).body.match(/"fullimg"\s*:\s*(\[[^\]]+\])/);
      if (!data) throw Error('Missing images');
      return JSON.parse(data[1].replace(/,\s*\]$/, ']'));
    },
  };
}

export function gattsu({ html, images }) {
  return {
    async pages(path) {
      return (await images(await html(path))).map(url => url.replace(/-\d+x\d+\./, '.'));
    },
  };
}

export function encryptedPages({ config, html }) {
  return {
    async pages(path) {
      for (const script of await (await html(path)).select('script')) {
        const match = script.data().match(/\bparams\s*=\s*'([^']+)'/);
        if (!match) continue;
        // The first 16 decoded bytes are a binary IV, so decoding as UTF-8 would lose data.
        const raw = JSON.parse('"' + match[1] + '"');
        const hex = await cadence.crypto.xorBytes({ data: raw, key: '00', keyEncoding: 'hex', outputEncoding: 'hex' });
        const data = await cadence.crypto.aesDecrypt({
          cipher: 'CBC', key: config.paramsKey, iv: hex.slice(0, 32), ivEncoding: 'hex',
          ciphertext: hex.slice(32), inputEncoding: 'hex',
        });
        return JSON.parse(data).images;
      }
      throw Error('Missing page parameters');
    },
  };
}

export function mmlook({ base, config, html, cards, details, json, unpackPackedJs }) {
  const desktop = base.replace('://m.', '://www.');
  function local(row) {
    if (row.url.startsWith(desktop + '/')) row.url = row.url.slice(desktop.length);
    return row;
  }
  return {
    async list(mode, page, query) {
      const doc = mode === 'search' ? await html(desktop + '/s', { k: query.slice(0, 12) }) :
        await html(desktop + '/rank/' + (mode === 'latest' ? 5 : 1));
      const result = await cards(doc, mode);
      return { rows: result.rows.map(local) };
    },
    async detail(path) {
      const doc = await html(desktop + path);
      const data = await details(doc, path);
      data.chapters.forEach(local);
      if (await doc.selectFirst('.chapterlistload .chaplist-more')) {
        const id = path.replace(/^\/|\/$/g, '');
        const more = await json(desktop + '/morechapter', { id });
        data.chapters.push(...more.data.map(ch => ({ url: '/' + id + '/' + ch.chapterid + '.html', title: ch.chaptername })));
      }
      return data;
    },
    async pages(path) {
      const doc = await html(desktop + path);
      const id = (await doc.selectFirst('.readerContainer')).attr('data-id');
      const script = (await doc.select('script')).find(node => /function\s*\(\s*p\s*,\s*a\s*,/.test(node.data()));
      if (!script || !Object.prototype.hasOwnProperty.call(config.keys, id)) throw Error('Invalid reader data');
      const packed = unpackPackedJs(script.data()).match(/^\s*var\s+\w+\s*=\s*"([a-zA-Z0-9+/=]+)"\s*;?\s*$/);
      if (!packed) throw Error('Invalid packed data');
      const data = await cadence.crypto.xorBytes({ data: packed[1], key: config.keys[id] });
      return JSON.parse(await cadence.crypto.base64Decode(data));
    },
  };
}

export function koi({ config, base, html, json, cards, format, images }) {
  return {
    async list(mode, page, query) {
      if (mode !== 'search') return cards(await html(base + format(config[mode], page, query)), mode);
      const result = await json(base + '/wp-admin/admin-ajax.php', { action: 'searchtax', keyword: query });
      return { rows: result.data.map(item => ({ title: item.title, url: item.link, cover: typeof item.img === 'string' ? item.img : '' })) };
    },
    async pages(path) {
      const doc = await html(path);
      for (const script of await doc.select('script')) {
        const data = script.data();
        const match = data.match(/\bhtmlContent\s*=\s*("(?:\\.|[^"\\])*")/);
        if (!match) continue;
        const payload = JSON.parse(JSON.parse(match[1]));
        const password = ['One', 'Two', 'Three'].map(part => {
          const field = data.match(new RegExp('secret' + part + '\\s*=\\s*["\\x27]([^"\\x27]+)'));
          if (!field) throw Error('Missing content parameter');
          return field[1];
        }).join('');
        const key = await cadence.crypto.pbkdf2({ password, salt: payload.salt, saltEncoding: 'hex',
          iterations: 999, keyLength: 32, hash: config.hash });
        const markup = await cadence.crypto.aesDecrypt({ cipher: 'CBC', key, keyEncoding: 'hex',
          iv: payload.iv, ivEncoding: 'hex', ciphertext: payload.ciphertext });
        return images(await cadence.html.parse(markup, base + path));
      }
      return images(doc);
    },
  };
}

export function aurora({ base, config, json }) {
  return {
    async list(mode, page, query) {
      const data = await json(base + (mode === 'latest' ? config.latest : config.popular));
      const rows = (data.series || data.updates).map(item => ({
        title: item.title || item.name, cover: item.image, url: '/' + item.type + '/' + item.slug,
      })).filter(row => row.title.toLowerCase().includes(query.toLowerCase()));
      return { rows };
    },
    async detail(path) {
      const data = await json(path);
      return { title: data.title || data.name, cover: data.image,
        chapters: data.chapters.map(ch => ({ url: path + '/' + ch.id, title: ch.title || 'Chapter ' + ch.number })) };
    },
    async pages(path) {
      const data = await json(path);
      const urls = [];
      for (const page of data.pages) {
        const value = await cadence.crypto.base64UrlDecode(page.url);
        urls.push(await cadence.crypto.xorBytes({ data: value, key: data.key }));
      }
      return urls;
    },
  };
}

export function dm5({ html, images, request, absolute, failure, unpackPackedJs }) {
  return {
    async pages(path) {
      const doc = await html(path);
      const referer = absolute(path);
      const direct = await images(doc, path);
      if (direct.length) return direct.map(url => ({ url, httpHeaders: { Referer: referer } }));
      if (await doc.selectFirst('div.view-pay-form')) throw failure('lockedChapter', 'Restricted chapter');
      const script = (await doc.select('script')).map(node => node.data()).find(data => data.includes('DM5_MID'));
      const field = name => {
        const value = script?.match(new RegExp('DM5_' + name + '\\s*=\\s*"?([^";]+)"?;'))?.[1];
        if (!value) throw Error('Missing reader data');
        return encodeURIComponent(value);
      };
      const count = Number(field('IMAGE_COUNT'));
      if (!Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid page count');
      const cid = field('CID');
      const query = '?cid=' + cid + '&key=&language=1&gtk=6&_cid=' + cid + '&_mid=' + field('MID') +
        '&_dt=' + field('VIEWSIGN_DT') + '&_sign=' + field('VIEWSIGN');
      const endpoint = path.replace(/\/$/, '') + '/chapterfun.ashx' + query;
      return Array.from({ length: count }, (_, i) => ({ endpoint: endpoint + '&page=' + (i + 1), referer }));
    },
    async resolve(page) {
      if (page.url) return page;
      const httpHeaders = { Referer: page.referer };
      const script = unpackPackedJs((await request(page.endpoint, undefined, httpHeaders)).body);
      const prefix = script.match(/var pix="([^"]+)"/)?.[1];
      const file = script.match(/var pvalue=\["([^"]+)"/)?.[1];
      const query = script.match(/pix\+pvalue\[i\]\+"([^"]*)"/)?.[1];
      if (!prefix || !file || query === undefined) throw Error('Invalid reader response');
      return { url: prefix + file + query, httpHeaders };
    },
  };
}
