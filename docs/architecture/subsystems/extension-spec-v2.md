---
title: 统一扩展规范（Extension Spec v2）
paths:
  - "client/lib/core/plugin/**"
  - "client/lib/features/plugins/**"
  - "plugins/**"
  - "plugins-repo/**"
  - "tools/keiyoushi-converter/**"
  - "shared/protocol/**"
---

# 统一扩展规范（Extension Spec v2）

> **读取时机**：修改 Spec v2 插件清单/索引、QuickJS `cadence.*` 宿主 SDK、按需懒安装仓库服务或 Keiyoushi 批量转换器前

本文档定义 **Cadence Extension Spec v2** 统一插件与扩展仓库规范，在 **100% 向后兼容现网 v1 视频与漫画插件**的前提下，统一多类型媒体扩展接口、升级 QuickJS 宿主运行库（`cadence.*`）、建立面向百/千级扩展仓库的**按需懒安装 + `sha256` 完整性校验**机制，并为 Keiyoushi/Mihon 生态的通用批量转换提供稳定落点。配套调研数据与三轨施工方案见[Spec v2 与 Keiyoushi 通用转换器施工计划](../../plans/2026-12-23-extension-spec-v2-and-keiyoushi-converter-plan.md)。

---

## 一、设计原则与 v1/v2 边界清理

1. **严守核心架构不变量与六条红线**（见[架构不变量](../invariants.md)、[漫画阅读与同步](comic-reader-sync.md)）：
   - **红线 1（Local-First）**：订阅索引、按需安装、搜索、热门/最新浏览、详情与取图/取流全部在本机完成，零强制账号与中转服依赖。
   - **红线 3（控制流与媒体流分离）**：插件只向房间与书架暴露**稳定逻辑 ID**（`plugin_id` / `media_id` / `chapter_id` / `ep_id`），**严禁**将图片直链、视频直链、网页 URL、签名参数或请求头写入同步消息、书签或日志。
   - **红线 6（本机解析与逐项请求头透传）**：每页漫画图与每条视频流各自返回独立的 `httpHeaders`，由本机加载器原样透传；禁止向跨源重定向泄漏私有请求头。
   - **Wave 4/5 授权与隔离红线**：仓库登记代次覆盖安装、更新、卸载、搜索、取页与缓存写入；脚本存储严格按宿主登记身份 `[repoUrl, pluginId]` 隔离，禁用、卸载或退订立即作废旧查询、旧页表与在途下载。
2. **100% 向后兼容现网 v1 契约**（见[QuickJS 插件 SDK](plugin-sdk.md)）：
   - 保留现有 v1 视频仓库入口 [plugins-repo/index.json](../../../plugins-repo/index.json) 与 v1 漫画演示仓库入口 [plugins/repo/comic-index.json](../../../plugins/repo/comic-index.json)，不改路径与结构，确保老客户端与全部现有 Node/Flutter 契约测试零破坏。
   - 现网 v1 插件（缺 `schemaVersion` 或 `schemaVersion: 1`、使用 `globalThis.sdk`、`type` 字段、`search` 直接返回数组、视频导出 `getPlayUrl(epId)`、漫画导出单参 `getChapterPages(chapterId)`）在新宿主中零改动直接运行。
3. **清理与统一旧仓库目录边界**：
   - `plugins-repo/`：定位为 **v1 视频官方演示与模板兼容仓**（冻结契约，仅维护演示源与兼容性测试）。
   - `plugins/repo/`：定位为 **v1 漫画离线演示兼容仓**（继续服务 `mock_comic_demo.js` 与现网联调）。
   - `shared/protocol/extension-index.v2.schema.json`（Track A 落地）：Spec v2 索引与清单的唯一正式 JSON Schema 真源。
   - `tools/keiyoushi-converter/`（Track B 落地）：通用批量转换器与精炼代表性夹具；批量生成的第三方站点插件与 `index.v2.json` 统一输出至独立可托管目录（默认 `dist/cadence-keiyoushi-repo/`，纳入 `.gitignore`，绝不把数百个第三方站点脚本硬塞进 Cadence 核心源码库污染 Git 历史）。

---

## 二、统一媒体类型与清单规范（Manifest v2）

### 2.1 媒体类型枚举（`mediaType`）

| 枚举值 | 状态 | 说明 |
| --- | --- | --- |
| `"video"` | 正式启用 | 影视/点播扩展，解析线路、剧集与视频流（HLS/MP4 等） |
| `"comic"` | 正式启用 | 漫画/图文扩展，解析章节列表与逐页图片流 |
| `"audio"` | 协议预留 | 音频/播客/听书扩展槽位（当前宿主解析器识别枚举并在执行前显式拒绝） |
| `"novel"` | 协议预留 | 轻小说/文本阅读扩展槽位（当前宿主解析器识别枚举并在执行前显式拒绝） |

### 2.2 统一清单字段（`globalThis.manifest` 与索引条目共用核心字段）

| 字段 | 类型 | 必填（v2） | 规范与校验 |
| --- | --- | --- | --- |
| `schemaVersion` | `integer` | 是（固定 `2`） | v1 缺省视为 `1`；未知版本直接拒绝加载。 |
| `id` | `string` | 是 | 全局/仓内唯一逻辑键，须同时满足 `^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$` 与 [protocol.v1.json](../../../shared/protocol/protocol.v1.json) 的 `ComicKey` / `LogicalID` 规则（禁空白、斜杠、查询串、URI 方案前缀及媒体后缀）。Keiyoushi 转换源统一规范为 `kei.<lang>.<slug>`（多源扩展为 `kei.<lang>.<slug>.<sourceSlug>`）。 |
| `name` | `string` | 是 | 非空展示名称，满足 `PlainText` 规则（禁止混入 URL/请求头/控制字符）。 |
| `mediaType` | `enum` | 是 | `"video" \| "comic"`（预留 `"audio" \| "novel"`）。v1 兼容别名 `type`；若同时出现 `mediaType` 与 `type`，两者必须相等，否则以 `FormatException` 拒绝。 |
| `version` | `string` | 是 | 点分数字版本 `^\d+(?:\.\d+)*$`（如 `"1.6.12"`），逐段数值比较用于升级判定。 |
| `lang` | `string` | 是 | BCP-47 / ISO-639 语言标识（如 `"zh"`、`"zh-Hans"`、`"zh-Hant"`、`"en"`、`"ja"`、`"ko"`、`"all"`）。v1 缺省归一化为 `"all"`。 |
| `nsfw` | `boolean` | 是 | 是否包含成人内容。可选附加 `contentWarning`: `"safe" \| "mixed" \| "nsfw"`（对应 Keiyoushi `index.pb` `f7` 枚举 `1/2/3`，其中 `nsfw` 对应 `nsfw: true`，`safe`/`mixed` 对应 `nsfw: false`）。v1 缺省 `false`。 |
| `baseUrl` | `string` | 否（在线源强烈建议） | 站点根 `http(s)://` 地址（经 `pluginHttpUri` 校验，无凭证无片段）。可选 `mirrors: string[]` 仅作本机备用域名。绝不写入房间同步协议。 |
| `iconUrl` | `string` | 否 | 扩展图标 `https://` URL（或相对索引路径解析为同源/受信任 HTTPS 图标地址），仅本机商店展示。 |
| `capabilities` | `string[]` | 是 | 显式声明导出能力集合，取自 `["popular", "latest", "search", "detail", "pages", "streams"]`。漫画扩展必含 `"search"`, `"detail"`, `"pages"`；视频扩展必含 `"search"`, `"detail"`, `"streams"`。v1 插件由宿主按类型自动补全默认能力集合。 |
| `origin` | `object` | 否 | 上游溯源元数据（转换器生成）：`{ provider: "keiyoushi", pkg: string, sourceId?: string, theme?: string, commit: string, convertedBy: string }`。 |
| `sha256` | `string` | 索引条目必填 | 脚本原始 UTF-8 字节流的 64 位小写十六进制 SHA-256 摘要（`^[0-9a-f]{64}$`）。脚本内部 `globalThis.manifest` 不必自包含 `sha256`；下载时由宿主强校验，失配即刻丢弃且绝不写入缓存或送入 QuickJS。 |
| `description` | `string` | 否 | 简短描述文本（`PlainText`，≤ 240 字符）。 |

