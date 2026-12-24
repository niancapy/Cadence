// Recognize wire formats by the routes and DTO fields in source, independent of package names.
export function restProfile(code, source) {
  const config = { popular: true, search: true, latest: true };
  if (code.includes('/wp/v2/posts') && code.includes('rest_route') && code.includes('#hot_post_widget li')) {
    return { config: { ...config, items: '#main article', link: '.entry-title a', popularSelector: '#hot_post_widget li',
      popularLink: '.new-title a', pages: 'img[src]' }, adapter: wordpress };
  }
  if (code.includes('/at-home/server/') && code.includes('availableTranslatedLanguage[]') && code.includes('/feed"')) {
    config.api = code.match(/API_URL = "(https:\/\/[^"]+)"/)?.[1];
    if (config.api) return { config, adapter: dex };
  }
  if (code.includes('/chapters/list') && code.includes('/api/search') && code.includes('manga_list') && code.includes('/images"')) {
    return { config, adapter: dot };
  }
  if (code.includes('/readV2') && code.includes('lang_id[]') && code.includes('page_objects')) {
    config.api = code.match(/API_URL = "(https:\/\/[^"]+)"/)?.[1];
    if (config.api) return { config, adapter: releases };
  }
  if (code.includes('desktop-pages') && code.includes('/comics/index.json') && code.includes('one-shots')) {
    config.catalog = code.match(/MEEPS_URL = "(https:\/\/[^"]+)"/)?.[1];
    config.pages = code.match(/COMICS_URL = "(https:\/\/[^"]+)"/)?.[1];
    config.locale = source.baseUrl.split('/')[3];
    delete config.latest;
    if (config.catalog && config.pages && config.locale) return { config, adapter: issues };
  }
}

function wordpress({ base, html, json, cards, images, pathOf }) {
  const endpoint = base + '/?rest_route=/wp/v2/posts';
  async function getPost(path) {
    const id = path.match(/\/(\d+)\.html/)?.[1];
    if (!id) throw Error('Expected numeric post id');
    return json(endpoint + '/' + id);
  }
  return {
    async list(mode, page, keyword) {
      const path = mode === 'popular' ? pathOf((await json(endpoint + '&per_page=1&_fields=link'))[0].link) :
        (page === 1 ? '/' : '/page/' + page + '/') + (keyword ? '?s=' + encodeURIComponent(keyword) : '');
      return cards(await html(path), mode);
    },
    async detail(path) {
      const post = await getPost(path);
      const title = post.title.rendered;
      return { title, chapters: [{ title, url: path }] };
    },
    async pages(path) {
      const post = await getPost(path);
      return images(await cadence.html.parse(post.content.rendered, base));
    },
  };
}

function dex({ config, manifest, json }) {
  const api = config.api;
  const lang = ({ 'zh-Hans': 'zh', 'zh-Hant': 'zh-hk', fil: 'tl', 'pt-BR': 'pt-br', 'es-419': 'es-la' })[manifest.lang] || manifest.lang;
  const translated = name => lang === 'all' ? '' : '&' + name + '[]=' + lang;
  const localized = names => names[lang] || names.en || Object.values(names)[0];
  function item(manga) {
    const file = manga.relationships.find(rel => rel.type === 'cover_art')?.attributes?.fileName;
    return { title: localized(manga.attributes.title), url: '/manga/' + manga.id,
      cover: file && 'https://uploads.mangadex.org/covers/' + manga.id + '/' + file + '.256.jpg' };
  }
  return {
    async list(mode, page, keyword) {
      const order = mode === 'latest' ? 'latestUploadedChapter' : 'followedCount';
      const data = await json(api + '/manga?limit=32&offset=' + ((page - 1) * 32) + '&includes[]=cover_art&order[' + order +
        ']=desc' + translated('availableTranslatedLanguage') + (keyword ? '&title=' + encodeURIComponent(keyword) : ''));
      return { rows: data.data.map(item), hasNextPage: data.offset + data.limit < data.total };
    },
    async detail(path) {
      const { data } = await json(api + path + '?includes[]=cover_art');
      const chapters = [];
      for (let offset = 0; ; offset += 500) {
        const feed = await json(api + path + '/feed?limit=500&offset=' + offset +
          '&order[volume]=desc&order[chapter]=desc&includeFuturePublishAt=0&includeUnavailable=0' + translated('translatedLanguage'));
        for (const ch of feed.data) {
          const a = ch.attributes;
          if (!a.externalUrl && a.pages) chapters.push({ url: '/chapter/' + ch.id, title: [a.chapter, a.title].filter(Boolean).join(' · ') || 'Oneshot' });
        }
        if (!feed.data.length || offset + 500 >= feed.total) break;
      }
      return { ...item(data), desc: localized(data.attributes.description), chapters };
    },
    async pages(path) {
      const { baseUrl, chapter } = await json(api + '/at-home/server/' + path.split('/').at(-1));
      return chapter.data.map(file => baseUrl + '/data/' + chapter.hash + '/' + file);
    },
  };
}

