import { globSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const tokens = /"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\//g;

export function mask(text, strings = true) {
  return text.replace(tokens, token => strings || token.startsWith('/') ? token.replace(/[^\n]/g, ' ') : token);
}

// Retain offsets in the original Kotlin, including braces in string templates.
export function blocks(text, pattern, firstOnly = false) {
  const code = mask(text);
  const result = [];
  for (const match of code.matchAll(pattern)) {
    const start = match.index + match[0].length;
    let depth = 1;
    let end = start;
    while (depth && end < code.length) {
      if (code[end] === '{') depth++;
      if (code[end] === '}') depth--;
      end++;
    }
    if (depth) throw Error('Unclosed Kotlin block');
    result.push({ name: match[1], body: text.slice(start, end - 1), start: match.index, end });
    if (firstOnly) break;
  }
  return result;
}

export function literal(text, key) {
  const match = text.match(new RegExp('\\b(?:' + key + ')\\b(?:\\(\\))?(?:\\s*:\\s*[\\w?<>.]+)?\\s*(?:get\\(\\)\\s*)?=\\s*"((?:\\\\.|[^"\\\\])*)"'));
  return match?.[1].replace(/\\(["\\$])/g, '$1');
}

export function parseGradle(raw) {
  const text = mask(raw, false);
  let body = blocks(text, /\bkeiyoushi\s*\{/g)[0]?.body ?? text;
  const sources = [];
  const lists = new Map([...text.matchAll(/\bval\s+(\w+)\s*=\s*(?:list|map)Of\(([^()]*)\)/g)]
    .map(([, name, values]) => [name, values]));
  const loops = blocks(body, /\.forEach\s*\{/g);
  for (const loop of loops) {
    const prefix = body.slice(0, loop.start).trimEnd();
    loop.values = prefix.match(/(?:list|map)Of\(([^()]*)\)$/)?.[1] ?? lists.get(prefix.match(/\w+$/)?.[0]) ?? '';
  }
  for (const block of blocks(body, /\bsource\s*\{/g).reverse()) {
    const part = block.body;
    const mirrors = [...(part.match(/\bmirrors\s*\(([^)]*)\)/)?.[1] ?? '').matchAll(/"(https?:\/\/[^"]+)"/g)].map(m => m[1]);
    const source = {
      name: literal(part, 'name'), lang: literal(part, 'lang'),
      id: part.match(/\bid\s*=\s*"?(\d+)/)?.[1],
      baseUrl: literal(part, 'baseUrl') ?? part.match(/\bbaseUrl\s*\{\s*custom\s*\(\s*"(https?:\/\/[^"$]+)"\s*\)/)?.[1] ?? mirrors[0],
      mirrors,
    };
    const loop = loops.find(item => item.start < block.start && item.end >= block.end);
    if (loop && !source.lang) {
      const entries = [...loop.values.matchAll(/"([\w-]+)"(?:\s+to\s+(\d+)L?)?/g)];
      const overrides = new Map([...part.matchAll(/"([\w-]+)"\s*(?:->|\)\s*\{)\s*id\s*=\s*(\d+)/g)]
        .map(([, lang, id]) => [lang, id]));
      sources.unshift(...entries.map(([, lang, id]) => ({
        ...source, lang, id: overrides.get(lang) ?? id ?? (overrides.size ? undefined : source.id),
      })));
    } else sources.unshift(source);
    body = body.slice(0, block.start) + body.slice(block.end);
  }
  const contentWarning = body.match(/\bcontentWarning\s*=\s*(?:ContentWarning\.)?(\w+)/)?.[1].toLowerCase();
  const version = body.match(/\boverrideVersionCode\s*=\s*(\d+)/)?.[1] ?? body.match(/\bversionCode\s*=\s*(\d+)/)?.[1];
  return {
    pkgName: literal(body, 'pkgName'), name: literal(body, 'name|extName'), extClass: literal(body, 'extClass'),
    theme: literal(body, 'theme|themePkg'), baseUrl: literal(body, 'baseUrl'),
    versionCode: version === undefined ? undefined : Number(version),
    contentWarning, nsfw: contentWarning ? contentWarning === 'nsfw' : /\bisNsfw\s*=\s*true\b/.test(body),
    sources,
  };
}

const blockers = [
  ['blocked_bitmap_drm', /\b(?:speedbinb|publus|clipstudioreader|imagedecoder|ImageDecoder|MediaDrm)\b/i],
  ['native_bitmap_descramble', /\b(?:android\.graphics\.(?:Bitmap(?:Factory)?|Canvas)|BitmapFactory|Bitmap\.createBitmap|Canvas\s*\()/],
  ['blocked_webview', /\b(?:runWebView(?:Blocking)?|renderChapterDocument|WebView|WebViewClient|Cloudflare(?:WebView)?Interceptor|WebViewInterceptor|WebViewCookieManager)\s*(?:<[^\n(){}]*>)?\s*[({]|\b(?:extends\s+|:\s*)WebViewClient\b/],
  ['blocked_antibot_pow', /\b(?:GatekeeperInterceptor|DDosGuard\w*|sucuriInterceptor|ProofOfWork\w*|solvePow|CloudflareChallenge\w*)\b/i],
  ['blocked_image_crypto', /\b(?:\w*response\s*\.\s*aesDecrypt|aesDecryptWithPrependedIv|ImageDecryptInterceptor|ImageCipher|decryptImage|ScrambledImageInterceptor|cipherSource)\b|\bbody\.bytes\(\)[\s\S]{0,1024}?\baesDecrypt\b/i],
  ['blocked_signed_reader', /\bsignedHeaders\b[\s\S]{0,4096}\bunseal\s*\(|\bsealedCapability\b/],
  ['blocked_dynamic_js', /\b(?:eval|evaluateJavascript|new\s+Function)\s*\(/],
  ['native_jni', /\b(?:external\s+fun|System\.loadLibrary|System\.load\s*\()/],
  ['binary_crypto', /\b(?:Cipher\.getInstance|aesDecrypt|aesEncrypt|decrypt|doFinal|SecretKeySpec)\s*\(|encryptedPageList\s*=\s*true/],
];

export function blocker(text, path, theme, skipImages = false) {
  let code = mask(text);
  if (theme === 'madara' && path.endsWith('MadaraBase.kt')) {
    code = code.replace(/fun renderChapterDocument\b[\s\S]*?(?=\n    (?:private|protected|override|open) )/, '');
  }
  if (/x-gatekeeper-challenge/i.test(mask(text, false))) return { reason: 'blocked_antibot_pow', path, line: text.slice(0, text.search(/x-gatekeeper-challenge/i)).split('\n').length };
  for (const [reason, pattern] of blockers) {
    if (skipImages && imageBlock({ reason })) continue;
    if (reason === 'native_bitmap_descramble' && /(?:CommentsInterceptor|BaoziBannerInterceptor|baozimanhua\/BannerChecker)\.kt$/.test(path)) continue;
    if (reason === 'binary_crypto' && ((theme === 'mccms' && path.endsWith('MCCMSConfig.kt')) ||
        (theme === 'madara' && path.endsWith('MadaraBase.kt')))) continue;
    if (reason === 'blocked_dynamic_js' && /\b(?:QuickJs|jsEngine|jsContext)\b/i.test(code)) {
      const optional = blocks(text, /fun\s+(?:parseGenres|fetchFilterData)\b[^{}]*\{/g);
      const nuxt = /val\s+nuxtDefinition\s*=\s*selectFirst\("script:containsData\(__NUXT__\)"\)!!\.data\(\)/.test(text);
      for (const call of code.matchAll(/\.(?:evaluate|executeScript)\s*\(/g)) {
        if (optional.some(block => block.start < call.index && call.index < block.end)) continue;
        // Only the data-only Nuxt adapter may handle this exact serialization sequence.
        if (nuxt && /^\.evaluate\(\s*(?:"var window = \{\};"|nuxtDefinition|"JSON\.stringify\(window\.__NUXT__\)")\s*\)/.test(text.slice(call.index))) continue;
        return { reason, path, line: code.slice(0, call.index).split('\n').length, symbol: call[0] };
      }
    }
    const match = code.match(pattern);
    if (match) return { reason, path, line: code.slice(0, match.index).split('\n').length, symbol: match[0].trim() };
  }
}

export const imageBlock = problem => ['blocked_image_crypto', 'native_bitmap_descramble'].includes(problem?.reason);

function kotlin(root, dir, theme) {
  const files = globSync('**/*.kt', { cwd: join(root, dir) }).sort();
  const code = [];
  const locations = [];
  let crypto, image;
  for (const file of files) {
    const path = join(dir, file).replaceAll('\\', '/');
    const raw = readFileSync(join(root, path), 'utf8');
    let problem = blocker(raw, path, theme);
    // Retain the first diagnostic, but a second blocker can veto an image claim.
    if (imageBlock(problem)) {
      image ??= problem;
      problem = blocker(raw, path, theme, true);
    }
    if (problem?.reason === 'binary_crypto') crypto ??= problem;
    else if (problem) return { problem: image ?? problem, hardBlock: problem };
    locations.push({ path, lines: raw.split('\n').length });
    code.push(mask(raw, false));
  }
  const text = code.join('\n');
  if (crypto && (/\.toResponseBody\(\s*"image\//.test(text) || /\b(?:ImageInterceptor|imageInterceptor|asResponseBody|toResponseBody)\b/.test(text) &&
      /(?:\.bytes\(\)|\.byteStream\(\)|\.asResponseBody\(|\bimageInterceptor\b)/i.test(text))) {
    image ??= { ...crypto, reason: 'blocked_image_crypto' };
  }
  return { code: text, locations, crypto, problem: image };
}

export function* scanSources(root) {
  const inherited = new Map();
  for (const path of globSync('src/*/*/build.gradle.kts', { cwd: root }).sort()) {
    const [, lang, slug] = path.split(/[\\/]/);
    const dir = 'src/' + lang + '/' + slug;
    const raw = readFileSync(join(root, path), 'utf8');
    const gradle = parseGradle(raw);
    const { theme } = gradle;
    if (theme) gradle.themeLine = raw.slice(0, raw.search(/\b(?:theme|themePkg)\s*=/)).split('\n').length;
    const site = kotlin(root, dir);
    if (theme && !inherited.has(theme)) {
      if (!/^[a-z0-9_-]+$/i.test(theme)) throw Error('Invalid theme path');
      inherited.set(theme, kotlin(root, 'lib-multisrc/' + theme, theme));
    }
    const dependency = raw.match(/\b(?:speedbinb|publus|clipstudioreader|imagedecoder)\b/i);
    const fallback = ['gigaviewer', 'comiciviewer', 'initmanga'].includes(theme) && {
      reason: 'native_bitmap_descramble', path: dir + '/build.gradle.kts', line: gradle.themeLine, symbol: theme,
    };
    const parent = inherited.get(theme);
    const crypto = site.crypto ?? parent?.crypto;
    const unknownCipher = crypto && !theme && !/\b(?:KeiSource|HttpSource|ParsedHttpSource)\b/.test(site.code);
    const dependencyBlock = dependency && {
      reason: 'blocked_bitmap_drm', path: dir + '/build.gradle.kts',
      line: raw.slice(0, dependency.index).split('\n').length, symbol: dependency[0],
    };
    const problem = site.problem ?? parent?.problem ?? (unknownCipher ? crypto : null) ?? (fallback || null) ?? dependencyBlock;
    const hardBlock = site.hardBlock ?? parent?.hardBlock ?? dependencyBlock;
    yield { hardBlock, dir, lang, slug, gradle, theme, crypto, themeCode: parent?.code, code: site.code, locations: site.locations, problem };
  }
}
