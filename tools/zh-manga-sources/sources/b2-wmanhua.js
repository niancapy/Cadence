export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.wmanhua",
  "name": "W漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.wmanhua.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ]
};

export { install } from './b2-dingmanhua.js';
