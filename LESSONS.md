# LESSONS.md

> 同一坑踩第 2 次记入本文件（保持 ≤20 条）；不同日期累计 `Seen 3×` 或 P0 事故，晋升进 `docs/architecture/invariants.md` 或固化为 lint/单测后移除；疑似过期标 `stale`。

## 模板
### <一句话规则>
- **证据**：<commit/PR + 根因>
- **做法**：<可执行规避或验证方式>
- **计数**：Seen 1× (YYYY-MM-DD) | 状态：active

---

## 活跃条目

### 跨端地址校验在最低支持的工具链上复跑
- **证据**：`d3b8d8b` 的原始 URL 规范化差异修复后，`3589c05` 复审发现 Go 1.27 已拒绝的非法方括号主机仍可经 Go 1.23 写入书签，Dart 对过长压缩地址还会抛出范围异常。
- **做法**：用同一组合法、非法和边界样例核对 Schema、Dart、go.mod 指定版本与本机 Go。非法装载后检查广播、落盘与重启快照。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 让真实画布走一遍定位和手势测试
- **证据**：`639f820` 处理程序滚动回发，`933ac57` 的审阅在适配器复现了连续小步被吞、缩放后偏移漂移、窄屏提前标读。`d3b8d8b` 复审发现解码补齐尺寸与二次缩放会取消待发的真实滚动。
- **做法**：从手势到核心检查末值和已提交历史，从定位请求到滚动控制器检查实际偏移，用缺失尺寸的图集连续拖动，在缩放冷却中再缩放，断言最新冷却结束时只发送一次真实末值。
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
