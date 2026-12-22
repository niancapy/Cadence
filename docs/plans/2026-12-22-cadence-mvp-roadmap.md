# Cadence 全模式视频 MVP 与多 Worker 路线图（2026-12-22）

> 仅用于需要落盘的大方案或跨窗口/跨 Agent 交接；完成后删除或归档，避免误提交临时草稿。

- **目标与验收标准**：三周交付 Android、iOS、Windows、macOS 的 Solo、Private Duo、Party Room 视频闭环。无中转服能独看，双人绑定跨重启续看，3～10 人弱网下只有一个时间基准。升降级复用同一 Player，信令只传逻辑坐标。各波以测试结果和设备实测记录验收。V2～V4 单独排期。
- **当前状态**：Wave 1 从 `念念/ci-and-roadmap` 的 `4160e38` 开始，起点工作树干净，仅跟踪 README 和 Git 忽略文件。本次提交范围为 CI 和本计划。并行脚手架提交 `d5b0d12` 已导入启动包并补上 `server/go.sum`，待协调者合入。下文按 `duosync-all-modes-starter-kit.zip` 内相对路径审计，保留原包名与命令名。

## 进度

- [x] Wave 1 审阅启动包、编排四项 CI 检查和四轨任务。
- [ ] Wave 2 · M1 第 1 周，完成独看和本地续播，建立服务端测试基线。
- [ ] Wave 3 · M2 第 2 周，联调双人配对、热升级、退出、重启续看。
- [ ] Wave 4 · M3 第 3 周，验收多人控场、屏障、弱网恢复与四端体验。
- [ ] Wave 5～7 在视频 MVP 通过后依次扩展音频、阅读、语音。

## 已排除的死路 / 关键发现

- **基线与构建**。启动包的 `README.md` 需要先建四端壳。`Makefile` 有服务端启动、Linux 构建、拉取客户端依赖和 JSON 解析命令。包内缺少四端工程、`server/go.sum`、`client/pubspec.lock`、Go、Dart 和 JS 测试。`client/pubspec.yaml` 声明 Dart `>=3.5.0 <4.0.0`、`quickjs_engine ^0.3.0`、media_kit 和 flutter_test，实际依赖组合待解析锁定。静态分析和宿主测试可先跑，原生库加载须在目标设备验证。
- **A · API 与存储**。`server/go.mod` 为 Go 1.23，依赖 coder/websocket v1.8.12。`server/cmd/duosync-server/main.go` 已接入 `/healthz`、创建、邀请、加入和带令牌校验的 `/ws`。`server/internal/hub/store.go` 用互斥锁控制加入，双人第二席锁房并删除本次票据，空间和进度写入 `spaces.json`。邀请表仅驻内存，多张票据只删一张。读盘及部分保存错误被忽略，加入保存失败时内存已经变更。持有有效邀请码时，同设备重新加入路径只比对设备 ID 就返回既有凭证，需补身份校验和回归。
- **A · 房间**。`server/internal/hub/types.go` 定义信封、媒体、成员和快照。`server/internal/hub/room.go` 已有房主权限、锁房、选举、屏障、晚到单播、聊天和进度保存。全员后台或暂离时选举仍可回退到在线成员。10 秒计时器触发强开仍要求至少一人就绪。计划的 Party 上限为 16，存储实现允许 24，建议按计划统一到 16。
- **B · 解析**。`client/lib/core/plugin/js_plugin_runtime.dart` 已写 QuickJS 消息桥、HTTP、XPath、MD5/Base64、分插件存储和异步调用，`client/lib/core/plugin/plugin_models.dart` 已定义视频模型。缺订阅、安装、切换和缺源对齐流程。`client/lib/main.dart` 每次启动新建设备 ID，解析回调固定返回同一 HLS，尚未接通运行时。
- **B · 样例**。`plugins-repo/index.json` 的两个脚本路径相对索引解析。`plugins-repo/examples/mock_vod_demo.js` 的两部样片依赖公网。实测首集为 `bbb_demo_ep1`，两处 UI 写死 `bbb_hls_1080p`，样例兜底首条会掩盖错误。`plugins-repo/templates/maccms_v10_template.js` 使用占位域名并把原始播放 URL 当作 `epId`。直接接入会通过 `ep_id` 广播直链，须先改为稳定逻辑 ID，由各端独立解析。
- **C · 播放与同步**。`client/lib/core/player/local_player_controller.dart` 已透传 Headers、控制速率和跳转、用 350 ms 冷却抑制远端回环，每 8 秒更新最近一条本地进度。准备媒体时等待时长超时会继续，须验证失败时不会误报就绪。`client/lib/core/sync/` 中 `space_api_client.dart` 只封装创建和加入，`ws_client.dart` 有心跳与重连，`clock_sync.dart` 过滤高 RTT 后取偏移中位数，`sync_session_controller.dart` 已挂接快照、热切换、暂离、归队、气泡及三区间校正。同集复用只比较 epId，跨源重名与旧会话回调缺回归。
- **C · 契约**。`protocol/ws_messages.schema.json` 列出 18 类消息并约束信封，payload 只要求对象，锁房定义尚未绑定到消息类型。`client/lib/core/protocol/ws_models.dart` 含媒体和屏障模型。`docs/03-SYNC_PROTOCOL_SPEC.md` 将恰好 300 ms 归入微调，客户端用 `<= 300` 作死区。建议按规范测试 299、300、2000、2001 ms。
- **D · 界面**。`client/lib/features/home/home_hub_page.dart` 有演示播放、最近记录、创建和加入。`client/lib/features/watch_room/watch_page.dart` 有视频、方向键、热升级弹窗、三态 HUD、POKE 发送、就绪计数和归队入口。缺真实选源选集、常驻伴侣卡、等待者点名、触觉反馈及多尺寸回归。
- **交接依据**。按启动包 `AGENTS.md` 和 `docs/02-OSS_REFERENCE_GUIDE.md` 保留本地解析与轻量信令，按 `docs/01-PROJECT_PLAN.md` 排期，插件导出遵循 `docs/04-PLUGIN_SDK_SPEC.md`。无中转服与完全断网分两次验收，后者使用本地授权样片。

