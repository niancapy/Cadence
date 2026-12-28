export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.wnacg",
  "name": "紳士漫畫",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": true,
  "contentWarning": "nsfw",
  "baseUrl": "https://www.cloudwn.shop",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "mirrors": [
    "https://www.wnmanga.shop",
    "https://www.wnacg.buzz",
    "https://www.wnacg.site",
    "https://www.wn01.cfd",
    "https://www.wnacg.com"
  ],
  "rateLimit": {
    "permits": 50,
    "periodMs": 60000
  },
  "preferences": [
    {
      "key": "blocked",
      "label": "标题屏蔽词（逗号分隔）",
      "type": "text"
    }
  ]
};

export { install } from './b2-dingmanhua.js';
