# LESSONS.md

## 运作规则
- 同一坑踩第 2 次记入活跃清单，按不同触发日期累计 `Seen`。上限 20 条，超限时先复核旧条目再新增。常规开发分支只交候选证据，主控在收口时统一处理。
- **no-prose 晋升铁律**。不同日期累计 `Seen >= 3×` 或发生 P0 事故，依次处理：
  1. 优先用类型、lint 或静态脚本拦截，验证能拦住原错误后立即删除对应文字。
  2. 无法静态检查时绑定具体回归测试。先红后绿验证后，将测试路径或名称归档到 PR 或方案单并移出活跃池。
  3. 仅当机器无法检查时，浓缩为一句话迁入[架构不变量](docs/architecture/invariants.md)，同时删除原条目。
- **主动清理**。60 天未再触发或主力模型换代时，复查证据与现有门禁，删除失效或重复的提醒。存疑项标 `stale` 并说明待核实内容。

## 模板
### <一句话规则>
- **证据**：<commit/PR + 根因>
- **做法**：<可执行规避或验证方式>
- **计数**：Seen 1× (YYYY-MM-DD) | 状态：active

---

## 活跃条目

### 中文漫画源要把撤权、验收记录、原生文案和长章节放到真实宿主中验证
- **成人源撤权**：Item 80 R1–R4（`a6d9c7b`、`5e25bfc`、`9142ac6`）中，重复清理和同步监听重入会让等待者漏掉删除错误。由 Service 独占清理，只有无 Service 的 Hub 才兜底。在清状态或 `notifyListeners()` 前登记真实操作的 Future，禁止在 `finally` 无条件 `completer.complete()`。[并发与重入测试](client/test/features/plugins/source_settings_and_webview_ui_test.dart)断言只物理删除一次，所有等待者收到同一错误。
- **报告重建**：`5e25bfc` 修复重建时刷新历史验收信息的问题。`verify-live --record-only` 只从已有记录渲染 Markdown，不能用当前时间或命令行参数改写 `verified.at`、`region`。[回归测试](tools/zh-manga-sources/test/zh-sources.test.mjs)逐字节核对原始报告、索引和脚本。
- **原生文案**：`a6d9c7b` 修复中文变为 `??` 的问题。Android Kotlin、macOS Swift、Windows C++ 源文件统一用 UTF-8 写入，[源码测试](client/test/core/platform/site_webview_bridge_test.dart)直接比对中文字符串字面量。
- **漫画请求与阅读**：`65d7247`、`bc96a67`、`c365699` 将插件和图片请求接入共享、按来源分区的 RFC 6265 CookieJar，统一浏览器 UA 和 Accept，避免图片回落到 `Dart/3.14`。长章节一次解析全部图片会触发 30 秒超时，改用 [`resolvePageUrl` 按页懒解析](client/test/core/comic/comic_lazy_page_resolution_test.dart)，并发上限为 2。发布中文目录时运行 `--verify-only --zh-only`，拒绝混入非中文漫画源。
- **撤权分区**：Item 85（`4056ff3`）由 `PluginRepositoryService` 统一按仓库和插件清理设置、Cookie、`cadence.storage` 分区键和 `PluginArchiveCache` 归档分区，避免登录令牌和归档残留。[并发撤权回归](client/test/core/plugin/remaining_6_host_wiring_test.dart)核对只删一次、撤权后重新取档、同前缀的其他源仍命中缓存。
- **页图身份**：`0877cfc` 扩展归档页时保留 `ComicPageSource` 的对象身份。按 URL 或字段判等会让 `ComicImagePreloader` 复用 `no-store` 请求或漏掉同 URL 的跨章预取。[回归](client/test/core/plugin/plugin_models_archive_test.dart)用内容相同的两个实例验证请求独立。
- **密文设置**：`0877cfc`、`4056ff3` 将生产环境 `PluginSourceSettingsStore` 的加解密接入原生 `cadence/secret_box`，否则 `type: "secret"` 表单在真机上无法保存。用[默认通道](client/test/core/platform/secret_box_bridge_test.dart)和默认仓库服务验证密文落盘、读回及通道缺失时报错。
- **搜索过滤**：`3d4f4ff` 修复直接查 ID 和 `redirect_aid` 跳转绕过 `blockGenres` 的问题。列表和单项返回前共用 `isBlockedItem`，用[同一屏蔽词](tools/zh-manga-sources/test/batch4-zh.test.mjs)覆盖三条路径。
- **计数**：成人源撤权 Seen 2× (2026-12-28, 2026-12-30)，报告重建、原生文案与漫画请求各 Seen 1× (2026-12-28)，页图身份、密文设置与搜索过滤各 Seen 1× (2026-12-30) | 状态：active

### 串行队列空闲时清除队尾 Future，避免跨 Zone 等待
- **证据**：[GuoappIsolateEngine](client/lib/core/plugin/guoapp_isolate_engine.dart) 在 Linux 等 POSIX 平台串行启动测试 worker。组件导入完成后若仍保留队尾，一次紧接着的 `runAsync` 浏览就会在 `await prev` 时把续体排到已暂停的 `FakeAsync` Zone，导致 Ubuntu CI 一直等到超时（`06361b0` 修复）。
- **做法**：仅在有前驱时等待。退出时在 `finally` 中用 `identical` 确认当前任务仍是队尾才清空引用，再完成自己的 `gate`，让已排队的后继继续串行执行。在 Ubuntu 跑[小果导入联调](client/test/e2e_guoapp_video_import_wiring_test.dart)，验证组件导入后可立即浏览。
- **计数**：Seen 1× (2026-12-26) | 状态：active

### 区分用户播控与平台缓冲，调速保留起播和追平意图
- **证据**：`5ab18d4` 中成员长按加速时房主跳转，`c92944b` 中房主暂停，两次都让成员松手后房主仍以 2× 播放。迟到成员还会因调速取消起播计时，或在解析期间错过暂停后一直等待。
- **做法**：`PLAY`、`PAUSE`、`SEEK` 保留加速者和基速，松手或失权时恢复。屏障已解除时，迟到的 `CLIENT_READY` 在播放中接收定向 `PLAY_AT`，暂停中接收权威快照。`SPEED` 只改速度，保留[预定起播](client/test/core/sync/sync_session_controller_test.dart)。按 `716480a` 的[双端回环](client/test/e2e_rooms_and_settings_wiring_test.dart)等到下一次 `SYNC_TICK`，核对双方恢复 1.5×、临时速度清空，迟到成员恢复后能反向跳转。
- **缓冲与重试**：`a29de55` 把手动暂停当成了卡顿。只对被动缓冲防抖，显式暂停按权限发送一次 `PAUSE` 或 `DETACHED`。[播放页回归](client/test/features/watch_room/watch_buffering_ux_test.dart)还要验证锁屏提示只读、离页取消在途重试。同集远端 `PAUSE`、`SEEK` 接管[已重开的有效流](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)时按最新播控执行，避免误调 `stop()`。
- **主动追平**：`ccdf0f8` 中在途 `SPEED` 抢先清除了 `_awaitingVideoResync`。仅调速时保留标记，用[同步回归](client/test/core/sync/sync_session_buffering_smoothing_test.dart)核对追平回复只生效一次，显式暂停或定位仍可接管。
- **计数**：播控意图 Seen 2× (2026-12-23, 2026-12-24)，缓冲与重试 Seen 1× (2026-12-24) | 状态：active

