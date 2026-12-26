import { isPublicHttpUrl, siteBlockReason } from '../lib/config-loader.mjs';
import { KEY_PREFIX, makePluginId } from '../lib/key-codec.mjs';
import { classifySiteNsfw } from '../lib/nsfw-classifier.mjs';
import { validateVideoManifest } from '../lib/verifier.mjs';

// Serialized into a standalone QuickJS plugin. Only the host and the supplied arguments exist there.
function install(config, publicUrl, api, parseXml) {
  const { manifest, apiUrl, prefix } = config;
  if (!publicUrl(apiUrl)) throw Error('Invalid request URL');
  globalThis.manifest = manifest;
  const BLOCKED_TYPE_IDS = new Set(config.blockedCategoryIds);
  const adult = new RegExp(config.blockedCategoryPattern, 'i');

  function visible(row) {
    if (/直播|iptv|#genre#/i.test([row.type_name, row.vod_class, row.vod_name].join(' '))) return false;
    if (manifest.nsfw) return true;
    return !BLOCKED_TYPE_IDS.has(String(row.type_id).trim()) &&
      ![row.type_name, row.vod_class, row.vod_name, row.vod_remarks, row.vod_content].some(value => adult.test(value));
  }

  async function request(query, path = '') {
    const response = await cadence.http.request({
      method: 'GET', url: apiUrl + path, query, followRedirects: false,
    }).catch(() => { throw Error('Video request failed'); });
    if (!(response.status >= 200 && response.status < 300)) throw Error('Video request failed');
    if (parseXml) return response.body;
    try {
      return JSON.parse(response.body);
    } catch (error) {
      if (!(error instanceof SyntaxError)) throw error;
      throw Error('Invalid video response');
    }
  }

  async function videos(params) {
    const data = await api(request, config, params, parseXml);
    if (!Array.isArray(data.list)) throw Error('Invalid video response');
    if (!manifest.nsfw && Array.isArray(data.class)) {
      for (const category of data.class) {
        if (adult.test(category.type_name)) BLOCKED_TYPE_IDS.add(String(category.type_id).trim());
      }
    }
    return data;
  }

  function validId(raw) {
    return raw && !/[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]|\/\/|[?&#=]|\.(?:mp4|m3u8)\b/iu.test(raw);
  }

  async function encode(raw) {
    return prefix + await cadence.crypto.base64UrlEncode(raw);
  }

  async function decode(key) {
    if (typeof key !== 'string' || !/^v1:[\w-]+$/.test(key)) throw Error('Invalid logical key');
    const raw = await cadence.crypto.base64UrlDecode(key.slice(prefix.length));
    if (!validId(raw) || await encode(raw) !== key) throw Error('Invalid logical key');
    return raw;
  }

  function cover(row) {
    return publicUrl(row.vod_pic) ? row.vod_pic : '';
  }

  async function browse(page, keyword) {
    const data = await videos({ page, keyword });
    const items = [];
    for (const row of data.list) {
      const raw = String(row.vod_id ?? '');
      if (!validId(raw) || !row.vod_name?.trim() || !visible(row)) continue;
      items.push({
        mediaId: await encode(raw), title: row.vod_name, cover: cover(row),
        remark: [row.vod_remarks, row.vod_year, row.vod_area, row.type_name].filter(Boolean).join(' · '),
      });
    }
    return { items, hasNextPage: Number(data.pagecount) > page };
  }

  function format(url) {
    if (!publicUrl(url)) return;
    const path = url.split('?', 1)[0].slice(url.indexOf('://') + 3);
    if (!path.includes('/')) return;
    if (/\.m3u8$/i.test(path)) return 'hls';
    if (/\.mp4$/i.test(path)) return 'mp4';
  }

  function playbackLines(row) {
    if (parseXml) return row.lines;
    if (config.engine === 'appysv2' && Array.isArray(row.vod_url_with_player)) {
      return row.vod_url_with_player.map(line => ({
        name: line?.name || line?.code, urls: line?.url, parse: line?.parse,
      }));
    }
    const names = (row.vod_play_from || '').split('$$$');
    return (row.vod_play_url || '').split('$$$').map((urls, index) => ({ name: names[index], urls }));
  }

  async function detail(mediaId) {
    const id = await decode(mediaId);
    const data = await videos({ id });
    const row = data.list.find(item => String(item.vod_id) === id);
    if (!row?.vod_name?.trim() || !visible(row)) throw Error('Video unavailable');
    if (Number(row.parse) === 1 || row.playUrl) throw Error('Playback requires external parsing');
    const lines = [];
    for (const [lineIndex, line] of playbackLines(row).entries()) {
      if (typeof line.urls !== 'string' || !line.urls || Number(line.parse) === 1) continue;
      const name = line.name || '线路 ' + (lineIndex + 1);
      if (!manifest.nsfw && adult.test(name)) continue;
      const episodes = [];
      for (const [index, entry] of line.urls.split(/(?<!&)#/).entries()) {
        const split = entry.indexOf('$');
        const raw = entry.slice(split + 1).trim();
        const title = split > 0 ? entry.slice(0, split).trim() : '第 ' + (index + 1) + ' 集';
        if (!raw || (!manifest.nsfw && adult.test(title))) continue;
        if (!format(raw) && !(config.type === 4 && (publicUrl(raw) || /^[\w.-]+$/.test(raw)))) continue;
        episodes.push({ raw, title, coordinate: lineIndex + ':' + index });
      }
      if (episodes.length) lines.push({ name, episodes });
    }
    if (!lines.length) throw Error('No direct video stream');
    return { row, lines };
  }

  globalThis.getPopular = async function (page = 1) { return browse(page); };
  globalThis.getLatest = async function (page = 1) { return browse(page); };
  globalThis.search = async function (keyword, page = 1) { return browse(page, keyword); };

  globalThis.getDetail = async function (mediaId) {
    const { row, lines } = await detail(mediaId);
    const result = {
      title: row.vod_name, cover: cover(row), lines: [],
      desc: [row.vod_year, row.vod_area, row.type_name, row.vod_actor, row.vod_director,
        row.vod_content].filter(Boolean).join(' · '),
    };
    for (const line of lines) {
      const episodes = [];
      for (const { coordinate, title } of line.episodes) {
        episodes.push({ epId: await encode(coordinate), title });
      }
      result.lines.push({ name: line.name, episodes });
    }
    return result;
  };

  globalThis.getStream = async function (mediaId, epId) {
    const coordinate = await decode(epId);
    if (!/^\d+:\d+$/.test(coordinate)) throw Error('Invalid episode');
    // Re-read and filter even on cold room joins. Coordinates never contain signed URLs.
    const { lines } = await detail(mediaId);
    for (const { name, episodes } of lines) {
      const episode = episodes.find(item => item.coordinate === coordinate);
      if (!episode) continue;
      const { raw } = episode;
      const direct = format(raw);
      if (direct) return { url: raw, format: direct, httpHeaders: {} };
      const { url, header } = await api(request, config, { play: raw, flag: name });
      const kind = format(url);
      if (!kind) throw Error('No direct video stream');
      const httpHeaders = {};
      for (const [key, value] of Object.entries(header || {})) {
        if (/^(?:User-Agent|Referer|Origin)$/i.test(key) && typeof value === 'string' &&
            !/[\x00-\x1f\x7f]/.test(value)) httpHeaders[key] = value;
      }
      return { url, format: kind, httpHeaders };
    }
    throw Error('Episode unavailable');
  };
}

function plainText(value) {
  return String(value ?? '').replace(/(?:https?:\/\/|www\.|(?:token|sig|signature)=)\S*/gi, '')
    .replace(/[^\p{L}\p{N} _-]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, 240);
}

export function compileVideoSite(site, options, tier, adapter, parseXml) {
  const reason = siteBlockReason(site);
  if (reason) return { status: 'blocked', reason };
  const apiUrl = site.apiUrl ?? site.api;
  if (!isPublicHttpUrl(apiUrl)) return { status: 'blocked', reason: 'invalid_url' };
  const lang = options.lang ?? site.lang ?? 'zh';
  const name = plainText(site.name) || 'VOD';
  const description = plainText(site.description);
  const rating = classifySiteNsfw({
    name: site.name, url: apiUrl, categories: options.categories ?? site.categories,
    sampleTitles: options.sampleTitles ?? site.sampleTitles,
  });
  const manifest = {
    schemaVersion: 2, mediaType: 'video', name, lang, baseUrl: new URL(apiUrl).origin,
    id: makePluginId({ name, lang, apiUrl, usedIds: options.usedIds }),
    version: options.version ?? '1.0.0', nsfw: rating.nsfw, contentWarning: rating.contentWarning,
    capabilities: ['popular', 'latest', 'search', 'detail', 'streams'],
  };
  if (description) manifest.description = description;
  validateVideoManifest(manifest);
  const config = {
    manifest, apiUrl, prefix: KEY_PREFIX, type: Number(site.type), engine: tier,
    blockedCategoryIds: rating.blockedCategoryIds, blockedCategoryPattern: rating.blockedCategoryPattern,
  };
  const code = '"use strict";\n(' + install + ')(' + JSON.stringify(config) + ',\n' +
    isPublicHttpUrl + ',\n' + adapter + ',\n' + parseXml + ');\n';
  return { status: 'passed', manifest, code: code.replaceAll('\r\n', '\n'), tier };
}
