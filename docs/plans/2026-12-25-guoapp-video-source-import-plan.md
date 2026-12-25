# Cadence 接入 `Xanerix/guoapp` 影视源直导与兼容运行施工计划（2026-12-25）

> 架构调研与零文件重叠多轨并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审计后归档，不留临时草稿。

- **目标与验收标准**：
  1. **原生直导与兼容运行 `Xanerix/guoapp`（小果影视）JS 站源模块（`api: 1` & `api: 2`）**：在 Cadence 现有「扩展」与「扩展仓库管理」体系内直接支持全部 4 种零依赖导入通道——① **订阅 HTTPS `guoapp` 在线模块仓库 `index.json`（`format: 1`）**（保持 0 脚本下载懒加载 + `manifest.json`/`main.js` 双文件 SHA-256 强校验）；② **HTTPS `.zip` 模块包链接直导**（纯 Dart `ZLibDecoder` 解压 + Zip-Slip / Zip-Bomb / CRC32 防护）；③ **粘贴 `manifest.json` + `main.js` 导入**；④ **桌面端本机 `.zip` 文件路径导入**（不引入 `file_picker`）。
  2. **零新增依赖的同步 QuickJS Worker Isolate 宿主**：针对 `guoapp` 模块为**同步 CommonJS**（调用同步 `host.*`）而 Cadence 现有 `JsPluginRuntime` 为异步 `cadence.*` 的底层差异，以专用 Dart `Isolate` + 既有 `QuickJsRuntime2(64 MiB)` + 仅绑定 `127.0.0.1` 临时端口且校验 256-bit 随机口令的帧协议同步 RPC 桥接主 Isolate `Dio` / `SharedPreferencesAsync`，无需 Go 原生核心、无需 AST 同步转异步编译、100% 原生运行未修改的 `guoapp` 模块。
  3. **100% 无缝融入 Cadence 全媒体与全模式链路**：通过 `JsPluginRuntime` 透明路由与确定性逻辑键编码（`g1:<base64url>`，零 URL 泄漏），导入的 `guoapp` 影视源自动接入「图源（最近使用/置顶/语言分组）」「扩展（1,243+ 虚拟化/单装/更新/卸载/扩展详情）」「全局跨源搜索（并发 ≤ 4 + `CancelToken`）」「单源浏览（热门/最新/搜索）」「`VideoDetailPage`」「`WatchPage` 缓冲与下一集预解析」「情侣房/多人房 `LOAD_MEDIA` 同看与即时撤权」，不造平行轮子。
  4. **10 条锁死红线 100% 守恒**：零新增 `client/pubspec.yaml` / `client/pubspec.lock` 依赖、零 `server/**` / `shared/**` 改动、仓库与 `.zip` 下载严格 HTTPS + 双文件 SHA-256、模块运行期 `manifest.hosts` + `dynamicHosts` 白名单与全链路 SSRF 硬拦截、NSFW 默认关闭硬隔离与即时撤权、Worker Isolate 超时/取消即刻 `kill` 杜绝死循环与端口泄漏、绝不内置任何具体第三方站点域名/密钥、4 视口（含 48dp Android 三键栏）+ `0×0`/`10×10` 预热恢复 + 明暗双主题零溢出、统一跨媒体文案（禁「片源」「同看」）、零文件重叠并行施工。
- **当前状态**：规划基线为分支 `念念/plan-guoapp-video-import` @ `38cfc70`，上游源码调研基准为 `Xanerix/guoapp` @ `a82a327b604cb68e9b80ef14aa0c04c3a447ec06`（短 SHA `a82a327`）。本轮仅交付本施工计划与 [开源参考](../architecture/oss-references.md) 更新，零业务代码与依赖锁文件改动。

## 进度

- [x] 通读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md)、[界面设计](../architecture/subsystems/ui-design.md)、[开源参考](../architecture/oss-references.md)、[REVIEW.md](../../REVIEW.md)，并运行 `node scripts/rule-index.mjs for client/lib/core/plugin client/lib/features/plugins tools` 核查路由规则。
- [x] 隔离浅克隆并源码级研读 `Xanerix/guoapp@a82a327b604cb68e9b80ef14aa0c04c3a447ec06` 全部站源模块加载器、索引、安装器、同步 `goja` 宿主、动态域名防护与 UI 入口，同时实测普查上游公开社区模块索引（19 个模块）的真实 API 与播放形态分布。
- [x] 与协调器拍板确认 3 项架构边界（零依赖四入口、HTTPS + 全链路 SSRF 与随机口令回环防线、按 YAGNI 纯客户端直导与脱敏夹具 E2E）。
- [x] 同步更新 [开源参考](../architecture/oss-references.md)，冻结跨轨 Dart 契约、零重叠三波四轨文件归属矩阵、量化验收门槛与独立 `REVIEW.md` 对抗审阅清单。
- [ ] **Wave 1 — Track A**：`guoapp` 模型与 `g1:` 逻辑键编解码、纯 Dart 防 Zip-Slip/Zip-Bomb 解压器、全链路 SSRF 与域名白名单守卫、`PluginManifest`/`RepoMetadata` 兼容扩展与原始字节 AES 辅助原语。
- [ ] **Wave 2（100% 并行，零重叠）— Track B & Track C**：Track B（`127.0.0.1` 随机口令同步 RPC 桥 + QuickJS Worker Isolate 同步 `host.*` 运行时 + `JsPluginRuntime` 透明路由 + 脱敏夹具与真实 QuickJS 测试）与 Track C（纯 UI 零依赖 `GuoappImportPanel` + `GuoappModulePreviewCard` 四视口与预热测试）。
- [ ] **Wave 3 — Track D**：`PluginRepositoryService` 在线 `format: 1` 懒加载仓库与本地直导接线 + `PluginHubController` / `main.dart` / `plugin_hub_sheet.dart` / `extension_repos_sheet.dart` / `extension_details_panel.dart` 集成 + 全链路回环 E2E + 子系统文档同步。
- [ ] **Wave 4 — 集成收口**：全量 `make verify`、`node scripts/rule-index.mjs check`、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，以及执行 `compound-lessons` 收口。

---

## 一、`Xanerix/guoapp@a82a327` 真实影视源生态深度剖析

### 1.1 关键事实纠正：非 MacCMS / TVBox JSON，而是独立 JS 站源模块协议

经逐行核查 `Xanerix/guoapp@a82a327b604cb68e9b80ef14aa0c04c3a447ec06` 源码（`DEVELOPMENT.md`、`CONTRIBUTING.md`、`native/core/module_*.go`、`native/core/models.go`、`native/core/provider_*.go`、`lib/source_modules.dart`、`lib/ui/modules/modules_page.dart`、`native/module_example/jsexample/*`），`guoapp` **不包含** MacCMS `provide/vod` 或 TVBox/CatVod 规则解析器，其唯一影视源机制为 **运行时加载的 JS 站源模块生态（`api: 1` 与 `api: 2`）**，通过三种形态分发：

