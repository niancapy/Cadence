# Cadence 协作入口

Cadence 基于 DuoSync 演进，用 Flutter、QuickJS 和 Go 支持本地独看、私密双人、好友多人三种影音与阅读模式。

## 改动前

1. 运行 `git status`，保护未提交改动。未经授权不推送、合并或发布。凭证、私钥和敏感数据禁止入库或写入日志。
2. 先读[近期错题](LESSONS.md)与[六条架构红线](docs/architecture/invariants.md)。按路径查[规则索引](docs/rules/rule-index.md)，例如 `node scripts/rule-index.mjs for server/internal/hub/room.go`。
3. 简单方案在对话中对齐。跨窗口交接按[计划模板](docs/plans/TEMPLATE.md)在计划目录用日期和主题命名，完成后归档或删除草稿。

## 四轨分工

- Track A · [server/](server/) 负责 Go 空间存储、双人锁房与续播、多人票据与锁房、Timekeeper 选举和缓冲屏障。
- Track B · [插件宿主](client/lib/core/plugin/)与[插件仓库](plugins-repo/)负责 QuickJS 沙箱、插件管理与缺失插件对齐，见 [SDK 规范](docs/04-PLUGIN_SDK_SPEC.md)。
- Track C · [本地播放器](client/lib/core/player/)与[同步会话](client/lib/core/sync/)负责个人进度、热挂载和双人及多人同步状态机。
- Track D · [功能页面](client/lib/features/)负责三模式首页、邀请升级与各模式 HUD，设计资料归该轨维护。
- 跨轨变更查[子系统索引](docs/architecture/subsystems/README.md)、[同步协议](docs/03-SYNC_PROTOCOL_SPEC.md)与[消息结构](protocol/ws_messages.schema.json)。

## 环境与验证

- Windows amd64 实测 Go 1.27.3、Node.js 26.13.1、Git 2.56.1.windows.2。[服务端](server/go.mod)声明 Go 1.23，[客户端](client/pubspec.yaml)要求 Flutter 和 Dart `>=3.5.0 <4.0.0`。本机 PATH 缺 Flutter、Dart，Python 仅有系统别名。
- 在 `server/` 执行 `go mod verify`、`go vet ./...`、`go build ./...`、`go test ./...`。定向执行 `go test ./internal/hub`。当前两个包均无测试文件。
- 根目录检查 JSON：`node -e "for (const f of process.argv.slice(1)) { JSON.parse(require('fs').readFileSync(f, 'utf8')); console.log(f, 'OK') }" protocol/ws_messages.schema.json plugins-repo/index.json`。
- 根目录检查插件语法：`node --check plugins-repo/examples/mock_vod_demo.js` 和 `node --check plugins-repo/templates/maccms_v10_template.js`。
- 更新规则后在根目录依次执行 `node scripts/rule-index.mjs write` 和 `node scripts/rule-index.mjs check`。

## 工程与交付

- 复杂度过高时先说明简化方案和取舍。复用仓内机制与成熟库，优先修正底层规则。严查数据、鉴权、并发和外部协议，验证只用隔离数据，禁止连接生产库。
- 变更公开 API 或数据结构、新增外部依赖、需求有高代价歧义，或同一报错连续两轮未定位根因时先停下确认。
- 接口、边界、状态机、兼容性和失败语义变化时，同提交更新文档。按[测试规范](docs/rules/test-standards.md)实跑相关检查，禁止跳过、弱化断言或特判。交付说明行为变化、结果与未验证项，失败不得报通过。
- 大改动或高风险变更提交前，另起干净上下文按[审阅标准](REVIEW.md)独立检查。重复问题记入错题，累计三次后固化为规则或自动检查。
