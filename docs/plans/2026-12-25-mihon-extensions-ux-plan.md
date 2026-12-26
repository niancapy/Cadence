# Cadence 对标 Mihon 全面优化扩展与图源管理体验施工计划（2026-12-25）

> 架构调研与零文件重叠多轨并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审计后归档，不留临时草稿。

- **目标与验收标准**：
  1. **彻底解耦「图源浏览」与「扩展管理」**：在保留 Cadence 既有四顶层导航（`发现` / `房间` / `扩展` / `设置`）的前提下，将「扩展」工作区重构为对标 **Mihon**（`mihonapp/mihon@f0c8cca`）的清晰双段架构——**`图源`（日常找源看漫画/看影视）**与**`扩展`（安装/更新/卸载/1,243+ 目录管理）**，并将**全局跨源搜索**、**语言多选筛选**、**扩展仓库管理**与**扩展详情**独立为职责单一的一等入口。
  2. **1,243+ 扩展规模丝滑体验**：支持持久化多选语言筛选（默认优先突出中文与常用语言而不淹没在 1,243 个全球源里）、扁平虚拟化 `SliverList.builder`、200ms 筛选防抖与索引结果缓存（杜绝每帧 O(N log N) 全量重排）、状态分区（`可更新 + 一键全部更新与逐项进度/错误回滚` → `已安装` → `按语言分组可安装目录`）与懒加载 0 脚本下载。
  3. **Mihon 级全局跨源搜索与单源浏览闭环**：受控并发（上限 4）跨已安装且启用源并行检索，按源分块横向海报轮播（`MihonPosterCard` + `PluginNetworkImage`）+ 顶部线性进度条 + 范围过滤（`全部已启用` / `仅置顶` / `仅有结果` / `媒体类型` / `语言`）+ 脱敏中文报错与单源重试 + 点击源标题直达带初始词的 `ExtensionBrowsePage` + 输入防抖与 `CancelToken` 即时取消。
  4. **桌面宽屏与移动竖屏双端原生级适配**：桌面宽屏（`1280×800`）提供全宽工作台 + `>= 1100dp` Master-Detail 右侧非阻塞扩展详情栏 + 悬停快捷操作 + `/` / `Ctrl+K` / `Esc` 键盘快捷键；平板（`768×1024`）自适应单列抽屉；移动竖屏（`390×844` 含 48dp 三键底栏 `viewPadding` 避让）与紧凑横屏（`844×390`）单手友好分段 + 吸顶紧凑筛选条；全页保留 `< 260×120` 预热期整页 `Scaffold` 保护。
  5. **9 条锁死红线 100% 守恒**：零新增 `pubspec.yaml` / `pubspec.lock` 依赖、零 `server/**` / `shared/**` 改动、HTTPS 仓库与同源脚本硬约束、NSFW 默认关闭全链路硬隔离（含逐项批量更新 `await` 复核与语言计数隔离）、`(repoUrl, pluginId)` 多仓作用域隔离与即时撤权、懒加载 + 逐项 SHA-256 验签与错误回滚、所有图标/封面走 `PluginNetworkImage` 正确处理 `coverTransform`、四视口与预热保护、零文件重叠施工拆分与全量 `make verify` 绿灯。
- **当前状态**：规划基线为分支 `念念/plan-mihon-extensions-ux` @ `8e3facd87b3e10fdba4fe0fae1dcea74f245a900`，上游对照基准为 `mihonapp/mihon` @ `f0c8ccac1594433af68add8fd8ee0d02d2b1291e`（短 SHA `f0c8cca`）。本轮仅交付本施工计划与 [开源参考](../architecture/oss-references.md) 更新，零业务代码与依赖锁文件改动。

## 进度

- [x] 通读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[界面设计](../architecture/subsystems/ui-design.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md)、[开源参考](../architecture/oss-references.md)、[测试规范](../rules/test-standards.md)、[REVIEW.md](../../REVIEW.md)，并执行 `node scripts/rule-index.mjs for ...` 路由核查。
- [x] 完成 Cadence 现网插件/扩展/图源/首页/设置真实源码逐行审计，定位 12 项 1,243+ 规模体验痛点与 4 项安全/状态缺口。
- [x] 隔离浅克隆并源码级研读 `mihonapp/mihon@f0c8ccac1594433af68add8fd8ee0d02d2b1291e` 全部 Browse / Sources / Extensions / Details / GlobalSearch / Filter / ExtensionStores 实现，同步更新 [开源参考](../architecture/oss-references.md)。
- [x] 冻结跨轨 Dart 接口契约（Model / Preference 键名 / Controller 方法签名 / 回调与测试替身 / `ValueKey` 契约）、零重叠三波四轨文件归属矩阵与 6 个既有测试文件同步清单。
- [ ] **Wave 1 — Track A**：核心引擎、源偏好持久化、可取消并发搜索控制器、逐项进度批量更新与单源缓存清理管线。
- [ ] **Wave 2（100% 并行，零重叠）— Track B & Track C**：Track B（图源页 + 多选语言筛选 + 扩展详情面板 + 单源浏览页搜索升级）与 Track C（1,243+ 虚拟化扩展页 + 全局跨源搜索页 + 独立仓库管理页 + `ExtensionAvatar` 切 `PluginNetworkImage`）。
- [ ] **Wave 3 — Track D**：`PluginHubPanel` Mihon 工作台集成壳层 + 桌面 Master-Detail / 快捷键 + `HomeHubPage` 接线 + 6 个既有测试同步 + 四视口/预热/撤权 E2E + 子系统文档同步。
- [ ] **Wave 4 — 集成收口**：全量 `make verify`、`node scripts/rule-index.mjs check`、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，以及执行 `compound-lessons` 收口。

---

## 一、现状源码审计（1,243+ 规模痛点）vs 上游 Mihon 源码机制对照

### 1.1 Cadence 现网真实源码审计清单（含精确路径与行号）

