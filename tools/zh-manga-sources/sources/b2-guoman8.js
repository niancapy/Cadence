export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.guoman8",
  "name": "国漫吧",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.guoman8.cc",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "rateLimit": {
    "permits": 2,
    "periodMs": 1000
  }
};

export { install } from './b2-dingmanhua.js';
