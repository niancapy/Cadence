export const manifest = {
  "schemaVersion": 2,
  "description": "仅解析公开结构化数据。动态脚本请使用内置浏览器，付费章节锁定。",
  "id": "kei.zh-hans.tencentcomics",
  "name": "腾讯动漫",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh-Hans",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://m.ac.qq.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ]
};

export { install } from './b2-dingmanhua.js';
