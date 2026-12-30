---
title: 漫画阅读与同步
paths:
  - "client/lib/core/comic/**"
  - "client/lib/features/comic/**"
  - "client/lib/core/plugin/**"
  - "client/lib/core/sync/**"
  - "client/lib/core/protocol/**"
  - "client/lib/features/home/**"
  - "client/test/core/comic/**"
  - "client/test/features/comic/**"
  - "plugins-repo/**"
  - "plugins/**"
  - "protocol/**"
  - "shared/protocol/**"
  - "client/lib/main.dart"
  - "client/test/e2e_comic_sync_wiring_test.dart"
  - "server/internal/hub/**"
  - "server/cmd/cadence-server/**"
---

# 漫画阅读与同步

> **读取时机**：修改漫画插件、书架、阅读定位、共读信令或双人续读前

Wave 5 的协议、插件、阅读内核和页面已完成接线，后续真机验收见[施工计划](../../plans/2026-12-22-cadence-comic-sync-plan.md)。

## 六条红线在阅读链路中的落点

1. **Local-First**。书架、搜索已装源、条漫、翻页、预加载和个人续读均可在无账号、无中转服地址、无空间的状态下完成。在线源仅由本机访问，离线夹具可断网通读。进入共读只挂会话，退出只卸会话。阅读页 State、滚动或翻页控制器、已解码页和预加载缓存跨升降级保持同一实例。
2. **空间隔离**。`DUO_PRIVATE` 固定两席，第二人绑定、永久锁房和销票沿用 [JoinByCode](../../../server/internal/hub/store.go) 事务。跨天用原设备凭证一键回到共享话、页和页内位置。`PARTY_ROOM` 沿用有效期内复用票据、房主锁房和现有席位限制，创建时即按首个 REST 请求的 `control_mode` 控场。
3. **控制流与图片流分离**。每端按逻辑坐标独立解析同一话。中转服只交换房间状态与坐标，不取图。图片、封面、网页地址、签名参数、请求头与脚本均禁止进入房间消息、阅读记录和日志。
4. **单向跟随与防回环**。每房至多一个领读源。只采集本机用户手势，连续上报取 180 ms（允许 150～200 ms），远端定位执行期间及最后一次完成后 350 ms 抑制回发。
5. **就绪与追平按媒体隔离**。视频沿用唯一 Timekeeper、屏障、定时起播和迟到单播。漫画以页为单位独立加载，单端慢图、后台、暂离或缺源均不阻塞他人。追平只向请求者发最新坐标。
6. **本机解析与原始请求头**。同页预取、展示、重试走同一加载器，逐页透传校验后的 `headers`，包括 `Referer`、`User-Agent`。预取成功、布局变化和远端动画均不产生用户进度事件。

## 漫画插件与本地图片

[PluginManifest](../../../client/lib/core/plugin/plugin_models.dart) 、仓库索引解析、本地导入和 [QuickJS](../../../client/lib/core/plugin/js_plugin_runtime.dart) 导出检查按登记的 `manifest.type` 分派，脚本与清单的 `id/name/version/type` 必须一致。显式 `"comic"` 开启下表，`"video"` 延续原 `getDetail` 和 `getPlayUrl`。旧本地导入默认视频。未知类型、类型偷换或缺导出在替换缓存前失败。

| globalThis 异步导出 | 返回值和校验 |
| --- | --- |
| `search(keyword, page)` | 页码从 1 起，默认 1。返回 `[{ mediaId, title, cover, remark }]`，复用 `MediaSearchItem`。空结果为 `[]`，保留命中的仓库与插件。 |
| `getDetail(comicId)` | `{ title, cover, desc, chapters: [{ chapter_id, title, index, updated_at_ms? }] }`。参数为搜索命中的 `mediaId`。话序从 0 起、连续且唯一。稳定的 `chapter_id` 在插件内唯一，能单独定位一本书的一话，禁止使用网页或图片 URL。插件 DTO `ComicChapter` 的可选 `updated_at_ms` 为 Unix 毫秒整数，范围为 ±8640000000000000，越界以格式错误拒绝，缺省时 UI 省略更新时间。 |
| `getChapterPages(chapterId)` | `{ pages: [{ index, url, headers, width?, height? }] }`。非空，按 0 起连续整数排序，一项对应一张原图。可选宽高为正整数，缺失时以解码尺寸布局。未知话、缺页、重复序号或非法数据显式失败。 |

