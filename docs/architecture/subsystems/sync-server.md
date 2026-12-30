---
title: 同步服务与协议
paths:
  - "server/**"
  - "protocol/**"
---

# 同步服务与协议

> **读取时机**：修改空间、票据、权限、同步信令或缓冲屏障前

## 空间与身份
[HTTP 入口](../../../server/cmd/cadence-server/main.go)将成员资格、票据和共享续播交给 [SpaceStore](../../../server/internal/hub/store.go)。`GET /healthz` 用于验活。以下接口均为 POST，时间戳和播放位置以毫秒计。

| 接口 | 请求字段 | 结果与边界 |
| --- | --- | --- |
| `/api/v1/space/create` | `kind`、`device_id`、`nickname`、`space_name`（兼容 `name`）、`description`、`max_members`、`ttl_minutes`、可选 `control_mode` | 返回空间、`control_mode`、角色、成员 `token`、六位 `code` 和 `expires_at`。两个非空名称冲突时返回 HTTP 400。 |
| `/api/v1/space/join` | `code`、`device_id`、`nickname` | 新设备首次加入返回成员凭证、锁态、控场模式、`last_media` 和 `last_pos_ms`。失效票据、已绑定设备、锁房或满员返回 HTTP 400。 |
| `/api/v1/space/invite` | `space_id`、`device_id`、`token`、`ttl_minutes` | 校验成员身份，返回新码与到期时间，默认 60 分钟。已锁房或已配对的双人空间拒绝增发。 |
| `/api/v1/space/summaries` | `spaces` 数组，每批最多 32 组 `space_id`、`device_id`、`token` | `items` 逐项鉴权。`ok` 返回房间信息、在线与席位统计、主持人、媒体和进度。`unauthorized`、`not_found` 仅返回 `space_id` 和 `status`。 |
| `/api/v1/space/leave` | `space_id`、`device_id`、`token` | 成功断开该设备，返回 `ok: true`。仅多人房非房主注销席位并返回 `removed: true`。情侣房双方和多人房房主保留席位，返回 `removed: false`。 |

- 建房与加入均返回 `space_name`、`description` 和相等的 `owner_id`、`host_device_id`。旧存档缺描述按空串读取。房间名和描述分别限 40 和 160 个 Unicode 码点，建房留空时自动命名。房间文本和互动文字按纯文本校验，拒绝控制字符、标签、链接、媒体文件名、签名参数与请求头。
- 建房省略 `control_mode` 时默认 `CO_CONTROL`。仅 `PARTY_ROOM` 可指定 `HOST_ONLY`，`DUO_PRIVATE` 建房只接受共同控场。非法值（含空串、`null`）或模式与房型不匹配返回 HTTP 400。初始控场模式与空间一起落盘，首个 `ROOM_SNAPSHOT` 和首次操作即按该模式执行。
- [SpaceApiClient.createSpace](../../../client/lib/core/sync/space_api_client.dart) 仅在提供 `controlMode` 时发送该字段。建房和加入以响应的 `control_mode` 初始化并保存 `SpaceCredentials.controlMode`，旧响应与旧凭证缺字段时取 `CO_CONTROL`。连接后以快照与后续信令为准。
- `DUO_PRIVATE` 强制两席，初始配对码默认 24 小时。配对前可补码。第二人绑定时，在同一把写锁内将成员与永久锁态一起落盘，成功后销毁该空间的所有邀请码。写入失败保留原席位与有效票据，可重试。暂停、跳转、切集与末人离开时保存 `LastMedia`、`LastPosMs`，重建房间从 `spaces.json` 恢复。
- `PARTY_ROOM` 默认 8 席，初始码默认 120 分钟，限期内多人复用，可增发。服务端现支持 2～24 席，产品规划上限 16，待统一。
- 邀请只驻内存。创建和加入要求非空白 `device_id`。邀请码只授予新席位，已有成员使用原凭证重连，重复加入无法修改昵称或取回令牌。成员身份由 `space_id`、`device_id` 和该空间签发的 `token` 共同确定。错配时增发邀请返回 HTTP 403，WebSocket 握手返回 HTTP 401。
- `spaces.json` 缺失时初始化空存储，读取或解析失败时终止启动。读旧档时先净化房间和媒体展示文本，再按原规则校验媒体标识与漫画仓库地址。视频片名和集名沿用入站的 `DisplayText` 校验，允许文件名式标题。漫画标题、房间名和描述使用更严格的 `PlainText`。切换其他房间的锁定状态并重写整份存档后，合法标题、视频位置、暂停原因或漫画锚点都应保留。锁房、控场、切集、暂停或跳转写盘失败时，服务端向操作者返回 `ERROR`，保留上次成功的状态。末人离开时写盘失败会记录服务端错误，重启后恢复上次成功保存的位置。

## WebSocket 信令
`/ws` 校验 `space_id`、`device_id`、`token`。[消息结构](../../../shared/protocol/protocol.v1.json)规定 `type`、`space_id`、`sender_id`、`seq`、`server_ts` 和 `payload`。消息的 `space_id` 和 `sender_id` 必须匹配连接认证的空间和设备，否则返回 `ERROR`。漫画入房与重连都要求 `comic=1`，拒绝时机和快照字段见[漫画阅读与同步](comic-reader-sync.md)。通过校验后同一设备重连会替换旧连接并清除旧就绪状态，旧连接的后续消息失效。字段对照 [Go 类型](../../../server/internal/hub/types.go) 与 [Dart 模型](../../../client/lib/core/protocol/ws_models.dart)。

