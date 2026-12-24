export function zaimanhua({ json }) {
  const api = 'https://v4api.zaimanhua.com/app/v1';
  async function read(url, headers) {
    const result = await json(url, undefined, headers);
    if (result.errno || result.errmsg?.trim()) throw Error('Comic API error');
    return result.data;
  }
  return {
    async list(mode, page, keyword) {
      const path = keyword ? '/search/index?source=0&size=20&keyword=' + encodeURIComponent(keyword) + '&page=' + page
        : mode === 'latest' ? '/comic/update/list/0/' + page : '/comic/rank/list?tag_id=0&page=' + page;
      const result = await read(api + path);
      const books = keyword ? result.list : result;
      const rows = (books ?? []).map(book => ({ title: book.title, cover: book.cover, url: '/' + (book.comic_id || book.id) }));
      return { rows, hasNextPage: rows.length > 0 && (!keyword || (result.page ?? page) * (result.size ?? 20) < result.total) };
    },
    async detail(path) {
      const url = api + '/comic/detail' + path + '?_v=2.2.5';
      const { data } = await read(url);
      const pc = { Platform: 'pc' };
      let info = (await read(url, pc)).data;
      if (info.isHideChapter === 1 && info.canRead) {
        info = (await read('/api/v1/comic2/comic/detail?id=' + path.slice(1), pc)).data;
      }
      const chapters = (info.chapterList ?? info.chapters).flatMap(group => group.data.map(ch => ({
        url: path + '/' + ch.chapter_id, title: ch.chapter_title.replace(/^(?:连载版?)?(\d[.\d]*)([话卷])?$/, (_, n, unit) => '第' + n + (unit || '话')),
      })));
      return { title: data.title, cover: data.cover, desc: data.description,
        author: data.authors?.map(a => a.tag_name).join(', '), chapters };
    },
    async pages(path) {
      const { data } = await read(api + '/comic/chapter' + path + '?_v=2.2.5', { Platform: 'h5' });
      if (!data.canRead) throw Error('Locked chapter');
      return data.page_url_hd;
    },
  };
}

export function komiic({ base, headers, readerPages }) {
  const fields = '{ id title description imageUrl authors { name } }';
  async function query(operationName, parameters, variables) {
    const body = JSON.stringify({ operationName, variables, query: 'query ' + operationName + parameters });
    const response = await cadence.http.post(base + '/api/query', body, {
      headers: { ...headers, 'Content-Type': 'application/json' },
    });
    if (response.status !== 200) throw Error('HTTP ' + response.status);
    const result = JSON.parse(response.body);
    if (result.errors?.length) throw Error('GraphQL query failed');
    return result.data;
  }
  return {
    async list(mode, page, keyword) {
      let books;
      if (keyword) {
        const data = await query('searchComicsAndAuthors',
          '($keyword: String!) { searchComicsAndAuthors(keyword: $keyword) { comics ' + fields + ' } }', { keyword });
        books = data.searchComicsAndAuthors.comics;
      } else {
        const latest = mode !== 'popular';
        const operation = latest ? 'recentUpdate' : 'hotComics';
        const pagination = { offset: (page - 1) * 30, limit: 30, orderBy: latest ? 'DATE_UPDATED' : 'MONTH_VIEWS',
          status: '', asc: false, sexyLevel: null };
        const data = await query('commonQuery',
          '($pagination: Pagination!) { comics: ' + operation + '(pagination: $pagination) ' + fields + ' }', { pagination, categoryId: [] });
        books = data.comics;
      }
      const rows = books.map(book => ({ title: book.title, cover: book.imageUrl, url: '/comic/' + book.id }));
      return { rows, hasNextPage: !keyword && rows.length === 30 };
    },
    async detail(path) {
      const { comicById: book, chaptersByComicId } = await query('mangaQuery',
        '($comicId: ID!) { comicById(comicId: $comicId) ' + fields +
        ' chaptersByComicId(comicId: $comicId) { id serial type size dateCreated } }', { comicId: path.split('/').pop() });
      chaptersByComicId.sort((a, b) => b.type.localeCompare(a.type) || Number(b.serial) - Number(a.serial));
      const chapters = chaptersByComicId.map(ch => ({
        url: path + '/chapter/' + ch.id, title: ch.type === 'chapter' ? '第 ' + ch.serial + ' 話' :
          ch.type === 'book' ? '第 ' + ch.serial + ' 卷' : ch.serial,
      }));
      return { title: book.title, cover: book.imageUrl, desc: book.description, author: book.authors.map(a => a.name).join('，'), chapters };
    },
    async pages(path) {
      const data = await query('imagesByChapterId', '($chapterId: ID!) { imagesByChapterId(chapterId: $chapterId) { kid } }',
        { chapterId: path.split('/').pop() });
      const urls = data.imagesByChapterId.map(image => base + '/api/image/' + image.kid);
      return readerPages(urls, index => ({ Accept: '*/*', Referer: base + path + '/page/' + (index + 1) }));
    },
  };
}

