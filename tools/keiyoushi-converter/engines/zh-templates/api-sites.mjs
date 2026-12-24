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

export function huakacomic({ json }) {
  const api = '/api/bff';
  const cursors = new Map();
  const cursor = token => token ? '&pageToken=' + encodeURIComponent(token) : '';
  const row = comic => ({
    url: '/comics/' + comic.id, title: comic.title, cover: comic.thumbnailUrl?.replace('_thumb.', '_read.'),
  });
  async function collect(route, field) {
    const items = [], seen = new Set();
    let token;
    do {
      const { data } = await json(api + route + cursor(token));
      items.push(...data[field]);
      token = data.nextPageToken;
      if (seen.has(token)) throw Error('Repeated cursor');
      seen.add(token);
    } while (token);
    return items;
  }
  return {
    async list(mode, page, keyword) {
      const route = mode === 'search' && keyword
        ? '/comic-search?pageSize=25&sort=relevance&query=' + encodeURIComponent(keyword)
        : '/comics?pageSize=25&sort=' + (mode === 'latest' ? 'updated' : 'most_read');
      const previous = cursors.get(route);
      if (page > 1 && previous?.page !== page) throw Error('Expired cursor');
      const { data } = await json(api + route + (page > 1 ? cursor(previous.token) : ''));
      cursors.delete(route);
      if (data.nextPageToken) cursors.set(route, { page: page + 1, token: data.nextPageToken });
      if (cursors.size > 8) cursors.delete(cursors.keys().next().value);
      return { rows: data.comics.map(row), hasNextPage: !!data.nextPageToken };
    },
    async detail(path) {
      const { data: { comic } } = await json(api + path);
      const episodes = await collect('/episodes?comicId=' + encodeURIComponent(comic.id) + '&sortOrder=desc&pageSize=25', 'episodes');
      return {
        ...row(comic), author: comic.authors?.join(', '), desc: comic.description, tags: [...comic.categories, ...comic.tags],
        chapters: episodes.map(ep => ({ title: ep.title, url: '/episodes/' + ep.id })),
      };
    },
    async pages(path) {
      const pages = await collect('/comic-pages?episodeId=' + encodeURIComponent(path.split('/')[2]) + '&pageSize=25&mediaSize=read_hd', 'pages');
      return pages.map(page => page.mediaUrl);
    },
  };
}

export function rehanman({ json }) {
  const cdn = 'https://img.rehanman.com/uploads/data/china18sky/';
  const row = book => ({ title: book.title, url: '/webtoon/' + book.title_normalized, cover: book.thumbnail && cdn + book.thumbnail });
  async function query(fields, inputs) {
    const body = { query: 'query ($inputs: InputEntries) { ' + fields + ' }', variables: { inputs } };
    const result = await json('https://api.rehanman.com/manga-graphql', JSON.stringify(body), { 'Content-Type': 'application/json' });
    if (result.errors?.length) throw Error('Entry query failed');
    return result.data;
  }
  async function entry(path, pages = false) {
    const fields = pages ? 'entries_data { chapters { index images } }'
      : 'title title_normalized thumbnail description authors { name } genres { name } entries_data { volume_name chapters { index name } }';
    return (await query('entry(inputs:$inputs) { entries_setting { premium } ' + fields + ' }', { title_normalized: path.split('/')[2] })).entry;
  }
  return {
    async list(mode, page, keyword) {
      const { entries } = await query('entries(inputs:$inputs) { docs { title title_normalized thumbnail } totalPages }', {
        type: mode === 'search' ? 'search' : 'new', key: keyword.trim() || null, genre: null, genres: null,
        page, limit: 30, adult: true, is_hide: false,
      });
      return { rows: entries.docs.map(row), hasNextPage: page < entries.totalPages };
    },
    async detail(path) {
      const book = await entry(path);
      const premium = book.entries_setting?.[0]?.premium;
      return {
        ...row(book), author: book.authors?.map(a => a.name).join(', '), tags: book.genres?.map(g => g.name), desc: book.description,
        chapters: book.entries_data.chapters.map(c => ({
          title: (premium && c.index >= 2 ? '🔒 ' : '') + c.name, url: path + '/' + book.entries_data.volume_name + '/ch-' + (c.index + 1),
        })).reverse(),
      };
    },
    async pages(path) {
      const index = Number(path.match(/\/ch-(\d+)$/)[1]) - 1;
      const book = await entry(path, true);
      if (book.entries_setting?.[0]?.premium && index >= 2) throw Error('Locked chapter');
      return book.entries_data.chapters.find(c => c.index === index).images.map(url => cdn + url);
    },
  };
}

