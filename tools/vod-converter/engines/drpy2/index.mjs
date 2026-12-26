// Declarative drpy2 template & CSS selector compiler -> Cadence Spec v2.2 video plugin.
// Strictly zero eval / new Function / vm execution of untrusted rules.

import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

import { MUBAN_CATALOG, MUBAN_NAMES } from './muban-catalog.mjs';
import { BLOCKED_REASONS, parseDrpy2Rule } from './rule-parser.mjs';
import {
  compileClassParse,
  compileDetailRule,
  compileListRule,
  compileUrlTemplate,
  createSelectorRuntime,
} from './selector-compiler.mjs';
import {
  createPlayerAaaaRuntime,
  extractDirectStreamFromPlayPage,
  validateDirectStreamUrl,
} from './player-aaaa.mjs';

const PROTOCOL_DEFS = JSON.parse(
  readFileSync(new URL('../../../../shared/protocol/protocol.v1.json', import.meta.url), 'utf8'),
).$defs;

const INVALID_COMIC_KEY_RE = new RegExp(PROTOCOL_DEFS.ComicKey.not.pattern, 'u');
const INVALID_PLAIN_TEXT_PATTERNS = ['SafeText', 'DisplayText', 'PlainText'].map(k => PROTOCOL_DEFS[k].not.pattern);
const INVALID_PLAIN_TEXT_RES = INVALID_PLAIN_TEXT_PATTERNS.map(p => new RegExp(p, 'u'));

// Conservative adult content detection patterns aligned with Cadence NSFW 3-tier isolation.
export const DEFAULT_ADULT_PATTERN = '(?:伦理|福利|三级|成人|里番|情色|无码|有码|麻豆|18\\+|AV女优|色情|情欲|黄片|偷拍|自拍|约炮)';
const ADULT_SITE_RE = /(?:伦理|福利|三级|成人|里番|情色|无码|有码|麻豆|18\+|AV女优|色情|黄片|porn|hentai|xxx|\bjav\b)/i;
const ADULT_CATEGORY_RE = new RegExp(DEFAULT_ADULT_PATTERN, 'i');

function sanitizePlainText(raw, fallback = 'VOD Source', maxLen = 240) {
  let text = typeof raw === 'string' ? raw : '';
  // Strip control characters, HTML tags, URLs, backslashes, slashes, media extensions, and header-like patterns
  text = text
    .replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029]/g, ' ')
    .replace(/<[^>]*>/g, ' ')
    .replace(/https?:\/\/\S+/gi, ' ')
    .replace(/\b(?:data|javascript|file|blob|wss?):/gi, ' ')
    .replace(/\bwww\.\S+/gi, ' ')
    .replace(/\/\/+|\\+/g, ' ')
    .replace(/\.(?:jpe?g|png|gif|webp|avif|bmp|svg|mp4|m3u8|webm|html?)\b/gi, '')
    .replace(/[?&](?:sig|token|signature|expires|access_token|api_key)=[^&\s]*/gi, '')
    .replace(/\b(?:authorization|cookie|referer|user-agent|headers|x-api-key|x-auth-token|x-token|api-key|x-access-token)\s*[:：]/gi, '')
    .replace(/\s+/g, ' ')
    .trim();

  if (text.length > maxLen) {
    text = Array.from(text).slice(0, maxLen).join('').trim();
  }
  if (!text || INVALID_PLAIN_TEXT_RES.some(re => re.test(text))) {
    return fallback;
  }
  return text;
}

function normalizeLang(raw) {
  if (typeof raw === 'string' && /^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$/.test(raw.trim())) {
    return raw.trim();
  }
  return 'zh';
}