export function iqiyi({ config, json }) {
  const qiyiId = Array.from({ length: 32 }, () => Math.floor(Math.random() * 16).toString(16)).join('');
  async function api(path, params) {
    const query = params + '&qiyiId=' + qiyiId + '&timeStamp=' + Date.now() + '&srcPlatform=15&appVer=3.0.0&agentVersion=h5&agentType=115';
    const md5 = await cadence.crypto.md5(path + query + config.key);
    return (await json('https://comic.iqiyi.com' + path + '?' + query, undefined, { md5 })).data;
  }
  return {
    async list(mode, page, keyword) {
      // Upstream exposes one popularity list and no latest feed.
      const books = keyword
        ? (await api('/views/1.0/search', 'key=' + encodeURIComponent(keyword) + '&page_num=' + page)).docinfos
          .map(row => row.albumDocInfo?.comics).filter(Boolean)
        : (await api('/views/1.0/classify/popularity_list', 'type=1&pageSize=100&pageNo=1')).popularityList;
      return { rows: books.map(book => ({ url: '/detail_' + (book.comicId ?? book.id) + '.html',
        title: book.title, cover: book.pic ?? book.image_url })), hasNextPage: false };
    },
    async detail(path) {
      const book = await api('/views/1.0/comicDetail', 'comicId=' + path.match(/^\/detail_(\d+)\.html$/)[1]);
      const chapters = book.episodes.reverse().map(ch => ({
        url: '/reader/' + ch.comicId + '_' + ch.episodeId + '.html', title: ch.episodeOrder + ' ' + ch.episodeTitle,
        updated_at_ms: ch.firstOnlineTime,
      }));
      return { title: book.title, author: book.authorsName, cover: book.pic, desc: book.brief, chapters };
    },
    async pages(path) {
      const data = await api('/read/pcw/1.0/read', 'episodeId=' + path.match(/^\/reader\/\d+_(\d+)\.html$/)[1]);
      if (data.authPass !== 1) throw Error('Locked chapter');
      return data.content.map(item => item.imageUrl);
    },
  };
}

export function kanman({ json, html, details, base }) {
  const lastPages = new Map();
  const starts = new Map();
  return {
    async list(mode, page, keyword) {
      const sort = mode === 'latest' ? 'date' : 'click';
      const route = '/api/getsortlist/?orderby=' + sort + '&search_key=' + encodeURIComponent(keyword);
      const read = async n => (await json(route + '&page=' + n + '&size=48')).data.data;
      const batch = (start, end) => Promise.all(Array.from({ length: end - start + 1 }, (_, i) => read(start + i)));
      const books = [];
      let hasNextPage = false;
      if (keyword) {
        const seen = new Set();
        for (let n = 1; ; n++) {
          const part = await read(n);
          if (!part.length) break;
          if (part.every(book => seen.has(book.comic_id))) throw Error('Repeated search page');
          for (const book of part) seen.add(book.comic_id);
          books.push(...part);
        }
      } else {
        // The HTML count includes empty API pages. Resolve the last populated batch per sort.
        if (!lastPages.has(sort)) {
          const doc = await html('/sort/all.html');
          let end = Math.max(1, ...(await doc.select('div.J_pages a')).map(a => Number(a.text()) || 0));
          while (end > 1) {
            const first = Math.max(1, end - 3);
            const parts = await batch(first, end);
            const offset = parts.findLastIndex(part => part.length);
            end = first + offset;
            if (offset >= 0) break;
          }
          lastPages.set(sort, Math.max(1, end));
        }
        const last = lastPages.get(sort);
        let start = starts.get(sort + ':' + page) ?? (page - 1) * 4 + 1;
        while (!books.length && start <= last) {
          const end = Math.min(start + 3, last);
          const parts = await batch(start, end);
          books.push(...parts.flat());
          start = end + 1;
        }
        starts.set(sort + ':' + (page + 1), start);
        hasNextPage = start <= last;
      }
      return { rows: books.map(book => ({ url: '/' + book.comic_id + '/', title: book.comic_name,
        cover: book.cover_img?.replace(/^http:/, 'https:') })), hasNextPage };
    },
    async detail(path) {
      const book = await details(await html(path), path);
      book.chapters.reverse();
      return book;
    },
    async pages(path) {
      const [, id, chapter] = path.match(/^\/(\d+)\/([\w-]+)\.html$/);
      const result = await json('/api/getchapterinfov2?comic_id=' + id + '&chapter_newid=' + chapter, undefined, { Referer: base + path });
      return result.data.current_chapter.chapter_img_list;
    },
  };
}

