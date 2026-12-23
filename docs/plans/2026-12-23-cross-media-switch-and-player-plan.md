# Cadence 跨媒体房内无缝互切（视频 ↔ 漫画）与原生全屏/播放器体验升级施工计划（2026-12-23）

> 架构契约与 2 轨零重叠并行施工交接文档；两轨合入并完成全量验收后归档或移除，不留过期草稿。

- **目标与验收标准**：
  1. 打通情侣房（`DUO_PRIVATE`）与多人房（`PARTY_ROOM`）内的**跨媒体双向无缝互切**（空房 ↔ 视频 ↔ 漫画），不断开 WS、不退出房间、不丢房主/主持人/成员关系、不漏旧视频音频、不残余旧漫画气泡与换话提示，并预留未来 `音频 / 小说` 扩展槽位；
  2. 彻底修复播放器**无法真正进入系统/窗口全屏**的问题，基于现有 `media_kit_video` 原生 API 实现**零新增依赖**的四端原生全屏与可测抽象，并融入 Kazumi / PiliPlus / `media_kit_video` 成熟播控交互（长按 2.0× 倍速快放、三区双击、横滑进度预览、左亮右音竖滑 + 桌面滚轮、5 档画面比例实时切换不重建 `Video`、锁屏防误触、3.5s 智能 HUD）；
  3. 严守[架构不变量](../architecture/invariants.md)与六条红线，不改公开 REST/WS Schema，不新增任何外部依赖，全量通过 `make verify` 与四尺寸布局回归。
- **当前状态**：规划基线为分支 `念念/plan-media-switch-player` @ `0d8483c`，工作树干净。本轮仅交付本施工计划与[开源参考](../architecture/oss-references.md)补充，未修改任何代码文件。

## 进度

