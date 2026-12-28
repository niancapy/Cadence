export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh-hant.noyacg",
  "name": "NoyAcg",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh-Hant",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://api.noyteam.online",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "mirrors": [
    "https://api.noymanga.com",
    "https://api.noy.asia"
  ],
  "preferences": [
    {
      "key": "user",
      "label": "账号",
      "type": "text"
    },
    {
      "key": "password",
      "label": "密码",
      "type": "secret"
    }
  ]
};

export { install } from './b2-bilibilimanga.js';