**宿主登记一致性红线**：[JsPluginRuntime](../../../client/lib/core/plugin/js_plugin_runtime.dart) 加载受登记脚本时，必须核对脚本内 `globalThis.manifest` 的 `schemaVersion`（v1 缺省为 1）、`id`、`name`、`mediaType`（兼容 `type`）、`version` 以及 v2 的 `nsfw` 与宿主登记完全一致。首次安装和更新时，任何字段篡改或类型偷换在替换缓存前直接失败并关闭上下文。

---

### 2.3 Spec v2.1 可选字段与本机接口

[索引 Schema](../../../shared/protocol/extension-index.v2.schema.json) 继续使用 `schemaVersion: 2`。清单与索引条目共用以下可选声明。旧版漫画、视频索引无需迁移，静态页仍直接使用原 URL。

| 字段 | 约束 |
| --- | --- |
| `capabilities` | 可追加 `lazyPages`，漫画仍须声明 `pages`。 |
| `rateLimit` | `permits` 为至少 1 的整数，`periodMs` 为至少 100 的整数。可选 `hosts` 以主机名为键，每项独立声明这两个值。 |
| `preferences` | 最多 16 项，唯一 `key`、非空 `label`、`type` 必填。可选 `description`、`defaultValue`、`options`。类型为 `switch` 时默认值为布尔值，`text`、`secret`、`select` 使用字符串。`select` 要求非空的 `[{value,label}]`，默认值须匹配选项。 |
| `verified` | `at` 为 ISO 日期或带时区的时间戳，`stage` 取 `first_image`、`pages`、`detail`、`catalog`，可选 `region`。 |

[模型](../../../client/lib/core/plugin/plugin_models.dart) 中 `ExtensionIndexEntry.manifest` 复用 `PluginManifest`。`effectivePreferences` 在有镜像时自动追加保留项 `_mirror`，按主站、镜像顺序去重并过滤非法地址。`resolveEffectiveBaseUrl` 只接受与清单主站或镜像完全相等的 HTTPS 地址，拒绝凭据、片段及任意自定义地址。

[每源设置](../../../client/lib/core/plugin/plugin_source_settings_store.dart) 使用 `SharedPreferencesAsync`，分区键为 `plugin.prefs:` 加上 UTF-8 JSON 数组 `[repoUrl,pluginId]` 的 SHA-256 十六进制摘要。`read`、`readAll` 合并默认值，`write` 校验类型和选项。宿主注入 `encrypt`、`decrypt` 处理 `secret`（生产环境通过零依赖原生 `cadence/secret_box` 通道提供，见第 4.5 节），缺少对应回调时拒绝操作。诊断只用 `redactedSnapshot`，密文项显示 `***`。重置调用 `reset`，卸载调用 `removeSource`，关闭 `showNsfw` 前用完整源列表调用 `revokeNsfw`，删除对应源整个分区。

懒页返回 `{"index":0,"lazy":true,"pageToken":"p1"}`，允许省略 URL 或传 null、空串。令牌非空、最长 2048、禁控制字符。宿主通过 `PageUrlResolver` 传递页面与可选取消信号，调用插件 `resolvePageUrl(comicId, chapterId, pageToken)`，将返回对象与原页序号组合后按静态页校验。静态页必填合法 `url`，可带 `httpHeaders`、`imageTransform` 或本机归档按页懒解包描述符 `archiveEntry`（见第 4.4 节）。两态的 `requestMethod` 可省略或为 null、GET、POST，`requestBody` 按 UTF-8 计最多 16 KiB。令牌、请求体、归档描述符及地址只驻留本机阅读管线，禁止写入同步消息、历史与书签。

`PluginStructuredError.code` 使用 `PluginFailureCode` 的 `lockedChapter`、`loginRequired`、`challengeRequired`、`rateLimited`、`emptyCatalog`、`networkError`、`parseError`，可选 `reason` 用于细分原因。`SiteSessionActions` 由宿主实现打开站点、清除 Cookie 和图片缓存。

## 三、统一生命周期方法契约

所有方法均挂载于 `globalThis` 且返回 `Promise`（异步导出统一 30 秒超时，QuickJS 内存上限 64 MiB）。

| 方法 | 适用类型 | 参数 | 返回值契约与兼容性 |
| --- | --- | --- | --- |
| `getPopular(page = 1)` | 全部（需声明 `"popular"`） | `page: int >= 1` | `{ items: MediaListItem[], hasNextPage: boolean }`。用于「热门」发现浏览。 |
| `getLatest(page = 1)` | 全部（需声明 `"latest"`） | `page: int >= 1` | `{ items: MediaListItem[], hasNextPage: boolean }`。用于「最新」发现浏览。 |
| `search(keyword, page = 1, filters = {})` | 全部（必选） | `keyword: string`, `page: int >= 1`, `filters?: Record<string, unknown>` | **v2 标准**：`{ items: MediaListItem[], hasNextPage: boolean }`；**v1 兼容**：直接返回 `MediaListItem[]`（宿主自动包装为 `{ items, hasNextPage: false }`）。空结果返回 `{ items: [], hasNextPage: false }`。 |
| `getDetail(id)` | 全部（必选） | `id: LogicalID` | **漫画**：`{ title, cover, desc, author?, status?, tags?, coverHeaders?, coverTransform?, chapters: [{ chapter_id, title, index, updated_at_ms? }] }`（`index` 从 `0` 连续递增，`chapter_id` 唯一且通过 `logicalComicId` 校验，非空）；<br>**视频**：`{ title, cover, desc, coverHeaders?, coverTransform?, year?, tags?, status?, lines: [{ name, episodes: [{ epId, title }] }] }`（`coverHeaders`/`coverTransform` 仅驻本机，详情显式优先、同源继承列表、跨源清空；v1 清单亦安全保留可选 `lang`/`nsfw`/`description`）。 |
| `getChapterPages(comicId, chapterId)` | `comic`（必选） | `comicId: ComicKey`, `chapterId: ComicKey` | `{ pages: [{ index, url, httpHeaders, width?, height?, imageTransform? }] }`。`index` 从 `0` 连续递增，每页 `httpHeaders`（兼容别名 `headers`，二者互斥）独立透传至本机图片加载器；`url` 必须通过 `pluginHttpUri`（仅离线 `mock_comic_demo` 允许有限长 PNG Data URI）。宿主继续兼容 v1 单参 `getChapterPages(chapterId)`。 |
| `getStream(mediaId, epId)` | `video`（v2 必选，兼容 `getPlayUrl(epId)`） | `mediaId: LogicalID`, `epId: LogicalID` | `{ url, format, httpHeaders }`（兼容 `headers` 别名）。宿主优先检测并调用 `getStream(mediaId, epId)`，若未导出则无缝回退至 v1 `getPlayUrl(epId)`。返回流地址与请求头仅交本机播放器 `Media.httpHeaders`。 |

其中 `MediaListItem` 定义：
```json
{
  "mediaId": "k1:L21hbmdhL2RlbW8",
  "title": "作品标题",
  "cover": "https://cdn.example.com/cover.jpg",
  "remark": "更新至 128 话",
  "coverHeaders": { "Referer": "https://example.com/" }
}
```
> **安全约束**：`cover` 与 `coverHeaders` 仅供本机 UI 列表展示，**严禁**序列化进 `LOAD_MEDIA`、`spaces.json` 或任何房间同步载荷。

### 3.1 Keiyoushi 路径 ID 到逻辑键的确定性映射（`k1:` 编码约定）

上游 Mihon/Keiyoushi 源普遍将相对 URL 路径作为 `SManga.url`（如 `/manga/one-piece/`）和 `SChapter.url`（如 `/chapter/100?p=1`），这与 Cadence 红线 3（`ComicKey` 禁止 `/`、`?`、`#`、`&`、`%`、协议前缀及媒体后缀）直接冲突。

Spec v2 为转换器及第三方网站插件确立统一的**确定性逻辑键编码规则**：
- **编码**：将规范化后的站点相对路径（UTF-8）进行无填充 URL-Safe Base64（`base64url`，字符集 `[A-Za-z0-9_-]`）编码，并加固定前缀 `k1:`，例如：
  - `/manga/one-piece/` → `k1:L21hbmdhL29uZS1waWVjZS8`
