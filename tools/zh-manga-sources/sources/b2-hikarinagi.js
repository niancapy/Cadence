export const manifest = {
  "schemaVersion": 2,
  "description": "页面请求需要配置本地随机种子。受限章节需官方授权。",
  "id": "kei.zh.hikarinagi",
  "name": "Hikarinagi",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.hikarinagi.org",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "readerSeed",
      "label": "本地随机种子（64 位随机十六进制）",
      "type": "secret"
    }
  ]
};

export { install } from './b2-bilibilimanga.js';
