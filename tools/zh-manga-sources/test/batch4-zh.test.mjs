import assert from 'node:assert/strict';
import { createCipheriv, createHash, createHmac } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { fixtureMatcher } from '../../../scripts/schema-fixture.mjs';
import { validateImageTransform, verifyPlugin } from '../../keiyoushi-converter/lib/verifier.mjs';
import { crypto as hostCrypto } from '../../keiyoushi-converter/test/fixtures/host.mjs';

const readJson = rel => JSON.parse(readFileSync(new URL(rel, import.meta.url), 'utf8'));
const manifestSchema = readJson('../../../shared/protocol/extension-manifest.v2.schema.json');
const accepts = fixtureMatcher(readJson('../../../shared/protocol/extension-index.v2.schema.json').$defs);

const picaFixture = readJson('../fixtures/b4-picacomic.json');
const jmFixture = readJson('../fixtures/b4-jinmantiantang.json');

const PICA_API_KEY = 'C69BAF41DA5ABD1FFEDC6D2FEA56B';
const PICA_HMAC_KEY = '~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn';
const JM_DISCOVERY_SECRET = 'diosfjckwpqpdfjkvnqQjsik';
const JM_TOKEN_SECRET = '185Hcomic3PAPP7R';

function md5Hex(text) {
  return createHash('md5').update(text, 'utf8').digest('hex');
}

function aes256EcbEncryptBase64(plaintext, keyUtf8, { wrapWhitespace = false } = {}) {
  const cipher = createCipheriv('aes-256-ecb', Buffer.from(keyUtf8, 'utf8'), null);
  cipher.setAutoPadding(true);
  const b64 = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]).toString('base64');
  if (!wrapWhitespace) return b64;
  return '  ' + b64.match(/.{1,16}/g).join('\r\n  ') + '\n';
}

async function loadSource(fileName) {
  const mod = await import('../sources/' + fileName);
  const code = 'globalThis.manifest = ' + JSON.stringify(mod.manifest) + ';\n(' + mod.install.toString() + ')();\n';
  return { manifest: mod.manifest, install: mod.install, code };
}

function plain(value) {
  return JSON.parse(JSON.stringify(value));
}

function createRuntime(code, { prefs = {}, storage = new Map(), baseUrl, onHttp, now = 1735520000000 } = {}) {
  const calls = [];
  let currentNow = now;
  async function request(method, url, body, options = {}) {
    const headers = options?.headers || {};
    const call = { method, url, body, options, headers };
    calls.push(call);
    const res = await onHttp(call);
    if (res instanceof Error) throw res;
    return {
      status: res.status ?? 200,
      url: res.url ?? url,
      headers: res.headers ?? {},
      body: typeof res.body === 'string' ? res.body : JSON.stringify(res.body ?? {}),
    };
  }
  const host = {
    Date: Object.assign(Date, { now: () => currentNow }),
    cadence: {
      source: { baseUrl: baseUrl || '' },
      prefs: {
        get: async key => prefs[key],
        getAll: async () => ({ ...prefs }),
      },
      storage: {
        get: async key => (storage.has(key) ? storage.get(key) : ''),
        set: async (key, value) => { storage.set(key, String(value)); return 'ok'; },
        remove: async key => { storage.delete(key); return 'ok'; },
      },
      crypto: hostCrypto,
      // Mirror real Flutter QuickJS runtime where cadence.error() throws directly.
      error(codeName, message) {
        throw Object.assign(new Error(message || codeName), { cadenceCode: codeName, code: codeName });
      },
      http: {
        get: (url, options) => request('GET', url, undefined, options),
        post: (url, body, options) => request('POST', url, body, options),
        request: ({ url, method = 'GET', body, ...options }) => request(method.toUpperCase(), url, body, options),
      },
    },
  };
  runInNewContext(code, host, { timeout: 1000, contextCodeGeneration: { strings: false, wasm: false } });
  return {
    host,
    calls,
    storage,
    setNow(value) { currentNow = value; },
    setPrefs(next) { Object.assign(prefs, next); },
  };
}

