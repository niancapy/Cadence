# AGENTS.md
<!-- keel-template: v2.0 -->

Cadence 跨端播放器支持本地独看、私密双人和好友多人。

## 环境与验证（改后必跑，失败不得称完成）
- Go 1.23、Flutter stable（Dart ≥3.5、<4）、QuickJS、Node.js（CI 插件 24，服务端 E2E 与 Flutter 联调 26）。隔离数据，禁连生产库。
- 根目录 `make verify` 依次执行：`server/` `go mod verify`、`go vet ./...`、`go build ./...`、`go test -race ./...`，插件、协议及 E2E 见测试规范。
- `client/` `flutter pub get`、严格的 `flutter analyze --no-pub`、`flutter test --no-pub`，最后检查规则索引。
- Windows 跨盘构建 Android 用含 `javac` 的 JDK 21，设置 `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`。
- 规则改后依次跑 `node scripts/rule-index.mjs write`、`node scripts/rule-index.mjs check`。
- 定向：`server/` `go test ./internal/hub`，根目录 `node --check plugins-repo/examples/mock_vod_demo.js`。

## 约束优先级
1. 类型、lint、静态脚本优先，其次回归测试。
2. 本文件与架构不变量保留目标、量化护栏与无法机检的架构决策。
3. `LESSONS.md` 暂存重复根因，不同日期累计 `Seen ≥ 3×` 或 P0 优先下沉，验证后移出活跃池。

- 陌生 API、新依赖或大改动先查官方文档、仓内源码或做最小实验。注释只解释外部约束和历史坑。
- 过度复杂先给简案与权衡。复用现有机制和成熟库，简化底层规则，勿叠补丁。数据、鉴权、并发、外部协议从严，边缘工具从简。

## 红线
- 先看 `git status`，不覆盖未提交改动。未授权不 push / 合并 / 发布。删库、改权限或破坏性迁移前先确认。
- 凭证、token、私钥、敏感数据严禁入库或打进日志。
- 禁止用 `skip`、弱化断言或特判制造通过；如实报告未验证项与既有失败。
- 改动接口、模块边界、数据结构、状态机、兼容性或失败语义时，同提交更新对应文档。
- **先停下确认**：改公开 API/数据 Schema、新增外部依赖、高代价歧义、连续 2 轮修同一报错未定位根因。

## 工作流
1. 先扫错题本，跨模块大改先读 `docs/architecture/invariants.md`。
2. 简案在对话对齐。落盘或交接按 `docs/plans/TEMPLATE.md` 写 `docs/plans/YYYY-MM-DD-<topic>.md`，完成后删除或归档，勿提交草稿。
3. 主控核实证据、裁决并划定文件范围。常规分支及实现 Worker 对本文件、架构不变量和错题本只读。交付附 Before/After、实跑输出与候选错题证据。
4. T2–T4、高风险或跨模块改动合入 `main` 前，另起干净只读会话按 `REVIEW.md` 独立审阅 P0/P1 与 AI Slop。

## 按需查阅
- 接单首句判级：`.agents/skills/task-dispatch/SKILL.md`
- 每轮修复或阶段合入收口，主控更新错题与验证命令：`.agents/skills/compound-lessons/SKILL.md`
- 周期维护、慢构建、测试不稳或性能排查选一个子模式：`.agents/skills/repo-hygiene/SKILL.md`
- [规则索引](docs/rules/INDEX.json)：`node scripts/rule-index.mjs for <路径…>` 或 `node scripts/rule-index.mjs for --diff`
- [子系统与契约](docs/architecture/subsystems/README.md) · [Orca 协作](docs/rules/orca-orchestration.md) · [测试规范](docs/rules/test-standards.md)
