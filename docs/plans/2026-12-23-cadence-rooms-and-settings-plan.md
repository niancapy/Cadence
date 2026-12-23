# Cadence 房间体系升级与设置分类拆分施工计划（2026-12-23）

> 架构契约与多 Worker 并行施工交接文档；全部轨道合入并验收完成后归档或移除，不留过期草稿。

- **目标与验收标准**：完成 Cadence 房间体系升级（主导航去除「同看」改为「房间」多房间列表、情侣房亲密互动增强、多人房房主/主持人分离与动态顺延/移交、全员离线自动暂停）与设置页 5 分类彻底拆分（独立持久化 `VideoPreferences` 与 `ComicPreferences` 并真接入播放器与阅读器）。全量通过 `make verify`、旧 `spaces.json` 无缝读取、V1 视频与漫画同步零回归、严格遵守[架构不变量](../architecture/invariants.md)与六条红线。
- **当前状态**：规划基线为分支 `念念/plan-rooms-settings` @ `0e2f8ce`，工作树干净。本轮仅交付本契约与施工计划及子系统索引链接，未修改任何代码文件。

## 进度

- [x] 通读现网 Go 服务端、JSON Schema、Flutter 核心同步/存储/播放器/漫画控制器及全部 UI 页面与测试。
- [x] 冻结 REST & WS 线协议扩展、房主×主持人完整状态转移表、全员离线自动暂停状态机、多房间与拆分偏好存储契约、3 轨零重叠并行施工切分。
- [ ] **开工前确认（按 [AGENTS.md](../../AGENTS.md)）**：本方案扩展了公开 REST（新增 `POST /api/v1/space/summaries`、`POST /api/v1/space/leave`，扩展 `/create` 与 `/join` 的 `description`/`owner_id`）与 WS Schema（新增 `ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER`、`DUO_REACTION`，扩展 `ROOM_SNAPSHOT`/`ROSTER_UPDATE` 字段）；不新增任何外部依赖。待主人/协调者确认后派发三轨。
- [ ] Wave 1（并行）：派发 Track A（Go 服务端 + Schema + 实服 E2E）与 Track B（Flutter 核心同步 + 多房间存储 + 独立偏好）。
- [ ] Wave 2（接线）：Track B 合入后派发 Track C（全端导航、房间列表、亲密互动、房主设置与移交、5 分类设置 UI）。
- [ ] 集成与收口：合并 A + B + C，补齐跨端回环联调，跑全量 `make verify`，另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，执行 `compound-lessons` 更新 [LESSONS.md](../../LESSONS.md)。

---

## 一、产品需求与架构总览

| 需求域 | 升级前现状 | 升级后目标 |
| --- | --- | --- |
| **顶层主导航** | 「发现 · 同看 · 扩展 · 设置」 | **「发现 · 房间 · 扩展 · 设置」**，彻底移除「同看」一级标签（桌面侧栏、横屏紧凑侧栏、移动底栏完全统一）。 |
| **「房间」主视图** | 双大卡硬分区（仅展示 1 个最近双人空间 + 1 个最近放映厅码） | **多房间持久化列表**，清晰区分**「情侣房」**与**「多人房」**，卡片展示房间名、描述、当前播放/阅读媒体与进度、房主与当前主持人状态、在线人数；顶栏提供**「创建房间」**与**「加入房间」**渐进披露弹窗，零主页堆表单；支持一键重连进入、复制邀请码与退出/移除房间。 |
| **情侣房（`DUO_PRIVATE`）** | 仅支持 `POKE` 戳一戳与漫画分镜气泡 | 严守红线 2（双席、满 2 人事务锁房销票、共享续播/续读）并保留 `POKE` 与分镜气泡；新增视频+漫画双媒体通用的**亲密互动**（`DUO_REACTION`：比心 / 贴贴 / 催一下 / 笑哭 + 轻悄悄话短弹幕），仅双人房可用，严控长度与频率，客户端单条容错绝不触发 `DETACHED`。 |
| **多人房（`PARTY_ROOM`）** | 仅 `host_device_id`；`HOST_ONLY` 下房主离线无人可控场；无法改房间名/描述 | 邀请码限期内可复用；建房支持房间名、描述（可选）与操作模式（**共同操作** `CO_CONTROL` / **主持人模式** `HOST_ONLY`）；**房主（`owner_id`）**永久拥有全部管理权与操作权，可在房内「房间设置」随时修改房间名、描述、操作模式与锁态；**主持人（`presenter_id`）**与房主分离，支持房主不在时按在线加入顺序自动顺延、主持权主动移交与房主回归/收回恢复。 |
| **全员离线自动暂停** | 仅末人离房清理内存，缺统一 `pause_reason` 语义、未递增 `seq`、缺自动化回归 | 情侣房与多人房**通用**：在线人数降为 `0` 时服务端立即将视频时间轴锁定到当前推算位置并切换为暂停态落盘（不再空跑时钟），漫画房清理领读与短暂气泡并冻结共享锚点；任意成员重连收到的 `ROOM_SNAPSHOT` 为暂停态且带 `pause_reason: "ALL_OFFLINE"`，由有权限成员手动续播。 |
| **设置页 5 分类拆分** | 单列混排「阅读与播放」，仅有漫画阅读方式与角标开关，无独立视频偏好 | Mihon 风格 5 分类独立分组（桌面左导航右详情双栏，移动 5 项分组入口推子页）：① **外观与显示** ② **视频播放设置**（独立 `VideoPreferences` 真接入播放器） ③ **漫画阅读设置**（独立 `ComicPreferences` 与阅读器双向实时同步） ④ **房间与连接**（中转服 `/cadence` 校验、默认昵称、情侣亲密互动动效开关） ⑤ **关于与数据**（版本、设备 ID、本地记录管理、开源致谢）。 |

### 六条红线与架构不变量核对
1. **红线 1（Local-First）**：独看/独读零网络门槛；「房间」页无中转服或离线时仍可读取本机 `SpaceCredentialsStore` 列表并优雅提示离线，绝不阻塞「发现」与「设置」。视频 `WatchPage` 与漫画 `ComicReaderPage` 常驻画布实例在热升降级、房主设置弹窗、亲密互动浮层开关期间绝不重建。
2. **红线 2（空间隔离）**：`DUO_PRIVATE` 固定两席、第二人加入原子锁房销票、`HOST_ONLY` 禁止用于情侣房、`DUO_REACTION` 禁止用于多人房。
3. **红线 3（控制流与媒体流分离）**：房间名、描述、`DUO_REACTION` 文本与所有新字段严格走纯文本校验，严禁媒体直链、签名参数或请求头进入 REST/WS/日志。
4. **红线 4（单向跟随与防回环）**：远端视频控制仍走 `runRemoteAction` + 350 ms 冷却；漫画仍走唯一领读源 + 180 ms 节流 + 350 ms 冷却。
5. **红线 5（就绪与追平按媒体隔离）**：主持人与房主变更不打破视频缓冲屏障与漫画按页独立加载的隔离边界。
6. **展示数据独立失败**：`DUO_REACTION` 与旧 `CHAT_BUBBLE`、分镜气泡一样，客户端解析失败仅静默丢弃单条展示事件，绝不触发 `DETACHED` 或中断权威状态更新。

---

## 二、REST & WebSocket 线协议与持久化兼容契约

[shared/protocol/protocol.v1.json](../../shared/protocol/protocol.v1.json)（[protocol/ws_messages.schema.json](../../protocol/ws_messages.schema.json) 为其 `$ref` 别名）继续作为唯一线协议 Schema 真源。所有扩展严格**向后兼容 V1**：既有字段名、类型与语义不变，新增字段均可选且有确定默认值。

### 2.1 `Space` 落盘结构与 `spaces.json` 旧档无缝兼容

在 [server/internal/hub/types.go](../../server/internal/hub/types.go) 的 `Space` 结构体中新增：
```go
Description string `json:"description,omitempty"`
```
- **旧档兼容**：现有 `spaces.json` 缺少 `description` 时反序列化为空串 `""`，零迁移脚本；`HostDeviceID` 继续持久化为 `host_device_id`（即永久房主 `owner_id`）；`presenter_id` 与 `presenterDelegatedByOwner` 为纯内存会话态，服务重启或全员离线后自然归空，不入盘。
- **纯文本与长度校验规则**（复用 `plainComicText` / `linkText` / `mediaFile` 逻辑）：
  - `space_name`：去除首尾空白，禁止 `\r` / `\n`，长度 **1～40 Unicode 码点**（建房留空时自动填充默认名：情侣房为 `<昵称> 的情侣房`，多人房为 `<昵称> 的多人房`；`ROOM_SETTINGS_UPDATE` 传空串则拒绝），禁止链接/脚本/媒体文件名。
  - `description`：去除首尾空白，将连续换行规整为单空格（或禁止 `\r\n`），长度 **0～160 Unicode 码点**（允许空串表示清空描述），禁止链接/脚本/媒体文件名。