test('verifyPlugin static & probe checks pass for both picacomic and jinmantiantang', async () => {
  const pica = await loadSource('b4-picacomic.js');
  const jm = await loadSource('b4-jinmantiantang.js');

  assert.ok(accepts(manifestSchema, pica.manifest), 'picacomic manifest matches v2 schema');
  assert.ok(accepts(manifestSchema, jm.manifest), 'jinmantiantang manifest matches v2 schema');

  const verifiedPica = verifyPlugin(pica.code);
  const verifiedJm = verifyPlugin(jm.code);

  assert.equal(verifiedPica.id, 'kei.zh.picacomic');
  assert.equal(verifiedPica.lang, 'zh');
  assert.equal(verifiedPica.nsfw, true);
  assert.equal(verifiedPica.contentWarning, 'nsfw');
  assert.equal(verifiedPica.baseUrl, 'https://manhuabika.com');
  assert.equal(verifiedPica.origin?.pkg, 'eu.kanade.tachiyomi.extension.zh.picacomic');
  assert.equal(verifiedPica.origin?.sourceId, '5768337869316468367');
  assert.deepEqual(verifiedPica.preferences.map(p => p.key), [
    'username', 'password', 'imageQuality', 'appChannel', 'blockGenres',
  ]);

  assert.equal(verifiedJm.id, 'kei.zh.jinmantiantang');
  assert.equal(verifiedJm.lang, 'zh');
  assert.equal(verifiedJm.nsfw, true);
  assert.equal(verifiedJm.contentWarning, 'nsfw');
  assert.equal(verifiedJm.baseUrl, 'https://18comic.vip');
  assert.deepEqual(verifiedJm.mirrors, [
    'https://18comic.vip',
    'https://18comic.ink',
    'https://jmcomic-zzz.one',
    'https://jmcomic-zzz.org',
  ]);
  assert.deepEqual(verifiedJm.rateLimit, { permits: 3, periodMs: 2000 });
  assert.equal(verifiedJm.origin?.pkg, 'eu.kanade.tachiyomi.extension.zh.jinmantiantang');
  assert.equal(verifiedJm.origin?.sourceId, '6286738698187452081');
  assert.deepEqual(verifiedJm.preferences.map(p => p.key), [
    'apiNode', 'username', 'password', 'blockGenres',
  ]);
});

test('picacomic throws loginRequired with zero HTTP requests when credentials are missing', async () => {
  const { code, manifest } = await loadSource('b4-picacomic.js');
  for (const prefs of [{}, { username: 'fixture-user' }, { password: 'fixture-pass' }, { username: '   ', password: 'fixture-pass' }]) {
    const { host, calls } = createRuntime(code, {
      prefs,
      baseUrl: manifest.baseUrl,
      onHttp: () => { throw new Error('Should not make any HTTP call'); },
    });
    await assert.rejects(host.getPopular(1), err => err.cadenceCode === 'loginRequired' && /哔咔账号和密码/.test(err.message));
    assert.equal(calls.length, 0);
  }
});

