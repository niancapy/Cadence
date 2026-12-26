# Cadence 视频/影视源体验补齐与对标 Mihon 统一「语言 / 18+」标记施工计划（2026-12-26）

> 端到端源码实查与零文件重叠多轨并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 对抗审阅后归档，不留临时草稿。

- **目标与验收标准**：
  1. **诚实闭合视频/影视源真实体验缺口（Spec v2 视频源 + `guoapp` 小果影视源 + v1 视频源）**：
     - 打通仅支持 `search` 的视频源（官方示例 `mock_vod_demo`、`maccms_v10_template`、本地脚本、无 `popular/latest` 的 Spec v2 视频源）在「图源页 / 扩展页 / 扩展详情」直达单源搜索浏览页的断链；
     - 补齐视频 `MediaDetail` 的 `coverHeaders`、`coverTransform`、`year`、`tags`、`status` 字段与 `guoapp` 详情解析透传，消除跨源防盗链封面裂图及外部/小果视频在 `VideoDetailPage` 硬编码显示 `2026` 和 `片长 00:00` 的假数据；
     - 统一「发现」首页外部视频搜索点击行为走安全 `VideoDetailPage`（带 `catalogRevision` / `visibilityRevision` / `isVisible` 异步复核 + 封面缩略图与元信息徽标），并打通外部/小果视频收藏在「发现 → 收藏」的受控展示（仅存逻辑标识、零直链/请求头落盘、停用与关 `18+` 立即隐藏）；
     - 升级 `GuoappManifest` / `GuoappIndexEntry` 支持解析可选 `lang`/`language`/`locale` 字段（缺省仍归一 `'zh'`，不误伤「仅中文」筛选，同时正确识别非中文小果源），并完善本地脚本导入与小果源 `!supportsSearch` 的清晰引导提示；清理播放器 6 处遗留「同看」文案。
  2. **对标 Mihon 全链路统一「语言」与「18+」标记规范**：
     - 抽离单一复用组件 `ExtensionMetaBadges`（冻结亮/暗双主题视觉 Token、固定排序层级与 `ValueKey` 契约），统一覆盖 **图源页（含长按菜单头）、扩展页（可更新/已安装/可安装）、扩展详情（桌面侧栏 + 移动页）、全局跨源搜索页源头、单源浏览页顶栏、语言筛选单源行、小果导入预览卡、首页外部搜索结果、视频详情页（头部 + 来源抽屉）与房内媒体切换器**共 10 处展示位；
     - 语言标记以 `ExtensionLanguageCatalog.mihonBadgeLabel` 为全仓唯一真源（`中文 / 简中 / 繁中 / 日本語 / English / 한국어 / 多语言` 及 30+ 语种可读中文名，绝不裸露晦涩 BCP-47 原始串，且不再隐藏 v1/`all` 源的语言标）；
     - 成人标记全仓统一升级为高辨识度 Mihon 风格 **`18+`** 胶囊（淘汰碎片化的 `NSFW` / `限制级 · NSFW` 展示文案），在「扩展页」「图源页」与「设置页」均提供清晰易找的会话级 `显示 18+` 开关入口（`showNsfw == true` 时提供 `全部 / 常规 / 仅 18+` 轻筛选芯片）。
  3. **严守全部安全与架构红线**：
     - **零 `client/pubspec.yaml` / `client/pubspec.lock` 改动**；**零 `server/**` / `shared/**` 改动**；
     - **`showNsfw` 严格会话级不持久化、冷启动默认关闭**：关闭瞬间立即隐藏所有 `18+` 源、清零计数、取消在途请求/下载/搜索、停播并收起详情与收藏；
     - 零削弱既有 SHA-256、SSRF/公网 IP、QuickJS 词法预算插桩沙箱、`(repoUrl, pluginId)` 多仓隔离与即时撤权不变量；
     - 4 视口（`390×844` + 48dp Android 三键底栏、`844×390`、`768×1024`、`1280×800`）与 `0×0` / `10×10` 预热恢复零溢出、零异常，全量 `make verify` 与独立 `REVIEW.md` 审阅全绿。
- **当前状态**：规划基线分支 `念念/plan-video-parity-badges` @ `afdcccb`（最新 `main`）。本轮仅交付本施工计划文档，零业务代码与依赖锁文件改动。

## 进度

- [x] 通读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md)、[界面设计与交互](../architecture/subsystems/ui-design.md)，并执行 `node scripts/rule-index.mjs for client/lib/core/plugin client/lib/features/plugins client/lib/features/home client/lib/features/watch`。
- [x] 逐行实查 Spec v2 视频源、`guoapp` 小果影视源、v1 视频源及全链路 UI/播放器/房间源码，输出诚实盘点表（已闭合项 + 7 项视频源真实缺口 `V1–V7` + 4 项 Mihon 徽标缺口 `B1–B4`）。
- [x] 设计单一复用组件 `ExtensionMetaBadges`、冻结跨轨 Dart 契约、视觉 Token、`ValueKey`、既有测试影响清单与零重叠三波四轨（33 文件）施工矩阵。
- [ ] **Wave 1 — Track A**：语言目录与 `GuoappManifest.lang` / `MediaDetail` / `LocalCatalogItem` 模型补齐 + `ExtensionMetaBadges` 单一复用组件 + `PluginHubController` 修复与核心单测。
- [ ] **Wave 2（100% 并行，零重叠）— Track B & Track C**：Track B（图源页 / 扩展详情 / 单源浏览页 / 语言筛选）与 Track C（扩展页 / 全局搜索 / 商店卡片 / 小果导入预览）。
- [ ] **Wave 3 — Track D**：`PluginHubPanel` 接线 / `VideoDetailPage` / `HomeHubPage`（首页搜索详情对齐 + 外部影视收藏受控展示）/ `SettingsHubPage` 会话级 18+ 入口 / `RoomMediaSwitcherSheet` / 遗留「同看」文案清理 / 全链路 E2E 与子系统文档同步。
- [ ] **Wave 4 — 集成收口**：全量 `make verify`、`node scripts/rule-index.mjs check`、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立对抗审阅、执行 `compound-lessons` 收口。

---

## 一、现状诚实盘点表（视频源 & 小果影视源 vs 完美标准）

> 以下每条结论均基于分支 `afdcccb` 真实源码逐行核查，无猜测，可直接用于向用户透明汇报。

### 1.1 已真实闭合的核心能力（表现扎实）