### 2.2 `control_mode` 与身份字段映射约定

| 概念 | Wire 字段与枚举 | 说明与兼容策略 |
| --- | --- | --- |
| 操作模式 | `control_mode`: `"CO_CONTROL"` \| `"HOST_ONLY"` | 完整保留 V1 枚举值。客户端 UI 展示映射：`CO_CONTROL` → **「共同操作」**，`HOST_ONLY` → **「主持人模式」**。`DUO_PRIVATE` 仅允许 `CO_CONTROL`。 |
| 房主（Owner） | `owner_id` **并同时输出** `host_device_id` | 二者值恒等且不可变（建房者 `device_id`）。旧客户端继续读 `host_device_id`，新客户端优先读 `owner_id` 缺省回退 `host_device_id`。 |
| 主持人（Presenter） | `presenter_id`（`string`） | `PARTY_ROOM` 当前主持人 `device_id`；空房全员离线或 `DUO_PRIVATE` 时为 `""`。旧服务端缺该字段时，新客户端回退 `owner_id`（仅在 `PARTY_ROOM`）。 |

### 2.3 REST API 扩展（保留 `/cadence` 等反代子路径前缀）

所有端点均基于 `AppConfig.normalizeServerBaseUrl(base)` 追加相对路径，严禁重置反代前缀。

| 接口 | 方法 | 请求载荷 | 响应载荷与错误语义 |
| --- | --- | --- | --- |
| `/api/v1/space/create` | POST | 原字段 + 可选 `description`（`string`） | 原字段 + `description`、`owner_id`、`host_device_id`。`description` 或 `space_name` 非法（超长/含链接）返回 HTTP 400。 |
| `/api/v1/space/join` | POST | 原字段（含 `?comic=1` 查询参数） | 原字段 + `description`、`owner_id`。 |
| `/api/v1/space/summaries` | POST（新增） | `{ "spaces": [ { "space_id", "device_id", "token" } ] }`（最多 32 项，超限返回 HTTP 400） | `{ "items": [ RoomSummaryWire ] }`。逐项用 `ValidateMember` 鉴权：未找到返回 `{ space_id, status: "not_found" }`；鉴权失败返回 `{ space_id, status: "unauthorized" }`（严禁泄露任何房间详情或票据）；通过则返回 `status: "ok"` 及实时房间摘要（见下方 JSON）。 |
| `/api/v1/space/leave` | POST（新增） | `{ "space_id", "device_id", "token" }` | 鉴权失败返回 HTTP 401/403。`PARTY_ROOM` 非房主：原子从 `Space.Members` 移除并关闭其在线 WS（触发顺延/自动暂停），返回 `{ "ok": true, "removed": true }`。`DUO_PRIVATE` 或 `PARTY_ROOM` 房主：仅断开其在线 WS，不删除成员席位（保障双人锁房与房主离席后可回归），返回 `{ "ok": true, "removed": false }`。 |

**`RoomSummaryWire` 响应项示例（`status == "ok"`）**：
```json
{
  "space_id": "pty_a1b2c3d4e5f6",
  "status": "ok",
  "kind": "PARTY_ROOM",
  "space_name": "周五动漫夜",
  "description": "每周五晚 9 点连看新番",
  "control_mode": "HOST_ONLY",
  "is_locked": false,
  "owner_id": "dev_owner",
  "host_device_id": "dev_owner",
  "presenter_id": "dev_member_b",
  "presenter_nickname": "小葵",
  "owner_online": false,
  "online_count": 2,
  "member_count": 4,
  "max_members": 8,
  "is_playing": false,
  "pause_reason": "ALL_OFFLINE",
  "last_media": { "...": "MediaDescriptor 或省略" },
  "last_pos_ms": 124000,
  "last_updated_ts": 1766460000000
}
```
- 当目标空间当前在 `Server.rooms` 内存中存在活跃 `Room` 实例时，`online_count`、`presenter_id`、`presenter_nickname`、`owner_online`、`is_playing`、`pause_reason`、实时 `last_media` 与推算 `last_pos_ms` 取自 `Room` 锁内快照；若尚未加载到内存，则取自 `SpaceStore`（`online_count: 0`、`presenter_id: ""`、`owner_online: false`、`is_playing: false`）。
- 客户端向旧版服务端请求 `/summaries` 遇 HTTP 404/405 或网络错误时，静默回退至本地 `SpaceCredentialsStore` 缓存元数据，不报错弹窗。

### 2.4 WebSocket 信令扩展

在 `protocol.v1.json` 的 `type.enum` 中新增 3 种消息类型：`ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER`、`DUO_REACTION`。

#### 1) `ROOM_SNAPSHOT` 与 `ROSTER_UPDATE` 扩展字段
- `ROOM_SNAPSHOT.payload` 在保留全部 V1 字段基础上新增：
  - `description`（`string`, `omitempty`）
  - `owner_id`（`string`，恒等于 `host_device_id`）
  - `presenter_id`（`string`，`PARTY_ROOM` 活跃主持人或 `""`；`DUO_PRIVATE` 恒为 `""`）
  - `pause_reason`（`string`, `omitempty`，仅当因全员离线自动暂停且尚未恢复播放时为 `"ALL_OFFLINE"`）
- `ROSTER_UPDATE.payload` 在保留 `is_locked`、`control_mode`、`host_device_id`、`timekeeper_id`、`members` 基础上新增：`space_name`、`description`、`owner_id`、`presenter_id`。

#### 2) `ROOM_SETTINGS_UPDATE`（房主修改房间设置）
- **权限**：仅 `sender.DeviceID == r.hostDeviceID`（房主）可发送；非房主单播 `ERROR`（`"仅房主可修改房间设置"`）。
- **客户端 → 服务端 payload**（至少提供以下 1 个字段，拒绝 `null` 与未定义字段）：
  ```json
  {
    "space_name": "周末连看厅",
    "description": "自由切集，欢迎开麦聊天",
    "control_mode": "CO_CONTROL"
  }
  ```
  - 校验：`space_name`（1..40 码点纯文本，无换行）、`description`（0..160 码点纯文本）、`control_mode`（`CO_CONTROL` \| `HOST_ONLY`，且 `DUO_PRIVATE` 禁止 `HOST_ONLY`）。
- **原子性与落盘**：调用 `SpaceStore.UpdateRoomSettings` 副本写入临时文件 + 原子重命名。落盘失败保留内存旧值、仅向房主发存储 `ERROR`、不广播。
- **服务端 → 全房在线成员（含发送者）广播 payload**（`r.seq++`）：
  ```json
  {
    "space_name": "周末连看厅",
    "description": "自由切集，欢迎开麦聊天",
    "control_mode": "CO_CONTROL",
    "owner_id": "dev_owner",
    "host_device_id": "dev_owner",
    "presenter_id": "dev_owner",
    "timekeeper_id": "dev_owner",
    "actor_nickname": "房主"
  }
  ```
- **向后兼容**：旧 `ROOM_MODE` 处理器保持原行为（仅房主可用），并在广播 payload 补充 `owner_id` 与 `presenter_id`。

#### 3) `TRANSFER_PRESENTER`（移交或收回主持人）
- **权限与前提**：
  - 仅 `PARTY_ROOM` 可用（`DUO_PRIVATE` 返回 `ERROR`：`"情侣房无需移交主持人"`）。
  - 仅**当前主持人**（`sender.DeviceID == r.presenterID`）或**房主**（`sender.DeviceID == r.hostDeviceID`）可发送；其他成员返回 `ERROR`（`"仅当前主持人或房主可移交主持权"`）。
- **客户端 → 服务端 payload**（严格封闭字段，禁止多余键与 `null`）：
  ```json
  {
    "target_device_id": "dev_member_b"
  }
  ```
  - `target_device_id` 必须为当前在线成员（`r.peers[target] != nil`），否则返回 `ERROR`（`"目标成员当前不在线，无法移交主持人"`）。
  - 幂等保护：若 `target_device_id == r.presenterID`，若发送者为房主且目标为房主则确保 `presenterDelegatedByOwner = false`，向发送者单播当前状态确认而不重复刷屏。
- **联动更新**：
  1. 按第三节状态转移表更新 `r.presenterID` 与 `r.presenterDelegatedByOwner`。
  2. 视频房重跑 `r.electTimekeeperLocked()`（主持人优先于普通成员，减少控制端与基准端分裂）。
  3. 漫画房若 `r.comic != nil` 且 `(r.comic.LeaderID == "" || r.comic.LeaderID == oldPresenterID)` 且 `r.activeReader(target)`：将 `r.comic.LeaderID` 同步更新为 `target`、`r.comic.changedAt = r.seq + 2`，随后广播 `COMIC_SYNC_STATE`。
