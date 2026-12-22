# QuickJS 插件 SDK

> **读取时机**：更改插件导出、宿主能力、仓库订阅或媒体坐标时
> **适用路径**：`client/lib/core/plugin/**, plugins-repo/**`

## 宿主与沙箱
[JsPluginRuntime](../../../client/lib/core/plugin/js_plugin_runtime.dart) 加载单文件脚本，禁用内置 XHR，经 `cadence_host` 向 `globalThis.sdk` 注入异步能力。插件只负责本地媒体解析，房间与成员由[同步会话](player-sync-client.md)管理。

| 能力 | 接口与结果 |
| --- | --- |
| HTTP | `sdk.http.request` 接受 `url`、`method`、`headers`、`query`、`body`，返回 `status`、`body`、`headers`。`get(url, headers)`、`post(url, body, headers)` 为简写。 |
| HTML | `sdk.html.xpath(html, expr)` 返回匹配的属性字符串列表。 |
| 编码与摘要 | `sdk.crypto.md5(text)`、`base64Encode(text)`、`base64Decode(text)`。 |
| 本地存储 | `sdk.storage.get(key)`、`set(key, value)` 读写字符串，加载清单后按 `manifest.id` 隔离。 |

## 视频插件导出
[索引](../../../plugins-repo/index.json)中的 `script_url` 相对索引地址解析。脚本在 `globalThis` 上声明 `manifest`（`id`、`name`、`version`、`type`），一期类型为 `video`，后续扩展 `audio`、`comic`、`novel`。异步函数与 [Dart 模型](../../../client/lib/core/plugin/plugin_models.dart) 对齐。

| 函数 | 结果 |
| --- | --- |
| `search(keyword, page = 1)` | 条目列表，每项含 `mediaId`、`title`、`cover`、`remark`。 |
| `getDetail(mediaId)` | `title`、`cover`、`desc` 和 `lines`。每条线路含 `name` 和 `episodes`，每集有稳定的 `epId` 与 `title`。 |
| `getPlayUrl(epId)` | `url`、`format`、`headers`。只交给本机播放器，原样传递 `Referer`、`User-Agent` 等请求头。 |

## 逻辑坐标与缺源对齐
- 独看按搜索、详情、选集、解析顺序执行。共看时 `LOAD_MEDIA` 只传 `plugin_id`、`repo_url`、`media_id`、`line_index`、`ep_id`、`title`、`start_position_ms`。两端模型另有展示字段 `episode_title`，是否纳入正式契约待确认。
- 各端按仓库和插件 ID 查找脚本。缺源时从受信仓库安装，核对清单后本地取流。安装失败、ID 不符或解析失败时不得发送 `CLIENT_READY`。
- [演示源](../../../plugins-repo/examples/mock_vod_demo.js)依赖公网，首页与观看页的示例集 ID 尚需与脚本统一。[MacCMS 模板](../../../plugins-repo/templates/maccms_v10_template.js)使用占位域名，当前把直链当作 `epId`，接入共看前必须改用逻辑 ID。[应用入口](../../../client/lib/main.dart)仍返回固定示例流，订阅与缺源对齐待接入。
