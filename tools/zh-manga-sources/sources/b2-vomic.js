export const manifest = {
  "schemaVersion": 2,
  "description": "需要官方签名授权。",
  "id": "kei.zh.vomic",
  "name": "vomic",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "safe",
  "baseUrl": "https://vomicmh.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "salt",
      "label": "官方签名授权",
      "type": "secret"
    },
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

export { install } from './b2-manmanapp.js';
