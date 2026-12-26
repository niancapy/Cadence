// Shared with QuickJS, which has no WHATWG URL. Allow DNS names and canonical public IPv4.
export function isPublicHttpUrl(value) {
  if (typeof value !== 'string' || /[\s\\#\x00-\x1f\x7f]|%(?![\da-f]{2})/i.test(value)) return false;
  try {
    decodeURI(value);
  } catch (error) {
    if (error instanceof URIError) return false;
    throw error;
  }
  const match = /^https?:\/\/([a-z0-9.-]+)(?::(\d{1,5}))?(?:[/?]|$)/i.exec(value);
  if (!match || (match[2] && (+match[2] === 0 || +match[2] > 65535))) return false;
  const host = match[1].toLowerCase();
  const parts = host.split('.');
  if (parts.length < 2 || host.length > 253 ||
      parts.some(part => !part || part.length > 63 || part.startsWith('-') || part.endsWith('-'))) return false;
  if (/^(?:0x[\da-f]*|\d+)$/.test(parts.at(-1))) {
    if (parts.length !== 4 || parts.some(part => !/^(?:0|[1-9]\d{0,2})$/.test(part) || +part > 255)) return false;
    const [a, b, c] = parts.map(Number);
    return a > 0 && a < 224 && a !== 10 && a !== 127 &&
      !(a === 100 && b >= 64 && b <= 127) && !(a === 169 && b === 254) &&
      !(a === 172 && b >= 16 && b <= 31) && !(a === 192 && (b === 168 ||
        (b === 0 && (c === 0 || c === 2)) || (b === 88 && c === 99))) &&
      !(a === 198 && (b === 18 || b === 19 || (b === 51 && c === 100))) &&
      !(a === 203 && b === 0 && c === 113);
  }
  return !/\.(?:localhost|local|internal|lan|home|intranet|localdomain|corp|arpa)$/.test(host);
}

export function resolveUrl(raw, baseUrl) {
  if (typeof raw !== 'string' || !raw || /[\s\\#\x00-\x1f\x7f]/.test(raw)) return;
  const absolute = /^[a-z][\w+.-]*:/i.test(raw);
  if (absolute && !isPublicHttpUrl(raw)) return;
  if (!absolute && !isPublicHttpUrl(baseUrl)) return;
  if (raw.startsWith('//') && !isPublicHttpUrl('https:' + raw)) return;
  const url = URL.parse(raw, absolute ? undefined : baseUrl);
  if (url && isPublicHttpUrl(url.href)) return url.href;
}

// Preserve literal URLs, comment markers and escaped quotes inside strings.
function cleanJson(text) {
  let output = '';
  let depth = 0;
  let quoted = false;
  let lineStart = true;
  let comma = -1;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      output += ch;
      if (ch === '\\') output += text[++i];
      else if (ch === '"') quoted = false;
      continue;
    }
    if (ch === '\n' || ch === '\r') lineStart = true;
    if (/\s/.test(ch)) {
      output += ch;
      continue;
    }
    if ((lineStart && ch === '#') || text.startsWith('//', i)) {
      while (i < text.length && text[i] !== '\n' && text[i] !== '\r') i++;
      lineStart = true;
      continue;
    }
    if (text.startsWith('/*', i)) {
      const end = text.indexOf('*/', i + 2);
      if (end < 0) throw SyntaxError('Unclosed comment');
      output += ' ';
      i = end + 1;
      continue;
    }
    lineStart = false;
    if (ch === '"') quoted = true;
    if (ch === '{' || ch === '[') depth++;
    if (ch === '}' || ch === ']') {
      if (comma >= 0) output = output.slice(0, comma);
      if (--depth === 0) return output + ch;
    }
    comma = ch === ',' ? output.length : -1;
    output += ch;
  }
  throw SyntaxError('Incomplete config');
}

function unpack(bytes) {
  if ((bytes[0] === 0xff && bytes[1] === 0xd8) ||
      (bytes[0] === 0x89 && bytes.toString('latin1', 1, 4) === 'PNG')) {
    const marker = bytes.lastIndexOf('**');
    const data = bytes.toString('latin1', marker + 2).trim();
    if (marker < 0 || !/^[a-z0-9+/]+={0,2}$/i.test(data)) throw SyntaxError('Unsupported image payload');
    bytes = Buffer.from(data, 'base64');
    if (bytes.toString('base64').replace(/=+$/, '') !== data.replace(/=+$/, '')) throw SyntaxError('Invalid payload');
  }
  const text = new TextDecoder('utf8', { fatal: true }).decode(bytes);
  return JSON.parse(cleanJson(text));
}

const live = /直播|iptv|#genre#|\.m3u8?(?:[?#]|$)/i;

export function siteBlockReason(site) {
  const api = site.apiUrl ?? site.api;
  if (/\.py(?:[?#;]|$)/i.test(api)) return 'py_spider';
  if (/\.jar(?:[?#;]|$)/i.test(api)) return 'jar_spider';
  if (site.playUrl || Number(site.parse) === 1 || site.webview || site.webView || site.sniff ||
      /webview|嗅探/i.test(site.name + ' ' + api)) return 'webview_or_sniff';
  if (live.test(site.name) || live.test(api) || live.test(site.key)) return 'live_unsupported';
}

function extractSite(site, baseUrl, sites, skip) {
  const reason = siteBlockReason(site);
  if (reason) return skip(reason);
  const { api, ext } = site;
  function add(raw, type, engine, base) {
    const apiUrl = resolveUrl(raw, base);
    if (!apiUrl) return skip('invalid_url');
    if (live.test(apiUrl)) return skip('live_unsupported');
    const name = site.name || site.key || 'VOD';
    const result = { type, engine, name, key: site.key, lang: site.lang || 'zh', apiUrl, api: apiUrl };
    if (Array.isArray(site.categories)) result.categories = site.categories;
    if (engine === 'drpy2') result.ext = apiUrl;
    sites.push(result);
  }
  if ([0, 1, 4, '0', '1', '4'].includes(site.type)) {
    const type = Number(site.type);
    return add(api, type, type === 4 ? 'type4' : 'maccms', baseUrl);
  }
  if (site.type !== 3 && site.type !== '3') return skip('unsupported_type');
  if (api === 'csp_AppYsV2') {
    if (!isPublicHttpUrl(ext) || !/\/(?:xgapp\.php\/v2|api\.php\/app)\/?$/i.test(ext) || ext.includes('?')) {
      return skip('invalid_url');
    }
    return add(ext.endsWith('/') ? ext : ext + '/', 1, 'appysv2');
  }
  if (api === 'csp_MacCMS') {
    let config = ext;
    if (typeof ext === 'string') {
      try {
        config = JSON.parse(ext);
      } catch (error) {
        if (!(error instanceof SyntaxError)) throw error;
        return skip('invalid_url');
      }
    }
    if (!Array.isArray(config?.site) || !config.site.length) return skip('invalid_url');
    for (const url of config.site) {
      if (!isPublicHttpUrl(url) || url.includes('?')) skip('invalid_url');
      else add(new URL('/api.php/provide/vod/', url).href, 1, 'maccms');
    }
    return;
  }
  if (/^csp_/i.test(api)) return skip('jar_spider');
  if (/\.js(?:[?#]|$)/i.test(api)) {
    if (/\.py(?:[?#;]|$)/i.test(ext)) return skip('py_spider');
    if (/\.jar(?:[?#;]|$)/i.test(ext)) return skip('jar_spider');
    return add(ext || api, 3, 'drpy2', baseUrl);
  }
  skip('unsupported_type');
}

export function parseTvboxBytes(buffer, { baseUrl = '', sourceLabel = '' } = {}) {
  const result = { kind: 'single', routes: [], sites: [], skipped: [] };
  const skip = reason => result.skipped.push({ sourceLabel, reason });
  let config;
  try {
    config = unpack(Buffer.from(buffer));
  } catch (error) {
    if (!(error instanceof SyntaxError) && error.code !== 'ERR_ENCODING_INVALID_ENCODED_DATA') throw error;
    skip('encrypted_unsupported');
    return result;
  }
  if (Array.isArray(config)) config = { urls: config };
  if (Array.isArray(config.storeHouse)) result.kind = 'multi_repo';
  else if (Array.isArray(config.urls)) result.kind = 'multi_route';
  result.siteCount = Array.isArray(config.sites) ? config.sites.length : 0;
  result.liveCount = Array.isArray(config.lives) ? config.lives.length : 0;
  for (const field of ['storeHouse', 'urls']) {
    if (!Array.isArray(config[field])) continue;
    for (const route of config[field]) {
      const raw = typeof route === 'string' ? route : route?.url ?? route?.sourceUrl;
      const url = resolveUrl(raw, baseUrl);
      const name = route?.name ?? route?.sourceName ?? '';
      if (!url) skip('invalid_url');
      else if (live.test(name) || live.test(url)) skip('live_unsupported');
      else result.routes.push({ url, name });
    }
  }
  if (Array.isArray(config.sites)) {
    for (const site of config.sites) {
      if (!site || typeof site !== 'object') skip('unsupported_type');
      else extractSite(site, baseUrl, result.sites, skip);
    }
  }
  return result;
}
