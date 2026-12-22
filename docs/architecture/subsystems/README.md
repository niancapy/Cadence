# Cadence 子系统索引

> **读取时机**：跨轨开发、变更模块边界或交接协议时。
> **适用路径**：`server/**`、`client/lib/**`、`plugins-repo/**`、`protocol/**`

| 分工与入口 | 职责边界 | 关联规范 |
| --- | --- | --- |
| Track A · [server/](../../../server/) | Go 状态中转服。`SpaceStore` 负责私密双人永久锁房与共享续播落盘、多人票据与锁房。`Room` 负责 Timekeeper 选举与智能缓冲屏障。 | [同步协议](../../03-SYNC_PROTOCOL_SPEC.md) |
| Track B · [client/lib/core/plugin/](../../../client/lib/core/plugin/) 与 [plugins-repo/](../../../plugins-repo/) | `quickjs_engine` 沙箱宿主 SDK、插件仓库管理、共看时缺失插件自动对齐。各设备独立解析媒体并传递请求头。 | [插件 SDK](../../04-PLUGIN_SDK_SPEC.md) |
| Track C · [client/lib/core/player/](../../../client/lib/core/player/) 与 [client/lib/core/sync/](../../../client/lib/core/sync/) | `LocalPlayerController` 负责单机播放与本地历史，`SyncSessionController` 负责热挂载、热卸载和双人及多人同步状态机。 | [架构红线](../invariants.md)、[同步协议](../../03-SYNC_PROTOCOL_SPEC.md) |
| Track D · [client/lib/features/](../../../client/lib/features/) | 三模式首页 Hub、单人极简 HUD、「拉人同看」热升级弹窗、双人亲密戳一戳 HUD、多人头像簇与署名轻弹幕 HUD。设计文档由该轨维护，约定目录为 docs/design/，随设计任务交付。 | [项目计划](../../01-PROJECT_PLAN.md) |
| A 与 C 共同维护 · [protocol/](../../../protocol/) | [WebSocket 消息结构](../../../protocol/ws_messages.schema.json)与 [Go 类型](../../../server/internal/hub/types.go)、[Dart 模型](../../../client/lib/core/protocol/ws_models.dart)保持一致。涉及媒体坐标时与 B 核对，涉及交互状态时与 D 核对。 | [同步协议](../../03-SYNC_PROTOCOL_SPEC.md) |

接口、状态机、兼容性或失败语义变化时，同提交更新对应规范。索引只记录职责、源码入口与符号，纯内部重构无需更新。