test('picacomic signs requests with exact HMAC-SHA256 vector (including query string) and filters blockGenres', async () => {
  const { code, manifest } = await loadSource('b4-picacomic.js');
  const { host, calls, storage } = createRuntime(code, {
    prefs: {
      username: 'fixture-user',
      password: 'fixture-pass',
      imageQuality: 'high',
      appChannel: '1',
      blockGenres: 'BL, ntr',
    },
    baseUrl: manifest.baseUrl,
    now: 1735520000000,
    onHttp: ({ method, url, body }) => {
      const u = new URL(url);
      if (u.pathname === '/auth/sign-in') {
        assert.equal(method, 'POST');
        assert.deepEqual(JSON.parse(body), { email: 'fixture-user', password: 'fixture-pass' });
        return { status: 200, body: picaFixture.signInSuccess };
      }
      if (u.pathname === '/comics') {
        assert.equal(u.search, '?page=1&s=dd');
        return { status: 200, body: picaFixture.popularPage1 };
      }
      if (u.pathname === '/comics/random') {
        return { status: 200, body: picaFixture.random };
      }
      if (u.pathname === '/comics/advanced-search') {
        assert.equal(method, 'POST');
        assert.equal(u.search, '?page=2');
        assert.deepEqual(JSON.parse(body), { keyword: '热血', sort: 'dd' });
        return { status: 200, body: picaFixture.searchPage1 };
      }
      throw new Error('Unexpected URL: ' + url);
    },
  });

  const popular = await host.getPopular(1);
  assert.equal(popular.hasNextPage, true);
  assert.equal(popular.items.length, 1);
  assert.equal(popular.items[0].mediaId, '507f1f77bcf86cd799439011');
  assert.equal(popular.items[0].title, '示例漫画A');
  assert.equal(popular.items[0].cover, 'https://storage.example.org/static/tobeimg/cover-a.jpg');
  assert.equal(storage.get('pica_token'), 'fixture-pica-token-v1');

  // Verify exact HMAC-SHA256 vector & headers on both sign-in and /comics?page=1&s=dd
  assert.equal(calls.length, 2);
  for (const call of calls) {
    const h = call.headers;
    assert.equal(h['api-key'], PICA_API_KEY);
    assert.equal(h['app-channel'], '1');
    assert.equal(h['app-version'], '2.2.1.3.3.4');
    assert.equal(h['app-uuid'], 'defaultUuid');
    assert.equal(h['app-platform'], 'android');
    assert.equal(h['app-build-version'], '44');
    assert.equal(h['User-Agent'], 'okhttp/3.8.1');
    assert.equal(h['accept'], 'application/vnd.picacomic.com.v1+json');
    assert.equal(h['image-quality'], 'high');
    assert.equal(h['Content-Type'], 'application/json; charset=UTF-8');
    assert.equal(h['time'], '1735520000');
    assert.match(h['nonce'], /^[A-Za-z0-9]{32}$/);

    const pathWithQuery = call.url.slice('https://picaapi.picacomic.com/'.length);
    const raw = (pathWithQuery + h['time'] + h['nonce'] + call.method + PICA_API_KEY).toLowerCase();
    const expectedSig = createHmac('sha256', PICA_HMAC_KEY).update(raw, 'utf8').digest('hex');
    assert.equal(h['signature'], expectedSig, 'exact HMAC-SHA256 signature for ' + pathWithQuery);
  }
  assert.equal(calls[0].headers['authorization'], undefined);
  assert.equal(calls[1].headers['authorization'], 'fixture-pica-token-v1');

  // Latest & search reuse cached token without re-signing in
  const latest = await host.getLatest(1);
  assert.equal(latest.hasNextPage, true);
  assert.equal(latest.items.length, 1);

  const searched = await host.search('热血', 2);
  assert.equal(searched.items.length, 1);
  assert.equal(searched.hasNextPage, false);
  // Empty search falls back to getPopular
  const emptySearch = await host.search('   ', 1);
  assert.equal(emptySearch.items.length, 1);
  assert.equal(calls.filter(c => c.url.includes('/auth/sign-in')).length, 1);
});

test('picacomic invalidates cached token on credential change, retries once on 401, and clears token when relogin fails', async () => {
  const { code, manifest } = await loadSource('b4-picacomic.js');
  let signInCount = 0;
  let force401Once = false;
  let rejectSignIn = false;

  const rt = createRuntime(code, {
    prefs: { username: 'user-a', password: 'pass-a' },
    baseUrl: manifest.baseUrl,
    onHttp: ({ url, headers }) => {
      const u = new URL(url);
      if (u.pathname === '/auth/sign-in') {
        signInCount++;
        if (rejectSignIn) return { status: 400, body: picaFixture.signInInvalid };
        return { status: 200, body: signInCount === 1 ? picaFixture.signInSuccess : picaFixture.signInRefreshed };
      }
      if (u.pathname === '/comics/random') {
        if (force401Once) {
          force401Once = false;
          return { status: 401, body: { code: 401, message: 'unauthorized' } };
        }
        return { status: 200, body: { ...picaFixture.random, echoedToken: headers['authorization'] } };
      }
      throw new Error('Unexpected URL: ' + url);
    },
  });

  // Initial login
  await rt.host.getLatest(1);
  assert.equal(signInCount, 1);
  assert.equal(rt.storage.get('pica_token'), 'fixture-pica-token-v1');

  // 401 triggers exactly 1 re-login + 1 retry
  force401Once = true;
  await rt.host.getLatest(1);
  assert.equal(signInCount, 2);
  assert.equal(rt.storage.get('pica_token'), 'fixture-pica-token-v2');

  // Changing password invalidates old token via non-sensitive credential hash
  rt.setPrefs({ password: 'pass-b' });
  await rt.host.getLatest(1);
  assert.equal(signInCount, 3);

  // 401 when re-login fails clears stored token and throws loginRequired
  force401Once = true;
  rejectSignIn = true;
  await assert.rejects(rt.host.getLatest(1), err => err.cadenceCode === 'loginRequired');
  assert.equal(rt.storage.get('pica_token') || '', '');
});

