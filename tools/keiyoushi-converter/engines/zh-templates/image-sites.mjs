export function manwa({ html, json, cards, details, images }) {
  return {
    async list(mode, page, keyword) {
      if (mode === 'latest') {
        const data = await json('/getUpdate?page=' + (page - 1) * 15 + '&date=');
        const doc = await html('/update');
        const src = (await doc.selectFirst('.manga-list-2-cover-img'))?.attr(':src');
        const host = src?.match(/^'([^']*)'/)?.[1] || '';
        const rows = data.books.map(book => ({ title: book.book_name, url: '/book/' + book.id, cover: host + book.cover_url }));
        return { rows, hasNextPage: data.total > page * 15 };
      }
      const url = mode === 'popular' ? '/rank'
        : '/search?keyword=' + encodeURIComponent(keyword) + (page > 1 ? '&page=' + page : '');
      const doc = await html(url);
      const { rows } = await cards(doc, mode);
      return { rows, hasNextPage: mode === 'search' && (await doc.select('ul.pagination2 > li')).pop()?.text() === '下一页' };
    },
    async detail(path) {
      const result = await details(await html(path), path);
      result.chapters.reverse();
      return result;
    },
    async pages(path) {
      const urls = await images(await html(path), path);
      const key = 'my2ecret782ecret';
      return urls.map(url => url.endsWith('?v=20220724')
        ? { url, imageTransform: { type: 'aesDecrypt', cipher: 'CBC', padding: 'none', key, iv: key } }
        : url);
    },
  };
}

export function manwamanhua({ json, base, config }) {
  async function api(route, referer, body) {
    const headers = { Cookie: 'typeId=0', Referer: base + referer };
    if (body) headers['Content-Type'] = 'application/json';
    return (await json('/api' + route, body && JSON.stringify(body), headers)).data;
  }
  return {
    async list(mode, page, keyword) {
      const search = mode === 'search';
      const pageSize = search ? 20 : 36;
      const data = search
        ? await api('/search?type=mh&page=' + page + '&pageSize=20&keyword=' + encodeURIComponent(keyword.trim()), '/search/')
        : await api('/cate/', '/cate/', {
          page: { page, pageSize }, sort: mode === 'popular' ? 3 : 0, comic: { status: -1, day: 0, level: 0, areaId: 0 },
        });
      const rows = data.list.map(book => ({
        title: book.title, url: '/comic/' + (book.id ?? book.url.split('/').pop()), cover: book.cover || book.pic,
      }));
      return { rows, hasNextPage: page * pageSize < data.total };
    },
    async detail(path) {
      const data = await api(path, path);
      const { list } = await api(path + '/chapters', path);
      list.sort((a, b) => b.sortId - a.sortId || b.id - a.id);
      return {
        title: data.title, cover: data.cover, desc: data.intro, author: data.author, tags: data.tags?.split(','),
        chapters: list.map(c => ({ url: path + '/' + c.id, title: c.title })),
      };
    },
    async pages(path) {
      const result = [];
      const id = encodeURIComponent(path.split('/').pop());
      let total = 1;
      for (let p = 1; p <= total; p++) {
        const data = await api('/comic/image/' + id + '?page=' + p + '&page_size=100&image_source=', path);
        if (p === 1) total = data.pagination.total_pages;
        for (const { url, width } of data.images) {
          if (width === -1) continue;
          result.push(/^(?:(?:https?:)?\/\/[^/]+)?\/en_images\//.test(url) ? {
            url, imageTransform: { type: 'aesDecrypt', cipher: 'CBC', padding: 'pkcs7', key: config.key, prependedIvLength: 16 },
          } : url);
        }
      }
      return result;
    },
  };
}

