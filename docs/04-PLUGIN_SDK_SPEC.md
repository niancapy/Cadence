# DuoSync 跨平台 QuickJS 插件 SDK 规范

## 一、 核心设计：插件层与房间模式彻底解耦

所有 `.js` 插件**只对 `LocalPlayerController` 负责**，插件代码无需感知当前是“单人独看”、“情侣双人”还是“好友多人”：
- 单人模式下：用户在本地搜片 -> `getDetail` -> `getPlayUrl` 直接播放。
- 双人/多人模式下：发起方广播 `{ plugin_id, repo_url, media_id, line_index, ep_id }` -> 房间内其他成员若本地未安装 `plugin_id`，自动从 `repo_url` 拉取该 `.js` 脚本安装 -> 各成员在本地各自执行 `getPlayUrl(ep_id)` 获取适合自己网络 IP 的流地址与防盗链 Headers。

## 二、 宿主注入 `globalThis.sdk` 接口

- `sdk.http.request({ url, method, headers, query, body })` / `get(url, headers)` / `post(url, body, headers)`
- `sdk.html.xpath(htmlString, xpathExpr)`
- `sdk.crypto.md5(text)` / `base64Encode(text)` / `base64Decode(text)`
- `sdk.storage.get(key)` / `set(key, value)`（按 `manifest.id` 自动隔离命名空间）

## 三、 一期影视插件导出函数（`type: "video"`）

```javascript
globalThis.manifest = {
  id: "demo_vod",
  name: "示例影视源",
  version: "1.0.0",
  type: "video" // 预留扩展: "audio" | "comic" | "novel"
};

globalThis.search = async function(keyword, page = 1) {
  return [{ mediaId: "1001", title: "示例剧集", cover: "https://...", remark: "更新至12集" }];
};

globalThis.getDetail = async function(mediaId) {
  return {
    title: "示例剧集",
    cover: "https://...",
    desc: "简介",
    lines: [{ name: "线路1", episodes: [{ epId: "1001_1", title: "第01集" }] }]
  };
};

globalThis.getPlayUrl = async function(epId) {
  return {
    url: "https://cdn.example.com/index.m3u8",
    format: "hls",
    headers: { "Referer": "https://www.example.com/", "User-Agent": "Mozilla/5.0 ..." }
  };
};
```
