export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.hanabimanga",
  "name": "花火漫画",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://uhkvqrxmcapgtpspglrp.moedot.net",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "ticketKey",
      "label": "官方授权的票据密钥（十六进制）",
      "type": "secret"
    },
    {
      "key": "apiKey",
      "label": "官方 API 授权",
      "type": "secret"
    },
    {
      "key": "accessToken",
      "label": "访问凭证",
      "type": "secret"
    }
  ],
  "description": "仅支持官方已授权的 Web 阅读接口。"
};

export { install } from './b2-bilibilimanga.js';