## 下一步与验证命令

- 下一步：协调者合入脚手架、设计规范和本次 CI 后，统一基线提交。立即并发派发下表 A2、B2、C2、D2。沿用 `SharedMediaDescriptor` 和 `ResolveStreamCallback`，先用固定输入独立开发，再合并实测。
- 验证：Wave 1 已通过 `go run github.com/rhysd/actionlint/cmd/actionlint@v1.7.9 .github/workflows/ci.yml` 和 mock 搜索到取流实测。在 `d5b0d12` 上只读运行 JSON 解析、`node --check`、`node scripts/rule-index.mjs check` 和根规则行数检查（32 行）均通过。Windows 下 `go mod verify`、`go vet ./...`、`go build ./...` 通过，`go test ./...` 报告两个包均无测试。本机缺 Flutter，Linux 竞态检测和四端运行待验证。
- 以下为各包交付时的命令。Go 在 `server/` 执行，Flutter 在 `client/` 执行，Node 和 JSON 检查在根目录执行。测试目录由对应 Worker 随实现交付。每行继承同字母的角色和独占边界，跨轨接口先约定样例，由文件所有者修改。

| 轨道与角色 | 每波独占写入范围 |
| --- | --- |
| Track A · Codex Worker | `server/`，含 Go 测试和部署文件 |
| Track B · Codex Worker | `client/lib/core/plugin/`、`plugins-repo/`、`client/test/plugin/` |
| Track C · Codex Worker | `client/lib/core/player/`、`client/lib/core/sync/`、`client/lib/core/protocol/`、`protocol/`、`client/test/player/`、`client/test/sync/`、`client/test/protocol/`。指定 C 统一接线和管理 `client/lib/main.dart`、`client/lib/core/config/app_config.dart`、`client/pubspec.yaml`、`client/pubspec.lock` 与四端工程 |
| Track D · Antigravity Worker | `docs/design/`、`client/lib/features/`、`client/test/features/`，含交互稿和 Widget 测试 |

**Wave 2 · M1，第 1 周可立即派发的四包**