| 编号 | 模块与源码位置 | 1,243+ 扩展规模下的真实痛点、架构短板与状态/安全缺口 |
| --- | --- | --- |
| **G1** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L204-L206)、[L896-L953](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L896-L953) | **三段心智混杂**：「已安装」「扩展商店」「探索与搜索」并列在同一分段中。日常找源看漫画要切「探索与搜索」找横向 `ActionChip` 或在「已安装」长列表中按仓库翻找，缺少 Mihon 的「图源（日常消费） vs 扩展（安装更新维护）」清晰解耦。 |
| **G2** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1060-L1280) | **缺少「图源页（Sources）」核心高频能力**：已安装列表按仓库粗暴分组，**无「最近使用（Last Used）」**、**无「已置顶（Pinned）」**、**无按语言分组**、**无行内点击进热门 / 右侧直达「最新」快捷按钮**、**无长按/更多菜单（停用/详情/清缓存）**。安装 30 个漫画源后每次找常看源都要上下翻找。 |
| **G3** | [extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L14-L53)、[L331-L398](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L331-L398) | **语言筛选简陋且不持久化**：仅有 5 个硬编码单选芯片（`全部 / 中文 / 英文 / 日文 / 其他`），无法区分/多选 `zh-Hans`、`zh-Hant`、`all`、`ko`、`es` 等 30+ 语种，且状态只存在局部 `_storeLangFilter` 字段中，切页或重启即丢失，1,243 个全球源每次打开全部铺开。 |
| **G4** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1456-L1471)、[extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L78-L115) | **1,243+ 目录每帧全量 O(N log N) 重算 + 无状态分区**：每次 `setState()`（包含输入每个搜索字符、状态提示关闭、单个扩展开始安装）都会在 `build()` 里同步遍历 1,243 项做 `.toLowerCase()` 与 `sort()` 且零输入防抖；商店内所有扩展混排在扁平列表里，缺少 Mihon 的 **`可更新（带一键全部更新）` → `已安装` → `按语言分组可安装目录`** 清晰分区与分组头。 |
| **G5** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart)（基线 `8e3facd` 第 1680–1940 行）、[plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L1666-L1708)、[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L1110-L1141) | **全局搜索体验落后且并发失控**：① 视频与漫画分两条割裂管道渲染为纯文本扁平 `ListTile`，无按源分块的横向海报轮播（Horizontal Carousel）、无顶部进度条、无「仅置顶 / 仅有结果 / 语言 / 媒体」范围筛选、无单源独立加载/报错/重试卡片；② `PluginHubController.searchEnabled` 串行 `for` 搜视频，而 `PluginRepositoryService._searchEnabled` 用**无界 `Future.wait`** 并发拉起全部漫画源（安装 40 个源即同时创建 40 个 QuickJS 实例 + 40 路网络请求）；③ 输入框无防抖，且无源头点击跳入单源带词浏览。 |
| **G6** | [js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart#L224-L253)、[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L1060-L1105) | **浏览/搜索请求未透传 `CancelToken`**：`JsPluginRuntime._call` 底层已支持 `CancelToken`，但 `search` / `searchPage` / `getPopular` / `getLatest` 未接收并透传 `CancelToken`，导致用户改词、切页、退出或撤权时仅能靠代次丢弃结果，底层 HTTP 请求仍在后台跑完占带宽。 |
| **G7** | [extension_browse_page.dart](../../client/lib/features/plugins/widgets/extension_browse_page.dart#L16-L90)、[L330-L435](../../client/lib/features/plugins/widgets/extension_browse_page.dart#L330-L435) | **单源浏览页缺源内搜索与「最近使用」记录**：`ExtensionBrowsePage` 仅支持 `popular` / `latest` 两种模式，无法在单个源内直接搜书，也无法承接全局搜索点击源标题跳入的 `initialQuery`；打开某源浏览时亦不记录 `lastUsedSource`。 |
| **G8** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1605-L1635)、[extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L401-L650) | **完全缺失「扩展详情（Extension Details）」与单源缓存清理**：点击商店/已安装条目无详情页或侧栏，无法查看完整 ID、所属仓库、SHA-256 摘要、支持能力（Popular/Latest/Search/Detail/Pages/Streams）、origin 溯源或诊断信息；底层 [comic_disk_image_cache.dart](../../client/lib/core/comic/comic_disk_image_cache.dart#L152-L164) 虽已有 `clearPartition`，但未向上贯通到 `ComicImagePreloader` / `LocalComicController` / `PluginHubController` UI。 |
| **G9** | [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L16-L48)、[plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1479-L1500)、[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L293) | **仓库管理零散且丢弃元数据**：`PluginRepositoryService` 已持久化完整 `index.v2.json`（含 `repo.name / shortName / website / iconUrl / updatedAt`），但 `SubscribedRepoRecord` 丢弃了全部元数据，UI 只能展示裸 host（如 `raw.githubusercontent.com`）；无独立仓库管理页/抽屉，无上次刷新时间、同步状态、复制地址与删除二次确认（商店顶部 `InputChip` 点 `×` 直接无确认误删仓库！）。 |
| **G10** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L774-L800)、[L990-L1055](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L990-L1055) | **桌面宽屏空间浪费且无快捷键**：在 `1280×800` 桌面端强行将整页锁在居中 `maxWidth: 1080` 单栏，无 Master-Detail 右侧详情分栏、无鼠标悬停快捷钮、无 `/` 或 `Ctrl+K` 聚焦搜索及 `Esc` 分层关闭；`showPluginHubSheet` 弹窗高度硬编码 `maxWidth: 820, maxHeight: 700`。 |
| **G11** | [extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L183-L195) | **安全缺口 ①：`ExtensionAvatar` 绕过 `PluginNetworkImage`**：直接使用裸 `Image.network(iconUrl)`，既不走 `plugin_http.dart` 共享 Keep-Alive 池与逐跳跨源重定向剥离，也偏离「所有列表/封面图走 `PluginNetworkImage`」统一规范。 |
| **G12** | [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L1546)、[L1630-L1680](../../client/lib/features/plugins/plugin_hub_controller.dart#L1630-L1680)、[plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1506) | **安全/状态缺口 ②–④（NSFW 计数、批量更新竞态与版本比较）**：① `plugin_hub_sheet.dart:1506` 将含未安装 NSFW 源的 `catalog.length` 直接显示在计数分母中（如 `258 / 260` 泄漏隐藏成人源数量）；② `applyAvailableUpdates` 在逐项 `await` 更新期间未复核 `isVisible(item.latest)` 与 `catalogRevision`，且无逐项进度/错误回滚 UI（无 `onApplyUpdates` 注入时甚至误调 `subscribeRepository` 而非更新 v2 已装脚本）；③ 无 `onCheckUpdates` 注入时 `current.version != latest.version` 未用数值版本比较，降级也会误报更新。 |

---

### 1.2 上游 Mihon（`mihonapp/mihon@f0c8cca`）源码机制对照表

> 已于隔离临时目录浅克隆 `https://github.com/mihonapp/mihon`（完整 SHA：`f0c8ccac1594433af68add8fd8ee0d02d2b1291e`）并逐行查证以下源文件，提炼适配 Cadence 多媒体（漫画 + 影视）与双端（桌面 + 移动）架构的落地策略：

| 体验域 | Mihon 真实源码路径与核心机制 | Cadence 适配与增强落地策略 |
| --- | --- | --- |
| **Browse 顶层信息架构** | `ui/browse/BrowseTab.kt:23-59`：`TabbedScreen` 清晰划分为 `sourcesTab`（日常浏览）+ `extensionsTab`（含可更新数 `badgeNumber` 与托管搜索栏）+ `migrateSourceTab`；重按底部 Browse 图标直达 `GlobalSearchRoute`。 | 保持 Cadence 4 顶层导航（`发现 / 房间 / 扩展 / 设置`）不变；在「扩展」工作区内重构为 **`图源` \| `扩展`（带更新数角标）** 双段主视图，顶栏一键直达 **`全局搜索`**、**`语言筛选`**、**`仓库管理`**、**`导入本地`** 与 **`检查更新`**（不引入书架迁移 Migration 以严守克制）。 |
| **图源页（Sources）** | `ui/browse/source/SourcesTab.kt:25-83`、`SourcesViewModel.kt:63-91`、`presentation/browse/SourcesScreen.kt:42-204`、`domain/source/interactor/GetEnabledSources.kt:14-44`：通过 `TreeMap` 将列表排为 `LAST_USED_KEY` → `PINNED_KEY` → 各语言分组；点击行进 `Listing.Popular`，右侧 `TextButton("Latest")` 直达 `Listing.Latest`，紧邻 `SourcePinButton` 置顶图标；长按弹 `SourceOptionsDialog`（置顶/取消置顶、停用）。 | 完全吸收 `最近使用` → `已置顶` → `按语言分组`（中文系置顶）结构，所有键按 `(repoUrl, pluginId)` 作用域隔离（杜绝跨仓同 ID 串置顶）；支持漫画与影视统一微标；长按与桌面悬停「更多」菜单支持 **置顶/取消置顶、停用、查看扩展详情、清除单源缓存**；`showNsfw == false` 时自动隐藏并清零成人源最近使用记录。 |
| **多选语言筛选（Sources / Extensions Filter）** | `domain/source/service/SourcePreferences.kt:32-47`（`enabledLanguages`、`pinnedSources`、`disabledSources`、`lastUsedSource`）、`presentation/browse/SourcesFilterScreen.kt:22-126`（按语言开关 + 展开勾选单源 Checkbox）、`presentation/browse/ExtensionFilterScreen.kt:20-68`（全目录语言开关列表）。 | 建立持久化 `SourcePreferencesController`（`SharedPreferences`）：支持 30+ BCP-47 语种可读中文名映射与安全计数（绝不计入隐藏 NSFW 源）；默认首次预设 `{zh, zh-Hans, zh-Hant, all, en, ja}` 突出中文与常用源，一键切换 `仅中文 / 常用 / 全部语言`；「图源筛选」模式下支持按语言展开单源开关，搜索词在其他未选语言有命中时提供「查看其他语言 N 个匹配」引导条。 |
| **扩展管理页（Extensions）** | `ui/browse/extension/ExtensionsViewModel.kt:55-120, 173-204`、`presentation/browse/ExtensionsScreen.kt:150-420`、`domain/extension/interactor/GetExtensionsByType.kt:12-63`：250ms 搜索防抖 + 多词逗号匹配；分组严格按 **`Updates Pending`（带分组头 `Update All` 按钮）→ `Not Loaded` → `Installed` → `Available`（按语言分组）**；每项携带 `InstallStep`（`Pending / Downloading / Installing / Error`）与圆形进度环 + 取消/重试；下拉刷新检查仓库。 | 采用单一扁平化虚拟列表（`SliverList.builder` + 预计算 `ExtensionListEntry` 缓存）承载 1,243+ 扩展，彻底消除 `build()` 每帧重排；分区为 **`可更新`（带「全部更新」与逐项进度/失败回滚条）→ `已安装` → `按语言分组可安装目录`**；顶部吸顶筛选支持 200ms 防抖本地搜索 + **媒体类型（`全部 / 漫画 / 影视`）** + **语言多选** + **仓库筛选** + **受控 `显示 NSFW`（默认关）**；保持按需懒安装 0 脚本下载与逐项 SHA-256 校验。 |
| **扩展详情（Extension Details）** | `presentation/browse/ExtensionDetailsScreen.kt:70-483`、`ui/browse/extension/details/ExtensionDetailsViewModel.kt:41-151`：大图标 + 名称/包名/所属仓库名 + 三栏信息卡（版本 \| 语言 \| 内容警告）+ 卸载操作 + 源开关 + 清除单源 Cookie/缓存 + 点击头部复制脱敏调试信息。 | 桌面宽屏（`>= 1100dp`）作为右侧 `380–420dp` **非阻塞 Master-Detail 详情面板**，移动/平板推入独立 `ExtensionDetailsPage`：展示图标、名称、完整 ID、版本、语言、媒体类型、所属仓库、NSFW/内容警告、SHA-256 摘要（可复制）、支持能力标签（热门/最新/搜索/详情/漫画页/视频流/图像变换支持）、启用/停用、置顶、安装/更新/卸载、直达热门/最新浏览、**清除单源缓存**（清分区图片/封面缓存不撤授权）与一键复制脱敏诊断摘要（严禁含 URL 直链/Cookie/私钥）。 |
| **全局跨源搜索（Global Search）** | `ui/browse/source/globalsearch/SearchViewModel.kt:52-200`、`GlobalSearchViewModel.kt:17-59`、`presentation/browse/GlobalSearchScreen.kt:23-107`、`GlobalSearchToolbar.kt:36-133`、`GlobalSearchResultItems.kt:31-100`、`GlobalSearchCardRow.kt:26-88`：`Dispatchers.IO.limitedParallelism(5)` 受控并发；顶部线性进度条 `progress / total`；范围过滤 `PinnedOnly / All` + `onlyShowHasResults`；动态重排（有结果置顶源优先）；每源独立 `Loading / Success(LazyRow) / Error`，点源标题跳单源带词浏览。 | 新建 `GlobalSearchController`（并发上限 **4**，保护 QuickJS 64 MiB 沙箱与远端防限流）与 `GlobalSearchPage`：统一覆盖已安装且启用的漫画与影视源；250ms 输入防抖 + 立即提交；每源独立 `CancelToken`（改词/换过滤/离页/撤权毫秒级取消 HTTP 并丢弃过期返回）；每源按 `GlobalSearchSourceSection` 呈现横向 `MihonPosterCard` 轮播（`PluginNetworkImage`）+ 独立加载态 + 空结果折叠 + 脱敏中文报错与**单源重试**；点源标题直达 `ExtensionBrowsePage(initialMode: search, initialQuery)`，点海报直达 `ComicDetailPage` / `VideoDetailPage`。 |
| **扩展仓库管理（Extension Stores）** | `presentation/more/settings/screen/browse/ExtensionStoresViewModel.kt:32-148`、`ExtensionStoresContent.kt:40-159`、`ExtensionStoresDialogs.kt:27-188`：独立仓库列表卡片，展示仓库图标与真实名称 `store.name`，支持新增（重复/格式实时校验）、刷新、复制地址、删除二次确认弹窗。 | 新增独立 `ExtensionReposSheet` / `ExtensionReposPage`：读取并展示 `index.v2.json` 真实 `repo.name / shortName` 与域名、总扩展数 & 已装数、上次刷新时间、同步状态与最近脱敏错误；支持新增 HTTPS 仓库（严禁 HTTP/片段/凭证/重复）、单仓刷新、全仓刷新、复制仓库地址、**二次确认删除**（明确告知将撤销该仓所有已安装扩展授权、清除缓存与搜索命中）。 |

---

## 二、目标信息架构与双端交互详设

### 2.1 顶层工作区与数据流架构

```mermaid
flowchart TD
    Home["HomeHubPage 四顶层导航\n发现 | 房间 | 扩展 | 设置"] --> Hub["PluginHubPanel (Mihon Browse 工作台)\n桌面 >=1100dp: Master-Detail 双栏 | 移动: 单栏"]
    Hub --> TopBar["顶栏工具区\n[图源 | 扩展(角标)] + 全局搜索(/) + 语言筛选 + 仓库管理 + 导入本地 + 检查更新"]
    TopBar --> Sources["SourcesTabView (图源页)\n最近使用 -> 已置顶 -> 按语言分组\n点击热门 / 右侧最新 / 置顶 / 长按菜单"]
    TopBar --> Extensions["ExtensionsTabView (扩展页)\n吸顶搜索+媒体/语言/仓库/NSFW筛选\n可更新(全部更新+进度) -> 已安装 -> 按语言分组 1243+ 目录"]
    TopBar --> GlobalSearch["GlobalSearchPage (全局跨源搜索)\n并发<=4 · 顶部进度条 · 范围过滤\n按源横向海报轮播 · 单源报错重试"]
    TopBar --> LangFilter["LanguageFilterSheet (持久化多选语言)\n预设: 仅中文/常用/全部 + 单源开关"]
    TopBar --> Repos["ExtensionReposSheet (独立仓库管理)\n仓库名/域名/数量/上次刷新/复制/单仓全仓刷新/确认删除"]
    Sources & Extensions --> Details["ExtensionDetailsPanel / Page\n桌面右侧 380-420dp 非阻塞栏 · 移动推页\nSHA-256 / 能力 / 启停 / 置顶 / 浏览 / 清单源缓存 / 脱敏诊断"]
    Sources & GlobalSearch & Details --> Browse["ExtensionBrowsePage (升级版)\n热门 | 最新 | 源内搜索(支持 initialQuery)\n记录 lastUsed · 撤权即时清空"]
```

### 2.2 批量更新与逐项回滚状态机

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Checking: checkForUpdates() (只读拉取索引 + 数值版本比较)
    Checking --> Ready: 发现 N 个可见且已启用已装扩展更新
    Ready --> Updating: updateAllAvailable() 或 单项 updatePlugin()
    Updating --> ItemRunning: 逐项执行 (先同步复核 isVisible & catalogRevision)
    ItemRunning --> ItemSkipped: NSFW已关闭 / 已卸载 / 已停用 / 仓库变更
    ItemRunning --> ItemSucceeded: 同源HTTPS下载 -> SHA-256验签 -> QuickJS manifest/nsfw一致 -> 原子激活
    ItemRunning --> ItemFailed: 校验失败/网络异常 -> 回滚本项旧版本状态，记录脱敏原因，继续下一项
    ItemSkipped --> NextOrDone
    ItemSucceeded --> NextOrDone
    ItemFailed --> NextOrDone
    NextOrDone --> ItemRunning: 仍有待更新项
    NextOrDone --> Summary: 全部结束 (汇报 成功数/失败数/跳过数，失败项保留在可更新区支持单点重试)
```

### 2.3 全局跨源搜索并发与取消状态机

- **并发调度**：`GlobalSearchController` 维护任务队列与固定并发槽位 `maxConcurrency = 4`（按优先级排程：置顶源 → 最近使用源 → 其余已启用源，按中文优先）；每启动 1 个源即绑定 1 个独立 `CancelToken` 并登记进 `_activeTokens`。
- **即时取消与防泄漏**：以下任意事件发生时，立即 `++_searchGeneration`、遍历 `_activeTokens` 全部 `.cancel('superseded')` 并清空队列：
  1. 用户修改关键词（经过 250ms 防抖或提交新词）或清空关键词；
  2. 用户切换范围过滤（`全部已启用 ↔ 仅置顶` / `媒体类型` / `语言`）；
  3. 离开/销毁 `GlobalSearchPage`；
  4. `PluginHubController.catalogRevision` 递增（停用、卸载、退订、更新、或关闭 `showNsfw`）——**同步清空**所有已失去授权或不再可见的源卡片与命中，绝不保留残留海报或允许旧点击回调触发详情加载。
- **空结果折叠与重试**：单源返回空数组时标记 `GlobalSearchSourceStatus.empty`（开启「仅显示有结果」胶囊时自动折叠隐藏）；单源失败时展示经 `PluginHubController.formatPluginError` 脱敏的固定中文原因 + 原位「重试」按钮（`retrySource(plugin)` 仅重跑该单源，不影响其他已完成轮播）。

### 2.4 双端自适应布局矩阵（严格对标 [ui-design.md](../architecture/subsystems/ui-design.md)）

| 视口规格 | 导航与容器形态 | 详情与弹窗形态 | 专项交互与安全区 |
| --- | --- | --- | --- |
| **桌面宽屏 `1280×800`**（`>= 1100dp`） | 左侧 `NavigationRail` + 全宽工作台（告别狭小居中单栏与小弹窗）；左主区（`flex: 1`，内含顶栏分段与吸顶筛选）+ 右侧可选 **`380–420dp` 非阻塞 `ExtensionDetailsPanel`**（点击扩展行或详情按钮滑入，`Esc` 或关闭按钮收起）。 | 仓库管理/语言筛选采用居中 `AlertDialog`（最大宽 `560dp`）或非阻塞侧栏；安装/更新全在内联完成。 | 鼠标悬停条目淡现快捷操作（热门/最新/置顶/详情）；键盘快捷键：`/` 或 `Ctrl+K` 聚焦当前搜索框（图源页直开全局搜索，扩展页聚焦商店筛选框，严格忽略输入框焦点态）；`Esc` 分层关闭（清空搜索 → 关详情栏 → 退出内联搜索）。 |
| **平板/中屏 `768×1024`**（`700..1099dp`） | 底部 `NavigationBar`（`< 900dp` 既有规则）或侧栏（`>= 900dp`）；单列全宽列表（左右 `20dp` 边距），吸顶单行筛选条。 | 点击扩展推入 `ExtensionDetailsPage`（或居中大弹窗）；全局搜索横向轮播每屏 5–6 张 `2:3` 海报。 | 兼顾触控最小 `48×48dp` 命中区与鼠标悬停反馈；横竖屏切换保留筛选状态与滚动位置。 |
| **移动竖屏 `390×844`**（含 48dp 三键导航栏） | 底部 `NavigationBar` + `SafeArea(top: false, maintainBottomViewPadding: true)`；顶栏单行「`图源` \| `扩展`」紧凑分段 + 右侧图标钮（`全局搜索` / `语言` / `仓库` / `更多`）；列表顶部采用 `SliverPersistentHeader` 紧凑吸顶筛选条。 | 扩展详情推入独立全屏 `ExtensionDetailsPage`；语言筛选与仓库管理采用带安全区的 `ModalBottomSheet`（`SafeArea(top: false)` + `cadenceExtraBottomClearance`）。 | 底部列表留白与全部弹窗/详情底栏强制加足 `cadenceExtraBottomClearance(context)`，保证 48dp 三键导航栏零遮挡；`< 380dp` 极窄屏自动切换无图标紧凑短标防止溢出。 |
| **移动紧凑横屏 `844×390`** | 左侧 `72dp` 紧凑 `NavigationRail`；顶栏压缩为单行低高度工具条，避免垂直空间被顶栏吃光；吸顶筛选条可单行横滑。 | 弹窗与底栏严格扣除 `viewInsets.bottom`（键盘高度）与 `viewPadding.bottom`，内部 `SingleChildScrollView` 可滚不溢出。 | 同上，全部交互目标在键盘弹出与横屏下均可点击且 `takeException() == null`。 |
| **冷启预热 `0×0` / `10×10`**（`< 260×120`） | `PluginHubPanel`、`ExtensionBrowsePage`、`GlobalSearchPage`、`ExtensionDetailsPage` 顶层均先用 `LayoutBuilder` 拦截 `maxWidth < 260 || maxHeight < 120`，延迟构建整页 `Scaffold` 与 `AppBar`（遵循 `LESSONS.md` 已固化红线）。 | 视口恢复至正常尺寸后自动完整挂载且零红屏。 | 自动化测试强制覆盖 `0×0` 与 `10×10` 恢复至 `390×844` 与 `1280×800`。 |

---

## 三、9 条锁死红线与安全不变量守恒表

| 红线 | 本方案硬约束与验证落点 |
| --- | --- |
| **1. 零新增第三方依赖** | **严禁修改 `client/pubspec.yaml` 与 `client/pubspec.lock`**。100% 复用既有 Flutter Material 3（`SliverList.builder`、`SliverPersistentHeader`、`SegmentedButton`、`Badge`、`CallbackShortcuts`）、`shared_preferences`、`dio`、`crypto`、`PluginNetworkImage`、`MihonPosterCard`。 |
| **2. 零服务端/协议破坏性改动** | **严禁修改 `server/**` 与 `shared/**`**。所有扩展仓库元数据、源偏好、全局搜索、批量更新与单源缓存清理均为纯客户端本地能力。 |
| **3. HTTPS 仓库与同源脚本硬约束** | 新增/刷新仓库统一走 `pluginHttpUri` 与 `PluginRepositoryService.subscribe`（拒绝 `http://`、`userInfo`、`#fragment`、控制字符、跨源 `scriptUrl` 与重定向）；复制/展示仓库地址严格脱敏校验。 |
| **4. NSFW 默认关闭硬隔离** | `showNsfw` 每次启动默认 `false`（绝不持久化为 `true`）。`showNsfw == false` 时，成人源（`plugin.nsfw || plugin.contentWarning == 'nsfw'`）不得出现在：① 图源页；② 最近使用（关闭即清空内存与偏好中的成人最近使用项）；③ 已置顶视图；④ 扩展目录与可更新列表；⑤ 全部更新队列（**每项 `await` 前后均复核 `isVisible(item.latest)`**）；⑥ 全局搜索目标与结果；⑦ **语言筛选统计计数**；⑧ 扩展详情面板（若当前右侧详情正展示成人源，关闭 NSFW 瞬间自动清空/收起并展示撤权态）；⑨ `await` 后的安装/更新/浏览/查询链路。关闭瞬间递增 `catalogRevision` 与 `visibilityRevision`，取消所有在途搜索/浏览/批量更新任务。 |
| **5. 多仓库 `(repoUrl, pluginId)` 作用域隔离与即时撤权** | `pinnedSources`、`lastUsedSource`、单源缓存分区、扩展详情定位键、批量更新项状态全部使用复合键 `PluginHubController.pluginKey(repoUrl, pluginId)`（绝不用裸 `pluginId`）；保留三态遗留停用兼容；停用/卸载/退订仓库/关闭 NSFW 立即取消在途浏览/全局搜索/安装更新 `CancelToken`、清理相关缓存并阻止房间 `LOAD_MEDIA` 绕过。 |
| **6. 懒加载安装与 SHA-256 验签** | 订阅/刷新 1,243 源 Spec v2 仓库保持 **0 次**脚本下载；单装与「全部更新」均经 `PluginRepositoryService` 逐个下载（`followRedirects: false`）、校验 `sha256` 与 QuickJS `manifest`（含 v2 `nsfw` 分级一致性）；批量更新中单个失败**绝不中断其余**且自动回滚失败项至旧已安装版本与错误状态。 |
| **7. 图片安全** | `ExtensionAvatar` 升级改用 [PluginNetworkImage](../../client/lib/features/plugins/widgets/plugin_network_image.dart)（淘汰裸 `Image.network`）；全局搜索轮播卡片与单源浏览页全部走 `MihonPosterCard` → `PluginNetworkImage`，点击进入 `ComicDetailPage` / `VideoDetailPage` 严格复用 `inheritedCoverHeaders` 与 `inheritedCoverTransform`（同源继承、跨源清空）。 |
| **8. 全端视口与预热保护** | 全部新增与修改页面在 `390×844`（含 48dp `viewPadding.bottom`）、`844×390`、`768×1024`、`1280×800` 及 `0×0` / `10×10` 预热恢复下 `takeException() == null`，`< 260×120` 延迟构建整页 `Scaffold`。 |
| **9. 零重叠施工与跨媒体规范** | 严守 Wave 1 → Wave 2（B/C 并行）→ Wave 3（D 集成）文件零交集；全 UI 文案坚持「影视 / 漫画 / 扩展 / 图源」，**严禁出现「片源」「同看」等历史偏视频/废弃文案**。 |

---

## 四、冻结的跨轨 Dart 接口契约（各轨严禁私改签名）

### 4.1 持久化偏好键名与格式（`client/lib/core/plugin/source_preferences.dart`）

> 全部新增偏好键均采用向后兼容设计：缺键自动使用安全默认值，损坏 JSON 降级默认而不崩溃；**绝不持久化 `showNsfw`**（安全红线 4）。

| SharedPreferences 键名 | 存储格式 | 默认值与约束 |
| --- | --- | --- |
| `cadence_source_pinned_v1` | `List<String>`（元素为 `$repoUrl::$pluginId`） | `[]`；按 `(repoUrl, pluginId)` 作用域严格隔离，保持去重有序集合。 |
| `cadence_source_last_used_v1` | `String`（JSON `{"repo_url": "...", "plugin_id": "...", "used_at_ms": 0}`） | `null`；若读取到的对应源为 NSFW 且当前 `showNsfw == false`，读取视图立即隐藏；关闭 `showNsfw` 时同步清除成人源记录。 |
| `cadence_enabled_languages_v1` | `List<String>`（规范化语言码集合，如 `['zh', 'all', 'en', 'ja']`；特殊标记 `'__all__'` 表示显式全选所有语言） | 首次未设置时默认 `['zh', 'all', 'en', 'ja']`（规范化键 `'zh'` 同时匹配 `zh` / `zh-Hans` / `zh-Hant`；若用户显式展开选择 `zh-Hans` 或 `zh-Hant` 亦支持精确匹配）。 |
| `cadence_global_search_prefs_v1` | `String`（JSON `{"scope": "all"\|"pinnedOnly", "only_has_results": false}`） | `scope = GlobalSearchScope.all`, `onlyHasResults = false`（损坏字段静默回退默认）。 |
| `cadence_repo_meta_v1` | `String`（JSON Map: `repoUrl -> {id, name, shortName, website, iconUrl, updatedAt, lastRefreshedAtMs}`） | `{}`；补充保存仓库可读元数据与上次刷新时间（与既有 `cadence_subscribed_plugin_repos_v1` 解耦，100% 兼容老存档）。 |

### 4.2 Track A 导出给 Track B / C / D 的冻结签名

#### A. `client/lib/core/plugin/plugin_models.dart` 新增模型

```dart
/// Lightweight repository metadata extracted from `index.v2.json` (`repo` object)
/// or synthesized for v1 repositories.
@immutable
class RepoMetadata {
  final String repoUrl;
  final int schemaVersion; // 1 or 2
  final String id;
  final String name;
  final String shortName;
  final String website;
  final String iconUrl;
  final String updatedAt;
  final int pluginCount;
  final int lastRefreshedAtMs;
  final String? lastSyncError;

  const RepoMetadata({
    required this.repoUrl,
    this.schemaVersion = 1,
    this.id = '',
    this.name = '',
    this.shortName = '',
    this.website = '',
    this.iconUrl = '',
    this.updatedAt = '',
    this.pluginCount = 0,
    this.lastRefreshedAtMs = 0,
    this.lastSyncError,
  });

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    final uri = Uri.tryParse(repoUrl);
    return (uri != null && uri.host.isNotEmpty) ? uri.host : repoUrl;
  }

  RepoMetadata copyWith({
    int? pluginCount,
    int? lastRefreshedAtMs,
    String? lastSyncError,
    bool clearSyncError = false,
  });

  factory RepoMetadata.fromJson(Map<String, dynamic> json);
  Map<String, dynamic> toJson();
}

enum ExtensionActionPhase { idle, queued, downloading, verifying, succeeded, failed }

/// Per-extension inline install / update / uninstall progress state.
@immutable
class ExtensionActionState {
  final ExtensionActionPhase phase;
  final String? errorMessage;

  const ExtensionActionState({
    this.phase = ExtensionActionPhase.idle,
    this.errorMessage,
  });

  static const idle = ExtensionActionState();
  bool get isBusy =>
      phase == ExtensionActionPhase.queued ||
      phase == ExtensionActionPhase.downloading ||
      phase == ExtensionActionPhase.verifying;
}

/// Summary returned by [PluginHubController.updateAllAvailable].
@immutable
class BatchUpdateResult {
  final List<PluginManifest> updated;
  final Map<String, String> failed; // key = pluginKey(repoUrl, id), value = sanitized msg
  final int skippedCount;

  const BatchUpdateResult({
    this.updated = const [],
    this.failed = const {},
    this.skippedCount = 0,
  });

  bool get hasFailures => failed.isNotEmpty;
}
```

#### B. `client/lib/core/plugin/source_preferences.dart` 语言工具与源偏好控制器

```dart
/// Normalized language catalog & Chinese display names for 30+ BCP-47 tags.
class ExtensionLanguageCatalog {
  static const String allLanguagesSentinel = '__all__';
  static const Set<String> defaultEnabledLanguageKeys = {'zh', 'all', 'en', 'ja'};

  /// Normalizes BCP-47 tags for grouping/filtering (e.g. `zh-Hans` -> `zh-Hans`,
  /// `en-US` -> `en`, `pt-BR` -> `pt-BR`, empty -> `all`).
  static String normalizeTag(String rawLang);

  /// Broad language bucket key used by default presets (`zh-Hans`/`zh-Hant` -> `zh`).
  static String broadGroupKey(String rawLang);

  /// Human-readable Chinese label (e.g. `zh-Hans` -> `简体中文`, `zh-Hant` -> `繁体中文`,
  /// `zh` -> `中文`, `all` -> `多语言`, `en` -> `英语`, `ja` -> `日语`, `ko` -> `韩语`).
  static String displayName(String rawLang);

  /// Short micro-badge text (e.g. `中文` / `简中` / `繁中` / `多语言` / `EN` / `JA` / `KO`).
  static String shortBadgeLabel(String rawLang);

  /// Stable Mihon-style sort rank prioritizing Chinese -> Multi -> EN -> JA -> KO -> alpha.
  static int sortRank(String rawLang);
  static int compareLangs(String a, String b);

  /// Matches [rawLang] against persisted [enabledKeys].
  /// Supports `allLanguagesSentinel`, exact tags (`zh-Hans`), and broad keys (`zh`).
  static bool matchesSelection(String rawLang, Set<String> enabledKeys);
}

@immutable
class LastUsedSourceRecord {
  final String repoUrl;
  final String pluginId;
  final int usedAtMs;

  const LastUsedSourceRecord({
    required this.repoUrl,
    required this.pluginId,
    required this.usedAtMs,
  });

  String get key => '$repoUrl::$pluginId';
}

enum GlobalSearchScope { all, pinnedOnly }

class SourcePreferencesController extends ChangeNotifier {
  SourcePreferencesController({
    Future<SharedPreferences> Function()? prefsProvider,
  });

  bool get isLoaded;
  Set<String> get pinnedSourceKeys; // unmodifiable set of '$repoUrl::$pluginId'
  LastUsedSourceRecord? get lastUsedSource;
  Set<String> get enabledLanguageKeys; // defaults to defaultEnabledLanguageKeys
  bool get isAllLanguagesEnabled;
  GlobalSearchScope get globalSearchScope;
  bool get globalSearchOnlyHasResults;

  Future<void> load();
  bool isPinned(String repoUrl, String pluginId);
  Future<void> togglePin(String repoUrl, String pluginId);
  Future<void> setPinned(String repoUrl, String pluginId, bool pinned);
  Future<void> recordLastUsed(String repoUrl, String pluginId);
  Future<void> clearLastUsedIf(bool Function(LastUsedSourceRecord) predicate);
  Future<void> removeByRepo(String repoUrl);
  Future<void> removeBySource(String repoUrl, String pluginId);

  Future<void> setEnabledLanguageKeys(Set<String> keys);
  Future<void> toggleLanguageKey(String langKey, {required Iterable<String> allAvailableKeys});
  Future<void> selectAllLanguages();
  Future<void> resetLanguagesToDefault();

  Future<void> setGlobalSearchScope(GlobalSearchScope scope);
  Future<void> setGlobalSearchOnlyHasResults(bool value);
}
```

#### C. `client/lib/core/plugin/js_plugin_runtime.dart` & `plugin_repository_service.dart` 增量签名（100% 向后兼容）

```dart
// JsPluginRuntime 增量可选参数（既有调用方零改动）：
Future<List<MediaSearchItem>> search(String keyword, {int page = 1, CancelToken? cancelToken});
Future<MediaPageResult> searchPage(String keyword, {int page = 1, Map<String, Object?> filters = const {}, CancelToken? cancelToken});
Future<MediaPageResult> getPopular({int page = 1, CancelToken? cancelToken});
Future<MediaPageResult> getLatest({int page = 1, CancelToken? cancelToken});

// PluginRepositoryService 新增方法：
Future<List<RepoMetadata>> listRepositoryMetadata();
Future<RepoMetadata?> repositoryMetadata(String repoUrl);
Future<MediaPageResult> searchPluginPage({
  required String repoUrl,
  required String pluginId,
  required String keyword,
  int page = 1,
  CancelToken? cancelToken,
});
Future<MediaPageResult> browsePopular({required String repoUrl, required String pluginId, int page = 1, CancelToken? cancelToken});
Future<MediaPageResult> browseLatest({required String repoUrl, required String pluginId, int page = 1, CancelToken? cancelToken});
```

#### D. `client/lib/core/comic/comic_image_preloader.dart` & `local_comic_controller.dart` 单源缓存清理签名

```dart
// ComicImagePreloader 新增：
/// Clears Tier-1 decoded images, Tier-2a encoded bytes, and Tier-2b disk
/// partition belonging to `(repoUrl, pluginId)`. Cancels active requests for
/// that source if currently loaded; never touches other sources or auth state.
Future<void> clearSourceCache(String repoUrl, String pluginId);

// LocalComicController 新增：
Future<void> clearSourceCache(String repoUrl, String pluginId);
```

#### E. `client/lib/features/plugins/plugin_hub_controller.dart` 增量签名（100% 兼容既有构造与测试替身）

```dart
// 新增可选回调 typedef（均在 PluginHubController 构造函数中为可选参数，既有测试零破坏）：
typedef PluginSearchPageBridge = Future<MediaPageResult> Function(
  PluginManifest plugin,
  String keyword, {
  int page,
  CancelToken? cancelToken,
});
typedef PluginClearSourceCacheBridge = Future<void> Function(
  PluginManifest plugin,
);
typedef RepoMetadataListBridge = Future<List<RepoMetadata>> Function();

// PluginHubController 新增只读状态与方法：
SourcePreferencesController get sourcePreferences;
RepoMetadata metadataForRepo(String repoUrl);
ExtensionActionState actionStateFor(PluginManifest plugin);
int get pendingUpdateCount;
bool isPluginPinned(PluginManifest plugin);
PluginManifest? get lastUsedVisibleSource; // 严格校验 isInstalled && isPluginEnabled && isVisible

Future<void> togglePluginPin(PluginManifest plugin);
Future<void> recordSourceUsed(PluginManifest plugin);
Future<void> clearSourceCache(PluginManifest plugin);
Future<MediaPageResult> searchPluginPage(
  PluginManifest plugin,
  String keyword, {
  int page = 1,
  CancelToken? cancelToken,
});
Future<BatchUpdateResult> updateAllAvailable(); // 逐项进度 + NSFW/代次二次复核 + 单项失败回滚不阻塞其余
Future<({int succeeded, List<String> failedRepos})> refreshAllRepositories();
String buildSanitizedDiagnostics(PluginManifest plugin); // 脱敏诊断文本（不含直链/Cookie/私钥）
```

#### F. `client/lib/features/plugins/global_search_controller.dart` 冻结签名

```dart
enum GlobalSearchSourceStatus { loading, success, empty, error }

@immutable
class GlobalSearchSourceResult {
  final PluginManifest plugin;
  final GlobalSearchSourceStatus status;
  final List<MediaSearchItem> items;
  final bool hasNextPage;
  final String? errorMessage; // 已脱敏中文原因

  const GlobalSearchSourceResult({
    required this.plugin,
    required this.status,
    this.items = const [],
    this.hasNextPage = false,
    this.errorMessage,
  });
}

class GlobalSearchController extends ChangeNotifier {
  static const int defaultMaxConcurrency = 4;
  static const Duration defaultDebounce = Duration(milliseconds: 250);

  GlobalSearchController({
    required PluginHubController pluginHub,
    int maxConcurrency = defaultMaxConcurrency,
    Duration debounceDuration = defaultDebounce,
  });

  String get query;
  GlobalSearchScope get scope;
  bool get onlyShowHasResults;
  ExtensionMediaFilter get mediaFilter;
  String? get langFilter; // null = 跟随已启用语言 / 全部已装可见源
  int get completedCount;
  int get totalCount;
  bool get isSearching;
  List<GlobalSearchSourceResult> get orderedResults; // 动态排序：有结果置顶 -> 有结果 -> 加载中 -> 空/错
  List<GlobalSearchSourceResult> get visibleResults; // 应用 onlyShowHasResults 折叠规则

  void onQueryChanged(String next);       // 250ms 防抖
  Future<void> submitSearch(String next); // 立即取消旧请求并执行
  Future<void> retrySource(PluginManifest plugin);
  void setScope(GlobalSearchScope next);
  void setOnlyShowHasResults(bool next);
  void setMediaFilter(ExtensionMediaFilter next);
  void setLangFilter(String? langKey);
  void cancelAll();                       // 取消全部 CancelToken 并递增代次
}
```

#### G. Track B / C 导出给 Track D 的 UI 组件契约（彻底解耦 B 与 C，支持 Wave 2 并发编译）

```dart
// Track B: client/lib/features/plugins/widgets/sources_tab_view.dart
class SourcesTabView extends StatelessWidget {
  const SourcesTabView({
    super.key,
    required this.pluginHub,
    required this.sidePad,
    required this.onBrowsePopular,
    required this.onBrowseLatest,
    required this.onOpenDetails,
    required this.onOpenLanguageFilter,
    required this.onOpenExtensionsTab,
    this.selectedDetailKey,
    this.onClearCacheFeedback,
  });
}

// Track B: client/lib/features/plugins/widgets/language_filter_sheet.dart
enum LanguageFilterMode { sources, extensions }
Future<void> showLanguageFilterSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  required LanguageFilterMode mode,
});

// Track B: client/lib/features/plugins/widgets/extension_details_panel.dart
class ExtensionDetailsPanel extends StatelessWidget {
  const ExtensionDetailsPanel({
    super.key,
    required this.plugin,
    required this.pluginHub,
    required this.isSidePane,
    this.onClose,
    this.onBrowsePopular,
    this.onBrowseLatest,
    this.onStatusFeedback,
  });
}
class ExtensionDetailsPage extends StatelessWidget { /* 移动端推页包装，含 <260×120 保护与安全区 */ }

// Track B: client/lib/features/plugins/widgets/extension_browse_page.dart（向后兼容扩展）
enum ExtensionBrowseMode { popular, latest, search }
class ExtensionBrowsePage extends StatefulWidget {
  // 新增可选参数：
  final String initialQuery; // 默认 ''；非空时默认切入 ExtensionBrowseMode.search 并立即检索
}

// Track C: client/lib/features/plugins/widgets/extensions_tab_view.dart
class ExtensionsTabView extends StatefulWidget {
  const ExtensionsTabView({
    super.key,
    required this.pluginHub,
    required this.sidePad,
    required this.filterController,
    required this.filterFocusNode,
    required this.onSelectExtension,
    required this.onBrowseExtension,
    required this.onOpenLanguageFilter,
    required this.onOpenRepos,
    required this.onOpenAddSubscription,
    this.selectedDetailKey,
    this.onStatusFeedback,
  });
}

// Track C: client/lib/features/plugins/widgets/global_search_page.dart
class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({
    super.key,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.initialQuery = '',
    this.onOpenComicDetail,
    this.onOpenVideoDetail,
    this.onOpenSourceSearch, // 回调注入，避免与 Track B 直接编译耦合
    this.gridDensity = CadenceGridDensity.comfortable,
  });
}

