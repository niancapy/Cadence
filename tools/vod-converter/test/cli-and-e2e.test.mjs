import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import dns from 'node:dns/promises';
import { EventEmitter } from 'node:events';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import https from 'node:https';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Readable } from 'node:stream';
import test from 'node:test';
import { verifyPlugin } from '../../keiyoushi-converter/lib/verifier.mjs';
import { convert, download, publicAddress } from '../cli.mjs';
import { verifyIndexBundle } from '../lib/verifier.mjs';
import { BLOCKED_RULES, MXPRO_PAGES, MXPRO_RULE_JS } from './fixtures/drpy2-fixtures.mjs';
import { apiUrl, categories, movie } from './fixtures/maccms-fixtures.mjs';

function workspace(t) {
  const dir = mkdtempSync(join(tmpdir(), 'vod-cli-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function run(args, success = true, command = 'cli.mjs') {
  const result = spawnSync(process.execPath, [command, ...args], {
    cwd: new URL('../', import.meta.url), encoding: 'utf8',
  });
  assert.equal(result.status === 0, success, result.stderr || result.stdout);
  return result.stdout;
}

const read = path => JSON.parse(readFileSync(path, 'utf8'));
const write = (path, value) => writeFileSync(path, JSON.stringify(value));
const rule = MXPRO_RULE_JS.replace(/^.*'Cookie'.*$/m, '');

test('local storeHouse, urls, cycle, duplicate API, rule and excluded live/spider sources', t => {
  const dir = workspace(t);
  const out = join(dir, 'out');
  write(join(dir, 'root.json'), { storeHouse: [{ sourceUrl: 'routes.json' }] });
  write(join(dir, 'routes.json'), { urls: ['root.json', 'sites.json', 'file:///bad'] });
  write(join(dir, 'sites.json'), {
    lives: [{ url: 'https://mock.invalid/list.m3u' }],
    sites: [
      { type: 1, name: 'Film', api: apiUrl, categories },
      { type: 1, name: 'Mirror', api: apiUrl.replace('example.test', 'EXAMPLE.TEST:443') },
      { type: 0, name: 'Film', api: apiUrl + 'xml' },
      { type: 4, name: 'NSFW', api: apiUrl + 'remote' },
      { type: 3, name: 'App', api: 'csp_AppYsV2', ext: 'https://example.test/api.php/app/' },
      { type: 3, name: 'Template', api: './drpy2.js', ext: 'rule.js' },
      { type: 3, api: 'hook.js' }, { type: 3, api: 'x.py' }, { type: 3, api: 'x.jar' },
    ],
  });
  writeFileSync(join(dir, 'rule.js'), rule);
  writeFileSync(join(dir, 'hook.js'), BLOCKED_RULES.customLevel1JsHook);
  run(['--input', join(dir, 'root.json'), '--out-dir', out]);
  const report = read(join(out, 'report.json'));
  assert.equal(report.totalSites, 9);
  assert.equal(report.passed, 5);
  assert.deepEqual(report.ratings, { safe: 2, mixed: 2, nsfw: 1 });
  assert.deepEqual(report.skipReasons, {
    invalid_url: 1, duplicate_config: 1, live_unsupported: 1, duplicate_site: 1,
    py_spider: 1, jar_spider: 1, custom_drpy_js_hook: 1,
  });
  assert.equal(JSON.parse(run(['--verify-only', out])).verified, 5);
  const entry = read(join(out, 'index.v2.json')).plugins[0];
  assert.equal(run([join(out, entry.scriptUrl)], true, 'cadence-plugin-check.mjs').trim(),
    entry.id + ' ' + entry.sha256);
});

test('verify-only rejects repo, schema, digest and script tampering without rewriting the input', t => {
  const dir = workspace(t);
  const out = join(dir, 'out');
  write(join(dir, 'site.json'), { sites: [{ type: 1, api: apiUrl }] });
  run([dir, '--out', out]);
  const path = join(out, 'index.v2.json');
  const index = read(path);
  const entry = index.plugins[0];
  for (const invalid of [{ ...index, repo: undefined }, { ...index, repo: { name: ' ' } },
    { ...index, plugins: [{ ...entry, capabilities: ['pages'] }] },
    { ...index, plugins: [{ ...entry, sha256: '1'.repeat(64) }] }]) {
    write(path, invalid);
    run(['--verify-only', out], false);
    assert.equal(readFileSync(path, 'utf8'), JSON.stringify(invalid));
  }
  write(path, index);
  writeFileSync(join(out, entry.scriptUrl), ' ', { flag: 'a' });
  run(['--verify-only', out], false);
});

test('merge preserves comics, verifies both views and refuses duplicate IDs before writing', t => {
  const dir = workspace(t);
  const out = join(dir, 'out');
  const repo = join(dir, 'repo');
  mkdirSync(join(repo, 'plugins'), { recursive: true });
  const manifest = {
    schemaVersion: 2, mediaType: 'comic', id: 'kei.zh.test', name: 'Comic', version: '1',
    baseUrl: 'https://example.test', lang: 'zh', nsfw: false, capabilities: ['search', 'detail', 'pages'],
    origin: { provider: 'keiyoushi', pkg: 'fixture', commit: 'test', convertedBy: 'test' },
  };
  const script = 'globalThis.manifest = ' + JSON.stringify(manifest) +
    '; globalThis.search = globalThis.getDetail = globalThis.getChapterPages = async () => [];';
  const comic = { ...verifyPlugin(script), scriptUrl: './plugins/kei.zh.test.js' };
  writeFileSync(join(repo, comic.scriptUrl), script);
  const path = join(repo, 'index.v2.json');
  write(path, { schemaVersion: 2, repo: { id: 'repo', name: 'Repo' }, plugins: [comic] });
  const input = join(dir, 'input.json');
  write(input, { sites: [{ type: 1, name: 'Film', api: apiUrl }] });
  run([input, '--out', out, '--merge-into', repo]);
  assert.equal(verifyIndexBundle(repo).verified, 2);
  const merged = read(path);
  assert.deepEqual(merged.plugins[0], comic);
  assert.equal(readFileSync(join(repo, comic.scriptUrl), 'utf8'), script);
  assert.deepEqual(read(join(repo, 'video-index.v2.json')).plugins, merged.plugins.slice(1));
  run(['--out', out, '--merge-into', path], false);
  assert.deepEqual(read(path), merged);
  write(input, { sites: [
    { type: 1, name: 'Next', api: apiUrl + 'next' },
    { type: 1, name: 'Last', api: apiUrl + 'last' },
  ] });
  const second = join(dir, 'second');
  run([input, '--out', second]);
  const collision = join(repo, 'plugins/vod.zh.last.js');
  writeFileSync(collision, 'untracked');
  run(['--out', second, '--merge-into', path], false);
  assert.equal(existsSync(join(repo, 'plugins/vod.zh.next.js')), false);
  assert.equal(readFileSync(collision, 'utf8'), 'untracked');
  assert.deepEqual(read(path), merged);
  rmSync(collision);
  run(['--out', second, '--merge-into', path]);
  assert.equal(verifyIndexBundle(repo).verified, 4);
  assert.equal(read(join(repo, 'video-index.v2.json')).plugins.length, 3);
  write(join(repo, 'video-index.v2.json'), merged);
  run(['--verify-only', repo], false);
});

test('IPv4, IPv6 and translation or reserved ranges fail closed', () => {
  for (const address of ['127.0.0.1', '10.0.0.1', '100.64.0.1', '169.254.169.254', '172.16.1.1',
    '192.168.1.1', '198.18.0.1', '203.0.113.9', '224.1.1.1', '255.255.255.255', '::1',
    '::ffff:10.0.0.1', 'fe80::1', 'fc00::2', '64:ff9b::1', '2001:db8::1', '2002:7f00:1::1', '3fff::1']) {
    assert.equal(publicAddress(address), false, address);
  }
  assert.equal(publicAddress('2606:4700:4700::1111'), true);
  assert.equal(publicAddress('1.1.1.1'), true);
});

function transport(t, respond) {
  const requests = [];
  t.mock.method(https, 'get', (url, options, callback) => {
    const client = new EventEmitter();
    assert.equal(options.agent, false);
    assert.equal(options.autoSelectFamily, false);
    options.lookup(url.hostname, {}, (error, ip, family) => {
      if (error) return client.emit('error', error);
      assert.equal(ip, '1.1.1.1');
      assert.equal(family, 4);
      requests.push(url.href);
      const { location, body = '' } = respond(url, options);
      const response = Readable.from([Buffer.from(body)]);
      response.statusCode = location ? 302 : 200;
      response.headers = { location };
      callback(response);
    });
    return client;
  });
  return requests;
}

const address = { address: '1.1.1.1', family: 4 };

test('every redirect rechecks all DNS answers and only connects to a pinned address', async t => {
  let queries = 0;
  t.mock.method(dns, 'lookup', async (host, options) => {
    assert.equal(options.all, true);
    return ++queries === 1 ? [address] : [address, { address: 'fd00::1', family: 6 }];
  });
  const requests = transport(t, () => ({ location: '/again' }));
  await assert.rejects(download(apiUrl), /private_address/);
  assert.deepEqual(requests, [apiUrl]);
  assert.equal(queries, 2);
  await assert.rejects(download('http://127.0.0.1/'), /invalid_url/);
});

test('redirects reject local hosts and oversized bodies, media requires a real signature', async t => {
  t.mock.method(dns, 'lookup', async () => [address]);
  const requests = transport(t, url => {
    if (url.pathname === '/big') return { body: Buffer.alloc(8 * 1024 * 1024 + 1) };
    if (url.pathname === '/stream.mp4') return { body: '<html>challenge</html>' };
    return { location: 'https://169.254.169.254/' };
  });
  await assert.rejects(download(apiUrl), /invalid_url/);
  assert.equal(requests.length, 1);
  await assert.rejects(download('https://example.test/big'), /file_too_large/);
  await assert.rejects(download('https://example.test/stream.mp4', { media: true }), /invalid_media/);
});

test('live probe executes generated JSON and drpy2 lifecycles, checks media and rejects push sites', async t => {
  const dir = workspace(t);
  const out = join(dir, 'result');
  const list = join(dir, 'sources.txt');
  writeFileSync(list, 'https://config.example.test/start\n');
  t.mock.method(dns, 'lookup', async () => [address]);
  const requests = transport(t, url => {
    if (url.pathname === '/start') return { location: '/dir/store' };
    if (url.pathname === '/dir/store') return { body: JSON.stringify({ urls: ['vod'] }) };
    if (url.pathname === '/dir/vod') return { body: JSON.stringify({ sites: [
      { type: 1, api: apiUrl }, { type: 4, api: apiUrl + 'push' }, { type: 3, api: 'rule.js' },
    ] }) };
    if (url.pathname === '/dir/rule.js') return { body: rule };
    if (url.pathname.endsWith('push')) return { body: '{"list":[]}' };
    if (url.href.startsWith(apiUrl)) return { body: JSON.stringify({ class: categories, list: [movie] }) };
    if (url.pathname.endsWith('.m3u8')) return { body: '#EXTM3U\n' };
    return { body: MXPRO_PAGES[url.href] };
  });
  await convert([list], out, true);
  const report = read(join(out, 'report.json'));
  assert.deepEqual(report.engines, { 'maccms-json': 1, 'drpy2-muban': 1 });
  assert.equal(report.ratings.mixed, 2);
  assert.deepEqual(report.skipReasons, { empty_or_push_only_type4: 1 });
  assert.equal(requests.filter(s => s.includes('ids=42')).length, 2);
  assert.equal(requests.filter(s => s.includes('.m3u8')).length, 2);
});

test('equivalent provider paths, transport schemes and from variants yield one host', async t => {
  const dir = workspace(t);
  const out = join(dir, 'out');
  const sites = [apiUrl.slice(0, -1), apiUrl + '?ac=list', apiUrl.replace('https:', 'http:') + 'from/demo/',
    apiUrl + '?from=demo', apiUrl.replace('example.test', 'other.example.test')].map(api => ({ api, type: 1 }));
  write(join(dir, 'sites.json'), { sites });
  await convert([dir], out, false);
  const plugins = read(join(out, 'index.v2.json')).plugins;
  assert.deepEqual(plugins.map(p => new URL(p.baseUrl).hostname), ['example.test', 'other.example.test']);
});

test('probeLive posts the list form with pinned DNS and no redirects', async t => {
  const dir = workspace(t);
  const out = join(dir, 'out');
  write(join(dir, 'sites.json'), { sites: [{ type: 3, api: 'rule.js' }] });
  writeFileSync(join(dir, 'rule.js'), rule.replace('lazy:', "url:'/list;post;id=fyclass&page=fypage', lazy:"));
  t.mock.method(dns, 'lookup', async () => [address]);
  const posts = [];
  t.mock.method(https, 'request', (url, options, callback) => {
    const client = new EventEmitter();
    client.end = body => {
      options.lookup(url.hostname, {}, (error, ip) => {
        assert.ifError(error);
        assert.equal(ip, address.address);
        posts.push([url.pathname, options.method, options.headers['Content-Type'], body]);
        const html = MXPRO_PAGES['https://mxpro.example.test/vodshow/1--------1---.html'].replace('/201.', '/101.');
        const response = Readable.from([Buffer.from(html)]);
        response.statusCode = 200;
        callback(response);
      });
    };
    return client;
  });
  transport(t, url => {
    if (url.pathname === '/') return { body: '<html></html>' };
    if (url.pathname.endsWith('.m3u8')) return { body: '#EXTM3U\n' };
    return { body: MXPRO_PAGES[url.href] };
  });
  await convert([dir], out, true);
  assert.deepEqual(posts, [['/list', 'POST', 'application/x-www-form-urlencoded', 'id=1&page=1']]);
  assert.equal(read(join(out, 'report.json')).passed, 1);
});
