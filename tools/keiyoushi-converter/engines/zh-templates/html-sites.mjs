import { render } from '../runtime.mjs';

// Serialize the same host and codecs as the converter into standalone handwritten modules.
export function htmlSource(metadata, template, config, customize) {
  const slug = metadata.id.split('.').at(-1);
  const manifest = { schemaVersion: 2, mediaType: 'comic', lang: 'zh', nsfw: false,
    contentWarning: 'safe', version: '1.7.0',
    iconUrl: 'https://cdn.jsdelivr.net/gh/keiyoushi/extensions-source@main/src/zh/' + slug + '/res/mipmap-xxxhdpi/ic_launcher.png',
    ...metadata };
  const adapter = {
    toString: () => `host => {
      const readerPages = (urls, headers) => urls.map((url, i) => ({ url, httpHeaders: headers(i) }));
      const create = ${template.create ?? '() => ({})'};
      const options = { ...host, readerPages };
      return ${customize ? '(' + customize + ')(options, create)' : 'create(options)'};
    }`,
  };
  const script = render(manifest, {
    ...template, adapter, config: { popular: true, latest: true, ...template.config, ...config },
  });
  return { manifest, install: { toString: () => 'function install() {\n' + script + '\n}' } };
}

export function manhuagui({ base, html, cards, text, image }) {
  async function options() {
    return await (cadence.prefs ?? cadence.storage).get('showR18Default') === true ? { Cookie: 'isAdult=1' } : {};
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

export function bh3({ html, json, text, image, images }) {
  return {
    async list(mode, page, keyword) {
      const doc = await html('/book');
      const rows = [];
      for (const item of await doc.select('a[href*=book]')) {
        const title = await text(item, 'div.container-title');
        if (mode === 'search' && !title.toLowerCase().includes(keyword.trim().toLowerCase())) continue;
        const id = (await item.selectFirst('div.container')).attr('id');
        rows.push({ title, url: '/book/' + id, cover: image(await item.selectFirst('img')) });
      }
      return { rows, hasNextPage: false };
    },
    async detail(path) {
      const doc = await html(path);
      const chapters = await json(path + '/get_chapter', undefined, { 'X-Requested-With': 'XMLHttpRequest' });
      return {
        title: await text(doc, 'div.title'), desc: await text(doc, 'div.detail_info1'),
        cover: image(await doc.selectFirst('img.cover')),
        chapters: chapters.map(c => ({ title: c.title, url: '/book/' + c.bookid + '/' + c.chapterid })),
      };
    },
    async pages(path) { return images(await html(path)); },
  };
}

export function mycomic({ html, text, image, attr, images }) {
  return {
    async list(mode, page, keyword) {
      const query = mode === 'search' ? 'q=' + encodeURIComponent(keyword) : 'sort=' + (mode === 'popular' ? '-views' : '-update');
      const doc = await html('/comics?' + query + (page > 1 ? '&page=' + page : ''));
      const rows = [];
      for (const item of await doc.select('div.grid > div.group')) {
        const img = await item.selectFirst('img');
        rows.push({ url: attr(await item.selectFirst('a'), 'href'), title: img.attr('alt'), cover: image(img) });
      }
      return { rows, hasNextPage: !!await doc.selectFirst('nav[role=navigation] a[rel=next]') };
    },
    async detail(path) {
      const doc = await html(path);
      const card = await doc.selectFirst('div[data-flux-card]');
      const chapters = [];
      for (const node of await doc.select('div[data-flux-card] + div div[x-data]')) {
        const data = node.attr('x-data').match(/\bchapters\s*:\s*(\[(?:[^\]"\\]|"(?:\\.|[^"\\])*")*\])/);
        if (!data) continue;
        for (const c of JSON.parse(data[1])) chapters.push({ title: c.title, url: '/chapters/' + c.id });
      }
      return {
        title: await text(card, 'div[data-flux-heading]'), cover: image(await card.selectFirst('img.object-cover')),
        author: await text(card, 'div[data-flux-badge] + div :first-child a'),
        desc: await text(card, 'div[x-show=show]') || await text(doc, 'meta[name=description]'), chapters,
      };
    },
    async pages(path) { return images(await html(path)); },
  };
}

export function hanime1({ html, text, attr, absolute, pathOf }) {
  const src = img => img?.attr('data-srcset').split(',')[0].trim().split(/\s/)[0];
  async function entries(doc, selector) {
    const rows = [];
    for (const node of await doc.select(selector + ' div.comic-rows-videos-div')) {
      rows.push({
        title: await text(node, 'div.comic-rows-videos-title'),
        url: attr(await node.selectFirst('a'), 'href'), cover: src(await node.selectFirst('img')),
      });
    }
    return rows;
  }
  return {
    async list(mode, page, keyword) {
      const route = { popular: '', latest: '?page=' + page, search: '/search?query=' + encodeURIComponent(keyword) + '&page=' + page };
      const doc = await html('/comics' + route[mode]);
      const selector = mode === 'search' ? 'div#comics-search-tag-top-row + div'
        : 'h3:containsOwn(' + (mode === 'popular' ? '發燒漫畫' : '最新上傳') + ') ~';
      return { rows: await entries(doc, selector), hasNextPage: mode !== 'popular' && !!await doc.selectFirst('ul.pagination a[rel=next]') };
    },
    async detail(path) {
      const doc = await html(path);
      const related = await entries(doc, 'h3:containsOwn(相關集數列表) ~');
      const chapters = related.map(row => ({ title: row.title, url: row.url + '/1' }));
      if (!chapters.length) chapters.push({ title: '單章節', url: path + '/1' });
      return {
        title: await text(doc, 'h3.title.comics-metadata-top-row'),
        cover: src(await doc.selectFirst('div.col-md-4 img')), chapters,
      };
    },
    async pages(path) {
      const doc = await html(path);
      const current = await doc.selectFirst('img#current-page-image');
      const prefix = current.attr('data-prefix');
      const ext = current.attr('data-extension');
      const count = Number((await doc.selectFirst('.comic-show-content-nav')).attr('data-pages'));
      if (!prefix || !Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid gallery');
      const gallery = path.slice(0, path.lastIndexOf('/'));
      const detail = await html(gallery);
      const extensions = new Map();
      for (const link of await detail.select('a[href]')) {
        if (!link.absUrl('href').startsWith(absolute(gallery) + '/')) continue;
        const preview = src(await link.selectFirst('img[data-srcset]'));
        if (preview) extensions.set(pathOf(link.attr('href')).split('/').pop(), preview.split('?')[0].split('.').pop());
      }
      return Array.from({ length: count }, (_, i) => prefix + (i + 1) + '.' + (extensions.get(String(i + 1)) || ext));
    },
  };
}

export function ikmmh({ html, request, json, cards, text, image, absolute }) {
  return {
    async list(mode, page, keyword) {
      const path = { popular: '/booklists/9/' + encodeURIComponent('全部') + '/3/' + page + '.html',
        latest: '/update/' + page + '.html', search: '/search?searchkey=' + encodeURIComponent(keyword) };
      const { rows } = await cards(await html(path[mode]), mode);
      return { rows, hasNextPage: mode === 'latest' ? page < 7 : mode === 'popular' && rows.length === 48 };
    },
    async detail(path) {
      const doc = await html(path);
      const route = '/api/comic/zyz/chapters?ph=1&tempid=3&zpid=' + encodeURIComponent(path.split('/')[2]) + '&page=0&line=48&orderby=desc';
      const result = JSON.parse((await request(route)).body.replaceAll('\\,', ','));
      return {
        title: await text(doc, 'meta[property="og:title"]'), cover: image(await doc.selectFirst('meta[property="og:image"]')),
        author: (await text(doc, 'meta[property="og:novel:author"]')).replaceAll('\\,', ','),
        desc: await text(doc, '#js_desc_content'), chapters: result.length.map(c => ({ title: c.name, url: c.url })),
      };
    },
    async pages(path) {
      const [, , aid, file] = path.split('/');
      const ctok = (await request(path)).headers['x-mk-ctok'];
      if (!ctok) throw Error('Missing chapter token');
      const urls = [];
      for (;;) {
        const body = { id: file.split('.')[0], aid, offset: String(urls.length), limit: '10', ctok };
        const { data } = await json('/api/comic/read/pics', body, { Referer: absolute(path), 'X-Requested-With': 'XMLHttpRequest' });
        if (!data.pic.length || !Number.isInteger(data.total) || data.total > 10000) throw Error('Invalid page batch');
        urls.push(...data.pic.map(item => item.pic));
        if (urls.length >= data.total) return urls;
      }
    },
  };
}

export function xsnvshen({ html, text, image, attr, absolute, readerPages }) {
  return {
    async list(mode, page, keyword) {
      const search = mode === 'search';
      const route = search ? '/search?w=' + encodeURIComponent(keyword.trim())
        : (mode === 'latest' ? '/album/new/' : '/album/') + (page > 1 ? '?p=' + page : '');
      const doc = await html(route);
      const rows = [];
      for (const item of await doc.select(search ? 'ul.list_3c li' : 'ul.list > li:not([aria-hidden]) > a')) {
        const a = search ? await item.selectFirst('.titlebox a') : item;
        const url = a?.attr('href');
        if (!/^\/album\/\d+$/.test(url)) continue;
        rows.push({ url, title: search ? a.text() : await text(a, '.txtbts3'),
          cover: image(await item.selectFirst(search ? '.picbox img' : 'img')) });
      }
      const options = await doc.select('#touch_page option');
      const selected = options.findIndex(node => node.hasAttr('selected'));
      return { rows, hasNextPage: !search && selected >= 0 && selected < options.length - 1 };
    },
    async detail(path) {
      const doc = await html(path);
      const photo = attr(await doc.selectFirst('#arcbox img[datafull]'), 'datafull');
      return {
        title: await text(doc, '.titlebox h1'), author: await text(doc, '.position a[href^="/girl/"]'),
        cover: photo.replace(/^(https?:\/\/[^/]+)(\/.*)\/[^/]*$/, '$1/thumb_205x308$2/cover.jpg'),
        chapters: [{ url: path, title: '图集' }],
      };
    },
    async pages(path) {
      const urls = [], refs = [];
      let total = 1;
      for (let p = 1; p <= total; p++) {
        const url = absolute(path + (p > 1 ? '?p=' + p : ''));
        const doc = await html(url);
        if (p === 1) total = (await doc.select('#touch_page option')).length || 1;
        for (const img of await doc.select('#arcbox img[datafull]')) {
          urls.push(attr(img, 'datafull'));
          refs.push(url);
        }
      }
      return readerPages(urls, i => ({ Referer: refs[i] }));
    },
  };
}

export function jcomic({ html, cards, text, image, chapters }) {
  return {
    async list(mode, page, keyword) {
      const route = mode === 'search' ? '/search/' + encodeURIComponent(keyword)
        : '/cat/' + encodeURIComponent(mode === 'popular' ? '隨機' : '最近更新');
      const result = await cards(await html(route + '/' + page), mode);
      for (const row of result.rows) row.title = row.title.replace(/\(\d+\)/g, '').trim();
      return result;
    },
    async detail(path) {
      const doc = await html(path.replace('/page', '/eps'));
      const title = (await text(doc, 'meta[property="og:title"], .comic-title, h1, title')).replace(/\(\d+\)/g, '').trim();
      return {
        title, cover: image(await doc.selectFirst('.col-md-6:nth-child(1) img')),
        chapters: path.includes('/page') ? [{ title, url: path }] : (await chapters(doc)).reverse(),
      };
    },
    async pages(path) {
      const doc = await html(path);
      return Promise.all((await doc.select('.comic-thumb')).map(img => {
        const data = img.attr('data-locked');
        if (!data) return image(img);
        const encoded = data.replace(/^JCOMIC_TRAP_/, '').split('').reverse().join('');
        return cadence.crypto.base64Decode(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, '='));
      }));
    },
  };
}

export function toptoon({ html, json, request, text, image, images, attr }) {
  return {
    async list(mode, page, keyword) {
      const ranked = mode === 'popular';
      const { body } = await request(ranked ? '/ranking' : '/search');
      const url = body.match(/jsonFileUrl\s*[:=]\s*\[?\s*["']([^"']+)/)[1].replaceAll('\\/', '/');
      const index = await json(url);
      const adult = await cadence.storage.get('showR18Default') === true;
      const entries = ranked ? (adult ? index.adult : index.normal || index.general) : Object.values(index);
      if (!Array.isArray(entries)) throw Error('Missing ranking');
      if (mode === 'latest') entries.sort((a, b) => String(b.lastUpdated?.pubDate || '').localeCompare(a.lastUpdated?.pubDate || ''));
      const rows = [];
      for (const item of entries) {
        const { meta, thumbnail } = item;
        if (!adult && (item.adult || meta.adult || meta.isAdult)) continue;
        if (mode === 'search' && ![meta.title, meta.author?.authorString].some(s => s?.toLowerCase().includes(keyword.toLowerCase()))) continue;
        const src = [thumbnail.standard].flat()[0];
        rows.push({ url: '/comic/epList/' + item.id, title: meta.title,
          cover: /^https?:\/\//.test(src) ? src : 'https://tw-contents-image.toptoon.net/' + src.replace(/^\//, '') });
      }
      return { rows, hasNextPage: false };
    },
    async detail(path) {
      const doc = await html(path);
      const chapters = [];
      for (const ep of await doc.select('section.episode_area ul.list_area li.episodeBox')) {
        const locked = await ep.selectFirst('button.coin, button.gift, button.waitFree');
        const title = await text(ep, 'div.title') + ' ' + await text(ep, 'div.subTitle');
        chapters.push({ url: attr(await ep.selectFirst('a'), 'href'), title: (locked ? '🔒 ' : '') + title });
      }
      return {
        title: await text(doc, 'section.infoContent div.title'), cover: image(await doc.selectFirst('div.comicThumb img')),
        desc: await text(doc, 'div.comic_story div.desc'), author: (await text(doc, 'section.infoContent div.etc')).split('|')[0],
        chapters,
      };
    },
    async pages(path) { return images(await html(path)); },
  };
}

export function acgn({ base, html, request, cards, details, images }) {
  const cx = '008124722090293425135:k7bx4juliog';
  const cse = 'https://cse.google.com/cse';
  const encode = encodeURIComponent;
  const cursors = new Map();
  return {
    async list(mode, page, keyword) {
      if (mode !== 'search' || !keyword.trim()) return { ...await cards(await html(base), mode), hasNextPage: false };
      const ref = base + '/searchcse?q=' + encode(keyword);
      const script = async url => (await request(url, undefined, { Referer: ref })).body;
      const config = await script(cse + '.js?cx=' + encode(cx));
      const version = config.match(/"cselibVersion":\s*"([^"]+)"/)[1];
      const token = config.match(/"cse_token":\s*"([^"]+)"/)[1];
      const exp = JSON.parse(config.match(/"exp":\s*(\[[^\]]*])/)[1]).join(',');
      let start = cursors.get(ref + ':' + page) ?? (page - 1) * 20;
      for (;;) {
        const url = cse + '/element/v1?rsz=filtered_cse&num=20&hl=zh-TW&source=gcsc' + (start ? '&start=' + start : '')
          + '&cselibv=' + encode(version) + '&cx=' + encode(cx) + '&q=' + encode(keyword) + '&cse_tok=' + encode(token)
          + '&sort=&exp=' + encode(exp) + '&callback=google.search.cse.api1&rurl=' + encode(ref);
        const payload = (await script(url)).match(/google\.search\.cse\.api1\(([\s\S]*)\)\s*;?\s*$/);
        if (!payload) throw Error('Invalid search response');
        const result = JSON.parse(payload[1]);
        if (result.error) throw Error('Search refused');
        const rows = [];
        for (const item of result.results || []) {
          const meta = item.richSnippet?.metatags;
          if (!item.unescapedUrl.startsWith(base + '/manhua-') || !meta?.ogTitle) continue;
          rows.push({ url: item.unescapedUrl, title: meta.ogTitle.match(/《(.*?)》/)?.[1] || meta.ogTitle, cover: meta.ogImage });
        }
        const next = result.cursor?.pages.map(p => Number(p.start)).find(n => n > start);
        if (rows.length || !next) {
          if (next) cursors.set(ref + ':' + (page + 1), next);
          return { rows, hasNextPage: !!next };
        }
        start = next;
      }
    },
    async detail(path) {
      const result = await details(await html(path), path);
      result.chapters.sort((a, b) => Number(b.url.match(/view-(\d+)/)[1]) - Number(a.url.match(/view-(\d+)/)[1]));
      return result;
    },
    async pages(path) { return images(await html(path)); },
  };
}