- B 在 [PluginRepositoryService](../../../client/lib/core/plugin/plugin_repository_service.dart) 按类型过滤搜索与解析。保留视频方法签名，新增漫画详情和取页入口，使用 `ensureInstalled`、运行时类型核对及 `finally` 释放。订阅、升级、撤权与本地导入沿用同源 HTTPS、按仓库和 ID 隔离存储、按仓库与 ID 启停规则。收到 `repo_url` 仅查本机授权，缺订阅提示显式订阅，`local://custom` 缺脚本提示本机导入。禁用、撤订或移除后禁止命中旧缓存绕过授权。
- 新宿主可读混合索引。旧宿主逐条调用 `PluginManifest.video`，混入一项漫画会导致整份订阅刷新失败。保留现有 [V1 索引](../../../plugins-repo/index.json) 供旧端使用，漫画演示源单列 `plugins/repo/comic-index.json`，新装客户端默认空书架。升级时仅对旧版已初始化且存储正常的用户执行一次清理，按脚本摘要识别自动导入的演示副本，保留同 ID 自定义脚本。片源中心管理两种类型，视频搜索只访问视频源。
- 常规图址经 `pluginHttpUri` 校验，头部经 `pluginHeaders` 检查名称、字符串值和换行。禁止向跨源重定向转发私有头。缓存按授权来源、版本、话、页及请求身份隔离，相同 URL 配不同头不得串图。页表、图址和头只驻本机内存。仓库登记代次覆盖解析、同话复用、可见页、预取窗口和重试。停用、移除、退订、更新或重装使受影响的阅读器丢弃旧页表、取消在途请求并暂离共读。恢复授权后重新打开或请求快照。过期时重取本话页表，仍失败显示该页重试，保留已读位置。
- 离线源 `plugins/repo/examples/mock_comic_demo.js` 使用自有 PNG 小图，书 `river` 包含 `river:1`（2 页）和 `river:2`（4 页）。演示脚本内嵌图片，演示页的 `url` 仅允许有限长的 `data:image/png;base64,` 和空头，在本机校验字节上限及解码尺寸后走内存图。此分支限漫画演示源，禁止任意文件路径。另用回环 HTTP 图夹具要求逐页不同的请求头，验证预取与展示实际读到正确图。
- Node 用真实脚本对照固定的清单、分页结果、话 ID、页序、PNG 尺寸及非法话错误。Flutter 用真实 QuickJS 校验错误类型、越权、撤订竞态、坏页和头，并断言实际解码与缓存命中。保留原视频样例及其完整清单断言。

## V1 协议兼容边界

[Schema](../../../shared/protocol/protocol.v1.json) 是唯一消息定义，旧入口通过相对引用指向它。REST 加入、凭证预览、WS 首包和换片按媒体类型分派。视频要求 `ep_id`，漫画要求 `chapter_id`。

### 能力与降级

| 场景 | 约定 |
| --- | --- |
| 新端连接 | 加入请求和 WS 握手各带可选查询参数 `comic=1`。新服务端仅对声明者在 `ROOM_SNAPSHOT` 回显 `comic: true`。每次重连重新确认。旧服务端忽略查询参数，缺回显时禁发漫画信令，热升级失败保留本地阅读，视频照常工作。 |
| 旧端加入正在读漫画的空间 | REST 在写锁内占席和销票前返回 HTTP 400 及 `COMIC_CAPABILITY_REQUIRED`。原凭证重连同样在 WS 升级前拒绝。若升级期间切入漫画，`Room.AddPeer` 在房间锁内复查，替换原连接前以 1008 关闭新连接。 |
| 旧端在线的视频房发起漫画 | 在 [Room](../../../server/internal/hub/room.go) 锁内检查当前连接能力，有旧端则拒绝换入漫画，单播 `ERROR`，保留视频及屏障。握手与换片竞争按同一把锁串行。漫画房后到的旧端在替换连接前被拒绝。 |
| 旧端接收视频 | 省略 `media_type` 和所有漫画字段，保持原 REST、快照、广播、落盘和插件格式。新端发视频也优先省略类型，兼容旧 Schema。显式 `"video"` 在新服接收后按 V1 输出。 |

