import { gunzipSync } from 'node:zlib';

const utf8 = new TextDecoder('utf-8', { fatal: true });

function message(bytes) {
  let offset = 0;
  function varint() {
    let value = 0n;
    for (let shift = 0n; shift < 64n; shift += 7n) {
      const byte = bytes[offset++];
      if (byte === undefined || (shift === 63n && byte > 1)) throw Error('Invalid protobuf varint');
      value |= BigInt(byte & 127) << shift;
      if (byte < 128) return value;
    }
  }
  const fields = new Map();
  while (offset < bytes.length) {
    const tag = Number(varint());
    if (tag < 8 || tag > 0xffffffff) throw Error('Invalid protobuf tag');
    const key = tag >>> 3;
    const wire = tag & 7;
    let value;
    if (wire === 0) {
      value = varint();
    } else {
      if (![1, 2, 5].includes(wire)) throw Error('Unsupported protobuf wire type');
      const size = wire === 2 ? Number(varint()) : wire === 1 ? 8 : 4;
      if (offset + size > bytes.length) throw Error('Truncated protobuf message');
      value = bytes.subarray(offset, offset + size);
      offset += size;
    }
    if (!fields.has(key)) fields.set(key, []);
    fields.get(key).push(value);
  }
  const get = key => fields.get(key)?.at(-1);
  return {
    text: key => utf8.decode(get(key)),
    number: key => Number(get(key)),
    id: key => typeof get(key) === 'bigint' ? String(get(key)) : utf8.decode(get(key)),
    child: key => message(get(key) ?? Buffer.alloc(0)),
    children: key => (fields.get(key) ?? []).map(message),
  };
}

export function parseIndexPb(buffer) {
  const repo = message(gunzipSync(buffer, { maxOutputLength: 32 * 1024 * 1024 }));
  const extensions = repo.child(101).children(1).map(entry => {
    const assets = entry.child(3);
    const contentWarning = [null, 'safe', 'mixed', 'nsfw'][entry.number(7)];
    const pkg = entry.text(2);
    if (!pkg || !contentWarning) throw Error('Missing package or invalid content warning');
    return {
      name: entry.text(1), pkg, lang: pkg.split('.').at(-2),
      apkUrl: assets.text(1), iconUrl: assets.text(2), jarUrl: assets.text(501),
      libVersion: entry.text(4), versionCode: entry.number(5), version: entry.text(6),
      contentWarning, nsfw: contentWarning === 'nsfw',
      sources: entry.children(8).map(source => ({
        id: source.id(1), name: source.text(2), lang: source.text(3), baseUrl: source.text(4),
      })),
    };
  });
  if (!extensions.length) throw Error('Empty extension index');
  const links = repo.child(4);
  return {
    name: repo.text(1), shortName: repo.text(2), fingerprint: repo.text(3),
    website: links.text(1), discord: links.text(2), iconUrl: repo.text(5), extensions,
  };
}
