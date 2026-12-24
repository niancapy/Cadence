export function manhuagui({ base, html, cards, text, image }) {
  async function options() {
    return await cadence.storage.get('showR18Default') === true ? { Cookie: 'isAdult=1' } : {};
  }
  return {
    async list(mode, page, keyword) {
      const route = keyword ? '/s/' + encodeURIComponent(keyword) : '/list/' + (mode === 'latest' ? 'update' : 'view');
      return cards(await html(route + '_p' + page + '.html', undefined, await options()), keyword ? 'search' : 'popular');
    },
    async detail(path) {
      const headers = await options();
      const doc = await html(path, undefined, headers);
      const hidden = await doc.selectFirst('#__VIEWSTATE');
      if (hidden && !headers.Cookie) throw Error('Restricted chapter list');
      const list = hidden ? await cadence.html.parse(lzDecompressBase64(hidden.attr('value')), base + path) : doc;
      const chapters = [];
      for (const section of await list.select('[id^=chapter-list-]')) {
        for (const group of (await section.select('ul')).reverse()) {
          for (const link of await group.select('li > a.status0')) {
            const title = link.attr('title') || (await link.selectFirst('span')).ownText();
            chapters.push({ title, url: link.attr('href') });
          }
        }
      }
      return { title: await text(doc, 'div.book-title > h1:nth-child(1)'), cover: image(await doc.selectFirst('p.hcover > img')),
        desc: await text(doc, 'div#intro-all'), chapters };
    },
    async pages(path) {
      const headers = await options();
      const doc = await html(path, undefined, headers);
      if (!headers.Cookie && await doc.selectFirst('#erroraudit_show')) throw Error('Restricted chapter');
      const reader = (await doc.select('script')).find(node => node.data().includes('function(p,a,c,k,e,'));
      if (!reader) throw Error('Missing reader data');
      const packed = reader.data().replace(/['"]([0-9A-Za-z+/=]+)['"]\[['"][^'"]*['"]\]\(['"][^'"]*['"]\)/g,
        (_, data) => "'" + lzDecompressBase64(data) + "'.split('|')");
      const script = unpackPackedJs(packed.replace(/\\'/g, '-'));
      const data = JSON.parse(script.slice(script.indexOf('{'), script.lastIndexOf('}') + 1));
      const query = data.sl ? '?e=' + data.sl.e + '&m=' + data.sl.m : '';
      return data.files.map(file => 'https://i.hamreus.com' + data.path + file + query);
    },
  };
}

export function kuaikanmanhua({ html, json }) {
  async function nuxt(doc) {
    const script = (await doc.select('script')).find(node => node.data().includes('__NUXT__'));
    return parseNuxtIife(script.data()).data[0];
  }
  const card = row => ({ url: '/web/topic/' + row.id, title: row.title, cover: row.vertical_image_url });
  return {
    async list(mode, page, keyword) {
      if (keyword) {
        const { data } = await json('https://api.kkmh.com/v1/search/topic?q=' + encodeURIComponent(keyword) + '&since=' + (page - 1) * 10 + '&size=10');
        return { rows: (data?.hit ?? []).map(card), hasNextPage: data?.since >= 0 };
      }
      const doc = await html('/tag/0?region=1&pays=0&state=0&sort=' + (mode === 'latest' ? 3 : 2) + '&page=' + page);
      const pages = await doc.select('ul.pagination li');
      const last = pages[pages.length - 2];
      const link = last && await last.selectFirst('a');
      const active = node => node.attr('class').split(/\s+/).includes('active');
      return { rows: ((await nuxt(doc))?.dataList ?? []).map(card), hasNextPage: !!link && !active(last) && !active(link) };
    },
    async detail(path) {
      const { topicInfo, comicList } = await nuxt(await html(path));
      const chapters = comicList.reverse().map(ch => ({ title: ch.title, url: '/web/comic/' + ch.id, updated_at_ms: ch.created_at }));
      return { title: topicInfo.title, cover: topicInfo.vertical_image_url, desc: topicInfo.description, author: topicInfo.user.nickname, chapters };
    },
    async pages(path) {
      const payload = await nuxt(await html(path.replace('/web/comic/', '/webs/comic-next/')));
      return payload.res.data.comic_info.comic_images.map(page => page.url1280 ?? page.url);
    },
  };
}

export function mangabz({ base, html, request, cards, image, text, pathOf }) {
  const mirror = base.includes('xmanhua.com') ? 'xmanhua' : base.includes('yymanhua.com') ? 'yymanhua' : 'mangabz';
  const headers = { Cookie: mirror + '_lang=2' };
  async function chapters(doc) {
    return (await doc.select('#chapterlistload > a')).map(link => ({ title: link.text(), url: pathOf(link.attr('href')) }));
  }
  return {
    async list(mode, page, keyword) {
      const path = keyword ? '/search?title=' + encodeURIComponent(keyword) + '&page=' + page
        : '/manga-list-' + (mode === 'latest' ? '0-0-2-' : '') + 'p' + page + '/';
      const doc = await html(path, undefined, headers);
      const { rows } = await cards(doc, mode);
      const links = await doc.select('.page-pagination a');
      return { rows, hasNextPage: links.at(-1)?.text() === '>' };
    },
    async detail(path) {
      const doc = await html(path, undefined, headers);
      return { title: (await doc.selectFirst('.detail-info-title')).ownText(), cover: image(await doc.selectFirst('.detail-info-cover')),
        desc: await text(doc, '.detail-info-content'), chapters: await chapters(doc) };
    },
    async pages(path, comic) {
      const cid = path.match(/^\/m(\d+)\/$/)[1];
      // Page counts can change and must not form part of the shared chapter ID.
      const list = await chapters(await html(comic, undefined, headers));
      const chapter = list.find(row => row.url === path);
      const count = Number(chapter.title.match(/（\s*(\d+)\s*P\s*）/)[1]);
      if (count > 10000) throw Error('Invalid page count');
      const urls = [];
      while (urls.length < count) {
        const url = '/m' + cid + '/chapterimage.ashx?cid=' + cid + '&page=' + (urls.length + 1);
        const script = unpackPackedJs((await request(url, undefined, headers)).body);
        const prefix = JSON.parse(script.match(/pix\s*=\s*("(?:\\.|[^"\\])*")/)[1]);
        const paths = JSON.parse(script.match(/\[\s*"[^\]]*\]/)[0]);
        for (const file of paths) urls.push(prefix + file);
      }
      return urls.slice(0, count);
    },
  };
}

export function wnacg({ html, request, text }) {
  const imageUrl = url => url && 'https://' + url.replace(/^(?:https?:)?\/+/i, '');
  return {
    async list(mode, page, keyword) {
      const path = keyword.trim() ? '/search/index.php?s=create_time_DESC&q=' + encodeURIComponent(keyword) + '&p=' + page
        : mode === 'latest' ? '/albums-index-page-' + page + '.html' : '/albums-favorite_ranking-page-' + page + '-type-week.html';
      const doc = await html(path);
      const rows = [];
      for (const item of await doc.select('.gallary_item')) {
        const link = await item.selectFirst('.title > a');
        rows.push({ title: link.text(), url: link.attr('href'), cover: imageUrl((await item.selectFirst('img'))?.attr('src')) });
      }
      return { rows, hasNextPage: !!await doc.selectFirst('span.thispage + a') };
    },
    async detail(path) {
      const doc = await html(path);
      const aid = path.match(/photos-index-aid-(\d+)/)[1];
      const title = await text(doc, 'h2');
      const cover = imageUrl((await doc.selectFirst('div.uwthumb img'))?.attr('src'));
      const author = await text(doc, 'div.uwuinfo p');
      const desc = (await text(doc, 'div.uwconn p:contains(簡介：)')).replace(/^簡介：/, '');
      const category = (await text(doc, 'div.uwconn label:contains(分類：)')).replace(/^分類：/, '');
      const tags = [category, ...(await doc.select('div.addtags a.tagshow')).map(link => link.text())];
      let last = 1;
      for (const link of await doc.select('div.f_left.paginator a[href]')) {
        const page = link.attr('href').match(/photos-index-aid-\d+-page-(\d+)\.html/);
        if (page) last = Math.max(last, Number(page[1]));
      }
      const chaptersOf = async group => (await group.select('div.sr_compact a.tagshow[data-chid]')).map(link => ({
        title: link.text(), url: '/photos-index-aid-' + link.attr('data-chid') + '.html',
      }));
      const chapters = await chaptersOf(doc);
      for (let page = 2; page <= last; page++) {
        const group = await html('/photos-index-aid-' + aid + '-page-' + page + '.html');
        chapters.push(...await chaptersOf(group));
      }
      if (!chapters.length) chapters.push({ title: 'Ch. 1', url: path });
      chapters.reverse();
      return { title, cover, author, desc, tags, chapters };
    },
    async pages(path) {
      const { body } = await request(path.replace('-index-', '-gallery-'));
      return Array.from(body.matchAll(/\/\/[^\s"'\\]+\.(?:jpeg|jpg|png|webp|gif)(?:\?[^\s"'\\]*)?/gi), match => imageUrl(match[0]));
    },
  };
}

export function manben({ base, html, json, readerPages, image, text }) {
  return {
    async list(mode, page, keyword) {
      const search = !!keyword.trim();
      const params = search ? { t: '7', pageindex: String(page), title: keyword.trim(), f: '0' }
        : { t: '2', pageindex: String(page), sc: '1', tsort: mode === 'latest' ? '2' : '4',
          tagid: '0', tst: '0', tarea: '0', tgroup: '0', tnm: '' };
      const data = await json(search ? '/pagerdata.ashx' : '/mh-list/pagerdata.ashx', params, {
        'X-Requested-With': 'XMLHttpRequest', Referer: base + (search ? '/search' : '/mh-list/'),
      });
      return { rows: data.map(book => ({ title: book.Title, url: book.Url, cover: book.BigPic })), hasNextPage: data.length >= 10 };
    },
    async detail(path) {
      const doc = await html(path);
      const chapters = [];
      for (const group of await doc.select('div.chapter.swiper-slide')) {
        for (const link of (await group.select('ul.chapterList > li > a')).reverse()) {
          chapters.push({ title: link.text(), url: link.attr('href') });
        }
      }
      return { title: await text(doc, 'div.detailTop p.title'), cover: image(await doc.selectFirst('div.detailTop img.cover')),
        desc: await text(doc, 'div.detailContent > p'), chapters };
    },
    async pages(path) {
      const doc = await html(path);
      const reader = (await doc.select('script')).find(node => node.data().includes('newImgs'));
      if (!reader) throw Error('Missing reader data');
      const script = unpackPackedJs(reader.data());
      const urls = JSON.parse(script.match(/newImgs\s*=\s*(\[[^;]*\])/)[1]);
      return readerPages(urls, () => ({ Referer: base + path }));
    },
  };
}

export function mh1234({ html, cards, request, images, image, text, pathOf }) {
  return {
    async list(mode, page, keyword) {
      const path = keyword.trim() ? '/search/' + encodeURIComponent(keyword) : '/category/order/' + (mode === 'latest' ? 'addtime' : 'hits');
      return cards(await html(path + (page > 1 ? '/page/' + page : '')), mode);
    },
    async detail(path) {
      const doc = await html(path);
      const chapters = (await doc.select('.mint-chapter-grid a')).filter(a => !a.ownText().includes('APP'))
        .map(a => ({ title: a.ownText(), url: a.attr('href') }));
      return { title: await text(doc, '#mintWorkTitle'), cover: image(await doc.selectFirst('meta[property="og:image"], .mint-work-cover img')),
        desc: await text(doc, '#mintIntroPanel > div'), author: (await text(doc, '.mint-work-info p')).replace(/ 著$/, ''), chapters };
    },
    async pages(path) {
      const response = await request(path);
      const replace = response.body.slice(0, 10240).match(/replace\(["'](https:\/\/[^"']+)["']/);
      const doc = replace ? await html(pathOf(replace[1])) : await cadence.html.parse(response.body, response.url);
      return images(doc);
    },
  };
}

export function mh160({ base, html, request, details, image }) {
  const mobile = base.replace('www.', 'm.');
  return {
    async list(mode, page, keyword) {
      const query = keyword.trim();
      const path = query ? '/statics/searchelxt1e1.aspx?key=' + encodeURIComponent(query) + '&page=' + page
        : mobile + '/kanmanhua/zaixian_' + (mode === 'latest' ? 'recent' : 'hit') + '.html';
      const doc = await html(path);
      const rows = [];
      for (const item of await doc.select(query ? 'ul.mh-search-list > li' : '.itemBox')) {
        const link = await item.selectFirst(query ? '.mh-works-title h4 a' : '.itemTxt a.title');
        if (!link) continue;
        const url = link.absUrl('href');
        const cover = image(await item.selectFirst(query ? '.mh-nlook-w img' : '.itemImg img'));
        rows.push({ url: url.startsWith(mobile + '/') ? url.slice(mobile.length) : url, title: link.text(), cover });
      }
      return { rows, hasNextPage: false };
    },
    async detail(path) {
      return details(await html(path), path);
    },
    async pages(path) {
      const { body } = await request(path);
      const encoded = body.match(/qTcms_S_m_murl_e\s*=\s*"([^"]+)"/)[1];
      const decoded = await cadence.crypto.base64Decode(encoded);
      if (/\+https?:\/\//.test(decoded)) throw Error('Unavailable chapter');
      const id = Number(body.match(/qTcms_S_p_id\s*=\s*"(\d+)"/)?.[1] ?? 0);
      const hosts = ['5er', '789-5', '7fr', 'wt', 'wx'];
      const host = 'https://mhpic' + (id > 542724 ? hosts[id % hosts.length] : '6') + '.tgmhfc.uk';
      return decoded.split('$qingtiandy$').filter(file => file.trim()).map(file => {
        if (/^https?:\/\//.test(file)) return file;
        if (file.startsWith('/')) return host + file.split('/').map(encodeURIComponent).join('/');
        return base + '/statics/pic/?p=' + encodeURIComponent(file).replace(/%20/g, '+');
      });
    },
  };
}

export function baozimhorg({ html, json, image }) {
  const api = 'https://api-get-v3.mgsearcher.com/api/';
  function decode(input) {
    const size = input.length - 10;
    const a = Math.floor(size / 3);
    const b = Math.floor((size - a) / 2);
    const body = input.slice(3, -2);
    const end = body.length - a;
    if (size < 1 || !/^J7r[\w-]+nQ$/.test(input) || !body.startsWith('kD', b) || !body.startsWith('W4s', end - 3)) {
      throw Error('Invalid GoDa image data');
    }
    const order = body.slice(end) + body.slice(0, b) + body.slice(b + 2, end - 3);
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    const custom = '_-9876543210abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    let result = '';
    for (let i = 0; i < order.length; i += 7) {
      const chunk = order.slice(i, i + 7);
      for (const char of i % 14 ? chunk.split('').reverse() : chunk) result += alphabet[custom.indexOf(char)];
    }
    return cadence.crypto.base64UrlDecode(result);
  }
  return {
    async list(mode, page, keyword) {
      const path = keyword ? '/s/' + encodeURIComponent(keyword) + '?page=' + page : (mode === 'latest' ? '/newss/page/' : '/hots/page/') + page;
      const doc = await html(path);
      const rows = [];
      for (const link of await doc.select('.container > .cardlist .pb-2 a')) {
        const src = (await link.selectFirst('img')).attr('src');
        const encoded = src.match(/[?&]url=([^&]+)/);
        rows.push({ url: link.attr('href').replace(/\/$/, ''), title: (await link.selectFirst('h3')).ownText(),
          cover: encoded ? decodeURIComponent(encoded[1]) : src });
      }
      return { rows, hasNextPage: !!await doc.selectFirst('a[aria-label="下一頁"] button') };
    },
    async detail(path) {
      const doc = await html(path);
      const mid = (await doc.selectFirst('#mangachapters')).attr('data-mid');
      const { data } = await json(api + 'manga/get?mid=' + encodeURIComponent(mid) + '&mode=all');
      const chapters = data.chapters.reverse().map(ch => ({ url: '/chapter/' + data.id + '/' + ch.id, title: ch.attributes.title }));
      return { title: (await doc.selectFirst('main h1')).ownText(), cover: image(await doc.selectFirst('main img.object-cover')), chapters };
    },
    async pages(path) {
      const [, mid, cid] = path.match(/^\/chapter\/(\d+)\/(\d+)$/);
      const { data } = await json(api + 'v2/chapter/getinfo?m=' + mid + '&c=' + cid);
      const images = JSON.parse(await decode(data.info.images.images));
      return images.sort((a, b) => a.order - b.order).map(item => 'https://c-nd2-1.6wm.top' + item.url);
    },
  };
}