热邀共读时，未填写房间名的情侣房邀请使用同一中转服最近活跃的情侣房。有多个候选时，先显示目标房间名并等待确认，再向确认的房间分享当前漫画。漫画互动区按顶部快捷栏与底栏安全区之间的剩余高度展示最近一至三条心意。

新客户端读写 [SavedSpace](../../../client/lib/core/sync/space_credentials_store.dart) 时保留旧 `lastMedia` 的视频形状，漫画预览另用可选 `lastComic`，二者互斥，切换时清理旧预览。空房清除两者。远端 `last_media` 仅供预览，真正定位以首包为准。REST、WS、凭证共用 `AppConfig.normalizeServerBaseUrl`，保留反代前缀并合并查询参数，禁止记录完整握手地址。

### LOAD_MEDIA 与增量消息

用互斥的两个封闭分支描述 `LOAD_MEDIA.payload`。缺 `media_type` 默认为 `"video"`，沿用全部 V1 字段与校验。`"comic"` 要求 `plugin_id, repo_url, media_id, chapter_id`，兼容 `comic_id` 替代 `media_id`，两者互斥并保留来包键名。可选 `page_index` 和 `viewport_ratio` 各默认 0，`title, chapter_title` 仅展示。拒绝未知类型、显式 null、混搭视频字段及额外属性。漫画分支在 Go 按分支编码，避免把零值 `ep_id, line_index, start_position_ms` 串入漫画。示例为完整漫画载荷。

```json
{
  "media_type": "comic", "plugin_id": "mock_comic_demo", "repo_url": "local://custom",
  "media_id": "river", "chapter_id": "river:2", "page_index": 3,
  "viewport_ratio": 0.42, "title": "沿河", "chapter_title": "渡口"
}
```

漫画的三个 ID 必须是非空逻辑键。`ComicKey` 仅在整串开头识别 URI 方案，允许 `book:ws:1`、`book.ws:1` 等命名空间键，全串仍拒绝路径、查询、锚点、媒体文件名、请求头和签名参数。仓库仅允许 HTTPS 索引或 `local://custom`，禁止内嵌凭证。标题与气泡按纯文本处理，拒绝借展示字段传直链。Go、Dart 与 Schema 只在文本开头或方案边界匹配 URI 前缀，允许 `Metadata: A Film` 和 `Profile: Alice`。规范化前检查原始仓库地址，拒绝 Unicode 空白、带用户信息的主机（含空用户名）、点路径段、媒体后缀伪装和用百分号转义的 ASCII（允许路径中的 %20 空格）。方括号主机必须是无区域标识的 IPv6 地址，允许末尾嵌入 IPv4。显式端口只接受 0 至 65535 的十进制数字。Schema、Go、Dart 共用 [元数据正反例](../../../shared/protocol/media-examples.json)。昵称保留普通点号用户名，如 `reader.png`，链接、路径及空白昵称统一显示「伙伴」。下行异常气泡独立丢弃，其他气泡和房间锚点继续生效。页码为非负整数，比例为有限数且在闭区间 [0, 1]。服务端校验形状、权限和当前话，实际页数只有本机解析后可知，越界提示源版本或页表不一致并暂离，禁止静默跳页。

每次成功换书、换话或重新加载都以该次服务端 `LOAD_MEDIA.seq` 作为 `media_seq`。从磁盘恢复时用新房间初始序号。以下四种消息均带 `media_seq`，用来拒绝上一话或同 ID 重载前的迟到包。表中 `position` 表示 `{chapter_id, page_index, viewport_ratio}` 三个必填字段。