### 播放页当帧处理返回，按实例归属清理共享播放器
- **证据**：`92ae19d` 等待原生全屏回调时首次返回弹出了播放页。透明层上的滚轮未命中外层监听器，第二次按下后滑开取消却已向全房发出跳转。
- **做法**：路由注册 `PopEntry`，调用原生通道前同步置 `canPopNotifier.value = false`，退出完成再放行。外层 `Listener` 显式设 `HitTestBehavior.translucent`。`onDoubleTapDown` 只记分区，取消时清空，仅在 `onDoubleTap` 确认后执行。用 `5ab18d4` 的[交互测试](client/test/features/rooms/cross_media_switch_ui_test.dart)延迟全屏回调并同帧返回，核对路由存活、锁屏滚轮无效、取消双击无 `SEEK`。
- **退页与替换**：正常退页在 `PopEntry` 确认 `didPop` 当帧停播。`0aff4db` 中 `pushReplacement` 绕过了该回调，等到 `dispose` 才停播会在转场中漏音，也会误停新页接管的单例 `Player`。用 `route.popped` 在新页首帧结束时补查，和旧页 `dispose` 一样只允许当前 `watchOwner` 停播、退房。[替换回归](client/test/features/watch_room/watch_exit_audio_regression_test.dart)分别验证普通页和新播放页接管。
- **原生异步收尾**：`19f4b28` 让 `stopPlayback` 等跨媒体挂起的静音操作完成再恢复音量，HUD 初始化和音量流统一读 `effectiveVolume`，防止快速重入时把临时静音当成用户音量。迟到的原生 `open()` 在 `finally` 中仅当控制器仍存活、装载代次已失效且仍处于卸载态时补调 `stop()`。[播放器回归](client/test/core/player/player_exit_audio_stop_test.dart)覆盖延迟静音、迟到装载和新流接管。
- **计数**：返回与退页 Seen 2× (2026-12-23, 2026-12-27)，原生异步收尾 Seen 1× (2026-12-27) | 状态：active

### 房间路由托管跨媒体切换，按仓库、插件和媒体 ID 匹配线路
- **证据**：`fb2f185` 中不同扩展返回相同媒体 ID 导致行键冲突。`92ae19d` 中对端切到漫画后视频页卸载，已打开的切换器丢失提交。`5ab18d4` 改由房间路由提交后漏传插件线路，首集结束无法连播。
- **做法**：[结果行](client/test/features/home/uiux_skeleton_v2_test.dart)用 `bookKey` 或 `(repoUrl, pluginId, mediaId)`。在存活的房间路由暂存所选影片与线路，收到服务端确认后用 `sameTitle` 核对三元组，换片清旧线路。按 `c92944b` 的[切换测试](client/test/features/rooms/cross_media_switch_ui_test.dart)验证对端切漫画后仍可提交、无需打开抽屉即可连播、跨仓同 ID 不复用旧线路。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 聚合搜索同时监听两类媒体，书架恢复与远端检索代次分开维护
- **证据**：`fb2f185` 中影视先返回空，迟到的漫画结果和部分失败被遮住。`ba258ea` 换词换源后仍能打开旧详情，异步恢复书架又取消了新查询。
- **做法**：换词换源时清空旧命中和详情，分别递增代次并在返回时复核。目录变更只由共享控制器持有方取消一次搜索，`replaceComics` 只替换书架。用 `Listenable.merge` 包住整个结果区，先显示本轮命中，合计失败，两侧都结束后再判空。[聚合回归](client/test/features/home/uiux_skeleton_v2_test.dart)覆盖仅漫画、部分失败、换源等待与异步恢复空书架。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### Stack 中的抽屉要把稳定的 Key 放在最外层 Positioned
- **证据**：`a15ab8a` 中解析遮层消失时，Flutter 重新匹配了相邻的无键 `Positioned`，卸载邀请表单，用户刚填的控场方式和昵称恢复成默认值。
- **做法**：在 `Stack` 的直接子节点上按抽屉类型设稳定的 `ValueKey`。`f382607` 的[邀请回归 P1-1](client/test/features/home/mihon_r3_review_regressions_test.dart)在等待时改表单，分别走解析成功和失败重试，核对面板 Element 身份与首次建房参数。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 用真实宿主验证插件请求、解析与转换器边界
- **插件 HTTP**：`9ac117d` 的双参 POST 把正文里的 `query` 移入 URL，`4fb6de3` 又漏掉已编码的上游输入。请求、跳转、[仓库订阅](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)与相对地址在 URI 解析前拒绝原始 `0x00–0x1F` 和 `0x7F`。[运行时测试](client/test/core/plugin/extension_spec_v2_runtime_test.dart)核对零发包及 `{query, page}` 完整入正文。仅含 `body` 和至少一个已知选项的对象才按旧式选项解包，同形正文显式传第三参 `{}`。
- **转换器**：`9ac117d` 只验脚本会放行客户端拒绝的索引。用[CLI 反例](tools/keiyoushi-converter/test/converter.test.mjs)删除或破坏 `repo` 元数据，断言 `--verify-only` 非零退出，再用[商店联调](client/test/e2e_extension_v2_converter_wiring_test.dart)验证生成物能订阅、安装和执行。
- **分页与解码**：`2580129` 的 Node 模拟宿主保留过期文档、接受缺填充的标准 Base64，掩盖了 Flutter QuickJS 的失败。两端按解析顺序只保留最近 8 份 HTML 文档，第 9 份使首份及其子节点查询失效。分页循环前读出首屏元数据和翻页参数，用[九页快照](tools/keiyoushi-converter/test/zh-templates.test.mjs)和[真实 QuickJS](client/test/e2e_converter_v11_quickjs_test.dart)核对首屏字段与全部章节。[标准 Base64](tools/keiyoushi-converter/test/converter.test.mjs)严格检查填充，允许省略填充的 Base64URL 在适配器内转换并补齐。
- **宿主边界**：`f767e62` 的 `cadence.crypto` 复用现有依赖，严格解码 UTF-8。gzip 和原始 DEFLATE 按块累计输出，超过 4 MiB 立即中止。[边界测试](client/test/core/plugin/plugin_crypto_test.dart)覆盖非法编码、恰好上限和多 1 字节，[QuickJS 错误测试](client/test/core/plugin/extension_spec_v2_runtime_test.dart)断言仅返回方法名和异常类型。
- **错误响应**：`101dfd1` 将非 UTF-8 错误页判为解码失败，插件读不到状态码。2xx 严格解码，其他响应替换坏字节并保留状态。[QuickJS 回归](client/test/core/plugin/extension_spec_v2_runtime_test.dart)核对 403、404、429、503 可按状态重试，11 类失败仅显示脱敏中文提示，成功后清除旧分类。
- **语法边界**：`101dfd1` 压缩空白后把 `2 n+1` 当成合法选择器。[PluginHtml](client/test/core/plugin/plugin_html_test.dart)只为 Jsoup 未加引号的属性值补引号，保留 `nth-child` 和 `nth-last-child` 原始参数，严格解析整数、奇偶与 `An+B`。[快看快照](tools/keiyoushi-converter/test/zh-templates.test.mjs)覆盖返回前的数组赋值，[parseNuxtIife](tools/keiyoushi-converter/test/converter.test.mjs)仅解释受限赋值，拒绝越界和可执行语句，全程禁用 `eval`。
- **计数**：POST 与索引各 Seen 1× (2026-12-23)，分页与解码、宿主边界、错误响应与语法解析各 Seen 1× (2026-12-24) | 状态：active

### 真实画布要区分同代次重排与新目标定位
- **证据**：`933ac57` 的连续小步滚动被吞、缩放后偏移漂移，窄屏还会提前标读。`d3b8d8b` 把图片补齐尺寸和二次缩放当作新目标，清掉了待发手势。
- **做法**：新目标定位取消旧手势，同一媒体代次、同一锚点的重排保留末值和 180 ms 停稳计时。等停稳及最新定位的 350 ms 冷却都结束，复核代次与权限，只发送一次末值。按 `3589c05` 的[画布测试](client/test/features/comic/comic_ui_test.dart)用缺尺寸图片连续拖动、冷却中再次缩放，核对实际偏移、历史与发包。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

