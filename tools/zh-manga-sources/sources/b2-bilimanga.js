export const manifest = {
  "schemaVersion": 2,
  "description": "遇到验证码或需要脚本排版的章节，请使用内置浏览器。",
  "id": "kei.zh.bilimanga",
  "name": "嗶哩漫畫",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://www.bilimanga.net",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "rateLimit": {
    "permits": 10,
    "periodMs": 15000,
    "hosts": {
      "www.bilimanga.net": {
        "permits": 10,
        "periodMs": 10000
      }
    }
  },
  "preferences": [
    {
      "key": "ranking",
      "label": "人气排行",
      "type": "select",
      "options": [
        {
          "value": "weekvisit",
          "label": "周榜"
        },
        {
          "value": "monthvisit",
          "label": "月榜"
        }
      ],
      "defaultValue": "weekvisit"
    }
  ]
};

export { install } from './b2-dingmanhua.js';