- `ROOM_SNAPSHOT` 首包包含 `space_kind`、媒体与位置。快照与 `ROSTER_UPDATE` 同步房间名、描述、锁态、控场模式、房主、主持人、时间基准和成员。快照省略空描述。`PEER_STATUS` 上报设备状态。
- 房间名、描述、昵称、媒体标题、气泡和悄悄话共用请求头与签名参数过滤规则，覆盖中英文标点边界。非法昵称替换为「伙伴」，非法房间设置和互动在写盘及广播前拒绝。共享样例见 [roomText](../../../shared/protocol/media-examples.json)。
- 仅房主可发送 `ROOM_SETTINGS_UPDATE`，至少提供 `space_name`、`description`、`control_mode` 之一。省略字段沿用原值，拒绝 null 和空名称，空描述清除简介。保存后广播完整设置。保留 `ROOM_MODE` 和多人房 `ROOM_LOCK`，越权返回 `ERROR`。
- 多人房在两种模式下均维护 `presenter_id`。房主离线且主持人空缺时，按在线加入顺序接棒。房主或当前主持人可用 `TRANSFER_PRESENTER.target_device_id` 移交给在线成员，房主重连恢复主持权。情侣房与空房的主持人为空串。`CO_CONTROL` 允许共同操作，`HOST_ONLY` 下房主和主持人均可控场，普通成员暂停进入本地 `DETACHED`。
- 情侣房双方可发 `DUO_REACTION`，`reaction` 为 `HEART`、`HUG`、`NUDGE`、`LAUGH` 或 `WHISPER`。可选 `text` 限 48 个 Unicode 码点，悄悄话必填且去空白后非空。每连接 5 秒内至多 3 次，以当前 `seq` 回显给双方，视频和漫画共用。客户端逐条丢弃异常展示字段，跟随状态独立。
- `CHAT_BUBBLE` 支持文字 `TEXT`、表情 `EMOJI` 与双人界面的 `POKE`。服务端补发言人昵称和颜色，排除发送端。建房、加入与旧成员重连时规范昵称，空白和含链接的昵称显示为「伙伴」。漫画气泡和快照共用已净化的昵称。

## 时间基准与智能缓冲屏障
- [Room.electTimekeeperLocked](../../../server/internal/hub/room.go) 从 `ONLINE`、`READY` 成员中依次选主持人、房主、当前基准端、其他活跃成员。成员离线或暂离时重选。全员不活跃时 `timekeeper_id` 为空字符串。
- 无媒体的房间收到 `PLAY_STATE` 时仅向发送端返回 `ERROR`，保持空时间轴。全员离线暂停后的续播或换片若被拒绝，服务端向发送端补发权威快照。
- 两类房间的最后一个连接离开时，播放或缓冲中的视频冻结到当前进度，取消屏障并持久化暂停原因。摘要和重连快照带 `pause_reason: "ALL_OFFLINE"`，快照的 `is_playing` 与 `is_buffering` 均为 false，等待手动续播。
- 播放时，服务端仅接受基准端的 `PROGRESS_TICK` 更新位置和服务器时间锚点，向其余成员单向广播 `SYNC_TICK`。跟随端通过 `PING`、`PONG` 对时并[分段校正](player-sync-client.md)。
- `LOAD_MEDIA` 的 `plugin_id`、`media_id`、`ep_id` 是必填逻辑标识。空白标识、含 `://` 或以 `//` 开头的标识返回 `ERROR`。可附加插件仓库地址 `repo_url`、`line_index`、`title`、`start_position_ms` 和可选字符串 `episode_title`（仅展示，空值省略）。只广播和持久化上述字段，禁止传输解析后的播放直链与请求头。
- 旧存档中的媒体标识若不符合上述规则，加入响应及重连快照会省略该媒体并将位置归零，原成员仍可重连。
- 视频代次取服务端 `LOAD_MEDIA.seq`，恢复存档时重新分配，快照在 `media_seq` 中返回。客户端在 `CLIENT_READY`、`PLAY_STATE`、`PROGRESS_TICK` 和 `FORCE_START` 的开放载荷中回传该值。服务端在房间锁内拒绝过期代次，已回传代次的连接后续就绪和播控必须携带代次。客户端独立递增的信封序号仅用于消息排序。
- 旧端沿用同一 WebSocket 的有序投递和同集就绪确认。首次装载保留旧端立即播控，换片后须先就绪并收到起播或归队追平，等待期间的播控不得落盘或解除屏障。旧端同一集重复装载的无标记就绪包只能依赖连接顺序。
- 长按快放发送 `PLAY_STATE` 的 `SPEED` 动作并带 `temporary: true`。房间记录发起连接和原速，快放期间用 `base_speed` 携带原速。`PLAY`、`PAUSE` 和 `SEEK` 均保留快放归属，广播带实际倍速和原速。普通倍速操作结束临时状态，沿用房间当前播停和进度并向全房确认，避免迟到的松手消息覆盖恢复播放。失去控场权、连接替换或离线时，按当下进度恢复原速并广播。
- 各端本地解析并定位后回报同集 `CLIENT_READY`。`BARRIER_STATUS` 列出已就绪与等待的昵称及人数，`BACKGROUND`、`DETACHED` 免等，迟到的就绪消息不会取消暂离状态。
- 全部目标就绪后按 `PLAY_AT` 的目标时间开播。具备控场权的成员可发 `FORCE_START`，10 秒超时也可触发强开，两者均需至少一人就绪。
- 屏障仍在等待时，`CLIENT_READY` 计入就绪集合，统一按屏障规则放行。屏障结束后，迟到的 `CLIENT_READY` 只向该成员单播追平信息。播放中发送实时 `PLAY_AT`，暂停时发送包含当前装载代次和暂停位置的 `ROOM_SNAPSHOT`。主动 `RESYNC_ME` 在播放中单播实时 `PLAY_AT`，暂停或缓冲中单播暂停态 `PLAY_STATE` 并定位。
