export const manifest = {
  "schemaVersion": 2,
  "id": "kei.zh.mycomic",
  "name": "MyComic",
  "mediaType": "comic",
  "version": "2.1.0",
  "lang": "zh",
  "nsfw": false,
  "contentWarning": "mixed",
  "baseUrl": "https://mycomic.com",
  "capabilities": [
    "popular",
    "search",
    "detail",
    "pages"
  ],
  "preferences": [
    {
      "key": "language",
      "label": "首选语言",
      "type": "select",
      "options": [
        {
          "value": "tw",
          "label": "繁體中文"
        },
        {
          "value": "cn",
          "label": "简体中文"
        }
      ],
      "defaultValue": "tw"
    }
  ]
};

export { install } from './b2-dingmanhua.js';
