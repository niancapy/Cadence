export const manifest = {
  "schemaVersion": 2,
  "description": "仅支持免费章节，阅读图片需要官方授权。",
  "id": "kei.zh.mojoin",
  "name": "MOJOIN",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://mojoin.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "readingKey",
      "label": "官方阅读授权",
      "type": "secret"
    }
  ]
};

export { install } from './b2-bilibilimanga.js';
