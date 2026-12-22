# 同步服务与协议

> **读取时机**：修改空间、票据、权限、同步信令或缓冲屏障前
> **适用路径**：`server/**, protocol/**`

## 空间与身份
[HTTP 入口](../../../server/cmd/cadence-server/main.go)将成员资格、票据和共享续播交给 [SpaceStore](../../../server/internal/hub/store.go)。`GET /healthz` 用于验活。以下接口均为 POST，时间戳和播放位置以毫秒计。

| 接口 | 请求字段 | 结果与边界 |
| --- | --- | --- |
| `/api/v1/space/create` | `kind`、`device_id`、`nickname`、`space_name`、`max_members`、`ttl_minutes` | 返回空间、角色、成员 `token`、六位 `code` 和 `expires_at`。默认 `CO_CONTROL`。 |
| `/api/v1/space/join` | `code`、`device_id`、`nickname` | 返回成员凭证、锁态、控场模式、`last_media` 和 `last_pos_ms`。拒绝失效票据、锁房或满员后的新设备。 |
| `/api/v1/space/invite` | `space_id`、`device_id`、`token`、`ttl_minutes` | 校验成员身份，返回新码与到期时间，默认 60 分钟。已锁房或已配对的双人空间拒绝增发。 |

- `DUO_PRIVATE` 强制两席，初始配对码默认 24 小时。第二人绑定时原子销票并永久锁房。暂停、切集与末人离开时保存 `LastMedia`、`LastPosMs`，重建房间从 `spaces.json` 恢复。
- `PARTY_ROOM` 默认 8 席，初始码默认 120 分钟，限期内多人复用，可增发。服务端现支持 2～24 席，产品规划上限 16，待统一。
- 邀请只驻内存，已绑定设备凭各自令牌重连。当前 `CreateInviteForSpace` 也允许未配对双人空间补码，原定增发仅面向多人房。`JoinByCode` 仅删除用过的码，同设备凭证复用、写盘失败回滚与多票据失效仍需回归。

## WebSocket 信令
`/ws` 校验 `space_id`、`device_id`、`token`。[消息结构](../../../protocol/ws_messages.schema.json)规定 `type`、`space_id`、`sender_id`、`seq`、`server_ts` 和 `payload`。当前只约束载荷为对象，字段对照 [Go 类型](../../../server/internal/hub/types.go) 与 [Dart 模型](../../../client/lib/core/protocol/ws_models.dart)。

- `ROOM_SNAPSHOT` 首包包含 `space_kind`、`is_locked`、`control_mode`、成员、时间基准、媒体与位置。`PEER_STATUS` 上报设备状态，`ROSTER_UPDATE` 更新成员表。
- 仅房主用 `ROOM_LOCK` 切换多人房锁态、用 `ROOM_MODE` 切换控场，越权返回 `ERROR`。`CO_CONTROL` 允许共同操作，`HOST_ONLY` 下普通成员暂停进入本地 `DETACHED`，不改变全房 `PLAY_STATE`。
- `CHAT_BUBBLE` 支持文字 `TEXT`、表情 `EMOJI` 与双人界面的 `POKE`。服务端补发言人昵称和颜色，排除发送端。

## 时间基准与智能缓冲屏障
- [Room.electTimekeeperLocked](../../../server/internal/hub/room.go) 优先活跃房主，其次当前基准端、其他活跃成员。成员离线或暂离时重选。当前全员都不活跃时仍可能选中在线端，目标是此时留空。
- 播放时，服务端仅接受基准端的 `PROGRESS_TICK` 更新位置和服务器时间锚点，向其余成员单向广播 `SYNC_TICK`。跟随端通过 `PING`、`PONG` 对时并[分段校正](player-sync-client.md)。
- `LOAD_MEDIA` 只广播[逻辑坐标](plugin-sdk.md)。各端解析并定位后回报同集 `CLIENT_READY`。`BARRIER_STATUS` 列出已就绪与等待的昵称及人数，`BACKGROUND`、`DETACHED` 免等。
- 全部目标就绪后按 `PLAY_AT` 的目标时间开播。房主或共同控场成员可发 `FORCE_START`，10 秒超时也可触发强开，两者均需至少一人就绪。
- 已开播时，迟到的 `CLIENT_READY` 与主动 `RESYNC_ME` 均只向请求者单播实时 `PLAY_AT`。暂停或缓冲中归队则单播暂停态 `PLAY_STATE` 并定位。
