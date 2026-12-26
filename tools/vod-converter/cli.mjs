#!/usr/bin/env node
import { createHash } from 'node:crypto';
import dns from 'node:dns/promises';
import {
  existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync,
  renameSync, rmdirSync, rmSync, writeFileSync,
} from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { BlockList, isIP } from 'node:net';
import { basename, dirname, join, resolve, sep } from 'node:path';
import { parseArgs } from 'node:util';
import { runInNewContext } from 'node:vm';
import { createProbeHtml } from './cadence-plugin-check.mjs';
import { compileDrpy2Site } from './engines/drpy2/index.mjs';
import { compileMacCmsSite, parseMacCmsXml } from './engines/maccms.mjs';
import { compileType4Site } from './engines/type4.mjs';
import { isPublicHttpUrl, parseTvboxBytes } from './lib/config-loader.mjs';
import { makePluginId } from './lib/key-codec.mjs';
import { classifySiteNsfw } from './lib/nsfw-classifier.mjs';
import { readVerifiedIndex, verifyIndexBundle, verifyVideoPlugin } from './lib/verifier.mjs';

const maxBytes = 8 * 1024 * 1024;
const concurrency = 8;
const maxConfigs = 512;
const maxSites = 8192;
const defaultOut = resolve('dist/cadence-vod-repo');
const hash = value => createHash('sha256').update(value).digest('hex');
const json = value => JSON.stringify(value, null, 2) + '\n';
const utf8 = new TextDecoder('utf8', { fatal: true });
const specialV6 = new BlockList();
specialV6.addSubnet('2001::', 23, 'ipv6');
specialV6.addSubnet('2001:db8::', 32, 'ipv6');
specialV6.addSubnet('2002::', 16, 'ipv6');
specialV6.addSubnet('3fff::', 20, 'ipv6');

export function publicAddress(address) {
  if (isIP(address) === 4) return isPublicHttpUrl('http://' + address);
  return isIP(address) === 6 && /^[23][a-f\d]{3}:/i.test(address) &&
    !address.includes('%') && !specialV6.check(address, 'ipv6');
}

function pinnedLookup(host, options, done) {
  dns.lookup(host, { all: true, order: 'ipv4first' }).then(records => {
    if (!records.length || records.some(record => !publicAddress(record.address))) {
      done(Error('private_address'));
      return;
    }
    // Pass only the checked address to this socket. Keep the original hostname for Host and TLS.
    done(null, records[0].address, records[0].family);
  }, done);
}

