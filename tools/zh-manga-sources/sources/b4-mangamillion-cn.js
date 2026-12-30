export const manifest = {
  schemaVersion: 2, mediaType: 'comic', name: 'Manga Million', version: '2.0.0',
  id: 'kei.zh-cn.mangamillion.1593100200301948195', lang: 'zh-CN',
  upstreamPackage: 'eu.kanade.tachiyomi.extension.all.mangamillion', sourceId: '1593100200301948195',
  baseUrl: 'https://mangamillion.shueisha.co.jp', nsfw: false, contentWarning: 'safe',
  capabilities: ['popular', 'latest', 'search', 'detail', 'pages'],
};

export function install() {
  const { lang } = globalThis.manifest;
  const api = 'https://api.mangamillion.shueisha.co.jp/api/';
  const service = '?service_language=' + (lang === 'zh-CN' ? lang : 'en');
  const headers = { 'Accept-Language': 'de-DE,de;q=0.9,en-US;q=0.8,en;q=0.7' };
  function invalid() { throw cadence.error('parseError'); }

  function base64(body) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const size = body.length;
    if (size % 4) invalid();
    const end = size - (body.endsWith('==') ? 2 : body.endsWith('=') ? 1 : 0);
    const bytes = new Uint8Array(Math.floor(end * 6 / 8));
    let value = 0, bits = 0, pos = 0;
    for (let i = 0; i < end; i++) {
      const digit = alphabet.indexOf(body[i]);
      if (digit < 0) invalid();
      value = (value << 6) | digit;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes[pos++] = value >>> bits;
      }
    }
    if (value & ((1 << bits) - 1)) invalid();
    return bytes;
  }

  function utf8(bytes) {
    let encoded = '';
    for (const b of bytes) encoded += '%' + b.toString(16).padStart(2, '0');
    try { return decodeURIComponent(encoded); }
    catch (error) {
      if (error instanceof URIError) invalid();
      throw error;
    }
  }

  // Only descend into declared messages. Other length-delimited fields are opaque.
  function decode(body, field, schema) {
    const bytes = base64(body);
    let pos = 0;
    function varint(end) {
      let value = 0n;
      for (let shift = 0n; shift <= 63n; shift += 7n) {
        if (pos >= end) invalid();
        const b = bytes[pos++];
        if (shift === 63n && b > 1) invalid();
        value |= BigInt(b & 127) << shift;
        if (b < 128) return value;
      }
    }
    function read(end, fields, depth, group = 0) {
      if (depth > 8) invalid();
      const result = {};
      while (pos < end) {
        const tag = Number(varint(end));
        if (tag < 8 || tag > 0xffffffff) invalid();
        const id = tag >>> 3, wire = tag & 7;
        const type = fields[id];
        if (wire === 4) {
          if (id !== group) invalid();
          return;
        }
        if (type && wire !== (type === 'int' ? 0 : 2)) invalid();
        let value;
        if (wire === 0) value = varint(end);
        else if (wire === 1 || wire === 5) {
          pos += wire === 1 ? 8 : 4;
          if (pos > end) invalid();
        } else if (wire === 2) {
          const length = Number(varint(end));
          const limit = pos + length;
          if (limit > end) invalid();
          if (type === 'str') value = utf8(bytes.subarray(pos, limit));
          else if (type) value = read(limit, type, depth + 1);
          pos = limit;
        } else if (wire === 3) read(end, {}, depth + 1, id);
        else invalid(); // Reserved wire types have no defined length.
        if (type) {
          if (!result[id]) result[id] = [];
          result[id].push(value);
        }
      }
      if (group) invalid();
      return result;
    }
    return read(bytes.length, { [field]: schema }, 0)[field]?.[0] ?? invalid();
  }

  function checked(response) {
    if (response.status !== 200) throw cadence.error('networkError', String(response.status));
    return response.body;
  }
  async function register() {
    const response = await cadence.http.postBytes(api + 'register' + service, '', { headers });
    const token = decode(checked(response), 170, { 1: 'str' })[1]?.[0] || invalid();
    await cadence.storage.set('accessToken', token);
    return token;
  }
  async function request(path, query, field, schema) {
    const url = api + path + service + '&avif_enable=true' + query;
    const get = token => cadence.http.getBytes(url, { headers: { ...headers, 'Access-Token': token } });
    let response = await get(await cadence.storage.get('accessToken') || await register());
    if (response.status === 403) response = await get(await register());
    return decode(checked(response), field, schema);
  }

  async function list(page, sort, query = '') {
    if (page > 1) return { items: [], hasNextPage: false };
    const fields = { 1: { 1: { 1: 'int', 2: 'str', 3: 'str', 7: 'int', 9: 'int' }, 2: 'str' } };
    const data = sort ? await request('manga_list', '', 22, fields) :
      await request('search', '&translated_language=' + lang + '&text=' + encodeURIComponent(query), 20, fields);
    const series = (data[1] || []).filter(row => row[2]?.includes(lang)).map(row => row[1]?.[0] ?? invalid());
    if (sort) series.sort((a, b) => Number((b[sort]?.[0] ?? 0n) - (a[sort]?.[0] ?? 0n)));
    const items = series.map(row => ({
      mediaId: String(row[1]?.[0] ?? invalid()), cover: row[2]?.[0] || '', title: row[3]?.[0] || invalid(),
    }));
    return { items, hasNextPage: false };
  }
  globalThis.getPopular = async page => list(page, 7);
  globalThis.getLatest = async page => list(page, 9);
  globalThis.search = async (query, page) => list(page, null, query);
  globalThis.getDetail = async id => {
    const title = '&original_title_id=' + encodeURIComponent(id);
    const detail = await request('title_detail', title, 50, {
      1: { 1: 'str', 2: 'str', 3: 'str', 4: { 1: 'int', 2: 'str' }, 7: 'str' },
    });
    const book = detail[1]?.[0] ?? invalid();
    const groups = await request('chapter_list', title + '&translated_language=' + lang, 60,
      { 2: { 2: { 1: 'str', 2: 'str', 3: 'int' } } });
    const chapters = (groups[2] || []).flatMap(group => group[2] || []).filter(row => row[3]).reverse()
      .map((row, index) => ({ index, chapter_id: String(row[3][0]), title: row[2]?.[0] || row[1]?.[0] || invalid() }));
    if (!chapters.length) invalid();
    return { title: book[2]?.[0] || invalid(), cover: book[1]?.[0] || '', author: book[3]?.[0],
      tags: (book[4] || []).map(tag => tag[2]?.[0] || invalid()), desc: book[7]?.[0] || '', chapters };
  };
  globalThis.getChapterPages = async (_, id) => {
    const viewer = await request('viewer', '&translated_chapter_id=' + encodeURIComponent(id) + '&quality=middle',
      70, { 1: { 1: 'str' }, 7: 'str', 8: 'str' });
    const key = viewer[7]?.[0], iv = viewer[8]?.[0];
    if (!viewer[1]) invalid();
    const pages = viewer[1].map((row, index) => {
      const url = row[1]?.[0];
      if (!url || url.includes('#')) invalid();
      const page = { index, url, httpHeaders: {} };
      if (key && iv) page.imageTransform = {
        type: 'aesDecrypt', cipher: 'CBC', key, keyEncoding: 'hex', iv, ivEncoding: 'hex', padding: 'pkcs7',
      };
      return page;
    });
    return { pages };
  };
}
