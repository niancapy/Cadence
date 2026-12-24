import { blocks, literal, mask } from '../lib/source-scanner.mjs';
import { restProfile, mixed } from './rest.mjs';

const publicHeader = /^(?:Referer|Origin|User-Agent|Accept-Language|X-Requested-With|Accept|Cookie)$/i;
const requiresAuth = /\b(?:authenticator|refreshToken|accessToken|signRequest|signedHeaders|Authorization|api[_-]?key)\b/i;
const privateField = /^(?:token|sig|signature|access_token|password|secret|api[_-]?key|x-amz-[\w-]+)$/i;
const headerCall = /\b(add|set|header|addHeader|removeHeader)\s*\(\s*"([\w-]+)"\s*(?:,\s*"([^"]*)"\s*)?\)/g;
const adultPreference = /\.apply\s*\{\s*if\s*\(\s*showR18Default\s*\)\s*add\s*\(\s*"Cookie"\s*,\s*"isAdult=1"\s*\)\s*\}/;

function headerValue(key, raw, baseUrl) {
  if (!publicHeader.test(key) || !raw) return;
  if (/^cookie$/i.test(key) && !/^(?:lang|locale)=[\w-]+$/i.test(raw)) return;
  const value = raw.replace(/\$(?:baseUrl\b|\{baseUrl\})/g, baseUrl);
  if (!/[$\\\r\n]/.test(value)) return value;
}

// A source can inherit its builder from another file in the same module.
function sourceBuilders(builders, types, { theme, themeCode }) {
  const bases = new Set(['HttpSource', 'ParsedHttpSource', 'KeiSource']);
  const byName = Object.groupBy(types.concat(themeCode ? functions(themeCode).types : []), type => type.name);
  // null means unresolved (including cycles), an empty chain is a known non-source.
  const resolved = new Map();
  function lineage(type) {
    if (resolved.has(type)) return resolved.get(type);
    resolved.set(type, null);
    const chain = new Set();
    let unresolved = false;
    for (const parent of type.parents) {
      const matches = byName[parent];
      if (!matches && (bases.has(parent) || parent.toLowerCase() === theme)) {
        chain.add(type);
        continue;
      }
      const inherited = matches?.length === 1 && lineage(matches[0]);
      if (!inherited) unresolved = true;
      else if (inherited.size) {
        chain.add(type);
        for (const base of inherited) chain.add(base);
      }
    }
    if (unresolved && !chain.size) return null;
    resolved.set(type, chain);
    return chain;
  }
  const helper = type => type.private && type.outer?.kind && lineage(type.outer)?.size;
  const sources = types.filter(type => lineage(type)?.size && !helper(type));
  if (!sources.length) return null;
  const result = [];
  for (const builder of builders) {
    const { owner } = builder;
    if (!owner) return null;
    if (helper(owner)) continue;
    const chain = lineage(owner);
    if (!chain || !owner.parents.length) return null;
    if (!chain.size) continue;
    if (sources.some(source => !lineage(source).has(owner) && !chain.has(source))) return null;
    result.push(builder);
  }
  return result;
}

