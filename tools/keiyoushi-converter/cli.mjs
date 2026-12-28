#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { isDeepStrictEqual, parseArgs } from 'node:util';
import { fixtureMatcher } from '../../scripts/schema-fixture.mjs';
import { parseIndexPb } from './lib/index-pb.mjs';
import { restProfile } from './engines/rest.mjs';
import { scanSources, imageBlock } from './lib/source-scanner.mjs';
import { verifyVideoPlugin } from '../vod-converter/lib/verifier.mjs';
import { verifyPlugin } from './lib/verifier.mjs';
import { multisrc } from './engines/multisrc/index.mjs';
import { transpile, extractHeaders } from './engines/declarative-transpiler.mjs';
import { render } from './engines/runtime.mjs';
import { tryConvertZhTemplate } from './engines/zh-templates/index.mjs';

const { version } = JSON.parse(readFileSync(new URL('./package.json', import.meta.url)));
const indexUrl = 'https://github.com/keiyoushi/extensions/raw/repo/index.pb';
const sourceUrl = 'https://github.com/keiyoushi/extensions-source.git';
const counts = (rows, key) => Object.fromEntries(Object.entries(Object.groupBy(rows, key))
  .map(([key, items]) => [key, items.length]).sort((a, b) => b[1] - a[1]));
const packages = rows => new Set(rows.map(row => row.dir)).size;

function summary(rows) {
  const passed = rows.filter(row => row.status === 'passed');
  const blocked = rows.filter(row => row.status === 'blocked');
  const manual = rows.filter(row => row.status === 'manual');
  const coverage = test => ({ passed: passed.filter(test).length, total: rows.filter(test).length });
  const zh = rows.filter(row => row.dir.startsWith('src/zh/'));
  return {
    scannedPackages: packages(rows), scannedSources: rows.length, passed: passed.length, passedPackages: packages(passed),
    tier1: passed.filter(row => row.tier === 'multisrc').length, tier2: passed.filter(row => row.tier === 'transpiled').length,
    imageTransform: passed.filter(row => row.imageTransform).length,
    tierZh: passed.filter(row => row.tier === 'zh-template').length,
    zh: coverage(row => row.lang === 'zh'), chinese: coverage(row => /^zh(?:-|$)/.test(row.lang)),
    zhPackages: { passed: packages(zh.filter(row => row.status === 'passed')), total: packages(zh) },
    themes: counts(passed.filter(row => row.theme), row => row.theme),
    blockedPackages: counts([...new Map(blocked.map(row => [row.dir, row])).values()], row => row.reason),
    blocked: counts(blocked, row => row.reason), manual: counts(manual, row => row.reason),
  };
}

function markdown({ commit, stats, rows }) {
  const fraction = ({ passed, total }) => passed + '/' + total + (total ? ' (' + (100 * passed / total).toFixed(1) + '%)' : '');
  const table = obj => Object.entries(obj).map(([name, n]) => '| ' + name + ' | ' + n + ' |').join('\n');
  return [
    '# Keiyoushi → Cadence Spec v2', '', 'Upstream ' + commit, '',
    'Scanned ' + stats.scannedPackages + ' packages and ' + stats.scannedSources + ' sources.',
    'Passed ' + stats.passed + ' plugins across ' + stats.passedPackages + ' packages. Tier 1 multisrc ' + stats.tier1 + ', Tier 2 transpiled ' + stats.tier2 + ', zh-template ' + stats.tierZh + ', imageTransform ' + stats.imageTransform + '.',
    'zh ' + fraction(stats.zh) + ', zh including variants ' + fraction(stats.chinese) + ', src/zh packages ' + fraction(stats.zhPackages) + '.',
    '', 'Pass means syntax, VM load, manifest, exports and digest checks. Website compatibility requires per-site testing.', '',
    ...['themes', 'blockedPackages', 'blocked', 'manual'].flatMap(key => ['| ' + key + ' | Count |', '| --- | ---: |', table(stats[key]), '']),
    '## Source diagnostics', '', '| Module | Language | Source ID | Theme | Tier | Status | Reason | Location |', '| --- | --- | --- | --- | --- | --- | --- | --- |',
    ...rows.map(row => '| ' + [row.dir, row.lang, row.sourceId, row.theme, row.tier, row.status, row.reason, row.path ? row.path + ':' + row.line : row.dir].join(' | ') + ' |'), '',
  ].join('\n');
}