// Track C: client/lib/features/plugins/widgets/extension_repos_sheet.dart
Future<void> showExtensionReposSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  void Function({required String message, required bool isError})? onFeedback,
});
```

### 4.3 稳定 `ValueKey` 契约（新老 Key 对照表）

| 区域 | 保留的既有 Key（尽量向后兼容） | 新增规范 Key |
| --- | --- | --- |
| 工作区顶栏 | `plugin_hub_panel`、`plugin_open_subscribe_btn`、`plugin_open_local_import_btn`、`plugin_check_updates_btn`、`plugin_updates_badge`、`plugin_repo_success_banner`、`plugin_repo_error_banner`、`plugin_corrupted_repos_banner`、`plugin_corrupted_storage_banner` | `plugin_tab_sources`（图源）、`plugin_tab_extensions`（扩展）、`plugin_open_global_search_btn`、`plugin_open_lang_filter_btn`、`plugin_open_repos_btn`、`plugin_master_detail_pane` |
| 图源页 | `plugin_builtin_demo_card`、`plugin_local_card_<id>`、`plugin_browse_btn_<repo>_<id>` | `sources_section_last_used`、`sources_section_pinned`、`sources_section_lang_<lang>`、`source_row_<repo>::<id>`、`source_latest_btn_<repo>_<id>`、`source_pin_btn_<repo>_<id>`、`source_more_btn_<repo>_<id>` |
| 扩展页 | `extension_store_sliver_list`、`extension_store_filter_input`、`extension_store_filter_clear_btn`、`store_media_filter_<all\|video\|comic>`、`store_show_nsfw_toggle`、`store_filtered_count`、`store_ext_tile_<repo>::<id>`、`store_install_btn_<repo>_<id>`、`store_installing_<repo>_<id>`、`store_update_btn_<repo>_<id>`、`store_uninstall_btn_<repo>_<id>`、`store_browse_btn_<repo>_<id>`、`plugin_switch_<repo>_<id>`、`plugin_update_btn_<repo>_<id>`、`plugin_uninstall_btn_<repo>_<id>`、`plugin_uninstall_confirm_btn` | `extensions_section_updates`、`extensions_update_all_btn`、`extensions_section_installed`、`extensions_section_lang_<lang>`、`store_repo_filter_<repo>`、`store_lang_filter_sheet_btn`、`store_other_lang_matches_banner` |
| 扩展详情 | — | `extension_details_panel`、`extension_details_copy_sha_btn`、`extension_details_clear_cache_btn`、`extension_details_copy_diag_btn`、`extension_details_browse_popular_btn`、`extension_details_browse_latest_btn`、`extension_details_pin_switch`、`extension_details_close_btn` |
| 全局搜索 | `plugin_hub_search_input`（复用于全局搜索框） | `global_search_page`、`global_search_progress_bar`、`global_search_scope_all`、`global_search_scope_pinned`、`global_search_only_results_chip`、`global_search_media_<all\|video\|comic>`、`global_search_source_<repo>::<id>`、`global_search_source_header_<repo>::<id>`、`global_search_source_retry_<repo>::<id>`、`global_search_card_<repo>::<id>::<mediaId>` |
| 仓库管理与语言筛选 | `plugin_repo_url_input`、`plugin_repo_subscribe_btn`、`plugin_repo_card_<repoUrl>` | `extension_repos_sheet`、`extension_repos_refresh_all_btn`、`extension_repo_copy_<repoUrl>`、`extension_repo_refresh_<repoUrl>`、`extension_repo_delete_<repoUrl>`、`extension_repo_delete_confirm_btn`、`language_filter_sheet`、`language_preset_zh_only`、`language_preset_common`、`language_preset_all`、`language_toggle_<langKey>` |
| 单源浏览页 | `extension_browse_page`、`extension_browse_mode_segmented`、`extension_browse_tab_popular`、`extension_browse_tab_latest`、`extension_browse_revoked_notice`、`extension_browse_load_more_btn` | `extension_browse_search_toggle_btn`、`extension_browse_search_input`、`extension_browse_tab_search` |

---

## 五、零文件重叠三波四轨并行施工切分

### 5.1 并行拓扑与文件归属矩阵（严格满足 `A ∩ B = A ∩ C = A ∩ D = B ∩ C = B ∩ D = C ∩ D = ∅`）

```mermaid
flowchart LR
    W1["Wave 1\nTrack A\nCore + Controllers + GlobalSearchEngine"] --> W2B["Wave 2 (并行)\nTrack B\nSourcesTab + LanguageFilter +\nExtensionDetails + BrowseSearch"]
    W1 --> W2C["Wave 2 (并行)\nTrack C\nExtensionsTab(1243+) + GlobalSearchPage +\nReposSheet + PluginNetworkImage"]
    W2B --> W3["Wave 3\nTrack D\nPluginHubPanel壳层 + Master-Detail +\n快捷键 + HomeHub + 既有测试同步 + 文档"]
    W2C --> W3
    W3 --> W4["Wave 4\n全量 make verify + REVIEW.md 独立审计 + compound-lessons"]
