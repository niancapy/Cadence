import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { Script, createContext } from 'node:vm';

const schema = JSON.parse(readFileSync(new URL('../../../shared/protocol/extension-index.v2.schema.json', import.meta.url)));
const accepts = fixtureMatcher(schema.$defs);
const definitions = JSON.parse(readFileSync(new URL('../../../shared/protocol/protocol.v1.json', import.meta.url))).$defs;
const unsafe = name => new RegExp(definitions[name].not.pattern, 'u');
const invalidKey = unsafe('ComicKey');
const invalidText = ['SafeText', 'DisplayText', 'PlainText'].map(unsafe);
const exportsByCapability = {
  lazyPages: 'resolvePageUrl', search: 'search', detail: 'getDetail', pages: 'getChapterPages', popular: 'getPopular', latest: 'getLatest',
};

function validUrl(value, https = false) {
  if (typeof value !== 'string' || !/^https?:\/\/[^/?#@]+(?:[/?]|$)/i.test(value) || /[\s\\#]/.test(value) || !URL.canParse(value)) return false;
  const url = new URL(value);
  return (!https || url.protocol === 'https:') && !url.username && !url.password;
}

export function validateManifest(m) {
  if (m?.schemaVersion !== 2 || m.mediaType !== 'comic' || (m.type !== undefined && m.type !== m.mediaType)) throw Error('Invalid schemaVersion or mediaType');
  if (typeof m.id !== 'string' || !/^[a-zA-Z0-9][\w.-]{1,63}$/.test(m.id) || invalidKey.test(m.id)) throw Error('Invalid id');
  for (const field of [m.name, m.description ?? 'ok']) {
    if (typeof field !== 'string' || !field.trim() || invalidText.some(re => re.test(field))) throw Error('Invalid plain text');
  }
  if (m.description?.length > 240) throw Error('Description too long');
  if (typeof m.version !== 'string' || !/^\d+(?:\.\d+)*$/.test(m.version)) throw Error('Invalid version');
  if (typeof m.lang !== 'string' || !/^[a-z]{2,8}(?:-[\da-z]{1,8})*$/i.test(m.lang)) throw Error('Invalid lang');
  if (typeof m.nsfw !== 'boolean' || (m.contentWarning !== undefined &&
      (!['safe', 'mixed', 'nsfw'].includes(m.contentWarning) || (m.contentWarning === 'nsfw') !== m.nsfw))) throw Error('Invalid nsfw');
  if (!validUrl(m.baseUrl) || (m.iconUrl !== undefined && !validUrl(m.iconUrl, true)) ||
      (m.mirrors !== undefined && (!Array.isArray(m.mirrors) || !m.mirrors.every(url => validUrl(url))))) throw Error('Invalid URL');
  for (const key of ['rateLimit', 'preferences', 'verified']) {
    if (key in m && !accepts(schema.$defs.manifest.properties[key], m[key])) throw Error('Invalid ' + key);
  }
  if (m.rateLimit) {
    const rule = schema.$defs.manifest.properties.rateLimit.properties.hosts.additionalProperties;
    for (const [host, limit] of Object.entries(m.rateLimit.hosts ?? {})) {
      if (!host.trim() || !accepts(rule, limit)) throw Error('Invalid rateLimit host');
    }
    for (const limit of [m.rateLimit, ...Object.values(m.rateLimit.hosts ?? {})]) {
      if (limit.permits < 1 || limit.periodMs < 100) throw Error('Invalid rateLimit');
    }
  }
  const prefs = m.preferences ?? [];
  if (prefs.length > 16 || new Set(prefs.map(p => p.key)).size !== prefs.length) throw Error('Invalid preferences');
  for (const pref of prefs) {
    if (pref.options && (!pref.options.length || new Set(pref.options.map(o => o.value)).size !== pref.options.length)) {
      throw Error('Invalid preference options');
    }
    if (pref.type === 'select' && 'defaultValue' in pref && !pref.options.some(o => o.value === pref.defaultValue)) {
      throw Error('Invalid select');
    }
  }
  if (m.verified) {
    const date = m.verified.at.slice(0, 10);
    if (!Number.isFinite(Date.parse(date)) || new Date(date).toISOString().slice(0, 10) !== date) throw Error('Invalid verified date');
  }
  const o = m.origin;
  if (o !== undefined && (o?.provider !== 'keiyoushi' || ![o.pkg, o.convertedBy, o.commit].every(x => typeof x === 'string' && x.trim()) ||
      (o.theme !== undefined && (typeof o.theme !== 'string' || !o.theme.trim())) ||
      (o.sourceId !== undefined && (typeof o.sourceId !== 'string' || !o.sourceId.trim())))) throw Error('Invalid origin');
  if (!Array.isArray(m.capabilities) || new Set(m.capabilities).size !== m.capabilities.length ||
      !['search', 'detail', 'pages'].every(cap => m.capabilities.includes(cap)) ||
      m.capabilities.some(cap => typeof cap !== 'string' || !Object.hasOwn(exportsByCapability, cap))) throw Error('Invalid capabilities');
}

export function verifyPlugin(input) {
  const bytes = Buffer.from(input);
  const source = new TextDecoder('utf8', { fatal: true }).decode(bytes);
  const script = new Script(source);
  const forbidden = /\b(?:eval|Function|require|import|process|sendMessage|fetch|XMLHttpRequest|WebSocket|setTimeout|setInterval|console|Deno|Bun)\b/;
  const code = source.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\//g, '');
  if (forbidden.test(code) || /\[\s*['"](?:eval|Function|require|process|sendMessage|fetch|XMLHttpRequest|WebSocket|setTimeout|setInterval|console)['"]\s*\]/.test(source)) {
    throw Error('Forbidden API');
  }
  const context = createContext(Object.create(null), {
    codeGeneration: { strings: false, wasm: false }, microtaskMode: 'afterEvaluate',
  });
  const run = code => new Script(code).runInContext(context, { timeout: 250 });
  run('globalThis.console = undefined; globalThis.cadence = { http: {}, html: {}, crypto: {}, storage: {} };');
  script.runInContext(context, { timeout: 250 });
  const manifest = JSON.parse(run('JSON.stringify(globalThis.manifest)'));
  validateManifest(manifest);
  for (const cap of manifest.capabilities) {
    const method = exportsByCapability[cap];
    if (!run('Object.prototype.toString.call(globalThis.' + method + ') === "[object AsyncFunction]"')) throw Error('Missing async ' + method);
  }
  for (const field of ['imageTransform', 'coverTransform']) {
    if (Object.hasOwn(manifest, field)) validateImageTransform(manifest[field]);
  }
  if (source.includes('ownsHeaders') || /(?:image|cover)Transform["']?\s*:|function validateImageTransform\b/.test(source) ||
      /\b(?:archiveEntry|listZipEntries|getBytes|postBytes|responseType|bodyEncoding)\b/.test(source)) {
    run('(' + probe.toString() + ')()');
    // Check entries in the VM before JSON serialization drops prototypes and undefined fields.
    const { requests, results, invalidTransform } = JSON.parse(run(`{
      const validateEntry = ${validateArchiveEntry};
      for (const result of globalThis.probeResult.results) {
        for (const page of result.pages ?? []) {
          if (Object.hasOwn(page, 'archiveEntry')) validateEntry(page.archiveEntry);
        }
      }
      JSON.stringify(globalThis.probeResult);
    }`));
    if (invalidTransform) throw Error('Invalid image transform');
    const adultSwitch = /(?:adultStatus|isAdult|nsfw|suggestive)["']?\s*(?:=|:)\s*["']?(?:1|true)\b|adult_mode["']?\s*(?:=|:)\s*["']?all\b/i;
    if (!manifest.nsfw && requests.some(value => adultSwitch.test(value.replace(/\\"/g, '"')))) {
      throw Error('Invalid default adult preference');
    }
    for (const result of results) {
      for (const row of [result, ...(result.items || []), ...(result.pages || [])]) {
        for (const key of ['imageTransform', 'coverTransform']) {
          if (Object.hasOwn(row, key)) validateImageTransform(row[key]);
        }
      }
    }
  }
  return { ...manifest, sha256: createHash('sha256').update(bytes).digest('hex') };
}

function probe() {
  const requests = [], results = [];
  globalThis.probeResult = { requests, results };
  const request = async (...args) => {
    requests.push(JSON.stringify(args));
    const { url, responseType } = args[0];
    if (responseType === 'base64') return { status: 200, url, body: '', bodyEncoding: 'base64', byteLength: 0, headers: {} };
    if (responseType === 'text') return { status: 200, url, body: '', headers: {} };
    return new Promise(() => {});
  };
  cadence.http = { get: request, post: request, request,
    getBytes: (url, options) => request({ ...options, url, method: 'GET', responseType: 'base64' }),
    postBytes: (url, body, options) => request({ ...options, url, method: 'POST', body, responseType: 'base64' }),
  };
  cadence.archive = { listZipEntries: async () => [] };
  cadence.storage.get = async () => false;
  cadence.crypto.base64UrlEncode = async () => 'LzE';
  cadence.crypto.base64UrlDecode = async () => '/1';
  const key = 'k1:LzE';
  for (const [name, args] of Object.entries({
    search: ['test'], getPopular: [], getLatest: [], getDetail: [key], getChapterPages: [key, key],
  })) {
    if (!globalThis[name]) continue;
    globalThis[name](...args).then(result => {
      if (result) results.push(result);
    }, error => {
      if (error?.message === 'Invalid image transform') globalThis.probeResult.invalidTransform = true;
    });
  }
}

export function validateArchiveEntry(entry) {
  const check = valid => { if (!valid) throw Error('Invalid archive entry'); };
  const integer = (n, min, max) => Number.isSafeInteger(n) && n >= min && n <= max;
  check(entry && typeof entry === 'object' && [Object.prototype, null].includes(Object.getPrototypeOf(entry)));
  const fields = ['name', 'offset', 'compressedSize', 'uncompressedSize', 'method', 'crc32', 'lfhAllowance'];
  check(Reflect.ownKeys(entry).length === fields.length && fields.every(key => Object.hasOwn(entry, key)));
  const { name, offset, compressedSize, uncompressedSize, method, crc32, lfhAllowance } = entry;
  check(typeof name === 'string' && !/[\x00-\x1f\x7f\\]|^\/|^[a-z]:|(?:^|\/)\.{1,2}(?:\/|$)/i.test(name) &&
    /\.(?:jpe?g|png|webp|gif|avif|bmp)$/i.test(name));
  check(integer(offset, 0, Number.MAX_SAFE_INTEGER));
  check(integer(compressedSize, 1, 16 * 1024 * 1024) && integer(uncompressedSize, 1, 16 * 1024 * 1024));
  check(method === 0 || method === 8);
  check(integer(crc32, 0, 0xffffffff) && integer(lfhAllowance, 30, 65536));
  return entry;
}

// Serialized into QuickJS as well. Never include values in validation errors.
export function validateImageTransform(value) {
  const check = valid => { if (!valid) throw Error('Invalid image transform'); };
  const integer = (n, min = 1, max = Number.MAX_SAFE_INTEGER) => Number.isSafeInteger(n) && n >= min && n <= max;
  const fields = (...allowed) => check(Object.keys(value).every(name => name === 'type' || allowed.includes(name)));
  const bytes = (text, encoding = 'utf8') => {
    check(typeof text === 'string');
    if (encoding === 'hex') {
      check(text.length % 2 === 0 && !/[^a-f0-9]/i.test(text));
      return text.length / 2;
    }
    if (encoding === 'base64') {
      check(text.length % 4 === 0 && /^[A-Za-z0-9+/]*={0,2}$/.test(text));
      if (text.endsWith('==')) check(/[AQgw]==$/.test(text));
      else if (text.endsWith('=')) check(/[AEIMQUYcgkosw048]=$/.test(text));
      return text.length / 4 * 3 - (text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0);
    }
    check(encoding === 'utf8');
    let size = 0;
    for (const char of text) {
      const code = char.codePointAt(0);
      check(code < 0xd800 || code > 0xdfff);
      size += code < 128 ? 1 : code < 2048 ? 2 : code < 65536 ? 3 : 4;
    }
    return size;
  };
  check(value && typeof value === 'object' && !Array.isArray(value));
  const { type, cipher, key, keyEncoding, iv, ivEncoding, prependedIvLength, count, mapping, rows, cols } = value;
  if (type === 'aesDecrypt') {
    fields('cipher', 'key', 'keyEncoding', 'iv', 'ivEncoding', 'prependedIvLength', 'padding', 'aad', 'aadEncoding', 'outputFormat');
    check(['CBC', 'ECB', 'CTR', 'GCM'].includes(cipher) && [16, 24, 32].includes(bytes(key, keyEncoding)));
    check([undefined, 'raw', 'dataUri'].includes(value.outputFormat));
    check([undefined, 'none'].includes(value.padding) || (value.padding === 'pkcs7' && ['CBC', 'ECB'].includes(cipher)));
    const size = cipher === 'GCM' ? 12 : 16;
    if (iv === undefined) {
      check(ivEncoding === undefined && prependedIvLength === (cipher === 'ECB' ? undefined : size));
    } else {
      check(cipher !== 'ECB' && prependedIvLength === undefined && bytes(iv, ivEncoding) === size);
    }
    if (value.aad === undefined) check(value.aadEncoding === undefined);
    else check(cipher === 'GCM' && bytes(value.aad, value.aadEncoding) <= 2 * 1024 * 1024);
  } else if (type === 'xorBytes') {
    fields('key', 'keyEncoding', 'maxBytes');
    check(integer(bytes(key, keyEncoding), 1, 4096) && (value.maxBytes === undefined || integer(value.maxBytes)));
  } else {
    check(value.skipGif === undefined || typeof value.skipGif === 'boolean');
    if (type === 'reverseVerticalStrips') {
      fields('count', 'skipGif', 'remainderMode');
      check(integer(count, 2, 256) && [undefined, 'firstDest'].includes(value.remainderMode));
    } else if (type === 'reverseHorizontalStrips') {
      fields('count', 'skipGif', 'maxHeight');
      check(integer(count, 2, 256) && (value.maxHeight === undefined || integer(value.maxHeight)));
    } else if (type === 'tileGrid') {
      fields('cols', 'rows', 'mapping', 'skipGif');
      const n = rows * cols;
      check(integer(cols, 1, 64) && integer(rows, 1, 64) && integer(n, 2, 256));
      check(Array.isArray(mapping) && mapping.length === n && new Set(mapping).size === n);
      for (const index of mapping) check(integer(index, 0, n - 1));
    } else {
      fields('axis', 'strips', 'skipGif');
      check(type === 'stripMap' && ['horizontal', 'vertical'].includes(value.axis));
      check(Array.isArray(value.strips) && integer(value.strips.length, 1, 256));
      for (const strip of value.strips) {
        check(Array.isArray(strip) && strip.length === 3 && integer(strip[0], 0) && integer(strip[1], 0) && integer(strip[2]));
      }
    }
  }
  return value;
}
