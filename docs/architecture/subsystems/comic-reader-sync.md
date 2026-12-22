# 漫画阅读与同步

> **读取时机**：修改漫画插件、书架、阅读定位、共读信令或双人续读前
> **适用路径**：`client/lib/core/comic/**, client/lib/features/comic/**, client/lib/core/plugin/**, client/lib/core/sync/**, client/lib/core/protocol/**, client/lib/features/home/**, client/test/core/comic/**, client/test/features/comic/**, plugins-repo/**, protocol/**, server/internal/hub/**, server/cmd/cadence-server/**`

Wave 5–6 拟议契约，实施顺序见[施工计划](../../plans/2026-12-22-cadence-comic-sync-plan.md)。现行行为见[架构不变量](../invariants.md)、[同步服务](sync-server.md)、[插件 SDK](plugin-sdk.md)和[客户端播放与同步](player-sync-client.md)。下文的字段和模块均待实现，界面稿见同批交付的 `docs/design/comic-ux.md`。

## 六条红线在阅读链路中的落点

1. **Local-First**。书架、搜索已装源、条漫、翻页、预加载和个人续读均可在无账号、无中转服地址、无空间的状态下完成。在线源仅由本机访问，离线夹具可断网通读。进入共读只挂会话，退出只卸会话。阅读页 State、滚动或翻页控制器、已解码页和预加载缓存跨升降级保持同一实例。
2. **空间隔离**。`DUO_PRIVATE` 固定两席，第二人绑定、永久锁房和销票沿用 [JoinByCode](../../../server/internal/hub/store.go) 事务。跨天用原设备凭证一键回到共享话、页和页内位置。`PARTY_ROOM` 沿用有效期内复用票据、房主锁房和现有席位限制，创建时即按首个 REST 请求的 `control_mode` 控场。
3. **控制流与图片流分离**。每端按逻辑坐标独立解析同一话。中转服只交换房间状态与坐标，不取图。图片、封面、网页地址、签名参数、请求头与脚本均禁止进入房间消息、阅读记录和日志。
4. **单向跟随与防回环**。每房至多一个领读源。只采集本机用户手势，连续上报取 180 ms（允许 150～200 ms），远端定位执行期间及最后一次完成后 350 ms 抑制回发。
5. **就绪与追平按媒体隔离**。视频沿用唯一 Timekeeper、屏障、定时起播和迟到单播。漫画以页为单位独立加载，单端慢图、后台、暂离或缺源均不阻塞他人。追平只向请求者发最新坐标。
6. **本机解析与原始请求头**。同页预取、展示、重试走同一加载器，逐页透传校验后的 `headers`，包括 `Referer`、`User-Agent`。预取成功、布局变化和远端动画均不产生用户进度事件。

## 漫画插件与本地图片

[PluginManifest](../../../client/lib/core/plugin/plugin_models.dart) 的类型注释已包含漫画，但仓库索引解析、本地导入和 [QuickJS](../../../client/lib/core/plugin/js_plugin_runtime.dart) 导出检查目前固定为视频。按登记的 `manifest.type` 分派，脚本与清单的 `id/name/version/type` 必须一致。显式 `"comic"` 开启下表，`"video"` 延续原 `getDetail` 和 `getPlayUrl`。旧本地导入默认视频。未知类型、类型偷换或缺导出在替换缓存前失败。

| globalThis 异步导出 | 返回值和校验 |
| --- | --- |
| `search(keyword, page)` | 页码从 1 起，默认 1。返回 `[{ mediaId, title, cover, remark }]`，复用 `MediaSearchItem`。空结果为 `[]`，保留命中的仓库与插件。 |
| `getDetail(comicId)` | `{ title, cover, desc, chapters: [{ chapter_id, title, index }] }`。参数为搜索命中的 `mediaId`。话序从 0 起、连续且唯一。稳定的 `chapter_id` 在插件内唯一，能单独定位一本书的一话，禁止使用网页或图片 URL。 |
| `getChapterPages(chapterId)` | `{ pages: [{ index, url, headers, width?, height? }] }`。非空，按 0 起连续整数排序，一项对应一张原图。可选宽高为正整数，缺失时以解码尺寸布局。未知话、缺页、重复序号或非法数据显式失败。 |