export function roumanwu({ html, request, cards, text, image, attr }) {
  return {
    async list(mode, page, keyword) {
      if (mode === 'latest') {
        const doc = await html('/home');
        const rows = [];
        for (const section of await doc.select('div.site-home > *')) {
          if ((await text(section, '.site-section-heading')).includes('最近更新')) rows.push(...(await cards(section, mode)).rows);
        }
        return { rows, hasNextPage: false };
      }
      const path = mode === 'popular' ? '/books?' : '/search?term=' + encodeURIComponent(keyword) + '&';
      const doc = await html(path + 'page=' + (page - 1));
      const [current, total] = (await text(doc, '.site-pagination-mobile')).split('/').map(Number);
      return { rows: (await cards(doc, mode)).rows, hasNextPage: current < total };
    },
    async detail(path) {
      const doc = await html(path);
      const chapters = [];
      for (const link of await doc.select('a.site-chapter-link')) {
        chapters.push({ url: attr(link, 'href'), title: (await link.selectFirst('span')).attr('title') });
      }
      return {
        title: await text(doc, 'div.site-book-info h1'), cover: image(await doc.selectFirst('img.site-detail-cover')),
        desc: await text(doc, 'div.site-book-synopsis'), author: await text(doc, 'dl.site-book-data dt:contains(作者) + dd'), chapters,
      };
    },
    async pages(path) {
      const { body } = await request(path);
      const streams = [...body.matchAll(/self\.__next_f\.push\(\[1,\s*("(?:[^"\\]|\\.)*")\]\)/g)].map(m => JSON.parse(m[1])).join('');
      const paths = (streams + body).match(/"imagePaths"\s*:\s*(\[[^\]]+])/)
        || body.match(/imagePaths:[^=]*=(\[[^\]]+])/);
      if (!paths) throw Error('Missing image paths');
      return Promise.all(JSON.parse(paths[1]).map(async url => {
        const file = url.split('?')[0];
        if (!file.includes('/sr:1/')) return url;
        const stem = file.split('/').pop().replace(/\.[^.]+$/, '');
        const digest = await cadence.crypto.md5(await cadence.crypto.base64UrlDecode(stem));
        const count = parseInt(digest.slice(-2), 16) % 10 + 5;
        return { url, imageTransform: { type: 'reverseVerticalStrips', count, remainderMode: 'firstDest', skipGif: true } };
      }));
    },
  };
}

export function boylove({ html, json, text, image }) {
  const cdn = url => url.startsWith('/') ? 'https://blcnimghost2.cc' + url : url;
  const books = new Map();
  return {
    async list(mode, page, keyword) {
      const route = {
        popular: '/home/api/getpage/tp/1-topestmh-' + (page - 1),
        latest: '/home/Api/getDailyUpdate.html?widx=4&page=' + (page - 1) + '&limit=10',
        search: '/home/api/searchk?keyword=' + encodeURIComponent(keyword) + '&type=1&pageNo=' + page,
      };
      const { result } = await json(route[mode]);
      const rows = (mode === 'latest' ? result : result.list).map(book => {
        const row = { url: '/home/book/index/id/' + book.id, title: book.title, cover: cdn(book.image), desc: book.desc, author: book.auther };
        books.set(row.url, row);
        if (books.size > 100) books.delete(books.keys().next().value);
        return row;
      });
      return { rows, hasNextPage: mode === 'latest' ? rows.length >= 10 : !result.lastPage };
    },
    async detail(path) {
      let book = books.get(path);
      if (!book) {
        const doc = await html(path);
        book = { title: await text(doc, 'meta[property="og:title"], h1, title'), cover: image(await doc.selectFirst('meta[property="og:image"]')) };
      }
      const { result } = await json('/home/api/chapter_list/tp/' + encodeURIComponent(path.split('/').pop()));
      return { ...book, chapters: result.list.map(c => ({ title: c.title, url: '/home/book/capter/id/' + c.id })).reverse() };
    },
    async pages(path) {
      const doc = await html(path);
      const script = (await doc.select('script')).map(s => s.data()).find(s => s.includes('firstMergeImg') && s.includes('imageData'));
      const assignment = script?.split('var scrollTop')[0].match(/var\s+randomClass\s*=\s*[^;]+;/g)?.pop();
      const parts = assignment?.match(/(?:^|[\s=])(\d+)\s*;$/);
      if (assignment && !parts) throw Error('Invalid strip count');
      const count = Number(parts?.[1]);
      if (parts && (count < 2 || count > 256)) throw Error('Invalid strip count');
      const images = await doc.select('section .reader-cartoon-image img');
      const urls = images.length
        ? images.filter(img => img.attr('src').endsWith('load.png')).map(img => img.attr('data-original'))
        : (await doc.select('section img')).map(img => img.attr('src')).filter(url => !url.endsWith('.gif'));
      return urls.map(src => {
        const url = cdn(src.trim());
        return parts ? { url, imageTransform: { type: 'reverseHorizontalStrips', count, maxHeight: 4000, skipGif: true } } : url;
      });
    },
  };
}

export function kutoon({ html, manifest, config, text, image, pathOf }) {
  const prefix = manifest.lang === 'zh-Hant' ? '/zh-hant' : '';
  const document = path => html(path, undefined, { Cookie: 'viewId=' + Date.now() + String(Math.floor(Math.random() * 10000)).padStart(4, '0') });
  const coverTransform = { type: 'aesDecrypt', cipher: 'CBC', padding: 'pkcs7', key: config.key, prependedIvLength: 16 };
  const encrypted = url => /^(?:(?:https?:)?\/\/[^/]+)?\/image\//.test(url);
  function thumbnail(img) {
    const cover = image(img);
    return encrypted(cover) ? { cover, coverTransform } : { cover };
  }
  return {
    async list(mode, page, keyword) {
      const search = mode === 'search';
      const params = [];
      if (search) params.push('q=' + encodeURIComponent(keyword));
      if (mode === 'popular') params.push('sort=popular');
      if (page > 1) params.push('page=' + page);
      const doc = await document(prefix + (search ? '/search' : '/category') + (params.length ? '?' + params.join('&') : ''));
      const rows = [];
      for (const link of await doc.select(search ? '.sbox a.res' : '#grid a.poster')) {
        const slug = pathOf(link.absUrl('href')).split('/').pop();
        const img = await link.selectFirst(search ? '.th img' : '.cv img');
        rows.push({ title: link.attr('title'), url: prefix + '/comic/' + slug, ...thumbnail(img) });
      }
      return { rows, hasNextPage: !!await doc.selectFirst('.pager a[rel=next]') };
    },
    async detail(path) {
      const doc = await document(path);
      const chapters = [];
      for (const link of await doc.select('#eps a.ep')) {
        if (await link.selectFirst('.side .mark.coin')) continue;
        chapters.push({ title: await text(link, '.tx b'), url: path + '/' + pathOf(link.absUrl('href')).split('/').pop() });
      }
      return {
        title: await text(doc, '.cm_main h1'), ...thumbnail(await doc.selectFirst('.cm_cover img')),
        desc: await text(doc, '.cm_main .cm_brief'), author: (await doc.select('.cm_main .cm_by a')).map(a => a.text()).join(', '),
        chapters: chapters.reverse(),
      };
    },
    async pages(path) {
      const doc = await document(path);
      const reader = await doc.selectFirst('.comic_chapter_box');
      if (reader?.attr('code') !== '0') throw Error('Locked chapter');
      const wrapped = reader.attr('data-k');
      let transform = coverTransform;
      if (wrapped) {
        const hex = await cadence.crypto.xorBytes({
          data: wrapped.padEnd(Math.ceil(wrapped.length / 4) * 4, '='), key: '00', keyEncoding: 'hex', outputEncoding: 'hex',
        });
        const key = await cadence.crypto.aesDecrypt({
          cipher: 'CBC', key: config.wrap, iv: hex.slice(0, 32), ivEncoding: 'hex',
          ciphertext: hex.slice(32), inputEncoding: 'hex', outputEncoding: 'hex',
        });
        if (key.length !== 32) throw Error('Invalid page key');
        transform = { ...coverTransform, key, keyEncoding: 'hex' };
      }
      return (await doc.select('#content > img[data-src]')).map(img => {
        const url = image(img);
        return encrypted(url) ? { url, imageTransform: transform } : url;
      });
    },
  };
}

export function creativecomic({ json, config }) {
  async function book(path) {
    const result = await json('https://api.creative-comic.tw/book' + path, undefined, { device: 'web_desktop', uuid: 'null' });
    return result.data;
  }
  async function page({ id }) {
    const { key: encoded } = await book('/chapter/image/' + id);
    const pair = await cadence.crypto.aesDecrypt({
      cipher: 'CBC', key: config.freeKey, keyEncoding: 'hex', iv: config.freeKey.slice(30, 62), ivEncoding: 'hex',
      ciphertext: encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '='),
    });
    if (!/^(?:[a-f\d]{32}|[a-f\d]{48}|[a-f\d]{64}):[a-f\d]{32}$/i.test(pair)) throw Error('Invalid page key');
    const [key, iv] = pair.split(':');
    return {
      url: 'https://storage.googleapis.com/ccc-www/fs/chapter_content/encrypt/' + id + '/2',
      imageTransform: { type: 'aesDecrypt', cipher: 'CBC', padding: 'pkcs7', key, keyEncoding: 'hex', iv, ivEncoding: 'hex', outputFormat: 'dataUri' },
    };
  }
  return {
    async list(mode, page, keyword) {
      const search = mode === 'search';
      const size = search ? 12 : 24;
      const extra = search ? '&keyword=' + encodeURIComponent(keyword) + '&category=all' : '';
      const sort = mode === 'popular' ? 'like_count' : 'updated_at';
      const result = await book('?page=' + page + '&rows_per_page=' + size + extra + '&sort_by=' + sort + '&class=2');
      const rows = result.data.map(b => ({ title: b.name, url: '/book/' + b.id, cover: b.image1 }));
      return { rows, hasNextPage: result.total > page * size };
    },
    async detail(path) {
      const id = encodeURIComponent(path.split('/')[2]);
      const data = await book('/' + id + '/info');
      const { chapters } = await book('/' + id + '/chapter');
      return {
        title: data.name, cover: data.image1, desc: data.description, author: data.author.map(a => a.name).join(', '),
        chapters: chapters.map(c => {
          const free = c.is_free === 1 || c.sales_plan === 0;
          return { title: (free ? '' : '🔒 ') + c.vol_name + ' ' + c.name, url: (free ? '/chapter/' : '/locked/') + c.id };
        }).reverse(),
      };
    },
    async pages(path) {
      if (!path.startsWith('/chapter/')) throw Error('Locked chapter');
      const { chapter } = await book('/chapter/' + encodeURIComponent(path.split('/')[2]));
      const pages = [];
      for (let i = 0; i < chapter.proportion.length; i += 6) {
        pages.push(...await Promise.all(chapter.proportion.slice(i, i + 6).map(page)));
      }
      return pages;
    },
  };
}