- **服务端 → 全房在线成员（含发送者）广播 payload**（`r.seq++`，并紧跟 `ROSTER_UPDATE`）：
  ```json
  {
    "previous_presenter_id": "dev_owner",
    "presenter_id": "dev_member_b",
    "presenter_nickname": "小葵",
    "owner_id": "dev_owner",
    "host_device_id": "dev_owner",
    "actor_id": "dev_owner",
    "actor_nickname": "房主",
    "reason": "MANUAL_TRANSFER",
    "timekeeper_id": "dev_member_b"
  }
  ```
  - `reason` 枚举：`"MANUAL_TRANSFER"`（移交给他人）\| `"OWNER_RECLAIM"`（房主主动收回给自己）。

#### 4) `DUO_REACTION`（情侣房专属亲密互动，视频 & 漫画通用）
- **前提**：
  - 仅 `DUO_PRIVATE` 可用（`PARTY_ROOM` 返回 `ERROR`：`"亲密互动仅在情侣房可用"`）。
  - 在 `Room.HandleMessage` 中**不区分视频/漫画**（置于视频过滤分支之前），空房/视频/漫画均可用。
- **客户端 → 服务端 payload**（严格封闭字段 `reaction` 必填、`text` 可选，禁止客户端伪造 `sender_id`/`sender_name`/`color_hex`/`sent_ts`）：
  ```json
  {
    "reaction": "HEART",
    "text": "这幕好甜"
  }
  ```
  - `reaction` 枚举（5 项）：
    - `"HEART"`（比心）
    - `"HUG"`（贴贴）
    - `"NUDGE"`（催一下）
    - `"LAUGH"`（笑哭）
    - `"WHISPER"`（轻悄悄话短弹幕）
  - `text` 校验：去首尾空白、禁 `\r\n`、禁链接/脚本/媒体文件名（`plainComicText`）；`WHISPER` 时必填且 **1～48 Unicode 码点**；其他 4 种反应可选，若非空同样限 **1～48 Unicode 码点**。
- **防滥用限频**：每连接独立滑动窗口 `PeerConn.reactionTimes []time.Time`，**每 5 秒最多 3 次**；超限单播 `ERROR`（`"互动太频繁啦，稍等片刻再发"`），不广播、不断连。
- **服务端 → 全房在线成员（含发送者）广播 payload**（**不递增 `r.seq`**，不入盘，不存入 `ROOM_SNAPSHOT`）：
  ```json
  {
    "reaction": "HEART",
    "text": "这幕好甜",
    "sender_id": "dev_a",
    "sender_name": "念念",
    "color_hex": "#F472B6",
    "sent_ts": 1766460123456
  }
  ```
- **客户端容错红线**：`DuoReactionEvent.tryParse(payload)` 对任意未知枚举、非法类型、超长或含链接文本返回 `null` 并**静默丢弃该条展示事件**，严禁抛出至 `_onWsMessage` 异常分支、严禁触发 `comic._invalidMessage()` 或 `isDetached = true`。

---

## 三、核心状态机规范

### 3.1 多人房 房主（`owner_id`）× 主持人（`presenter_id`）× 在线/离线状态转移表

`Room` 在锁 `r.mu` 内以最小状态集合维护主持人：`hostDeviceID`（不可变房主）、`presenterID`（当前主持人）、`presenterDelegatedByOwner`（`bool`，记录是否处于「房主在线期间主动移交给他人」状态）、`peerOrder`（按加入先后排序的在线成员列表，同设备原地重连保留原位，离线后重入排末尾）。

#### 权限矩阵（`PARTY_ROOM`）

| 操作 | 房主（在线） | 当前主持人（非房主） | 普通在线成员 |
| --- | --- | --- | --- |
| 修改房间名 / 描述 / 切换操作模式 / 锁房解锁 | ✅ 始终允许 | ❌ 拒绝 | ❌ 拒绝 |
| 移交主持权给其他在线成员 | ✅ 始终允许 | ✅ 允许 | ❌ 拒绝 |
| 主动收回主持权（`target == owner_id`） | ✅ 始终允许 | —（可交回房主） | ❌ 拒绝 |
| `HOST_ONLY` 下视频播控（播放/暂停/拖动/倍速/`FORCE_START`）与换片（`LOAD_MEDIA`） | ✅ 允许 | ✅ 允许 | ❌ 拒绝（暂停/拖动仅本地 `DETACHED`） |
| `HOST_ONLY` 下漫画切话（`LOAD_MEDIA`）与切跟随模式/指定领读（`COMIC_FOLLOW_MODE`） | ✅ 允许 | ✅ 允许 | ❌ 拒绝（翻页仅本地 `DETACHED`） |
| `CO_CONTROL` 下视频播控、换片与漫画切话 | ✅ 允许 | ✅ 允许 | ✅ 允许 |
| `CO_CONTROL` 下漫画切房间跟随模式/指定领读 | ✅ 允许 | ✅ 允许 | ❌ 仅个人 `FREE_READ`/`FOLLOWING`/`DETACHED` |

> **关键实现约束**：`canControlTimelineLocked(deviceID)` 在 `HOST_ONLY` 下返回 `deviceID == r.hostDeviceID || (r.presenterID != "" && deviceID == r.presenterID)`；漫画 `canDesignateComicLeaderLocked(deviceID)` 在 `PARTY_ROOM` 下同样为 `deviceID == r.hostDeviceID || (r.presenterID != "" && deviceID == r.presenterID)`。视频 `electTimekeeperLocked` 优先级为 **活跃 `presenter_id` → 活跃 `owner_id` → 当前活跃 `timekeeper_id` → `peerOrder` 首个活跃成员**；漫画 `electLeader`（`PARTY_ROOM`）优先级为 **活跃 `presenter_id` → 活跃 `owner_id` → `""`（冻结锚点）**。

#### 完整状态转移表（T1–T14，零死角）