function makeDefaultPluginId({ lang = 'zh', name = '', host = '', siteKey = '', usedIds = null }) {
  const safeLang = normalizeLang(lang).toLowerCase();
  const rawSeed = `${siteKey || ''} ${name || ''} ${host || ''}`;
  let slug = (siteKey || name || '')
    .toLowerCase()
    .replace(/https?:\/\//g, '')
    .replace(/\bwww\./g, '')
    .replace(/\.(?:jpe?g|png|gif|webp|avif|bmp|svg|mp4|m3u8|webm|html?)\b/g, '')
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '');

  const hash = createHash('sha256').update(`${safeLang}|${host}|${rawSeed}`).digest('hex').slice(0, 8);
  if (!slug || slug.length < 2) {
    slug = `drpy_${hash}`;
  }

  const prefix = `vod.${safeLang}.`;
  const maxSlugLen = Math.max(4, 64 - prefix.length);
  slug = slug.slice(0, maxSlugLen).replace(/[._-]+$/, '');
  if (!slug) slug = `drpy_${hash}`;

  let candidate = `${prefix}${slug}`;
  if (
    !/^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/.test(candidate) ||
    INVALID_COMIC_KEY_RE.test(candidate)
  ) {
    candidate = `${prefix}drpy_${hash}`;
  }

  if (usedIds instanceof Set) {
    if (usedIds.has(candidate)) {
      const shortHash = hash.slice(0, 6);
      const baseMax = Math.max(1, 64 - prefix.length - shortHash.length - 1);
      candidate = `${prefix}${slug.slice(0, baseMax)}_${shortHash}`;
      let counter = 2;
      while (usedIds.has(candidate)) {
        const suffix = `_${shortHash}${counter++}`;
        candidate = `${prefix}${slug.slice(0, Math.max(1, 64 - prefix.length - suffix.length))}${suffix}`;
      }
    }
    usedIds.add(candidate);
  }
  return candidate;
}

function classifyDrpyNsfw({ name = '', url = '', categories = [], sampleTitles = [] }) {
  const blockedCategoryIds = [];
  let adultCatCount = 0;
  for (const cat of categories) {
    const catName = String(cat?.name || cat?.type_name || '');
    const catId = String(cat?.id || cat?.type_id || '');
    if (ADULT_CATEGORY_RE.test(catName)) {
      adultCatCount++;
      if (catId) blockedCategoryIds.push(catId);
    }
  }

  const adultSamples = sampleTitles.filter(t => ADULT_CATEGORY_RE.test(String(t || ''))).length;
  const siteHit = ADULT_SITE_RE.test(String(name || '')) || ADULT_SITE_RE.test(String(url || ''));
  const majorityAdultCategories = categories.length > 0 && adultCatCount / categories.length >= 0.5;
  const majorityAdultSamples = sampleTitles.length > 0 && adultSamples / sampleTitles.length >= 0.5;

  if (siteHit || majorityAdultCategories || majorityAdultSamples) {
    return {
      nsfw: true,
      contentWarning: 'nsfw',
      blockedCategoryIds: [],
      blockedCategoryPattern: '',
    };
  }
  if (adultCatCount > 0 || adultSamples > 0) {
    return {
      nsfw: false,
      contentWarning: 'mixed',
      blockedCategoryIds: [...new Set(blockedCategoryIds)],
      blockedCategoryPattern: DEFAULT_ADULT_PATTERN,
    };
  }
  return {
    nsfw: false,
    contentWarning: 'safe',
    blockedCategoryIds: [],
    blockedCategoryPattern: DEFAULT_ADULT_PATTERN,
  };
}

