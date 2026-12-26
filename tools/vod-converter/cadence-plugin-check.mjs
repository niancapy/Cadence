#!/usr/bin/env node
import { readFileSync } from 'node:fs';
import { verifyVideoPlugin } from './lib/verifier.mjs';

if (import.meta.main) {
  const files = process.argv.slice(2);
  if (!files.length) throw Error('Usage: cadence-plugin-check <file.js> ...');
  for (const file of files) {
    const { id, sha256 } = verifyVideoPlugin(readFileSync(file));
    console.log(id, sha256);
  }
}

// The live probe and offline drpy2 tests share the same bounded HTML selector subset.
function decodeHtmlEntities(str) {
  return str
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, '\'');
}

const VOID_TAGS = new Set(['img', 'br', 'hr', 'meta', 'link', 'input', 'source', 'area', 'base', 'col', 'embed', 'param', 'track', 'wbr']);

function parseMiniHtml(html) {
  const root = { tag: '#document', attrs: {}, children: [], parent: null, textContent: '' };
  const stack = [root];
  const tokenRe = /<script\b[^>]*>[\s\S]*?<\/script>|<style\b[^>]*>[\s\S]*?<\/style>|<!--[\s\S]*?-->|<\/([a-zA-Z][\w:-]*)\s*>|<([a-zA-Z][\w:-]*)((?:\s+[^<>]*?)?)\s*(\/?)>|([^<]+)/gi;
  let match;
  while ((match = tokenRe.exec(html)) !== null) {
    const parent = stack[stack.length - 1];
    if (match[1]) {
      const closing = match[1].toLowerCase();
      for (let i = stack.length - 1; i > 0; i--) {
        if (stack[i].tag === closing) {
          stack.length = i;
          break;
        }
      }
    } else if (match[2]) {
      const tag = match[2].toLowerCase();
      const attrText = match[3] || '';
      const selfClosing = Boolean(match[4]) || VOID_TAGS.has(tag);
      const attrs = {};
      const attrRe = /([\w:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
      let am;
      while ((am = attrRe.exec(attrText)) !== null) {
        attrs[am[1].toLowerCase()] = decodeHtmlEntities(am[2] ?? am[3] ?? am[4] ?? '');
      }
      const el = { tag, attrs, children: [], parent };
      parent.children.push(el);
      if (!selfClosing) stack.push(el);
    } else if (match[5]) {
      parent.children.push({ tag: '#text', text: decodeHtmlEntities(match[5]), parent });
    }
  }
  return root;
}

function nodeText(node) {
  if (node.tag === '#text') return node.text;
  return node.children.map(nodeText).join(' ').replace(/\s+/g, ' ').trim();
}

function matchesSimpleSelector(el, simple) {
  if (el.tag.startsWith('#')) return false;
  let rest = simple.trim();
  if (!rest || rest === '*') return true;

  // Handle :contains("...")
  const containsMatch = rest.match(/:contains\((?:"([^"]*)"|'([^']*)'|([^)]*))\)/i);
  if (containsMatch) {
    const needle = (containsMatch[1] ?? containsMatch[2] ?? containsMatch[3] ?? '').toLowerCase();
    if (!nodeText(el).toLowerCase().includes(needle)) return false;
    rest = rest.replace(containsMatch[0], '');
  }

  // Handle attribute selectors [attr], [attr="val"], [attr*="val"]
  const attrRe = /\[\s*([\w-]+)(?:\s*([*^$~|]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\]]+)))?\s*\]/g;
  let am;
  while ((am = attrRe.exec(rest)) !== null) {
    const key = am[1].toLowerCase();
    if (!Object.hasOwn(el.attrs, key)) return false;
    if (am[2]) {
      const actual = el.attrs[key];
      const expected = am[3] ?? am[4] ?? am[5] ?? '';
      if (am[2] === '=' && actual !== expected) return false;
      if (am[2] === '*=' && !actual.includes(expected)) return false;
      if (am[2] === '^=' && !actual.startsWith(expected)) return false;
      if (am[2] === '$=' && !actual.endsWith(expected)) return false;
    }
  }
  rest = rest.replace(attrRe, '');

  const tagMatch = rest.match(/^[a-zA-Z][\w-]*/);
  if (tagMatch && el.tag !== tagMatch[0].toLowerCase()) return false;

  const idMatch = rest.match(/#([\w-]+)/);
  if (idMatch && el.attrs.id !== idMatch[1]) return false;

  const classes = rest.match(/\.([\w-]+)/g);
  if (classes) {
    const actualClasses = (el.attrs.class || '').split(/\s+/).filter(Boolean);
    for (const c of classes) {
      if (!actualClasses.includes(c.slice(1))) return false;
    }
  }
  return true;
}

function matchesSelectorChain(el, parts, root) {
  if (!matchesSimpleSelector(el, parts[parts.length - 1])) return false;
  if (parts.length === 1) return true;
  let cur = el.parent;
  let idx = parts.length - 2;
  while (cur && cur !== root) {
    if (matchesSimpleSelector(cur, parts[idx])) {
      idx--;
      if (idx < 0) return true;
    }
    cur = cur.parent;
  }
  if (cur === root && idx === 0 && !root.tag.startsWith('#') && matchesSimpleSelector(root, parts[0])) {
    return true;
  }
  return false;
}

function queryMiniDom(root, css) {
  // Reject unsupported jQuery pseudo-selectors just like Dart package:html!
  if (/:(?:eq|gt|lt)\(|:(?:first|last)(?![\w-])/i.test(css)) {
    throw new Error('Unsupported CSS selector: ' + css);
  }
  const selectors = css.split(',').map(s => s.trim()).filter(Boolean);
  const all = [];
  function walk(node) {
    for (const child of node.children) {
      if (!child.tag.startsWith('#')) {
        all.push(child);
        walk(child);
      }
    }
  }
  walk(root);

  const matched = [];
  const seen = new Set();
  for (const sel of selectors) {
    const parts = sel.split(/\s+/).filter(Boolean);
    for (const el of all) {
      if (!seen.has(el) && matchesSelectorChain(el, parts, root)) {
        seen.add(el);
        matched.push(el);
      }
    }
  }
  return matched;
}

export function createProbeHtml(maxDocs = 8) {
  const docs = new Map();
  let nextDocId = 0;

  function makeWrapper(docId, node, baseUrl) {
    function assertLive() {
      if (!docs.has(docId)) throw new Error('Expired document');
    }
    return {
      tag: node.tag,
      text: () => { assertLive(); return nodeText(node); },
      ownText: () => {
        assertLive();
        return node.children.filter(c => c.tag === '#text').map(c => c.text).join(' ').replace(/\s+/g, ' ').trim();
      },
      html: () => { assertLive(); return ''; },
      outerHtml: () => { assertLive(); return ''; },
      data: () => { assertLive(); return nodeText(node); },
      attr: name => {
        assertLive();
        const k = String(name).toLowerCase();
        return Object.hasOwn(node.attrs, k) ? node.attrs[k] : '';
      },
      hasAttr: name => {
        assertLive();
        return Object.hasOwn(node.attrs, String(name).toLowerCase());
      },
      absUrl: name => {
        assertLive();
        const k = String(name).toLowerCase();
        const raw = Object.hasOwn(node.attrs, k) ? node.attrs[k].trim() : '';
        if (!raw) return '';
        try {
          return new URL(raw, baseUrl || undefined).toString();
        } catch {
          return '';
        }
      },
      select: async css => {
        assertLive();
        return queryMiniDom(node, css).map(el => makeWrapper(docId, el, baseUrl));
      },
      selectFirst: async css => {
        assertLive();
        const [first] = queryMiniDom(node, css);
        return first ? makeWrapper(docId, first, baseUrl) : null;
      },
    };
  }

  return {
    parse: async (html, baseUrl = '') => {
      if (docs.size >= maxDocs) {
        const oldestKey = docs.keys().next().value;
        docs.delete(oldestKey);
      }
      const id = ++nextDocId;
      const root = parseMiniHtml(html);
      docs.set(id, root);
      return makeWrapper(id, root, baseUrl);
    },
  };
}