- **合规性证明**：
  - 仅含 `k1:` 与 `[A-Za-z0-9_-]`，完全满足 [protocol.v1.json](../../../shared/protocol/protocol.v1.json) 中 `ComicKey` 正则 `^[\p{L}\p{N}_][\p{L}\p{N}_.:-]*$`、不包含 `.`（永不误触 `.png`/`.html`/`www.`）且不含 `:` 以外的分隔符（永不误触 `SafeText` 请求头/签名规则）；
  - 与 Dart [logicalComicId](../../../client/lib/core/plugin/plugin_models.dart) 和 Go 服务端校验 100% 一致，**零服务端协议修改**；
  - 跨设备完全确定一致，双人/多人共读仅交换 `k1:...` 逻辑键，绝不泄露真实站点域名或页面路径。
- **防 SSRF 解码护栏**：转换器生成脚本的解码函数 `decodeKey(key)` 必须校验解码结果严格以单个 `/` 开头且不含 `//` 协议相对路径或 `\r\n`，再与 `manifest.baseUrl` 拼接请求，防止恶意房间坐标诱导跨站请求。

### 3.2 Spec v2.2 本机图像变换

清单与索引沿用 `schemaVersion: 2`。每个 `getChapterPages` 页对象可带 `imageTransform`，每个 `search`、`getPopular`、`getLatest` 列表项及漫画/视频 `getDetail` 结果可在有封面时带 `coverTransform`。两字段都是单个声明式对象，省略即直接解码。详情显式变换优先，沿用封面或换成同源地址时可继承列表变换，跨源替换时清除继承值。变换只驻本机内存，禁止写入 `LOAD_MEDIA`、房间、书签、持久缓存或日志。

```json
{
  "index": 0,
  "url": "https://cdn.example.com/page.png",
  "httpHeaders": {},
  "imageTransform": { "type": "tileGrid", "cols": 2, "rows": 2, "mapping": [1, 2, 0, 3] }
}
```

下列签名中 `?` 表示可省略，显式空值和未知字段均拒绝。所有位置、计数、尺寸与索引均为整数。`Encoding` 取 `utf8`（默认）、`hex` 或标准 `base64`，每个编码字段只可与对应数据一起提供。

| `type` | 字段和执行语义 |
| --- | --- |
| `aesDecrypt` | `cipher: CBC ∣ ECB ∣ CTR ∣ GCM`、`key: string`、`keyEncoding?: Encoding`，密钥解码后为 16、24 或 32 字节。除 ECB 外必须二选一，显式 `iv: string` 配可选 `ivEncoding?: Encoding`，或 `prependedIvLength` 从密文开头取 IV。CBC、CTR 为 16 字节，GCM 为 12 字节，ECB 禁传三项。CBC、ECB 的 `padding?` 默认 `pkcs7`，也可用 `none`，均要求整块。CTR、GCM 仅允许 `none`（默认）。仅 GCM 可传 `aad?: string`、`aadEncoding?: Encoding`，默认空，最多 2 MiB，密文尾含 16 字节认证标签。所有模式的 `outputFormat?` 默认为 `raw`，`dataUri` 仅接受 `data:image/<格式>;base64,` 加标准 Base64，格式限 jpeg、jpg、png、webp、gif、avif、bmp。 |
| `xorBytes` | `key: string`、`keyEncoding?: Encoding`，解码后 1–4096 字节。循环异或全部字节或仅前 `maxBytes?` 个字节，该值须为正。 |
| `reverseVerticalStrips` | `count: 2..256`、`remainderMode?: "firstDest"`。高度不足时原样返回。按 `h ~/ count` 等高切条，余数归源图最底条，倒序后位于顶部。 |
| `reverseHorizontalStrips` | `count: 2..256`、`maxHeight?: 正整数`。宽度不足或高度达到阈值时原样返回。从右向左按 `w ~/ count` 切条，余数归源图最左条，倒序后位于最右。 |
| `tileGrid` | `cols: 1..64`、`rows: 1..64`，乘积 `n` 为 2–256。`mapping: int[]` 是 0 至 n−1 的双射，行优先，`mapping[目标] = 来源`。边界用 `col * w ~/ cols`、`row * h ~/ rows`，从左上角按源和目标各自宽高的较小值复制，未覆盖处透明。 |
| `stripMap` | `axis: "vertical" ∣ "horizontal"`、`strips: [srcPos, dstPos, size][]` 共 1–256 条。沿纵轴或横轴依序复制，起点非负、长度为正，源和目标终点均不得超出实际轴长。 |

四个像素算子均支持 `skipGif?: boolean`（默认 `true`）。前三字节为 `GIF` 时旁路重排并保留动画。其他图片按首帧原尺寸在整数矩形上绘制，禁用抗锯齿和插值。插件负责计算数值参数，宿主只执行上述白名单操作。

- 图片预取和展示共用受控 HTTP 通道，最多跳转 5 次，跨源剥离私有头。图片响应、解密结果与 Data URI 解码结果各限 16 MiB。普通插件 HTTP 响应仍限 8 MiB。
- 字节变换在独立 isolate 复用本机加密实现。解码前读取实际尺寸，宽 1–8192、高 1–32768，总像素最多 16,777,216。释放中间画布、图像、缓冲区和编解码器，预取窗口外的迟到结果立即释放。
- 参数错误抛出 `FormatException('Invalid image transform')`，解密、填充、认证或图像变换失败抛出 `FormatException('Image transform failed')`。仅 GCM 认证完整内容。其他模式通过填充和图片解码检查可检测的错误。错误信息禁止携带 URL、密钥、IV 或密文。
- 实现见[图像管线](../../../client/lib/core/plugin/plugin_image_transform.dart)，回归见[逐像素与边界测试](../../../client/test/core/plugin/plugin_image_transform_test.dart)和[封面缓存与重试](../../../client/test/features/plugins/extension_cover_test.dart)。

---

## 四、统一 QuickJS 宿主运行时 SDK（`globalThis.cadence`）

宿主向 QuickJS 注入 `globalThis.cadence` 作为 Spec v2 标准运行库，同时保留 `globalThis.sdk` 作为向后兼容的薄代理别名（所有现网 v1 插件零修改运行）。继续禁用内置 XHR、`console`、`setTimeout` 与原始 `sendMessage`。

### 4.1 `cadence.http`（防泄漏 HTTP 客户端与二进制桥接）