function dot({ manifest, request, json }) {
  const lang = ({ 'pt-BR': 'pt-br', 'es-419': 'es-la', 'zh-Hant': 'zh-hk' })[manifest.lang] || manifest.lang;
  async function details(path) {
    const route = 'pages/MangaDetailPage';
    const response = await request(path + '.data?_routes=' + route);
    const [first, ...continuations] = response.body.trim().split(/\r?\n/);
    const table = JSON.parse(first);
    const slots = new Map();
    for (const line of continuations) {
      const separator = line.indexOf(':');
      const chunk = JSON.parse(line.slice(separator + 1));
      const ref = Array.isArray(chunk) ? table.length : chunk;
      if (Array.isArray(chunk)) for (const value of chunk) table.push(value);
      if (line.startsWith('P')) slots.set(Number(line.slice(1, separator)), ref);
    }
    function field(ref, name) {
      const value = table[ref];
      if (value?.[0] === 'P' && Array.isArray(value)) return field(slots.get(value[1]), name);
      if (value?.[0] === 'Z' && Array.isArray(value)) return field(value[1], name);
      const key = Object.keys(value).find(k => table[Number(k.replace(/^_/, ''))] === name);
      return value[key];
    }
    const ref = [route, 'data', 'mangaData', 'manga'].reduce(field, 0);
    return { title: table[field(ref, 'title')], cover: table[field(ref, 'photo')], desc: table[field(ref, 'description')] };
  }
  return {
    async list(mode, page, keyword) {
      const sort = mode === 'latest' ? 'latest' : 'tracked';
      const data = await json('/api/search?lang=' + lang + '&page=' + page + '&limit=56' +
        (keyword ? '&search=' + encodeURIComponent(keyword) : '&sortBy=' + sort + '&sortOrder=desc'));
      const rows = (data.results || data.manga_list).map(row => ({
        url: '/manga/' + (row.manga_id ?? row.id), title: row.title, cover: row.photo,
      }));
      return { rows, hasNextPage: page < data.pagination?.total_pages || !!data.pagination?.next_cursor };
    },
    async detail(path) {
      const result = await details(path);
      const list = await json('/api' + path + '/chapters/list?lang=' + lang);
      result.chapters = list.filter(ch => !ch.language || [manifest.lang, lang].includes(ch.language)).map(ch => ({
        title: ch.chapter_title || 'Chapter ' + ch.chapter_number,
        url: '/api/' + (ch.source === 'user' ? 'uploads' : 'chapters') + '/' + ch.id + '/images',
      }));
      return result;
    },
    async pages(path) {
      return (await json(path)).images.map(image => image.url);
    },
  };
}

function releases({ config, manifest, json }) {
  const lang = ({ sq: 'al', 'pt-BR': 'br', 'zh-Hans': 'cn', cs: 'cz', da: 'dk', fil: 'fo',
    he: 'iw', ja: 'jp', ko: 'kr', ms: 'my', sv: 'se', uk: 'ua' })[manifest.lang] || manifest.lang;
  const api = config.api;
  const item = manga => ({
    url: '/c/' + manga.name.trim().toLowerCase().replace(/[^a-z0-9]+/g, '-'),
    title: manga.name, cover: manga.image_url, desc: manga.description,
  });
  return {
    async list(mode, page, keyword) {
      const { payload } = await json(api + '/comics?lang_id[]=' + lang + '&p=' + page +
        (mode === 'latest' ? '&sort=recent' : '') + '&q=' + encodeURIComponent(keyword));
      return { rows: payload.results.map(item), hasNextPage: page < payload.pagination.total_pages };
    },
    async detail(path) {
      const manga = (await json(api + '/read/' + path.split('/').at(-1))).payload.results;
      const data = await json(api + '/comics/' + manga.id + '/releases?lang_id=' + lang + '&all=true');
      return { ...item(manga), chapters: data.payload.results.filter(ch => ch.premium_only !== 1).map(ch => ({
        title: ch.title || ch.chapter, url: '/read/' + ch.key,
      })) };
    },
    async pages(path) {
      const { payload } = await json(api + '/readV2/' + path.split('/').at(-1));
      return payload.results.page_objects.map(page => page.desktop_image_url);
    },
  };
}

