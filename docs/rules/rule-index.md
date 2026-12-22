# 规则索引

> 由 `node scripts/rule-index.mjs write` 生成，勿手改。改动前运行 `node scripts/rule-index.mjs for <路径…>`。

| 规则 | 读取时机 | 适用路径 |
| --- | --- | --- |
| [Cadence 架构不变量](../architecture/invariants.md) | 所有代码改动前，特别是状态归属、模块边界与跨端协议变更。 | `server/**`<br>`client/**`<br>`plugins-repo/**`<br>`protocol/**` |
| [Cadence 子系统索引](../architecture/subsystems/README.md) | 跨轨开发、变更模块边界或交接协议时。 | `server/**`<br>`client/lib/**`<br>`plugins-repo/**`<br>`protocol/**` |
| [Cadence 测试规范](test-standards.md) | 新增或修改测试前。 | `server/**/*_test.go`<br>`client/**/*_test.dart`<br>`plugins-repo/**/*.test.js`<br>`plugins-repo/**/*.spec.js` |
