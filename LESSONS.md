# LESSONS.md

> 同一坑踩第 2 次记入本文件（保持 ≤20 条）；不同日期累计 `Seen 3×` 或 P0 事故，晋升进 `docs/architecture/invariants.md` 或固化为 lint/单测后移除；疑似过期标 `stale`。

## 模板
### <一句话规则>
- **证据**：<commit/PR + 根因>
- **做法**：<可执行规避或验证方式>
- **计数**：Seen 1× (YYYY-MM-DD) | 状态：active

---

## 活跃条目

### Stack 中的抽屉要把稳定的 Key 放在最外层 Positioned
- **证据**：`a15ab8a` 中解析遮层消失时，Flutter 重新匹配了相邻的无键 `Positioned`，卸载邀请表单，用户刚填的控场方式和昵称恢复成默认值。
- **做法**：在 `Stack` 的直接子节点上按抽屉类型设稳定的 `ValueKey`。`f382607` 的[邀请回归 P1-1](client/test/features/home/mihon_r3_review_regressions_test.dart)在等待时改表单，分别走解析成功和失败重试，核对面板 Element 身份与首次建房参数。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 按当前路由是否已挂载视频区分冷进房与热升级
- **证据**：`843105a` 等待房间快照时卸载了独看视频。`f8e8a82` 用共享播放器的 `currentMedia` 判断是否保留画面，冷进漫画房时闪现上次独看的视频。
- **做法**：路由首次展示 `WatchPage` 后才记录已挂载。延迟首个快照 200 ms，按 `a15ab8a` 的[冷进房测试 P1-2](client/test/features/home/mihon_r2_review_regressions_test.dart)核对双人、多人房只显示加载页，按[热升级测试 P1-1](client/test/features/home/mihon_review_regressions_test.dart)核对原播放器页面和视频组件身份。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 跨媒体最近排序只在真实阅读活动发生时更新时间
- **证据**：`f8e8a82` 重建书架后丢失漫画阅读时间。`a15ab8a` 播放视频时应用失焦，后台重复保存旧漫画进度，把它排到了新视频前面。
- **做法**：持久化真实活动时间。主动重读同一页或进度变化时推进时间，重复落盘沿用原值。用[重建测试 P1-4](client/test/features/home/mihon_r2_review_regressions_test.dart)交替读看并重载目录，再按 `f382607` 的[失焦与重读对照 P1-4](client/test/features/home/mihon_r3_review_regressions_test.dart)核对「全部」和「收藏」的顺序。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 本地收藏筛选词与外部插件查询分开维护
- **证据**：`843105a` 把收藏词发给插件。`f8e8a82` 在收藏页停止外搜后，切到片源仍会带出筛选词，先前的漫画搜索也能迟到写回。
- **做法**：片源页只读取允许外搜的查询。进入收藏时同时作废影视与漫画搜索代次，清空外搜状态，离开时清除本地词。`a15ab8a` 的[搜索回归 P1-3](client/test/features/home/mihon_r2_review_regressions_test.dart)核对切页后两类插件均未收到筛选词，放行旧请求后结果仍为空。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### Go、Dart 和 JSON Schema 共用原始 URL 与 IPv6 正反例
- **证据**：`933ac57` 的 Schema 放行了两端拒绝的图片路径。`d3b8d8b`、`3589c05` 复审又发现路径规范化会抹去非法片段，Go 1.23 能把非法主机 `[abcd]` 写入书签，过长的压缩地址会让 Dart 抛出范围异常。
- **做法**：规范化前检查原始主机、端口、路径和 Unicode 空白，方括号内须是合法 IPv6。把边界值加入[共享样例](shared/protocol/media-examples.json)，用最低支持版和本机 Go、Dart、[Schema 测试](scripts/comic-schema.test.mjs) 对拍。`1049054` 的 [Go 回归](server/internal/hub/comic_test.go)还核对拒绝后无广播、重启后旧书签可用。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

### 真实画布要区分同代次重排与新目标定位
- **证据**：`933ac57` 的连续小步滚动被吞、缩放后偏移漂移，窄屏还会提前标读。`d3b8d8b` 把图片补齐尺寸和二次缩放当作新目标，清掉了待发手势。
- **做法**：新目标定位取消旧手势，同一媒体代次、同一锚点的重排保留末值和 180 ms 停稳计时。等停稳及最新定位的 350 ms 冷却都结束，复核代次与权限，只发送一次末值。按 `3589c05` 的[画布测试](client/test/features/comic/comic_ui_test.dart)用缺尺寸图片连续拖动、冷却中再次缩放，核对实际偏移、历史与发包。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

