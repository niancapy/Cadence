# LESSONS.md

> 同一坑踩第 2 次记入本文件（保持 ≤20 条）；不同日期累计 `Seen 3×` 或 P0 事故，晋升进 `docs/architecture/invariants.md` 或固化为 lint/单测后移除；疑似过期标 `stale`。

## 模板
### <一句话规则>
- **证据**：<commit/PR + 根因>
- **做法**：<可执行规避或验证方式>
- **计数**：Seen 1× (YYYY-MM-DD) | 状态：active

---

## 活跃条目

### 聚合搜索的整个结果区要同时监听影视和漫画
- **证据**：`fb2f185` 中影视先返回空时，空态替换了唯一监听漫画的组件，迟到的漫画命中无法显示。部分漫画源失败时，横幅也只统计了影视错误。
- **做法**：用 `Listenable.merge` 包住包括空态在内的结果区。先展示本轮已有命中，合计两类失败，等所选范围内的搜索都结束后再判空。`ba258ea` 的[聚合回归 P1-1、P1-3](client/test/features/home/uiux_skeleton_v2_test.dart)覆盖空书架、仅漫画、延迟返回和部分失败。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 切换查询词或来源时立即清空旧命中并作废旧详情
- **证据**：`ba258ea` 等待新查询时仍可点击上轮影视行，打开旧详情并播放其他来源的影片。
- **做法**：发请求前同步清空命中和详情，递增搜索与详情代次，异步返回时分别复核。`7017fb7` 的[换源与换词回归 R2 P1-1a/b](client/test/features/home/uiux_skeleton_v2_test.dart)暂挂新请求，先确认旧行消失，再放行并核对新结果。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 多源结果行的 Key 要包含仓库、插件和媒体 ID
- **证据**：`fb2f185` 中两个漫画扩展都返回 `river`，仅用 `mediaId` 生成的行键触发 Flutter 重复 Key 断言。
- **做法**：漫画行复用 `bookKey`，影视行组合 `repoUrl`、`pluginId` 和 `mediaId`。按 `ba258ea` 的[同 ID 回归 P1-4](client/test/features/home/uiux_skeleton_v2_test.dart)让两个扩展返回同一媒体 ID，分别按键定位两行。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 本地书架恢复与远端搜索代次分开维护
- **证据**：`ba258ea` 中首页已按新目录重新搜索，扩展面板和异步书架恢复又分别取消了新请求。停用影视扩展后，「发现」的漫画查询词还在，结果却消失了。
- **做法**：由共享控制器的持有方在 `catalogRevision` 变化时取消一次旧搜索，页面可见时恢复有效查询。`replaceComics` 只替换书架。`7017fb7` 的[书架回归 R2 P1-2a/b](client/test/features/home/uiux_skeleton_v2_test.dart)分别停用无关扩展、在请求中途恢复空书架，核对远端漫画结果仍能到达。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### Stack 中的抽屉要把稳定的 Key 放在最外层 Positioned
- **证据**：`a15ab8a` 中解析遮层消失时，Flutter 重新匹配了相邻的无键 `Positioned`，卸载邀请表单，用户刚填的控场方式和昵称恢复成默认值。
- **做法**：在 `Stack` 的直接子节点上按抽屉类型设稳定的 `ValueKey`。`f382607` 的[邀请回归 P1-1](client/test/features/home/mihon_r3_review_regressions_test.dart)在等待时改表单，分别走解析成功和失败重试，核对面板 Element 身份与首次建房参数。
- **计数**：Seen 1× (2026-12-23) | 状态：active

### 插件撤权或切入本地收藏时作废旧查询，隔离本地筛选词
- **证据**：`3d3f1cd` 用[退订回归](client/test/core/e2e_plugin_sync_wiring_test.dart)阻止迟到索引写回。`f8e8a82` 切页后仍会外发收藏词并接受旧漫画结果，`fb2f185` 撤权后仍能点击旧命中。
- **做法**：目录变更或进入收藏时作废影视、漫画查询和详情，按当前授权过滤扩展命中。外搜只读允许外发的查询，离开收藏时清除本地词。用[隐私回归 P1-3](client/test/features/home/mihon_r2_review_regressions_test.dart)核对两类插件回调和迟到结果，用[撤权回归 P1-2a/b](client/test/features/home/uiux_skeleton_v2_test.dart)核对退订、移除或停用写盘失败后旧命中消失、收藏保留。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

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

### 连接设置、REST、WebSocket 和凭证共用中转服地址规则
- **证据**：`6faf907` 修复了子路径丢失和尾斜杠导致的凭证失配。`423bc4f` 中弹窗接受了存储层拒绝的查询串，`29e19b0` 解析非法 IPv6 时抛出范围异常。
- **做法**：弹窗和存储共用 `RoomPreferences.validateServerUrl`，保存成功后才更新页面。凭证和端点统一用 `AppConfig.normalizeServerBaseUrl`。[连接设置回归](client/test/features/home/mihon_review_regressions_test.dart)核对错误输入可修改、原配置保留，[接口测试](client/test/core/sync/space_api_client_test.dart)核对尾斜杠归一、子路径保留和不同前缀的凭证隔离。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

### Dart 接口新增可选命名参数时，同步检查跨目录测试替身
- **证据**：`7f88582` 给 `SpaceApiClient.createSpace` 增加 `controlMode`，首页测试的 `_StubSpaceApiClient` 漏接，触发 `invalid_override`。`47c7687` 在并行分支补齐了签名。
- **做法**：在 `client/` 用 `rg 'extends SpaceApiClient|implements SpaceApiClient|createSpace\(' lib test` 核对覆写和调用，合并后跑 `flutter analyze --no-pub --no-fatal-infos`。
- **计数**：Seen 1× (2026-12-22) | 状态：active

