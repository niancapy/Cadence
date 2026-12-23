# 规则索引

> 由 `node scripts/rule-index.mjs write` 生成，勿手改。改动前运行 `node scripts/rule-index.mjs for <路径…>`。

| 规则 | 读取时机 | 适用路径 |
| --- | --- | --- |
| [架构不变量](../architecture/invariants.md) | 修改模块依赖边界、核心状态真源、高风险模块或跨模块重构前 | `server/**`<br>`client/**`<br>`plugins-repo/**`<br>`protocol/**` |
| [开源参考与选型](../architecture/oss-references.md) | 评估播放器、插件宿主、空间模型或互动方案时 | 按主题 |
| [漫画阅读与同步](../architecture/subsystems/comic-reader-sync.md) | 修改漫画插件、书架、阅读定位、共读信令或双人续读前 | `client/lib/core/comic/**`<br>`client/lib/features/comic/**`<br>`client/lib/core/plugin/**`<br>`client/lib/core/sync/**`<br>`client/lib/core/protocol/**`<br>`client/lib/features/home/**`<br>`client/test/core/comic/**`<br>`client/test/features/comic/**`<br>`plugins-repo/**`<br>`plugins/**`<br>`protocol/**`<br>`shared/protocol/**`<br>`client/lib/main.dart`<br>`client/test/e2e_comic_sync_wiring_test.dart`<br>`server/internal/hub/**`<br>`server/cmd/cadence-server/**` |
| [统一扩展规范（Extension Spec v2）](../architecture/subsystems/extension-spec-v2.md) | 修改 Spec v2 插件清单/索引、QuickJS `cadence.*` 宿主 SDK、按需懒安装仓库服务或 Keiyoushi 批量转换器前 | `client/lib/core/plugin/**`<br>`client/lib/features/plugins/**`<br>`plugins/**`<br>`plugins-repo/**`<br>`tools/keiyoushi-converter/**`<br>`shared/protocol/**` |
| [客户端播放与同步](../architecture/subsystems/player-sync-client.md) | 修改播放器生命周期、会话切换、对时或进度校正时 | `client/lib/core/player/**`<br>`client/lib/core/sync/**` |
| [QuickJS 插件 SDK](../architecture/subsystems/plugin-sdk.md) | 更改插件导出、宿主能力、仓库订阅或媒体坐标时 | `client/lib/core/plugin/**`<br>`plugins-repo/**` |
| [子系统设计索引](../architecture/subsystems/README.md) | 跨模块协作、变更边界或交接接口时 | `server/**`<br>`client/lib/**`<br>`plugins-repo/**`<br>`protocol/**`<br>`docs/design/**` |
| [同步服务与协议](../architecture/subsystems/sync-server.md) | 修改空间、票据、权限、同步信令或缓冲屏障前 | `server/**`<br>`protocol/**` |
| [界面设计与交互](../architecture/subsystems/ui-design.md) | 调整首页、三模式播放浮层、邀请流程或跨端布局时 | `client/lib/features/**`<br>`docs/design/**` |
| [测试规范](test-standards.md) | 新增或修改测试、验证插件或协议前 | `**/*_test.go`<br>`client/test/**/*_test.dart`<br>`plugins-repo/**/*.js`<br>`plugins-repo/index.json`<br>`protocol/**` |