```ts
interface HttpRequestOptions {
  url: string;
  method?: "GET" | "POST" | "HEAD";
  headers?: Record<string, string>;
  query?: Record<string, string | number | boolean>;
  body?: string | Record<string, unknown>; // 对象且未指定 Content-Type 时按 form-urlencoded 或 JSON 编码
  bodyEncoding?: "utf8" | "base64";        // 向后兼容扩展（保持 schemaVersion: 2），默认 "utf8"；"base64" 要求严格标准 Base64 且解码 <= 2 MiB
  responseType?: "text" | "base64";        // 向后兼容扩展，默认 "text"；"base64" 跳过 UTF-8 解码，以标准 Base64 返回原始字节
  timeoutMs?: number;                      // 上限 15000 ms
  followRedirects?: boolean;               // 默认 true（最多 5 跳），跨源自动剥离私有头
}
interface HttpResponse {
  status: number;
  url: string;                             // 最终响应 URL（用于 absUrl 基准）
  body: string;                            // text 模式为 UTF-8 文本；base64 模式为标准 Base64 字符串；响应体上限 8 MiB
  bodyEncoding?: "utf8" | "base64";        // responseType === "base64" 时固定返回 "base64"
  byteLength?: number;                     // responseType === "base64" 时返回原始响应字节数
  headers: Record<string, string>;         // 小写键名（始终剥离 set-cookie / set-cookie2）
}
```
- 提供简写 `cadence.http.get(url, options?)`、`cadence.http.post(url, body, options?)`，以及面向 Protobuf/二进制接口的向后兼容简写 `cadence.http.getBytes(url, options?)`、`cadence.http.postBytes(url, body?, options?)`（固定透传 `responseType: "base64"`）。双参数 POST 将 `{query, page}` 等业务对象完整写入正文。仅兼容同时含 `body` 和至少一个请求选项且无其他字段的旧式选项对象。正文恰与旧式对象同形时，显式传第三参 `{}`。
- **二进制传输与公共 `PluginSsrfGuard` 护栏**：在 [plugin_http.dart](../../../client/lib/core/plugin/plugin_http.dart) 中，`responseType: "base64"`、`bodyEncoding: "base64"`、远程 Range 读取（`pluginRangeBytes`）与受控流式下载（`pluginStreamPublicBytes`）均复用完整 CookieJar、主机限流、默认浏览器 UA/Accept 与最多 5 跳跨源去私有头管线，并叠加公共 [PluginSsrfGuard](../../../client/lib/core/plugin/plugin_ssrf_guard.dart)（与 `GuoappNetworkGuard` 共用底层校验）：在 URI 解析前拒绝原始畸形 authority（空主机、`@` 凭据、`%` 编码主机、控制字符、`\`），对初始地址与每一跳重定向强制执行公网 IP 与 DNS 解析校验（拒绝回环、私网、CGNAT、link-local、IPv6 ULA/映射地址、非规范数字 IPv4、单标签/内部保留后缀与 DNS Rebinding），仅测试可通过 Dart-only `@visibleForTesting allowLoopbackForTest` 放行回环地址（严禁向 JS 暴露）。回归见 [plugin_http_binary_test.dart](../../../client/test/core/plugin/plugin_http_binary_test.dart)。
- 请求地址、重定向目标和相对资源地址在 URI 解析前拒绝原始 ASCII 控制字符（`0x00–0x1F`、`0x7F`）。影视和漫画封面沿用插件 HTTP 的逐跳校验与跨源去头策略。详情替换封面 URL 时仅同源可继承列表的 `coverHeaders` 和 `coverTransform`。图片缓存键包含 URL、请求头与变换参数，下载、变换或解码失败时逐键驱逐，允许原请求重试。
- **默认请求头**：若插件未显式传入 `User-Agent`，宿主自动填充标准现代浏览器 UA；若 `manifest.baseUrl` 存在且请求目标与 `baseUrl` **同源**，自动补充默认 `Referer: <baseUrl>/`（插件显式指定时可覆盖）。
- **跨源重定向防泄漏保护（红线 6）**：宿主自行按步处理最多 5 次 `301/302/303/307/308` 重定向，每次跳转均经 `pluginHttpUri` 校验；一旦 `nextUri.origin != currentUri.origin`，宿主强制剥离 `Authorization`、`Cookie`、`Proxy-Authorization`、`X-Api-Key`、`X-Auth-Token` 及带鉴权语义的自定义头后再继续跳转，严禁私有头跨站泄漏。
- **反盗链与大响应体保护**：拒绝非 `http`/`https` 协议及含 `userInfo` 的地址；响应体截断/拒绝阈值设为 8 MiB，防止大页面冲垮 QuickJS 64 MiB 内存上限。
- 2xx 响应正文严格按 UTF-8 解码。其他响应以 `U+FFFD` 替换非法 UTF-8 序列，插件仍可读取原始 `status` 并按状态重试。

- **调用失败**。HTTP 状态和宿主 Promise 拒绝仍交给插件处理。只有导出调用失败时，宿主才根据本次请求的 DNS、TLS、连接、超时、HTTP 403/404/429/5xx 或解析错误显示固定中文提示。成功的重试会清除前次请求分类。并发调用无法明确归属的异常使用通用解析提示。界面只接收受控消息，插件抛出的文本、响应内容、请求信息和堆栈留在展示边界之外。脚本拒绝仍为 `StateError`，返回值解析错误仍为 `FormatException`。

### 4.2 `cadence.html`（Jsoup 风格 HTML5 / CSS 选择器引擎）

> **零新增 Dart 依赖**：直接复用 [client/pubspec.yaml](../../../client/pubspec.yaml) 已引入的 `package:html ^0.15.5` 与 `xpath_selector_html_parser`，不新增任何第三方包。

转换器为 Jsoup 路径属性值补引号，宿主也兼容旧脚本中的 `a[href*=/details/?kuid=]` 等选择器。宿主支持属性大小写修饰符 `i`、`s` 和按元素兄弟序号计算的 `:nth-child`、`:nth-last-child`。序号接受十进制整数、`odd`、`even` 和 `An+B`，仅允许在参数两端及偏移量的正负号两侧使用 CSS 空白。带引号或语法非法的参数抛出 `FormatException`。

快看漫画的 Nuxt 数据按受限词法解析。除字面量和参数引用外，可读取有容量上限的 `Array(n)` 及返回语句前对已绑定数组或无原型对象的标量索引写入。越界、原型键、未知绑定及可执行语句均拒绝。

为直接支撑 `lib-multisrc` 主题模板与声明式 `KeiSource`/`ParsedHttpSource` 批量运行，宿主提供 Jsoup 风格文档解析接口：

```ts
// 1. 解析 HTML 文档，返回短生命周期文档句柄（Dart 侧由 package:html 解析，单上下文上限 8 份并发文档，runtime.dispose 自动释放）
const doc = await cadence.html.parse(html: string, baseUrl?: string);

// 2. CSS 选择器查询（支持标准 CSS3 + Jsoup 高频扩展伪类 :contains(...) / :containsOwn(...) / :matches(...)）
const nodes = await doc.select(css: string);       // HtmlElement[]
const first = await doc.selectFirst(css: string);  // HtmlElement | null

// 3. 高效批量列表提取（单次 IPC 完成整页列表解析，大幅降低跨桥开销）
const rows = await doc.extract(itemCss: string, fields: Record<string, {
  select?: string;           // 相对当前 item 的子选择器（省略表示当前元素自身）
  attr?: string;             // "text" | "ownText" | "html" | "data" | 具体属性名
  absUrl?: boolean;          // 若为 true，按 doc.baseUrl 解析为绝对 HTTP(S) URL
}>);

// 4. HtmlElement 快照与子查询
interface HtmlElement {
  tag: string;
  text(): string;            // 同步：归并空白后的全部文本（同 Jsoup Element.text()）
  ownText(): string;         // 同步：仅当前节点直属文本（同 Jsoup Element.ownText()）
  html(): string;            // 同步：innerHTML
  outerHtml(): string;       // 同步：outerHTML
  data(): string;            // 同步：<script>/<style> 原始数据（同 Jsoup Element.data()）
  attr(name: string): string;// 同步：缺失返回 ""（同 Jsoup Element.attr()）
  hasAttr(name: string): boolean;
  absUrl(name: string): string; // 同步：按 baseUrl 解析相对链接，非法或缺失返回 ""
  select(css: string): Promise<HtmlElement[]>;
  selectFirst(css: string): Promise<HtmlElement | null>;
}