- B 在 [PluginRepositoryService](../../../client/lib/core/plugin/plugin_repository_service.dart) 按类型过滤搜索与解析。保留视频方法签名，新增漫画详情和取页入口，使用 `ensureInstalled`、运行时类型核对及 `finally` 释放。订阅、升级、撤权与本地导入沿用同源 HTTPS、按仓库和 ID 隔离存储、按 ID 启停规则。收到 `repo_url` 仅查本机授权，缺订阅提示显式订阅，`local://custom` 缺脚本提示本机导入。禁用、撤订或移除后禁止命中旧缓存绕过授权。
- 新宿主可读混合索引。旧宿主逐条调用 `PluginManifest.video`，混入一项漫画会导致整份订阅刷新失败。保留现有 [V1 索引](../../../plugins-repo/index.json) 供旧端使用，漫画演示源单列 `plugins-repo/comic-index.json`，新端显式订阅或本地导入。视频选片与启动目录恢复均只向视频入口提供视频项。
- 常规图址经 `pluginHttpUri` 校验，头部经 `pluginHeaders` 检查名称、字符串值和换行。禁止向跨源重定向转发私有头。缓存按授权来源、版本、话、页及请求身份隔离，相同 URL 配不同头不得串图。页表、图址和头只驻本机内存。过期时重取本话页表，仍失败显示该页重试，保留已读位置。
- 离线源 `plugins-repo/examples/mock_comic_demo.js` 使用自有 PNG 小图，书 `river` 包含 `river:1`（2 页）和 `river:2`（4 页）。演示脚本内嵌图片，演示页的 `url` 仅允许有限长的 `data:image/png;base64,` 和空头，在本机校验字节上限及解码尺寸后走内存图。此分支限漫画演示源，禁止任意文件路径。另用回环 HTTP 图夹具要求逐页不同的请求头，验证预取与展示实际读到正确图。
- Node 用真实脚本对照固定的清单、分页结果、话 ID、页序、PNG 尺寸及非法话错误。Flutter 用真实 QuickJS 校验错误类型、越权、撤订竞态、坏页和头，并断言实际解码与缓存命中。保留原视频样例及其完整清单断言。

## V1 协议兼容边界

[Schema](../../../protocol/ws_messages.schema.json) 当前对 `LOAD_MEDIA` 要求 `ep_id` 且关闭额外字段。[Go](../../../server/internal/hub/types.go) 的 `hasLogicalIDs`、[Dart](../../../client/lib/core/protocol/ws_models.dart) 的 `SharedMediaDescriptor.fromJson`、REST 加入、凭证预览和首包均按视频解码。先在每个入口分派类型，再进原视频解析器。保留现有封套 `type, space_id, sender_id, seq, server_ts, payload` 和消息名。

### 能力与降级

| 场景 | 约定 |
| --- | --- |
| 新端连接 | 加入请求和 WS 握手各带可选查询参数 `comic=1`。新服务端仅对声明者在 `ROOM_SNAPSHOT` 回显 `comic: true`。每次重连重新确认。旧服务端忽略查询参数，缺回显时禁发漫画信令，热升级失败保留本地阅读，视频照常工作。 |
| 旧端加入正在读漫画的空间 | REST 在加入写锁内、占席销票前检查能力，缺失返回 HTTP 400 并提示升级。已绑定旧端用原凭证重连时，发送省略 `media`、位置 0、暂停且无缓冲的 V1 快照和 `ERROR` 提示。该连接只收基础房间消息，屏蔽漫画信令，禁止干预共读，切回视频后恢复视频流程。 |
| 旧端在线的视频房发起漫画 | 在 [Room](../../../server/internal/hub/room.go) 锁内检查当前连接能力，有旧端则拒绝换入漫画，单播 `ERROR`，保留视频及屏障。握手与换片竞争按同一把锁串行。漫画房后到的旧端按上行隔离。 |
| 旧端接收视频 | 省略 `media_type` 和所有漫画字段，保持原 REST、快照、广播、落盘和插件格式。新端发视频也优先省略类型，兼容旧 Schema。显式 `"video"` 在新服接收后按 V1 输出。 |

