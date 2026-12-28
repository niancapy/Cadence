import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { verifyVideoPlugin } from '../../vod-converter/lib/verifier.mjs';
import { verifyPlugin } from '../../keiyoushi-converter/lib/verifier.mjs';
import { verifyRepo } from '../../keiyoushi-converter/cli.mjs';
import { parseIndexPb } from '../../keiyoushi-converter/lib/index-pb.mjs';
import { scanSources } from '../../keiyoushi-converter/lib/source-scanner.mjs';
import { recordResults } from '../verify-live.mjs';
import { build } from '../build.mjs';

test('override, add, inherit 33 videos, clean stale files and reject duplicates before replacement', async t => {
  const root = mkdtempSync(join(tmpdir(), 'zh-build-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const sources = join(root, 'sources');
  const out = join(root, 'out');
  mkdirSync(sources);
  mkdirSync(join(root, 'plugins'));
  const repo = { id: 'test', name: 'test' };
  const common = { schemaVersion: 2, name: 'Sample', version: '1', lang: 'zh', nsfw: false,
    contentWarning: 'safe', baseUrl: 'https://example.org' };
  const comic = { ...common, mediaType: 'comic', capabilities: ['search', 'detail', 'pages'], id: 'kei.zh.sample' };
  function install() {
    globalThis.search = async () => ({ items: [] });
    globalThis.getDetail = async () => ({});
    globalThis.getChapterPages = async () => ({ pages: [] });
  }
  function entry(manifest) {
    const video = manifest.mediaType === 'video';
    const methods = video ? ['getPopular', 'getLatest', 'search', 'getDetail', 'getStream'] : ['search', 'getDetail', 'getChapterPages'];
    const code = 'globalThis.manifest=' + JSON.stringify(manifest) + ';\n' +
      methods.map(name => 'globalThis.' + name + '=async()=>{};').join('\n');
    const scriptUrl = './plugins/' + manifest.id + '.js';
    writeFileSync(join(root, scriptUrl), code);
    return { ...(video ? verifyVideoPlugin(code) : verifyPlugin(code)), scriptUrl };
  }
  const videos = Array.from({ length: 33 }, (_, i) => entry({ ...common, mediaType: 'video',
    id: 'vod.zh.sample' + i, capabilities: ['popular', 'latest', 'search', 'detail', 'streams'] }));
  const videoIndex = join(root, 'video-index.v2.json');
  writeFileSync(videoIndex, JSON.stringify({ schemaVersion: 2, repo, plugins: videos }));
  writeFileSync(join(root, 'index.v2.json'), JSON.stringify({ schemaVersion: 2, repo, plugins: [entry(comic)] }));
  const add = (file, id) => writeFileSync(join(sources, file), 'export const manifest=' +
    JSON.stringify({ ...comic, id, version: '2' }) + '; export ' + install);
  add('old.js', comic.id);
  add('new.js', 'kei.zh.new');
  const options = { base: root, videoIndex, sources, out };
  await build(options);
  writeFileSync(join(out, 'plugins/kei.en.stale.js'), '');
  await build(options);
  assert.equal(readdirSync(join(out, 'plugins')).length, 35);
  assert.equal(verifyRepo(out, true).verified, 35);
  const { plugins } = JSON.parse(readFileSync(join(out, 'index.v2.json')));
  assert.deepEqual(plugins.filter(p => p.mediaType === 'video'), videos);
  assert.equal(plugins.find(p => p.id === comic.id).version, '2');
  const results = [{ id: comic.id, stage: 'first_image' }, { id: 'kei.zh.new', failedAt: 'load' }];
  assert.throws(() => recordResults(out, results.slice(1), 'local'), /Incomplete/);
  recordResults(out, results, 'local');
  assert.equal(verifyRepo(out, true).verified, 35);
  const audited = JSON.parse(readFileSync(join(out, 'index.v2.json'))).plugins;
  assert.equal(audited.find(p => p.id === comic.id).verified.stage, 'first_image');
  assert.equal(audited.find(p => p.id === 'kei.zh.new').verified, undefined);
  assert.deepEqual(audited.filter(p => p.mediaType === 'video'), videos);
  add('duplicate.js', comic.id);
  await assert.rejects(build(options), /Duplicate/);
  assert.equal(verifyRepo(out, true).verified, 35);
});

test('recordResults renders catalog failure summaries and offline rows distinctly in Markdown', t => {
  const root = mkdtempSync(join(tmpdir(), 'zh-report-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, 'plugins'));
  const common = {
    schemaVersion: 2, name: 'Sample', version: '1', lang: 'zh', mediaType: 'comic',
    nsfw: false, contentWarning: 'safe', baseUrl: 'https://example.org',
    capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
  };
  const makeComic = id => {
    const code = 'globalThis.manifest=' + JSON.stringify({ ...common, id }) + ';\n' +
      ['getPopular', 'getLatest', 'search', 'getDetail', 'getChapterPages']
        .map(m => 'globalThis.' + m + '=async()=>{};').join('\n');
    const scriptUrl = './plugins/' + id + '.js';
    writeFileSync(join(root, scriptUrl), code);
    return { ...verifyPlugin(code), scriptUrl };
  };
  const entries = [
    makeComic('kei.zh.allfail'),
    makeComic('kei.zh.mixedfail'),
    makeComic('kei.zh.offlineonly'),
  ];
  writeFileSync(join(root, 'index.v2.json'), JSON.stringify({
    schemaVersion: 2, repo: { id: 'test', name: 'test' }, plugins: entries,
  }));
  recordResults(root, [
    { id: 'kei.zh.allfail', popular: 'loginRequired', search: 'loginRequired' },
    { id: 'kei.zh.mixedfail', popular: 0, latest: 'script', search: 0 },
    { id: 'kei.zh.offlineonly', offline: 'ok' },
  ], 'CN');
  const md = readFileSync(join(root, 'verification-report.md'), 'utf8');
  assert.match(md, /\| kei\.zh\.allfail \|  \| catalog \| popular:loginRequired, search:loginRequired \|/);
  assert.match(md, /\| kei\.zh\.mixedfail \|  \| catalog \| popular:0, latest:script, search:0 \|/);
  assert.match(md, /\| kei\.zh\.offlineonly \| offline \|  \|  \|/);
  const audited = JSON.parse(readFileSync(join(root, 'index.v2.json'), 'utf8')).plugins;
  for (const entry of audited) assert.equal(entry.verified, undefined);
});

test('verify-live.mjs --record-only rebuilds only verification-report.md without mutating index, scripts, or verified metadata', t => {
  const root = mkdtempSync(join(tmpdir(), 'zh-record-only-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, 'plugins'));
  const repo = { id: 'test', name: 'Cadence 官方扩展仓', updatedAt: '2026-12-28T02:34:49.807Z' };
  const videoRepo = { id: 'video', name: 'Cadence 官方影视仓（纯视频）', updatedAt: '2026-12-28T02:34:49.807Z' };
  const common = {
    schemaVersion: 2, name: 'Sample', version: '1', lang: 'zh',
    nsfw: false, contentWarning: 'safe', baseUrl: 'https://example.org',
  };
  const verifiedMeta = { at: '2026-12-28T02:34:49.807Z', stage: 'first_image', region: 'CN' };
  const writeComic = (id, verified) => {
    const manifest = { ...common, mediaType: 'comic', id, capabilities: ['popular', 'latest', 'search', 'detail', 'pages'] };
    const code = 'globalThis.manifest=' + JSON.stringify(manifest) + ';\n' +
      ['getPopular', 'getLatest', 'search', 'getDetail', 'getChapterPages']
        .map(m => 'globalThis.' + m + '=async()=>{};').join('\n') +
      (verified ? '\n;globalThis.manifest.verified = ' + JSON.stringify(verified) + ';\n' : '\n');
    const scriptUrl = './plugins/' + id + '.js';
    writeFileSync(join(root, scriptUrl), code);
    return { ...verifyPlugin(code), scriptUrl };
  };
  const writeVideo = i => {
    const manifest = { ...common, mediaType: 'video', id: 'vod.zh.v' + i, capabilities: ['popular', 'latest', 'search', 'detail', 'streams'] };
    const code = 'globalThis.manifest=' + JSON.stringify(manifest) + ';\n' +
      ['getPopular', 'getLatest', 'search', 'getDetail', 'getStream']
        .map(m => 'globalThis.' + m + '=async()=>{};').join('\n');
    const scriptUrl = './plugins/' + manifest.id + '.js';
    writeFileSync(join(root, scriptUrl), code);
    return { ...verifyVideoPlugin(code), scriptUrl };
  };
  const comics = [
    writeComic('kei.zh.verified_ok', verifiedMeta),
    writeComic('kei.zh.catalog_fail', null),
    writeComic('kei.zh.offline_only', null),
  ];
  const videos = Array.from({ length: 33 }, (_, i) => writeVideo(i));
  writeFileSync(join(root, 'index.v2.json'), JSON.stringify({ schemaVersion: 2, repo, plugins: [...comics, ...videos] }) + '\n');
  writeFileSync(join(root, 'video-index.v2.json'), JSON.stringify({ schemaVersion: 2, repo: videoRepo, plugins: videos }) + '\n');
  writeFileSync(join(root, 'manifest-summary.json'), JSON.stringify({ comics: 3, handwritten: 0, videos: 33 }) + '\n');
  writeFileSync(join(root, 'verification-report.json'), JSON.stringify([
    { id: 'kei.zh.verified_ok', stage: 'first_image', pixels: [800, 1200] },
    { id: 'kei.zh.catalog_fail', popular: 'loginRequired', search: 'loginRequired' },
    { id: 'kei.zh.offline_only', offline: 'ok' },
  ]));

  const snapshot = () => {
    const files = [
      'index.v2.json',
      'video-index.v2.json',
      'verification-report.json',
      ...readdirSync(join(root, 'plugins')).sort().map(f => join('plugins', f)),
    ];
    return Object.fromEntries(files.map(rel => [rel, readFileSync(join(root, rel))]));
  };
  const before = snapshot();

  execFileSync(process.execPath, [
    join(import.meta.dirname, '../verify-live.mjs'),
    '--out', root, '--record-only', '--region', 'GLOBAL',
  ]);

  const after = snapshot();
  assert.deepEqual(Object.keys(after), Object.keys(before));
  for (const rel of Object.keys(before)) {
    assert.ok(before[rel].equals(after[rel]), `Expected ${rel} to remain byte-identical under --record-only`);
  }
  const md = readFileSync(join(root, 'verification-report.md'), 'utf8');
  assert.match(md, /2026-12-28T02:34:49\.807Z/);
  assert.match(md, /\| kei\.zh\.verified_ok \| first_image \|  \|  \|/);
  assert.match(md, /\| kei\.zh\.catalog_fail \|  \| catalog \| popular:loginRequired, search:loginRequired \|/);
  assert.match(md, /\| kei\.zh\.offline_only \| offline \|  \|  \|/);
});

const { CADENCE_ZH_UPSTREAM: upstream, CADENCE_ZH_INDEX_PB: indexPb } = process.env;
if (upstream || indexPb) {
  test('b7e8d357b1ed Gradle inventory matches every Chinese index language and package', () => {
    const languages = sources => sources.filter(s => /^zh(?:-|$)/i.test(s.lang)).map(s => s.lang).sort();
    const scanned = new Map();
    for (const { gradle, lang, slug } of scanSources(upstream)) {
      const langs = languages(gradle.sources);
      if (langs.length) scanned.set(gradle.pkgName || lang + '.' + slug, langs);
    }
    const expected = new Map();
    for (const ext of parseIndexPb(readFileSync(indexPb)).extensions) {
      const langs = languages(ext.sources);
      if (langs.length) expected.set(ext.pkg.split('.').slice(-2).join('.'), langs);
    }
    assert.equal(scanned.size, 139);
    assert.equal([...scanned.values()].flat().length, 157);
    assert.deepEqual(scanned, expected);
  });
}
