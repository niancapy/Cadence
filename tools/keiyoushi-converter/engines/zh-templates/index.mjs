import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { literal } from '../../lib/source-scanner.mjs';
import { copyComics, encryptedParams, miaoqu } from './crypto-sites.mjs';
import { zaimanhua, komiic, iqiyi, kanman, hcomic, terrahistoricus,
  huakacomic, rehanman, utifa, xipimanhua, tongli } from './api-sites.mjs';
import { manhuagui, kuaikanmanhua, mangabz, wnacg, manben, mh1234, mh160, baozimhorg,
  bh3, mycomic, hanime1, xsnvshen, ikmmh, acgn, toptoon, jcomic } from './html-sites.mjs';
import { manwa, manwamanhua, boylove, roumanwu, kutoon, creativecomic } from './image-sites.mjs';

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
  manhuagui: { create: manhuagui, ownsHeaders: true, codecs: ['lzDecompressBase64', 'unpackPackedJs'], config: {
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
  huakacomic: { create: huakacomic, ownsHeaders: true },
  rehanman: { create: rehanman, ownsHeaders: true },
  utifa: { create: utifa, ownsHeaders: true },
  xipimanhua: { create: xipimanhua, ownsHeaders: true },
  tongli: { create: tongli, ownsHeaders: true, constant: 'API_KEY' },
  bh3: { create: bh3, ownsHeaders: true, config: { pages: 'img.lazy.comic_img', pageAttr: 'data-original' } },
  mycomic: { create: mycomic, ownsHeaders: true, config: { pages: 'img[x-ref]', pageAttr: 'data-src' } },
  hanime1: { create: hanime1, ownsHeaders: true },
  xsnvshen: { create: xsnvshen, ownsHeaders: true },
  ikmmh: { create: ikmmh, ownsHeaders: true, config: {
    items: 'li.item.comic-item', link: 'a', listTitle: 'p.title', listCover: 'img.img',
    headers: { 'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36' },
  } },
  acgn: { create: acgn, ownsHeaders: true, config: {
    items: '.tabs-panel li', link: 'div > a', title: '.list_navbox h3 a[href*="/manhua-"]', cover: '.gameshows img',
    desc: '.gameshows dd:last-of-type', chapters: '#comic_chapter li a', pages: '#pic_list .pic[_src]', pageAttr: '_src',
  } },
  toptoon: { create: toptoon, ownsHeaders: true, config: {
    optInCookie: 'adultStatus=1', pages: 'article.epContent section.imgWrap div.cImg img', pageAttr: 'data-src',
  } },
  jcomic: { create: jcomic, ownsHeaders: true, config: {
    items: '.container .col-lg-4', link: 'a:nth-child(1)', listTitle: '.comic-title', next: '.pagination > li.active:not(:last-child)',
    chapters: '.col-md-6:nth-child(2) a', optInCookie: 'jcomic_access=verified_user',
  } },
  miaoqu: { create: miaoqu, ownsHeaders: true, config: { headers: { 'User-Agent': desktop(140) } } },
  manwa: { create: manwa, ownsHeaders: true, imageTransform: true, config: {
    items: '#rankList_2 > a', searchSelector: 'ul.book-list > li', searchTitle: 'p.book-list-info-title', link: 'a',
    title: '.detail-main-info-title', cover: 'div.detail-main-cover > img', desc: '#detail > p.detail-desc',
    author: 'p.detail-main-info-author > span.detail-main-info-value > a', chapters: 'ul#detail-list-select > li > a',
    pages: '#cp_img > div.img-content > img[data-r-src]', pageAttr: 'data-r-src', pageNext: '.chapter-page-nav a:contains(下一页)',
  } },
  manwamanhua: { create: manwamanhua, ownsHeaders: true, imageTransform: true, constant: 'IMAGE_KEY' },
  boylove: { create: boylove, ownsHeaders: true, imageTransform: true },
  roumanwu: { create: roumanwu, ownsHeaders: true, imageTransform: true, config: { items: 'a.site-comic', listTitle: 'h3' } },
  kutoon: { create: kutoon, ownsHeaders: true, imageTransform: true, constant: 'STATIC_KEY', languages: ['zh', 'zh-Hant'] },
  creativecomic: { create: creativecomic, ownsHeaders: true, imageTransform: true, languages: ['zh-Hant'], config: {
    freeKey: createHash('sha512').update('freeforccc2020reading').digest('hex').slice(0, 64),
  } },
});

// render() serializes the adapter alone. Bundle the shared schema checks with just the selected site.
function install(host, create) {
  // Only individual XHR requests should carry this header.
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
        return urls.map((item, index) => {
          const url = typeof item === 'string' ? item : item.url;
          if (/[\x00-\x1f\x7f]/.test(url)) throw Error('Invalid page URL');
          const page = makePage(url, index);
          if (headersFor) Object.assign(page.httpHeaders, headersFor(index));
          if (item.imageTransform) page.imageTransform = item.imageTransform;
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
    async pages(chapter, comic) {
      const pages = await site.pages(chapter, comic);
      return host.config.imageTransform ? readerPages(pages) : pages;
    },
  };
}

export function zhTemplate(site, source) {
  if (site.lang !== 'zh' || !/^zh(?:-|$)/i.test(source.lang) || !Object.hasOwn(zhTemplates, site.slug)) return null;
  const { create, codecs, config, constant, ownsHeaders, imageTransform, languages = ['zh'] } = zhTemplates[site.slug];
  if (site.problem && !(imageTransform && ['blocked_image_crypto', 'native_bitmap_descramble'].includes(site.problem.reason))) return null;
  if (imageTransform && !languages.includes(source.lang)) return null;
  const key = constant && literal(site.code ?? '', constant);
  if (constant && !key) return null;
  const options = { popular: true, latest: true, unsafeText, ...config, key, imageTransform };
  if (site.slug === 'kutoon') {
    options.wrap = literal(site.code, 'WRAP_KEY');
    if (key.length !== 16 || options.wrap?.length !== 16) return null;
  }
  if (site.slug === 'manwamanhua' && key.length !== 32) return null;
  if (site.slug === 'miaoqu') {
    const keys = [...(site.code ?? '').matchAll(/\b(\d)\s*->\s*"([^"]{8})"/g)];
    if (keys.length !== 10 || keys.some((m, i) => Number(m[1]) !== i)) return null;
    options.keys = keys.map(m => m[2]);
  }
  const adapter = host => install(host, create);
  adapter.toString = () => '(host => (' + install + ')(host, ' + create + '))';
  return { config: options, adapter, codecs, tier: 'zh-template', ownsHeaders, imageTransform };
}

export function tryConvertZhTemplate({ site, source }) {
  return zhTemplate(site, source);
}
