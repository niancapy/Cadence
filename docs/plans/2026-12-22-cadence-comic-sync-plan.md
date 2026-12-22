# Cadence 漫画阅读与共读施工计划（2026-12-22）

> 仅用于需要落盘的大方案或跨窗口/跨 Agent 交接；完成后删除或归档，避免误提交临时草稿。

- **目标与验收标准**：承接[路线图](2026-12-22-cadence-mvp-roadmap.md)的漫画部分。Wave 5 在无中转服、断网环境用已导入样例完成书架、条漫/翻页、预取和重启续读，并用真实 Go 服务验收协议。Wave 6 在 Android 与桌面跨端共读，完成双人锁房与跨天续读、多人领读与头像轨、定位气泡、弱网重连和无损退房。两波均需通过 V1 视频回归，房间数据无图片直链或请求头。
- **当前状态**：规划基线为 `念念/plan-comic-arch` 的 `8f2852c`，起始工作树干净。本批交付[漫画契约](../architecture/subsystems/comic-reader-sync.md)、子系统入口、生成索引和本计划。业务实现待派发，界面稿由并行设计任务交付至 `docs/design/comic-ux.md`。

## 进度

- [x] 核对 V1 的空间事务、视频屏障、插件清单、凭证解码、热切换与 UI 装配路径。
- [x] 对齐双人停稳接管、多人按实际领读者归队、同话自由翻页与全员切话、已绑定房邀请与续读、逐话已读和可选更新时间。
- [ ] 开工前由主人按 [AGENTS.md](../../AGENTS.md) 确认公开 SDK、Schema 和数据兼容方案，包括 `comic=1` 与混合版本入房策略。若需要新增外部依赖，另行确认。
- [ ] Wave 5 同时派发 5A、5B、5C、5D。先冻结消息样例、插件返回值和 UI 回调，B、C 分别先交付可编译的接口提交。C 接 B，D 接 B/C，再由集成者串联四支。
- [ ] Wave 5 集成后跑全量门禁、独立审阅与复盘，通过后从同一基线并行派发 6A、6B、6C、6D。
- [ ] Wave 6 集成后执行双端和多人真机矩阵，提交验收记录，独立审阅、修复回测、复盘并归档本计划。

## 已排除的死路 / 关键发现

- [现有 Schema](../../protocol/ws_messages.schema.json) 对视频强制 `ep_id`，旧 Dart 会直接转换该字段。仅增加 `media_type` 仍会让旧端在 REST、快照或换片时失败。漫画用独立分支，加入前检查能力，重连按连接能力过滤，旧端在线的视频房拒绝换入漫画。新端连旧服缺能力回显时保留单人阅读。
- [Room](../../server/internal/hub/room.go) 对视频装载默认启动 10 秒屏障，`RESYNC_ME` 发送视频控制。漫画须在两处提前分派。双人平等跟随时，另一方主动滚动或翻页停稳可原子接管唯一锚点。多人归队对齐实际 `leader_id`。
- `FREE_READ` 仅允许同话、同一 `media_seq` 内自由翻页。切话统一走 `LOAD_MEDIA`，按 `CO_CONTROL` 或 `HOST_ONLY` 校验，成功后推进 `media_seq` 并同步全员。想留在旧话时先热卸载回单人。
- [仓库服务](../../client/lib/core/plugin/plugin_repository_service.dart) 和运行时固定检查视频，旧端遇到漫画会拒绝整个索引。演示源另列漫画索引，新宿主按类型恢复完整目录并过滤视频入口。只拿到地址不足以验收，须带头请求并解码真实图片。
- [历史教训](../../LESSONS.md)要求保留反代子路径、追踪首个建房请求、同步测试替身和处理导航安全区。[存储](../../server/internal/hub/store.go) 沿用副本、临时文件与原子替换，写失败保留原状态。UI 的书架、当前页、房间模式和权限都从核心读取。

## 下一步与验证命令

下一步由协调者确认上方契约后按下表派发。每个包独立工作树，同一 Track 跨波串行。表中目录表示该子树内与漫画直接相关的文件，路径均相对仓库根。新文件按纯路径标记。每包交付均包含同提交契约文档与针对性测试，执行对应小节的命令及下文公共门禁。

