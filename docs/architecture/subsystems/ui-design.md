# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定 Flutter 经典默认 Material 3 视觉体系、明暗双主题切换与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与组件落盘
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `CadenceThemeController`、`LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController` 与 `SyncSessionController`，在 `MaterialApp` 中同时配置 `theme`（明亮）、`darkTheme`（暗黑）与 `themeMode`，默认以 `SessionMode.solo` 零网络门槛直达首页。
- **经典 Material 3 主题与明暗切换**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 基于 `ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo, brightness: ...))` 构建明亮与暗黑两套原生主题；提供 `CadenceThemeController`（持久化 `ThemeMode` 至 `SharedPreferences` 的 `cadence_theme_mode_v1`，支持构造注入单测与 `system → dark → light → system` 一键循环切换）；保留 `ThemeExtension<CadenceTokens>` 与 `CadenceModePalette`（全部色彩直接派生自当前 `ColorScheme` 的 `primary` / `tertiary` / `secondary` 与 `surface` 语义角色）、`CadenceModeTheme`（自动继承当前明暗亮度并在三模式切换时平滑插值）与 `CadenceTypography`（强制 `FontFeature.tabularFigures()` 与 `3+3` 房间码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。
- **首页入口与插件中心**：[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 采用原生 Material 3 `AppBar`（应用标题、插件源入口、同步状态 `ActionChip` 与右上角明暗主题切换图标按钮 `home_theme_toggle_btn`）+ Compact（`<600dp` `NavigationBar`）/ 桌面与中屏（`>=600dp` `NavigationRail`，`>=1120dp` 自动展开）骨架，设置页内置 `SegmentedButton<ThemeMode>` 直接切换跟随系统/明亮/暗黑。首页内容拆分为：
  - [solo_hero_section.dart](../../../client/lib/features/home/widgets/solo_hero_section.dart) 与 [solo_history_controller.dart](../../../client/lib/features/home/solo_history_controller.dart)：原生 Material 3 `Card.filled` 主续播卡、从 `LocalHistoryStore` 真实读取本地观看历史列表（剧名/集数/进度条/等宽时间戳/空历史态）并一键续播，内置 3 部公开测试片库（11 路去重 HTTP 200 可播流，逻辑 `ep_id` 不含 URL，宽屏三列/窄屏横滑清爽卡片）与即时检索；
  - [plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart)：原生 Material 3 `Dialog` / `ModalBottomSheet`（带拖拽把手），支持 HTTPS 仓库 `index.json` 订阅校验、已订阅仓库与插件状态展示、插件搜片、剧目详情/线路/选集直达 `WatchPage` 独看；
  - [space_cards.dart](../../../client/lib/features/home/widgets/space_cards.dart)：使用 `Card.outlined` / `Card.filled` 承载私密双人与好友多人卡片、未配置中转服提示、创建房间后一键复制邀请码与锁房/满员/超时内联报错。创建多人放映厅对话框采用原生 `ChoiceChip` 与 `SegmentedButton<String>` 选择 `HOST_ONLY` / `CO_CONTROL`，并将所选 `initialControlMode` 同时传给 `SpaceApiClient.createSpace` 和 `WatchPage`；若旧版中转服忽略建房参数，房主会话建立后通过 `ROOM_MODE` 对齐控场模式。
- **三态观影页**：[WatchPage](../../../client/lib/features/watch_room/watch_page.dart) 在 `initState` 中一次性创建视频视图并通过 `AnimatedBuilder.child` 常驻挂载，确保 Solo ↔ Private Duo ↔ Party Room 热升级与热卸载、明暗主题切换、空房选片引导、HUD 显隐及手势交互全程不销毁重建播放器子树。视频画布始终保持纯黑背景，浮层拆分为：
  - [watch_top_hud.dart](../../../client/lib/features/watch_room/widgets/watch_top_hud.dart) 与 [watch_bottom_controls.dart](../../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart)：上下简洁半透明黑渐层 + 清晰白色原生 Material 图标、标准白色 `Slider`、等宽时间戳、倍速菜单与双人/多人轻气泡输入条（明暗双主题下均保持视频控条清晰可读）；
  - [watch_sync_overlays.dart](../../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart)：视频上的半透明点名屏障（`等待就绪 (x/y)` + `先开播`）、`HOST_ONLY` 暂离追平胶囊、右上字幕安全区轻弹幕、双人 `POKE` 涟漪层、手势指示器、拖动预览条与弱网重连微提示；空房选片引导（`WatchEmptyMediaGuide`）、成员列表（`PartyMembersDialog`）、缺失插件 3 步对齐加载卡与解析失败重试卡均使用原生 Material 3 `Card` / `AlertDialog` 自动适配明暗主题；
  - [episode_selector_sheet.dart](../../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart) 与 [hot_promote_sheet.dart](../../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart)：原生 Material 3 表面容器（宽屏右侧 `360dp` / 窄屏底部圆角面板），支持空房选片与插件搜片引导、当前剧集高亮与换线，以及「拉人同看」不断流热升级。

| 模式 | 首页与播放交互目标 |
| --- | --- |
| 独看 | 本地最近观看（`LocalHistoryStore`）与插件中心搜片/选集直达，播放时保留「拉人同看」与选集面板，无需先填写服务地址。 |
| 私密双人 | 首页按已配置中转服读取最近双人空间，未指定时读取本机最近记录。卡片显示片名、集数和进度，「上次看到这里·一键续播」使用已保存的设备身份重连，播放位置以服务端快照为准。配对码可复制，配对后显示 `2/2 永久锁房`、伴侣状态、`POKE` 涟漪（3s 节流）与轻气泡。 |
| 好友多人 | 头像簇（上限 5 枚 + `+N` 与成员弹窗）、署名轻弹幕（距底 ≥22% 避让字幕区）、控场和锁房开关、等待点名与先开播。暂离成员可一键追平。 |

触屏手势（单点显隐 HUD、左右双击 ±10s、横向拖动进度预览）与桌面 `Shortcuts`/`Actions`/`Focus`（`Space`/`←`/`→`/`↑`/`↓`/`[`/`]`/`F`/`M`/`P`/`R`/`U`/`E`/`Esc`，输入框聚焦时不抢占按键）均应能操作，核对窄屏和桌面布局。退出共看后视频继续播放。
