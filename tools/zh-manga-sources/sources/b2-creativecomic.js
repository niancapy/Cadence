export const manifest = {
  "schemaVersion": 2,
  "description": "免费章节图片需官方授权。",
  "id": "kei.zh-hant.creativecomic",
  "name": "CCC追漫台",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh-Hant",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://www.creative-comic.tw",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages",
    "lazyPages"
  ],
  "preferences": [
    {
      "key": "accessToken",
      "label": "官方阅读凭证",
      "type": "secret"
    }
  ]
};

export { install } from './b2-bilibilimanga.js';