```

| 波次与轨道 | 专属文件清单（严禁越界触碰其他轨道文件） | 核心交付内容与验收焦点 |
| --- | --- | --- |
| **Wave 1 · Track A**<br>核心引擎、源偏好持久化、并发检索与批量更新 | **新增**：<br>- `client/lib/core/plugin/source_preferences.dart`<br>- `client/lib/features/plugins/global_search_controller.dart`<br>- `client/test/core/plugin/source_preferences_test.dart`<br>- `client/test/core/plugin/plugin_repository_metadata_and_cancel_test.dart`<br>- `client/test/features/plugins/global_search_controller_test.dart`<br>- `client/test/features/plugins/batch_update_and_nsfw_guard_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_models.dart`<br>- `client/lib/core/plugin/js_plugin_runtime.dart`<br>- `client/lib/core/plugin/plugin_repository_service.dart`<br>- `client/lib/core/comic/comic_image_preloader.dart`<br>- `client/lib/core/comic/local_comic_controller.dart`<br>- `client/lib/features/plugins/plugin_hub_controller.dart`<br>- `client/lib/main.dart` | 1. 持久化 `SourcePreferencesController`（`(repoUrl, pluginId)` 作用域置顶、最近使用、多选语言默认 `{zh, all, en, ja}`、全局搜索偏好）+ 30+ 语言可读中文名映射 `ExtensionLanguageCatalog`；<br>2. `JsPluginRuntime` 与 `PluginRepositoryService` 透传 `CancelToken`，`_searchEnabled` 改有界并发 `4`，暴露 `listRepositoryMetadata()` 与 `searchPluginPage()`；<br>3. `PluginHubController` 整合 `SourcePreferencesController`、`RepoMetadata`、数值版本比较修补、`updateAllAvailable()` 逐项进度 + 每步 `await` 复核 `showNsfw`/`catalogRevision` + 失败回滚、关闭 NSFW 清 `lastUsed`、脱敏诊断摘要；<br>4. `ComicImagePreloader` → `LocalComicController` → `main.dart` 贯通 `clearSourceCache(repoUrl, pluginId)`；<br>5. `GlobalSearchController`（并发上限 4、250ms 防抖、每源 `CancelToken` 即时取消、动态排序、单源重试、撤权/NSFW 关闭瞬时清空）。 |
| **Wave 2 · Track B**<br>（与 Track C 并发）<br>图源页、语言多选筛选、扩展详情面板与单源搜索浏览 | **新增**：<br>- `client/lib/features/plugins/widgets/sources_tab_view.dart`<br>- `client/lib/features/plugins/widgets/language_filter_sheet.dart`<br>- `client/lib/features/plugins/widgets/extension_details_panel.dart`<br>- `client/test/features/plugins/sources_tab_and_details_ui_test.dart`<br>**修改**：<br>- `client/lib/features/plugins/widgets/extension_browse_page.dart` | 1. `SourcesTabView`：虚拟化 `SliverList.builder`（`最近使用` → `已置顶` → `按语言分组` 中文优先）、点击进热门、右侧直达「最新」、一键置顶、长按/更多菜单（置顶/停用/详情/清缓存）、桌面悬停微钮；<br>2. `LanguageFilterSheet`：持久化多选语言 + 一键预设（`仅中文 / 常用 / 全部语言`）+ 安全计数（不含隐藏 NSFW）+ 图源模式下展开单源启停开关；<br>3. `ExtensionDetailsPanel` / `ExtensionDetailsPage`：支持桌面 `380–420dp` 右侧非阻塞分栏与移动推页，展示完整元数据、SHA-256 复制、能力标、启停/置顶/安装/更新/卸载/浏览、一键清除单源缓存、脱敏诊断复制，关闭 NSFW 瞬间撤权清空；<br>4. `ExtensionBrowsePage` 升级：新增 `ExtensionBrowseMode.search` + 顶栏可展开搜索框 + `initialQuery` 直达 + 进入时自动调用 `recordSourceUsed`（受 `showNsfw` 门控）+ 保留 `<260×120` 整页 `Scaffold` 保护。 |
| **Wave 2 · Track C**<br>（与 Track B 并发）<br>1,243+ 虚拟化扩展页、全局跨源搜索页与独立仓库管理页 | **新增**：<br>- `client/lib/features/plugins/widgets/extensions_tab_view.dart`<br>- `client/lib/features/plugins/widgets/global_search_page.dart`<br>- `client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>- `client/test/features/plugins/extensions_store_1243_perf_and_repos_test.dart`<br>- `client/test/features/plugins/global_search_ui_test.dart`<br>**修改**：<br>- `client/lib/features/plugins/widgets/extension_store_widgets.dart` | 1. `extension_store_widgets.dart`：`ExtensionAvatar` 切换至 `PluginNetworkImage`（消灭裸 `Image.network`），补充能力徽标/同步状态胶囊/语言汇总微件；<br>2. `ExtensionsTabView`：四分区 `可更新(带全部更新按钮与逐项进度/回滚)` → `已安装` → `按语言分组可安装目录`；1,243+ 项单一扁平 `SliverList.builder` + 预计算分组缓存 + 200ms 筛选防抖（O(1) 重绘，60fps 零卡顿）；吸顶搜索与媒体（`全部/漫画/影视`）/语言/仓库/`显示 NSFW` 筛选条 + 其他语言匹配引导条；<br>3. `GlobalSearchPage`：Mihon 级按源分块横向 `MihonPosterCard` 轮播 + 顶部线性进度条 + 范围过滤（`全部/仅置顶/仅有结果/媒体/语言`）+ 单源加载/空态/脱敏报错/重试 + 点源头触发 `onOpenSourceSearch` + 点海报进详情（正确继承/清空 `coverTransform`）；<br>4. `ExtensionReposSheet`：独立仓库管理页/抽屉，展示 `RepoMetadata.displayName`/域名、扩展数/已装数、上次刷新时间、同步状态，支持新增 HTTPS 仓库、单仓/全仓刷新、复制地址、二次确认删除及影响与撤权提示。 |
| **Wave 3 · Track D**<br>工作台壳层集成、桌面 Master-Detail / 快捷键、既有测试同步与文档更新 | **新增**：<br>- `client/test/features/plugins/mihon_browse_workspace_e2e_test.dart`<br>**修改**：<br>- `client/lib/features/home/widgets/plugin_hub_sheet.dart`<br>- `client/lib/features/home/home_hub_page.dart`<br>- `client/test/features/home/plugin_hub_sheet_test.dart`<br>- `client/test/features/home/uiux_skeleton_v2_test.dart`<br>- `client/test/features/plugins/extension_store_v2_ui_test.dart`<br>- `client/test/features/plugins/extension_review_test.dart`<br>- `client/test/features/home/home_hub_page_test.dart`<br>- `client/test/features/home/mihon_review_regressions_test.dart`<br>- `docs/architecture/subsystems/ui-design.md`<br>- `docs/architecture/subsystems/extension-spec-v2.md` | 1. `PluginHubPanel` 重构为干净的 Mihon Browse 工作台壳层：顶栏 `图源 \| 扩展(更新角标)` + 全局搜索/语言筛选/仓库管理/导入本地/检查更新；桌面 `>= 1100dp` 宽屏支持右侧 `380–420dp` 非阻塞 `ExtensionDetailsPanel`（Master-Detail）；注册 `/`、`Ctrl+K` 聚焦搜索与 `Esc` 分层关闭快捷键（严格避让输入框焦点）；`showPluginHubSheet(initialQuery: ...)` 直接承载或跳入 `GlobalSearchPage`；<br>2. `HomeHubPage` 透传 `onClearSourceCache`（对接 `widget.syncSession.localComic?.clearSourceCache`）与单源浏览/全局搜索详情回调；<br>3. 同步更新下方 5.2 节列出的 6 个既有测试文件；<br>4. 新增全视口（`390×844` 含 48dp 三键底栏、`844×390`、`768×1024`、`1280×800`、`0×0` / `10×10` 预热）与 NSFW 全链路对抗 E2E 测试；<br>5. 同步更新 [ui-design.md](../architecture/subsystems/ui-design.md) 与 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md)。 |