// 5. 兼容保留 XPath（与 sdk.html.xpath 等价）
const vals = await cadence.html.xpath(html: string, expr: string);
```

- **为何采用「文档句柄 + 同步属性快照 + 批量 `extract`」**：
  - `text()` / `ownText()` / `attr()` / `absUrl()` / `data()` 在 `select()` 返回时已随元素快照一次性序列化到 JS 侧，无需为每个属性再发异步 IPC；
  - 对于列表页（如 25 条漫画卡片 × 4 个字段），`doc.extract(...)` 仅需 **1 次异步 IPC**，解析延迟 `< 5 ms`，彻底避免百次往返桥接卡顿；
  - 保留 `package:html` 真实 HTML5 容错解析能力，准确处理残缺标签与嵌套 DOM。

### 4.3 `cadence.crypto` 与 `cadence.storage`

| 命名空间 | 方法 | 说明与安全约束 |
| --- | --- | --- |
| `cadence.crypto` | `md5(text)`、`sha256(text)`、`hmacSha256(key, text)`、`base64Encode(text)`、`base64Decode(text)`、`base64UrlEncode(text)`、`base64UrlDecode(text)` | 全部复用既有 `package:crypto` 与 `dart:convert`（零新增依赖）；`base64Url*` 直接服务 `k1:` 逻辑键编码。 |
| `cadence.storage` | `get(key)`、`set(key, value)`、`remove(key)` | 严格按宿主登记身份 `[registration.repoUrl, registration.id]`（独立脚本为 `['standalone', repoUrl, declared.id]`）隔离；严守 Wave 4 P0 安全红线，插件无法越权读写其他扩展存储，数据仅驻本机。 |

#### Spec v2.1 新增的本机加密、编码与解压方法

清单与索引仍用 `schemaVersion: 2`。以下方法均返回 `Promise<string>`。文本按 UTF-8 编码，Hex 输入接受大小写且长度必须为偶数，输出统一小写。除表中更小的限制外，每个输入字段按解码后的字节数计，最多 2 MiB。二进制数据可选标准 Base64 或 Hex。下列签名中 `Encoding` 为 `"utf8" | "hex" | "base64"`，`Binary` 为 `"base64" | "hex"`。

| 方法 | 输入、默认值与返回格式 |
| --- | --- |
| `sha1(text: string)`、`hmacSha1(key: string, text: string)` | 文本与密钥均为 UTF-8，返回 40 位 Hex。 |
| `hexEncode(text: string)`、`hexDecode(hex: string)` | UTF-8 文本与 Hex 互转。解码接受最多 4 MiB 十六进制字符，拒绝非法 UTF-8。 |
| `aesEncrypt({cipher, key, keyEncoding?, iv?, ivEncoding?, padding?, aad?, plaintext, inputEncoding?, outputEncoding?})` | `plaintext: string` 按 `inputEncoding: Encoding`（默认 `utf8`）读入，按 `outputEncoding: Binary`（默认 `base64`）返回密文。 |
| `aesDecrypt({cipher, key, keyEncoding?, iv?, ivEncoding?, padding?, aad?, tag?, ciphertext, inputEncoding?, outputEncoding?})` | `ciphertext: string` 按 `inputEncoding: Binary`（默认 `base64`）读入，按 `outputEncoding: Encoding`（默认 `utf8`）返回明文。 |
| `pbkdf2({password, salt, saltEncoding?, iterations, keyLength, hash?})` | `password` 为 UTF-8 字符串，`salt` 为字符串，`saltEncoding: Encoding` 默认 `utf8`，盐最多 1 KiB。`iterations` 为 1–200000 的整数，`keyLength` 为 1–64 的整数字节数。`hash` 默认 `sha256`，也可选 `sha1`。返回 PBKDF2-HMAC 派生的 Hex 密钥。 |
| `xorBytes({data, dataEncoding?, key, keyEncoding?, outputEncoding?})` | `data` 与 `key` 均为字符串，按非空循环密钥逐字节异或。三种编码参数均取 `Encoding`，依次默认 `base64`、`utf8`、`utf8`。 |
| `gunzip({data, inputEncoding?, rawDeflate?, outputEncoding?})` | `data: string` 按 `inputEncoding: Binary`（默认 `base64`）读入。默认 gzip，布尔值 `rawDeflate: true` 选择原始 DEFLATE。按块累计解压字节，超过 4 MiB 立即中止。输出默认 `utf8`，也可选 `base64`。 |

**AES 参数**

- `key`、`iv` 为字符串，`keyEncoding`、`ivEncoding` 独立取 `Encoding`，均默认 `utf8`。密钥长度为 16、24 或 32 字节。明文与密文各自的输入上限均为 2 MiB，CBC/ECB 密文包含填充，GCM 标签单独计长。
- `cipher: "CBC"` 要求显式传 16 字节 IV。`"ECB"` 省略 `iv` 和 `ivEncoding`。两者默认 `padding: "pkcs7"`，也可指定 `"none"`。密文与无填充明文均须 16 字节对齐，解密逐字节检查 PKCS#7。
- `"CTR"` 要求 16 字节初始计数器，按大端递增。`"GCM"` 要求 12 字节 IV。两者都须显式传入 `iv`，同一密钥下每次加密使用唯一 IV，填充仅允许 `"none"`（默认）。
- GCM 的可选 `aad` 为与该次 `inputEncoding` 同编码的字符串，默认空。加密先将 16 字节标签追加到密文，再整体编码。解密可传入该整体，或将纯密文与同编码的 `tag` 分开传入。宿主验证完整标签后才解密。其他模式仅提供加解密，无法认证密钥或内容。

**失败语义**　参数类型、范围、编码、块长度、填充、认证或解压校验失败时，宿主抛出脱敏的 `FormatException`。脚本收到拒绝的 Promise，错误消息为 `crypto.<方法名> failed (FormatException)`，仅含方法和异常类型。实现与回归见 [宿主原语](../../../client/lib/core/plugin/plugin_crypto.dart)、[标准向量](../../../client/test/core/plugin/plugin_crypto_test.dart) 和 [QuickJS 联调](../../../client/test/core/plugin/extension_spec_v2_runtime_test.dart)。

### 4.4 `cadence.archive` 与 `ComicPage.archiveEntry` 本地按页懒解包（保持 `schemaVersion: 2`）

为在**零新增 `pub.dev` 依赖、零 Go 服务端协议变更**的前提下支持远程 ZIP/ZIP64/CBZ 漫画归档（如 `PandaChaika`），宿主在 `schemaVersion: 2` 中向后兼容扩展 `globalThis.cadence.archive.listZipEntries` 与本机只读页描述符 `ComicPage.archiveEntry`。

```ts
interface ZipEntryDescriptor {
  name: string;              // 规范化安全相对图片路径（无路径穿越/控制字符，白名单图片后缀）
  offset: number;            // Local File Header 绝对字节偏移 (>= 0)
  compressedSize: number;    // 压缩后字节数 (1..16 MiB)
  uncompressedSize: number;  // 解压后字节数 (1..16 MiB)
  method: 0 | 8;             // 0 = STORED（须 compressedSize === uncompressedSize）, 8 = DEFLATE
  crc32: number;             // 无符号 32 位 CRC-32 (0..0xffffffff)
  lfhAllowance: number;      // LFH 预留字节数 (30..65536，须覆盖 30 + utf8(name).length)
}