| 分发形态 | 结构与协议规格（源自上游源码实证） | 大小与安全约束 |
| --- | --- | --- |
| **1. 在线模块仓库索引（`index.json`）** | `{"format": 1, "modules": [{ "id", "name", "version", "description", "api": 1\|2, "adult": bool, "repo": "owner/name", "tag": "vX.Y.Z", "sha256": { "manifest.json": "<64-hex>", "main.js": "<64-hex>" } }]}`；同 `id` 允许多 `api` 槽位并存，择优取支持的高 `api` 与新版本。 | 索引 `<= 1 MiB`；按 `repo` + `tag` 拉取 `manifest.json` 与 `main.js`，**双文件均强校验 64 位小写 SHA-256**（`native/core/module_index.go:53-77`）。 |
| **2. 单源模块包（`.zip`）** | 标准 ZIP 归档，根目录或唯一一层子文件夹内包含 `manifest.json` 与 `main.js`，其余文件忽略。支持本地文件与下载地址导入（`native/core/module_install.go:304-354`）。 | 整包 `<= 8 MiB`、`manifest.json <= 64 KiB`、`main.js <= 4 MiB`；预览页展示访问域名、动态域名警告与能力后再确认安装。 |
| **3. 本地解包目录 / 源码对** | `manifest.json` + `main.js` 成对存在，目录名与 `manifest.id` 一致。 | `manifest.id` 匹配 `^[a-z0-9][a-z0-9_-]{0,31}$`，`runtime` 固定 `"js"`，`adult` 必填布尔值。 |

### 1.2 `manifest.json` 与 `main.js` 完整字段与生命周期契约

- **`manifest.json` 核心字段**（`native/core/module_loader.go:57-88`）：
  - **必填**：`id`（`^[a-z0-9][a-z0-9_-]{0,31}$`）、`name`（非空）、`version`（`^\d+\.\d+\.\d+$`）、`runtime`（仅 `"js"`）、`api`（`1` 或 `2`）、`adult`（必填 `boolean`）。
  - **网络权限**：`hosts: string[]`（静态允许域名，支持 `*.example.com` 通配子域名）；可选 `dynamicHosts`（仅 `api: 2`，含 `mode: "discovered" | "script"`、`sources`、`max` 默认 4 上限 8、`httpsOnly` 默认 `true`、`includeSubdomains` 默认 `false`）。
  - **能力与可选描述**：`capabilities`（枚举：`search`、`account`、`suggestions`、`recommendations`、`danmaku`、`devices`、`rankings`、`seasons`、`cover`、`coverDecrypt`、`metadata`、`catalogState`、`mediaAuth`）、`description`、`baseUrl`、`aliases`、`hostSuffixes`、`allowEmptyCatalog`、`noHostRotation`、`keepDetailEpisodes`、`continuousFeed`、`rankings`、`searchCategories`、`mediaAuthPaths`。
- **`main.js` 执行环境与导出函数**（`native/core/module_script.go`、`module_host.go`）：
  - 运行模型：**同步 CommonJS**，由宿主包裹在 `(function(module, exports, host) { ... })` 中求值；**禁止异步函数返回 `Promise`**（无浏览器/Node 全局 `fetch`/`URL`/`Buffer`/`atob`/`TextEncoder`）。
  - **核心导出**：
    - `categories(force)` → `Category[] | { items: Category[], incomplete?: boolean }`
    - `catalogPage(page, category)` → `{ items: Drama[], hasMore: boolean, warning?: string }`
    - `search(page, query, category?)`（声明 `search` 时调用）→ `{ items: Drama[], hasMore: boolean, warning?: string }`
    - `detail(sourceId)` → `{ drama: Drama, chapters: Chapter[] }`
    - `resolveMedia(task)`（接收 `{ dramaId, dramaTitle, chapter, index, total, outPath }`）→ `ProviderMedia { url, referer?, playlist?, credentials?: { cookie, origin, referer, userAgent, expiresMs, omitFetchMetadata }, hlsKey?, cencKey?, quality?, durationMs?, variants?: ProviderMedia[] }`
    - 可选：`validCategory(category)`、`coverAddress(drama, sourceId)`、`coverDecrypt(address)`（`api: 2`）等。
- **上游真实社区模块生态普查结果**（普查公开 `index.json` 全部 **19 个模块**，不将任何具体站点域名或密钥入库）：
  - **API 与分级分布**：`api: 1` 占 18/19、`api: 2` 占 1/19；安全源（`adult: false`）5 个、限制级（`adult: true`）14 个；16/19 声明 `search`，3/19 为纯目录源。
  - **播放与特殊能力分布**：**18/19 无需 CENC/HLS-Key 私有解密**（仅 1 个使用）、**18/19 无需站点账号登录**（仅 1 个使用）、**18/19 无需 `mediaAuth`**（仅 1 个使用）；绝大多数直接返回标准 `http(s)://` 的 HLS（`.m3u8`）或 MP4 地址并附带 `referer` / `credentials` 请求头，与 Cadence 现有 `PlayStreamSource { url, format, httpHeaders }` + `media_kit` 播放链路天然 1:1 契合。
  - **高频 `host.*` 调用统计**：`host.source` / `dramaId` / `chapterId`（19/19）、`parseUrl`（18）、`fetch`（13）、`resolveUrl`（13）、`cacheGet` / `cacheSet`（13）、`utf8Encode` / `utf8Decode`（12/11）、`fetchText`（11）、`exclusive`（10）、`prepareWebMedia`（9）、`base64Decode` / `base64Encode`（8/2）、`parseHtml`（8）、`loadState` / `saveState`（7）、`hexEncode` / `hexDecode`（7/3）、`preserveIntegers`（6）、`randomBytes`（6）、`sha256` / `md5`（5/2）、`aesCbcDecrypt` / `aesCbcEncrypt`（5/2）、`log`（4）、`fetchPlaylist`（4）、`finishMedia`（3）、`reserve` / `preferredSite` / `resolveRedirects` / `sleep` / `gzip` / `gunzip` / `retries`（各 1）。

---

## 二、总体架构设计与核心权衡

### 2.1 为什么选择「专用 Dart Isolate + `QuickJsRuntime2` 同步 `host.*` + 随机口令 `127.0.0.1` 回环 RPC」

| 方案对比 | 零新增依赖 | 兼容未修改 `guoapp` 模块 | 防 UI 卡顿 & 即时撤权 | 维护成本与复杂度 | 结论 |
| --- | --- | --- | --- | --- | --- |
| **A. Worker Isolate + `QuickJsRuntime2` + 随机口令 `127.0.0.1` 同步 RPC（采用）** | **是**（纯 `dart:io` `ServerSocket` / `RawSynchronousSocket` + 既有 `quickjs_engine` / `dio` / `html` / `crypto`） | **100%**（直接执行同步 CommonJS + `host.*`） | **极佳**（阻塞仅在后台 Isolate 线程；撤权/超时直接 `isolate.kill(immediate)` + 断 Socket） | **低且边界极清晰** | **采纳** |
| B. 将同步 JS 静态 AST 转译为 `async/await` Spec v2 | 是 | 脆弱（`.map`/`.sort`/动态分派/闭包含同步 IO 极易漏转或破坏语义） | 一般 | 高（需在 Dart 内手写完整 JS AST 解析器与调用图染色器） | 排除 |
| C. 引入 Go 原生核心（FFI `goja`） | **否**（新增 5 端原生编译工具链与构建矩阵） | 100% | 好 | 极高（破坏 Cadence 轻量化构建与零依赖红线） | 排除 |