| 包 | 前置与交付 | 验收与实测命令 |
| --- | --- | --- |
| A2 · 服务基线 | Wave 1 的 Go 源码。核验 go.sum，补存储读写错误处理、双人抢位与票据测试，验证健康检查 | `go mod verify`、`go vet ./...`、`go build ./...`、`go test -race ./...`。并发加入恰好一名新成员成功，写失败可重试，坏文件报错且保留原数据 |
| B2 · 本地插件 | Wave 1 的 SDK 和索引。实现订阅、相对路径解析、脚本切换和搜索 → 详情 → 选集 → 播放源，修正 MacCMS ID，用本地响应夹具覆盖模板 | `node --test plugins-repo/test/*.test.js`、`flutter test test/plugin`。两部样片返回不同流，未知集报错，模板 ID 不含 URL，Headers 保真，存储互相隔离 |
| C2 · 四端独看 | Wave 1 的 Dart 源码。先在独立临时目录运行 `flutter create --platforms=android,ios,windows,macos duosync_client`，仅移入所需平台文件。锁定依赖，接通解析回调和本地样片，补退出写入、暂停保存与防回环测试 | `flutter pub get`、`flutter analyze --no-fatal-infos`、`flutter test test/player`。用假解析器验证 350 ms 内无回发，合入 B2 后断开中转服播放两部样片，断网重启本地样片续播 |
| D2 · 独看体验 | Wave 1 设计规范和视频模型。用固定数据做订阅、搜索、按插件返回的 ID 选集、最近观看、播放 HUD、键盘和触屏交互，交付窄屏与桌面稿 | `flutter test test/features`、`flutter run -d windows`。空列表、失败重试、续看和切集均可操作，独看无需填写服务地址。合入 B2、C2 后核验实际播放 |

**Wave 3 · M2，第 2 周并行双人联调**

| 包 | 前置与交付 | 验收与实测命令 |
| --- | --- | --- |
| A3 · 配对与部署 | A2。双人绑定时清掉该空间全部票据，修复仅凭设备 ID 复用凭证的问题，验证重启快照、暂停和末人离开落盘，联调 WSS 反代与 Party 发码锁房 | `go test -race ./...`、`go run ./cmd/duosync-server -addr :8080 -data ./data`。两张旧码均失效，第三设备被拒，已绑定设备重启后凭证可用、进度相同 |
| B3 · 缺源对齐 | B2 和已约定的媒体描述。按仓库地址、插件 ID 查找和安装受信来源，处理离线、缺失和 ID 不符 | `flutter test test/plugin`。新设备可本地解析同一集，缓存命中无需重复下载，不匹配的脚本无法进入播放 |
| C3 · 会话切换 | C2、B2 和 A2 的快照样例。持久化设备身份及配对凭证，接入 B3，补邀请接口、热切换、时钟与消息载荷契约测试 | `flutter test test/sync test/protocol`。在播放到 12 分 34 秒时升级时发送 754000 ms，退出复用 Player，跨源同名集重新解析，消息无流 URL 或 Headers，缺源失败不发 CLIENT_READY |
| D3 · 伴侣体验 | D2 与快照样例。交付配对卡、邀请码失效、伴侣在线态、共享续播、POKE 触觉与轻气泡、返回独看 | `flutter test test/features`。两端配对后隐藏旧码，重进一键续看，戳一戳仅显示一次，退出时视频持续 |

**Wave 4 · M3，第 3 周并行多人验收**

