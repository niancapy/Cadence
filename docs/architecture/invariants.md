---
title: 架构不变量
paths:
  - "server/**"
  - "client/**"
  - "plugins-repo/**"
  - "protocol/**"
---

# 架构不变量

> **读取时机**：修改模块依赖边界、核心状态真源、高风险模块或跨模块重构前

只记静态检查拦不住的边界与真源；只写文件路径与符号名，不抄实现代码。

## 项目目标与量化护栏
- **首要目标**是让独看无需中转服，切换双人或多人模式时复用播放器，保持播放连续并隔离各房间的凭证与进度。
- 以下为 2026-12-30 在 Windows amd64、Go 1.27.3、Node 26.13.1、Flutter 3.50.4、`GOMAXPROCS=2` 下的单次实测，使用本机已有缓存。评估回退时在同等环境复测，记录差异与原因。
  - **构建**。从仓库根目录执行 `go -C server build -o <临时目录>/cadence-server.exe ./cmd/cadence-server` 耗时 0.65 秒，未压缩产物 10,976,768 字节。
  - **全量验证**。根目录 `make verify` 耗时 279.85 秒，其中 `flutter test --no-pub` 用时 3 分 51 秒，1,646 个测试通过。
  - **核心指标**。双端同步播放位置偏差 P95 为 `<FILL>` ms，待在相同设备与网络条件下实测。下文的 350 ms 是防回环冷却时间。

## 模块边界与依赖方向
- **本地优先**：[LocalPlayerController](../../client/lib/core/player/local_player_controller.dart) 独立于 `WsClient`。`SessionMode.solo` 搜片播放无需登录、配置中转服或建房。[SyncSessionController](../../client/lib/core/sync/sync_session_controller.dart) 挂载或退出时复用原 `Player`。
- **信令与媒体分离**：[LOAD_MEDIA](subsystems/plugin-sdk.md) 只传逻辑坐标。各端用 [JsPluginRuntime](../../client/lib/core/plugin/js_plugin_runtime.dart) 独立解析，服务端不代理媒体，房间不传播直链或请求头。

## 状态与数据唯一真源
- **空间隔离**：[SpaceStore](../../server/internal/hub/store.go) 持久化成员、锁态和共享进度，`InviteTicket` 只驻内存。`DUO_PRIVATE` 固定两席，`JoinByCode` 绑定第二台设备、销票与永久锁房必须在同一事务完成，拒绝第三台设备，持久化 `LastMedia` 与 `LastPosMs`。`PARTY_ROOM` 支持 2 至 `MaxMembers` 人复用有效票据，房主通过 `ROOM_LOCK` 开关房门。
- **唯一时间基准**：[Room](../../server/internal/hub/room.go) 持有在线成员、播放锚点、序号与就绪集合。`electTimekeeperLocked` 选出唯一活跃 Timekeeper，只有它的 `PROGRESS_TICK` 能更新同步锚点，由服务端单向广播 `SYNC_TICK`。
- `LocalPlayerController` 用 `SharedPreferences` 记录个人进度。`SyncSessionController` 管理本机模式、凭证和订阅，房间状态以 `ROOM_SNAPSHOT` 及后续信令为准。

## 高风险区（改前确认方案与回归方式）
- **智能缓冲屏障**：`Room.evaluateBarrier` 排除 `BACKGROUND` 和 `DETACHED`。播放中的迟到成员与 `RESYNC_ME` 请求者只接收定向追平的 `PLAY_AT`。回归断线重连、超时与消息顺序。
- **防回环与请求头透传**：远端操作统一经过 `LocalPlayerController.runRemoteAction` 和 350 ms 冷却。`PlayStreamSource.headers` 原样传入 `Media.httpHeaders`。回归热切换、插件存储隔离和防盗链播放。
- `JoinByCode` 覆盖并发抢位、落盘失败和重启续播。[消息结构](../../shared/protocol/protocol.v1.json) 与 [Go 类型](../../server/internal/hub/types.go)、[Dart 模型](../../client/lib/core/protocol/ws_models.dart) 同步审查兼容性与失败语义。

- **授权覆盖整个阅读会话**。[仓库服务](../../client/lib/core/plugin/plugin_repository_service.dart)是登记和启停真源。发起房间装载、同话复用、取页、预取和重试均受当前登记约束。撤权或替换立即废弃旧代次及其请求头。同 ID 重装必须重新解析。下载后的执行与缓存写入受登记代次约束。退订以核心撤权为准，即使清理中断，重订也必须隔离残留脚本。
- **展示数据独立失败**。[Room](../../server/internal/hub/room.go) 规范成员昵称，快照和广播共用安全展示值。[漫画协议解析](../../client/lib/core/sync/comic_protocol.dart)在单条气泡内处理无效展示字段。快照、状态广播和独立事件中，单条气泡均不能改变跟随状态或中断锚点与成员更新。

## 关键历史决策（防反复推翻）
- 2026-12-22：三种模式共用本地播放器，按需挂载同步层，保障独看与退房不断流。双人和多人共用 `Room`，由 `SpaceKind` 隔离席位与票据策略。