### 2.2 端到端架构与数据流

```mermaid
flowchart TD
    subgraph UI["UI 入口（完全复用 Mihon 扩展工作台）"]
        RepoSheet["ExtensionReposSheet / 添加仓库弹窗\n直接输入 HTTPS guoapp index.json"]
        ImportSheet["本地导入弹窗 双段切换\n[Cadence 脚本 | 小果影视源 (guoapp)]\nHTTPS .zip / 粘贴 manifest+main.js / 桌面 .zip 路径"]
        Browse["SourcesTab / ExtensionsTab / GlobalSearch /\nExtensionBrowse / VideoDetail / WatchPage / Room"]
    end

    subgraph Core["核心服务与校验层（Main Isolate）"]
        Zip["GuoappZipReader\n纯 Dart ZLibDecoder(raw)\nZip-Slip / Zip-Bomb / CRC32"]
        Guard["GuoappNetworkGuard\nhosts + dynamicHosts 白名单\n全链路 SSRF / DNS 公网校验 / 跨源去头"]
        RepoSvc["PluginRepositoryService\n自动识别 format:1 懒安装仓库\n双文件 SHA-256 + NSFW 硬隔离"]
        Bridge["GuoappHostBridge\n127.0.0.1:0 临时端口 + 256-bit 随机口令\nDio(CancelToken) + 作用域隔离 SharedPreferencesAsync"]
    end

    subgraph Worker["专用 Worker Isolate（64 MiB QuickJS 沙箱）"]
        QJS["QuickJsRuntime2 + 同步 host.* 垫片\nCPU/加密/HTML/缓存本地同步执行\n网络/存储通过 RawSynchronousSocket 同步 RPC"]
        Mapper["GuoappAdapter\nDrama/Chapter/ProviderMedia <-> Cadence\ng1:<base64url> 逻辑 ID + 冷房 detail 回补"]
    end

    RepoSheet --> RepoSvc
    ImportSheet --> Zip --> RepoSvc
    RepoSvc -->|"engine == 'guoapp'\n透明路由"| QJS
    QJS <-->|"帧协议 + 256-bit Token\n上限 4MiB/8MiB"| Bridge
    Bridge --> Guard
    QJS --> Mapper --> Browse
```

### 2.3 生命周期、冷房间同步与异常映射详设

1. **逻辑键编码（红线 3：严禁向房间/书签/日志写入任何 URL）**：
   - `GuoappKeyCodec.encode(raw)` → `'g1:' + base64Url.encode(utf8.encode(raw)).replaceAll('=', '')`
   - `GuoappKeyCodec.decode(key)` → 严格校验 `'g1:'` 前缀、`^[A-Za-z0-9_-]+$`、长度上限 `2048` 字节与合法 UTF-8。
   - 满足 [protocol.v1.json](../../shared/protocol/protocol.v1.json) 的 `ComicKey` / `LogicalID` 与 Dart `comicId()` / `logicalEpisodeId()` 校验，跨端完全确定一致，**零 Go 服务端改动**。
2. **`guoapp` 方法 → Cadence Spec v2 视频契约映射**：
   - **`getPopular(page)`**：先调用 `categories(false)`（单会话缓存），择优取默认分类（若 `validCategory("")` 返回 `true` 且首屏非空则用 `""`，否则取首个分类 ID），调用 `catalogPage(page, categoryId)`，返回 `{ items, hasNextPage: res.hasMore }`。
   - **`getLatest(page)`**：从 `categories(false)` 优先匹配名称含 `最新 / 最近 / 更新 / 全部` 的分类（未命中则退回第 2 分类或首分类），调用 `catalogPage(page, categoryId)`。
   - **`search(keyword, page)`**：若模块声明 `"search"` 且导出 `search` 函数，调用 `search(page, keyword)`；未声明 `"search"` 的纯目录源安全返回 `{ items: [], hasNextPage: false }`，不阻断全局跨源搜索。
   - **`getDetail(mediaId)`**：解码 `sourceId = GuoappKeyCodec.decode(mediaId)` → 调用 `detail(sourceId)` → 将 `chapters` 映射为 `MediaDetail(lines: [PlayLine(name: manifest.name, episodes: ...)])`；每集 `epId = GuoappKeyCodec.encode(uniqueChapterId)`（碰撞时在编码前追加 `#<index>` 消歧）；本地内存 LRU 缓存（上限 16 部剧、TTL 10 分钟，按 `(repoUrl, pluginId, mediaId)` 隔离）暂存原始 `Chapter` 与 `drama` 元数据。
   - **`getStream(mediaId, epId)`**：优先命中本机内存详情缓存；**未命中时（如情侣房/多人房冷进房收到 `LOAD_MEDIA`）自动在本地补调 `detail(sourceId)` 重建章节映射**，查得对应 `Chapter` 后组装 `Task` 调用 `resolveMedia(task)` → 合并 `referer` 与 `credentials`（`userAgent`/`referer`/`origin`/`cookie`，经 `pluginHeaders` 校验）输出 `PlayStreamSource { url, format, httpHeaders }`。若 `media.url` 为空且 `media.variants` 非空，择优取最高 `quality` 的合法公网流地址。
3. **不支持特性的清晰脱敏中文提示（绝不静默吞错或泄漏原始异常）**：
   - 脚本抛出带 `loginRequired: true` 的错误 → 映射为 `PluginCallError(PluginFailure.guoappLoginRequired)`（固定文案：`该影视源需要登录站点账号，当前版本暂不支持账号登录模块`）；
   - `resolveMedia` 返回非空 `cencKey` 或 `hlsKey` → 映射为 `PluginCallError(PluginFailure.guoappEncryptedStream)`（固定文案：`该剧集使用站点私有加密流（CENC/HLS-Key），当前版本暂不支持播放`）；
   - `manifest.hosts` 越权或 SSRF 拦截 → 映射为 `PluginCallError(PluginFailure.guoappHostDenied)`（固定文案：`该影视源尝试访问未声明或受限的网络地址，已被安全策略拦截`）；
   - 其他脚本/超时/网络错误 → 复用既有 `PluginFailure` 11 类脱敏中文提示，绝不暴露 URL、Cookie、密钥或堆栈。

---

## 三、10 条锁死红线与纵深安全防线

