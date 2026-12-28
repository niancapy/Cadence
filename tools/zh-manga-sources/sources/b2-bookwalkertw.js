export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh-hant.bookwalkertw",
  "name": "BookWalker Taiwan",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh-Hant",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.bookwalker.com.tw",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "rateLimit": {
    "permits": 15,
    "periodMs": 60000
  },
  "description": "仅公开目录与试阅信息，请在官方站点阅读。"
};

export { install } from './b2-dingmanhua.js';