test('picacomic paginates detail episodes (ep_<order>) and chapter pages and enforces https media URLs', async () => {
  const { code, manifest } = await loadSource('b4-picacomic.js');
  let returnInsecurePage = false;

  const { host } = createRuntime(code, {
    prefs: { username: 'fixture-user', password: 'fixture-pass' },
    baseUrl: manifest.baseUrl,
    onHttp: ({ url }) => {
      const u = new URL(url);
      if (u.pathname === '/auth/sign-in') return { status: 200, body: picaFixture.signInSuccess };
      if (u.pathname === '/comics/507f1f77bcf86cd799439011') return { status: 200, body: picaFixture.detail };
      if (u.pathname === '/comics/507f1f77bcf86cd799439011/eps') {
        return { status: 200, body: u.searchParams.get('page') === '1' ? picaFixture.epsPage1 : picaFixture.epsPage2 };
      }
      if (u.pathname === '/comics/507f1f77bcf86cd799439011/order/2/pages') {
        if (returnInsecurePage) {
          return {
            status: 200,
            body: {
              code: 200,
              data: {
                pages: {
                  page: 1,
                  pages: 1,
                  docs: [{ _id: 'bad', media: { fileServer: 'http://insecure.example.org', path: '001.jpg' } }],
                },
              },
            },
          };
        }
        return { status: 200, body: u.searchParams.get('page') === '1' ? picaFixture.pagesPage1 : picaFixture.pagesPage2 };
      }
      throw new Error('Unexpected URL: ' + url);
    },
  });

  const detail = plain(await host.getDetail('507f1f77bcf86cd799439011'));
  assert.equal(detail.title, '示例漫画A');
  assert.equal(detail.cover, 'https://storage.example.org/static/tobeimg/cover-a.jpg');
  assert.equal(detail.chapters.length, 3);
  assert.deepEqual(detail.chapters.map(c => c.chapter_id), ['ep_1', 'ep_2', 'ep_3']);
  assert.deepEqual(detail.chapters.map(c => c.index), [0, 1, 2]);

  const { pages } = plain(await host.getChapterPages('507f1f77bcf86cd799439011', 'ep_2'));
  assert.equal(pages.length, 3);
  assert.deepEqual(pages.map(p => p.url), [
    'https://storage.example.org/static/tobeimg/001.jpg',
    'https://storage.example.org/static/tobeimg/002.jpg',
    'https://storage.example.org/static/tobeimg/003.jpg',
  ]);
  assert.deepEqual(pages.map(p => p.index), [0, 1, 2]);

  returnInsecurePage = true;
  await assert.rejects(host.getChapterPages('507f1f77bcf86cd799439011', 'ep_2'), err => err.cadenceCode === 'parseError');
});

