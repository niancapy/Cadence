export function mccms({ config, base, json, html, cards, details, images }) {
  return {
    async list(mode, page, keyword) {
      if (mode === 'search' && !config.pictureApi) {
        const path = page === 1 ? '/search?key=' + encodeURIComponent(keyword) : '/search/' + encodeURIComponent(keyword) + '/' + page;
        return cards(await html(path), mode);
      }
      const parameter = mode === 'search' ? 'key=' + encodeURIComponent(keyword) : 'order=' + (mode === 'latest' ? 'addtime' : 'hits');
      const { data } = await json(base + '/api/data/comic?page=' + page + '&size=30&' + parameter);
      return {
        rows: data.map(row => ({ title: row.name, cover: row.pic, url: row.url.replace(/^\/index\.php/, '') })),
        hasNextPage: data.length >= 30,
      };
    },
    async detail(path) {
      if (!config.pictureApi) return details(await html(path), path);
      const id = path.split('/').at(-1);
      const info = await json('/index.php/api/data/comicinfo?cid=' + id);
      const { data } = await json('/api/comic/chapter?mid=' + id);
      return { title: info.data.name, chapters: data.map(row => ({ title: row.name, url: row.link })) };
    },
    async pages(path) {
      if (!config.pictureApi) return images(await html(path));
      const response = await json('/index.php/api/data/pic?cid=' + path.split('/').at(-1));
      return response.data.sort((a, b) => a.xid - b.xid).map(row => row.img);
    },
  };
}

export function pizza({ base, config, json }) {
  const api = base + config.apiPath;
  const item = manga => ({ title: manga.title, url: manga.url, cover: manga.thumbnail });
  return {
    async list(mode, page, keyword) {
      const path = keyword ? '/search/' + encodeURIComponent(keyword) : '/comics';
      const { comics } = await json(api + path);
      if (mode === 'latest') comics.sort((a, b) => String(b.updated_at).localeCompare(String(a.updated_at)));
      return { rows: comics.map(item) };
    },
    async detail(path) {
      const { comic } = await json(api + path);
      return { ...item(comic), desc: comic.description, author: comic.author,
        chapters: comic.chapters.map(ch => ({ title: ch.full_title || ch.title, url: ch.url })) };
    },
    async pages(path) {
      return (await json(api + path)).chapter.pages;
    },
  };
}

