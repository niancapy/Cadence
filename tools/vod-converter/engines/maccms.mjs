import { compileVideoSite } from './runtime.mjs';

// Only MacCMS scalar fields and playback lines are consumed. DTDs are unsupported.
export function parseMacCmsXml(xml) {
  const data = { class: [], list: [] };
  const fields = {
    id: 'vod_id', tid: 'type_id', type: 'type_name', name: 'vod_name', pic: 'vod_pic',
    year: 'vod_year', area: 'vod_area', actor: 'vod_actor', director: 'vod_director',
    note: 'vod_remarks', des: 'vod_content', class: 'vod_class',
  };
  const entities = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
  const decode = text => text.replace(/&(amp|lt|gt|quot|apos|nbsp|#\d{1,7}|#[xX][\da-fA-F]{1,6});/g, (_, key) => {
    if (key[0] !== '#') return entities[key];
    const code = key[1].toLowerCase() === 'x' ? parseInt(key.slice(2), 16) : Number(key.slice(1));
    return code <= 0x10ffff ? String.fromCodePoint(code) : '\ufffd';
  });
  const stack = [];
  let video;
  let value = '';
  const tagName = /([a-zA-Z_:][\w.:-]*)/y;
  const attribute = /\s+([a-zA-Z_:][\w.:-]*)\s*=\s*(?:"([^"<]*)"|'([^'<]*)')/y;
  const tagEnd = /\s*(\/?)>/y;
  let pos = 0;
  function take(delimiter) {
    const end = xml.indexOf(delimiter, pos);
    if (end < 0) throw Error('Invalid XML');
    const chunk = xml.slice(pos, end);
    pos = end + delimiter.length;
    return chunk;
  }
  while (pos < xml.length) {
    if (xml[pos] !== '<') {
      if (!stack.length && /\s/.test(xml[pos])) {
        pos++;
        continue;
      }
      value += decode(take('<'));
      pos--;
      continue;
    }
    if (xml.startsWith('<![CDATA[', pos)) {
      pos += 9;
      value += take(']]>');
      continue;
    }
    if (xml.startsWith('<!--', pos)) {
      pos += 4;
      const comment = take('-->');
      if (comment.includes('--') || comment.endsWith('-')) throw Error('Invalid XML');
      continue;
    }
    if (xml.startsWith('<?', pos)) {
      pos += 2;
      if (!/^[a-zA-Z_:][\w.:-]*(?:\s|$)/.test(take('?>'))) throw Error('Invalid XML');
      continue;
    }
    pos++;
    if (xml[pos] === '/') {
      pos++;
      const key = take('>').trimEnd();
      const frame = stack.pop();
      if (frame?.key !== key) throw Error('Invalid XML');
      const { attr } = frame;
      const text = value.trim();
      value = frame.parentText;
      if (key === 'ty') data.class.push({ type_id: attr, type_name: text });
      if (key === 'video') {
        data.list.push(video);
        video = undefined;
      } else if (video && key === 'dd') {
        video.lines.push({ name: attr, urls: text });
      } else if (video && Object.hasOwn(fields, key)) {
        video[fields[key]] = text;
      }
    } else {
      tagName.lastIndex = pos;
      const key = tagName.exec(xml)?.[1];
      if (!key) throw Error('Invalid XML');
      pos = tagName.lastIndex;
      const attributes = Object.create(null);
      while (true) {
        attribute.lastIndex = pos;
        const match = attribute.exec(xml);
        if (!match) break;
        if (Object.hasOwn(attributes, match[1])) throw Error('Invalid XML');
        attributes[match[1]] = decode(match[2] ?? match[3]);
        pos = attribute.lastIndex;
      }
      tagEnd.lastIndex = pos;
      const end = tagEnd.exec(xml);
      if (!end) throw Error('Invalid XML');
      pos = tagEnd.lastIndex;
      if (end[1]) continue;
      const attr = key === 'ty' ? attributes.id : attributes.flag;
      stack.push({ key, attr, parentText: value });
      value = '';
      if (key === 'list') data.pagecount = attributes.pagecount;
      if (key === 'video') video = { lines: [] };
    }
  }
  if (stack.length) throw Error('Invalid XML');
  return data;
}

async function macCms(request, { type, engine }, { page, keyword, id }, parseXml) {
  if (engine === 'appysv2') {
    let response;
    if (id) response = await request({ id }, 'video_detail');
    else if (keyword) response = await request({ text: keyword, pg: page }, 'search');
    else response = await request({ pg: page, tid: 0 });
    const data = response.data ?? response;
    if (Array.isArray(data)) return { list: data, pagecount: response.pagecount };
    if (id && data.vod_id != null) return { list: [data] };
    return data;
  }
  const ac = type === 0 ? 'videolist' : 'detail';
  const query = id ? { ac, ids: id } : { ac, pg: page };
  if (keyword) query.wd = keyword;
  const body = await request(query);
  return type === 0 ? parseXml(body) : body;
}

export function compileMacCmsSite(site, options = {}) {
  const type = Number(site.type);
  if (type !== 0 && type !== 1) return { status: 'blocked', reason: 'unsupported_type' };
  const tier = site.engine === 'appysv2' ? 'appysv2' : type === 0 ? 'maccms-xml' : 'maccms-json';
  return compileVideoSite(site, options, tier, macCms, type === 0 ? parseMacCmsXml : null);
}
