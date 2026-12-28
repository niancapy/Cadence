export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh-hant.renta",
  "name": "Renta!",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh-Hant",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://tw.myrenta.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "showLocked",
      "label": "显示锁章",
      "type": "switch"
    }
  ]
};

export { install } from './b2-bilibilimanga.js';