test('jinmantiantang decrypts dynamic discovery nodes (with BOM + whitespace), filters SSRF domains, and decrypts AES-256-ECB responses', async () => {
  const { code, manifest } = await loadSource('b4-jinmantiantang.js');
  const discoveryKey = md5Hex(JM_DISCOVERY_SECRET);
  const discoveryBody = '\uFEFF' + aes256EcbEncryptBase64(JSON.stringify(jmFixture.discoveryPayload), discoveryKey, { wrapWhitespace: true });

  const { host, calls } = createRuntime(code, {
    prefs: {
      apiNode: 'auto',
      blockGenres: '重口 // 过滤重口分类\n  猎奇',
      _mirror: 'https://18comic.ink',
    },
    baseUrl: 'https://18comic.ink',
    now: 1735520100000,
    onHttp: ({ url, headers }) => {
      if (url === 'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt') {
        return { status: 200, body: discoveryBody };
      }
      const u = new URL(url);
      assert.equal(u.hostname, 'api-one.jmfixture.net', 'first valid public domain from discovery should be selected');
      assert.equal(u.searchParams.get('lang'), 'CN');
      const [ts, ver] = String(headers['Tokenparam']).split(',');
      assert.equal(ver, '2.1.12');
      const expectedToken = md5Hex(ts + JM_TOKEN_SECRET);
      assert.equal(headers['Token'], expectedToken);

      if (u.pathname === '/categories/filter' && u.searchParams.get('o') === 'mv') {
        return {
          status: 200,
          body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(jmFixture.popular), expectedToken, { wrapWhitespace: true }) },
        };
      }
      if (u.pathname === '/categories/filter' && u.searchParams.get('o') === 'mr') {
        return {
          status: 200,
          body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(jmFixture.latest), expectedToken, { wrapWhitespace: true }) },
        };
      }
      throw new Error('Unexpected JM URL: ' + url);
    },
  });

  const popular = await host.getPopular(1);
  assert.equal(popular.hasNextPage, true);
  assert.equal(popular.items.length, 1, 'blockGenres with // comments filters out blocked item');
  assert.equal(popular.items[0].mediaId, '123456');
  assert.equal(popular.items[0].title, '测试作品 & 篇 <1>');
  assert.equal(popular.items[0].cover, 'https://cdn-msp.18comic.ink/media/albums/123456_3x4.jpg');

  const latest = await host.getLatest(1);
  assert.equal(latest.items.length, 1);
  assert.equal(latest.items[0].title, '最新作品 ★');
  assert.equal(latest.items[0].cover, 'https://cdn-msp.18comic.ink/media/albums/421926_3x4.jpg');

  // Ensure none of the blocked/SSRF hosts were ever contacted
  assert.ok(calls.every(c => !/(?:localhost|127\.0\.0\.1|10\.0\.0\.5|192\.168|169\.254|\.internal|\.local|evil\.org|bad\.org)/.test(c.url)));
});