function location(site, result) {
  if (result.reason === 'unsupported_theme') {
    const path = site.dir + '/build.gradle.kts';
    return { path, symbol: site.theme, line: site.gradle.themeLine };
  }
  const match = result.symbol ? site.code.indexOf(result.symbol) :
    site.code.search(/\b(?:addInterceptor|addNetworkInterceptor|Interceptor|parseAsProto|GraphQL|getSearchMangaList|searchMangaRequest|KeiSource|ParsedHttpSource)\b/);
  let line = site.code.slice(0, Math.max(0, match)).split('\n').length;
  for (const file of site.locations) {
    if (line <= file.lines) return { path: file.path, line };
    line -= file.lines;
  }
  return { path: site.dir + '/build.gradle.kts', line: 1 };
}

function convertSite(site, ext, source, commit) {
  const { gradle, code, theme, slug } = site;
  const definition = gradle.sources.find(item => item.id === source.id) ?? gradle.sources.find(item =>
    item.lang === source.lang && item.baseUrl === source.baseUrl) ?? gradle.sources.find(item => item.lang === source.lang);
  const baseUrl = (source.baseUrl || definition?.baseUrl || gradle.baseUrl || '').replace(/\/$/, '');
  const resolved = { ...source, baseUrl };
  let profile;
  if (site.problem) {
    profile = restProfile(code, resolved) ?? tryConvertZhTemplate({ site, source: resolved });
    if (profile?.imageTransform !== true) return site.problem;
  } else {
    profile = theme ? multisrc(site, resolved) : transpile(site, resolved);
    if (profile.reason) profile = tryConvertZhTemplate({ site, source: resolved }) ?? profile;
  }
  if (profile.reason) return profile;
  const { config } = profile;
  const mirrors = definition?.mirrors.filter(url => url !== baseUrl);
  const suffix = ext.sources.length > 1 ? '.' + source.id : '';
  const manifest = {
    schemaVersion: 2, id: 'kei.' + source.lang.toLowerCase() + '.' + slug + suffix,
    name: source.name || ext.name, mediaType: 'comic', version: ext.version + '.' + version, lang: source.lang,
    nsfw: ext.nsfw, contentWarning: ext.contentWarning, baseUrl,
    ...(mirrors?.length && { mirrors }), ...(ext.iconUrl && { iconUrl: ext.iconUrl }),
    origin: { provider: 'keiyoushi', pkg: ext.pkg, sourceId: source.id, theme, commit, convertedBy: 'keiyoushi-converter@' + version },
  };
  if (profile.ownsHeaders !== true) {
    const defaults = extractHeaders(code, baseUrl, site);
    if (!defaults) return { reason: 'custom_interceptor_or_protocol', symbol: code.includes('headersBuilder') ? 'headersBuilder' : 'Cookie' };
    Object.assign(config, defaults, { headers: { ...config.headers, ...defaults.headers } });
  }
  const permits = code.match(/\brateLimit\(\s*(?:permits\s*=\s*)?(\d+)\s*\)/)?.[1];
  if (permits) manifest.rateLimit = { permits: Number(permits), periodMs: 1000 };
  const script = render(manifest, profile);
  return { script, entry: verifyPlugin(script), imageTransform: profile.imageTransform, tier: profile.tier || (theme ? 'multisrc' : 'transpiled') };
}

export function buildRepo({ root, index, out, commit, langs, zhOnly = false }) {
  const extensions = new Map(index.extensions.map(ext => [ext.pkg.split('.').slice(-2).join('.'), ext]));
  const rows = [];
  const plugins = [];
  const seen = new Set();
  mkdirSync(join(out, 'plugins'), { recursive: true });
  const matches = lang => (!zhOnly || /^zh(?:-|$)/i.test(lang)) &&
    (!langs || langs.some(value => value === 'zh*' ? /^zh(?:-|$)/i.test(lang) : value.toLowerCase() === lang.toLowerCase()));
  for (const site of scanSources(root)) {
    const { dir, slug, lang, gradle, theme, problem } = site;
    const ext = extensions.get(gradle.pkgName || lang + '.' + slug);
    if (!ext?.sources.length) {
      if (!matches(lang)) continue;
      rows.push({ dir, lang, theme, status: 'manual', reason: 'missing_index_source' });
      continue;
    }
    for (const source of ext.sources) {
      if (!matches(source.lang)) continue;
      const row = { dir, pkg: ext.pkg, lang: source.lang, sourceId: source.id, theme };
      if (problem && (!imageBlock(problem) || site.hardBlock)) {
        rows.push({ ...row, status: 'blocked', ...problem, ...(imageBlock(problem) && { hardBlock: site.hardBlock.reason }) });
        continue;
      }
      let result;
      try {
        result = convertSite(site, ext, source, commit);
      } catch (error) {
        if (error.message === 'Unclosed Kotlin block') result = { reason: 'unsupported_kotlin_syntax' };
        else if (/^(?:Invalid |Missing async |Forbidden API|Description too long)/.test(error.message)) {
          result = { reason: 'contract_error', detail: error.message };
        } else throw error;
      }
      if (result.reason) {
        rows.push(problem ? { ...row, status: 'blocked', ...problem } :
          { ...row, status: 'manual', ...location(site, result), ...result });
        continue;
      }
      const { script, entry } = result;
      const id = entry.id;
      if (seen.has(id)) throw Error('Duplicate plugin id ' + id);
      seen.add(id);
      const scriptUrl = './plugins/' + id + '.js';
      writeFileSync(join(out, scriptUrl), script, { flag: 'wx' });
      plugins.push({ ...entry, scriptUrl });
      rows.push({ ...row, status: 'passed', id, tier: result.tier, imageTransform: result.imageTransform });
    }
  }
  const repo = {
    id: 'cadence-keiyoushi', name: 'Cadence Keiyoushi Converted Repo', shortName: 'KEI-JS',
    updatedAt: new Date().toISOString(), upstreamCommit: commit,
  };
  const report = { commit, stats: summary(rows), rows };
  writeFileSync(join(out, 'index.v2.json'), JSON.stringify({ schemaVersion: 2, repo, plugins }) + '\n');
  writeFileSync(join(out, 'conversion-report.json'), JSON.stringify(report, null, 2) + '\n');
  writeFileSync(join(out, 'conversion-report.md'), markdown(report));
  return report;
}

