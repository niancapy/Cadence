# Android 退出播放仍发声全平台根治、正式包移除测试源与内置双官方订阅源施工计划（2026-12-26）

> 基于主人在 Android 实机测试 `v0.3.0` 后的三项明确反馈，经逐行源码审计与 `media_kit` / `media_kit_video` 底层核实后形成的源码级根因诊断与零文件重叠多轨并行施工计划；全部轨道合入、通过全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 终审并发布 `v0.3.1` 后归档，不留临时草稿。

- **目标与验收标准**：
  1. **彻底根治「退出视频播放后台仍发声」（全平台）**：用户通过任意退出路径（顶栏返回钮、Android 物理返回键/侧滑手势、加载/报错页取消退出、房间退出返回）离开视频播放页时，第 0 帧即静音停播、清掉 `libmpv` 播放列表与缓冲并递增操作代次阻断一切在途 `open`/`retry`/`prefetch`/`PLAY_AT`/`PLAY_STATE`/`SYNC_TICK` 回流；房内退出播放路由自动断开后台 WebSocket 会话（保留本地凭证随时可重连）；切后台（`paused`/`hidden`/`detached`）统一走受守卫暂停且绝不误发房间 `PAUSE`/`DETACHED`；严格保持同路由房内 `video ↔ comic` 跨媒体切换与 Solo → Duo/Party 热升级不断流（[架构不变量](../architecture/invariants.md) 红线 1）。
  2. **正式安装包彻底移除两个测试源**：`mock_vod_demo`（`公开测试流演示源` / 3 部内置测试片）与 `mock_comic_demo`（`离线漫画演示源` / 内嵌 JS + Base64 PNG 与 5 本演示漫画）全部移出生产源码树 `client/lib/**`，零测试源常量编入 Release APK / Windows EXE 二进制；测试夹具严格收归 `client/test/fixtures/**`；老用户从 `v0.3.0` 覆盖升级时执行一次性清理移除旧自动导入的 `mock_comic_demo`。
  3. **首启默认内置两个官方 HTTPS 订阅源**：自动非阻塞订阅全量扩展仓（`index.v2.json`）与纯视频扩展仓（`video-index.v2.json`），保持 Spec v2 懒安装 **0 次脚本下载**、HTTPS 强校验与 NSFW 默认关闭硬隔离；采用按 URL 持久化的一次性种子标记，**尊重用户手动删仓绝不回弹**、兼容老用户无损补齐、断网首启失败后下次有网自动补齐，并在 UI 层消歧两仓展示名与同 host 路径；所有既有/新增测试 100% 离线零真实外网请求。
  4. **零新增第三方依赖 & `v0.3.1` 发版**：仅在 Wave 2 发版时将 [client/pubspec.yaml](../../client/pubspec.yaml) 版本号由 `0.3.0+1` 升至 `0.3.1+2`，`client/pubspec.yaml` 不新增 `assets:` 或依赖，`client/pubspec.lock` 保持 **0 字节变更**。
- **当前状态**：`念念/audio-repos-integrate` 已按序合入 `60c1b47`、`f7a982e`、`d8bc32e`。版本升级与发布在独立终审后进行。

## 进度

- [x] 通读 `AGENTS.md`、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[界面设计与交互](../architecture/subsystems/ui-design.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md) 与路径规则索引。
- [x] 完成主题 A（播放器与全平台退出/后台音频链路 + `media_kit` 1.2.6 / `media_kit_video` 1.3.1 源码）、主题 B（全仓测试源落点与测试依赖）、主题 C（官方双仓订阅机制与 `tools/vod-converter` 索引元数据）逐行源码审计。
- [x] 冻结跨 Track Dart 契约、Wave 1 零重叠文件归属表、Wave 2 极薄接线点、自动化回归清单与对抗性审阅清单。
- [x] **Wave 1 — Track A（并行）**：播放器退出停播硬闸门 + `WatchPage` 0 帧/销毁双保险 + `SyncSessionController` 退房与后台防唤醒 + 回归测试。
- [x] **Wave 1 — Track B（并行）**：正式包彻底剥离 `mock_vod_demo` 与 `mock_comic_demo` + 夹具迁至 `client/test/fixtures/**` + 老用户升级清理 + 既有测试同步。
- [x] **Wave 1 — Track C（并行）**：`DefaultExtensionRepoSeeder` 双官方仓一次性种子 + 仓库名称消歧 + `ExtensionReposPanel` 优化 + 离线测试 + 文档同步。
- [ ] **Wave 2 — 合流、审阅与 `v0.3.1` 发版**：3 处极薄接线 + 端到端集成回归 + 全量 `make verify` + 独立只读 [REVIEW.md](../../REVIEW.md) 终审 + 升版 `0.3.1+2` 构建 Android APK 与 Windows ZIP。

---

## 一、三项反馈的源码级实锤诊断表

### 1.1 主题 A：退出视频播放后台仍发声 — 根因定位与全平台排查结论

> **给主人的明确答复：是的，视频退出后底层播放器（`libmpv`）确实仍在后台继续播放，而且这不是 Android 独有问题——Windows、macOS、Linux、iOS 全平台目前 100% 必现！** Android 上由于 `Surface` 卸载、退场动画与系统后台生命周期特性，体感和残留风险更严重。

