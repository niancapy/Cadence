# Cadence 全面 Apple HIG UI/UX 重构与扩展页 4 项交互修正施工计划（2026-12-26）

> 端到端源码实查、Apple HIG 全应用视觉与交互重塑蓝图，以及严格零文件重叠多 Wave/Track（`antigravity` + `codex`）并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审阅后归档，不留临时草稿。

- **目标与验收标准**：
  1. **彻底修正 Android `v0.3.0` 实测暴露的 4 项扩展页具体交互问题**：
     - **问题 1（零「导入本地扩展」UI 入口）**：全面移除 `PluginHubPanel` 顶栏与弹窗中的「导入本地 / 导入本地扩展」（`plugin_open_local_import_btn`、`_ImportLocalPluginDialog`），并移除 `ExtensionReposPanel` 中的「导入小果影视源」（`extension_repos_import_guoapp_btn`）；前端仅保留纯粹、安全、低噪音的 **HTTPS 扩展仓库订阅**（同时原生支持 Cadence Spec v1/v2 与 `guoapp` HTTPS 索引）。
     - **问题 2（重构「添加仓库」图标位置与顶栏秩序）**：彻底消除移动端竖屏在分段控件下方孤立悬垂的第三行按钮栏；按 Apple HIG NavigationBar 规范重构顶栏动作区，将 **`+`（添加仓库，`plugin_open_subscribe_btn`）固定在顶栏最右侧主操作位**，以 Apple Blue 强调色突出显示，并将语义不清的文件夹图标 `Icons.source_outlined` 升级为清晰的仓库栈图标 `Icons.bookmarks_outlined`，移动端与桌面端操作层级统一、零错位、零拥挤。
     - **问题 3（重塑跨媒体双端精准中文标签体系）**：消除一级底栏「扩展」与二级分段「扩展」的父子同名冲突，淘汰纯漫画语境旧词「图源」，全工作台统一升级为 **`内容源` | `扩展库`**（影视 + 漫画双媒体语义精准覆盖），统一「添加仓库 / 扩展仓库 / 待更新 / 已安装 / 可安装」全链路中文文案，消除「添加订阅 vs 添加仓库」「管理仓库 vs 仓库管理」等词汇分裂。
     - **问题 4（彻底撤除顶栏「显示 18+」暴露，仅保留深层设置开关）**：从 `SourcesTabView`、`ExtensionsTabView` 与 `ExtensionStoreFilterBar` 顶部筛选条**彻底移除** `sources_show_nsfw_toggle` 与 `store_show_nsfw_toggle`（「显示 18+」芯片）；将唯一的会话级 `显示 18+ 成人扩展（NSFW）` 开关（`settings_show_nsfw_switch`）迁移至独立深层入口 **`设置 → 扩展与内容安全`**（`settings_cat_safety`），并移除「外观与显示」顶层副标题中的 `· 显示 18+` 露出，同时 100% 严守冷启动默认关闭、绝不持久化、关闭瞬间全链路撤权停播与零泄漏红线。
  2. **按 Apple HIG（Clarity · Deference · Depth）全面重构 Cadence 全应用 UI/UX**：
     - **视觉设计系统升级**：告别偏重灰紫的 Material 3 容器块，落地 Apple 原生级明暗分层（Light：`#F2F2F7` 分组画布 + `#FFFFFF` Inset Card + `0.5px` 发丝线；Dark：`#000000` OLED 纯黑 + `#1C1C1E` / `#2C2C2E` 递增容器 + `#38383A` 发丝线）、克制单一强调色（Apple Blue `#007AFF` / `#0A84FF`，错误与 18+ 仅用 iOS System Red `#FF3B30` / `#FF453A`）、连续平滑圆角与精准 Apple 排版阶梯（Large Title / Title2 / Headline / Body / Subhead / Caption + 等宽数字 `tabularFigures`）。
     - **共享 Apple HIG 组件库（零新增第三方依赖）**：新建 `client/lib/theme/apple_hig_widgets.dart`（仅复用 Flutter SDK 原生 `package:flutter/cupertino.dart` 的 `CupertinoSlidingSegmentedControl` / `CupertinoSwitch` 与 `BackdropFilter`，**严禁引用 `CupertinoIcons`** 以免缺少 `cupertino_icons` 依赖导致乱码方框），冻结 9 个共享原语统一驱动全应用 6 大模块。
     - **双端原生骨架与全模块覆盖**：移动端采用半透明毛玻璃 iOS TabBar（无厚重胶囊指示器、保留 `SafeArea(top: false, maintainBottomViewPadding: true)` 避让 Android 48dp 三键导航栏）+ 大标题导航栏 + Inset Grouped 列表；桌面端采用 macOS `NavigationSplitView` 风格半透明侧栏 + 宽屏 Master-Detail 分栏 + 顶部 Toolbar + 微妙 hover 与键盘快捷键；全量覆盖 **发现与书架、扩展工作台、影视/漫画详情页、沉浸播放器与漫画阅读器毛玻璃 HUD、房间中心与抽屉、Inset Grouped 分组设置页**。
     - **桌面端无边框 Apple HIG 自定义标题栏（Track H，零新增依赖）**：桌面端（Windows / macOS，预留 Linux 契约）彻底去除操作系统自带标题栏，通过自研轻量原生 `MethodChannel('cadence/window_chrome')` 与 Flutter 侧 `CadenceDesktopTitleBar` / `DesktopWindowFrame` 实现符合项目 Apple HIG 美术规范的 `38dp` 一体化标题栏，完整支持拖拽移动、双击最大化/还原、最小化/最大化-还原/关闭按钮（含平滑 hover、关闭按钮系统红强调与动态状态同步）、干净停播退出、Windows 11 原生圆角阴影与四边/四角缩放，以及与 `media_kit_video` 真原生全屏的无缝互斥联动（移动端 Android/iOS 零渲染零占位）。
  3. **严守全部工程与安全红线**：
     - **前置依赖**：本计划必须在 **Item 67（退出播放后台仍发声修复 + 移除两个测试源 + 内置两官方订阅源）** 合入 `main` 后，基于该最新 `main` 基线切分工作树施工，确保零合并冲突且发现/扩展默认态天然适配「零测试源 + 双官方内置源」；
     - **零外部依赖变动**：严禁改动 `client/pubspec.yaml` 与 `client/pubspec.lock`；
     - **零后端与协议破坏**：严禁改动 `server/**` 与 `shared/**`；
     - **100% 保留全部既有安全与核心不变量**：HTTPS 仓库、SHA-256、SSRF/公网 IP 守卫、QuickJS 沙箱与词法插桩、NSFW 冷启默认关闭/不持久化/即时撤权停播、`(repoUrl, pluginId)` 多仓隔离、红线 1（不重建 `media_kit` `Video` 与漫画阅读画布）、缓冲预加载、房内跨媒体互切、4 视口（`390×844` 含 48dp Android 三键导航栏、`844×390`、`768×1024`、`1280×800`）与 `0×0` / `10×10` 预热期 `< 260×120` 整页保护。
- **当前状态**：规划基线分支 `念念/plan-apple-hig-uiux-redesign` @ `2fc3248`（基于 `main` `77e6106`）。本轮仅更新本施工计划文档，零业务代码与依赖锁文件改动。

## 进度

- [x] 通读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[界面设计与交互](../architecture/subsystems/ui-design.md)、[DESIGN.md](../design/DESIGN.md)、[cadence_theme.dart](../../client/lib/theme/cadence_theme.dart) 与全应用 6 大模块 UI 源码，并执行 `node scripts/rule-index.mjs for client/lib/theme client/lib/features`。
- [x] 逐行实锤定位主人指出的 4 项扩展页具体问题（附精确文件与行号、根因剖析与 Before/After 设计方案）。
- [x] 实查 [client/windows/runner/](../../client/windows/runner/win32_window.cpp)、[client/macos/Runner/MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift) 与 [player_fullscreen_adapter.dart](../../client/lib/core/player/player_fullscreen_adapter.dart)，补齐桌面端无边框 Apple HIG 自定义标题栏（Track H）零依赖原生与 Flutter 完整设计。
- [x] 设计完整 Apple HIG 视觉 Token、共享原语组件库（`apple_hig_widgets.dart`）、全应用 6 模块 + 桌面无边框标题栏重构规范、冻结跨轨 Dart / `MethodChannel` 契约、`ValueKey` 兼容清单与既有测试同步矩阵。
- [ ] **前置合入确认**：确认 Item 67（后台停播修复 + 移除两个测试源 + 内置双官方源）已合入 `main` 并以其为各 Track 基线。
- [ ] **Wave 1 — Track A**：Apple HIG 主题系统升级（`cadence_theme.dart`）+ 共享 Apple HIG 组件库（`apple_hig_widgets.dart`）+ `ExtensionMetaBadges` 视觉升级 + 主题单测同步。
- [ ] **Wave 2（6 轨 100% 并行，严格零文件重叠）**：
  - **Track B**：扩展工作台子视图与 4 项问题深度治理（`sources_tab_view` / `extensions_tab_view` / `extension_repos_sheet` / `extension_store_widgets` / `extension_details_panel` / `extension_browse_page` / `global_search_page` / `language_filter_sheet` 及对应插件测试）；
  - **Track C**：发现页组件、Apple TV/Books 2:3 海报卡与影视/漫画详情页（`mihon_poster_card` / `mihon_detail_components` / `solo_hero_section` / `video_detail_page` / `comic_detail_page` / `comic_shelf_section` / `comic_cover_art`）；
  - **Track D**：房间中心、房间卡片与全部弹窗/房内管理抽屉（`space_cards` / `rooms_hub_page` / `room_list_card` / `room_modals` / `room_media_switcher_sheet` / `party_room_sheets` / `duo_reaction_widgets`）；
  - **Track E**：沉浸视频播放器与漫画阅读器 Apple 毛玻璃 HUD（`watch_top_hud` / `watch_bottom_controls` / `watch_sync_overlays` / `episode_selector_sheet` / `hot_promote_sheet` / `watch_page` / `comic_reader_hud` / `comic_reader_page`）；
  - **Track F**：Apple HIG Inset Grouped 设置页全量重构 + 独立深层 `扩展与内容安全` 分组承载 `settings_show_nsfw_switch`（`settings_hub_page` 及设置单测）；
  - **Track H**：桌面端无边框 Apple HIG 自定义标题栏（Windows Win32 / macOS `NSWindow` 原生 `cadence/window_chrome` 通道 + `DesktopWindowChromeController` + `CadenceDesktopTitleBar` / `DesktopWindowFrame` + `MediaKitFullscreenAdapter` 全屏互斥 + `main.dart` 顶层挂载与干净停播退出 + 专属单测）。
