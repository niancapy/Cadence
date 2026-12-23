import { literal } from '../../lib/source-scanner.mjs';
import * as html from './html.mjs';
import * as api from './api.mjs';

const templates = {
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

export function multisrc({ theme, code }, source) {
  if (!Object.hasOwn(templates, theme)) return { reason: 'unsupported_theme' };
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
  const custom = code.match(/override (?:suspend )?fun (?:getPageList|pageListParse|parsePageList|parsePages|fetchChapterDocument|fetchChapters|getSearchMangaList|getMangaUpdate|getImageUrl|parseChapterList|intercept|fetchChapterList)\b|\badd(?:Network)?Interceptor\b/);
  if (custom) return { reason: 'custom_kotlin_override', symbol: custom[0] };
  const config = { ...templates[theme] };
  for (const [key, pattern] of Object.entries(overrides)) {
    const value = literal(code, pattern);
    if (value && !/\$\w|\$\{/.test(value)) config[key] = value;
  }
  config.dateFormat ??= code.match(/(?:dateFormat|chapterDateFormat)[^\n]*?(?:ofPattern|SimpleDateFormat)\("([^"]+)"/)?.[1];
  if (config.popularSelector && !config.searchSelector && !['keyoapp', 'zeistmanga'].includes(theme)) config.items = config.popularSelector;
  if (theme === 'madara') {
    config.noAjax = /\bMadaraNoAjax\s*\(/.test(code);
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
    if (/textSearchOnlyPageOne\s*=\s*true/.test(code)) config.search = '/search?key={q}';
  }
  if (theme === 'galleryadults') {
    const language = code.match(new RegExp('"' + source.lang + '"\\s*->\\s*"([\\w-]+)"'))?.[1];
    if (language) {
      config.popular = '/language/' + language + config.popular;
      config.latest = '/language/' + language + config.latest;
      config.search = config.search.replace('{q}', '{q}+language:' + language);
    }
    config.pages = (literal(code, 'thumbnailSelector') || '.gallery_thumb') + ' img';
    config.listTitle = literal(code, 'mangaTitleSelector') || '.caption';
    config.items = config.popularSelector || config.items;
    config.search = config.search.replace('?q=', '?' + (literal(code, 'basicSearchKey') || 'q') + '=');
    config.serverPrefix = literal(code, 'serverPrefix') || 'm';
  }
  if (theme === 'sinmh') config.desktop = /pageListUrl.*= baseUrl/.test(code);
  if (theme === 'liliana') config.post = /usesPostSearch.*true/.test(code);
  for (const mode of ['popular', 'latest', 'search']) {
    if (typeof config[mode] !== 'string') continue;
    let route = config[mode];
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
    config[mode] = route.replace(/\?(s|q)=/, (_, key) => '?' + (literal(code, 'searchParam') || key) + '=');
  }
  if (/supportsLatest\s*(?:get\(\)\s*)?=\s*false/.test(code)) delete config.latest;
  return { config, adapter: adapters[theme] };
}
