# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定简洁高级 Material 3 视觉体系、低饱和明暗中性色阶、渐进披露与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [漫画阅读与多模式共读规范](../../design/comic-ux.md)与[漫画离线交互原型](../../design/comic-preview.html)定义全端统一发现书架、漫画详情页与三模式阅读器 UI/UX。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与 Mihon 级 Material 3 Tonal 体系（v2）
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `CadenceThemeController`、`LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController`、`LocalComicController`、`ComicHubController` 与 `SyncSessionController`，在 `MaterialApp` 中同时配置 `theme`（明亮）、`darkTheme`（暗黑）与 `themeMode`，默认以 `SessionMode.solo` 零网络门槛直达「发现」内容墙。
- **去硬框与纯正 Material 3 Tonal 层次**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 基于 `buildCadenceColorScheme`（低饱和深靛灰 `#3A4F7A` 种子与明暗中性层级 `surface` / `surfaceContainerLowest` / `Low` / `Default` / `High` / `Highest`）表达结构，去除卡片、搜索框、状态胶囊与提示横幅的冗余 `Border.all` 硬边框；提供 `CadenceGridDensity`（`紧凑 / 舒适 / 宽松`，持久化至 `cadence_grid_density_v1`）、无边框 tonal `CadenceHoverSurface`（桌面悬停轻抬升与柔阴影）、`CadenceHudSurface`（明暗双主题半透明毛玻璃感浮层胶囊色板与柔和描边/阴影）、`CadenceThemeController`（持久化 `ThemeMode` 至 `cadence_theme_mode_v1`）、`CadenceModePalette`、`CadenceModeTheme`、`ComicPaperTheme`（跟随主题 / 纯白 / 护眼米黄 / 纯黑）与 `CadenceTypography`（全数字强制 `FontFeature.tabularFigures()` 与 `3+3` 邀请码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。