新客户端读写 [SavedSpace](../../../client/lib/core/sync/space_credentials_store.dart) 时保留旧 `lastMedia` 的视频形状，漫画预览另用可选 `lastComic`，二者互斥，切换时清理旧预览。空房清除两者。远端 `last_media` 仅供预览，真正定位以首包为准。REST、WS、凭证共用 `AppConfig.normalizeServerBaseUrl`，保留反代前缀并合并查询参数，禁止记录完整握手地址。

### LOAD_MEDIA 与增量消息

用互斥的两个封闭分支描述 `LOAD_MEDIA.payload`。缺 `media_type` 默认为 `"video"`，沿用全部 V1 字段与校验。`"comic"` 要求 `plugin_id, repo_url, media_id, chapter_id`，可选 `page_index` 和 `viewport_ratio` 各默认 0，`title, chapter_title` 仅展示。拒绝未知类型、显式 null、混搭视频字段及额外属性。漫画分支在 Go 按分支编码，避免把零值 `ep_id, line_index, start_position_ms` 串入漫画。示例为完整漫画载荷。

```json
{
  "media_type": "comic", "plugin_id": "mock_comic_demo", "repo_url": "local://custom",
  "media_id": "river", "chapter_id": "river:2", "page_index": 3,
  "viewport_ratio": 0.42, "title": "沿河", "chapter_title": "渡口"
}
```

漫画的三个 ID 必须是非空逻辑键，拒绝 URL、路径、数据 URI 和媒体文件名。仓库仅允许 HTTPS 索引或 `local://custom`，禁止内嵌凭证。标题与气泡按纯文本处理，拒绝借展示字段传直链。页码为非负整数，比例为有限数且在闭区间 [0, 1]。服务端校验形状、权限和当前话，实际页数只有本机解析后可知，越界提示源版本或页表不一致并暂离，禁止静默跳页。

每次成功换书、换话或重新加载都以该次服务端 `LOAD_MEDIA.seq` 作为 `media_seq`。从磁盘恢复时用新房间初始序号。以下四种消息均带 `media_seq`，用来拒绝上一话或同 ID 重载前的迟到包。表中 `position` 表示 `{chapter_id, page_index, viewport_ratio}` 三个必填字段。

| 消息与方向 | payload 除 media_seq 外的字段 | 处理与接收者 |
| --- | --- | --- |
| `COMIC_PROGRESS` 端 → 房 | 平铺 `position` 三字段 | 活跃成员仅更新自己。本话才能上报，换话须走 `LOAD_MEDIA`。每连接按 150 ms 最小间隔限频，合并保留尾值。只有领读者更新共享锚点。 |
| `COMIC_SYNC_STATE` 房 → 端 | `{ mode, leader_id, anchor: position, members: [{ device_id, ...position }] }` | 进度变更时向所有漫画端广播变更成员和当前锚点，含发送端确认。按成员 ID 更新头像轨，成员离开按 roster 移除。首包 `ROOM_SNAPSHOT.comic_state` 带同形完整集合。 |
| `COMIC_FOLLOW_MODE` 双向 | `{ mode, leader_id }` | 模式限 `VIEWPORT_FOLLOW` 或 `FREE_READ`。服务端校验操作者与目标，向全体漫画端确认，再发含新锚点的状态。切换及换领读者均以确认生效。 |
| `COMIC_PIN_BUBBLE` 双向 | 上行 `{ chapter_id, page_index, norm_x, norm_y, text }`，下行追加 `sender_id, sender_name` | 限本话。两轴为 [0, 1] 有限数，去首尾空白后 1～120 个 Unicode 码点，每连接每秒最多 3 条。身份与昵称由认证连接填充，拒收伪造。广播给含发送者的漫画端，仅按确认显示一次，离页隐藏、换话清除，不入盘。 |

