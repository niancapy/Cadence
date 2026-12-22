# 客户端播放与同步

> **读取时机**：修改播放器生命周期、会话切换、对时或进度校正时
> **适用路径**：`client/lib/core/player/**, client/lib/core/sync/**`

## 播放器与会话
- [LocalPlayerController](../../../client/lib/core/player/local_player_controller.dart) 持有 `media_kit` 的 `Player`，经 `ResolveStreamCallback` 获取本机播放地址和请求头。个人最近进度每 8 秒写入 `SharedPreferences`，独看无需 `WsClient`。
- [SyncSessionController](../../../client/lib/core/sync/sync_session_controller.dart) 管理可选的房间连接、成员、暂离和屏障状态。创建与加入由 [SpaceApiClient](../../../client/lib/core/sync/space_api_client.dart) 处理，心跳与重连由 [WsClient](../../../client/lib/core/sync/ws_client.dart) 处理。共享续播取自[服务端快照](sync-server.md)。

## 热升级与热卸载
1. 独看时选择「拉人同看」，`attachSpace` 挂载双人或多人会话。收到 `ROOM_SNAPSHOT` 后，发起端用当前集和实际位置发送 `LOAD_MEDIA`，例如 12 分 34 秒对应 754000 ms。普通加入按快照恢复。
2. 各端按[逻辑坐标](plugin-sdk.md)准备媒体，定位并暂停，准备成功才发 `CLIENT_READY`，按 `PLAY_AT` 定时起播。热升级复用原流，跨源同名集须重新解析。当前仅比较 `epId`，还需验证准备超时不会误报就绪。
3. `HOST_ONLY` 下普通成员暂停时进入 `DETACHED`，只影响本机。`RESYNC_ME` 请求单播追平。暂时断线走重连，主动退出走 `detachToSoloMode`，取消订阅、连接和播放定时器，清理房间状态并继续独看。全程复用同一 `Player`。

## 防回环与时钟校正
- 所有远端播放、暂停、跳转和调速经过 `runRemoteAction`。执行期间和结束后 350 ms 内，`inRemoteGuard` 抑制本机事件回发。
- [ClockSync](../../../client/lib/core/sync/clock_sync.dart) 用 `PING` 发送与 `PONG` 接收时刻的中点估算服务器偏移。最近 5 次采样中，满 3 次起排除往返时间最长的一次，取余下偏移的中位数。
- 跟随端用 `SYNC_TICK` 的位置、时间锚点与基速估算目标位置。协议要求绝对偏差小于 300 ms 时恢复基速，300～2000 ms 时落后用基速的 1.05 倍、超前用 0.95 倍，超过 2000 ms 时跳转并恢复基速。当前客户端将 300 ms 也计入死区，需覆盖 299、300、2000、2001 ms。
