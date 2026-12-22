# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定简洁高级 Material 3 视觉体系、低饱和明暗中性色阶、渐进披露与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [漫画阅读与多模式共读规范](../../design/comic-ux.md)与[漫画离线交互原型](../../design/comic-preview.html)定义全端统一发现书架、漫画详情页与三模式阅读器 UI/UX。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与 Mihon 级 Material 3 层次落盘
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `CadenceThemeController`、`LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController` 与 `SyncSessionController`，在 `MaterialApp` 中同时配置 `theme`（明亮）、`darkTheme`（暗黑）与 `themeMode`，默认以 `SessionMode.solo` 零网络门槛直达「发现」内容墙。
- **纯正 Material 3 Tonal 层次与通透浮层**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 基于 `buildCadenceColorScheme`（低饱和深靛灰 `#3A4F7A` 种子与明暗中性层级 `surface` / `surfaceContainerLowest` / `Low` / `Default` / `High` / `Highest`）表达结构，砍掉卡片、输入框与芯片的冗余硬边框；提供无边框 tonal `CadenceHoverSurface`（桌面悬停轻抬升与柔阴影）、`CadenceHudSurface`（明暗双主题半透明毛玻璃感浮层胶囊色板与柔和描边/阴影）、`CadenceThemeController`（持久化 `ThemeMode` 至 `cadence_theme_mode_v1`）、`CadenceModePalette`、`CadenceModeTheme`、`ComicPaperTheme`（跟随主题 / 纯白 / 护眼米黄 / 纯黑）与 `CadenceTypography`（全数字强制 `FontFeature.tabularFigures()` 与 `3+3` 邀请码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。