| 消息与方向 | payload 除 media_seq 外的字段 | 处理与接收者 |
| --- | --- | --- |
| `COMIC_PROGRESS` 端 → 房 | 平铺 `position` 三字段 | 活跃成员上报本人的同话位置。每连接按 150 ms 最小间隔限频，合并保留尾值。共享锚点由唯一领读者更新，双人平等跟随允许停稳时原子接管。 |
| `COMIC_SYNC_STATE` 房 → 端 | `{ mode, leader_id, anchor: position, members: [{ device_id, mode, ...position }] }` | 进度变更时向所有漫画端广播变更成员和当前锚点，含发送端确认。按成员 ID 更新头像轨，成员离开按 roster 移除。首包 `ROOM_SNAPSHOT.comic_state` 带同形完整集合，另含可选 `pins` 数组。每项是带发送者的下行气泡与剩余寿命 `remaining_ms`（1～10000），只补发原始 10 秒内的气泡。旧快照缺该字段时沿用本机 10 秒计时。快照逐条恢复有效气泡，同人同页同坐标同文的多次发送各自计时。状态广播也逐条核对代次、话号、有效期与本机页界，每条最多匹配一个帧前已有实例，匹配后沿用原计时，其余按新气泡处理。 |
| `COMIC_FOLLOW_MODE` 双向 | `{ mode, leader_id }` | 个人状态为 `FOLLOWING`、`DETACHED` 或空领读者的 `FREE_READ`。个人自由阅读确认保留空领读者。房间模式为 `VIEWPORT_FOLLOW` 或带在线领读者的 `FREE_READ`。服务端确认后广播完整成员状态。 |
| `COMIC_PIN_BUBBLE` 双向 | 上行 `{ chapter_id, page_index, norm_x, norm_y, text }`，下行追加 `sender_id, sender_name` | 限本话。两轴为 [0, 1] 有限数，去首尾空白后 1～120 个 Unicode 码点，每连接每秒最多 3 条。身份与昵称由认证连接填充，拒收伪造。广播给含发送者的漫画端，仅按确认显示一次，离页隐藏、换话清除，不入盘。 |

- 服务端先校验现存连接、封套空间与身份、能力、当前媒体、`media_seq` 和活跃状态。客户端不能发送 `COMIC_SYNC_STATE`。拒绝非法请求时只向操作者发 `ERROR`，不推进共享状态。沿用房间锁内提交与非阻塞发送，漫画事件每次广播递增房间 `seq`。客户端在新快照重置序号，只对漫画增量去重，保留可同序的 roster 和完整追平响应。
- 成功广播漫画 `LOAD_MEDIA` 后紧跟一条 `COMIC_SYNC_STATE`，清空上一话的成员轨，以本次装载位置初始化锚点。首包或 `RESYNC_ME` 直接单播完整 `ROOM_SNAPSHOT`，同时给出媒体、`comic_state` 和 roster。慢连接检测到缺少对应装载事件时主动请求追平。异步取图期间仅缓存当前代次最新锚点，首帧定位完成才允许上报。
- 漫画装载成功后取消视频屏障定时器、就绪集合和播放锚点，清理视频缓冲态，漫画由 `ONLINE` 成员参与。忽略迟到的视频就绪、起播、播放控制和时钟进度。切回视频时先清漫画代次、限频尾包、成员位置与气泡，再按原屏障执行。心跳、成员状态、房门及凭证复用原会话。

### 领读、自由翻页与切话