test('jinmantiantang rotates nodes on 503/empty images (max 2 switches) and does NOT rotate on Retry-After or cf-mitigated challenge', async () => {
  const { code } = await loadSource('b4-jinmantiantang.js');
  const discoveryKey = md5Hex(JM_DISCOVERY_SECRET);
  const discoveryBody = aes256EcbEncryptBase64(JSON.stringify(jmFixture.discoveryPayload), discoveryKey);

  // Case 1: 503 without Retry-After -> transport error -> 3rd node succeeds (2 switches)
  {
    const hostsHit = [];
    const { host } = createRuntime(code, {
      prefs: { apiNode: 'auto' },
      baseUrl: 'https://18comic.vip',
      onHttp: ({ url, headers }) => {
        if (url.includes('newsvr-2025.txt')) return { status: 200, body: discoveryBody };
        const u = new URL(url);
        hostsHit.push(u.hostname);
        if (hostsHit.length === 1) return { status: 503, headers: {}, body: 'temporarily unavailable' };
        if (hostsHit.length === 2) return new Error('ECONNRESET');
        const ts = String(headers['Tokenparam']).split(',')[0];
        const key = md5Hex(ts + JM_TOKEN_SECRET);
        return { status: 200, body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(jmFixture.latest), key) } };
      },
    });
    const res = await host.getLatest(1);
    assert.equal(res.items.length, 1);
    assert.deepEqual(hostsHit, ['api-one.jmfixture.net', 'api-two.jmfixture.org', 'api-three.jmfixture.cc']);
  }

  // Case 2: 503 WITH Retry-After must NOT blindly rotate
  {
    const hostsHit = [];
    const { host } = createRuntime(code, {
      prefs: { apiNode: 'auto' },
      baseUrl: 'https://18comic.vip',
      onHttp: ({ url }) => {
        if (url.includes('newsvr-2025.txt')) return { status: 200, body: discoveryBody };
        hostsHit.push(new URL(url).hostname);
        return { status: 503, headers: { 'retry-after': '30' }, body: 'slow down' };
      },
    });
    await assert.rejects(host.getLatest(1), err => err.cadenceCode === 'rateLimited');
    assert.deepEqual(hostsHit, ['api-one.jmfixture.net']);
  }

  // Case 3: 503 WITH cf-mitigated: challenge must NOT blindly rotate
  {
    const hostsHit = [];
    const { host } = createRuntime(code, {
      prefs: { apiNode: 'auto' },
      baseUrl: 'https://18comic.vip',
      onHttp: ({ url }) => {
        if (url.includes('newsvr-2025.txt')) return { status: 200, body: discoveryBody };
        hostsHit.push(new URL(url).hostname);
        return { status: 503, headers: { 'cf-mitigated': 'challenge' }, body: 'Just a moment...' };
      },
    });
    await assert.rejects(host.getLatest(1), err => err.cadenceCode === 'challengeRequired');
    assert.deepEqual(hostsHit, ['api-one.jmfixture.net']);
  }

  // Case 4: comic_read empty images triggers node rotation
  {
    const hostsHit = [];
    const { host } = createRuntime(code, {
      prefs: { apiNode: 'auto' },
      baseUrl: 'https://18comic.vip',
      onHttp: ({ url, headers }) => {
        if (url.includes('newsvr-2025.txt')) return { status: 200, body: discoveryBody };
        const u = new URL(url);
        hostsHit.push(u.hostname);
        const ts = String(headers['Tokenparam']).split(',')[0];
        const key = md5Hex(ts + JM_TOKEN_SECRET);
        const payload = hostsHit.length === 1 ? { id: 200001, images: [] } : jmFixture.comicReadByAid['200001'];
        return { status: 200, body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(payload), key) } };
      },
    });
    const { pages } = await host.getChapterPages('200001', '200001');
    assert.equal(pages.length, 2);
    assert.deepEqual(hostsHit, ['api-one.jmfixture.net', 'api-two.jmfixture.org']);
  }
});

test('jinmantiantang supports JM<digits> direct search, redirect_aid, single/multi reversed chapters with HTML entity decoding, and _mirror cover host', async () => {
  const { code } = await loadSource('b4-jinmantiantang.js');
  const rt = createRuntime(code, {
    prefs: { apiNode: 'www.cdnhjk.net', _mirror: 'https://jmcomic-zzz.one' },
    baseUrl: 'https://jmcomic-zzz.one',
    onHttp: ({ url, headers }) => {
      const u = new URL(url);
      assert.equal(u.hostname, 'www.cdnhjk.net');
      const ts = String(headers['Tokenparam']).split(',')[0];
      const key = md5Hex(ts + JM_TOKEN_SECRET);
      const reply = payload => ({ status: 200, body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(payload), key) } });

      if (u.pathname === '/album') {
        const id = u.searchParams.get('id');
        if (id === '123456') return reply(jmFixture.albumSingle);
        if (id === '421926') return reply(jmFixture.albumMulti);
      }
      if (u.pathname === '/search') {
        const q = u.searchParams.get('search_query');
        if (q === '跳转关键词') return reply(jmFixture.searchRedirect);
        return reply(jmFixture.searchNormal);
      }
      throw new Error('Unexpected URL: ' + url);
    },
  });

  // JM123456 direct search -> /album
  const direct = await rt.host.search('JM123456', 1);
  assert.equal(direct.items.length, 1);
  assert.equal(direct.items[0].mediaId, '123456');
  assert.equal(direct.items[0].title, '直搜单章 & 标题');
  assert.equal(direct.items[0].cover, 'https://cdn-msp.jmcomic-zzz.one/media/albums/123456_3x4.jpg');
  assert.equal(direct.hasNextPage, false);

  // Pure digits direct search -> /album
  const pureDigits = await rt.host.search('123456', 1);
  assert.equal(pureDigits.items[0].mediaId, '123456');

  // Search redirect_aid
  const redirected = await rt.host.search('跳转关键词', 1);
  assert.equal(redirected.items.length, 1);
  assert.equal(redirected.items[0].mediaId, '123456');

  // Single-chapter detail
  const single = plain(await rt.host.getDetail('123456'));
  assert.equal(single.title, '直搜单章 & 标题');
  assert.equal(single.desc, "简介 <脱敏> '测试'");
  assert.equal(single.cover, 'https://cdn-msp.jmcomic-zzz.one/media/albums/123456_3x4.jpg');
  assert.deepEqual(single.chapters, [{ chapter_id: '123456', title: '单章节', index: 0 }]);

  // Multi-chapter detail (reversed series + HTML entity decoding)
  const multi = plain(await rt.host.getDetail('421926'));
  assert.equal(multi.title, '多章合集 & 系列');
  assert.equal(multi.desc, '多话简介 — 测试');
  assert.equal(multi.cover, 'https://cdn-msp.jmcomic-zzz.one/media/albums/421926_3x4.jpg');
  assert.deepEqual(multi.chapters, [
    { chapter_id: '421926', title: '第3话 终章 ❤', index: 0 },
    { chapter_id: '220980', title: '第2话 中段', index: 1 },
    { chapter_id: '200001', title: '第1话 序幕 & 开端', index: 2 },
  ]);

  // Switch _mirror preference and verify cover CDN follows immediately
  rt.setPrefs({ _mirror: 'https://jmcomic-zzz.org' });
  const switched = plain(await rt.host.getDetail('123456'));
  assert.equal(switched.cover, 'https://cdn-msp.jmcomic-zzz.org/media/albums/123456_3x4.jpg');
});