- [x] 通读 [LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[漫画阅读与同步](../architecture/subsystems/comic-reader-sync.md)、[客户端播放与同步](../architecture/subsystems/player-sync-client.md)、[界面设计](../architecture/subsystems/ui-design.md) 及现网 Go / Flutter / `media_kit_video 1.3.1` 源码。
- [x] 定位全屏失效与跨媒体互切的全部精确代码根因，完成开源播放器交互对比与零新增依赖选型验证。
- [x] 冻结跨媒体状态机契约、核心接口签名与 2 轨零重叠并行施工边界。
- [ ] Wave 1（Track A `codex`）：Go 服务端跨媒体边界修复与竞态/实服 E2E + Flutter Core 跨媒体状态清理/防漏音/`PlayerFullscreenAdapter`/`VideoAspectMode` 与核心单测。
- [ ] Wave 2（Track B `antigravity`）：`WatchPage` 真实原生全屏与开源级播控/手势重构 + `WatchPage`/`ComicReaderPage`/空房统一「切换内容（影视 | 漫画）」UI 接线与四尺寸回归。
- [ ] 集成收口：合入 Track A + Track B，运行全量 `make verify`，另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，执行 `compound-lessons` 更新 [LESSONS.md](../../LESSONS.md)。

---

## 一、现网根因精确诊断

### 1.1 播放器无法真正全屏的精确根因（5 处代码定位）

| 编号 | 文件与行号 | 现网实现 | 导致的现象与风险 |
| --- | --- | --- | --- |
| **F1** | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L548-L556) | `_toggleImmersiveHud()` 仅翻转 `_hudVisible = !_hudVisible`，未调用任何系统全屏或 `SystemChrome` API。 | 点击底部全屏按钮或按 `F` 键只隐藏/显示控制条，桌面窗口不变无边框全屏，移动端状态栏/导航栏不隐藏也不切横屏。 |
| **F2** | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L1152-L1195)、[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L2109-L2110) | `LogicalKeyboardKey.keyF`（`_ToggleImmersiveHudIntent`）和 `WatchBottomControls.onToggleFullscreen` 均绑定到 `_toggleImmersiveHud`。 | 快捷键 `F` 与全屏按钮语义错位，用户完全没有真实全屏入口。 |
| **F3** | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L268-L274) | `Video(controller: _videoController!, controls: NoVideoControls)` 禁用了 `media_kit_video` 内置控件，因而从未触发其 `defaultEnterNativeFullscreen()` / `defaultExitNativeFullscreen()`。 | 依赖库内置的 Windows/macOS/Linux/Android/iOS 原生全屏通道完全闲置。 |
| **F4** | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L1126-L1137)、[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L1231-L1264) | `Esc` 仅取消输入框焦点或关闭抽屉；页面无 `PopScope` 拦截移动端系统返回；`dispose()` 未恢复非全屏态。 | 若直接接入原生全屏而不补齐退出钩子，按 `Esc`/系统返回或房内 `video → comic` 卸载 `WatchPage` 时，桌面主窗口可能被锁死在无边框全屏、移动端停留在强制横屏沉浸态。 |
| **F5** | [watch_bottom_controls.dart](../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart#L364-L372) | `watch_fullscreen_btn` 图标固定为 `Icons.fullscreen_rounded`，未接收 `isFullscreen` 状态。 | 无法向用户反馈当前是否处于全屏态。 |

### 1.2 跨媒体互切（空房 ↔ 视频 ↔ 漫画）现网缺口与边界 Bug（精确代码定位）

现有 V1 协议（[protocol.v1.json](../../shared/protocol/protocol.v1.json)）的 `LOAD_MEDIA` 已支持视频/漫画互斥分支，且 [home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L825-L915) 的 `_pushWatchPage` 已用 `AnimatedBuilder(animation: session)` 响应式切换 `WatchPage` / `ConnectedComicReader`。但逐层核查现网代码后发现 **7 处真实缺口/Bug**：

| 层级 | 编号 | 文件与行号 | 精确问题 | 影响 |
| --- | --- | --- | --- | --- |
| **Go 服务端** | **S1** | [room.go](../../server/internal/hub/room.go#L419-L423)、[room.go](../../server/internal/hub/room.go#L457-L462)、[comic.go](../../server/internal/hub/comic.go#L65-L73) | ① `video → comic` 时，`room.go:420` 对 `sender.State == "DETACHED"` 报「请先归队再切话」，即使发送者只是旧视频暂离；② `comic.go:67`（`startComic`）仅把 `BUFFERING`/`READY` 置 `ONLINE`，旧视频中 `DETACHED` 的在线成员切到漫画后被永久留在 `DETACHED`；③ `comic → video` 时，`room.go:458` 跳过 `DETACHED`，旧漫画中暂离的在线成员切回视频后仍被屏障排除在 `DETACHED`。 | 跨媒体切换后旧媒体的 `DETACHED` 残留到新媒体，导致成员无法自动参与新视频缓冲屏障或新漫画跟随。 |
| **Go 服务端** | **S2** | [comic_test.go](../../server/internal/hub/comic_test.go)、[room_test.go](../../server/internal/hub/room_test.go)、[e2e-server-smoke.mjs](../../scripts/e2e-server-smoke.mjs) | 缺少完整双向切换矩阵测试（情侣房双方互切、多人房 `CO_CONTROL` 非房主互切、`HOST_ONLY` 普通成员被拒且原媒体与屏障完好、混版房间拒绝后旧端离线再切成功、`video↔comic` 并发 `LOAD_MEDIA` 混杂迟到 `COMIC_PROGRESS`/`PLAY_STATE`/`CLIENT_READY`、每次切换后 `spaces.json` 落盘与重启恢复）。 | 回归保护不足。 |
| **Flutter Core** | **C1（P0）** | [comic_sync_controller.dart](../../client/lib/core/sync/comic_sync_controller.dart#L72-L79)、[comic_sync_controller.dart](../../client/lib/core/sync/comic_sync_controller.dart#L118-L130)、[comic_sync_controller.dart](../../client/lib/core/sync/comic_sync_controller.dart#L543-L547) | `ComicSyncController.loadMedia()` 在房内发起 `video → comic` 时将 `_requested = true`（复用独读热邀标志）。这导致：① `_blocksVideo` 立即为 `true`，服务端尚未确认就阻断了原视频播控与同步；② 若服务端拒绝（如混版 `COMIC_CAPABILITY_REQUIRED`）或本机插件未授权或断线重连，`_error()` / `_unauthorized()` / `_disconnect()` 调用 `_leave()` → **`detachToSoloMode()` 直接把用户踢出房间！** | 房内切漫画只要失败一次就直接断房，严重破坏不断房不断连契约。 |
| **Flutter Core** | **C2（P0）** | [comic_sync_controller.dart](../../client/lib/core/sync/comic_sync_controller.dart#L200-L202)、[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L186-L249) | `_begin()` 仅在 `if (video.isPlaying)` 时异步 `pause()`；未在 `_begin()` 内调用 `cancelPendingOpen()`，也未对 mpv 音频输出执行挂起静音保护。 | 若在视频缓冲、`PLAY_AT` 即将触发或 mpv 状态未刷新瞬间切入漫画，旧视频声音可能漏出；切回视频时也缺对称恢复。 |
| **Flutter Core** | **C3** | [comic_sync_controller.dart](../../client/lib/core/sync/comic_sync_controller.dart#L89-L121)、[sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart#L261-L284) | 房内 `video → comic` 未清理 `isDetached` 与 `ALL_OFFLINE` 提示；`SyncSessionController` 缺少统一的跨媒体切换入口与只读媒体类型状态（`activeMediaKind`）；`LocalPlayerController` 缺少不污染 `VideoPreferences.defaultSpeed` 的临时倍速 API（供独看长按 2.0× 使用）。 | 状态语义分散，UI 层难以安全接线。 |
| **房间路由层** | **R1** | [home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L825-L915)、[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L269) | ① `_pushWatchPage` 未将 `ComicHubController`、`PluginHubController` 与双向跨媒体切换回调注入 `WatchPage` / `ConnectedComicReader`；② `WatchPage.initState()` 每次重建都会 `VideoController(widget.localPlayer.player)`，房内多次 `video → comic → video` 反复挂载会在同一 `Player` 上重复创建原生 `VideoController` 并叠加 `release` 监听。 | 缺少 UI 接线通道，且反复跨媒体互切存在原生纹理控制器泄漏/黑屏风险。 |
| **UI 入口层** | **U1** | [watch_sync_overlays.dart](../../client/lib/features/watch_room/widgets/watch_sync_overlays.dart#L994-L1068)、[watch_top_hud.dart](../../client/lib/features/watch_room/widgets/watch_top_hud.dart)、[comic_reader_hud.dart](../../client/lib/features/comic/widgets/comic_reader_hud.dart) | 空房引导 `WatchEmptyMediaGuide` 仅支持「选择影片」；`WatchPage` 仅有视频选集抽屉；`ComicReaderPage` 仅有当前漫画目录抽屉；三处均无统一的「切换内容（影视 \| 漫画）」选择器。 | 情侣房和多人房用户无法在房内自主完成双向跨媒体切换。 |

---

## 二、开源播放器交互对比与零新增依赖选型结论

### 2.1 `media_kit_video 1.3.1` 原生 API 实测核查（结论：**零新增依赖**）

经核查 [client/pubspec.yaml](../../client/pubspec.yaml)（`media_kit: ^1.1.11`、`media_kit_video: ^1.2.5`、`media_kit_libs_video: ^1.0.5`）与 `client/pubspec.lock`（实装 `media_kit 1.2.6`、`media_kit_video 1.3.1`），以及本地 Pub 缓存中 `media_kit_video-1.3.1` 源码，确认以下事实：

1. **四端原生全屏已内置导出，无需引入 `window_manager` 或任何新包**：
   - `package:media_kit_video/media_kit_video.dart` 直接导出 `defaultEnterNativeFullscreen()` 与 `defaultExitNativeFullscreen()`（定义于 `lib/src/video/video_texture.dart` L486–L533）：
     - **Windows**（`windows/utils.cc` L15–L82）：通过 Win32 `GWL_STYLE` 移除 `WS_OVERLAPPEDWINDOW` 并将窗口铺满 `MonitorFromWindow(..., MONITOR_DEFAULTTONEAREST)` 整个显示器矩形，退出时按 `rect_before_fullscreen_` 或 `IsZoomed` 最大化状态精准还原。
     - **macOS**（`macos/Classes/plugin/Utils.swift` L14–L31）：检测 `NSWindow.styleMask.contains(.fullScreen)` 后调用 `window.toggleFullScreen(nil)` 进入/退出系统原生全屏空间。
     - **Linux**（`linux/utils.cc` L11–L17）：调用 `gtk_window_fullscreen` / `gtk_window_unfullscreen`。
     - **Android / iOS**（`video_texture.dart` L489–L530）：进入时并发调用 `SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky, overlays: [])` + `SystemChrome.setPreferredOrientations([landscapeLeft, landscapeRight])`；退出时恢复 `SystemUiMode.manual`（`SystemUiOverlay.values`）与 `setPreferredOrientations([])`。
2. **严禁直接调用 `media_kit_video` 的 `enterFullscreen(context)`**：
   - 核查 `lib/media_kit_video_controls/src/controls/methods/fullscreen.dart` L25–L83：`enterFullscreen(context)` 会向根 `Navigator` 推入一个新 `PageRouteBuilder` 并创建**第二个 `Video(...)` 实例**。这不仅违背 Cadence 红线 1，还会丢失 `WatchPage` 的双人亲密互动、多人屏障、弹幕与抽屉。
   - **正确做法**：封装 `PlayerFullscreenAdapter` 直接调用 `defaultEnterNativeFullscreen()` / `defaultExitNativeFullscreen()`，原地保持 `WatchPage` 与 `_persistentVideoSurface` 挂载，零路由推入、零 `Video` 重建。
3. **关键源码避坑：`VideoViewParameters.copyWith` 无法将 `aspectRatio` 重置为 `null`**：
   - 核查 `media_kit_video-1.3.1/lib/src/video_view_parameters.dart` L62：`aspectRatio: aspectRatio ?? this.aspectRatio`。一旦给 `Video(aspectRatio: 16/9)` 传过非空值，后续传 `null` 会被静默忽略而卡死在 16:9！
   - **正确做法**：`Video` 的 `aspectRatio` 永远保持 `null`；通过外层固定结构 `Center -> SizedBox(width: w, height: h, child: _persistentVideoSurface)` 计算目标画幅（`适应`/`铺满`/`拉伸` 时为满视口，`16:9`/`4:3` 时为视口内最大居中比例矩形），并通过 `GlobalKey<VideoState>.currentState?.update(fit: mode.boxFit)` 实时切换 `BoxFit`（`contain` / `cover` / `fill`，非空参数不受该 Bug 影响），全程**不重建 `Video` 和 `Player`**。
4. **已知平台局限（如实记录）**：
   - **OS 外部退出同步**：Windows/macOS/Linux 上若用户通过系统手势（如 macOS 绿色按钮或 Mission Control）退出全屏，`media_kit_video` 原生层 `Utils::fullscreen_` 静态布尔不会主动回调 Dart。因此 `PlayerFullscreenAdapter` 需将 `exitFullscreen()` 实现为幂等且可重复安全调用，并在 `WatchPage.dispose()` / 跨媒体切漫画时按当前状态无条件保护恢复，同时捕获 `MissingPluginException` / `PlatformException`（确保无头单测安全）。
   - **亮度调节零依赖方案**：为坚守零新增依赖（不引入 `screen_brightness` 原生插件），左侧竖滑默认驱动**影院柔暗遮罩层**（`brightness ∈ [0.15, 1.0]`，最大黑膜透明度 `0.72`，位于 `Z0` 视频层之上、`Z1` HUD 之下，绝不致黑屏死锁），同时预留可选 `PlayerBrightnessAdapter` 回调口以便未来按需接入系统硬件亮度。

### 2.2 开源 Flutter `media_kit` 播放器交互融合对比表

| 交互能力 | `Predidit/Kazumi` 参考 | `PiliPlus` 参考 | `media_kit_video` 原生能力 | Cadence 多模式同步适配选型 |
| --- | --- | --- | --- | --- |
| **原生全屏与退出护栏** | `window_manager` + `SystemChrome` + 横竖屏锁 | 全屏路由 + 返回先退全屏 | `defaultEnterNativeFullscreen` / `defaultExitNativeFullscreen` | **零新增依赖**：`PlayerFullscreenAdapter` 封装 `media_kit_video` 原生全屏 + `PopScope` / `Esc` 先退全屏 + `dispose()` / 切漫画自动安全还原。 |
| **长按 2.0× 倍速快放** | 长按画面 2.0×，顶部胶囊提示，松手恢复原速 | 长按 2.0× / 锁定防误触互斥 | `player.setRate` | 播放中长按触发 2.0× + 顶部居中克制胶囊 `2.0× 倍速快放中`；**独看**走 `setTemporarySpeed` 不改默认倍速；**情侣/多人 `CO_CONTROL`/主持人**走 `setSpeedByUser` 同步并松手恢复；**多人 `HOST_ONLY` 非控权成员禁用远端变速**避免冲突与误暂离。 |
| **三区双击手势** | 中区播停，左右快退/快进 | 左/中/右三区双击 + 方向动效反馈 | 无内置三区 | 左 `1/3` 后退 `seekStepSeconds`、中 `1/3` 播/停、右 `1/3` 前进 `seekStepSeconds`，带轻盈方向反馈动效；锁屏与空房禁用。 |
| **滑动手势与滚轮** | 横滑预览进度、右竖滑音量、左竖滑亮度 | 同左，增加防误触阈值与桌面滚轮调音 | 无内置竖滑 | 横滑实时预览目标时间 + `±Δs` + 微进度条，松手 `seekByUser`；右半屏竖滑调 `player.setVolume(0..100)`；左半屏竖滑调影院亮度（`15%..100%`）；桌面视频区滚轮 `±5%` 调音。 |
| **画面比例（`BoxFit`）** | `适应 / 拉伸 / 铺满 / 16:9 / 4:3` 实时切换 | `BoxFit` + 比例选项 | `VideoState.update(fit: ...)` | `VideoAspectMode` 5 档（`适应 / 铺满 / 拉伸 / 16:9 / 4:3`），采用固定树 `Center -> SizedBox` + `VideoState.update(fit:)` 规避 `aspectRatio: null` 缺陷，**零 `Video`/`Player` 重建**。 |
| **锁屏防误触** | 左侧锁按钮隐藏全部控件并禁手势 | 单击仅浮现解锁按钮 3s 自动隐藏 | 无内置 | `watch_lock_btn` 一键锁定全部手势与上下 HUD，仅留 `SafeArea` 避让的轻解锁浮钮 `watch_unlock_btn`（单击唤出、3.5s 隐藏）。 |
| **智能 HUD 自动隐藏** | 3–4s 无操作收起，桌面鼠标移动唤出 | 暂停/弹窗/输入期保持常显 | 桌面 hover 唤出 + 光标隐藏 | 统一 **3.5s** 自动收起；暂停、抽屉打开、情侣心意栏打开、任意文本框聚焦、拖动/长按期间不收起；桌面 `MouseRegion` 移动平滑唤出并在隐藏时切换 `SystemMouseCursors.none`。 |

---

## 三、跨媒体双向无缝切换状态机（视频 ↔ 漫画，预留音频/小说）

### 3.1 权限矩阵（严守红线 2 & 现网 `canControlTimelineLocked`）

| 空间类型 | 操作模式 | 允许发起跨媒体切换（空房 ↔ 视频 ↔ 漫画）的成员 | 无权成员行为 |
| --- | --- | --- | --- |
| `DUO_PRIVATE`（情侣房） | `CO_CONTROL`（唯一合法模式） | 房内双方均可随时切换 | — |
| `PARTY_ROOM`（多人房） | `CO_CONTROL`（共同操作） | 房内全部在线成员均可随时切换 | — |
| `PARTY_ROOM`（多人房） | `HOST_ONLY`（主持人模式） | 仅**房主（`owner_id`）**与**当前主持人（`presenter_id`）** | 服务端拒绝并单播 `ERROR`（保留原媒体/屏障/漫画锚点）；客户端 UI 隐藏或置灰切内容操作并提示当前主持人。 |

### 3.2 完整状态转移表（Go + Flutter Core + Room Route + UI）

```mermaid
stateDiagram-v2
    [*] --> EmptyRoom: 建房/进空房 (media=null)
    EmptyRoom --> VideoActive: LOAD_MEDIA(video)
    EmptyRoom --> ComicActive: LOAD_MEDIA(comic) [全员 comic=1]
    VideoActive --> VideoActive: LOAD_MEDIA(video) [红线1: 保 Video 常驻]
    ComicActive --> ComicActive: LOAD_MEDIA(comic) [红线1: 保画布常驻]
    VideoActive --> ComicActive: LOAD_MEDIA(comic) [全员 comic=1, 静音暂停+退全屏]
    ComicActive --> VideoActive: LOAD_MEDIA(video) [清气泡/锚点+启视频屏障]
    VideoActive --> VideoActive: 切漫画被拒 (混版/无权/写盘失败) [原视频零中断]
    ComicActive --> ComicActive: 切视频被拒 (无权/写盘失败) [原漫画零中断]
```

#### 转移 A：`video → comic`（含 `empty → comic`）
1. **服务端（`Room.HandleMessage` `MsgLoadMedia`）**：
   - 权限校验：`canControlTimelineLocked(sender.DeviceID)`，无权返回 `ERROR`。
   - 合法性校验：`parseMedia` 校验漫画逻辑坐标。
   - 发送者状态校验：
     - `sender.State == "BACKGROUND"` 拒绝；
     - 若**同为漫画切话**（`r.comic != nil`）且 `sender.State == "DETACHED"`，保持原语义拒绝「请先归队再切话」；
     - 若为**跨媒体切入漫画**（`r.comic == nil`，即空房或视频 → 漫画），允许由有控权者发起，并将在房间内因旧视频而 `DETACHED` 的在线成员一并复位。
   - **混合版本保护**（锁内强一致）：遍历 `r.peers`，任一在线成员 `!p.Comic` 则单播 `ERROR(code: "COMIC_CAPABILITY_REQUIRED")`，**保留原 `r.media`、播放锚点、屏障与定时起播器完全不变**。
   - **原子持久化**：`r.store.SaveWatchProgress(r.SpaceID, &media, 0)`（写 `spaces.json` 临时文件原子替换，`LastPosMs = 0`，清空 `PauseReason`）；失败返回 `ERROR` 且保留原状态。
   - **清理视频态 & 初始化漫画态**：停止并置空 `r.barrierTimer`；清 `r.readyPeers`、`r.isPlaying = false`、`r.isBuffering = false`、`r.timekeeperID = ""`、`r.pauseReason = ""`、`r.speed = 1`；递增 `r.seq++` 作为新 `media_seq`；`r.startComic(sender.DeviceID)` 将 `BUFFERING`/`READY` 及**跨媒体切换时的 `DETACHED`** 在线成员复位为 `ONLINE`（`BACKGROUND` 保持不变），按房型初始化模式（`DUO_PRIVATE` 默认 `VIEWPORT_FOLLOW` 且发起者领读，`PARTY_ROOM` 默认 `FREE_READ`），广播 `LOAD_MEDIA` → `COMIC_SYNC_STATE` → `ROSTER_UPDATE`。
2. **Flutter Core（`SyncSessionController` + `ComicSyncController` + `LocalPlayerController`）**：
   - 发起端 `session.switchToComic(ComicMedia)`：
     - 校验 `!isSolo` 时 `comic.supported`（未确认则仅提示不退房）、`canControlRoom`、本机漫画插件授权（失败仅 `_setNotice`，**严禁调用 `_leave()` / `detachToSoloMode()`**）；
     - 清除 `isDetached = false` 与 `_clearOfflinePause()`，标记 `_switchingToComic = true`（**与 `_invite` 热邀完全分离**，不阻塞原视频直至服务端确认！）；
     - 发送 `LOAD_MEDIA`。若服务端返回 `ERROR`，仅清除 `_switchingToComic = false` 并提示，**原房间与视频播放零中断**。
   - 接收端收到漫画 `LOAD_MEDIA`（或 `ROOM_SNAPSHOT` 含漫画）：
     - 立即调用 `localPlayer.suspendForCrossMedia()`：取消在途打开 `cancelPendingOpen()`、保存独看进度、记录当前音量并静音（`setVolume(0)`）、`runRemoteAction(player.pause)`，**100% 杜绝旧视频声音在看漫画时漏出**；
     - `_resetPlaybackSync()` 清理视频屏障/定时起播/错误状态；
     - `comic._begin(...)` 加载目标话并置 `comic.active = true`，触发 `notifyListeners()`。
3. **房间路由与 UI（`HomeHubPage._pushWatchPage` + `WatchPage` + `ConnectedComicReader`）**：
   - `WatchPage` 被 `AnimatedBuilder` 卸载前/卸载时，其 `dispose()` 安全调用 `fullscreenAdapter.exitFullscreen()`（幂等），自动退出桌面无边框全屏与移动端横屏沉浸态；
   - `AnimatedBuilder` 平滑挂载 `ConnectedComicReader`（路由不 pop、WS 不断开、房间成员/房主/主持人/锁房完整保留）。

#### 转移 B：`comic → video`（含 `empty → video`）
1. **服务端（`Room.HandleMessage` `MsgLoadMedia`）**：
   - 权限与逻辑坐标校验同上（无权或写盘失败仅返 `ERROR`，原漫画锚点与气泡完整保留）。
   - **原子持久化**：`r.store.SaveWatchProgress(r.SpaceID, &media, media.StartPositionMs)`（写入视频 `LastMedia` 与 `LastPosMs`，清空 `PauseReason`）。
   - **清理漫画态 & 启动视频屏障**：取消全部成员 `p.reader.cancelProgress()` 并重置 `p.reader = comicReader{}`；置空 `r.comic = nil`（释放所有瞬态气泡、领读锚点与跟随模式）；停止旧 `r.barrierTimer`；递增 `r.seq++`；设置 `r.media = &media`、`r.pauseReason = ""`、`r.anchorPosMs = media.StartPositionMs`、`r.isPlaying = false`、`r.isBuffering = true`、`r.readyPeers = make(map[string]bool)`；
   - **跨媒体 `DETACHED` 复位**：若切换前为漫画（`wasComic == true`），将所有非 `BACKGROUND` 的在线成员（含旧漫画中 `DETACHED` 的成员）置为 `BUFFERING`；若为同类型视频切集（`wasComic == false`），保持原逻辑跳过 `DETACHED`（仅确保发起者若处于 `DETACHED` 被置为 `BUFFERING` 以免屏障空等）；
   - `r.electTimekeeperLocked()`，启动 10s `barrierTimer`，广播 `LOAD_MEDIA` → `ROSTER_UPDATE` → `evaluateBarrier(false)`。
2. **Flutter Core**：
   - 发起端 `session.switchToVideo(SharedMediaDescriptor)`：复用 `loadMedia(descriptor)` 权限与逻辑坐标校验，清除 `isDetached` 与 `_clearOfflinePause()`，发送 `LOAD_MEDIA`（不提前清空漫画直到服务端确认，避免无权/落盘失败时闪白）。
   - 接收端收到视频 `LOAD_MEDIA`：
     - `comic._load(env)` 立即执行 `_clearChapter()`（取消全部气泡计时器、清空 `_pins`、清空 `_positions`/`_memberModes`、解绑 `_reader` 回调、取消节流与防回环计时器、置 `_media = null`、`_duoSnapshot = null`）；
     - `_prepareAndReportReady(desc)` 内部调用 `localPlayer.restoreAfterCrossMedia()` 恢复挂起前音量（尊重用户原本静音状态），再解析/定位视频并上报 `CLIENT_READY`。
3. **房间路由与 UI**：
   - `AnimatedBuilder` 将 `reading` 置空，卸载 `ConnectedComicReader`（其 `dispose()` 自动清理 `adapter`、气泡订阅与 `previousChapter` 换话条）并平滑挂载 `WatchPage`；
   - `WatchPage` 复用由 `_pushWatchPage` 路由持有的同一个懒加载 `VideoController`（避免跨媒体多次互切重复创建原生 `VideoController`），立即进入同步缓冲屏障与 `PLAY_AT` 齐步起播。

#### 红线 1 严守核对
- `video → video`（切集/换片）：`reading` 保持 `null`，`_pushWatchPage` 返回同一 `WatchPage` 子树，`_persistentVideoSurface` 的 `initCount == 1, disposeCount == 0`。
- `comic → comic`（切话/换书）：`reading` 始终非空，`ConnectedComicReader` 保持同一 State，`_PersistentComicCanvas` 不销毁重建。
- 仅 `video ↔ comic` 跨媒体切换时平滑替换呈现子树，同时 `LocalPlayerController.player`、`LocalComicController` 与 `SyncSessionController`（WS 连接）全程常驻不断流、不断房。

### 3.3 统一可扩展「房内切换内容」选择器（预留音频 / 小说槽位）

新增 `RoomMediaSwitcherSheet`（`client/lib/features/rooms/widgets/room_media_switcher_sheet.dart`）：
- 顶部 `SegmentedButton<RoomMediaKind>`：当前启用 **`影视`**（`RoomMediaKind.video`）与 **`漫画`**（`RoomMediaKind.comic`），并在 `RoomMediaKind` 枚举与扩展注册表中显式预留 `audio` / `novel` 槽位（`available` 列表按能力过滤，未启用媒体不暴露无用死按钮，未来扩展零破坏）。
- **`影视` 分段**：支持搜索已启用视频扩展（复用 `PluginHubController.searchEnabled` + 选集）以及快速点选内置精选片库（`LocalCatalogItem.builtInCatalog`），选中后回调 `onSelectVideo(SharedMediaDescriptor, List<PlayLine>)`。
- **`漫画` 分段**：支持浏览/搜索书架与已启用漫画扩展（复用 `ComicHubController` + 章节目录展开），选中某书某话后回调 `onSelectComic(ComicMedia)`；若房间为旧服（`!session.comic.supported`），该分段顶部展示清晰温和提示「当前同步服务器不支持漫画共读，请升级后使用」并禁用提交，不误触发断房。
- **三处统一入口**：
  1. `WatchEmptyMediaGuide`（空房引导页）：主操作支持直接打开 `RoomMediaSwitcherSheet`（可一键「选择影视」或「选择漫画」，不再只限于影片）；
  2. `WatchTopHud`：在非独看（或全模式）顶栏提供「切换内容」按钮（`ValueKey('watch_switch_content_btn')`，与「选集」分工清晰：选集用于当前影片切集，切换内容用于房内跨片/切漫画）；
  3. `ComicReaderTopHudColumn`（及桌面/移动空间抽屉）：房内提供「切换内容」按钮（`ValueKey('comic_switch_content_btn')`），可直接换书或切到影视。

---

## 四、核心契约接口（Track A 定义，Track B 消费）

为确保 Track A 与 Track B **零文件重叠、接口 100% 对齐**，冻结以下公开签名：

### 4.1 `PlayerFullscreenAdapter`（`client/lib/core/player/player_fullscreen_adapter.dart`）
```dart
abstract class PlayerFullscreenAdapter {
  bool get isFullscreen;
  Future<void> enterFullscreen();
  Future<void> exitFullscreen();
  Future<void> toggleFullscreen() =>
      isFullscreen ? exitFullscreen() : enterFullscreen();
}

/// 默认零依赖实现：基于 media_kit_video 导出的 defaultEnterNativeFullscreen /
/// defaultExitNativeFullscreen（Windows/macOS/Linux 原生窗口全屏 + Android/iOS
/// immersiveSticky 与横屏方向控制），自动捕获平台/测试通道异常并保持幂等。
class MediaKitFullscreenAdapter extends PlayerFullscreenAdapter { ... }
```
- 契约要求：`exitFullscreen()` 必须幂等且在 `WatchPage.dispose()` 中可安全 `unawaited` 调用；单测可注入自定义 `FakePlayerFullscreenAdapter` 精确断言 `enterCount` / `exitCount` / `isFullscreen`。

### 4.2 `VideoAspectMode`（`client/lib/core/player/video_aspect_mode.dart`）
```dart
enum VideoAspectMode {
  contain('适应', BoxFit.contain, null),
  cover('铺满', BoxFit.cover, null),
  fill('拉伸', BoxFit.fill, null),
  ratio16x9('16:9', BoxFit.fill, 16 / 9),
  ratio4x3('4:3', BoxFit.fill, 4 / 3);

  final String label;
  final BoxFit boxFit;
  final double? forcedAspectRatio;
  const VideoAspectMode(this.label, this.boxFit, this.forcedAspectRatio);

  VideoAspectMode get next =>
      VideoAspectMode.values[(index + 1) % VideoAspectMode.values.length];

  /// 计算固定树结构 `Center -> SizedBox` 的目标宽高，规避 media_kit_video
  /// VideoViewParameters.copyWith 无法清除 aspectRatio 的缺陷。
  Size computeViewportSize(Size available) { ... }
}
```

### 4.3 `LocalPlayerController` 扩展方法（`client/lib/core/player/local_player_controller.dart`）
- `Future<void> suspendForCrossMedia()`：取消在途打开 `cancelPendingOpen()`、持久化当前独看进度、记录挂起前音量（仅首次挂起时记录，避免重复覆盖）并将播放器音量设为 `0`、经 `runRemoteAction` 无条件调用 `player.pause()`。
- `Future<void> restoreAfterCrossMedia()`：若当前处于跨媒体挂起静音态，经 `runRemoteAction` 恢复挂起前音量并清除挂起标志；`_open()` 入口也会自动调用以确保任何路径切回视频都不丢声音。
- `Future<void> setTemporarySpeed(double speed)` / `Future<void> clearTemporarySpeed()`：用于独看长按 2.0× 快放；仅经 `_runGuarded` 调整 `player.setRate`，**不修改 `baseSpeed` 也不修改 `VideoPreferences.defaultSpeed`**，释放时精准还原 `baseSpeed`。

### 4.4 `SyncSessionController` / `ComicSyncController` 扩展契约
- `enum ActiveRoomMediaKind { none, video, comic }`（位于 `sync_session_controller.dart`）：
  - `ActiveRoomMediaKind get activeMediaKind`：`comic.active` → `comic`，`roomMedia != null` → `video`，否则 `none`。
- `Future<void> switchToVideo(SharedMediaDescriptor descriptor)`：校验权限与逻辑坐标后发起 `LOAD_MEDIA`（视频），清除 `isDetached` 与 `ALL_OFFLINE` 提示；无权或校验失败仅 `_setNotice`，保留原漫画。
- `Future<void> switchToComic(ComicMedia next)`：转发至 `comic.loadMedia(next, inRoomSwitch: !isSolo)`；在房内切漫画期间使用独立标志 `_switchingInRoom`（与独读热邀 `_invite` 彻底隔离），失败/被拒（含 `COMIC_CAPABILITY_REQUIRED`）/无授权/断线均**不调用 `_leave()`**，仅提示并保留原视频会话！

---

## 五、2 轨零重叠并行施工切分

> **调度建议**：Track A 与 Track B **文件边界严格零重叠**。因 Track B 的 UI 接线会导入 Track A 新增的核心接口（4.1～4.4），推荐按 **Wave 1（Track A `codex`）→ 合入或基于 Track A 分支开 Wave 2（Track B `antigravity`）** 顺序执行，可避免任何手写临时 stub 或合并签名冲突。

### Track A（`codex`）：Go 服务端跨媒体完善 + Flutter Core 跨媒体防护 & 原生全屏/画幅抽象

- **独占修改文件清单**：
  - Go 服务端与实服 E2E：
    - `server/internal/hub/room.go`（修复 S1：跨媒体 `video ↔ comic` 时正确复位非 `BACKGROUND` 在线成员的 `DETACHED` 状态，区分同媒体漫画切话与跨媒体切入漫画的发送者校验）
    - `server/internal/hub/comic.go`（`startComic` 接收 `crossMedia bool` 或统一复位跨媒体 `DETACHED` 成员为 `ONLINE`）
    - `server/internal/hub/comic_test.go`、`server/internal/hub/room_test.go`（补齐完整双向切换矩阵、混版保护、权限、`DETACHED` 复位、并发竞态与重启持久化恢复单测）
    - `scripts/e2e-server-smoke.mjs`（补齐真实 Go 服务端的 Duo + Party 跨媒体 `empty → video → comic → video` 双向互切与重启恢复 E2E）
  - Flutter Core 与核心测试：
    - `client/lib/core/player/player_fullscreen_adapter.dart`（新增）
    - `client/lib/core/player/video_aspect_mode.dart`（新增）
    - `client/lib/core/player/local_player_controller.dart`（新增 `suspendForCrossMedia`、`restoreAfterCrossMedia`、`setTemporarySpeed`、`clearTemporarySpeed`）
    - `client/lib/core/sync/sync_session_controller.dart`（新增 `ActiveRoomMediaKind`、`activeMediaKind`、`switchToVideo`、`switchToComic`，切回视频自动 `restoreAfterCrossMedia`）
    - `client/lib/core/sync/comic_sync_controller.dart`（修复 C1 `_invite` vs `_switchingInRoom` 分离绝不误退房；修复 C2 `_begin` 调用 `suspendForCrossMedia()` 防漏音；修复 C3 清理 `isDetached` 与 `ALL_OFFLINE`）
    - `client/test/core/player/player_fullscreen_and_aspect_test.dart`（新增）
    - `client/test/core/player/local_player_controller_test.dart`（补充挂起防漏音与临时倍速单测）
    - `client/test/core/sync/sync_session_controller_test.dart`、`client/test/core/sync/comic_sync_test.dart`（补充双向跨媒体互切、混版拒绝不断房、切漫画静音暂停、切回视频清气泡/恢复音量单测）
    - `client/test/e2e_cross_media_switch_test.dart`（新增：回环真实 Go 服务端 + Flutter `SyncSessionController` 双向互切联调）
- **严禁触碰**：`client/lib/features/**`、`client/test/features/**`、`shared/protocol/**`、`client/pubspec.yaml`。
- **Track A 必跑验证**：
  - `go -C server vet ./...`、`go -C server build ./...`、`go -C server test -race ./...`
  - `node scripts/e2e-server-smoke.mjs`
  - `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/ test/e2e_cross_media_switch_test.dart`

### Track B（`antigravity`）：真实原生全屏 & 开源级播控手势重构 + 全端「切换内容」UI 接线

- **独占修改文件清单**：
  - 统一可扩展内容切换器：
    - `client/lib/features/rooms/widgets/room_media_switcher_sheet.dart`（新增：`RoomMediaKind` 含 `video / comic` 及 `audio / novel` 预留槽位，桌面居中对话框 / 移动安全区底部抽屉，支持搜索与选集/选话）
  - 播放器原生全屏与开源级交互重构：
    - `client/lib/features/watch_room/watch_page.dart`：
      - 接入可选注入 `PlayerFullscreenAdapter? fullscreenAdapter`（默认 `MediaKitFullscreenAdapter()`）与可选复用 `VideoController? sharedVideoController`；
      - `F` 键与底部 `watch_fullscreen_btn` 真正切换原生全屏；`Esc` 优先级：`文本失焦 → 关闭抽屉 → 退出全屏 → 解锁提示`；外层包裹 `PopScope(canPop: !_isFullscreen)` 移动端系统返回先退全屏再退页；`dispose()` 安全退出全屏；
      - 接入 `VideoAspectMode` 固定树 `Center -> SizedBox` + `GlobalKey<VideoState>.update(fit:)`（5 档实时切换，零 `Video`/`Player` 重建）；
      - 接入左/中/右三区双击（`1/3` 分区 + 方向动效）、横滑进度预览、右半屏竖滑调音、左半屏竖滑影院亮度（`0.15..1.0` 遮罩，上限 `0.72`）、桌面视频区滚轮调音、长按 2.0× 倍速快放（按模式门控：`HOST_ONLY` 非控权禁用；松手/失控/销毁必复原）、锁屏防误触（`watch_lock_btn` / `watch_unlock_btn`）、3.5s 智能 HUD 自动隐藏 + 桌面鼠标悬停唤出；
      - 接入 `ComicHubController? comicHub` 与房内「切换内容」抽屉/弹窗；
      - 严格保底既有红线与回归：`Stack` 抽屉最外层 `Positioned` 保留稳定 `ValueKey('watch_active_drawer_slot_<kind>')`、桌面右抽屉 `340dp` 避让底栏按钮、横屏软键盘底栏让位、Android 48dp 安全区零溢出。
    - `client/lib/features/watch_room/widgets/watch_bottom_controls.dart`（新增 `isFullscreen` 动态切换 `fullscreen_rounded` / `fullscreen_exit_rounded`、新增画面比例按钮 `watch_aspect_mode_btn`）
    - `client/lib/features/watch_room/widgets/watch_top_hud.dart`（新增房内「切换内容」按钮 `watch_switch_content_btn`，非控权隐藏或提示）
    - `client/lib/features/watch_room/widgets/watch_sync_overlays.dart`（升级 `WatchEmptyMediaGuide` 支持「选择影视 / 选择漫画」双入口；升级 `CinemaGestureIndicator` 支持进度条；新增 `LongPressSpeedPill` 与 `WatchScreenLockOverlay`）
  - 漫画阅读器与房间路由接线：
    - `client/lib/features/comic/comic_reader_adapter.dart`（新增可选 `VoidCallback? onOpenContentSwitcher`）
    - `client/lib/features/comic/comic_reader_page.dart`、`client/lib/features/comic/widgets/comic_reader_hud.dart`（在房内顶栏与空间抽屉接入「切换内容」入口 `comic_switch_content_btn`）
    - `client/lib/features/comic/connected_comic_reader.dart`（接收 `PluginHubController? pluginHub`，接线 `onOpenContentSwitcher` 弹出 `RoomMediaSwitcherSheet`，选中影视调用 `session.switchToVideo`，选中漫画调用 `session.switchToComic`）
    - `client/lib/features/home/home_hub_page.dart`（`_pushWatchPage` 路由级懒持有单一 `VideoController` 避免 `video → comic → video` 重复创建，向 `WatchPage` 注入 `comicHub` / `fullscreenAdapter` / `sharedVideoController`，向 `ConnectedComicReader` 注入 `pluginHub`，确保双向跨媒体切换零断连且不破坏红线 1）
  - UI & 回归测试：
    - `client/test/features/watch_room/watch_page_test.dart`（更新原 L692 `keyF` 测试改为注入 `FakePlayerFullscreenAdapter` 断言真实进/退全屏 + `Esc` 先退全屏 + `PopScope` + `dispose()` 恢复；新增 5 档画面比例零重建 `Video`、长按 2.0× 独看/情侣/`HOST_ONLY` 门控、三区双击、左亮右音竖滑、锁屏防误触、3.5s 智能 HUD、桌面右抽屉 340dp 避让与四尺寸 `1280×800 / 844×390 / 390×844 / 320×700` + 48dp 三键栏零溢出回归）
    - `client/test/features/rooms/cross_media_switch_ui_test.dart`（新增：空房选影视/选漫画、`WatchPage ↔ ConnectedComicReader` 双向互切不断房、全屏切漫画自动退全屏、同类型切集/切话保红线 1 回归）
- **严禁触碰**：`server/**`、`client/lib/core/**`、`shared/protocol/**`、`client/pubspec.yaml`。
- **Track B 必跑验证**：
  - `cd client && flutter analyze --no-pub && flutter test --no-pub`
  - 根目录 `make verify`（两轨合入后全量验收）

---

## 六、已排除的死路与关键防坑备忘

1. **不要引入 `window_manager` / `screen_brightness`**：`media_kit_video 1.3.1` 已原生封装 Windows/macOS/Linux/Android/iOS 全屏，`PlayerFullscreenAdapter` + 软件影院亮度遮罩零依赖即可四端齐平且 100% 单测可控。
2. **不要调用 `media_kit_video` 的 `enterFullscreen(context)`**：它会 push 新路由并创建第二个 `Video` 实例，直接破坏红线 1 与自定义同步浮层。
3. **不要向 `Video(aspectRatio: ...)` 动态传入并清除 `aspectRatio`**：`VideoViewParameters.copyWith` 存在 `aspectRatio ?? this.aspectRatio` 缺陷，清空为 `null` 会失效；必须保持 `Video.aspectRatio == null` 并用外层固定 `Center -> SizedBox` + `VideoState.update(fit:)` 实现 5 档画幅。
4. **不要让房内 `video → comic` 复用独读热邀的 `_leave()` 失败回退**：混版房间拒切漫画或插件未授权时必须留在原视频房，绝不 `detachToSoloMode()`。
5. **不要在 `WatchPage` 每次重挂时重新 `new VideoController(player)`**：跨媒体 `video → comic → video` 必须在房间路由层或同生命周期复用同一个 `VideoController`。
6. **保留全部既有 `LESSONS.md` 护栏**：`Stack` 抽屉最外层 `Positioned` 保留稳定 `ValueKey`；横屏软键盘弹出时收起底栏；底部操作区保持 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 避让 48dp 三键导航栏。

## 下一步与验证命令

- **下一步**：协调者确认后先派发 Track A（`codex`），合入或切出后再派发 Track B（`antigravity`），最终合入执行全量验收与独立审阅。
- **全量验证**：`make verify`（含 `go test -race ./...`、JSON/JS/Schema 校验、实服 E2E、`flutter analyze --no-pub`、`flutter test --no-pub`、`node scripts/rule-index.mjs check`）。
