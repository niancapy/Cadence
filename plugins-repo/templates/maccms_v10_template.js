const BASE_API_URL = "https://example-vod-site.com/api.php/provide/vod/";
const REFERER_URL = "https://example-vod-site.com/";
const DEFAULT_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36";

globalThis.manifest = {
  id: "maccms_v10_template",
  name: "MacCMS V10 通用模板源",
  version: "1.0.0",
  type: "video",
  author: "cadence"
};

globalThis.search = async function(keyword, page = 1) {
  const resp = await sdk.http.request({
    url: BASE_API_URL,
    method: "GET",
    query: { ac: "detail", wd: keyword, pg: String(page) },
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  });
  const data = JSON.parse(resp.body);
  return (data.list || []).map(item => ({
    mediaId: String(item.vod_id),
    title: item.vod_name || "",
    cover: item.vod_pic || "",
    remark: item.vod_remarks || ""
  }));
};

globalThis.getDetail = async function(mediaId) {
  const resp = await sdk.http.request({
    url: BASE_API_URL,
    method: "GET",
    query: { ac: "detail", ids: String(mediaId) },
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  });
  const data = JSON.parse(resp.body);
  const vod = (data.list || [])[0];
  if (!vod) throw new Error("Media not found: " + mediaId);

  const fromNames = String(vod.vod_play_from || "默认").split("$$$");
  const urlGroups = String(vod.vod_play_url || "").split("$$$");

  const lines = urlGroups.map((groupStr, idx) => {
    const episodes = groupStr
      .split("#")
      .filter(Boolean)
      .map(seg => {
        const parts = seg.split("$");
        const epTitle = parts.length > 1 ? parts[0] : "正片";
        const rawPlayUrl = parts.length > 1 ? parts.slice(1).join("$") : parts[0];
        return { epId: rawPlayUrl, title: epTitle };
      })
      .filter(ep => ep.epId.includes(".m3u8") || ep.epId.includes(".mp4"));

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
  const isMp4 = epId.toLowerCase().includes(".mp4");
  return {
    url: epId,
    format: isMp4 ? "mp4" : "hls",
    headers: { "User-Agent": DEFAULT_UA, "Referer": REFERER_URL }
  };
};
