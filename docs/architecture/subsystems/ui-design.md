# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定简洁高级 Material 3 视觉体系、低饱和明暗中性色阶、渐进披露与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [漫画阅读与多模式共读规范](../../design/comic-ux.md)与[漫画离线交互原型](../../design/comic-preview.html)定义全端统一发现书架、漫画详情页与三模式阅读器 UI/UX。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与 Mihon 级 Material 3 Tonal 体系（v2）
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `CadenceThemeController`、`VideoPreferencesController`、`RoomPreferencesController`、`LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController(videoPreferences: ...)`、`LocalComicController`、`ComicHubController` 与 `SyncSessionController`，在 `MaterialApp` 中同时配置 `theme`（明亮）、`darkTheme`（暗黑）与 `themeMode`，默认以 `SessionMode.solo` 零网络门槛直达「发现」内容墙。
- **去硬框与纯正 Material 3 Tonal 层次**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 基于 `buildCadenceColorScheme`（低饱和深靛灰 `#3A4F7A` 种子与明暗中性层级 `surface` / `surfaceContainerLowest` / `Low` / `Default` / `High` / `Highest`）表达结构，去除卡片、搜索框、状态胶囊与提示横幅的冗余 `Border.all` 硬边框；提供 `CadenceGridDensity`（`紧凑 / 舒适 / 宽松`，持久化至 `cadence_grid_density_v1`）、无边框 tonal `CadenceHoverSurface`（桌面悬停轻抬升与柔阴影）、`CadenceHudSurface`（明暗双主题半透明毛玻璃感浮层胶囊色板与柔和描边/阴影）、`CadenceThemeController`（持久化 `ThemeMode` 至 `cadence_theme_mode_v1`）、`CadenceModePalette`、`CadenceModeTheme`、`ComicPaperTheme`（跟随主题 / 纯白 / 护眼米黄 / 纯黑）与 `CadenceTypography`（全数字强制 `FontFeature.tabularFigures()` 与 `3+3` 邀请码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。

