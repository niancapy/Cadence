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
  const decode = text => text.replace(/&(amp|lt|gt|quot|apos|nbsp|#\d{1,7}|#x[\da-fA-F]{1,6});/g, (_, key) => {
    if (key[0] !== '#') return entities[key];
    const code = key[1] === 'x' ? parseInt(key.slice(2), 16) : Number(key.slice(1));
    return code <= 0x10ffff ? String.fromCodePoint(code) : '\ufffd';
  });
  const stack = [];
  let video;
  let value = '';
  let attr;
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
      take('-->');
      continue;
    }
    if (xml.startsWith('<?', pos)) {
      take('?>');
      continue;
    }
    pos++;
    const tag = take('>').trim();
    if (tag.startsWith('!')) throw Error('Invalid XML');
    if (tag.startsWith('/')) {
      const key = tag.slice(1);
      if (stack.pop() !== key) throw Error('Invalid XML');
      const text = value.trim();
      if (key === 'ty') data.class.push({ type_id: attr, type_name: text });
      if (key === 'video') {
        data.list.push(video);
        video = undefined;
      } else if (video && key === 'dd') {
        video.lines.push({ name: attr, urls: text });
      } else if (video && Object.hasOwn(fields, key)) {
        video[fields[key]] = text;
      }
    } else if (!tag.endsWith('/')) {
      const key = tag.split(/\s/, 1)[0];
      stack.push(key);
      const attributes = Object.create(null);
      for (const match of tag.matchAll(/\s(id|flag|pagecount)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) {
        attributes[match[1]] = decode(match[2] ?? match[3]);
      }
      if (key === 'list') data.pagecount = attributes.pagecount;
      if (key === 'video') video = { lines: [] };
      attr = key === 'ty' ? attributes.id : attributes.flag;
    }
    value = '';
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