- **双人平等跟随**。`DUO_PRIVATE` 默认 `CO_CONTROL` 和 `VIEWPORT_FOLLOW`，首个换入漫画的人领读。领读者按 180 ms 节流。另一方主动滚动或翻页期间暂缓应用远端定位，停稳 180 ms 后只上报一次最终 `COMIC_PROGRESS` 请求接管。远端动画、布局回调和自动追平不能触发接管。图像补齐尺寸或缩放时，按当前逻辑位置重排，保留真实手势的尾值和停稳计时。新目标定位取消待发手势。执行中及完成后 350 ms 的防回环锁仍生效。
- **原子接管**。双人跟随时，上行进度的封套 `seq` 取手势开始时已应用的最近服务端状态序号。Room 在同一把锁内复核 `media_seq`、模式和身份，拒绝早于最近一次领读或模式变更的进度，限频尾包也须复核。接管位置保存成功后同时切换 `leader_id` 和 `anchor`，以一条 `COMIC_SYNC_STATE` 广播给双方。旧领读者取消未发送的手势尾值，按确认转为跟随者，新领读者忽略自身回声。过期请求或落盘失败仅向发起端返回错误并单播当前权威状态，避免旧包反向抢回锚点。
- **多人跟随**。`PARTY_ROOM` 默认 `FREE_READ`，房主或当前主持人可切跟随模式或指定在线领读者。`VIEWPORT_FOLLOW` 下普通跟随者主动翻页进入暂离。归队发 `RESYNC_ME`，提示中的姓名、页码和追平位置始终取最新快照中实际 `leader_id` 对应的领读者与锚点。领读者离线、后台或暂离时，双人由在线同伴接棒，多人优先由活跃主持人接棒，其次为活跃房主。无人可接棒时 `leader_id` 为空并冻结锚点，恢复活跃时重选。指定或自动接棒先同步已有锚点。
- **同话自由翻页**。`FREE_READ` 仅在同一 `chapter_id` 和 `media_seq` 内独立翻页。翻页不触发接管，成员轨展示各自位置，点头像只在本机跳转。领读者提供共享续读点，个人进度保留在各自书架。
- **全员切话**。两种模式均由 `canControlTimelineLocked` 校验 `LOAD_MEDIA`。`CO_CONTROL` 允许双方或多人共同切话，`HOST_ONLY` 允许房主和当前主持人，指定领读权不授予切话权。成功后推进 `media_seq` 并同步全员，各端在加载新话前取消旧话待发进度、接管和气泡，首帧定位完成后再上报。草稿与头像跳转原点绑定空间、书、话和媒体代次，重载和退房清除。自由阅读时可同时显示归队和返回原页，返回原页仅恢复原点并保持当前模式。切话时记住旧书、话及最后确认的实际页和比例。点击留在旧话独看先热卸载到单人模式，再重新验证授权并程序定位旧话。

## 共享续读与失败语义

[SpaceStore](../../../server/internal/hub/store.go) 继续使用 `spaces.json` 的 `Space.LastMedia`（JSON `last_media`）。漫画直接内嵌上述完整漫画载荷，页与比例即共享进度，`LastPosMs` 固定 0。视频沿用 `LastMedia + LastPosMs`。一空间只有一个最近媒体。旧档缺类型直接读视频，沿用 `Space.snapshot()` 对非法旧坐标的过滤，保留成员与锁态，无需批量迁移。新结构的兼容方向为新服务读取旧档，旧二进制回滚须使用升级前备份。

换话和领读进度沿用 `SaveWatchProgress` 的副本提交路径。只对变化的共享坐标写盘，跟随者位置、模式、气泡和领读者身份只驻房间内存。每次提交在锁内构造副本，沿用 `saveLocked` 临时文件写入和原子替换，成功再更新 Room、推进序号和广播。失败保留上次成功的内存与文件，向操作者返回 `ERROR` 并单播权威位置，个人阅读仍可继续。末人离开时清理会话态，写盘失败留脱敏诊断。重启或空房重入按房型重设模式，从最后一次确认的位置恢复，未发出的节流尾值仅在个人历史可见。

## 客户端真源与 UI 回调

[应用装配](../../../client/lib/main.dart) 复用同一组仓库、空间 API、凭证存储和 [SyncSessionController](../../../client/lib/core/sync/sync_session_controller.dart)。[书架接线](../../../client/lib/features/comic/comic_library.dart)负责仓库授权与按页保留请求头，[阅读器接线](../../../client/lib/features/comic/connected_comic_reader.dart)将内核解码的图片交给画布，首帧布局后按代次确认定位。切入漫画前暂停视频。依赖方向为页面调用核心、核心调用插件与存储，单人控制器独立于 WS。

