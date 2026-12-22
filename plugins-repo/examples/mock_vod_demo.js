globalThis.manifest = {
  id: "mock_vod_demo",
  name: "公开测试流联调源",
  version: "1.0.0",
  type: "video",
  author: "duosync"
};

const DEMO_ITEMS = [
  {
    mediaId: "bbb_demo",
    title: "Big Buck Bunny (全模式测试片)",
    cover: "https://peach.blender.org/wp-content/uploads/title_anouncement.jpg",
    remark: "1080P HLS",
    desc: "支持单人直接观看、半途热升级拉人进双人私密房或好友多人放映厅。",
    url: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
    format: "hls"
  },
  {
    mediaId: "sintel_demo",
    title: "Sintel (开源奇幻短片)",
    cover: "https://durian.blender.org/wp-content/uploads/2010/05/sintel_poster.jpg",
    remark: "HLS 多码率",
    desc: "用于测试切集同步、双人断点续看与多人基准追帧。",
    url: "https://bitdash-a.akamaihd.net/content/sintel/hls/playlist.m3u8",
    format: "hls"
  }
];

globalThis.search = async function(keyword, page = 1) {
  if (!keyword) return DEMO_ITEMS;
  return DEMO_ITEMS.filter(item =>
    item.title.toLowerCase().includes(keyword.toLowerCase())
  );
};

globalThis.getDetail = async function(mediaId) {
  const found = DEMO_ITEMS.find(x => x.mediaId === mediaId) || DEMO_ITEMS[0];
  return {
    title: found.title,
    cover: found.cover,
    desc: found.desc,
    lines: [
      {
        name: "Mux/Akamai 测试线路",
        episodes: [{ epId: found.mediaId + "_ep1", title: "正片全集" }]
      }
    ]
  };
};

globalThis.getPlayUrl = async function(epId) {
  const found = DEMO_ITEMS.find(x => epId.startsWith(x.mediaId)) || DEMO_ITEMS[0];
  return {
    url: found.url,
    format: found.format,
    headers: { "User-Agent": "Mozilla/5.0 (DuoSync AllModes Client)" }
  };
};
