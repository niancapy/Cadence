import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, globSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';
import { verifyPlugin } from '../keiyoushi-converter/lib/verifier.mjs';

const converter = join(import.meta.dirname, '../keiyoushi-converter/cli.mjs');
const vod = join(import.meta.dirname, '../vod-converter/cli.mjs');
const read = file => JSON.parse(readFileSync(file));

export function verify(out) {
  execFileSync(process.execPath, [converter, '--verify-only', '--zh-only', '--out-dir', out]);
  execFileSync(process.execPath, [vod, '--verify-only', '--out-dir', out]);
}

export function publish(stage, out) {
  const backup = stage + '.previous';
  if (existsSync(out)) {
    const allowed = ['index.v2.json', 'video-index.v2.json', 'plugins', 'manifest-summary.json',
      'verification-report.json', 'verification-report.md'];
    if (readdirSync(out).some(name => !allowed.includes(name)) ||
        (existsSync(join(out, 'plugins')) && readdirSync(join(out, 'plugins'), { withFileTypes: true })
          .some(file => !file.isFile() || !/^(kei|vod)\.[\w.-]+\.js$/.test(file.name)))) {
      throw Error('Use a dedicated bundle output directory');
    }
    renameSync(out, backup);
  }
  try {
    renameSync(stage, out);
  } catch (error) {
    if (existsSync(backup)) renameSync(backup, out);
    throw error;
  }
  if (existsSync(backup)) rmSync(backup, { recursive: true });
}

export async function build({ upstream, base, videoIndex, indexPb, out, sources = join(import.meta.dirname, 'sources') }) {
  if (!!upstream === !!base || !videoIndex || !out) throw Error('Expected (--base DIR | --upstream DIR) --video-index FILE --out DIR');
  out = resolve(out);
  if ([base, upstream, dirname(videoIndex)].some(dir => dir && resolve(dir) === out)) throw Error('Output overlaps input');
  mkdirSync(dirname(out), { recursive: true });
  const temp = mkdtempSync(out + '.build-');
  const stage = temp + '.bundle';
  try {
    if (upstream) {
      base = join(temp, 'converted');
      execFileSync(process.execPath, [converter, '--zh-only', '--source-dir', upstream, '--out-dir', base,
        ...(indexPb ? ['--index-pb', indexPb] : [])], { stdio: 'inherit' });
    }
    const index = read(join(base, 'index.v2.json'));
    const video = read(videoIndex);
    if (video.plugins.length !== 33) throw Error('Expected 33 videos');
    const comics = new Map();
    const scripts = new Map();
    function inherit(entry, dir, type) {
      const { id, scriptUrl } = entry;
      if (scripts.has(id)) throw Error('Duplicate id ' + id);
      if (entry.mediaType !== type || !/^zh(?:-|$)/i.test(entry.lang) || !/^[\w.-]+$/.test(id) ||
          scriptUrl !== './plugins/' + id + '.js' || (type === 'video' && !id.startsWith('vod.zh.'))) {
        throw Error('Invalid Chinese ' + type + ' entry');
      }
      const bytes = readFileSync(join(dir, scriptUrl));
      const digest = data => createHash('sha256').update(data).digest('hex');
      if (digest(bytes) === entry.sha256) scripts.set(id, bytes);
      else {
        // Git may check out LF blobs with CRLF on Windows.
        const lf = Buffer.from(bytes.toString('utf8').replaceAll('\r\n', '\n'));
        if (digest(lf) !== entry.sha256) throw Error('Digest mismatch for ' + id);
        scripts.set(id, lf);
      }
    }
    for (const entry of index.plugins) {
      if (entry.mediaType === 'video') continue;
      inherit(entry, base, 'comic');
      comics.set(entry.id, entry);
    }
    const manual = new Set();
    for (const file of globSync('*.js', { cwd: sources }).sort()) {
      const { manifest, install } = await import(pathToFileURL(join(sources, file)));
      const id = manifest.id;
      if (manual.has(id)) throw Error('Duplicate handwritten id ' + id);
      manual.add(id);
      const code = 'globalThis.manifest = ' + JSON.stringify(manifest) + ';\n(' + install.toString() + ')();\n';
      const entry = verifyPlugin(code);
      if (entry.id !== id || !/^kei\.zh(?:-[\w-]+)?\./.test(id)) throw Error('Invalid handwritten id');
      comics.set(id, { ...entry, scriptUrl: './plugins/' + id + '.js' });
      scripts.set(id, code);
    }
    for (const entry of video.plugins) inherit(entry, dirname(videoIndex), 'video');
    if (!comics.size) throw Error('Empty comic bundle');
    mkdirSync(join(stage, 'plugins'), { recursive: true });
    for (const [id, code] of scripts) writeFileSync(join(stage, 'plugins', id + '.js'), code, { flag: 'wx' });
    const updatedAt = new Date().toISOString();
    index.repo = { ...index.repo, updatedAt, name: 'Cadence 官方扩展仓' };
    video.repo = { ...video.repo, updatedAt, name: 'Cadence 官方影视仓（纯视频）' };
    index.plugins = [...comics.values(), ...video.plugins];
    const summary = { comics: comics.size, handwritten: manual.size, videos: video.plugins.length };
    writeFileSync(join(stage, 'index.v2.json'), JSON.stringify(index) + '\n');
    writeFileSync(join(stage, 'video-index.v2.json'), JSON.stringify(video) + '\n');
    writeFileSync(join(stage, 'manifest-summary.json'), JSON.stringify(summary) + '\n');
    verify(stage);
    publish(stage, out);
    return summary;
  } finally {
    rmSync(temp, { recursive: true, force: true });
    rmSync(stage, { recursive: true, force: true });
  }
}

if (import.meta.main) {
  const options = Object.fromEntries(['upstream', 'base', 'video-index', 'index-pb', 'out', 'sources']
    .map(key => [key, { type: 'string' }]));
  const { values } = parseArgs({ options });
  console.log(await build({ ...values, videoIndex: values['video-index'], indexPb: values['index-pb'] }));
}
