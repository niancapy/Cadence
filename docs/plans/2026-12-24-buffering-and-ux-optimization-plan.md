# Cadence 视频/漫画缓冲、预加载与加载态体验全面优化施工计划（2026-12-24）

> 架构契约与零文件重叠三轨并行施工交接文档；三轨合入并完成全量 `make verify` 与独立 `REVIEW.md` 审计后归档，不留临时草稿。

- **目标与验收标准**：
  1. **视频链路全面提速与防卡顿**：零新增 `pubspec.yaml` / `pubspec.lock` 依赖，在 `media_kit 1.2.6` 之上建立桌面/移动区分的 3 档安全内存缓冲策略（`省流 / 均衡 / 流畅`）、mpv 弱网断线自动重连、Android 退后台预读防 EOF 保护、`buffered / buffering / bufferingPercentage` 实时暴露、单槽 TTL（90s）下一集流地址预解析，以及与现网 Go 服务端 100% 兼容的弱网共看平滑追平（零暂停风暴、零连环硬跳重缓冲、零协议破坏）。
  2. **漫画链路达到 Mihon 级丝滑阅读**：重构 `ComicImagePreloader` 为滚动分块优先级队列（当前可见页独占最高优先级 → 向后 `N` 页 → 向前 `1..2` 页，有界并发 3）、按页独立 `CancelToken`（快速跳页/切话/撤权毫秒级取消陈旧下载）、共享 keep-alive `Dio` 连接池与字节级下载进度回调、两级安全缓存（Tier-1 解码 `ui.Image` 像素预算 LRU + Tier-2a 内存编码字节 LRU + Tier-2b 仅限非变换纯图的 `SHA-256` 分区临时磁盘缓存）、可重试错误自动指数退避重试，以及读至本话末尾时低优先级**下一话页表 + 前 2–3 页自动预取**（切话秒开）。
  3. **克制高级的加载态 UX 与 5 分类清爽设置**：`WatchPage` 进度条展示真实双层已缓冲区间 + 温和不挡字幕的卡顿缓冲提示/一键重试；`ComicReaderPage` 页级加载进度环、骨架占位、150ms 柔显、脱敏错误卡片与一键重试、末页「下一话已就绪」无缝过渡提示；设置页严守既有 5 大分类，在「视频播放设置」「漫画阅读设置」中各增量 2 项精简实用开关；四尺寸（`390×844` / `844×390` / `320×700` / `1440×900`）与 `< 260×120` 预热视口零溢出。
  4. **严守全部架构与安全红线**：不泄露跨源私有头、插件停用/卸载/退订立即取消在途预加载并清空受影响缓存与磁盘分区、`imageTransform` 参数与变换产物严禁落盘、视频单 `Player`/`Video` 实例不重建、漫画阅读画布不重建、零 Go 服务端协议破坏、全量通过 `make verify`。
- **当前状态**：规划基线为分支 `念念/plan-buffering-ux` @ `a0f4331`，工作树干净。本轮仅交付本施工计划与[开源参考](../architecture/oss-references.md)更新，未改动任何业务代码或依赖锁文件。

## 进度

