// Built-in catalog of the 10 standard drpy2 muban.js declarative templates.
// Pure declarative CSS selectors only — zero eval, zero js: hooks, zero hardcoded third-party domains.

export const STANDARD_UA = Object.freeze({
  MOBILE_UA: 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
  PC_UA: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  IOS_UA: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
  UC_UA: 'Mozilla/5.0 (Linux; U; Android 13; zh-CN; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
});

function freezeTemplate(template) {
  if (template.headers) Object.freeze(template.headers);
  if (template.二级 && typeof template.二级 === 'object') Object.freeze(template.二级);
  return Object.freeze(template);
}

export const MUBAN_CATALOG = Object.freeze({
  mxpro: freezeTemplate({
    title: '',
    host: '',
    url: '/vodshow/fyclass--------fypage---.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.navbar-items li:gt(1):lt(8);a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.tab-list.active;a.module-poster-item.module-item;.module-poster-item-title&&Text;.lazyload&&data-original;.module-item-note&&Text;a&&href',
    一级: 'body a.module-poster-item.module-item;a&&title;.lazyload&&data-original;.module-item-note&&Text;a&&href',
    二级: {
      title: 'h1&&Text;.module-info-tag&&Text',
      img: '.lazyload&&data-original',
      desc: '.module-info-item:eq(1)&&Text;.module-info-item:eq(2)&&Text;.module-info-item:eq(3)&&Text',
      content: '.module-info-introduction&&Text',
      tabs: '.module-tab-item',
      lists: '.module-play-list:eq(#id) a',
    },
    搜索: 'body .module-item;.module-card-item-title&&Text;.lazyload&&data-original;.module-item-note&&Text;a&&href;.module-info-item-content&&Text',
  }),

  mxone5: freezeTemplate({
    title: '',
    host: '',
    url: '/show/fyclass--------fypage---.html',
    searchUrl: '/search/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.nav-menu-items&&li;a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.module-list;.module-items&&.module-item;a&&title;img&&data-src;.module-item-text&&Text;a&&href',
    一级: '.module-items .module-item;a&&title;img&&data-src;.module-item-text&&Text;a&&href',
    二级: {
      title: 'h1&&Text;.tag-link&&Text',
      img: '.module-item-pic&&img&&data-src',
      desc: '.video-info-items:eq(0)&&Text;.video-info-items:eq(1)&&Text;.video-info-items:eq(2)&&Text;.video-info-items:eq(3)&&Text',
      content: '.vod_content&&Text',
      tabs: '.module-tab-item',
      lists: '.module-player-list:eq(#id) .scroll-content a',
    },
    搜索: '.module-items .module-search-item;a&&title;img&&data-src;.video-serial&&Text;a&&href',
  }),

  首图: freezeTemplate({
    title: '',
    host: '',
    url: '/vodtype/fyclass-fypage.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.myui-header__menu li.hidden-sm:gt(0):lt(5);a&&Text;a&&href;/(\\d+).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: 'ul.myui-vodlist.clearfix;li;a&&title;a&&data-original;.pic-text&&Text;a&&href',
    一级: '.myui-vodlist li;a&&title;a&&data-original;.pic-text&&Text;a&&href',
    二级: {
      title: '.myui-content__detail .title&&Text;.myui-content__detail p:eq(-2)&&Text',
      img: '.myui-content__thumb .lazyload&&data-original',
      desc: '.myui-content__detail p:eq(0)&&Text;.myui-content__detail p:eq(1)&&Text;.myui-content__detail p:eq(2)&&Text',
      content: '.content&&Text',
      tabs: '.nav-tabs:eq(0) li',
      lists: '.myui-content__list:eq(#id) li a',
    },
    搜索: '#searchList li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href;.detail&&Text',
  }),

  首图2: freezeTemplate({
    title: '',
    host: '',
    url: '/list/fyclass_fypage.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.stui-header__menu li:gt(0):lt(7);a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: 'ul.stui-vodlist.clearfix;li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href',
    一级: '.stui-vodlist li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href',
    二级: {
      title: '.stui-content__detail .title&&Text;.stui-content__detail p:eq(-2)&&Text',
      img: '.stui-content__thumb .lazyload&&data-original',
      desc: '.stui-content__detail p:eq(0)&&Text;.stui-content__detail p:eq(1)&&Text;.stui-content__detail p:eq(2)&&Text',
      content: '.detail&&Text',
      tabs: '.stui-pannel__head h3',
      lists: '.stui-content__playlist:eq(#id) li a',
    },
    搜索: 'ul.stui-vodlist__media:eq(0) li,ul.stui-vodlist:eq(0) li,#searchList li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href;.text-muted:eq(-1)&&Text',
  }),

  短视: freezeTemplate({
    title: '',
    host: '',
    url: '/channel/fyclass-fypage.html',
    searchUrl: '/search.html?wd=**',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.menu_bottom&&ul&&li;a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.list_vod;li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href',
    一级: '.list_vod li;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href',
    二级: {
      title: 'h1&&Text;.content_min&&ul&&li:eq(0)&&Text',
      img: '.lazyload&&data-original',
      desc: '.content_min&&ul&&li:eq(1)&&Text;.content_min&&ul&&li:eq(2)&&Text;.content_min&&ul&&li:eq(3)&&Text',
      content: '.content_desc&&span&&Text',
      tabs: '.play_source_tab&&a',
      lists: '.content_playlist:eq(#id) li a',
    },
    搜索: '.searchlist_item;a&&title;.lazyload&&data-original;.pic-text&&Text;a&&href',
  }),

  短视2: freezeTemplate({
    title: '',
    host: '',
    url: '/vodshow/fyclass--------fypage---.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.flex.around .nav-link;a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: false,
    推荐: '.list-vod.flex .public-list-box;a&&title;.lazy&&data-src;.public-list-prb&&Text;a&&href',
    一级: '.public-list-box;a&&title;.lazy&&data-src;.public-list-prb&&Text;a&&href',
    二级: {
      title: '.slide-info-title&&Text;.slide-info:eq(2)--strong&&Text',
      img: '.detail-pic&&data-src',
      desc: '.fraction&&Text;.slide-info-remarks:eq(1)&&Text;.slide-info-remarks:eq(2)&&Text;.slide-info:eq(2)--strong&&Text;.slide-info:eq(1)--strong&&Text',
      content: '#height_limit&&Text',
      tabs: '.anthology.wow.fadeInUp.animated&&.swiper-wrapper&&a',
      lists: '.anthology-list-box:eq(#id) li a',
    },
    搜索: '.public-list-box;a&&title;.lazy&&data-src;.public-list-prb&&Text;a&&href',
  }),

  海螺2: freezeTemplate({
    title: '',
    host: '',
    url: '/vodshow/fyclass--------fypage---.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.hl-nav li:gt(0);a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.hl-vod-list;li;a&&title;a&&data-original;.remarks&&Text;a&&href',
    一级: '.hl-vod-list li;a&&title;a&&data-original;.remarks&&Text;a&&href',
    二级: {
      title: '.hl-dc-title&&Text;.hl-col-xs-12&&em&&Text',
      img: '.hl-lazy&&data-original',
      desc: '.hl-col-xs-12:eq(1)&&Text;.hl-col-xs-12:eq(2)&&Text;.hl-col-xs-12:eq(3)&&Text',
      content: '.hl-content-text&&Text',
      tabs: '.hl-plays-from a',
      lists: '.hl-plays-list:eq(#id) li a',
    },
    搜索: '.hl-list-item;a&&title;a&&data-original;.remarks&&Text;a&&href',
  }),

  海螺3: freezeTemplate({
    title: '',
    host: '',
    url: '/vodshow/fyclass--------fypage---.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.nav-list li:gt(0):lt(7);a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.hl-vod-list;li;a&&title;a&&data-original;.hl-pic-text&&Text;a&&href',
    一级: '.hl-vod-list li;a&&title;a&&data-original;.hl-pic-text&&Text;a&&href',
    二级: {
      title: '.hl-dc-title&&Text;.hl-dc-sub&&Text',
      img: '.hl-item-thumb&&data-original',
      desc: '.hl-full-box&&ul li:eq(1)&&Text;.hl-full-box&&ul li:eq(2)&&Text;.hl-full-box&&ul li:eq(3)&&Text',
      content: '.hl-content-text&&Text',
      tabs: '.hl-plays-from a',
      lists: '.hl-plays-list:eq(#id) li a',
    },
    搜索: '.hl-list-item;a&&title;.hl-item-thumb&&data-original;.hl-pic-text&&Text;a&&href',
  }),

  vfed: freezeTemplate({
    title: '',
    host: '',
    url: '/index.php/vod/show/id/fyclass/page/fypage.html',
    searchUrl: '/index.php/vod/search/page/fypage/wd/**.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.fed-pops-navbar&&ul.fed-part-rows&&a;a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: 'ul.fed-list-info.fed-part-rows;li;a.fed-list-title&&Text;a&&data-original;.fed-list-remarks&&Text;a&&href',
    一级: '.fed-list-info&&li;a.fed-list-title&&Text;a&&data-original;.fed-list-remarks&&Text;a&&href',
    二级: {
      title: 'h1.fed-part-eone&&Text;.fed-deta-content&&.fed-part-rows&&li&&Text',
      img: '.fed-list-info&&a&&data-original',
      desc: '.fed-deta-content&&.fed-part-rows&&li:eq(1)&&Text;.fed-deta-content&&.fed-part-rows&&li:eq(2)&&Text;.fed-deta-content&&.fed-part-rows&&li:eq(3)&&Text',
      content: '.fed-part-esan&&Text',
      tabs: '.fed-drop-boxs&&.fed-part-rows&&li',
      lists: '.fed-play-item:eq(#id)&&ul:eq(1)&&li a',
    },
    搜索: '.fed-deta-info;h1&&Text;.fed-lazy&&data-original;.fed-list-remarks&&Text;a&&href',
  }),

  默认: freezeTemplate({
    title: '',
    host: '',
    url: '/vodshow/fyclass--------fypage---.html',
    searchUrl: '/vodsearch/**----------fypage---.html',
    searchable: 2,
    quickSearch: 0,
    filterable: 0,
    headers: { 'User-Agent': 'MOBILE_UA' },
    class_parse: '.nav li;a&&Text;a&&href;.*/(.*?).html',
    play_parse: true,
    limit: 6,
    double: true,
    推荐: '.vodlist;li;a&&title;a&&data-original;.pic_text&&Text;a&&href',
    一级: '.vodlist li;a&&title;a&&data-original;.pic_text&&Text;a&&href',
    二级: {
      title: 'h1&&Text;.data:eq(0)&&Text',
      img: '.lazyload&&data-original',
      desc: '.data:eq(1)&&Text;.data:eq(2)&&Text;.data:eq(3)&&Text',
      content: '.detail_content&&Text',
      tabs: '.play_source_tab a',
      lists: '.content_playlist:eq(#id) li a',
    },
    搜索: '.searchlist_item;a&&title;.lazyload&&data-original;.pic_text&&Text;a&&href',
  }),
});