function issues({ config, json }) {
  const catalog = config.catalog + '/' + config.locale + '/comics/';
  const item = comic => ({
    title: comic.title, url: '/comic/' + comic.url.split('/comic/').at(-1),
    cover: comic.background?.uri, desc: comic.description,
  });
  async function library() {
    const { sections } = await json(catalog + 'index.json');
    return [...sections.series.data, ...sections['one-shots'].data].filter(comic => comic.title && comic.url).map(item);
  }
  return {
    async list(mode, page, keyword) {
      return { rows: (await library()).filter(row => row.title.toLowerCase().includes(keyword.toLowerCase())) };
    },
    async detail(path) {
      const comic = (await library()).find(row => row.url === path);
      const slug = path.slice(7);
      const chapters = slug.includes('/') ? [comic] : (await json(catalog + slug + '/index.json')).issues.map(item);
      return { ...comic, chapters };
    },
    async pages(path) {
      const data = await json(config.pages + '/' + config.locale + '/' + path.slice(7) + '/index.json');
      return data['desktop-pages'].flat().map(image => image.uri);
    },
  };
}

export function mixed({ config, base, html, json, format, form, cards, details, chapters, images, pathOf }) {
  const field = (row, key) => key ? key.split('.').reduce((value, part) => value?.[part], row) : row;
  return {
    async list(mode, page, keyword) {
      const path = format(config[mode], page, keyword);
      const url = path.startsWith('/') ? base + path : path;
      const body = form(mode, page, keyword);
      const extra = config.jsonBodies?.[mode] ? { 'Content-Type': 'application/json' } : {};
      if ((config[mode + 'Mode'] || config.listMode) !== 'json') return cards(await html(url, body, extra), mode);
      const data = await json(url, body, extra);
      if (config.fragments) return cards(await cadence.html.parse(data[config.fragments].join(''), base), mode);
      const list = config.mapping;
      const rows = field(data, list.rows).map(row => ({
        title: field(row, list.title), url: (list.prefix || '') + field(row, list.url),
        cover: list.cover && field(row, list.cover),
      }));
      return { rows, hasNextPage: !!data.hasNextPage || !!data.next_page_url || page < (data.last_page || data.end) };
    },
    async detail(path) {
      if (config.detailMode !== 'json') {
        const doc = await html(path);
        const result = await details(doc, path);
        if (!config.postback) return result;
        const targets = await doc.select(config.postback.targets);
        if (!targets.length) return result;
        const formNode = await doc.selectFirst(config.postback.form);
        const action = pathOf(formNode.absUrl('action') || path);
        const fields = Object.create(null);
        for (const input of await formNode.select('input[name]')) {
          const type = input.attr('type');
          if (['submit', 'button', 'image', 'file'].includes(type)) continue;
          if (['checkbox', 'radio'].includes(type) && !input.hasAttr('checked')) continue;
          fields[input.attr('name')] = input.attr('value');
        }
        for (const select of await formNode.select('select[name]')) {
          const option = await select.selectFirst('option[selected]') || await select.selectFirst('option');
          fields[select.attr('name')] = option?.attr('value') || '';
        }
        for (const link of targets) {
          const target = link.attr('href').match(/__doPostBack\('([^']+)'/);
          if (!target) throw Error('Invalid chapter range');
          const page = await html(action, { ...fields, __EVENTTARGET: target[1] });
          result.chapters.push(...await chapters(page));
        }
        return result;
      }
      const data = await json(path);
      return { title: field(data, config.title), cover: config.cover && field(data, config.cover),
        chapters: field(data, config.chapters).map(ch => ({
          url: (config.chapterPrefix || '') + field(ch, config.chapterUrl), title: field(ch, config.chapterTitle),
        })) };
    },
    async pages(path) {
      if (config.pagesMode !== 'json') return images(await html(path), path);
      let data = await json(path);
      if (config.textCodec) {
        const { method, input, ...options } = config.textCodec;
        const value = field(data, input);
        const plaintext = method === 'xorBytes' ? await cadence.crypto.xorBytes({ ...options, data: value }) :
          await cadence.crypto.aesDecrypt({ ...options, ciphertext: value });
        data = JSON.parse(plaintext);
      }
      return field(data, config.pages).map(page => field(page, config.image));
    },
  };
}