- 服务端先校验现存连接、封套空间与身份、能力、当前媒体、`media_seq` 和活跃状态。客户端不能发送 `COMIC_SYNC_STATE`。拒绝非法请求时只向操作者发 `ERROR`，不推进共享状态。沿用房间锁内提交与非阻塞发送，漫画事件每次广播递增房间 `seq`。客户端在新快照重置序号，只对漫画增量去重，保留可同序的 roster 和完整追平响应。
- 成功广播漫画 `LOAD_MEDIA` 后紧跟一条 `COMIC_SYNC_STATE`，清空上一话的成员轨，以本次装载位置初始化锚点。首包或 `RESYNC_ME` 直接单播完整 `ROOM_SNAPSHOT`，同时给出媒体、`comic_state` 和 roster。慢连接检测到缺少对应装载事件时主动请求追平。异步取图期间仅缓存当前代次最新锚点，首帧定位完成才允许上报。
- 双人默认 `VIEWPORT_FOLLOW`，首个换入漫画的人领读，任一方可显式接棒。多人默认 `FREE_READ`，房主领读，只有房主可切模式或指定在线领读者。换话仍受 `canControlTimelineLocked` 约束，指定领读权只影响页内进度与翻页，`HOST_ONLY` 下换话仍归房主。双人领读者离线、后台或暂离时由在线同伴接棒，多人回到活跃房主，无人可接棒则 `leader_id` 为空并冻结锚点，恢复活跃时重选。先同步已有锚点，避免切换时旧页反向覆盖。
- `VIEWPORT_FOLLOW` 只有跟随者应用锚点，领读者忽略自己的回声。跟随者主动翻页先暂离，归队请求 `RESYNC_ME`。`FREE_READ` 在同话独立翻页，轨道显示各成员实际位置，点击头像只在本机跳转。领读者仍提供共享续读点，个人进度留在各自书架。换话、入房和显式追平时才应用共享位置。
- 漫画装载成功后取消视频屏障定时器、就绪集合和播放锚点，清理视频缓冲态，漫画由 `ONLINE` 成员参与。忽略迟到的视频就绪、起播、播放控制和时钟进度。切回视频时先清漫画代次、限频尾包、成员位置与气泡，再按原屏障执行。心跳、成员状态、房门及凭证复用原会话。

## 共享续读与失败语义

[SpaceStore](../../../server/internal/hub/store.go) 继续使用 `spaces.json` 的 `Space.LastMedia`（JSON `last_media`）。漫画直接内嵌上述完整漫画载荷，页与比例即共享进度，`LastPosMs` 固定 0。视频沿用 `LastMedia + LastPosMs`。一空间只有一个最近媒体。旧档缺类型直接读视频，沿用 `Space.snapshot()` 对非法旧坐标的过滤，保留成员与锁态，无需批量迁移。新结构的兼容方向为新服务读取旧档，旧二进制回滚须使用升级前备份。

换话和领读进度沿用 `SaveWatchProgress` 的副本提交路径。只对变化的共享坐标写盘，跟随者位置、模式、气泡和领读者身份只驻房间内存。每次提交在锁内构造副本，沿用 `saveLocked` 临时文件写入和原子替换，成功再更新 Room、推进序号和广播。失败保留上次成功的内存与文件，向操作者返回 `ERROR` 并单播权威位置，个人阅读仍可继续。末人离开时清理会话态，写盘失败留脱敏诊断。重启或空房重入按房型重设模式，从最后一次确认的位置恢复，未发出的节流尾值仅在个人历史可见。

## 客户端真源与 UI 回调

[应用装配](../../../client/lib/main.dart) 复用同一组仓库、空间 API、凭证存储和 [SyncSessionController](../../../client/lib/core/sync/sync_session_controller.dart)。新增下列文件位于 `client/lib/core/comic/`。依赖方向为页面调用核心、核心调用插件与存储，单人控制器独立于 WS。