## v2 全端原生自适应四视图骨架（跨媒体命名统一）
[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 按跨媒体心智统一四个一级视图为 **「发现」「同看」「扩展」「设置」**（全仓清除跨媒体语境下的「片源」偏视频文案）：
- **桌面宽屏（`>= 1160dp`）**：左侧精致可收展 `NavigationRail`（展开态 `204dp` 含品牌字标与折叠按钮 `home_rail_expand_btn`，收起态 `84dp`），**全局唯一的明暗切换控件（`home_theme_toggle_btn`）固定于侧栏底部 `trailing`**，四个内容页顶栏彻底零重复按钮；主内容画布最大宽 `1320dp`。
- **桌面中屏（`900..1159dp`）**：左侧紧凑 `84dp` `NavigationRail` + 底部固定明暗切换按钮。
- **移动紧凑横屏（宽 `>= 600dp` 且高 `< 500dp`，如 `844×390`）**：左侧紧凑 `72dp` `NavigationRail`（`SafeArea` 避让刘海与手势条），明暗切换按钮保留在活动页顶栏以保证零滚遮直达。
- **移动竖屏（`< 900dp`，如 `390×844` / `320×700`）**：底部 Material 3 `NavigationBar`（「发现」「同看」「扩展」「设置」），活动页顶栏保留 `>= 48×48dp` 明暗切换按钮。

### 1.「发现」主屏 — 打开即干净海报墙
- **极简一行顶栏 + Mihon 内联展开搜索 + 显示与排序面板**：常态仅呈现标题「发现」+ 搜索按钮（`home_search_toggle_btn`）+ 排序菜单（`home_sort_btn`：最近阅读/观看 · 标题 · 最近更新）+ 网格显示选项面板（`home_display_options_btn`：切换 `紧凑 / 舒适 / 宽松` 网格密度与排序，与「设置」双向持久化同步）；点击搜索平滑展开内联输入框（`home_search_input`），`Esc` 与移动端 `PopScope` 系统返回收起并清空；在「收藏」视图下搜索严格限定本地过滤并同步作废影视与漫画异步外搜，绝不泄漏本地过滤词至「扩展」页。
- **极轻带图标 tonal 筛选胶囊行**（`home_discovery_filter_segmented`）：`全部` · `影视` · `漫画` · `收藏`，将首屏 80%+ 面积交还给封面墙。
- **紧凑横滑「继续看 / 继续读」条**：仅在存在本地历史时出现，复用 [MihonContinueCard](../../../client/lib/features/home/widgets/mihon_poster_card.dart)（`2:3` 缩略图 + 标题 + 等宽进度话/时间 + 2.5px 底部细进度线），严格由 [RecentActivityStore](../../../client/lib/features/home/recent_activity_store.dart) 维护跨媒体真实活动时间，区分主动重读/观看与后台失焦重复落盘。
- **影视 & 漫画统一 Mihon `2:3` 海报网格**：[mihon_poster_card.dart](../../../client/lib/features/home/widgets/mihon_poster_card.dart) 统一驱动 [SoloHeroSection](../../../client/lib/features/home/widgets/solo_hero_section.dart)、[ComicShelfSection](../../../client/lib/features/comic/widgets/comic_shelf_section.dart) 与 [ComicCoverCard](../../../client/lib/features/comic/widgets/comic_cover_art.dart)：
  - 响应式列数（`mihonGridColumnCount(width, density: gridDensity)`）：移动竖屏 2–4 列、横屏 4–5 列、桌面宽屏按宽与舒适度自适应 4–8 列；
  - 纯净 `12px` 圆角 `2:3` 封面（零外框、封面外零按钮与杂乱文案），左上角轻 tonal 未读/剧集徽标（漫画严格按 `read_chapter_ids` 差集计算且归零隐藏，影视展示续播/集数；停用扩展自动隐藏或提供清晰恢复入口），仅混合视图右上角附极轻 `影视`/`漫画` 微标，底部自然渐暗 scrim 叠放 2 行标题；桌面悬停微抬升并淡现半透明快捷微钮（继续 / 一起看）。

### 2. 影视 & 漫画统一 Mihon 招牌详情页
[mihon_detail_components.dart](../../../client/lib/features/home/widgets/mihon_detail_components.dart) 抽离共享细节组件，驱动 [ComicDetailPage](../../../client/lib/features/comic/comic_detail_page.dart) 与 [VideoDetailPage](../../../client/lib/features/home/video_detail_page.dart) 达到 100% 一致体验：
- **轻虚化氛围头图**（`MihonAmbientBackdrop`）：低不透明度柔和渐变融入 `surface` + `2:3` 封面 + 标题 / 作者或年份 / 来源 / 状态；
- **Mihon 标志性 4 项无框横排动作条**（`MihonDetailActionBar`）：图标在上 + 精简短字在下（`收藏 / 在书架`、`继续 / 开始`、`一起看`、`来源`），影视「开始 / 继续 / 一起看」严格贯通所选线路并在解析就绪前阻断建房；
- **可折叠简介与无边框轻标签**（`MihonCollapsibleSynopsis` 默认 3 行点击平滑展开、`MihonTagWrap`）；
- **清爽单列章节 / 剧集列表**（`MihonListRow`）：列表头含 `共 N 话/集` + `全部 / 未读(未看)` 快捷胶囊（`MihonInlineFilterPills`）+ `正序 / 倒序` 切换；无硬边框单列行高 `≥ 58dp`，**已读/已看项自然降淡约 `0.48` 不透明度**，当前项以 `primaryContainer` 轻底与播放圆标高亮，`updated_at_ms` 缺省或非法时优雅隐藏；
- **全端自适应**：桌面宽屏（`>= 900dp`）采用左固定 `356dp` 信息动作栏 + 右独立滚动单列列表；移动端（`< 900dp`）采用单列垂直流 + 右下角 `ExtendedFloatingActionButton`，底部按钮与同看弹窗均包裹 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 严格避让 Android 48dp 三键导航栏。

### 3. 沉浸阅读器（`ComicReaderPage`）与沉浸播放器（`WatchPage`）统一悬浮胶囊 HUD
- **漫画沉浸阅读器**（[comic_reader_page.dart](../../../client/lib/features/comic/comic_reader_page.dart)、[comic_reader_hud.dart](../../../client/lib/features/comic/widgets/comic_reader_hud.dart)、[comic_pin_bubble_layer.dart](../../../client/lib/features/comic/widgets/comic_pin_bubble_layer.dart)）：
  - 支持**条漫纵向滚动**、**单页翻页（LTR/RTL）**与**桌面宽屏双页对开（含封面单页偏移）**，保留全部桌面快捷键（`←/→/A/D/↑/↓/J/K/Space/F/C/B/P/Esc`，输入框聚焦时不抢占）与移动手势（条漫中心点按切 HUD、分页边缘翻页）；
  - **严守红线 1**：阅读画布在 `initState` 中一次性创建并常驻固定 `Stack` 槽位，单人 / 私密双人 / 好友多人热升降级、明暗主题切换、右侧 `340dp` 非阻塞抽屉开关全程不重建画布；完整保留 Wave 5 缩放/补齐尺寸重排防回环、小步滚动透传、换话「留在旧话独看」热降级恢复原页原比例、多人 `FREE_READ` 独立归队与返回原页、窄屏单页按实际可见页标读及草稿生命周期绑定；
  - **悬浮胶囊 HUD 与分组抽屉**：HUD 收起时 100% 通透仅可选角落微页码；顶部半透明轻顶栏与重连/戳一戳/全员切话通知统一收口在顶部 `SafeArea` 纵向 `Column`（零重叠）；底部 Mihon 悬浮圆角胶囊操作坞严格 `SafeArea(top: false)` + `cadenceExtraBottomClearance`；桌面端右侧 `340dp` 非阻塞侧抽屉并自动预留 HUD 右侧宽度，移动端带拖柄圆角 `ModalBottomSheet`，阅读设置分为 **`阅读` · `画面` · `同看`** 三组；分镜气泡默认半透明展开、点击折圆点，原始 `[0.0, 1.0]` 坐标不改写，渲染层自动边缘翻转。
- **影视沉浸播放器**（[watch_page.dart](../../../client/lib/features/watch_room/watch_page.dart)、[watch_top_hud.dart](../../../client/lib/features/watch_room/widgets/watch_top_hud.dart)、[watch_bottom_controls.dart](../../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart)、[watch_sync_overlays.dart](../../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart)、[episode_selector_sheet.dart](../../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart)、[hot_promote_sheet.dart](../../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart)）：
  - 纯黑画布与红线 1 常驻 `Video` 子树不变，冷进房按当前路由挂载标志绝不闪现旧独看视频；`WatchPage` `Stack` 抽屉最外层 `Positioned` 保持稳定 `ValueKey` 不丢热建房预填表单；底部悬浮半透明暗色胶囊操作坞全量 `≥ 48×48dp` 触控热区，顶部 `SafeArea` 纵向流与底部 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 严防窄屏重叠与三键导航栏遮挡；宽屏右侧非阻塞选集/热升级抽屉自动预留右侧 HUD 宽度。

### 4.「同看」「扩展」「设置」同频 Mihon 级清爽质感
- **同看页**（[space_cards.dart](../../../client/lib/features/home/widgets/space_cards.dart)）：主画布零表单堆叠、无硬边框；右上角无硬框 tonal 中转服务状态胶囊（`home_sync_status_capsule`）一键配置并校验 HTTP(S) + `/cadence` 路径；已绑定双人空间时卡片内呈现 `2:3` 封面缩略、`影视`/`漫画` 轻标、伴侣状态与进度条的一键续看/续读条；新建空间 / 邀请码加入 / 创建与加入放映厅（含 `HOST_ONLY` / `CO_CONTROL` 透传）全部收纳进自适应居中 `Dialog` 或可滚动 `ModalBottomSheet`（`SafeArea(top: false)` + `cadenceExtraBottomClearance`）。
- **扩展页**（[plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart) 与 [plugin_hub_controller.dart](../../../client/lib/features/plugins/plugin_hub_controller.dart)）：对标 Mihon Browse / Extensions，统一承载影视、漫画及后续听歌/小说扩展。顶部简洁分段 **`已安装扩展` | `探索与搜索`**（播放页弹窗打开时默认直达「探索与搜索」）：
  - **已安装扩展**：`全部 / 影视 / 漫画` 轻筛选 + 纯正无套框 Mihon 扩展行（左柔和圆角图标徽章 + 扩展名 + 更新圆点 + `影视`/`漫画` 轻标与版本号 + 右原生 `Switch` 与精简操作）；顶栏放置「检查更新」（带更新徽标）、「导入本地」与「添加订阅」，100% 维持核心优先对账、损坏清单保护与更新并发代次校验；
  - **探索与搜索**：无硬框圆角搜索胶囊，跨媒体聚合检索影视与漫画扩展（分别分组呈现结果并可直达影视剧集或 `ComicDetailPage`），局部扩展失败展示柔和无硬框 tonal 提示条（`部分扩展暂不可用`），不中断健康结果。
- **设置页**：纯正 Material 3 无硬框分组清单（主题色分组标题）：**外观**（主题模式 `SegmentedButton<ThemeMode>` + 书架网格密度 `SegmentedButton<CadenceGridDensity>`，与「发现」实时双向持久化同步）、**阅读与播放**（默认阅读方式 `条漫 / 单页 / 双页` 与房内切换双向实时同步 + 角落微页码开关）、**同看服务**（默认昵称与同步服务器地址点击弹窗编辑与校验）、**关于**。

| 模式 | 首页与播放/阅读交互目标 |
| --- | --- |
| 独看 | 「发现」页统一呈现「继续看 / 继续读」横滑条与自适应密度 `2:3` 海报网格，点海报进统一 Mihon 详情页或悬停一键续播/续读，播放/阅读态右上角保留「邀请一起看」，零网络门槛。 |
| 私密双人 | 「同看」页展示带封面与影视/漫画标识的一键续看/续读卡片，重连复用已保存设备身份，进度以服务端快照为准。播放/阅读态显示伴侣状态、`2/2` 锁房徽标、戳一戳与悄悄话/分镜气泡。 |
| 好友多人 | 「同看」页弹窗创建放映厅并选择「自由协同 / 房主控场」，播放/阅读态提供头像簇/页码轨、领读跟随与暂离一键追平/归队、切话留旧话独看及缓冲点名屏障。 |
