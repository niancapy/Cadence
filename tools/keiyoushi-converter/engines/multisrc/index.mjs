import { literal } from '../../lib/source-scanner.mjs';
import { classifyInterceptors, functions, extractRoute } from '../declarative-transpiler.mjs';
import * as html from './html.mjs';
import * as api from './api.mjs';

const templates = {
  hentaihand: { popular: true, latest: true, search: true },
  guya: { popular: true, latest: true, search: true },
  mangaverse: {
    popular: true, search: true, items: '.series-card a.series-card-link', listTitle: '.series-card-title',
    searchSelector: '.search-series-results .series-card a.series-card-link', next: '#load-more-series-grid',
    title: 'h1.series-title', desc: '.series-description', cover: '.series-header-thumbnail img',
    chapters: 'article.chapter-item a.chapter-link', pages: '.entry-content figure > img', pageAttr: 'data-src',
  },
  solomanga: { popular: true, search: true, chapters: '#ceo_latest_comics_widget-3 a', pages: '.entry-content img, .post-single-content img' },
  zmanga: {
    popular: '/advanced-search/{paged}?order=popular', latest: '/advanced-search/{paged}?order=update',
    search: '/advanced-search/{paged}?title={q}', items: 'div.flexbox2-item', link: 'div.flexbox2-content a',
    listTitle: 'div.flexbox2-title > span', cover: 'div.series-thumb img', desc: 'div.series-synops',
    chapters: 'ul.series-chapterlist div.flexch-infoz a', chapterName: 'span', pages: 'div.reader-area img', pageAttr: 'data-lazy-src',
  },
  mangareader: {
    popular: '/filter/?sort=most-viewed&page={page}', latest: '/filter/?sort=latest-updated&page={page}',
    search: '/search?keyword={q}&page={page}', items: '.manga_list-sbs .manga-poster', next: 'ul.pagination > li.active + li',
    title: '.manga-name', chapters: '#en-chapters > li.chapter-item', pages: '.container-reader-chapter > div > img',
    ajax: '/ajax/image/list/{id}?mode=vertical',
  },
  vercomics: {
    popular: '/page/{page}', search: '/page/{page}?s={q}', items: 'header:has(h1) ~ * .entry', link: 'a.popimg',
    next: 'div.wp-pagenavi > span.current + a', single: true, pages: 'div.wp-content img',
  },
  gattsu: {
    popular: '/{paged}', search: '/page/{page}/?s={q}&post_type=post', items: 'div.meio div.lista ul li a[href]',
    next: 'ul.paginacao li.next > a', listTitle: 'span.thumb-titulo', title: 'h1.post-titulo', cover: 'div.post-capa > img.wp-post-image',
    desc: 'div.post-texto p', single: true, pages: 'div.meio div.post-box ul.post-fotos li a > img, div.meio div.post-box.listaImagens div.galeriaHtml img',
  },
  multichan: {
    popular: '/mostfavorites?offset={offset:20}', latest: '/manga/new?offset={offset:20}',
    search: '/?do=search&subaction=search&story={q}&search_start={page}', items: 'div.content_row', link: 'h2 > a',
    title: 'title', cover: 'img#cover', desc: 'div#description', chapters: 'table.table_cha tr:nth-child(n+3) a[href]',
    next: 'a:contains(Вперед)', searchNext: 'a:contains(Далее), a:contains(Вперед)',
  },
  rawspa: {
    popular: '/genre/all?page={page}', latest: '/latest-manga?page={page}', search: '/search?query={q}&page={page}',
    pages: 'img[data-src]', pageAttr: 'data-src',
  },
  fansubscat: { popular: '/popular/{page}', latest: '/recent/{page}', search: '/search/{page}?query={q}' },
  mangadventure: {
    popular: '/series?page={page}&sort=-views', latest: '/series?page={page}&sort=-latest_upload', search: '/series?page={page}&title={q}',
  },
  monochrome: { popular: true, search: true },
  bakkin: { popular: true, search: true },
  mmlook: {
    popular: true, latest: true, search: true, items: '.likedata', listTitle: '.le-t',
    searchSelector: '.item-data > div', searchTitle: '.e-title, .title', title: '.comicInfo .detinfo h1',
    cover: '.comicInfo img', desc: '.detinfo .content', chapters: '.chapterlistload > :first-child a[href]',
  },
  koi: {
    popular: '/nhieu-xem-nhat/', latest: '/{paged}', search: true, items: 'ul.most-views.single-list-comic li.position-relative',
    latestSelector: '.col-md-3.col-xs-6.comic-item', title: 'h2.info-title', chapters: '.chapter-table table tbody tr a.text-capitalize[href]',
    cover: '.comic-intro img.img-thumbnail', desc: '.intro-container', pages: 'img',
  },
  mangahub: { popular: true, latest: true, search: true },
  aurora: { popular: '/catalogo', latest: '/novidades', search: true },
  mangotheme: { popular: true, latest: true, search: true },
  madara: {
    popular: true, latest: true, search: true, size: 25, directory: 'manga',
    items: 'div.page-item-detail, .manga__item, .c-tabs-item__content', link: '.post-title a',
    next: 'div.nav-previous, a.nextpostslink, #navigation-ajax',
    title: 'div.post-title h3, div.post-title h1, #manga-title > h1', author: '.author-content a, .manga-authors a',
    desc: '.description-summary .summary__content, .summary_content .manga-excerpt',
    cover: 'div.summary_image img', chapters: 'li.wp-manga-chapter', pages: '.page-break img, li.blocks-gallery-item img, .reading-content img',
    ajaxTemplate: 'madara-core/content/content-archive', pageParam: 't', dateSelector: 'span.chapter-release-date',
  },
  mangathemesia: {
    popular: '/manga?page={page}&order=popular', latest: '/manga?page={page}&order=update', search: '/manga?title={q}&page={page}',
    items: '.utao .uta .imgu, .listupd .bs .bsx, .listo .bs .bsx', next: 'div.pagination .next, div.hpage .r',
    title: '.entry-title, .ts-breadcrumb li:last-child span', cover: '.thumb img, .thumbook img',
    desc: '.desc, .entry-content[itemprop=description]', chapters: 'div.bxcl li, div.cl li, #chapterlist li, li .chbox',
    chapterName: '.lch a, .chapternum', dateSelector: '.chapterdate', pages: 'div#readerarea img',
  },
  zeistmanga: {
    popular: true, latest: true, search: true, items: 'div.PopularPosts div.grid > figure', link: 'figcaption > a',
    title: 'h1, .post-title', chapters: '#chapter-list a, #clwd a', pages: 'div.check-box div.separator',
  },
  mangacatalog: {
    popular: true, search: true, chapters: 'div.w-full > div.bg-bg-secondary > div.grid, #chapter-entries li[data-chapter-entry] > a',
    title: 'section.series-overview h1, div.container > h1', cover: '.series-cover img, div.flex > img',
    desc: '.series-description', pages: 'img.js-page, img.pages__img, figure.page-slot > img',
  },
  keyoapp: {
    popular: '/', latest: '/latest/', search: '/series?q={q}', items: 'div.grid > div.group',
    popularSelector: 'div:contains(Trending) + div .group, div:contains(Popular) + div .group',
    searchSelector: '#searched_series_page > button', title: 'div.grid > h1, h1',
    desc: '#expand_content p', chapters: '#chapters > a, #chapters > div', pages: '#pages > img',
  },
  galleryadults: {
    popular: '/popular/?page={page}', latest: '/?page={page}', search: '/search/?q={q}&page={page}',
    items: 'div.thumb', listTitle: '.caption', title: 'h1, .gallery_title', single: true, pages: '.gallery_thumb img',
  },
  yiimanga: {
    popular: '/page/{page}/?order=views', latest: '/page/{page}/', search: '/search/?s={q}&page={page}',
    items: '.latest-list .latest-item, .list .list-item', link: '.latest-right a, .item-title a', next: '#pagination li.next a',
    title: 'h1.main-info-title, .post-title h1, .manga-detail .info h1', cover: 'img.img-cover, .summary_image img, .poster img',
    desc: '.short-desc-content, .dsct, .description-summary', chapters: 'ul.chapter-list li, ul.row-content-chapter li, .list-items li.item',
    chapterName: '.chapter-name, .item a > span:first-child', pages: '.reading-content img, .read-content img',
  },
  foolslide: {
    popular: '/directory/{page}/', latest: '/latest/{page}/', search: '/search/', items: 'div.group',
    link: 'a[title]', next: 'div.next, span.next', title: 'div.title, h1, h2', cover: 'div.thumbnail img, table.thumb img',
    chapters: 'div.group div.element, div.list div.element', chapterLink: 'a[title]',
  },
  pizzareader: { popular: true, latest: true, search: true, apiPath: '/api' },
  wpcomics: {
    popular: '/hot?page={page}', latest: '/?page={page}', search: '/tim-truyen?keyword={q}&page={page}',
    items: 'div.items div.item', link: 'h3 a, .image a', next: 'a.next-page, a[rel=next]',
    title: 'h1.title-detail', cover: 'div.col-image img', desc: '.detail-content',
    chapters: 'div.list-chapter li.row:not(.heading)', pages: 'div.page-chapter > img, li.blocks-gallery-item img',
  },
  zinmangaart: {
    popular: '/{paged}?s=&post_type=wp-manga&orderby=views', latest: '/{paged}?s=&post_type=wp-manga&orderby=latest',
    search: '/{paged}?s={q}&post_type=wp-manga', items: 'div.page-item-detail, div.c-tabs-item__content',
    link: '.post-title a', title: 'div.post-title h1', cover: '.summary_image img',
    chapters: 'li.wp-manga-chapter', pages: '.reading-content .page-break img',
  },
  masonry: {
    popular: '/gridapi/?content=updates&sort=trending&mpage={page}', latest: '/gridapi/?content=updates&sort=newest&mpage={page}',
    search: '/search/post/{q}/mpage/{page}/', items: 'figure', single: true, title: 'header h1',
    pages: '.list-gallery a[href^="https://cdn."]', pageAttr: 'href',
  },
  yiimadara: {
    popular: '/manga/{page}?orderby=trending', latest: '/manga/{page}', search: '/search?q={q}&page={page}',
    items: 'div.page-item, div.page-item-detail, div.home-item, div.manga-item', link: '.post-title a, h3 a',
    title: '.post-title h1', cover: '.summary_image img', chapters: 'ul.row-content-chapter li', pages: '.read-content img',
  },
  crunchyscanst: {
    popular: '/catalogue?page={page}', search: '/catalogue?q={q}&page={page}', items: 'a[data-card-slug]',
    title: 'h1, meta[property="og:title"]', chapters: 'a[data-chapter-slug]',
  },
  uzaymanga: { popular: true, latest: true, search: true },
  mccms: {
    popular: '/category/order/hits/page/{page}', latest: '/category/order/addtime/page/{page}', search: '/search/{q}/{page}',
    items: '.common-comic-item', link: '.comic__title a', next: '#Pagination a.next, .NewPages a.next',
    title: '.de-info__box .comic-title', author: '.de-info__box .name', cover: '.de-info__box img',
    desc: '.de-info__box .intro-total', chapters: '.chapter__list-box > li', pages: 'img[data-original]', pageAttr: 'data-original',
    headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:150.0) Gecko/20100101 Firefox/150.0' },
  },
  sinmh: {
    popular: '/list/click/?page={page}', latest: '/list/update/?page={page}', search: '/search/?keywords={q}&page={page}',
    items: '#contList > li, li.list-comic', link: 'p > a, h3 > a', title: '#comicName', chapters: '.chapter-body li > a',
  },
  goda: {
    popular: '/hots/page/{page}', latest: '/newss/page/{page}', search: '/s/{q}?page={page}',
    items: '.container > .cardlist .pb-2 a', listTitle: 'h3', title: 'main h1', chapters: '.chapteritem', pages: '#chapcontent > div > img',
  },
  dm5: {
    popular: '/manhua-list-p{page}/', latest: '/manhua-list-s2-p{page}/', search: '/search?title={q}&language=1&page={page}',
    items: 'ul.mh-list > li > div.mh-item', searchSelector: 'ul.mh-list > li, div.banner_detail_form',
    link: '.title > a', title: 'div.banner_detail_form p.title', chapters: '#chapterlistload li > a',
    pages: 'div#barChapter > img.load-src', pageAttr: 'data-src',
  },
  manga18: {
    popular: '/list-manga/{page}?order_by=views', latest: '/list-manga/{page}', search: '/list-manga/{page}?search={q}',
    items: 'div.story_item', link: 'div.mg_info > div.mg_name a', title: 'div.detail_name > h1',
    cover: 'div.detail_avatar > img', desc: 'div.detail_reviewContent', chapters: 'div.chapter_box .item',
  },
  fmreader: {
    popular: '/manga-list.html?listType=pagination&page={page}&sort=views&sort_type=DESC',
    latest: '/manga-list.html?listType=pagination&page={page}&sort=last_update&sort_type=DESC',
    search: '/manga-list.html?listType=pagination&name={q}&page={page}', items: 'div.media, .thumb-item-flow',
    chapters: 'div#list-chapters p, table.table tr, .list-chapters > a', pages: 'img.chapter-img',
  },
  mmrcms: {
    popular: '/filterList?page={page}&sortBy=views&asc=false', latest: '/latest-release?page={page}',
    search: true, itemPath: 'manga', items: 'div.media', chapters: 'ul.chapters > li:not(.btn)', pages: '#all > img.img-responsive',
  },
  heancms: { popular: true, latest: true, search: true },
  liliana: {
    popular: '/ranking/week/{page}', latest: '/all-manga/{page}/?sort=last_update&status=0',
    search: '/search/{page}/?keyword={q}', items: 'div#main div.grid > div', chapters: 'ul > li.chapter',
    pages: 'div.separator a', pageAttr: 'href',
  },
};