| Track 与执行者 | 两波独占写入边界 | 对外提供 |
| --- | --- | --- |
| A · Codex | `server/internal/hub/`、`server/cmd/cadence-server/`、`protocol/`、`scripts/e2e-server-smoke.mjs`、`docs/architecture/subsystems/sync-server.md` | Schema、固定载荷、Go 服务与真实 REST/WS 证据 |
| B · Codex | `plugins-repo/`、`client/lib/core/plugin/`、`client/test/core/plugin/`、`docs/architecture/subsystems/plugin-sdk.md` | 漫画插件、Dart DTO、按类型搜索和按话解析、离线图夹具 |
| C · Codex | `client/lib/core/comic/`、`client/lib/core/protocol/`、`client/lib/core/sync/`、`client/lib/core/config/app_config.dart`、`client/test/core/` 下的 `comic/`、`protocol/`、`sync/`、`space_credentials_store_test.dart`、`e2e_plugin_sync_wiring_test.dart`、`docs/architecture/subsystems/player-sync-client.md` | 本地阅读、房间与定位真源、Dart 协议、只读快照及动作回调 |
| D · Antigravity UI/UX | `client/lib/features/comic/`、`client/lib/features/home/`、`client/lib/features/plugins/plugin_hub_controller.dart`、`client/lib/main.dart`、`client/test/features/`、`docs/architecture/subsystems/ui-design.md` | 应用注入、插件入口、书架、稳定阅读子树、共读交互及布局验收 |

跨 Track 只读对方提交。B 先给固定两话图样例与类型，C 先给只读状态和回调签名，A 提供 V1/漫画 JSON 样例给 C 对拍。依赖未到时先写固定输入的测试与布局，接线时纳入上游接口提交。D 负责全部 feature 替身，C 负责 core 会话替身，B 负责插件替身。更改签名时先通知调用方，跨目录一起过严格分析。集成者独占 `comic-reader-sync.md`、子系统索引、生成索引、本计划及阶段复盘，统一处理跨模块契约偏差。设计稿仅作输入。

### Wave 5 · 单人闭环与协议服务端

**5A · 空间与漫画信令，依赖已确认协议。** 扩展 `MediaDescriptor`、封闭 Schema 分支和四类漫画信令，接入加入、快照、换话、权限、限频、单播追平与原子续读。先交付固定的无类型视频、显式视频、漫画和拒绝样例，再贯通服务。

- 双人 `CO_CONTROL` + `VIEWPORT_FOLLOW` 下，用固定交错序列验证停稳接管。成功时同一条 `COMIC_SYNC_STATE` 向双方确认新 `leader_id` 与锚点。旧领读者的迟到进度和节流尾值不能抢回，写盘失败保留原领读者与原位置。自由翻页只更新各自位置，切话权独立于领读权。
- 回归用临时目录与固定消息序列。覆盖旧档与非法旧 ID、旧端加入不耗票、混合连接、并发抢第二席、保存失败不广播且可重试、重启还原第 3 页比例 0.42、换回视频清理漫画状态。验证非法比值、URL、冒名、错话、旧连接、过期代次、越权切模式和气泡限频，检查慢连接不阻塞其他人。
- 必跑根目录 `make validate-json`、`go -C server test -race ./internal/hub ./cmd/cadence-server`、`make e2e-smoke`。用 Go/Dart 固定样例核对字段和类型，JSON 解析只覆盖语法。

**5B · 漫画源与宿主，依赖已确认 SDK。** 在 `mock_comic_demo.js`、`comic-index.json` 与 `plugins-repo/test/comic.test.js` 落实离线样例。为清单、QuickJS、仓库添加类型分派、详情和页表解析，交付给 C/D。保留 V1 索引、视频导入默认值和已有视频契约测试。

- `ComicChapter` 增加可选 `updated_at_ms`。两话样例分别提供固定 Unix 毫秒整数和省略字段两种输入，Node 与 Dart 对拍稳定 `chapter_id`、时间值和缺省行为。
- 回归真实脚本的两话顺序、分页、空搜索、未知话报错、逻辑 ID、页码缺口、尺寸、PNG 解码、非法头和错误导出。验证混合目录、同 ID 跨仓隔离、禁用、退订、升级失败保留原版本、旧视频搜索只返回视频。
- 必跑根目录 `node --check plugins-repo/examples/mock_comic_demo.js`、`node --test plugins-repo/test/comic.test.js`、`make test-plugins`。在 `client/` 执行 `flutter pub get`、`flutter test --no-pub test/core/plugin`。

**5C · 本地控制器与协议模型，依赖已确认坐标定义，解析接线等 5B 接口。** 交付 `comic_models.dart`、`local_comic_history_store.dart`、`local_comic_controller.dart`、`comic_image_preloader.dart`，对齐 5A 的 Dart 解码与视频兼容分支。先给 D 阅读快照、动作和定位完成回调。单人路径零 REST、零 WS。

