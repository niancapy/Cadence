# 客户端播放与同步

> **读取时机**：修改播放器生命周期、会话切换、对时或进度校正时
> **适用路径**：`client/lib/core/player/**, client/lib/core/sync/**`

## 播放器与会话
- [LocalPlayerController](../../../client/lib/core/player/local_player_controller.dart) 复用调用方持有并最终释放的 `media_kit` 播放器。独看只调用 `ResolveStreamCallback`，将本地文件或流地址及原始请求头交给 `Media`，无需房间连接。首次从零播放允许时长未知，续播定位和同步准备需要可用时长。
- [LocalHistoryStore](../../../client/lib/core/player/local_history_store.dart) 沿用 `SharedPreferences` 的 `cadence_solo_last_media`，只保存最近一集的逻辑坐标和毫秒进度。每 8 秒、播放状态切换、手动定位、换片及释放时保存。独看优先使用显式正数起点，否则按完整坐标匹配续播。损坏记录会输出不含原文的诊断，允许从头播放。共看起点由房间指定。
- [SyncSessionController](../../../client/lib/core/sync/sync_session_controller.dart) 管理可选的房间连接、成员、暂离和屏障状态。创建与加入由 [SpaceApiClient](../../../client/lib/core/sync/space_api_client.dart) 处理，心跳与重连由 [WsClient](../../../client/lib/core/sync/ws_client.dart) 处理。共享续播取自[服务端快照](sync-server.md)。

## 热升级与热卸载
1. `attachSpace` 按需创建双人或多人连接。热升级发起端收到首个 `ROOM_SNAPSHOT` 时，以当前集和此刻的播放位置构造 `LOAD_MEDIA.start_position_ms`。可选展示字段 `episode_title` 为空时省略。普通加入采用快照的 `position_ms`，暂停态定位后保持暂停。
2. [SharedMediaDescriptor.sameEpisode](../../../client/lib/core/protocol/ws_models.dart) 同时比较仓库、插件、媒体、线路和集 ID。相同坐标复用原流，其余重新解析。换片或加入正在播放的房间时，定位暂停成功才发 `CLIENT_READY`，等待 `PLAY_AT` 定时起播。等待时长超过 15 秒或解析异常时提示重试并上报暂离。
3. `HOST_ONLY` 下普通成员暂停时进入 `DETACHED`，只影响本机。`RESYNC_ME` 请求单播追平。暂时断线走重连，主动退出走 `detachToSoloMode`，取消订阅、连接和播放定时器，恢复基速并继续独看。退出、新快照或换片会使旧的异步准备结果失效。

## 防回环与时钟校正
- 所有远端播放、暂停、跳转和调速经过 `runRemoteAction`。执行期间和最后一个重叠操作结束后 350 ms 内，`inRemoteGuard` 抑制播放事件回发和定时进度上报。
- [ClockSync](../../../client/lib/core/sync/clock_sync.dart) 以发送、接收时刻的中点估算偏移，丢弃负往返时间及超过 30 秒的样本。保留最近 5 次有效采样，满 3 次起排除往返时间最长的一次，取余下偏移的中位数，偶数个取中间两项的均值。
- 仅时间基准端发送 `PROGRESS_TICK`。跟随端用 `SYNC_TICK` 的位置、时间锚点与基速估算目标位置。绝对偏差小于 300 ms 时恢复基速，300～2000 ms 时落后用基速的 1.05 倍、超前用 0.95 倍，超过 2000 ms 时跳转并恢复基速。