export function hcomic({ json }) {
  async function load(path) {
    return (await json(path)).nodes[1].data;
  }
  function book(data, index) {
    const item = data[index];
    const title = data[data[item.title].display];
    const cover = 'https://h-comic.link/api/' + data[item.comic_source] + '/' + data[item.media_id];
    const url = '/comics/' + encodeURIComponent(title).replace(/%20/g, '+') + '/1';
    return { title, url, cover };
  }
  return {
    async list(mode, page, keyword) {
      const path = mode === 'popular' ? '/random/__data.json' : '/__data.json?' +
        (mode === 'search' ? 'tag=&q=' + encodeURIComponent(keyword) + '&' : '') + 'page=' + page;
      const data = await load(path);
      const { comics, pages } = data[0];
      return { rows: data[comics].map(index => book(data, index)),
        hasNextPage: mode === 'popular' || page < (pages == null ? 1 : data[data[pages].pages]) };
    },
    async detail(path) {
      const data = await load(path + '/__data.json');
      const row = book(data, 1);
      const tags = data[data[1].tags].map(i => data[i]);
      const author = tags.filter(tag => data[tag.type] === 'artist').map(tag => data[tag.name_zh ?? tag.name]).join(', ');
      return { ...row, author, desc: '页数：' + data[data[1].num_pages], chapters: [row] };
    },
    async pages(path) {
      const data = await load(path + '/__data.json');
      const count = data[data[1].num_pages];
      if (!Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid page count');
      const prefix = book(data, 1).cover + '/pages/';
      return Array.from({ length: count }, (_, i) => prefix + (i + 1));
    },
  };
}

export function terrahistoricus({ json }) {
  return {
    async list(mode, page, keyword) {
      const topic = ['terra-historicus', 'talos-ii-historicus'][page - 1];
      if (!topic) return { rows: [], hasNextPage: false };
      const route = mode === 'latest' ? '/api/recentUpdate' : '/api/comic';
      const { data } = await json(route + '?topicKey=' + topic);
      const rows = data.filter(item => item.title.includes(keyword)).map(item => ({
        url: '/api/comic/' + (item.cid ?? item.comicCid), title: item.title, cover: item.cover ?? item.coverUrl,
      }));
      return { rows, hasNextPage: page === 1 };
    },
    async detail(path) {
      const { data } = await json(path);
      const types = ['', '正篇', '番外', '贺图', '公告'];
      const chapters = data.episodes.map(ch => ({
        url: path + '/episode/' + ch.cid, title: [ch.type === 1 ? ch.shortTitle : types[ch.type], ch.title].filter(Boolean).join(' '),
      }));
      return { title: data.title, cover: data.cover, author: data.authors.join('、'), desc: data.introduction, chapters };
    },
    async pages(path) {
      const { data } = await json(path);
      const urls = [];
      for (let i = 0; i < data.pageInfos.length; i += 4) {
        const batch = data.pageInfos.slice(i, i + 4).map(async (_, j) => (await json(path + '/page?pageNum=' + (i + j + 1))).data.url);
        urls.push(...await Promise.all(batch));
      }
      return urls;
    },
  };
}