test('jinmantiantang applies blockGenres across normal search, redirect_aid, JM<digits>, and numeric direct search', async () => {
  const { code } = await loadSource('b4-jinmantiantang.js');
  const rt = createRuntime(code, {
    prefs: { apiNode: 'www.cdnhjk.net', _mirror: 'https://18comic.vip' },
    baseUrl: 'https://18comic.vip',
    onHttp: ({ url, headers }) => {
      const u = new URL(url);
      assert.equal(u.hostname, 'www.cdnhjk.net');
      const ts = String(headers['Tokenparam']).split(',')[0];
      const key = md5Hex(ts + JM_TOKEN_SECRET);
      const reply = payload => ({ status: 200, body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(payload), key) } });

      if (u.pathname === '/album' && u.searchParams.get('id') === '123456') {
        return reply(jmFixture.albumSingle);
      }
      if (u.pathname === '/search') {
        const q = u.searchParams.get('search_query');
        if (q === '跳转关键词') return reply(jmFixture.searchRedirect);
        return reply({ total: 1, content: [jmFixture.albumSingle] });
      }
      throw new Error('Unexpected URL: ' + url);
    },
  });

  const queries = ['普通词', '跳转关键词', 'JM123456', '123456'];
  const counts = async () => {
    const out = [];
    for (const q of queries) {
      out.push((await rt.host.search(q, 1)).items.length);
    }
    return out;
  };

  assert.deepEqual(await counts(), [1, 1, 1, 1]);

  rt.setPrefs({ blockGenres: '直搜单章' });
  assert.deepEqual(await counts(), [0, 0, 0, 0]);
});

test('jinmantiantang falls back to built-in servers when discovery fails and maps code 401 to loginRequired', async () => {
  const { code } = await loadSource('b4-jinmantiantang.js');
  const hostsHit = [];
  let return401 = false;
  const { host } = createRuntime(code, {
    prefs: { apiNode: 'auto' },
    baseUrl: 'https://18comic.vip',
    onHttp: ({ url, headers }) => {
      if (url.includes('newsvr-2025.txt')) return new Error('discovery unreachable');
      const u = new URL(url);
      hostsHit.push(u.hostname);
      if (return401) return { status: 200, body: { code: 401, errorMsg: 'unauthorized', data: '' } };
      const ts = String(headers['Tokenparam']).split(',')[0];
      const key = md5Hex(ts + JM_TOKEN_SECRET);
      return { status: 200, body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(jmFixture.latest), key) } };
    },
  });

  const latest = plain(await host.getLatest(1));
  assert.equal(latest.items.length, 1);
  assert.equal(hostsHit[0], 'www.cdnhjk.net');

  return401 = true;
  await assert.rejects(host.getLatest(1), err => err.cadenceCode === 'loginRequired');
});