| 文件 | 唯一职责与接口 |
| --- | --- |
| `comic_models.dart` | 定义不可变的书键、阅读坐标与视图快照。书键为 `(repo_url, plugin_id, media_id)`，话键再加 `chapter_id`。插件 DTO 归 B，漫画线协议 DTO 位于 `core/sync/comic_protocol.dart`。 |
| `core/storage/local_comic_store.dart` | `LocalComicStore` 用独立的 SharedPreferences 键保存书架、条漫或翻页偏好、每书最后坐标、展示标题和 `read_chapter_ids: Set<String>`。集合按字符串数组持久化，旧记录缺字段时读为空集。书架、章节目录和房间 `lastComic` 读档时将旧标题中成对的尖括号换成全角，仍含链接、请求头或签名的展示文本清空。逻辑 ID、仓库、坐标以及网络输入和新建媒体均按原规则校验。滚动停止、翻页、换话前、后台和退出时串行提交完整快照，写入成功再标记已保存。失败提示重试并保留上次成功值，损坏记录保留原文待显式重置。 |
| `local_comic_controller.dart` | 唯一持有当前书、话、已解析页、实际可见位置、阅读布局和错误。提供只读快照与变更通知，接受 `openChapter`、`onUserViewport`、`retryPage`。异步结果按话键和请求代次提交，失败保留原可读页。 |
| `comic_image_preloader.dart` | 同一队列按可见页（最多同时 2 页）、后 N 页、前 1 页（双页含前一对开）、下一话前 2 页排序，总并发上限 3。每页独立取消令牌，离窗停动画、释放图像、取消在途及退避任务。 |
| [comic_disk_image_cache.dart](../../../client/lib/core/comic/comic_disk_image_cache.dart) | 本机临时目录按仓库与插件分区，文件名为 SHA-256 摘要。串行读写，临时文件原子改名。6 小时写入 TTL、128 MiB LRU，登记代次仅进程内有效，阅读器独占目录。 |
| `comic_sync_controller.dart` | 由会话持有，维护漫画房间锚点、领读者、跟随模式、成员轨与短暂气泡。接受 `requestFollowMode`、`jumpToMember`、`sendPin` 意图，消费确认包并向本地控制器下发带代次的定位请求。 |
| `core/sync/sync_session_controller.dart` | 沿用唯一连接、身份、`SessionMode`、成员、权限、生命周期和重连。分派快照与 `LOAD_MEDIA`，漫画期间停用视频钩子和定时进度。只有会话发包，页面不保存第二份房态或直连 WS。 |

核心按书键维护个人已读集合。本机读到话末时仅加入该话的 `chapter_id`，预取和跳过的话不计入。详情页按集合成员资格逐话置灰，书架未读数取当前目录 ID 集合与 `read_chapter_ids` 的差集大小。跳读、重读、目录重排或下架都按稳定 ID 计算。双页偏好在画布不足 900 像素宽时按实际单页判定，宽屏按当前展开的最后一页判定。书架与详情仅消费核心成功写入的快照，失败保留旧值并支持重试。

### 页图缓存和跨话预取

- `cadence_comic_library` 中 `preload_ahead_pages` 只接受整数 2、4、6，缺省 4。`prefetch_next_chapter` 只接受布尔值，缺省开启。非法值按原有损坏偏好处理。
- 阅读器注销视口并取消待处理任务后，修改偏好只保存设置。重新挂载视口或成功打开章节后，按新偏好调度可见页和下一话预取。
- `pageState(index)` 暴露 `idle → queued → downloading → decoding → ready` 或 `error`。下载进度为 0 到 1，未知长度为 null。连接中断、超时、429、5xx 分别在 400 和 1200 ms 后重试，其他错误直接给出脱敏提示。`retryPage` 驱逐该键并强制重下。
- 解码图按宽 × 高 × 4 计费，移动端 64 MiB / 16 张、桌面 160 MiB / 32 张，可见页优先。原始编码字节 LRU 分别为 32 / 64 MiB。请求身份含仓库、插件、登记代次、书、话、页、URL、规范化头及完整变换值。共享 Dio 逐跳检查重定向，跨源去私有头，受保护的跨源响应、私有或禁止存储的响应不进入复用缓存。磁盘只收普通 HTTP(S) 图，排除带私有头的请求、变换、离线数据和预热页。
- 阅读器用 `setNextChapterHint` 提供同书下一话，传 null 清空。到末 3 页（总页数不超过 3 时读至至少 75%）且可见页全部就绪后，控制器解析页表并预热前两页。单槽仅驻内存 10 分钟，通过 `nextChapterPrefetchState` 和 `prefetchedNextChapterId` 通知。切话复核书、话、登记代次和授权后接管预热图。关闭偏好取消页表 HTTP 和预热，停用、卸载、退订、替换或隐藏成人源还会作废该来源的本话页表和两层缓存。