export const MUBAN_NAMES = Object.freeze(Object.keys(MUBAN_CATALOG));

export function getMubanTemplate(name) {
  if (typeof name !== 'string') return null;
  const trimmed = name.trim();
  if (!trimmed || !Object.hasOwn(MUBAN_CATALOG, trimmed)) return null;
  return MUBAN_CATALOG[trimmed];
}

export function resolveMubanRule(rawRule) {
  const name = typeof rawRule?.模板 === 'string' ? rawRule.模板.trim() : '';
  const base = getMubanTemplate(name);
  if (!base) {
    return {
      template: null,
      rule: clonePlainObject(rawRule),
    };
  }
  const merged = {
    ...clonePlainObject(base),
    ...clonePlainObject(rawRule),
    模板: name,
  };
  if (base.headers || (rawRule.headers && typeof rawRule.headers === 'object' && !Array.isArray(rawRule.headers))) {
    merged.headers = {
      ...(base.headers ? { ...base.headers } : {}),
      ...(rawRule.headers && typeof rawRule.headers === 'object' && !Array.isArray(rawRule.headers) ? rawRule.headers : {}),
    };
  }
  if (base.二级 && rawRule.二级 && typeof rawRule.二级 === 'object' && !Array.isArray(rawRule.二级)) {
    merged.二级 = {
      ...base.二级,
      ...rawRule.二级,
    };
  }
  return {
    template: name,
    rule: merged,
  };
}

export function normalizeHeaders(headers) {
  const out = {};
  if (!headers || typeof headers !== 'object' || Array.isArray(headers)) return out;
  for (const [key, value] of Object.entries(headers)) {
    if (typeof key !== 'string' || !key.trim() || /[\s:\r\n]/.test(key)) continue;
    if (/cookie|authorization|token|api[-_]?key|secret|^host$/i.test(key)) continue;
    if (typeof value !== 'string') continue;
    const trimmed = value.trim();
    if (/[\r\n]/.test(trimmed)) continue;
    if (Object.hasOwn(STANDARD_UA, trimmed)) {
      out[key] = STANDARD_UA[trimmed];
    } else if (trimmed) {
      out[key] = trimmed;
    }
  }
  return out;
}

function clonePlainObject(value) {
  if (value === null || typeof value !== 'object') return value;
  if (Array.isArray(value)) return value.map(clonePlainObject);
  const out = {};
  for (const [k, v] of Object.entries(value)) {
    if (k === '__proto__' || k === 'constructor' || k === 'prototype') continue;
    out[k] = clonePlainObject(v);
  }
  return out;
}
