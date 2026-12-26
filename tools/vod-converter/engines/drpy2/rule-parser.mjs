// Zero-eval static lexer and parser for drpy2 `var rule = { ... }` scripts.
// Strictly never executes untrusted JS (no eval, no new Function, no vm).

import { isPublicHttpUrl } from '../../lib/config-loader.mjs';
import { compileUrlTemplate } from './selector-compiler.mjs';
import { getMubanTemplate, normalizeHeaders, resolveMubanRule, STANDARD_UA } from './muban-catalog.mjs';

const BLOCKED_REASONS = Object.freeze({
  CUSTOM_JS_HOOK: 'custom_drpy_js_hook',
  CUSTOM_LAZY_OR_SNIFF: 'custom_drpy_lazy_or_sniff',
  CATVOD_ESM: 'catvod_esm_unsupported',
  NON_DRPY: 'non_drpy_script',
  MISSING_HOST_OR_SELECTORS: 'missing_host_or_selectors',
});

const LAZY_OR_SNIFF_KEYS = new Set(['lazy', 'isVideo', 'sniffer', 'play_url', 'parse_url', 'jx']);
const ALWAYS_JS_HOOK_KEYS = new Set(['预处理', 'hostJs', 'filter_url']);
const SELECTOR_RULE_KEYS = new Set(['推荐', '一级', '二级', '搜索', 'class_parse']);

class ParseRejectError extends Error {
  constructor(reason, detail) {
    super(detail || reason);
    this.reason = reason;
    this.detail = detail || reason;
  }
}

function isIdentStart(ch) {
  if (!ch) return false;
  const code = ch.codePointAt(0);
  return (
    ch === '_' ||
    ch === '$' ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a) ||
    code >= 0x80 && /[\p{ID_Start}]/u.test(ch)
  );
}

function isIdentPart(ch) {
  if (!ch) return false;
  const code = ch.codePointAt(0);
  return (
    isIdentStart(ch) ||
    (code >= 0x30 && code <= 0x39) ||
    (code >= 0x80 && /[\p{ID_Continue}]/u.test(ch))
  );
}

function decodeEscape(source, pos) {
  const ch = source[pos];
  switch (ch) {
    case 'n': return { value: '\n', next: pos + 1 };
    case 'r': return { value: '\r', next: pos + 1 };
    case 't': return { value: '\t', next: pos + 1 };
    case 'b': return { value: '\b', next: pos + 1 };
    case 'f': return { value: '\f', next: pos + 1 };
    case 'v': return { value: '\v', next: pos + 1 };
    case '0': return { value: '\0', next: pos + 1 };
    case '\\': return { value: '\\', next: pos + 1 };
    case '\'': return { value: '\'', next: pos + 1 };
    case '"': return { value: '"', next: pos + 1 };
    case '`': return { value: '`', next: pos + 1 };
    case '/': return { value: '/', next: pos + 1 };
    case '\n': return { value: '', next: pos + 1 };
    case '\r': return { value: '', next: source[pos + 1] === '\n' ? pos + 2 : pos + 1 };
    case 'x': {
      const hex = source.slice(pos + 1, pos + 3);
      if (/^[0-9a-fA-F]{2}$/.test(hex)) {
        return { value: String.fromCharCode(parseInt(hex, 16)), next: pos + 3 };
      }
      return { value: 'x', next: pos + 1 };
    }
    case 'u': {
      if (source[pos + 1] === '{') {
        const end = source.indexOf('}', pos + 2);
        if (end !== -1) {
          const hex = source.slice(pos + 2, end);
          if (/^[0-9a-fA-F]{1,6}$/.test(hex)) {
            const cp = parseInt(hex, 16);
            if (cp <= 0x10ffff) return { value: String.fromCodePoint(cp), next: end + 1 };
          }
        }
      } else {
        const hex = source.slice(pos + 1, pos + 5);
        if (/^[0-9a-fA-F]{4}$/.test(hex)) {
          return { value: String.fromCharCode(parseInt(hex, 16)), next: pos + 5 };
        }
      }
      return { value: 'u', next: pos + 1 };
    }
    default:
      return { value: ch ?? '', next: pos + 1 };
  }
}

