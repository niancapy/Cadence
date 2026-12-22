# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定色彩、字号、组件与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与组件落盘
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController` 与 `SyncSessionController`，默认以 `SessionMode.solo` 零网络门槛直达首页，不再写死单一 HLS 演示地址。
- **主题系统**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 实现 `ThemeExtension<CadenceTokens>`、`CadenceModePalette`（Solo 银雾白 / Private Duo 暖陶珊瑚 / Party Room 信号青）、`CadenceModeTheme`（320 ms `AnimatedTheme` + `Curves.easeOutExpo`）与 `CadenceTypography`（强制 `FontFeature.tabularFigures()` 与 `3+3` 房间码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。
- **首页入口与插件中心**：[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 按 Compact（`<600dp` 底部导航）、Medium（`600–839dp` 窄 Rail）、Expanded/Wide Cinema（`>=840dp` 侧边栏 + 62/38 双区）自适应布局，拆分为：
  - [solo_hero_section.dart](../../../client/lib/features/home/widgets/solo_hero_section.dart) 与 [solo_history_controller.dart](../../../client/lib/features/home/solo_history_controller.dart)：从 `LocalHistoryStore` 真实读取本地观看历史列表（剧名/集数/进度条/等宽时间戳/空历史态）并一键续播，内置 3 部公开测试片库（各集与备用线路均映射互不重复的公开可播流，逻辑 `ep_id` 不含 URL）与即时检索；
  - [plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart)：支持 HTTPS 仓库 `index.json` 订阅校验、已订阅仓库与插件状态展示、插件搜片、剧目详情/线路/选集直达 `WatchPage` 独看；
  - [space_cards.dart](../../../client/lib/features/home/widgets/space_cards.dart)：私密双人与好友多人卡片、未配置中转服柔化提示、创建房间后一键复制邀请码与锁房/满员/超时内联报错。创建多人放映厅时，首页将所选 `initialControlMode`（`HOST_ONLY` / `CO_CONTROL`）同时传给 `SpaceApiClient.createSpace` 和 `WatchPage`。若旧版中转服忽略建房参数，房主会话建立后通过 `ROOM_MODE` 对齐控场模式。中转服与昵称配置持久化并收纳在顶部状态胶囊弹窗中，不阻断单人流程。
- **三态观影页**：[WatchPage](../../../client/lib/features/watch_room/watch_page.dart) 在 `initState` 中一次性创建视频视图并通过 `AnimatedBuilder.child` 常驻挂载，确保 Solo ↔ Private Duo ↔ Party Room 热升级与热卸载、空房选片引导、HUD 显隐及手势交互全程不销毁重建播放器子树。所有播放和房间操作交给[客户端控制器](player-sync-client.md)，浮层拆分为：
  - [watch_top_hud.dart](../../../client/lib/features/watch_room/widgets/watch_top_hud.dart)：三模式顶部状态栏、伴侣微状态、`2/2` 锁房徽章与多人 8 色头像簇；
  - [watch_sync_overlays.dart](../../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart)：空房选片引导浮层（未选片时提示选择剧集或搜索片源，不回落硬编码影片）、智能缓冲点名屏障（`等待就绪 (x/y)` + `先开播`）、`HOST_ONLY` 本地暂离琥珀追平胶囊、右上字幕安全区轻弹幕、双人 `POKE` 涟漪层、克制影院手势指示器、横向拖动进度预览条、弱网重连微提示（Z4）、缺失插件 3 步自动对齐加载浮层与解析失败重试浮层（Z6）；
  - [watch_bottom_controls.dart](../../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart)：影院进度条、等宽时间戳、倍速/本地静音与双人/多人轻气泡输入条；
  - [episode_selector_sheet.dart](../../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart) 与 [hot_promote_sheet.dart](../../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart)：宽屏右侧 `360dp` / 窄屏底部抽屉，支持空房选片与插件搜片引导、已有媒体时高亮当前剧集与换线，以及「拉人同看」不断流热升级。

| 模式 | 首页与播放交互目标 |
| --- | --- |
| 独看 | 本地最近观看（`LocalHistoryStore`）与插件中心搜片/选集直达，播放时保留「拉人同看」与选集面板，无需先填写服务地址。 |
| 私密双人 | 首页按已配置中转服读取最近双人空间，未指定时读取本机最近记录。卡片显示片名、集数和进度，「上次看到这里·一键续播」使用已保存的设备身份重连，播放位置以服务端快照为准。配对码可复制，配对后显示 `2/2 永久锁房`、伴侣状态、`POKE` 涟漪（3s 节流）与轻气泡。 |
| 好友多人 | 头像簇（上限 5 枚 + `+N` 与成员弹窗）、署名轻弹幕（距底 ≥22% 避让字幕区）、控场和锁房开关、等待点名与先开播。暂离成员可一键追平。 |

触屏手势（单点显隐 HUD、左右双击 ±10s、横向拖动进度预览）与桌面 `Shortcuts`/`Actions`/`Focus`（`Space`/`←`/`→`/`↑`/`↓`/`[`/`]`/`F`/`M`/`P`/`R`/`U`/`E`/`Esc`，输入框聚焦时不抢占按键）均应能操作，核对窄屏和桌面布局。退出共看后视频继续播放。