| 编号 | 触发前状态（`peers` / `peerOrder` / `presenterID` / `delegated`） | 触发事件 | 触发后状态（`presenterID` / `delegated`） | 广播与副作用 |
| --- | --- | --- | --- | --- |
| **T1** | 初始化 / 服务重启恢复 | `NewRoom` | `""` / `false` | 沿用 `spaces.json` 中 `LastMedia`、`LastPosMs`、`ControlMode`、`Description`，`isPlaying=false`。 |
| **T2** | 空房 `[]` / `""` / `false` | 房主 `O` 连接 `AddPeer(O)` | `O` / `false` | `ROOM_SNAPSHOT(presenter_id=O)` + `ROSTER_UPDATE`。 |
| **T3** | 空房 `[]` / `""` / `false` | 成员 `B` 连接 `AddPeer(B)`（房主不在） | `B` / `false` | 按加入顺序顺延，`B` 自动成为主持人；广播 `ROSTER_UPDATE`。 |
| **T4** | `[B]` / `B` / `false`（房主不在） | 成员 `C` 连接 `AddPeer(C)` | `B` / `false` | 保持 `B` 为主持人，`peerOrder=[B, C]`。 |
| **T5** | `[B, C]` / `B` / `false`（房主不在，曾自动顺延） | 房主 `O` 上线 `AddPeer(O)` | **`O` / `false`** | **房主上线默认恢复为主持人**；重选 `timekeeper_id`（及漫画 `leader_id` 若原为 `B` 或空）；发快照给 `O`，向全员广播 `ROSTER_UPDATE`（含新 `presenter_id=O`）。 |
| **T6** | `[O, B, C]` / `O` / `false` | `O` 发 `TRANSFER_PRESENTER(B)` | **`B` / `true`** | 尊重房主在线期间的主动移交；广播 `TRANSFER_PRESENTER(reason=MANUAL_TRANSFER)` + `ROSTER_UPDATE`。 |
| **T7** | `[O, B]` / `B` / `true` | 成员 `C` 加入或任意播控/状态更新 | `B` / `true` | `delegated==true` 且 `B` 在线，保持 `B` 不变。 |
| **T8a** | `[O, B, C]` / `B` / `true` | `B` 发 `TRANSFER_PRESENTER(C)`（`C != O`） | **`C` / `true`** | `O` 仍在房内，继续尊重主动移交链；广播 `TRANSFER_PRESENTER` + `ROSTER_UPDATE`。 |
| **T8b** | `[O, B, C]` / `B` / `true` | `B` 发 `TRANSFER_PRESENTER(O)`（交回房主） | **`O` / `false`** | 主动移交结束；广播 `TRANSFER_PRESENTER(reason=MANUAL_TRANSFER)` + `ROSTER_UPDATE`。 |
| **T9a** | `[O, B, C]` / `B` / `true` | `O` 发 `TRANSFER_PRESENTER(O)`（主动收回） | **`O` / `false`** | 主动移交结束；广播 `TRANSFER_PRESENTER(reason=OWNER_RECLAIM)` + `ROSTER_UPDATE`。 |
| **T9b** | `[O, B, C]` / `B` / `true` | `O` 发 `TRANSFER_PRESENTER(C)`（房主改派） | **`C` / `true`** | 更新受托人为 `C`；广播 `TRANSFER_PRESENTER(reason=MANUAL_TRANSFER)` + `ROSTER_UPDATE`。 |
| **T10** | `[O, B, C]` / `B` / `true` | 受托主持人 `B` 离线 `RemovePeer(B)` | **`O` / `false`** | `B` 离开且房主 `O` 在线 → 结束主动移交，主持权自动回到房主 `O`；广播 `ROSTER_UPDATE`。 |
| **T11a** | `[O, B, C]` / `B` / `true` | 房主 `O` 离线 `RemovePeer(O)` | **`B` / `false`** | `B` 保持主持人不中断房间，但清除 `delegated` 标志；后续若 `O` 再上线触发 **T5** 自动恢复 `O` 为主持人！ |
| **T11b** | `[O, B]` / `B` / `true` | 房主 `O` 闪断重连替换旧连接 `AddPeer(O)` | **`O` / `false`** | 房主重连恢复为主持人，清除 `delegated`；广播 `ROSTER_UPDATE`。 |
| **T12** | `[B, C, D]` / `B` / `false`（房主不在） | 主持人 `B` 离线 `RemovePeer(B)` | **`C` / `false`** | `peerOrder` 变为 `[C, D]`，按在线加入顺序自动顺延给 `peerOrder[0] == C`；广播 `ROSTER_UPDATE`（若漫画房同步重选领读）。 |
| **T13** | `[O, B, C]` / `B` / `true` 或 `[B, C]` / `B` / `false` | 主持人 `B` 上报 `PEER_STATUS(BACKGROUND \| DETACHED)`（未断连） | `B` / 不变 | **切后台或本地暂离不剥夺主持人身份**；仅重跑 `electTimekeeperLocked`（视频）与 `electLeader`（漫画）确保同步屏障与领读不被阻塞。 |
| **T14** | `[X]` / `X` / 任意（最后 1 人在线） | `X` 离线 `RemovePeer(X)`，在线人数 `→ 0` | **`""` / `false`** | 触发 **3.2 全员离线自动暂停**；清理 `presenterID` 与 `delegated`。 |

> **非法操作拒绝分支**：普通非主持人发 `TRANSFER_PRESENTER`、目标成员离线或不存在、`DUO_PRIVATE` 发 `TRANSFER_PRESENTER`，均单播 `ERROR`，不修改 `presenterID`、`delegated` 与 `r.seq`。

### 3.2 全员离线自动暂停状态机（`DUO_PRIVATE` & `PARTY_ROOM` 通用）

| 场景 | 末人离开（`len(r.peers) == 0`）服务端原子动作 | 任意成员重新上线（`AddPeer` → `ROOM_SNAPSHOT`） | 手动续播触发 |
| --- | --- | --- | --- |
| **视频 · 播放中**（`isPlaying == true`） | 1. 计算 `pos = r.currentPositionLocked(now)`；<br>2. `r.anchorPosMs = pos`、`r.anchorServerTS = now`；<br>3. `r.isPlaying = false`、`r.isBuffering = false`、`r.pauseReason = "ALL_OFFLINE"`；<br>4. 停止并置空 `r.barrierTimer`，清空 `r.readyPeers`、`r.timekeeperID = ""`、`r.presenterID = ""`、`r.presenterDelegatedByOwner = false`；<br>5. `r.seq++`；<br>6. 调用 `r.store.SaveWatchProgress(r.SpaceID, r.media, r.anchorPosMs)` 落盘（失败仅记脱敏日志，保留内存暂停态）。 | 下发 `is_playing: false`、`is_buffering: false`、`position_ms: r.anchorPosMs`（冻结值，不随离线时间增长）、`pause_reason: "ALL_OFFLINE"`。客户端以暂停态定位到该位置并展示轻提示：「此前全员离线，已自动暂停在 MM:SS」。 | 有权限成员（情侣房任一方 / 多人房 `CO_CONTROL` 任一方 / `HOST_ONLY` 房主或自动顺延后的首位主持人）点击播放发 `PLAY_STATE(PLAY)`；服务端将 `r.pauseReason = ""` 并正常起播广播。 |
| **视频 · 缓冲屏障中**（`isBuffering == true`） | 同上：`barrierTimer.Stop(); barrierTimer = nil`、`isBuffering = false`、`isPlaying = false`、`pauseReason = "ALL_OFFLINE"`，保留 `anchorPosMs` 落盘，防止 10s 超时定时器在空房触发 `PLAY_AT`。 | 下发暂停态快照，不进入屏障等待。 | 有权限成员点击播放或重选片后清除 `pauseReason`。 |
| **视频 · 已暂停或空房无媒体** | 若 `r.media != nil` 且原本已手动暂停：维持 `isPlaying = false`、`pauseReason` 不强行覆盖（或保持 `""`），照常落盘；清空 `timekeeperID`/`presenterID`。 | 恢复原暂停位置。 | 正常续播。 |
| **漫画共读中**（`r.comic != nil`） | `r.seq++`，清空活跃 `comicSession`（重置 `LeaderID = ""`、清空 10s 短暂 `pins`、保留冻结的 `r.media.ComicPosition` 共享书签），清空 `presenterID`/`delegated`。 | 下发 `comic_state.anchor` 为最后确认坐标，首位在线成员在双人房或多人房按规则接棒领读，零残留旧气泡。 | 正常翻页/切话。 |

- **清除 `pause_reason` 时机**：服务端在成功处理 `PLAY_STATE(is_playing == true)` 或 `LOAD_MEDIA` 时将 `r.pauseReason = ""`。

---

## 四、客户端多房间存储与拆分偏好契约

### 4.1 多房间持久化存储与会话接口（Track B 冻结给 Track C 的精确 Dart 签名）

#### 1) `client/lib/core/protocol/ws_models.dart`
- **`SpaceCredentials`**（全部新增均为可选命名参数，100% 兼容既有调用）：
  ```dart
  class SpaceCredentials {
    final String serverBaseUrl;
    final String spaceId;
    final String spaceName;
    final String description;   // 新增，默认 ''
    final SessionMode mode;
    final String controlMode;
    final String ownerId;       // 新增，默认 ''
    final String deviceId;
    final String nickname;
    final String token;
    final String? inviteCode;
    // + copyWith(...)
  }
  ```
- **新增不可变模型**：
  ```dart
  enum DuoReactionKind {
    heart('HEART', '比心'),
    hug('HUG', '贴贴'),
    nudge('NUDGE', '催一下'),
    laugh('LAUGH', '笑哭'),
    whisper('WHISPER', '悄悄话');
    final String wire;
    final String label;
    static DuoReactionKind? tryParse(Object? raw);
  }

  class DuoReactionEvent {
    final String id;
    final DuoReactionKind kind;
    final String text;
    final String senderId;
    final String senderName;
    final String colorHex;
    final int sentTs;
    static DuoReactionEvent? tryParse(Object? raw); // 展示数据独立容错，非法返回 null
  }

  enum RoomSummaryStatus { ok, unauthorized, notFound, offline }

  class RoomSummaryItem {
    final String serverBaseUrl;
    final String spaceId;
    final RoomSummaryStatus status;
    final SessionMode mode;
    final String spaceName;
    final String description;
    final String controlMode;
    final bool isLocked;
    final String ownerId;
    final String presenterId;
    final String presenterNickname;
    final bool ownerOnline;
    final int onlineCount;
    final int memberCount;
    final int maxMembers;
    final bool isPlaying;
    final String pauseReason;
    final SharedMediaDescriptor? lastMedia;
    final ComicMedia? lastComic;
    final int lastUpdatedTs;
  }
  ```

#### 2) `client/lib/core/sync/space_credentials_store.dart`
- **`SavedSpace`** 扩展可选持久化字段（旧 JSON 缺字段时安全取默认值）：
  - `final bool isLocked`（默认 `false`）
  - `final int memberCount`（默认 `1`）
  - `final int maxMembers`（默认 `mode == duoPrivate ? 2 : 8`）
  - `final String presenterId`（默认 `''`）
  - `final String presenterNickname`（默认 `''`）
  - `final int onlineCount`（默认 `0`）
