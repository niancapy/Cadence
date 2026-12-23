import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { Script, createContext } from 'node:vm';

const definitions = JSON.parse(readFileSync(new URL('../../../shared/protocol/protocol.v1.json', import.meta.url))).$defs;
const unsafe = name => new RegExp(definitions[name].not.pattern, 'u');
const invalidKey = unsafe('ComicKey');
const invalidText = ['SafeText', 'DisplayText', 'PlainText'].map(unsafe);
const exportsByCapability = {
  search: 'search', detail: 'getDetail', pages: 'getChapterPages', popular: 'getPopular', latest: 'getLatest',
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
  const o = m.origin;
  if (o?.provider !== 'keiyoushi' || ![o.pkg, o.convertedBy, o.commit].every(x => typeof x === 'string' && x.trim()) ||
      (o.theme !== undefined && (typeof o.theme !== 'string' || !o.theme.trim())) ||
      (o.sourceId !== undefined && (typeof o.sourceId !== 'string' || !o.sourceId.trim()))) throw Error('Invalid origin');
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
  return { ...manifest, sha256: createHash('sha256').update(bytes).digest('hex') };
}