- `LocalComicHistoryStore` 按书持久化 `read_chapter_ids: Set<String>`，旧记录缺字段读为空集。跳读并读完第 2 话后重启，断言仅 `river:2` 已读、第 1 话未读、未读数为 1。重读、预取、目录重排和下架按当前目录与已读 ID 的差集计数。
- 回归独读、同书跨仓、零页、换话竞态、坏档、写盘失败重试、后台保存及重启续读。固定图片和头核对可见页优先、预取去重、同 URL 异头隔离、过期请求失效、旋转后归一化定位。用旧视频消息与漫画样例双向编解码，拒绝缺字段与混搭。
- 必跑 `client/` 下 `flutter pub get`、`flutter analyze --no-pub`、`flutter test --no-pub test/core/comic test/core/protocol test/core/player`。

**5D · 书架与阅读页，依赖同批设计稿，装配等 5B/5C。** 先做响应式布局和交互测试，在首页与插件中心按类型引导搜索、详情、选话、阅读和返回。应用层注入同一仓库和本地控制器，展示核心持有的书架、错误、重试与阅读进度。

- 从核心快照读取书架未读数和逐话已读态，验证跳读后仅已读话置灰、未读数为零时隐藏徽标。`updated_at_ms` 有值时显示更新时间，缺省时省略该行信息。
- 回归断网打开样例、条漫和翻页切换、冷启动续读、旧视频搜索选集、启动恢复完整目录。验证手机窄屏、桌面宽屏、旋转与主题切换。提示位于实际工具栏下方，抽屉用 `SafeArea(top: false)` 和 `cadenceExtraBottomClearance`，模拟 48 dp 三键栏断言底部按钮可点击。
- 必跑 `client/` 下 `flutter pub get`、`flutter analyze --no-pub`、`flutter test --no-pub test/features/comic test/features/home test/features/plugins test/features/playback_wiring_test.dart`。

### Wave 6 · 共读联调与真机验收

**6A · 实服互通，依赖 Wave 5 集成版。** 扩展现有隔离进程冒烟，按 5A 样例执行双人、多人和 V1 混合版本会话。交付脱敏的收件人、序号和重启结果。

- 双人交替接管后核对共享续读点。多人指定非房主领读，归队单播对齐实际领读者。两种控场下分别验证 `FREE_READ` 同话翻页保留代次，越权换话被拒，授权换话后所有在房成员收到新 `media_seq`，旧话进度和气泡失效。
- 回归双方在线时终止服务再启动，原凭证恢复话、页和比例。覆盖多人房主指定领读、领读退后台、自由翻页、单播追平、掉线替换、切回视频后唯一 Timekeeper 与屏障。保留现有视频 Duo、Party 冒烟全部断言。
- 必跑根目录 `make test-server`、`node scripts/e2e-server-smoke.mjs`。

**6B · 双端独立取图，依赖 5B 及 5C 页加载契约。** 用本机回环夹具给相同逻辑话返回不同 URL 与请求头。交付可重放的缺源、失效与恢复样例供 C/D 验收。

- 回归两个独立运行时、未订阅、同 ID 不同源、移除本地脚本、过期后重新解析、错误头被拒、跨源重定向和头部隔离。断言失败时仍可读取其他源及 V1 视频。
- 必跑根目录 `make test-plugins`，在 `client/` 执行 `flutter pub get`、`flutter test --no-pub test/core/plugin`。

**6C · 共读会话与防回环，依赖 5A/5C，取图异常联测接 6B。** 接入 `comic_sync_controller.dart`、现有会话、凭证和反代端点。先向 D 提供订阅、权限、跟随、头像跳转与气泡意图接口，串联首包热升级、换话、暂离归队、退房和恢复。