- **`SpaceCredentialsStore`** 保留既有 `save`/`load`/`loadLatestDuo`/`loadLatestParty`/`delete`，并新增：
  - `Future<List<SavedSpace>> listAll({String? serverBaseUrl, SessionMode? mode})`（按最近活跃 `updatedAtMs` 倒序返回全部已加入房间）
  - `Future<void> updateMetadata({required String serverBaseUrl, required String spaceId, String? spaceName, String? description, String? controlMode, bool? isLocked, String? ownerId, String? presenterId, String? presenterNickname, int? memberCount, int? maxMembers, int? onlineCount, SharedMediaDescriptor? lastMedia, ComicMedia? lastComic, bool clearLastMedia = false})`（只更新已存在房间元数据与最近媒体，绝不破坏 `token` 与 `deviceId`）
  - `Future<void> clearAll()`（供「设置 → 关于与数据」二次确认后清理）

#### 3) `client/lib/core/sync/space_api_client.dart`
- `createSpace(...)` 新增可选命名参数 `String description = ''`，解析响应中的 `description`、`owner_id`/`host_device_id` 写入 `SpaceCredentials` 与 `SpaceCredentialsStore`。
- `joinSpaceByCode(...)` 解析响应中的 `description`、`owner_id`/`host_device_id`、`is_locked`、`member_count`、`max_members` 写入 `SpaceCredentialsStore`。
- 新增 `Future<Map<String, RoomSummaryItem>> fetchRoomSummaries({required String serverBaseUrl, required List<SpaceCredentials> spaces})`（调用 `POST <base>/api/v1/space/summaries`，每批最多 32 项，404/网络异常时优雅降级返回空映射而不抛破坏性异常）。
- 新增 `Future<bool> leaveSpace(SpaceCredentials credentials)`（调用 `POST <base>/api/v1/space/leave`，404/离线时优雅降级返回 `false`，由调用方继续删除本地凭证）。

#### 4) `client/lib/core/sync/sync_session_controller.dart`
- **新增只读状态**：
  - `String roomDescription`（默认 `''`）
  - `String ownerId`（与 `hostDeviceId` 同步，兼容读取 `owner_id ?? host_device_id`）
  - `String presenterId`（`PARTY_ROOM` 当前主持人）
  - `String pauseReason`（`''` 或 `'ALL_OFFLINE'`）
  - `bool get isOwner => !isSolo && myDeviceId == ownerId`（`isHost` 保留为 `isOwner` 同义词）
  - `bool get isPresenter => isPartyRoom && presenterId.isNotEmpty && myDeviceId == presenterId`
  - `bool get canManageRoom => isOwner`
  - `bool get canControlRoom => isSolo || controlMode == 'CO_CONTROL' || isOwner || isPresenter`
  - `bool get canTransferPresenter => isPartyRoom && (isOwner || isPresenter)`
  - `RoomMemberPresence? get presenterMember`
  - `Stream<DuoReactionEvent> get incomingDuoReactions`
- **新增动作方法**：
  - `Future<bool> reconnectSpace({required String serverBaseUrl, required String spaceId})`（直接按本地保存凭证进入指定房间，用于多房间列表一键进入）
  - `void updateRoomSettings({String? spaceName, String? description, String? controlMode})`（仅 `canManageRoom`，发送 `ROOM_SETTINGS_UPDATE`）
  - `void transferPresenter(String targetDeviceId)`（仅 `canTransferPresenter`，发送 `TRANSFER_PRESENTER`）
  - `void sendDuoReaction(DuoReactionKind kind, {String text = ''})`（仅 `isDuoPrivate`，前端先校验 `WHISPER` 非空与 ≤48 码点，发送 `DUO_REACTION`）
- **下行处理与本地同步**：
  - 收到 `ROOM_SNAPSHOT`、`ROSTER_UPDATE`、`ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER` 时更新内存状态并异步刷新 `SpaceCredentialsStore.updateMetadata(...)`，保证返回「房间」列表时房间名、描述、模式、主持人、锁态与在线人数立即可见。
  - 收到 `ROOM_SNAPSHOT` 且 `pause_reason == 'ALL_OFFLINE'` 且 `media != null` 且 `!is_playing` 时，展示清晰轻提示（如 `此前全员离线，已自动暂停在 MM:SS，点击播放继续`）。
  - 收到 `DUO_REACTION` 时通过 `DuoReactionEvent.tryParse` 独立解析，成功则推入 `_duoReactionCtrl`，失败静默丢弃且绝不触碰 `comic._invalidMessage()` 或 `isDetached`。
  - `ComicSyncController.requestFollowMode` 权限检查同步更新为 `if (roomChange && _session.isPartyRoom && !(_session.isOwner || _session.isPresenter))`！

### 4.2 独立视频播放偏好契约（`VideoPreferences`）

新建 `client/lib/core/player/video_preferences.dart`，使用独立 `SharedPreferences` 键 **`cadence_video_preferences_v1`**：

```dart
class VideoPreferences {
  static const List<double> supportedSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static const List<int> supportedSeekSteps = [5, 10, 15, 30];

  final double defaultSpeed;       // 默认 1.0（仅允许 supportedSpeeds）
  final bool autoPlayNextEpisode;  // 默认 true（独看播完自动连播下一集）
  final bool rememberSoloProgress; // 默认 true（独看自动续播上次进度）
  final int seekStepSeconds;       // 默认 10（快进/快退步长：5/10/15/30s）
  final bool autoHideHud;          // 默认 true（播放中 3 秒自动隐藏 HUD）
}

class VideoPreferencesController extends ChangeNotifier {
  VideoPreferencesController({SharedPreferences? preferences});
  VideoPreferences get value;
  Future<void> load();
  Future<void> update(VideoPreferences next);
  Future<void> reset();
}
```
- **真接入链路（绝不做假开关）**：
  1. `LocalPlayerController` 接收可选 `VideoPreferencesController? videoPreferences`：
     - 独看 `_open(..., solo: true)` 时：若 `rememberSoloProgress == false` 则跳过读取 `historyStore` 起点（从 0 开播）；初始 `baseSpeed` 采用 `videoPreferences.value.defaultSpeed`；
     - 独看态下用户在设置页修改 `defaultSpeed` 实时生效（同步房间内仍以房间权威 `speed` 为准，绝不反向污染房间）。
  2. `WatchPage` 与 `WatchBottomControls` 监听 `VideoPreferencesController`：
     - 快进/快退按键、双击画面左右快进退、底部 `-Ns/+Ns` 按钮全部读取 `seekStepSeconds`；
     - `autoHideHud == false` 时播放态不自动收起 HUD；
     - `autoPlayNextEpisode == true` 时在独看或有控场权的播完事件触发自动切换下一集（有 `availableLines` 下一集时）。

### 4.3 独立漫画阅读偏好契约（`ComicPreferences`）

扩展既有 [client/lib/core/comic/comic_models.dart](../../client/lib/core/comic/comic_models.dart) 与 [client/lib/core/storage/local_comic_store.dart](../../client/lib/core/storage/local_comic_store.dart)（继续持久化于 **`cadence_comic_library`**，旧数据缺失新字段时无缝回退默认值）：

```dart
enum ComicPaperPreset { followTheme, pureWhite, warmSepia, pureBlack }

class ComicPreferences {
  final ComicLayout layout;               // strip | leftToRight | rightToLeft | spread
  final ComicFit fit;                     // width | height | contain | original
  final bool singleCover;                 // 默认 false
  final bool showCornerPageBadge;         // 新增，默认 true（收编原散落的 cadence_default_corner_badge_v1）
  final ComicPaperPreset paperTheme;      // 新增，默认 followTheme（持久化纸色偏好）
}
```
- **双向实时同步真源**：
  - `LocalComicStore` 首次加载若 `cadence_comic_library` 缺少 `show_corner_page_badge`，可顺滑读取旧键 `cadence_default_corner_badge_v1` 作为迁移默认值；`paper_theme` 缺省取 `followTheme`。
  - `LocalComicController` 成为漫画偏好的唯一内存通知源：无论用户在「设置 → 漫画阅读设置」修改（阅读模式 / 翻页方向 / 画面适配 / 双页封面单页 / 纸色 / 角落页码微标），还是在 `ComicReaderPage` 抽屉内切换，均统一调用 `localComic.setPreferences(...)`，双端即时双向同步！

### 4.4 房间与连接偏好契约（`RoomPreferencesController`）