### 热升级、退房和恢复

1. **阅读器「邀请一起看」**。独读打开书时查个人历史并复核插件授权。显式邀请时，新房走创建，已绑定双人房直接用原设备凭证连接。会话只为本次挂载记录一次邀请意图。首个 `ROOM_SNAPSHOT` 确认漫画能力和控场权限后，先读取此刻本机可见的书、话、页和视口比例，复查漫画源授权，消费意图并发送一次 `LOAD_MEDIA`，跳过快照中旧位置的定位。失败时清除意图，保留原阅读页并提示。
2. **「房间」页一键续读**。通过 `reconnectSpace` 按中转服基址与空间 ID 恢复原凭证，按 `ROOM_SNAPSHOT` 恢复服务端 `LastMedia` 的话、页与比例。普通加入、断线重连和追平均走快照恢复，禁止重放邀请或用本机历史发 `LOAD_MEDIA` 覆盖共享进度。
3. 同书同话且授权有效时直接复用页表、可见图和阅读页。换话先解析再定位，失败发 `PEER_STATUS: DETACHED`，提示订阅、导入或重试。重试请求最新快照。新快照、换话及退房使旧的解析、布局回调与节流尾包失效。
4. 退出通过 `detachToSoloMode` 解除订阅、计时器、跟随和连接，个人历史取实际可见位置。继续复用原阅读子树和内存缓存，只有真正关闭阅读器才释放阅读资源。UI 将工具条、通知和头像轨叠在稳定阅读子树上，模式、主题与方向变化均不更换其 key。

### 屏幕坐标与防回环

- 条漫取可见内容区上沿与当前图片的交点。间隙内取下一页顶部。以本机渲染图矩形计算 `viewport_ratio = clamp((viewportTop - imageTop) / imageHeight, 0, 1)`。接收端先定位页，再以本机图高还原 `pageTop + ratio × imageHeight`，最后限制在实际可滚范围。例：高 2000 的图读到 800，另一端图高 750 时定位到页内 300。整页翻页上报该页和 0，接收时保留逻辑比例供切回条漫恢复。旋转、缩放及尺寸补齐按同一锚点程序重定位，使用实际滚动偏移确认并执行 350 ms 防回环。返回头像跳转原点也走相同路径。手势的每次真实位移均交核心统一节流。
- 分镜点击先逆变换缩放和平移，去掉留白，图外点击忽略。以实际图像左上角为原点，把横纵偏移分别除以渲染宽高得到 `norm_x, norm_y`。接收端按本机同页图矩形还原，显示时计入安全区。
- UI 只提交手势来源的可见位置。核心将远端目标附带操作代次交给 UI，UI 完成布局与跳转后用 `onViewportApplied` 回报代次和实际可见位置。执行中只保留最新目标，完成后启动 350 ms 冷却。过期回调、程序滚动及自身确认永不回发。冷却期间真实用户手势保留最后值，期满复核话、模式与权限后再发。连续滚动每 180 ms 最多发一次，停止后补发未送达的最后一个不同值。用可控时钟断言执行中、349 ms、350 ms 及重叠定位的发包数量。

阅读器按章节的插件 ID 在预加载时解析懒页。插件中心、QuickJS 和图片请求复用仓库服务的源设置、CookieJar 与限流器。阅读错误页按仓库和插件 ID 打开源设置或站点，WebView 仅返回状态。