- 用同一组已绑定双人凭证验证两条入口。阅读器显式邀请在首个 `ROOM_SNAPSHOT` 确认能力与权限后只发一次当前话、页和视口的 `LOAD_MEDIA`。「同看」页一键续读及自动重连按快照恢复 `LastMedia`，发包数为零（仅计 `LOAD_MEDIA`）。
- 双人跟随者主动手势停稳 180 ms 后才发接管进度，携带手势开始时的服务端状态序号。确认后原领读者取消尾值，远端定位不触发接管。全员切话时清理旧话待发进度、接管与气泡，热卸载后停止收发。
- 回归挂载前后同一控制器与图片缓存、首包时刻坐标、旧服降级、旧凭证、失效异步回调、乱序重连、成员轨与共享锚点互不覆盖。用可控时钟断言 180 ms 节流尾值、执行期及 349 ms 零回发、350 ms 后真实手势仅一次、重叠定位延长保护。断言 WS、历史和日志无图址或头。
- 在 `client/` 必跑 `flutter pub get`、`flutter analyze --no-pub`、`flutter test --no-pub test/core/comic test/core/protocol test/core/sync test/core/space_credentials_store_test.dart test/core/e2e_plugin_sync_wiring_test.dart`。

**6D · 共读 UI 与真机，依赖 5D，接线等 6C，验收等 6A–C 集成。** 落地一键升级/退出、双人恢复、同话自由阅读、视口跟随、头像轨、分镜定位和缺源重试。核心确认驱动按钮和提示，D 提供脱敏截图、设备信息与实际收发结果。

- 对照阅读器「邀请一起看」与「同看」页一键续读，分别核对当前页和共享书签。双人停稳接管后双方显示同一领读者。多人归队提示与跳转使用实际 `leader_id`。自由翻页时验证全员同步切话，选择留在旧话则先退回单人并保留原页与缓存。
- 回归操作从 UI 到首个建房请求的 `HOST_ONLY` 和 `CO_CONTROL`。断言升降级前后同一阅读 State、已解码图片与滚动位置，后到拒绝包不会留下假模式。验证缩放留白、旋转后气泡落点及导航栏遮挡。回归首页、视频页和全部 feature 替身。
- 在 `client/` 必跑 `flutter pub get`、`flutter analyze --no-pub`、`flutter test --no-pub test/features`、`flutter build apk --debug`、`flutter devices` 和 `flutter run -d <设备ID> --dart-define=CADENCE_SERVER_URL=<隔离中转服地址>`。Windows 选带 javac 的 JDK 21，跨盘时在当前进程设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'`。

### 真机验收与收口

| 环境与动作 | 通过证据 |
| --- | --- |
| Android 真机与 Windows 桌面先断网独读，恢复网络后从第 2 话索引 3 热升级再退出 | 断网两种模式均能出图。高 2000 的图滚到 800，另一端图高 750 时对应 300。退出保持已显示页，缓存命中无重复请求。 |
| 经 `/cadence` 建双人房，`/cadence/` 重连，换另一前缀查凭证。第三台设备尝试加入。双方在线重启服务，次日重开应用 | REST 走 `/cadence/api/v1/space/create`，WS 走 `/cadence/ws`，凭证按前缀隔离。拒绝第三人，两端从同一已确认坐标续读。记录实际日期，重启模拟与真实跨天分别标明。 |
| 多人 3 人和 10 人，切控场、弱网断连、后台、缺图、缩放发气泡、点击头像、切回视频 | 一名领读者，其他人翻页不抢锚点。气泡同一分镜，归队只追平请求者。视频 HLS 和 MP4 冷启动、暂停、跳转前后有实际画面。记录设备、实机与模拟席位、截图和错误。 |

- 每包遵守[测试规范](../rules/test-standards.md)，固定期望值，选能证明行为的最低层。隔离数据与凭证，记录撤回业务改动时失败的具体断言及恢复后的通过结果。每包汇报 Before/After、命令结果、未验证项和系统性踩坑证据。
- 每包和每波集成后在根目录跑 `make verify`、`git diff --check`，核对 `git status --short` 与独占边界。使用 Go 1.23、Flutter stable、Node 26，插件 CI 另用 Node 24。Dart 接口变动在 `client/` 执行 `rg 'extends SpaceApiClient|implements SpaceApiClient|createSpace\(|extends SyncSessionController|implements PluginRepositoryService' lib test`，检查 `_StubSpaceApiClient` 和 `TestSyncSessionController` 等替身。
- 集成者处理规则元数据变化，依次运行 `node scripts/rule-index.mjs write`、`node scripts/rule-index.mjs check`、`node scripts/rule-index.mjs for client/lib/core/comic/local_comic_controller.dart`。各波合入 main 前另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，P0/P1 修复并复验。每轮修复或阶段合入收口由集成者执行 [compound-lessons](../../.agents/skills/compound-lessons/SKILL.md)，统一维护 [LESSONS.md](../../LESSONS.md)。跨日期 Seen ≥ 3× 或 P0 晋升门禁或不变量。