- [x] 通读 [LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[开源参考](../architecture/oss-references.md)、[客户端播放与同步](../architecture/subsystems/player-sync-client.md)、[漫画阅读与同步](../architecture/subsystems/comic-reader-sync.md)、[界面设计](../architecture/subsystems/ui-design.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md) 与 [REVIEW.md](../../REVIEW.md)。
- [x] 完成 Cadence 现网视频/漫画/同步/设置链路逐行只读诊断与 `media_kit 1.2.6` 原生默认参数核查。
- [x] 隔离拉取并源码级查证 **Mihon**（`@f0c8cca`）、**Kazumi**（`@8574637`）、**PiliPlus**（`@c9e6c2f`）、**Syncplay**（`@49e2a1b`）真实上游实现，提炼可落地机制并同步写入[开源参考](../architecture/oss-references.md)。
- [x] 冻结 Track A / Track B / Track C 之间全部 Dart 接口签名与零重叠文件归属表。
- [ ] Wave 1（并行）：**Track A (`codex`)** 视频缓冲内核、下一集预解析与共看弱网平滑 + **Track B (`codex`)** 漫画 Mihon 级优先级预加载、两级缓存与跨话预取引擎。
- [ ] Wave 2：**Track C (`antigravity`)** 缓冲/加载态 UI/UX、分模块精简设置项与四尺寸 + `<260×120` 回归验证。
- [ ] 集成收口：合入三轨、实跑全量 `make verify`、按 [REVIEW.md](../../REVIEW.md) 独立干净上下文审计并执行 `compound-lessons` 收口。

---

## 一、现状瓶颈诊断 vs 标杆开源项目机制对照表

### 1.1 视频播放与共看弱网链路

| 维度 | Cadence 现网实现与精确瓶颈（文件 / 行号） | 标杆开源项目真实机制（已源码查证） | Cadence 落地改造策略 |
| --- | --- | --- | --- |
| **mpv 缓冲配置与内存预算** | **V1**：[main.dart](../../client/lib/main.dart#L132) 仅调用裸 `Player()`；核查 `media_kit 1.2.6` 源码 `real.dart:2383-2437`，其默认 `bufferSize = 32 MiB`（前/后缓冲各 32 MiB）、`network-timeout = 5`（弱网极易误超时）、`cache-on-disk = yes` 但未设 `demuxer-cache-dir`（非 Linux 平台路径异常），且未设 `cache-secs`、`demuxer-readahead-secs`、`demuxer-hysteresis-secs`、`demuxer-donate-buffer`。 | **Kazumi**（`lib/services/player/playback_cache_policy.dart:9-78`、`lib/pages/player/controller/player_playback_controller.dart:333-348`）：区分低内存与默认档位，通过串行队列动态写入 `demuxer-max-bytes` / `demuxer-max-back-bytes` 而不重建播放器。<br>**PiliPlus**（`lib/utils/storage_pref.dart:853-862`、`lib/plugin/pl_player/controller.dart:893-956`）：按倍速缩放 `cache-secs`，配套设置 `demuxer-hysteresis-secs = cacheSecs / 1.5` 防止缓冲边界抖动。 | 新增 `video_buffer_config.dart`，提供桌面/移动差异化 3 档纯内存缓冲预算（`省流 / 均衡 / 流畅`），显式设置 `cache=yes`、`cache-on-disk=no`（防签名直链落盘与跨平台路径缺陷）、`demuxer-max-bytes`、`demuxer-max-back-bytes`、`cache-secs`、`demuxer-readahead-secs`、`demuxer-hysteresis-secs`、`demuxer-donate-buffer=yes`、`force-seekable=yes`；切档时串行热更新属性，**不重建 `Player`**。 |
| **弱网断线重连 & Android 后台预读** | **V2**：[local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L54-L83) 未配置 FFmpeg/lavf 重连参数（仅依赖 `media_kit` 的 `seg_max_retry=5` 与过短 `network-timeout=5`），MP4/直链断流后无法自动续连；Android 切后台时未挂起预读，系统断网后易耗尽重试触发永久 EOF。 | **Kazumi**（`lib/pages/player/controller/player_playback_controller.dart:245-269`）：Android 退后台时串行写入 `cache-secs=0` 与 `demuxer-readahead-secs=0` 暂停新网络请求，保留已缓冲数据，回前台恢复。<br>**PiliPlus**（`lib/plugin/pl_player/controller.dart:1077-1114`）：监测 `tcp: ffurl_read returned` / `Failed to open https://`，在 `isBuffering && buffered == 0` 时节流提示并允许原地重载当前进度。 | 统一写入 `network-timeout=15` 与 `stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,reconnect_on_network_error=1`；在 `LocalPlayerController.setBackgroundPrefetchSuspended(bool)` 复用 Kazumi 的 Android 后台串行挂起/恢复机制；提供原地保活 `retryCurrentStream()` 从当前毫秒位重试。 |
| **已缓冲区间 & 卡顿态 UI 反馈** | **V3**：`media_kit 1.2.6` 已在 `PlayerStream` 原生暴露 `buffer`、`buffering`、`bufferingPercentage`，但 [local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L72-L83) 与 [watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L291-L307) 完全未订阅；[watch_bottom_controls.dart](../../client/lib/features/watch_room/widgets/watch_bottom_controls.dart#L116-L135) 的 `Slider` 未设 `secondaryTrackValue`，用户看不到已缓冲位置；播中卡顿时无任何缓冲提示。 | **Kazumi**（`lib/pages/player/player_progress_bar.dart:335-343`、`lib/pages/player/player_item.dart:1372-1379`）：进度条三层绘制（底轨 / 已缓冲轨 / 播放轨），缓冲态居中展示轻指示器。<br>**PiliPlus**（`lib/plugin/pl_player/widgets/bottom_control.dart:96-112`、`lib/plugin/pl_player/view/view.dart:1843-1891`）：监听 `stream.buffer` / `stream.buffering`，渲染 `bufferedBarColor` 与含缓冲时长/点击重试的轻量居中缓冲层。 | `LocalPlayerController` 订阅 `buffer` / `buffering` / `bufferingPercentage` 并暴露 `bufferedPosition`、`isBuffering`、`bufferingPercentage`、`isStalled`（持续缓冲 `>= 5s`）；`WatchBottomControls` 为 `Slider` 接入 `secondaryTrackValue` 与 `secondaryActiveTrackColor`（保持 `find.byType(Slider)` 测试兼容）；`WatchPage` 叠放克制的 `VideoBufferingIndicator`（位于字幕安全区上方且与 `PartyBarrierHud` 互斥，卡顿超 5s 显示轻「重试」操作）。 |
| **切集延迟 / 下一集预解析** | **V4**：[watch_page.dart](../../client/lib/features/watch_room/watch_page.dart#L410-L436) 仅在 `completed == true` 后才调用 `_selectEpisode` 触发冷 QuickJS 实例化 + 抓页 + 解析播放地址，连播或手动点下一集存在数秒白等。 | **Mihon / 现代播放器预热模式**：临近尾声预解下一项元数据/直链，严格限定单槽短 TTL 并于换片/撤权时作废。 | 新增内存态单槽 `VideoStreamPrefetcher`（TTL `90s`、容量 `1`），当视频总时长 `>= 60s` 且播放进入最后 `60s` 或 `>= 85%` 时按偏好静默预解同线路下一集流地址；消耗前强制复核 `registrationGeneration` 与 `checkPlaybackAuthorization`，撤权/换片/退页立即取消并清空，绝不落盘或入 WS。 |
| **弱网共看平滑与起播预缓冲** | **V5**：① [local_player_controller.dart](../../client/lib/core/player/local_player_controller.dart#L251-L263) 在 `forSync: true` 时仅等 `duration > 0` 就发 `CLIENT_READY`，HLS 解析出清单但首段 `.ts` 未缓存即放行 `PLAY_AT`，起播立刻卡顿；② [sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart#L571-L586) Timekeeper 缓冲卡顿时仍上报冻结时间戳；③ [sync_session_controller.dart](../../client/lib/core/sync/sync_session_controller.dart#L890-L930) 跟随端短暂卡顿落后 > 2000ms 时立即硬 `seek`，清空 mpv demuxer 引发二次重缓冲死循环；④ Go 服务端 [room.go](../../server/internal/hub/room.go#L147-L160) & [room.go](../../server/internal/hub/room.go#L714-L728) 已支持 `PEER_STATUS: BUFFERING` 自动切换 Timekeeper，客户端却从未发送。 | **Syncplay**（`syncplay/constants.py:72-82`、`syncplay/client.py:434-480`）：① 软调速采用滞回阈值（启动阈值 vs 复位阈值 `SLOWDOWN_RESET_THRESHOLD = 0.1s`）防止边界震荡；② 落后硬快进前需通过 `behindFirstDetected` 持续落后观察期，避免瞬时网络抖动清空缓冲；③ 绝不因单端短卡顿向全房发 `PAUSE` 制造暂停风暴。 | **零服务端协议改动**：① 同步屏障准备增加有界预缓冲等待（`buffer >= position + 1.5s`，上限 `3.0s`，仅对 `NativePlayer` 或显式配置生效，绝不触发服务端 10s 屏障超时）；② 本地播中缓冲持续 `>= 1200ms` 才上报 `PEER_STATUS: BUFFERING`（触发服务端无缝切走 Timekeeper，严禁发 `PAUSE`），恢复后回发 `ONLINE`；③ Timekeeper 在 `isBuffering` 期间抑制 `PROGRESS_TICK`；④ 跟随端在 `isBuffering` 期间及恢复后 `1500ms` 宽限期内暂缓硬 `seek`，将 `2000..4500ms` 区间升级为 `1.08×` 软追平并加 `200ms` 滞回复位，仅超 `4500ms` 或持续落后 `>= 3000ms` 才执行硬跳（显式远端 `SEEK`/`PAUSE`/`PLAY_AT` 仍即时生效）。 |

### 1.2 漫画阅读预加载、缓存与跨话预取链路

| 维度 | Cadence 现网实现与精确瓶颈（文件 / 行号） | 标杆开源项目真实机制（已源码查证） | Cadence 落地改造策略 |
| --- | --- | --- | --- |
| **翻页预加载窗口 & 优先级并发** | **M1**：[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart#L80-L115) 窗口固定死为可见页 ±1（`visible.last + 1`、`visible.first - 1`），且 `if (!_visible.contains(page) && _pending.any(_window.contains)) return;` 将预取压成全局串行并发 1；条漫一屏可跨 2–3 张图，快翻必见转圈。 | **Mihon**（`app/src/main/java/eu/kanade/tachiyomi/ui/reader/loader/HttpPageLoader.kt:88-96, 173-224`）：`loadByRollingChunked(page.index, 1, 5)` 将优先级排为 `index`（首块独占连接）→ `index+1` → `index-1` → `index+2..last` → `index-2..0`，并发块大小从 `1` 递进至 `5`；受限模式下窗口收紧为 `(index-1)..(index+4)`（`LIMITED_PAGES_AHEAD = 4`）。 | 升级为可配置窗口（向后 `N ∈ {2, 4, 6}` 默认 `4`，向前 `1` 页，双页下自动扩展至相邻对开）+ 滚动优先级调度器：**可见页（最高优先级，最多并发 2）** → 完成后/有余量才调度 **后 `1..N` 页 → 前 `1` 页 → 下一话首页（最低优先级）**，总在途并发上限固定 **3**，杜绝压垮站点触发 HTTP 429。 |
| **跳页/切话/撤权任务取消** | **M2**：[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart#L19,L32,L80-L100) 全话共用单个 `CancelToken`，仅在 `invalidate()`（切话/撤权）时取消；用户在同话内快拖进度条或连续跳页时，旧页在途 HTTP 下载**永不取消**，持续抢占带宽与内存直到解码后才 `dispose`。 | **Mihon**（`HttpPageLoader.kt:91-96, 267-276`）：维护按页索引的 `downloadJobs[pageIndex]`；每次 `onPageSelected` 计算保留集合 `continueLoading = chunks.take(3)`，立即取消窗口外全部在途下载，并将被取消页状态复位为 `Page.State.Queue`（绝不误报 `Error`）。 | 为每页分配独立 `CancelToken` 与请求代次；每次 `show(pages, visible)` 立即取消不在新有效窗口内的非可见页在途下载，并将其状态归位为 `idle/queued`（绝不标记为错误）；切话、换书或 `registrations` 变更时通过话级与插件级取消令牌毫秒级中止全部在途请求（含下一话预取）。 |
| **HTTP 连接池与下载进度** | **M3**：[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart#L120-L135) 每次调用 `pluginImageBytes` 都新建并 `close()` 一个独立 `Dio()` 实例，彻底放弃 HTTP/1.1 Keep-Alive 与 TLS 会话复用，且无法向 UI 报告字节级下载进度。 | **Mihon**（`source-api/src/main/kotlin/eu/kanade/tachiyomi/source/model/Page.kt:64-85`、`ChapterCache.kt:97-115`）：复用全局 OkHttp 连接池，在流式读取字节时通过 `ProgressListener.update(bytesRead, contentLength)` 实时驱动 `progressFlow`（0–100%）。 | `plugin_http.dart` 改用模块级共享 keep-alive `Dio` 池（保留可注入/重置测试钩子，严格保留每跳 `followRedirects: false`、跨源去私有头与 16 MiB 上限），并在 `_body` 读流循环中支持可选 `onProgress(received, total)` 回调驱动页级进度条。 |
| **内存/磁盘缓存复用与防 OOM** | **M4**：[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart#L93-L97) 一旦离开 3 页窗口即刻 `image.dispose()`，无编码字节缓存、无像素总预算、无磁盘缓存；回翻 2 页就重新走网络与 `imageTransform` 解码，而超长条漫若放宽窗口又缺乏 RGBA 像素上限防 OOM。 | **Mihon**（`app/src/main/java/mihon/data/cache/ChapterCache.kt:34-128`、`core/common/src/main/kotlin/mihon/core/common/cache/TtlDiskCache.kt:32-317`）：`ChapterCache` 分离页表缓存（1h TTL）与图片磁盘缓存（24h TTL），`TtlDiskCache` 用 SHA-256 哈希命名 + 临时文件原子替换（`ATOMIC_MOVE`）防损坏并按写入序自动清理过期条目。 | 落地**两级受控安全缓存**：<br>① **Tier-1 解码 `ui.Image` LRU（含 `imageTransform` 预热复用）**：按估算 RGBA 字节 `w * h * 4` 强制封顶（移动 **64 MiB / 最多 16 张**，桌面 **160 MiB / 最多 32 张**），淘汰窗口外最久未用项时立即 `image.dispose()`；GIF 离窗立即停帧；<br>② **Tier-2a 内存编码字节 LRU**：缓存原始压缩响应字节（移动 **32 MiB**，桌面 **64 MiB**），回翻免重下且快速复解码；<br>③ **Tier-2b 隔离临时磁盘缓存（`ComicDiskImageCache`）**：**仅缓存 `imageTransform == null` 的纯 HTTP/HTTPS 图**（严守 Spec v2.2 变换禁落盘红线），按 `(repoUrl, pluginId)` 分区目录 + `SHA-256` 哈希文件名（零 URL/头明文）+ 临时文件原子替换 + 总容量上限 **128 MiB** + **6h TTL**；撤权/停用/卸载/退订立即清空对应分区与全部内存 Tier！ |
| **失败自动重试与页级加载/重试 UX** | **M5**：[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart#L117-L128) 单次超时或 502 即永久置入 `_errors`，无自动退避重试；[comic_reader_page.dart](../../client/lib/features/comic/comic_reader_page.dart#L1055-L1114) 加载态仅为无进度转圈，且网络图/变换图加载态缺少柔和淡入与骨架占位。 | **Mihon**（`HttpPageLoader.kt:112-125`、`PagerPageHolder.kt:85-106`、`WebtoonPageHolder.kt:129-151`、`ReaderPageError.kt:22-40`）：`Page.State` 五态驱动（`Queue / LoadPage / DownloadImage(progress) / Ready / Error`）；用户点击重试取消旧任务并 `force = true` 绕过缓存重下。 | 区分**可重试瞬态错**（超时、连接中断、HTTP 429/5xx）与**不可重试错**（HTTP 403/404、`FormatException`、图像变换失败、撤权）：前者自动指数退避重试最多 **2 次**（`400ms` → `1200ms`），仍失败输出脱敏中文原因（复用 `PluginFailure`）；手动 `retry(page)` 强制绕过缓存并复位退避；UI 呈现页级状态（排队 / 下载进度环 % / 解码中 / 150ms 柔显 / 一键重试卡片）。 |
| **下一话自动预取 & 过渡体验** | **M6**：[local_comic_controller.dart](../../client/lib/core/comic/local_comic_controller.dart#L80-L143) 无任何跨话预取机制；读完当前话切下一话需串行等待插件解析页表 + 下载首图；[comic_reader_page.dart](../../client/lib/features/comic/comic_reader_page.dart#L883-L895) 条漫 `ListView.builder` 未设 `cacheExtent`（默认仅 250px），且无末页「下一话已就绪」引导。 | **Mihon**（`ReaderViewModel.kt:465-524`、`HttpPageLoader.kt:55-63`）：`preloadNextChapterAfter` 等待当前话关键页完成后在后台预解下一话页表，且预载章节在成为 `activeChapter` 前只加载少量头部页、不抢占当前话带宽。 | `LocalComicController` 新增内存态**单槽跨话预取引擎**（TTL `10 min`，严格禁落盘）：当用户读至本话倒数 3 页内（或短话 `>= 75%`）且**当前可见页全部 `ready`** 时，自动预解下一话页表并以最低优先级预热前 **2–3 页**；切话时复核 `(bookKey, chapterId, registrationGeneration)` + `canReuse`，命中则零等待直出首图；条漫 `cacheExtent` 提至 `1.2 × viewportHeight`，末页展示受控场权门控的「下一话已就绪」轻卡片。 |

---

## 二、零新增 `pubspec.lock` 依赖的工程化升级方案与红线守恒

### 2.1 零依赖核验

全部改造 **100% 复用** [client/pubspec.yaml](../../client/pubspec.yaml) 既有依赖与 Dart/Flutter 标准库，**严禁修改 `client/pubspec.yaml` 与 `client/pubspec.lock`**：
- 视频缓冲与流状态：`media_kit 1.2.6` 已内置 `PlayerConfiguration(bufferSize: ...)`、`NativePlayer.setProperty(...)`、`player.stream.buffer` / `buffering` / `bufferingPercentage`；
- 漫画连接池与下载进度：`dio ^5.7.0` 已内置 Keep-Alive 复用与流式 `ResponseBody` 字节流；
- 缓存键摘要与临时磁盘缓存：`package:crypto ^3.0.6`（SHA-256）+ `dart:io`（`Directory.systemTemp` + 临时文件原子 `rename`）；
- 偏好持久化：`shared_preferences ^2.3.3`（向后兼容扩展既有 `cadence_video_preferences_v1` 与 `cadence_comic_library` JSON）；
- UI 进度与动效：Flutter 原生 `Slider(secondaryTrackValue: ...)`、`AnimatedOpacity`、`CircularProgressIndicator(value: ...)`、`SegmentedButton`。

### 2.2 视频缓冲参数矩阵（桌面 vs 移动安全内存预算）

所有档位均强制设置：`cache=yes`、`cache-on-disk=no`、`demuxer-donate-buffer=yes`、`force-seekable=yes`、`network-timeout=15`、`stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,reconnect_on_network_error=1`。

| 缓冲档位（`VideoBufferProfile`） | 移动前向 `demuxer-max-bytes` | 移动后向 `demuxer-max-back-bytes` | 移动 `cache-secs` / `readahead` / `hysteresis` | 桌面前向 `demuxer-max-bytes` | 桌面后向 `demuxer-max-back-bytes` | 桌面 `cache-secs` / `readahead` / `hysteresis` |
| --- | --- | --- | --- | --- | --- | --- |
| `low`（省流） | `16 MiB` | `8 MiB` | `15s` / `8s` / `10s` | `24 MiB` | `12 MiB` | `20s` / `10s` / `13s` |
| `standard`（均衡 · 默认） | `32 MiB` | `16 MiB` | `30s` / `15s` / `20s` | `64 MiB` | `32 MiB` | `45s` / `20s` / `30s` |
| `high`（流畅） | `64 MiB` | `24 MiB` | `60s` / `30s` / `40s` | `128 MiB` | `48 MiB` | `90s` / `40s` / `60s` |

> **内存上限证明**：即使在最高档位 `high`，移动总 demuxer 内存严格封顶 `88 MiB`（前 64 + 后 24），桌面严格封顶 `176 MiB`（前 128 + 后 48），绝不像 Kazumi 默认 1.5 GiB 依赖磁盘缓存那样在纯内存模式下引发 OOM。`Player` 构造时传入 `standard` 档位的 `bufferSize`；设置加载完毕或用户在设置页切档时，通过串行写入队列热更新当前 `NativePlayer` 属性，**严守红线 1 不重建 `Player` / `Video`**。Android 切入后台时串行置 `cache-secs=0` 与 `demuxer-readahead-secs=0`，切回前台立即恢复当前档位值。

### 2.3 共看弱网平滑状态机（100% 兼容现网 V1/V2 服务端）

```mermaid
stateDiagram-v2
    [*] --> Preparing: LOAD_MEDIA / ROOM_SNAPSHOT(playing|buffering)
    Preparing --> Prebuffering: open() + duration>0 + seek(startMs)
    Prebuffering --> ReadySent: buffer>=pos+1.5s 或 达3s上限 -> 发 CLIENT_READY
    ReadySent --> Playing: 收到 PLAY_AT 定时起播
    Playing --> TransientStall: isBuffering=true (不发 PAUSE, Timekeeper 暂停发 PROGRESS_TICK)
    TransientStall --> Playing: <1.2s 内恢复 (零信令噪音)
    TransientStall --> ReportedBuffering: 持续 >=1.2s -> 发 PEER_STATUS(BUFFERING)
    ReportedBuffering --> PostBufferGrace: isBuffering=false -> 发 PEER_STATUS(ONLINE)
    PostBufferGrace --> Playing: 1.5s 宽限期内优先 1.08x 软追平 (2.0..4.5s); >4.5s 或持续落后>=3s 才硬 seek
```

- **绝对禁止**：任何本地缓冲卡顿都**不得**向房间广播 `PLAY_STATE(PAUSE)`，彻底杜绝弱网暂停风暴；
- **Timekeeper 无缝移交**：利用现网 Go 服务端 [room.go](../../server/internal/hub/room.go#L714-L728) 既有逻辑，上报 `PEER_STATUS: BUFFERING` 后服务端自动调用 `electTimekeeperLocked()` 将时间基准无缝交给其他 `ONLINE/READY` 成员，并在成员抽屉展示「缓冲中…」；
- **软追平滞回**：进入软追平阈值保持 `300 ms`，退出复位阈值收紧至 `200 ms`（防边界反复 `setRate` 抖动）；跟随端 `isBuffering == true` 时暂缓 `SYNC_TICK` 触发的硬跳转（若连续卡顿且落后超 `6000 ms` 仍允许单次硬跳防无限掉队），同时远端显式 `PLAY_STATE(SEEK/PAUSE/PLAY)` 与 `PLAY_AT` 始终拥有最高优先级、不受宽限期延迟。

### 2.4 漫画 Mihon 级优先级预加载与两级缓存架构

```mermaid
flowchart LR
    U["用户翻页/滚动 show(pages, visible)"] --> S["PriorityScheduler (总并发<=3)"]
    S --> C0["取消窗口外非可见页 CancelToken (状态归位 idle/queued)"]
    S --> Q1["P0: 当前可见页 (并发<=2, 最高优)"]
    S --> Q2["P1: 向后 1..N 页 (N=2/4/6)"]
    S --> Q3["P2: 向前 1 页 (双页含前一对开)"]
    S --> Q4["P3: 下一话前 2..3 页 (仅当可见页全 Ready)"]
    Q1 & Q2 & Q3 & Q4 --> T1{"Tier-1 ui.Image LRU\n移动 64MiB/16张 · 桌面 160MiB/32张"}
    T1 -- 命中 --> R["立即渲染 (0ms)"]
    T1 -- 未命中 --> T2a{"Tier-2a 编码字节内存 LRU\n移动 32MiB · 桌面 64MiB"}
    T2a -- 命中 --> DEC["decodeAndTransformPluginImage\n(含像素上限与中间图释放)"]
    T2a -- 未命中 --> T2b{"Tier-2b ComicDiskImageCache\n仅 imageTransform==null 纯 HTTP\nSHA-256键 · 128MiB · 6h TTL"}
    T2b -- 命中 --> DEC
    T2b -- 未命中 --> NET["pluginImageBytes\n共享 Keep-Alive Dio + 跨源去头 + 16MiB 上限 + 进度回调"]
    NET --> T2a
    NET -- 仅纯图 --> T2b
    DEC --> T1
```

### 2.5 安全与架构红线逐条核对表

| 红线 / 历史教训（源自 `invariants.md` / `LESSONS.md` / `extension-spec-v2.md`） | 本方案硬约束与校验落点 |
| --- | --- |
| **红线 1（Local-First & 实例保活）** | 缓冲配置热更新不重建 `Player` / `Video`；漫画缓存与预加载跨 Solo ↔ Duo ↔ Party 复用同一 `ComicImagePreloader` 与画布实例；无网络/离线 `mock_comic_demo` 全部功能可用。 |
| **红线 3（控制流与媒体流分离）** | 视频预解析直链/头、漫画下一话页表/图址/头全部仅驻内存（或 `SHA-256` 哈希名纯图临时字节），**零字段**写入 `LOAD_MEDIA`、`spaces.json`、`SharedPreferences` 或日志。 |
| **红线 6（逐项头透传与跨源重定向去私有头）** | 共享 Keep-Alive `Dio` 池继续走 `plugin_http.dart` 逐跳 `_send`（`followRedirects: false`，最多 5 跳，跨源剥离非安全头）；内存与磁盘缓存键同时包含 `(repoUrl, pluginId, registrationGeneration, url, canonicalHeaders, transformHash)`，同 URL 不同头绝不串图。 |
| **Spec v2.2 `imageTransform` 禁落盘 & 像素上限** | `ComicDiskImageCache` 硬编码拒绝任何 `imageTransform != null` 或 `data:` URI；解码与像素重排继续经 `decodeAndTransformPluginImage`（16 MiB 字节上限、8192×32768 且总像素 ≤ 16,777,216），淘汰或迟到结果立即 `ui.Image.dispose()`。 |
| **Wave 4/5 授权撤权即时阻断** | 监听 `PluginRepositoryService` 的 `registrationGeneration`：插件停用、卸载、退订、更新、重装或关闭 NSFW 开关瞬间，① 取消在途视频预解析并清槽，消费前再查 `checkPlaybackAuthorization`；② 取消本话及下一话全部漫画 `CancelToken`、释放 Tier-1 `ui.Image`、清空 Tier-2a 内存与 Tier-2b 对应 `(repoUrl, pluginId)` 磁盘分区目录。 |
| **UI 布局与冷启保护** | 设置页严守 5 大分类；漫画/视频缓冲提示避让字幕安全区与 Android 48dp 三键导航栏；保留 `< 260×120` 预热视口保护与四尺寸零溢出。 |

---

## 三、冻结的跨轨 Dart 接口契约（Track A / B / C 严禁私改签名）

### 3.1 Track A 导出给 Track C 的冻结签名

1. **`client/lib/core/player/video_buffer_config.dart`**（由 `video_preferences.dart` 统一再导出）：
```dart
enum VideoBufferProfile {
  low,
  standard,
  high;

  String get label => switch (this) {
        VideoBufferProfile.low => '省流',
        VideoBufferProfile.standard => '均衡',
        VideoBufferProfile.high => '流畅',
      };

  String get storageValue => name;

  static VideoBufferProfile fromStorageValue(Object? raw) => switch (raw) {
        'low' => VideoBufferProfile.low,
        'high' => VideoBufferProfile.high,
        _ => VideoBufferProfile.standard,
      };
}
```

2. **`client/lib/core/storage/video_preferences_store.dart`（`VideoPreferences` 扩展，100% 向后兼容）**：
```dart
class VideoPreferences {
  // 既有字段保持不变
  final double defaultSpeed;
  final bool autoPlayNextEpisode;
  final bool rememberSoloProgress;
  final int seekStepSeconds;
  final bool autoHideHud;
  // 本轮新增（缺省 JSON 键时自动回退默认值）
  final VideoBufferProfile bufferProfile;   // 默认 VideoBufferProfile.standard
  final bool preloadNextEpisode;            // 默认 true

  const VideoPreferences({
    this.defaultSpeed = 1.0,
    this.autoPlayNextEpisode = true,
    this.rememberSoloProgress = true,
    this.seekStepSeconds = 10,
    this.autoHideHud = true,
    this.bufferProfile = VideoBufferProfile.standard,
    this.preloadNextEpisode = true,
  });

  VideoPreferences copyWith({
    double? defaultSpeed,
    bool? autoPlayNextEpisode,
    bool? rememberSoloProgress,
    int? seekStepSeconds,
    bool? autoHideHud,
    VideoBufferProfile? bufferProfile,
    bool? preloadNextEpisode,
  });
}
```
JSON 新增键名：`buffer_profile`（`'low' | 'standard' | 'high'`）、`preload_next_episode`（`bool`）。

3. **`client/lib/core/player/local_player_controller.dart` 新增只读属性与方法**：
```dart
Duration get bufferedPosition;          // 最新 demuxer 已缓冲位置（>= Duration.zero）
bool get isBuffering;                   // 来自 player.stream.buffering
double get bufferingPercentage;         // 0.0..100.0，来自 player.stream.bufferingPercentage
bool get isStalled;                     // 播放中连续缓冲 >= 5s（供 UI 展示轻「重试」按钮）
bool get hasPrefetchedNextEpisode;      // 是否已缓存有效下一集流

/// 静默预解析下一集（仅在 videoPreferences.preloadNextEpisode 为 true 时执行；
/// 换片/撤权/disposed 时自动取消，不抛出未捕获异常）。
Future<void> prefetchNextEpisode(
  SharedMediaDescriptor descriptor, {
  PluginRepositoryService? repository,
});

/// 立即取消并清空下一集预解析缓存。
void clearPrefetch();

/// 原地从当前毫秒位重载当前流（保留同一 Player 实例，用于卡顿一键重试）。
Future<void> retryCurrentStream({PluginRepositoryService? repository});
```

### 3.2 Track B 导出给 Track C 的冻结签名

1. **`client/lib/core/comic/comic_models.dart`（`ComicPreferences` 扩展 + 页级/跨话加载状态模型）**：
```dart
enum ComicPageLoadPhase { idle, queued, downloading, decoding, ready, error }

@immutable
class ComicPageLoadState {
  final ComicPageLoadPhase phase;
  final double? progress;       // 0.0..1.0，未知 Content-Length 时为 null
  final int attempt;            // 当前尝试次数（0=首次，1..2=自动退避重试）
  final String? errorMessage;   // 已脱敏中文提示（来自 PluginFailure，绝不含 URL/头）

  const ComicPageLoadState({
    this.phase = ComicPageLoadPhase.idle,
    this.progress,
    this.attempt = 0,
    this.errorMessage,
  });

  bool get isLoading =>
      phase == ComicPageLoadPhase.queued ||
      phase == ComicPageLoadPhase.downloading ||
      phase == ComicPageLoadPhase.decoding;
  bool get isReady => phase == ComicPageLoadPhase.ready;
  bool get isError => phase == ComicPageLoadPhase.error;
}

enum ComicNextChapterPrefetchState { idle, loading, ready, failed }

class ComicPreferences {
  static const List<int> supportedPreloadAheadPages = [2, 4, 6];

  // 既有字段保持不变
  final ComicLayout layout;
  final ComicFit fit;
  final bool singleCover;
  final bool showCornerPageBadge;
  final ComicPaperPreset paperTheme;
  // 本轮新增（缺省 JSON 键时自动回退默认值）
  final int preloadAheadPages;       // 默认 4（合法值 2 / 4 / 6）
  final bool prefetchNextChapter;    // 默认 true

  const ComicPreferences({
    this.layout = ComicLayout.strip,
    this.fit = ComicFit.width,
    this.singleCover = false,
    this.showCornerPageBadge = true,
    this.paperTheme = ComicPaperPreset.followTheme,
    this.preloadAheadPages = 4,
    this.prefetchNextChapter = true,
  });

  ComicPreferences copyWith({
    ComicLayout? layout,
    ComicFit? fit,
    bool? singleCover,
    bool? showCornerPageBadge,
    ComicPaperPreset? paperTheme,
    int? preloadAheadPages,
    bool? prefetchNextChapter,
  });
}
```
`LocalComicStore` JSON 新增键名：`preload_ahead_pages`（`int`，缺失回退 `4`，非法值抛 `FormatException`）、`prefetch_next_chapter`（`bool`，缺失回退 `true`）。

2. **`client/lib/core/comic/comic_image_preloader.dart` & `local_comic_controller.dart` 新增只读属性与方法**：
```dart
// ComicImagePreloader 新增（保留既有 image(page)、error(page)、show(pages, visible)、retry(page)、invalidate() 兼容）
ComicPageLoadState stateOf(ComicPageSource page);
void configure({int? preloadAheadPages, int? maxDecodedBytes, int? maxEncodedBytes});

// LocalComicController 新增
ComicPageLoadState pageState(int index);
ComicNextChapterPrefetchState get nextChapterPrefetchState;
String? get prefetchedNextChapterId;

/// 由 ConnectedComicReader 根据当前目录提供下一话逻辑坐标；传 null 或关闭偏好时立即取消并清空预取。
void setNextChapterHint(ComicMedia? nextChapter);
```

---

## 四、零文件重叠三轨并行施工切分

### 4.1 并行拓扑与文件归属矩阵（严格满足 `A ∩ B = B ∩ C = A ∩ C = ∅`）

- **Wave 1（可 100% 并发执行，零冲突）**：**Track A (`codex`)** 与 **Track B (`codex`)** 在独立 worktree 并行施工并合入基线；
- **Wave 2（消费冻结签名，直跑真实单测）**：**Track C (`antigravity`)** 基于合入后的 Wave 1 施工（若需提前并行，亦可严格按第 3 节冻结签名独立开发，合并时依然零文本冲突）。

| 轨道 / Agent | 专属文件清单（严禁越界修改其他轨道文件） | 核心交付内容 |
| --- | --- | --- |
| **Track A (`codex`)**<br>视频缓冲内核、下一集预解析与共看弱网平滑 | **新增**：<br>- `client/lib/core/player/video_buffer_config.dart`<br>- `client/lib/core/player/video_stream_prefetcher.dart`<br>- `client/test/core/player/video_buffer_and_prefetch_test.dart`<br>- `client/test/core/sync/sync_session_buffering_smoothing_test.dart`<br>**修改**：<br>- `client/lib/core/storage/video_preferences_store.dart`<br>- `client/lib/core/player/local_player_controller.dart`<br>- `client/lib/core/sync/sync_session_controller.dart`<br>- `client/lib/main.dart` | 1. 桌面/移动 3 档纯内存 mpv 缓冲参数与弱网重连（`stream-lavf-o`、`network-timeout=15`、`cache-on-disk=no`），串行热更新不重建 `Player`；<br>2. Android 退后台串行挂起/恢复 demuxer 预读；<br>3. `LocalPlayerController` 暴露 `bufferedPosition` / `isBuffering` / `bufferingPercentage` / `isStalled` / `retryCurrentStream`；<br>4. 单槽 90s TTL `VideoStreamPrefetcher`（撤权/换片/禁用即时失效，消费前复查授权）；<br>5. 同步屏障短时预缓冲（≤3s 封顶，不阻塞假 Player 单测）、1200ms 防抖 `PEER_STATUS: BUFFERING/ONLINE`、Timekeeper 缓冲抑制 `PROGRESS_TICK`、Syncplay 滞回与 1.5s 恢复宽限期软追平。 |
| **Track B (`codex`)**<br>漫画 Mihon 级优先级预加载、两级缓存与跨话预取引擎 | **新增**：<br>- `client/lib/core/comic/comic_disk_image_cache.dart`<br>- `client/test/core/comic/comic_image_preloader_v2_test.dart`<br>- `client/test/core/comic/comic_next_chapter_prefetch_test.dart`<br>- `client/test/core/comic/comic_disk_image_cache_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_http.dart`<br>- `client/lib/core/comic/comic_models.dart`<br>- `client/lib/core/storage/local_comic_store.dart`<br>- `client/lib/core/comic/comic_image_preloader.dart`<br>- `client/lib/core/comic/local_comic_controller.dart`<br>- `client/lib/features/comic/comic_library.dart` | 1. `plugin_http.dart` 复用共享 Keep-Alive `Dio` 池并增加 `onProgress(received, total)`（保留跨源去头、5 跳重定向、16 MiB 上限）；<br>2. `ComicImagePreloader` 重构为 Mihon 滚动优先级队列（可见页最高优 → 后 `N` 页 → 前 1 页 → 下一话最低优，总并发 3）、按页独立 `CancelToken`、离窗立即取消并复位 `queued`；<br>3. Tier-1 `ui.Image` 像素预算 LRU（移 64 MiB/16 张，桌 160 MiB/32 张，淘汰确定 `dispose()`）+ Tier-2a 编码字节内存 LRU（移 32 MiB，桌 64 MiB）+ Tier-2b `ComicDiskImageCache`（仅非变换纯图、`SHA-256` 命名、原子替换、128 MiB/6h TTL、按 `(repoUrl, pluginId)` 分区即时清理）；<br>4. 可重试瞬态错误指数退避重试（2 次：400ms/1200ms），手动 `retry` 绕缓存重下，暴露 `ComicPageLoadState`；<br>5. `LocalComicController` 跨话预取引擎（末 3 页且可见页全 Ready 时预解下一话页表 + 预热前 2–3 页，切话复核授权秒开，撤权全量销毁）。 |
| **Track C (`antigravity`)**<br>缓冲/加载态 UI/UX 与 5 分类精简设置项 | **新增**：<br>- `client/test/features/watch_room/watch_buffering_ux_test.dart`<br>- `client/test/features/comic/comic_loading_ux_test.dart`<br>- `client/test/features/settings/buffering_settings_ux_test.dart`<br>**修改**：<br>- `client/lib/features/watch_room/widgets/watch_bottom_controls.dart`<br>- `client/lib/features/watch_room/widgets/watch_sync_overlays.dart`<br>- `client/lib/features/watch_room/watch_page.dart`<br>- `client/lib/features/comic/comic_ui_models.dart`<br>- `client/lib/features/comic/comic_reader_adapter.dart`<br>- `client/lib/features/comic/connected_comic_reader.dart`<br>- `client/lib/features/comic/comic_reader_page.dart`<br>- `client/lib/features/comic/widgets/comic_reader_hud.dart`<br>- `client/lib/features/settings/settings_hub_page.dart`<br>- `client/lib/features/home/home_hub_page.dart`（仅限独立 demo adapter 偏好同步约 6 行） | 1. `WatchBottomControls` 双层已缓冲进度轨（`Slider.secondaryTrackValue` + `secondaryActiveTrackColor`）；<br>2. `WatchPage` 克制缓冲提示胶囊 `VideoBufferingIndicator`（显示微转圈与缓冲进度%，卡顿 `>= 5s` 展示「重试」按钮，与屏障 HUD 互斥、不遮字幕）+ 临近尾声自动调用 `prefetchNextEpisode`；<br>3. `ComicReaderPage` 页级加载体验升级（tonal 骨架占位、有/无确定进度环 + `%`、150ms 柔显、脱敏错误与一键重试卡片、条漫 `cacheExtent = 1.2 * viewportHeight`、末页「下一话已就绪」轻卡片受控场权门控）；<br>4. `ConnectedComicReader` 接线 `pageState(index)` 与 `setNextChapterHint(next)`，阅读器设置抽屉同步精简预加载项；<br>5. `SettingsHubPage` 严守 5 大分类，在「视频播放设置」增 `视频缓冲策略` + `预解析下一集`，在「漫画阅读设置」增 `向后预加载页数` + `自动预取下一话`，更新副标题摘要并完成四尺寸 + `<260×120` 零溢出回归。 |

### 4.2 各轨道必跑定向验证命令

- **Track A**：`cd client && flutter analyze --no-pub && flutter test --no-pub test/core/player/ test/core/sync/`
- **Track B**：`cd client && flutter analyze --no-pub && flutter test --no-pub test/core/comic/ test/core/plugin/ test/e2e_comic_sync_wiring_test.dart`
- **Track C**：`cd client && flutter analyze --no-pub && flutter test --no-pub test/features/watch_room/ test/features/comic/ test/features/settings/ test/features/rooms/rooms_and_split_settings_test.dart`
- **全量收口**：根目录执行 `make verify` 与 `node scripts/rule-index.mjs check`（并在改动文档时同步更新 [player-sync-client.md](../architecture/subsystems/player-sync-client.md)、[comic-reader-sync.md](../architecture/subsystems/comic-reader-sync.md)、[ui-design.md](../architecture/subsystems/ui-design.md)）。

---

## 五、量化验收标准与独立 `REVIEW.md` 审计清单

### 5.1 量化验收指标

| 指标类别 | 验收门槛（必须有自动化单测/Widget 测试覆盖） |
| --- | --- |
| **依赖零增量** | `git diff a0f4331..HEAD -- client/pubspec.yaml client/pubspec.lock server/` 为空（零依赖新增、零服务端破坏）。 |
| **视频内存与缓冲上限** | 移动 `low/standard/high` 前+后 demuxer 总字节严格 `<= 24 / 48 / 88 MiB`，桌面 `<= 36 / 96 / 176 MiB`；`cache-on-disk` 固定 `no`；切档不重建 `Player`；Android 退后台 `cache-secs=0` 且 `demuxer-readahead-secs=0`。 |
| **视频预解析与共看防抖** | 下一集预解析单槽 TTL = `90s`；撤权/换片命中率为 `0`；本地瞬态卡顿 `< 1200ms` 上报 `PEER_STATUS: BUFFERING` 次数 = `0`，卡顿全程发出 `PLAY_STATE(PAUSE)` 次数 = `0`；`isBuffering` 期间 Timekeeper 发 `PROGRESS_TICK` 次数 = `0`；恢复后 `1.5s` 宽限期内 `2.5s` 偏差走软追平不触发硬 `seek`。 |
| **漫画内存/磁盘上限与原生释放** | Tier-1 解码缓存严守移动 `64 MiB / 16 张`、桌面 `160 MiB / 32 张`，淘汰或 `invalidate()`/`dispose()` 时被逐出 `ui.Image` 100% 调用 `.dispose()`；Tier-2a 编码字节 LRU 严守移动 `32 MiB`、桌面 `64 MiB`；Tier-2b 磁盘缓存严守 `128 MiB` + `6h TTL`，且对 `imageTransform != null` 与 `data:` URI 写入次数 = `0`。 |
| **漫画取消竞态与并发度** | 总在途网络下载并发恒 `<= 3`；快速从第 0 页跳至第 20 页时，原第 1..4 页未完成 `CancelToken` 立即 `isCancelled == true` 且状态归位为非 `error`；读至末 3 页且可见页全部 Ready 时触发下一话预取，切话零冷解析命中预热首图；停用/卸载/退订后旧话/下一话在途请求全取消且磁盘分区文件数归零。 |
| **重试与跨源安全** | 瞬态超时/503 自动退避重试恰好 2 次（400ms/1200ms），HTTP 403/404 与 `FormatException` 自动重试次数 = `0`；跨源 302 重定向逐跳剥离私有头断言 100% 通过；相同 URL 不同请求头/变换不串缓存。 |
| **四尺寸与预热视口 UX** | `WatchPage`、`ComicReaderPage`、`SettingsHubPage` 在 `390×844`、`844×390`、`320×700`、`1440×900` 四尺寸（含 48dp 三键底栏）及 `< 260×120` 预热视口下 `takeException() == null`，设置页严格维持 5 个分类，视频 `Video` 与漫画画布跨态保活同一 Element/State。 |

### 5.2 独立 `REVIEW.md` 审计清单（合入 `main` 前干净上下文逐项核查）

- [ ] **P0 — 安全与防泄漏**：共享 `Dio` 连接池是否保留 `followRedirects: false` 与跨源去私有头？`ComicDiskImageCache` 文件名与索引是否不含任何 URL、请求头或变换参数？`imageTransform` 图像是否 100% 绕过磁盘缓存？所有错误提示是否经 `PluginFailure` 脱敏？
- [ ] **P0 — 撤权与竞态**：在视频下一集预解析、漫画本话预加载、漫画下一话预取三种在途异步链路中，任一时刻触发插件停用/卸载/退订/更新/关闭 NSFW，迟到返回是否均被 `registrationGeneration` 拦截、对应 `ui.Image` 是否立即 `dispose()`、磁盘分区是否同步清理？
- [ ] **P0 — 原生内存与实例保活**：长条漫连续滚动 50 页是否触发 Tier-1 像素淘汰且无 `ui.Image` 泄漏？切视频缓冲档位与原地卡顿重试是否 100% 保活原 `Player` 与 `Video`？
- [ ] **P0 — 协议与旧档兼容**：既有 `cadence_video_preferences_v1` 与 `cadence_comic_library` 旧 JSON（缺新键）能否零报错读入默认值？Go 服务端无修改情况下，Duo/Party 实服回环与 `e2e-server-smoke.mjs` 是否全绿？
- [ ] **P1 — 测试有效性（撤回必红）**：新增单测/Widget 测试撤回业务改动后是否确实失败？是否存在用 `skip`、弱断言或放宽超时掩盖竞态？
- [ ] **P1 — 文档同步**：三轨实现完成后，同步更新 `docs/architecture/subsystems/player-sync-client.md`、`comic-reader-sync.md`、`ui-design.md` 并执行 `node scripts/rule-index.mjs check` 与全量 `make verify`。

## 已排除的死路 / 关键发现

- **不采纳 `cache-on-disk=yes`（Kazumi 1.5 GiB 方案）**：Cadence 的视频流多为短时效带签名/鉴权头直链，落盘存在跨平台默认目录缺陷与敏感媒体残留风险，故采用纯内存分级预算（最高移动 88 MiB / 桌面 176 MiB）+ `cache-on-disk=no`。
- **不把 `imageTransform` 图片写入磁盘缓存**：`docs/architecture/subsystems/extension-spec-v2.md` 明确禁止变换参数与结果进入持久缓存；Tier-2b 磁盘缓存仅限 `imageTransform == null` 的纯图，变换图在 Tier-1（解码 `ui.Image` LRU）与 Tier-2a（编码字节内存 LRU）内复用，兼顾流畅与合规。
- **不新增 `audio_video_progress_bar` / `flutter_cache_manager` / `path_provider`**：`Slider.secondaryTrackValue`、`dart:io Directory.systemTemp` 与既有 `crypto` SHA-256 已完整满足需求，零依赖膨胀、零多端原生构建风险。
- **不在弱网缓冲时发送 `PLAY_STATE(PAUSE)`**：利用现网 Go 服务端已实现的 `PEER_STATUS: BUFFERING` 自动切换 Timekeeper 能力 + 1200ms 防抖，在零协议改动下避免共看暂停风暴。

## 下一步与验证命令

- **下一步**：由协调者按第 4 节并发派发 **Wave 1（Track A `codex` + Track B `codex`）**，合入后派发 **Wave 2（Track C `antigravity`）**，最终执行全量验证与 `REVIEW.md` 独立审阅。
- **本规划分支验证**：清理 `%TEMP%\cadence-buffering-survey`，核验全部 Markdown 相对链接、`node scripts/rule-index.mjs check`、`git diff --check a0f4331..HEAD` 及 0 业务代码/依赖改动。