### 窄屏按实际可用高度排布，横屏编辑时底栏给软键盘让位
- **证据**：`29ea1e3` 中换行工具栏和三键栏遮挡操作，`fb2f185` 中父层消耗底部 `padding` 后导航标签被遮住。`29e19b0` 中横屏漫画悄悄话溢出 39 px，底栏挡住发送键。
- **做法**：工具栏与提示顺排，弹窗补足安全区差额，底部导航用 `SafeArea(maintainBottomViewPadding: true)`。[导航回归](client/test/features/home/uiux_skeleton_v2_test.dart)覆盖 48 dp 三键栏和两种底部 padding。编辑时收起底栏，按 `09af611` 的[视频与漫画回归](client/test/features/rooms/rooms_and_split_settings_test.dart)在 844×390、键盘高 180 dp 时实点发送，收起后核对底栏恢复、画布实例保留。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：active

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

### 房间分享、播控和凭证删除都要核对目标房间及操作依据
- **活动排序**：`a15ab8a` 失焦时重复落盘把旧漫画排到新视频前，`423bc4f` 按摘要返回顺序改写最近情侣房，分享发错房。仅真实活动推进时间，[重建书架](client/test/features/home/mihon_r2_review_regressions_test.dart)和[失焦、主动重读](client/test/features/home/mihon_r3_review_regressions_test.dart)分别验证。被动刷新保留顺序与 `updatedAtMs`，分享前显示目标。[双房回环](client/test/e2e_comic_reader_test.dart)核对只有选定房收到漫画。
- **冷切空房**：`f8e8a82` 用共享 `currentMedia` 闪现旧视频，`423bc4f` 还把旧进度广播给空房成员。[冷进房](client/test/features/home/mihon_r2_review_regressions_test.dart)等首个快照，[热升级](client/test/features/home/mihon_review_regressions_test.dart)保留本路由已挂载的视频。空房暂停并隐藏旧媒体，[客户端](client/test/core/sync/sync_session_controller_test.dart)阻断双向播控，[服务端](server/internal/hub/room_test.go)拒绝无媒体的 `PLAY_STATE`。[回环测试](client/test/e2e_rooms_and_settings_wiring_test.dart)拖到 9 秒后核对旁观者仍为 0、摘要未播放。
- **退出确认**：`423bc4f` 把负响应和反代 401 当作退出成功，删除唯一重连凭证。[接口](client/test/core/sync/space_api_client_test.dart)要求 HTTP 200、`ok: true` 和布尔型 `removed`，后者仅表示席位是否移除。[房间页](client/test/features/rooms/rooms_and_split_settings_test.dart)遇到 401、500 或 `ok: false` 保留凭证，除非用户点「仅从本机移除」。
- **计数**：三项各 Seen 1× (2026-12-23) | 状态：已固化（`29e19b0`）

### 入站按字段严格校验，读旧档只净化失效的展示文本
- **证据**：`423bc4f` 放行请求头和签名参数，`29e19b0` 又因旧标题阻断整库读写。`09af611` 把 `Metadata:` 尾部识别为 URI，改写另一房间时清空合法片名。`dd4fce8` 把章节键 `book:ws:1` 中的命名空间当作链接。
- **做法**：用[共享正反例](shared/protocol/media-examples.json)对齐 Go、Dart 和 Schema。视频标题按 `DisplayText` 保留原值，房间与漫画展示字段按 `PlainText` 检查 URI 起始边界、请求头和签名，`ComicKey` 按完整键判断 URI。读旧档仅净化展示字段，逻辑标识仍严格校验。
- **回归**：[旧书架](client/test/core/comic/local_comic_test.dart)与[多房凭证](client/test/core/space_credentials_store_test.dart)读取旧标题后再保存新房。[Go 读盘](server/internal/hub/offline_test.go)、[跨房写回](server/internal/hub/store_test.go)与[章节重连](server/internal/hub/comic_test.go)核对标题、45678 ms 进度和原章节锚点。
- **计数**：Seen 1× (2026-12-23) | 状态：已固化（`29e19b0`、`09af611`、`dd4fce8`、`29013ff`）

### 插件授权、页表与脚本缓存按注册代次隔离
- **证据**：`933ac57` 撤权后仍能带请求头取图。`d3b8d8b` 同版本重订后，在途下载可覆盖新脚本，退订清理失败也会留下可执行缓存。
- **做法**：撤权即失效旧页表与预取。执行脚本和写缓存前在串行区复核注册代次，重新授权前清空残留脚本。[插件测试](client/test/core/plugin/comic_plugin_test.dart)覆盖迟到下载、删除失败后重启重订，[回环联调](client/test/e2e_comic_sync_wiring_test.dart)核对撤权后取图请求数。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：已固化（`d3b8d8b`、`3589c05`）

### 下行展示数据逐条校验，保留有效房间状态
- **证据**：`933ac57` 中昵称 `reader.png` 触发全房暂离。`d3b8d8b` 中一条过期气泡仍能阻断有效锚点。
- **做法**：服务端统一处理展示名，客户端对实时消息、快照和增量中的气泡逐条校验。用[同步测试](client/test/core/sync/comic_sync_test.dart)混入旧话、过期、越界及错误类型，断言有效气泡保留、锚点推进、会话未暂离。[回环联调](client/test/e2e_comic_sync_wiring_test.dart)覆盖昵称在广播和归队快照中的显示。
- **计数**：Seen 2× (2026-12-22, 2026-12-23) | 状态：已固化（`d3b8d8b`、`3589c05`）
