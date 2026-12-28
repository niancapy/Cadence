export const manifest = {
  "schemaVersion": 2,
  "description": "匿名设备注册需要官方签名授权与公钥。",
  "id": "kei.zh.manhuaren",
  "name": "漫画人",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://mangaapi.manhuaren.com",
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
      "key": "publicKey",
      "label": "官方注册公钥（Base64）",
      "type": "text"
    }
  ]
};

export { install } from './b2-manmanapp.js';
