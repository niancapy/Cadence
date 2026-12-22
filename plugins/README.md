# 漫画插件 SDK

漫画源使用独立的 [comic-index.json](repo/comic-index.json)。显式订阅 HTTPS 索引时，`script_url` 相对该索引解析，脚本与索引同源。脚本的 `globalThis.manifest` 须与登记的 `id`、`name`、`version`、`type: "comic"` 一致。插件使用现有 [QuickJS 宿主能力](../docs/architecture/subsystems/plugin-sdk.md)。

| globalThis 异步函数 | 返回值 |
| --- | --- |
| `search(keyword, page = 1)` | `[{ mediaId, title, cover, remark }]`，无匹配返回空数组。 |
| `getDetail(comicId)` | `{ title, cover, desc, chapters: [{ chapter_id, title, index, updated_at_ms? }] }`。时间为 Unix 毫秒整数，未知时省略。 |
| `getChapterPages(comicId, chapterId)` | `{ pages: [{ index, url, httpHeaders, width?, height? }] }`。宿主也支持仅声明一个参数的 `getChapterPages(chapterId)`。 |

书与话使用逻辑 ID，话 ID 在插件内唯一。目录和页表非空，按下标从 0 连续排列。找不到书或话时抛出错误。每页可单独提供字符串请求头映射 `httpHeaders`，也接受 `headers`，二者只填一个。宽高为正整数。图片用 HTTP(S) 地址，封面、页表、图片和头仅供本机使用。房间与历史按仓库、插件、书和话的逻辑坐标定位。

[离线演示源](repo/examples/mock_comic_demo.js) 使用内嵌 PNG 与空请求头。调用 `PluginRepositoryService.importComicDemo()` 将内置脚本导入本机，其他本地漫画脚本使用 `importLocalComicPlugin`。撤订、移除或禁用后，复用阅读页前调用 `checkComicAuthorization` 复核授权。用 `searchComicsAcrossEnabledPlugins` 聚合检索并读取 `items` 和 `failures`。单个源使用 `searchComics`、`getComicDetail` 和 `resolveComicChapterPages`。

在根目录执行 `node --test plugins/test/comic.test.js`。修改样例时同步更新 [内置脚本](../client/lib/core/plugin/comic_demo.dart) 的原始字符串，契约测试会校验两份脚本一致。
