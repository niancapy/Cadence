import { keyCodec } from '../lib/key-codec.mjs';

// Only these functions and serialized configuration enter QuickJS.
function install(manifest, config, keyCodec, adapter) {
  'use strict';
  globalThis.manifest = manifest;
  const base = manifest.baseUrl.replace(/\/$/, '');
  const origin = base.match(/^https?:\/\/[^/]+/)[0];
  const { encodeKey, decodeKey } = keyCodec(cadence.crypto);
  const headers = { Referer: base + '/', ...config.headers };

  function absolute(value) {
    if (!value) return '';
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
    const options = { headers: { ...headers, ...extra } };
    if (body !== undefined) options.headers['Content-Type'] = 'application/x-www-form-urlencoded';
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
    return node.absUrl(name) || node.attr(name).trim();
  }

  function image(node, name) {
    for (const key of [name, 'data-src', 'data-original', 'data-lazy-src', 'data-cfsrc', 'src', 'content']) {
      if (key && node?.attr(key) && !node.attr(key).startsWith('data:')) return attr(node, key);
    }
    return '';
  }

  function format(template, page, keyword) {
    return template.replaceAll('{page}', page).replaceAll('{offset}', (page - 1) * (config.size || 20))
      .replaceAll('{paged}', page > 1 ? 'page/' + page + '/' : '').replaceAll('{q}', encodeURIComponent(keyword));
  }

  function form(mode, page, keyword) {
    const fields = config.forms?.[mode];
    if (!fields) return;
    const body = {};
    for (const [key, value] of Object.entries(fields)) {
      if (value === '{q}') body[key] = keyword;
      else body[key] = value === '{page}' ? String(page) : value;
    }
    return body;
  }

  async function cards(doc, mode) {
    const rows = [];
    for (const node of await doc.select(config[mode + 'Selector'] || config.items)) {
      const link = node.hasAttr('href') ? node : await first(node, config[mode + 'Link'] || config.link || 'a[href]');
      const cover = await first(node, config.listCover || 'img');
      const url = attr(link, config.linkAttr || 'href');
      const label = config[mode + 'Title'] || config.listTitle;
      const title = (label && await text(node, label)) || link?.attr('title') || link?.text() || cover?.attr('alt');
      if (url && title) rows.push({ url, title, cover: image(cover, config.coverAttr) });
    }
    const next = config[mode + 'Next'] || config.next || 'a[rel=next], a.next, .pagination .next a';
    return { rows, hasNextPage: !!await doc.selectFirst(next) || rows.length === config.size };
  }

  async function chapters(doc) {
    const rows = [];
    for (const node of await doc.select(config.chapters)) {
      const link = node.hasAttr('href') ? node : await first(node, config.chapterLink || 'a[href]');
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
    const list = config.single ? [{ title, url }] : await chapters(doc);
    return { title, cover, desc, author, chapters: list };
  }

  async function images(doc) {
    const urls = [];
    for (const element of await doc.select(config.pages)) {
      const img = element.tag === 'img' || config.pageAttr ? element : await element.selectFirst('img');
      const url = image(img, config.pageAttr);
      if (url) urls.push(url);
    }
    return urls;
  }

  const custom = adapter({ base, origin, config, manifest, headers, html, json, request, cards, details,
    chapters, images, text, image, attr, format, form, pathOf, absolute });

  async function browse(mode, page, keyword = '') {
    const result = custom.list ? await custom.list(mode, page, keyword) :
      await cards(await html(base + format(config[mode], page, keyword), form(mode, page, keyword)), mode);
    const items = [];
    const ids = new Set();
    for (const row of result.rows) {
      const mediaId = await encodeKey(pathOf(row.url));
      if (ids.has(mediaId)) continue;
      if (!row.title?.trim()) throw Error('Missing title');
      ids.add(mediaId);
      items.push({ mediaId, title: row.title.trim(), cover: absolute(row.cover), remark: '', coverHeaders: { ...headers } });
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
    for (const row of manga.chapters) {
      const chapter_id = await encodeKey(pathOf(row.url));
      if (ids.has(chapter_id)) continue;
      ids.add(chapter_id);
      if (!row.title?.trim()) throw Error('Missing chapter title');
      list.push({ chapter_id, title: row.title.trim(), index: list.length, updated_at_ms: row.updated_at_ms });
    }
    if (!list.length || !manga.title?.trim()) throw Error('Missing details or chapters');
    return { title: manga.title.trim(), cover: absolute(manga.cover), coverHeaders: { ...headers },
      desc: manga.desc || '', author: manga.author || '', chapters: list };
  };
  globalThis.getChapterPages = async (comicId, chapterId) => {
    const comic = await decodeKey(comicId);
    const chapter = await decodeKey(chapterId);
    const urls = custom.pages ? await custom.pages(chapter, comic) : await images(await html(chapter));
    if (!urls.length) throw Error('Missing pages');
    return { pages: urls.map((url, index) => {
      if (!url) throw Error('Invalid page');
      return { index, url: absolute(url), httpHeaders: { ...(config.imageHeaders || headers) } };
    }) };
  };
}

function standard() {
  return {};
}

export function render(manifest, { config, adapter = standard }) {
  const capabilities = ['popular', 'latest'].filter(mode => config[mode]);
  manifest.capabilities = [...capabilities, 'search', 'detail', 'pages'];
  return '(' + install.toString() + ')(\n' + JSON.stringify(manifest, null, 2) + ',\n' +
    JSON.stringify(config, null, 2) + ',\n' + keyCodec.toString() + ',\n' + adapter.toString() + ');\n';
}