| 红线 | 硬性约束与实现落点 |
| --- | --- |
| **1. 零新增第三方依赖** | **严禁修改 `client/pubspec.yaml` 与 `client/pubspec.lock`**。ZIP 解压纯 Dart `dart:io` `ZLibDecoder(raw: true)` 实现；同步 RPC 纯 `dart:io` `ServerSocket` + `RawSynchronousSocket` 实现；HTML/加密/HTTP/JS 全部复用既有 `html`、`crypto`、`dio`、`quickjs_engine`、`plugin_crypto.dart`。 |
| **2. 零服务端/协议改动** | **严禁修改 `server/**` 与 `shared/**`**。`g1:` 逻辑 ID 完全符合既有 `protocol.v1.json` 校验，共看信令零变更。 |
| **3. 仓库与 `.zip` 严格 HTTPS + 双 SHA-256** | `guoapp` 在线 `index.json` 订阅、文件下载与 `.zip` 链接导入均强制 `scheme == 'https'`、禁 `userInfo`、禁 `#fragment`、禁控制字符、禁重定向（`followRedirects: false`）。在线索引安装/更新采用同源路径解析（`raw.githubusercontent.com/<repo>/<tag>/<file>`、`*.jsdelivr.net/gh/<repo>@<tag>/<file>` 或自托管同源相对路径），强制核对 **`manifest.json` 与 `main.js` 双文件 64 位 SHA-256**，再校验 `manifest.json` 内 `id`/`name`/`version`/`api`/`adult` 与索引条目完全一致，失配即刻丢弃零落盘。 |
| **4. 纯 Dart ZIP 安全防护** | `GuoappZipReader` 强制校验：归档总大小 `<= 8 MiB`、Central Directory 条目数 `<= 128`、解压 `manifest.json <= 64 KiB`、`main.js <= 4 MiB`、解压流式逐块计数（绝不轻信头部声明长度防 Zip-Bomb）、拒绝加密项/符号链接/驱动器盘符/绝对路径/`..`/NUL 防 Zip-Slip、逐文件校验 CRC-32、只提取根目录或唯一一层子目录下的 `manifest.json` + `main.js`。 |
| **5. 全链路 SSRF 与域名白名单防护** | `GuoappNetworkGuard` 对 **`manifest.hosts`、`dynamicHosts`（`discovered` 与 `script`）、所有 `host.fetch`/`fetchText`/`fetchPlaylist`/`resolveRedirects`/`prepareWebMedia`/`finishMedia` 请求、每一跳重定向目标（上限 5 跳）以及最终播放流 URL** 执行严格 SSRF 检查：拒绝 `localhost`、`*.localhost`、`*.local`、`*.localdomain`、`*.internal`、`*.intranet`、`*.corp`、`*.home`、`*.lan`、`*.arpa`、`*.invalid`、`*.test`、`*.example`，并在实际发起请求前通过 DNS 解析校验全部目标 IP 均为公网地址——硬拒绝 `127.0.0.0/8`、`0.0.0.0/8`、`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`、`169.254.0.0/16`、`100.64.0.0/10`、`::`、`::1`、`fe80::/10`、`fc00::/7`、IPv4 映射 IPv6（`::ffff:0:0/96`）及多播/保留段；跨源重定向强制剥离 `Authorization`/`Cookie`/`Proxy-Authorization`/`X-Api-Key`/`X-Auth-Token`/`X-Preview-Token`。 |
| **6. 回环同步 RPC 隔离与防泄漏** | `GuoappHostBridge` 严格绑定 `InternetAddress.loopbackIPv4`（`127.0.0.1`）临时端口 `0`，会话级 256-bit `Random.secure()` 强随机口令逐帧常量时间比对，口令不符立即断开无响应；请求帧上限 `4 MiB`、响应帧上限 `8 MiB`；任何 `CancelToken` 取消、30s 超时、停用/卸载/删库/关 NSFW 均立即取消主 Isolate `Dio` 请求、关闭 `ServerSocket` 并执行 `isolate.kill(priority: Isolate.immediate)`，零僵尸 Isolate、零端口泄漏。 |
| **7. NSFW 默认关闭硬隔离** | 沿用 `showNsfw` 默认 `false`（绝不持久化开启）；`guoapp` 模块 `adult: true` 严格映射为 `nsfw: true` + `contentWarning: 'nsfw'`；`showNsfw == false` 时：在线仓库索引中的成人源不可见且不计入仓库/筛选/提示计数、拒绝 `installPlugin`/`ensureInstalled`/房间对齐、拒绝本地直导限制级模块并清晰提示；运行期间关闭 `showNsfw` 立即中止所有成人源下载、RPC 与 Worker Isolate 并清空扩展详情/搜索/浏览状态。 |
| **8. 即时撤权与作用域隔离** | 所有 `host.loadState`/`saveState` 与 `dynamicHosts` 持久化键严格按 `(repoUrl, pluginId)` 隔离；停用、卸载、退订仓库或移除本地源立即递增 `registrationGeneration`、中止在途浏览/全局搜索/流解析/下一集预解析并阻断房间 `LOAD_MEDIA`；单源缓存清理与移除本地源同步清理对应 `guoapp_state` 与 `guoapp_dynhosts` 键。 |
| **9. 零内置第三方站点与纯脱敏测试** | **严禁**把任何具体盗版/第三方站点域名、签名密钥或真实 `guoapp-modules` 脚本写死为内置源或提交入库；全部单测与 E2E 使用自造脱敏夹具 + 本机回环 Mock Server + 真实 QuickJS 执行。 |
| **10. 四视口、预热保护与统一文案** | 全部新增与修改弹窗/面板覆盖 `390×844`（含 48dp Android 底部 `viewPadding`）、`844×390`（含键盘 `viewInsets.bottom` 避让）、`768×1024`、`1280×800` 及 `0×0`/`10×10` 预热恢复（`< 260×120` 延迟构建），明暗双主题零溢出；文案统一使用「影视 / 漫画 / 扩展 / 图源 / 小果影视源」，**严禁出现「片源」「同看」**。 |

---

## 四、冻结的跨轨 Dart 契约（各轨严禁私改签名）

### 4.1 持久化键名与序列化约定

| 持久化位置 | 键名 / 字段 | 格式与向后兼容约束 |
| --- | --- | --- |
| `PluginManifest`（`plugin_models.dart`） | `engine`（默认 `'cadence'`） | 枚举 `'cadence' \| 'guoapp'`；`toJson()` 仅当 `engine != 'cadence'` 时输出 `'engine': engine`，确保既有 Spec v1/v2 JSON 字节零变化。 |
| `RepoMetadata`（`plugin_models.dart`） | `repoFormat`（默认 `'cadence'`） | 枚举 `'cadence' \| 'guoapp'`；`fromJson` 缺省回退 `'cadence'`，100% 兼容老 `cadence_repo_meta_v1` 存档。 |
| `PluginRepositoryService` | `plugin.index:<repoUrl>` | 订阅 `guoapp` `format: 1` 索引时，持久化为标准化内部封装 `{ "schemaVersion": 2, "repoFormat": "guoapp", "repo": {...}, "plugins": [...], "_guoappEntries": { "<id>": { "repo": "...", "tag": "...", "api": 1, "manifestSha256": "...", "mainJsSha256": "..." } }, "_installed": {...} }`，直接复用 Spec v2 全部懒安装、撤权与升级逻辑。 |
| `PluginRepositoryService` | 缓存脚本载荷 (`plugin.script:...` / `plugin.local:<id>`) | `guoapp` 模块统一封装为单行 JSON 字符串 `{"format":"guoapp-bundle-v1","manifest":{...},"code":"..."}`（含 `manifestSha256` / `mainJsSha256` 校验边界）。 |
| `SharedPreferencesAsync` | `guoapp.state:<json([repoUrl, pluginId, name])>` | `host.loadState` / `host.saveState` 持久化，严格按 `(repoUrl, pluginId)` 隔离，单值上限 `1 MiB`，最多 64 键/模块。 |
| `SharedPreferencesAsync` | `guoapp.dynhosts:<json([repoUrl, pluginId])>` | `api: 2` 动态域名持久化，携带策略 `fingerprint`（策略变更自动失效），卸载/退订/移除时同步清理。 |