### 5.2 既有测试受影响评估与同步更新清单（仅由 Track D 统一收口，防施工卡壳）

> 本次重构将三段标签（`已安装 / 扩展商店 / 探索与搜索`）升级为 Mihon 双段（`图源 / 扩展`）+ 独立全局搜索页，并启用默认常用语言筛选与 NSFW 计数脱敏。经全文检索 `client/test/**`，**仅以下 6 个既有测试文件**受影响，其余数十个核心/播放器/漫画/服务端测试零影响：

| 既有测试文件 | 受影响精确位置与旧断言 | Track D 同步策略（严禁弱化安全/撤权断言） |
| --- | --- | --- |
| [plugin_hub_sheet_test.dart](../../client/test/features/home/plugin_hub_sheet_test.dart) | `L57/188/237/324/332/507/613` 依赖旧三段 Key（`plugin_tab_installed`、`plugin_tab_search`）、内联旧搜片表单及 `plugin_repo_card_$repoUrl` 位于已安装页。 | 迁移导航点击至 `plugin_tab_sources` / `plugin_tab_extensions` / `plugin_open_global_search_btn` / `plugin_open_repos_btn`；保留所有非 HTTPS 拒绝、订阅成功、启停开关即刻生效、本地脚本导入校验、部分失败脱敏提示、只读检查更新与只读失败断言，一条不删。 |
| [uiux_skeleton_v2_test.dart](../../client/test/features/home/uiux_skeleton_v2_test.dart) | `L113/377/564/734/746/859/879/933/1052/1159/1356/1469/1613` 依赖 `plugin_tab_search` / `plugin_tab_installed` 及扁平 `plugin_hub_comic_results` / `plugin_source_chip_*`。 | 将切换至搜索改经 `plugin_open_global_search_btn`（或独立 `GlobalSearchPage`），将启停开关切至 `plugin_tab_extensions`；**完整保留**双媒体联合空态、撤权/停用写盘失败清空旧命中、换源与书架异步恢复互不干扰等 P0/P1 回归断言。 |
| [extension_store_v2_ui_test.dart](../../client/test/features/plugins/extension_store_v2_ui_test.dart) | ① `L325` 断言 `258 / 260`（旧逻辑把 2 个隐藏 NSFW 计入分母且未启用默认常用语言筛选，测试含 1 个 `ko` 韩漫源 `L245`）；② `L539/585/732/1022` 依赖 `plugin_tab_store` / `plugin_tab_installed` / `plugin_tab_search`。 | ① 升级为在 `plugin_tab_extensions` 验证 0 脚本下载、虚拟化切片、默认隐藏 NSFW 且**分母严格不含隐藏 NSFW**（安全强化！）、验证默认常用语言筛选（`zh/all/en/ja` 置顶隐藏 `ko`）并通过 `LanguageFilterSheet` 开启 `ko` / 全部语言验证 `韩漫精选` 出现；② 更新批量/单装/更新/卸载/撤权断言至新分栏 Key，**完整保留** `SHA-256` 拦截、删除缓存失败无幽灵源与 `LOAD_MEDIA` 阻断断言。 |
| [extension_review_test.dart](../../client/test/features/plugins/extension_review_test.dart) | `L52-77` 依赖 `plugin_tab_search` / `plugin_tab_store` / `explore_browse_chip_*` / `plugin_source_chip_*` 验证关闭 NSFW 清空旧/迟到命中。 | 迁移至 `plugin_tab_sources` / `plugin_tab_extensions` / `GlobalSearchPage`，**加严**覆盖关闭 NSFW 时同步清零 `最近使用`、右侧详情面板与 `语言筛选计数`。 |
| [home_hub_page_test.dart](../../client/test/features/home/home_hub_page_test.dart) | `L1141/1156` 在「扩展」Tab 顶栏点击 `plugin_open_subscribe_btn` 与 `plugin_open_local_import_btn`。 | 若 `PluginHubPanel` 顶栏保留 `plugin_open_subscribe_btn`（或桌面直接呈现、窄屏置于动作区）与 `plugin_open_local_import_btn` 两个 Key，**该文件可实现零改动直接通过**（若移入仓库管理页则同步 2 行定位步骤）。优先保留两 Key 在顶栏/扩展段动作条以最大化兼容。 |
| [mihon_review_regressions_test.dart](../../client/test/features/home/mihon_review_regressions_test.dart) | `L764` 在进入「扩展」Tab 后直接点击 `plugin_switch__mock_vod_demo`。 | 进入「扩展」Tab 默认落地 `图源` 页时，先点 `plugin_tab_extensions`（或图源行「停用」）再断言停用内置演示源效果；保持原 P1 回归核心逻辑 100% 不变。 |

