import { blocks, literal } from '../lib/source-scanner.mjs';
import { restProfile } from './rest.mjs';

export function extractHeaders(code, baseUrl) {
  const headers = {};
  for (const match of code.matchAll(/\b(?:add|set|header|addHeader)\(\s*"([\w-]+)"\s*,\s*"([^"]*)"/g)) {
    const [, key, raw] = match;
    if (!/^(?:Referer|Origin|User-Agent|Accept-Language|X-Requested-With|Accept)$/i.test(key)) continue;
    const value = raw.replace(/\$(?:baseUrl|\{baseUrl\})/g, baseUrl);
    if (!/[$\r\n]/.test(value)) headers[key] = value;
  }
  return headers;
}

function functions(code) {
  const methods = {};
  for (const block of blocks(code, /\bfun\s+(\w+)\s*\([^(){}]*\)\s*(?::\s*[\w<>?,. ]+)?\s*\{/g)) {
    methods[block.name] = block.body;
  }
  for (const match of code.matchAll(/\bfun\s+(\w+)\s*\([^(){}\n]*\)\s*(?::\s*[\w<>?,. ]+)?\s*=\s*([^\n]+(?:\n\s*\.[^\n]+)*)/g)) {
    let expression = match[2];
    if (/\{[^}]*$/.test(expression)) {
      const lambda = blocks(code.slice(match.index), /\{/g, true)[0];
      if (lambda) expression += '\n' + lambda.body;
    }
    methods[match[1]] = expression;
  }
  return methods;
}

function route(body) {
  const path = body?.match(/(?:\b(?:GET|get|POST|post)\(\s*|(?:val\s+(?:url|builder)\s*=|return)\s*|^)"((?:\$(?:baseUrl|\{baseUrl\}))?\/[^"]*)"/)?.[1];
  if (!path) return;
  const query = [...body.matchAll(/addQueryParameter\("([\w-]+)",\s*(query|page|keyword)(?:\.(?:toString|trim)\(\))?\)/g)]
    .map(([, key, value]) => key + '=' + (value === 'page' ? '{page}' : '{q}'));
  const url = path.replace(/^\$(?:baseUrl|\{baseUrl\})/, '').replace(/\$\{?page\b\}?/g, '{page}')
    .replace(/\$\{?(?:query|keyword)\b\}?/g, '{q}') + (query.length ? (path.includes('?') ? '&' : '?') + query.join('&') : '');
  if (!url.includes('$')) return url;
}

function resolveList(methods, body) {
  const call = body?.match(/(?:return\s+|^)(\w+)\((?:document|doc|response|client\.get)/);
  return methods[call?.[1]] || body;
}

const css = body => body?.match(/\.select\("([^"]+)"\)/)?.[1];
const child = body => body?.match(/\.select(?:First)?\("([^"]+)"\)/)?.[1];
const attr = body => body?.match(/\.(?:absUrl|attr)\("(?:abs:)?([^"]+)"\)/)?.[1];

function jsonAdapter({ config, base, json, format, form }) {
  const field = (row, key) => key ? key.split('.').reduce((value, part) => value[part], row) : row;
  return {
    async list(mode, page, keyword) {
      const data = await json(base + format(config[mode], page, keyword), form(mode, page, keyword));
      return { rows: field(data, config.rows).map(row => ({
        title: field(row, config.listTitle), url: field(row, config.url), cover: config.cover && field(row, config.cover),
      })), hasNextPage: !!data.hasNextPage };
    },
    async detail(path) {
      const data = await json(path);
      return { title: field(data, config.title), desc: data.description,
        chapters: field(data, config.chapters).map(ch => ({ url: field(ch, config.chapterUrl), title: field(ch, config.chapterTitle) })) };
    },
    async pages(path) {
      const data = await json(path);
      return field(data, config.pages).map(page => field(page, config.image));
    },
  };
}

function parseJson(methods, config) {
  const list = methods.getSearchMangaList;
  const detail = methods.getMangaUpdate;
  const pages = methods.getPageList;
  if (![list, detail, pages].every(method => method?.includes('parseAs<'))) return;
  const mapping = body => body.match(/(?:parseAs<[^()]+>\(\)|\b\w+)\.([\w.]+?)\.map(?:Indexed)?\s*\{/)?.[1];
  const field = (body, key) => body.match(new RegExp('\\b(?:' + key + ')\\s*=\\s*\\w+\\.([\\w.]+)'))?.[1];
  const chapterPart = detail.slice(detail.indexOf('.map'));
  const fields = {
    rows: mapping(list), url: field(list, 'url'), listTitle: field(list, 'title'),
    title: field(detail, 'title'), chapters: mapping(detail), chapterUrl: field(chapterPart, 'url'),
    chapterTitle: field(chapterPart, 'title|name'), pages: mapping(pages),
  };
  if (Object.values(fields).some(value => !value)) return;
  return { config: { ...config, ...fields, cover: field(list, 'thumbnailUrl'), image: field(pages, 'imageUrl') }, adapter: jsonAdapter };
}

export function transpile({ code }, source) {
  const profile = restProfile(code, source);
  if (profile) return profile;
  if (/\b(?:Interceptor|addInterceptor|addNetworkInterceptor|GraphQL|parseAsProto)\b/.test(code)) return { reason: 'custom_interceptor_or_protocol' };
  if (!/\b(?:ParsedHttpSource|KeiSource|HttpSource)\b/.test(code)) return { reason: 'unknown_source_class' };
  if (code.includes('.content a.gallery-item[href]') && code.includes('a.tile[href]') && code.includes('div.item')) {
    return { config: {
      popular: '/{paged}', search: '/search/{q}/', items: 'div.item', link: 'a.tile[href]', listTitle: '.item-link-text',
      title: 'title', single: true, pages: '.content a.gallery-item[href]', pageAttr: 'href',
    } };
  }
  if (code.includes('div.readForm img') && code.includes('a.chapteritem') && code.includes('#rankList_2 > a')) {
    return { config: {
      popular: '/rank', latest: '/booklist?tag=%E5%85%A8%E9%83%A8&area=-1&end=-1&last=1&page={page}', search: '/search?keyword={q}',
      items: '#rankList_2 > a', latestSelector: 'div.manga-list-2-cover a', searchSelector: 'ul.book-list div.book-list-cover a',
      title: 'p.detail-main-info-title', cover: 'div.detail-main-cover img', chapters: '#detail-list-select li a.chapteritem',
      pages: 'div.readForm img', pageAttr: 'src',
    } };
  }
  if (code.includes('#m_r_imgbox_0 img[data-src]') && code.includes('a.module-poster-item') && code.includes('a.module-play-list-link')) {
    return { config: {
      popular: '/bookcata/all/ob/hits/st/all/page/{page}', latest: '/bookcata/all/ob/time/st/all/page/{page}',
      search: '/search/{q}/ob/time/st/all/page/{page}', items: 'a.module-poster-item', listTitle: '.module-poster-item-title',
      title: '.module-info-heading h1', cover: '.module-info-poster img', chapters: 'a.module-play-list-link',
      pages: '#m_r_imgbox_0 img[data-src]', pageAttr: 'data-src',
    } };
  }
  if (code.includes('#m_r_imgbox_0 img[data-src]') && code.includes('#mh-chapter-list-ol-0 li a') && code.includes('ul.col_3_1 > li')) {
    return { config: {
      popular: '/ranking', latest: '/update', search: '/search/{q}/{paged}', items: 'div.itemBox', link: 'a.title',
      searchSelector: 'ul.col_3_1 > li', searchLink: 'a[href]', title: 'h1', chapters: '#mh-chapter-list-ol-0 li a',
      pages: '#m_r_imgbox_0 img[data-src]', pageAttr: 'data-src',
    } };
  }
  if (code.includes('article.series-card') && code.includes('.reader-pages > img') && code.includes('$saymanhwaLang')) {
    const locale = ({ pt: 'pt-br', zh: 'zh-cn', 'zh-Hans': 'zh-cn', 'zh-Hant': 'zh-tw' })[source.lang] || source.lang;
    return { config: {
      popular: '/' + locale + '/popular?page={page}', latest: '/' + locale + '/latest?page={page}',
      search: '/' + locale + '/series?q={q}&page={page}', items: 'article.series-card', link: '.series-card-body h2 a',
      title: 'h1', cover: '.series-v72-cover img', desc: '.series-v72-description',
      chapters: '.series-v72-chapter-list > a.series-v72-chapter-row', pages: '.reader-pages > img',
    } };
  }
  const methods = functions(code);
  const config = {};
  const routes = [
    ['popular', 'popularManga', 'getPopularMangaList'],
    ['latest', 'latestUpdates', 'getLatestMangaList'],
    ['search', 'searchManga', 'getSearchMangaList'],
  ];
  for (const [mode, prefix, method] of routes) {
    const body = methods[prefix + 'Request'] || methods[prefix + 'Url'] || methods[method];
    if (!body) continue;
    if (/\b(?:post|POST)\(/.test(body)) {
      const fields = [...body.matchAll(/\.add\("([\w-]+)",\s*(query|keyword|page(?:\.toString\(\))?|"[^"$]*")\)/g)];
      if (!fields.length || fields.length !== (body.match(/\.add\(/g) || []).length) return { reason: 'custom_post_body' };
      config.forms ??= {};
      config.forms[mode] = Object.fromEntries(fields.map(([, key, value]) => {
        if (value.startsWith('"')) return [key, value.slice(1, -1)];
        return [key, value.startsWith('page') ? '{page}' : '{q}'];
      }));
    }
    config[mode] = route(body);
    const list = resolveList(methods, methods[method]);
    config[mode + 'Selector'] = literal(code, prefix + 'Selector') || css(list);
    config[mode + 'Next'] = literal(code, prefix + 'NextPageSelector');
    const parse = methods[prefix + 'FromElement'] || list;
    config[mode + 'Link'] = child(parse?.match(/(?:setUrlWithoutDomain|url\s*=|val\s+link\s*=)[^\n]*/)?.[0]);
    config[mode + 'Title'] = child(parse?.match(/title\s*=[^\n]*/)?.[0]);
  }
  if (!config.search || !(config.search.includes('{q}') || Object.values(config.forms?.search || {}).includes('{q}'))) {
    return { reason: 'unresolved_search_request' };
  }
  const json = parseJson(methods, config);
  if (json) return json;
  if (methods.getSearchMangaList?.includes('parseAs<')) return { reason: 'unresolved_json_mapping' };
  const detail = methods.mangaDetailsParse || methods.getMangaUpdate;
  const pages = methods.pageListParse || methods.getPageList;
  const chapter = methods.chapterFromElement;
  config.items = config.popularSelector || config.searchSelector;
  config.link = config.popularLink;
  config.listTitle = config.popularTitle;
  const chapterBlock = methods.getMangaUpdate?.match(/(?:val\s+)?chapter(?:List|s)\s*=\s*[^\n]*/)?.[0];
  config.chapters = literal(code, 'chapterListSelector') || css(methods.chapterListParse || methods.parseChapterList || chapterBlock);
  config.chapterLink = child(chapter?.match(/(?:setUrlWithoutDomain|url\s*=|val\s+link\s*=)[^\n]*/)?.[0]);
  config.chapterName = child(chapter?.match(/name\s*=[^\n]*/)?.[0]);
  config.pages = css(pages);
  config.pageAttr = attr(pages);
  config.title = child(detail?.match(/title\s*=[^\n]*/)?.[0]) || detail?.match(/selectFirst\("([^"]*title[^"]*)"\).*title =/)?.[1];
  config.cover = child(detail?.match(/thumbnailUrl\s*=[^\n]*/)?.[0]);
  config.desc = child(detail?.match(/description\s*=[^\n]*/)?.[0]);
  const sharedList = /popularMangaSelector|popularMangaParse|parseManga/.test(methods.searchMangaSelector || methods.getSearchMangaList || '');
  if (!config.items || !config.chapters || !config.pages || !config.pageAttr || (!config.searchSelector && !sharedList) ||
      config.chapters.includes('$') || config.pageAttr === 'href') return { reason: 'unresolved_selectors' };
  if (/\b(?:while|when|Unpacker|parseAs|decrypt)\b/.test(pages)) return { reason: 'custom_page_logic' };
  return { config };
}
