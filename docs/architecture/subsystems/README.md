---
title: 子系统设计索引
paths:
  - "server/**"
  - "client/lib/**"
  - "plugins-repo/**"
  - "protocol/**"
  - "docs/design/**"
---

# 子系统设计索引

> **读取时机**：跨模块协作、变更边界或交接接口时

| 子系统 | 职责边界 | 文档 |
| --- | --- | --- |
| A · [同步服务](../../../server/) | 空间、票据、共享续播、选举与屏障。与 C 共同维护[消息契约](../../../protocol/)。 | [同步服务与协议](sync-server.md) |
| B · [插件宿主](../../../client/lib/core/plugin/) | QuickJS 沙箱、[插件仓库](../../../plugins-repo/)、缺源对齐与本地解析。 | [插件 SDK](plugin-sdk.md) |
| B · [统一扩展规范 v2](../../../client/lib/core/plugin/) | Spec v2 清单与索引、`cadence.*` 宿主 SDK、懒安装与 `sha256` 校验、Keiyoushi 转换契约。 | [统一扩展规范 v2](extension-spec-v2.md) |
| C · [本地播放](../../../client/lib/core/player/)与[同步会话](../../../client/lib/core/sync/) | 个人进度、热切换、时钟和追帧。 | [客户端播放与同步](player-sync-client.md) |
| D · [功能页面](../../../client/lib/features/) | 三模式首页、邀请、播放浮层和跨端交互。 | [界面设计](ui-design.md) |
| A–D · 漫画阅读与共读 | 本地书架、按话取图、视口跟随、分镜气泡与双人续读。 | [漫画阅读与同步](comic-reader-sync.md) |

## 规则
- 改动接口、状态机、兼容性或失败语义时同提交更新；纯内部重构不改。
- 只链接源码路径与符号名，不复制易过期的代码细节。
- 进行中跨模块升级方案：[房间体系升级与设置分类拆分施工计划](../../plans/2026-12-23-cadence-rooms-and-settings-plan.md)、[Spec v2 与 Keiyoushi 通用转换器施工计划](../../plans/2026-12-23-extension-spec-v2-and-keiyoushi-converter-plan.md)。

## 文件头示例

新建子系统文档时可用 `applies_to` 或 `paths` 指定路径，两者并存时合并去重。未声明任一字段的架构文档不入索引。保存后运行 `node scripts/rule-index.mjs write` 和 `node scripts/rule-index.mjs check`。

```yaml
---
title: 插件宿主
applies_to: ["client/lib/core/plugin/**"]
paths:
  - "plugins-repo/**"
---
```