export function utifa({ base, json }) {
  const api = base + '/api';
  const route = api + '/manga/common/';
  const row = book => ({ title: book.title, url: '/manga/detail/' + book.id, cover: book.cover && api + book.cover });
  return {
    async list(mode, page, keyword) {
      const body = { pageNum: page, pageSize: 24, keyword: keyword.trim() || null,
        orderBy: mode === 'latest' ? 'updateTime' : 'views', order: 'desc', theme: null, grade: null, updateStatus: null };
      const { data } = await json(route + 'list', JSON.stringify(body), { 'Content-Type': 'application/json' });
      return { rows: data.records.map(row), hasNextPage: data.current < data.pages };
    },
    async detail(path) {
      const { data } = await json(route + 'get?id=' + encodeURIComponent(path.split('/').pop()));
      return {
        ...row(data), author: data.author, desc: data.description, tags: data.genres,
        chapters: data.chapters.map(c => ({ title: c.title, url: '/manga/chapter/' + c.id })).reverse(),
      };
    },
    async pages(path) {
      const { data } = await json(route + 'getChapterList?chapterId=' + encodeURIComponent(path.split('/').pop()));
      return data.chapters.map(file => api + file.url);
    },
  };
}

export function xipimanhua({ request, json }) {
  const api = 'https://hipapi1.s3file.top';
  const cover = book => book.vertical_image_url && 'https://cover.s3imgs.top' + book.vertical_image_url;
  async function decodeImages(encoded) {
    const body = encoded.replace(/^qM9|Z7$/g, '');
    const tail = Math.floor((body.length - 5) / 3);
    const head = Math.floor((body.length - 5 - tail) / 2);
    const blocks = body.slice(-tail) + body.slice(0, head) + body.slice(head + 2, -3 - tail);
    const src = '_-9876543210abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    const dst = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    const value = blocks.match(/.{1,7}/g).map((part, i) => i % 2 ? [...part].reverse().join('') : part).join('');
    return JSON.parse(await cadence.crypto.base64UrlDecode(value.replace(/./g, ch => dst[src.indexOf(ch)])));
  }
  return {
    async list(mode, page, keyword) {
      const route = mode === 'search' ? '/v1/search?q=' + encodeURIComponent(keyword.trim()) + '&page=' + page + '&page_size=20'
        : '/v1/mangas?sort=' + (mode === 'popular' ? 'popular' : 'updated') + '&page=' + page + '&per_page=18' + (mode === 'latest' ? '&_=' + Date.now() : '');
      const { data } = await json(api + route);
      const rows = (data.items || data.data).map(b => ({ title: b.title, url: '/works/' + (b.mid || b.id).split('-')[0], cover: cover(b) }));
      return { rows, hasNextPage: data.page < data.total_pages };
    },
    async detail(path) {
      const mid = encodeURIComponent(path.split('/')[2]);
      const { data } = await json(api + '/v1/manga?mid=' + mid);
      const chapters = [], now = Date.now();
      let total = 1;
      for (let i = 1; i <= total; i++) {
        const result = await json(api + '/v1/manga/chapters?mid=' + mid + '&page=' + i + '&per_page=50&order=desc&_=' + now);
        if (i === 1) total = result.data.total_pages;
        for (const c of result.data.items) chapters.push({ title: c.title, url: '/chapter/' + c.hid });
      }
      return { title: data.title, cover: cover(data), desc: data.description, author: data.authors?.map(a => a.name).join(', '), chapters };
    },
    async pages(path) {
      const hid = path.split('/')[2];
      const ids = await cadence.crypto.base64UrlDecode(hid.split('-')[0]);
      const id = await cadence.crypto.base64UrlEncode(ids.slice(ids.indexOf('-') + 1));
      const apiHid = id.replace(/=+$/, '') + '-' + hid.slice(hid.indexOf('-') + 1);
      const { body } = await request(api + '/v2/chapter?hid=' + encodeURIComponent(apiHid));
      // Preserve 64-bit IDs before JSON.parse can round them.
      const { data } = JSON.parse(body.replace(/("(?:order_id|sid)"\s*:\s*)(\d+)/g, '$1"$2"'));
      const images = Array.isArray(data.images) ? data.images : await decodeImages(data.images);
      if (!images.length) return [];
      const size = BigInt(images.length);
      const mask = (BigInt(data.sid) * 0x9e3779b1n ^ size * 0x85ebca6bn) % size;
      const decoy = BigInt(data.order_id) ^ mask;
      if (decoy >= 0n && decoy < size) images.splice(Number(decoy), 1);
      const host = data.line === 9 ? 'https://hip-tx-s1.s3imgs.top' : 'https://hip-tx-1.s3imgs.top';
      return images.map(url => /^https?:\/\//.test(url) ? url : host + '/' + url.replace(/^\//, ''));
    },
  };
}

export function tongli({ config, json }) {
  const api = 'https://api.tongli.tw';
  const row = book => ({
    url: '/book/' + book.BookGroupID + '/' + book.IsSerial, title: book.BookTitle || book.Title, cover: book.BookCoverURL || book.CoverURL,
  });
  let pending;
  async function token() {
    const value = await cadence.storage.get('anonymous');
    const saved = value && JSON.parse(value);
    if (saved?.expires > Date.now()) return saved.id;
    const endpoint = saved ? 'https://securetoken.googleapis.com/v1/token'
      : 'https://www.googleapis.com/identitytoolkit/v3/relyingparty/signupNewUser';
    const body = saved ? { grant_type: 'refresh_token', refresh_token: saved.refresh } : { returnSecureToken: true };
    const data = await json(endpoint + '?key=' + encodeURIComponent(config.key), JSON.stringify(body), { 'Content-Type': 'application/json' });
    const id = data.idToken || data.id_token, refresh = data.refreshToken || data.refresh_token;
    if (!id || !refresh) throw Error('Anonymous session failed');
    await cadence.storage.set('anonymous', JSON.stringify({ id, refresh, expires: Date.now() + 3600000 }));
    return id;
  }
  async function authorized(path) {
    pending ??= token().finally(() => { pending = undefined; });
    const response = await cadence.http.get(api + path, { headers: { Authorization: 'Bearer ' + await pending } });
    if (response.status !== 200) throw Error('HTTP ' + response.status);
    return JSON.parse(response.body);
  }
  return {
    async list(mode, page, keyword) {
      if (mode === 'popular') return { rows: (await json(api + '/SellRanking/1')).RankingSet[0].Week.map(row), hasNextPage: false };
      if (mode === 'latest') {
        const data = await json(api + '/SellShelf/6e7e5b75-1acd-4b7c-0097-08d6179fc10a/' + page + '?pageSize=20');
        return { rows: data.Books.map(row), hasNextPage: data.Page < data.TotalPage };
      }
      const boundary = 'cadence-' + Date.now();
      const body = '--' + boundary + '\r\nContent-Disposition: form-data; name="SearchStr"\r\n\r\n' + keyword + '\r\n--' + boundary + '--\r\n';
      const result = await json(api + '/Search', body, { 'Content-Type': 'multipart/form-data; boundary=' + boundary });
      return { rows: result.map(row), hasNextPage: false };
    },
    async detail(path) {
      const [, , id, serial] = path.split('/').map(encodeURIComponent);
      const data = await json(api + '/Book?bookGroupID=' + id + '&isSerial=' + serial);
      const volumes = await authorized('/Book/BookVol/' + id + '?bookID=null&isSerial=' + serial);
      return {
        ...row(data), desc: data.Introduction, author: data.Authors.map(a => a.Name).join(', '),
        chapters: volumes.filter(v => !v.IsUpcoming).map(v => ({
          url: '/volume/' + v.BookID, title: (v.IsFree || v.IsPurchased ? '' : '🔒 ') + v.Vol,
        })).reverse(),
      };
    },
    async pages(path) {
      const result = await authorized('/Comic/sas/' + encodeURIComponent(path.split('/')[2]));
      return result.Pages.map(page => page.ImageURL);
    },
  };
}
