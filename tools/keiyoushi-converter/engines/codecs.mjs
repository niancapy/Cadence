// Read only the two literal arguments and the radix/count pair. Never run the wrapper.
export function unpackPackedJs(source) {
  if (source.length > 2097152) throw Error('Packed input too large');
  const signature = /function\s*\(\s*p\s*,\s*a\s*,\s*c\s*,\s*k\s*,\s*e\s*,\s*\w+\s*\)/.exec(source);
  if (!signature) throw Error('Unknown packed format');
  const args = /}\s*\(?\s*\(\s*('(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*('(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")\s*\.split\(\s*['"]\|['"]\s*\)/.exec(source.slice(signature.index));
  if (!args) throw Error('Invalid packed arguments');
  const literal = value => value.slice(1, -1).replace(/\\(['"\\\/]|x[\da-f]{2}|u[\da-f]{4}|[nrt])/gi, (_, part) =>
    part.length > 1 ? String.fromCharCode(parseInt(part.slice(1), 16)) : ({ n: '\n', r: '\r', t: '\t' })[part] || part);
  const radix = Number(args[2]);
  const words = literal(args[4]).split('|');
  if (radix < 2 || radix > 62 || words.length !== Number(args[3])) throw Error('Invalid packed dictionary');
  const digits = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
  let length = 0;
  return literal(args[1]).replace(/\b[0-9a-zA-Z]+\b/g, token => {
    let index = 0;
    for (const digit of token) {
      const value = digits.indexOf(digit);
      index = index * radix + value;
      if (value >= radix || index >= words.length) return token;
    }
    const word = words[index] || token;
    length += word.length;
    if (length > 4194304) throw Error('Packed output too large');
    return word;
  });
}

export function lzDecompressBase64(input) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  if (!input || input.length > 2097152 || !/^[a-zA-Z0-9+/]+={0,3}$/.test(input)) throw Error('Invalid LZ input');
  let bit = 0;
  function read(width) {
    let value = 0;
    for (let i = 0; i < width; i++, bit++) {
      const digit = alphabet.indexOf(input[Math.floor(bit / 6)]);
      if (digit < 0) throw Error('Truncated LZ input');
      value |= ((digit >> (5 - bit % 6)) & 1) << i;
    }
    return value;
  }
  const first = read(2);
  if (first === 2 && /^Q={0,3}$/.test(input)) return '';
  if (first >= 2) throw Error('Invalid LZ prefix');
  let previous = String.fromCharCode(read(first ? 16 : 8));
  const dictionary = [null, null, null, previous];
  const output = [previous];
  let length = 1;
  let width = 3;
  for (;;) {
    const code = read(width);
    if (code === 2) return output.join('');
    if (code < 2) dictionary.push(String.fromCharCode(read(code ? 16 : 8)));
    const entry = code < 2 ? dictionary.at(-1) : code === dictionary.length ? previous + previous[0] : dictionary[code];
    if (!entry || (length += entry.length) > 2097152 || dictionary.length > 262144) throw Error('Invalid LZ stream');
    output.push(entry);
    dictionary.push(previous + entry[0]);
    if (dictionary.length >= 2 ** width) width++;
    previous = entry;
  }
}

export function parseNuxtIife(scriptText) {
  if (scriptText.length > 4194304) throw Error('Nuxt input too large');
  const start = /(?:window\.)?__NUXT__\s*=\s*\(\s*function\s*\(([\w$,\s]*)\)\s*\{/.exec(scriptText);
  if (!start) throw Error('Missing Nuxt payload');
  const names = start[1].trim() ? start[1].split(',').map(name => name.trim()) : [];
  const bindings = new Set(names);
  if (names.length !== bindings.size || names.some(name => !/^[$a-zA-Z_][$\w]*$/.test(name))) {
    throw Error('Invalid Nuxt binding');
  }
  const scope = new Map();
  const fixedArrays = new WeakSet();
  let remainingSlots = 50000;
  const token = /\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[$a-zA-Z_][$\w]*|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|.)/y;
  const body = start.index + start[0].length;
  let pos = body;
  let count = 0;
  function take(expected) {
    token.lastIndex = pos;
    const value = token.exec(scriptText)?.[1];
    if (!value || (expected && expected !== value) || ++count > 500000) throw Error('Invalid Nuxt literal');
    pos = token.lastIndex;
    return value;
  }
  function eat(mark) {
    const save = pos;
    if (take() === mark) return true;
    pos = save;
    return false;
  }
  function string(raw) {
    if (raw[0] === '"') return JSON.parse(raw);
    return JSON.parse('"' + raw.slice(1, -1).replace(/\\'|\\.|"/g, match => match === "\\'" ? "'" : match === '"' ? '\\"' : match) + '"');
  }
  function value(depth, scan = false) {
    if (depth > 80) throw Error('Nuxt nesting too deep');
    const item = take();
    if (item === '{' || item === '[') {
      const array = item === '[';
      const result = array ? [] : Object.create(null);
      const end = array ? ']' : '}';
      while (!eat(end)) {
        if (array) result.push(value(depth + 1, scan));
        else {
          const key = take();
          if (!/^['"\w$]/.test(key)) throw Error('Invalid Nuxt key');
          take(':');
          result[/^['"]/.test(key) ? string(key) : key] = value(depth + 1, scan);
        }
        if (!eat(',')) {
          take(end);
          break;
        }
      }
      return result;
    }
    if (/^['"]/.test(item)) return string(item);
    if (/^-?\d|^(true|false|null)$/.test(item)) return JSON.parse(item);
    if (item === 'Array' && eat('(')) {
      const size = take();
      take(')');
      if (!/^(0|[1-9]\d{0,3})$/.test(size) || Number(size) > remainingSlots) {
        throw Error('Invalid Nuxt array size');
      }
      remainingSlots -= Number(size);
      const array = new Array(Number(size));
      fixedArrays.add(array);
      return array;
    }
    if (item === 'void') { take('0'); return undefined; }
    if (item === '!') return !value(depth + 1, scan);
    if (scan && bindings.has(item)) return;
    if (!scope.has(item)) throw Error('Unknown Nuxt binding');
    return scope.get(item);
  }
  // Scan before binding the arguments, then replay only literal indexed writes.
  function assignments(scan) {
    while (!eat('return')) {
      const name = take();
      if (!bindings.has(name)) throw Error('Unknown Nuxt target');
      take('[');
      const raw = take();
      const key = /^['"]/.test(raw) ? string(raw) : raw;
      const numeric = /^(?:0|[1-9]\d*)$/.test(key);
      if (numeric && Number(key) >= 10000) throw Error('Invalid Nuxt index');
      if (!numeric && (!/^['"]/.test(raw) || !/^[\w$-]+$/.test(key) ||
          ['__proto__', 'constructor', 'prototype'].includes(key))) throw Error('Invalid Nuxt key');
      take(']');
      take('=');
      const item = value(0, scan);
      take(';');
      if (scan) continue;
      const target = scope.get(name);
      if (Array.isArray(target)) {
        const limit = fixedArrays.has(target) ? target.length - 1 : target.length;
        if (!numeric || Number(key) > limit) throw Error('Invalid Nuxt index');
      } else if (!target || Object.getPrototypeOf(target) !== null) {
        throw Error('Invalid Nuxt target');
      }
      if (item !== null && typeof item === 'object') throw Error('Invalid Nuxt assignment');
      target[key] = item;
    }
  }
  assignments(true);
  value(0, true);
  eat(';');
  take('}');
  const closed = eat(')');
  take('(');
  for (const [index, name] of names.entries()) {
    if (index) take(',');
    scope.set(name, value(0));
  }
  take(')');
  if (!closed) take(')');
  if (!/^\s*;?\s*(?:<\/script>|$)/.test(scriptText.slice(pos))) throw Error('Trailing Nuxt code');
  pos = body;
  assignments(false);
  return value(0);
}

// Qwik 2 serializes a table of [type, payload] pairs, including references into nested pairs.
export function parseQwikState(input) {
  const constants = [null, null, true, false, '', [], {}, null, null, null, null, null, null, null, null,
    Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER - 1, Number.MIN_SAFE_INTEGER, ':', '.', 'id', 'ref'];
  const check = ok => { if (!ok) throw Error('Invalid Qwik state'); };
  check(Array.isArray(input) && input.length % 2 === 0);
  const data = JSON.parse(JSON.stringify(input));
  const roots = new Map();
  const resolving = new Set();
  const indexOf = value => {
    const index = Number(String(value).match(/^\d+/)?.[0]);
    check(index < data.length / 2);
    return index;
  };
  for (let i = 0; i < data.length; i += 2) {
    const path = data[i + 1];
    if (data[i] !== 1 || typeof path !== 'string' || !path.includes(' ')) continue;
    let parent, position, type;
    let value = data;
    for (const step of path.split(' ')) {
      check(Array.isArray(value) && /^\d+$/.test(step));
      parent = value;
      position = Number(step) * 2;
      check(position + 1 < parent.length);
      type = parent[position];
      value = parent[position + 1];
      if (type === 1) {
        const target = indexOf(value) * 2;
        type = data[target];
        value = data[target + 1];
      }

    }
    parent[position] = 1;
    parent[position + 1] = i / 2;
    data[i] = type;
    data[i + 1] = value;
  }
  function root(index, depth) {
    if (resolving.has(index)) return null;
    if (roots.has(index)) return roots.get(index);
    resolving.add(index);
    const result = resolve(data, index * 2, depth);
    roots.set(index, result);
    resolving.delete(index);
    return result;
  }
  function resolve(pairs, pos, depth) {
    check(depth <= 256);
    const type = pairs[pos], value = pairs[pos + 1];
    if (type === 0) return value;
    if (type === 1) return root(indexOf(value), depth + 1);
    if (type === 3) return constants[value] ?? null;
    if (type === 35) return resolve(value, 0, depth + 1);
    if (type === 5 && !Array.isArray(value)) return {};
    if (type !== 4 && type !== 5) return null;
    check(Array.isArray(value) && value.length % 2 === 0);
    const result = type === 4 ? [] : Object.create(null);
    for (let i = 0; i < value.length; i += 2) {
      const item = resolve(value, i, depth + 1);
      if (type === 4) result.push(item);
      else {
        i += 2;
        result[item] = resolve(value, i, depth + 1);
      }
    }
    return result;
  }
  return Array.from({ length: data.length / 2 }, (_, i) => root(i, 0));
}