// Runtime installer serialized into QuickJS.
// Strictly uses only cadence.http, cadence.html, cadence.crypto — zero forbidden APIs.
function installDrpy2(manifest, config, createSelectorRt, createPlayerRt, invalidTextSource) {
  'use strict';
  globalThis.manifest = manifest;

  const base = manifest.baseUrl.replace(/\/+$/, '');
  const originMatch = base.match(/^https?:\/\/[^/]+/i);
  const origin = originMatch ? originMatch[0] : base;
  const baseHeaders = { Referer: base + '/', ...config.headers };
  const invalidTextRe = new RegExp(invalidTextSource, 'u');
  const adultRe = !manifest.nsfw && config.blockedCategoryPattern
    ? new RegExp(config.blockedCategoryPattern, 'i')
    : null;
  const blockedCatIds = new Set(!manifest.nsfw ? (config.blockedCategoryIds || []).map(String) : []);
  const cateExcludeSet = new Set(config.cateExclude || []);
  const tabExcludeRe = config.tabExclude ? new RegExp(config.tabExclude, 'i') : null;

  function cleanText(value) {
    if (typeof value !== 'string') return '';
    return value.replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029]/g, ' ').replace(/\s+/g, ' ').trim();
  }

  function safePlain(value) {
    const label = cleanText(value);
    if (!label) return '';
    return invalidTextRe.test(label) ? '' : label;
  }

  function absoluteUrl(value) {
    if (typeof value !== 'string') return '';
    let raw = value.trim();
    if (!raw || /[\x00-\x1f\x7f\\]/.test(raw)) return '';
    if (raw.startsWith('//')) raw = origin.split(':')[0] + ':' + raw;
    else if (raw.startsWith('/')) raw = origin + raw;
    else if (!/^[a-zA-Z][\w+.-]*:/.test(raw)) raw = base + '/' + raw.replace(/^\.\//, '');
    if (!/^https?:\/\/[^/?#@\s\\]+(?:[/?][^\s#\\]*)?$/i.test(raw)) return '';
    return raw;
  }

  function validateRelPath(path) {
    if (typeof path !== 'string' || !/^\/(?!\/)/.test(path)) throw Error('Invalid logical path');
    if (/[\x00-\x1f\x7f\\#]|(?:^|\/)\.\.?(?:\/|$|\?)/.test(path)) throw Error('Unsafe logical path');
    if (/[?&](?:token|sig|signature|expires|access_token|api_key|x-amz-[\w-]+)=/i.test(path)) {
      throw Error('Sensitive query in logical path');
    }
    return path;
  }

  function pathOfSameOrigin(value) {
    const abs = absoluteUrl(value);
    if (!abs) throw Error('Invalid media URL');
    const clean = abs.split('#')[0];
    if (!clean.startsWith(origin + '/') && clean !== origin) throw Error('Cross-origin path');
    const rel = clean === origin ? '/' : clean.slice(origin.length);
    return validateRelPath(rel);
  }

  async function encodeKey(raw) {
    if (typeof raw !== 'string' || !raw || /[\x00-\x1f\x7f]/.test(raw)) throw Error('Invalid key input');
    const b64 = (await cadence.crypto.base64UrlEncode(raw)).replace(/=+$/, '');
    return 'v1:' + b64;
  }

  async function decodeKey(key) {
    if (typeof key !== 'string' || !/^v1:[A-Za-z0-9_-]+$/.test(key)) throw Error('Invalid logical key');
    const raw = await cadence.crypto.base64UrlDecode(key.slice(3));
    if (typeof raw !== 'string' || !raw || /[\x00-\x1f\x7f]/.test(raw)) throw Error('Invalid decoded key');
    if ((await encodeKey(raw)) !== key) throw Error('Noncanonical logical key');
    return raw;
  }

  function headersFor(url, media) {
    const copy = { ...baseHeaders };
    if (!url || (!url.startsWith(origin + '/') && url !== origin)) {
      for (const key of Object.keys(copy)) {
        const allowed = media
          ? /^(?:referer|origin|accept|accept-language|user-agent)$/i.test(key)
          : !/cookie|authorization|token|api-key|secret/i.test(key);
        if (!allowed) delete copy[key];
      }
    }
    return copy;
  }

  async function sendHttp(url, body, extra) {
    const abs = absoluteUrl(url);
    if (!abs) throw Error('Invalid request URL');
    const hdrs = { ...headersFor(abs, false), ...(extra || {}) };
    const response = body === undefined
      ? await cadence.http.get(abs, { headers: hdrs })
      : await cadence.http.post(abs, body, {
          headers: { 'Content-Type': 'application/x-www-form-urlencoded', ...hdrs },
        });
    if (!response || response.status < 200 || response.status >= 300) {
      throw Error('HTTP ' + (response ? response.status : 'error'));
    }
    return response;
  }

  async function loadHtml(url, body, extra) {
    const res = await sendHttp(url, body, extra);
    return cadence.html.parse(res.body, res.url || absoluteUrl(url));
  }

  function isAdultText(value) {
    if (!adultRe || !value) return false;
    return adultRe.test(String(value));
  }

  function isBlockedCategory(id, name) {
    if (manifest.nsfw) return false;
    if (id && blockedCatIds.has(String(id))) return true;
    if (name && isAdultText(name)) return true;
    return false;
  }

  const selectorRt = createSelectorRt(absoluteUrl);
  const playerRt = createPlayerRt(b64 => cadence.crypto.base64Decode(b64));

  let cachedSafeClassId = null;

  async function resolveSafeClassId() {
    if (cachedSafeClassId !== null) return cachedSafeClassId;
    const staticCats = config.categories || [];
    for (let i = 0; i < staticCats.length; i++) {
      const cat = staticCats[i];
      if (!isBlockedCategory(cat.id, cat.name)) {
        cachedSafeClassId = String(cat.id);
        return cachedSafeClassId;
      }
    }

    if (config.classParse) {
      try {
        const doc = await loadHtml(config.homeUrl || '/');
        const nodes = await selectorRt.queryElements(doc, config.classParse.list, 0);
        const idRe = config.classParse.idRegex ? new RegExp(config.classParse.idRegex) : null;
        // Extract all category metadata into plain JS before leaving this document (8-doc window safety).
        const discovered = [];
        for (let i = 0; i < nodes.length; i++) {
          const catName = cleanText(await selectorRt.extractValue(nodes[i], config.classParse.name, 0));
          const catHref = cleanText(await selectorRt.extractValue(nodes[i], config.classParse.url, 0));
          if (!catName || !catHref || cateExcludeSet.has(catName)) continue;
          let catId = catHref;
          if (idRe) {
            const m = catHref.match(idRe);
            catId = m && m[1] ? m[1] : '';
          }
          if (!catId) continue;
          discovered.push({ id: catId, name: catName });
        }
        for (let i = 0; i < discovered.length; i++) {
          if (!isBlockedCategory(discovered[i].id, discovered[i].name)) {
            cachedSafeClassId = String(discovered[i].id);
            return cachedSafeClassId;
          }
        }
      } catch {
        // Fallback below if homepage category discovery fails
      }
    }

    cachedSafeClassId = '1';
    return cachedSafeClassId;
  }

  function buildRequestFromTemplate(tpl, params) {
    const page = params.page || 1;
    const rawUrl = page <= 1 && tpl.firstPageUrl ? tpl.firstPageUrl : tpl.url;
    const cls = params.classId || '1';
    const encodedCls = /^[\w./-]+$/.test(cls) ? cls : encodeURIComponent(cls);
    const kw = params.keyword || '';

    const filledUrl = rawUrl
      .replaceAll('fyclass', encodedCls)
      .replaceAll('fypage', String(page))
      .replaceAll('**', encodeURIComponent(kw));

    let body;
    if (tpl.method === 'POST') {
      body = (tpl.postBody || '')
        .replaceAll('fyclass', cls)
        .replaceAll('fypage', String(page))
        .replaceAll('**', encodeURIComponent(kw));
    }
    return { url: filledUrl, body };
  }

  async function extractCards(doc, listPlan, supportsPaging) {
    const containers = listPlan.outer
      ? await selectorRt.queryElements(doc, listPlan.outer, 0)
      : [doc];

    const items = [];
    const seenIds = new Set();

    for (let c = 0; c < containers.length; c++) {
      const nodes = await selectorRt.queryElements(containers[c], listPlan.item, 0);
      for (let i = 0; i < nodes.length; i++) {
        const node = nodes[i];
        const title = cleanText(await selectorRt.extractValue(node, listPlan.title, 0));
        const href = await selectorRt.extractValue(node, listPlan.link, 0);
        if (!title || !href) continue;

        const remark = cleanText(await selectorRt.extractValue(node, listPlan.desc, 0));
        const extra = listPlan.content ? cleanText(await selectorRt.extractValue(node, listPlan.content, 0)) : '';
        if (!manifest.nsfw && (isAdultText(title) || isAdultText(remark) || isAdultText(extra))) {
          continue;
        }

        let relPath;
        try {
          relPath = pathOfSameOrigin(href);
        } catch {
          continue;
        }

        const mediaId = await encodeKey(relPath);
        if (seenIds.has(mediaId)) continue;
        seenIds.add(mediaId);

        const rawCover = await selectorRt.extractValue(node, listPlan.img, 0);
        const cover = absoluteUrl(rawCover);
        const row = {
          mediaId,
          title: safePlain(title) || title,
          cover,
          remark: safePlain(remark) || remark,
        };
        if (cover) {
          row.coverHeaders = headersFor(cover, true);
        }
        items.push(row);
      }
    }

    let hasNextPage = false;
    if (supportsPaging && items.length > 0) {
      const nextEl = await doc.selectFirst('a[rel="next"], a.next, .pagination .next a, .page-next, a:contains("下一页")');
      hasNextPage = Boolean(nextEl);
    }

    return { items, hasNextPage };
  }

  async function browseCategory(page) {
    const safePage = Math.max(1, Math.floor(Number(page) || 1));
    const listPlan = config.level1 || config.recommend;
    if (!listPlan) return { items: [], hasNextPage: false };
    const tpl = config.listUrl;
    const classId = tpl && tpl.url.includes('fyclass') ? await resolveSafeClassId() : '1';
    const req = tpl ? buildRequestFromTemplate(tpl, { classId, page: safePage }) : { url: config.homeUrl || '/' };
    const doc = await loadHtml(req.url, req.body);
    const supportsPaging = Boolean(tpl && tpl.url.includes('fypage'));
    return extractCards(doc, listPlan, supportsPaging);
  }

  globalThis.getPopular = async (page = 1) => {
    const safePage = Math.max(1, Math.floor(Number(page) || 1));
    if (safePage === 1 && config.recommend) {
      const doc = await loadHtml(config.homeUrl || '/');
      const result = await extractCards(doc, config.recommend, false);
      if (result.items.length > 0) {
        return {
          items: result.items,
          hasNextPage: Boolean(config.level1 && config.listUrl && config.listUrl.url.includes('fypage')),
        };
      }
    }
    return browseCategory(safePage);
  };

  globalThis.getLatest = async (page = 1) => {
    const safePage = Math.max(1, Math.floor(Number(page) || 1));
    if (config.level1 && config.listUrl) {
      return browseCategory(safePage);
    }
    const doc = await loadHtml(config.homeUrl || '/');
    return extractCards(doc, config.recommend, false);
  };

  globalThis.search = async (keyword, page = 1, filters = {}) => {
    const q = typeof keyword === 'string' ? keyword.trim() : '';
    if (!q || !config.searchUrl) return { items: [], hasNextPage: false };
    const safePage = Math.max(1, Math.floor(Number(page) || 1));
    const req = buildRequestFromTemplate(config.searchUrl, { keyword: q, page: safePage });
    const doc = await loadHtml(req.url, req.body);
    const listPlan = config.search || config.level1;
    const supportsPaging = config.searchUrl.url.includes('fypage');
    return extractCards(doc, listPlan, supportsPaging);
  };

  globalThis.getDetail = async mediaId => {
    const relPath = validateRelPath(await decodeKey(mediaId));
    const doc = await loadHtml(origin + relPath);
    const d = config.detail;

    const titleValues = [];
    for (let i = 0; i < d.title.length; i++) {
      const val = cleanText(await selectorRt.extractValue(doc, d.title[i], 0));
      if (val) titleValues.push(val);
    }
    const title = titleValues[0] || '';
    const typeTags = titleValues.slice(1);

    const descParts = [];
    for (let i = 0; i < d.desc.length; i++) {
      const val = cleanText(await selectorRt.extractValue(doc, d.desc[i], 0));
      if (val) descParts.push(val);
    }
    const content = d.content ? cleanText(await selectorRt.extractValue(doc, d.content, 0)) : '';

    // Mixed-site adult guard: block adult details even when accessed directly by mediaId.
    if (!manifest.nsfw) {
      const metaText = [title, ...typeTags, ...descParts, content].join(' ');
      if (isAdultText(metaText)) {
        throw Error('Content unavailable');
      }
    }

    const rawCover = d.img ? await selectorRt.extractValue(doc, d.img, 0) : '';
    const cover = absoluteUrl(rawCover);

    const tabNodes = d.tabs ? await selectorRt.queryElements(doc, d.tabs, 0) : [];
    const lines = [];
    const lineCount = tabNodes.length > 0 ? tabNodes.length : 1;

    for (let t = 0; t < lineCount; t++) {
      const tabName = tabNodes.length > 0
        ? cleanText(await selectorRt.extractValue(tabNodes[t], d.tabText, t)) || ('线路 ' + (t + 1))
        : '默认线路';
      if (tabExcludeRe && tabExcludeRe.test(tabName)) continue;

      const epNodes = await selectorRt.queryElements(doc, d.lists, t);
      const episodes = [];
      const seenEp = new Set();

      for (let e = 0; e < epNodes.length; e++) {
        const epNode = epNodes[e];
        const epTitle = cleanText(await selectorRt.extractValue(epNode, d.listText, t)) || ('第' + (e + 1) + '集');
        const epHref = await selectorRt.extractValue(epNode, d.listUrl, t);
        if (!epHref) continue;

        let keyPayload = null;
        if (!config.playParse) {
          try {
            const direct = playerRt.validateDirectStream(epHref);
            keyPayload = 'u:' + direct.url;
          } catch {
            // Fall through to same-origin play page path
          }
        }
        if (!keyPayload) {
          try {
            keyPayload = 'p:' + pathOfSameOrigin(epHref);
          } catch {
            continue;
          }
        }

        const epId = await encodeKey(keyPayload);
        if (seenEp.has(epId)) continue;
        seenEp.add(epId);
        episodes.push({ epId, title: epTitle });
      }

      if (episodes.length > 0) {
        lines.push({ name: tabName, episodes });
      }
    }

    if (!title || lines.length === 0) {
      throw Error('Missing detail or episodes');
    }

    const desc = [...typeTags, ...descParts, content].filter(Boolean).join('\n').slice(0, 2000);
    return { title, cover, desc, lines };
  };

  globalThis.getStream = async (mediaId, epId) => {
    // Validate mediaId logical key format as well
    validateRelPath(await decodeKey(mediaId));
    const payload = await decodeKey(epId);

    if (payload.startsWith('u:')) {
      const direct = playerRt.validateDirectStream(payload.slice(2));
      return {
        url: direct.url,
        format: direct.format,
        httpHeaders: headersFor(direct.url, true),
      };
    }

    if (!payload.startsWith('p:')) {
      throw Error('Invalid episode payload');
    }

    const playPath = validateRelPath(payload.slice(2));
    const res = await sendHttp(origin + playPath);

    try {
      const stream = await playerRt.extractFromHtml(res.body);
      return {
        url: stream.url,
        format: stream.format,
        httpHeaders: headersFor(stream.url, true),
      };
    } catch (err) {
      if (config.playParse) {
        throw err;
      }
      // For play_parse: false play pages without player_aaaa, check declarative <video>/<source> tags only.
      const doc = await cadence.html.parse(res.body, res.url || (origin + playPath));
      const mediaEl = await doc.selectFirst('video source[src], video[src], source[src]');
      const candidate = mediaEl ? (mediaEl.absUrl('src') || absoluteUrl(mediaEl.attr('src'))) : '';
      const direct = playerRt.validateDirectStream(candidate);
      return {
        url: direct.url,
        format: direct.format,
        httpHeaders: headersFor(direct.url, true),
      };
    }
  };
}

export function compileDrpy2Site(site, rawJsText, options = {}) {
  const parsed = parseDrpy2Rule(rawJsText);
  if (parsed.status !== 'ok') {
    return {
      status: 'blocked',
      reason: parsed.reason,
      detail: parsed.detail,
    };
  }

  const { rule, tier, template } = parsed;

  const recommend = compileListRule(rule.推荐, {
    double: rule.double,
    isRecommend: !rule._recommendMirrorsLevel1,
  });
  const level1 = compileListRule(rule.一级, { double: false, isRecommend: false });
  const search = compileListRule(rule.搜索 || rule.一级, { double: false, isRecommend: false });
  const detail = compileDetailRule(rule.二级);
  const classParse = compileClassParse(rule.class_parse);
  const listUrl = compileUrlTemplate(rule.url || rule.homeUrl || '/');
  const searchUrl = compileUrlTemplate(rule.searchUrl);

  if ((!level1 && !recommend) || !detail || !detail.lists || detail.title.length === 0 || !search || !searchUrl) {
    return {
      status: 'blocked',
      reason: BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS,
      detail: 'Compiled selector plan is incomplete',
    };
  }

  const lang = normalizeLang(options.lang || site?.lang || 'zh');
  const rawName = site?.name || rule.title || site?.key || 'VOD Source';
  const name = sanitizePlainText(rawName, 'VOD Source', 80);

  const id = options.id
    ? String(options.id)
    : typeof options.makePluginId === 'function'
      ? options.makePluginId({ lang, name, apiUrl: rule.host, usedIds: options.usedIds })
      : makeDefaultPluginId({ lang, name, host: rule.host, siteKey: site?.key, usedIds: options.usedIds });

  const combinedCategories = [
    ...(rule.categories || []),
    ...(Array.isArray(options.categories) ? options.categories : []),
  ];

  const nsfwInfo = options.nsfwInfo
    ? options.nsfwInfo
    : typeof options.classifySiteNsfw === 'function'
      ? options.classifySiteNsfw({
          name: rawName,
          url: rule.host,
          categories: combinedCategories,
          sampleTitles: options.sampleTitles || [],
        })
      : classifyDrpyNsfw({
          name: rawName,
          url: rule.host,
          categories: combinedCategories,
          sampleTitles: options.sampleTitles || [],
        });

  const nsfw = Boolean(nsfwInfo.nsfw);
  const contentWarning = nsfw
    ? 'nsfw'
    : (nsfwInfo.contentWarning === 'mixed' ? 'mixed' : 'safe');

  const blockedCategoryIds = [
    ...new Set([
      ...(nsfwInfo.blockedCategoryIds || []).map(String),
      ...(options.blockedCategoryIds || []).map(String),
    ]),
  ];
  const blockedCategoryPattern = nsfw
    ? ''
    : (options.blockedCategoryPattern || nsfwInfo.blockedCategoryPattern || DEFAULT_ADULT_PATTERN);

  const version = typeof options.version === 'string' && /^\d+(?:\.\d+)*$/.test(options.version)
    ? options.version
    : '1.0.0';

  const descRaw = template
    ? `Declarative drpy2 video source (${template})`
    : 'Declarative drpy2 video source';
  const description = sanitizePlainText(options.description || descRaw, 'Declarative video source', 240);

  // Deliberately omit optional `origin` field to stay 100% compliant with existing Spec v2 schema
  // (where `origin.provider` is locked to "keiyoushi").
  const manifest = {
    schemaVersion: 2,
    id,
    name,
    mediaType: 'video',
    version,
    lang,
    nsfw,
    contentWarning,
    baseUrl: rule.host,
    capabilities: ['popular', 'latest', 'search', 'detail', 'streams'],
    description,
  };

  const cateExclude = typeof rule.cate_exclude === 'string'
    ? rule.cate_exclude.split('|').map(s => s.trim()).filter(Boolean)
    : [];

  let tabExclude = '';
  if (typeof rule.tab_exclude === 'string' && rule.tab_exclude.trim()) {
    try {
      new RegExp(rule.tab_exclude.trim());
      tabExclude = rule.tab_exclude.trim();
    } catch {
      tabExclude = '';
    }
  }

  const runtimeConfig = {
    template,
    homeUrl: typeof rule.homeUrl === 'string' && rule.homeUrl.trim() ? rule.homeUrl.trim() : '/',
    headers: rule.headers || {},
    playParse: rule.play_parse,
    limit: typeof rule.limit === 'number' && rule.limit > 0 ? rule.limit : 6,
    categories: rule.categories || [],
    cateExclude,
    tabExclude,
    blockedCategoryIds,
    blockedCategoryPattern,
    classParse,
    listUrl,
    searchUrl,
    recommend,
    level1,
    search,
    detail,
  };

  const invalidTextSource = INVALID_PLAIN_TEXT_PATTERNS.join('|');
  const code =
    '(' +
    installDrpy2.toString() +
    ')(\n' +
    JSON.stringify(manifest, null, 2) +
    ',\n' +
    JSON.stringify(runtimeConfig, null, 2) +
    ',\n' +
    createSelectorRuntime.toString() +
    ',\n' +
    createPlayerAaaaRuntime.toString() +
    ',\n' +
    JSON.stringify(invalidTextSource) +
    '\n);\n';

  return {
    status: 'passed',
    tier,
    template,
    manifest,
    code,
  };
}

export {
  BLOCKED_REASONS,
  MUBAN_CATALOG,
  MUBAN_NAMES,
  parseDrpy2Rule,
  extractDirectStreamFromPlayPage,
  validateDirectStreamUrl,
};