### 相同气泡逐个恢复，重放只匹配帧前实例
- **证据**：`3589c05` 把同帧内同人、同位置、同文的两条气泡合并，剩余 10 秒的新气泡随剩余 2 秒的旧气泡一起消失。
- **做法**：完整快照清空后逐条恢复。增量只从帧前实例中一对一消耗匹配项，保留原计时，未匹配项独立计时。`1049054` 的[同步测试](client/test/core/sync/comic_sync_test.dart)重放同一帧，断言 2.1 秒时只剩新实例，10 秒时清空。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 连接设置、REST、WebSocket 和凭证共用中转服地址规则
- **证据**：`6faf907` 修复了子路径丢失和尾斜杠导致的凭证失配。`423bc4f` 中弹窗接受了存储层拒绝的查询串，`29e19b0` 解析非法 IPv6 时抛出范围异常。
- **做法**：弹窗和存储共用 `RoomPreferences.validateServerUrl`，保存成功后才更新页面。凭证和端点统一用 `AppConfig.normalizeServerBaseUrl`。[连接设置回归](client/test/features/home/mihon_review_regressions_test.dart)核对错误输入可修改、原配置保留，[接口测试](client/test/core/sync/space_api_client_test.dart)核对尾斜杠归一、子路径保留和不同前缀的凭证隔离。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

### 表单按可用空间排布，横屏编辑时底栏给软键盘让位
- **证据**：`29ea1e3` 中换行工具栏和三键栏遮挡操作，`fb2f185` 中父层消耗底部 `padding` 后导航标签被遮住。`29e19b0` 中横屏漫画悄悄话溢出 39 px，底栏挡住发送键。
- **做法**：工具栏与提示顺排，弹窗补足安全区差额，底部导航用 `SafeArea(maintainBottomViewPadding: true)`。[导航回归](client/test/features/home/uiux_skeleton_v2_test.dart)覆盖 48 dp 三键栏和两种底部 padding。编辑时收起底栏，按 `09af611` 的[视频与漫画回归](client/test/features/rooms/rooms_and_split_settings_test.dart)在 844×390、键盘高 180 dp 时实点发送，收起后核对底栏恢复、画布实例保留。
- **横屏切换器**：`92ae19d` 中软键盘遮住搜索框和结果。按 `viewInsets.bottom` 为键盘留位，剩余高度不足时缩减面板内容。[横屏回归](client/test/features/rooms/cross_media_switch_ui_test.dart)核对搜索框和首项都在键盘上方且可点击。
- **隐藏 HUD**：漫画角落页码直接定位在全屏 `Stack` 中，底距须为 `viewPadding.bottom + 12dp`。`c315008` 的[页码回归](client/test/features/comic/comic_ui_test.dart)固定安全区 48dp，切换 `padding.bottom` 为 48/0。独立复审将两种取值分别用于 390×844 和 844×390，四组页码底边依次为 784、784、330、330dp。
- **分组表单**：`55bddc9` 修复 `AppleGroupedSection` 的 `Clip.antiAlias` 裁切浮标、分割线穿字。组内禁用 Material `OutlineInputBorder` 浮动标签，组内外分别用静态顶标 `AppleGroupedTextField`、`AppleStandaloneTextField`，用[几何回归](client/test/features/theme/apple_hig_form_inputs_regression_test.dart)核对预填、聚焦和报错状态。
- **计数**：窄屏布局 Seen 2× (2026-12-22, 2026-12-23)，分组表单 Seen 1× (2026-12-27) | 状态：active

### Windows 构建 Android 时先核对 JDK、Pub 缓存和工程所在盘符
- **证据**：`cadence-wave3-ci-apk-retry.log` 报缺少 `JAVA_COMPILER`。`e9c25b8` 记录了 C 盘 Pub 缓存和 E 盘工程导致 Kotlin 增量编译报 `this and base files have different roots`。Wave 4 联调报告确认用完整 JDK 21 关闭增量编译后构建成功。
- **做法**：在 `client/` 让 `JAVA_HOME` 指向完整 JDK，用 `& "$env:JAVA_HOME\bin\javac.exe" -version` 核对。遇到跨盘报错时仅在当前 PowerShell 设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'`，再跑 `flutter build apk --debug`。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### 演示源验收要从实际媒体请求查到 Android 出帧
- **证据**：`00a17a5` 能解析 Sintel，取流却返回 403（`7f88582`、`47c7687` 换源）。`29ea1e3` 在 API 36 x86_64 模拟器上计时推进却黑屏，mpv 创建 EGL 上下文报 `EGL_BAD_ATTRIBUTE`，随后 `vid=no`、`vo-configured=no`。
- **做法**：从插件和内置片库分别选播，带所需请求头检查 HLS 清单和首段或 MP4 范围响应。对比首帧与跳转后的画面，黑屏时对照 `vo=mediacodec_embed`、`hwdec=mediacodec`、`vid=1` 和 `vo-configured=yes`，再重启验证默认路径。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### 建房新增命名参数时核对测试替身和首个 REST 请求
- **证据**：`7f88582` 给 `createSpace` 增加 `controlMode` 后，首页测试替身触发 `invalid_override`。`47c7687` 补齐签名，首页仍漏传选项，直到 `2a601c3` 修复。
- **做法**：核对跨目录覆写和调用，跑 `flutter analyze --no-pub`。从[建房表单](client/test/features/home/home_hub_page_test.dart)追到首个请求体的 `control_mode` 和服务端初始模式，避免后续 `ROOM_MODE` 纠偏掩盖漏传。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### Makefile recipe 必须用 set -e 与 && 快速失败，避免 ; 吞掉前序非零退出码
- **证据**：`5e610c2` 的 `Makefile` 目标 `server-build-linux` 在命令替换赋值间使用 `;`，传入非法 `VERSION` 时校验脚本的非零退出被子 shell 吞掉，`ver` 为空后静默回退到 `pubspec.yaml`，仍以退出码 0 产出错误版本号归档（`6f5bec4` 修复）。
- **做法**：多命令 recipe 开头显式启用 `set -e;` 并用 `&&` 串联依赖步骤，确保前序校验或命令替换失败立即中止。在[命名回归测试](scripts/release-naming.test.mjs)中实跑 `make server-build-linux VERSION=invalid-version` 与 `filename` 失败 stub，断言非零退出且不生成 `dist/`。
- **计数**：Seen 1× (2026-12-25) | 状态：active

### 发版前校验顶层版本号与 Android 签名身份
- **证据**：`5e610c2` 的 `readPubspecVersion` 用 `/^\s*version:\s*([^\s#]+)/m` 解析，会误匹配缩进子键、`version:` 后跨行取值，且拒绝合法的引号写法（`6f5bec4` 修复）。
- **做法**：先剥离 UTF-8 BOM 再按 `/\r?\n/` 逐行匹配顶层 `^version:[ \t]*`，兼容单双引号与行尾注释，拒绝未闭合引号或尾随垃圾字符，并拆分校验 `+` 后的 build metadata 再归一化 semver。在[命名回归测试](scripts/release-naming.test.mjs)中用 CRLF、BOM、引号、注释、缩进子键与非法 build metadata 覆盖正反例。
- **正式签名**：`f6343c8` 修复 runner 随机 debug 证书导致的覆盖升级失败。持久化并备份正式密钥，[标签发布门禁](scripts/release-workflow-signing.test.mjs)在 `refs/tags/v*` 缺任一签名 Secret 时阻断，禁止回退 debug。配置 `ANDROID_EXPECTED_CERT_SHA256`，用 `apksigner` 验证成品证书指纹一致。
- **计数**：版本解析 Seen 1× (2026-12-25)，签名 Seen 1× (2026-12-27) | 状态：active