- [ ] **Wave 3 — Track G**：全应用壳层 `HomeHubPage` + 扩展工作台总控 `PluginHubPanel`（完成问题 1/2/3 总装收口）+ 全链路跨模块 E2E 测试同步 + 新增 `apple_hig_redesign_regressions_test.dart` + 同步更新 [DESIGN.md](../design/DESIGN.md) 与 [ui-design.md](../architecture/subsystems/ui-design.md)。
- [ ] **Wave 4 — 门禁验收与独立审阅**：全量 `make verify`、Windows 桌面原生构建实测（`flutter build windows --debug`）、`node scripts/rule-index.mjs check`、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅、执行 [compound-lessons](../../.agents/skills/compound-lessons/SKILL.md) 收口。

---

## 一、扩展页 4 项具体问题源码实锤定位与整改方案

> 以下所有文件路径与行号均基于当前分支 `77e6106` 逐行核对。

### 1.1 问题 1：「不要有导入本地扩展」

#### 实锤源码位置
| 位置 | 精确行号 | 现状问题 |
| --- | --- | --- |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L429-L444) | L429–L444 | `_openImportLocalPluginDialog()` 弹出「导入本地扩展」弹窗。 |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L910-L928) | L910–L928 | 定义 `importLocalBtn`（`ValueKey('plugin_open_local_import_btn')`，按钮文案 `'导入本地'` / tooltip `'导入本地扩展'`，图标 `Icons.code_rounded`）。 |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L961-L962)、[L1018](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1018)、[L1042](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1042) | L961、L1018、L1042 | 将 `importLocalBtn` 直接暴露在桌面顶栏、移动横屏栏及移动竖屏第三行主动作区。 |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1432-L1651) | L1432–L1651 | `_ImportLocalPluginDialog`（内置 `'Cadence 脚本'` \| `'小果影视源'` 粘贴代码与本地 `.zip` 导入表单，标题 `'导入本地扩展'`）。 |
| [extension_repos_sheet.dart](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L248-L267)、[L518-L536](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L518-L536) | L248–L267、L518–L536 | `ExtensionReposPanel` 内置 `_openGuoappImport()` 与按钮 `'导入小果影视源'`（`ValueKey('extension_repos_import_guoapp_btn')`），同样会拉起粘贴脚本与本机 `.zip` 本地导入弹窗。 |

#### 整改方案与边界界定
- **前端 UI 彻底清零本地导入入口**：
  - 从 [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart) 彻底删除 `importLocalBtn`（`plugin_open_local_import_btn`）、`_openImportLocalPluginDialog()`、`_ImportLocalPluginDialog` 及对 `guoapp_import_sheet.dart` 的依赖导入；
  - 从 [extension_repos_sheet.dart](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart) 彻底删除 `_openGuoappImport()` 与 `'导入小果影视源'` 按钮（`extension_repos_import_guoapp_btn`）；
  - 用户面向的扩展获取路径**唯一收敛为纯 HTTPS 扩展仓库订阅**（`PluginHubController.subscribeRepository` 已原生同时支持 Cadence Spec v1/v2 与 `guoapp` `format: 1` HTTPS 索引，配合 Item 67 内置的两套官方 HTTPS 订阅源，开箱即用、零手动脚本导入噪音）。
- **核心层兼容性与历史遗留兼容**：
  - 保留 `client/lib/core/plugin/**` 与 `PluginHubController` 底层引擎及 `guoapp_import_sheet.dart` 自身单测组件能力不动（零破坏既有运行时与安全单测）；
  - 若历史升级用户本机已有已损坏的旧本地扩展存储，保留损坏修复 banner 的清理能力，仅将文案调整为中性「已清理旧本地扩展异常记录」，不再引导「重新导入」。
  - UI 回归测试中新增硬断言：`expect(find.byKey(const ValueKey('plugin_open_local_import_btn')), findsNothing)`、`expect(find.byKey(const ValueKey('extension_repos_import_guoapp_btn')), findsNothing)`、`expect(find.textContaining('导入本地'), findsNothing)`。

---

### 1.2 问题 2：「添加仓库的图标位置也不对」

#### 实锤源码位置与布局缺陷
| 位置 | 精确行号 | 现状问题 |
| --- | --- | --- |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L877-L883) | L877–L883 | `reposBtn`（`plugin_open_repos_btn`）使用 `Icons.source_outlined`（通用文件夹图标），视觉语义像「打开本地文件」而非「扩展仓库管理」。 |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L930-L941) | L930–L941 | `addSubBtn`（`plugin_open_subscribe_btn`，`+ 添加仓库`）是带文案的 `FilledButton.tonalIcon`，在移动端竖屏塞不进顶栏。 |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L982-L1046) | L982–L1046 | **移动端竖屏（Android `v0.3.0` 实测重灾区）**：① 第 1 行顶栏塞满 5 个零散小图标（`travel_explore` + `translate` + 文件夹 `source_outlined` + `update` + 重复主题切换图标）；② 第 2 行是全宽 `SegmentedButton`；③ **`+ 添加仓库` 被放逐到分段控件下方的第 3 行左对齐悬垂**，与「导入本地」并排，既违背 Apple HIG NavigationBar `+` 固定右上角的心智，又浪费近 52dp 宝贵首屏纵向高度！ |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L943-L979) | L943–L979 | **桌面端宽屏**：`reposBtn`（文件夹图标）与 `addSubBtn`（添加仓库）中间隔着 `checkUpdatesBtn` 和 `importLocalBtn`，关联动作被硬生生拆散。 |
| [extension_repos_sheet.dart](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L365-L517) | L365–L517 | 顶栏既有独立 `添加仓库`，仓库管理抽屉里又重复堆叠一套内联输入框，两个入口图标风格与位置不统一。 |

#### Apple HIG 重构方案（零错位、零悬垂第三行）
```
【移动端竖屏 < 720dp — 仅 2 行，清爽克制】
┌──────────────────────────────────────────────────────────┐
│ 扩展                        🔍   🌐   📚   ↻   [ + ]     │  ← Row 1: 大标题 + 右对齐统一动作组，Apple Blue `+` 固定最右！
├──────────────────────────────────────────────────────────┤
│ ┌──────────────────────────┬───────────────────────────┐ │
│ │          内容源          │        扩展库  (2)        │ │  ← Row 2: 全宽 AppleSlidingSegmentedControl
│ └──────────────────────────┴───────────────────────────┘ │
└──────────────────────────────────────────────────────────┘
  (原悬垂第 3 行彻底删除；移动扩展页不再重复放置主题切换按钮，避免 6 图标拥挤，320dp 极窄屏总宽 ≤ 252dp 零溢出)

【桌面端宽屏 >= 720dp — 单行 macOS Toolbar】
┌───────────────────────────────────────────────────────────────────────────────────────┐
│ 扩展   [ 内容源 | 扩展库 (2) ]                     🔍 搜索   🌐   📚 仓库   ↻   (+ 添加仓库) │
└───────────────────────────────────────────────────────────────────────────────────────┘
```
- **精确图标与键位映射（保持既有测试 `ValueKey` 100% 兼容）**：
  1. `plugin_open_global_search_btn`：`Icons.search_rounded`（替换沉重地球图标 `Icons.travel_explore_rounded`）；
  2. `plugin_open_lang_filter_btn`：`Icons.translate_rounded`（语言筛选）；
  3. `plugin_open_repos_btn`：`Icons.bookmarks_outlined`（替换误导性的文件夹图标 `Icons.source_outlined`，语义精准对应「扩展仓库」）；
  4. `plugin_check_updates_btn`：`Icons.refresh_rounded`（带克制苹果小红/蓝点角标，检查更新）；
  5. **`plugin_open_subscribe_btn`（最右侧主操作位）**：移动端为 `Icons.add_circle_rounded` / Apple Blue 强调色 `IconButton`（`40×44dp`，tooltip `'添加仓库'`），桌面端为 Apple Blue 胶囊 `FilledButton.icon`（`+ 添加仓库`），始终稳居顶栏最右端！

---

### 1.3 问题 3：「扩展里面标签名也不对」

