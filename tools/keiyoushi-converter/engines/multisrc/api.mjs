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