新建 `client/lib/core/config/room_preferences.dart`，统一收口原散落在 `HomeHubPage` 中的三个键：
- `cadence_sync_server_url_v1`（保留既有键，经 `AppConfig.normalizeServerBaseUrl` 保留 `/cadence` 子路径）
- `cadence_sync_nickname_v1`（保留既有键，默认 `'念念'`）
- `cadence_duo_intimate_effects_v1`（新增 `bool`，默认 `true`：控制情侣房 `DUO_REACTION` 与 `POKE` 柔光波纹/微动效，关闭后仅显示极简文字提示）

---

## 五、界面架构与交互规范（Mihon 级清爽质感）

延续 [ui-design.md](../architecture/subsystems/ui-design.md) 的 Material 3 Tonal 无硬边框体系、`CadenceTypography.tabular` 等宽数字、桌面/移动全端自适应与安全区纪律（所有弹窗/底栏严格使用 `SafeArea(top: false)` + `cadenceExtraBottomClearance`）。

### 5.1 顶层四导航与「房间」页
- **顶层导航**：`发现` · `房间` · `扩展` · `设置`（彻底清除「同看」文案）。
- **「房间」页（`client/lib/features/rooms/rooms_hub_page.dart`）**：
  - 顶栏：标题「房间」+ 「创建房间」主按钮 + 「加入房间」次按钮 + 服务状态胶囊（`home_sync_status_capsule`，点击配置中转服与昵称，校验 HTTP(S) + 保留 `/cadence`）+ 移动端明暗切换按钮。
  - 可选轻筛选胶囊（有多个房间时显示）：`全部` · `情侣房` · `多人房`。
  - **已加入房间卡片（`RoomListCard`）**：
    - 顶行：类型徽标（玫瑰粉 tonal **「情侣房」** + `2/2 已锁房` / `待配对`；青蓝 tonal **「多人房」** + `共同操作` / `主持人模式` 徽标 + 锁态图标）+ 右上角 `⋯` 管理菜单（复制邀请码 / 退出并移出列表）。
    - 主体：房间名（`titleMedium`）+ 房间描述（如有，最多 2 行灰字）+ 当前媒体预览条（`2:3` 封面缩略 + `影视`/`漫画` 微标 + 片名/书名 + 集/话/页进度 + 暂停/全员离线暂停提示）。
    - 状态行：在线人数圆点（`在线 X/Y 人`，离线态显示「当前离线」）+ 多人房清晰标识「我是房主」与「主持人：<昵称>（或暂无在线主持人）」；情侣房展示伴侣在线状态。
    - 主 CTA：**「进入房间」**（一键凭本地凭证重连；无网络/服务异常时展示卡片内联错误）。
  - **渐进披露弹窗**：
    - `CreateRoomDialog`：顶部 `SegmentedButton` 切换**「情侣房」** / **「多人房」**；房间名、房间描述（可选，0～160 字）、你的昵称；选多人房时展开人数上限 chips（`4/8/12/16`）与操作模式 `SegmentedButton`（**「共同操作」** `CO_CONTROL` / **「主持人模式」** `HOST_ONLY`）。
    - `JoinRoomDialog`：统一 6 位房间码输入（`3+3` 等宽分组）+ 你的昵称，加入后由服务端自动识别情侣房或多人房。

### 5.2 房内交互升级（视频 `WatchPage` & 漫画 `ComicReaderPage` 双媒体通用）
- **情侣房亲密互动组件（`client/lib/features/rooms/widgets/duo_reaction_widgets.dart`）**：
  - 保留既有「戳一戳」按钮与快捷键 `P`；
  - 新增紧凑克制的「心意互动」按钮/轻浮条（仅 `DUO_PRIVATE` 可见）：一键发送 **比心** · **贴贴** · **催一下** · **笑哭**，并内置 ≤48 字「轻悄悄话」短弹幕输入框（视频和漫画共读都能用，绝不遮挡字幕与核心分镜）；
  - 下行展示浮层：尊重 `duoIntimateEffectsEnabled`，开启时展示温和不刺眼的微光波纹/胶囊（3.2s 自动淡出），关闭时退化为极简纯文本轻提示。
- **多人房「房间设置」与「成员 & 主持人移交」组件（`client/lib/features/rooms/widgets/party_room_sheets.dart`）**：
  - **成员与主持人弹窗/抽屉**：展示房间名、描述、当前模式、在线成员列表及「房主」「主持人」「时间基准/领读」徽标；当自己为当前主持人或房主时，其他在线成员行显示「设为主持人」按钮；当自己为房主且非当前主持人时，顶部显示「收回主持人」按钮。
  - **房主「房间设置」弹窗/抽屉**（仅 `isOwner` 可进入编辑，普通成员只读查看房间简介）：修改房间名、房间描述、切换「共同操作 ↔ 主持人模式」、开关锁房；提交发 `ROOM_SETTINGS_UPDATE`（锁房走 `ROOM_LOCK`），仅以服务端确认广播为准。
  - **HUD 权限文案统一**：多人房顶栏展示 `共同操作` / `主持人模式` 与当前主持人昵称；在 `HOST_ONLY` 模式下，房主与当前主持人的播控/切集/切话按钮均保持可用，普通成员明确展示「由主持人控场 · 暂停仅影响本地」。
  - **稳定性守则（来自 `LESSONS.md`）**：`WatchPage` `Stack` 中每个抽屉最外层 `Positioned` 保持独立稳定 `ValueKey`；顶部 HUD 与所有状态提示收敛于同一 `SafeArea` 纵向 `Column`（绝不写死像素 top 偏移）。

### 5.3 设置页 5 分类全面拆分（`client/lib/features/settings/`）
- **桌面宽屏（`>= 900dp`）**：左侧 `240dp` 分类导航列 + 右侧最大 `680dp` 独立分组详情区，无冗余卡片嵌套。
- **移动端（`< 900dp`）**：Material 3 五项分组入口列表（图标 + 标题 + 当前状态摘要），点击推入独立二级子页，返回流畅，底部严格避让三键导航栏。
- **五大分组明细**：
  1. **外观与显示**：主题模式（跟随系统 / 明亮 / 暗黑）、发现页网格密度（紧凑 / 舒适 / 宽松，与「发现」页显示选项实时双向同步）。
  2. **视频播放设置**：默认播放倍速（`0.5x`–`2.0x`）、独看自动续播进度开关、播完自动连播下一集开关、快进/快退步长（`5s / 10s / 15s / 30s`）、播放中自动隐藏控制栏开关。
  3. **漫画阅读设置**：默认阅读模式（条漫 / 单页 / 双页对开）、翻页方向（从左到右 / 从右到左日漫）、画面适配（适宽 / 适高 / 完整 / 原图）、双页封面单页偏移开关、默认纸色（跟随主题 / 纯白 / 护眼米黄 / 纯黑）、沉浸态角落页码微标开关（全部与阅读器内抽屉双向实时同步）。
  4. **房间与连接**：中转服务器地址（点击弹窗校验并保留 `/cadence` 路径）、默认昵称、情侣亲密互动动效与提示开关。
  5. **关于与数据**：Cadence 版本与设备 ID、本地数据管理（清除独看历史、重置漫画记录、清空本地已保存房间列表，均带二次确认弹窗）、开源致谢。

---

## 六、3 轨零重叠多 Worker 并行施工切分

### 6.1 独占文件边界与 0 冲突执行拓扑

| 轨道 | 执行者 | 独占写入文件边界（零交集） | 核心交付 |
| --- | --- | --- | --- |
| **Track A** | `codex` | `shared/protocol/protocol.v1.json`、`shared/protocol/media-examples.json`、`server/internal/hub/types.go`、`server/internal/hub/store.go`、`server/internal/hub/room.go`、`server/internal/hub/comic.go`、`server/internal/hub/comic_media.go`、`server/internal/hub/*_test.go`、`server/cmd/cadence-server/main.go`、`server/cmd/cadence-server/*_test.go`、`scripts/e2e-server-smoke.mjs`、`scripts/comic-schema.test.mjs`、`docs/architecture/subsystems/sync-server.md` | Schema 扩展、Go 服务端全量状态机与新 REST/WS 接口、单元竞争测试与真实服务端 E2E |
| **Track B** | `codex` | `client/lib/core/protocol/ws_models.dart`、`client/lib/core/config/app_config.dart`、`client/lib/core/config/room_preferences.dart`（新）、`client/lib/core/player/video_preferences.dart`（新）、`client/lib/core/player/local_player_controller.dart`、`client/lib/core/comic/comic_models.dart`、`client/lib/core/storage/local_comic_store.dart`、`client/lib/core/comic/local_comic_controller.dart`、`client/lib/core/sync/space_api_client.dart`、`client/lib/core/sync/space_credentials_store.dart`、`client/lib/core/sync/sync_session_controller.dart`、`client/lib/core/sync/comic_sync_controller.dart`、`client/test/core/**`、`docs/architecture/subsystems/player-sync-client.md` | Dart 线协议 DTO、多房间凭证存储与摘要 API、主持权/设置/亲密互动会话能力、独立 `VideoPreferences` / `ComicPreferences` / `RoomPreferences` 与全量核心单测 |
| **Track C** | `antigravity` | `client/lib/main.dart`、`client/lib/features/home/home_hub_page.dart`、`client/lib/features/home/widgets/space_cards.dart`、`client/lib/features/rooms/**`（新）、`client/lib/features/settings/**`（新）、`client/lib/features/watch_room/**`、`client/lib/features/comic/connected_comic_reader.dart`、`client/lib/features/comic/comic_reader_adapter.dart`、`client/lib/features/comic/comic_ui_models.dart`、`client/lib/features/comic/comic_reader_page.dart`、`client/lib/features/comic/widgets/comic_reader_hud.dart`、`client/test/features/**`、`docs/architecture/subsystems/ui-design.md` | 「发现·房间·扩展·设置」四导航重构、多房间列表与弹窗、双媒体情侣亲密互动 UI、房主设置与主持人移交 UI、5 分类拆分设置页与全量 Widget 回归 |
| **集成者** | 负责人 | `docs/architecture/invariants.md`、`docs/architecture/subsystems/README.md`、`docs/architecture/subsystems/comic-reader-sync.md`、`docs/rules/rule-index.md`、`client/test/e2e_comic_sync_wiring_test.dart`、`LESSONS.md`、本计划 | 合并顺序编排、跨端回环联调、全量 `make verify`、独立审阅（`REVIEW.md`）与 `compound-lessons` 复盘 |