function tokenize(source) {
  const tokens = [];
  let i = 0;
  const len = source.length;

  while (i < len) {
    const ch = source[i];
    if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\f' || ch === '\v' || ch === '\ufeff') {
      i++;
      continue;
    }

    // Line comment
    if (ch === '/' && source[i + 1] === '/') {
      i += 2;
      while (i < len && source[i] !== '\n' && source[i] !== '\r') i++;
      continue;
    }

    // Block comment
    if (ch === '/' && source[i + 1] === '*') {
      const end = source.indexOf('*/', i + 2);
      if (end === -1) {
        throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated block comment');
      }
      i = end + 2;
      continue;
    }

    // String literal ('...' or "...")
    if (ch === '\'' || ch === '"') {
      const quote = ch;
      i++;
      let value = '';
      let closed = false;
      while (i < len) {
        const c = source[i];
        if (c === quote) {
          i++;
          closed = true;
          break;
        }
        if (c === '\\') {
          const esc = decodeEscape(source, i + 1);
          value += esc.value;
          i = esc.next;
          continue;
        }
        if (c === '\n' || c === '\r') {
          throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated string literal');
        }
        value += c;
        i++;
      }
      if (!closed) {
        throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated string literal');
      }
      tokens.push({ type: 'string', value });
      continue;
    }

    // Template literal (`...`) — allow static strings, flag `${...}` as dynamic
    if (ch === '`') {
      i++;
      let value = '';
      let hasExpr = false;
      let closed = false;
      while (i < len) {
        const c = source[i];
        if (c === '`') {
          i++;
          closed = true;
          break;
        }
        if (c === '\\') {
          const esc = decodeEscape(source, i + 1);
          value += esc.value;
          i = esc.next;
          continue;
        }
        if (c === '$' && source[i + 1] === '{') {
          hasExpr = true;
          // Skip balanced braces inside template expression safely
          i += 2;
          let depth = 1;
          while (i < len && depth > 0) {
            if (source[i] === '{') depth++;
            else if (source[i] === '}') depth--;
            else if (source[i] === '\'' || source[i] === '"') {
              const q = source[i++];
              while (i < len && source[i] !== q) {
                if (source[i] === '\\') i++;
                i++;
              }
            }
            i++;
          }
          continue;
        }
        value += c;
        i++;
      }
      if (!closed) {
        throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated template literal');
      }
      tokens.push({ type: hasExpr ? 'template_expr' : 'string', value });
      continue;
    }

    // Number literal
    if ((ch >= '0' && ch <= '9') || (ch === '.' && source[i + 1] >= '0' && source[i + 1] <= '9')) {
      const start = i;
      if (ch === '0' && (source[i + 1] === 'x' || source[i + 1] === 'X')) {
        i += 2;
        while (i < len && /[0-9a-fA-F]/.test(source[i])) i++;
      } else {
        while (i < len && source[i] >= '0' && source[i] <= '9') i++;
        if (source[i] === '.') {
          i++;
          while (i < len && source[i] >= '0' && source[i] <= '9') i++;
        }
        if (source[i] === 'e' || source[i] === 'E') {
          i++;
          if (source[i] === '+' || source[i] === '-') i++;
          while (i < len && source[i] >= '0' && source[i] <= '9') i++;
        }
      }
      const raw = source.slice(start, i);
      const num = Number(raw);
      if (!Number.isFinite(num)) {
        throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Invalid number literal');
      }
      tokens.push({ type: 'number', value: num });
      continue;
    }

    // Identifier / keyword
    if (isIdentStart(ch)) {
      const start = i;
      i += ch.length;
      while (i < len) {
        const nextCh = String.fromCodePoint(source.codePointAt(i));
        if (!isIdentPart(nextCh)) break;
        i += nextCh.length;
      }
      tokens.push({ type: 'ident', value: source.slice(start, i) });
      continue;
    }

    if (source.startsWith('...', i)) {
      tokens.push({ type: 'punct', value: '...' });
      i += 3;
      continue;
    }

    // Two-char punctuators
    const two = source.slice(i, i + 2);
    if (two === '=>' || two === '==' || two === '!=' || two === '<=' || two === '>=' || two === '&&' || two === '||') {
      tokens.push({ type: 'punct', value: two });
      i += 2;
      continue;
    }

    // Single-char punctuators
    if ('{}[]:;,=().+-*/!<>?~&|^%'.includes(ch)) {
      tokens.push({ type: 'punct', value: ch });
      i++;
      continue;
    }

    throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, `Unexpected character at offset ${i}`);
  }

  return tokens;
}

