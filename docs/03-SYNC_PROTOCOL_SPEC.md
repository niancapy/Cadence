# 三模式切换与 WebSocket 同步状态机规范

## 一、 客户端三种会话态平滑流转（State Machine）

```text
                    ┌───────────────────────────────┐
                    │   SOLO (单人本地独立播放态)    │
                    │  • WsClient = null (零网络信令)│
                    │  • 进度自动写本地 SharedPrefs │
                    └──────┬─────────────────▲──────┘
      点击「拉人同看」热升级 │                 │ 点击「退回独看」或主动离开
  (携带当前 epId + posMs)  ▼                 │ (底层 media_kit 不断流继续播!)
             ┌─────────────┴─────────────────┴─────────────┐
             │       SYNCED (已挂载同步会话 Overlay)        │
             ├──────────────────────┬──────────────────────┤
             │   DUO_PRIVATE        │     PARTY_ROOM       │
             │ • 严格2人永久锁死    │ • 2~16人可复用邀请码 │
             │ • 服务端记忆双人续播 │ • 支持房主手动锁房   │
             │ • 默认平等协同+戳一戳│ • 自由协同/房主控场  │
             └──────────────────────┴──────────────────────┘
```

---

## 二、 HTTP 空间与房间接口契约

1. **`POST /api/v1/space/create`**
   - 请求参数：
     ```json
     {
       "kind": "DUO_PRIVATE", // "DUO_PRIVATE" (私密双人) | "PARTY_ROOM" (好友多人)
       "device_id": "dev_01",
       "nickname": "念念",
       "space_name": "二人影院",
       "max_members": 2,
       "ttl_minutes": 1440
     }
     ```
   - 服务端规则：
     - 若 `kind == "DUO_PRIVATE"`，服务端强制覆写 `max_members = 2`，默认 `control_mode = "CO_CONTROL"`。
     - 若 `kind == "PARTY_ROOM"`，`max_members` 取值范围 `2..24`（默认 `8`）。
2. **`POST /api/v1/space/join`**
   - 请求：`{ "code": "123456", "device_id": "dev_02", "nickname": "小葵" }`
   - 服务端规则：
     - 若房间 `is_locked == true`（且该 `device_id` 不是已绑定老成员重连），直接拒绝加入。
     - 若 `kind == "DUO_PRIVATE"` 且第 2 名成员成功绑定：服务端**立即销毁该 6 位邀请码并将 `is_locked = true` 持久化**，此后该空间仅允许这两台已绑定设备凭各自专属 `token` 连接。
3. **`POST /api/v1/space/invite`**
   - 仅限未锁定的 `PARTY_ROOM` 增发新 6 位邀请码（已被锁死的 `DUO_PRIVATE` 拒绝增发第 3 人邀请码）。

---

## 三、 WebSocket 核心同步信令

- **`ROOM_SNAPSHOT`**：进房首包，下发 `space_kind`、`is_locked`、`control_mode`、`members` 以及服务端持久化的 `media` 与实时/历史 `position_ms`（双人空间即使全员离线重进，也能拿到上次看到一半的剧集与秒数一键续播）。
- **`ROOM_LOCK`**：房主动态开关锁房 `{ "is_locked": true }`（防止多人房人齐后外人误入）。
- **`LOAD_MEDIA` -> `CLIENT_READY` -> `BARRIER_STATUS` -> `PLAY_AT`**：
  - 智能缓冲屏障自动忽略 `BACKGROUND` 与 `DETACHED` 成员；
  - 支持 `FORCE_START` 一键强开与 10 秒超时自动起播；晚到成员上报 `CLIENT_READY` 后自动收到单播 `PLAY_AT` 空降追帧。
- **`PROGRESS_TICK` -> `SYNC_TICK`**：
  - 服务端通过 `electTimekeeperLocked()` 维护唯一活跃时间基准端，单向广播 `SYNC_TICK`；
  - 跟随端执行三区间追帧：`< 300ms` 死区不动；`300ms ~ 2000ms` 以 `1.05x / 0.95x` 平滑微调倍速；`> 2000ms` 硬 `Seek`。
- **`RESYNC_ME`**：`HOST_ONLY` 模式下普通成员暂停进入本地 `DETACHED` 暂离态后，点击「一键追上大部队」触发服务端单播最新 `PLAY_AT` 归队。
- **`CHAT_BUBBLE`**：支持 `TEXT`（轻弹幕气泡）、`EMOJI` 以及双人专属 `POKE`（戳一戳提醒）。