export function uzay({ config, base, json }) {
  async function load(path) {
    const data = (await json(base + path)).nodes.filter(node => node?.type === 'data').at(-1).data;
    // SvelteKit serializes object properties and array elements as table indexes.
    const cache = new Map();
    function resolve(index) {
      if (cache.has(index)) return cache.get(index);
      const node = data[index];
      if (!node || typeof node !== 'object') return node;
      const value = Array.isArray(node) ? [] : {};
      cache.set(index, value);
      for (const [key, ref] of Object.entries(node)) value[key] = resolve(ref);
      return value;
    }
    return resolve(0);
  }
  const image = value => !value || /^https?:/.test(value) ? value : (config.cdn || base) + '/' + value.replace(/^\//, '');
  const item = manga => ({ title: manga.name, cover: image(manga.image), url: '/manga/' + manga.slug });
  const suffix = '/__data.json?x-sveltekit-invalidated=001';
  return {
    async list(mode, page, keyword) {
      if (mode === 'latest') {
        const { lastEpisodes } = await load('/__data.json?page=' + page);
        return { rows: lastEpisodes.data.map(item), hasNextPage: page < lastEpisodes.totalPage };
      }
      const data = await load('/manga' + suffix + '&page=' + page + '&sort=' + (mode === 'popular' ? 'popular' : 'new') + '&search=' + encodeURIComponent(keyword));
      return { rows: data.series.map(item), hasNextPage: data.series.length === 20 };
    },
    async detail(path) {
      const { series } = await load(path + suffix);
      return { ...item(series), desc: series.description, chapters: series.SeriesEpisode.map(ch => ({
        title: ch.name || String(ch.order), url: path + '/' + ch.slug,
      })) };
    },
    async pages(path) {
      return (await load(path + suffix)).episode.images.map(image);
    },
  };
}

export function zin({ base, json, html, details }) {
  return {
    async detail(path) {
      const result = await details(await html(path), path);
      const slug = path.split('/').filter(Boolean).at(-1);
      result.chapters = [];
      for (let page = 1; ; page++) {
        const { data } = await json(base + '/api/comics/' + slug + '/chapters?per_page=100&order=desc&page=' + page);
        for (const ch of data.chapters) {
          const url = ch.chapter_slug.startsWith('/') ? ch.chapter_slug : path.replace(/\/$/, '') + '/' + ch.chapter_slug;
          result.chapters.push({ title: ch.chapter_name, url });
        }
        if (!(page < data.last_page) || !data.chapters.length) break;
      }
      return result;
    },
  };
}

export function mmrcms({ base, config, json, html, cards, format }) {
  return {
    async list(mode, page, keyword) {
      if (mode !== 'search') return cards(await html(base + format(config[mode], page, keyword)), mode);
      const data = await json(base + '/search?query=' + encodeURIComponent(keyword));
      return { rows: data.suggestions.map(item => ({
        title: item.value, url: '/' + config.itemPath + '/' + item.data,
      })) };
    },
  };
}

export function liliana({ base, config, request, html, json, cards, images, format }) {
  return {
    async list(mode, page, keyword) {
      if (mode === 'search' && config.post) {
        const data = await json(base + '/ajax/search', { search: keyword }, { 'X-Requested-With': 'XMLHttpRequest' });
        return { rows: data.list.map(item => ({ title: item.name, url: item.url, cover: item.cover })) };
      }
      return cards(await html(base + format(config[mode], page, keyword)), mode);
    },
    async pages(path) {
      const response = await request(path);
      const id = response.body.match(/const CHAPTER_ID\s*=\s*['"]?(\d+)/)?.[1];
      const body = id ? (await json(base + '/ajax/image/list/chap/' + id, undefined, { 'X-Requested-With': 'XMLHttpRequest' })).html : response.body;
      return images(await cadence.html.parse(body, response.url));
    },
  };
}

export function hean({ base, config, json }) {
  const api = config.api || base.replace('://', '://api.');
  const item = manga => ({ title: manga.title, cover: manga.thumbnail, url: '/series/' + manga.series_slug });
  return {
    async list(mode, page, keyword) {
      const data = await json(api + '/query?series_type=Comic&perPage=12&tags_ids=%5B%5D&status=All&order=desc&orderBy=' + (mode === 'popular' ? 'total_views' : 'latest') +
        '&page=' + page + '&query_string=' + encodeURIComponent(keyword));
      return { rows: data.data.map(item), hasNextPage: page < data.meta?.last_page };
    },
    async detail(path) {
      const manga = await json(api + path);
      const chapters = [];
      for (let page = 1; ; page++) {
        const list = await json(api + '/chapter/query?perPage=1000&series_id=' + manga.id + '&page=' + page);
        for (const ch of list.data) chapters.push({ url: path + '/' + ch.chapter_slug, title: ch.chapter_name });
        if (!(page < list.meta.last_page) || !list.data.length) break;
      }
      return { ...item(manga), desc: manga.description, chapters };
    },
    async pages(path) {
      return (await json(api + path.replace('/series/', '/chapter/'))).chapter.chapter_data.images;
    },
  };
}

export function hentaihand({ config, base, json }) {
  const api = base + '/api/comics';
  const book = item => ({ url: '/en/comic/' + item.slug, title: item.title, cover: item.image_url });
  return {
    async list(mode, page, query) {
      const sort = mode === 'popular' ? 'popularity' : 'uploaded_at';
      const filters = mode === 'search' ? '&q=' + encodeURIComponent(query) : '&sort=' + sort + '&order=desc&duration=all';
      const languages = config.languages.map((id, i) => '&languages%5B-' + (i + 1) + '%5D=' + id).join('');
      const result = await json(api + '?page=' + page + filters + languages);
      return { rows: result.data.map(book), hasNextPage: !!result.next_page_url };
    },
    async detail(path) {
      const slug = path.slice('/en/comic/'.length);
      const data = await json(api + '/' + slug);
      const chapters = config.single ? [{ title: 'Chapter', url: '/' + slug }] :
        (await json(api + '/' + slug + '/chapters')).map(ch => ({ url: '/' + slug + '/' + ch.slug, title: ch.name || 'Chapter' }));
      return { ...book(data), chapters };
    },
    async pages(path) {
      return (await json(api + path + '/images')).images.map(image => image.source_url);
    },
  };
}

export function guya({ config, base, json }) {
  const series = slug => json(base + '/api/series/' + slug + '/');
  return {
    async list(mode, page, query) {
      const rows = Object.entries(await json(base + '/api/get_all_series/'))
        .filter(([title, item]) => title.toLowerCase().includes(query.toLowerCase()) &&
          (!config.suffixes || config.suffixes.some(suffix => item.slug.endsWith(suffix)) !== config.exclude))
        .map(([title, item]) => ({ title, url: '/' + item.slug, cover: item.cover, updated: item.last_updated }));
      if (mode === 'latest') rows.sort((a, b) => b.updated - a.updated);
      return { rows };
    },
    async detail(path) {
      const data = await series(path.slice(1));
      return { title: data.title, cover: data.cover, desc: data.description, author: data.author,
        chapters: Object.entries(data.chapters).map(([number, ch]) => ({ url: path + '/' + number, title: ch.title || 'Chapter ' + number })) };
    },
    async pages(path) {
      const [, slug, number] = path.split('/');
      const data = await series(slug);
      const ch = data.chapters[number];
      const group = data.preferred_sort?.find(id => ch.groups[id]) || Object.keys(ch.groups)[0];
      return ch.groups[group].map(name => base + '/media/manga/' + slug + '/chapters/' + ch.folder + '/' + group + '/' + name);
    },
  };
}

export function rawspa({ base, json, config, format, images }) {
  const api = base + '/spa';
  const book = data => ({ url: '/' + data.manga_id, title: data.manga_name, cover: data.manga_cover_img_full || data.manga_cover_img });
  return {
    async list(mode, page, query) {
      const data = await json(api + format(config[mode], page, query));
      return { rows: data.manga_list.map(book), hasNextPage: data.pagi.button.next > 0 };
    },
    async detail(path) {
      const data = await json(api + '/manga' + path);
      return { ...book(data.detail), desc: data.detail.manga_description,
        chapters: data.chapters.map(ch => ({ title: ch.chapter_title || 'Chapter ' + ch.chapter_number, url: path + '/' + ch.chapter_number })) };
    },
    async pages(path) {
      const data = await json(api + '/manga' + path);
      return images(await cadence.html.parse(data.chapter_detail.chapter_content, base));
    },
  };
}

export function fansubscat({ base, json, config, format }) {
  const api = base.replace('https://manga.', 'https://api.') + '/manga';
  const book = value => ({ title: value.name, url: '/' + value.slug, cover: value.thumbnail_url });
  return {
    async list(mode, page, query) {
      const data = await json(api + format(config[mode], page, query));
      return { rows: data.result.map(book), hasNextPage: data.result.length >= 20 };
    },
    async detail(path) {
      const data = await json(api + '/details' + path);
      const chapters = await json(api + '/chapters' + path);
      return { ...book(data.result), chapters: chapters.result.map(ch => ({ url: '/' + ch.id, title: ch.title || 'Chapter ' + ch.number })) };
    },
    async pages(path) {
      return (await json(api + '/pages/' + path.split('/').at(-1))).result.map(page => page.url);
    },
  };
}

export function mangadventure({ base, config, format, json }) {
  const api = base + '/api/v2';
  const book = item => ({ url: '/' + item.slug, title: item.title, cover: item.cover, desc: item.description });
  return {
    async list(mode, page, query) {
      const data = await json(api + format(config[mode], page, query));
      return { rows: data.results.map(book), hasNextPage: !data.last };
    },
    async detail(path) {
      const manga = await json(api + '/series' + path);
      const data = await json(api + '/series' + path + '/chapters?date_format=timestamp');
      return { ...book(manga), chapters: data.results.map(ch => ({ url: '/' + ch.id, title: ch.full_title || ch.title || 'Chapter ' + ch.number })) };
    },
    async pages(path) {
      return (await json(api + '/chapters' + path + '/pages?track=true')).results.map(page => page.image);
    },
  };
}

export function monochrome({ base, json }) {
  const api = base.replace('://', '://api.');
  const book = item => ({ url: '/' + item.id, title: item.title, desc: item.description, cover: api + '/media/' + item.id + '/cover.jpg?version=' + item.version });
  const chapters = path => json(api + '/manga' + path + '/chapters');
  return {
    async list(mode, page, query) {
      const data = await json(api + '/manga?limit=10&offset=' + (page - 1) * 10 + '&title=' + encodeURIComponent(query));
      return { rows: data.results.map(book), hasNextPage: data.total > data.offset + data.results.length };
    },
    async detail(path) {
      const data = await json(api + '/manga' + path);
      return { ...book(data), chapters: (await chapters(path)).map(ch => ({ url: '/' + ch.id, title: ch.name || 'Chapter ' + ch.number })) };
    },
    async pages(path, comic) {
      const ch = (await chapters(comic)).find(chapter => '/' + chapter.id === path);
      if (!ch || !Number.isInteger(ch.length) || ch.length > 10000) throw Error('Invalid chapter');
      return Array.from({ length: ch.length }, (_, index) => api + '/media/' + ch.id + '/' + (index + 1) + '.jpg?version=' + ch.version);
    },
  };
}

export function bakkin({ base, json }) {
  const library = async () => Object.values(await json(base + '/main.php'));
  const book = item => ({ url: '/' + item.dir, title: item.name || item.dir, cover: item.thumb });
  return {
    async list(mode, page, query) {
      const rows = (await library()).map(book).filter(row => row.title.toLowerCase().includes(query.toLowerCase()));
      return { rows };
    },
    async detail(path) {
      const item = (await library()).find(item => '/' + item.dir === path);
      return { ...book(item), chapters: item.volumes.flatMap(vol => vol.chapters.map(ch => ({
        url: path + '/' + vol.dir + '/' + ch.dir, title: (vol.name || vol.dir) + ' - ' + (ch.name || ch.dir),
      }))) };
    },
    async pages(path) {
      const [, series, volume, chapter] = path.split('/');
      const item = (await library()).find(item => item.dir === series);
      return item.volumes.find(vol => vol.dir === volume).chapters.find(ch => ch.dir === chapter).pages;
    },
  };
}

export function mangahub({ base, config, json }) {
  async function graph(query) {
    const result = await json(base + '/graphql', JSON.stringify({ query: '{' + query + '}' }), { 'Content-Type': 'application/json' });
    if (result.errors) throw Error('GraphQL request failed');
    return result.data;
  }
  const book = item => ({
    url: '/manga/' + item.slug, title: item.title, cover: item.image && config.thumb ? config.thumb + '/' + item.image : item.image,
  });
  return {
    async list(mode, page, query) {
      const order = mode === 'latest' ? 'LATEST' : 'POPULAR';
      const data = await graph('search(x:' + config.source + ',q:' + JSON.stringify(query) +
        ',genre:"all",mod:' + order + ',offset:' + (page - 1) * 30 + '){rows{title slug image}}');
      return { rows: data.search.rows.map(book), hasNextPage: data.search.rows.length === 30 };
    },
    async detail(path) {
      const slug = path.slice('/manga/'.length);
      const { manga } = await graph('manga(x:' + config.source + ',slug:' + JSON.stringify(slug) +
        '){title slug image author description chapters{number title}}');
      return { ...book(manga), author: manga.author, desc: manga.description, chapters: manga.chapters.map(ch =>
        ({ url: '/' + slug + '/chapter-' + ch.number, title: ch.title || 'Chapter ' + ch.number })) };
    },
    async pages(path) {
      const parts = path.match(/^\/([^/]+)\/chapter-(\d+(?:\.\d+)?)$/);
      if (!parts) throw Error('Invalid chapter');
      const { chapter } = await graph('chapter(x:' + config.source + ',slug:' + JSON.stringify(parts[1]) + ',number:' + parts[2] + '){pages}');
      let data = chapter.pages;
      if (data.startsWith('enc:v1:')) {
        const [, , id, iv, tag, ciphertext] = data.split(':');
        const params = await json(base + '/api/chapter-crypto');
        const key = params.keys?.[id] || (!params.keyId || params.keyId === id ? params.key : null);
        if (!key) throw Error('Unsupported page encoding');
        const normalize = value => value.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(value.length / 4) * 4, '=');
        data = await cadence.crypto.aesDecrypt({ cipher: 'GCM', key: normalize(key), keyEncoding: 'base64',
          iv: normalize(iv), ivEncoding: 'base64', tag: normalize(tag), ciphertext: normalize(ciphertext) });
      }
      const pages = JSON.parse(data);
      const rows = pages.i ? pages.i.map(name => pages.p + name) : Object.values(pages);
      return rows.map(url => /^https?:/.test(url) || !config.cdn ? url : config.cdn + '/' + url.replace(/^\//, ''));
    },
  };
}

export function mangotheme({ base, config, request }) {
  const api = config.api || base + '/api';
  const image = url => !url || /^https?:/.test(url) ? url : (config.cdn || base) + '/' + url.replace(/^\//, '');
  const book = data => ({ title: data.title || data.nome, url: '/' + data.id, cover: image(data.coverImage || data.imagem) });
  async function load(path) {
    const response = await request(api + path);
    let data = response.body.trim();
    if (/^[0-9a-f]+:[0-9a-f]+$/i.test(data)) {
      const [iv, ciphertext] = data.split(':');
      const key = await cadence.crypto.sha256(config.key + config.salt);
      data = await cadence.crypto.aesDecrypt({ cipher: 'CBC', key, keyEncoding: 'hex', iv, ivEncoding: 'hex', ciphertext, inputEncoding: 'hex' });
    }
    const result = JSON.parse(data);
    return { items: result.payload || result.dados || result.obras || result.obra || result.data || result.capitulos || result.capitulo,
      pagination: result.pagination };
  }
  return {
    async list(mode, page, query) {
      const path = mode === 'popular' ? '/obras/top10/views?periodo=total' : mode === 'latest' ?
        '/capitulos/recentes?pagina=' + page + '&limite=24' : '/obras?pagina=' + page + '&limite=20&busca=' + encodeURIComponent(query);
      const { items, pagination } = await load(path);
      return { rows: items.map(book), hasNextPage: pagination?.hasNextPage || page < (pagination?.totalPages || pagination?.totalPaginas) };
    },
    async detail(path) {
      const { items } = await load('/obras' + path);
      return { ...book(items), desc: items.description || items.descricao,
        chapters: (items.chapters || items.capitulos).filter(ch => !ch.paywall).map(ch => ({
          url: path + '/capitulos/' + (ch.number || ch.numero), title: ch.title || ch.nome || 'Capitulo ' + (ch.number || ch.numero),
        })) };
    },
    async pages(path) {
      const { items } = await load('/obras' + path);
      return (items.pages || items.paginas).sort((a, b) => (a.number || a.numero) - (b.number || b.numero))
        .map(row => image(row.url || row.imagem || row.src || row.image || row.link || row.path || row.arquivo || row.cdn_id));
    },
  };
}