export function verifyRepo(out, zhOnly = false) {
  const index = JSON.parse(readFileSync(join(out, 'index.v2.json')));
  const schema = JSON.parse(readFileSync(new URL('../../shared/protocol/extension-index.v2.schema.json', import.meta.url)));
  const accepts = fixtureMatcher(schema.$defs);
  if (!accepts(schema, index)) throw Error('Invalid index');
  const ids = new Set();
  for (const { scriptUrl, ...entry } of index.plugins) {
    if (!/^[\w.-]+$/.test(entry.id) || scriptUrl !== './plugins/' + entry.id + '.js' || ids.has(entry.id)) throw Error('Invalid script path or duplicate');
    ids.add(entry.id);
    if (zhOnly && entry.mediaType === 'comic' && !/^zh(?:-|$)/i.test(entry.lang)) throw Error('Non-Chinese comic ' + entry.id);
    const verify = entry.mediaType === 'video' ? verifyVideoPlugin : verifyPlugin;
    if (!isDeepStrictEqual(verify(readFileSync(join(out, scriptUrl))), entry)) throw Error('Digest or manifest mismatch for ' + entry.id);
  }
  return { verified: ids.size };
}

async function main() {
  const { values } = parseArgs({ options: {
    'index-pb': { type: 'string', default: indexUrl }, 'source-dir': { type: 'string' },
    'out-dir': { type: 'string', default: 'dist/cadence-keiyoushi-repo' },
    'zh-only': { type: 'boolean' }, langs: { type: 'string' }, 'verify-only': { type: 'boolean' },
  } });
  const out = resolve(values['out-dir']);
  if (values['verify-only']) return verifyRepo(out, values['zh-only']);
  if (existsSync(out) && readdirSync(out).length) throw Error('Choose an empty output directory');
  const input = values['index-pb'];
  let bytes;
  if (/^https?:\/\//.test(input)) {
    const response = await fetch(input);
    if (!response.ok) throw Error('Index HTTP ' + response.status);
    bytes = Buffer.from(await response.arrayBuffer());
  } else bytes = readFileSync(input);
  const index = parseIndexPb(bytes);
  const temp = values['source-dir'] ? null : mkdtempSync(join(tmpdir(), 'kei-'));
  const root = values['source-dir'] || join(temp, 'src');
  mkdirSync(resolve(out, '..'), { recursive: true });
  const stage = mkdtempSync(out + '.stage-');
  try {
    if (temp) execFileSync('git', ['-c', 'core.longpaths=true', 'clone', '--depth', '1', sourceUrl, root], { stdio: 'inherit' });
    const commit = execFileSync('git', ['-C', root, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
    const { stats } = buildRepo({ root, index, out: stage, commit, zhOnly: values['zh-only'], langs: values.langs?.split(',').map(lang => lang.trim()) });
    if (!stats.scannedSources) throw Error('No matching sources');
    if (existsSync(out)) rmdirSync(out);
    renameSync(stage, out);
    return stats;
  } finally {
    if (temp) rmSync(temp, { recursive: true, force: true, maxRetries: 3 });
    if (existsSync(stage)) rmSync(stage, { recursive: true, force: true });
  }
}

if (import.meta.main) console.log(JSON.stringify(await main(), null, 2));