const adapters = {
  ...Object.fromEntries(['hentaihand', 'guya', 'rawspa', 'fansubscat', 'mangadventure', 'monochrome', 'bakkin',
    'mangahub', 'mangotheme'].map(name => [name, api[name]])),
  ...Object.fromEntries(['mangaverse', 'solomanga', 'mangareader', 'gattsu', 'multichan', 'mmlook', 'koi', 'aurora'].map(name => [name, html[name]])),
  madara: html.madara, mangathemesia: html.themesia, zeistmanga: html.zeist,
  keyoapp: html.keyo, galleryadults: html.gallery, mangacatalog: html.catalog,
  foolslide: html.foolslide, pizzareader: api.pizza, zinmangaart: api.zin, uzaymanga: api.uzay,
  crunchyscanst: html.crunchyscanst, sinmh: html.sinmh, goda: html.goda, manga18: html.manga18,
  mmrcms: api.mmrcms, liliana: api.liliana, heancms: api.hean,
};

const overrides = {
  directory: 'mangaSubString', ajaxTemplate: 'ajaxTemplate', pageParam: 'chapterAjaxPaginatedParam',
  items: 'archiveSelector|simpleMangaSelector|comicItemSelector', link: 'archiveUrlSelector|comicItemTitleSelector|popularMangaSelectorUrl',
  popularSelector: 'popularMangaSelector', latestSelector: 'latestUpdatesSelector', searchSelector: 'searchMangaSelector|searchCardSelector',
  next: 'nextPageSelector|popularMangaNextPageSelector', title: 'mangaDetailsSelectorTitle|seriesTitleSelector|titleSelector|detailsTitleSelector',
  cover: 'mangaDetailsSelectorThumbnail|thumbnailSelector', desc: 'mangaDetailsSelectorDescription|seriesDescriptionSelector|descriptionSelector',
  author: 'mangaDetailsSelectorAuthor|seriesAuthorSelector|authorSelector', chapters: 'chapterListSelector',
  chapterName: 'chapterNameSelector', chapterLink: 'chapterUrlSelector', pages: 'pageListParseSelector|pageSelector|pageListSelector|pageListImageSelector',
  dateSelector: 'chapterDateSelector|dateSelector', dateFormat: 'dateFormat|datePattern|chapterDateFormat', itemPath: 'itemPath', cdn: 'cdnUrl', apiPath: 'apiPath', api: 'apiUrl',
};