## 四视图 Mihon 级清爽骨架（全平台原生自适应）
[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 在桌面宽屏（`>= 900dp`）采用左侧极简 `NavigationRail`（`84dp`）+ 宽敞自适应内容画布（最大宽 `1320dp`），在移动端紧凑横屏（宽 `>= 600dp` 且高 `< 500dp`，如 `844×390`）切换为左侧紧凑 `NavigationRail`（`72dp` + `SafeArea` 避让刘海与手势条），在窄屏竖屏（`< 900dp`，如 `390×844`）采用底部 `NavigationBar`，保持「发现」「同看」「片源」「设置」四个一级视图：

### 1.「发现」主屏 — 打开即内容墙
- **极简一行顶栏 + Mihon 式可展开内联搜索栏**：常态仅呈现标题「发现」+ 搜索按钮（`home_search_toggle_btn`）+ 排序菜单（`home_sort_btn`：最近阅读/观看 · 标题 · 最近更新）+ 明暗切换按钮（`home_theme_toggle_btn`，热区 `≥ 48×48dp`）；点击搜索即在顶栏平滑展开内联输入框（`home_search_input`），实时聚合过滤影视与漫画，`Esc` 或返回键（`home_search_close_btn`）收起并清空。
- **极轻筛选胶囊行**（`home_discovery_filter_segmented`）：顶栏下方仅留一行紧凑 tonal 筛选胶囊 `全部` · `影视` · `漫画` · `收藏`，将首屏 80%+ 面积交还给封面墙。
- **紧凑横滑「继续看 / 继续读」条**：仅在存在本地历史时出现，复用 [MihonContinueCard](../../../client/lib/features/home/widgets/mihon_poster_card.dart)（`2:3` 缩略图 + 标题 + 等宽进度话/时间 + 2.5px 底部细进度线），一键直达上次位置。
- **影视 & 漫画统一 Mihon `2:3` 海报网格**：[mihon_poster_card.dart](../../../client/lib/features/home/widgets/mihon_poster_card.dart) 统一驱动 [SoloHeroSection](../../../client/lib/features/home/widgets/solo_hero_section.dart)、[ComicShelfSection](../../../client/lib/features/comic/widgets/comic_shelf_section.dart) 与 [ComicCoverCard](../../../client/lib/features/comic/widgets/comic_cover_art.dart)：
  - 响应式列数（`mihonGridColumnCount`）：移动竖屏 3 列、平板/横屏 4–5 列、桌面宽屏按宽自适应 4–7 列；
  - 纯净 `12px` 圆角 `2:3` 封面（零外框、封面外零按钮与杂乱文案），左上角轻 tonal 未读/剧集徽标（漫画严格按 `read_chapter_ids` 差集计算且归零隐藏，影视展示续播/集数），仅在「全部」混合视图右上角附极轻 `影视`/`漫画` 微标，底部自然渐暗 scrim 叠放 2 行书名/片名；
  - 桌面悬停微抬升并淡现半透明快捷微钮（继续 / 一起看），常态保持 100% 干净。

### 2. 影视 & 漫画统一 Mihon 招牌详情页
[mihon_detail_components.dart](../../../client/lib/features/home/widgets/mihon_detail_components.dart) 抽离共享细节组件，驱动 [ComicDetailPage](../../../client/lib/features/comic/comic_detail_page.dart) 与 [VideoDetailPage](../../../client/lib/features/home/video_detail_page.dart) 达到 100% 一致体验：
- **轻虚化氛围头图**（`MihonAmbientBackdrop`）：低不透明度柔和渐变融入 `surface` + `2:3` 封面 + 标题 / 作者或年份 / 来源 / 状态；
- **Mihon 标志性 4 项无框横排动作条**（`MihonDetailActionBar`）：图标在上 + 精简短字在下（`收藏 / 在书架`、`继续 / 开始`、`一起看`、`来源`）；
- **可折叠简介与无边框轻标签**（`MihonCollapsibleSynopsis` 默认 3 行点击平滑展开、`MihonTagWrap`）；
- **清爽单列章节 / 剧集列表**（`MihonListRow`）：列表头含 `共 N 话/集` + `全部 / 未读(未看)` 快捷胶囊（`MihonInlineFilterPills`）+ `正序 / 倒序` 切换；无硬边框单列行高 `≥ 58dp`，**已读章节/已看剧集自然降不透明度**，当前续读/续播项以 `primaryContainer` 轻底与播放圆标高亮，`updated_at_ms` 缺省或非法时优雅隐藏；
- **全端自适应**：桌面宽屏（`>= 900dp`）采用左固定 `356dp` 信息动作栏 + 右独立滚动单列列表；移动端（`< 900dp`）采用单列垂直流 + 右下角 `ExtendedFloatingActionButton`，底部按钮与同看弹窗均包裹 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 严格避让 Android 48dp 三键导航栏。

### 3. 沉浸阅读器（`ComicReaderPage`）与沉浸播放器（`WatchPage`）统一悬浮胶囊 HUD
- **漫画沉浸阅读器**（[comic_reader_page.dart](../../../client/lib/features/comic/comic_reader_page.dart)、[comic_reader_hud.dart](../../../client/lib/features/comic/widgets/comic_reader_hud.dart)、[comic_pin_bubble_layer.dart](../../../client/lib/features/comic/widgets/comic_pin_bubble_layer.dart)）：
  - 支持**条漫纵向滚动**、**单页翻页（LTR/RTL）**与**桌面宽屏双页对开（含封面单页偏移）**，保留全部桌面快捷键（`←/→/A/D/↑/↓/J/K/Space/F/C/B/P/Esc`，输入框聚焦时不抢占）与移动手势（条漫中心点按显隐 HUD、分页边缘翻页）；
  - **严守红线 1**：阅读画布在 `initState` 中一次性创建并常驻固定 `Stack` 槽位，单人 / 私密双人 / 好友多人热升降级、明暗主题切换、右侧非阻塞抽屉开关全程不重建画布；完整保留 Wave 5 缩放/补齐尺寸重排防回环、小步滚动透传、换话「留在旧话独看」热降级恢复原页原比例、多人 `FREE_READ` 独立归队与返回原页、窄屏单页按实际可见页标读及草稿生命周期绑定；
  - **悬浮胶囊 HUD 与分组抽屉**：HUD 收起时 100% 通透仅可选角落微页码；顶部半透明轻顶栏与重连/戳一戳/全员切话通知统一收口在顶部 `SafeArea` 纵向 `Column`（零重叠）；底部升级为 **Mihon 悬浮圆角胶囊操作坞**（上一话 + 带实时浮标页码滑块 + 下一话，下方 `目录 / 阅读模式 / 设置 / 一起看` 精简图标行），严格 `SafeArea(top: false)` + `cadenceExtraBottomClearance`；桌面端采用右侧 **`340dp` 非阻塞侧抽屉**、移动端采用带拖柄圆角 `ModalBottomSheet`，阅读设置分为 **`阅读` · `画面` · `同看`** 三组；分镜气泡与多人头像页码轨统一为半透明毛玻璃感 tonal 材质（默认半透明展开，点击折圆点，原始 `[0.0, 1.0]` 坐标不改写，渲染层自动边缘翻转）。
- **影视沉浸播放器**（[watch_page.dart](../../../client/lib/features/watch_room/watch_page.dart)、[watch_top_hud.dart](../../../client/lib/features/watch_room/widgets/watch_top_hud.dart)、[watch_bottom_controls.dart](../../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart)、[watch_sync_overlays.dart](../../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart)、[episode_selector_sheet.dart](../../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart)、[hot_promote_sheet.dart](../../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart)）：
  - 纯黑画布与红线 1 常驻 `Video` 子树不变；底部升级为同频悬浮半透明暗色胶囊操作坞（悬停增高进度条、播放/快进快退、等宽时间戳、倍速胶囊、静音、全屏与同看气泡输入），全量 `≥ 48×48dp` 触控热区；顶部 `SafeArea` 纵向流与底部 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 严防窄屏重叠与三键导航栏遮挡；宽屏右侧非阻塞选集/热升级抽屉统一为 `300–340dp` 无硬边框 tonal 风格。

### 4.「同看」「片源」「设置」同频 Mihon 级清爽质感
- **同看页**（[space_cards.dart](../../../client/lib/features/home/widgets/space_cards.dart)）：主画布零表单堆叠，去除硬边框噪音；已绑定双人空间时在卡片内呈现带 `2:3` 封面缩略、`影视`/`漫画` 轻标、伴侣状态与进度条的一键续看条；新建空间/输入邀请码/创建与加入放映厅全部收纳进自适应 Material 3 居中 `Dialog`（宽高充裕）或可滚动 `ModalBottomSheet`（窄屏/横屏，`SafeArea(top: false)` + `cadenceExtraBottomClearance`），保留 `PartyCreateDialog` `initialControlMode` 透传与右上角服务器状态胶囊（`home_sync_status_capsule`）。
- **片源页**（[plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart) 与 [plugin_hub_controller.dart](../../../client/lib/features/plugins/plugin_hub_controller.dart)）：借鉴 Mihon Browse / Extensions，顶部简洁分段 **`已安装片源` | `聚合搜索`**（从播放页弹窗打开时默认直达「聚合搜索」）；「已安装片源」支持 `全部 / 影视 / 漫画` 轻筛选，采用无套框 Mihon 扩展行（左圆角图标徽章 + 名称 + `影视`/`漫画` 轻标与版本号 + 更新圆点 + 右原生 `Switch` 与精简操作），顶栏保留「检查更新」（带更新徽标）、「导入本地」与「添加订阅」入口，完整维持核心优先对账、损坏清单保护与部分源失败降级条。
- **设置页**：纯正 Material 3 分组清单（无硬边框，主题色分组标题）：**外观**（主题模式 `SegmentedButton<ThemeMode>`）、**阅读与播放**（默认阅读方式 `条漫 / 单页 / 双页` 与角落微页码开关，持久化至 `SharedPreferences`）、**同看服务**（默认昵称与同步服务器地址点击弹窗编辑）、**关于**。

| 模式 | 首页与播放/阅读交互目标 |
| --- | --- |
| 独看 | 「发现」页统一呈现「继续看 / 继续读」横滑条与 `2:3` 海报网格，点海报进统一 Mihon 详情页或悬停一键续播/续读，播放/阅读态右上角保留「邀请一起看」，零网络门槛。 |
| 私密双人 | 「同看」页展示带封面与影视/漫画标识的一键续看卡片，重连复用已保存设备身份，进度以服务端快照为准。播放/阅读态显示伴侣状态、`2/2` 锁房徽标、戳一戳与悄悄话/分镜气泡。 |
| 好友多人 | 「同看」页弹窗创建放映厅并选择「自由协同 / 房主控场」，播放/阅读态提供头像簇/页码轨、领读跟随与暂离一键追平/归队、切话留旧话独看及缓冲点名屏障。 |