function isCatVodEsm(tokens) {
  let hasExport = false;
  let hasCatVodMarker = false;
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    if (t.type === 'ident' && t.value === 'export') {
      const next = tokens[i + 1];
      if (next?.type === 'ident' && ['default', 'function', 'async', 'const', 'let', 'var'].includes(next.value)) {
        hasExport = true;
      }
    }
    if (t.type === 'ident' && t.value === '__jsEvalReturn') {
      hasCatVodMarker = true;
    }
    if (t.type === 'string' && /cat\.js|assets:\/\/js\/lib/i.test(t.value)) {
      hasCatVodMarker = true;
    }
  }
  return hasExport || hasCatVodMarker;
}

class StaticRuleParser {
  constructor(tokens) {
    this.tokens = tokens;
    this.pos = 0;
  }

  peek(offset = 0) {
    return this.tokens[this.pos + offset] || null;
  }

  consume() {
    return this.tokens[this.pos++] || null;
  }

  expectPunct(ch) {
    const t = this.consume();
    if (!t || t.type !== 'punct' || t.value !== ch) {
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, `Expected '${ch}'`);
    }
    return t;
  }

  parseRuleAssignment(hasRuleDecl = false) {
    // Allow optional leading empty semicolons
    while (this.peek()?.type === 'punct' && this.peek().value === ';') this.consume();

    const first = this.peek();
    if (!first) {
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Empty script');
    }

    // Expect `var rule =`, `let rule =`, `const rule =`, or `rule =`
    if (first.type === 'ident' && ['var', 'let', 'const'].includes(first.value)) {
      this.consume();
    }
    const nameTok = this.consume();
    if (!nameTok || nameTok.type !== 'ident' || nameTok.value !== 'rule') {
      throw new ParseRejectError(
        hasRuleDecl ? BLOCKED_REASONS.CUSTOM_JS_HOOK : BLOCKED_REASONS.NON_DRPY,
        hasRuleDecl ? 'Leading executable JS statements before var rule are not allowed' : 'Script does not declare var rule',
      );
    }
    const eqTok = this.consume();
    if (!eqTok || eqTok.type !== 'punct' || eqTok.value !== '=') {
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Expected = after rule');
    }

    let ruleObj;
    const rhs = this.peek();
    if (rhs?.type === 'punct' && rhs.value === '{') {
      ruleObj = this.parseObjectLiteral(null);
    } else if (rhs?.type === 'ident' && rhs.value === 'Object') {
      ruleObj = this.parseObjectAssignMuban();
    } else {
      throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Dynamic rule initializer is not supported');
    }

    // Consume trailing semicolons and check if there are any extra statements
    while (this.peek()?.type === 'punct' && this.peek().value === ';') this.consume();

    while (this.pos < this.tokens.length) {
      // Allow only pure static `rule.prop = <literal>;` or `rule['prop'] = <literal>;`
      const t = this.peek();
      if (t.type === 'ident' && t.value === 'rule') {
        this.consume();
        let propKey;
        if (this.peek()?.type === 'punct' && this.peek().value === '.') {
          this.consume();
          const k = this.consume();
          if (!k || k.type !== 'ident') {
            throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Unsupported rule member assignment');
          }
          propKey = k.value;
        } else if (this.peek()?.type === 'punct' && this.peek().value === '[') {
          this.consume();
          const k = this.consume();
          if (!k || k.type !== 'string') {
            throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Dynamic computed rule key');
          }
          this.expectPunct(']');
          propKey = k.value;
        } else {
          throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Unsupported trailing rule statement');
        }
        if (propKey === '__proto__' || propKey === 'constructor' || propKey === 'prototype') {
          throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Disallowed prototype property');
        }
        this.expectPunct('=');
        ruleObj[propKey] = this.parseValue(propKey);
        while (this.peek()?.type === 'punct' && this.peek().value === ';') this.consume();
        continue;
      }

      // Any other trailing executable code is rejected as a custom JS hook
      throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Trailing executable JS statements are not allowed');
    }

    return ruleObj;
  }

  // Strictly supports static `Object.assign(muban.mxpro, { ... })` or `Object.assign({}, muban['首图2'], { ... })`.
  parseObjectAssignMuban() {
    this.consume(); // Object
    this.expectPunct('.');
    const assignTok = this.consume();
    if (!assignTok || assignTok.type !== 'ident' || assignTok.value !== 'assign') {
      throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Unsupported Object method call');
    }
    this.expectPunct('(');

    // Optional leading `{}` target
    if (this.peek()?.type === 'punct' && this.peek().value === '{' &&
        this.peek(1)?.type === 'punct' && this.peek(1).value === '}') {
      this.consume();
      this.consume();
      this.expectPunct(',');
    }

    const mubanName = this.parseMubanRef();
    let overrideObj = {};
    if (this.peek()?.type === 'punct' && this.peek().value === ',') {
      this.consume();
      if (!(this.peek()?.type === 'punct' && this.peek().value === ')')) {
        overrideObj = this.parseObjectLiteral(null);
      }
      if (this.peek()?.type === 'punct' && this.peek().value === ',') this.consume();
    }
    this.expectPunct(')');
    return { 模板: mubanName, ...overrideObj };
  }

  parseMubanRef() {
    const m = this.consume();
    if (!m || m.type !== 'ident' || m.value !== 'muban') {
      throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Object.assign only supports static muban references');
    }
    if (this.peek()?.type === 'punct' && this.peek().value === '.') {
      this.consume();
      const nameTok = this.consume();
      if (!nameTok || nameTok.type !== 'ident') {
        throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Invalid muban property reference');
      }
      return nameTok.value;
    }
    if (this.peek()?.type === 'punct' && this.peek().value === '[') {
      this.consume();
      const nameTok = this.consume();
      if (!nameTok || nameTok.type !== 'string') {
        throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Invalid muban index reference');
      }
      this.expectPunct(']');
      return nameTok.value;
    }
    throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Incomplete muban reference');
  }

  parseObjectLiteral(parentKey) {
    this.expectPunct('{');
    const obj = {};
    if (parentKey === null && this.peek()?.type === 'punct' && this.peek().value === '...') {
      this.consume();
      obj.模板 = this.parseMubanRef();
      if (!getMubanTemplate(obj.模板)) {
        throw new ParseRejectError(BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS, 'Unknown muban');
      }
      if (this.peek()?.value !== '}') this.expectPunct(',');
    }
    while (this.pos < this.tokens.length) {
      if (this.peek()?.type === 'punct' && this.peek().value === '}') {
        this.consume();
        return obj;
      }

      // Parse property key (identifier, string, or number)
      const keyTok = this.consume();
      if (!keyTok || (keyTok.type !== 'ident' && keyTok.type !== 'string' && keyTok.type !== 'number')) {
        throw new ParseRejectError(
          LAZY_OR_SNIFF_KEYS.has(parentKey) ? BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF : BLOCKED_REASONS.CUSTOM_JS_HOOK,
          'Unsupported object property syntax',
        );
      }
      const key = String(keyTok.value);
      if (key === '__proto__' || key === 'constructor' || key === 'prototype') {
        throw new ParseRejectError(BLOCKED_REASONS.CUSTOM_JS_HOOK, 'Disallowed prototype key');
      }

      // Method shorthand e.g. `lazy() { ... }`
      if (this.peek()?.type === 'punct' && this.peek().value === '(') {
        throw new ParseRejectError(
          LAZY_OR_SNIFF_KEYS.has(key) ? BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF : BLOCKED_REASONS.CUSTOM_JS_HOOK,
          `Method shorthand on '${key}' is executable JS`,
        );
      }

      this.expectPunct(':');
      obj[key] = this.parseValue(key);

      if (this.peek()?.type === 'punct' && this.peek().value === ',') {
        this.consume();
        continue;
      }
      if (this.peek()?.type === 'punct' && this.peek().value === '}') {
        this.consume();
        return obj;
      }
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, `Expected ',' or '}' after property '${key}'`);
    }
    throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated object literal');
  }

  parseArrayLiteral(parentKey) {
    this.expectPunct('[');
    const arr = [];
    while (this.pos < this.tokens.length) {
      if (this.peek()?.type === 'punct' && this.peek().value === ']') {
        this.consume();
        return arr;
      }
      arr.push(this.parseValue(parentKey));
      if (this.peek()?.type === 'punct' && this.peek().value === ',') {
        this.consume();
        continue;
      }
      if (this.peek()?.type === 'punct' && this.peek().value === ']') {
        this.consume();
        return arr;
      }
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Expected \',\' or \']\' in array literal');
    }
    throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unterminated array literal');
  }

  parseValue(propKey) {
    const rejectReason = LAZY_OR_SNIFF_KEYS.has(propKey)
      ? BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF
      : BLOCKED_REASONS.CUSTOM_JS_HOOK;
    const t = this.peek();
    if (!t) {
      throw new ParseRejectError(BLOCKED_REASONS.NON_DRPY, 'Unexpected end of input');
    }

    if (t.type === 'punct' && t.value === '{') {
      return this.parseObjectLiteral(propKey);
    }
    if (t.type === 'punct' && t.value === '[') {
      return this.parseArrayLiteral(propKey);
    }

    // Dynamic template literal `${...}`
    if (t.type === 'template_expr') {
      throw new ParseRejectError(rejectReason, `Dynamic template expression on '${propKey}'`);
    }

    // String literal (with optional pure literal `+` string concatenation)
    if (t.type === 'string') {
      let value = this.consume().value;
      while (this.peek()?.type === 'punct' && this.peek().value === '+') {
        this.consume();
        const rhs = this.peek();
        if (rhs?.type === 'string') {
          value += this.consume().value;
        } else {
          throw new ParseRejectError(rejectReason, `Dynamic concatenation on '${propKey}'`);
        }
      }
      return value;
    }

    if (t.type === 'punct' && t.value === '!' && this.peek(1)?.type === 'number' &&
        [0, 1].includes(this.peek(1).value)) {
      this.consume();
      return !this.consume().value;
    }

    // Numeric literal (including unary +/-)
    if (t.type === 'number') {
      const value = this.consume().value;
      if (this.peek()?.type === 'punct' && ['+', '-', '*', '/'].includes(this.peek().value)) {
        throw new ParseRejectError(rejectReason, `Dynamic arithmetic expression on '${propKey}'`);
      }
      return value;
    }
    if (t.type === 'punct' && (t.value === '-' || t.value === '+')) {
      const sign = this.consume().value;
      const next = this.peek();
      if (next?.type === 'number') {
        const n = this.consume().value;
        return sign === '-' ? -n : n;
      }
      throw new ParseRejectError(rejectReason, `Dynamic unary expression on '${propKey}'`);
    }

    // Static identifiers: true, false, null, undefined, known UA constants, static muban.<name>.<prop>
    if (t.type === 'ident') {
      if (t.value === 'true') { this.consume(); return true; }
      if (t.value === 'false') { this.consume(); return false; }
      if (t.value === 'null') { this.consume(); return null; }
      if (t.value === 'undefined') { this.consume(); return undefined; }

      if (Object.hasOwn(STANDARD_UA, t.value) && !(this.peek(1)?.type === 'punct' && this.peek(1).value === '(')) {
        this.consume();
        return t.value;
      }

      // Allow static property copy from built-in muban catalog: e.g. `muban.mxpro.二级`
      if (t.value === 'muban') {
        const mubanName = this.parseMubanRef();
        const base = getMubanTemplate(mubanName);
        if (!base) {
          throw new ParseRejectError(BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS, `Unknown muban '${mubanName}'`);
        }
        let target = base;
        while (this.peek()?.type === 'punct' && (this.peek().value === '.' || this.peek().value === '[')) {
          let seg;
          if (this.peek().value === '.') {
            this.consume();
            const segTok = this.consume();
            if (!segTok || segTok.type !== 'ident') {
              throw new ParseRejectError(rejectReason, 'Invalid muban property chain');
            }
            seg = segTok.value;
          } else {
            this.consume();
            const segTok = this.consume();
            if (!segTok || segTok.type !== 'string') {
              throw new ParseRejectError(rejectReason, 'Invalid muban index chain');
            }
            this.expectPunct(']');
            seg = segTok.value;
          }
          if (!target || typeof target !== 'object' || !Object.hasOwn(target, seg)) {
            throw new ParseRejectError(rejectReason, `Unknown muban field '${seg}'`);
          }
          target = target[seg];
        }
        return typeof target === 'object' && target !== null ? structuredClone(target) : target;
      }

      // Functions (`function(...)`), arrows (`x => ...`), calls (`foo()`), `new ...`, arbitrary variables
      throw new ParseRejectError(rejectReason, `Dynamic expression '${t.value}' on '${propKey}'`);
    }

    // Parenthesized expressions / arrow functions / IIFEs e.g. `(() => process.exit(1))()`
    throw new ParseRejectError(rejectReason, `Dynamic expression on '${propKey}'`);
  }
}