### 4.2 Track A 导出给 Track B / C / D 的冻结签名

```dart
// === Track A: client/lib/core/plugin/guoapp_models.dart ===
@immutable
class GuoappDynamicHostPolicy {
  final String mode; // 'discovered' | 'script'
  final List<String> sources;
  final int max; // 1..8, default 4
  final bool httpsOnly; // default true
  final bool includeSubdomains;

  const GuoappDynamicHostPolicy({
    required this.mode,
    this.sources = const [],
    this.max = 4,
    this.httpsOnly = true,
    this.includeSubdomains = false,
  });

  bool get isScript => mode == 'script';
  bool get isDiscovered => mode == 'discovered';
  String get fingerprint; // SHA-256 of canonical policy fields
  factory GuoappDynamicHostPolicy.fromJson(
    Map<String, dynamic> json, {
    required int api,
    required List<String> staticHosts,
  });
  Map<String, dynamic> toJson();
}

@immutable
class GuoappManifest {
  final String id; // ^[a-z0-9][a-z0-9_-]{0,31}$
  final String name;
  final String version;
  final String description;
  final int api; // 1 | 2
  final bool adult;
  final List<String> hosts;
  final GuoappDynamicHostPolicy? dynamicHosts;
  final List<String> capabilities;
  final String baseUrl;
  final bool allowEmptyCatalog;
  final bool noHostRotation;
  final bool keepDetailEpisodes;
  final List<String> mediaAuthPaths;

  bool get supportsSearch => capabilities.contains('search');
  bool get requiresAccount => capabilities.contains('account');
  bool get usesMediaAuth => capabilities.contains('mediaAuth');

  static GuoappManifest parse(String rawJson);
  Map<String, dynamic> toJson();

  /// Converts to a Cadence Spec v2 video PluginManifest (`engine: 'guoapp'`).
  PluginManifest toPluginManifest({
    required String repoUrl,
    required String mainJsSha256,
  });
}

@immutable
class GuoappIndexEntry {
  final String id;
  final String name;
  final String version;
  final String description;
  final int api;
  final bool adult;
  final String repo; // owner/name
  final String tag;  // vX.Y.Z
  final String manifestSha256;
  final String mainJsSha256;

  /// Resolves same-origin HTTPS URL for 'manifest.json' or 'main.js'.
  Uri resolveFileUri(Uri indexUri, String fileName);
}

class GuoappIndexParser {
  static bool isGuoappIndex(Map<String, dynamic> decoded);
  static List<GuoappIndexEntry> parse(String rawJson);
}

@immutable
class GuoappModuleBundle {
  static const String bundleFormat = 'guoapp-bundle-v1';

  final GuoappManifest manifest;
  final String code;
  final String manifestSha256;
  final String mainJsSha256;

  const GuoappModuleBundle({
    required this.manifest,
    required this.code,
    required this.manifestSha256,
    required this.mainJsSha256,
  });

  static bool isEncodedBundle(String raw);
  static GuoappModuleBundle fromRawPair({
    required Uint8List manifestBytes,
    required Uint8List codeBytes,
    String? expectedManifestSha256,
    String? expectedMainJsSha256,
  });
  static GuoappModuleBundle decode(String encoded);
  String encode();
}

class GuoappKeyCodec {
  static const String prefix = 'g1:';
  static String encode(String raw);
  static String decode(String encoded);
}

// === Track A: client/lib/core/plugin/guoapp_zip_reader.dart ===
class GuoappZipReader {
  static const int maxArchiveBytes = 8 * 1024 * 1024;
  static const int maxEntries = 128;
  static const int maxManifestBytes = 64 * 1024;
  static const int maxMainJsBytes = 4 * 1024 * 1024;

  /// Pure-Dart ZIP extractor (Stored + DEFLATE via ZLibDecoder(raw: true)).
  /// Enforces CRC32, Zip-Slip, entry limit, and streaming Zip-Bomb limits.
  static ({Uint8List manifestBytes, Uint8List mainJsBytes}) extractModule(
    Uint8List zipBytes,
  );
}

// === Track A: client/lib/core/plugin/guoapp_network_guard.dart ===
typedef GuoappHostLookup = Future<List<InternetAddress>> Function(String host);

class GuoappNetworkGuard {
  GuoappNetworkGuard({
    required this.manifest,
    GuoappHostLookup? hostLookup,
    @visibleForTesting this.allowLoopbackForTest = false,
  });

  final GuoappManifest manifest;
  final bool allowLoopbackForTest;

  static bool isPublicIpAddress(InternetAddress address);
  static bool isBlockedHostname(String hostname);
  static String normalizePublicDynamicHost(String raw);

  /// Validates static/dynamic host allowlist + scheme/port/userInfo/SSRF.
  /// Returns `({Uri uri, bool isDynamic})` or throws `FormatException`.
  ({Uri uri, bool isDynamic}) checkAllowedUrl(
    String rawUrl, {
    Iterable<String> activeDynamicHosts = const [],
  });

  /// Performs DNS lookup and asserts every resolved IP is public (anti-rebinding).
  Future<void> verifyResolvedPublicIp(Uri uri);

  /// Validates a redirect target hop & returns whether cross-origin headers must be stripped.
  Future<({Uri nextUri, bool crossedOrigin, String? discoveredHost})>
      validateRedirectHop({
    required Uri startUri,
    required Uri currentUri,
    required String locationHeader,
    required int hopIndex,
    Iterable<String> activeDynamicHosts = const [],
  });

  /// Extracts candidate public hosts from discovered navigation responses.
  List<String> extractDiscoveredHosts(String body, String contentType);
}
```

### 4.3 Track B & Track C 导出给 Track D 的冻结签名

