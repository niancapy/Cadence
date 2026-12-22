globalThis.manifest = {
  id: "mock_vod_demo",
  name: "公开测试流联调源",
  version: "1.2.0",
  type: "video",
  author: "cadence"
};

const DEMO_ITEMS = [
  {
    mediaId: "bbb_demo",
    title: "Big Buck Bunny (全模式测试片)",
    cover: "https://video.blender.org/lazy-static/thumbnails/bf1f3fb5-b119-4f9f-9930-8e20e892b898.jpg",
    remark: "HLS / MP4 双线路",
    desc: "支持单人直接观看、半途热升级拉人进双人私密房或好友多人放映厅。",
    lines: [
      {
        name: "正片与预告",
        episodes: [
          { epId: "bbb_demo_ep1", title: "正片全集" },
          { epId: "bbb_hls_720p", title: "60 帧版 · 720P" },
          { epId: "bbb_hls_bonus", title: "预告片" }
        ]
      },
      {
        name: "备用 MP4 线路",
        episodes: [
          { epId: "bbb_backup_720p", title: "正片 · 720P" },
          { epId: "bbb_backup_480p", title: "60 帧版 · 480P" }
        ]
      }
    ]
  },
  {
    mediaId: "sintel_demo",
    title: "Sintel (开源奇幻短片)",
    cover: "https://video.blender.org/lazy-static/thumbnails/0eb052d0-fd51-43e6-aa33-ecdbf77a5d40.jpg",
    remark: "720P MP4",
    desc: "用于测试切集同步、双人断点续看与多人基准追帧。",
    lines: [{
      name: "Blender MP4 线路",
      episodes: [
        { epId: "sintel_demo_ep1", title: "正片全集" },
        { epId: "sintel_ep02", title: "制作花絮" }
      ]
    }]
  },
  {
    mediaId: "tos_demo",
    title: "Tears of Steel (钢铁之泪)",
    cover: "https://video.blender.org/lazy-static/thumbnails/8533ea43-4271-4a57-9694-e9d0b35e1aa1.jpg",
    remark: "720P MP4",
    desc: "Blender 实拍特效短片，用于测试跨剧目切换。",
    lines: [{
      name: "Blender MP4 线路",
      episodes: [{ epId: "tos_ep01", title: "正片全集" }]
    }]
  }
];

const STREAMS = new Map([
  ["bbb_demo_ep1", "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"],
  ["bbb_hls_720p", "https://video.blender.org/object-storage/web_videos/6402b77c-b61f-4a06-96ca-c8420a2becf4-720.mp4"],
  ["bbb_hls_bonus", "https://media.w3.org/2010/05/bunny/trailer.mp4"],
  ["bbb_backup_720p", "https://video.blender.org/object-storage/web_videos/bf1f3fb5-b119-4f9f-9930-8e20e892b898-720.mp4"],
  ["bbb_backup_480p", "https://video.blender.org/object-storage/web_videos/6402b77c-b61f-4a06-96ca-c8420a2becf4-480.mp4"],
  ["sintel_demo_ep1", "https://video.blender.org/object-storage/web_videos/0eb052d0-fd51-43e6-aa33-ecdbf77a5d40-720.mp4"],
  ["sintel_ep02", "https://video.blender.org/object-storage/web_videos/05c75b39-fec8-428f-b83c-0027ec36db80-720.mp4"],
  ["tos_ep01", "https://video.blender.org/object-storage/web_videos/8533ea43-4271-4a57-9694-e9d0b35e1aa1-720.mp4"]
]);

globalThis.search = async function(keyword, page = 1) {
  if (page !== 1) return [];
  return DEMO_ITEMS
    .filter(item => !keyword || item.title.toLowerCase().includes(keyword.toLowerCase()))
    .map(({ mediaId, title, cover, remark }) => ({ mediaId, title, cover, remark }));
};

globalThis.getDetail = async function(mediaId) {
  const found = DEMO_ITEMS.find(x => x.mediaId === mediaId);
  if (!found) throw new Error("Media not found");
  return {
    title: found.title,
    cover: found.cover,
    desc: found.desc,
    lines: found.lines
  };
};

globalThis.getPlayUrl = async function(epId) {
  const url = STREAMS.get(epId);
  if (!url) throw new Error("Episode not found");
  return {
    url,
    format: url.endsWith(".mp4") ? "mp4" : "hls",
    headers: { "User-Agent": "Mozilla/5.0 (Cadence Client)" }
  };
};
