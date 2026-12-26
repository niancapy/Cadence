import { createHash } from 'node:crypto';
import { existsSync, lstatSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { isDeepStrictEqual, types } from 'node:util';
import { Script, createContext } from 'node:vm';
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { verifyPlugin as verifyComicPlugin } from '../../keiyoushi-converter/lib/verifier.mjs';
import { isPublicHttpUrl, resolveUrl } from './config-loader.mjs';

const schema = JSON.parse(readFileSync(
  new URL('../../../shared/protocol/extension-index.v2.schema.json', import.meta.url),
));
const accepts = fixtureMatcher(schema.$defs);
const methods = {
  popular: 'getPopular', latest: 'getLatest', search: 'search', detail: 'getDetail', streams: 'getStream',
};

export function validateVideoManifest(manifest) {
  if (manifest?.mediaType !== 'video' || Object.hasOwn(manifest, 'origin') ||
      (manifest.engine !== undefined && manifest.engine !== 'cadence') ||
      !accepts(schema.$defs.manifest, manifest) || !manifest.contentWarning ||
      !isPublicHttpUrl(manifest.baseUrl) || manifest.mirrors?.some(url => !isPublicHttpUrl(url)) ||
      (manifest.iconUrl?.startsWith('https:') && !isPublicHttpUrl(manifest.iconUrl)) ||
      (manifest.description !== undefined && (!manifest.description.trim() || manifest.description.length > 240)) ||
      !Object.keys(methods).every(cap => manifest.capabilities.includes(cap)) ||
      manifest.capabilities.length !== Object.keys(methods).length) {
    throw Error('Invalid video manifest');
  }
}

const digest = bytes => createHash('sha256').update(bytes).digest('hex');

export function verifyVideoPlugin(sourceBytesOrString) {
  const bytes = Buffer.from(sourceBytesOrString);
  const source = new TextDecoder('utf8', { fatal: true }).decode(bytes);
  const forbidden = /\b(?:eval|Function|require|import|process|sendMessage|fetch|XMLHttpRequest|WebSocket|setTimeout|setInterval|console|Deno|Bun|constructor)\b/;
  const normalized = source.replace(/\\(?:u([\da-f]{4})|x([\da-f]{2})|u\{([\da-f]{1,6})\})/gi,
    (_, unicode, hex, point) => String.fromCodePoint(parseInt(unicode || hex || point, 16)));
  if (forbidden.test(normalized)) throw Error('Forbidden API');
  const context = createContext(Object.create(null), {
    codeGeneration: { strings: false, wasm: false }, microtaskMode: 'afterEvaluate',
  });
  const run = code => new Script(code).runInContext(context, { timeout: 250 });
  run('globalThis.console = undefined; globalThis.cadence = { http: {}, html: {}, crypto: {}, storage: {} };');
  run(source);
  const manifest = JSON.parse(run('JSON.stringify(globalThis.manifest)'));
  validateVideoManifest(manifest);
  // Older generated scripts did not check embedded request targets at installation.
  const targets = /"(?:apiUrl|homeUrl|url|firstPageUrl|searchUrl)"\s*:\s*("(?:[^"\\]|\\.)*")/g;
  const origin = new URL(manifest.baseUrl).origin;
  for (const [, literal] of source.matchAll(targets)) {
    const url = resolveUrl(JSON.parse(literal), manifest.baseUrl);
    if (!url || new URL(url).origin !== origin) throw Error('Invalid request URL');
  }
  const names = Object.values(methods);
  const exports = run('[' + names.map(name => 'globalThis.' + name).join(',') + ']');
  for (const [index, method] of names.entries()) {
    if (!types.isAsyncFunction(exports[index]) || types.isGeneratorFunction(exports[index])) {
      throw Error('Missing async ' + method);
    }
  }
  const sha256 = digest(bytes);
  if (manifest.sha256 !== undefined && manifest.sha256 !== sha256) throw Error('Digest mismatch');
  return { ...manifest, sha256 };
}

export function readVerifiedIndex(outDir) {
  const read = path => {
    const file = join(outDir, path);
    if (!lstatSync(file).isFile()) throw Error('Invalid bundle file');
    return readFileSync(file);
  };
  const index = JSON.parse(read('index.v2.json'));
  if (!accepts(schema, index)) throw Error('Invalid index');
  if (index.plugins.length && !lstatSync(join(outDir, 'plugins')).isDirectory()) throw Error('Invalid plugins directory');
  if (existsSync(join(outDir, 'video-index.v2.json'))) {
    const video = JSON.parse(read('video-index.v2.json'));
    if (!accepts(schema, video) ||
        !isDeepStrictEqual(video.plugins, index.plugins.filter(p => p.mediaType === 'video'))) {
      throw Error('Video index mismatch');
    }
  }
  const ids = new Set();
  for (const { scriptUrl, ...entry } of index.plugins) {
    if (scriptUrl !== './plugins/' + entry.id + '.js' || ids.has(entry.id)) {
      throw Error('Invalid script path or duplicate');
    }
    ids.add(entry.id);
    const bytes = read(scriptUrl);
    if (digest(bytes) !== entry.sha256) throw Error('Digest mismatch');
    const verify = entry.mediaType === 'comic' ? verifyComicPlugin : verifyVideoPlugin;
    if (!isDeepStrictEqual(verify(bytes), entry)) throw Error('Manifest mismatch');
  }
  return index;
}

export function verifyIndexBundle(outDir) {
  return { verified: readVerifiedIndex(outDir).plugins.length };
}
