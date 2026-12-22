# Cadence 架构不变量

> **读取时机**：所有代码改动前，特别是状态归属、模块边界与跨端协议变更。
> **适用路径**：`server/**`、`client/**`、`plugins-repo/**`、`protocol/**`

## 模块边界与依赖方向

[功能页面](../../client/lib/features/)经控制器操作本地播放器和可选同步会话。[插件宿主](../../client/lib/core/plugin/)只在本机解析媒体。[服务端](../../server/)处理房间和同步信令，媒体由每台设备直连源站。各轨入口见[子系统索引](subsystems/README.md)。

## 一、 六条绝对架构红线（Architectural Invariants）

1. **本地优先原则（Local-First & Zero-Server Solo Mode）**
   - 单人观看（`SessionMode.solo`）是应用的基础态，**绝不能强制要求用户先登录、先配服务器或先建房才能搜片播放**。
   - `LocalPlayerController` 必须完全独立于 `WsClient` 运行；挂载同步会话（单人热升级为双人/多人）或退出房间回退单人模式时，**不得销毁或重建底层 `media_kit` `Player` 实例**。

2. **双人私密房与多人派对房的严格物理隔离（`DUO_PRIVATE` vs `PARTY_ROOM`）**
   - `DUO_PRIVATE` 必须强制 `MaxMembers = 2`，且在第 2 名成员完成 `JoinByCode` 的同一事务内立即销毁邀请票据并将 `IsLocked = true` 落盘，严禁任何后续第 3 设备挤入私密双人空间；同时服务端需持久化该空间的 `LastMedia` 与 `LastPosMs` 供情侣下次续看。
   - `PARTY_ROOM` 允许 `2 ~ MaxMembers` 人通过同一未过期 `InviteTicket` 加入，并支持房主通过 `ROOM_LOCK` 信令随时手动锁门/开门。

3. **控制流与媒体流严格分离（严禁跨端广播解析后的 m3u8 直链）**
   - `LOAD_MEDIA` 仅广播逻辑坐标 `{ plugin_id, repo_url, media_id, line_index, ep_id, title, start_position_ms }`，各设备必须在本地通过 `JsPluginRuntime` 调用同款插件解析流地址。

4. **单一权威时间基准（严禁 $O(N^2)$ 全员互发 `PROGRESS_TICK`）**
   - 无论双人房还是多人房，统一由服务端选举唯一活跃 `Timekeeper` 更新房间锚点并单向广播权威 `SYNC_TICK`，彻底消除倍速拔河震荡。

5. **智能缓冲屏障与非阻塞体验**
   - `BACKGROUND`（切后台）与 `DETACHED`（控场模式下普通成员本地暂停暂离）不阻塞 `Ready Barrier`；迟到缓冲完成或点击 `RESYNC_ME` 的成员通过服务端单播实时 `PLAY_AT` 精准追平。

6. **远端指令防回环锁与防盗链 Headers 透传**
   - 所有由远端信令驱动的播放器操作必须包裹在 `LocalPlayerController.runRemoteAction`（350ms 防回环冷却锁）内；插件返回的 `headers` 必须原样传给 `Media(url, httpHeaders: headers)`。

## 状态与数据唯一真源

| 状态 | 真源与生命周期 |
| --- | --- |
| 本机播放与个人进度 | [LocalPlayerController](../../client/lib/core/player/local_player_controller.dart) 持有播放器，个人历史存入本机 `SharedPreferences`。 |
| 设备会话 | [SyncSessionController](../../client/lib/core/sync/sync_session_controller.dart) 管理 `SessionMode`、凭证、订阅与本地暂离，房间状态取自服务端快照及后续信令。 |
| 成员资格、锁房、共享续播 | [SpaceStore](../../server/internal/hub/store.go) 将空间记录写入数据目录中的 `spaces.json`。邀请码在内存中按有效期管理，和已绑定设备凭证分开。 |
| 实时播放与屏障 | [Room](../../server/internal/hub/room.go) 维护在线成员、唯一时间基准端、播放锚点、序号和就绪集合。重建房间时从空间记录恢复共享进度。 |
| 本地媒体地址与请求头 | [JsPluginRuntime](../../client/lib/core/plugin/js_plugin_runtime.dart) 在各端调用插件 `getPlayUrl`，按插件 ID 隔离存储。 |

## 高风险区

- 修改 `JoinByCode`、锁房或进度存储前，确认并发抢占最后一个席位、落盘失败、重启后恢复的验证方式。
- 修改选举、屏障或定时器前，核对断线重连、迟到、后台和暂离成员的消息顺序与接收者。
- 修改热挂载、远端指令或插件桥接前，验证播放器身份、回环保护、请求头传递和插件存储隔离。
- 修改[消息结构](../../protocol/ws_messages.schema.json)时，对照[同步协议](../03-SYNC_PROTOCOL_SPEC.md)、[Go 类型](../../server/internal/hub/types.go)及 [Dart 模型](../../client/lib/core/protocol/ws_models.dart)，确认兼容性与失败语义。

<!-- TODO: 启动包的 Go 和 Dart 模型还包含 episode_title，需确认是否将该可选显示字段纳入 LOAD_MEDIA 契约。 -->
