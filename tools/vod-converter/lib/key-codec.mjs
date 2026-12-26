import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

const { ComicKey } = JSON.parse(readFileSync(
  new URL('../../../shared/protocol/protocol.v1.json', import.meta.url),
)).$defs;
const forbiddenId = new RegExp(ComicKey.not.pattern, 'u');

export const KEY_PREFIX = 'v1:';

export function encodeKey(raw) {
  if (typeof raw !== 'string' || !raw || /[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]/u.test(raw)) {
    throw Error('Invalid logical key');
  }
  return KEY_PREFIX + Buffer.from(raw).toString('base64url');
}

export function decodeKey(key) {
  if (typeof key !== 'string' || !/^v1:[\w-]+$/.test(key)) throw Error('Invalid logical key');
  const bytes = Buffer.from(key.slice(KEY_PREFIX.length), 'base64url');
  const raw = new TextDecoder('utf8', { fatal: true, ignoreBOM: true }).decode(bytes);
  if (encodeKey(raw) !== key) throw Error('Invalid logical key');
  return raw;
}

export function makePluginId({ lang = 'zh', name, apiUrl, usedIds = new Set() }) {
  if (!/^[a-z]{2,8}(?:-[a-z0-9]{1,8})*$/i.test(lang) || lang.length > 48) throw Error('Invalid lang');
  const prefix = 'vod.' + lang.toLowerCase() + '.';
  const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
  const stem = (prefix + slug).slice(0, 57);
  let id = stem;
  if (!slug || forbiddenId.test(id) || usedIds.has(id)) {
    const base = forbiddenId.test(stem) || !slug ? prefix + 'site' : stem;
    let n = 0;
    do {
      const hash = createHash('sha256').update(apiUrl + ':' + n++).digest('hex').slice(0, 6);
      id = base + '-' + hash;
    } while (usedIds.has(id));
  }
  if (forbiddenId.test(id)) throw Error('Invalid plugin id');
  usedIds.add(id);
  return id;
}