cadence.archive.listZipEntries(opts: {
  url: string;
  headers?: Record<string, string>;
  timeoutMs?: number;        // 上限 15000 ms
}): Promise<ZipEntryDescriptor[]>;
```

- **七字段契约与严格模型校验**：`ComicPage.archiveEntry`（[plugin_models.dart](../../../client/lib/core/plugin/plugin_models.dart)）与 `ComicPageSource.archiveEntry`（[comic_models.dart](../../../client/lib/core/comic/comic_models.dart)）复用不可变 `PluginArchiveEntry`（与 [PluginZipEntry](../../../client/lib/core/plugin/plugin_zip_core.dart) 七字段逐一对齐：`name`、`offset`、`compressedSize`、`uncompressedSize`、`method`、`crc32`、`lfhAllowance`）。反序列化严格要求恰好 7 个合法键，缺失、空值、未知键或任一边界违规均抛出 `FormatException('Invalid archive entry')`。本地磁盘图片缓存键将 `archiveEntry` 元组纳入摘要计算，消除同一归档 URL 下不同页的缓存键冲突。
- **Range 优先 + 受控分区缓存降级双轨管线**：[PluginArchiveService](../../../client/lib/core/plugin/plugin_archive_service.dart) 与共享纯 Dart ZIP/ZIP64 内核 [PluginZipCore](../../../client/lib/core/plugin/plugin_zip_core.dart) 协同执行：
  1. **Range 优先（HTTP 206）**：`listRemoteEntries` 先发送尾部 `Range: bytes=-65558` 读取 EOCD / ZIP64 Locator 与 Central Directory（按需只补拉缺失段），不下载整包；阅读器预加载仅对当前可见页及前瞻窗口调用 `extractPageBytes`，通过单页 `Range` 精确拉取 LFH + 压缩载荷并复核目录条目后流式解压；
  2. **分区缓存降级（HTTP 200）**：当远端忽略 `Range` 返回 HTTP 200 且整包 `<= 128 MiB` 时，经 `pluginStreamPublicBytes` 流式落盘至隔离分区 `<cacheRoot>/<sha256([repoUrl, pluginId])>/<sha256(url)>.zip`，后续单页提取直接经 `RandomAccessFile` 精确 `seek(offset)` 懒解压；全局归档缓存上限 `256 MiB` 按 LRU 驱逐（绝不驱逐在途临时文件）。
- **硬性安全上限与防御矩阵**：

| 安全维度 | 强制上限 / 规则 | 防御目标与失败语义 |
| --- | --- | --- |
| **依赖约束** | 纯 Dart + `dart:io` `ZLibDecoder(raw: true)`（与 [guoapp_zip_reader.dart](../../../client/lib/core/plugin/guoapp_zip_reader.dart) 共用内核） | 零新增 `pub.dev` 外部依赖 |
| **整包降级与全局缓存** | 单归档 `<= 128 MiB`；全局 `PluginArchiveService` 分区缓存 `<= 256 MiB`（LRU） | 防止无 Range 支持的超大归档打满磁盘 |
| **Central Directory 上限** | 单次目录读取 `<= 4 MiB`；单归档最大条目数 `<= 2048` | 防止畸形超大 CD 耗尽内存 |
| **单页解压上限（防 Zip-Bomb）** | `compressedSize <= 16 MiB`、`uncompressedSize <= 16 MiB`；`ZLibDecoder` 按 16 KiB 分块流式累计超限立即中止；强制验证输出字节数 `== uncompressedSize` 与 CRC-32 | 杜绝高压缩比 Zip-Bomb 爆内存与截断/损坏流通过 |
| **单归档总解压预算** | 目录声明的受支持图片总解压字节 `<= 512 MiB`（且始终仅按页懒解压，绝不整章展开） | 防止海量假条目耗尽资源 |
| **路径与文件类型白名单** | 拒绝空路径、控制字符 `0x00–0x1F/0x7F–0x9F`、`\`、前导 `/`、盘符 `C:`、`.`/`..`、重复规范化路径；跳过目录与 `__MACOSX/`；**仅允许** `.jpg`/`.jpeg`/`.png`/`.webp`/`.gif`/`.avif`/`.bmp` | 杜绝 Zip-Slip 路径穿越与非图片载荷 |
| **ZIP 结构完整性** | 拒绝多卷归档、加密条目、Unix 符号链接、非 `0/8` 压缩方式；提取前强制按可信 CD 元数据复核，校验 LFH 签名/方法/加密位/bit 3 对称性与文件名一致 | 杜绝 JS 伪造描述符、混淆加密项与损坏归档 |
| **网络与 SSRF 护栏** | 逐跳强制 [PluginSsrfGuard](../../../client/lib/core/plugin/plugin_ssrf_guard.dart) 公网校验、最多 5 跳重定向、跨源剥离私有头、复用 `PluginCookieJar` 与 `PluginHostRateLimiter` | 防止恶意插件诱导读取内网/回环归档 |
| **零外泄边界（红线 3）** | `archiveEntry` 与归档直链**仅驻留本机阅读管线**，**严禁**写入房间同步消息（`LOAD_MEDIA` / 书签 / 状态广播）、本地观看/阅读历史、书签或日志 | 保持控制流仅含逻辑键、零服务端协议改动 |

- 实现与回归见 [plugin_zip_core.dart](../../../client/lib/core/plugin/plugin_zip_core.dart)、[plugin_archive_service.dart](../../../client/lib/core/plugin/plugin_archive_service.dart)、[plugin_archive_service_test.dart](../../../client/test/core/plugin/plugin_archive_service_test.dart) 与 [plugin_models_archive_test.dart](../../../client/test/core/plugin/plugin_models_archive_test.dart)。

### 4.5 跨端零依赖 OS 密文通道（`cadence/secret_box`）与单所有权撤权清理链

- **原生 OS 密文存储通道（`MethodChannel('cadence/secret_box')`）**：
  - Dart 桥接 [SecretBoxBridge](../../../client/lib/core/platform/secret_box_bridge.dart) 提供 `seal(plaintext)` / `unseal(sealed)`（输出带版本前缀 `v1:<base64>`，限制明文 UTF-8 长度 `<= 65536` 字节并校验标准 Base64 往返一致），为 [PluginSourceSettingsStore](../../../client/lib/core/plugin/plugin_source_settings_store.dart) 的 `type: "secret"` 偏好项提供生产级加解密回调；
  - 零外部依赖三端原生实现：
    - **Android**：[SecretBoxHandler.kt](../../../client/android/app/src/main/kotlin/dev/cadence/cadence_client/SecretBoxHandler.kt)（系统 `AndroidKeyStore` 非导出 AES-256-GCM 密钥 + 随机 12 字节 IV）；
    - **Windows**：[secret_box_channel.cpp](../../../client/windows/runner/secret_box_channel.cpp)（Win32 DPAPI `CryptProtectData` / `CryptUnprotectData`，启用 `CRYPTPROTECT_UI_FORBIDDEN` 与固定应用熵）；
    - **macOS**：[SecretBoxChannel.swift](../../../client/macos/Runner/SecretBoxChannel.swift)（系统 Keychain 主密钥 + `CryptoKit` `AES.GCM`）；
    - **Linux / 无原生通道环境**：`MissingPluginException` 收敛为 `StateError('Secret storage unavailable')`，所有平台加解密异常统一收敛为脱敏 `StateError('Secret storage failed')`，**严禁**在异常信息、界面反馈或日志中回显明文密码或密文；
  - **界面内存擦除保障**：[SourceSettingsSheet](../../../client/lib/features/plugins/widgets/source_settings_sheet.dart) 采用 `AppleGroupedTextField` 遮罩渲染密文项并提供具备无障碍开关语义的显隐切换按钮；在点击「清除站点数据」、关闭设置页（`dispose` / `onClose`）或关闭 `showNsfw` / 扩展撤权时，立即清空内存中的密文 `TextEditingController` 文本后再释放，杜绝密码在控件树或控制器中残留。回归见 [secret_box_bridge_test.dart](../../../client/test/core/platform/secret_box_bridge_test.dart) 与 [remaining_6_settings_ui_test.dart](../../../client/test/features/plugins/remaining_6_settings_ui_test.dart)。
- **单所有权撤权与全链路清理链（含 `cadence.storage` 与归档缓存分区）**：
  - 严守 [LESSONS.md](../../../LESSONS.md) 确立的 [PluginRepositoryService](../../../client/lib/core/plugin/plugin_repository_service.dart) 单所有权清理与并发重入规则（在清状态与 `notifyListeners()` 前登记真实操作 `Future`，确保所有并发等待者收到同一删除结果且物理删除仅执行一次）；
  - 当触发关闭 `showNsfw`（`true -> false`）、卸载插件、退订仓库、停用或用户在设置页点击「清除站点数据」时，按 `(repoUrl, pluginId)` 分区统一清理四类持久与临时状态：
    1. `PluginSourceSettingsStore` 密文与每源偏好分区（`plugin.prefs:<sha256>`）；
    2. `PluginCookieJar` 与原生 WebView 站点 Cookie；
    3. `cadence.storage` 对应源隔离键分区（`["<repoUrl>","<pluginId>",...]`），即时清除账号源缓存的登录会话令牌（如 Bearer Token / JWT）；
    4. `PluginArchiveService` 对应源归档缓存分区（`<cacheRoot>/<sha256([repoUrl, pluginId])>/`）并递增值代次中止在途归档读取，同时联动清理单源页图磁盘缓存。

---

## 五、统一扩展仓库索引格式（`index.v2.json`）与按需懒安装

### 5.1 为什么必须升级为按需懒安装

现网 [PluginRepositoryService](../../../client/lib/core/plugin/plugin_repository_service.dart) 与 [PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart) 中，`listPlugins()` 直接把已订阅仓库索引内的全部插件视作激活态，`searchAcrossEnabledPlugins` 会对所有未禁用条目并发 `ensureInstalled`（拉取 JS 并启动 QuickJS）。该模型在 2–5 个插件时可行，但在订阅含 **500–1,000+ 扩展**的 Keiyoushi 转换仓库时会引发灾难性的全量下载与并发内存雪崩。

Spec v2 对标 Mihon 扩展商店模型，在保持 `repo_url` 以 `.json` 结尾（100% 兼容 [protocol.v1.json](../../../shared/protocol/protocol.v1.json) 校验规则，零 Go 服务端改动）的前提下，确立 `index.v2.json` 规范与**「目录（Available）vs 已安装（Installed）」两态分离**。

### 5.2 `index.v2.json` 标准结构

```json
{
  "schemaVersion": 2,
  "repo": {
    "id": "cadence-keiyoushi",
    "name": "Cadence Keiyoushi Converted Repo",
    "shortName": "KEI-JS",
    "website": "https://example.com/cadence-keiyoushi-repo",
    "iconUrl": "https://example.com/cadence-keiyoushi-repo/icon.png",
    "updatedAt": "2026-12-23T00:00:00Z",
    "upstreamCommit": "216ab6d473dc983c386965e5124ccc1d61b777c2"
  },
  "plugins": [
    {
      "schemaVersion": 2,
      "id": "kei.zh.manhuawu",
      "name": "漫画屋",
      "mediaType": "comic",
      "version": "1.6.0",
      "lang": "zh",
      "nsfw": false,
      "contentWarning": "safe",
      "baseUrl": "https://www.mhua5.com",
      "iconUrl": "https://cdn.jsdelivr.net/gh/keiyoushi/extensions-source@main/src/zh/manhuawu/res/mipmap-xxxhdpi/ic_launcher.png",
      "capabilities": ["popular", "latest", "search", "detail", "pages"],
      "scriptUrl": "./plugins/kei.zh.manhuawu.js",
      "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      "origin": {
        "provider": "keiyoushi",
        "pkg": "eu.kanade.tachiyomi.extension.zh.manhuawu",
        "theme": "mccms",
        "commit": "216ab6d473dc983c386965e5124ccc1d61b777c2",
        "convertedBy": "keiyoushi-converter@1.0.0"
      }
    }
  ]
}
```

- **路径与同源校验**：`scriptUrl`（兼容 v1 别名 `script_url`）相对 `index.v2.json` 解析，必须同源 HTTPS、无片段、无凭证，下载时 `followRedirects: false`。`iconUrl` 经 `pluginHttpUri` 校验，仅要求合法 HTTPS（允许 CDN 托管上游图标，绝不作为代码执行）。
- **传输体量控制**：800 条扩展的 `index.v2.json` 未压缩约 350–450 KiB，启用标准 HTTP `Content-Encoding: gzip` 传输后约 **60–80 KiB**（比上游 `index.pb` 的 126 KiB 更小），客户端 `Dio` 透明解压，零额外解包逻辑。

转换器 `--verify-only` 先按索引 Schema 校验仓库元数据，再逐项验证产物。缺失 `repo`、`repo.id` 或 `repo.name` 均返回非零退出码。

### 5.3 按需懒安装状态机与安全不变量

| 仓库版本 | 订阅（`subscribe`）行为 | 搜索 / 更新检查范围 | 安装 / 卸载语义 |
| --- | --- | --- | --- |
| **v1 仓库**（缺 `schemaVersion` 或 `= 1`） | 保持现网语义：订阅即登记索引，条目默认视为可用并参与搜索（兼容老测试与小仓库）。 | 全部未禁用的 v1 条目。 | 维持 `ensureInstalled` 自动拉取缓存；停用/退订立即撤权。 |
| **v2 仓库**（`schemaVersion: 2`） | **仅拉取并保存轻量 `index.v2.json` 目录快照**，绝不自动下载或执行任何 JS 脚本。 | **仅限已显式安装且处于启用态的扩展**（`listInstalledPlugins()`）。 | `installPlugin(repoUrl, pluginId)`：查目录 → 下载脚本（禁重定向）→ **强制核对 `sha256`** → QuickJS 校验 `manifest` 与 `capabilities` 对应导出 → 写入受登记代次保护的脚本缓存并登记安装记录。<br>`uninstallPlugin(repoUrl, pluginId)`：立即撤权、递增 `registrationGeneration`、移除安装记录与脚本缓存，使阅读页表/搜索命中与在途下载全部失效。<br>`updatePlugin(pluginId, repoUrl)`：仅检查已安装扩展，下载新脚本并通过 `sha256` + QuickJS 校验后原子切换。 |

- **共看缺源对齐（v2 仓库）**：房间 `LOAD_MEDIA` 仅可补装已订阅仓库中未停用且未主动卸载的扩展。通过同源下载、`sha256` 与 QuickJS 校验并登记后，影视和漫画均立即同步商店已安装记录并递增 `catalogRevision`。未订阅仓库抛出 `RepositoryNotSubscribedError`。
- **主动重装**：停用后卸载保留按仓库地址与插件 ID 隔离的禁用标记。用户主动重新安装时，宿主重新下载并验证脚本，在登记成功后仅恢复该仓库内的扩展。自动对齐和后台调用始终受禁用标记约束。
- **与 Wave 4/5 撤权防回归一致**：任何 `unsubscribe`、`uninstallPlugin`、`setPluginEnabled(..., false)`、`removeLocalPlugin` 或 `updatePlugin` 均在串行区内先提交核心授权变更并递增 `registrationGeneration`，再清理缓存与通知 UI；UI 层收到 `catalogRevision` 或 `visibilityRevision` 变更后立即取消在途浏览/全局搜索/批量更新 `CancelToken`、作废旧影视/漫画查询、清空旧详情与未授权命中；单源缓存清理（`clearSourceCache(repoUrl, pluginId)`）仅移除该源分区图片缓存，不影响授权状态或其他仓库同 ID 扩展。
- **元数据、有界并发与批量更新**：仓库列表通过 `listRepositoryMetadata()` 读取并展示 `index.v2.json` 的真实 `repo` 元数据（隐藏 NSFW 不计入 `pluginCount`）；跨源搜索固定最大并发 `4` 并透传逐源 `CancelToken`；`updateAllAvailable()` 逐项核对 `isVisible` 与 `catalogRevision`，单项验签或网络失败时自动回滚并保留旧已安装版本，不阻塞其余扩展更新。

---

### 5.4 TVBox 点播转换与合并

[点播转换器](../../../tools/vod-converter/README.md) 将 MacCMS XML / JSON、Type 4、AppYsV2 和声明式 drpy2 规则编译为 `mediaType: "video"` 的 Spec v2.2 脚本，沿用现有五个异步导出。视频和剧集使用 `v1:` 逻辑键。纯成人源标记 `nsfw`，综合站的 `mixed` 脚本默认过滤成人分类与关键词。转换报告单独记录来源，视频清单省略 Keiyoushi 专用的 `origin`。

`--probe-live` 逐跳校验公网地址并抽检目录、详情和直链。`--verify-only` 按同一 Schema、脚本摘要与清单验证整个仓库。`--merge-into` 保留漫画条目，拒绝重复 ID，更新统一索引与纯视频 `video-index.v2.json`。订阅、显式安装和取流见 [QuickJS 回环测试](../../../client/test/e2e_vod_converter_quickjs_test.dart)。

### 5.5 默认内置官方订阅源、CDN 镜像回退、批量读与状态恢复

为让新老用户在复杂网络环境下也能稳定开箱体验按需懒安装生态，[default_extension_repos.dart](../../../client/lib/core/plugin/default_extension_repos.dart)、[plugin_repository_service.dart](../../../client/lib/core/plugin/plugin_repository_service.dart) 与 [plugin_hub_controller.dart](../../../client/lib/features/plugins/plugin_hub_controller.dart) 冻结以下官方仓契约：

- **默认单全量仓收口与老用户无损补齐**：
  - 全量官方扩展仓（同时囊括 1,243+ 漫画源与 33+ 影视源）：`DefaultExtensionRepos.fullCatalogUrl`（`https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json`）；
  - 默认首启列表 `DefaultExtensionRepos.urls` 收口为仅包含 `[fullCatalogUrl]`，彻底消除同时订阅全量仓与纯视频仓导致的 32+ 影视源重复条目；
  - 保留 `DefaultExtensionRepos.videoOnlyUrl`（`.../video-index.v2.json`）向后兼容常量：升级自旧版且仅订阅了 `video-index.v2.json` 的老用户（从未手动删过 `index.v2.json`），冷启执行 `runDefaultRepoSeeding` 时保留其原有仓与已装扩展，并自动补齐缺失的 `fullCatalogUrl` 找回全部官方漫画源。
- **官方仓专属 HTTPS CDN 传输镜像回退与 SHA-256 红线**：
  - `DefaultExtensionRepos.transportCandidatesFor(Uri canonicalUri)` 严格限定**仅对官方前缀** `https://raw.githubusercontent.com/niancapy/cadence-extensions/main/<subpath>`（仅 HTTPS、默认端口、无 userinfo/query/fragment、拒绝 `..` 及编码路径穿越）按序返回 `[canonicalUri, https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/<subpath>]`；任意第三方仓库严格原样返回 `[canonicalUri]`，绝不擅自改写域名；
  - `PluginRepositoryService` 的索引拉取（`_fetch`）与 Spec v2 脚本下载（`_download`）仅在传输层遇到连接/超时/5xx `DioException` 时透明回退到官方 jsDelivr 镜像，**逻辑主键 `repoUrl` 保持规范 `raw.githubusercontent.com` 不变**；镜像拉取的脚本字节仍强制执行完整 64 位十六进制 `sha256` 校验与写盘前 NSFW 双重原子复核，任何 1 字节篡改立即拒收且零落盘。
