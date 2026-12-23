import { globSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const tokens = /"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\//g;

function mask(text, strings = true) {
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
  for (const block of blocks(body, /\bsource\s*\{/g).reverse()) {
    const part = block.body;
    const mirrors = [...(part.match(/\bmirrors\s*\(([^)]*)\)/)?.[1] ?? '').matchAll(/"(https?:\/\/[^"]+)"/g)].map(m => m[1]);
    const source = {
      name: literal(part, 'name'), lang: literal(part, 'lang'),
      id: part.match(/\bid\s*=\s*"?(\d+)/)?.[1],
      baseUrl: literal(part, 'baseUrl') ?? mirrors[0], mirrors,
    };
    const loop = body.slice(0, block.start).match(/listOf\(([^()]*)\)\s*\.forEach\s*\{\s*(?:\w+\s*->\s*)?$/);
    if (loop && !source.lang) {
      sources.unshift(...[...loop[1].matchAll(/"([\w-]+)"/g)].map(m => ({ ...source, lang: m[1] })));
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
  ['native_jni', /\b(?:external\s+fun|System\.loadLibrary|System\.load\s*\()/],
  ['binary_crypto', /\b(?:Cipher\.getInstance|aesDecrypt|aesEncrypt|decrypt|doFinal|SecretKeySpec)\s*\(|encryptedPageList\s*=\s*true/],
];

export function blocker(text, path, theme) {
  let code = mask(text);
  if (theme === 'madara' && path.endsWith('MadaraBase.kt')) {
    code = code.replace(/fun renderChapterDocument\b[\s\S]*?(?=\n    (?:private|protected|override|open) )/, '');
  }
  for (const [reason, pattern] of blockers) {
    if (reason === 'native_bitmap_descramble' && /(?:CommentsInterceptor|BaoziBannerInterceptor|baozimanhua\/BannerChecker)\.kt$/.test(path)) continue;
    if (reason === 'binary_crypto' && ((theme === 'mccms' && path.endsWith('MCCMSConfig.kt')) ||
        (theme === 'madara' && path.endsWith('MadaraBase.kt')))) continue;
    const match = code.match(pattern);
    if (match) return { reason, path, line: code.slice(0, match.index).split('\n').length, symbol: match[0].trim() };
  }
}

function kotlin(root, dir, theme) {
  const files = globSync('**/*.kt', { cwd: join(root, dir) }).sort();
  const code = [];
  const locations = [];
  for (const file of files) {
    const path = join(dir, file).replaceAll('\\', '/');
    const raw = readFileSync(join(root, path), 'utf8');
    const problem = blocker(raw, path, theme);
    if (problem) return { problem };
    locations.push({ path, lines: raw.split('\n').length });
    code.push(mask(raw, false));
  }
  return { code: code.join('\n'), locations };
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
      inherited.set(theme, kotlin(root, 'lib-multisrc/' + theme, theme).problem);
    }
    const dependency = raw.match(/\b(?:speedbinb|publus|clipstudioreader|imagedecoder)\b/i);
    const fallback = ['gigaviewer', 'comiciviewer', 'initmanga'].includes(theme) && {
      reason: 'native_bitmap_descramble', path: dir + '/build.gradle.kts', line: gradle.themeLine, symbol: theme,
    };
    const problem = site.problem ?? inherited.get(theme) ?? (fallback || null) ?? (dependency && {
      reason: 'blocked_bitmap_drm', path: dir + '/build.gradle.kts',
      line: raw.slice(0, dependency.index).split('\n').length, symbol: dependency[0],
    });
    yield { dir, lang, slug, gradle, theme, code: site.code, locations: site.locations, problem };
  }
}
