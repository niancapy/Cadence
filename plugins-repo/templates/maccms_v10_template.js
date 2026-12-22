const BASE_API_URL = "https://example-vod-site.com/api.php/provide/vod/";
const REFERER_URL = "https://example-vod-site.com/";
const DEFAULT_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36";

globalThis.manifest = {
  id: "maccms_v10_template",
  name: "MacCMS V10 通用模板源",
  version: "2.1.0",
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
  const data = JSON.parse(resp.body.trim());
  if (data?.code === 0 || data?.code === "0") throw new Error("MacCMS API error");
  if (!Array.isArray(data?.list)) throw new Error("Invalid MacCMS list");
  return data.list.filter(item => /^\d+$/.test(mediaIdOf(item)));
}

function mediaIdOf(item) {
  return String(item?.vod_id ?? "").trim();
}

const entities = { amp: "&", nbsp: " ", quot: '"', apos: "'", lt: "<", gt: ">" };

function decode(value) {
  return String(value ?? "").replace(/&(amp|nbsp|quot|apos|lt|gt|#\d+|#x[\da-f]+);/gi, (raw, key) => {
    if (key[0] !== "#") return entities[key.toLowerCase()];
    const point = Number(key.slice(1).replace(/^x/i, "0x"));
    return point <= 0x10ffff ? String.fromCodePoint(point) : raw;
  }).trim();
}

function text(value) {
  return decode(value).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
}

globalThis.search = async function(keyword, page = 1) {
  const items = await requestList({ wd: keyword, pg: String(page) });
  return items.map(item => ({
    mediaId: mediaIdOf(item),
    title: text(item.vod_name),
    cover: decode(item.vod_pic),
    remark: text(item.vod_remarks)
  }));
};

async function fetchVod(mediaId) {
  if (!/^\d+$/.test(mediaId)) throw new Error("Invalid media ID");
  const items = await requestList({ ids: String(mediaId) });
  const vod = items.find(item => mediaIdOf(item) === String(mediaId));
  if (!vod) throw new Error("Media not found");
  return vod;
}

function parseEpisode(segment) {
  segment = segment.trim();
  const split = /^https?:\/\//i.test(segment) ? -1 : segment.indexOf("$");
  const url = decode(segment.slice(split + 1));
  const match = /^https?:\/\/[^\s/?#@]+\/[^\s?#]*\.(mp4|m3u8)(?:[?#]\S*)?$/i.exec(url);
  if (!match) return null;
  return {
    title: text(segment.slice(0, split < 0 ? 0 : split)) || "正片",
    url,
    format: match[1].toLowerCase() === "mp4" ? "mp4" : "hls"
  };
}

function episodeGroups(vod) {
  // Numeric HTML entities contain a # that belongs to the field.
  return String(vod.vod_play_url || "").split("$$$").map(group => group.split(/(?<!&)#/));
}

globalThis.getDetail = async function(mediaId) {
  const vod = await fetchVod(mediaId);
  const fromNames = String(vod.vod_play_from || "默认").split("$$$");
  const lines = episodeGroups(vod).map((segments, idx) => {
    const episodes = [];
    segments.forEach((segment, index) => {
      const episode = parseEpisode(segment);
      if (episode) episodes.push({ epId: [mediaId, idx, index].join(":"), title: episode.title });
    });

    return { name: text(fromNames[idx]) || ("线路" + (idx + 1)), episodes };
  }).filter(line => line.episodes.length > 0);

  return {
    title: text(vod.vod_name),
    cover: decode(vod.vod_pic),
    desc: text(vod.vod_content),
    lines
  };
};

globalThis.getPlayUrl = async function(epId) {
  if (typeof epId !== "string" || !/^\d+:\d+:\d+$/.test(epId)) throw new Error("Invalid episode ID");
  const [mediaId, line, index] = epId.split(":");
  const vod = await fetchVod(mediaId);
  const episode = parseEpisode(episodeGroups(vod)[line]?.[index] || "");
  if (!episode) throw new Error("Episode not found");
  return {
    url: episode.url,
    format: episode.format,
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  };
};