- **批量读取启停配置（`readAllEnablements`）**：
  - `PluginRepositoryService.readAllEnablements()` 先单次调用 `_storage.getKeys()` 过滤 `plugin.enabled:` 前缀，仅读取实际落盘的用户启停记录，避免对 1,276+ 扩展目录执行 O(N) 串行平台通道读盘，显著降低冷启与首次订阅耗时。
- **逐 URL 一次性种子、可观测状态机（`DefaultRepoSeedState`）与一键恢复**：
  - 持久化键 `cadence_seeded_default_repos_v1` 按规范化 URL 粒度记录已种子的内置仓，严格遵守 HTTPS 无片段校验、Spec v2 订阅阶段 **0 次脚本下载**与 `showNsfw == false` 默认隐藏硬隔离；用户手动删除官方仓后，因该 URL 已记入种子键，冷重启绝不回弹；若本地存储损坏（`isStorageCorrupted == true`），直接跳过并保持零网络、零落盘；
  - 应用入口 [main.dart](../../../client/lib/main.dart) 通过 `await _pluginHub.runDefaultRepoSeeding(isCancelled: () => !mounted)` 驱动初始化，将种子生命周期暴露为 `DefaultRepoSeedState`（`idle` / `seeding` / `ready` / `failed` + 脱敏中文 `errorMessage`）；
  - 网络不可达导致失败时，失败 URL 不写入种子键，界面（`ExtensionsTabView` 与 `ExtensionReposPanel`）展示可关闭柔和提示横幅及同会话「立即重试」（`retryDefaultRepoSeeding`）；当用户曾手动删光官方仓，可在仓库管理页通过「一键恢复官方扩展仓」（`restoreOfficialRepository`，显式绕过旧种子标记并在成功后重新写回）随时找回；
  - 离线行为、CDN 回退、防篡改与老用户补齐由 [default_extension_repos_test.dart](../../../client/test/core/plugin/default_extension_repos_test.dart)、[extensions_chip_and_seed_ux_test.dart](../../../client/test/features/plugins/extensions_chip_and_seed_ux_test.dart) 与 [e2e_v041_android_feedback_test.dart](../../../client/test/e2e_v041_android_feedback_test.dart) 覆盖。