| 文件 | 唯一职责与接口 |
| --- | --- |
| `comic_models.dart` | 定义不可变的书键、阅读坐标与视图快照。书键为 `(repo_url, plugin_id, media_id)`，话键再加 `chapter_id`。插件 DTO 归 B，线协议 DTO 归 C 的 `core/protocol/`。 |
| `local_comic_history_store.dart` | 用独立的 SharedPreferences 键保存书架、条漫或翻页偏好、每书最后坐标及展示标题。串行提交一份完整快照，写入成功再标记已保存。滚动停止、翻页、换话前、后台和退出时保存。失败提示重试并保留上次成功值，损坏记录保留原文待显式重置。 |
| `local_comic_controller.dart` | 唯一持有当前书、话、已解析页、实际可见位置、阅读布局和错误。提供只读快照与变更通知，接受 `openChapter`、`onUserViewport`、`retryPage`。异步结果按话键和请求代次提交，失败保留原可读页。 |
| `comic_image_preloader.dart` | 复用本机图片缓存与同页在途请求，优先可见页，再预取前后各一页。离窗释放预取引用，换话废弃过期结果。按实际解码尺寸限制内存，模式切换不清缓存。 |
| `comic_sync_controller.dart` | 由会话持有，维护漫画房间锚点、领读者、跟随模式、成员轨与短暂气泡。接受 `requestFollowMode`、`jumpToMember`、`sendPin` 意图，消费确认包并向本地控制器下发带代次的定位请求。 |
| `core/sync/sync_session_controller.dart` | 沿用唯一连接、身份、`SessionMode`、成员、权限、生命周期和重连。分派快照与 `LOAD_MEDIA`，漫画期间停用视频钩子和定时进度。只有会话发包，页面不保存第二份房态或直连 WS。 |

### 热升级、退房和恢复

1. 独读打开书时查个人历史并复核插件授权。读者选择共读后，创建空间并挂载现有会话。收到首个支持漫画的快照且具有权限时，读取**此刻**的本地坐标一次性发 `LOAD_MEDIA`。加入已有房或自动重连按服务端快照恢复，禁止用个人历史反向覆盖。建房或能力确认失败时回到原阅读页并提示。
2. 同书同话且授权有效时直接复用页表、可见图和阅读页。普通加入换话先解析再定位，失败发 `PEER_STATUS: DETACHED`，提示订阅、导入或重试。重试请求最新快照。双人续读走 `loadLatestDuo` 和 `reconnectLatestDuo`，使用已保存的原设备身份。新快照、换话及退房使旧的解析、布局回调与节流尾包失效。
3. 退出通过 `detachToSoloMode` 解除订阅、计时器、跟随和连接，个人历史取实际可见位置。继续复用原阅读子树和内存缓存，只有真正关闭阅读器才释放阅读资源。UI 将工具条、通知和头像轨叠在稳定阅读子树上，模式、主题与方向变化均不更换其 key。

### 屏幕坐标与防回环

- 条漫取可见内容区上沿与当前图片的交点。间隙内取下一页顶部。以本机渲染图矩形计算 `viewport_ratio = clamp((viewportTop - imageTop) / imageHeight, 0, 1)`。接收端先定位页，再以本机图高还原 `pageTop + ratio × imageHeight`，最后限制在实际可滚范围。例：高 2000 的图读到 800，另一端图高 750 时定位到页内 300。整页翻页上报该页和 0，接收时保留逻辑比例供切回条漫恢复。旋转、缩放及尺寸补齐按同一锚点重新布局。
- 分镜点击先逆变换缩放和平移，去掉留白，图外点击忽略。以实际图像左上角为原点，把横纵偏移分别除以渲染宽高得到 `norm_x, norm_y`。接收端按本机同页图矩形还原，显示时计入安全区。
- UI 只提交手势来源的可见位置。核心将远端目标附带操作代次交给 UI，UI 完成布局与跳转后用 `onViewportApplied` 回报代次和实际可见位置。执行中只保留最新目标，完成后启动 350 ms 冷却。过期回调、程序滚动及自身确认永不回发。冷却期间真实用户手势保留最后值，期满复核话、模式与权限后再发。连续滚动每 180 ms 最多发一次，停止后补发未送达的最后一个不同值。用可控时钟断言执行中、349 ms、350 ms 及重叠定位的发包数量。
