export function madara({ base, config, html, request, cards, details, chapters }) {
  const xhr = { 'X-Requested-With': 'XMLHttpRequest' };
  const ajax = base + '/wp-admin/admin-ajax.php';
  return {
    async list(mode, page, keyword) {
      if (config.noAjax) {
        const path = page > 1 ? 'page/' + page + '/' : '';
        const route = mode === 'search' ? '/' + path + '?s=' + encodeURIComponent(keyword) + '&post_type=wp-manga'
          : '/' + config.directory + '/' + path + '?m_orderby=' + (mode === 'latest' ? 'latest' : 'views');
        return cards(await html(base + route), mode);
      }
      const body = {
        action: 'madara_load_more', page: String(page - 1), template: config.ajaxTemplate,
        'vars[paged]': '1', 'vars[template]': 'archive', 'vars[posts_per_page]': String(config.size),
        'vars[post_type]': 'wp-manga', 'vars[post_status]': 'publish',
        'vars[manga_archives_item_layout]': 'big_thumbnail',
      };
      if (mode === 'search') body['vars[s]'] = keyword;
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

export function gallery({ html, images, config, origin }) {
  return {
    async pages(path) {
      const doc = await html(path);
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

export function sinmh({ base, config, request }) {
  return {
    async pages(path) {
      const host = (await request(base + '/js/config.js')).body.match(/resHost:[\s\S]*?domain"?\s*:\s*\["([^"]+)/)?.[1];
      const { body } = await request((config.desktop ? base : base.replace('www.', 'm.')) + path);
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
