export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.mhkami.yeman",
  "name": "野蛮漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://yemancomic.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages",
    "lazyPages"
  ]
};

export { install } from './b2-mhkami.js';
