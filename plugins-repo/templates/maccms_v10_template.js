const BASE_API_URL = "https://example-vod-site.com/api.php/provide/vod/";
const REFERER_URL = "https://example-vod-site.com/";
const DEFAULT_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36";

globalThis.manifest = {
  id: "maccms_v10_template",
  name: "MacCMS V10 通用模板源",
  version: "2.0.0",
  type: "video",
  author: "cadence"
};

async function requestList(query) {
  const resp = await sdk.http.request({
    url: BASE_API_URL,
    method: "GET",
    query: { ac: "detail", ...query },
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  });
  if (resp.status < 200 || resp.status >= 300) throw new Error("MacCMS HTTP " + resp.status);
  const data = JSON.parse(resp.body);
  if (!Array.isArray(data.list)) throw new Error("Invalid MacCMS list");
  return data.list;
}

globalThis.search = async function(keyword, page = 1) {
  const items = await requestList({ wd: keyword, pg: String(page) });
  return items.map(item => ({
    mediaId: String(item.vod_id),
    title: item.vod_name || "",
    cover: item.vod_pic || "",
    remark: item.vod_remarks || ""
  }));
};

async function fetchVod(mediaId) {
  if (!/^\d+$/.test(mediaId)) throw new Error("Invalid media ID");
  const items = await requestList({ ids: String(mediaId) });
  const vod = items.find(item => String(item.vod_id) === String(mediaId));
  if (!vod) throw new Error("Media not found");
  return vod;
}

function parseEpisode(segment) {
  const split = /^https?:\/\//i.test(segment) ? -1 : segment.indexOf("$");
  const url = segment.slice(split + 1);
  const match = /^https?:\/\/[^\s?#]+\.(mp4|m3u8)(?:[?#].*)?$/i.exec(url);
  if (!match) return null;
  return {
    title: split > 0 ? segment.slice(0, split) : "正片",
    url,
    format: match[1].toLowerCase() === "mp4" ? "mp4" : "hls"
  };
}

globalThis.getDetail = async function(mediaId) {
  const vod = await fetchVod(mediaId);
  const fromNames = String(vod.vod_play_from || "默认").split("$$$");
  const urlGroups = String(vod.vod_play_url || "").split("$$$");

  const lines = urlGroups.map((groupStr, idx) => {
    const episodes = [];
    groupStr.split("#").forEach((segment, index) => {
      const episode = parseEpisode(segment);
      if (episode) episodes.push({ epId: [vod.vod_id, idx, index].join(":"), title: episode.title });
    });

    return { name: fromNames[idx] || ("线路" + (idx + 1)), episodes };
  }).filter(line => line.episodes.length > 0);

  return {
    title: vod.vod_name || "",
    cover: vod.vod_pic || "",
    desc: String(vod.vod_content || "").replace(/<[^>]+>/g, "").trim(),
    lines
  };
};

globalThis.getPlayUrl = async function(epId) {
  if (!/^\d+:\d+:\d+$/.test(epId)) throw new Error("Invalid episode ID");
  const [mediaId, line, index] = epId.split(":");
  const vod = await fetchVod(mediaId);
  const group = String(vod.vod_play_url || "").split("$$$")[line];
  const episode = parseEpisode((group || "").split("#")[index] || "");
  if (!episode) throw new Error("Episode not found");
  return {
    url: episode.url,
    format: episode.format,
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  };
};