### 5.3 各轨必跑定向验证命令

- **Track A**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/core/plugin/ test/core/comic/ test/features/plugins/plugin_hub_controller_test.dart test/features/plugins/global_search_controller_test.dart test/features/plugins/batch_update_and_nsfw_guard_test.dart
  ```
- **Track B**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/features/plugins/sources_tab_and_details_ui_test.dart test/features/plugins/extension_review_test.dart
  ```
- **Track C**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/features/plugins/extensions_store_1243_perf_and_repos_test.dart test/features/plugins/global_search_ui_test.dart test/features/plugins/extension_cover_test.dart
  ```
- **Track D & 全量收口**：
  ```powershell
  # 根目录执行全量门禁
  make verify
  node scripts/rule-index.mjs check
  ```

---

## 六、量化验收标准与独立 `REVIEW.md` 对抗性审阅清单

### 6.1 量化验收门槛（须由自动化测试确定性断言，禁止测墙钟耗时）

| 验收维度 | 硬性指标 |
| --- | --- |
| **依赖与服务端零改动** | `git diff <base>..HEAD -- client/pubspec.yaml client/pubspec.lock server/ shared/` 完全为空。 |
| **1,243+ 扩展虚拟化与懒加载** | 订阅 1,243 项 Spec v2 仓库期间网络请求仅 `['/index.v2.json']`（**0 次脚本下载**）；`ExtensionsTabView` 首屏实际挂载卡片数 `< 40`（`SliverList.builder` 虚拟化）；连续输入 5 个筛选字符（间隔 `< 200ms`）在防抖期内触发重排计算次数 `<= 1`；无关键词变更的无关 `setState` 命中筛选缓存重算次数 `= 0`。 |
| **图源页与持久化偏好** | 置顶 `(repoA, id1)` 不影响 `(repoB, id1)`；重开 `SourcePreferencesController` 后置顶、最近使用、多选语言与全局搜索偏好 100% 恢复；停用/卸载/退订后对应项从最近使用/已置顶/语言分组瞬间消失。 |
| **批量更新与 SHA-256 回滚** | 3 项待更新中第 2 项 SHA-256 篡改或 `manifest.nsfw` 冲突：第 1、3 项成功更新至新版本，第 2 项保持旧版本与错误提示不留脏状态；更新第 1 项 `await` 期间关闭 `showNsfw`，排在后面的第 3 项成人源被立即跳过（下载请求数 `= 0`）。 |
| **全局搜索并发与取消** | 12 个已启用源并发搜索时，通过测试替身计数断言任意时刻在途并发数 `<= 4`；快速改词或离页或停用某源瞬间，旧 `CancelToken.isCancelled == true` 且迟到返回写入结果数 `= 0`；单源报错不影响其余源展示且点击单源重试仅触发该源 1 次请求。 |
| **NSFW 零泄漏矩阵** | `showNsfw == false` 时，断言以下 9 处均不含成人源或成人计数：图源页、最近使用、已置顶、扩展目录、可更新列表、全部更新队列、全局搜索、语言多选筛选器计数、扩展详情面板。 |
| **图片安全与单源清缓存** | `ExtensionAvatar` 底层 `Image.image` 断言 `isA<PluginNetworkImage>()`；跨源封面替换清空继承 `coverTransform` 与 `coverHeaders`；点击扩展详情「清除单源缓存」清空 `(repoUrl, pluginId)` 分区文件与内存图，**不清除**其他源缓存且**保留**该源安装与启用状态。 |
| **四视口与冷启预热** | `PluginHubPanel`、`ExtensionBrowsePage`、`GlobalSearchPage`、`ExtensionDetailsPage`、`ExtensionReposSheet`、`LanguageFilterSheet` 在 `390×844`（含 `viewPadding.bottom = 48` 且 `padding.bottom = 0/48`）、`844×390`、`768×1024`、`1280×800` 及 `0×0` / `10×10` 预热恢复下 `takeException() == null`，底部按钮与三键导航栏零重叠，全页面无「片源」「同看」文案。 |

### 6.2 独立 `REVIEW.md` 对抗性审阅清单（Wave 4 干净上下文必查）

- [ ] **P0 — NSFW 竞态与计数脱敏**：在 `installPlugin` / `updateAllAvailable` / `GlobalSearchController.submitSearch` / `ExtensionBrowsePage._loadPage` 的 `await` 挂起期间将 `showNsfw` 置 `false`（再快速置回 `true`），验证旧词/旧下载绝不继续执行或渲染；核查语言筛选器与扩展列表计数绝不暴露隐藏 NSFW 条目数。
- [ ] **P0 — 跨仓同 ID 作用域隔离**：仓库 A 与仓库 B 同时存在 `kei.zh.demo`，验证置顶、最近使用、启停开关、扩展详情、单源缓存清理、卸载与 `LOAD_MEDIA` 均严格按 `(repoUrl, pluginId)` 隔离，操作仓库 B 绝不误伤或误启仓库 A。
- [ ] **P0 — 撤权即刻失效**：在全局搜索进行中、单源浏览页已打开、桌面右侧详情栏已展开三种状态下，触发插件停用/卸载/退订仓库/删除仓库，验证所有在途 `CancelToken` 即时取消、旧卡片与旧点击回调全部作废、房间 `checkPlaybackAuthorization` / `checkComicAuthorization` 立即拒绝。
- [ ] **P0 — 图片与诊断防泄漏**：核查 `ExtensionAvatar` 走 `PluginNetworkImage`；核查「复制诊断信息」输出绝不含任何站点完整直链、Cookie、Authorization 头、私钥或用户本机绝对路径；核查 `coverTransform` 同源继承/跨源清空。
- [ ] **P1 — 仓库删除与防误触**：确认删除仓库必须经过二次确认弹窗，明确说明撤权与缓存清理影响，且底层先撤销 `PluginRepositoryService` 授权再清理 UI 状态与 `SourcePreferences` 残留记录。
- [ ] **P1 — 快捷键焦点与测试有效性**：验证输入框聚焦时按 `/` 正常输入字符而不抢焦、`Esc` 分层退出不误关外层路由；验证每条新增测试在撤回对应业务改动后确实失败（符合 [test-standards.md](../rules/test-standards.md)）。

---

## 七、已排除的死路 / 关键架构权衡

1. **不新增顶级导航 Tab（坚持 4 顶层视图）**：不把「图源」和「扩展」拆成首页底部 5 个一级导航项，避免破坏既有 `发现 / 房间 / 扩展 / 设置` 四视图设计系统与 320dp 窄屏底栏可读性；改为在「扩展」工作区内实现 Mihon 标准的 `图源 | 扩展` 分段与独立顶栏入口。
2. **不引入 Mihon 的书架迁移（Migrate）与内置 WebView 登录**：Cadence 当前核心聚焦本地/共读播放与轻量化 QuickJS 扩展，引入系统 WebView 会破坏「零新增原生依赖」红线，书架迁移可作为独立后续专题而不掺入本轮。
3. **不把 `showNsfw` 持久化为开机自动开启**：严格遵守既定安全红线 4，每次启动默认关闭 NSFW，仅持久化语言筛选、置顶、最近使用与全局搜索过滤偏好。
4. **不在 `GlobalSearchController` 中使用无界 `Future.wait`**：1,243 仓库环境下用户可能安装数十个扩展，固定并发上限 4（配合独立 `CancelToken`）兼顾检索速度、QuickJS 64 MiB 内存安全与站点防限流（HTTP 429）。
5. **不让 Track B 与 Track C 互相 import 新组件**：将公共语言目录 `ExtensionLanguageCatalog` 上沉至 Wave 1 的 Track A，Track B/C 之间全部通过回调契约解耦并由 Track D 集成，确保 Wave 2 两条 UI 轨道 100% 并发开发且零合并冲突。

## 下一步与验证命令

- **下一步**：由协调者按第 5 节依次派发 **Wave 1（Track A）** → 合入后并发派发 **Wave 2（Track B + Track C）** → 合入后派发 **Wave 3（Track D）** → 最终在 Wave 4 执行全量 `make verify` 与独立 `REVIEW.md` 审计。
- **本规划分支门禁**：清理 `%TEMP%\cadence-mihon-ux-survey`、校验全部 Markdown 相对链接、`node scripts/rule-index.mjs check`、`git diff --check 8e3facd87b3e10fdba4fe0fae1dcea74f245a900..HEAD` 与 `git status --short`。