function containsJsHookString(value) {
  if (typeof value !== 'string') return false;
  const trimmed = value.trim();
  if (!trimmed) return false;
  if (/^js:/i.test(trimmed)) return true;
  // Also catch inline `;js:` hooks inside semicolon-delimited rules
  const parts = trimmed.split(';');
  return parts.some(part => /^\s*js:/i.test(part));
}

// Also serialized into QuickJS. Check templates at installation and recheck after substitution.
export function createDrpyUrls(base, { homeUrl, listUrl, searchUrl }, publicUrl) {
  if (!publicUrl(base) || base.includes('?')) return;
  const origin = base.match(/^https?:\/\/[^/]+/i)[0];
  function absoluteUrl(value) {
    if (typeof value !== 'string' || !value) return '';
    let url = value;
    if (value.startsWith('//')) url = origin.split(':')[0] + ':' + value;
    else if (value.startsWith('/')) url = origin + value;
    else if (!/^[a-z][\w+.-]*:/i.test(value)) url = base + '/' + value.replace(/^\.\//, '');
    return publicUrl(url) ? url : '';
  }
  function requestUrl(value) {
    const url = absoluteUrl(value);
    return url === origin || url.startsWith(origin + '/') || url.startsWith(origin + '?') ? url : '';
  }
  if (!requestUrl(homeUrl)) return;
  for (const template of [listUrl, searchUrl]) {
    if (!template || !requestUrl(template.url) ||
        (template.firstPageUrl != null && !requestUrl(template.firstPageUrl))) return;
  }
  return { origin, absoluteUrl, requestUrl };
}

function isDeclarativeListRule(value) {
  if (typeof value !== 'string') return false;
  const trimmed = value.trim();
  if (!trimmed) return false;
  if (/^(?:js|json|xpath):/i.test(trimmed)) return false;
  if (trimmed === '*') return true;
  const parts = trimmed.split(';').map(s => s.trim());
  // Single-level: item;title;img;desc;link (5 or 6 with optional content)
  // Double-level: outer;inner;title;img;desc;link (6)
  return parts.length >= 5 && Boolean(parts[0]) && Boolean(parts[1]);
}

function hasUsableDetailRule(detail) {
  if (!detail || typeof detail !== 'object' || Array.isArray(detail)) return false;
  if (typeof detail.lists !== 'string' || !detail.lists.trim()) return false;
  if (typeof detail.title !== 'string' || !detail.title.trim()) return false;
  return true;
}

export function parseDrpy2Rule(rawJsText) {
  if (typeof rawJsText !== 'string' || !rawJsText.trim()) {
    return { status: 'blocked', reason: BLOCKED_REASONS.NON_DRPY, detail: 'Empty or non-string script' };
  }

  let tokens;
  try {
    tokens = tokenize(rawJsText);
  } catch (err) {
    if (err instanceof ParseRejectError) {
      return { status: 'blocked', reason: err.reason, detail: err.detail };
    }
    return { status: 'blocked', reason: BLOCKED_REASONS.NON_DRPY, detail: 'Lexical error' };
  }

  if (tokens.length === 0) {
    return { status: 'blocked', reason: BLOCKED_REASONS.NON_DRPY, detail: 'No tokens found' };
  }

  // Check if it's a CatVod ESM script (no `var rule`, has `export` / CatVod markers)
  const hasRuleDecl = tokens.some((t, idx) =>
    t.type === 'ident' && t.value === 'rule' && tokens[idx + 1]?.type === 'punct' && tokens[idx + 1].value === '=');
  if (!hasRuleDecl && isCatVodEsm(tokens)) {
    return { status: 'blocked', reason: BLOCKED_REASONS.CATVOD_ESM, detail: 'CatVod ESM module is unsupported' };
  }

  let rawRule;
  try {
    const parser = new StaticRuleParser(tokens);
    rawRule = parser.parseRuleAssignment(hasRuleDecl);
  } catch (err) {
    if (err instanceof ParseRejectError) {
      return { status: 'blocked', reason: err.reason, detail: err.detail };
    }
    return { status: 'blocked', reason: BLOCKED_REASONS.NON_DRPY, detail: 'Unable to parse rule' };
  }

  // 1. Check for custom lazy / sniffing / external VIP parser rules first
  if (typeof rawRule.lazy === 'string' && rawRule.lazy.trim().length > 0) {
    return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF, detail: 'Custom lazy hook is not supported' };
  }
  if (rawRule.sniffer === true || rawRule.sniffer === 1 || rawRule.sniffer === '1' || rawRule.sniffer === 'true') {
    return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF, detail: 'WebView sniffer is not supported' };
  }
  if (typeof rawRule.isVideo === 'string' && rawRule.isVideo.trim().length > 0) {
    return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF, detail: 'Sniffer isVideo pattern is not supported' };
  }
  for (const key of ['play_url', 'parse_url', 'jx']) {
    if (typeof rawRule[key] === 'string' && rawRule[key].trim().length > 0) {
      return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF, detail: `External parser '${key}' is not supported` };
    }
    if (rawRule[key] === true || rawRule[key] === 1) {
      return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF, detail: `External parser '${key}' is not supported` };
    }
  }

  // 2. Check for custom JS hooks on rule fields
  for (const key of ALWAYS_JS_HOOK_KEYS) {
    if (typeof rawRule[key] === 'string' && rawRule[key].trim().length > 0) {
      return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_JS_HOOK, detail: `Dynamic JS field '${key}' is not supported` };
    }
  }
  for (const [key, value] of Object.entries(rawRule)) {
    if (typeof value === 'string' && containsJsHookString(value)) {
      const reason = LAZY_OR_SNIFF_KEYS.has(key)
        ? BLOCKED_REASONS.CUSTOM_LAZY_OR_SNIFF
        : BLOCKED_REASONS.CUSTOM_JS_HOOK;
      return { status: 'blocked', reason, detail: `Field '${key}' contains custom js: hook` };
    }
    if (key === '二级' && value && typeof value === 'object' && !Array.isArray(value)) {
      for (const [subKey, subVal] of Object.entries(value)) {
        if (typeof subVal === 'string' && containsJsHookString(subVal)) {
          return { status: 'blocked', reason: BLOCKED_REASONS.CUSTOM_JS_HOOK, detail: `Field '二级.${subKey}' contains custom js: hook` };
        }
      }
    }
  }

  // 3. Expand standard muban template if declared
  const { template, rule } = resolveMubanRule(rawRule);

  // Resolve '*' shorthands (`推荐: '*'`, `搜索: '*'`)
  if (typeof rule.推荐 === 'string' && rule.推荐.trim() === '*' && typeof rule.一级 === 'string') {
    rule.推荐 = rule.一级;
    rule._recommendMirrorsLevel1 = true;
  }
  if (typeof rule.搜索 === 'string' && rule.搜索.trim() === '*' && typeof rule.一级 === 'string') {
    rule.搜索 = rule.一级;
  }

  // 4. Validate host and required declarative selectors
  if (!isPublicHttpUrl(rule.host)) {
    return { status: 'blocked', reason: BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS, detail: 'Missing or invalid http(s) host' };
  }
  rule.host = rule.host.trim().replace(/\/+$/, '');

  const urls = {
    homeUrl: rule.homeUrl || '/',
    listUrl: compileUrlTemplate(rule.url || rule.homeUrl || '/'),
    searchUrl: compileUrlTemplate(rule.searchUrl),
  };
  if (!createDrpyUrls(rule.host, urls, isPublicHttpUrl)) {
    return { status: 'blocked', reason: BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS, detail: 'Invalid request URL' };
  }

  // Reject non-CSS list protocols like json: or xpath: in selector fields
  for (const key of SELECTOR_RULE_KEYS) {
    const val = rule[key];
    if (typeof val === 'string' && /^(?:json|xpath):/i.test(val.trim())) {
      return { status: 'blocked', reason: BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS, detail: `Unsupported non-CSS selector protocol in '${key}'` };
    }
  }

  const hasLevel1 = isDeclarativeListRule(rule.一级);
  const hasRecommend = isDeclarativeListRule(rule.推荐);
  const hasSearchRule = isDeclarativeListRule(rule.搜索) || (hasLevel1 && typeof rule.searchUrl === 'string' && rule.searchUrl.trim().length > 0);
  const hasSearchUrl = typeof rule.searchUrl === 'string' && rule.searchUrl.trim().length > 0;
  const hasDetail = hasUsableDetailRule(rule.二级);

  if ((!hasLevel1 && !hasRecommend) || !hasDetail || !hasSearchUrl || !hasSearchRule) {
    return {
      status: 'blocked',
      reason: BLOCKED_REASONS.MISSING_HOST_OR_SELECTORS,
      detail: 'Missing required declarative list, detail, or search selectors/URLs',
    };
  }

  // Normalize headers and UA constants
  rule.headers = normalizeHeaders(rule.headers);

  // Normalize static categories (`class_name` + `class_url`)
  rule.categories = parseStaticCategories(rule.class_name, rule.class_url, rule.cate_exclude);

  // Normalize play_parse flag (defaults to true in drpy2)
  rule.play_parse = rule.play_parse !== false && rule.play_parse !== 0 && rule.play_parse !== '0';

  // Normalize double flag
  rule.double = rule.double === true || rule.double === 1 || rule.double === 'true';

  return {
    status: 'ok',
    tier: template ? 'drpy2-muban' : 'drpy2-selector',
    template,
    rule,
    urls,
  };
}

function parseStaticCategories(className, classUrl, cateExclude) {
  if (typeof className !== 'string' || typeof classUrl !== 'string') return [];
  const names = className.split('&').map(s => s.trim());
  const urls = classUrl.split('&').map(s => s.trim());
  const count = Math.min(names.length, urls.length);
  const excludeTokens = typeof cateExclude === 'string' && cateExclude.trim()
    ? cateExclude.split('|').map(s => s.trim()).filter(Boolean)
    : [];
  const out = [];
  for (let i = 0; i < count; i++) {
    const name = names[i];
    const id = urls[i];
    if (!name || !id) continue;
    if (excludeTokens.some(tok => name === tok)) continue;
    out.push({ id, name });
  }
  return out;
}

export { BLOCKED_REASONS };