test('jinmantiantang computes exact 4-tier aid image anti-scrambling vectors matching independent Node crypto', async () => {
  const { code } = await loadSource('b4-jinmantiantang.js');
  const { host } = createRuntime(code, {
    prefs: { apiNode: 'www.cdnhjk.net', _mirror: 'https://18comic.ink' },
    baseUrl: 'https://18comic.ink',
    onHttp: ({ url, headers }) => {
      const u = new URL(url);
      assert.equal(u.pathname, '/comic_read');
      const id = u.searchParams.get('id');
      const ts = String(headers['Tokenparam']).split(',')[0];
      const key = md5Hex(ts + JM_TOKEN_SECRET);
      const payload = id === '999999'
        ? { id: 999999, images: ['https://cdn-msp.18comic.ink/media/albums/999999_3x4.jpg', 'https://cdn-msp.18comic.ink/other/999999/00001.jpg'] }
        : jmFixture.comicReadByAid[id];
      return {
        status: 200,
        body: { code: 200, data: aes256EcbEncryptBase64(JSON.stringify(payload), key) },
      };
    },
  });

  // Non-media/photos and _3x4.jpg cover skip transform even when aid >= 421926
  {
    const { pages } = plain(await host.getChapterPages('999999', '999999'));
    assert.equal(pages.length, 2);
    for (const page of pages) {
      assert.equal(Object.hasOwn(page, 'imageTransform'), false);
    }
  }

  // Tier 1: aid < 220980 -> NO imageTransform
  {
    const { pages } = plain(await host.getChapterPages('200001', '200001'));
    assert.equal(pages.length, 2);
    for (const page of pages) {
      assert.equal(Object.hasOwn(page, 'imageTransform'), false);
      assert.match(page.url, /^https:\/\/cdn-msp\.18comic\.ink\/media\/photos\/200001\//);
    }
  }

  // Tier 2: 220980 <= aid < 268850 -> count = 10
  {
    const { pages } = plain(await host.getChapterPages('220980', '220980'));
    assert.equal(pages.length, 2);
    for (const page of pages) {
      validateImageTransform(page.imageTransform);
      assert.deepEqual(page.imageTransform, {
        type: 'reverseVerticalStrips',
        count: 10,
        remainderMode: 'firstDest',
        skipGif: true,
      });
    }
  }

  // Tier 3: 268850 <= aid < 421926 -> 2 * (md5(aid + imgIndex).charCodeAt(31) % 10) + 2
  {
    const { pages } = plain(await host.getChapterPages('268850', '268850'));
    assert.equal(pages.length, 2);
    const imgIndices = ['00001', '00002'];
    for (const [i, page] of pages.entries()) {
      validateImageTransform(page.imageTransform);
      const expectedCount = 2 * (md5Hex('268850' + imgIndices[i]).charCodeAt(31) % 10) + 2;
      assert.deepEqual(page.imageTransform, {
        type: 'reverseVerticalStrips',
        count: expectedCount,
        remainderMode: 'firstDest',
        skipGif: true,
      });
    }
  }

  // Tier 4: aid >= 421926 -> 2 * (md5(aid + imgIndex).charCodeAt(31) % 8) + 2
  {
    const { pages } = plain(await host.getChapterPages('421926', '421926'));
    assert.equal(pages.length, 3);
    const imgIndices = ['00001', '00002', '00003'];
    for (const [i, page] of pages.entries()) {
      validateImageTransform(page.imageTransform);
      const expectedCount = 2 * (md5Hex('421926' + imgIndices[i]).charCodeAt(31) % 8) + 2;
      assert.deepEqual(page.imageTransform, {
        type: 'reverseVerticalStrips',
        count: expectedCount,
        remainderMode: 'firstDest',
        skipGif: true,
      });
    }
  }
});