```dart
// === Track B: client/lib/core/plugin/guoapp_isolate_engine.dart ===
class GuoappIsolateEngine {
  GuoappIsolateEngine({
    required Dio dio,
    required SharedPreferencesAsync storage,
    required PluginManifest registration,
    required GuoappModuleBundle bundle,
    bool Function()? isAuthorized,
    GuoappHostLookup? hostLookup,
    @visibleForTesting bool allowLoopbackForTest = false,
  });

  /// Verifies bundle syntax & required CommonJS exports in isolated QuickJS
  /// without issuing any network requests.
  Future<void> verifyExports({CancelToken? cancelToken});

  Future<MediaPageResult> getPopular({int page = 1, CancelToken? cancelToken});
  Future<MediaPageResult> getLatest({int page = 1, CancelToken? cancelToken});
  Future<MediaPageResult> searchPage(
    String keyword, {
    int page = 1,
    CancelToken? cancelToken,
  });
  Future<MediaDetail> getDetail(String mediaId, {CancelToken? cancelToken});
  Future<PlayStreamSource> getStream(
    String mediaId,
    String epId, {
    CancelToken? cancelToken,
  });

  /// Immediately aborts in-flight Dio/RPC calls, closes 127.0.0.1 ServerSocket,
  /// and kills the worker Isolate.
  void dispose();
}

// === Track C: client/lib/features/plugins/widgets/guoapp_import_sheet.dart ===
enum GuoappImportMode { zipUrl, pasteSource, localZipPath }

@immutable
class GuoappImportPreview {
  final GuoappModuleBundle bundle;
  final String sourceHint; // sanitized origin label (e.g. host or file basename)
  final bool willOverwriteExisting;
  final String? existingVersion;

  const GuoappImportPreview({
    required this.bundle,
    required this.sourceHint,
    this.willOverwriteExisting = false,
    this.existingVersion,
  });
}

typedef GuoappPrepareZipUrlCallback = Future<GuoappImportPreview> Function(
  String httpsUrl,
);
typedef GuoappPreparePasteCallback = Future<GuoappImportPreview> Function({
  required String manifestJson,
  required String mainJs,
});
typedef GuoappPrepareLocalPathCallback = Future<GuoappImportPreview> Function(
  String filePath,
);
typedef GuoappCommitImportCallback = Future<PluginManifest> Function(
  GuoappModuleBundle bundle,
);

/// Multi-mode zero-dependency UI panel for importing a guoapp video module
/// (HTTPS .zip URL / Paste manifest.json + main.js / Desktop local .zip path)
/// with mandatory security preview (hosts, dynamicHosts risk, NSFW badge).
class GuoappImportPanel extends StatefulWidget {
  final bool showNsfw;
  final bool enableLocalPathMode;
  final GuoappPrepareZipUrlCallback onPrepareZipUrl;
  final GuoappPreparePasteCallback onPreparePaste;
  final GuoappPrepareLocalPathCallback? onPrepareLocalPath;
  final GuoappCommitImportCallback onCommitImport;
  final ValueChanged<PluginManifest> onImported;
  final VoidCallback? onCancel;

  const GuoappImportPanel({
    super.key,
    required this.showNsfw,
    this.enableLocalPathMode = true,
    required this.onPrepareZipUrl,
    required this.onPreparePaste,
    this.onPrepareLocalPath,
    required this.onCommitImport,
    required this.onImported,
    this.onCancel,
  });
}
```

### 4.4 稳定 `ValueKey` 契约（向后 100% 兼容既有测试）

| 区域 | 保留的既有 Key（严禁改动或删除） | 新增规范 Key |
| --- | --- | --- |
| 本地导入弹窗 | `local_plugin_name_input`、`local_plugin_id_input`、`local_plugin_code_input`、`local_plugin_safety_hint`、`local_plugin_error_banner`、`local_plugin_import_submit_btn` | `local_import_mode_segmented`、`local_import_tab_cadence`、`local_import_tab_guoapp` |
| 小果影视源导入面板 | — | `guoapp_import_panel`、`guoapp_mode_zip_url`、`guoapp_mode_paste`、`guoapp_mode_local_path`、`guoapp_zip_url_input`、`guoapp_manifest_input`、`guoapp_main_js_input`、`guoapp_local_path_input`、`guoapp_parse_preview_btn`、`guoapp_preview_card`、`guoapp_preview_hosts_list`、`guoapp_preview_nsfw_badge`、`guoapp_preview_dynamic_warning`、`guoapp_import_confirm_btn`、`guoapp_import_error_banner` |
| 仓库管理与扩展详情 | `extension_repos_sheet`、`plugin_repo_url_input`、`plugin_repo_subscribe_btn`、`extension_details_panel` | `extension_repo_badge_guoapp_<repoUrl>`、`extension_details_guoapp_hosts` |

---

## 五、零文件重叠三波四轨并行施工切分

### 5.1 并行拓扑与文件归属矩阵（严格满足 `A ∩ B = A ∩ C = A ∩ D = B ∩ C = B ∩ D = C ∩ D = ∅`）

```mermaid
flowchart LR
    W1["Wave 1 · Track A\nModels + ZipReader +\nNetworkGuard + CryptoRaw"] --> W2B["Wave 2 (并行) · Track B\nLoopback RPC Bridge +\nQuickJS Isolate Engine + Fixtures"]
    W1 --> W2C["Wave 2 (并行) · Track C\nGuoappImportPanel +\nPreviewCard + 4视口UI测试"]
    W2B --> W3["Wave 3 · Track D\nRepoService + HubController +\nUI Wiring + E2E + Docs"]
    W2C --> W3
    W3 --> W4["Wave 4\n全量 make verify +\nREVIEW.md 独立审计 + compound-lessons"]
```

