export const manifest = {
  "schemaVersion": 2,
  "description": "仅解析结构化图像列表，动态脚本页面请在内置浏览器中阅读。",
  "id": "kei.zh.comicabc",
  "name": "無限動漫",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://www.8comic.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ]
};

export { install } from './b2-dingmanhua.js';
