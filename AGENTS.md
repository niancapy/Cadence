# AGENTS.md

> Cadence 用 Flutter（Dart ≥3.5、<4）、QuickJS 和 Go 1.23 构建支持本地独看、私密双人和好友多人的跨端播放器。

## 环境与验证（改动后必须实跑，红灯不得宣称完成）
- 运行环境：Go 1.23、Flutter stable、Node.js（CI 插件测试用 24，服务端 E2E 和 Flutter 联调用 26），验证用隔离数据，严禁连生产库。
- 在根目录执行 `make verify`。依次在 `server/` 运行 `go mod verify`、`go vet ./...`、`go build ./...`、`go test -race ./...`，在根目录校验协议、样例与插件索引 JSON、Spec v2 索引与清单 Schema、全部插件 JS 语法，用同一组正反例核对 Schema、Go 和 Dart 漫画元数据，运行 Node 视频、漫画、Spec v2 契约测试、Keiyoushi 转换器离线测试与真实服务端 Duo/Party E2E。
- 随后在 `client/` 执行 `flutter pub get`、严格的 `flutter analyze --no-pub`、`flutter test --no-pub`（含回环 Go 服务与 Flutter 漫画联调、转换器产物与 QuickJS 商店联调），最后在根目录执行 `node scripts/rule-index.mjs check`。
- 本机 Windows 跨盘构建 Android 时，使用含 `javac` 的 JDK 21，设置 `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`（见 `LESSONS.md`）。
- 规则变更后依次执行 `node scripts/rule-index.mjs write`、`node scripts/rule-index.mjs check`。
- 增量/定向：在 `server/` 执行 `go test ./internal/hub`，在根目录执行 `node --check plugins-repo/examples/mock_vod_demo.js`。

## 工程克制
- **先质疑前提**：需求导致不成比例复杂度时，先给出更简方案与权衡。
- **复用优于自造**：优先复用仓内已有机制与成熟库，不造平行轮子。
- **化简优于叠补丁**：修边界 bug 需要再套防御层时，退一步简化底层规则。
- **按风险匹配严谨度**：数据、鉴权、并发、外部协议从严；边缘工具从简。

## 硬红线与停下确认
- 先看 `git status`，不覆盖未提交改动；未授权不 push / 合并 / 发布。
- 凭证、token、私钥、敏感数据严禁入库或打进日志。
- 禁止用 `skip`、弱化断言或特判制造通过；如实报告未验证项与既有失败。
- 改动接口、模块边界、数据结构、状态机、兼容性或失败语义时，同提交更新对应文档。
- **遇以下情况先停下问人再动手**：改公开 API/数据 Schema、新增外部依赖、需求存在高代价二义性、连续 2 轮修同一报错未定位根因。

## 工作流
1. 动手前扫 `LESSONS.md`；跨模块大改动先看 `docs/architecture/invariants.md`。
2. 简单方案直接在对话对齐；需落盘或跨窗口交接的方案写到 `docs/plans/YYYY-MM-DD-<topic>.md`（模板见 `docs/plans/TEMPLATE.md`，完成后删除或归档，不误提交临时草稿）。
3. 保持改动聚焦，实跑上方验证命令，交付时给出 Before/After 与实跑输出。
4. 并行实现分支只在交付汇报中附系统性踩坑证据，不直接改 `LESSONS.md`。
   - 高风险或跨模块大改动合入 `main` 前，另起干净上下文按 `REVIEW.md` 独立审阅。
   - 每轮修复或阶段合入收口时，统一执行 `.agents/skills/compound-lessons/SKILL.md`，更新 `LESSONS.md`。不同日期累计 `Seen ≥ 3×` 或发生 P0 事故时，晋升为自动门禁或架构不变量。

## 按需查阅（命中再读，勿全量加载）
- 路径路由：`node scripts/rule-index.mjs for <路径…>`，见 [规则索引](docs/rules/rule-index.md)
- 子系统分工与契约：[设计索引](docs/architecture/subsystems/README.md)
- 近期错题：`LESSONS.md`
- 错题复盘：.agents/skills/compound-lessons/SKILL.md
- 架构不变量：`docs/architecture/invariants.md`
- 测试规范：`docs/rules/test-standards.md`
- 方案/交接模板：`docs/plans/TEMPLATE.md`
- 审阅口径：`REVIEW.md`