| 能力域 | 实查结论与源码依据 |
| --- | --- |
| **Spec v2 & 小果引擎安全底座** | QuickJS 64 MiB 沙箱、小果独立 Worker Isolate + 词法循环插桩防死循环 + `127.0.0.1:0` 256-bit 口令同步 RPC（[guoapp_isolate_engine.dart](../../client/lib/core/plugin/guoapp_isolate_engine.dart#L89-L660)）；静态/动态域名白名单与全链路公网 IP/SSRF 拦截（`guoapp_network_guard.dart`）；双文件 SHA-256 强校验与纯 Dart 防 Zip-Slip/Zip-Bomb 解析（`guoapp_zip_reader.dart`）；4 入口导入（HTTPS 索引 / HTTPS `.zip` / 桌面本机 `.zip` / 粘贴源码）与按需懒安装 0 脚本下载（[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L315-L490)）。 |
| **多仓隔离、撤权与 NSFW 硬隔离** | 按 `(repoUrl, pluginId)` 严格隔离启停、置顶、最近使用、脚本缓存与小果状态（[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L78-L96)、[source_preferences.dart](../../client/lib/core/plugin/source_preferences.dart#L218-L246)）；停用/卸载/退订/移本地/关 NSFW 时立即取消 `_adultTransferTokens`、递增代次、`LocalPlayerController._unload()` 立即 `player.stop()` 卸载当前流并报 `DETACHED`（[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L430-L445)）、击杀 Worker Isolate 并清理 `guoapp.state:*` 与 `guoapp.dynhosts:*`。 |
| **播放请求头透传、缓冲预取与房内共看** | `PlayStreamSource.headers` 原样透传 `Media(source.url, httpHeaders: source.headers)`（[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L565-L567)）；同线路下一集静默预解析与独立 `CancelToken` 取消（[video_stream_prefetcher.dart](../../client/lib/core/player/video_stream_prefetcher.dart#L56-L131)、[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L549-L595)）；小果 `g1:` 确定性逻辑键冷房 `getDetail` 自动回补（[guoapp_isolate_engine.dart](../../client/lib/core/plugin/guoapp_isolate_engine.dart#L249-L255)）；房内 `video ↔ comic` 跨媒体互切三元组 `sameTitle` 匹配线路、自动退全屏与静音挂起恢复（[home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L900-L1035)）。 |
| **图源 / 全局搜索 / 浏览页基础接入** | 视频与小果源均已接入 [SourcesTabView](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L215-L316)（置顶、最近使用、按语言分组、快捷「最新」、单源清缓存）、[GlobalSearchPage](../../client/lib/features/plugins/widgets/global_search_page.dart#L290-L410)（最大 4 路并发 + 全部/漫画/影视/语言/仅置顶筛选 + `VideoPosterArtwork` 横向海报轮播）与 [ExtensionBrowsePage](../../client/lib/features/plugins/widgets/extension_browse_page.dart#L849-L895)（热门/最新/搜索分页 + 封面头/变换透传 + 撤权清空）。 |
| **历史「片源」术语清理** | 全仓检索 `client/lib/**` 与 `plugins-repo/**`：**0 处**残留「片源」文案。 |

---

### 1.2 视频/影视源尚存的 7 项真实缺口（`V1–V7`）

| 编号 | 级别 | 源码精确位置 | 真实问题与根因 |
| --- | --- | --- | --- |
| **V1** | **高（体验断链）** | [sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L677-L686)、[extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart#L689-L705)、[extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L842-L886) | **仅支持 `search` 的视频源无法从图源页/扩展页/详情页进入浏览搜索**：v1 视频源（[mock_vod_demo.js](../../plugins-repo/examples/mock_vod_demo.js)、[maccms_v10_template.js](../../plugins-repo/templates/maccms_v10_template.js)、本地导入脚本）与未声明 `popular`/`latest` 的 Spec v2 视频源满足 `!supportsPopular && !supportsLatest`。`SourcesTabView` 点击主行时回退到 `onOpenDetails` 而非打开 `ExtensionBrowsePage(initialMode: search)`；`ExtensionDetailsPanel` 只有「浏览热门」「浏览最新」，缺少「源内搜索」；`ExtensionsTabView` 的 `onBrowse` 直接置 `null`。用户安装完此类影视源后只能靠全局搜索才能搜片。 |
| **V2** | **高（封面断图 + 假数据）** | [plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L723-L748)、[guoapp_isolate_engine.dart](../../client/lib/core/plugin/guoapp_isolate_engine.dart#L801-L945)、[video_detail_page.dart](../../client/lib/features/home/video_detail_page.dart#L344-L366)、[L577-L598](../../client/lib/features/home/video_detail_page.dart#L577-L598)、[solo_hero_section.dart](../../client/lib/features/home/widgets/solo_hero_section.dart#L29-L49) | **视频详情缺失 `coverHeaders`/`coverTransform`/元数据，且外部/小果视频硬编码展示假年份 `2026` 与 `片长 00:00`**：① `MediaDetail` 相比 `ComicDetail`（[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L530-L548)）缺少 `coverHeaders`、`coverTransform`、`year`、`tags`、`status`，`GuoappIsolateEngine._parseAndCacheDetail` 也未提取这些字段；若详情返回跨源防盗链封面，`inheritedCoverHeaders` 清空列表头后无详情头接续会导致裂图；② `LocalCatalogItem` 默认 `year = '2026'`，且 `home_hub_page.dart:639`、`extension_browse_page.dart:495`、`global_search_page.dart:152` 传入 `duration: Duration.zero`，`VideoDetailPage` 桌面与移动双端均无条件展示 **`2026 · <源名>`** 与 **`片长 00:00`**。 |
| **V3** | **高（路径分裂 + 异步撤权缺口）** | [home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L459-L485)、[solo_hero_section.dart](../../client/lib/features/home/widgets/solo_hero_section.dart#L519-L553) | **首页外部视频搜索点击绕过 `VideoDetailPage` 且缺异步撤权/NSFW 复核**：① 点击首页聚合搜索中的外部/小果视频结果走 `_openExternalHitFromHome`，直接硬播首集，跳过详情页（无法选线路/选集/看简介/收藏），与全局搜索/浏览页/漫画搜索体验割裂；② `_openExternalHitFromHome` 在 `await _pluginHub.getDetail(...)` 返回后**未复核** `catalogRevision`、`visibilityRevision` 与 `isVisible`（对比 `_openPluginVideoDetail` [L600-L625](../../client/lib/features/home/home_hub_page.dart#L600-L625)）；③ `SoloHeroSection` 外部视频结果渲染为无封面、无语言/18+ 徽标的纯文本 `ListTile`。 |
| **V4** | **高（语言解析缺失 + 筛选口径）** | [guoapp_models.dart](../../client/lib/core/plugin/guoapp_models.dart#L253-L286)、[L456](../../client/lib/core/plugin/guoapp_models.dart#L456)、[L597](../../client/lib/core/plugin/guoapp_models.dart#L597)、[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L142-L160)、[source_preferences.dart](../../client/lib/core/plugin/source_preferences.dart#L152-L164) | **小果源硬编码 `lang: 'zh'` 忽略源声明语种；v1 源丢失可选语言/分级字段**：① `GuoappManifest` 与 `GuoappIndexEntry` 未解析 `lang`/`language`/`locale`，无视实际语种一律写死 `'zh'`（中文小果源在「仅中文」筛选下可保留，但日/英/多语小果源会被错误归入中文）；② `PluginManifest.fromJson` 的 v1 分支直接丢弃可选 `lang` 与 `nsfw`，所有 v1 视频源固定为 `lang: 'all'`，在图源页勾选「仅中文」`{'zh'}` 时会被过滤至底部隐藏提示条。 |
| **V5** | **中（导入与能力引导粗糙）** | [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L1522)、[L1563-L1570](../../client/lib/features/plugins/plugin_hub_controller.dart#L1563-L1570)、[guoapp_models.dart](../../client/lib/core/plugin/guoapp_models.dart#L460)、[guoapp_isolate_engine.dart](../../client/lib/core/plugin/guoapp_isolate_engine.dart#L205-L207) | **本地导入丢字段 + 小果无搜索能力静默空结果**：① `validateLocalPluginDraft` 报错仅提示 `getPlayUrl` 未提 Spec v2 的 `getStream`；`importLocalPlugin` 当 `repoUrl` 归一重写时会丢弃 `schemaVersion`/`lang`/`nsfw`/`capabilities`/`description`；② 为满足 Spec v2 Schema 必填 `search` 约束，`GuoappManifest.toPluginManifest` 固定写 `capabilities: [..., 'search', ...]`，但当 `GuoappManifest.supportsSearch == false` 时 `GuoappIsolateEngine.searchPage` 静默返回空列表，UI 在详情页和单源搜索页未提示「该小果源未声明搜索能力，请使用热门/最新浏览」。 |
| **V6** | **中（外部视频收藏凭空消失）** | [home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L139)、[L537-L545](../../client/lib/features/home/home_hub_page.dart#L537-L545)、[L669](../../client/lib/features/home/home_hub_page.dart#L669)、[L2865-L2870](../../client/lib/features/home/home_hub_page.dart#L2865-L2870) | **外部/小果视频点击「收藏」后不会出现在「发现 → 收藏」**：`_favoriteVideoIds` 仅按裸 `mediaId` 存储（跨源同 ID 碰撞），且 `_buildFavoritesWall` 仅筛选 `LocalCatalogItem.builtInCatalog`。用户在外部/小果视频详情页点亮「在书架」后切到「发现 → 收藏」却看到空书架。 |
| **V7** | **轻（文案残留）** | [watch_top_hud.dart](../../client/lib/features/watch_room/widgets/watch_top_hud.dart#L205)、[L276](../../client/lib/features/watch_room/widgets/watch_top_hud.dart#L276)、[L444](../../client/lib/features/watch_room/widgets/watch_top_hud.dart#L444)、[watch_sync_overlays.dart](../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart#L1210)、[L1288](../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart#L1288)、[hot_promote_sheet.dart](../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart#L235) | 播放页保留 6 处旧「同看」文案（`退出同看` / `发起同看`），与 [ui-design.md](../architecture/subsystems/ui-design.md) 统一的「一起看 / 房间」跨媒体命名略有偏差。 |

---

### 1.3 Mihon 风格「语言」与「18+」标记现状缺口（`B1–B4`）

| 编号 | 源码精确位置 | 现状缺口 |
| --- | --- | --- |
| **B1** | [extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L54-L62)、[L335-L341](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L335-L341)、[extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart#L647)、[guoapp_import_sheet.dart](../../client/lib/features/plugins/widgets/guoapp_import_sheet.dart#L368)、[language_filter_sheet.dart](../../client/lib/features/plugins/widgets/language_filter_sheet.dart#L369) | **文案碎片化 + 两套冲突语言格式化器 + 裸露 BCP-47 原串**：① 成人标分别写成 `NSFW` / `限制级 · NSFW` / `显示 NSFW`，未统一为 Mihon 直观的 **`18+`**；② `formatExtensionLangLabel`（折叠繁简中文、输出 `EN`/`JA`）与 `ExtensionLanguageCatalog.shortBadgeLabel`（区分 `简中`/`繁中`）并存冲突；③ `LanguageFilterSheet` 直接把 `$langKey`（如 `all`、`zh-Hans`）裸露给用户。 |
| **B2** | [global_search_page.dart](../../client/lib/features/plugins/widgets/global_search_page.dart#L703-L707)、[extension_browse_page.dart](../../client/lib/features/plugins/widgets/extension_browse_page.dart#L593-L604)、[guoapp_import_sheet.dart](../../client/lib/features/plugins/widgets/guoapp_import_sheet.dart#L335-L380)、[language_filter_sheet.dart](../../client/lib/features/plugins/widgets/language_filter_sheet.dart#L410-L421)、[sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L367-L379)、[extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L842-L846)、[L1092-L1099](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L1092-L1099) | **全链路多处漏标语言或 `18+`**：① `GlobalSearchPage` 源分组头**完全缺失 `18+` 标**且对 v1/`all` 隐藏语言标；② `ExtensionBrowsePage` 顶栏**完全缺失语言标与 `18+` 标**；③ `GuoappModulePreviewCard` **完全缺失语言标**；④ `LanguageFilterSheet` 单源开关行**完全缺失 `18+` 标**；⑤ `SourcesTabView` 长按菜单头缺失徽标；⑥ `ExtensionCatalogTile` / `ExtensionInstalledTile` 对 v1/`all` 源隐藏语言标；⑦ 首页外部视频结果、视频详情页与房内切换器缺失源语言与 `18+` 标。 |
| **B3** | 上述 7+ 页面各自手工拼装 `Wrap` + `ExtensionMicroBadge` | **无单一复用元信息徽标组件**：各页面顺序、间距、色板与窄屏折行策略不统一，极易遗漏 `18+` 标或破坏信息层级。 |
| **B4** | [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L1255-L1270)、[sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L510-L545)、[settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart#L290-L360) | **`显示 18+` 入口过深且缺筛选**：目前仅藏在「扩展」页吸顶横滑筛选条最末位，在「图源」页和「设置」页均无入口；开启 `showNsfw` 后亦无法在图源/扩展页快速筛选「常规 / 仅 18+」。 |

---

## 二、Mihon 风格统一元信息徽标设计（`ExtensionMetaBadges`）

### 2.1 唯一语言展示口径（`ExtensionLanguageCatalog.mihonBadgeLabel`）

在 [source_preferences.dart](../../client/lib/core/plugin/source_preferences.dart) 保留 `displayName`（用于分组标题/详情指标）与 `shortBadgeLabel`（兼容既有单测），新增全仓徽标唯一真源 `mihonBadgeLabel(String rawLang)`：

| 归一化 tag | `mihonBadgeLabel`（徽标展示） | `displayName`（分组标题 / 详情指标） | 视觉色板（Material 3 Tonal） |
| --- | --- | --- | --- |
| `zh` | `中文` | `中文` | `secondaryContainer` / `onSecondaryContainer` |
| `zh-Hans` | `简中` | `简体中文` | `secondaryContainer` / `onSecondaryContainer` |
| `zh-Hant` | `繁中` | `繁体中文` | `secondaryContainer` / `onSecondaryContainer` |
| `ja` | `日本語` | `日语` | `surfaceContainerHighest` / `onSurfaceVariant` |
| `en` | `English` | `英语` | `surfaceContainerHighest` / `onSurfaceVariant` |
| `ko` | `한국어` | `韩语` | `surfaceContainerHighest` / `onSurfaceVariant` |
| `all`（含空/未声明） | `多语言` | `多语言` | `surfaceContainerHighest` / `onSurfaceVariant` |
| 其余 30+ BCP-47 语种 | 走 `displayName(tag)`（如 `法语`、`俄语`、`泰语`，绝不裸露 `pt-BR` 等晦涩码） | 同 `displayName(tag)` | `surfaceContainerHighest` / `onSurfaceVariant` |

### 2.2 单一复用组件 `ExtensionMetaBadges` 视觉 Token 与布局规范

落位新文件 `client/lib/features/plugins/widgets/extension_meta_badges.dart`（Wave 1 Track A 交付，Wave 2/3 全员复用）：

1. **统一固定信息顺序（零拥挤、层级清晰）**：
   `[媒体类型: 漫画 / 影视]` → `[语言: 中文 / 简中 / 繁中 / 日本語 / English / 多语言]` → `[18+（仅当 showNsfw && isAdult，或导入预览 allowAdultPreview && isAdult）]` → `[可选引擎/来源微标: 小果源 / 内置 / 本地]` → `[可选尾部纯文本: 版本 vX.Y.Z / 仓库名 / 已停用]`。
2. **`18+` 徽标 Mihon 风格视觉 Token（亮/暗双主题高对比不刺眼）**：
   - 文本：固定 `'18+'`，外裹 `Semantics(label: '18+ 成人内容')`；
   - 字体：`theme.textTheme.labelSmall` + `CadenceTypography.tabular`，`fontSize: 10.5`，`fontWeight: FontWeight.w700`，`height: 1.2`，`letterSpacing: 0.2`；
   - 色彩：严格绑定当前主题 `colorScheme.errorContainer`（背景）+ `colorScheme.onErrorContainer`（前景），配 `Border.all(color: colorScheme.error.withValues(alpha: 0.35), width: 0.75)` 轻描边，亮暗主题自动适配且在 `errorContainer` 上拥有清晰视觉辨识度；
   - 形状与间距：`padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2)`，`borderRadius: BorderRadius.circular(6)`；
   - 双重安全门控：组件强制要求传入 `required bool showNsfw`（可选 `bool allowAdultPreview = false` 仅允许 `GuoappModulePreviewCard` 导入前拦截预览态使用）；当 `isAdult && !showNsfw && !allowAdultPreview` 时绝不渲染 `18+` 徽标。
3. **4 视口与极窄屏零溢出策略**：
   - 常规列表/详情/预览卡：`ExtensionMetaBadges` 使用 `Wrap(spacing: 5, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center)` 自动自然折行，永不触发 `RenderFlex overflowed`；
   - 单行顶栏（`ExtensionBrowsePage` AppBar、`GlobalSearchPage` 源分组头、`LanguageFilterSheet` 单源行）：支持 `compact: true` 与 `singleLine: true` 模式，标题以 `Flexible` 截断 `ellipsis`，徽标组按 `mediaType` + `lang` + `18+` 紧凑横排（总宽 `< 128dp`），保证在 `320dp` / `390dp` 极窄屏与 `844×390` 横屏零溢出。
4. **全链路 10 处展示位矩阵与冻结 `ValueKey`**：

| 展示位置 | 所属组件与文件 | 渲染内容 | 冻结 `ValueKey` 规则 |
| --- | --- | --- | --- |
| 1. 图源页行 + 长按菜单头 | `SourcesTabView` | 媒体类型 + 语言 + `18+` + 可选 `小果源` + 仓库名（非窄屏） | `ext_badge_lang_<scopeKey>` / `ext_badge_18plus_<scopeKey>` |
| 2. 扩展页（可更新 / 已安装 / 可安装） | `ExtensionCatalogTile` / `ExtensionInstalledTile` | 媒体类型 + 语言（全显含 v1/`all`）+ `18+` + 可选 `小果源` + 版本/状态 | 同上 |
| 3. 扩展详情（桌面侧栏 + 移动页） | `ExtensionDetailsPanel` | 头部 `ExtensionMetaBadges` + 三栏指标（版本 \| 语言 `displayName` \| 分级 `18+` / `含提示` / `常规`） | `ext_badge_18plus_detail_<scopeKey>` |
| 4. 全局跨源搜索源分组头 | `GlobalSearchPage` | 名称 + 置顶图标 + 媒体类型 + 语言 + `18+` | `ext_badge_lang_gs_<scopeKey>` / `ext_badge_18plus_gs_<scopeKey>` |
| 5. 单源浏览页顶栏 | `ExtensionBrowsePage` | 标题 + 紧凑 媒体类型 + 语言 + `18+` | `ext_badge_lang_browse` / `ext_badge_18plus_browse` |
| 6. 语言筛选单源开关行 | `LanguageFilterSheet` | 名称 + 媒体类型 + `18+`；语言组副标题不再裸露 `$langKey` | `ext_badge_18plus_langsheet_<scopeKey>` |
| 7. 小果导入预览卡 | `GuoappModulePreviewCard` | 媒体类型 + 语言 + `18+`（`allowAdultPreview: true`）+ `小果 API vN` + 版本 | 保留 `guoapp_preview_nsfw_badge`（兼容旧测试）+ 新增 `guoapp_preview_lang_badge` |
| 8. 首页外部视频搜索结果 | `SoloHeroSection` | `2:3` 封面缩略图 + 标题 + `ExtensionMetaBadges`（媒体类型 + 语言 + `18+`）+ 源名 | `ext_badge_lang_home_<scopeKey>` / `ext_badge_18plus_home_<scopeKey>` |
| 9. 视频详情页（头部 + 来源抽屉） | `VideoDetailPage` | 头部及 `_showSourceSheet` 展示源名 + 语言 + `18+` 徽标（受 `showNsfw` 门控） | `video_detail_source_badges` |
| 10. 房内媒体切换器视频结果 | `RoomMediaSwitcherSheet` | 标题 + 源名 + 紧凑语言 + `18+`（受 `pluginHub.showNsfw` 门控） | `ext_badge_18plus_switcher_<scopeKey>` |

### 2.3 `显示 18+` 开关入口与安全筛选规范（铁律：会话级、绝不持久化）

- **统一开关入口（3 处实时同步至唯一真源 `PluginHubController.showNsfw`）**：
  1. **扩展页吸顶筛选栏**：保留 `ValueKey('store_show_nsfw_toggle')`，文案升级为 **`显示 18+`**；
  2. **图源页顶部筛选栏**：新增 `FilterChip`（`ValueKey('sources_show_nsfw_toggle')`），文案 **`显示 18+`**；
  3. **设置页 → 外观与显示（独立「内容与扩展」卡片）**：新增 `SwitchListTile`（`ValueKey('settings_show_nsfw_switch')`），标题 **`显示 18+ 成人扩展（NSFW）`**，副标题 **`仅本次会话生效，重启后自动恢复关闭；关闭后立即隐藏并停播 18+ 扩展`**（零 `SharedPreferences` 写入！）。
- **受控分级筛选芯片（仅在 `showNsfw == true` 时出现，零堆砌）**：
  - 定义枚举 `enum ExtensionNsfwFilter { all('全部'), safeOnly('常规'), adultOnly('仅 18+') }`；
  - 仅当 `showNsfw == true` 时，在 `SourcesTabView` 与 `ExtensionsTabView` 筛选栏展示该轻筛选（`ValueKey('sources_nsfw_filter_<name>')` / `ValueKey('store_nsfw_filter_<name>')`）；一旦 `showNsfw` 切回 `false`，立即隐藏芯片并重置为 `ExtensionNsfwFilter.all`。

---

## 三、视频/影视源真实缺口修复清单（根因 → 方案 → 回归测试）

| 缺口 | 修复方案 | 核心回归测试 |
| --- | --- | --- |
| **V1（仅搜索视频源断链）** | ① `SourcesTabView` 新增可选回调 `ValueChanged<PluginManifest>? onBrowseSearch`，当 `!supportsPopular && !supportsLatest` 时主行点击走 `onBrowseSearch ?? onOpenDetails`；② `ExtensionDetailsPanel` / `ExtensionDetailsPage` 新增可选 `onBrowseSearch`，所有已启用源均展示「源内搜索」按钮（`ValueKey('extension_details_browse_search_btn')`）；③ `ExtensionsTabView` 与 `ExtensionInstalledTile`/`ExtensionCatalogTile` 允许已启用仅搜索源打开浏览页（默认落到 `ExtensionBrowseMode.search`）；④ `PluginHubPanel` 全量接线 `onBrowseSearch` 到 `_openExtensionBrowse(p, initialMode: ExtensionBrowseMode.search)`。 | `sources_tab_and_details_ui_test.dart`、`video_parity_and_mihon_badges_e2e_test.dart`：点击 `mock_vod_demo` 与仅声明 `search+detail+streams` 的 Spec v2 视频源，分别从图源页、扩展页、详情侧栏直达 `ExtensionBrowsePage` 搜索态并可搜出结果。 |
| **V2（`MediaDetail` 封面头/变换缺失 + 假年份/00:00）** | ① `MediaDetail` 向后兼容扩展 `coverHeaders`、`coverTransform`、`year`、`tags`、`status`（`fromJson` 严格校验，省略取空默认值）；② `GuoappIsolateEngine._parseAndCacheDetail` 提取 `coverHeaders`/`coverReferer`/`year`/`tags`/`status`；③ `LocalCatalogItem` 默认 `year = ''`（内置演示片仍保留 `'2008'`/`'2010'`/`'2012'`），新增 `sourceLang = ''`、`sourceIsAdult = false`；④ 首页、全局搜索、单源浏览构造 `LocalCatalogItem` 统一采用 `detail.coverHeaders.isNotEmpty ? detail.coverHeaders : inheritedCoverHeaders(...)` 与 `detail.coverTransform ?? inheritedCoverTransform(...)` 并透传 `year`/`tags`；⑤ `VideoDetailPage` 仅在 `year.isNotEmpty` 时拼接年份、仅在 `duration > Duration.zero` 时显示片长。 | `video_parity_and_lang_models_test.dart`（`MediaDetail` 与 `guoapp` 跨源封面头/变换解析）、`video_parity_and_mihon_badges_e2e_test.dart`（外部/小果视频详情不出现 `2026` 与 `00:00`，且带详情自定义请求头）。 |
| **V3（首页搜索直跳播放 + 缺异步撤权复核）** | ① `HomeHubPage._openExternalHitFromHome` 改为调用统一安全流程：加载前/后双重核验 `catalogRevision`、`visibilityRevision`、`isPluginInstalled`、`isPluginEnabled`、`isVisible`，失败时继续设置 `_homeDetailError` + SnackBar（100% 守住既有 `home_hub_page_test.dart:1256` 契约），成功时打开 `VideoDetailPage`；② `SoloHeroSection` 外部视频结果行补齐 `2:3` `VideoPosterArtwork` 缩略图与 `ExtensionMetaBadges`（受 `showNsfw` 门控）。 | `home_hub_page_test.dart`、`video_parity_and_mihon_badges_e2e_test.dart`：覆盖外部视频点击进 `VideoDetailPage`、`getDetail` 期间关闭 `showNsfw`/停用源阻止进页、以及 `getDetail` 报错维持 `home_detail_error_banner`。 |
| **V4（`GuoappManifest.lang` 硬编码 + v1 可选 `lang`/`nsfw`）** | ① `ExtensionLanguageCatalog.tryNormalizeOptionalTag(Object?)` 严格校验可选 BCP-47 字段（拒绝控制字符与非字符串）；② `GuoappManifest` 与 `GuoappIndexEntry` 依次解析 `lang` → `language` → `locale`，缺省回落 `'zh'`（保证中文小果源在「仅中文」下不被误过滤），非中文小果源正确归入对应语言分组；③ `PluginManifest.fromJson` v1 分支安全保留可选合法 `lang`（缺省 `'all'`）、`description`、`nsfw`（若显式 `true` 则设 `contentWarning: 'nsfw'`）。 | `video_parity_and_lang_models_test.dart`：覆盖小果源显式 `lang: 'ja'`/`language: 'en-US'`/`locale: 'zh_TW'`、缺省回落 `'zh'`、非法控制字符拒绝，以及「仅中文」筛选保留中文小果源且正确过滤日英小果源。 |
| **V5（本地导入截断字段 + 小果无搜索提示）** | ① `PluginHubController.validateLocalPluginDraft` 错误提示补齐 `getStream`；`importLocalPlugin` 保留完整清单字段；② `ExtensionDetailsPanel` 与 `ExtensionBrowsePage` 读取小果只读清单后，若 `!guoappManifest.supportsSearch` 在详情信息区与搜索空态展示温和提示「该小果源未声明搜索能力，建议浏览热门或最新」。 | `video_parity_and_lang_models_test.dart`、`sources_tab_and_details_ui_test.dart`。 |
| **V6（外部/小果视频收藏不可见）** | 在 `HomeHubPage` 新增轻量外部影视收藏记录键 `cadence_external_video_favorites_v1`（仅存逻辑坐标 `(repoUrl, pluginId, mediaId)` + `title` + `sourceLabel` + `coverUrl` + `savedAtMs`，**严禁**持久化 `coverHeaders` / `coverTransform` / 流直链，100% 严守红线 3）；在「发现 → 收藏」合并展示内置与外部收藏，严格按 `_isVideoSourceEnabled` 与 `_pluginHub.isVisible` 过滤（关 `18+` 或停用/卸载/退订立即隐藏），点击复用 `_openPluginVideoDetail` 实时校验并拉取最新详情。 | `video_parity_and_mihon_badges_e2e_test.dart`：收藏外部/小果视频后出现在「发现 → 收藏」，支持跨仓同 ID 隔离；关 `18+` 或停用源后立即隐藏且不落盘任何请求头/直链。 |
| **V7（遗留「同看」文案）** | 将 `watch_top_hud.dart`、`watch_sync_overlays.dart`、`hot_promote_sheet.dart` 共 6 处 `退出同看` / `发起同看` 统一为 `退出房间` / `发起一起看`。 | `flutter test` 全量回归零破坏。 |

---

## 四、冻结的跨轨 Dart 接口契约（各轨严禁私改签名）

### 4.1 Wave 1（Track A）冻结导出契约

1. **`ExtensionLanguageCatalog`（`client/lib/core/plugin/source_preferences.dart`）**：
   ```dart
   /// Mihon-style concise badge label:
   /// `zh`->`中文`, `zh-Hans`->`简中`, `zh-Hant`->`繁中`, `ja`->`日本語`,
   /// `en`->`English`, `ko`->`한국어`, `all`->`多语言`, others -> `displayName(tag)`.
   static String mihonBadgeLabel(String rawLang);

   /// Strictly validates an optional BCP-47-like language field from third-party
   /// manifests (`guoapp` / v1). Returns `null` if null/empty, normalized tag if
   /// valid, or throws [FormatException] on non-string / control chars / illegal syntax.
   static String? tryNormalizeOptionalTag(Object? raw);
   ```
   - 保留 `shortBadgeLabel(String)` 与 `displayName(String)` 原有行为 100% 不变。

2. **`GuoappManifest` & `GuoappIndexEntry`（`client/lib/core/plugin/guoapp_models.dart`）**：
   - 新增构造可选字段：`this.lang = 'zh'`；
   - `parse()` 依次读取 `decoded['lang'] ?? decoded['language'] ?? decoded['locale']`，经 `ExtensionLanguageCatalog.tryNormalizeOptionalTag` 校验归一，缺失时为 `'zh'`；
   - `toPluginManifest(...)` 透传 `lang: lang`。

3. **`MediaDetail`（`client/lib/core/plugin/plugin_models.dart`）**：
   ```dart
   class MediaDetail {
     final String title;
     final String cover;
     final String desc;
     final List<PlayLine> lines;
     final Map<String, String> coverHeaders;
     final PluginImageTransform? coverTransform;
     final String year;
     final List<String> tags;
     final String? status;
     const MediaDetail({
       required this.title,
       required this.cover,
       required this.desc,
       required this.lines,
       this.coverHeaders = const {},
       this.coverTransform,
       this.year = '',
       this.tags = const [],
       this.status,
     });
   }
   ```

4. **`ExtensionMetaBadges` & `ExtensionNsfwFilter`（`client/lib/features/plugins/widgets/extension_meta_badges.dart`）**：
   ```dart
   enum ExtensionNsfwFilter {
     all('全部'),
     safeOnly('常规'),
     adultOnly('仅 18+');
     final String label;
     const ExtensionNsfwFilter(this.label);
   }

   bool matchesExtensionNsfwFilter({
     required bool isAdult,
     required bool showNsfw,
     required ExtensionNsfwFilter filter,
   });

   class ExtensionMetaBadges extends StatelessWidget {
     final String mediaType;
     final String lang;
     final bool isAdult;
     final bool showNsfw;
     final bool allowAdultPreview;
     final bool isGuoapp;
     final bool isBuiltIn;
     final bool isLocal;
     final bool showMediaType;
     final bool showLanguage;
     final bool singleLine;
     final String? keyPrefix;
     final Key? adultBadgeKey;
     final Key? languageBadgeKey;
     final List<Widget> extraBadges;
     final Widget? trailingMeta;
     const ExtensionMetaBadges({ ... });

     factory ExtensionMetaBadges.fromManifest(
       PluginManifest plugin, {
       Key? key,
       required bool showNsfw,
       bool showMediaType = true,
       bool showLanguage = true,
       bool showSourceOrigin = false,
       bool singleLine = false,
       String? keyPrefix,
       List<Widget> extraBadges = const [],
       Widget? trailingMeta,
     });
   }
   ```

5. **`LocalCatalogItem` & `SoloHeroSection`（`client/lib/features/home/widgets/solo_hero_section.dart`）**：
   - `LocalCatalogItem`：`this.year = ''`（内置 3 部作品显式传 `'2008'`/`'2010'`/`'2012'`），新增可选字段 `this.sourceLang = ''`、`this.sourceIsAdult = false`；
   - `SoloHeroSection`：新增可选字段 `this.showNsfw = false`。

### 4.2 Wave 2（Track B & Track C）对外可选参数契约（兼容全部既有调用方）

- `SourcesTabView`：新增可选 `final ValueChanged<PluginManifest>? onBrowseSearch;`；
- `ExtensionDetailsPanel` & `ExtensionDetailsPage`：新增可选 `final ValueChanged<PluginManifest>? onBrowseSearch;`；
- `ExtensionsTabView`：保持原有构造函数签名不变，`onBrowseExtension` 同时承接仅搜索源（由 `PluginHubPanel` 路由至 `ExtensionBrowseMode.search`）；
- `SettingsHubPage`（Track D）：新增可选 `this.showNsfw = false`、`this.onShowNsfwChanged`。

---

## 五、零重叠 Wave / Track 施工拆分矩阵（3 Waves · 4 Tracks · 33 文件）

> **铁律**：下列 33 个文件严格实行单轨所有权，任意两轨之间 **0 文件交集**；Wave 2 中 Track B 与 Track C 可 100% 并行推进。

### Wave 1 — Track A：核心模型、语言真源与 `ExtensionMetaBadges` 底座（9 文件）

| 文件路径 | 变更类型 | 职责摘要 |
| --- | --- | --- |
| [client/lib/core/plugin/source_preferences.dart](../../client/lib/core/plugin/source_preferences.dart) | 修改 | 新增 `ExtensionLanguageCatalog.mihonBadgeLabel` 与 `tryNormalizeOptionalTag`（保留 `shortBadgeLabel` 兼容）。 |
| [client/lib/core/plugin/guoapp_models.dart](../../client/lib/core/plugin/guoapp_models.dart) | 修改 | `GuoappManifest` & `GuoappIndexEntry` 解析可选 `lang`/`language`/`locale`（缺省 `'zh'`）并透传至 `PluginManifest`。 |
| [client/lib/core/plugin/plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart) | 修改 | `MediaDetail` 补齐 `coverHeaders`/`coverTransform`/`year`/`tags`/`status`；`PluginManifest.fromJson` v1 安全保留可选 `lang`/`nsfw`/`description`。 |
| [client/lib/core/plugin/guoapp_isolate_engine.dart](../../client/lib/core/plugin/guoapp_isolate_engine.dart) | 修改 | `_parseAndCacheDetail` 提取详情 `coverHeaders`/`coverReferer`/`year`/`tags`/`status`。 |
| [client/lib/features/plugins/plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart) | 修改 | `validateLocalPluginDraft` 补齐 `getStream` 提示；`importLocalPlugin` 不再丢失清单字段；诊断文本分级更新为 `18+ (nsfw)`。 |
| `client/lib/features/plugins/widgets/extension_meta_badges.dart` | **新建** | 单一复用 `ExtensionMetaBadges` 与 `ExtensionNsfwFilter`，冻结 `18+` / 语言视觉 Token、`ValueKey` 与 `showNsfw` 双重门控。 |
| [client/lib/features/home/widgets/solo_hero_section.dart](../../client/lib/features/home/widgets/solo_hero_section.dart) | 修改 | `LocalCatalogItem` 取消硬编码 `year = '2026'` 并补 `sourceLang`/`sourceIsAdult`；首页外部视频命中行升级带 `2:3` 封面与 `ExtensionMetaBadges`。 |
| `client/test/core/plugin/video_parity_and_lang_models_test.dart` | **新建** | 覆盖 `GuoappManifest.lang`、`MediaDetail` 封面头/变换、`PluginManifest` v1 可选字段、`ExtensionMetaBadges` 双主题与 `showNsfw` 门控。 |
| [client/test/core/plugin/source_preferences_test.dart](../../client/test/core/plugin/source_preferences_test.dart) | 修改 | 补充 `mihonBadgeLabel` 与 `tryNormalizeOptionalTag` 正反例单测。 |

### Wave 2（100% 并行）— Track B：图源页、扩展详情、单源浏览与语言筛选（5 文件）

| 文件路径 | 变更类型 | 职责摘要 |
| --- | --- | --- |
| [client/lib/features/plugins/widgets/sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart) | 修改 | 接入 `ExtensionMetaBadges`（含长按菜单头）；仅搜索源主行点击走 `onBrowseSearch`；筛选栏新增 `sources_show_nsfw_toggle`（`显示 18+`）与开启态 `ExtensionNsfwFilter`。 |
| [client/lib/features/plugins/widgets/extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart) | 修改 | 头部切 `ExtensionMetaBadges`；分级指标改为 `18+`；为所有已启用源开放「源内搜索」按钮（`onBrowseSearch`）；小果 `!supportsSearch` 显示清晰提示。 |
| [client/lib/features/plugins/widgets/extension_browse_page.dart](../../client/lib/features/plugins/widgets/extension_browse_page.dart) | 修改 | AppBar 接入紧凑 `ExtensionMetaBadges`（补齐语言与 `18+`）；详情封面头/变换与 `year`/`tags`/`sourceLang`/`sourceIsAdult` 完整透传；小果 `!supportsSearch` 提示。 |
| [client/lib/features/plugins/widgets/language_filter_sheet.dart](../../client/lib/features/plugins/widgets/language_filter_sheet.dart) | 修改 | 去除裸 `$langKey` 展示；单源行接入 `ExtensionMetaBadges` 显示 `18+`。 |
| [client/test/features/plugins/sources_tab_and_details_ui_test.dart](../../client/test/features/plugins/sources_tab_and_details_ui_test.dart) | 修改 | 补充仅搜索视频源跳转、图源页 `显示 18+` 与 `ExtensionNsfwFilter`、详情页 `18+` 与「源内搜索」按钮回归。 |

### Wave 2（100% 并行）— Track C：扩展页、全局搜索、商店组件与小果导入预览（7 文件）

| 文件路径 | 变更类型 | 职责摘要 |
| --- | --- | --- |
| [client/lib/features/plugins/widgets/extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart) | 修改 | `ExtensionMicroBadge.nsfw` 统一为 `18+`，`language` 委派 `mihonBadgeLabel`；`ExtensionCatalogTile` 与 `ExtensionInstalledTile` 切换 `ExtensionMetaBadges`（全显语言含 v1/`all` + `小果源` 标 + 允许仅搜索源浏览）。 |
| [client/lib/features/plugins/widgets/extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart) | 修改 | `store_show_nsfw_toggle` 文案升级 `显示 18+`；开启态展示 `ExtensionNsfwFilter` 并纳入 `ExtensionsCatalogCache`（关 `18+` 自动复位）；已装仅搜索源开放 `onBrowse`。 |
| [client/lib/features/plugins/widgets/global_search_page.dart](../../client/lib/features/plugins/widgets/global_search_page.dart) | 修改 | 源分组头接入 `ExtensionMetaBadges`（补齐 `18+` 与全量语言标）；语言芯片切 `mihonBadgeLabel`；视频点击透传 `detail.coverHeaders`/`coverTransform`/`year`/`tags`/`sourceLang`/`sourceIsAdult`。 |
| [client/lib/features/plugins/widgets/guoapp_import_sheet.dart](../../client/lib/features/plugins/widgets/guoapp_import_sheet.dart) | 修改 | `GuoappModulePreviewCard` 接入 `ExtensionMetaBadges(allowAdultPreview: true)`（补齐语言标并统一 `18+`，保留 `guoapp_preview_nsfw_badge` Key）；文案统一「显示 18+」。 |
| [client/test/features/plugins/extension_store_v2_ui_test.dart](../../client/test/features/plugins/extension_store_v2_ui_test.dart) | 修改 | 同步 L386 `NSFW` → `18+`；补充 `ExtensionNsfwFilter` 与 v1/`all` 语言徽标断言。 |
| [client/test/features/plugins/global_search_ui_test.dart](../../client/test/features/plugins/global_search_ui_test.dart) | 修改 | 补充全局搜索源头 `18+`、v1/小果语言徽标与视频详情跨源封面头透传回归。 |
| [client/test/features/plugins/guoapp_import_sheet_test.dart](../../client/test/features/plugins/guoapp_import_sheet_test.dart) | 修改 | 补充小果导入预览卡语言徽标与 `18+` 统一标记回归。 |

### Wave 3 — Track D：首页 / 详情页 / 设置页 / 工作台整合 + E2E 与文档同步（12 文件）

| 文件路径 | 变更类型 | 职责摘要 |
| --- | --- | --- |
| [client/lib/features/home/widgets/plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart) | 修改 | 接线 `SourcesTabView` 与 `ExtensionDetailsPanel`/`Page` 的 `onBrowseSearch` 回调至 `ExtensionBrowsePage(initialMode: search)`。 |
| [client/lib/features/home/video_detail_page.dart](../../client/lib/features/home/video_detail_page.dart) | 修改 | 条件展示年份与片长（彻底消除 `2026` / `00:00`）；头部与来源抽屉展示 `ExtensionMetaBadges`；支持可选 `PluginHubController` 实时收敛关闭 `18+`。 |
| [client/lib/features/home/home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart) | 修改 | `_openExternalHitFromHome` 统一走安全 `VideoDetailPage`（带异步修订/NSFW 复核且保持 `_homeDetailError`）；实现外部影视收藏轻量逻辑快照 `cadence_external_video_favorites_v1`（严格 `isVisible` 与启停门控）；向 `SettingsHubPage` 透传会话级 `showNsfw`。 |
| [client/lib/features/settings/settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart) | 修改 | 新增会话级 `settings_show_nsfw_switch`（「显示 18+ 成人扩展（NSFW）」），明确提示不持久化、重启自动关闭。 |
| [client/lib/features/rooms/widgets/room_media_switcher_sheet.dart](../../client/lib/features/rooms/widgets/room_media_switcher_sheet.dart) | 修改 | 房内视频搜索结果行补齐紧凑 `ExtensionMetaBadges`（语言 + `18+`，受 `pluginHub.showNsfw` 门控）。 |
| [client/lib/features/watch_room/widgets/watch_top_hud.dart](../../client/lib/features/watch_room/widgets/watch_top_hud.dart) | 修改 | 清理 3 处遗留 `退出同看` 文案为 `退出房间`。 |
| [client/lib/features/watch_room/widgets/watch_sync_overlays.dart](../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart) | 修改 | 清理 2 处遗留 `退出同看` 文案为 `退出房间`。 |
| [client/lib/features/watch_room/widgets/hot_promote_sheet.dart](../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart) | 修改 | 清理 1 处遗留 `发起同看` 文案为 `发起一起看`。 |
| `client/test/features/plugins/video_parity_and_mihon_badges_e2e_test.dart` | **新建** | 端到端集成测试：4 视口 + 48dp Android 导航栏 + `0×0`/`10×10` 预热恢复 + 亮/暗双主题 `18+` & 语言徽标全覆盖 + 仅搜索视频源直达 + 首页/全局搜索进 `VideoDetailPage`（零 `2026`/`00:00`）+ 外部影视收藏与关 `18+`/停用即时收敛 + 设置页会话级 `showNsfw` 零持久化断言。 |
| [client/test/features/home/home_hub_page_test.dart](../../client/test/features/home/home_hub_page_test.dart) | 修改 | 补充首页外部视频命中进 `VideoDetailPage` 与加载中关闭 `18+` 拦截回归（既有 `home_detail_error_banner` 用例保持原样全绿）。 |
| [docs/architecture/subsystems/ui-design.md](../architecture/subsystems/ui-design.md) | 修改 | 同步 `ExtensionMetaBadges`、Mihon 语言与 `18+` 标记规范、设置页会话级入口与外部影视收藏门控说明。 |
| [docs/architecture/subsystems/extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) | 修改 | 同步 `MediaDetail` 可选字段（`coverHeaders`/`coverTransform`/`year`/`tags`/`status`）与 `GuoappManifest.lang` 归一化约定。 |

---

## 六、既有测试影响清单（提前排查，零意外红灯）

| 既有测试文件 | 实查影响点 | 处理方式 |
| --- | --- | --- |
| [extension_store_v2_ui_test.dart](../../client/test/features/plugins/extension_store_v2_ui_test.dart#L386) | L386 显式断言 `expect(find.text('NSFW'), findsOneWidget)` | Track C 同步更新为 `expect(find.text('18+'), findsOneWidget)`；保留 `ValueKey('store_show_nsfw_toggle')`。 |
| [guoapp_import_sheet_test.dart](../../client/test/features/plugins/guoapp_import_sheet_test.dart#L483) | L483 断言 `find.byKey(const ValueKey('guoapp_preview_nsfw_badge'))`（按 Key 而非文本） | Track C 保留该 `ValueKey` 挂于 `18+` 徽标，既有断言 100% 直接通过并新增语言标断言。 |
| [source_preferences_test.dart](../../client/test/core/plugin/source_preferences_test.dart#L72-L78) | 断言 `shortBadgeLabel('en') == 'EN'`、`shortBadgeLabel('ja') == 'JA'` 等 | Track A 保留 `shortBadgeLabel` 行为不变，新增 `mihonBadgeLabel` 独立方法与单测。 |
| [sources_tab_and_details_ui_test.dart](../../client/test/features/plugins/sources_tab_and_details_ui_test.dart#L418-L422) | 断言点击 `language_preset_zh_only` 后 `enabledLanguageKeys == {'zh'}` | 保持 `仅中文` 预设键集合为 `{'zh'}` 不变，既有断言零变动。 |
| [home_hub_page_test.dart](../../client/test/features/home/home_hub_page_test.dart#L1256-L1268) | 断言点击失败外部命中后展示 `home_detail_error_banner` 且不推 `WatchPage` | Track D 保持 `_homeDetailError` 错误展示契约不变，既有断言 100% 绿灯。 |
| [buffering_settings_ux_test.dart](../../client/test/features/settings/buffering_settings_ux_test.dart#L279)、[e2e_guoapp_video_import_wiring_test.dart](../../client/test/e2e_guoapp_video_import_wiring_test.dart#L479) 等 | 直接实例化 `SettingsHubPage` / `SourcesTabView` / `ExtensionDetailsPanel` / `ExtensionDetailsPage` | 所有新增构造参数均为带安全默认值的可选命名参数，零编译破坏。 |

---

## 七、4 视口、预热恢复与独立 `REVIEW.md` 对抗审阅清单

### 7.1 必跑 UI 矩阵（全部断言 `tester.takeException() == null`）

- **4 视口覆盖**：
  1. 移动竖屏 **`390×844`** + `viewPadding: EdgeInsets.only(bottom: 48)`（模拟 Android 48dp 三键导航栏，覆盖 `padding.bottom == 48` 与 `padding.bottom == 0` 两种安全区传递场景）；
  2. 移动紧凑横屏 **`844×390`**（含软键盘弹出 `viewInsets.bottom: 180` 场景）；
  3. 平板 **`768×1024`**；
  4. 桌面宽屏 **`1280×800`**（Master-Detail 右侧详情栏展开态 + 悬停快捷操作）。
- **冷启预热恢复**：对修改涉及页面分别以 **`0×0`** 和 **`10×10`** 预热一帧后恢复至 `390×844` 与 `1280×800`，断言零异常且徽标/筛选/列表完整可用。
- **亮暗双主题对拍**：分别在 `ThemeMode.light` 与 `ThemeMode.dark` 下验证 `ExtensionMetaBadges` 中 `18+`、语言、媒体类型徽标色彩均来自 `Theme.of(context).colorScheme` 且零溢出。

### 7.2 独立 [REVIEW.md](../../REVIEW.md) 对抗审阅重点（Wave 4 另起干净上下文执行）

1. **NSFW 硬隔离对抗**：
   - 冷启动 `SharedPreferences` 零 `nsfw` 持久化键；
   - `showNsfw == false` 时，成人源（含 Spec v2 漫画、Spec v2 视频、小果影视源、外部视频收藏）在 10 处展示位、计数分母、语言筛选计数、最近使用、已置顶、全局搜索、详情侧栏中 **0 泄漏**；
   - `showNsfw: true → false` 并发竞态（含首页外部视频 `getDetail` 在途、小果导入预览弹窗打开态、扩展详情与视频详情打开态）均立即收敛、停播、清空且零落盘。
2. **红线 3 / 6 安全对抗**：
   - 外部影视收藏 `cadence_external_video_favorites_v1` 落盘 JSON 严禁包含 `coverHeaders`、`coverTransform`、视频流直链或签名参数；
   - `MediaDetail.coverHeaders` / `coverTransform` 严格遵守 `pluginHeaders` / `PluginImageTransform.fromJson` 校验，非法控制字符、跨源跳转私有头泄漏全拦截；
   - `GuoappManifest.lang` 拒绝控制字符、过长或非法字符，不得绕过 `ComicKey` / `PlainText` 约束。
3. **锁死红线复核**：
   - `git diff --name-only main..HEAD` 确认零 `client/pubspec.yaml`、零 `client/pubspec.lock`、零 `server/**`、零 `shared/**` 改动；
   - 全量 `make verify` 与 `node scripts/rule-index.mjs check` 实跑全绿。

---

## 八、验证命令（施工完成后必跑）

- 增量定向：
  - `cd client && flutter analyze --no-pub`
  - `cd client && flutter test --no-pub test/core/plugin/video_parity_and_lang_models_test.dart test/core/plugin/source_preferences_test.dart test/features/plugins/ test/features/home/home_hub_page_test.dart`
- 全量交付门禁（根目录）：
  - `make verify`
  - `node scripts/rule-index.mjs check`
  - `git diff --check main..HEAD`