### 相同气泡逐个恢复，重放只匹配帧前实例
- **证据**：`3589c05` 把同帧内同人、同位置、同文的两条气泡合并，剩余 10 秒的新气泡随剩余 2 秒的旧气泡一起消失。
- **做法**：完整快照清空后逐条恢复。增量只从帧前实例中一对一消耗匹配项，保留原计时，未匹配项独立计时。`1049054` 的[同步测试](client/test/core/sync/comic_sync_test.dart)重放同一帧，断言 2.1 秒时只剩新实例，10 秒时清空。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### REST、WebSocket 和本地凭证共用保留子路径的中转服基址
- **证据**：`6faf907` 修复了 `replace(path: '/ws')` 覆盖 `/cadence`、REST 拼出双斜杠、旧凭证因尾斜杠不同而失配的问题。
- **做法**：读写凭证和拼接端点前统一用 `AppConfig.normalizeServerBaseUrl`，避免 `resolve('/…')` 重置路径。用 `/cadence` 建房、`/cadence/` 重连，核对 `/cadence/api/v1/space/create` 和 `/cadence/ws`，再确认其他前缀取不到该凭证。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### Dart 接口新增可选命名参数时，同步检查跨目录测试替身
- **证据**：`7f88582` 给 `SpaceApiClient.createSpace` 增加 `controlMode`，首页测试的 `_StubSpaceApiClient` 漏接，触发 `invalid_override`。`47c7687` 在并行分支补齐了签名。
- **做法**：在 `client/` 用 `rg 'extends SpaceApiClient|implements SpaceApiClient|createSpace\(' lib test` 核对覆写和调用，合并后跑 `flutter analyze --no-pub --no-fatal-infos`。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### Android 窄屏按工具栏实际高度排列提示，为底部操作留出导航栏空间
- **证据**：`cadence-wave4-android-e2e.md`（`29ea1e3`）记录了换行工具栏盖住就绪条、三键导航栏盖住建房按钮。固定顶部偏移和已被父层消耗的底部 `padding` 都会漏算空间（`dd8cc4f`）。
- **做法**：工具栏、同步条和通知放在同一 `Column`。弹窗和抽屉用 `SafeArea(top: false)`，通过 `cadenceExtraBottomClearance` 补足 `viewPadding.bottom` 差额。用窄屏和 48 dp 三键栏断言提示在工具栏下方、按钮下沿在导航栏上方。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### Windows 构建 Android 时先核对 JDK、Pub 缓存和工程所在盘符
- **证据**：`cadence-wave3-ci-apk-retry.log` 报缺少 `JAVA_COMPILER`。`e9c25b8` 记录了 C 盘 Pub 缓存和 E 盘工程导致 Kotlin 增量编译报 `this and base files have different roots`。Wave 4 联调报告确认用完整 JDK 21 关闭增量编译后构建成功。
- **做法**：在 `client/` 让 `JAVA_HOME` 指向完整 JDK，用 `& "$env:JAVA_HOME\bin\javac.exe" -version` 核对。遇到跨盘报错时仅在当前 PowerShell 设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'`，再跑 `flutter build apk --debug`。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### Android 播放验收要核对视频出帧和跳转后的画面
- **证据**：`cadence-wave4-android-e2e.md`（`29ea1e3`）中 API 36 x86_64 模拟器计时推进却黑屏。`media_kit` 的 mpv 默认 `vo=gpu` 创建 EGL 上下文报 `EGL_BAD_ATTRIBUTE`，随后 `vid=no`、`vo-configured=no`。
- **做法**：冷启动播放 HLS 和 MP4，暂停、跳转后对比截图并检查 mpv 日志。复现时可在调试进程对照 `vo=mediacodec_embed`、`hwdec=mediacodec`、`vid=1`，核对 `vo-configured=yes` 和实际画面，再重启验证默认路径。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### 外部演示源要验证实际媒体请求
- **证据**：`00a17a5` 的插件测试能解析出 Sintel 地址，`cadence-live-sintel.log` 记录了 HTTP 403。`7f88582`、`47c7687` 分别替换了插件和内置片库中的 Akamai 地址。
- **做法**：用固定样例核对各集和备用线路的映射。联调时从插件和内置片库分别选播，带上源要求的请求头，检查 HLS 清单和首段或 MP4 范围请求的响应，并确认首帧。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### 建房选项要从表单追到首个 REST 请求
- **证据**：`47c7687` 将选项带到播放页，`7f88582` 让 API 接受 `controlMode`，合并后首页仍漏传。选房主控场时实际传入 `null`，由 `2a601c3` 修复。
- **做法**：分别选择 `HOST_ONLY` 和 `CO_CONTROL`，断言 `createSpace` 收到的参数、请求体 `control_mode` 和服务端初始模式。后续 `ROOM_MODE` 纠偏会掩盖建房时的漏传。
- **计数**：Seen 1× (2026-12-22) | 状态：active

## 已固化的 P0 回归（移出活跃清单）

### 插件授权、页表与脚本缓存按注册代次隔离
- **证据**：`933ac57` 撤权后仍能带请求头取图。`d3b8d8b` 同版本重订后，在途下载可覆盖新脚本，退订清理失败也会留下可执行缓存。
- **做法**：撤权即失效旧页表与预取。执行脚本和写缓存前在串行区复核注册代次，重新授权前清空残留脚本。[插件测试](client/test/core/plugin/comic_plugin_test.dart)覆盖迟到下载、删除失败后重启重订，[回环联调](client/test/e2e_comic_sync_wiring_test.dart)核对撤权后取图请求数。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：已固化（`d3b8d8b`、`3589c05`）

### 下行展示数据逐条校验，保留有效房间状态
- **证据**：`933ac57` 中昵称 `reader.png` 触发全房暂离。`d3b8d8b` 中一条过期气泡仍能阻断有效锚点。
- **做法**：服务端统一处理展示名，客户端对实时消息、快照和增量中的气泡逐条校验。用[同步测试](client/test/core/sync/comic_sync_test.dart)混入旧话、过期、越界及错误类型，断言有效气泡保留、锚点推进、会话未暂离。[回环联调](client/test/e2e_comic_sync_wiring_test.dart)覆盖昵称在广播和归队快照中的显示。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：已固化（`d3b8d8b`、`3589c05`）
