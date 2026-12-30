# AGENTS.md

> Cadence 用 Flutter（Dart ≥3.5、<4）、QuickJS 和 Go 1.23 构建支持本地独看、私密双人和好友多人的跨端播放器。

## 环境与验证（改动后必须实跑，红灯不得宣称完成）
- 运行环境：Go 1.23、Flutter stable、Node.js（CI 插件测试用 24，服务端 E2E 和 Flutter 联调用 26），验证用隔离数据，严禁连生产库。
- 在根目录执行 `make verify`。依次在 `server/` 运行 `go mod verify`、`go vet ./...`、`go build ./...`、`go test -race ./...`，在根目录校验协议、样例与插件索引 JSON、Spec v2 索引与清单 Schema、全部插件 JS 语法，用同一组正反例核对 Schema、Go 和 Dart 漫画元数据，运行 Node 视频、漫画、Spec v2 契约测试、Keiyoushi、中文漫画源、VOD 转换器离线测试、发布命名与 Android 签名工作流测试与真实服务端 Duo/Party E2E。
- 随后在 `client/` 执行 `flutter pub get`、严格的 `flutter analyze --no-pub`、`flutter test --no-pub`（含回环 Go 服务与 Flutter 漫画联调、转换器产物与 QuickJS 商店联调），最后在根目录执行 `node scripts/rule-index.mjs check`。
- 本机 Windows 跨盘构建 Android 时，使用含 `javac` 的 JDK 21，设置 `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`（见 `LESSONS.md`）。
- 规则变更后依次执行 `node scripts/rule-index.mjs write`、`node scripts/rule-index.mjs check`。
- 增量/定向：在 `server/` 执行 `go test ./internal/hub`，在根目录执行 `node --check plugins-repo/examples/mock_vod_demo.js`。

## 约束金字塔（优先级从高到低）
1. **0-Token 硬检查**。优先用类型、lint、脚本或回归测试拦住可机械判定的错误。
2. **核心规范**。本文件与 `docs/architecture/invariants.md` 保留项目目标、量化护栏及机器无法判定的架构决策。
3. **临时错题**。`LESSONS.md` 暂存反复出现的根因。不同日期累计 `Seen ≥ 3×` 或发生 P0，优先下沉为硬检查，验证后立即删除原文字。

## 工程克制
- **实证优先**。陌生 API、新依赖或大改动先核对官方文档、仓内源码或最小实验，禁止凭记忆猜测。
- **注释解释原因（Why）**。仅简述外部约束或历史坑，删除复述代码行为（What）的注释。
- **先质疑前提**：需求导致不成比例复杂度时，先给出更简方案与权衡。
- **复用优于自造**：优先复用仓内已有机制与成熟库，不造平行轮子。
- **化简优于叠补丁**：修边界 bug 需要再套防御层时，退一步简化底层规则。
- **按风险匹配严谨度**：数据、鉴权、并发、外部协议从严；边缘工具从简。

## 硬红线与停下确认
- 先看 `git status`，不覆盖未提交改动。未授权不 push / 合并 / 发布。删库、改权限或破坏性迁移前先确认。
- 凭证、token、私钥、敏感数据严禁入库或打进日志。
- 禁止用 `skip`、弱化断言或特判制造通过；如实报告未验证项与既有失败。
- 改动接口、模块边界、数据结构、状态机、兼容性或失败语义时，同提交更新对应文档。
- **遇以下情况先停下问人再动手**：改公开 API/数据 Schema、新增外部依赖、需求存在高代价二义性、连续 2 轮修同一报错未定位根因。

## 工作流
1. 动手前扫 `LESSONS.md`；跨模块大改动先看 `docs/architecture/invariants.md`。
2. 简单方案直接在对话对齐；需落盘或跨窗口交接的方案写到 `docs/plans/YYYY-MM-DD-<topic>.md`（模板见 `docs/plans/TEMPLATE.md`，完成后删除或归档，不误提交临时草稿）。
3. 保持改动聚焦，实跑上方验证命令，交付时给出 Before/After 与实跑输出。
4. 主控先核对证据、裁决方案并划分文件范围。常规开发分支和实现 Worker 对 `AGENTS.md`、`docs/architecture/invariants.md`、`LESSONS.md` 只读，候选错题及证据随方案回执或汇报交付。
5. 高风险或跨模块改动合入 `main` 前，另起干净上下文按 `REVIEW.md` 独立审阅 P0/P1 与 AI Slop。
6. 每轮修复或阶段合入收口时，由主控统一执行 `.agents/skills/compound-lessons/SKILL.md`，更新错题与验证命令。

## 按需查阅（命中再读，勿全量加载）
- 路径路由：`node scripts/rule-index.mjs for <路径…>`，见 [规则索引](docs/rules/INDEX.json)
- 子系统分工与契约：[设计索引](docs/architecture/subsystems/README.md)
- 近期错题：`LESSONS.md`
- Orca 多 Worker 协作：`docs/rules/orca-orchestration.md`
- 周期维护、构建变慢、测试不稳或性能排查时，按需执行 `.agents/skills/repo-hygiene/SKILL.md` 的单一子模式。
- 架构不变量：`docs/architecture/invariants.md`
- 测试规范：`docs/rules/test-standards.md`
- 方案/交接模板：`docs/plans/TEMPLATE.md`
- 审阅口径：`REVIEW.md`