### 撤权或关闭 NSFW 时立即收敛扩展详情侧栏与操作入口
- **证据**：`c725b3c` 中删仓库、移除本地源或关闭 NSFW 后，`installedManifestFor` 仍回退返回旧清单，导致桌面 Master-Detail 侧栏与移动端 `ExtensionDetailsPage` 滞留可点击的安装与启停按钮（`a7f76d9` 修复）。
- **做法**：`installedManifestFor` 严格按 `_localPlugins` 与 `_repositories` 实时真源查询，移除后返回 `null` 并拒绝 `installPlugin`；[扩展详情面板](client/lib/features/plugins/widgets/extension_details_panel.dart)将 `_resolveManifest` 设为可空，目标失效或 `!isVisible` 时立即收敛并隐藏或禁用全部操作按钮。在[首轮复审回归](client/test/features/plugins/review_r1_fixes_regression_test.dart)覆盖删 v1/v2 仓库、移本地源与关 NSFW 四种场景。
- **计数**：Seen 1× (2026-12-25) | 状态：active

### 仓库添加与刷新提示的扩展计数必须按 isVisible 过滤
- **证据**：`c725b3c` 在顶栏添加订阅弹窗与仓库管理面板中直接展示仓库清单总长度，在 `showNsfw == false` 时将隐藏成人源数量泄漏到提示横幅（`a7f76d9` 修复）。
- **做法**：[扩展工作台](client/lib/features/home/widgets/plugin_hub_sheet.dart)与[仓库管理面板](client/lib/features/plugins/widgets/extension_repos_sheet.dart)统计添加与刷新结果时统一按 `manifests.where(pluginHub.isVisible).length` 过滤。在[首轮复审回归](client/test/features/plugins/review_r1_fixes_regression_test.dart)用含安全源与 NSFW 源的混合仓库断言仅显示可见数量。
- **计数**：Seen 1× (2026-12-25) | 状态：active

### 扩展任务随组件取消，逐项记录已完成的更新与订阅
- **证据**：`c725b3c` 中 `PluginBrowsePageBridge` 与 `createPluginHub` 的 `onBrowsePopular`、`onBrowseLatest` 漏传 `CancelToken`，切页、换词或关闭 NSFW 时无法及时中止在途 Dio/QuickJS 请求（`a7f76d9` 修复）。
- **做法**：[应用入口](client/lib/main.dart)的 `createPluginHub` 与[扩展控制器](client/lib/features/plugins/plugin_hub_controller.dart)在 `browsePopular`、`browseLatest`、`searchPluginPage` 三条链路均透传 `CancelToken` 直达 Dio 与 QuickJS 宿主。在[首轮复审回归](client/test/features/plugins/review_r1_fixes_regression_test.dart)核对取消后即时中止且底层 Dio 收到取消信号。
- **批量更新**：`c725b3c` 取消批量更新仅打标退出循环，未取消底层 `updatePlugin` 网络请求，且已落盘项未及时同步至控制器内存，导致磁盘版本与 `PluginHubController` 状态撕裂并在二次更新时触发过期错误（`a7f76d9` 修复）。
- **做法**：[扩展控制器](client/lib/features/plugins/plugin_hub_controller.dart)与[应用入口](client/lib/main.dart)通过 `onApplyUpdatesWithCancel` 向底层逐项透传 `_batchUpdateCancelToken`；网络挂起期取消直接中止传输，对已提交落盘的合法非撤权项立即同步回写内存态并跳过剩余队列。在[首轮复审回归](client/test/features/plugins/review_r1_fixes_regression_test.dart)覆盖下载前取消与首项落盘后取消接续再更新。
- **默认仓库**：`0aff4db` 在首仓请求期间卸载组件，仍会向已释放的控制器提交下一仓。`19f4b28` 在每轮订阅前检查 `isCancelled: () => !mounted`。按 URL 一次性写入种子标记，已有仓直接登记，新仓订阅成功才登记，失败可重试。用户删除仓库时保留标记，用[冷启动回归](client/test/core/plugin/default_extension_repos_test.dart)验证删光两仓后重启仍为空。
- **后台播种**：`d0e57a9` 将 `prefsProvider` 读取纳入同一异步 Future，统一处理失败，每次落盘前检查 `dispose()` 取消。[R1 回归](client/test/features/plugins/review_r1_v041_regressions_test.dart)覆盖挂起期间退出及偏好读取失败。
- **损坏偏好**：`ecb200b` 修复无关坏记录阻断启停和删除后重播种。批读先取目标活跃插件 ID 交集，再与单读共用值类型校验。删除官方仓时修复非 `List<String>` 标记，检查 `setStringList` 返回值，写入失败须报告。
- **计数**：任务取消 Seen 2× (2026-12-25, 2026-12-27)，种子订阅与启停各 Seen 1× (2026-12-27) | 状态：active

### 播放直链公网校验须拒绝畸形 authority，弹窗导入页实时订阅 showNsfw
- **证据**：`5bd8da3` 与 `1a5cbec` 中，[回环桥接](client/lib/core/plugin/guoapp_host_bridge.dart)的 `validateStreamUrl` 仅依赖 `Uri.tryParse` 与 DNS 校验，放行了含 `%` 编码主机的畸形播放直链；[仓库管理面板](client/lib/features/plugins/widgets/extension_repos_sheet.dart)拉起[小果源导入弹窗](client/lib/features/plugins/widgets/guoapp_import_sheet.dart)时传入静态 `showNsfw` 快照，弹窗打开期间切换 NSFW 设置后拦截态不同步（`76539f0` 修复）。
- **做法**：[网络守卫](client/lib/core/plugin/guoapp_network_guard.dart)的 `validatePublicStreamUrl` 与出站 HTTP 校验共用百分号编码、控制字符与畸形 authority 拒绝逻辑；弹窗类导入入口直接持有 `PluginHubController` 并以 `ListenableBuilder` 实时订阅 `showNsfw` 而非捕获布尔快照。在[小果首轮回归](client/test/core/plugin/guoapp_review_r1_regressions_test.dart)覆盖 `P1-1` 动态切换与 `P1-3` 畸形直链拦截。
- **计数**：Seen 1× (2026-12-25) | 状态：active

## 已固化的跨端回归（移出活跃清单）

### 在解析前检查原始输入，跨端用相同反例验证契约
- **证据**：`933ac57` 的 Schema 放行了两端拒绝的图片路径。`d3b8d8b`、`3589c05` 复审又发现路径规范化会抹去非法片段，Go 1.23 能把非法主机 `[abcd]` 写入书签，过长的压缩地址会让 Dart 抛出范围异常。
- **做法**：规范化前检查原始主机、端口、路径和 Unicode 空白，方括号内须是合法 IPv6。把边界值加入[共享样例](shared/protocol/media-examples.json)，用最低支持版和本机 Go、Dart、[Schema 测试](scripts/comic-schema.test.mjs) 对拍。`1049054` 的 [Go 回归](server/internal/hub/comic_test.go)还核对拒绝后无广播、重启后旧书签可用。
- **官方源降级**：Item 76 的 `d0e57a9`、`ecb200b` 修复面板提前规范化路径的问题。将原始输入传到服务，在 `Uri.parse` 前逐段拒绝 `.`、`..` 及其百分号编码变体。`raw.githubusercontent.com` 降级到 `cdn.jsdelivr.net` 只换传输地址，身份键沿用规范 `repoUrl`，下载后强校验 SHA-256。
- **检查更新**：Windows 转换长度传 `-1` 会在内嵌 `U+0000` 处截断。显式传入长度，Dart、Android Kotlin、Windows C++ 逐项对齐控制字符、空白和 BOM（`U+FEFF`）拒绝表。[R2 回归](client/test/features/plugins/review_r2_v041_regressions_test.dart)覆盖订阅入口和三端外链，R3 复核 228 项判定一致。
- **计数**：URL 校验 Seen 3× (2026-12-22, 2026-12-23, 2026-12-27) | 状态：已固化

