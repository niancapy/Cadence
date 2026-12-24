import { readFileSync } from 'node:fs';
import { literal } from '../../lib/source-scanner.mjs';
import { copyComics, encryptedParams } from './crypto-sites.mjs';
import { zaimanhua, komiic, iqiyi, kanman, hcomic, terrahistoricus } from './api-sites.mjs';
import { manhuagui, kuaikanmanhua, mangabz, wnacg, manben, mh1234, mh160, baozimhorg } from './html-sites.mjs';

const definitions = JSON.parse(readFileSync(new URL('../../../../shared/protocol/protocol.v1.json', import.meta.url))).$defs;
const unsafeText = ['SafeText', 'DisplayText', 'PlainText'].map(name => definitions[name].not.pattern);
const desktop = version => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/' + version + '.0.0.0 Safari/537.36';

export const zhTemplates = Object.freeze({
  kaobeimanhua: { create: copyComics, config: { api: 'https://api.copy4000.com/api/v3/', desktop: desktop(140) } },
  relamanhua: { create: copyComics, config: { api: 'https://api.manga2026.xyz/api/v3/' } },
  manwame: { create: encryptedParams, constant: 'PARAMS_KEY', config: {
    title: '.comic-profile h1', cover: '.comic-profile .profile-cover img', desc: '.intro-text', chapters: '[data-chapter-list] a',
  } },
  rumanhuaunoriginal: { create: encryptedParams, constant: 'KEY', config: {
    items: 'ul.rankList > li', link: 'a', listTitle: '.title', title: '.detailTop .info .title',
    cover: '.detailTop img.cover', desc: '.detailContent > p', chapters: 'ul.chapterList a',
  } },
  manhuagui: { create: manhuagui, codecs: ['lzDecompressBase64', 'unpackPackedJs'], config: {
    headers: { 'User-Agent': desktop(140), 'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7' },
    items: 'ul#contList > li', link: 'a.bcover', searchSelector: 'div.book-result > ul > li',
    searchLink: 'div.book-detail dl > dt > a', next: 'span.current + a',
  } },
  zaimanhua: { create: zaimanhua },
  komiic: { create: komiic },
  kuaikanmanhua: { create: kuaikanmanhua, codecs: ['parseNuxtIife'] },
  mangabz: { create: mangabz, codecs: ['unpackPackedJs'], config: {
    headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:143.0) Gecko/20100101 Firefox/143.0' },
    items: '.mh-list > *', link: 'a', listTitle: 'h2',
  } },
  wnacg: { create: wnacg, config: { headers: { 'User-Agent': desktop(156) } } },
  iqiyi: { create: iqiyi, constant: 'API_KEY' },
  kanman: { create: kanman, config: {
    title: 'div.description h1.title', cover: 'meta[property="og:image"]', desc: 'div.mhjj .desc-box .content',
    author: 'meta[property="og:novel:author"]', chapters: '#j_chapter_list > li.item:not(.lock)',
    chapterLink: 'a', chapterName: 'p.name',
  } },
  baozimhorg: { create: baozimhorg },
  manben: { create: manben, codecs: ['unpackPackedJs'] },
  mh1234: { create: mh1234, config: {
    items: '.comic-card', link: 'a.comic-card__link', listTitle: '.comic-card__title', listCover: 'img.comic-card__image',
    next: '.pagination-wrapper a:contains(下一页), .pagination-wrapper a:contains(>)',
    pages: 'img.reader-image', pageAttr: 'data-src',
  } },
  mh160: { create: mh160, config: {
    title: '.mh-date-info-name h4 a, .txtItme.h1', cover: '.mh-date-bgpic img, #Cover img',
    desc: '#workint, .detailContent p', author: '.works-info-tc .one em',
    chapters: 'ul[id^=mh-chapter-list-ol] li a, ul[id^=chapterList_ul] li a',
  } },
  hcomic: { create: hcomic },
  terrahistoricus: { create: terrahistoricus },
});

// render() serializes the adapter alone. Bundle the shared schema checks with just the selected site.
function install(host, create) {
  // The generic header scanner also sees headers from individual XHR calls.
  delete host.headers['X-Requested-With'];
  const invalid = host.config.unsafeText.map(pattern => new RegExp(pattern, 'u'));
  function plain(value) {
    const text = (value ?? '').replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim();
    return invalid.some(re => re.test(text)) ? '' : text;
  }
  function clean(row) {
    row.title = plain(row.title);
    if (!row.title) throw Error('Invalid title');
    if (!row.url || /[\x00-\x1f\x7f#]/.test(row.url)) throw Error('Invalid logical path');
  }
  // The renderer maps URLs to isolated page records. Attach local reader headers after URL validation.
  function readerPages(urls, headersFor) {
    return {
      length: urls.length,
      map(makePage) {
        return urls.map((url, index) => {
          const page = makePage(url, index);
          Object.assign(page.httpHeaders, headersFor(index));
          return page;
        });
      },
    };
  }
  const site = create({ ...host, readerPages });
  return {
    async list(mode, page, keyword) {
      const result = await site.list(mode, page, keyword);
      result.rows.forEach(clean);
      return result;
    },
    async detail(path) {
      const manga = await site.detail(path);
      manga.chapters.forEach(clean);
      return { ...manga, title: plain(manga.title), desc: plain(manga.desc), author: plain(manga.author) };
    },
    pages: site.pages,
  };
}

export function zhTemplate(site, source) {
  if (site.lang !== 'zh' || !/^zh(?:-|$)/i.test(source.lang) || !Object.hasOwn(zhTemplates, site.slug)) return null;
  if (site.problem) return null;
  const { create, codecs, config, constant } = zhTemplates[site.slug];
  const key = constant && literal(site.code ?? '', constant);
  if (constant && !key) return null;
  const adapter = host => install(host, create);
  adapter.toString = () => '(host => (' + install + ')(host, ' + create + '))';
  return { config: { popular: true, latest: true, unsafeText, ...config, key }, adapter, codecs, tier: 'zh-template' };
}

export function tryConvertZhTemplate({ site, source }) {
  return zhTemplate(site, source);
}
