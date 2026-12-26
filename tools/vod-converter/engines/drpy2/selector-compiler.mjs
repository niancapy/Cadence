// Static compiler for drpy2 declarative CSS selectors and URL/list/detail rules.
// Compiles drpy2 `&&`, `;`, `:eq(n|#id)`, `:gt(n)`, `:lt(n)`, `:first`, `:last`, `--exclude`,
// and `||` fallbacks into pure JSON plans executable on Cadence's `cadence.html` (package:html)
// without eval or unsupported jQuery pseudo-selectors.

// Matches strings, comments, Jsoup regex pseudos, or unquoted attribute values containing URL/path punctuation.
const SELECTOR_ATTR_TOKEN = /\\.|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|:(?:matches|containsOwn|contains|nth-child|nth-last-child)\((?:\\.|[^()\\]|\([^()]*\))*\)|(\[\s*[\w-]+\s*[*^$~|]?=\s*)((?!=)(?:\\.|[^\s\\[\]"'()])+)((?:\s+[is])?\s*\])/gi;

const PSEUDO_FILTER_RE = /:(eq|gt|lt)\(\s*(#id|[+-]?\d+)\s*\)|:(first|last|even|odd)(?![\w-])/gi;

export function normalizeCssSelector(css) {
  if (typeof css !== 'string') return '';
  return css
    .trim()
    .replace(SELECTOR_ATTR_TOKEN, (token, prefix, value, suffix) =>
      prefix && /[/?:.=&%#]/.test(value) ? `${prefix}"${value}"${suffix}` : token);
}

// Split string by delimiter outside quotes, parentheses, and square brackets.
function splitTopLevel(input, delimiter) {
  const parts = [];
  let start = 0;
  let paren = 0;
  let bracket = 0;
  let quote = '';
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    if (quote) {
      if (ch === '\\') { i++; continue; }
      if (ch === quote) quote = '';
      continue;
    }
    if (ch === '"' || ch === '\'') { quote = ch; continue; }
    if (ch === '(') { paren++; continue; }
    if (ch === ')') { if (paren > 0) paren--; continue; }
    if (ch === '[') { bracket++; continue; }
    if (ch === ']') { if (bracket > 0) bracket--; continue; }
    if (paren === 0 && bracket === 0 && input.startsWith(delimiter, i)) {
      parts.push(input.slice(start, i));
      i += delimiter.length - 1;
      start = i + 1;
    }
  }
  parts.push(input.slice(start));
  return parts;
}

// Split `selector--exclude1--exclude2` into { base, excludes }.
function splitExcludes(segment) {
  // Only split on `--` outside brackets/parens/quotes and not inside CSS custom properties (rare in drpy2).
  const pieces = splitTopLevel(segment, '--').map(s => s.trim()).filter(Boolean);
  if (pieces.length <= 1) {
    return { base: segment.trim(), excludes: [] };
  }
  return {
    base: pieces[0],
    excludes: pieces.slice(1).map(normalizeCssSelector).filter(Boolean),
  };
}

// Compile a single `&&` segment that may contain mid-selector or trailing `:eq/:gt/:lt/:first/:last/:even/:odd`.
// Example: `.module-play-list:eq(#id) .scroll-content a`
//   -> [ { css: '.module-play-list', filters: [{ op: 'eq', value: '#id' }], excludes: [] },
//        { css: '.scroll-content a', filters: [], excludes: [] } ]
function compileSegmentToSteps(rawSegment) {
  const { base, excludes } = splitExcludes(rawSegment);
  if (!base) return [];

  const steps = [];
  let cursor = 0;
  let currentCss = '';
  let currentFilters = [];

  PSEUDO_FILTER_RE.lastIndex = 0;
  let match;
  while ((match = PSEUDO_FILTER_RE.exec(base)) !== null) {
    const before = base.slice(cursor, match.index);
    const opRaw = (match[1] || match[3]).toLowerCase();
    const argRaw = match[2];

    let filter;
    if (opRaw === 'first') filter = { op: 'eq', value: 0 };
    else if (opRaw === 'last') filter = { op: 'eq', value: -1 };
    else if (opRaw === 'even' || opRaw === 'odd') filter = { op: opRaw };
    else filter = { op: opRaw, value: argRaw === '#id' ? '#id' : parseInt(argRaw, 10) };

    if (currentFilters.length > 0 && before.trim()) {
      // A new selector fragment appeared after previous filters: flush previous step.
      steps.push({
        css: normalizeCssSelector(currentCss),
        filters: currentFilters,
        excludes: [],
      });
      currentCss = before.trim();
      currentFilters = [filter];
    } else {
      currentCss = (currentCss + before).trim();
      currentFilters.push(filter);
    }
    cursor = match.index + match[0].length;
  }

  const tail = base.slice(cursor).trim();
  if (currentFilters.length > 0) {
    steps.push({
      css: normalizeCssSelector(currentCss),
      filters: currentFilters,
      excludes: tail ? [] : excludes,
    });
    if (tail) {
      steps.push({
        css: normalizeCssSelector(tail),
        filters: [],
        excludes,
      });
    }
  } else {
    const css = normalizeCssSelector((currentCss + ' ' + tail).trim());
    if (css) {
      steps.push({ css, filters: [], excludes });
    }
  }

  return steps;
}

export function compileElementQuery(expr) {
  if (typeof expr !== 'string' || !expr.trim()) return [];
  const alternatives = splitTopLevel(expr.trim(), ',').map(s => s.trim()).filter(Boolean);
  const compiled = [];
  for (const alt of alternatives) {
    const chain = splitTopLevel(alt, '&&').map(s => s.trim()).filter(Boolean);
    const steps = [];
    for (const seg of chain) {
      steps.push(...compileSegmentToSteps(seg));
    }
    if (steps.length > 0) {
      compiled.push(steps);
    }
  }
  return compiled;
}

export function compileValueExtractor(expr, { isUrl = false, isImage = false } = {}) {
  if (typeof expr !== 'string' || !expr.trim()) {
    return { alternatives: [], isUrl, isImage };
  }

  // Split selector-level `||` alternatives only when each side contains `&&`.
  // Attribute-level `||` like `.lazyload&&data-original||data-src||src` stays inside the last segment.
  const rawAlts = splitSelectorLevelFallbacks(expr.trim());
  const alternatives = [];

  for (const rawAlt of rawAlts) {
    const commaAlts = splitTopLevel(rawAlt, ',').map(s => s.trim()).filter(Boolean);
    for (const part of commaAlts) {
      const chain = splitTopLevel(part, '&&').map(s => s.trim()).filter(Boolean);
      if (chain.length === 0) continue;

      if (chain.length === 1) {
        // Bare extractor like `Text`, `href`, `title`, or `data-original||src`
        const attrs = chain[0].split('||').map(s => s.trim()).filter(Boolean);
        alternatives.push({ steps: [], attrs, excludes: [] });
        continue;
      }

      const attrSpec = chain[chain.length - 1];
      const attrs = attrSpec.split('||').map(s => s.trim()).filter(Boolean);
      const steps = [];
      for (let i = 0; i < chain.length - 1; i++) {
        steps.push(...compileSegmentToSteps(chain[i]));
      }
      const lastExcludes = steps.length > 0 ? steps[steps.length - 1].excludes : [];
      alternatives.push({ steps, attrs, excludes: lastExcludes });
    }
  }

  return { alternatives, isUrl, isImage };
}

function splitSelectorLevelFallbacks(expr) {
  const parts = splitTopLevel(expr, '||');
  if (parts.length <= 1) return [expr];
  const merged = [parts[0]];
  for (let i = 1; i < parts.length; i++) {
    if (parts[i].includes('&&') && merged[merged.length - 1].includes('&&')) {
      merged.push(parts[i]);
    } else {
      merged[merged.length - 1] += '||' + parts[i];
    }
  }
  return merged.map(s => s.trim()).filter(Boolean);
}

export function compileListRule(ruleStr, { double = false, isRecommend = false } = {}) {
  if (typeof ruleStr !== 'string' || !ruleStr.trim()) return null;
  const parts = splitTopLevel(ruleStr.trim(), ';').map(s => s.trim());
  if (parts.length < 5) return null;

  // Double-level recommend rules have 6 parts: outer;inner;title;img;desc;link
  if (isRecommend && double && parts.length >= 6) {
    return {
      outer: compileElementQuery(parts[0]),
      item: compileElementQuery(parts[1]),
      title: compileValueExtractor(parts[2]),
      img: compileValueExtractor(parts[3], { isUrl: true, isImage: true }),
      desc: compileValueExtractor(parts[4]),
      link: compileValueExtractor(parts[5], { isUrl: true }),
      content: null,
    };
  }

  return {
    outer: null,
    item: compileElementQuery(parts[0]),
    title: compileValueExtractor(parts[1]),
    img: compileValueExtractor(parts[2], { isUrl: true, isImage: true }),
    desc: compileValueExtractor(parts[3]),
    link: compileValueExtractor(parts[4], { isUrl: true }),
    content: parts[5] ? compileValueExtractor(parts[5]) : null,
  };
}

export function compileDetailRule(detailObj) {
  if (!detailObj || typeof detailObj !== 'object') return null;
  const titleParts = typeof detailObj.title === 'string'
    ? splitTopLevel(detailObj.title.trim(), ';').map(s => s.trim()).filter(Boolean)
    : [];
  const descParts = typeof detailObj.desc === 'string'
    ? splitTopLevel(detailObj.desc.trim(), ';').map(s => s.trim()).filter(Boolean)
    : [];

  return {
    title: titleParts.map(p => compileValueExtractor(p)),
    img: detailObj.img ? compileValueExtractor(detailObj.img, { isUrl: true, isImage: true }) : null,
    desc: descParts.map(p => compileValueExtractor(p)),
    content: detailObj.content ? compileValueExtractor(detailObj.content) : null,
    tabs: detailObj.tabs ? compileElementQuery(detailObj.tabs) : null,
    tabText: compileValueExtractor(detailObj.tab_text || 'Text'),
    lists: detailObj.lists ? compileElementQuery(detailObj.lists) : null,
    listText: compileValueExtractor(detailObj.list_text || 'Text'),
    listUrl: compileValueExtractor(detailObj.list_url || 'href', { isUrl: true }),
  };
}

export function compileClassParse(classParseStr) {
  if (typeof classParseStr !== 'string' || !classParseStr.trim()) return null;
  const parts = splitTopLevel(classParseStr.trim(), ';').map(s => s.trim());
  if (parts.length < 3 || !parts[0] || !parts[1] || !parts[2]) return null;
  let idRegex = null;
  if (parts[3]) {
    try {
      // Validate regex syntax statically at compile time
      new RegExp(parts[3]);
      idRegex = parts[3];
    } catch {
      idRegex = null;
    }
  }
  return {
    list: compileElementQuery(parts[0]),
    name: compileValueExtractor(parts[1]),
    url: compileValueExtractor(parts[2], { isUrl: true }),
    idRegex,
  };
}

export function compileUrlTemplate(templateStr) {
  if (typeof templateStr !== 'string' || !templateStr.trim()) return null;
  let raw = templateStr.trim();
  let method = 'GET';
  let postBody = null;

  // Handle optional drpy2 `;post;body` suffix
  const postMatch = raw.match(/;post(?:;([\s\S]*))?$/i);
  if (postMatch) {
    method = 'POST';
    postBody = postMatch[1] ?? '';
    raw = raw.slice(0, postMatch.index).trim();
  }

  // Handle optional drpy2 first-page bracket template: `/list/fyclass-fypage.html[/list/fyclass.html]`
  let firstPageUrl = null;
  const bracketMatch = raw.match(/^([^\[\]]+)\[([^\[\]]+)\]$/);
  if (bracketMatch) {
    raw = bracketMatch[1].trim();
    firstPageUrl = bracketMatch[2].trim();
  }

  return { method, url: raw, firstPageUrl, postBody };
}

// Runtime selector engine helpers (pure JS, serialized directly into generated QuickJS plugins).
export function createSelectorRuntime(resolveUrl) {
  function applyFilters(elements, filters, tabIndex) {
    let list = elements;
    for (let i = 0; i < filters.length; i++) {
      const f = filters[i];
      if (f.op === 'eq') {
        const idx = f.value === '#id' ? tabIndex : f.value;
        const resolved = idx < 0 ? list.length + idx : idx;
        list = resolved >= 0 && resolved < list.length ? [list[resolved]] : [];
      } else if (f.op === 'gt') {
        list = list.slice(f.value + 1);
      } else if (f.op === 'lt') {
        list = list.slice(0, Math.max(0, f.value));
      } else if (f.op === 'even') {
        list = list.filter((_, index) => index % 2 === 0);
      } else if (f.op === 'odd') {
        list = list.filter((_, index) => index % 2 === 1);
      }
    }
    return list;
  }

  function matchesSimpleSelf(node, css) {
    if (!node || typeof node.tag !== 'string' || !css) return false;
    const trimmed = css.trim();
    if (!trimmed || /[\s>+~,\[:]/.test(trimmed)) return false;
    const tagMatch = trimmed.match(/^[a-zA-Z][\w-]*/);
    const expectedTag = tagMatch ? tagMatch[0].toLowerCase() : '';
    if (expectedTag && node.tag.toLowerCase() !== expectedTag) return false;
    const idMatch = trimmed.match(/#([\w-]+)/);
    if (idMatch && node.attr('id') !== idMatch[1]) return false;
    const classes = trimmed.match(/\.([\w-]+)/g);
    if (classes) {
      const nodeClasses = (' ' + node.attr('class') + ' ').replace(/\s+/g, ' ');
      for (let i = 0; i < classes.length; i++) {
        if (!nodeClasses.includes(' ' + classes[i].slice(1) + ' ')) return false;
      }
    }
    return Boolean(expectedTag || idMatch || classes);
  }

  async function runSteps(root, steps, tabIndex, allowSelf) {
    let current = [root];
    for (let s = 0; s < steps.length; s++) {
      const step = steps[s];
      const next = [];
      for (let c = 0; c < current.length; c++) {
        const node = current[c];
        if (!step.css) {
          next.push(node);
          continue;
        }
        // HTML5 forbids nested <a> tags; if current item itself is <a> and selector is 'a', match directly.
        if (allowSelf && s === 0 && step.css === 'a' && node.tag === 'a') {
          next.push(node);
          continue;
        }
        let found = await node.select(step.css);
        if (found.length === 0 && allowSelf && s === 0 && matchesSimpleSelf(node, step.css)) {
          found = [node];
        }
        for (let k = 0; k < found.length; k++) next.push(found[k]);
      }
      current = applyFilters(next, step.filters, tabIndex);
      if (current.length === 0) break;
    }
    return current;
  }

  async function queryElements(root, plan, tabIndex) {
    if (!plan || plan.length === 0) return [];
    const results = [];
    for (let i = 0; i < plan.length; i++) {
      const matched = await runSteps(root, plan[i], tabIndex || 0, false);
      for (let j = 0; j < matched.length; j++) results.push(matched[j]);
    }
    return results;
  }

  async function readAttr(node, attrName, excludes, isUrl, isImage) {
    const lower = attrName.toLowerCase();
    if (lower === 'text') {
      let text = node.text().trim();
      if (excludes && excludes.length > 0 && text) {
        for (let i = 0; i < excludes.length; i++) {
          const exNodes = await node.select(excludes[i]);
          for (let j = 0; j < exNodes.length; j++) {
            const exText = exNodes[j].text().trim();
            if (exText) text = text.replace(exText, '');
          }
        }
        text = text.replace(/\s+/g, ' ').trim();
      }
      return text;
    }
    if (lower === 'html') return node.html().trim();
    const raw = node.attr(attrName);
    if (!raw) return '';
    if (isImage && /^data:/i.test(raw.trim())) return '';
    if (isUrl) {
      // Check the raw authority before the host can normalize it.
      const checked = resolveUrl(raw);
      if (!checked) return '';
      return resolveUrl(node.absUrl(attrName) || checked);
    }
    return raw.trim();
  }

  async function extractValue(root, plan, tabIndex) {
    if (!plan || !plan.alternatives || plan.alternatives.length === 0) return '';
    const imageFallbacks = ['data-original', 'data-src', 'data-lazy-src', 'src'];
    for (let i = 0; i < plan.alternatives.length; i++) {
      const alt = plan.alternatives[i];
      const nodes = alt.steps.length === 0
        ? [root]
        : await runSteps(root, alt.steps, tabIndex || 0, true);
      if (nodes.length === 0) continue;
      const target = nodes[0];
      const attrs = plan.isImage
        ? [...alt.attrs, ...imageFallbacks.filter(f => !alt.attrs.includes(f))]
        : alt.attrs;
      for (let a = 0; a < attrs.length; a++) {
        const val = await readAttr(target, attrs[a], alt.excludes, plan.isUrl, plan.isImage);
        if (val) return val;
      }
    }
    return '';
  }

  return { queryElements, extractValue };
}