| 包 | 前置与交付 | 验收与实测命令 |
| --- | --- | --- |
| A4 · 多人房间 | A3 与 M2 消息样例。统一容量，补 HOST_ONLY 权限、有效 Timekeeper 切换、屏障超时、慢客户端与断连测试 | `go test -race -count=10 ./internal/hub`。3～10 人仅一名有效基准端，全员暂离无基准，后台免等，有就绪者时 10 秒可开播，晚到者单播追平 |
| B4 · 弱网解析 | B3。补并发安装、同名集跨源、超时重试和过期结果测试 | `flutter test test/plugin`、`node --test plugins-repo/test/*.test.js`。同一源并发只安装一次，失败可重试，旧流不会覆盖新集 |
| C4 · 稳态同步 | C3 与 M2 快照。补跨房序号重置、旧定时器清理、切集隔离、失联恢复与边界校正 | `flutter test test/player test/sync test/protocol`。死区保持原速，中间区按基速乘 1.05 或 0.95，大偏差跳转。暂离不跟随，RESYNC_ME 后归队，旧房不再驱动 Player |
| D4 · 多人控场 | D3 与屏障样例。完成头像簇、署名气泡、锁房、等待名单、先开播、暂离及归队操作 | `flutter test test/features`。房主和成员分别验权，3、10 人布局无溢出，切后台不阻塞他人，恢复后能归队 |

**Wave 5～7 · MVP 后按版本派发**

各波先由 C 和 A 确认消息样例，B 提供本地数据样例，D 按样例开发。表内同波任务可同时启动。每波集成后回归已有视频模式。

| 包 | 前置与交付 | 验收与实测命令 |
| --- | --- | --- |
| A5 · V2 音频 | M3。共享歌单、Party 点歌队列和轮播顺序 | `go test -race ./...`，并发点歌顺序一致，重连不重复消费 |
| B5 · V2 音频 | M3。增加 audio 插件模型、歌曲、播客和歌词样例 | `flutter test test/plugin`，本地可解析音轨和带时间戳歌词 |
| C5 · V2 音频 | M3。接入 audio_service、锁屏控制、后台播放和歌词时间轴 | `flutter test test/player test/sync`，双端切后台后进度和歌词重新对齐 |
| D5 · V2 音频 | M3。单人歌单、双人歌词、派对点歌界面 | `flutter test test/features`，三种模式可各自完成选曲与切歌 |
| A6 · V3 阅读 | V2。章节、页码、归一化坐标气泡和成员进度 | `go test -race ./...`，同章自由翻页互不覆盖，坐标限制在 0～1 |
| B6 · V3 阅读 | V2。增加 comic、novel 目录及章节样例 | `flutter test test/plugin`，条漫、文本均可定位到指定章节 |
| C6 · V3 阅读 | V2。扩展阅读位置契约、本地书签、视口跟随与自由翻页 | `flutter test test/sync test/protocol`，跨尺寸能定位同一分镜，退出跟随后保留本地位置 |
| D6 · V3 阅读 | V2。书架、条漫与翻页阅读器、双人气泡、多人页边头像轨 | `flutter test test/features`，点头像可跳页，缩放后气泡位置正确 |
| A7 · V4 语音 | V3。语音入房授权、双人信令、coturn 与 4 人以上 LiveKit SFU 接入 | `go test -race ./...`，非成员被拒，双人可中继，四人可入会 |
| C7 · V4 语音 | V3。flutter_webrtc 通话、麦克风权限、路由切换及退房释放 | `flutter test test/sync`，双端直连和中继均能通话，四人切入 SFU，挂断后视频继续 |
| D7 · V4 语音 | V3。麦克风授权、静音和说话人状态 | `flutter test test/features`，Solo 隐藏语音，拒绝授权后仍可观看 |

- V4 沿用 B 的媒体解析。启动前由协调者确定三人房语音路由，原计划只明确双人和四人以上。
- 每波集成验证执行 `go vet ./...`、`go build ./...`、`go test -race ./...`、`flutter pub get --enforce-lockfile`、`flutter analyze --no-pub --no-fatal-infos`、`flutter test --no-pub`。根目录执行 `make validate-json` 和 `node --test plugins-repo/test/*.test.js`。CI 的 JSON 与 JS 语法检查独立于行为测试。
- 实机验证先用 `flutter devices` 选取四端设备。在相应宿主机执行 `flutter run -d <设备ID>` 验证独看。共看时先启动 A3 服务，用 `curl -fsS http://127.0.0.1:8080/healthz` 验活，再用 `flutter run -d <设备ID> --dart-define=DUOSYNC_SERVER_URL=<设备可达的服务地址>`。按当波场景记录系统、设备、人数、起止位置、断网和恢复结果，列出失败与未测平台。