| 波次与轨道 | 专属文件清单（严禁越界触碰其他轨道文件） | 核心交付内容与验收焦点 |
| --- | --- | --- |
| **Wave 1 · Track A**<br>协议解析、ZIP 防护、SSRF 守卫与模型基座 | **新增**：<br>- `client/lib/core/plugin/guoapp_models.dart`<br>- `client/lib/core/plugin/guoapp_zip_reader.dart`<br>- `client/lib/core/plugin/guoapp_network_guard.dart`<br>- `client/test/core/plugin/guoapp_models_and_zip_test.dart`<br>- `client/test/core/plugin/guoapp_network_guard_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_models.dart`<br>- `client/lib/core/plugin/plugin_crypto.dart` | 1. 完整解析 `guoapp` `manifest.json`（`api: 1/2`、`adult`、`hosts`、`dynamicHosts`、`capabilities`）、`index.json`（`format: 1` 选优与同源 HTTPS 文件解析）与 `guoapp-bundle-v1` 双 SHA-256 封装；<br>2. `GuoappKeyCodec`（`g1:<base64url>`）确定性编解码并满足 `comicId()` / `logicalEpisodeId()` 双向验证；<br>3. 纯 Dart `GuoappZipReader`（Stored + DEFLATE、`<= 8 MiB`、`<= 128` 项、流式解压上限、CRC32、Zip-Slip/Zip-Bomb/符号链接/加密项全拦截）；<br>4. `GuoappNetworkGuard` 全链路 SSRF 防护（拒绝全部本地/私网/链路本地/ULA/IPv4 映射 IPv6 与保留后缀、DNS 公网校验、`hosts`+`dynamicHosts` 白名单、跨源重定向敏感头剥离）；<br>5. `plugin_models.dart` 向后兼容新增 `engine` 与 `repoFormat`；`plugin_crypto.dart` 导出原始字节 AES-CBC/GCM 辅助函数供 Track B 复用。 |
| **Wave 2 · Track B**<br>（与 Track C 并发）<br>回环同步 RPC 桥、QuickJS Isolate 引擎与真实 QuickJS 测试 | **新增**：<br>- `client/lib/core/plugin/guoapp_host_bridge.dart`<br>- `client/lib/core/plugin/guoapp_isolate_engine.dart`<br>- `client/test/core/plugin/fixtures/guoapp_test_fixtures.dart`<br>- `client/test/core/plugin/guoapp_isolate_runtime_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/js_plugin_runtime.dart` | 1. `GuoappHostBridge`：`127.0.0.1:0` 临时端口 + 256-bit 随机口令帧协议 RPC（上限 `4 MiB / 8 MiB`），复用主 Isolate `Dio` + `GuoappNetworkGuard` + `CancelToken` + 作用域隔离 `SharedPreferencesAsync`（`guoapp.state` / `guoapp.dynhosts`）；<br>2. `GuoappIsolateEngine`：专用 Worker `Isolate` + `QuickJsRuntime2(64 MiB)` + 完整同步 `host.*` 垫片（纯本地同步 CPU/加密/HTML/LRU 缓存 + `RawSynchronousSocket` I/O 桥接）+ 生命周期映射 + 冷房 `detail` 自动回补 + 30s 超时/取消立即 `isolate.kill(immediate)` + 账号/CENC/SSRF 脱敏中文报错；<br>3. `JsPluginRuntime` 透明路由 `guoapp-bundle-v1` / `engine == 'guoapp'`，对外零签名破坏；<br>4. 全套脱敏夹具（含标准 v1、api:2 `dynamicHosts`、无搜索源、账号登录源、CENC 源、死循环源、SSRF 越权源、动态 ZIP 构造器）+ 真实 QuickJS 回环单测。 |
| **Wave 2 · Track C**<br>（与 Track B 并发）<br>零依赖多模式小果影视源导入 UI 与 4 视口测试 | **新增**：<br>- `client/lib/features/plugins/widgets/guoapp_import_sheet.dart`<br>- `client/test/features/plugins/guoapp_import_sheet_test.dart`<br>**修改**：<br>- *无既有文件修改* | 1. `GuoappImportPanel`：支持 `HTTPS .zip 链接`、`粘贴 manifest.json + main.js`、`桌面本机 .zip 路径` 三种输入模式无缝切换，实时输入清理与错误提示；<br>2. `GuoappModulePreviewCard`：解析完成后展示安全预览（名称、ID、版本、API 版本、能力标签、声明 `hosts` 列表、`dynamicHosts` 黄色风险警示、限制级红标与 `showNsfw == false` 导入拦截提示），用户二次确认后提交导入；<br>3. 严守 4 视口（`390×844` 含 48dp 三键栏、`844×390` 横屏含键盘避让、`768×1024`、`1280×800`）+ `0×0`/`10×10` 预热延迟构建 + 明暗双主题零溢出 + 统一跨媒体文案。 |
| **Wave 3 · Track D**<br>仓库服务接线、工作台集成、全链路回环 E2E 与文档同步 | **新增**：<br>- `client/test/core/plugin/guoapp_repository_lazy_install_test.dart`<br>- `client/test/e2e_guoapp_video_import_wiring_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_repository_service.dart`<br>- `client/lib/features/plugins/plugin_hub_controller.dart`<br>- `client/lib/main.dart`<br>- `client/lib/features/home/widgets/plugin_hub_sheet.dart`<br>- `client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>- `client/lib/features/plugins/widgets/extension_details_panel.dart`<br>- `docs/architecture/subsystems/extension-spec-v2.md`<br>- `docs/architecture/subsystems/ui-design.md` | 1. `PluginRepositoryService`：`subscribe` 自动识别 HTTPS `guoapp` `format: 1` 索引（0 脚本下载懒安装）；`_download` 双文件同源 HTTPS 拉取 + 双 SHA-256 校验 + `GuoappManifest` 一致性核验；新增 `prepareGuoappZipFromUrl` / `prepareGuoappZipFromFile` / `prepareGuoappFromText` / `importLocalGuoappModule`（含 `showNsfw` 门控与卸载/退订清理 `guoapp.state`/`guoapp.dynhosts`）；<br>2. `PluginHubController` & `main.dart`：接线全部 4 个直导入口、持久化与脱敏诊断摘要；<br>3. `plugin_hub_sheet.dart`：`_ImportLocalPluginDialog` 升级双段（`Cadence 脚本` \| `小果影视源`），默认落在 `Cadence 脚本` 保证既有测试 100% 零改动通过；`extension_repos_sheet.dart` 与 `extension_details_panel.dart` 增加小果模块微标与只读域名白名单展示；<br>4. 端到端回环 E2E（订阅 → 懒安装 → 图源/扩展/全局搜索/单源浏览/`VideoDetailPage`/`resolveStream`/冷房间 `LOAD_MEDIA`/撤权与关 NSFW 即时失效）；<br>5. 同步更新 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 与 [ui-design.md](../architecture/subsystems/ui-design.md)。 |

### 5.2 既有测试影响面评估

- 经全文核查 `client/test/**` 下全部 21 个插件/扩展/首页回归测试：
  - `PluginManifest.toJson()` 仅在 `engine != 'cadence'` 时附加 `'engine'` 字段；`RepoMetadata` 默认 `repoFormat == 'cadence'`；
  - `_ImportLocalPluginDialog` 默认选中 `Cadence 脚本` 分段并 100% 保留 `local_plugin_name_input`、`local_plugin_id_input`、`local_plugin_code_input`、`local_plugin_safety_hint`、`local_plugin_error_banner`、`local_plugin_import_submit_btn`；
  - `JsPluginRuntime` 公共方法签名完全不变；
  - **结论**：既有 21 个测试文件预期**零破坏**，Track D 在全量 `make verify` 中直接回归验证。

### 5.3 各轨必跑定向验证命令

- **Track A**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/core/plugin/guoapp_models_and_zip_test.dart test/core/plugin/guoapp_network_guard_test.dart test/core/plugin/plugin_models_test.dart test/core/plugin/plugin_crypto_test.dart
  ```
- **Track B**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/core/plugin/guoapp_isolate_runtime_test.dart test/core/plugin/js_plugin_runtime_test.dart test/core/plugin/extension_spec_v2_runtime_test.dart
  ```
- **Track C**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/features/plugins/guoapp_import_sheet_test.dart
  ```
- **Track D & 全量收口**：
  ```powershell
  make verify
  node scripts/rule-index.mjs check
  ```

---

## 六、量化验收门槛与独立 `REVIEW.md` 对抗性审阅清单

### 6.1 量化验收门槛（全部由确定性自动化测试断言）

| 验收维度 | 硬性通过标准 |
| --- | --- |
| **依赖与服务端零改动** | `git diff 38cfc70..HEAD -- client/pubspec.yaml client/pubspec.lock server/ shared/` 为空。 |
| **在线 `guoapp` 仓库懒加载与双验签** | 订阅含安全源 + 成人源的 `guoapp` `format: 1` 索引仅发 `1` 次索引请求（`0` 次 `manifest.json`/`main.js` 下载）；`showNsfw == false` 时仅展示安全源且计数不含隐藏成人源；篡改 `manifest.json` 任意 1 字节、篡改 `main.js` 任意 1 字节或将 `adult: true` 伪造为 `false` 均被拒绝且零落盘。 |
| **纯 Dart ZIP 安全解压** | 正常 Stored/DEFLATE（根目录与单层子目录）包正确解出并校验 CRC32；以下 7 类恶意包 100% 抛 `FormatException` 且不写盘：`../manifest.json`（Zip-Slip）、绝对路径 `/manifest.json`、超 `128` 项归档、`> 8 MiB` 归档、头部谎报小尺寸实解压 `> 4 MiB` 的 Zip-Bomb、CRC32 损坏、加密/缺失 `main.js`。 |
| **全链路 SSRF 与白名单防线** | 模块内调用 `host.fetch`/`fetchText`/`resolveRedirects` 请求未声明域名、`http://127.0.0.1`、`http://localhost`、`http://10.0.0.1`、`http://172.16.0.1`、`http://192.168.1.1`、`http://169.254.169.254`、`http://[::1]`、`http://[fe80::1]`、`http://[fc00::1]`、`http://[::ffff:127.0.0.1]`、`file:///etc/passwd`、公网域名经 DNS 解析到私网 IP、或公网 302 跳转至内网地址，100% 被拦截且底层网络请求数为 `0`；跨源 302 剥离 `Authorization`/`Cookie`/`X-Api-Key`。 |
| **回环 RPC 口令与死循环击杀** | 向 `GuoappHostBridge` 临时端口发送错误口令或超 `4 MiB` 帧立即断连无回复；执行 `while(true){}` 恶意模块或长耗时 `host.sleep` 时，触发 `CancelToken.cancel()` 后在确定性短窗内中止并回收 Isolate 与端口；`dispose()` 后尝试连原端口报连接拒绝（零端口泄漏）。 |
| **真实 QuickJS 端到端闭环** | 真实 QuickJS Worker Isolate 跑通标准 `guoapp` 模块：`getPopular` → `getLatest` → `searchPage` → `getDetail` → `getStream`（含 `Referer`/`User-Agent`/`Cookie` 透传）→ 冷实例不调 `getDetail` 直接 `resolve(SharedMediaDescriptor)`（模拟房内 `LOAD_MEDIA` 冷同步）自动回补解析成功；`mediaId` 与 `epId` 均以 `g1:` 开头且不含 URL；账号登录源与 CENC 源分别返回规定脱敏中文提示。 |
| **撤权与 NSFW 竞态隔离** | 在途 `installPlugin` / `searchPage` / `resolve` 挂起期关闭 `showNsfw`、停用源、卸载或退订仓库，立即中止 `Dio` 与 Worker Isolate，结果零写入、残留 `guoapp.state` / `guoapp.dynhosts` 已清除、后续房间 `LOAD_MEDIA` 立即被拒绝。 |
| **四视口与预热恢复** | `GuoappImportPanel`、升级后的 `_ImportLocalPluginDialog`、`ExtensionReposSheet`、`ExtensionDetailsPanel` 在 `390×844`（`viewPadding.bottom = 48`）、`844×390`（含键盘 `viewInsets.bottom = 180`）、`768×1024`、`1280×800` 及 `0×0`/`10×10` 预热恢复下明暗双主题 `takeException() == null`，全页零「片源」「同看」文案。 |

### 6.2 独立 `REVIEW.md` 对抗性审阅清单（Wave 4 干净上下文必查）

- [ ] **P0 — 回环 RPC 安全与端口生命周期**：核查 `GuoappHostBridge` 是否严格仅绑定 `InternetAddress.loopbackIPv4`（绝非 `anyIPv4`）、是否使用 `Random.secure()` 强随机口令并校验长度与内容、异常/超时/取消/销毁路径是否全部在 `finally` 中关闭 `ServerSocket` 并 `isolate.kill(priority: Isolate.immediate)`。
- [ ] **P0 — SSRF 与 DNS Rebinding 绕过审计**：核查 `manifest.hosts` 静态域名、`dynamicHosts`（`discovered` 与 `script`）、重定向跳、以及 `PlayStreamSource.url` 最终流地址是否全部经过同一套 `GuoappNetworkGuard`；核查 IPv4-mapped IPv6（`::ffff:10.0.0.1`、`::ffff:7f00:1`）、八进制/十六进制/十进制整数 IP、带尾点域名（`localhost.`）与 `allowLoopbackForTest` 绝不会被生产调用误传。
- [ ] **P0 — ZIP 边界与内存炸弹**：核查 `GuoappZipReader` 是否在解压每一块字节时实时累加并截断（而非先 `convert()` 全量解压到内存再判断长度），是否拒绝嵌套双 `manifest.json`、ZIP64 畸形偏移与负数长度字段。
- [ ] **P0 — NSFW 竞态与本地导入绕过**：核查 `showNsfw == false` 时能否通过「粘贴 `manifest.json` + `main.js`」「HTTPS `.zip` 链接」「本地 `.zip` 路径」或「订阅后修改 `adult`」绕过成人源隔离；核查关闭 `showNsfw` 瞬间成人模块状态、详情侧栏与在途 Isolate 是否全部清空终止。
- [ ] **P0 — 控制流与媒体流分离（红线 3）**：核查 `GuoappKeyCodec` 生成的 `mediaId` / `epId` 及脱敏错误消息、扩展详情诊断文本中绝不含任何站点域名、视频直链、签名参数、Cookie 或 `Authorization` 头。
- [ ] **P1 — 跨仓同 ID 隔离与状态清理**：核查仓库 A 与本地 `local://custom` 同时存在同名 `id` 时，`guoapp.state`、`guoapp.dynhosts`、启停开关、置顶与最近使用均严格按 `(repoUrl, pluginId)` 隔离；移除本地源或退订仓库后同步清理对应持久化状态键。
- [ ] **P1 — 测试有效性（[test-standards.md](../rules/test-standards.md)）**：抽查撤回 Zip-Slip 校验、SSRF 检查、双 SHA-256 校验、口令校验或冷房间 `detail` 回补后，对应测试确能红灯失败。

---

## 七、已排除的死路 / 关键架构权衡

1. **不把 `guoapp` 源格式错当成 MacCMS/TVBox JSON**：调研已证实 `Xanerix/guoapp` 唯一站源机制为同步 CommonJS 模块生态；仓内原有 [maccms_v10_template.js](../../plugins-repo/templates/maccms_v10_template.js) 继续服务通用 MacCMS 场景，互不冲突。
2. **不维护平行 Node 离线转换器**：客户端原生直导即可无损运行未修改的 `guoapp` 在线索引与 `.zip`/源码模块，避免用户自行跑 Node CLI 与二次托管仓库的沉重门槛。
3. **不新增 `file_picker` 或 `archive` 依赖**：严守零依赖红线；纯 Dart `ZLibDecoder(raw: true)` 解压仅 ~150 行且可精确施加流式 Zip-Bomb 计数与 Zip-Slip 拦截；桌面本机 `.zip` 路径配合 HTTPS 链接与粘贴源码覆盖全端场景。
4. **首期不做站点账号登录 UI 与 CENC/HLS-Key 本地解密代理**：实测 19 个社区模块中 18/19 无需账号与 CENC 解密，首期聚焦高价值标准点播链路，对极少数特例明确返回脱敏中文提示，避免引入本地 HTTP 流媒体解密代理与凭证管理复杂度。
5. **严禁内置任何第三方站源域名或密钥**：仓库中仅保留通用协议解析器、运行时引擎与纯脱敏夹具。

## 下一步与验证命令

- **下一步**：由协调器按第 5 节依次派发 **Wave 1（Track A）** → 合入后并发派发 **Wave 2（Track B + Track C）** → 合入后派发 **Wave 3（Track D）** → 最终在 Wave 4 执行全量 `make verify` 与独立 `REVIEW.md` 审计。
- **本规划分支门禁**：彻底删除 `%TEMP%\cadence-guoapp-survey`、校验全部相对 Markdown 链接有效、`node scripts/rule-index.mjs check`、`git diff --check main..HEAD` 与 `git status --short`。