#### 实锤源码位置与命名缺陷
| 位置 | 精确行号 | 现状文案 | 问题诊断 |
| --- | --- | --- | --- |
| [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L775-L794) | L775–L794 | `图源` \| `扩展` | **双重错位**：① 一级底栏与页面标题已叫「扩展」，子分段又叫「扩展」，造成「扩展 → 扩展」父子同名死循环；②「图源」是纯漫画旧词（Mihon/Tachiyomi 遗留），Cadence 是**影视 + 漫画双媒体**播放器，把影视源叫「图源」名实不符。 |
| [sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L421)、[L496](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L496)、[L518](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L518)、[L688](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L688)、[L738](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L738)、[L866](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L866)、[L1100](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L1100)、[L1142](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L1142)、[L1177](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L1177) | 全文 9 处 | `暂无已启用的图源`、`置顶图源`、`停用此图源` 等 | 全链路强行以「图源」指代影视与漫画混合内容源。 |
| [global_search_page.dart](../../client/lib/features/plugins/widgets/global_search_page.dart#L287)、[L472-L473](../../client/lib/features/plugins/widgets/global_search_page.dart#L472-L473)、[L505](../../client/lib/features/plugins/widgets/global_search_page.dart#L505)、[L549](../../client/lib/features/plugins/widgets/global_search_page.dart#L549)、[L562](../../client/lib/features/plugins/widgets/global_search_page.dart#L562)、[L570](../../client/lib/features/plugins/widgets/global_search_page.dart#L570)、[L830](../../client/lib/features/plugins/widgets/global_search_page.dart#L830)、[L848](../../client/lib/features/plugins/widgets/global_search_page.dart#L848) | 全文 9 处 | `跨已启用图源搜索漫画或影视…` 等 | 同句里既说「图源」又说「漫画或影视」，语义自相矛盾。 |
| [extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart#L766)、[L779-L783](../../client/lib/features/plugins/widgets/extension_details_panel.dart#L779-L783)、[language_filter_sheet.dart](../../client/lib/features/plugins/widgets/language_filter_sheet.dart#L150-L155)、[extension_browse_page.dart](../../client/lib/features/plugins/widgets/extension_browse_page.dart#L955) | 共 6 处 | `置顶到图源页`、`图源语言筛选`、`当前图源内搜索` | 同上。 |
| [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L970-L975)、[plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L939)、[extension_repos_sheet.dart](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L384)、[L442](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L442) | 多处 | `添加订阅` / `添加仓库` / `添加扩展仓库` / `管理仓库` / `仓库管理` | 同一概念存在 5 种混杂叫法，缺乏苹果级产品一致性。 |
| [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L843)、[L879](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L879)、[L915](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L915) | L843–L925 | `可更新` / `已安装` / `<语言名>` | 未安装扩展直接用裸语言名作为分组头，与「已安装」混在一起时缺少「可安装」语义提示。 |

#### 统一 Apple HIG 中文母语标签命名体系（全仓唯一真源）

| 界面位置 | 改造前（Before） | 改造后（After） | 保留的 `ValueKey` |
| --- | --- | --- | --- |
| 一级导航标签（4 项） | `发现` · `房间` · `扩展` · `设置` | **`发现` · `房间` · `扩展` · `设置`**（保持不变，稳固肌肉记忆） | — |
| 扩展页主标题 | `扩展`（弹窗 `图源与扩展`） | **`扩展`**（全场景统一） | — |
| 扩展页双分段控件 | `图源` \| `扩展` | **`内容源` \| `扩展库`**（彻底消除父子同名与纯漫画偏词） | `plugin_tab_sources` / `plugin_tab_extensions` |
| 「内容源」页分区标题 | `最近使用` · `已置顶` · `<语言名>` | **`最近使用` · `已置顶` · `<语言名>`** | `sources_section_*` |
| 「内容源」页空态 / 菜单 / 提示 | `暂无已启用的图源` / `置顶图源` / `停用此图源` | **`暂无已启用的内容源` / `置顶内容源` / `停用此内容源` / `前往扩展库`** | `sources_empty_*` |
| 「扩展库」页分区标题 | `可更新` · `已安装` · `<语言名>` | **`可更新` · `已安装` · `可安装 · <语言名>`**（清晰区分已装与可装） | `extensions_section_*` |
| 媒体筛选芯片 | `全部` · `影视` · `漫画` | **`全部` · `影视` · `漫画`** | `*_media_filter_*` |
| 仓库动作与弹窗标题 | `添加仓库` / `添加订阅` / `仓库管理` / `管理仓库` / `扩展仓库管理` | 顶栏/空态动作统一 **`添加仓库`**；仓库列表与弹窗标题统一 **`扩展仓库`** | `plugin_open_subscribe_btn` / `plugin_open_repos_btn` |
| 语言筛选弹窗标题与预设 | `图源语言筛选` / `扩展语言筛选`；`仅中文` · `常用` · `全部语言` | **`内容源语言筛选` / `扩展库语言筛选`**；**`仅中文` · `常用语言` · `全部语言`** | `language_preset_*` |
| 跨源搜索与单源浏览 | `跨已启用图源搜索漫画或影视…` / `热门 · 最新 · 搜索` | **`跨已启用内容源搜索影视与漫画…`** / **`热门` · `最新` · `搜索`** | `extension_browse_tab_*` |
| 漫画阅读器单页图片错误（特例保留） | `comic_reader_adapter.dart:738`、`comic_reader_page.dart:1225` 的 `该页图源暂时受限` | **保持不变**（此处「图源」确指单页图片资源，不误改） | — |

---

### 1.4 问题 4：「不能直接上面就有显示 18+」

#### 实锤源码位置
| 位置 | 精确行号 | 现状问题 |
| --- | --- | --- |
| [sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L614-L657) | L614–L657 | 在「图源」页顶部横向筛选条直接摆放 `FilterChip(key: ValueKey('sources_show_nsfw_toggle'), label: Text('显示 18+'))` 及 `sources_nsfw_filter_*` 芯片。 |
| [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L1253-L1286) | L1253–L1286 | 在「扩展」页吸顶筛选条**最左上角第一位**直接摆放 `FilterChip(key: ValueKey('store_show_nsfw_toggle'), label: Text('显示 18+'))` 及 `store_nsfw_filter_*` 芯片，用户一打开扩展页第一眼即见「显示 18+」！ |
| [extension_store_widgets.dart](../../client/lib/features/plugins/widgets/extension_store_widgets.dart#L550-L564) | L550–L564 | 旧版复用筛选条 `ExtensionStoreFilterBar` 同样在顶部直接绘制 `store_show_nsfw_toggle`（`'显示 18+'`）。 |
| [settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart#L115-L117)、[L430-L450](../../client/lib/features/settings/settings_hub_page.dart#L430-L450) | L115–L117、L430–L450 | 开关挂在「外观与显示」卡片下，开启后甚至会把 `· 显示 18+` 直接透出到「设置」顶层一级列表的副标题中。 |

#### 整改方案（深层收口 + 零顶栏露出 + 零削弱安全红线）
1. **彻底清零顶栏「显示 18+」开关**：
   - 从 `SourcesTabView`、`ExtensionsTabView`（`_ExtensionsStickyFilterBar`）与 `ExtensionStoreFilterBar` **完全移除** `sources_show_nsfw_toggle` 与 `store_show_nsfw_toggle` 两个开关芯片；
   - 默认冷启动（`showNsfw == false`）时，扩展页、内容源页、发现页、搜索页与详情页**任何位置均不出现 `18+` 字样、不出现 `18+` 开关、不出现 `18+` 筛选芯片、不出现 `18+` 计数泄漏**。
2. **仅保留在深层「设置 → 扩展与内容安全」入口内**：
   - 在 [settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart) 新增独立设置分组 **`SettingsCategory.contentSafety`**（`ValueKey('settings_cat_safety')`，标题 **`扩展与内容安全`**，位于「房间与连接」与「关于与数据」之间）；
   - 将唯一的会话级开关 `SwitchListTile(key: ValueKey('settings_show_nsfw_switch'))` 移入该深层分组，配 Apple HIG 分组脚注说明：「默认隐藏 18+ 成人扩展。开启后仅本次会话有效，重启应用自动恢复关闭；关闭瞬间将立即隐藏所有 18+ 扩展、中止在途请求并停止正在播放的 18+ 内容。」；
   - 顶层「设置」列表副标题保持克制中性：**绝不出现 `18+` 字样**（默认显示 `'已启用内容安全保护'`，本次会话开启时仅温和显示 `'会话级内容限制已放宽'`）。
3. **开启态下的克制分级筛选**：
   - 仅当用户主动进入深层「设置 → 扩展与内容安全」打开 `settings_show_nsfw_switch`（即 `pluginHub.showNsfw == true`）后，内容源页与扩展库页方在筛选条末端动态呈现受控筛选 `全部 / 常规 / 仅 18+`（`sources_nsfw_filter_*` / `store_nsfw_filter_*`）与 iOS System Red 克制 `18+` 徽标；一旦在设置中关闭开关，所有筛选芯片、徽标、列表项、详情页、搜索命中与正在播放的流均在当帧瞬间撤权清空并复位为 `ExtensionNsfwFilter.all`。
4. **安全不变量 100% 维持**：
   - 冷启动默认 `showNsfw == false`，绝不写入 `SharedPreferences`；
   - 外部影视收藏 `isAdult` 单调锁存、`isVisible` 过滤计数、`_adultTransferTokens` 即时中止、`LocalPlayerController._unload()` 立即 `stop()`、`_resolveManifest` 详情页瞬时收敛等既有防线一字不削。

---

## 二、Apple HIG 全应用设计系统与共享组件规范

> 严格遵循苹果人机界面指南三大核心原则：**Clarity（清晰）**、**Deference（内容优先）**、**Depth（克制层次）**。**严禁引入任何新第三方依赖（不改 `client/pubspec.yaml` / `client/pubspec.lock`）；严禁引用 `CupertinoIcons`（因未引入 `cupertino_icons` 字体包，在 Android/Windows 会渲染为方框），全部图标使用 Flutter 内置 Material `Icons.*_rounded` / `*_outlined` 精细线框与填充变体，仅复用 Flutter SDK 自带的 `CupertinoSlidingSegmentedControl`、`CupertinoSwitch` 与 `BackdropFilter`。**

### 2.1 Apple HIG 色彩 Token 体系（`client/lib/theme/cadence_theme.dart`）

| 语义角色 | Material 3 旧值（Light / Dark） | **Apple HIG 新值（Light）** | **Apple HIG 新值（Dark / OLED）** | 用途 |
| --- | --- | --- | --- | --- |
| `surface`（页面分组底色） | `#F8F9FB` / `#0F1115` | **`#F2F2F7`**（iOS System Grouped BG） | **`#000000`**（OLED Pure Black） | 主画布与设置/列表分组背景 |
| `surfaceContainerLowest` | `#FFFFFF` / `#0A0C0F` | **`#FFFFFF`** | **`#000000`** | 详情画布、纯净内容背景 |
| `surfaceContainerLow`（Inset 卡片） | `#FFFFFF` / `#171A21` | **`#FFFFFF`** | **`#1C1C1E`**（iOS Dark Elevated 1） | Inset Grouped 卡片、房间卡、列表块 |
| `surfaceContainer`（输入框 / 控件底） | `#F0F3F8` / `#1E222B` | **`#E5E5EA`**（System Gray 5） | **`#2C2C2E`**（iOS Dark Elevated 2） | 搜索框、分段控件底槽、次级胶囊 |
| `surfaceContainerHigh` | `#E8ECF3` / `#252A35` | **`#D1D1D6`**（System Gray 4） | **`#3A3A3C`**（iOS Dark Elevated 3） | 悬停态、微徽标背景 |
| `surfacePanel`（侧栏 / 底栏毛玻璃基色） | `#F3F5F9` / `#12151B` | **`#F9F9FB`**（82% 透明 + `blur 20`） | **`#161618`**（84% 透明 + `blur 20`） | iOS TabBar、macOS Sidebar、顶部毛玻璃栏 |
| `outlineVariant`（发丝分隔线） | `#E6EAF1` / `#272D39` | **`#C6C6C8`**（`0.5px` 精细发丝线） | **`#38383A`**（`0.5px` 精细发丝线） | Inset 列表项分隔线、导航栏/侧栏边界 |
| `onSurface`（主文字） | `#141820` / `#F1F3F7` | **`#000000`**（或 `#1C1C1E`） | **`#FFFFFF`** | 大标题、标题、正文 |
| `onSurfaceVariant`（辅助文字） | `#5B6474` / `#9BA4B5` | **`#6C6C70`**（Secondary Label） | **`#98989D`**（Dark Secondary Label） | 副标题、分组头尾注释、次要图标 |
| `primary`（主强调色 / 独看） | `#2D436B` / `#9DB7E5` | **`#007AFF`**（Apple System Blue） | **`#0A84FF`**（Apple Dark Blue） | 主按钮、选中态、可交互链接与 `+` |
| `primaryContainer` / `onPrimaryContainer` | `#E5ECF8` / `#21304C` | **`#E5F1FF`** / **`#004A99`** | **`#112A4A`** / **`#8CC3FF`** | 轻强调胶囊、选中行底色 |
| `tertiary`（情侣房专属玫瑰红） | `#964F5E` / `#E29CAA` | **`#FF2D55`**（Apple Pink/Rose） | **`#FF375F`**（Dark Rose） | 情侣房徽标、亲密心意反应 |
| `secondary`（多人房清雅靛青） | `#2B6474` / `#83C0CE` | **`#5856D6`**（Apple Indigo） | **`#5E5CE6`**（Dark Indigo） | 多人房徽标、主持人角色 |
| `error`（危险操作 / 18+ 徽标） | `#C23B3B` / `#F28B82` | **`#FF3B30`**（Apple System Red） | **`#FF453A`**（Dark Red） | 删除/撤权确认、`18+` 受控徽标 |
| `semanticSuccess` / `semanticWarning` | 偏暗绿 / 橙 | **`#34C759`** / **`#FF9500`** | **`#30D158`** / **`#FF9F0A`** | 在线状态点、同步成功、动态域名提醒 |

### 2.2 排版阶梯、圆角与动效规范

- **排版阶梯（`CadenceTypography`）**：字体栈优先 `'SF Pro Display'` / `'SF Pro Text'` / `'PingFang SC'` / `'Segoe UI Variable'` / `'Microsoft YaHei UI'` / `'Roboto'` / `'Noto Sans CJK SC'`：
  - `largeTitle`：`28–32pt w700`（`letterSpacing: -0.5`），用于发现/扩展/房间/设置一级主标题（紧凑横屏自然收敛至 `22pt`）；
  - `title2` / `headlineSmall`：`22pt w700`（`-0.35`）；
  - `headline` / `titleMedium`：`17pt w600`（`-0.2`），用于弹窗与分组主标题；
  - `body` / `bodyLarge`：`15.5pt w400`（`height: 1.45`）；
  - `subhead` / `bodyMedium`：`14.5pt w400`；
  - `footnote` / `bodySmall`：`13pt w400`，辅助说明与分组脚注；
  - `caption` / `labelSmall`：`11.5–12pt w500`，全数字统一强制 `FontFeature.tabularFigures()`（时长、页码、数量、邀请码 `3+3` 分组）。
- **连续平滑圆角（Apple Squircle 质感）**：小控件/搜索框 `10dp`（`radiusControl`）、海报卡 `12dp`、Inset 分组卡片 `14dp`–`16dp`（`radiusCard = 16` 保持既有 token 测试与视觉统一）、Sheet/Dialog `20dp`（`radiusSheet`）、胶囊 `999dp`（`radiusPill`）；分隔线全面改为 **`0.5px`** 发丝线。
- **动效节奏**：沿用 `220ms` + `Curves.easeOutCubic`，悬浮卡片微抬升（`1.012×`）与柔光投影保持克制。

### 2.3 共享 Apple HIG 原语组件库（新建 `client/lib/theme/apple_hig_widgets.dart`）

Wave 1 Track A 一次性冻结以下 9 个零依赖原语，Wave 2 五轨与 Wave 3 总装直接复用，杜绝各模块重复造轮子：

```dart
// client/lib/theme/apple_hig_widgets.dart — 冻结公开签名（Wave 1 Track A）

/// 1. 0.5px 物理像素级发丝分隔线
class AppleHairlineDivider extends StatelessWidget {
  final double indent;
  final double endIndent;
  final Axis axis;
  const AppleHairlineDivider({super.key, this.indent = 0, this.endIndent = 0, this.axis = Axis.horizontal});
}

/// 2. iOS Settings 风格 Inset Grouped 分组容器（#FFFFFF / #1C1C1E + 自动 0.5px 缩进分隔线 + 可选组头/脚注）
class AppleGroupedSection extends StatelessWidget {
  final String? header;
  final Widget? headerTrailing;
  final String? footer;
  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry margin;
  final double borderRadius;
  const AppleGroupedSection({
    super.key,
    required this.children,
    this.header,
    this.headerTrailing,
    this.footer,
    this.dividerIndent = 16,
    this.margin = EdgeInsets.zero,
    this.borderRadius = 14,
  });
}

/// 3. iOS 风格列表行（可选 28×28 圆角彩色图标底座 + 标题/副标题 + 右侧详情值/尖括号/自定义尾组件）
class AppleGroupedRow extends StatelessWidget {
  final IconData? icon;
  final Color? iconBackground;
  final Color? iconColor;
  final Widget? leading;
  final String title;
  final Color? titleColor;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  const AppleGroupedRow({
    super.key,
    required this.title,
    this.icon,
    this.iconBackground,
    this.iconColor,
    this.leading,
    this.titleColor,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.showChevron = false,
    this.onTap,
    this.onLongPress,
    this.selected = false,
  });
}

/// 4. Apple 风格滑动分段控件（封装 CupertinoSlidingSegmentedControl，支持明暗适配、等宽角标与稳定 ValueKey）
class AppleSlidingSegmentedControl<T extends Object> extends StatelessWidget {
  final T groupValue;
  final Map<T, Widget> children;
  final ValueChanged<T> onValueChanged;
  final bool expand;
  const AppleSlidingSegmentedControl({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
    this.expand = false,
  });
}

/// 5. iOS Spotlight / App Store 风格搜索框（圆角填充 + 清除钮 + 可选取消按钮）
class AppleSearchField extends StatelessWidget {
  final Key? fieldKey;
  final Key? clearButtonKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onCancel;
  const AppleSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.fieldKey,
    this.clearButtonKey,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onCancel,
  });
}

/// 6. 半透明毛玻璃导航栏/底栏容器（ClipRect + BackdropFilter sigma 20 + 0.5px 边线）
class AppleFrostedBar extends StatelessWidget {
  final Widget child;
  final bool showTopBorder;
  final bool showBottomBorder;
  final bool showRightBorder;
  final Color? tintColor;
  const AppleFrostedBar({
    super.key,
    required this.child,
    this.showTopBorder = false,
    this.showBottomBorder = false,
    this.showRightBorder = false,
    this.tintColor,
  });
}

/// 7. 统一 iOS Sheet / Dialog 头部（居中 36×5 抓手 + 清晰标题 + 右侧关闭/操作区 + 0.5px 底线）
class AppleSheetHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onClose;
  final bool showGrabber;
  const AppleSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.onClose,
    this.showGrabber = true,
  });
}

/// 8. 内容优先极简空态（无笨重外框卡片：单色细图标 + Headline + 一句 Subhead + 单主胶囊 CTA）
class AppleEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final Widget? primaryAction;
  final Widget? secondaryAction;
  const AppleEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.primaryAction,
    this.secondaryAction,
  });
}

/// 9. 虚拟化列表项分组位置辅助（用于 SliverList.builder 渲染 1,243+ 条目时仍呈现 iOS Inset Grouped 首尾圆角与 0.5px 分隔线）
enum AppleGroupedTilePosition { single, first, middle, last }

class AppleGroupedSliverTile extends StatelessWidget {
  final AppleGroupedTilePosition position;
  final bool selected;
  final double dividerIndent;
  final Widget child;
  const AppleGroupedSliverTile({
    super.key,
    required this.position,
    required this.child,
    this.selected = false,
    this.dividerIndent = 64,
  });
}
```

### 2.4 双端导航骨架兼容设计（复用优于自造）

- **移动端竖屏（`< 900dp`）**：在 `AppleFrostedBar(showTopBorder: true)` 内保留 Flutter 原生 `NavigationBar`，通过主题设置 `indicatorColor: Colors.transparent`、`height: 56`、`surfaceTintColor: Colors.transparent`、选中图标/文字统一 Apple Blue（`#007AFF` / `#0A84FF`）、未选中柔和中性灰，并继续保留外层 `SafeArea(top: false, maintainBottomViewPadding: true)` 严格避让 Android 48dp 三键导航栏。**既获得 100% 原生 iOS TabBar 视觉质感，又 100% 兼容既有 `find.byType(NavigationBar)` 视口测试与无障碍语义。**
- **桌面端（`>= 900dp`）与移动紧凑横屏（`>= 600dp && < 500dp`）**：在 `AppleFrostedBar(showRightBorder: true)` 内保留 `NavigationRail`，配置 macOS `NavigationSplitView` 风格圆角矩形选中底色（`RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))`）、`0.5px` 纵向发丝分割线、左侧品牌字标与底部全局唯一明暗切换按钮（`home_theme_toggle_btn`）。

---

## 三、全应用 6 大模块逐项改造规范

| 模块 | 核心文件 | Apple HIG 重构要点 | 不可退化红线 |
| --- | --- | --- | --- |
| **1. 主题与共享原语** | `cadence_theme.dart`、`apple_hig_widgets.dart`、`extension_meta_badges.dart` | Light `#F2F2F7`/`#FFFFFF` + Dark `#000000`/`#1C1C1E`；Apple Blue `#007AFF`/`#0A84FF`；0.5px 发丝线；9 个共享原语；`ExtensionMetaBadges` 升级 iOS System Red `18+` 微标与清雅中性语言微标。 | 零新增依赖；零 `CupertinoIcons`；保留 `CadenceTokens` / `CadenceThemeController` / `CadenceGridDensity` 全部公开 API。 |
| **2. 主框架与发现/书架** | `home_hub_page.dart`、`mihon_poster_card.dart`、`solo_hero_section.dart`、`comic_shelf_section.dart`、`comic_cover_art.dart` | 顶部大标题 `发现` + 流畅展开 `AppleSearchField` + 苹果分段筛选（`全部 / 影视 / 漫画 / 收藏`）；2:3 海报卡增加 `0.5px` 极细内描边提升白/纯黑背景清晰度、优化底部柔和 scrim 与 Apple TV "Up Next" 横滑续播条；空态全面改为 `AppleEmptyState`（优雅适配 Item 67 移除两测试源后的干净初始态）。 | `< 260×120` 预热期延后布局；`mihonGridLayout` 卡片宽度非负；收藏搜索绝不外发与泄漏；外部收藏 `isAdult` 单调锁存与异步复核。 |
| **3. 扩展与内容源工作台** | `plugin_hub_sheet.dart`、`sources_tab_view.dart`、`extensions_tab_view.dart`、`extension_repos_sheet.dart`、`extension_store_widgets.dart`、`extension_details_panel.dart`、`extension_browse_page.dart`、`global_search_page.dart`、`language_filter_sheet.dart` | **全面落实 4 项问题修正**：① 零导入本地扩展 UI 入口；② `+ 添加仓库` 固定顶栏最右主位、零悬垂第三行、更换 `Icons.bookmarks_outlined`；③ 全链路「图源」→「内容源」、「图源\|扩展」→「内容源\|扩展库」、统一「添加仓库 / 扩展仓库 / 可安装」文案；④ 零顶栏 `显示 18+` 开关；列表采用 `AppleGroupedSliverTile` 实现 60fps 虚拟化 iOS Inset Grouped 卡片，App Store 风格 `安装`/`更新` 胶囊按钮与详情指标栏；桌面 `>= 840×500` 无阻塞 Master-Detail + 快捷键。 | 1,243+ 扩展 `SliverList.builder` 与 `ExtensionsCatalogCache` 性能不退化；订阅 0 脚本下载；`(repoUrl, pluginId)` 多仓隔离；撤权/关 18+ 当帧收敛详情与计数；全链路透传 `CancelToken`。 |
| **4. 详情页与沉浸阅读/播放 HUD** | `mihon_detail_components.dart`、`video_detail_page.dart`、`comic_detail_page.dart`、`watch_top_hud.dart`、`watch_bottom_controls.dart`、`watch_sync_overlays.dart`、`episode_selector_sheet.dart`、`hot_promote_sheet.dart`、`watch_page.dart`、`comic_reader_hud.dart`、`comic_reader_page.dart` | 详情页对标 Apple TV / Apple Books（桌面双栏 `0.5px` 分割、柔和虚化头图、无框苹果蓝 4 项动作栏、发丝线章节/剧集列表、清理 `comic_detail_page.dart:224` 残留 `'发起同看'` → `'发起一起看'`）；视频与漫画 HUD 升级为 `BackdropFilter` 半透明毛玻璃浮层胶囊、更细腻进度条与 Apple Inspector 风格侧边/底部抽屉。 | **绝对红线 1**：绝不重建 `media_kit` `Video` 与漫画阅读画布；保留原生全屏 `PopEntry` 拦截、双击确认手势、长按 2.0×、5 档画幅、缓冲重试、下一集/下一话预取、`Stack` 外层 `Positioned` 稳定 `ValueKey`、角落页码 `viewPadding.bottom + 12dp` 与横屏键盘让位。 |
| **5. 房间中心与房内抽屉** | `space_cards.dart`、`rooms_hub_page.dart`、`room_list_card.dart`、`room_modals.dart`、`room_media_switcher_sheet.dart`、`party_room_sheets.dart`、`duo_reaction_widgets.dart` | 大标题 `房间` + 右对齐工具栏 + `AppleSlidingSegmentedControl`（`全部 / 情侣房 / 多人房`）；Inset 风格房间卡（玫瑰粉情侣标 / 靛青多人标 + 嵌入式媒体预览条）；建房/加房/同步连接/跨媒体切换/房主管理统一升级为 `AppleSheetHeader` + `AppleSlidingSegmentedControl` + `AppleGroupedSection`。 | `RoomPreferences.validateServerUrl` 共用校验；冷进房不闪旧独看视频；退出确认要求 HTTP 200 + `ok: true`；横屏跨媒体切换器按 `viewInsets.bottom` 扣高不遮搜索框；房间路由托管跨媒体提交与线路匹配。 |
| **6. Apple HIG 分组设置页** | `settings_hub_page.dart` | 移动端真 iOS Settings Inset Grouped 风格（`#F2F2F7`/`#000000` 底 + 白色/暗炭分组卡 + 28×28 圆角彩色图标底座 + `0.5px` 缩进发丝线）；桌面端 macOS System Settings 双栏；新增独立第 6 分组 **`扩展与内容安全`**（`settings_cat_safety`）唯一承载会话级 `settings_show_nsfw_switch`（`显示 18+ 成人扩展（NSFW）`），顶层副标题零 `18+` 露出。 | 全部设置持久化键与双向同步（主题、网格密度、视频缓冲/倍速/步长/预解、漫画布局/纸色/预载/预取下一话、中转服/昵称/情侣动效）100% 保留；`showNsfw` 零持久化。 |

---

## 四、桌面端无边框 Apple HIG 自定义标题栏设计（Track H，零新增依赖）

### 4.1 原生桌面壳层实查结果

| 平台 | 实查文件与现状 |
| --- | --- |
| **Windows** | [client/windows/runner/win32_window.cpp](../../client/windows/runner/win32_window.cpp#L137-L141) 使用默认 `WS_OVERLAPPEDWINDOW`，无自定义 `WM_NCCALCSIZE` / `WM_NCHITTEST` / `WM_GETMINMAXINFO`；[client/windows/runner/CMakeLists.txt](../../client/windows/runner/CMakeLists.txt#L36) 已默认链接 `dwmapi.lib`；[client/windows/runner/flutter_window.cpp](../../client/windows/runner/flutter_window.cpp#L26) 尚未注册任何自定义 `MethodChannel`（`flutter/method_channel.h` 与 `flutter/standard_method_codec.h` 由既有 `flutter_wrapper_app` 直接提供，零新依赖）。 |
| **macOS** | [client/macos/Runner/MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift#L4-L14) 为 15 行默认 `NSWindow`，尚未启用 `.fullSizeContentView` / `titlebarAppearsTransparent` / 隐藏标题文字，尚未注册自定义窗控通道。 |
| **Linux** | 当前仓库**尚无 `client/linux/` 目录**；在契约层预留同一 `cadence/window_chrome` 通道与 GTK 规范，未来新增 Linux runner 时按同一契约对接即可，Flutter 侧零改动自动生效。 |
| **现有全屏机制** | [player_fullscreen_adapter.dart](../../client/lib/core/player/player_fullscreen_adapter.dart#L13-L33) 的 `MediaKitFullscreenAdapter` 直接调用 `media_kit_video` 的 `defaultEnterNativeFullscreen()` / `defaultExitNativeFullscreen()`；在 Windows 端退出 `media_kit` 原生全屏后会还原窗口样式，若不补发 `SWP_FRAMECHANGED` 易导致系统白色原生标题栏回光返照，因此必须在 Track H 统一桥接互斥状态与帧刷新。 |

### 4.2 冻结的 `MethodChannel('cadence/window_chrome')` 双向契约

| 方向 | 方法名 | 参数 / 返回值 | 原生与业务语义 |
| --- | --- | --- | --- |
| Dart → Native | `startDragging` | 无参 → `void` | Windows：`ReleaseCapture(); SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);`；macOS：`performDrag(with: currentEvent)`；Linux：`gtk_window_begin_move_drag(...)`。 |
| Dart → Native | `minimize` | 无参 → `void` | Windows：`ShowWindow(hwnd, SW_MINIMIZE)`；macOS：`miniaturize(nil)`；Linux：`gtk_window_iconify(...)`。 |
| Dart → Native | `toggleMaximize` | 无参 → `bool`（变更后是否最大化） | Windows：`ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE)`；macOS：`zoom(nil)`；Linux：`gtk_window_maximize` / `unmaximize`。 |
| Dart → Native | `isMaximized` | 无参 → `bool` | 查询当前窗口是否最大化（冷启初始化与全屏退出后复核用）。 |
| Dart → Native | `close` | 无参 → `void` | 在 Flutter 侧完成干净停播与状态落盘后执行：Windows 置 `allow_immediate_close_ = true` 后 `PostMessage(hwnd, WM_CLOSE, 0, 0)`；macOS `close()`；Linux `gtk_window_close(...)`。 |
| Dart → Native | `setFullscreenFlag` | `{'fullscreen': bool}` → `void` | 告知原生窗口当前处于/退出视频全屏态；退出全屏时 Windows 立即补发 `SetWindowPos(hwnd, nullptr, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)` 强制重走 `WM_NCCALCSIZE`，杜绝系统标题栏复活。 |
| Dart → Native | `setBrightness` | `{'isDark': bool}` → `void` | 实时同步应用内明暗主题到原生窗口边框：Windows 调用 `DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ...)`；macOS 切换 `NSAppearance`（`.darkAqua` / `.aqua`），让 Windows 11 1px 窗边与预览始终匹配 Light `#F2F2F7` / Dark `#000000`。 |
| Native → Dart | `windowStateChanged` | `{'isMaximized': bool}` | 窗口经快捷键（`Win+Up`）、贴边 Aero Snap、任务栏或双击切换最大化/还原时主动推送，实时刷新标题栏最大化/还原图标。 |
| Native → Dart | `closeRequested` | 无参 → `void` | 拦截 `Alt+F4` 或任务栏关闭触发的 `WM_CLOSE` / `windowShouldClose`，通知 Flutter 执行同一干净停播清理回调后回发 `close`（原生侧附 `600ms` 超时兜底防止异常卡死关闭）。 |

### 4.3 三端原生实现要点（零第三方插件）

1. **Windows（`client/windows/runner/win32_window.{h,cpp}` + `flutter_window.{h,cpp}`）**：
   - **保留 `WS_OVERLAPPEDWINDOW` 窗口样式**：绝不剥离 `WS_THICKFRAME` / `WS_CAPTION`，完整保留 Windows 11 原生圆角（`DWMWA_WINDOW_CORNER_PREFERENCE = 33`, `DWMWCP_ROUND = 2`）、Aero Snap（`Win+左/右/上`）、任务栏动画与原生 DWM 阴影（`DwmExtendFrameIntoClientArea(hwnd, MARGINS{0, 0, 1, 0})`）。
   - **`WM_NCCALCSIZE`（`wparam == TRUE`）**：
     - 全屏态（`is_native_fullscreen_ == true`）：返回 `0`，客户区完整铺满屏幕；
     - 非全屏最大化态（`IsZoomed(hwnd)`）：按当前显示器 DPI 扣除 `SM_CXFRAME + SM_CXPADDEDBORDER` 与 `SM_CYFRAME + SM_CXPADDEDBORDER`，并与 `MonitorFromWindow` 的 `MONITORINFO.rcWork` 夹紧，确保最大化既无系统标题栏、又不裁切屏幕四周像素、不遮挡任务栏；
     - 非全屏普通态：返回 `0`（零顶部系统标题栏，四边保留 DWM 1px 细边与阴影）。
   - **四边 / 四角原生缩放热区（解决 Flutter 子 HWND 吞事件坑）**：
     - Flutter 画面渲染在子窗口 `child_content_` 上。通过轻量子窗口消息转发（`SetWindowLongPtr` 保存原 `WNDPROC` 或子类化 `child_content_`）仅拦截 `WM_NCHITTEST`：在非最大化、非全屏态下，若鼠标落在顶层窗口外缘 `Scale(6, dpi / 96.0)` 像素内，返回 `HTTRANSPARENT` 让 Windows 自动穿透到父窗口 `Win32Window`；
     - `Win32Window::MessageHandler` 的 `WM_NCHITTEST` 精确返回 8 个缩放区域（`HTTOPLEFT` / `HTTOPRIGHT` / `HTBOTTOMLEFT` / `HTBOTTOMRIGHT` / `HTLEFT` / `HTRIGHT` / `HTTOP` / `HTBOTTOM`），其余区域返回 `HTCLIENT` 交由 Flutter 正常处理 hover/点击/拖拽。
   - **`WM_GETMINMAXINFO`**：按 DPI 限制桌面最小窗口尺寸为 `480×360` 逻辑像素，最大化尺寸严格对齐 `rcWork`。
   - **`WM_SIZE` 与 `WM_CLOSE`**：`WM_SIZE` 监听 `IsZoomed(hwnd)` 变化并经 `cadence/window_chrome` 推送 `windowStateChanged`；`WM_CLOSE` 在 `!allow_immediate_close_` 时触发一次 `closeRequested` 并启动 `600ms` 兜底计时器，确保即使按 `Alt+F4` 也能先停播 `media_kit` 音频再销毁窗口。
2. **macOS（`client/macos/Runner/MainFlutterWindow.swift`）**：
   - 在 `awakeFromNib()` 中启用 `styleMask.insert(.fullSizeContentView)`、`titleVisibility = .hidden`、`titlebarAppearsTransparent = true`、`isMovableByWindowBackground = false`，隐藏系统原生三色按钮（`.closeButton` / `.miniaturizeButton` / `.zoomButton` 设为 `isHidden = true`），由统一符合 Cadence 美术规范的 `CadenceDesktopTitleBar` 接管最小化、最大化/还原与关闭；
   - 在同一窗口注册 `FlutterMethodChannel(name: "cadence/window_chrome", binaryMessenger: flutterViewController.engine.binaryMessenger)`，并监听 `NSWindow.didResizeNotification` / `willEnterFullScreenNotification` / `didExitFullScreenNotification` 同步 `windowStateChanged` 与全屏显隐。
3. **Linux（前向兼容契约，当前仓库尚未建 `client/linux/`）**：
   - 预留规范：未来新增 Linux 工程时在 `my_application.cc` 调用 `gtk_window_set_decorated(window, FALSE)` 并接入同一 `cadence/window_chrome` 通道即可，Flutter 侧零修改兼容。

### 4.4 Flutter 侧冻结契约与视觉规范

```dart
// client/lib/core/platform/desktop_window_chrome_controller.dart（新增，Track H 独占）
class DesktopWindowChromeController extends ChangeNotifier {
  static final DesktopWindowChromeController shared = DesktopWindowChromeController();

  bool get isMaximized;
  bool get isFullscreen;

  void attach({Future<void> Function()? onCloseRequested});
  void detach();
  Future<void> refreshWindowState();
  Future<void> startDragging();
  Future<void> minimize();
  Future<void> toggleMaximize();
  Future<void> requestClose();
  Future<void> setFullscreen(bool enabled);
  Future<void> syncBrightness(Brightness brightness);
}

// client/lib/theme/desktop_window_frame.dart（新增，Track H 独占）
class DesktopWindowFrame extends StatelessWidget {
  final DesktopWindowChromeController controller;
  final bool? forceEnabled; // null 时仅 Windows/macOS/Linux 自动启用，Android/iOS 零渲染直透 child
  final String title;
  final Widget child;
  const DesktopWindowFrame({
    super.key,
    required this.controller,
    required this.child,
    this.forceEnabled,
    this.title = 'Cadence',
  });
}

class CadenceDesktopTitleBar extends StatelessWidget {
  final DesktopWindowChromeController controller;
  final String title;
  const CadenceDesktopTitleBar({
    super.key,
    required this.controller,
    this.title = 'Cadence',
  });
}
```

- **视觉与交互规范（Apple HIG 一体化）**：
  - **零移动端侵入**：Android / iOS 上 `DesktopWindowFrame` 直接返回 `child`（零额外高度、零 widget 包装、不影响既有 48dp Android 导航栏与所有移动端单测）。
  - **克制高度与明暗一体**：固定高度 **`38dp`**，背景色无缝衔接 `context.cadence.surfacePanel`（明亮 `#F9F9FB` / 暗黑 `#161618`，底部配 `0.5px` `AppleHairlineDivider`），左端克制呈现 16dp 品牌图标 + `Cadence` 极简字标（`12.5pt w600`，`onSurfaceVariant`），中间整条空白区域响应：
    - `onPanStart` → `controller.startDragging()`（丝滑移动窗口）；
    - `onDoubleTap` → `controller.toggleMaximize()`（双击最大化/还原）。
  - **精致窗口控制按钮（右对齐，`44×38dp` 舒适点击热区 + 细腻 150ms hover 动效）**：
    1. **最小化**（`ValueKey('desktop_window_minimize_btn')`，`Tooltip('最小化')`，`Icons.remove_rounded`，hover 轻柔中性高亮）；
    2. **最大化 / 还原**（`ValueKey('desktop_window_maximize_btn')`，`Tooltip(isMaximized ? '还原' : '最大化')`，图标随 `isMaximized` 动态切换 `Icons.crop_square_rounded` ↔ `Icons.filter_none_rounded`）；
    3. **关闭**（`ValueKey('desktop_window_close_btn')`，`Tooltip('关闭')`，`Icons.close_rounded`，hover 背景平滑过渡为 Apple System Red `#FF3B30` / `#FF453A` + 纯白图标，点击触发 `controller.requestClose()` 先停播清理音频再关闭窗口）。
  - **红线 1 全屏零重建挂载**：在 [client/lib/main.dart](../../client/lib/main.dart#L290-L315) 的 `MaterialApp.builder` 层包裹 `DesktopWindowFrame(controller: DesktopWindowChromeController.shared, child: child!)`——全应用所有二级路由（详情页、播放页、阅读页、全局搜索页）自动享有统一标题栏；当 [MediaKitFullscreenAdapter](../../client/lib/core/player/player_fullscreen_adapter.dart#L13-L33) 进入/退出原生全屏时，通过 `DesktopWindowChromeController.shared.setFullscreen(...)` 驱动 `DesktopWindowFrame` 仅收起/展开顶部标题栏（`child` 始终挂在固定 `Expanded(child: child)` 槽位，**绝不重建 `Navigator` 与底层 `media_kit` `Video` 子树！**）。
  - **预热期保护**：`CadenceDesktopTitleBar` 在 `constraints.maxWidth < 260 || constraints.maxHeight < 38` 时返回 `SizedBox.shrink()`，确保 `0×0` / `10×10` 预热期零溢出。

---

## 五、严格零重叠多 Wave / Track 并行施工矩阵（`antigravity` + `codex`）

> **零重叠铁律**：全表共涉及 42 个既有业务/原生源码文件、22 个既有测试文件、5 个新增文件与 2 份设计文档（共计 71 个文件），**每个文件在整个计划中仅归属唯一一个 Track**。Wave 2 的 6 条轨道（Track B/C/D/E/F/H）之间零共享修改文件，可在 Wave 1 合入后 100% 并发派发给多个 `antigravity` / `codex` worker 同时施工。

### 5.1 调度拓扑与前置关系

```
[前置：Item 67 合入 main]
           │
           ▼
   ┌───────────────┐
   │ Wave 1: Track A │  ← 冻结 Apple HIG 主题 Token + 9 个共享原语 + ExtensionMetaBadges
   └───────┬───────┘
           │  (合入后并行派发 6 轨，严格零文件重叠)
   ┌───────┼────────┬────────┬────────┬────────┐
   ▼       ▼        ▼        ▼        ▼        ▼
Track B Track C  Track D  Track E  Track F  Track H   ← Wave 2 (6 轨 100% 并行)
(扩展子页) (发现/详情) (房间/抽屉) (音画HUD) (分组设置) (桌面无边框标题栏)
   └───────┴────────┼────────┴────────┴────────┘
                    ▼
           ┌───────────────┐
           │ Wave 3: Track G │  ← HomeHubPage + PluginHubPanel 总装 + 全量 E2E + 文档同步
           └───────┬───────┘
                   ▼
           ┌───────────────┐
           │ Wave 4: 门禁收口 │  ← make verify + Windows 构建验证 + REVIEW.md 审阅 + compound-lessons
           └───────────────┘
```

### 5.2 逐 Track 独占文件清单与分工建议

| Wave | Track | 建议 Agent | 独占修改/新增文件（严禁越界修改其他 Track 文件） | 定向验证命令 |
| --- | --- | --- | --- | --- |
| **Wave 1** | **Track A**<br>Apple HIG 底座与共享原语 | `antigravity` | **业务（3）**：<br>• `client/lib/theme/cadence_theme.dart`<br>• `client/lib/theme/apple_hig_widgets.dart`（新增）<br>• `client/lib/features/plugins/widgets/extension_meta_badges.dart`<br>**测试（1）**：<br>• `client/test/features/theme/cadence_theme_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/theme/cadence_theme_test.dart` |
| **Wave 2** | **Track B**<br>扩展子视图与 4 项问题治理 | `codex` / `antigravity` | **业务（8）**：<br>• `client/lib/features/plugins/widgets/sources_tab_view.dart`<br>• `client/lib/features/plugins/widgets/extensions_tab_view.dart`<br>• `client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>• `client/lib/features/plugins/widgets/extension_store_widgets.dart`<br>• `client/lib/features/plugins/widgets/extension_details_panel.dart`<br>• `client/lib/features/plugins/widgets/extension_browse_page.dart`<br>• `client/lib/features/plugins/widgets/global_search_page.dart`<br>• `client/lib/features/plugins/widgets/language_filter_sheet.dart`<br>**测试（6）**：<br>• `client/test/features/plugins/sources_tab_and_details_ui_test.dart`<br>• `client/test/features/plugins/extensions_store_1243_perf_and_repos_test.dart`<br>• `client/test/features/plugins/extension_store_v2_ui_test.dart`<br>• `client/test/features/plugins/extension_review_test.dart`<br>• `client/test/features/plugins/global_search_ui_test.dart`<br>• `client/test/core/plugin/guoapp_review_r1_regressions_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/plugins/sources_tab_and_details_ui_test.dart test/features/plugins/extensions_store_1243_perf_and_repos_test.dart test/features/plugins/extension_store_v2_ui_test.dart test/features/plugins/extension_review_test.dart test/features/plugins/global_search_ui_test.dart test/core/plugin/guoapp_review_r1_regressions_test.dart` |
| **Wave 2** | **Track C**<br>发现卡片与影视/漫画详情页 | `codex` | **业务（7）**：<br>• `client/lib/features/home/widgets/mihon_poster_card.dart`<br>• `client/lib/features/home/widgets/mihon_detail_components.dart`<br>• `client/lib/features/home/widgets/solo_hero_section.dart`<br>• `client/lib/features/home/video_detail_page.dart`<br>• `client/lib/features/comic/comic_detail_page.dart`<br>• `client/lib/features/comic/widgets/comic_shelf_section.dart`<br>• `client/lib/features/comic/widgets/comic_cover_art.dart`<br>**测试（1）**：<br>• `client/test/features/comic/comic_loading_ux_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/comic/comic_loading_ux_test.dart` |
| **Wave 2** | **Track D**<br>房间中心、弹窗与房内面板 | `codex` | **业务（7）**：<br>• `client/lib/features/home/widgets/space_cards.dart`<br>• `client/lib/features/rooms/rooms_hub_page.dart`<br>• `client/lib/features/rooms/widgets/room_list_card.dart`<br>• `client/lib/features/rooms/widgets/room_modals.dart`<br>• `client/lib/features/rooms/widgets/room_media_switcher_sheet.dart`<br>• `client/lib/features/rooms/widgets/party_room_sheets.dart`<br>• `client/lib/features/rooms/widgets/duo_reaction_widgets.dart`<br>**测试（1）**：<br>• `client/test/features/rooms/cross_media_switch_ui_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/rooms/cross_media_switch_ui_test.dart` |
| **Wave 2** | **Track E**<br>播放器与漫画阅读器毛玻璃 HUD | `antigravity` | **业务（8）**：<br>• `client/lib/features/watch_room/widgets/watch_top_hud.dart`<br>• `client/lib/features/watch_room/widgets/watch_bottom_controls.dart`<br>• `client/lib/features/watch_room/widgets/watch_sync_overlays.dart`<br>• `client/lib/features/watch_room/widgets/episode_selector_sheet.dart`<br>• `client/lib/features/watch_room/widgets/hot_promote_sheet.dart`<br>• `client/lib/features/watch_room/watch_page.dart`<br>• `client/lib/features/comic/widgets/comic_reader_hud.dart`<br>• `client/lib/features/comic/comic_reader_page.dart`<br>**测试（3）**：<br>• `client/test/features/watch_room/watch_page_test.dart`<br>• `client/test/features/watch_room/watch_buffering_ux_test.dart`<br>• `client/test/features/comic/comic_ui_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/watch_room/watch_page_test.dart test/features/watch_room/watch_buffering_ux_test.dart test/features/comic/comic_ui_test.dart` |
| **Wave 2** | **Track F**<br>Apple HIG 分组设置与深层 18+ 安全分组 | `codex` | **业务（1）**：<br>• `client/lib/features/settings/settings_hub_page.dart`<br>**测试（2）**：<br>• `client/test/features/rooms/rooms_and_split_settings_test.dart`<br>• `client/test/features/settings/buffering_settings_ux_test.dart` | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/rooms/rooms_and_split_settings_test.dart test/features/settings/buffering_settings_ux_test.dart` |
| **Wave 2** | **Track H**<br>桌面端无边框 Apple HIG 自定义标题栏 | `antigravity` / `codex` | **原生（5）**：<br>• `client/windows/runner/win32_window.h`<br>• `client/windows/runner/win32_window.cpp`<br>• `client/windows/runner/flutter_window.h`<br>• `client/windows/runner/flutter_window.cpp`<br>• `client/macos/Runner/MainFlutterWindow.swift`<br>**Flutter（4）**：<br>• `client/lib/core/platform/desktop_window_chrome_controller.dart`（新增）<br>• `client/lib/core/player/player_fullscreen_adapter.dart`<br>• `client/lib/theme/desktop_window_frame.dart`（新增）<br>• `client/lib/main.dart`<br>**测试（1）**：<br>• `client/test/features/theme/desktop_window_frame_test.dart`（新增） | `client/` 下：<br>`flutter analyze --no-pub`；<br>`flutter test --no-pub test/features/theme/desktop_window_frame_test.dart test/core/player/player_fullscreen_and_aspect_test.dart`；<br>`flutter build windows --debug`（实跑 C++ 编译链接零警告零错误） |
| **Wave 3** | **Track G**<br>主壳层总装、扩展总控、全量 E2E 与文档同步 | `antigravity` | **业务（2）**：<br>• `client/lib/features/home/widgets/plugin_hub_sheet.dart`<br>• `client/lib/features/home/home_hub_page.dart`<br>**测试（9）**：<br>• `client/test/features/home/home_hub_page_test.dart`<br>• `client/test/features/home/plugin_hub_sheet_test.dart`<br>• `client/test/features/home/uiux_skeleton_v2_test.dart`<br>• `client/test/features/home/mihon_review_regressions_test.dart`<br>• `client/test/features/plugins/mihon_browse_workspace_e2e_test.dart`<br>• `client/test/features/plugins/video_parity_and_mihon_badges_e2e_test.dart`<br>• `client/test/features/plugins/review_r1_fixes_regression_test.dart`<br>• `client/test/e2e_guoapp_video_import_wiring_test.dart`<br>• `client/test/features/plugins/apple_hig_redesign_regressions_test.dart`（新增）<br>**文档（2）**：<br>• `docs/design/DESIGN.md`<br>• `docs/architecture/subsystems/ui-design.md` | 根目录全量 `make verify` + `node scripts/rule-index.mjs check` |

> **跨轨衔接注意事项（防 Wave 2 → Wave 3 编译与测试撕裂）**：
> - Wave 2 **Track B** 保持 `SourcesTabView`、`ExtensionsTabView`、`ExtensionDetailsPanel`、`showExtensionReposSheet`、`showLanguageFilterSheet`、`GlobalSearchPage`、`ExtensionBrowsePage` 的现有公开构造函数签名**向后兼容**（不破坏尚未在 Wave 3 改动的 `plugin_hub_sheet.dart` 编译）；
> - Wave 2 **Track F** 保持 `SettingsHubPage` 的现有公开构造函数签名**完全兼容**（新增 `SettingsCategory.contentSafety` 仅在组件内部追加分组，不改 `home_hub_page.dart` 入参）；
> - Wave 2 **Track H** 通过 `MediaKitFullscreenAdapter` 内部桥接 `DesktopWindowChromeController.shared` 与 `main.dart` 的 `MaterialApp.builder` 挂载，**零改动 `home_hub_page.dart` 与 `watch_page.dart`**，既保证 100% 零重叠，又覆盖全应用所有路由与视频全屏互斥；
> - Wave 2 **Track B** 修改 `sources_tab_view.dart` / `extensions_tab_view.dart` 移除 `sources_show_nsfw_toggle` 与 `store_show_nsfw_toggle` 后，仅在其独占的 6 份插件测试文件中改为通过 `pluginHub.showNsfw = true/false` 或深层 `settings_show_nsfw_switch` 切换（全仓 E2E 中的切换同步由 Wave 3 Track G 统一收口）。

---

## 六、冻结的 `ValueKey` 兼容性清单与既有测试同步矩阵

### 6.1 必须保持不变的核心 `ValueKey`（严禁擅自改名）

| 模块 | 冻结保留的 `ValueKey` |
| --- | --- |
| 主导航与发现 | `home_rail_expand_btn`、`home_theme_toggle_btn`、`home_search_toggle_btn`、`home_search_input`、`home_search_close_btn`、`home_sort_btn`、`home_display_options_btn`、`home_grid_density_segmented`、`home_discovery_filter_segmented`、`home_discovery_{all,video,comic,favorites}_segment`、`home_unified_all_wall`、`home_favorites_wall`、`home_external_search_results`、`home_solo_primary_cta` |
| 扩展工作台 | `plugin_hub_panel`、`plugin_master_detail_pane`、`plugin_hub_section_segmented`、`plugin_tab_sources`（文案改为 `内容源`）、`plugin_tab_extensions`（文案改为 `扩展库`）、`plugin_tab_extensions_badge`、`plugin_open_global_search_btn`、`plugin_open_lang_filter_btn`、`plugin_open_repos_btn`、`plugin_check_updates_btn`、`plugin_open_subscribe_btn`、`extension_repos_sheet`、`plugin_repo_url_input`、`plugin_repo_subscribe_btn`、`extension_store_filter_input`、`extension_store_sliver_list`、`extensions_update_all_btn`、`sources_tab_scroll`、`extension_details_panel`、`extension_browse_page`、`global_search_page`、`language_filter_sheet` |
| 设置页 | `settings_desktop_split`、`settings_mobile_categories`、`settings_cat_appearance`、`settings_cat_video`、`settings_cat_comic`、`settings_cat_rooms`、**新增 `settings_cat_safety`**、`settings_cat_about`、`settings_panel_*`、`settings_subpage_*`、`settings_theme_mode_segmented`、`settings_grid_density_segmented`、**`settings_show_nsfw_switch`**（迁入 `settings_cat_safety`）、`settings_video_*`、`settings_comic_*`、`settings_server_url_tile`、`settings_nickname_tile`、`settings_duo_effects_switch`、`settings_clear_rooms_btn` |
| 房间 / 详情 / HUD | `rooms_hub_scroll`、`rooms_create_btn`、`rooms_join_btn`、`room_card_*`、`create_room_*`、`home_sync_status_capsule`、`video_detail_*`、`comic_detail_*`、`watch_*`（含 `watch_active_drawer_slot_<kind>`）、`comic_reader_*`、`duo_reaction_*`、`party_room_management_panel` |
| 桌面无边框标题栏（Track H 新增） | `desktop_window_frame`、`desktop_title_bar`、`desktop_title_bar_drag_area`、`desktop_window_minimize_btn`、`desktop_window_maximize_btn`、`desktop_window_close_btn` |

### 6.2 明确移除的 `ValueKey`（对应问题 1 & 问题 4，需在测试中改为反向断言 `findsNothing`）

- `plugin_open_local_import_btn`（原「导入本地」按钮）→ **移除**
- `extension_repos_import_guoapp_btn`（原仓库管理内「导入小果影视源」按钮）→ **移除**
- `sources_show_nsfw_toggle`（原内容源页顶栏「显示 18+」开关）→ **移除**
- `store_show_nsfw_toggle`（原扩展库页顶栏「显示 18+」开关）→ **移除**

### 6.3 既有测试同步与新增测试策略（严禁 skip 或弱化安全断言）

| 测试文件 | 所属 Track | 同步 / 新增说明 |
| --- | --- | --- |
| `client/test/features/theme/cadence_theme_test.dart` | Track A | 更新明暗 `surface` / `surfaceContainerLow` / `surfaceContainer` 断言至 Apple HIG 值（`#F2F2F7`/`#FFFFFF` 与 `#000000`/`#1C1C1E`/`#2C2C2E`）；新增 9 个 `apple_hig_widgets.dart` 原语测试。 |
| `client/test/features/plugins/sources_tab_and_details_ui_test.dart` | Track B | 将「点击 `sources_show_nsfw_toggle`」改为断言该顶栏开关不存在（`findsNothing`），并通过 `pluginHub.showNsfw = true/false` 驱动测试；更新 `'图源'` 文案断言为 `'内容源'`；完整保留 NSFW 零持久化与长按菜单收敛断言。 |
| `client/test/features/plugins/extensions_store_1243_perf_and_repos_test.dart`、`extension_store_v2_ui_test.dart`、`extension_review_test.dart` | Track B | 断言 `store_show_nsfw_toggle` 为 `findsNothing`，改由 `pluginHub.showNsfw` 控制状态并继续严格校验 1,243+ 性能、隐藏计数与开启态 `ExtensionNsfwFilter`；更新 `'图源'` → `'内容源'` 文案。 |
| `client/test/core/plugin/guoapp_review_r1_regressions_test.dart` | Track B | `P1-1` 原经 `extension_repos_import_guoapp_btn` 打开弹窗，改为直接挂载 `GuoappImportPanel`（或 `showGuoappImportSheet`）继续验证动态切换 `showNsfw` 实时同步，同时补一条断言确认 `ExtensionReposPanel` 不再暴露本地导入按钮。 |
| `client/test/features/rooms/rooms_and_split_settings_test.dart`、`client/test/features/settings/buffering_settings_ux_test.dart` | Track F | 校验 6 个设置分组（含新增 `settings_cat_safety`）及 Apple Inset Grouped 布局在桌面与移动端 4 视口零溢出。 |
| `client/test/features/theme/desktop_window_frame_test.dart`（新增） | Track H | 覆写 `MethodChannel('cadence/window_chrome')` 桩与 `TargetPlatform`：① 断言 Windows/macOS/Linux 渲染 `desktop_title_bar`（高 `38dp`），Android/iOS 零渲染直透子节点；② 拖拽空白区发 `startDragging`、双击发 `toggleMaximize`；③ 最小化/最大化-还原/关闭触发对应通道与干净停播退出回调，且收到原生 `windowStateChanged` 后最大化/还原图标与 tooltip 动态切换；④ `setFullscreen(true/false)` 互斥隐藏与恢复标题栏且**不重建子节点**（验证 `StatefulWidget` State 身份恒定，严守红线 1）；⑤ 明暗主题与 `0×0`/`10×10` 预热期零溢出。 |
| `client/test/features/home/home_hub_page_test.dart` | Track G | 更新 L790/L804 表面色断言为 `#F2F2F7` / `#000000`；移除对 `plugin_open_local_import_btn` 的点击流，改为断言 `findsNothing` 并保留 HTTPS 仓库订阅主链路。 |
| `client/test/features/home/plugin_hub_sheet_test.dart`、`mihon_browse_workspace_e2e_test.dart`、`video_parity_and_mihon_badges_e2e_test.dart`、`e2e_guoapp_video_import_wiring_test.dart` | Track G | 同步移除本地导入 UI 点击，改为断言 `plugin_open_local_import_btn` / `extension_repos_import_guoapp_btn` 不可见，核心小果 HTTPS 仓库订阅与引擎能力测试全部保持真实运行；将跨页 NSFW 开关测试统一指向深层 `settings_cat_safety` → `settings_show_nsfw_switch`，并断言图源/扩展顶栏零「显示 18+」暴露。 |
| `client/test/features/plugins/apple_hig_redesign_regressions_test.dart`（新增） | Track G | 专测 4 项主人诉求 + Apple HIG 4 视口（含 48dp Android 三键导航栏）+ `0×0`/`10×10` 预热恢复 + 顶栏 `+` 位于最右端几何坐标断言（`addBtnRect.right > reposBtnRect.right` 且与标题同行无第三行！）+ 零「图源」「导入本地」「显示 18+」顶栏残留断言。 |

---

## 七、已排除的死路 / 关键避坑与桌面对抗审阅清单

1. **绝不使用 `CupertinoIcons`**：[client/pubspec.yaml](../../client/pubspec.yaml) 未引入 `cupertino_icons` 且本计划严禁新增依赖；所有图标必须使用 Flutter Material 内置 `Icons.*`（优先 `_rounded` / `_outlined`）。可安全使用 Flutter SDK 自带的 `CupertinoSlidingSegmentedControl` 与 `CupertinoSwitch`。
2. **绝不删除 `NavigationBar` / `NavigationRail` 基础语义组件**：直接以 `AppleFrostedBar` + 透明指示器 + 发丝线定制其视觉，既满足真 Apple HIG 质感，又零破坏多处 `find.byType(NavigationBar)` / `find.byType(NavigationRail)` 与辅助功能树。
3. **谨防 `BackdropFilter` 性能与测试坑**：仅在静态固定顶栏/底栏/HUD 胶囊上使用轻量 `BackdropFilter`（绝不套进 1,243+ 条虚拟化滚动子项内！），并始终包裹 `ClipRect` 限制模糊采样区域。
4. **Windows 无边框窗口 5 大经典雷区（Wave 4 独立审阅必查）**：
   - **雷区 1（最大化裁切屏幕边缘 / 遮挡任务栏）**：`WM_NCCALCSIZE` 在 `IsZoomed(hwnd)` 时必须扣除 `SM_CXFRAME + SM_CXPADDEDBORDER` 与 `SM_CYFRAME + SM_CXPADDEDBORDER` 并对齐 `MONITORINFO.rcWork`，严禁无条件返回 `0` 导致四周被裁切 8px；
   - **雷区 2（子窗口吞掉边缘缩放）**：Flutter 视图位于 `child_content_`，必须为其外缘 `6dp`（DPI 缩放）透传 `HTTRANSPARENT`，否则四边四角拖不动；
   - **雷区 3（退出 `media_kit` 全屏复活系统白标题栏）**：`MediaKitFullscreenAdapter.exitFullscreen()` 完成后必须经 `setFullscreenFlag(false)` 触发 `SWP_FRAMECHANGED`，否则 Windows 会画回系统原生白条；
   - **雷区 4（关闭窗口残留音频进程）**：无论点击自定义关闭按钮还是按 `Alt+F4`，都必须先触发 Flutter 停播清理再关闭窗口，且附 `600ms` 超时兜底防止关不掉；
   - **雷区 5（多 DPI 切屏错位）**：`WM_DPICHANGED` 后需同步更新子窗口尺寸并按 `GetDpiForWindow` 动态算缩放边宽，绝不写死 `96 DPI`。
5. **守住 [LESSONS.md](../../LESSONS.md) 全部既有 UI 回归经验**：
   - `Stack` 内抽屉最外层 `Positioned` 保留稳定 `ValueKey('watch_active_drawer_slot_<kind>')`；
   - 底部导航保持 `SafeArea(top: false, maintainBottomViewPadding: true)`，弹窗/抽屉叠加 `cadenceExtraBottomClearance`；
   - 漫画隐藏 HUD 角落页码底距维持 `viewPadding.bottom + 12dp`；
   - 首页、扩展工作台、详情页、浏览页、媒体切换器、播放器/阅读器与桌面标题栏全链路保留 `< 260×120` 预热保护；
   - 切忌在 `0×0` 预热帧直接触发无保护 `showSnackBar`。
6. **前置依赖顺序不可颠倒**：务必待 Item 67 合入 `main` 后再基于最新 `main` 拉起 Wave 1，避免内置演示源、默认官方订阅源及 `main.dart` 的改动产生重复冲突。

---

## 八、下一步与验证命令

- **下一步**：
  1. 确认 Item 67 已合入 `main`；
  2. 基于最新 `main` 派发 **Wave 1 — Track A** 并合入；
  3. 并发派发 **Wave 2 — Track B / C / D / E / F / H**（6 轨零重叠并行施工）并逐轨跑定向分析、单测与 Windows C++ 编译后合入；
  4. 派发 **Wave 3 — Track G** 完成主壳层与扩展总控总装、全量 E2E 测试及文档同步；
  5. 进入 **Wave 4**：运行全量门禁与 Windows 桌面实机构建验证、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立对抗审阅（含上述 5 大 Win32 无边框雷区逐项核验）、执行 `compound-lessons` 收口。
- **最终验收命令（根目录与 `client/` 执行）**：
  ```powershell
  make verify
  cd client; flutter build windows --debug; cd ..
  node scripts/rule-index.mjs check
  git diff --stat main..HEAD
  ```
  - 核对 `git diff --name-only main..HEAD` 中**零 `client/pubspec.yaml`、零 `client/pubspec.lock`、零 `server/**`、零 `shared/**` 改动**。