#### 推荐并行与合入拓扑（杜绝 Dart 替身冲突）
- **Wave 1（并发执行）**：同时派发 **Track A** 与 **Track B**（Go 与 Flutter Core 零文件交集）。
  - *重要注意（`LESSONS.md` 教训）*：`client/test/features/home/` 下存在 4 个继承 `SpaceApiClient` 的测试替身（`home_hub_page_test.dart`、`mihon_review_regressions_test.dart`、`mihon_r2_review_regressions_test.dart`、`mihon_r3_review_regressions_test.dart`）。当 Track B 给 `SpaceApiClient.createSpace` 新增可选参数 `String description = ''` 时，全量 `flutter analyze --no-pub` 会检查这 4 处覆写签名：
    - **推荐做法**：Wave 1 中 Track B 仅做最小 4 行机械参数补齐使自身 `flutter test --no-pub` 全绿，随后 **Wave 2 的 Track C 直接从 Track B 合并基线切出分支**（同时集成或稍后集成 Track A）——零合并冲突，且每一步 `flutter analyze --no-pub` 均 100% 绿灯！
    - 若协调者确需三轨在同一基线绝对并行，则 Track B 暂不碰 `client/test/features/`，由 Track B 跑 `flutter analyze --no-pub lib/core test/core` 与 `flutter test --no-pub test/core`，由 Track C 同步补齐这 4 个 feature 替身并在合入时一起过全量 `flutter analyze --no-pub`。

### 6.2 Track A 施工包（`codex` · Go 服务端 + Schema + 实服 E2E）
1. **Schema 与正反例**：更新 `shared/protocol/protocol.v1.json`，补充 `ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER`、`DUO_REACTION`、扩展 `Snapshot` 与文本约束；在 `scripts/comic-schema.test.mjs` 补充新消息与 `DUO_REACTION` 边界校验。
2. **持久化与 REST**：
   - `types.go` / `store.go`：`Space` 增加 `Description`；新增 `UpdateRoomSettings`（副本 + 临时文件原子写盘）与 `RemovePartyMember`；兼容无 `description` 的旧 `spaces.json`。
   - `main.go`：扩展 `/create`（接收 `description`、返回 `description`/`owner_id`/`host_device_id`）与 `/join`（返回 `description`/`owner_id`）；新增 `POST /api/v1/space/summaries`（严格逐项鉴权，最多 32 项）与 `POST /api/v1/space/leave`。
3. **核心房间状态机**：
   - `room.go` / `comic.go`：落地 3.1 完整状态转移表（T1–T14）、`canControlTimelineLocked` / `canDesignateComicLeaderLocked` / `electTimekeeperLocked` / `electLeader` 同步升级；实现 `ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER`、`DUO_REACTION`（含 5s/3 次滑窗限频与纯文本校验）；完善 3.2 全员离线自动暂停（锁定推算位置、`pause_reason: "ALL_OFFLINE"`、清理 `barrierTimer`、`seq++` 落盘，漫画清理领读与气泡）。
4. **验收测试清单**：
   - Go 竞争单测（`go -C server test -race ./...`）：覆盖 T1–T14 全部状态转移（尤其房主不在顺延 → 房主上线恢复 → 房主主动移交 B → B 离线回房主 / 房主重连恢复 / B 转交 C / B 交回房主 / 房主主动收回）、权限矩阵、修改房间设置写盘失败回滚、`DUO_REACTION` 非法枚举/超 48 码点/含 URL/多人房拒绝/第 4 次限频、视频播放中与缓冲中全员离线后冻结时间轴验证、旧 `spaces.json` 无 `description` 读取、`/summaries` 鉴权隔离与 `/leave` 语义。
   - 真实服务端 E2E（`scripts/e2e-server-smoke.mjs`）：保留全部既有 Duo/Party/Comic 断言，新增：① 情侣房 `DUO_REACTION` 双向互通 + 限频 + 双方离线等待 500ms 重连验证 `is_playing: false` + `pause_reason: "ALL_OFFLINE"` + 时间轴未漂移；② 多人房房主改名改描述切模式 + 房主离线顺延主持人 + 主持人执行 `LOAD_MEDIA`/`PLAY_STATE` + 移交主持人 + 房主重连恢复 + 全员离线自动暂停 + `/summaries` 实服校验。
5. **必跑验证命令**：
   - `make test-server`
   - `make test-plugins`
   - `make e2e-smoke`

### 6.3 Track B 施工包（`codex` · Flutter 核心同步 / 多房间存储 / 独立偏好）
1. **线协议 DTO 与 API 客户端**：
   - `ws_models.dart`：扩展 `SpaceCredentials`；新增 `DuoReactionKind`、`DuoReactionEvent`（含独立容错 `tryParse`）、`RoomSummaryStatus`、`RoomSummaryItem`。
   - `space_api_client.dart`：`createSpace` 新增 `description`；`joinSpaceByCode` 保留新增字段；新增 `fetchRoomSummaries` 与 `leaveSpace`（严格使用 `AppConfig.normalizeServerBaseUrl` 保留 `/cadence` 子路径）。
2. **多房间存储与会话控制器**：
   - `space_credentials_store.dart`：扩展 `SavedSpace` 元数据（无缝兼容旧 JSON）；新增 `listAll`、`updateMetadata`、`clearAll`。
   - `sync_session_controller.dart` & `comic_sync_controller.dart`：落地 4.1 节全部新状态、权限计算（`isOwner` / `isPresenter` / `canManageRoom` / `canControlRoom` / `canTransferPresenter`）、新动作（`reconnectSpace` / `updateRoomSettings` / `transferPresenter` / `sendDuoReaction`）、下行处理（`ROOM_SETTINGS_UPDATE` / `TRANSFER_PRESENTER` / `DUO_REACTION` / `pause_reason: "ALL_OFFLINE"`）与漫画领读权限对齐。
3. **独立偏好模块**：
   - 新建 `client/lib/core/player/video_preferences.dart` 并接入 `LocalPlayerController`（`defaultSpeed`、`rememberSoloProgress`、`seekStepSeconds`、`autoPlayNextEpisode`、`autoHideHud`）。
   - 扩展 `ComicPreferences`（`showCornerPageBadge`、`paperTheme`）与 `LocalComicStore`（无缝读取旧档并兼容旧角标键迁移）。
   - 新建 `client/lib/core/config/room_preferences.dart`（管理中转服地址、默认昵称、情侣亲密互动动效开关）。
4. **验收测试清单**：
   - `client/test/core/space_credentials_store_test.dart`：多房间保存/排序/`listAll`/`updateMetadata`/旧 JSON 兼容/反代子路径隔离/`clearAll`。
   - `client/test/core/protocol/ws_models_test.dart`：`DuoReactionEvent.tryParse` 正反例（合法 5 种反应、超 48 码点、空 `WHISPER`、含链接、未知枚举、错误类型均不抛异常）。
   - `client/test/core/sync/space_api_client_test.dart`：`/create` 带 `description`、`/summaries` 批量解析与 404 离线降级、`/leave` 调用与 `/cadence` 路径保留。
   - `client/test/core/sync/sync_session_controller_test.dart` & `comic_sync_test.dart`：房主 vs 主持人权限矩阵（含 `HOST_ONLY` 下非房主主持人可播控/换片/切话/指定漫画领读）、`ROOM_SETTINGS_UPDATE`、`TRANSFER_PRESENTER`、`DUO_REACTION` 异常载荷不触发 `DETACHED`、`pause_reason == 'ALL_OFFLINE'` 暂停恢复与提示、`reconnectSpace`。
   - `client/test/core/player/local_player_controller_test.dart` & `client/test/core/comic/local_comic_test.dart`：`VideoPreferences` 持久化与接入（关闭 `rememberSoloProgress` 从 0 播、改 `defaultSpeed` 生效）、`ComicPreferences` 新字段读写与旧档迁移。