function publicUrl(raw, base) {
  if (typeof raw !== 'string' || /[\s\\#\x00-\x1f\x7f]/.test(raw) ||
      /^(?:https?:)?\/\/[^/?]*[%@]/i.test(raw)) throw Error('invalid_url');
  const url = URL.parse(raw, base);
  if (!url || !isPublicHttpUrl(url.href)) throw Error('invalid_url');
  return url;
}

export async function download(raw, { headers = {}, media = false, followRedirects = true, form } = {}) {
  const signal = AbortSignal.timeout(10000);
  let url = publicUrl(raw);
  const safeHeaders = { 'User-Agent': 'Mozilla/5.0', 'Accept-Encoding': 'identity' };
  for (const [key, value] of Object.entries(headers)) {
    if (/^(?:user-agent|accept|accept-language|referer|origin)$/i.test(key)) safeHeaders[key] = value;
  }
  if (form !== undefined) safeHeaders['Content-Type'] = 'application/x-www-form-urlencoded';
  if (media) safeHeaders.Range = 'bytes=0-1023';
  for (let hop = 0; hop <= 5; hop++) {
    const client = url.protocol === 'https:' ? https : http;
    const response = await new Promise((accept, reject) => {
      const options = { agent: false, autoSelectFamily: false, lookup: pinnedLookup, signal, headers: safeHeaders };
      if (form === undefined) {
        client.get(url, options, accept).on('error', reject);
      } else {
        client.request(url, { ...options, method: 'POST' }, accept).on('error', reject).end(form);
      }
    });
    const status = response.statusCode;
    if (form === undefined && followRedirects && [301, 302, 303, 307, 308].includes(status) && response.headers.location) {
      response.destroy();
      const next = publicUrl(response.headers.location, url);
      if (next.origin !== url.origin) {
        for (const key of Object.keys(safeHeaders)) {
          if (/^(?:referer|origin)$/i.test(key)) delete safeHeaders[key];
        }
      }
      url = next;
      continue;
    }
    if (status < 200 || status >= 300) {
      response.destroy();
      throw Error('http_' + status);
    }
    const chunks = [];
    let bytes = 0;
    for await (const chunk of response) {
      bytes += chunk.length;
      if (bytes > maxBytes) throw Error('file_too_large');
      chunks.push(chunk);
      if (media && bytes >= 1024) break;
    }
    const body = Buffer.concat(chunks);
    if (media && !body.toString('utf8', 0, 1024).trimStart().startsWith('#EXTM3U') &&
        body.toString('ascii', 4, 8) !== 'ftyp') throw Error('invalid_media');
    return { body, status, url: url.href };
  }
  throw Error('redirect_limit');
}

async function batch(items, worker) {
  const results = [];
  let cursor = 0;
  async function work() {
    while (cursor < items.length) {
      const index = cursor++;
      results[index] = await worker(items[index]);
    }
  }
  await Promise.all(Array.from({ length: Math.min(concurrency, items.length) }, work));
  return results;
}

function localBytes(file) {
  const stat = lstatSync(file);
  if (!stat.isFile() || stat.size > maxBytes) throw Error('invalid_file');
  return readFileSync(file);
}

function inputFiles(path) {
  if (!lstatSync(path).isDirectory()) return [path];
  const files = [];
  for (const entry of readdirSync(path, { withFileTypes: true })) {
    if (entry.name.startsWith('.')) continue;
    const file = join(path, entry.name);
    if (entry.isDirectory()) files.push(...inputFiles(file));
    else if (entry.isFile() && /\.(?:jsonc?|txt|conf|png|jpe?g)$/i.test(file)) files.push(file);
  }
  return files;
}

// Only an explicitly local parent can resolve a local child. Remote data never selects a file.
function childSource(parent, url) {
  if (!parent.root || new URL(url).origin !== 'https://local.invalid') return { url };
  const relative = decodeURIComponent(new URL(url).pathname.slice(1));
  const file = resolve(parent.root, relative);
  if (!file.startsWith(parent.root + sep) || !realpathSync(file).startsWith(parent.root + sep)) {
    throw Error('invalid_file');
  }
  return { file, root: parent.root, url };
}

async function readSource(source) {
  if (source.file) return { body: localBytes(source.file), url: source.url };
  return download(source.url);
}

const keyOf = source => source.file ?? source.url;
const label = source => hash(keyOf(source)).slice(0, 16);

async function collect(inputs, report, skip) {
  const seen = new Set();
  const sites = new Map();
  let queue = [];
  function enqueue(source) {
    const key = keyOf(source);
    if (/\.(?:m3u8?|jar|py)(?:[?#]|$)/i.test(key)) return skip('unsupported_config', label(source));
    if (seen.has(key)) return skip('duplicate_config', label(source));
    if (seen.size >= maxConfigs) return skip('config_limit', label(source));
    seen.add(key);
    queue.push(source);
  }
  function enqueueUrl(url) {
    try {
      enqueue({ url: publicUrl(url).href });
    } catch (error) {
      skip('invalid_url', hash(url).slice(0, 16), error);
    }
  }
  for (const input of inputs) {
    if (/^https?:\/\//i.test(input)) {
      enqueueUrl(input);
      continue;
    }
    for (const file of inputFiles(realpathSync(input))) {
      const source = { file, root: dirname(file), url: 'https://local.invalid/' + encodeURIComponent(basename(file)) };
      if (/\.txt$/i.test(file)) {
        const lines = utf8.decode(localBytes(file)).split(/\r?\n/).map(s => s.trim()).filter(s => s && !s.startsWith('#'));
        if (lines.length && /^https?:\/\//i.test(lines[0])) {
          for (const line of lines) enqueueUrl(line);
          continue;
        }
      }
      enqueue(source);
    }
  }

  for (let depth = 0; queue.length; depth++) {
    const level = queue;
    queue = [];
    const configs = await batch(level, async source => {
      try {
        const { body, url } = await readSource(source);
        return parseTvboxBytes(body, { baseUrl: url, sourceLabel: label(source) });
      } catch (error) {
        skip('config_fetch_failed', label(source), error);
      }
    });
    for (const [i, config] of configs.entries()) {
      if (!config) continue;
      const source = level[i];
      const sourceLabel = label(source);
      report.totalSites += config.siteCount ?? 0;
      if (config.liveCount) skip('live_unsupported', sourceLabel, null, config.liveCount);
      for (const entry of config.skipped) skip(entry.reason, sourceLabel);
      for (const route of config.routes) {
        if (depth >= 6) {
          skip('depth_limit', sourceLabel);
          continue;
        }
        try {
          enqueue(childSource(source, route.url));
        } catch (error) {
          skip('invalid_route', sourceLabel, error);
        }
      }
      for (const site of config.sites) {
        let rule;
        if (site.engine === 'drpy2') {
          try {
            rule = childSource(source, site.apiUrl);
          } catch (error) {
            skip('rule_fetch_failed', sourceLabel, error);
            continue;
          }
        } else if (site.apiUrl.startsWith('https://local.invalid/')) {
          skip('invalid_url', sourceLabel);
          continue;
        }
        const key = rule ? keyOf(rule) : site.apiUrl.replace(/\/(?=\?|$)/, '');
        if (sites.has(key)) {
          skip('duplicate_site', sourceLabel);
          continue;
        }
        if (sites.size >= maxSites) {
          skip('site_limit', sourceLabel);
          continue;
        }
        sites.set(key, { site, rule, sourceLabel });
      }
    }
  }
  report.configs = seen.size;
  report.uniqueSites = sites.size;
  return [...sites.values()];
}

async function ratingSamples(site) {
  const url = new URL(site.apiUrl);
  if (site.engine === 'maccms') url.searchParams.set('ac', 'list');
  else url.searchParams.set('pg', '1');
  const { body } = await download(url.href, { followRedirects: false });
  const text = utf8.decode(body);
  const result = site.type === 0 ? parseMacCmsXml(text) : JSON.parse(text);
  const data = result.data ?? result;
  const list = Array.isArray(data) ? data : data.list;
  if (site.type === 4 && !list?.length) throw Error('empty_or_push_only_type4');
  return {
    categories: Array.isArray(data.class) ? data.class : site.categories,
    sampleTitles: Array.isArray(list) ? list.map(row => row.vod_name) : [],
  };
}

async function probeLive({ code, manifest }) {
  async function request({ url, query, headers, followRedirects, form }) {
    const target = publicUrl(url);
    for (const [key, value] of Object.entries(query ?? {})) target.searchParams.set(key, value);
    const response = await download(target.href, {
      form, followRedirects, headers: { Referer: manifest.baseUrl + '/', ...headers },
    });
    return { ...response, body: utf8.decode(response.body) };
  }
  const cadence = {
    http: {
      request,
      get: (url, options) => request({ ...options, url }),
      post: (url, form, options) => request({ ...options, url, form, followRedirects: false }),
    },
    html: createProbeHtml(),
    crypto: {
      base64UrlEncode: async text => Buffer.from(text).toString('base64url'),
      base64UrlDecode: async text => utf8.decode(Buffer.from(text, 'base64url')),
      base64Decode: async text => {
        if (text.length % 4 || !/^[\w+/]*={0,2}$/.test(text)) throw Error('invalid_base64');
        return utf8.decode(Buffer.from(text, 'base64'));
      },
    },
  };
  // Only the compiler's own generated code receives the network bridge.
  const plugin = { cadence };
  runInNewContext(code, plugin, { timeout: 250, contextCodeGeneration: { strings: false, wasm: false } });
  const { items } = await plugin.getPopular(1);
  if (!items.length) throw Error('empty_catalog');
  let lastError;
  for (const { mediaId } of items.slice(0, 2)) {
    try {
      const detail = await plugin.getDetail(mediaId);
      for (const line of detail.lines.slice(0, 2)) {
        try {
          const stream = await plugin.getStream(mediaId, line.episodes[0].epId);
          await download(stream.url, { media: true, headers: stream.httpHeaders });
          return;
        } catch (error) {
          lastError = error;
        }
      }
    } catch (error) {
      lastError = error;
    }
  }
  throw lastError ?? Error('no_episodes');
}

async function compileAll(candidates, live, skip) {
  const usedIds = new Set();
  const hosts = new Map();
  const samples = await batch(candidates, async ({ site, rule, sourceLabel }) => {
    try {
      if (rule) return { raw: utf8.decode((await readSource(rule)).body) };
      return live ? await ratingSamples(site) : {};
    } catch (error) {
      skip(rule ? 'rule_fetch_failed' : error.message === 'empty_or_push_only_type4'
        ? error.message : 'category_probe_failed', sourceLabel, error);
    }
  });
  for (const [index, sample] of samples.entries()) {
    if (!sample) continue;
    const { site, rule, sourceLabel } = candidates[index];
    try {
      const options = { usedIds, makePluginId, classifySiteNsfw, ...sample };
      let result;
      if (rule) {
        result = compileDrpy2Site(site, sample.raw, options);
      } else {
        result = site.type === 4 ? compileType4Site(site, options) : compileMacCmsSite(site, options);
      }
      if (result.status !== 'passed') {
        skip(result.reason, sourceLabel);
        continue;
      }
      if (/"(?:cookie|authorization|proxy-authorization|x-api-key|x-auth-token)"\s*:|[?&](?:token|api[_-]?key|access_token|signature)=/i.test(result.code)) {
        skip('private_config', sourceLabel);
        continue;
      }
      const entry = verifyVideoPlugin(result.code);
      // A live host can have several broken variants. Try them in input order until one passes.
      const endpoint = new URL(rule ? entry.baseUrl : site.apiUrl);
      let key = endpoint.hostname;
      if (!live && !rule) {
        endpoint.searchParams.delete('ac', 'list');
        endpoint.searchParams.delete('from');
        key += endpoint.pathname.replace(/\/from\/.*$/i, '').replace(/\/+$/, '') + endpoint.search;
      }
      if (!hosts.has(key)) hosts.set(key, []);
      hosts.get(key).push({ ...result, sourceLabel, entry: { ...entry, scriptUrl: './plugins/' + entry.id + '.js' } });
    } catch (error) {
      skip('compile_failed', sourceLabel, error);
    }
  }
  const tested = await batch([...hosts.values()], async group => {
    let selected;
    for (const result of group) {
      if (selected) {
        skip('duplicate_host', result.sourceLabel);
        continue;
      }
      try {
        if (live) await probeLive(result);
        selected = result;
      } catch (error) {
        skip('probe_failed', result.sourceLabel, error);
      }
    }
    return selected;
  });
  return tested.filter(Boolean);
}

function merge(out, target) {
  const dir = lstatSync(target).isDirectory() ? target : dirname(target);
  const indexPath = join(dir, 'index.v2.json');
  if (resolve(target) !== resolve(dir) && resolve(target) !== resolve(indexPath)) throw Error('Invalid target');
  const incoming = readVerifiedIndex(out);
  if (!incoming.plugins.length) throw Error('Empty video input');
  const stage = join(dir, '.vod-merge');
  mkdirSync(stage);
  const added = [];
  const secondary = join(dir, 'video-index.v2.json');
  const backup = join(stage, 'previous.json');
  let published = false;
  try {
    const current = readVerifiedIndex(dir);
    const ids = new Set(current.plugins.map(p => p.id));
    for (const entry of incoming.plugins) {
      if (entry.mediaType !== 'video' || ids.has(entry.id)) throw Error('Duplicate id or non-video input');
    }
    const plugins = [...current.plugins, ...incoming.plugins];
    const next = join(stage, 'index.v2.json');
    const video = join(stage, 'video-index.v2.json');
    writeFileSync(next, json({ ...current, plugins }));
    writeFileSync(video, json({ ...current, plugins: plugins.filter(p => p.mediaType === 'video') }));
    mkdirSync(join(dir, 'plugins'), { recursive: true });
    if (!lstatSync(join(dir, 'plugins')).isDirectory()) throw Error('Invalid plugins directory');
    for (const entry of incoming.plugins) {
      const file = join(dir, entry.scriptUrl);
      const staged = join(stage, entry.id + '.js');
      const bytes = readFileSync(join(out, entry.scriptUrl));
      if (hash(bytes) !== entry.sha256) throw Error('Digest mismatch');
      writeFileSync(staged, bytes);
      linkSync(staged, file);
      added.push(file);
    }
    if (existsSync(secondary)) linkSync(secondary, backup);
    renameSync(video, secondary);
    published = true;
    renameSync(next, indexPath);
  } catch (error) {
    if (published) {
      if (existsSync(backup)) renameSync(backup, secondary);
      else rmSync(secondary);
    }
    for (const file of added) rmSync(file);
    throw error;
  } finally {
    rmSync(stage, { recursive: true, force: true });
  }
}

export async function convert(inputs, out, live) {
  const report = {
    probeLive: live, totalSites: 0, passed: 0, engines: {}, ratings: { safe: 0, mixed: 0, nsfw: 0 },
    skipReasons: {}, skipped: [], plugins: [],
  };
  function skip(reason, sourceLabel, error, count = 1) {
    report.skipReasons[reason] = (report.skipReasons[reason] ?? 0) + count;
    const detail = error?.code ?? error?.message;
    const entry = { sourceLabel, reason, count };
    if (/^(?:[A-Z_0-9]+|http_\d+|invalid_\w+|private_address|redirect_limit|file_too_large|empty_catalog|no_episodes|No direct video stream|Video request failed|Forbidden API)$/.test(detail)) {
      entry.detail = detail;
    }
    report.skipped.push(entry);
  }
  if (existsSync(out) && readdirSync(out).length) throw Error('Use an empty output directory');
  const candidates = await collect(inputs, report, skip);
  const results = await compileAll(candidates, live, skip);
  report.passed = results.length;
  mkdirSync(dirname(out), { recursive: true });
  const stage = mkdtempSync(join(dirname(out), '.vod-'));
  try {
    mkdirSync(join(stage, 'plugins'));
    if (out === defaultOut) writeFileSync(join(stage, '.gitignore'), '*\n');
    for (const { tier, sourceLabel, entry, code } of results) {
      writeFileSync(join(stage, entry.scriptUrl), code, { flag: 'wx' });
      report.engines[tier] = (report.engines[tier] ?? 0) + 1;
      report.ratings[entry.contentWarning]++;
      report.plugins.push({ id: entry.id, tier, sourceLabel, contentWarning: entry.contentWarning });
    }
    const repo = { id: 'cadence-vod', name: 'Cadence VOD' };
    const index = { schemaVersion: 2, repo, plugins: results.map(r => r.entry) };
    writeFileSync(join(stage, 'index.v2.json'), json(index));
    for (const name of ['report.json', 'conversion-report.json']) writeFileSync(join(stage, name), json(report));
    const lines = ['# Cadence VOD', '', 'Sites ' + report.totalSites + ' · Passed ' + report.passed];
    for (const key of ['engines', 'ratings', 'skipReasons']) {
      lines.push('', '## ' + key, '');
      for (const [name, count] of Object.entries(report[key])) lines.push('- ' + name + ' ' + count);
    }
    writeFileSync(join(stage, 'conversion-report.md'), lines.join('\n') + '\n');
    verifyIndexBundle(stage);
    if (existsSync(out)) rmdirSync(out);
    renameSync(stage, out);
  } finally {
    rmSync(stage, { recursive: true, force: true });
  }
  const { skipped, plugins, ...summary } = report;
  console.log(JSON.stringify(summary));
}

if (import.meta.main) {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      input: { type: 'string', multiple: true },
      'out-dir': { type: 'string' }, out: { type: 'string' },
      'probe-live': { type: 'boolean' }, 'verify-only': { type: 'boolean' },
      'merge-into': { type: 'string' },
    },
  });
  const inputs = [...values.input ?? [], ...positionals];
  const verify = values['verify-only'];
  const target = values['merge-into'];
  const out = resolve(values['out-dir'] ?? values.out ?? (verify ? inputs.shift() : undefined) ?? defaultOut);
  if ((verify && (inputs.length || target || values['probe-live'])) ||
      (!verify && !inputs.length && (!target || values['probe-live']))) {
    throw Error('Usage: cli.mjs [--input] <file|directory|url> ... [--out-dir path] [--probe-live] [--verify-only] [--merge-into path]');
  }
  if (!verify && inputs.length) await convert(inputs, out, !!values['probe-live']);
  if (verify) console.log(JSON.stringify(verifyIndexBundle(out)));
  if (target) merge(out, target);
}
