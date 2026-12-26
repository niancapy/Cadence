import { compileVideoSite } from './runtime.mjs';

async function type4(request, config, { page, keyword, id, play, flag }) {
  if (play) {
    const result = await request({ play, flag });
    if (Number(result.parse ?? 0) !== 0 || Number(result.jx ?? 0) !== 0 || result.webview) {
      throw Error('Playback requires external parsing');
    }
    return result;
  }
  if (id) return request({ ids: id });
  const result = await request(keyword ? { wd: keyword, pg: page } : { pg: page });
  if (!keyword && page === 1 && !result.list?.length) throw Error('empty_or_push_only_type4');
  return result;
}

export function compileType4Site(site, options = {}) {
  if (Number(site.type) !== 4) return { status: 'blocked', reason: 'unsupported_type' };
  return compileVideoSite(site, options, 'type4', type4, null);
}
