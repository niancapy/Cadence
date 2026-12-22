# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定简洁高级 Material 3 视觉体系、低饱和明暗中性色阶、渐进披露与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 主题层与组件落盘
- **应用入口与数据流**：[main.dart](../../../client/lib/main.dart) 挂载 `CadenceThemeController`、`LocalHistoryStore`、`PluginRepositoryService`、[PluginHubController](../../../client/lib/features/plugins/plugin_hub_controller.dart)、`LocalPlayerController` 与 `SyncSessionController`，在 `MaterialApp` 中同时配置 `theme`（明亮）、`darkTheme`（暗黑）与 `themeMode`，默认以 `SessionMode.solo` 零网络门槛直达「观影」视图。
- **简洁高级 Material 3 主题与明暗切换**：[cadence_theme.dart](../../../client/lib/theme/cadence_theme.dart) 基于 `buildCadenceColorScheme`（低饱和深靛灰 `#3A4F7A` 种子并精调明亮 `#F8F9FB/#FFFFFF`、暗黑 `#0F1115/#171A21/#1E222B` 纯净中性层级）构建明亮与暗黑两套原生主题；统一圆角体系（小件 `10px`、卡片 `16px`、弹窗/抽屉 `20px`）与 `220ms Curves.easeOutCubic` 过渡；提供 `CadenceHoverSurface` 实现桌面端细腻悬停高亮/轻缩放反馈、`CadenceThemeController`（持久化 `ThemeMode` 至 `SharedPreferences` 的 `cadence_theme_mode_v1`）、`CadenceModePalette`、`CadenceModeTheme` 与 `CadenceTypography`（强制 `FontFeature.tabularFigures()` 与 `3+3` 邀请码分组）。[material_compat.dart](../../../client/lib/theme/material_compat.dart) 集中承载 Flutter 3.47+ `material.dart` 兼容导出。
- **四视图渐进披露主壳**：[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 在桌面宽屏（`>= 900dp`）采用左侧极简 `NavigationRail`（`84dp`）+ 居中 `1080dp` 宽敞留白主画布（`36dp` 页边距），在移动端紧凑横屏（宽 `>= 600dp` 且高 `< 500dp`，如 `844×390`）自动切换为左侧紧凑 `NavigationRail`（`72dp`，释放垂直高度并配合 `SafeArea` 避让左右刘海与底部手势条），在窄屏竖屏（`< 900dp`，如 `390×844`）自动切换为清爽 `NavigationBar`，划分为「观影」「同看」「片源」「设置」四个一级视图：
  - **观影页**（[solo_hero_section.dart](../../../client/lib/features/home/widgets/solo_hero_section.dart) 与 [solo_history_controller.dart](../../../client/lib/features/home/solo_history_controller.dart)）：顶栏仅保留标题、居中胶囊搜索栏与明暗主题切换图标按钮（`home_theme_toggle_btn`，热区 `≥ 48×48dp`）；「继续观看」仅在存在真实 `LocalHistoryStore` 历史时渲染干净的 16:9 续播卡（底边 3px 细进度条 + 等宽时间戳），无历史时完全隐藏；「精选片库」以 16:9 极简渐变封面网格展示 3 部公开测试片库（11 路去重 HTTP 200 可播流，逻辑 `ep_id` 不含 URL），每卡仅展示 1 行剧名与 1 行集数/线路数，点击直接开播。首页搜索联动 `PluginHubController.searchEnabled` 并仅在 `catalogRevision` 变化时重搜（杜绝搜索回调触发重搜循环），自动尊重各片源启停开关；若部分片源异常而其余片源正常，仅在顶部展示可关闭的 `PartialSearchFailureBanner`（「部分片源暂不可用」+「重试」）；若全源失败或拉取片目详情异常，均在当前页清晰展示错误提示与重试入口，绝不吞错或静默跳转。
  - **同看页**（[space_cards.dart](../../../client/lib/features/home/widgets/space_cards.dart)）：主画布彻底移除内联表单堆叠，呈现「私密双人空间」与「好友放映厅」两张等宽留白大卡；已绑定双人空间时展示单条「继续上次观看」快捷条；点击「创建空间」「输入邀请码」「创建放映厅」「加入放映厅」均通过自适应 Material 3 居中 `Dialog`（宽高同时充裕时）/ 可滚动 `ModalBottomSheet`（窄屏与手机横屏，内置 `SafeArea(top: false)` 与 `cadenceExtraBottomClearance` 同时避让 Android 三键系统导航栏 `viewPadding.bottom` 与软键盘 `viewInsets.bottom`）完成填写，其中 `PartyCreateDialog` 使用 `SegmentedButton<String>` 选择「自由协同 / 房主控场」并将 `initialControlMode` 透传至 `SpaceApiClient.createSpace` 与 `WatchPage`。服务器状态收敛为右上角极细状态胶囊（`home_sync_status_capsule`，热区 `≥ 48dp`），点击弹出 `SyncConnectionDialog`。
  - **片源页**（[plugin_hub_sheet.dart](../../../client/lib/features/home/widgets/plugin_hub_sheet.dart) 与 [plugin_hub_controller.dart](../../../client/lib/features/plugins/plugin_hub_controller.dart)）：顶栏提供克制的「检查更新」（只读拉取对比，绝不覆写生效索引；有更新时附柔和 `Badge` 徽标，点击弹窗确认后才通过 `applyAvailableUpdates` 生效；无更新时轻提示「已是最新」）、「导入本地」与「添加订阅」三个渐进披露入口；已安装片源分组列表（内置示例片库、`local://custom` 本地导入片源与已订阅 HTTPS 仓库片源）每行配备原生 Material 3 `Switch` 启停开关（状态严格校验 `SharedPreferences` 写入返回值并预留可选核心桥接回调 `onPluginToggle` / `onUnsubscribeRepo` / `onCheckUpdates` / `onApplyUpdates` / `onImportLocalPlugin` / `onRemoveLocalPlugin` / `onSearchPlugin` / `onGetDetail` / `onResolveStream`，撤销/禁用/删除均先调核心回调且失败回滚 UI）；「导入本地插件」通过渐进披露弹窗采集名称、标识与 JS 代码片段，强校验脚本内 `manifest.id` 与填写标识一致、括号平衡与必需导出函数（`search`/`getDetail`/`getPlayUrl`）及克制沙箱安全提示，损坏清单时禁止静默覆写直到用户显式重置；多源检索使用独立类型 `PluginHubSearchFailure`（避免与核心模型重名），部分片源失败时以顶部极轻可关闭提示条降级，正常展示可用片单。
  - **设置页**：简洁系统设置风格分组清单（外观主题 `SegmentedButton<ThemeMode>`、默认昵称、同步服务器地址与关于 Cadence）。
- **影院级极简无干扰观影页**：[WatchPage](../../../client/lib/features/watch_room/watch_page.dart) 在 `initState` 中一次性创建视频视图并通过 `AnimatedBuilder.child` 常驻挂载，严守红线 1（横竖屏旋转、模式切换、主题切换、抽屉开关与手势全程不重建 `Video` 子树）。视频画布保持纯黑背景，播放无操作 3 秒平滑隐藏 HUD，鼠标移动或轻触平滑唤出：
  - [watch_top_hud.dart](../../../client/lib/features/watch_room/widgets/watch_top_hud.dart) 与 [watch_bottom_controls.dart](../../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart)：全量 `SafeArea` 避让刘海与底部手势条，所有主要交互按钮（返回、播放/暂停、选集、邀请、退出同看、倍速、静音、全屏）触控热区均保证 `≥ 48×48dp`（视觉圆形/胶囊 chrome 保持克制轻量）；双人/多人顶栏在手机竖屏（`390×844`）自动切换为两行/紧凑布局，在手机横屏（`844×390`）保持单行沉浸无挤压；底栏进度条提供 `36dp` 舒适触控带（视觉轨道 `3px → 4.8px`），紧凑宽度下时间戳自动 `FittedBox` 避让防溢出。
  - [watch_sync_overlays.dart](../../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart)：极简居中空房引导卡（`WatchEmptyMediaGuide`）、点名屏障（`等待就绪 (x/y)` + `先开播`）、暂离一键追平胶囊、右上字幕安全区轻弹幕、双人戳一戳涟漪、手势指示与拖动预览条、成员名单弹窗（`PartyMembersDialog`，使用自然中文「房主 / 时间基准」）、缺失插件准备卡与解析失败重试卡均自动适配明暗主题，并内置 `SafeArea` 与可滚动容器防止手机横屏短高溢出；顶部 `WatchTopHud`、缓冲屏障、进度通知/重连提示与轻弹幕统一收口至顶部 `SafeArea` 纵向布局流，确保窄屏顶栏换行后状态条始终位于工具栏下方零重叠。
  - [episode_selector_sheet.dart](../../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart) 与 [hot_promote_sheet.dart](../../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart)：宽屏与手机横屏（`>= 680dp`）采用右侧自适应侧边抽屉（`300–360dp`），手机竖屏采用底部 `20dp` 圆角抽屉（高 `62%`，上限 `78%` 带极简拖拽条与键盘避让），支持选集换线、空房选片与「邀请一起看」不断流热升级。

| 模式 | 首页与播放交互目标 |
| --- | --- |
| 独看 | 「观影」页直接续播本地记录（`LocalHistoryStore`）或点击片库卡片直达播放，播放时右上角保留「邀请一起看」与「选集」图标按钮，零网络门槛。 |
| 私密双人 | 「同看」页读取本机最近双人空间并在卡片内展示单条「继续上次观看」快捷条，重连复用已保存设备身份，进度以服务端快照为准。播放态显示伴侣状态、`2/2` 锁房徽标、戳一戳涟漪（3s 节流）与悄悄话气泡。 |
| 好友多人 | 「同看」页弹窗创建放映厅并选择「自由协同 / 房主控场」，播放态提供头像簇（上限 5 枚 + `+N` 与成员弹窗）、字幕安全区轻弹幕（距底 ≥22%）、控场/锁房切换、缓冲点名与先开播，暂离成员一键追平。 |

触屏手势（单点显隐 HUD、左右双击 ±10s、横向拖动进度预览）与桌面 `Shortcuts`/`Actions`/`Focus`（`Space`/`←`/`→`/`↑`/`↓`/`[`/`]`/`F`/`M`/`P`/`R`/`U`/`E`/`Esc`，输入框聚焦时不抢占按键）均完整保留，退出同看后视频继续播放。