function isSafeThemeOverride(theme, methods, name, config) {
  const body = methods[name]?.trim();
  if (config.noAjax && name === 'getMangaUpdate') {
    config.lowercase = /^super\.getMangaUpdate\(manga\.apply\{url=url\.lowercase\(\)\},chapters,fetchDetails,fetchChapters,?\)$/.test(body?.replace(/\s/g, ''));
    return config.lowercase;
  }
  if (config.noAjax && name === 'getSearchMangaList') {
    const search = body?.match(/^val url = searchUrlBuilder\(page, query\)\.apply \{([\s\S]*?)\}\.build\(\)\s*val document = client\.get\(url, Fetch\.DOCUMENT\)\.asJsoup\(\)\s*return MangasPage\(parseArchive\(document\), document\.selectFirst\(nextPageSelector\(\)\) != null\)$/);
    return !!search && !/\b(?!(?:firstInstanceOrNull|filter|forEach|let|addQueryParameter|value|trim|split|map|joinToString|takeIf)\b)\w+\s*\(|[=;]|\b(?:Cookie|header|authorization)\b/i.test(search[1]);
  }
  if (theme === 'galleryadults' && name === 'getSearchMangaList' && config.fallback) {
    return /^val isSpecialPath = query\.toIntOrNull\(\) != null \|\| (?:filters\.firstInstanceOrNull<\w+Filter>\(\)\?\.state == true \|\| )+\(supportSpeechless && filters\.firstInstanceOrNull<SpeechlessFilter>\(\)\?\.state == true\) if \(isSpecialPath\) return super\.getSearchMangaList\(page, query, filters\) return parseSearchManga\(client\.get\(basicSearchUrl\(page, query, filters\)\.addPageUri\(page\), Fetch\.DOCUMENT\)\)$/.test(body?.replace(/\s+/g, ' '));
  }
  if (!body || /\b(?:POST|post|parseAs|decrypt|Regex|script|evaluate|WebView)\b/.test(body)) return false;
  if (theme === 'sinmh' && ['getPageList', 'getImageUrl'].includes(name)) {
    const count = methods.getPageList?.match(/selectFirst\("([^"$]+)"\)!!\.text\(\)\.toInt\(\)/)?.[1];
    const selector = methods.pageImageUrl?.match(/^selectFirst\("([^"$]+)"\)!!\.absUrl\("src"\)$/)?.[1];
    if (!count || !selector || !methods.getPageList.includes('"$id-$number.html"') ||
        !methods.getImageUrl?.endsWith('.pageImageUrl()')) return false;
    config.pageCount = count;
    config.pages = selector;
    config.title = methods.mangaDetailsParse?.match(/title\s*=\s*document\.selectFirst\("([^"]+)"/)?.[1] || config.title;
    return true;
  }
  if (name === 'getSearchMangaList') {
    if (/^(?:return\s+)?super\.getSearchMangaList\(\s*page,\s*query,\s*filters\s*\)(?:\.filterByLanguage\(\))?$/.test(body)) {
      return !body.endsWith('.filterByLanguage()') || !!config.languageFilter;
    }
    if (theme === 'galleryadults' && /^val \w+ = filters\.firstInstance/.test(body) &&
        body.endsWith('return super.getSearchMangaList(page, query, filters)') && !/client\.|query\./.test(body)) return true;
    if (theme === 'mccms' && body.includes('return searchMangaParse(')) {
      const request = extractRoute(body, new Map([['baseUrl', ''], ['query', '{q}'], ['page', '{page}']]), methods);
      if (!request?.route.includes('{q}')) return false;
      config.search = request.route;
      return true;
    }
  }
  if (name === 'parseChapterList' || name === 'fetchChapters') {
    const call = body.match(/^(?:return\s+)?super\.(?:parseChapterList|fetchChapters)\(\s*\w+,\s*\w+(?:\.replace\("(\/[^"$]*)",\s*"(\/[^"$]*)"\))?\s*\)(\.reversed\(\)|\.distinct\(\))?$/);
    if (!call) return false;
    if (call[1]) config.chapterUrlReplace = [call[1], call[2]];
    if (call[3] === '.reversed()') config.reverse = true;
    return true;
  }
  return false;
}

function configureTheme(theme, config, code, source, methods) {
  const language = source.lang;
  if (methods.getSearchMangaList?.endsWith('.filterByLanguage()')) {
    if (!methods.filterByLanguage?.includes('mangas.filter { it.matchesLanguage() }')) return false;
    const predicate = methods.matchesLanguage || '';
    const rules = [...predicate.matchAll(/"([\w-]+)"\s*->\s*(!?)title\.endsWith\("([^"$]+)"\)/g)];
    if (!rules.length || !/else\s*->\s*true/.test(predicate)) return false;
    const rule = rules.find(match => match[1] === language);
    config.languageFilter = rule ? { exclude: !!rule[2], suffix: rule[3] } : {};
  }
  if (theme === 'hentaihand') {
    config.single = /chapters\s*=\s*false/.test(code);
    const pair = [...code.matchAll(/"([\w-]+)"\s*->\s*(?:listOf|emptyList)\(([\d, ]*)\)/g)].find(m => m[1] === language);
    if (code.includes('hhLangId') && !pair) return false;
    config.languages = pair?.[2] ? pair[2].split(',').map(Number) : [];
  }
  if (theme === 'mangaverse') config.locale = code.includes('lang.substringBefore("-")') ? language.split('-')[0] : language.toLowerCase();
  if (theme === 'guya' && methods.filterMangas) {
    const filter = methods.filterMangas.split('"' + language + '"')[1]?.split(')')[0];
    if (!filter) return false;
    config.suffixes = [...methods.filterMangas.split('"' + language + '"')[1].split('},')[0].matchAll(/endsWith\("([^"]+)"\)/g)].map(m => m[1]);
    config.exclude = filter.includes('filterNot');
  }
  if (theme === 'solomanga') config.name = literal(code, 'mangaTitle') || source.name;
  if (theme === 'zmanga' && methods.popularMangaFromElement) return false;
  if (theme === 'gattsu' && methods.chapterListParse) return false;
  if (theme === 'monochrome' && code.includes('preferences.getString')) return false;
  if (theme === 'mangareader') {
    const path = literal(code, 'searchPathSegment') ?? 'search';
    const key = literal(code, 'searchKeyword') || 'keyword';
    config.search = '/' + path + '?' + key + '={q}&page={page}';
    const chapterId = literal(code, 'chapterIdSelect');
    if (chapterId) config.chapters = '#' + chapterId + ' > li.chapter-item';
    const ajax = literal(code, 'getAjaxUrl') || methods.getAjaxUrl?.match(/^"\$baseUrl([^"]+)"/)?.[1];
    if (ajax) config.ajax = ajax.replace('$id', '{id}');
  }
  if (theme === 'vercomics') {
    const suffix = literal(code, 'urlSuffix') || [...code.matchAll(/"([^"]+)"\s*->\s*"([\w-]+)"/g)].find(m => m[1] === source.name)?.[2];
    if (suffix) {
      config.popular = '/' + suffix + config.popular;
      if (!/useSuffixOnSearch\s*=\s*false/.test(code)) config.search = '/' + suffix + config.search;
    }
    if (methods.popularMangaFromElement) config.link = methods.popularMangaFromElement.match(/selectFirst\("([^"]+)"/)?.[1];
  }
  if (theme === 'koi' && literal(code, 'popularPath')) config.popular = '/' + literal(code, 'popularPath') + '/';
  return true;
}

export function multisrc(site, source) {
  if (site.crypto && !['mmlook', 'mccms', 'koi', 'mangahub', 'mangotheme', 'aurora'].includes(site.theme)) return { reason: 'unsupported_crypto_flow' };
  if (!Object.hasOwn(templates, site.theme)) return { reason: 'unsupported_theme' };
  const { methods, declarations } = functions(site.code);
  const profile = themeProfile(site, source, methods, declarations);
  if (profile.reason) return profile;
  const pageMethods = declarations.filter(method => ['pageListParse', 'parsePageList', 'parsePages'].includes(method.name));
  if (!pageMethods.length) return profile;
  const { name, body, override } = pageMethods[0];
  const unsupported = { reason: 'custom_kotlin_override', symbol: name };
  if (pageMethods.length !== 1 || !override || !body || pageMethods[0].local) return unsupported;
  if (profile.config.noAjax && name === 'parsePages') {
    const guards = body.replace(/document\.selectFirst\("([^"$]+)"\)\?\.let\s*\{\s*(?:error\(it\.text\(\)\)|title\s*->\s*val needsLogin = document\.selectFirst\("[^"$]+"\) != null\s*error\(if \(needsLogin\) "[^"$]+" else title\.text\(\)\))\s*\}/g,
      (_, selector) => {
        profile.config.locked = [profile.config.locked, selector].filter(Boolean).join(', ');
        return '';
      });
    if (guards.trim() === 'return super.parsePages(document)') return profile;
  }
  if (site.theme === 'galleryadults' && name === 'pageListParse') {
    const series = body.match(/^val (\w+) = document\.selectFirst\("([^"$]+)"\)!!\.imgAttr\(\)\.substringBeforeLast\('\/'\)\s*return \(1\.\.document\.totalPages\(\)\.toInt\(\)\)\.map \{ Page\(it - 1, imageUrl = "\$\1\/\$it\.(webp|jpg|png)"\) \}$/);
    const count = methods.totalPages?.match(/^selectFirst\("([^"$]+):matchesOwn\(/);
    if (series && count) {
      Object.assign(profile.config, { cover: series[2], countSelector: count[1], extension: series[3] });
      return profile;
    }
  }
  const map = body?.match(/^(?:return\s+)?\w+(?:\.asJsoup\(\))?\s*\.select\(\s*"([^"$\\]+)"\s*\)\s*\.mapIndexed\s*\{\s*(\w+)\s*,\s*(\w+)\s*->\s*([\s\S]+?)\s*\}$/);
  if (!map) return unsupported;
  const page = map[4].match(/^Page\(\s*(\w+)\s*,\s*imageUrl\s*=\s*(\w+)\.(?:attr|absUrl)\(\s*"(?:abs:)?([\w-]+)"\s*\)\s*,?\s*\)$/);
  if (!page || page[1] !== map[2] || page[2] !== map[3]) return unsupported;
  Object.assign(profile.config, { pages: map[1], pageAttr: page[3], pageOverride: true });
  return profile;
}

function themeProfile({ theme, code, themeCode = '' }, source, methods, declarations) {
  if (theme === 'mccms' && /:\s*MCCMS\(/.test(code)) {
    const pictureApi = code.includes('/api/data/pic?cid=') && code.includes('/api/data/comicinfo?cid=');
    if (!pictureApi && !(code.includes('.episode-list .desc_item > a') && code.includes('.cate-rows .item > a.main'))) {
      return { reason: 'custom_mccms_api' };
    }
    const config = {
      ...templates.mccms, pictureApi, items: '.cate-rows .item > a.main', listTitle: '.title',
      title: '.book-hero .title', cover: '.book-hero img.bg', desc: '.book-container__detail',
      chapters: '.episode-list .desc_item > a', imageHeaders: templates.mccms.headers,
    };
    return { adapter: api.mccms, config };
  }
  const config = { ...templates[theme] };
  if (theme === 'madara') config.noAjax = /\bMadaraNoAjax\s*\(/.test(code);
  let interceptors = code;
  if (theme === 'galleryadults' && methods.configureClient) {
    const fallback = methods.configureClient.replace(/\s+/g, ' ');
    const readOnly = [
      'apply { addInterceptor { chain -> val request = chain.request() val frag = request.url.fragment.orEmpty()',
      'var response = chain.proceed(request) if (!frag.startsWith("fallback") || response.isRealSuccess()) {',
      'return@addInterceptor response } frag.substringAfter("fallback").parseAs<List<String>>().forEach {',
      'response.close() response = chain.proceed(request.newBuilder().url(it).build())',
      'if (response.isRealSuccess()) return@addInterceptor response } response } }',
    ].join(' ');
    if (fallback === readOnly && declarations.filter(d => d.name === 'configureClient').length === 1) {
      config.fallback = true;
      interceptors = code.replace(methods.configureClient, '');
    }
  }
  if (!classifyInterceptors(interceptors) || !configureTheme(theme, config, code, source, methods)) return { reason: 'custom_kotlin_override' };
  const guarded = ['getPageList', 'fetchChapterDocument', 'fetchChapters', 'getSearchMangaList', 'getMangaUpdate',
    'getImageUrl', 'parseChapterList', 'intercept', 'fetchChapterList'];
  for (const { name, body, local, override } of declarations) {
    if (!override || !guarded.includes(name)) continue;
    if (local || !body || declarations.filter(d => d.name === name).length !== 1 || !isSafeThemeOverride(theme, methods, name, config)) {
      return { reason: 'custom_kotlin_override', symbol: name };
    }
  }
  for (const [key, pattern] of Object.entries(overrides)) {
    const value = literal(code, pattern);
    if (value && !/\$\w|\$\{/.test(value)) config[key] = value;
  }
  config.dateFormat ??= code.match(/(?:dateFormat|chapterDateFormat)[^\n]*?(?:ofPattern|SimpleDateFormat)\("([^"]+)"/)?.[1];
  if (config.popularSelector && !config.searchSelector && !['keyoapp', 'zeistmanga'].includes(theme)) config.items = config.popularSelector;
  config.searchParam = literal(code, 'searchQueryParameter|searchParam');
  if (theme === 'madara') {
    config.chapterMode = code.match(/chapterMode.*ChapterMode\.(\w+)/)?.[1] ??
      (/useNewChapterEndpoint\s*=\s*true/.test(code) ? 'MangaAjax' : 'MangaPage');
    config.size = Number(code.match(/pageSize\s*=\s*(\d+)/)?.[1] ?? 25);
  }
  if (theme === 'zeistmanga') {
    config.chapterCategory = literal(code, 'chapterCategory') || 'Chapter';
    config.useNewChapterFeed = /useNewChapterFeed.*true/.test(code);
  }
  if (theme === 'mangacatalog') {
    config.series = [...code.matchAll(/(?:Pair\(\s*)?"([^"]+)"\s*(?:,|to)\s*"([\w-]+)"/g)]
      .map(([, title, slug]) => ({ title, url: '/manga/' + slug + '/' }));
    if (!config.series.length) return { reason: 'missing_catalog' };
  }
  if (theme === 'keyoapp' && /:\s*KeyoappV2\b/.test(code)) Object.assign(config, {
    variant: 'v2', items: 'a.group[href]', popularSelector: 'a.group[href]', searchSelector: 'a.group[href]',
    chapters: 'a.chapter-row[href]:not([data-ch-locked="1"])', pages: '#strip-reader img.reader-page',
  });
  if (theme === 'keyoapp' && /:\s*KeyoappLivewire\b/.test(code)) Object.assign(config, {
    variant: 'livewire', popular: '/search?sort=popular&page={page}', search: '/search?title={q}&page={page}',
    popularSelector: "main [wire\\:key*='serie']", searchSelector: "main [wire\\:key*='serie']",
  });
  if (theme === 'mccms') {
    config.pageAttr = literal(code, 'lazyLoadImageAttr') || 'data-original';
    config.pages = 'img[' + config.pageAttr + ']';
    if (code.includes('.comic-cover-large img')) {
      config.title = 'h1';
      config.link = 'a[href]';
      config.cover = '.comic-cover-large img';
    }
    config.imageHeaders = config.headers;
    if (/encryptedPageList\s*=\s*true/.test(code)) {
      config.paramsKey = literal(themeCode, 'PARAMS_KEY') || literal(code, 'PARAMS_KEY');
      if (!config.paramsKey) return { reason: 'unsupported_crypto_flow' };
      const select = (body, key) => body?.match(new RegExp(key + '\\s*=\\s*\\w+\\.selectFirst\\("([^"]+)"'))?.[1];
      config.title = select(methods.mangaDetailsParse, 'title') || config.title;
      config.cover = select(methods.mangaDetailsParse, 'thumbnailUrl') || config.cover;
      config.link = methods.simpleMangaFromElement?.match(/selectFirst\("([^"]+)"\)/)?.[1] || config.link;
      config.chapters = methods.chapterListParse?.match(/select\("([^"]+)"\)/)?.[1] || config.chapters;
      if (/imageFetch\s+get\(\)/.test(code)) delete config.imageHeaders;
      return { config, adapter: html.encryptedPages };
    }
    if (/textSearchOnlyPageOne\s*=\s*true/.test(code)) config.search = '/search?key={q}';
  }
  if (theme === 'galleryadults') {
    const pair = [...code.matchAll(/"([\w-]+)"\s*->\s*(?:"([\w-]+)"|LANGUAGE_(ENGLISH|JAPANESE|CHINESE|KOREAN|MULTI))/g)]
      .find(match => match[1] === source.lang);
    const language = pair?.[2] || (pair?.[3] !== 'MULTI' && pair?.[3]?.toLowerCase());
    if (pair?.[3]) config.cover = '#cover img';
    if (language) {
      if (/supportsLatest\s*=\s*false/.test(code)) config.popular = config.latest;
      config.popular = '/language/' + language + config.popular;
      config.latest = '/language/' + language + config.latest;
      config.search = config.search.replace('{q}', '{q}+language:' + language);
    }
    config.pages = (literal(code, 'thumbnailSelector') || '.gallery_thumb') + ' img';
    config.listTitle = literal(code, 'mangaTitleSelector') || '.caption';
    config.items = config.popularSelector || config.items;
    config.search = config.search.replace('?q=', '?' + (literal(code, 'basicSearchKey') || 'q') + '=');
    const basic = methods.basicSearchUrl || literal(code, 'basicSearchUrl');
    if (config.fallback && basic?.includes('addQueryParameter("q", query.ifEmpty { "*" })')) {
      const order = [...(methods.getSortOrderURIs || '').matchAll(/"[^"]+" to "([\w-]+)"/g)].map(m => m[1]);
      if (order.length < 3 || !pair || !basic.includes('addQueryParameter("lang", mangaLang)')) return { reason: 'custom_kotlin_override' };
      const suffix = '&lang=' + (language || '') + '&page={page}';
      config.popular = '/search?q=*&sort=' + order[2] + suffix;
      config.latest = '/search?q=*&sort=' + order[1] + suffix;
      config.search = '/search?q={q}' + suffix;
    } else if (basic) {
      const route = extractRoute(basic.startsWith('/') ? '"' + basic + '"' : basic,
        new Map([['baseUrl', ''], ['query', '{q}'], ['page', '{page}']]), methods)?.route;
      if (!route?.includes('{q}')) return { reason: 'custom_kotlin_override' };
      config.search = route + (pair?.[3] && !route.includes('{page}') ? '&page={page}' : '');
    }
    config.serverPrefix = literal(code, 'serverPrefix') || 'm';
  }
  if (theme === 'sinmh') config.desktop = /pageListUrl.*= baseUrl/.test(code);
  if (theme === 'liliana') config.post = /usesPostSearch.*true/.test(code);
  for (const mode of ['popular', 'latest', 'search']) {
    if (typeof config[mode] !== 'string') continue;
    let route = config[mode];
    if (theme === 'zmanga') route = route.replace('advanced-search', literal(code, 'searchPath') || 'advanced-search');
    if (theme === 'mangareader' && methods.addPage?.includes('"p"')) route = route.replace('&page=', '&p=');
    if (theme === 'foolslide') route = (literal(code, 'urlModifier') || '') + route;
    if (theme === 'mangathemesia') route = route.replace('/manga', literal(code, 'mangaUrlDirectory') || '/manga');
    if (theme === 'fmreader') route = route.replace('manga-list.html', literal(code, 'requestPath') || 'manga-list.html');
    if (theme === 'wpcomics') route = route.replace('hot', literal(code, 'popularPath') || 'hot').replace('tim-truyen', literal(code, 'searchPath') || 'tim-truyen');
    if (theme === 'zinmangaart') route = (literal(code, 'searchPath') || '/').replace(/\/$/, '') + route;
    if (theme === 'yiimanga' && mode === 'popular' && literal(code, 'popularPath')) route = '/' + literal(code, 'popularPath') + route;
    if (theme === 'yiimadara') {
      const segment = /pageSegment.*true/.test(code) ? 'page/' : '';
      route = route.replace('/manga/', '/' + (literal(code, 'directoryPath') || 'manga') + '/' + segment);
      if (/trailingSlash.*true/.test(code)) route = route.replace(/\?|$/, value => '/' + value);
    }
    config[mode] = route.replace(/\?(s|q|title|keywords)=/, (_, key) => '?' + (config.searchParam || key) + '=');
  }
  if (/supportsLatest\s*(?:get\(\)\s*)?=\s*false/.test(code)) delete config.latest;
  if (theme === 'mmlook') {
    const table = (themeCode || code).match(/when\s*\(index\)\s*\{([^{}]*)\}/)?.[1] || '';
    config.keys = Object.fromEntries([...table.matchAll(/(\d+)\s*->\s*"([^"]+)"/g)].map(m => [m[1], m[2]]));
    if (!Object.keys(config.keys).length) return { reason: 'unsupported_crypto_flow' };
    return { config, adapter: html.mmlook, codecs: ['unpackPackedJs'] };
  }
  if (theme === 'koi' && /PBKDF2WithHmacSHA512/i.test(themeCode)) return { reason: 'unsupported_crypto_flow' };
  if (theme === 'aurora' && themeCode.includes('/api/gate/start')) return { reason: 'access_challenge' };
  if (theme === 'mangahub' && themeCode.includes('mhub_access')) return { reason: 'requires_session' };
  if (theme === 'mangahub') {
    config.source = literal(code, 'mangaSource');
    if (!/^[a-zA-Z]\w*$/.test(config.source || '')) return { reason: 'missing_manga_source' };
    config.thumb = literal(themeCode, 'baseThumbCdnUrl');
    config.cdn = literal(themeCode, 'baseCdnUrl');
  }
  if (theme === 'koi') config.hash = /PBKDF2WithHmacSHA1\b/i.test(themeCode) ? 'sha1' : 'sha256';
  if (theme === 'mangotheme') {
    if (code.includes('api.${baseUrl.substringAfterLast("/")}/api')) config.api = source.baseUrl.replace('://', '://api.') + '/api';
    config.salt = literal(themeCode, 'SALT') ?? 'salt';
    config.key = literal(code, 'encryptionKey');
    if (!config.key) return { reason: 'unsupported_crypto_flow' };
  }
  if (theme === 'dm5') return { config: { ...config, lazyPages: true }, adapter: html.dm5, codecs: ['unpackPackedJs'] };
  if (theme === 'galleryadults') config.lazyPages = true;
  return { config, adapter: adapters[theme] };
}