5. **必跑验证命令**：
   - `rg 'extends SpaceApiClient|implements SpaceApiClient|createSpace\(' lib test`（核对全部测试替身）
   - `cd client && flutter pub get && flutter analyze --no-pub && flutter test --no-pub test/core`

### 6.4 Track C 施工包（`antigravity` · 全端导航 / 房间页 / 亲密互动 / 房主管理 / 5 分类设置 UI）
1. **应用装配与顶层导航**：
   - `main.dart`：初始化并注入 `VideoPreferencesController`、`RoomPreferencesController` 到 `LocalPlayerController` 与 `HomeHubPage`。
   - `home_hub_page.dart`：`_HomeTab.together` 改为 `_HomeTab.rooms`，所有导航入口文案统一为 **「发现 · 房间 · 扩展 · 设置」**；将原「同看」与「设置」大段代码拆出至 `features/rooms/` 与 `features/settings/`。
2. **「房间」多房间列表与弹窗（`client/lib/features/rooms/`）**：
   - `rooms_hub_page.dart`、`widgets/room_list_card.dart`、`widgets/room_modals.dart`（`CreateRoomDialog`、`JoinRoomDialog`）：展示全部已加入房间、异步调用 `fetchRoomSummaries` 刷新在线状态并优雅降级离线态、支持创建情侣房/多人房（透传 `spaceName`/`description`/`controlMode`/`maxMembers` 至首个 REST 请求）、加入房间、一键重连进入、复制邀请码与二次确认退房。
   - `space_cards.dart`：保留被既有代码/测试复用的通用工具（`showCadenceFormModal`、`isCadenceDialogViewport`、`SyncConnectionDialog`、`validateCadenceServerUrl`、`isValidConfiguredServerUrl`），移除废弃的双卡硬编码视图。
3. **房内亲密互动与房主管理 UI**：
   - `features/rooms/widgets/duo_reaction_widgets.dart` & `party_room_sheets.dart`：双媒体通用的情侣亲密互动条/柔光浮层 + 多人房「房间设置」与「成员/移交主持人」面板。
   - `watch_page.dart`、`watch_top_hud.dart`、`watch_bottom_controls.dart`、`watch_sync_overlays.dart`、`hot_promote_sheet.dart`：接入 `VideoPreferencesController`（快进步长、HUD 自动隐藏、播完自动连播下一集）、更新「共同操作 / 主持人模式」文案、接入情侣亲密互动与多人房设置/移交面板、在 `WatchPage` `Stack` 抽屉外层保持稳定 `ValueKey`。
   - `connected_comic_reader.dart`、`comic_reader_adapter.dart`、`comic_ui_models.dart`、`comic_reader_page.dart`、`widgets/comic_reader_hud.dart`：同步透传 `ownerId`/`presenterId`/`roomDescription`/`canControlRoom`/`canManageRoom`/`canTransferPresenter`、接入情侣亲密互动与多人房设置/移交面板、漫画偏好读写全部走 `LocalComicController.setPreferences` 实现与设置页双向实时同步。
4. **5 分类设置页（`client/lib/features/settings/`）**：
   - `settings_hub_page.dart` + 5 个独立子视图组件（外观与显示 / 视频播放设置 / 漫画阅读设置 / 房间与连接 / 关于与数据），桌面端双栏主从视图，移动端 5 项分组入口推二级子页。
5. **验收测试清单（`client/test/features/`）**：
   - 更新既有测试中 `'同看'` 导航断言为 `'房间'`，确保全量既有回归（聚合搜索、冷进房/热升级、抽屉稳定 Key、Android 48dp 三键导航栏避让）继续全绿。
   - 新增 Widget 回归测试：
     - 多房间列表（同时展示情侣房与多人房、显示描述/在线人数/主持人、一键重连、离线降级、退房确认）；
     - 建房参数端到端断言（`spaceName`、`description`、`HOST_ONLY` / `CO_CONTROL` 直达 `SpaceApiClient.createSpace`）；
     - 情侣房亲密互动条在视频与漫画中展示、多人房隐藏、关闭动效开关后降级表现；
     - 多人房房主可见「房间设置」与「收回主持人」，非房主主持人可见「移交主持人」但不可改房间设置；
     - 设置页 5 分类在桌面（`>= 900dp`）双栏与移动（`390×844`）分组跳转渲染，修改视频倍速/步长与漫画阅读模式/角标/纸色后即时持久化并与阅读器/播放器同步。
6. **必跑验证命令**：
   - `cd client && flutter pub get && flutter analyze --no-pub && flutter test --no-pub test/features`

### 6.5 集成与收口（负责人）
1. 按顺序合入 Track A → Track B → Track C，扩展 `client/test/e2e_comic_sync_wiring_test.dart` 覆盖真实 Go 服务 + Flutter 客户端的：房主改设置、房主离线顺延主持人、移交主持人、情侣房 `DUO_REACTION`、全员离线自动暂停。
2. 同步更新 [docs/architecture/invariants.md](../architecture/invariants.md)、[docs/architecture/subsystems/comic-reader-sync.md](../architecture/subsystems/comic-reader-sync.md)，执行 `node scripts/rule-index.mjs write && node scripts/rule-index.mjs check`。
3. 根目录执行全量门禁：`make verify` 与 `git diff --check`。
4. 另起干净上下文按 [REVIEW.md](../../REVIEW.md) 做独立代码审阅，修完所有 P0/P1 并复跑门禁。
5. 执行 `.agents/skills/compound-lessons/SKILL.md` 更新 [LESSONS.md](../../LESSONS.md)，归档本计划。

---

## 七、已排除的死路 / 关键发现

- **4 个跨目录 `SpaceApiClient` 测试替身易触发 `invalid_override`**：`home_hub_page_test.dart`、`mihon_review_regressions_test.dart`、`mihon_r2_review_regressions_test.dart`、`mihon_r3_review_regressions_test.dart` 均覆写了 `createSpace`，新增 `description` 参数时必须核对全部 4 处（见 [LESSONS.md](../../LESSONS.md)）。
- **勿为 `HOST_ONLY` 与 `CO_CONTROL` 维护两套主持人生命周期**：在 `PARTY_ROOM` 内始终维护 `presenter_id`（无论当前是共同操作还是主持人模式），仅在权限判定 `canControlTimelineLocked` 中按 `control_mode` 放行或收紧，切模式时不会出现主持人空缺或跳变。
- **勿用 `CHAT_BUBBLE` 硬塞情侣新反应字段**：保留 `CHAT_BUBBLE`（含 `POKE`）100% 兼容旧端，新增封闭 Schema 的 `DUO_REACTION`（不递增 `r.seq`、客户端 `tryParse` 独立容错），彻底避免畸形互动消息导致漫画 `DETACHED` 或破坏 `PLAY_STATE` 序号顺序。
- **勿让后台/暂离剥夺主持人身份**：移动端切一下通知栏即触发 `BACKGROUND`；若因此移交主持人会造成频繁乱跳。仅真实断连（`RemovePeer`）触发主持人顺延，而 `timekeeper_id` 与漫画 `leader_id` 按既有活跃规则自动避开后台成员，既不阻塞同步又不误抢主持权。
- **导航重命名波及面明确**：全仓 6 个测试文件（`home_hub_page_test.dart`、`comic_ui_test.dart`、`uiux_skeleton_v2_test.dart`、`mihon_review_regressions_test.dart`、`mihon_r2_review_regressions_test.dart`、`playback_wiring_test.dart`）存在 `find.text('同看')`，由 Track C 统一迁移为 `find.text('房间')` 并保留原有业务断言强度，绝不弱化或跳过测试。
- **保留全部既有 UI 防回归纪律**：冷进房按路由挂载标志防闪现独看视频、`WatchPage` `Stack` 抽屉外层 `Positioned` 设稳定 `ValueKey`、建房参数一路追到首个 REST 请求、所有底栏与弹窗严守 `SafeArea(top: false)` + `cadenceExtraBottomClearance` 避让 Android 48dp 三键栏。
