import { literal } from '../lib/source-scanner.mjs';

// Recognize wire formats by the routes and DTO fields in source, independent of package names.
export function restProfile(code, source) {
  const config = { popular: true, search: true, latest: true };
  const { lang } = source;
  const matches = (...terms) => terms.every(term => code.includes(term));
  const locale = name => {
    const body = code.match(new RegExp('\\b' + name + '\\b[^{}]{0,100}when\\s*\\(lang\\)\\s*\\{([^}]+)'))?.[1];
    return body?.match(new RegExp('"' + lang + '"\\s*->\\s*"([\\w-]+)"'))?.[1] || body?.match(/else\s*->\s*"([\w-]+)"/)?.[1] || lang;
  };
  const languages = () => {
    const values = code.match(new RegExp('"' + lang + '"\\s*->\\s*(?:setOf|listOf)\\((["\\w, -]+)\\)'))?.[1];
    return values ? [...values.matchAll(/"([\w-]+)"/g)].map(m => m[1]) : [lang];
  };
  if (matches('get_title_browse_items', 'get_comic_chapterList_fullList', 'get_chapterNode', 'qwik/state')) {
    config.locale = ({ 'pt-BR': 'pt_br', 'es-419': 'es_419', 'zh-Hant': 'zh_hk', other: '_t' })[lang] || lang;
    return { config, adapter: qwikTitles, codecs: ['parseQwikState'], ownsHeaders: true };
  }
  if (matches('/api/v1/title/search-advanced', '/chapter-listing-by-title-id', '/api/v1/chapter-detail', 'chapterLanguage')) {
    config.languages = languages();
    config.coverBase = literal(code, 'COVER_BASE_URL');
    return { config, adapter: advancedTitles, ownsHeaders: true };
  }
  if (matches('comic_data', 'Image_List', 'IMAGE_SERVER', 'lang_filter', 'comic/list')) {
    config.headers = { Cookie: 'lang_filter=' + locale('siteLanguage') };
    Object.assign(config, { items: '.gallery-group', link: 'h5.title a', listCover: '.image-inner img', next: '.pagination a:matches(^>$)' });
    return { config, adapter: galleryScripts, ownsHeaders: true };
  }
  if (matches('apiUrl("toons")', 'apiUrl("episodes")', 'urlSlug', 'viewsCount:desc')) {
    config.api = literal(code, 'API_URL');
    if (config.api) return { config, adapter: localizedToons };
  }
  if (matches('/tag/$langName', '/search/complex', 'filter[language][0]', 'SHAlbumPages')) {
    config.api = literal(code, 'apiUrl');
    config.locale = locale('langName');
    if (config.api) return { config, adapter: albumSearch };
  }
  if (matches('addPathSegment("search")', 'popular-today', '/book/$id', 'num_pages')) {
    config.api = literal(code, 'API_URL');
    config.locale = code.match(new RegExp('"' + lang + '" to "(\\w+)"'))?.[1];
    config.imageHeaders = { Origin: source.baseUrl, Referer: source.baseUrl + '/' };
    if (config.api) return { config, adapter: galleryBooks };
  }
  if (matches('/api/analytics/popular', '/api/sp', 'PagesPayloadDto', 'chapterId', 'extractNextJs', 'aesCbc(PAYLOAD_SECRET.sha256()')) {
    config.languages = languages();
    config.payload = literal(code, 'PAYLOAD_SECRET');
    if (config.payload) return { config, adapter: rscChapters, ownsHeaders: true, encryptRequest: true };
  }
  if (matches('/api/content/detail', '/api/content/episodes', '/api/cartoons/pictures', 'is_fee', 'SIGN_KEY).md5()')) {
    config.api = literal(code, 'API_URL');
    config.h5 = literal(code, 'H5_URL');
    config.sign = literal(code, 'SIGN_KEY');
    config.locale = ({ zh: 'cn', 'pt-BR': 'pt' })[lang] || lang;
    config.web = lang === 'fr' ? code.match(/lang == "fr"\) "(https:\/\/[^"]+)"/)?.[1] : source.baseUrl + '/' + config.locale;
    if (config.api && config.sign && config.h5 && config.web) return { config, adapter: cartoonEpisodes };
  }
  if (matches('/popular/api/galleries/list/', '/search/srch.php', 'pp_lang', 'g_url', 't_url')) {
    config.locale = locale('siteLanguage');
    config.headers = { Cookie: 'pp_lang=' };
    config.pages = literal(code, 'mangaSelector');
    config.pageAttr = 'href';
    if (config.pages) return { config, adapter: photoList, ownsHeaders: true };
  }
  if (matches('readingLanguageCode', 'viewerLink', 'episodeList', 'div#_imageList > img', 'webtoon_list')) {
    config.locale = lang.toLowerCase();
    config.mobile = source.baseUrl.replace('://www.', '://m.');
    config.headers = { Cookie: 'locale=' + (lang === 'zh-Hant' ? 'zh_TW' : lang) };
    config.items = '.webtoon_list li a';
    config.listTitle = '.title, .subj';
    config.next = 'a.pagination[aria-current=true] + a';
    return { config, adapter: mobileEpisodes, ownsHeaders: true };
  }
  if (matches('catalogPages', 'pg-episodesList', 'pg-works__wrap', 'img_comic_', 'AWARD_PATH')) {
    config.comics = literal(code, 'COMIC_PATH');
    config.series = literal(code, 'DREAMERS_PATH');
    config.award = literal(code, 'AWARD_PATH');
    delete config.latest;
    if (config.comics && config.series && config.award) return { config, adapter: staticCatalog };
  }
  if (matches('get_search_data_v2', 'index/set_display/', 'js-episode-link', 'load_image_', 'normal_ep')) {
    config.locale = lang === 'es' ? 'esp' : locale('siteLang');
    config.headers = { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36' };
    config.pages = 'div[id^=load_image_] img[data-src]';
    config.pageAttr = 'data-src';
    return { config, adapter: rankedEpisodes, ownsHeaders: true };
  }
  if (matches('/search.php', 'div.webcomic-result', 'archive-comic', 'is--image-segment', 'View Webcomic')) {
    config.locale = lang === 'pt-BR' ? 'pt' : lang === 'other' && source.name.endsWith('(No Text)') ? 'notext' : lang;
    return { config, adapter: webcomicArchive, ownsHeaders: true };
  }
  if (matches('reader/access', 'reader/chapters', 'readerSourceId', 'drmData', 'readableChapterCount', 'stats/titles')) {
    config.locale = ({ 'es-419': 'es-la', fil: 'tl', 'pt-BR': 'pt-br', 'zh-Hans': 'zh', 'zh-Hant': 'zh-hk' })[lang] || lang;
    return { config, adapter: providerReader, ownsHeaders: true, imageTransform: true };
  }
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
        const targets = config.postback && await doc.select(config.postback.targets);
        if (!targets?.length) return details(doc, path);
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
        const result = await details(doc, path);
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

function qwikTitles({ config, html, json, parseQwikState }) {
  async function graph(query, variables) {
    const result = await json('/query/', JSON.stringify({ query, variables }), { 'Content-Type': 'application/json' });
    if (result.errors?.length) throw Error('GraphQL request failed');
    return result.data;
  }
  const cover = data => data.cover_local_url || data.cover_url;
  return {
    async list(mode, page, keyword) {
      const select = {
        word: keyword, page, size: 48, init: (page - 1) * 48, where: 'browse',
        sortby: mode === 'latest' ? 'field_update' : mode === 'popular' ? 'field_score' : null,
        incTLangs: config.locale === 'all' ? [] : [config.locale],
      };
      const data = await graph('query($select: Title_Browse_Select) {' +
        ' get_title_browse_items(select:$select) { id data { title cover_local_url cover_url } }' +
        ' get_title_browse_pager(select:$select) { next } }', { select });
      return {
        rows: (data.get_title_browse_items || []).map(({ id, data }) => ({ url: '/title/' + id, title: data.title, cover: cover(data) })),
        hasNextPage: !!data.get_title_browse_pager.next,
      };
    },
    async detail(path) {
      const doc = await html(path);
      const script = await doc.selectFirst('script[type="qwik/state"]');
      const stack = parseQwikState(JSON.parse(script.data()));
      const seen = new Set(), editions = new Set();
      let title;
      while (stack.length) {
        const item = stack.pop();
        if (!item || typeof item !== 'object' || seen.has(item)) continue;
        seen.add(item);
        if (item.comic_ids && '/title/' + item.id === path) title = item;
        if ('chaps_normal' in item && item.isPublic !== false && (!item.dbStatus || item.dbStatus === 'normal') &&
            (config.locale === 'all' || item.translatedLanguage === config.locale)) editions.add(item.id);
        for (const child of Object.values(item)) stack.push(child);
      }
      if (!title) throw Error('Missing title state');
      const chapters = [];
      for (const comic_id of title.comic_ids) {
        if (!editions.has(comic_id)) continue;
        for (let page = 1; ; page++) {
          const data = await graph('query($select: Select_Comic_ChapterList) {' +
            ' get_comic_chapterList_fullList(select:$select) { paging { next total } items { data { id serial dname title chaNum } } } }',
            { select: { comic_id, page, size: 100 } });
          const { items, paging } = data.get_comic_chapterList_fullList;
          for (const { data } of items) {
            const number = data.chaNum ?? data.serial;
            chapters.push({ url: '/chapter/' + data.id, title: [data.dname || 'Chapter ' + number, data.title].filter(Boolean).join(' - '), number });
          }
          if (!paging.next) break;
          if (!items.length || page * 100 >= paging.total) throw Error('Invalid chapter pagination');
        }
      }
      return { title: title.title, cover: cover(title), desc: title.description, author: title.authors?.join(', '),
        chapters: chapters.sort((a, b) => b.number - a.number) };
    },
    async pages(path) {
      const data = await graph('query($id: ID!) { get_chapterNode(id:$id) { data { imageUrls } } }', { id: path.split('/').pop() });
      return data.get_chapterNode.data.imageUrls;
    },
  };
}

function advancedTitles({ config, json }) {
  function card(book) {
    const image = book.image;
    const path = image?.cover?.path?.replaceAll('\\', '/');
    const cover = path ? (/^https?:/.test(path) ? path : config.coverBase + path)
      : image?.file || image?.cdn_mangadex || image?.cdn_mangaupdate || image?.cdn_mangaupdates;
    return { url: '/title-detail/' + book.slug, title: book.name, cover };
  }
  return {
    async list(mode, page, keyword) {
      const adult = await cadence.storage.get('showR18Default') === true;
      const sort = mode === 'popular' ? 'views' : 'lastupdate';
      const result = await json('/api/v1/title/search-advanced?page=' + page + '&limit=24&tag_mode=AND&adult_mode=' +
        (adult ? 'all' : 'no_18') + '&chapterLanguage=' + encodeURIComponent(config.languages.join(',')) +
        (keyword.trim() ? '&keyword=' + encodeURIComponent(keyword.trim()) : '&sort_by=' + sort + '&sort_order=desc'));
      return { rows: result.data.filter(book => book.slug && book.name).map(card), hasNextPage: page < result.pagination.total_pages };
    },
    async detail(path) {
      const { data } = await json('/api/v1/title/detail/' + encodeURIComponent(path.split('/').pop()));
      const list = await json('/api/v1/chapter/chapter-listing-by-title-id', JSON.stringify({ title_id: data.id }),
        { 'Content-Type': 'application/json' });
      return { ...card(data), desc: data.description?.join('\n'), author: data.author?.map(a => a.name).join(', '),
        chapters: list.data.filter(ch => config.languages.includes(ch.lang)).map(ch => ({
          title: ch.name || 'Chapter ' + ch.number, url: '/chapter-detail/' + ch.id,
        })) };
    },
    async pages(path) {
      const result = await json('/api/v1/chapter-detail?chapter_id=' + encodeURIComponent(path.split('/').pop()));
      return result.data.chapter.pages;
    },
  };
}

function galleryScripts({ html, cards, pathOf }) {
  async function scriptText(doc, marker) {
    const scripts = await doc.select('script');
    const script = scripts.find(node => node.data().includes(marker));
    if (!script) throw Error('Missing gallery script');
    return script.data();
  }
  function value(script, key) {
    const line = script.split('\n').map(line => line.trim()).find(line => line.startsWith(key + ' = '));
    if (!line) throw Error('Missing gallery data');
    return JSON.parse(line.slice(key.length + 3).replace(/;$/, ''));
  }
  return {
    async list(mode, page, keyword) {
      const url = '/index.php?route=comic/list&sort=' + (mode === 'popular' ? 'fav' : 'default') +
        '&order=DESC&page=' + page + (keyword ? '&category_id=0&search_key=' + encodeURIComponent(keyword.trim()) : '');
      return cards(await html(url), mode);
    },
    async detail(path) {
      const doc = await html(path);
      const script = await scriptText(doc, 'var comic_data');
      const book = value(script, 'var comic_data');
      return { title: book.title_jp || book.title, chapters: [{ title: 'Gallery', url: path }] };
    },
    async pages(path) {
      const link = await (await html(path)).selectFirst('a[href*="route=comic/reader"]');
      const doc = await html(pathOf(link.absUrl('href')));
      const script = await scriptText(doc, 'Image_List');
      const servers = value(script, 'var IMAGE_SERVER')[value(script, 'var image_server_id')];
      const folder = value(script, 'var IMAGE_FOLDER');
      return value(script, 'Image_List').map(({ sort, extension }, i) =>
        servers[i % servers.length] + folder + sort + '.' + (/^(gif|webp|avif)$/i.test(extension) ? extension.toLowerCase() : 'jpg'));
    },
  };
}

function localizedToons({ manifest, config, json }) {
  const api = (path, query) => json(config.api + '/' + path + '?locale=' + manifest.lang + '&' + query);
  const card = toon => ({ url: '/t/' + toon.urlSlug, title: toon.title, cover: toon.image?.url });
  return {
    async list(mode, page, keyword) {
      if (mode === 'latest') {
        const result = await api('episodes', 'populate[toon][populate][image][fields][0]=url&sort[0]=releasedAt:desc&pagination[pageSize]=100');
        return { rows: result.data.filter(item => item.toon).map(item => card(item.toon)) };
      }
      const result = await api('toons', 'populate[image][fields][0]=url&sort[0]=viewsCount:desc&pagination[pageSize]=24&pagination[page]=' +
        page + (keyword ? '&filters[title][$containsi]=' + encodeURIComponent(keyword.trim()) : ''));
      return { rows: result.data.filter(book => book.episodesCount !== 0).map(card), hasNextPage: page < result.meta.pagination.pageCount };
    },
    async detail(path) {
      const slug = encodeURIComponent(path.split('/').pop());
      const book = (await api('toons', 'filters[urlSlug][$eq]=' + slug + '&populate[image][fields][0]=url')).data[0];
      const chapters = [];
      for (let page = 1; ; page++) {
        const result = await api('episodes', 'filters[toon][urlSlug][$eq]=' + slug +
          '&filters[index][$gte]=0&populate[pages][fields][0]=url&sort[0]=index:desc&pagination[pageSize]=100&pagination[page]=' + page);
        for (const episode of result.data) {
          if (episode.pages.length) chapters.push({ title: episode.title, url: '/episodes/' + episode.documentId });
        }
        if (page >= result.meta.pagination.pageCount) break;
        if (!result.data.length) throw Error('Invalid episode pagination');
      }
      return { ...card(book), desc: book.description, author: book.author, chapters };
    },
    async pages(path) {
      const result = await api('episodes/' + encodeURIComponent(path.split('/').pop()), 'populate[pages][fields][0]=url');
      return result.data.pages.map(page => page.url);
    },
  };
}

function albumSearch({ config, json }) {
  const card = book => ({ url: '/' + book.series.slug + '/' + book.slug, title: book.title, cover: book.preview.sizes.thumb });
  return {
    async list(mode, page, keyword) {
      const lang = config.locale;
      const path = mode === 'search' ? '/search/complex?query=' + encodeURIComponent(keyword) + '&filter[language][0]=' +
        lang[0].toUpperCase() + lang.slice(1) : '/tag/' + lang + '?type=language' + (mode === 'latest' ? '&sort=newest' : '');
      const { data, pagination } = await json(config.api + path + '&page=' + page);
      return { rows: (data.albums || data.map(item => item.object)).map(card), hasNextPage: pagination.next != null };
    },
    async detail(path) {
      const { data } = await json(config.api + '/manga/' + path.split('/')[2]);
      return { ...card(data), desc: data.description, chapters: [{ title: 'Chapter', url: path + '/all-pages' }] };
    },
    async pages(path) {
      const { data } = await json(config.api + '/manga/' + path.split('/')[2] + '/pages');
      return data.pages.map(page => page.sizes.full);
    },
  };
}

function galleryBooks({ config, json }) {
  const book = path => json(config.api + '/book/' + path.split('/').pop());
  const card = item => ({ url: '/v/' + item.id, title: item.title.english || item.title.japanese || item.title.pretty,
    cover: (item.cover || item.images?.cover)?.t });
  return {
    async list(mode, page, keyword) {
      const terms = [keyword.trim(), config.locale && 'language:"' + config.locale + '"'].filter(Boolean).join(' ') || '-';
      const data = await json(config.api + '/search/' + encodeURIComponent(terms) + '/' + page + '/' + (mode === 'latest' ? 'date' : 'popular-today'));
      return { rows: data.result.map(card), hasNextPage: page < data.num_pages };
    },
    async detail(path) {
      return { ...card(await book(path)), chapters: [{ title: 'Chapter', url: path }] };
    },
    async pages(path) {
      return (await book(path)).images.pages.map(page => page.t);
    },
  };
}

function rscChapters({ config, json, request, base }) {
  function card(book) {
    const cover = book.covers?.[0] || book.cover;
    return { title: book.title, url: '/comic/' + book.url,
      cover: cover && base + '/api/image-proxy?url=' + encodeURIComponent(cover) };
  }
  return {
    async list(mode, page, keyword) {
      const adult = await cadence.storage.get('showR18Default') === true;
      const limit = mode === 'popular' ? 100 : mode === 'latest' || !keyword ? 50 : 20;
      const offset = (page - 1) * limit;
      let route = keyword ? 'comic/search?title=' + encodeURIComponent(keyword.trim()) : 'manga/filtered?sort=latest';
      if (mode === 'popular') route = 'analytics/popular?window=7d';
      if (mode === 'latest') route = 'latest?filter=new&page=' + page;
      const result = await json('/api/' + route + '&limit=' + limit + (mode === 'latest' ? '' : '&offset=' + offset) +
        '&nsfw=' + adult + '&suggestive=' + adult);
      return { rows: result.data.filter(book => adult || (!book.nsfw && !book.suggestive)).map(card),
        hasNextPage: result.hasMore ?? (result.data.length > 0 && offset + result.data.length < result.total) };
    },
    async detail(path) {
      const { body } = await request(path + '?_rsc', undefined, { rsc: '1' });
      const models = new Map();
      for (const line of body.split('\n')) {
        const model = line.match(/^(?:([\da-f]+):)?([[{].*)$/i);
        if (model) models.set(model[1] || '0', JSON.parse(model[2]));
      }
      function resolve(value) {
        const ref = typeof value === 'string' && value.match(/^\$[L@]?([\da-f]+)((?::[\w-]+)*)$/);
        if (!ref) return value;
        let result = models.get(ref[1]);
        for (const field of ref[2].split(':').slice(1)) {
          if (!result || !Object.hasOwn(result, field)) throw Error('Invalid comic state reference');
          result = result[field];
        }
        return result;
      }
      const stack = [...models.values()];
      while (stack.length) {
        const item = stack.pop();
        if (!item || typeof item !== 'object') continue;
        const book = resolve(item.manga);
        const entries = resolve(item.chapters);
        if (book && Array.isArray(entries)) {
          const chapters = entries.map(resolve).filter(ch => config.languages.includes(ch.lang))
            .sort((a, b) => Number(b.number) - Number(a.number))
            .map(ch => ({ title: 'Chapter ' + ch.number, url: '/chapter/' + ch.id }));
          return { ...card(book), author: book.author, desc: book.description, chapters };
        }
        for (const child of Object.values(item)) stack.push(child);
      }
      throw Error('Missing comic state');
    },
    async pages(path, comic) {
      const chapterId = path.split('/').pop();
      const key = await cadence.crypto.sha256(config.payload);
      const iv = (await cadence.crypto.sha256([Date.now(), Math.random(), Math.random(), chapterId].join(':'))).slice(0, 32);
      const encrypted = await cadence.crypto.aesEncrypt({ cipher: 'CBC', key, keyEncoding: 'hex', iv, ivEncoding: 'hex',
        plaintext: JSON.stringify({ chapterId }), outputEncoding: 'hex' });
      const result = await json('/api/sp', JSON.stringify({ payload: iv + ':' + encrypted }),
        { 'Content-Type': 'application/json', Referer: base + comic });
      return result.chapter.data.filter(url => !url.endsWith('/noah/fall.png'));
    },
  };
}

function cartoonEpisodes({ manifest, config, json, html, image, text }) {
  async function api(path, id) {
    if (!/^\d+$/.test(id)) throw Error('Invalid cartoon id');
    const query = '_=' + Math.floor(Date.now() / 1000) + '&_language=' + config.locale +
      '&_platform=web&_preference=girl&_v=3.07.00&_webp=false&id=' + id;
    const sign = await cadence.crypto.md5(path + query + config.sign);
    return (await json(config.api + path + '?sign=' + sign + '&' + query, undefined, { Referer: config.h5 + '/' })).data;
  }
  return {
    async list(mode, page, keyword) {
      const search = mode === 'search';
      const category = mode === 'latest' ? 'new' : manifest.lang === 'pt-BR' ? 'comic' : 'hot';
      const url = search ? '/search?word=' + encodeURIComponent(keyword) : '/genre/' + category + (page > 1 ? '?page=' + (page - 1) : '');
      const doc = await html(config.web + url);
      const rows = [];
      for (const node of await doc.select(search ? 'div.comics-result div.recommend-item' : 'div.genre-content div.items a')) {
        const link = search ? await node.selectFirst('a') : node;
        const id = link?.attr('href').match(/(?:content_id=|\/detail\/|^\/)(\d+)/)?.[1];
        if (id) rows.push({ url: '/detail/' + id, title: await text(node, search ? 'div.recommend-comics-title' : 'div.content-title'),
          cover: image(await node.selectFirst('img')).replace(/\.jpg-poster.*\d+$/, '.jpg') });
      }
      return { rows, hasNextPage: mode === 'latest' ? rows.length >= 18 : !search && !!await doc.selectFirst('span.next') };
    },
    async detail(path) {
      const id = path.split('/').pop();
      const book = await api('/api/content/detail', id);
      const episodes = await api('/api/content/episodes', id);
      return { title: book.title, desc: book.content_description, cover: book.image_url, author: book.author?.name,
        chapters: episodes.filter(e => !e.is_fee).reverse().map(e => ({ url: '/watch/' + id + '/' + e.id, title: e.title })) };
    },
    async pages(path) {
      const pictures = await api('/api/cartoons/pictures', path.split('/').pop());
      return pictures.filter(p => p.url).map(p => p.url.replace('/encrypted/', '/watermark/').replace('.webp', '.jpg')
        .replace('.e.pic.', '-e-pic.').replace('.c.pic.', '-c-pic.').replace(/^http:/, 'https:'));
    },
  };
}

function photoList({ config, json, html, image, text }) {
  return {
    async list(mode, page, keyword) {
      const period = mode === 'popular' ? 1 : 2;
      const route = mode === 'search' ? '/search/srch.php?q=' + encodeURIComponent(keyword)
        : '/popular/api/galleries/list/?period=' + period + '&category_id=' + (2585 + period);
      const entries = await json(route + '&lang=' + config.locale + '&limit=20&offset=' + (page - 1) * 20);
      return { rows: entries.map(item => {
        const slug = item.g_url.split('/').filter(Boolean).pop();
        const id = slug.match(/-(\d+)$/)?.[1];
        const title = id && item.desc.endsWith(id) ? item.desc.slice(0, -id.length).trim() : item.desc;
        return { title: title || slug.replaceAll('-', ' '), url: item.g_url, cover: item.t_url };
      }), hasNextPage: entries.length >= 20 };
    },
    async detail(path) {
      const doc = await html(path);
      const thumb = await doc.selectFirst(config.pages + ' img');
      const title = await text(doc, '.gallery-title h1') || thumb.attr('alt');
      return { title, cover: image(thumb), chapters: [{ title: 'Gallery', url: path }] };
    },
  };
}

function mobileEpisodes({ config, html, json, cards, text, image, request }) {
  const prefix = '/' + config.locale;
  return {
    async list(mode, page, keyword) {
      const ranking = ['trending', 'popular', 'originals', 'canvas'][page - 1];
      if (mode === 'popular' && !ranking) return { rows: [] };
      const day = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][new Date().getDay()];
      let route = '/search?keyword=' + encodeURIComponent(keyword) + (page > 1 ? '&page=' + page : '');
      if (mode === 'popular') route = '/ranking/' + ranking;
      if (mode === 'latest') route = '/originals/' + day + '?sortOrder=UPDATE';
      const result = await cards(await html(prefix + route), mode);
      if (mode !== 'search') result.hasNextPage = mode === 'popular' && page < 4;
      return result;
    },
    async detail(path) {
      const id = path.match(/[?&](?:title_no|titleNo)=(\d+)/)?.[1];
      if (!id) throw Error('Invalid title number');
      const doc = await html(path);
      const type = /\/(?:canvas|challenge)\//.test(path) ? 'canvas' : 'webtoon';
      const data = await json(config.mobile + '/api/v1/' + type + '/' + id + '/episodes?pageSize=99999' +
        (type === 'canvas' ? '&readingLanguageCode=' + config.locale : ''), undefined, { Referer: config.mobile + '/' });
      return { title: await text(doc, 'h1.subj, h3.subj'), author: await text(doc, '.detail_header .info .author_area'),
        desc: await text(doc, '#_asideDetail p.summary'), cover: image(await doc.selectFirst('head meta[property="og:image"]')),
        chapters: data.result.episodeList.reverse().map(item => ({
          title: item.episodeTitle, url: item.viewerLink.startsWith(config.mobile + '/') ? item.viewerLink.slice(config.mobile.length) : item.viewerLink, updated_at_ms: item.exposureDateMillis,
        })) };
    },
    async pages(path) {
      const response = await request(path);
      const doc = await cadence.html.parse(response.body, response.url);
      const rows = await doc.select('div#_imageList > img');
      if (rows.length) return rows.map(node => node.attr('data-url'));
      const url = response.body.match(/documentURL:.*?'(.*?)'/)?.[1];
      const stem = response.body.match(/jpg:.*?'(.*?)\{/)?.[1];
      if (!url || !stem) throw Error('Missing episode images');
      const { assets } = await json(url);
      return Object.entries(assets.images).filter(([key]) => key.includes('layer')).map(([, file]) => stem + file);
    },
  };
}

function staticCatalog({ manifest, config, html, text, image, pathOf }) {
  const suffix = manifest.lang === 'ja' ? '' : manifest.lang === 'zh' ? 'cn/' : 'en/';
  const series = config.series + suffix;
  const catalogs = manifest.lang === 'zh' ? [series] : [config.comics + suffix, series];
  if (manifest.lang === 'ja') catalogs.push(config.award);
  const chapter = node => ({ title: node.text(), url: node.absUrl('href') });
  async function works(path) {
    const doc = await html(path);
    if (path === series) {
      return [{ url: path, title: (await text(doc, 'title')).split(' | ')[0], desc: await text(doc, '.pg-intro__text--01'),
        cover: image(await doc.selectFirst('img[src*=img_comic_vol], h3.pg-tit img')),
        chapters: (await doc.select('ul.pg-episodesList a')).reverse().map(chapter) }];
    }
    const rows = [];
    if (path === config.award) {
      for (const node of await doc.select('li.pg-awardList__item')) {
        const link = await node.selectFirst('div.pg-awardList__kv a');
        if (!link) continue;
        const url = pathOf(link.absUrl('href'));
        rows.push({ url, title: await text(node, 'div.pg-awardList__tit--01 h5'), cover: image(await link.selectFirst('img')),
          chapters: [{ title: 'Chapter', url }] });
      }
    } else {
      for (const node of await doc.select('div.pg-works__wrap')) {
        const cover = await node.selectFirst('div.pg-works__kv img');
        if (!cover) continue;
        const links = await node.select('ul.pg-ep_list a');
        const key = links[0].absUrl('href').match(/\/comic\/([^/]+)\/ep_/)[1];
        rows.push({ url: path + 'comic/' + key + '/', title: cover.attr('alt'), cover: image(cover),
          chapters: links.reverse().map(chapter) });
      }
    }
    return rows;
  }
  return {
    async list(mode, page, keyword) {
      const rows = [];
      for (const path of catalogs) rows.push(...await works(path));
      return { rows: rows.filter(book => book.title.toLowerCase().includes(keyword.trim().toLowerCase())) };
    },
    async detail(path) {
      const listing = catalogs.find(url => path.startsWith(url));
      if (!listing) throw Error('Invalid catalog');
      return (await works(listing)).find(book => book.url === path);
    },
    async pages(path) {
      const nodes = await (await html(path)).select('img[src*="/img_comic_"]');
      const order = node => Number(node.attr('src').match(/\/img_comic_(\d+)\./)?.[1]);
      return nodes.filter(node => Number.isInteger(order(node))).sort((a, b) => order(a) - order(b)).map(node => node.absUrl('src'));
    },
  };
}

function rankedEpisodes({ config, base, html, json, images, image, text, manifest }) {
  const prefix = '/' + config.locale;
  const series = id => prefix + '/webtoon/episode/toon/' + id + '/search/Y';
  async function document(path) {
    const doc = await html(path);
    if (!manifest.nsfw || !await doc.selectFirst('a[onclick*="setFamilyMode(\'N\'"]') ||
        await cadence.storage.get('showR18Default') !== true) return doc;
    const response = await cadence.http.request({
      url: base + prefix + '/index/set_display/?display=A&return=' + encodeURIComponent(path),
      headers: config.headers, followRedirects: false,
    });
    if (!response.url.startsWith(base + '/') || response.status < 200 || response.status >= 400) throw Error('Invalid display response');
    const cookie = response.headers['set-cookie']?.split(';')[0];
    if (!cookie) throw Error('Missing display preference');
    return html(path, undefined, { Cookie: cookie });
  }
  return {
    async list(mode, page, keyword) {
      if (mode === 'search') {
        const result = await json(prefix + '/webtoon/get_search_data_v2?keyword=' + encodeURIComponent(keyword) +
          '&page=' + page, undefined, { 'X-Requested-With': 'XMLHttpRequest' });
        const hits = result.searchResult.hits;
        return { rows: hits.hits.map(({ _source: book }) => ({
          title: book.title, url: series(book.toon_idx),
          cover: [book.image.general_thumbnail, book.image.adult_thumbnail].find(url => url && !url.endsWith('.webm')),
        })), hasNextPage: page * 20 < hits.total.value };
      }
      const doc = await document(prefix + '/webtoon/' + (mode === 'popular' ? 'ranking' : 'new_comics'));
      const rows = [];
      for (const node of await doc.select('li > div.visual a[href]')) {
        const id = node.attr('href').match(/\/(\d+)\/?$/)?.[1];
        const cover = await node.selectFirst('img');
        if (id && cover) rows.push({ url: series(id), title: await text(node, 'h4.title'), cover: image(cover) });
      }
      return { rows };
    },
    async detail(path) {
      const doc = await document(path);
      const chapters = [];
      for (const node of await doc.select('li.normal_ep')) {
        const link = await node.selectFirst('a.js-episode-link');
        if (!link?.attr('onclick').includes('location.href=')) continue;
        const decode = async key => encodeURIComponent(await cadence.crypto.base64Decode(link.attr(key)));
        chapters.push({ title: await text(node, 'div.cell-title strong'), url: prefix + '/webtoon/detail/code/' +
          await decode('data-c') + '/ep/' + await decode('data-v') + '/toon/' + await decode('data-e') });
      }
      return { title: await text(doc, '#glo_contents section.relative h2'), cover: image(await doc.selectFirst('head meta[property="og:image"]')),
        desc: await text(doc, '.break-noraml.text-xs'), chapters };
    },
    async pages(path) {
      return images(await document(path), path);
    },
  };
}

function webcomicArchive({ config, request, html, text, image, pathOf, origin }) {
  async function document(path) {
    const response = await request(pathOf(path));
    const doc = await cadence.html.parse(response.body, response.url);
    if (!(await text(doc, 'title')).includes('Content Warning') ||
        !await doc.selectFirst('input[name=proceed][value="View Webcomic"]')) return doc;
    const token = (await doc.selectFirst('input[name=token]'))?.attr('value');
    if (!token || await cadence.storage.get('showR18Default') !== true) throw Error('Content warning');
    return html(pathOf(response.url), { token, proceed: 'View Webcomic' }, { Origin: origin });
  }
  return {
    async list(mode, page, keyword) {
      const doc = await document('/search.php?query=' + encodeURIComponent(keyword) + '&page=' + page +
        '&language=' + config.locale + '&sort=' + (mode === 'popular' ? 1 : mode === 'latest' ? 2 : 0));
      const rows = [];
      for (const node of await doc.select('div.webcomic-result')) {
        const link = await node.selectFirst('div.webcomic-result-avatar a');
        rows.push({ url: link.absUrl('href'), title: (await node.selectFirst('div.webcomic-result-title')).attr('title'),
          cover: image(await link.selectFirst('img')) });
      }
      return { rows, hasNextPage: !!await doc.selectFirst('div.search-next-page') };
    },
    async detail(path) {
      const slug = path.match(/[?&]url=([\w-]+)/)?.[1];
      if (!slug) throw Error('Invalid webcomic');
      const doc = await document(path);
      const title = (await text(doc, 'h1, meta[property="og:title"], title')) || slug;
      const desc = await text(doc, 'div.username-and-title em');
      const author = await text(doc, 'a.authorname');
      const archive = await document('/read/' + slug + '/archive');
      const groups = [];
      for (const link of await archive.select('a[href]')) {
        if (await link.selectFirst('div.archive-chapter')) groups.push(link.absUrl('href'));
      }
      const chapters = [];
      const seen = new Set();
      for (const group of groups.length ? groups : [null]) {
        let page = group ? await document(group) : archive;
        for (;;) {
          for (const link of await page.select('a[href]')) {
            const name = await text(link, '.archive-comic-title');
            if (name) chapters.push({ title: name, url: link.absUrl('href') });
          }
          const next = (await page.selectFirst('span.vfpagecurrent + a.vfpage'))?.absUrl('href');
          if (!next) break;
          if (seen.has(next)) throw Error('Invalid archive pagination');
          seen.add(next);
          page = await document(next);
        }
      }
      return { title, desc, author, chapters: chapters.reverse() };
    },
    async pages(path) {
      const doc = await document(path);
      return (await doc.select('div.is--comic-page div.is--image-segment div img, #comicimage')).map(node => image(node));
    },
  };
}

function providerReader({ config, base, json }) {
  const card = item => ({ url: '/manga/' + item.id, title: item.title, cover: item.coverUrl });
  return {
    async list(mode, page, keyword) {
      const latest = mode === 'latest';
      const offset = (page - 1) * 24;
      const route = latest ? '/stats/titles?sort=latest&language=' + config.locale + '&languages=' + config.locale :
        '/manga?source=all' + (keyword ? '&q=' + encodeURIComponent(keyword.trim()) : '&sort=popular');
      const result = await json('/api' + route + '&contentRating=safe&limit=24&offset=' + offset);
      const rows = (latest ? result : result.items).map(card);
      return { rows, hasNextPage: latest ? rows.length === 24 : offset + 24 < result.total && offset + 48 <= 10000 };
    },
    async detail(path) {
      const url = '/api/manga/' + encodeURIComponent(path.split('/').pop());
      const book = await json(url);
      const providers = await json(url + '/sources');
      const chapters = [];
      for (const provider of providers) {
        if (provider.readableChapterCount <= 0 || /cuutruyen/i.test(provider.sourceId)) continue;
        const source = encodeURIComponent(provider.sourceId);
        for (let offset = 0; ; offset += 100) {
          const result = await json(url + '/chapters?source=' + source + '&language=' + config.locale + '&limit=100&offset=' + offset);
          for (const ch of result.items) {
            chapters.push({ title: ch.title || 'Ch. ' + ch.number, number: ch.number, url: '/reader/' + source + '/' + ch.id });
          }
          if (offset + 100 >= result.total) break;
          if (!result.items.length) throw Error('Invalid chapter pagination');
        }
      }
      return { ...card(book), desc: book.description, chapters: chapters.sort((a, b) => b.number - a.number) };
    },
    async pages(path) {
      const parts = path.match(/^\/reader\/([\w.-]+)\/([\w.-]+)$/);
      if (!parts || /cuutruyen/i.test(parts[1])) throw Error('Unsupported reader');
      const [, readerSourceId, id] = parts;
      const { token } = await json('/api/reader/access/' + id);
      const result = await json('/api/reader/chapters/' + id + '/open?d=' + encodeURIComponent(token),
        JSON.stringify({ proxyMethod: 'all', readerSourceId }), { 'Content-Type': 'application/json', Referer: base + '/reader/' + id });
      // Only public pages and explicit strip coordinates are supported. Reject opaque DRM metadata.
      return result.pages.map((url, i) => {
        const strips = result.drmData?.[i];
        if (!strips) return url;
        if (!Array.isArray(strips)) throw Error('Unsupported protected page');
        return { url, imageTransform: { type: 'stripMap', axis: 'vertical', strips } };
      });
    },
  };
}