| 编号 | 严重度 | 影响平台 | 源码实锤位置（文件 + 行号） | 根因机制剖析 |
| --- | --- | --- | --- | --- |
| **A1** | **P0 致命** | **全平台必现**（Android / Windows / macOS / Linux / iOS） | [main.dart](../../client/lib/main.dart#L171-L196)<br>[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L1645-L1695)<br>[home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L1463-L1492) | `_CadenceAppState` 持有全局单例 `Player`（`_player`）直到整包退出才 `dispose()`。`WatchPage.dispose()` 与 `HomeHubPage._pushWatchPage` 在 `Navigator.push` 返回后**完全没有调用 `pause()` 或 `stop()`**。核查上游 `media_kit_video-1.3.1` `VideoState.dispose()` 源码确认其只解绑 `WidgetsBindingObserver` 与 `Texture`，绝不停止 `Player`。页面退出后画面销毁，但全局 `libmpv` 保持 `playing=true`，音频管线持续输出声音。 |
| **A2** | **P0 致命** | **全平台必现** | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L1654-L1657)<br>[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L411-L510)<br>[sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart#L738-L760)<br>[sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart#L944-L1041)<br>[home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L1463-L1492) | 1. `WatchPage.dispose()` 仅在 `_localResolve.isLoading && isSolo` 时取消挂起加载，漏掉已进 `player.open()` / `_waitForDuration()` / 自动连播的在途 `_open()`；<br>2. 房间模式下按返回退出 `_pushWatchPage` 路由后，**未调用 `syncSession.detachToSoloMode()`**，后台存活的 WebSocket 与 `_scheduledPlayTimer` 收到 `PLAY_AT` / `PLAY_STATE(PLAY)` / `LOAD_MEDIA` 会直接调用 `localPlayer.play()` 在首页重新拉起声音。 |
| **A3** | **P1 高危** | **全平台**（Android / iOS 转场尤为明显） | [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L747-L751)<br>[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L376-L386)<br>[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L651-L673) | 1. `MaterialPageRoute` 返回动画耗时 ~300ms，`dispose()` 直到动画结束才执行，仅在 `dispose()` 停播会产生 300ms 尾音；需在已注册的 `PopEntry.onPopInvokedWithResult(didPop: true)` 第 0 帧立刻停播；<br>2. 核查 `media_kit-1.2.6` `NativePlayer.stop()` 源码：仅 `stop()` 会下发 `['stop']`, `['playlist-clear']`, `['playlist-play-index', 'none']` 释放解码器、缓冲与音频输出，`pause()` 仍占用流与缓冲；现有 `LocalPlayerController` 缺少公开 `stopPlayback()`，且 `dispose()` 未停播。 |
| **A4** | **P1 平台特有放大** | **Android 特有**（次要影响 iOS/桌面） | [main.dart](../../client/lib/main.dart#L249-L257)<br>[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L724-L728)<br>[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L183-L214)<br>[AndroidManifest.xml](../../client/android/app/src/main/AndroidManifest.xml#L7-L16) | 1. `WatchPage` 退出后 `VideoState` 卸载，其 `pauseUponEnteringBackgroundMode` 观察者注销，导致 Android 锁屏或切其他 App 也**无法**停掉残留声音；<br>2. 在 `WatchPage` 未退出时切后台：`main.dart` 仅调 `setBackgroundPrefetchSuspended` 不暂停播放；`media_kit_video` 默认 `VideoState.didChangeAppLifecycleState` 会绕过 `LocalPlayerController._runGuarded` 调裸 `player.pause()`，在房间模式会误触 `onUserPlayPause(false)` 向全房误发 `PAUSE`/`DETACHED`；<br>3. Android `AndroidVideoController.widListener` 在 Surface 销毁时把 `vo=null, vid=no` 并 `seek(0)` 却保留音频输出；`_useMediaCodec` 回退监听在未递增 `_openId` / 未清 `_outputSeek` 时可能晚到触发 `seek`。 |

### 1.2 主题 B：两个测试源不打包进正式安装包 — 精准落点清单

> **关键核实**：[client/pubspec.yaml](../../client/pubspec.yaml#L32-L33) **没有任何 `assets:` 声明**。这两个测试源并非 Flutter asset 文件，而是直接以 Dart 源码常量编译进 APK（`libapp.so`）与 Windows EXE（`app.so`），并在首启运行时默认注入首页与扩展中心。

| 测试源 | 生产代码中的确切位置（文件 + 行号） | 影响说明 | 仓内非客户端目录（保留服务 CI） |
| --- | --- | --- | --- |
| **测试源 #1：`mock_vod_demo`**（`公开测试流演示源` / `内置片库`：Big Buck Bunny、Sintel、Tears of Steel + 11 条公开测试流 URL） | • [plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L90) (`builtInDemoId`)<br>• [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L335-L341) (`builtInDemoManifest`)、[L792](../../client/lib/features/plugins/plugin_hub_controller.dart#L792)、[L805](../../client/lib/features/plugins/plugin_hub_controller.dart#L805)、[L825-L870](../../client/lib/features/plugins/plugin_hub_controller.dart#L825-L870)、[L2957-L2982](../../client/lib/features/plugins/plugin_hub_controller.dart#L2957-L2982)<br>• [solo_hero_section.dart](../../client/lib/features/home/widgets/solo_hero_section.dart#L63-L250) (`builtInCatalog` & `_builtInStreamMap`)<br>• [home_hub_page.dart](../../client/lib/features/home/home_hub_page.dart#L685)、[L838](../../client/lib/features/home/home_hub_page.dart#L838)、[L1081](../../client/lib/features/home/home_hub_page.dart#L1081)、[L2704](../../client/lib/features/home/home_hub_page.dart#L2704)、[L2888](../../client/lib/features/home/home_hub_page.dart#L2888)、[L3261](../../client/lib/features/home/home_hub_page.dart#L3261)<br>• [video_detail_page.dart](../../client/lib/features/home/video_detail_page.dart#L107-L148)<br>• [room_media_switcher_sheet.dart](../../client/lib/features/rooms/widgets/room_media_switcher_sheet.dart#L416-L429)<br>• [episode_selector_sheet.dart](../../client/lib/features/watch_room/widgets/episode_selector_sheet.dart#L28)<br>• [main.dart](../../client/lib/main.dart#L112-L116)<br>• [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L791-L810)、[L1342-L1354](../../client/lib/core/plugin/plugin_repository_service.dart#L1342-L1354)<br>• [sources_tab_view.dart](../../client/lib/features/plugins/widgets/sources_tab_view.dart#L226)、[extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L880)、[extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart#L366)、[extension_meta_badges.dart](../../client/lib/features/plugins/widgets/extension_meta_badges.dart#L106) | 直接在「发现」首页展示 3 部测试影片，并在「扩展 → 图源 / 扩展」固定显示不可卸载的「公开测试流演示源」。 | `plugins-repo/examples/mock_vod_demo.js`、`plugins-repo/index.json`（不位于 `client/`，不打进客户端包，继续服务 `Makefile` `test-plugins` 与 `e2e-smoke`）。 |
| **测试源 #2：`mock_comic_demo`**（`离线漫画演示源`：内嵌 ~30 KB JS + 10 帧 Base64 PNG；另含 `ComicHubController.builtInDemoComics` 5 本演示漫画） | • [原 comic_demo.dart，现为测试夹具](../../client/test/fixtures/comic_demo_fixture.dart) (`comicDemoSource`)<br>• [main.dart](../../client/lib/main.dart#L49-L51)、[L227](../../client/lib/main.dart#L227) (`initializeComicDemo`)<br>• [comic_library.dart](../../client/lib/features/comic/comic_library.dart#L16-L33)、[基线 L235-L260](https://github.com/niancapy/Cadence/blob/77e6106d80091da0ee4f49793d89b6af6e7ab3c2/client/lib/features/comic/comic_library.dart#L235-L260)<br>• [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L1119-L1124) (`importComicDemo`)<br>• [comic_hub_controller.dart](../../client/lib/features/comic/comic_hub_controller.dart#L83)、[基线 L431-L630](https://github.com/niancapy/Cadence/blob/77e6106d80091da0ee4f49793d89b6af6e7ab3c2/client/lib/features/comic/comic_hub_controller.dart#L431-L630) (`builtInDemoComics`)<br>• [room_media_switcher_sheet.dart](../../client/lib/features/rooms/widgets/room_media_switcher_sheet.dart#L435-L445) | 首次启动自动导入 `local://custom::mock_comic_demo` 并落盘至 `SharedPreferences`，在「发现」展示《沿河》《星夜列车》，在「扩展 → 已安装」展示「离线漫画演示源」。**注意**：[comic.test.js](../../plugins/test/comic.test.js#L23-L25) 会读取 `comic_demo.dart` 做逐字节对拍，迁移至 `client/test/fixtures/comic_demo_fixture.dart` 时须同步更新该测试路径。 | `plugins/repo/examples/mock_comic_demo.js`、`plugins/repo/comic-index.json`（不位于 `client/`，不打进客户端包，继续服务 `Makefile` `test-plugins`）。 |

> **说明**：[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L603) 与 [local_comic_controller.dart](../../client/lib/core/comic/local_comic_controller.dart#L136) 中对 `mock_comic_demo` 的 PNG Data URI 格式校验属于纯白名单校验逻辑（不含任何内嵌测试数据或脚本，也不会注册任何源），继续保留以支撑回环单测对 `plugins/repo/examples/mock_comic_demo.js` 的离线校验契约。

### 1.3 主题 C：默认内置两个官方 HTTPS 订阅源 — 现状与关键隐患诊断

| 核查项 | 现状源码位置 | 审计发现与设计要求 |
| --- | --- | --- |
| 首启订阅逻辑 | [main.dart](../../client/lib/main.dart#L224-L236)<br>[plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L885-L982) | 当前仅加载本地 `SharedPreferences` 已保存仓库，新装客户端默认 0 个扩展仓，用户需手动粘贴 URL。需在 `_initializeLibrary()` 恢复本地后后台非阻塞触发一次性默认双仓种子化。 |
| 两官方仓共存隔离性 | [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L519-L567)<br>[plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L834)<br>[extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L244-L280) | 核心存储键 `plugin.index:<repoUrl>`、安装/启停/置顶键 `'$repoUrl::$pluginId'` 与筛选 `ValueKey('store_repo_filter_${repo.repoUrl}')` 均严格按完整 `repoUrl` 隔离。两仓均含相同的 33 个视频源 `pluginId` 时**底层零冲突、互不覆盖、各自独立安装/卸载/启停**。 |
| **关键 UI 消歧发现** | [tools/vod-converter/cli.mjs](../../tools/vod-converter/cli.mjs#L409-L413)<br>[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart#L831-L835)<br>[extension_repos_sheet.dart](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L738-L775)<br>[extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L1290-L1308) | `tools/vod-converter/cli.mjs` 的 `--merge-into` 写出 `video-index.v2.json` 时直接复制了 `index.v2.json` 的 `repo` 对象，因此两仓的 `repo.name` 与 `host`（`raw.githubusercontent.com`）均完全相同！若不消歧，用户在仓库管理页和扩展筛选胶囊里会看到两个同名仓库。必须在客户端展示层对双官方仓（及任意同名不同 URL 仓库）做清晰名称消歧，并在仓库卡片副标题区分索引文件名（如 `raw.githubusercontent.com/…/index.v2.json` vs `…/video-index.v2.json`）。 |

---

## 二、总体技术方案与冻结跨 Track 契约

### 2.1 主题 A 根治方案：退出零发声硬闸门 + 全平台生命周期统一收口

```mermaid
flowchart TD
    Exit["退出播放页路径\n(返回钮 / Android 返回键 / 报错取消 / 房内返回)"] --> Pop0["第 0 帧：WatchPage.onPopInvokedWithResult(didPop: true)\n若非同路由切漫画，同步触发 stopPlayback()"]
    Pop0 --> Disp["动画结束：WatchPage.dispose()\n幂等双保险（跳过同路由 video -> comic）"]
    Disp --> RouteExit["路由返回：HomeHubPage._pushWatchPage 尾部\n保留错误记录 -> detachToSoloMode(silent: true) -> await stopPlayback()"]
    RouteExit --> Gate["LocalPlayerController.stopPlayback()\n1. 先落盘当前进度 & 递增 _openId++ 清理 _outputSeek/_waiting/_prefetch/temporarySpeed\n2. 置 _unloaded = true，解绑 _currentAuthorization\n3. _runGuarded: pause() -> setVolume(0) -> stop() -> 恢复原音量(若无新 open)"]
    Bg["App 切后台\n(paused / hidden / detached)"] --> BgPause["WatchPage.didChangeAppLifecycleState\n1. syncSession.notifyAppLifecycle(inBackground: true)\n2. localPlayer.pauseForAppBackground()（走 _runGuarded，不误发房间 PAUSE）\n3. Video(pauseUponEnteringBackgroundMode: false) 防绕过守卫"]
```

**冻结 Dart 契约（Track A 交付，Wave 2 接线调用）**：
1. **`LocalPlayerController`**（[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart)）：
   - `Future<void> stopPlayback({String reason = 'exit'})`：
     - 幂等安全（若已 `_disposed` 直接返回）；
     - 先快照保存进度（在 `stop()` 清零 `position` 前发起 `_persistLocalProgress()`，不阻塞首帧静音）；
     - 同步递增 `_openId++`、置 `_opening = _retrying = false`、置 `_remoteRetryId = null`、置 `_outputSeek = null`、置 `temporarySpeed = null`、调用 `clearPrefetch()`、取消 `_stallTimer`、完成 `_waiting`、解绑 `_currentAuthorization`、置 `_unloaded = true`；
     - 在 `_runGuarded` 内按序执行：保存待恢复音量（优先 `_volumeBeforeComic`，否则当前 `player.state.volume` 记入 `_volumeBeforeStop`，确保不把用户音量永久锁死为 0）→ `player.pause()` → `player.setVolume(0)`（瞬间消除 Android `AudioTrack`/桌面缓冲尾音）→ `player.stop()`（下发 `stop` + `playlist-clear` + `playlist-play-index none`）→ 若 `_openId` 未变更且未 `_disposed`，恢复原音量 `player.setVolume(savedVolume)` 并清空 `_volumeBeforeComic` / `_suspension` / `_volumeBeforeStop`；
     - 在 `_open()` 入口若 `_volumeBeforeStop != null`，在真正 `player.play()` 前恢复该音量，防止连续快速退出重进导致哑音；
     - 在 `LocalPlayerController.dispose()` 中同样先递增 `_openId++`、置 `_unloaded = true` 并在 `_player` 未销毁前触发 `unawaited(player.stop().catchError((_) {}))` 兜底。
   - `Future<void> pauseForAppBackground()`：
     - 若 `_disposed || _unloaded || !isPlaying` 直接返回；
     - 清除 `temporarySpeed`、取消在途重试 `cancelPendingRetry()`、持久化当前进度，并通过 `_runGuarded(() => player.pause())` 暂停播放（因在 `_runGuarded` 内，`inRemoteGuard == true`，绝不触发 `onUserPlayPause(false)`，完全兼容既有 `watch_buffering_ux_test.dart` 房间 `BACKGROUND` 语义）。
2. **`SyncSessionController`**（[sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart)）：
   - `void detachToSoloMode({bool silent = false})`：默认 `silent = false` 保持 100% 向后兼容；`silent = true` 时不弹「继续单人本地播放」提示，供退出房间播放路由时静默断连；
   - `_playAuthorized()` 与 `_handlePlayAt` 定时回调中增加 `if (comic._background) return;` 防护，杜绝 App 已在后台时被晚到 `PLAY_AT` 唤醒出声。
3. **`WatchPage`**（[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart)）：
   - `Video(..., pauseUponEnteringBackgroundMode: false)`：关闭 `media_kit_video` 内部绕过 `_runGuarded` 的裸 `player.pause()`，统一交由 `WatchPage.didChangeAppLifecycleState` 管理；
   - `onPopInvokedWithResult(bool didPop, Object? result)`：当 `didPop == true` 且 `!widget.syncSession.comic.active && !widget.syncSession.comic.promoting` 时，同步触发 `unawaited(widget.localPlayer.stopPlayback(reason: 'watch_pop'))`；
   - `dispose()`：无条件清理预解析、取消重试/在途打开；若 `!widget.syncSession.comic.active && !widget.syncSession.comic.promoting`，幂等调用 `unawaited(widget.localPlayer.stopPlayback(reason: 'watch_dispose'))`；
   - `didChangeAppLifecycleState(AppLifecycleState state)`：先调用 `widget.syncSession.notifyAppLifecycle(inBackground: state != AppLifecycleState.resumed)`，并在 `state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached` 时调用 `unawaited(widget.localPlayer.pauseForAppBackground())`（不拦截 `AppLifecycleState.inactive`，兼容系统通知栏/弹窗与既有 `mihon_r3_review_regressions_test.dart`）。

### 2.2 主题 B 清理方案：生产二进制零测试源 + 夹具边界收口

1. **彻底清零生产代码中的测试源数据与默认注入**：
   - 删除 `client/lib/core/plugin/comic_demo.dart` → 迁至 [client/test/fixtures/comic_demo_fixture.dart](../../client/test/fixtures/comic_demo_fixture.dart)，同步更新 [plugins/test/comic.test.js](../../plugins/test/comic.test.js#L23) 对拍路径。
   - 清空生产 `LocalCatalogItem.builtInCatalog`（改为 `const []`，`_builtInStreamMap` 彻底移除）并将测试影片夹具迁至 `client/test/fixtures/demo_catalog_fixtures.dart`；`LocalCatalogItem` 类本身保留，继续承载外部视频详情页与书架的视图模型。
   - 清空生产 `ComicHubController.builtInDemoComics`（构造参数 `List<ComicShelfEntry> initialComics = const []`，默认空书架）并将 5 本测试漫画迁至 `client/test/fixtures/demo_comic_fixtures.dart`。
   - `PluginHubController`：移除 `installedPlugins` / `allPlugins` 中默认硬编码的 `builtInDemoManifest`（生产默认 0 个内置测试源；如个别底层授权测试需要模拟旧版空仓视频源，可通过显式注册本地插件或测试夹具注入）。
   - `PluginRepositoryService`：移除 `comic_demo.dart` 导入与 `importComicDemo()` 方法。
   - `comic_library.dart`：移除 `initializeComicDemo()` 与 `restoreComicLibrary()` 中对 `mock_comic_demo` 的自动搜书填充；新增一次性升级清理函数：
     ```dart
     Future<void> cleanupLegacyAutoComicDemo(PluginHubController plugins)
     ```
     仅当旧标记 `cadence_comic_demo_initialized == true` 且 `cadence_legacy_comic_demo_cleaned_v1 != true` 且存储健康时，若存在 `local://custom::mock_comic_demo` 自动副本则静默移除，随后写入 `cadence_legacy_comic_demo_cleaned_v1 = true`（保证老用户覆盖升级 `v0.3.1` 后自动清除旧测试源，且绝不干扰用户后续自行导入的脚本）。
2. **首次启动空发现页优雅引导（零测试源 + 零空白困惑）**：
   - 当「发现 → 全部 / 影视 / 漫画」尚无收藏与历史记录时，展示简洁 Material 3 空态引导卡（标题「还没有浏览或收藏的内容」+ 引导语「已内置官方扩展仓库，前往「扩展」安装喜欢的影视或漫画源即可开始浏览」+ `FilledButton.tonal`「前往扩展探索」跳转至「扩展」页）；
   - `EpisodeSelectorPanel`（`quickCatalog` 默认 `const []`）与 `RoomMediaSwitcherSheet` 不再回退展示 `builtInCatalog` / `builtInDemoComics`，空态引导用户搜索已启用扩展或前往扩展中心安装。

### 2.3 主题 C 内置双官方源方案：一次性种子 + 防删库回弹 + 双仓展示消歧

**冻结两个官方内置 HTTPS 订阅源（唯一真源 `client/lib/core/plugin/default_extension_repos.dart`）**：
1. 全量扩展仓（漫画 + 影视）：
   `https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json`
2. 纯视频扩展仓（仅影视）：
   `https://raw.githubusercontent.com/niancapy/cadence-extensions/main/video-index.v2.json`

**冻结 Dart 契约（Track C 交付，Wave 2 接入 `main.dart` 与 `PluginHubController`）**：
```dart
class DefaultExtensionRepos {
  static const String fullCatalogUrl =
      'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json';
  static const String videoOnlyUrl =
      'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/video-index.v2.json';
  static const List<String> urls = [fullCatalogUrl, videoOnlyUrl];
  static const String seededUrlsStorageKey = 'cadence_seeded_default_repos_v1';

  /// 清晰区分两官方仓及任意同名不同 URL 的仓库展示名。
  static String resolveDisplayName(
    RepoMetadata metadata,
    Iterable<RepoMetadata> allRepositories,
  );

  /// 同 host（如两个 raw.githubusercontent.com 仓库）时展示可读路径尾段，否则展示 host。
  static String formatRepoSubtitle(
    String repoUrl,
    Iterable<String> allRepoUrls,
  );
}

class DefaultExtensionRepoSeeder {
  /// 一次性非阻塞种子化：
  /// 1. 存储损坏（isStorageCorrupted == true）时直接跳过，零写入；
  /// 2. 已存在于 seededUrlsStorageKey 中的 URL 永不再加回（尊重用户删库撤权）；
  /// 3. 已在 existingRepoUrls 中的默认仓（老用户升级场景）直接记入 seededUrlsStorageKey，不覆盖已有状态；
  /// 4. 缺失的默认仓经 subscribeRepository 静默拉取索引（HTTPS 强校验 + Spec v2 0 脚本下载 + NSFW 默认关闭），
  ///    仅成功后记入 seededUrlsStorageKey；首启断网失败时不标记，下次有网启动自动补齐。
  Future<DefaultRepoSeedReport> seedIfNeeded({
    required Future<SharedPreferences> Function() prefsProvider,
    required Iterable<String> existingRepoUrls,
    required bool isStorageCorrupted,
    required Future<void> Function(String repoUrl) subscribeRepository,
    List<String> defaultUrls = DefaultExtensionRepos.urls,
  });
}
```

- **离线测试零污染保证**：
  - `PluginHubController.loadSavedRepositories()` 与 `HomeHubPage` 自身**绝不**自动发起真实外网种子请求；
  - 仅在 `CadenceApp`（`client/lib/main.dart`，新增可选参数 `bool enableDefaultRepoSeeding = true`）的 `_initializeLibrary()` 中，在 `await _pluginHub.loadSavedRepositories()` 与 `await cleanupLegacyAutoComicDemo(_pluginHub)` 之后以 `unawaited(...)` 非阻塞调用 `DefaultExtensionRepoSeeder.seedIfNeeded(...)`；
  - 所有单元测试与 Widget 测试离线高速运行，零外网依赖。
- **双仓展示名消歧策略**：
  - 若 `repoUrl == DefaultExtensionRepos.fullCatalogUrl`：名称缺失或与 `videoOnlyUrl` 同名时展示 `Cadence 官方扩展仓（全量）`（或 `<rawName>（全量）`）；
  - 若 `repoUrl == DefaultExtensionRepos.videoOnlyUrl`：名称缺失或与 `fullCatalogUrl` 同名时展示 `Cadence 官方影视仓（纯视频）`（或 `<rawName>（纯视频）`）；
  - 通用兜底：若任意两仓 `displayName` 碰撞，自动追加 URL 末段文件名（如 `index.v2.json` / `video-index.v2.json`）消歧；`ExtensionReposPanel` 卡片副标题在多仓同 host 时展示 `host/…/<filename>`，一目了然。

---

## 三、零文件重叠多轨并行拆分（Wave 1 并行 + Wave 2 合流发版）

```mermaid
flowchart LR
    Plan["本计划合入基线"] --> W1A["Wave 1 Track A\n播放器退出停播与全平台生命周期\n(antigravity / codex)"]
    Plan --> W1B["Wave 1 Track B\n移除正式包两测试源与夹具隔离\n(codex / antigravity)"]
    Plan --> W1C["Wave 1 Track C\n双官方订阅源种子与展示消歧 + 文档\n(antigravity / codex)"]
    W1A --> W2["Wave 2 集成合流\n3 处极薄接线(~25 行) + E2E 回归 +\n全量 make verify + REVIEW.md 终审 +\nv0.3.1 构建 APK & Windows ZIP"]
    W1B --> W2
    W1C --> W2
```

### 3.1 文件归属隔离表（Wave 1 三轨 100% 零文件重叠）

| 轨道 | 独占修改 / 新增 / 删除文件清单 | 严禁触碰文件 | 独立验证命令 |
| --- | --- | --- | --- |
| **Wave 1 · Track A**<br>播放器退出停播与全平台生命周期 | • 修改：`client/lib/core/player/local_player_controller.dart`<br>• 修改：`client/lib/features/watch_room/watch_page.dart`<br>• 修改：`client/lib/core/sync/sync_session_controller.dart`<br>• 修改：`client/test/features/test_helpers.dart`（为 `FakePlayer` 补全 `stop()` 与调用计数）<br>• 新增：`client/test/core/player/player_exit_audio_stop_test.dart`<br>• 新增：`client/test/features/watch_room/watch_exit_audio_regression_test.dart` | 严禁触碰 `main.dart`、`home_hub_page.dart`、`plugin_hub_controller.dart`、`pubspec.*` 及 Track B/C 清单内任何文件 | `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/player/ test/core/sync/ test/features/watch_room/ test/features/playback_wiring_test.dart` |
| **Wave 1 · Track B**<br>移除正式包两个测试源 + 夹具边界清理 | • 删除：`client/lib/core/plugin/comic_demo.dart`<br>• 新增：`client/test/fixtures/comic_demo_fixture.dart`、`client/test/fixtures/demo_catalog_fixtures.dart`、`client/test/fixtures/demo_comic_fixtures.dart`、`client/test/features/plugins/no_builtin_demo_sources_test.dart`<br>• 修改：`client/lib/main.dart`（仅移除 `comic_demo.dart` / `initializeComicDemo` / `isBuiltInPlugin` 并接入 `cleanupLegacyAutoComicDemo`）<br>• 修改：`client/lib/core/plugin/plugin_repository_service.dart`<br>• 修改：`client/lib/features/comic/comic_library.dart`、`client/lib/features/comic/comic_hub_controller.dart`<br>• 修改：`client/lib/features/home/widgets/solo_hero_section.dart`、`client/lib/features/home/home_hub_page.dart`、`client/lib/features/home/video_detail_page.dart`<br>• 修改：`client/lib/features/rooms/widgets/room_media_switcher_sheet.dart`、`client/lib/features/watch_room/widgets/episode_selector_sheet.dart`<br>• 修改：`client/lib/features/plugins/plugin_hub_controller.dart`、`client/lib/features/plugins/widgets/sources_tab_view.dart`、`client/lib/features/plugins/widgets/extensions_tab_view.dart`、`client/lib/features/plugins/widgets/extension_details_panel.dart`、`client/lib/features/plugins/widgets/extension_meta_badges.dart`<br>• 修改：`plugins/test/comic.test.js` 与依赖旧内置演示源的既有 `client/test/**`（**明确不含** `client/test/features/test_helpers.dart`） | 严禁触碰 Track A 清单（含 `test_helpers.dart`、`local_player_controller.dart`、`watch_page.dart`、`sync_session_controller.dart`）、Track C 清单（`default_extension_repos.dart`、`extension_repos_sheet.dart`、文档）及 `pubspec.*` | `node --test plugins/test/*.test.js` + `cd client && flutter analyze --no-pub && flutter test --no-pub` |
| **Wave 1 · Track C**<br>内置双官方订阅源 + 展示消歧 + 文档 | • 新增：`client/lib/core/plugin/default_extension_repos.dart`<br>• 修改：`client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>• 新增：`client/test/core/plugin/default_extension_repos_test.dart`<br>• 修改：[extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md)、[ui-design.md](../architecture/subsystems/ui-design.md)、[README.md](../../README.md) | 严禁触碰 `main.dart`、`plugin_hub_controller.dart`、`home_hub_page.dart`、`pubspec.*` 及 Track A/B 清单内任何文件 | `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/default_extension_repos_test.dart test/features/plugins/extension_repos_and_details_ui_test.dart` + `node scripts/rule-index.mjs check` |
| **Wave 2 · 集成收口与发版**<br>合流 + 审阅 + `v0.3.1` 构建 | • 合并 Track A + B + C（零冲突）<br>• 极薄接线（3 处 ~25 行）：<br>  1. `client/lib/main.dart`：`CadenceApp(enableDefaultRepoSeeding: true)` 在 `_initializeLibrary()` 后台调用 `DefaultExtensionRepoSeeder.seedIfNeeded`<br>  2. `client/lib/features/home/home_hub_page.dart`：`_pushWatchPage` 退出路由尾部调用 `detachToSoloMode(silent: true)` + `await widget.localPlayer.stopPlayback(reason: 'watch_route_popped')`<br>  3. `client/lib/features/plugins/plugin_hub_controller.dart`：`metadataForRepo` 接入 `DefaultExtensionRepos.resolveDisplayName`<br>• 新增：`client/test/e2e_v031_release_regressions_test.dart`<br>• 发版版本号更新：`client/pubspec.yaml` 仅改 `version: 0.3.0+1` → `version: 0.3.1+2`（零 `assets:`、零新依赖、`pubspec.lock` 零改动） | 不推远端、不改服务端协议、不新增依赖 | 全量 `make verify` → 独立只读 [REVIEW.md](../../REVIEW.md) 终审 → `node --test scripts/release-naming.test.mjs` → JDK 21 + `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false` 构建 Android Release APK 与 Windows Release ZIP |

---

## 四、自动化回归测试矩阵（防退化硬门禁）

### 4.1 Track A 播放器退出停播回归（必须全部实跑通过）
1. **播放中点击返回钮（`watch_back_btn`）**：断言第 0 帧即触发 `pause()` + `setVolume(0)` + `stop()`、`isPlaying == false`、音量自动恢复原值（下次进入不哑音）、退出后零后续 `open()`/`play()`。
2. **Android 系统返回键 / 预测式返回（`Navigator.maybePop()`）**：在非全屏态立即停播；在全屏态先退出全屏（保留播放），再次返回才退出并停播（兼容 `LESSONS.md` 原生全屏返回规则）。
3. **在途异步竞态退出**：
   - 正在 `resolveStream` / `player.open()` / `_waitForDuration()` 期间退出播放页，解析完成后零 `player.play()`、零音频输出；
   - 正在 `retryCurrentStream()` 卡顿重试期间退出播放页，重试被取消且零 `play()`；
   - 正在播放尾声触发下一集预解析/自动连播瞬间退出，预解析取消且不拉起下一集。
4. **房间模式退出与 `PLAY_AT` / `PLAY_STATE` / `SYNC_TICK` 晚到防护**：
   - 在 `PLAY_AT` 倒计时期间退出播放页，定时器到期后零 `play()`；
   - 路由 Pop 退出房间后，房间远端推送 `PLAY_STATE(PLAY)` / `LOAD_MEDIA` 零拉起本地播放，同时本地保存的房间凭证完好保留；
   - **同路由跨媒体切换（`video → comic`）不误伤**：切到漫画时 `WatchPage` 卸载但房间不断连、视频走 `suspendForCrossMedia()` 静音挂起，切回同集仍可复用并恢复原音量。
5. **App 切后台（`paused` / `hidden` / `detached`）**：
   - 独看与房间均经 `_runGuarded` 暂停播放不发声；
   - 房间模式 `socket.sent` 严格仅发 `BACKGROUND`（切回前台发 `ONLINE`/`CLIENT_READY`），**绝不**误发 `PAUSE` 或 `DETACHED`；
   - `AppLifecycleState.inactive` 不误暂停（兼容系统弹窗与既有 `mihon_r3_review_regressions_test.dart`）。

### 4.2 Track B 生产包零测试源回归
1. **静态构建源码红线测试（`no_builtin_demo_sources_test.dart`）**：
   - 全新构造 `PluginHubController()`、`ComicHubController()` 与 `HomeHubPage`，断言 `installedPlugins` / `allPlugins` / `allComics` / `LocalCatalogItem.builtInCatalog` **全部为空**，界面零「公开测试流演示源」「离线漫画演示源」「Big Buck Bunny」「Sintel」「Tears of Steel」「沿河」「星夜列车」「白昼钟楼」文案；
   - 断言 `client/lib/core/plugin/comic_demo.dart` 文件不存在，且 `client/lib/**` 中零引用 `mux.dev` / `media.w3.org/2010/05/` / `unified-streaming.com`。
2. **老用户升级一次性清理回归**：预置 `SharedPreferences` 旧标记 `cadence_comic_demo_initialized: true` 与 `local://custom::mock_comic_demo`，运行 `cleanupLegacyAutoComicDemo` 后该测试源被移除且写入 `cadence_legacy_comic_demo_cleaned_v1: true`；再次运行且用户手工导入同名脚本时不再误删。
3. **Node 契约与全量 Flutter 测试**：`node --test plugins/test/*.test.js` 通过（指向 `client/test/fixtures/comic_demo_fixture.dart`），全部 1,017+ 项 Flutter 测试通过且零 `skip`、零断言弱化。

### 4.3 Track C 双官方订阅源回归（100% 离线 mock `Dio`）
1. **首启双仓种子**：首次启动同时订阅 `index.v2.json` 与 `video-index.v2.json`，断言仅发起 **2 次索引 GET**、**0 次脚本下载**、**0 次 QuickJS 执行**；`showNsfw == false` 时成人源完全隐藏且不计入可见数。
2. **删库防回弹**：用户删除纯视频仓或两仓全删后模拟冷重启，断言已删仓库**绝不再加回**。
3. **老用户无损升级补齐**：预置老用户已订阅 `index.v2.json` 且已安装/置顶某扩展，升级后自动补齐 `video-index.v2.json` 且既有已装扩展、启停状态与置顶记录 100% 原样保留。
4. **断网首启可自愈 + 损坏存储零覆写**：首次无网失败时不写入 `seededUrlsStorageKey`，下次联网自动补齐；`hasCorruptedReposStorage == true` 时完全跳过零写入。
5. **双仓同名 33 视频源共存隔离与展示消歧**：两仓同时返回相同 `repo.name` 与 33 个同 ID 视频源时，展示名自动清晰区分（无重名胶囊/重名卡片），且各自 `(repoUrl, pluginId)` 安装、卸载、启停、置顶互不干扰。

---

## 五、`client/pubspec.yaml` 与发版构建核对

- **`assets:`**：无需改动（原本就为空，测试源完全通过删除/迁移 Dart 源码清除）。
- **第三方依赖 & `client/pubspec.lock`**：**零新增依赖，`client/pubspec.lock` 零变更**。
- **版本号升级（仅在 Wave 2 合流并完成 `REVIEW.md` 终审后执行）**：
  - 将 [client/pubspec.yaml](../../client/pubspec.yaml#L4) 从 `version: 0.3.0+1` 更新为 `version: 0.3.1+2`；
  - 校验 `node scripts/release-naming.mjs version` 输出 `v0.3.1`，产物命名自动对齐：
    - `cadence-client-v0.3.1-android-universal.apk`
    - `cadence-client-v0.3.1-windows-x64.zip`
  - 本机 Windows 构建 Android APK 时严格遵循 [LESSONS.md](../../LESSONS.md) 与 `AGENTS.md`：确认 `JAVA_HOME` 指向含 `javac` 的 JDK 21，并在当前 PowerShell 设置 `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`。

---

## 六、Wave 2 独立只读 `REVIEW.md` 对抗性审阅清单

Wave 2 合流后、构建 `v0.3.1` 安装包前，另起干净只读上下文逐条核查以下对抗点：
1. **退出后音频残留与音量哑音**：快速「进播放 → 秒退 → 立刻再进」时，前一次 `stopPlayback()` 的 `setVolume(0) -> stop() -> restore` 会不会把新一次 `_open()` 的音量覆写回 0？（必须按 `_openId` 守护音量恢复！）
2. **同路由 `video ↔ comic` 与热升级红线 1**：房内视频切漫画时 `WatchPage.dispose()` 绝不能误触发 `detachToSoloMode()` 或 `stopPlayback()` 破坏复用；独看热升级进房时 `Video` 控件绝不能重建。
3. **Android 退后台与房间状态**：切后台暂停必须走 `_runGuarded`，绝不向房间发送伪 `PAUSE` 或 `DETACHED`；切回前台后房内按 `CLIENT_READY` 正常归队。
4. **Release 二进制零测试源审计**：全局检索 `client/lib/**` 确认零残留 `Big Buck Bunny` / `Sintel` / `Tears of Steel` / `mock_comic_demo` 源码内嵌字符串 / `mux.dev` / `media.w3.org` / `unified-streaming.com`。
5. **双官方源隐私、NSFW 与撤权红线**：首启种子仅拉取索引（0 脚本下载）、`showNsfw == false` 计数不泄漏成人源、用户删仓重启零回弹、老用户升级不覆盖已有订阅与已装插件、`flutter test` 零真实外网请求。

## 下一步与验证命令

- **下一步**：由协调器并发派发 **Wave 1 Track A**、**Track B**、**Track C**（三轨 100% 零文件重叠）→ 合入后执行 **Wave 2**（3 处极薄接线 + E2E 回归 + 全量 `make verify` + 独立只读 [REVIEW.md](../../REVIEW.md) 终审 + 升级 `v0.3.1` 构建新 Android APK 与 Windows ZIP）。
- **验证**：`make verify`、`node scripts/rule-index.mjs check`、`git diff --check main..HEAD`、`git status --short`。