## 全端原生自适应四视图骨架（跨媒体命名统一）
[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 按跨媒体心智统一四个一级视图为 **「发现」「房间」「扩展」「设置」**（彻底移除旧「同看」一级标签，全仓清除跨媒体语境下的「片源」偏视频文案）：
- **桌面宽屏（`>= 1160dp`）**：左侧精致可收展 `NavigationRail`（展开态 `204dp` 含品牌字标与折叠按钮 `home_rail_expand_btn`，收起态 `84dp`），**全局唯一的明暗切换控件（`home_theme_toggle_btn`）固定于侧栏底部 `trailing`**，四个内容页顶栏彻底零重复按钮；主内容画布最大宽 `1320dp`。
- **桌面中屏（`900..1159dp`）**：左侧紧凑 `84dp` `NavigationRail` + 底部固定明暗切换按钮。
- **移动紧凑横屏（宽 `>= 600dp` 且高 `< 500dp`，如 `844×390`）**：左侧紧凑 `72dp` `NavigationRail`（`SafeArea` 避让刘海与手势条），明暗切换按钮保留在活动页顶栏以保证零滚遮直达。
- **移动竖屏（`< 900dp`，如 `390×844` / `320×700`）**：底部 Material 3 `NavigationBar`（「发现」「房间」「扩展」「设置」），外层保持 `SafeArea(top: false, maintainBottomViewPadding: true)` 避让 Android 48dp 三键导航栏；活动页顶栏保留 `>= 48×48dp` 明暗切换按钮。

### 1.「发现」主屏 — 打开即干净海报墙
- **极简一行顶栏 + Mihon 内联展开搜索 + 显示与排序面板**：常态仅呈现标题「发现」+ 搜索按钮（`home_search_toggle_btn`）+ 排序菜单（`home_sort_btn`：最近阅读/观看 · 标题 · 最近更新）+ 网格显示选项面板（`home_display_options_btn`：切换 `紧凑 / 舒适 / 宽松` 网格密度与排序，与「设置 → 外观与显示」双向持久化同步）；点击搜索平滑展开内联输入框（`home_search_input`），`Esc` 与移动端 `PopScope` 系统返回收起并清空；在「收藏」视图下搜索严格限定本地过滤并同步作废影视与漫画异步外搜，绝不泄漏本地过滤词至「扩展」页。
- **极轻带图标 tonal 筛选胶囊行**（`home_discovery_filter_segmented`）：`全部` · `影视` · `漫画` · `收藏`，将首屏 80%+ 面积交还给封面墙。
- **紧凑横滑「继续看 / 继续读」条**：仅在存在本地历史时出现，复用 [MihonContinueCard](../../../client/lib/features/home/widgets/mihon_poster_card.dart)（`2:3` 缩略图 + 标题 + 等宽进度话/时间 + 2.5px 底部细进度线），严格由 [RecentActivityStore](../../../client/lib/features/home/recent_activity_store.dart) 维护跨媒体真实活动时间，区分主动重读/观看与后台失焦重复落盘。
- **影视 & 漫画统一 Mihon `2:3` 海报网格**：[mihon_poster_card.dart](../../../client/lib/features/home/widgets/mihon_poster_card.dart) 统一驱动 [SoloHeroSection](../../../client/lib/features/home/widgets/solo_hero_section.dart)、[ComicShelfSection](../../../client/lib/features/comic/widgets/comic_shelf_section.dart) 与 [ComicCoverCard](../../../client/lib/features/comic/widgets/comic_cover_art.dart)：
  - 首页在视口宽度不足 260dp 或高度不足 120dp 时延后布局，尺寸恢复后再构建。全部、影视、漫画和收藏共用 `mihonGridLayout`，移动竖屏 2–4 列、横屏 4–5 列、桌面宽屏按宽与舒适度自适应 4–8 列。列间距占满可用宽度时退为单列，卡片宽度下限为 0。
  - 纯净 `12px` 圆角 `2:3` 封面（零外框、封面外零按钮与杂乱文案），左上角轻 tonal 未读/剧集徽标（漫画严格按 `read_chapter_ids` 差集计算且归零隐藏，影视展示续播/集数；停用扩展自动隐藏或提供清晰恢复入口），仅混合视图右上角附极轻 `影视`/`漫画` 微标，底部自然渐暗 scrim 叠放 2 行标题；桌面悬停微抬升并淡现半透明快捷微钮（继续 / 一起看）。
  - **外部/小果视频搜索与收藏闭环**：首页外部影视搜索结果统一展示 `2:3` 封面缩略图与 [ExtensionMetaBadges](../../../client/lib/features/plugins/widgets/extension_meta_badges.dart)（语言 + `18+` 门控），点击经 `catalogRevision`/`visibilityRevision`/`isVisible` 异步双重复核后安全进入 `VideoDetailPage`（不再硬播首集）；外部/小果视频收藏仅持久化轻量逻辑快照（`cadence_external_video_favorites_v1`，按 `(repoUrl, pluginId, mediaId)` 隔离，严禁落盘 `coverHeaders`、`coverTransform`、流直链或签名查询参数），并在「发现 → 收藏」严格按安装/启用/可见态实时过滤（停用、卸载、退订或关闭 `showNsfw` 瞬间隐藏）。

### 2.「房间」主屏 — 已加入房间列表与渐进披露弹窗
[RoomsHubPage](../../../client/lib/features/rooms/rooms_hub_page.dart)、[RoomListCard](../../../client/lib/features/rooms/widgets/room_list_card.dart) 与 [room_modals.dart](../../../client/lib/features/rooms/widgets/room_modals.dart) 取代旧版双卡硬分区：
- **极简顶栏（零主页表单堆叠）**：标题「房间」+ **「创建房间」**与**「加入房间」**清晰入口 + 刷新按钮 + 无硬框 tonal 中转服务状态胶囊（`home_sync_status_capsule`，点击配置 HTTP(S) 与 `/cadence` 子路径）；窄屏（`< 680dp`）自动分两行避免 320dp 窄屏挤压。
- **已加入房间列表**：读取 `SpaceCredentialsStore.listSavedSpaces`，被动刷新保留最近活动顺序。连接弹窗与偏好存储共用地址校验，拒绝查询串、片段及无效的压缩 IPv6 地址，保存成功后才关闭，失败时保留输入并提示。进入与下拉刷新时调用 `SpaceApiClient.fetchRoomSummaries` 拉取在线人数、当前媒体、房间名/描述、房主与主持人状态并同步回写本地元数据；离线或旧服降级时优雅展示本地已保存列表与轻离线提示。
- **无硬框 Material 3 Tonal 房间卡片**：支持 `全部 / 情侣房 / 多人房` 轻筛选；清晰区分玫瑰粉 tonal **「情侣房」**（`2/2 已锁房` / `待配对`）与靛蓝 tonal **「多人房」**（`共同操作` / `主持人模式`、房主与当前主持人标识），展示房间名、简短描述、当前播放/阅读媒体与状态（含 `全员离线已暂停` 提示）及在线人数；点击卡片或「进入房间」一键 `reconnectSpace`（冷进房按路由挂载标志严防闪现旧独看视频，按快照媒体智能进 `WatchPage` 或 `ConnectedComicReader`）；更多菜单支持复制邀请码与二次确认退出/移出（调用 `leaveSpace` 并清理本地记录，情侣房提示不影响服务端双人锁房）。
- **渐进披露弹窗**（桌面居中 `AlertDialog`，移动/横屏安全滚动 `ModalBottomSheet`，严格 `SafeArea(top: false)` + `cadenceExtraBottomClearance`）：
  - `CreateRoomDialog`：顶部 `SegmentedButton` 清晰二选一 **「情侣房」** vs **「多人房」**，支持可选房间名与房间描述（多人房），选多人房时显式选择人数上限（`4/8/12/16`）与操作模式 **「共同操作」**（`CO_CONTROL`）/ **「主持人模式」**（`HOST_ONLY`）并一路透传至首个 `createSpace` REST 请求；
  - `JoinRoomDialog`：统一 6 位房间码输入（自动去空格转大写）与昵称一键加入。

### 3. 影视 & 漫画统一 Mihon 招牌详情页
[mihon_detail_components.dart](../../../client/lib/features/home/widgets/mihon_detail_components.dart) 抽离共享细节组件，驱动 [ComicDetailPage](../../../client/lib/features/comic/comic_detail_page.dart) 与 [VideoDetailPage](../../../client/lib/features/home/video_detail_page.dart) 达到 100% 一致体验：
- **轻虚化氛围头图**（`MihonAmbientBackdrop`）+ **4 项无框横排动作条**（`MihonDetailActionBar`：`收藏 / 在书架`、`继续 / 开始`、`一起看`、`来源`）+ **可折叠简介与无边框轻标签** + **清爽单列章节 / 剧集列表**（已读/已看自然降淡，桌面双栏 / 移动单列 + FAB，底部严格 `SafeArea(top: false)` + `cadenceExtraBottomClearance`）。
- **影视详情真实元数据与即时撤权**：`VideoDetailPage` 按真实 `MediaDetail` 条件展示年份、连载状态、标签、片长（缺省不展示假年份 `2026` 或 `00:00`），封面经 `PluginNetworkImage` 透传 `coverHeaders` 与 `coverTransform`（详情显式优先、同源继承、跨源清空），头部与来源抽屉统一展示 [ExtensionMetaBadges](../../../client/lib/features/plugins/widgets/extension_meta_badges.dart)；传入 `PluginHubController` 后在停用、卸载、退订或关闭 `showNsfw` 瞬间隐藏元信息并收敛当前页与来源抽屉，且在 `< 260×120` 预热视口延后渲染。

### 4. 房内情侣亲密互动、多人房主管理与双媒体沉浸 HUD
[duo_reaction_widgets.dart](../../../client/lib/features/rooms/widgets/duo_reaction_widgets.dart) 与 [party_room_sheets.dart](../../../client/lib/features/rooms/widgets/party_room_sheets.dart) 为视频 [WatchPage](../../../client/lib/features/watch_room/watch_page.dart) 与漫画 [ComicReaderPage](../../../client/lib/features/comic/comic_reader_page.dart) 提供统一房内交互能力，全程严守红线 1（不重建底层 `media_kit` `Video` 或漫画阅读画布）：
- **情侣房（`DUO_PRIVATE`）专属亲密互动**：在保留既有「戳一戳 POKE」与漫画分镜气泡基础上，顶栏新增克制的「心意」入口展开 `DuoReactionQuickBar`，支持一键发送 **比心 / 贴贴 / 催一下 / 笑哭** 与 ≤48 字 **悄悄话**（`DUO_REACTION`），快捷键严格避让输入框焦点；`DuoReactionOverlay` 订阅 `incomingDuoReactions`，开启 `duoIntimateEffectsEnabled` 时呈现轻盈半透明柔光飘浮提示（绝不遮挡字幕与核心分镜），关闭后用文字提示，戳一戳同步关闭波纹和触感。视频悄悄话输入聚焦、键盘弹出或高度紧凑时收起播放底栏，编辑面板在安全区内滚动。漫画悄悄话聚焦或键盘弹出时收起阅读底栏，编辑栏按剩余高度滚动并优先显示发送键，画布保持挂载。
- **多人房（`PARTY_ROOM`）房主设置与主持人移交**：
  - 成员列表清晰展示 **「房主」** 与 **「主持人」** 徽章（以及时间基准/领读辅助标）；
  - 房主（`canManageRoom`）可在桌面右侧 `340dp` 非阻塞抽屉 / 移动底部安全抽屉中随时修改 **房间名**、**房间描述**、切换 **「共同操作」↔「主持人模式」** 与开关锁房（提交 `updateRoomSettings`）；
  - 具备移交权限者（`canTransferPresenter`）可对其他在线成员一键「移交主持人」（`transferPresenter`），房主非当前主持人时顶部提供一键「收回主持人」；
  - 主持人模式下无控权成员（`!canControlRoom`）顶部流内显示「由 `<主持人昵称>` 主持中」柔和提示，保留本地暂离与一键归队；
  - `pauseReason == 'ALL_OFFLINE'` 时展示「所有成员离线已自动暂停，等待续播」轻提示，续播后自动消失。
- **沉浸阅读器（`ComicReaderPage`）与沉浸播放器（`WatchPage`）**：
  - **真实四端原生全屏与退出闭环**：`WatchPage` 注入可测 [PlayerFullscreenAdapter](../../../client/lib/core/player/player_fullscreen_adapter.dart)（默认基于 `media_kit_video` 原生通道的 `MediaKitFullscreenAdapter`，零新增依赖，严禁推新路由重建 `Video`）；底栏 `watch_fullscreen_btn`（图标/文案随全屏态同步切换）与 `F` 键真正进退系统全屏；桌面 `Esc` 按「输入失焦 → 关闭抽屉 → 关闭心意栏 → 退出全屏 → 唤出解锁钮」分层响应，通过 `ModalRoute` 注册 `PopEntry`，按钮和 F 发起进入时同步拦截返回，排队退出完成后才允许退页；页面 `dispose()` 或房内 `video → comic` 切入漫画时幂等自动退出全屏，绝不锁死桌面窗口或移动端横屏态。
  - **开源级播控手势与 5 档画幅（融合 Kazumi / PiliPlus）**：
    - **长按 2.0× 倍速快放**：播放中长按画面顶部居中展示 `LongPressSpeedPill`（`2.0× 倍速快放中`），独看与同看共用 `LocalPlayerController.setTemporarySpeed(2.0)` 保留基速，有控权的同看房同步临时倍速，松手/失权/暂停/销毁瞬时还原；多人房 `HOST_ONLY` 非控权成员禁发远端倍速并温和提示；
    - **三区双击与滑动/滚轮**：左 `1/3` 快退 `seekStepSeconds`、中 `1/3` 播/停、右 `1/3` 快进；横滑实时预览进度松手提交；右半屏竖滑与桌面视频区滚轮调音量、左半屏竖滑调零依赖影院亮度遮罩（`15%–100%`，黑膜上限 `0.72`），均配轻量进度胶囊反馈；
    - **5 档画面比例（零重建 `Video`）**：底栏 `watch_aspect_mode_btn` 支持 `适应 / 铺满 / 拉伸 / 16:9 / 4:3`（[VideoAspectMode](../../../client/lib/core/player/video_aspect_mode.dart)），采用外层固定 `Center -> SizedBox(computeViewportSize)` + `VideoState.update(fit:)` 规避 `VideoViewParameters.copyWith(aspectRatio: null)` 缺陷，全程不重建 `Video` 与 `Player`；
    - **锁屏防误触与 3.5s 智能 HUD**：左侧 `SafeArea` 内提供 `watch_lock_btn` / `watch_unlock_btn` 一键锁手势与控件；播放中无操作 **3.5s** 自动淡出 HUD（暂停、抽屉/心意栏/切换内容弹窗打开、文本聚焦或手势/长按期间自动暂停隐藏），桌面端 `MouseRegion.onHover` 移动鼠标平滑唤出。
  - **全端统一跨媒体内容切换器（视频 ↔ 漫画）与无断线路由互切**：[RoomMediaSwitcherSheet](../../../client/lib/features/rooms/widgets/room_media_switcher_sheet.dart) 以 `影视 | 漫画` 分段提供房内换剧/换漫画/跨媒体互切（`RoomMediaKind` 预留 `audio / novel` 扩展槽位），视频扩展搜索命中展示紧凑 [ExtensionMetaBadges](../../../client/lib/features/plugins/widgets/extension_meta_badges.dart)（严格受 `pluginHub.showNsfw` 与 `visibilityRevision` 门控），遵循房型与控场权限（无控权成员只读提示主持人，旧服不支持漫画时温和提示且绝不退房）；三处入口全贯通（`WatchPage` 顶栏 `watch_switch_content_btn`、`ComicReaderPage` 顶栏 `comic_switch_content_btn` 与空间抽屉、空房引导 `WatchEmptyMediaGuide` 的「选择影片 / 选择漫画」双按钮）；`HomeHubPage._pushWatchPage` 路由级懒持有并复注同一 `VideoController` 监听 `session.activeMediaKind`，实现 `video ↔ comic` 自动退全屏、静音挂起与音量恢复及轻提示，同类型 `video → video` 与 `comic → comic` 严格保持底层节点挂载不变（红线 1）；播放页统一使用「退出房间」「发起一起看」文案。
  - 房间路由托管切换器和提交，视频与漫画子页互换时仍可提交。路由暂存选中线路，房间确认的仓库、插件、媒体 ID 三者匹配后交给 `WatchPage` 选集和自动连播。同片切集复用线路，切换作品时清除旧线路。弹窗随控场权更新，扩展目录变更即清空命中与详情，书架缓存按启用清单展示。横屏键盘占用高度从面板扣除，净高不足时收起标题与分段栏。双击确认后执行分区播控，取消时丢弃候选，抽屉关闭后重启 HUD 计时。
  - `WatchPage` 真实接入 `VideoPreferencesController`（默认倍速、快进/快退步长 `5/10/15/30s`、按每次成功加载的播放周期去重并自动连播下一集、自动隐藏 HUD 开关、视频缓冲策略 `省流/均衡/流畅` 实时热更新与 `自动预解析下一集`）；进度条通过 `Slider.secondaryTrackValue` 展示真实已缓冲区间（`bufferedPosition`）；播放缓冲态在字幕安全区上方展示与 `PartyBarrierHud` 互斥的克制胶囊 `VideoBufferingIndicator`（显示缓冲进度 `%`，卡顿 `>= 5s` 展示原位一键「重试」调用 `retryCurrentStream` 且绝不重建 `Video`）；时长 `>= 60s` 且剩余 `<= 60s` 或进度 `>= 85%` 时自动调用同线路 `prefetchNextEpisode`，预解析就绪后呈现轻量可关闭连播胶囊 `WatchNextEpisodeReadyPill`，换集、跨媒体切换与 `dispose` 全路径清理 `clearPrefetch()`；`HotPromotePanel` 同步支持情侣房/多人房、房间名/描述与操作模式选择；`Stack` 中抽屉最外层 `Positioned` 保持稳定 `ValueKey('watch_active_drawer_slot_<kind>')` 不丢预填表单；`< 260×120` 预热视口下保持 `Video` 挂载不重建且延后渲染浮层；
  - `ComicReaderPage` 与 `ConnectedComicReader` 全部阅读偏好（阅读模式 / 翻页方向 / 画面适配 / 封面单页 / 纸色 / 角落页码微标 / 向后预加载页数 `2/4/6` / 自动预取下一话）统一经 `LocalComicController.setPreferences` 与设置页实时双向同步，并同步驱动 `reader.images.configure` 与 `reader.setNextChapterHint`（切话、关闭开关、跨媒体切换或退出阅读器即时清理）；每页消费 `reader.pageState(index)` 展示 Mihon 风格排队/确定字节进度环（`%`）/解码占位、150ms 柔显无闪烁过渡及脱敏错误一键 `retryPage` 卡片；条漫 `ListView.builder` 设 `cacheExtent = 1.2 × viewportHeight`；末页附近且 `nextChapterPrefetchState == ready` 时在安全区内展示受控场权门控的轻量「下一话已就绪」切换入口；`< 260×120` 预热视口下保持阅读画布挂载且零溢出。

### 5.「扩展」与 5 分类拆分「设置」
- **扩展与图源工作台（Mihon 级双段工作区）**（[plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart)、[plugin_hub_controller.dart](../../../client/lib/features/plugins/plugin_hub_controller.dart)、[source_preferences.dart](../../../client/lib/core/plugin/source_preferences.dart)、[global_search_controller.dart](../../../client/lib/features/plugins/global_search_controller.dart)、[sources_tab_view.dart](../../../client/lib/features/plugins/widgets/sources_tab_view.dart)、[extensions_tab_view.dart](../../../client/lib/features/plugins/widgets/extensions_tab_view.dart)、[extension_details_panel.dart](../../../client/lib/features/plugins/widgets/extension_details_panel.dart)、[global_search_page.dart](../../../client/lib/features/plugins/widgets/global_search_page.dart)、[language_filter_sheet.dart](../../../client/lib/features/plugins/widgets/language_filter_sheet.dart)、[extension_repos_sheet.dart](../../../client/lib/features/plugins/widgets/extension_repos_sheet.dart)、[guoapp_import_sheet.dart](../../../client/lib/features/plugins/widgets/guoapp_import_sheet.dart)、[extension_store_widgets.dart](../../../client/lib/features/plugins/widgets/extension_store_widgets.dart)、[extension_browse_page.dart](../../../client/lib/features/plugins/widgets/extension_browse_page.dart)）：
  - **Mihon 级清晰双段与独立顶栏入口**：在保留四顶层导航（`发现 / 房间 / 扩展 / 设置`）前提下，「扩展」工作台重构为 **`图源`**（日常浏览）与 **`扩展`**（带可用更新角标的安装与 1,243+ 目录管理）双段；顶栏一键直达 **「全局搜索」**、**「语言筛选」**、**「仓库管理」**、**「检查更新」**、**「导入本地」**（内置 `Cadence 脚本 | 小果影视源` 双段切换，默认保留 Cadence 表单）与 **「添加仓库」**（支持 Cadence Spec v1/v2 与小果 `format: 1` HTTPS 索引），全链路零「片源」「同看」历史文案；`< 260×120` 预热视口下整页延后渲染，恢复后完整可用。
  - **双端分栏与快捷键规范**：
    - **桌面宽屏（`>= 840dp` 且高 `>= 500dp`）**：采用无阻塞 Master-Detail 双栏（左侧图源/扩展工作区，右侧 `360–400dp` `ExtensionDetailsPanel` 详情与快捷管理栏），支持鼠标悬停快捷操作与安全键盘快捷键（`/` 与 `Ctrl+K` / `Cmd+K` 在「图源」段直开全局搜索、在「扩展」段聚焦本地筛选框，`Esc` 分层依次清空筛选词 → 失焦 → 收起右侧详情栏；在输入框焦点或弹窗/子路由激活时严格不误触、绝不误关外层路由）；
    - **移动端与紧凑横屏（`< 840dp` 或高 `< 500dp`）**：单列流式布局，点选详情推入 `ExtensionDetailsPage`，底部列表与抽屉严格预留 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 避让 Android 48dp 三键导航栏。
  - **图源页（`SourcesTabView`）**：基于持久化 [SourcePreferencesController](../../../client/lib/core/plugin/source_preferences.dart)（置顶、最近使用与 30+ BCP-47 语种多选筛选均按 `(repoUrl, pluginId)` 作用域隔离），虚拟化分区展示 **`最近使用` → `已置顶` → `按语言分组`**（中文优先）；点击主行进热门（仅支持搜索的视频/漫画源通过 `onBrowseSearch` 直达单源搜索态）、右侧快捷「最新」直达最新流、支持一键置顶与长按/更多菜单（置顶/详情/清除单源缓存/停用）；筛选栏提供会话级「显示 18+」开关（`sources_show_nsfw_toggle`）与开启态 `ExtensionNsfwFilter`（`全部 / 常规 / 仅 18+`）。
  - **1,243+ 虚拟化扩展页（`ExtensionsTabView`）与扩展详情（`ExtensionDetailsPanel` / `ExtensionDetailsPage`）**：单一扁平化 `SliverList.builder` + 预计算分组缓存 + 200ms 筛选防抖，分区展示 **`可更新`（支持「全部更新」与逐项进度/失败自动回滚不阻塞其余）→ `已安装` → `按语言分组可安装目录`**；订阅 Spec v2 / 小果仓库保持 0 脚本下载与按需 `SHA-256` 验签，所有图标与封面统一走 [PluginNetworkImage](../../../client/lib/features/plugins/widgets/plugin_network_image.dart)；扩展详情展示元数据、SHA-256 复制、能力标、小果引擎标与只读声明域名白名单、所有已启用源统一开放「源内搜索」（`extension_details_browse_search_btn`，对未声明搜索能力的小果源显示明确提示）、启停/置顶/安装/更新/卸载、单源清除缓存（同步清理 [ComicImagePreloader.clearSourceCache](../../../client/lib/core/comic/comic_image_preloader.dart) 与小果 `guoapp.state:*` / `guoapp.dynhosts:*`）与脱敏诊断摘要。
  - **统一 Mihon 语言与 `18+` 徽标体系（[ExtensionMetaBadges](../../../client/lib/features/plugins/widgets/extension_meta_badges.dart)）**：全仓以 `ExtensionLanguageCatalog.mihonBadgeLabel` 为语言显示唯一真源（`中文 / 简中 / 繁中 / 日本語 / English / 한국어 / 多语言` 及 30+ 中文语种名，绝不裸露 BCP-47 原始串，且不再隐藏 v1/`all` 源语言标），成人标统一为 Material 3 `errorContainer` / `onErrorContainer` 的高辨识度 **`18+`** 胶囊（带 `showNsfw` 双重门控，仅导入预览允许 `allowAdultPreview: true`），覆盖图源页（含长按菜单头）、扩展页、扩展详情、全局跨源搜索源头、单源浏览顶栏、语言筛选单源行、小果导入预览卡、首页外部搜索命中、视频详情页（头部与来源抽屉）与房内媒体切换器共 10 处展示位。
  - **独立全局跨源搜索（`GlobalSearchPage`）、仓库管理（`ExtensionReposSheet`）与小果直导面板（`GuoappImportPanel`）**：[GlobalSearchController](../../../client/lib/features/plugins/global_search_controller.dart) 以固定并发上限 `4` 与逐源 `CancelToken` 并行检索已安装启用漫画/影视源，按源呈现横向 `MihonPosterCard` 轮播、顶部线性进度条、范围筛选（`全部已启用 / 仅置顶 / 仅有结果 / 媒体 / 语言`）、脱敏单源报错与原位重试，点击源头携带 `initialQuery` 跳转单源搜索浏览页；仓库管理独立展示 `RepoMetadata` 名称/域名/小果源微标/可见扩展数/已装数/同步状态，并提供「导入小果影视源」直达入口（`showGuoappImportSheet`，支持 HTTPS `.zip` 链接、粘贴 `manifest.json + main.js` 与桌面本机 `.zip` 路径，先展示声明域名、动态域名警示与 NSFW 拦截安全预览再二次确认导入）、新增 HTTPS 仓库、单仓与全仓刷新、复制地址与二次确认删除撤权。
  - **成人源硬隔离与 3 处会话级 `显示 18+` 实时同步**：`showNsfw` 每次启动默认关闭（绝不持久化开启），图源页（`sources_show_nsfw_toggle`）、扩展页（`store_show_nsfw_toggle`）与设置页（`settings_show_nsfw_switch`）三处开关实时同步至唯一真源 `PluginHubController.showNsfw`；开启时图源/扩展页呈现受控 `ExtensionNsfwFilter`（`全部 / 常规 / 仅 18+`）；关闭瞬间递增 `catalogRevision` 与 `visibilityRevision`，同步取消在途全局搜索/浏览/批量更新 `CancelToken`，从图源页、最近使用、已置顶、扩展目录与计数分母、可更新与全部更新队列、全局搜索、语言筛选计数、右侧详情面板、视频详情页、房内切换器及外部影视收藏全部即时清空隐藏并停播。
  - **单源浏览页（`ExtensionBrowsePage`）**：支持 **`热门` / `最新` / `搜索`** 三段切换与顶栏可展开源内搜索（承接全局搜索 `initialQuery` 及仅搜索源直达），AppBar 紧凑呈现 `ExtensionMetaBadges`，进入即记录 `lastUsedSource`，按已安装版本与摘要更新卡片、透传 `CancelToken` 与同源 `coverHeaders`/`coverTransform`，并在 `< 260×120` 预热视口下延后构建整页 `Scaffold`。
- **5 分类拆分设置页**（[settings_hub_page.dart](../../../client/lib/features/settings/settings_hub_page.dart)）：彻底废弃旧混排「阅读与播放」区块，拆分为 5 个独立专注分组（桌面 `>= 900dp` 左 `248dp` 分类列表 + 右专注详情区；移动 `< 900dp` 清爽 5 项入口列表推入二级子页，底部严格避让 48dp 三键导航栏）：
  1. **外观与显示**：主题模式（跟随系统 / 明亮 / 暗黑）、发现页网格密度（紧凑 / 舒适 / 宽松，与发现页实时双向同步）、独立「内容与扩展」卡片内的会话级 **「显示 18+ 成人扩展（NSFW）」** 开关（`settings_show_nsfw_switch`，绝不持久化）；
  2. **视频播放设置**（`VideoPreferencesController` 独立持久化）：默认播放倍速（`0.5x–2.0x`）、快进/快退步长（`5s/10s/15s/30s`）、自动连播下一集开关、独看自动续播开关、播放中自动隐藏控制栏开关、视频缓冲策略（`省流 / 均衡 / 流畅`，热更新 `LocalPlayerController` 内存缓冲参数）、自动预解析下一集开关、恢复默认；
  3. **漫画阅读设置**（`LocalComicController.settings` 独立持久化并双向实时同步）：默认阅读模式（条漫 / 单页 / 双页）、翻页方向（从左到右 / 从右到左）、画面适配（适宽 / 适高 / 完整 / 原图）、阅读背景纸色（跟随主题 / 纯白 / 护眼米黄 / 纯黑）、双页封面单页偏移开关、显示角落页码微标开关、向后预加载页数（`2 页 / 4 页 / 6 页`）、自动预取下一话开关、恢复默认；
  4. **房间与连接**（`RoomPreferencesController` 独立持久化）：中转服务器地址（HTTP(S) + `/cadence` 校验）、默认昵称、情侣房亲密互动动效开关；
  5. **关于与数据**：应用版本与设备标识、本地记录概览、二次确认清空本地已保存房间列表、开源致谢。

| 模式 | 首页与播放/阅读交互目标 |
| --- | --- |
| 独看 | 「发现」页统一呈现「继续看 / 继续读」横滑条与自适应密度 `2:3` 海报网格，点海报进统一 Mihon 详情页或悬停一键续播/续读，播放/阅读态右上角保留「邀请一起看」，零网络门槛。 |
| 情侣房 | 「房间」页列表呈现带玫瑰粉 tonal 徽标与当前媒体/在线状态的情侣房卡片，点击一键 `reconnectSpace` 续看/续读；房内展示伴侣状态、`2/2` 锁房徽标、戳一戳、心意反应/悄悄话与漫画分镜气泡。 |
| 多人房 | 「房间」页弹窗创建多人房（支持名称、描述与「共同操作 / 主持人模式」透传）；房内提供成员与主持人面板（房主/主持人徽章、移交与收回主持人、房主编辑房间设置）、全员离线暂停提示、暂离一键追平/归队及缓冲点名屏障。 |