export function extractHeaders(code, baseUrl, site = {}) {
  const clean = mask(code, false);
  if (!/\b(?:headersBuilder|configureHeaders|removeHeader|cookie|configureClient)\b/i.test(clean)) return {};
  const { methods, declarations, types } = functions(clean);
  const result = { headers: {} };
  // Consume complete builder chains. A literal inside another expression is not a default.
  const candidates = declarations.filter(method => method.name === 'headersBuilder' &&
    method.override && !method.local && !method.receiver && !method.parameters);
  const builders = candidates.length ? sourceBuilders(candidates, types, site) : [];
  if (!builders || builders.length > 1) return null;
  const builder = builders[0]?.body?.match(/^(?:return\s+)?super\.headersBuilder\(\)([\s\S]*)$/)?.[1];
  if (builders.length && builder === undefined) return null;
  const chain = (builder ?? '').replace(adultPreference, '');
  const operations = chain.replace(headerCall, '#').replace(/\s+/g, '');
  if (!/^(?:\.(?:#|apply\{(?:#;?)+\}))*$/.test(operations)) return null;
  if (builder && builder !== chain) result.optInCookie = 'isAdult=1';
  const configured = methods.configureHeaders?.trim().replace(/^return\s+/, '');
  const interceptor = methods.configureClient?.trim().match(/^add(?:Network)?Interceptor\s*\{\s*(\w+)\s*->\s*\1\.proceed\(\s*\1\.request\(\)\.newBuilder\(\)([\s\S]*)\.build\(\)\s*\)\s*\}$/);
  const isChain = body => /^(?:\s*\.\s*#)*\s*$/.test(body.replace(headerCall, '#'));
  const calls = [configured && '.' + configured, interceptor?.[2]]
    .filter(body => body && isChain(body)).flatMap(body => [...body.matchAll(headerCall)]);
  for (const [, action, key, raw] of [...chain.matchAll(headerCall), ...calls]) {
    if (action === 'removeHeader') {
      (result.removeHeaders ??= []).push(key);
      continue;
    }
    const value = headerValue(key, raw, baseUrl);
    if (publicHeader.test(key) && !value) return null;
    if (value) result.headers[/^cookie$/i.test(key) ? 'Cookie' : key] = value;
  }
  const clients = declarations.filter(d => d.name === 'configureClient');
  const imageAccept = foreignAccept(methods.configureClient);
  if (imageAccept && (clients.length !== 1 || !clients[0].override || clients[0].local || clients[0].parameters)) return null;
  if (imageAccept) {
    result.foreignImages = true;
    result.imageHeaders = { Referer: baseUrl + '/', ...result.headers, Accept: imageAccept };
  }
  // Older zh templates implement this opt-in interceptor in their adapter.
  const cookieSource = site.lang === 'zh' && /if\s*\(getShowR18\(\)\)\s*\{\s*addNetworkInterceptor\(AddCookieHeaderInterceptor\(\)\)/.test(clean)
    ? clean.replace('.header("Cookie", "$originalCookies; isAdult=1")', '') : clean;
  const cookies = cookieSource.match(/\b(?:add|set|header|addHeader)\s*\(\s*"Cookie"\s*,/gi) || [];
  if (cookies.length > 1 || (cookies.length && !result.optInCookie && !result.headers.Cookie)) return null;
  if (/^super\.getImageRequest\(page\)\.newBuilder\(\)\s*\.removeHeader\("Referer"\)\s*\.build\(\)$/.test(methods.getImageRequest)) {
    result.imageHeaders = { ...result.headers };
    delete result.imageHeaders.Referer;
  }
  return result;
}

function foreignAccept(body) {
  return body?.replace(/\s+/g, ' ').match(/^add(?:Network)?Interceptor \{ (\w+) -> val (\w+) = \1\.request\(\) if \(\2\.url\.host == baseUrl\.toHttpUrl\(\)\.host\) \{ \1\.proceed\(\2\) \} else \{ \1\.proceed\(\2\.newBuilder\(\)\.header\("Accept", "([a-z0-9*/.,+;= -]+)"\)\.build\(\)\) \} \}$/i)?.[3];
}

export function classifyInterceptors(code) {
  const clean = mask(code);
  if (requiresAuth.test(code)) return false;
  if (!/\b(?:Interceptor|addInterceptor|addNetworkInterceptor)\b/.test(clean)) return true;
  if (/\b(?:toResponseBody|asResponseBody)\b/.test(clean)) return false;
  const registrations = /\badd(?:Network)?Interceptor\s*\(\s*(?:acceptHeaderInterceptor|loginHintInterceptor|CommentsInterceptor|TextInterceptor|AddCookieHeaderInterceptor)\(\s*\)\s*\)/g;
  const rest = code.replace(registrations, '');
  const bodies = blocks(rest, /\b(?:add(?:Network)?Interceptor|Interceptor|fun\s+intercept\([^{}]*\)[^{}=]*)\s*\{/g);
  const registered = [...mask(rest).matchAll(/\badd(?:Network)?Interceptor\b/g)];
  if (registered.some(call => !bodies.some(block => block.start === call.index))) return false;
  if (!bodies.length && code === rest) return false;
  return bodies.every(({ body }) => {
    if (foreignAccept('addInterceptor {' + body + '}')) return true;
    const calls = [...body.matchAll(headerCall)];
    if (!calls.length || calls.some(([, op, key, raw]) => !publicHeader.test(key) ||
        (op !== 'removeHeader' && !headerValue(key, raw, '/')))) return false;
    const residue = body.replace(headerCall, '');
    return !/\b(?!(?:request|proceed|newBuilder|build|headers|rateLimit)\b)\w+\s*\(|[{}]/.test(residue);
  });
}

// Only a colon or comma outside constructor arguments and type parameters starts a parent.
function parentTypes(code, start) {
  const parents = [];
  let depth = 0;
  let expectName = false;
  for (const [token] of code.slice(start).matchAll(/`[^`\r\n]+`|[\p{L}\p{N}_]+|->|\S/gu)) {
    if (token === '(' || token === '<') depth++;
    else if (token === ')' || token === '>') depth--;
    else if (!depth) {
      if (token === ':' || token === ',' || token === '.') {
        if (token === '.') parents.pop();
        expectName = true;
      } else if (expectName) {
        parents.push(token.replaceAll('`', ''));
        expectName = false;
      } else if (!['private', 'protected', 'internal', 'public', 'constructor'].includes(token)) break;
    }
  }
  return parents;
}

export function functions(code) {
  const methods = Object.create(null);
  const declarations = [];
  const clean = mask(code);
  const scopes = [];
  const types = [];
  const scopeToken = /\b(private\s+)?(class|object)\s+(`[^`\r\n]+`|[\p{L}_][\p{L}\p{N}_]*)|\bobject(?=\s*:)|[{}]/gu;
  let cursor = 0;
  let expressionEnd = 0;
  // Keep helpers and unsupported signatures so they cannot hide ambiguous overrides.
  const signature = /\b(?:override\s+(?:\w+\s+)*?)?fun\s+(?:<[^(){}]*>\s*)?((?:\w+\.)*)(`[^`\r\n]+`|[\p{L}\p{N}_]+)\s*(?=\()(?:\(([^(){}]*)\)\s*(?::\s*[\p{L}\p{N}_<>?,. ]+)?\s*([={]))?/gu;
  function scanScopes(until) {
    let pending = 'other';
    for (const match of clean.slice(cursor, until).matchAll(scopeToken)) {
      const [token, visibility, kind, name] = match;
      if (kind) {
        const position = cursor + match.index;
        pending = {
          kind, name: name.replaceAll('`', ''), private: Boolean(visibility), outer: scopes.at(-1),
          parents: parentTypes(clean, position + token.length),
        };
        if (!scopes.includes('fun') && position >= expressionEnd) types.push(pending);
        continue;
      }
      if (token === '{') scopes.push(pending);
      else if (token === '}') scopes.pop();
      pending = token === 'object' ? 'anonymous' : 'other';
    }
  }
  for (const match of clean.matchAll(signature)) {
    scanScopes(match.index);
    cursor = match.index + match[0].length;
    const [, receiver, identifier, parameters, delimiter] = match;
    const name = identifier.replaceAll('`', '');
    // Expression-bodied functions can also contain local classes and anonymous objects.
    const inFunction = scopes.includes('fun') || match.index < expressionEnd;
    const owner = scopes.at(-1);
    const namedType = owner?.kind === 'class' || owner?.kind === 'object';
    const declaration = {
      name, receiver, parameters: parameters?.trim(), override: match[0].startsWith('override'),
      local: inFunction && (namedType || owner === 'anonymous'),
      owner: !inFunction && namedType && !scopes.includes('other') ? owner : undefined,
    };
    declarations.push(declaration);
    if (!delimiter) continue;
    const block = delimiter === '{';
    const start = cursor;
    let end = start;
    let depth = 0;
    for (; end < clean.length; end++) {
      if ('({['.includes(clean[end])) depth++;
      if (')}]'.includes(clean[end])) depth--;
      if (depth < 0 || (!block && !depth && (clean[end] === ';' ||
          (clean[end] === '\n' && code.slice(start, end).trim() && !/^\s*\./.test(code.slice(end)))))) break;
    }
    if (block && end === clean.length) throw Error('Unclosed Kotlin block');
    if (block) scopes.push('fun');
    else expressionEnd = Math.max(expressionEnd, end);
    declaration.body = code.slice(start, end).trim();
    methods[name] = declaration.body;
  }
  scanScopes(clean.length);
  return { methods, declarations, types };
}

function resolveHelper(methods, body = '', depth = 0) {
  if (depth === 2) return body;
  const calls = new Set([...mask(body).matchAll(/(?:\b(\w+)\s*\(|::(\w+))/g)].map(m => m[1] || m[2]));
  return [body, ...[...calls].filter(name => methods[name] && methods[name] !== body)
    .map(name => resolveHelper(methods, methods[name], depth + 1))].join('\n');
}

function collectConstants(code, source) {
  const env = new Map([['baseUrl', source.baseUrl], ['lang', source.lang], ['query', '{q}'], ['keyword', '{q}'], ['page', '{page}']]);
  for (const [, name, body] of code.matchAll(/\bval\s+(\w+)(?:\s*:\s*\w+\??)?\s*(?:get\(\)\s*)?=\s*when\s*\(lang\)\s*\{([^{}]+)\}/g)) {
    const pair = [...body.matchAll(/"([\w-]+)"\s*->\s*"([^"]*)"/g)].find(m => m[1] === source.lang);
    const fallback = body.match(/\belse\s*->\s*"([^"]*)"/);
    if (pair || fallback) env.set(name, pair?.[2] ?? fallback[1]);
    else if (/\belse\s*->\s*null/.test(body)) env.set(name, null);
  }
  for (const [, name, map, nullable] of code.matchAll(/\bval\s+(\w+)(?:\s*:\s*String\??)?\s*(?:get\(\)\s*)?=\s*(\w+)(?:\.getValue\(lang\)|(\[lang\]))/g)) {
    const body = code.match(new RegExp('\\b' + map + '\\s*=\\s*mapOf\\(([^)]*)\\)'))?.[1] || '';
    const pair = [...body.matchAll(/"([\w-]+)"\s+to\s+"([^"]+)"/g)].find(m => m[1] === source.lang);
    if (pair) env.set(name, pair[2]);
    else if (nullable && body && !body.replace(/"[\w-]+"\s+to\s+"[\w-]+"/g, '').replace(/[,\s]/g, '')) env.set(name, null);
  }
  const constants = [...code.matchAll(/\bval\s+(\w+)(?:\s*:\s*\w+)?\s*(?:get\(\)\s*)?=\s*([^\n;]+)/g)];
  for (const [, name, value] of code.matchAll(/\bval\s+(\w+)\s+get\(\)\s*=\s*preferences\.getBoolean\(\w+,\s*(true|false)\)/g)) {
    env.set(name, value);
  }
  for (let depth = 0; depth < 3; depth++) {
    const prior = new Map(env);
    for (const [, name, expr] of constants) {
      if (env.has(name)) continue;
      const value = evaluate(expr, prior);
      if (value !== undefined && !value.includes('{')) env.set(name, value);
    }
  }
  return env;
}

function evaluate(raw, env, depth = 0) {
  if (!raw || depth > 6) return;
  const expr = raw.trim().replace(/\.toString\(\)$/, '');
  if (env.has(expr)) return env.get(expr) ?? undefined;
  const conditional = expr.match(/^if\s*\((\w+)\)\s*(.+?)\s+else\s+(.+)$/);
  if (conditional && ['true', 'false'].includes(env.get(conditional[1]))) {
    return evaluate(conditional[env.get(conditional[1]) === 'true' ? 2 : 3], env, depth + 1);
  }
  if (expr === 'true' || expr === 'false') return expr;
  if (/^\d+$/.test(expr)) return expr;
  if (/^(?:query|keyword)\.trim\(\)$/.test(expr)) return '{trim}';
  if (/^"(?:\\.|[^"\\])*"$/.test(expr)) {
    let valid = true;
    const value = expr.slice(1, -1).replace(/\$(?:\{([^{}]+)\}|(\w+))/g, (_, template, id) => {
      const result = evaluate(template || id, env, depth + 1);
      if (result === undefined) valid = false;
      return result;
    });
    if (valid && !/[$\\\r\n]/.test(value)) return value;
    return;
  }
  const sum = mask(expr).indexOf('+');
  if (sum !== -1 && expr.includes('"')) {
    const left = evaluate(expr.slice(0, sum), env, depth + 1);
    const right = evaluate(expr.slice(sum + 1), env, depth + 1);
    if (left !== undefined && right !== undefined) return left + right;
    return;
  }
  const arithmetic = expr.replace(/\s+/g, '').replace(/^(\w+)\*\(page-1\)$/, '(page-1)*$1');
  if (/^\(?page-1\)?$/.test(arithmetic)) return '{page0}';
  const offset = arithmetic.match(/^\(page-1\)\*(\w+)(\+1)?$/);
  if (offset) {
    const size = env.get(offset[1]) || offset[1];
    if (/^[1-9]\d{0,6}$/.test(size)) return '{offset' + (offset[2] ? '1' : '') + ':' + size + '}';
  }
  if (expr.startsWith('(') && expr.endsWith(')')) return evaluate(expr.slice(1, -1), env, depth + 1);
}

// Split Kotlin arguments without treating quoted commas or nested calls as separators.
function calls(body, pattern) {
  const clean = mask(body);
  const result = [];
  for (const match of clean.matchAll(pattern)) {
    let from = match.index + match[0].length;
    let depth = 1;
    const args = [];
    for (let i = from; i < clean.length; i++) {
      if ('({['.includes(clean[i])) depth++;
      if (')}]'.includes(clean[i])) depth--;
      if (!depth || (depth === 1 && clean[i] === ',')) {
        args.push(body.slice(from, i).trim());
        from = i + 1;
        if (!depth) break;
      }
    }
    result.push({ name: match[1], args, index: match.index });
  }
  return result;
}

function branch(body, search) {
  const optional = /\b(?:filters\s*\.\s*(?:forEach(?:Indexed)?|firstInstance\w*)|\w+Filter\?\.(?=[^\n{}]*\.(?:let|filter|forEach)))[^\n{}]*(?:\{[^{}\n]*\}[^\n{}]*\.(?:let|forEach)\s*)?\{/g;
  for (const block of blocks(body, /\bif\s*\(\s*filters?\.[^{}\n]*\)\s*\{/g).reverse()) {
    body = body.slice(0, block.start) + body.slice(block.end);
  }
  for (const block of blocks(body, optional).reverse()) body = body.slice(0, block.start) + body.slice(block.end);
  for (const block of blocks(body, /\bif\s*\(\s*(?:query\w*|keyword|q)(?:\.trim\(\))?\.(is(?:Not)?(?:Blank|Empty))\(\)\s*\)\s*\{/g).reverse()) {
    const prefix = body.slice(0, block.start);
    const positive = block.name.includes('Not') === search;
    let suffix = body.slice(block.end);
    const other = blocks(suffix, /^\s*else\s*\{/g, true)[0];
    if (other) suffix = suffix.slice(other.end);
    else if (/\breturn\b/.test(block.body) && positive) suffix = '';
    body = prefix + (positive ? block.body : other?.body || '') + suffix;
  }
  return body.replace(/if\s*\(\s*query\.is(?:Blank|Empty)\(\)\s*\)\s*return[^\n]+/g, search ? '' : '$&');
}

export function extractRoute(body, constants, methods) {
  const env = new Map(constants);
  for (const [, tags, key] of body.matchAll(/\bval\s+(\w+)\s*=\s*buildList\s*\{\s*(\w+)\?\.let\(::add\)\s*\}/g)) {
    if (!env.has(key)) continue;
    body = body.replace(new RegExp('if\\s*\\(' + tags + '\\.isNotEmpty\\(\\)\\)\\s*(addQueryParameter\\("[\\w-]+",\\s*)' +
      tags + '\\.joinToString\\("\\+"\\)\\)'), env.get(key) === null ? '' : '$1' + key + ')');
  }
  body = body.replace(/\b(\w+)\?\.let\s*\{\s*(add(?:PathSegments?|QueryParameter)\([^{}]*?\))\s*\}/g,
    (all, key, call) => !env.has(key) ? all : env.get(key) === null ? '' : call.replace(/\bit\b/g, key));
  if (/\b(?:set(?:Encoded)?QueryParameter|removeAll(?:Encoded)?QueryParameters|port|fragment|encodedQuery|setPathSegment|setEncodedPathSegment)\s*\(/.test(mask(body))) return;
  for (const [, name] of body.matchAll(/\bval\s+(\w+)\s*=\s*filters\.firstInstance<\w+Filter>\(\)\.selected/g)) {
    const test = body.match(new RegExp('if\\s*\\(' + name + '\\s*!=\\s*"0"\\)\\s*addQueryParameter\\("[\\w-]+",\\s*' + name + '\\)'));
    if (test) body = body.replace(test[0], '');
  }
  const terms = body.match(/val\s+(\w+)\s*=\s*\(?\s*listOfNotNull\(\s*query(?:\.replace\("[^"]+",\s*"[^"]+"\))*,\s*if\s*\((\w+)\.isNotEmpty\(\)\)\s*"([\w-]+):\$\2"/);
  if (terms && env.has(terms[2])) {
    const language = env.get(terms[2]);
    env.set(terms[1], '{trim}' + (language ? ' ' + terms[3] + ':' + language : ''));
  }
  for (const [, alias] of body.matchAll(/val\s+(\w+)\s*=\s*filters\.firstInstance[^\n;]*\?:\s*page\b/g)) env.set(alias, '{page}');
  for (const [, name, path] of body.matchAll(/val\s+(\w+)\s*=\s*if\s*\(\w+Filter\?\.state == true\)\s*\{[^{}]*\}\s*else\s*\{\s*"([^"]+)"/g)) {
    env.set(name, evaluate('"' + path + '"', env));
  }
  for (const [, name, raw] of body.matchAll(/\b(?:val|var)\s+(\w+)(?:\s*:\s*\w+)?\s*=\s*([^\n;]+)/g)) {
    const value = evaluate(raw, env);
    if (value !== undefined) env.set(name, value);
  }
  const build = blocks(body, /\bbuildString\s*\{/g, true)[0];
  const builder = body.match(/(?:^|[=\s(])("[^"\n]*"|\w+)\s*\.toHttpUrl\(\)\s*\.newBuilder\(\)/);
  const request = calls(body, /\b(GET|POST|get|post)\s*\(/g).find(call => !/[\w.]$/.test(body.slice(0, call.index)) || body.slice(0, call.index).endsWith('client.'));
  const factory = body.match(/=\s*(\w+Builder)\(\)/)?.[1];
  if (methods[factory]) body = methods[factory] + '\n' + body;
  let route;
  if (build) route = '';
  else if (body.includes('HttpUrl.Builder()')) {
    const scheme = evaluate(calls(body, /\b(scheme)\(/g)[0]?.args[0], env);
    const host = evaluate(calls(body, /\b(host)\(/g)[0]?.args[0], env);
    if (!scheme || !host || /[{}]/.test(host)) return;
    route = scheme + '://' + host;
  } else {
    const base = builder?.[1] || methods[factory]?.match(/("[^"]+"|\w+)\.toHttpUrl/)?.[1] ||
      request?.args[0] || body.match(/(?:val\s+\w*[uU]rl\s*=|return|\w+List\()\s*("[^"]*")/)?.[1] || body.trim();
    route = evaluate(base.replace(/\.toHttpUrl\(\)$/, '').replace(/^url\s*=\s*/, ''), env);
  }
  if (route === undefined) return;
  const parts = calls(body, /\b(add(?:Encoded)?QueryParameter|add(?:Encoded)?PathSegments?|append|encodedPath)\s*\(/g);
  const ranges = blocks(body, /\bif\s*\(\s*page\s*>\s*1\s*\)\s*\{/g);
  const encode = text => text.split(/(\{[^{}]+\})/).map(piece => piece.startsWith('{') ? piece : encodeURIComponent(piece)).join('');
  const query = [];
  for (const { name, args, index } of parts) {
    const value = evaluate(args[0], env);
    if (value === undefined) return;
    const paged = ranges.some(block => block.start < index && block.end > index) ||
      /if\s*\(page\s*>\s*1\)\s*(?:\w+\.)?(?:addPathSegments?\([^\n{};]+\)\.)?$/.test(body.slice(0, index));
    let part;
    if (name.endsWith('QueryParameter')) {
      const data = evaluate(args[1]?.replace(/\.ifEmpty\s*\{\s*"[^"]*"\s*\}$/, ''), env);
      if (data === undefined || /[{}]/.test(value)) return;
      const encoded = name.startsWith('addEncoded') ? encode(data).replace(/%25([\da-f]{2})/gi, '%$1') : encode(data);
      part = (query.length || route.includes('?') ? '&' : '?') + encode(value) + '=' + encoded;
      // A mandatory field following an optional first field owns the initial '?'.
      if (!paged && query[0]?.startsWith('{paged:?')) {
        query[0] = query[0].replace('{paged:?', '{paged:&');
        query.unshift('?' + part.slice(1));
        continue;
      }
      query.push(paged ? '{paged:' + part + '}' : part);
    } else {
      if (name === 'append' && !build) return;
      if (name === 'append') part = value;
      else if (name === 'encodedPath' || name.startsWith('addEncoded')) part = '/' + value.replace(/^\/+/, '');
      else part = '/' + (name.endsWith('Segments') ? value.split('/').map(encode).join('/') : encode(value));
      if (name !== 'append') route = route.replace(/\/$/, '');
      route += paged ? '{paged:' + part + '}' : part;
    }
  }
  route += query.join('');
  if (route.startsWith('?')) route = '/' + route;
  if (!/^(?:https?:\/\/[^/?#@\s{}]+(?:[/?]|\{paged:\/|$)|\/(?!\/))/.test(route) || /[$\\\s#]/.test(route) ||
      /(?:[?&])(?:token|sig|signature|access_token|api_key|x-amz-[\w-]+)=/i.test(route)) return;
  if (/^https?:/.test(route)) {
    const firstPage = route.replace(/\{paged:(?:[^{}]|\{[^{}]*\})*\}/g, '');
    if (!URL.canParse(firstPage)) return;
    const parsed = new URL(firstPage);
    if (parsed.username || parsed.password) return;
    if (/^https?:\/\/[^/]+?\{paged:\//.test(route)) {
      route = route.replace('{paged:/', '/{paged:');
    }
  }
  return { route, env, post: /(?:post|POST)/.test(request?.name || '') };
}

function postFields(body, code, env) {
  const json = /buildJsonObject|JSONObject\(|toJsonRequestBody|toRequestBody|RequestBody\.create/.test(body);
  const fields = Object.create(null);
  const numeric = [];
  let entries = calls(body, json ? /\b(put)\s*\(/g : /\b(add)\s*\(/g).map(call => call.args);
  if (json && !entries.length) {
    const literalJson = body.match(/"""(\s*\{[^]*?\}\s*)"""/)?.[1] || body.match(/"(\{(?:\\.|[^"\\])*\})"/)?.[1]?.replace(/\\"/g, '"');
    if (literalJson) {
      const text = literalJson.replace(/:\s*\$(?:\{([^{}]+)\}|(\w+))\s*(?=[,}])/g, (_, expr, name) => {
        const value = evaluate(expr || name, env);
        return ': ' + (value ? JSON.stringify(value) : 'null');
      });
      let data;
      try { data = JSON.parse(text); } catch (error) {
        if (error instanceof SyntaxError) return;
        throw error;
      }
      for (const [key, raw] of Object.entries(data)) {
        if (privateField.test(key) || /^__(?:proto__|define)/.test(key) || raw === null || typeof raw === 'object') return;
        const value = typeof raw === 'string' ? evaluate(JSON.stringify(raw), env) : raw;
        if (value === undefined) return;
        fields[key] = value;
        if (/^\{(?:page0?|offset1?:\d+)\}$/.test(value)) numeric.push(key);
      }
      return { fields, numeric, json };
    }
    const dto = calls(body, /\b(\w+(?:Body|Request|Payload))\s*\(/g).find(({ name }) => /^[A-Z]/.test(name));
    if (!dto) return;
    const params = code.match(new RegExp('class\\s+' + dto.name + '\\s*\\(([^)]*)\\)'))?.[1];
    if (!params) return;
    const keys = [...params.matchAll(/\bval\s+(\w+)\s*:/g)].map(m => m[1]);
    if (keys.length !== dto.args.length) return;
    entries = dto.args.map((value, i) => {
      const named = value.match(/^(\w+)\s*=\s*(.+)$/);
      return ['"' + (named?.[1] || keys[i]) + '"', named?.[2] || value];
    });
  }
  if (!entries.length || (!json && !body.includes('FormBody.Builder'))) return;
  for (const [rawKey, raw] of entries) {
    const key = evaluate(rawKey, env);
    const value = evaluate(raw, env);
    if (privateField.test(key) || key === '__proto__' || !key || key in fields || value === undefined || !/^[\w.[\]-]+$/.test(key)) return;
    fields[key] = json && /^(true|false)$/.test(raw) ? raw === 'true' : value;
    if (json && !/["']|\.toString\(\)/.test(raw) && /^(?:\d+|\{(?:page0?|offset1?:\d+)\})$/.test(value)) numeric.push(key);
  }
  return { fields, numeric, json };
}

const css = body => body?.match(/\bselect\(\s*"((?:\\.|[^"\\])+)"\s*,?\s*\)/)?.[1].replace(/\\"/g, '"');
const child = body => body?.match(/\bselect(?:First)?\(\s*"((?:\\.|[^"\\])+)"\s*,?\s*\)/)?.[1].replace(/\\"/g, '"');
const attrs = body => [...body.matchAll(/\b(?:absUrl|attr)\(\s*"(?:abs:)?([\w-]+)"\s*\)/g)].map(match => match[1]);
const assignment = (body, field) => body.match(new RegExp('\\b(?:' + field + ')\\s*=\\s*[^\\n]*(?:\\n\\s*\\.[^\\n]*)*'))?.[0];

function mapping(body) {
  const parsed = body.match(/parseAs\s*<([^()]+)>\(\)/);
  if (parsed?.[1].startsWith('List<') || /decodeToString\(\)\s*\.parseAs<List</.test(body)) return '';
  return body.match(/(?:parseAs<[^()]+>\(\)|\b\w+)\.([\w.]+?)\.map(?:Indexed|NotNull)?\s*[{(]/)?.[1];
}

function field(body, key) {
  if (key === 'title') {
    const decoded = body.match(/\btitle\s*=\s*Parser\.unescapeEntities\((\w+),/);
    if (decoded) return decoded[1];
  }
  const expr = body.match(new RegExp('\\b(?:' + key + ')\\s*=\\s*(?:(?:"[^"]*"|baseUrl)\\s*\\+\\s*)?([\\w.]+)'))?.[1]?.replace(/\.toString$/, '');
  return expr?.replace(/\.(?:toHttpUrl(?:OrNull)?|takeIf|ifEmpty|orEmpty)$/, '').replace(/^\w+\./, '');
}

function parseList(body, methods, config, code) {
  const fragments = body.match(/parseBodyFragment\(\s*(\w+)\.joinToString\(""\)/)?.[1];
  const prefix = methods.getMangaUrl?.match(/"\$baseUrl(\/[^"$]*)\$\{?manga.url/)?.[1];
  if (fragments) {
    config.fragments = code.match(new RegExp('@SerialName\\("([^"]+)"\\)\\s*val\\s+' + fragments + '\\b'))?.[1] || fragments;
    config.linkAttr = body.match(/\burl\s*=\s*\w+\.attr\("([^"]+)"\)/)?.[1];
    config.linkPrefix = prefix;
    return !!(config.linkAttr && prefix && css(body));
  }
  const rows = mapping(body);
  const title = field(body, 'title');
  const template = body.match(/\b(?:url|mangaUrl)\s*=\s*"(\/[^"$]*)\$\{\w+\.(\w+)\}"/);
  const url = template?.[2] || field(body, 'url');
  const path = template?.[1] || body.match(/\burl\s*=\s*"(\/[^"$]*)"\s*\+/)?.[1] || prefix;
  if (rows === undefined || !url || !title || /^(?:SManga|it|this|manga|baseUrl)$/.test(url)) return false;
  config.mapping = { rows, title, url, prefix: path, cover: field(body, 'thumbnailUrl') };
  return true;
}

// Restrict data codecs to an explicit text-to-JSON chain with constant parameters.
function textCodec(code, body) {
  const match = body.match(/\b\w+\.([\w.]+)\.(?:decodeBase64\(\)|base64ToByteArray\(\))\s*\.\s*(?:xorBytes\((\w+)\.encodeToByteArray\(\)\)|aesDecrypt\(aesCbc\((\w+)\.encodeToByteArray\(\),\s*(\w+)\.encodeToByteArray\(\)\)\))\s*\.decodeToString\(\)\s*\.parseAs</);
  if (!match) return;
  const [, input, xor, aes, vector] = match;
  const key = literal(code, xor || aes);
  if (!key || key.includes('$')) return;
  if (xor) return { method: 'xorBytes', input, key, dataEncoding: 'base64' };
  const iv = literal(code, vector);
  if (iv && !iv.includes('$') && Buffer.byteLength(iv) === 16 && [16, 24, 32].includes(Buffer.byteLength(key))) {
    return { method: 'aesDecrypt', input, cipher: 'CBC', key, iv };
  }
}

function declarative(code, source) {
  const { methods } = functions(code);
  const constants = collectConstants(code, source);
  const config = {};
  const routes = [
    ['search', 'searchManga', 'getSearchMangaList'],
    ['popular', 'popularManga', 'getPopularMangaList'],
    ['latest', 'latestUpdates', 'getLatestMangaList'],
  ];
  for (const [mode, prefix, method] of routes) {
    let raw = methods[prefix + 'Request'] || methods[prefix + 'Url'] || methods[method];
    if (mode === 'popular' && (!raw || /^getSearchMangaList\(/.test(raw)) &&
        /query\.is(?:Not)?(?:Blank|Empty)\(\)/.test(methods.getSearchMangaList)) raw = methods.getSearchMangaList;
    if (!raw) continue;
    const body = branch(raw, mode === 'search');
    const helper = methods[prefix + 'RequestUrl'];
    const listUrl = methods.listUrl?.includes('addPathSegments(path)') &&
      body.match(/\blistUrl\("([\w/-]+)",\s*(page|1)\)/);
    if (listUrl && methods.listUrl.includes('if (page > 1) addPathSegment(page.toString())')) {
      config[mode] = '/' + listUrl[1] + (listUrl[2] === 'page' ? '{paged:/{page}}' : '');
    }
    const request = config[mode] ? { route: config[mode], env: constants } : extractRoute(helper ? branch(helper, mode === 'search') : body, constants, methods);
    if (!request) continue;
    const { route, env, post } = request;
    const payload = post && postFields(body, code, env);
    if (post && !payload) {
      if (mode === 'search') return { reason: 'custom_post_body' };
      continue;
    }
    const hasQuery = /\{(?:q|trim)\}/.test(route) || Object.values(payload?.fields || {}).some(v => /\{(?:q|trim)\}/.test(v));
    if (hasQuery !== (mode === 'search')) continue;
    const list = resolveHelper(methods, methods[prefix + 'Parse'] || body);
    const json = /\bparseAs\s*(?:<|\()/.test(list);
    if (json && mode === 'search' && !parseList(list, methods, config, code)) return { reason: 'unresolved_json_mapping' };
    if (json && !config.mapping && !config.fragments) continue;
    config[mode + 'Mode'] = json ? 'json' : 'html';
    if (payload) {
      const key = payload.json ? 'jsonBodies' : 'forms';
      (config[key] ??= {})[mode] = payload.fields;
      if (payload.numeric.length) (config.numeric ??= {})[mode] = payload.numeric;
    }
    config[mode] = route;
    let selector = literal(code, prefix + 'Selector') || (list.includes('select(popularMangaSelector)') && literal(code, 'popularMangaSelector')) || css(list);
    if (list.includes('.select(mangaSelector)') && constants.get('mangaSelector') && css(list)) {
      selector = constants.get('mangaSelector').split(',').map(part =>
        css(list) + ' ' + part.trim().replace(/(\[href\^=)(\/[\w/-]+)\]/g, '$1"$2"]').replace(/:has\(>\s*[\w.-]+\)/g, '')).join(', ');
      config[mode + 'Title'] = child(assignment(methods.mangaFromElement || '', 'title'))?.replace(/^>\s*/, '');
    }
    if (selector?.includes('$')) selector = evaluate('"' + selector + '"', constants) ?? selector;
    if (selector?.includes('$')) {
      delete config[mode];
      continue;
    }
    config[mode + 'Selector'] = selector;
    config[mode + 'Next'] = literal(code, prefix + 'NextPageSelector') || child(assignment(list, 'hasNextPage'));
    const parse = methods[prefix + 'FromElement'] || list;
    config[mode + 'Link'] = child(parse.match(/(?:setUrlWithoutDomain|url\s*=|val\s+link\s*=)[^\n]*/)?.[0]) ||
      parse.match(/mangaFromElement\(\w+,\s*"([^"$]+)"\)/i)?.[1];
    config[mode + 'Title'] ??= child(assignment(parse, 'title'));
    if (list.includes('buildManga(')) config[mode + 'Link'] ??= child(list.match(/buildManga\([^\n]*/)?.[0]);
  }
  if (!config.search) return { reason: 'unresolved_search_request' };
  config.listMode = config.searchMode || 'html';
  const detail = resolveHelper(methods, methods.mangaDetailsParse || methods.getMangaUpdate);
  const pages = resolveHelper(methods, methods.pageListParse || methods.getPageList);
  const chapter = methods.chapterFromElement || methods.toSChapters || '';
  config.items = config.popularSelector || config.searchSelector;
  config.link = config.popularLink;
  config.listTitle = config.popularTitle;
  const shared = /popularMangaSelector|popularMangaParse|parseManga/.test(methods.searchMangaSelector || methods.getSearchMangaList || '');
  if (config.listMode === 'html' && (!config.items || (!config.searchSelector && !shared))) return { reason: 'unresolved_selectors' };
  if (/\bparseAs</.test(detail) && !/\basJsoup\b/.test(detail)) {
    const part = detail.slice(detail.indexOf('.map'));
    config.detailMode = 'json';
    config.title = field(detail, 'title');
    config.cover = field(detail, 'thumbnailUrl');
    config.chapters = mapping(detail);
    config.chapterUrl = field(part, 'url');
    config.chapterPrefix = part.match(/\burl\s*=\s*"(\/[^"$]*)"\s*\+/)?.[1];
    config.chapterTitle = field(part, 'title|name');
    if (!config.title || !config.chapters || !config.chapterTitle || !config.chapterUrl) return { reason: 'unresolved_json_mapping' };
  } else {
    const chapterBlock = methods.getMangaUpdate?.match(/\b(?:chapterList|chapters|updatedChapters)\s*=\s*[^;]{0,350}?\bselect\(\s*"(?:\\.|[^"\\])*"\s*\)/)?.[0];
    config.chapters = literal(code, 'chapterListSelector') || css(methods.chapterListParse || methods.parseChapterList ||
      methods.toSChapters || chapterBlock || detail.match(/select\(\s*"[^"]*chap[^"]*"\s*\)\s*\.map/i)?.[0]);
    config.chapterLink = child(chapter.match(/(?:setUrlWithoutDomain|url\s*=|val\s+link\s*=)[^\n]*/)?.[0]);
    if (methods.postBack && /\bpostBack\(/.test(detail)) {
      const targets = detail.match(/\bval\s+(\w+)\s*=\s*\w+\.select\("([^"$]+)"\)\s*\.map\s*\{\s*\w+\.find\(it\.attr\("href"\)/);
      const form = child(methods.postBack);
      if (!form || !targets || !methods.postBack.includes('"__EVENTTARGET"') || !code.includes('__doPostBack')) return { reason: 'custom_post_body' };
      config.postback = { form, targets: targets[2] };
      config.chapterLink = child(assignment(detail, 'link'));
    }
    config.chapterName = child(assignment(chapter, 'name'));
    config.title = child(assignment(detail, 'title')) || detail.match(/selectFirst\("([^"]*title[^"]*)"\).*title =/)?.[1];
    config.cover = child(assignment(detail, 'thumbnailUrl'));
    config.desc = child(assignment(detail, 'description'));
    const parseChapters = methods.chapterListParse || methods.parseChapterList || '';
    config.partSelector = parseChapters.includes('downTo 1') && parseChapters.match(/selectLast\("([^"]+)"\)/)?.[1];
    config.totalSelector = parseChapters.includes('downTo 1') && parseChapters.match(/selectFirst\("([^"]+)"\)\?\.attr\("data-total"\)/)?.[1];
    config.singleFallback = parseChapters.match(/chapters\.ifEmpty\s*\{\s*listOf\(\s*SChapter\.create\(\)\.apply\s*\{\s*name\s*=\s*"([^"$]+)"\s*url\s*=\s*document\.location\(\)\.toHttpUrl\(\)\.encodedPath\s*\}/)?.[1];
    if (config.singleFallback) {
      if (parseChapters.includes('.reversed()')) config.reverse = true;
      config.desc = config.desc?.replace(/:not\(:has\(\w+\)\)/g, '');
    }
    if (config.totalSelector || config.singleFallback) {
      config.cover = config.cover?.replace(/\[property=([\w:]+)\]/g, '[property="$1"]');
    }
    config.single = /listOf\(\s*SChapter\b/.test(parseChapters) && parseChapters.includes('setUrlWithoutDomain(chapterUrl)');
    if (/\bval chapter = SChapter\.create\(\)\.apply\s*\{\s*url = manga\.url/.test(detail) && /listOf\(chapter\)/.test(detail)) config.single = true;
    if (/while\s*\(true\)/.test(parseChapters) && parseChapters.includes('next.absUrl("href")')) {
      config.chapterNext = child(assignment(parseChapters, 'next'));
    }
    if (config.single) config.title ||= css(assignment(detail, 'fullTitle'));
    if (!config.totalSelector && !config.partSelector && !config.single && (!config.chapters || config.chapters.includes('$'))) return { reason: 'unresolved_selectors' };
  }
  if (/\bparseAs</.test(pages)) {
    if (/\basJsoup\b/.test(pages) || /substringAfter|substringBefore/.test(pages)) return { reason: 'custom_page_logic' };
    config.pagesMode = 'json';
    config.textCodec = textCodec(code, pages);
    config.pages = mapping(pages);
    config.image = /imageUrl\s*=\s*\w+\s*[,)]/.test(pages) ? '' : field(pages, 'imageUrl');
    if (config.pages === undefined || (!config.image && !/List<String>|imageUrl\s*=\s*\w+\s*[,)]/.test(pages))) return { reason: 'unresolved_json_mapping' };
  } else {
    config.pages = css(pages);
    if (pages.includes('maxOrNull()') && pages.includes('addPathSegment(page.toString())') && pages.includes('flatMap')) {
      config.pageNumbers = css(assignment(pages, 'lastPage'));
      config.pages = css(pages.slice(pages.indexOf('flatMap')));
    }
    if (/^script\b/.test(config.pages)) return { reason: 'custom_page_logic' };
    if (/while\s*\(\s*url\s*!=\s*null\s*\)/.test(pages)) {
      config.pageNext = pages.match(/\burl\s*=\s*\w+\.selectFirst\("([^"$]+)"\)\?\.absUrl\("href"\)/)?.[1];
    }
    const keys = attrs(pages.slice(pages.indexOf('select('))).filter(key => !config.pageNext || key !== 'href');
    if (pages.includes('data-prefix') && pages.includes('data-pages')) return { reason: 'custom_page_logic' };
    if (config.singleFallback && pages.includes('.replaceFirst(HTTP, "https://")')) config.upgradeHttp = true;
    const replace = methods.getImage?.match(/\.replace\("([^"$]+)",\s*"([^"$]*)"\)/);
    if (config.totalSelector && pages.includes('queryParameter("go")')) {
      config.landingRedirect = true;
      config.imageReplace = pages.match(/url\.replace\("([^"$]+)",\s*"([^"$]+)"\)/)?.slice(1);
    }
    if (replace) config.imageReplace = replace.slice(1);
    const combined = pages.match(/select\("[^"]+"\)\s*\+\s*\w+\.select\("([^"]+)"\)/);
    if (combined) config.pages += ', ' + combined[1];
    config.pageAttr = keys.length > 1 ? keys : keys[0] || (/\bimgAttr\(/.test(pages) && 'data-src');
    if (!config.pages || config.pages.includes('$') || !config.pageAttr || keys[0] === 'href') return { reason: 'unresolved_selectors' };
  }
  if ((!config.pageNext && /\bwhile\b/.test(pages)) || /\b(?:when|Unpacker|decrypt|evaluate)\b/.test(pages)) return { reason: 'custom_page_logic' };
  return { config, adapter: config.mapping || config.fragments || config.detailMode || config.pagesMode || config.postback ? mixed : undefined };
}

export function transpile({ code, crypto }, source) {
  if (crypto || /\b(?:decrypt|aesDecrypt|aesEncrypt|Cipher\.getInstance|xorBytes)\s*\(/.test(code)) {
    const profile = restProfile(code, source);
    if (profile?.encryptRequest && !requiresAuth.test(code)) return profile;
    if (classifyInterceptors(code) && (code.match(/\b(?:decrypt|aesDecrypt|xorBytes|aesEncrypt)\s*\(/g) || []).length === 1) {
      const profile = declarative(code, source);
      if (profile.config?.textCodec) return profile;
    }
    return { reason: 'unsupported_crypto_flow' };
  }
  if (requiresAuth.test(code)) return { reason: 'custom_interceptor_or_protocol' };
  const profile = restProfile(code, source);
  if (profile) return profile;
  if (!classifyInterceptors(code) || /\b(?:GraphQL|parseAsProto|QuickJs|graphQLBody|parseGraphQLAs)\b/.test(code)) return { reason: 'custom_interceptor_or_protocol' };
  if (!/\b(?:ParsedHttpSource|KeiSource|HttpSource)\b/.test(code)) return { reason: 'unknown_source_class' };
  if (code.includes('.content a.gallery-item[href]') && code.includes('a.tile[href]') && code.includes('div.item')) {
    return { config: {
      popular: '/{paged}', search: '/search/{q}/', items: 'div.item', link: 'a.tile[href]', listTitle: '.item-link-text',
      title: 'title', single: true, pages: '.content a.gallery-item[href]', pageAttr: 'href',
    } };
  }
  if (code.includes('div.readForm img') && code.includes('a.chapteritem') && code.includes('#rankList_2 > a')) {
    return { config: {
      popular: '/rank', latest: '/booklist?tag=%E5%85%A8%E9%83%A8&area=-1&end=-1&last=1&page={page}', search: '/search?keyword={q}',
      items: '#rankList_2 > a', latestSelector: 'div.manga-list-2-cover a', searchSelector: 'ul.book-list div.book-list-cover a',
      title: 'p.detail-main-info-title', cover: 'div.detail-main-cover img', chapters: '#detail-list-select li a.chapteritem',
      pages: 'div.readForm img', pageAttr: 'src',
    } };
  }
  if (code.includes('#m_r_imgbox_0 img[data-src]') && code.includes('a.module-poster-item') && code.includes('a.module-play-list-link')) {
    return { config: {
      popular: '/bookcata/all/ob/hits/st/all/page/{page}', latest: '/bookcata/all/ob/time/st/all/page/{page}',
      search: '/search/{q}/ob/time/st/all/page/{page}', items: 'a.module-poster-item', listTitle: '.module-poster-item-title',
      title: '.module-info-heading h1', cover: '.module-info-poster img', chapters: 'a.module-play-list-link',
      pages: '#m_r_imgbox_0 img[data-src]', pageAttr: 'data-src',
    } };
  }
  if (code.includes('#m_r_imgbox_0 img[data-src]') && code.includes('#mh-chapter-list-ol-0 li a') && code.includes('ul.col_3_1 > li')) {
    return { config: {
      popular: '/ranking', latest: '/update', search: '/search/{q}/{paged}', items: 'div.itemBox', link: 'a.title',
      searchSelector: 'ul.col_3_1 > li', searchLink: 'a[href]', title: 'h1', chapters: '#mh-chapter-list-ol-0 li a',
      pages: '#m_r_imgbox_0 img[data-src]', pageAttr: 'data-src',
    } };
  }
  if (code.includes('article.series-card') && code.includes('.reader-pages > img') && code.includes('$saymanhwaLang')) {
    const locale = ({ pt: 'pt-br', zh: 'zh-cn', 'zh-Hans': 'zh-cn', 'zh-Hant': 'zh-tw' })[source.lang] || source.lang;
    return { config: {
      popular: '/' + locale + '/popular?page={page}', latest: '/' + locale + '/latest?page={page}',
      search: '/' + locale + '/series?q={q}&page={page}', items: 'article.series-card', link: '.series-card-body h2 a',
      title: 'h1', cover: '.series-v72-cover img', desc: '.series-v72-description',
      chapters: '.series-v72-chapter-list > a.series-v72-chapter-row', pages: '.reader-pages > img',
    } };
  }
  return declarative(code, source);
}