## 已固化的 P0 回归（移出活跃清单）

### 只在设置中授权显示 18+，把分级和续播坐标一起保存
- **证据**：`842f688` 修复了进度和分级分两次写入时，冷启动读到新坐标和旧分级的问题。卸载扩展或退订仓库后，清单也可能已无法查询。
- **做法**：移动端 Apple HIG 分组设置只在「扩展与内容安全」提供会话级 `showNsfw` 开关，冷启默认关闭。将布尔 `is_adult` 与坐标一次写入 `cadence_solo_last_media`，仅在旧记录缺少有效布尔值时读旧键。同片切集继承已知成人分级，关闭时拦截受限续播。用[单键回归](client/test/features/plugins/review_r5_apple_hig_regressions_test.dart)核对拒写和旧键残留。
- **计数**：Seen 1× (2026-12-27) | 状态：已固化

### 无边框窗口先判定窗控命中，再分配边缘缩放
- **证据**：`f7d46c3`、`e8940e9` 中 Win32 的右上角缩放区会吞掉 Flutter 窗控点击，退出全屏还可能露出系统边框。
- **做法**：用 `WM_NCCALCSIZE` 扩展客户区。[WM_NCHITTEST](client/windows/runner/win32_window.cpp) 在窗控内优先返回 `HTCLIENT`，只留右上角 2 dp 的缩放点。退出全屏时由 [WM_STYLECHANGED](client/windows/runner/flutter_window.cpp) 触发 `SWP_FRAMECHANGED`。关闭按钮和 Alt+F4 共用 `WM_CLOSE` 停播握手，收到回执或等满 600 ms 再关闭。[窗框测试](client/test/features/theme/desktop_window_frame_test.dart)核对全屏保留页面、并发关闭只停一次及超时退出。
- **计数**：Seen 1× (2026-12-27) | 状态：已固化

### 独看历史跟随实际开流，切集时才采样上一集
- **证据**：`622c848`、`aa089e9` 修复解析失败挤掉旧历史、解析期间拖动后仍写入旧进度的问题。`48ed1dd` 修复显式重选后重试又跳回旧位置的问题。
- **做法**：在旧流交出播放器时采样上一集真实坐标，允许向前或向后拖动。新流 `open()` 成功后由 `onSoloMediaOpened` 串行提交观看历史。显式选集和重选传 `allowAutoResume: false`，重试沿用原意图。用[切集回归](client/test/features/plugins/review_r11_apple_hig_regressions_test.dart)和[重试回归](client/test/features/plugins/review_r12_apple_hig_regressions_test.dart)核对起点与落盘进度。
- **计数**：Seen 1× (2026-12-27) | 状态：已固化

### 同一偏好实例的所有 Store 共享写入顺序与重载保护
- **证据**：`905fa67` 修复跨媒体时钟倒挂。`93a0399`、`f996264` 表明整表重载返回后，等待 `isBoundPrefsActive` 的间隙已足以让其他 Store 读到旧缓存。
- **做法**：视频和漫画活动的所有写入路径在首次等待前预留票据，按 `max(wallMs, persistedFloorMs) + seq` 排序，冷启从历史列表和活动记录恢复时钟下界。只在 [SharedPrefsSyncCoord](client/lib/core/player/local_history_store.dart) 内调用 `prefs.reload()`。辅助写入按令牌有序登记，失败只移除对应令牌，已提交的新值优先于仍在途的旧值。
- **边界**：发现重载过期时，在异步身份核验前就增加 `activeStaleReloadRetries`，直到重查结束或移交延迟同步才在 `finally` 释放。用[交错调度回归](client/test/features/plugins/review_r26_apple_hig_regressions_test.dart)覆盖该间隙。非事务的 `SharedPreferencesStorePlatform` 缺少 CAS，最后一次 `getAll()` 挂起时外部原生清空可能无法观测，应用内清空须走协调器。
- **计数**：Seen 1× (2026-12-27) | 状态：已固化

### 外部视频收藏要记住已知成人分级，写入失败后仍能重试
- **收藏分级**：`96c6ce7`、`f77df1a` 修复外部及小果收藏在仓库改级后重新出现的问题。按仓库和插件交叉核验已装与目录清单，任一标为成人就将收藏的 `isAdult` 锁存为真。[旧收藏回归](client/test/features/plugins/review_r2_video_parity_regressions_test.dart)让两份清单先后转为常规，再冷启核对隔离。`e2b91f0` 在 `SharedPreferences` 返回 `false` 或抛错时保留脏标记，后续周期重试，只有当前版本写入成功才清除。
- **提示与写队列**：`90d6263` 修复 `showSnackBar` 断言中断后续写入的问题。用 `GlobalKey<ScaffoldState>` 确认挂载，遇到 `0×0`、`10×10` 预热帧延迟提示。提示用 `try/catch` 隔离，串行队列用 `.catchError` 恢复并保留脏标记。[预热回归](client/test/features/plugins/review_r4_video_parity_regressions_test.dart)交叉覆盖两种尺寸和两类写失败，重启核对落盘结果。
- **徽标一致性**：`f77df1a`、`e2b91f0` 修复分级冲突时漏标。十处展示位统一按 `PluginHubController.isEffectivelyAdult` 的保守口径判级，徽标只在 `isAdult && showNsfw` 时绘制。[已装、可更新及语言筛选行](client/test/features/plugins/review_r3_video_parity_regressions_test.dart)要互换两份清单的分级验证，关闭时小果导入预览只显示拦截提示。
- **语言筛选**：`96c6ce7`、`f77df1a` 将显示名和筛选键分开。界面显示中文或原语名称，查不到时显示「其他语言」。未知 BCP-47 标签保留完整规范化键，用 `ast-Latn-ES` 与 `ast-Latn-GB` 验证保存、重载后仍可分别筛选。
- **计数**：Seen 1× (2026-12-26) | 状态：已固化（`96c6ce7` 至 `90d6263`）

### 视频源转换要从多仓输入验证到冷房播放
- **证据**：`ad97526` 的产物校验放行了含私网请求模板的脚本，冷房播放也能绕过详情过滤。首轮审阅发现 2 项 P0、5 项 P1 和 2 项 P2，`dfa4487` 修复并补齐回归。
- **公网地址**：[drpy2 与 player_aaaa](tools/vod-converter/test/drpy2.test.mjs) 在编译和运行时对请求、播放直链与封面统一使用 `isPublicHttpUrl`。页面请求填参后复核同源，GET 和 POST 均禁重定向。封面与直链可用公网 CDN。`verifyVideoPlugin` 同步校验内嵌模板，阻断旧脚本和被篡改脚本的私网 SSRF。
- **内容可见性**：实网 `mixed` 站的写真热舞、两性课堂、擦边短剧会藏在分类、标题、`vod_content`、线路或剧集名中。[列表和详情](tools/vod-converter/test/maccms-type4.test.mjs)逐层过滤并保留原始剧集坐标。冷房直调 `getStream` 时重取详情，核对剧集属于当前可见列表。
- **XML 边界**：MacCMS 解析器线性扫描，完整消费注释与处理指令（PI）的起始符后再找结束符，拒绝重叠分隔符。引号内的 `>` 属于属性值，属性随元素入栈，拒绝重复属性，避免正则回溯和子标签覆盖父线路。
- **探活一致性**：[探活器](tools/vod-converter/test/cli-and-e2e.test.mjs)要支持 `cadence.http.post`，`cadence-plugin-check.mjs` 要区分 `>` 子代与空格后代选择器。用[客户端 QuickJS 回环](client/test/e2e_vod_converter_quickjs_test.dart)复核声明式源，避免工具能力缺口导致误淘汰。
- **多仓去重**：递归展开后按规范化主机与路径合并候选，忽略协议、尾斜杠、`ac=list` 和 `from` 变体。实网每台主机只收首个探活通过的接口。独立编译也要剔除鉴权头，真实配置和产物放在主仓外，主仓只保留脱敏夹具。
- **计数**：Seen 1× (2026-12-26) | 状态：已固化（`dfa4487`）