- **规范官方命名与芯片短名消歧**：`DefaultExtensionRepos.resolveDisplayName` 对官方全量仓统一展示 `Cadence 官方扩展仓`（与纯视频仓并存时为 `Cadence 官方扩展仓（全量）`）、对纯视频仓无论单仓还是双仓统一展示 `Cadence 官方影视仓（纯视频）`，彻底根除因上游 `--merge-into` 复用 `repo.name` 而将纯视频仓误标为 `Cadence Keiyoushi Converted Repo` 的问题；`DefaultExtensionRepos.shortChipLabel` 提供紧凑芯片名（`官方扩展仓` / `官方影视仓`），`formatRepoSubtitle` 对同 host 仓库展示 `host/…/<filename>`。

## 六、小果影视源（`guoapp` `api: 1` / `api: 2`）兼容运行与四入口直导

为在零新增第三方依赖与零服务端改动前提下原生运行未修改的 `guoapp` 同步 CommonJS 影视源模块，Spec v2 在 `PluginManifest` 与 `RepoMetadata` 中分别向后兼容扩展了可选字段 `engine`（默认 `'cadence'`，小果源为 `'guoapp'`）与 `repoFormat`（默认 `'cadence'`，小果仓库为 `'guoapp'`），并建立完整兼容链路：

- **四入口直导与按需懒安装**（[plugin_repository_service.dart](../../../client/lib/core/plugin/plugin_repository_service.dart)、[guoapp_models.dart](../../../client/lib/core/plugin/guoapp_models.dart)、[guoapp_zip_reader.dart](../../../client/lib/core/plugin/guoapp_zip_reader.dart)）：
  1. **HTTPS `index.json`（`format: 1`）在线仓库**：`subscribe()` 自动识别并归一化为 Spec v2 懒安装目录（订阅与刷新保持 **0 次**脚本/清单下载）；按需安装与更新时强制同源 HTTPS 拉取 `manifest.json` 与 `main.js`、强校验双文件 64 位 SHA-256 及 `adult`/`nsfw` 一致性，封装为 `guoapp-bundle-v1` 落盘；
  2. **HTTPS `.zip` 模块包直导**：严格校验 HTTPS + 公网 DNS 解析（防 SSRF）+ 禁重定向 + `<= 8 MiB` 流式下载，经纯 Dart `GuoappZipReader`（`ZLibDecoder(raw: true)`、CRC-32、条目上限 128、流式解压计数防 Zip-Bomb、拒绝对路径/`..`/符号链接/加密项防 Zip-Slip）提取并展示安全预览后确认导入；
  3. **桌面端本机 `.zip` 路径导入**与**粘贴 `manifest.json` + `main.js` 导入**：复用同一预览与零网络 QuickJS 导出校验流程，严守 `showNsfw == false` 限制级硬拦截与落盘前原子代次复核。
- **同步 QuickJS Worker Isolate 与随机口令回环 RPC**（[guoapp_isolate_engine.dart](../../../client/lib/core/plugin/guoapp_isolate_engine.dart)、[guoapp_host_bridge.dart](../../../client/lib/core/plugin/guoapp_host_bridge.dart)、[guoapp_network_guard.dart](../../../client/lib/core/plugin/guoapp_network_guard.dart)、[js_plugin_runtime.dart](../../../client/lib/core/plugin/js_plugin_runtime.dart)）：
  - `JsPluginRuntime` 对 `engine == 'guoapp'` 或 `guoapp-bundle-v1` 透明路由至独立 Worker `Isolate` + `QuickJsRuntime2(64 MiB)`，本地同步执行 CPU/加密/HTML/缓存，并通过仅绑定 `127.0.0.1:0` 且逐帧常量时间校验 256-bit 随机口令的帧协议同步 RPC（请求 `<= 4 MiB`、响应 `<= 8 MiB`）桥接主 Isolate `Dio` 与按 `(repoUrl, pluginId)` 隔离的 `SharedPreferencesAsync`（`guoapp.state:*` / `guoapp.dynhosts:*`）；
  - `GuoappNetworkGuard` 对静态 `hosts`、`api: 2` `dynamicHosts`、所有请求/重定向跳及最终播放流地址统一执行白名单与全链路公网 IP / SSRF 校验，跨源重定向剥离敏感头；
  - 确定性逻辑键 `GuoappKeyCodec`（`g1:<base64url>`，零 URL 泄漏）无缝适配房间 `LOAD_MEDIA` 与冷房 `detail` 自动回补；登录受限、CENC/HLS-Key 加密流与越权域名返回固定脱敏中文提示；取消、超时、关 NSFW、停用、卸载、退订或移除本地源时立即中止 `Dio`、关闭端口、击杀 Worker Isolate 并同步清理对应 `guoapp.state:*` 与 `guoapp.dynhosts:*`。
  - **语种归一化与详情元数据透传**：`GuoappManifest` 与 `GuoappIndexEntry` 依次解析可选 `lang` / `language` / `locale` 字段并经 `ExtensionLanguageCatalog.tryNormalizeOptionalTag` 校验归一（拒绝控制字符与非法标签，缺失回落 `'zh'`）；`GuoappIsolateEngine._parsePageResult`（热门/最新/搜索列表）与 `_parseAndCacheDetail` 均校验并透传 `coverHeaders`/`coverReferer`/`coverTransform`（支持同源继承与跨源清空），详情另提取 `year`/`tags`/`status` 至统一 `MediaDetail`；当模块未声明搜索能力（`!supportsSearch`）时，扩展详情与单源搜索页展示明确引导提示。
- **测试回归**：覆盖 [guoapp_models_and_zip_test.dart](../../../client/test/core/plugin/guoapp_models_and_zip_test.dart)、[guoapp_network_guard_test.dart](../../../client/test/core/plugin/guoapp_network_guard_test.dart)、[guoapp_isolate_runtime_test.dart](../../../client/test/core/plugin/guoapp_isolate_runtime_test.dart)、[guoapp_repository_lazy_install_test.dart](../../../client/test/core/plugin/guoapp_repository_lazy_install_test.dart)、[video_parity_and_lang_models_test.dart](../../../client/test/core/plugin/video_parity_and_lang_models_test.dart)、[e2e_guoapp_video_import_wiring_test.dart](../../../client/test/e2e_guoapp_video_import_wiring_test.dart) 与 [video_parity_and_mihon_badges_e2e_test.dart](../../../client/test/features/plugins/video_parity_and_mihon_badges_e2e_test.dart)。
