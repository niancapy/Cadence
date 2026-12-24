import { readFileSync } from 'node:fs';
import * as decoders from './codecs.mjs';
import { validateImageTransform } from '../lib/verifier.mjs';
import { keyCodec } from '../lib/key-codec.mjs';

const { $defs } = JSON.parse(readFileSync(new URL('../../../shared/protocol/protocol.v1.json', import.meta.url)));
const invalidText = ['SafeText', 'DisplayText', 'PlainText'].map(key => $defs[key].not.pattern).join('|');

// Only these functions and serialized configuration enter QuickJS.
function install(manifest, config, keyCodec, adapter, invalidText, codecs, validateTransform) {
  'use strict';
  globalThis.manifest = manifest;
  const base = manifest.baseUrl.replace(/\/$/, '');
  const origin = base.match(/^https?:\/\/[^/]+/)[0];
  const { encodeKey, decodeKey } = keyCodec(cadence.crypto);
  const headers = { Referer: base + '/', ...config.headers };
  for (const name of config.removeHeaders || []) delete headers[name];

  function plain(value) {
    const label = (value || '').replace(/\s+/g, ' ').trim();
    return invalidText.test(label) ? '' : label;
  }

  function headersFor(url, values = headers, media = false) {
    const copy = { ...values };
    if (!url.startsWith(origin + '/')) {
      for (const key of Object.keys(copy)) {
        const allowed = media ? /^(?:referer|origin|accept|accept-language|user-agent|content-type|x-requested-with)$/i.test(key)
          : !/cookie|authorization|token|api-key|secret/i.test(key);
        if (!allowed) delete copy[key];
      }
    }
    return copy;
  }

  function absolute(value) {
    if (!value) return '';
    if (typeof value !== 'string' || /[\x00-\x1f\x7f]/.test(value)) throw Error('Invalid media URL');
    if (value.startsWith('//')) value = origin.split(':')[0] + ':' + value;
    if (value.startsWith('/')) value = origin + value;
    if (!/^[a-zA-Z][\w+.-]*:/.test(value)) value = base + '/' + value;
    if (!/^https?:\/\/[^/?#@\s\\]+(?:[/?]|$)/i.test(value) || /[\s\\]/.test(value)) throw Error('Invalid media URL');
    return value;
  }

  function pathOf(value) {
    const url = absolute(value).split('#')[0];
    if (!url.startsWith(origin + '/')) throw Error('Foreign logical path');
    return url.slice(origin.length);
  }

  async function request(url, body, extra = {}) {
    if (config.optInCookie && await cadence.storage.get('showR18Default') === true) {
      extra = { ...extra, Cookie: config.optInCookie };
    }
    const options = { headers: headersFor(absolute(url), { ...headers, ...extra }) };
    if (body !== undefined) options.headers['Content-Type'] ??= 'application/x-www-form-urlencoded';
    for (const name of config.removeHeaders || []) delete options.headers[name];
    const response = body === undefined
      ? await cadence.http.get(absolute(url), options)
      : await cadence.http.post(absolute(url), body, options);
    if (response.status < 200 || response.status >= 300) throw Error('HTTP ' + response.status);
    return response;
  }

  async function html(url, body, extra) {
    const response = await request(url, body, extra);
    return cadence.html.parse(response.body, response.url || absolute(url));
  }

  async function json(url, body, extra) {
    return JSON.parse((await request(url, body, extra)).body);
  }

  async function first(node, selector) {
    return selector ? node.selectFirst(selector) : node;
  }

  async function text(node, selector) {
    const field = await first(node, selector);
    return field?.text().trim() || field?.attr('content') || '';
  }

  function attr(node, name) {
    if (!node?.attr(name)) return '';
    if (/[\x00-\x1f\x7f]/.test(node.attr(name))) throw Error('Invalid media URL');
    return node.absUrl(name) || node.attr(name).trim();
  }

  function image(node, name) {
    for (const key of [...[name].flat(), 'data-src', 'data-original', 'data-lazy-src', 'data-cfsrc', 'src', 'content']) {
      if (key && node?.attr(key) && !node.attr(key).startsWith('data:')) return attr(node, key);
    }
    return '';
  }

  function format(template, page, keyword, encode = true) {
    return template.replace(/\{paged:([^{}]*(?:\{(?:page0?|offset1?:\d+)\}[^{}]*)*)\}/g, (_, part) => page > 1 ? part : '')
      .replaceAll('{paged}', page > 1 ? 'page/' + page + '/' : '')
      .replaceAll('{page}', page).replaceAll('{page0}', page - 1)
      .replace(/\{offset(1)?(?::(\d+))?\}/g, (_, one, size) => (page - 1) * (size || config.size || 20) + (one ? 1 : 0))
      .replace(/\{(q|trim)\}/g, (_, type) => {
        const value = type === 'trim' ? keyword.trim() : keyword;
        return encode ? encodeURIComponent(value) : value;
      });
  }

  function form(mode, page, keyword) {
    const fields = config.forms?.[mode] || config.jsonBodies?.[mode];
    if (!fields) return;
    const body = Object.create(null);
    for (const [key, value] of Object.entries(fields)) {
      if (typeof value !== 'string') body[key] = value;
      else {
        const field = format(value, page, keyword, false);
        body[key] = config.numeric?.[mode]?.includes(key) ? Number(field) : field;
      }
    }
    return config.jsonBodies?.[mode] ? JSON.stringify(body) : body;
  }

  async function cards(doc, mode, coverImage = image) {
    const rows = [];
    for (const node of await doc.select(config[mode + 'Selector'] || config.items)) {
      const link = node.hasAttr(config.linkAttr || 'href') ? node : await first(node, config[mode + 'Link'] || config.link || 'a[href]');
      const cover = await first(node, config.listCover || 'img');
      const url = config.linkPrefix ? config.linkPrefix + link.attr(config.linkAttr) : attr(link, config.linkAttr || 'href');
      const label = config[mode + 'Title'] || config.listTitle;
      const title = (label && await text(node, label)) || link?.attr('title') || link?.text().trim() || cover?.attr('alt');
      if (url && title) rows.push({ url, title, cover: await coverImage(cover, config.coverAttr) });
    }
    const next = config[mode + 'Next'] || config.next || 'a[rel=next], a.next, .pagination .next a';
    return { rows, hasNextPage: !!await doc.selectFirst(next) || rows.length === config.size };
  }

  async function chapters(doc) {
    const rows = [];
    for (const node of await doc.select(config.chapters)) {
      let link;
      if (config.chapterLink === 'a:not(:has(img))') {
        for (const anchor of await node.select('a[href]')) {
          if (!await anchor.selectFirst('img')) {
            link = anchor;
            break;
          }
        }
      } else link = node.hasAttr('href') ? node : await first(node, config.chapterLink || 'a[href]');
      const url = attr(link, config.chapterAttr || 'href');
      const title = (config.chapterName && await text(node, config.chapterName)) || link?.text() || link?.attr('title');
      if (url && title) {
        const row = { url, title };
        if (config.dateFormat && config.dateSelector) {
          const dateText = await text(node, config.dateSelector);
          const values = dateText.match(/\d+/g);
          const fields = config.dateFormat.match(/y+|u+|M+|d+/g);
          if (values?.length === 3 && fields?.length === 3 && !config.dateFormat.includes('MMM')) {
            const parts = Object.fromEntries(fields.map((name, i) => [name[0], Number(values[i])]));
            const year = parts.y || parts.u;
            const date = new Date(Date.UTC(year, parts.M - 1, parts.d));
            if (year >= 1000 && date.getUTCMonth() === parts.M - 1 && date.getUTCDate() === parts.d) {
              row.updated_at_ms = date.getTime();
            }
          }
        }
        rows.push(row);
      }
    }
    return rows;
  }

  async function details(doc, url) {
    const title = await text(doc, config.title || 'h1, meta[property="og:title"]');
    const cover = image(await doc.selectFirst(config.cover || 'meta[property="og:image"], .cover img'));
    const desc = await text(doc, config.desc || 'meta[name=description], .description');
    const author = config.author ? await text(doc, config.author) : '';
    let list;
    if (config.single) list = [{ title, url }];
    else if (config.totalSelector) {
      const form = await doc.selectFirst(config.totalSelector);
      const count = form ? Number(form.attr('data-total')) : 1;
      if (!Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid part count');
      list = Array.from({ length: count }, (_, i) => ({
        title: 'Page ' + (count - i), url: i === count - 1 ? url : url.replace(/\/$/, '') + '/' + (count - i),
      }));
    } else if (config.partSelector) {
      const nodes = await doc.select(config.partSelector);
      const count = nodes.length ? Number(nodes.at(-1).text()) : 1;
      if (!Number.isInteger(count) || count < 1 || count > 10000) throw Error('Invalid part count');
      list = Array.from({ length: count }, (_, i) => ({ title: 'Part ' + (count - i), url: url.replace(/\/$/, '') + '/' + (count - i) }));
    } else {
      list = await paginated(doc, config.chapterNext, chapters);
      if (!list.length && config.singleFallback) list.push({ title: config.singleFallback, url });
    }
    return { title, cover, desc, author, chapters: list };
  }

  async function paginated(doc, selector, extract) {
    const rows = await extract(doc);
    if (!selector) return rows;
    const seen = new Set();
    let next = attr(await doc.selectFirst(selector), 'href');
    while (next) {
      const path = pathOf(next);
      if (seen.has(path)) throw Error('Invalid pagination');
      seen.add(path);
      const page = await html(path);
      rows.push(...await extract(page));
      next = attr(await page.selectFirst(selector), 'href');
    }
    return rows;
  }

  async function imageList(doc) {
    const urls = [];
    for (const element of await doc.select(config.pages)) {
      const img = element.tag === 'img' || config.pageAttr ? element : await element.selectFirst('img');
      const url = config.pageOverride ? attr(img, config.pageAttr) : image(img, config.pageAttr);
      if (url) {
        const src = config.upgradeHttp ? url.replace(/^http:/, 'https:') : url;
        urls.push(config.imageReplace ? src.replace(...config.imageReplace) : src);
      }
    }
    return urls;
  }

  async function images(doc, chapter) {
    if (config.locked && await doc.selectFirst(config.locked)) throw Error('Restricted chapter');
    const links = config.pageNumbers && await doc.select(config.pageNumbers);
    const urls = await paginated(doc, config.pageNext, imageList);
    if (links) {
      const last = links.reduce((max, node) => Math.max(max, Number(node.text()) || 0), 1);
      if (!Number.isInteger(last) || last > 10000) throw Error('Invalid page count');
      for (let page = 2; page <= last; page++) {
        const next = await html(chapter.replace(/\/$/, '') + '/' + page);
        urls.push(...await imageList(next));
      }
    }
    return urls;
  }

  const custom = adapter({ base, origin, config, manifest, headers, html, json, request, cards, details,
    chapters, images, text, image, attr, format, form, pathOf, absolute, codecs, ...codecs });

  function mediaHeaders(url, extra) {
    const defaults = config.imageHeaders && (!config.foreignImages || !url.startsWith(origin + '/'))
      ? config.imageHeaders : headers;
    return headersFor(url, { ...defaults, ...extra }, true);
  }

  function coverFields(row) {
    const cover = absolute(row.cover);
    const fields = { cover, coverHeaders: config.foreignImages ? mediaHeaders(cover) : headersFor(cover) };
    if (cover && row.coverTransform !== undefined) fields.coverTransform = validateTransform(row.coverTransform);
    return fields;
  }

  async function browse(mode, page, keyword = '') {
    let result;
    if (custom.list) result = await custom.list(mode, page, keyword);
    else {
      const route = format(config[mode], page, keyword);
      const url = route.startsWith('/') ? base + route : route;
      const extra = config.jsonBodies?.[mode] ? { 'Content-Type': 'application/json' } : {};
      const body = form(mode, page, keyword);
      result = await cards(await html(url, body, extra), mode);
    }
    const items = [];
    const ids = new Set();
    const filter = config.languageFilter;
    for (const row of result.rows) {
      if (filter?.suffix && row.title.endsWith(filter.suffix) === filter.exclude) continue;
      const path = pathOf(row.url);
      const mediaId = await encodeKey(config.lowercase ? path.toLowerCase() : path);
      if (ids.has(mediaId)) continue;
      const title = plain(row.title);
      if (!title) throw Error('Missing title');
      ids.add(mediaId);
      items.push({ mediaId, title, remark: '', ...coverFields(row) });
    }
    return { items, hasNextPage: !!result.hasNextPage };
  }

  if (config.popular) globalThis.getPopular = async (page = 1) => browse('popular', page);
  if (config.latest) globalThis.getLatest = async (page = 1) => browse('latest', page);
  globalThis.search = async (keyword, page = 1, filters = {}) => browse('search', page, keyword);
  globalThis.getDetail = async id => {
    const path = await decodeKey(id);
    const manga = custom.detail ? await custom.detail(path) : await details(await html(path), path);
    const list = [];
    const ids = new Set();
    for (const row of config.reverse ? [...manga.chapters].reverse() : manga.chapters) {
      const chapterPath = pathOf(row.url);
      const chapter_id = await encodeKey(config.chapterUrlReplace ? chapterPath.replace(...config.chapterUrlReplace) : chapterPath);
      if (ids.has(chapter_id)) continue;
      ids.add(chapter_id);
      if (!plain(row.title)) throw Error('Missing chapter title');
      list.push({ chapter_id, title: plain(row.title), index: list.length, updated_at_ms: row.updated_at_ms });
    }
    if (!list.length || !plain(manga.title)) throw Error('Missing details or chapters');
    return { title: plain(manga.title), ...coverFields(manga),
      tags: manga.tags && [...new Set(manga.tags.map(plain).filter(Boolean))],
      desc: plain(manga.desc), author: plain(manga.author), chapters: list };
  };
  globalThis.getChapterPages = async (comicId, chapterId) => {
    const comic = await decodeKey(comicId);
    const chapter = await decodeKey(chapterId);
    let urls;
    if (custom.pages && !config.pageOverride) urls = await custom.pages(chapter, comic);
    else if (config.landingRedirect) {
      let response = await request(chapter);
      const go = response.url.match(/[?&]go=([^&]+)/)?.[1];
      if (go) response = await request(pathOf(decodeURIComponent(go)));
      if (/[?&]go=/.test(response.url)) throw Error('Restricted chapter');
      urls = await images(await cadence.html.parse(response.body, response.url), chapter);
    } else urls = await images(await html(chapter), chapter);
    if (!urls.length) throw Error('Missing pages');
    return { pages: urls.map((page, index) => {
      const url = absolute(typeof page === 'string' ? page : page?.url);
      if (!url) throw Error('Invalid page');
      const result = { index, url, httpHeaders: mediaHeaders(url, page.httpHeaders) };
      if (page.imageTransform !== undefined) result.imageTransform = validateTransform(page.imageTransform);
      return result;
    }) };
  };
}

function standard() {
  return {};
}

// Skip strings, escapes, comments and Jsoup regex arguments before matching bare URL values.
const selectorToken = /\\.|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|:(?:matches|containsOwn|contains)\((?:\\.|[^()\\]|\([^()]*\))*\)|(\[\s*[\w-]+\s*[*^$~|]?=\s*)((?!=)(?:\\.|[^\s\\[\]"'()])+)((?:\s+[is])?\s*\])/gi;
const selectorFields = new Set([
  'items', 'link', 'next', 'listTitle', 'listCover', 'title', 'cover', 'author', 'desc', 'chapters',
  'chapterLink', 'chapterName', 'chapterNext', 'partSelector', 'totalSelector', 'pages', 'pageNext', 'pageNumbers', 'dateSelector', 'locked',
]);
function normalizeSelector(css) {
  return css.replace(selectorToken, (token, prefix, value, suffix) =>
    prefix && /[/?:.=&%#]/.test(value) ? prefix + '"' + value + '"' + suffix : token);
}

export function render(manifest, { config, adapter = standard, codecs = [], imageTransform, ownsHeaders }) {
  config = { ...config };
  for (const [key, value] of Object.entries(config)) {
    if (typeof value === 'string' &&
        (selectorFields.has(key) || /^(popular|latest|search)(Selector|Title|Next|Link)$/.test(key))) {
      config[key] = normalizeSelector(value);
    }
  }
  const capabilities = ['popular', 'latest'].filter(mode => config[mode]);
  manifest.capabilities = [...capabilities, 'search', 'detail', 'pages'];
  const helpers = [...new Set(codecs)].map(name => {
    if (!Object.hasOwn(decoders, name)) throw Error('Invalid codec');
    return decoders[name].toString();
  });
  if (ownsHeaders) config.ownsHeaders = true;
  const validate = imageTransform || /(?:image|cover)Transform/.test(adapter.toString()) ? validateImageTransform : 'undefined';
  return [...helpers, ''].join('\n') + '(' + install.toString() + ')(\n' + JSON.stringify(manifest, null, 2) + ',\n' +
    JSON.stringify(config, null, 2) + ',\n' + keyCodec.toString() + ',\n' + adapter.toString() +
    ',\nnew RegExp(' + JSON.stringify(invalidText) + ', "u"), {' + codecs.join(', ') + '}, ' + validate + ');\n';
}