### 异步激活与本地导入路径在每个 await 落盘前必须原子复核 NSFW 可见性并回滚已写缓存
- **证据**：`1a5cbec` 的[仓库服务](client/lib/core/plugin/plugin_repository_service.dart)中，`_activate` 在 `_saveRegistry()` 与写入脚本缓存之间、以及 `importLocalGuoappModule` 在写入 `localScriptKey` 与写入 `localMetaKey` 之间存在 `await` 竞态窗口，并发切换 `showNsfw: true -> false` 后仍会把成人源残留在缓存或注册表中（`76539f0` 修复）。
- **做法**：`_activate` 与 `importLocalGuoappModule` 在每一次 `await` 返回后、每个写盘步骤前均重新核验当前 `showNsfw` 与 `visibilityRevision`（含 `true -> false -> true` 代次跳变），校验失败立即回滚已写入的脚本/缓存键且不提交元数据。在[小果首轮回归](client/test/core/plugin/guoapp_review_r1_regressions_test.dart)的 `P0-1` 注入存储写钩子验证零残留。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`76539f0`）

### QuickJS FFI 死循环无法靠 Isolate.kill 终止，须结合词法预算插桩与正常 disposeRuntime 退出
- **证据**：`5bd8da3` 依赖 `Isolate.kill(priority: Isolate.immediate)` 兜底 `quickjs_engine-0.3.0`，但该包未导出 `JS_SetInterruptHandler`，Dart FFI 进入纯 C `while(true){}` 后不返回安全点，导致 Worker Isolate 永久卡死且泄漏 OS 线程；同时默认线程栈在 Windows 跨 FFI 递归场景易爆栈（`76539f0`、`88c49fb` 修复）。
- **做法**：在[隔离引擎](client/lib/core/plugin/guoapp_isolate_engine.dart)通过词法预算插桩定期触发协作式超时中断、外层闭包隔离守卫状态，超时后让 JS 抛不可恢复中断错误退出 C 调用栈再正常 `disposeRuntime` 结束 Isolate，并将 Windows 侧 QuickJS 线程栈上限控制在 `128 KiB`。在[小果首轮回归](client/test/core/plugin/guoapp_review_r1_regressions_test.dart)的 `P0-2` 验证恶意死循环 2 秒内实际退出且新 Worker 可恢复。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`76539f0`、`88c49fb`）

### 沙箱封禁动态代码构造器须先抓取原生原型并闭锁守卫引用
- **证据**：`76539f0` 覆写 `globalThis.Function` 后再取原型，未能锁死 `(() => {}).constructor`、`AsyncFunction`、`GeneratorFunction` 与 `AsyncGeneratorFunction` 构造器逃逸；恶意脚本还能通过篡改 `Date.now`/`Error`/`JSON`/`Reflect`、`Object.prototype.toJSON` 死循环或 sloppy 模式 `arguments` 绕过 `__guardTick`（`88c49fb` 修复）。
- **做法**：在[隔离引擎](client/lib/core/plugin/guoapp_isolate_engine.dart)的 bootstrap 覆写 `globalThis.Function` 之前抓取全部真实原生函数原型并冻结其 `constructor`，在顶层 IIFE 闭锁 `Date.now`、`Error`、`JSON`、`Reflect` 原生引用并通过外层 `const` 闭包工厂绑定守卫标识，序列化路径免疫 `Object.prototype.toJSON` 与 sloppy `arguments` 篡改。在[小果二轮回归](client/test/core/plugin/guoapp_review_r2_regressions_test.dart)覆盖 `R2-P0-1` 与 `R2-P0-2`。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`88c49fb`）

### JS 词法循环插桩须覆盖无花括号 for..of/for..in 与表达式体箭头函数且不破坏标准语义
- **证据**：`76539f0` 的插桩器未覆盖无花括号单语句 `for (const x of it) x;`、嵌套 `for..in` 以及表达式体箭头函数（如无限迭代器的 `next: () => ({ value: 1, done: false })`），导致恶意循环绕过预算检查（`88c49fb` 修复）。
- **做法**：在[隔离引擎](client/lib/core/plugin/guoapp_isolate_engine.dart)为 `for..of`/`for await..of` 头部包装 `__wrapIter`、为 `for..in` 头部包装 `__wrapIn`（Proxy 包装并遵守冻结/不可扩展对象原型不变量），并对表达式体箭头函数完整插桩，同时保持 `null`/`undefined`、原型链、`break` 触发 `return()`、逗号声明、三元表达式、正则字面量、空对象与 ASI 语义一致。在[小果二轮回归](client/test/core/plugin/guoapp_review_r2_regressions_test.dart)的 `R2-P0-3` 验证逃逸拦截与 15 项语义兼容。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`88c49fb`）

### 纯 Dart ZIP 解析须强制 LFH/CD bit 3 一致、校验 Data Descriptor 并全局路径去重
- **证据**：`edbe831` 的[纯 Dart ZIP 解析器](client/lib/core/plugin/guoapp_zip_reader.dart)未校验 LFH 与 CD 的 bit 3（Data Descriptor 标志）对称性、允许 bit 3 开启时携带非零 LFH 尺寸/CRC 或缺失尾部 Data Descriptor，且仅对核心文件去重而放行非核心重复规范化路径（`76539f0` 修复）。
- **做法**：强制 LFH 与 CD 的 bit 3 对称一致；双边 bit 3 置位时要求 LFH 的 `compressedSize`/`uncompressedSize`/`crc32` 均为 `0`，并在流式解压后校验 16 字节（带 `0x08074b50` 签名）或 12 字节 Data Descriptor 与 CD 完全一致；对归档内全部条目按规范化路径全局去重。在[小果首轮回归](client/test/core/plugin/guoapp_review_r1_regressions_test.dart)的 `P0-3 & P1-2` 覆盖伪造位、缺失描述符与重复路径反例。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`76539f0`）

### 成人插件安装、更新与预装须在入口与写盘临界区双重原子核验可见性并中止在途传输
- **证据**：`c725b3c` 在 `PluginRepositoryService` 下载脚本期间切换 `showNsfw: true -> false -> true` 或在 `showNsfw == false` 时触发 `ensureInstalled`，在途成人源仍能继续下载或写盘落库，首页详情异步返回后也可能越过关闭态（`a7f76d9` 修复）。
- **做法**：[仓库服务](client/lib/core/plugin/plugin_repository_service.dart)的 `installPlugin`、`ensureInstalled`、`_install`、`checkForUpdates`、`updatePlugin` 均在入口与 `_serialized` 写盘临界区内原子核验 `showNsfw` 与 `visibilityRevision`，并登记 `_adultTransferTokens` 在关闭 NSFW 时立即中止在途成人传输且零误伤安全源；[首页](client/lib/features/home/home_hub_page.dart)在 `getDetail` 返回后复核 `catalogRevision`/`visibilityRevision`/`isVisible`。在[首轮复审回归](client/test/features/plugins/review_r1_fixes_regression_test.dart)覆盖并发安装切换 NSFW、隐态预装拦截与写盘前代次跳变零落盘。
- **计数**：Seen 1× (2026-12-25) | 状态：已固化（`a7f76d9`）

### 从转换到外发都要保留用户授权条件与请求头作用域
- **证据**：`3d3f1cd` 用[退订回归](client/test/core/e2e_plugin_sync_wiring_test.dart)阻止迟到索引写回。`f8e8a82` 切页后仍会外发收藏词并接受旧漫画结果，`fb2f185` 撤权后仍能点击旧命中。
- **做法**：目录变更或进入收藏时作废影视、漫画查询和详情，按当前授权过滤扩展命中。外搜只读允许外发的查询，离开收藏时清除本地词。用[隐私回归 P1-3](client/test/features/home/mihon_r2_review_regressions_test.dart)核对两类插件回调和迟到结果，用[撤权回归 P1-2a/b](client/test/features/home/uiux_skeleton_v2_test.dart)核对退订、移除或停用写盘失败后旧命中消失、收藏保留。
- **成人源**：`9ac117d` 的已安装源仍会收到搜索词，`4fb6de3` 在等待脚本期间关闭 NSFW 仍会分发。[商店、已装列表、浏览与搜索](client/test/features/plugins/extension_review_test.dart)默认隐藏，关闭时清标题、卡片和旧命中。[安装与分发](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)拒绝评级冲突，`ensureInstalled` 返回后复核可见性和查询代次，即使关后重开也要断言旧词未交给脚本。
- **封面与页图**：`9ac117d` 的跨源 302 泄漏私有头，`101dfd1` 的视频详情丢失列表变换。[页图与封面](client/test/core/plugin/plugin_image_transform_test.dart)分别用 `imageTransform` 和 `coverTransform`，仅在本机处理。[列表到详情](client/test/features/plugins/extension_store_v2_ui_test.dart)优先采用显式变换，同源可继承列表变换与请求头，跨源清除继承值，重定向逐跳去除跨源私有头。[缓存回归](client/test/features/plugins/extension_cover_test.dart)用 URL、头和变换快照区分缓存键，下载、变换或解码失败只驱逐失败键，核对原键重试与其他键复用。
- **条件头**：`2580129` 跨分支提取常量，把成人 Cookie 固化成默认头。仅提取无条件常量，识别出的成人偏好只在 `showR18Default` 为布尔值 `true` 时随同源接口请求发送。用[转换器回归](tools/keiyoushi-converter/test/converter.test.mjs)覆盖默认关闭、显式开启和未知条件转人工。
- **覆写归属**：`267bf2b` 把嵌套辅助类的预览 Referer 提升为默认头。用词法作用域栈和同模块源类型继承链识别 Unicode、反引号标识符及工厂内的源类。仅绑定唯一无参成员覆写 `headersBuilder()`，排除局部函数、带参重载与辅助类型。页图白名单核对同一声明的完整返回表达式，拼接或归属不明转人工。用[覆写夹具](tools/keiyoushi-converter/test/fixtures/overrides.mjs)和[宿主联调](client/test/e2e_converter_v11_quickjs_test.dart)核对收录结果及章节、图片的实际请求头。
- **计数**：查询授权 Seen 2× (2026-12-22, 2026-12-23)，封面 Seen 2× (2026-12-23, 2026-12-24)，Kotlin 作用域 Seen 1× (2026-12-24) | 状态：已固化（`4fb6de3`、`16dab89`、`0a4d420`、`f5a5946`、`bf0d7bf`）

### Android 冷启先等视口可布局，海报网格独立保证非负宽度
- **证据**：`7b10447` 在 API 36 模拟器的 `0×0` 预热帧按三列计算 `(0 − 2 × 10) / 3 ≈ −6.7dp`，导致 `Wrap` 挂载中断。筛选后残留三张视频卡，搜索聚焦触发 `_FocusInheritedScope`、`_dependents.isEmpty` 红屏，白屏点击时报 `RenderStack NEEDS-LAYOUT`。仅拦截零尺寸仍漏掉 `10×10` 小正视口。
- **做法**：按[布局约束](docs/architecture/subsystems/ui-design.md)，宽不足 260dp **或**高不足 120dp 时延后首页布局。各分区共用 `mihonGridLayout`，列间距占满可用宽度时退为单列，剩余宽度下限为 0。[首页回归](client/test/features/home/home_hub_page_test.dart)覆盖三种密度、书架先后恢复、零尺寸与小正视口恢复、筛选和搜索收起。
- **移动端弹层**：`fa2f97d` 的 `RoomMediaSwitcherSheet` 在 `10×10` 帧底部溢出 257 px。弹层按可用高度限高，宽不足 260 dp 或高不足 120 dp 时直接返回 `SizedBox.shrink()`。[弹层回归](client/test/features/plugins/review_r1_video_parity_regressions_test.dart)覆盖弹出与直接挂载两种路径，恢复正常尺寸后核对搜索状态。
- **计数**：Seen 2× (2026-12-23、2026-12-26) | 状态：已固化（`c315008`、`bdcee46`、`96c6ce7`）

### 写进度或解除起播屏障前先校验视频装载代次
- **证据**：`92ae19d` 从第一集切到漫画再切第二集后，迟到的旧 `PAUSE` 把新集进度写成 98765 ms 并取消了就绪屏障。客户端消息序号与服务端装载序号独立，同集重载也会换代。
- **做法**：按 `media_seq` 校验就绪和播控消息，旧连接用有序的 `CLIENT_READY` 确认换片。按[双人和多人回归](server/internal/hub/room_test.go)的 `TestVideoGenerationAcrossComicSwitch` 延迟投递旧暂停，核对屏障仍在、双方收到第二集 1234 ms 的 `PLAY_AT`，重读存档后进度一致。
- **后台归队**：`b75c2df` 发出就绪后再次切后台会漏掉起播，`3041ed3` 又让补发起播覆盖了手动暂停。反复恢复时[保留待就绪记录](client/test/core/sync/sync_session_buffering_smoothing_test.dart)直到收到本次装载的有效 `PLAY_AT`。每次装载只接受一次自动起播，[三端回环](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)覆盖调速或锁房推高 `seq` 后再投递重复起播。
- **前台恢复**：`0aff4db` 中 Android 房内因切后台暂停后只报 `ONLINE`，成员仍停在旧进度。恢复时若仍有播放意图，紧接着发 `RESYNC_ME`，等待期间拦截旧进度的 `PLAY`。手动暂停或暂离时不自动追平。非 Android 在 `hidden` 时退页也要由 `stopPlayback` 清除挂起态，避免下一页等不到 `resumed`。[生命周期回归](client/test/features/watch_room/watch_exit_audio_regression_test.dart)覆盖恢复、手动暂停和隐藏退页后重播。
- **计数**：后台归队 Seen 3× (2026-12-23, 2026-12-24, 2026-12-27) | 状态：已固化（`5ab18d4`、`c7147f4`、`ccdf0f8`、`19f4b28`）

### 房间分享、播控和凭证删除都要核对目标房间及操作依据
- **活动排序**：`a15ab8a` 失焦时重复落盘把旧漫画排到新视频前，`423bc4f` 按摘要返回顺序改写最近情侣房，分享发错房。仅真实活动推进时间，[重建书架](client/test/features/home/mihon_r2_review_regressions_test.dart)和[失焦、主动重读](client/test/features/home/mihon_r3_review_regressions_test.dart)分别验证。被动刷新保留顺序与 `updatedAtMs`，分享前显示目标。[双房回环](client/test/e2e_comic_reader_test.dart)核对只有选定房收到漫画。
- **冷切空房**：`f8e8a82` 用共享 `currentMedia` 闪现旧视频，`423bc4f` 还把旧进度广播给空房成员。[冷进房](client/test/features/home/mihon_r2_review_regressions_test.dart)等首个快照，[热升级](client/test/features/home/mihon_review_regressions_test.dart)保留本路由已挂载的视频。空房暂停并隐藏旧媒体，[客户端](client/test/core/sync/sync_session_controller_test.dart)阻断双向播控，[服务端](server/internal/hub/room_test.go)拒绝无媒体的 `PLAY_STATE`。[回环测试](client/test/e2e_rooms_and_settings_wiring_test.dart)拖到 9 秒后核对旁观者仍为 0、摘要未播放。
- **退出确认**：`423bc4f` 把负响应和反代 401 当作退出成功，删除唯一重连凭证。[接口](client/test/core/sync/space_api_client_test.dart)要求 HTTP 200、`ok: true` 和布尔型 `removed`，后者仅表示席位是否移除。[房间页](client/test/features/rooms/rooms_and_split_settings_test.dart)遇到 401、500 或 `ok: false` 保留凭证，除非用户点「仅从本机移除」。
- **计数**：三项各 Seen 1× (2026-12-23) | 状态：已固化（`29e19b0`）

### 入站按字段校验，读旧档只净化失效文本，章节排版留在展示层
- **证据**：`423bc4f` 放行请求头和签名参数，`29e19b0` 又因旧标题阻断整库读写。`09af611` 把 `Metadata:` 尾部识别为 URI，改写另一房间时清空合法片名。`dd4fce8` 把章节键 `book:ws:1` 中的命名空间当作链接。
- **做法**：用[共享正反例](shared/protocol/media-examples.json)对齐 Go、Dart 和 Schema。视频标题按 `DisplayText` 保留原值，房间与漫画展示字段按 `PlainText` 检查 URI 起始边界、请求头和签名，`ComicKey` 按完整键判断 URI。读旧档仅净化展示字段，逻辑标识仍严格校验。
- **回归**：[旧书架](client/test/core/comic/local_comic_test.dart)与[多房凭证](client/test/core/space_credentials_store_test.dart)读取旧标题后再保存新房。[Go 读盘](server/internal/hub/offline_test.go)、[跨房写回](server/internal/hub/store_test.go)与[章节重连](server/internal/hub/comic_test.go)核对标题、45678 ms 进度和原章节锚点。
- **章节展示**：`9f361b3` 逐条补序号会让 `1` 和 `第 1 话` 显示成同名，`da4cb8d` 仍会给合并话重复加前缀。仅在 UI 用 `displayTitle` 补齐裸数字或空标题，保留全角编号、带单位的区间与列举（`第１话`、`第1至3话`、`第1、2话`）以及番外、序章等前缀。`resolveDisplayTitles` 在筛选前按完整目录检查碰撞，冲突时显示各自可区分的原文。点击按章节 ID 定位，持久化和共读协议始终使用原始 `title` 与 `id`。[章节回归](client/test/features/comic/comic_ui_test.dart)覆盖格式化、同名消歧、筛选和独立点击。
- **计数**：入站与旧档 Seen 1× (2026-12-23)，章节展示 Seen 1× (2026-12-24) | 状态：已固化（`29e19b0`、`09af611`、`dd4fce8`、`29013ff`、`82507a9`）

### 按仓库隔离插件授权，房间发包与本机解析采用同一来源
- **证据**：`933ac57` 撤权后仍能带请求头取图。`d3b8d8b` 同版本重订后，在途下载可覆盖新脚本，退订清理失败也会留下可执行缓存。
- **做法**：撤权即失效旧页表与预取。执行脚本和写缓存前在串行区复核注册代次，重新授权前清空残留脚本。[插件测试](client/test/core/plugin/comic_plugin_test.dart)覆盖迟到下载、删除失败后重启重订，[回环联调](client/test/e2e_comic_sync_wiring_test.dart)核对撤权后取图请求数。
- **房间换片**：`92ae19d` 中停用源仍能触发全房切换。提交前复核[内置源与仓库授权](client/test/core/e2e_plugin_sync_wiring_test.dart)及控场权，按[切换器测试](client/test/features/rooms/cross_media_switch_ui_test.dart)在打开详情后停用源，调用旧回调，断言没有 `LOAD_MEDIA`。
- **授权范围**：`4fb6de3` 安装仓库 B 的插件会重新启用仓库 A 中已停用的同 ID 源。按 `(repoUrl, pluginId)` 隔离[启停权限](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)。各中心共享已提交的开关，选源回调归会话持有，防止第二中心覆盖或释放主中心的选择。
- **旧坐标**：`55c9671` 在等待授权时可能换了首选仓库。缺 `repo_url` 时在串行区内选源并验权。监听器返回后、发送 `LOAD_MEDIA` 前同步复核来源登记代次，旧坐标再查目录代次和首选源。失效时取消并恢复 `ALL_OFFLINE`。[房间联调](client/test/core/e2e_plugin_sync_wiring_test.dart)覆盖排队刷新、多中心释放、取消及回送解析。
- **旧停用迁移**：`dc567cc` 把核心无记录当作启用，抢在偏好恢复完成前抹掉旧停用项。按空仓库键、旧 ID 键依次读取显式启用、停用或无记录。仅两者都缺失时沿用旧界面选择，串行复读后再迁移。[三态回归](client/test/core/e2e_plugin_sync_wiring_test.dart)暂停首次读取，并覆盖延迟创建、跨服务改开关和重启。
- **已装载的流**：`ebe750d` 在平台接收流到控制器提交之间撤权，仍能重播。在 `open()` 前绑定授权，撤权或提交失败立即对本代流调用 `stop()` 卸载。通知会话按装载代次只报一次 `DETACHED`，释放时间基准席位。旧版空 `repo_url` 持续核对实际选中的仓库、插件和登记代次，避免全局 `catalogRevision` 变化误伤普通源。[平台与实服回归](client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart)覆盖开流中撤权、迟到失败、同 ID 重装和时钟移交。
- **预取生命周期**：`a29de55` 退出阅读器后改设置仍会下载旧页。[非活跃阅读器](client/test/core/comic/comic_next_chapter_prefetch_test.dart)只保存偏好，断言请求数不增、图像缓存不落盘。[视频预解析](client/test/core/player/video_buffer_and_prefetch_test.dart)与漫画页表预取各自透传独立的 Dio `CancelToken`，取消时核对实际 HTTP 已中止、共享客户端的其他请求仍可完成。
- **计数**：授权与缓存 Seen 3× (2026-12-22, 2026-12-23, 2026-12-24)，旧坐标 Seen 2× (2026-12-23, 2026-12-24)，迁移 Seen 1× (2026-12-23)，预取生命周期 Seen 1× (2026-12-24) | 状态：已固化（`d3b8d8b`、`3589c05`、`16dab89`、`9b9000b`、`bc7e19e`、`005f62b`、`ebe750d`、`f5e9226`、`eac0e3e`）

### 下行展示数据逐条校验，保留有效房间状态
- **证据**：`933ac57` 中昵称 `reader.png` 触发全房暂离。`d3b8d8b` 中一条过期气泡仍能阻断有效锚点。
- **做法**：服务端统一处理展示名，客户端对实时消息、快照和增量中的气泡逐条校验。用[同步测试](client/test/core/sync/comic_sync_test.dart)混入旧话、过期、越界及错误类型，断言有效气泡保留、锚点推进、会话未暂离。[回环联调](client/test/e2e_comic_sync_wiring_test.dart)覆盖昵称在广播和归队快照中的显示。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：已固化（`d3b8d8b`、`3589c05`）
