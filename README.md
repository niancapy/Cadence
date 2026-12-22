# Cadence

Cadence 是本地优先的跨端播放器。Flutter 客户端负责播放，QuickJS 插件在各设备解析媒体，Go 服务端只管理空间与同步信令。当前处于视频 MVP 阶段，音频、阅读和语音见[路线图](docs/plans/2026-12-22-cadence-mvp-roadmap.md)。

## 三种观看模式

| 模式 | 能力 |
| --- | --- |
| 本地独看 | 无需账号或同步服务，进度保存在本机。播放中可以邀请他人共看。 |
| 私密双人 | 两台设备配对后永久锁房，共享剧集和续播位置，双方都能控制播放。 |
| 好友多人 | 有效期内复用邀请码，房主可锁房或切换控场。后台与暂离成员免等，归队时追平进度。 |

## 仓库结构

| 目录 | 内容 |
| --- | --- |
| [client/](client/) | `cadence_client`，播放器、插件宿主、同步会话与页面 |
| [server/](server/) | `cadence-server`，含[启动入口](server/cmd/cadence-server/)与[部署配置](server/deploy/) |
| [protocol/](protocol/) | [WebSocket 消息结构](protocol/ws_messages.schema.json) |
| [plugins-repo/](plugins-repo/) | [插件索引](plugins-repo/index.json)、示例与模板 |
| [docs/](docs/) · [scripts/](scripts/) | 架构、设计、计划、工程规则与索引生成脚本 |

## 开发与验证

使用 Go 1.23、Flutter stable（Dart `>=3.5.0 <4.0.0`）和 Node.js（CI 使用 24）。以下各组命令从仓库根目录开始。

**服务端**使用独立数据目录。[systemd 服务](server/deploy/cadence.service)从 `/opt/cadence/data` 读取空间记录，迁移已有部署时需同步迁入 `spaces.json`。启动后访问 `http://127.0.0.1:8080/healthz` 验活。

```sh
cd server
go mod verify
go vet ./...
go build ./...
go test ./...
go run ./cmd/cadence-server -addr 127.0.0.1:8080 -data ./data
```

**客户端**目前提供 Dart 源码，原生平台工程待补。示例视频依赖网络，共看地址通过 `--dart-define=CADENCE_SERVER_URL=<服务地址>` 指定。

```sh
cd client
flutter pub get
flutter analyze --no-pub --no-fatal-infos
```

**协议、插件与规则**使用 Node.js 校验。修改规则头后先运行 `node scripts/rule-index.mjs write`。

```sh
node -e "for (const f of process.argv.slice(1)) { JSON.parse(require('node:fs').readFileSync(f, 'utf8')); console.log(f, 'OK') }" protocol/ws_messages.schema.json plugins-repo/index.json
node --check plugins-repo/examples/mock_vod_demo.js
node --check plugins-repo/templates/maccms_v10_template.js
node scripts/rule-index.mjs check
node scripts/rule-index.mjs for server/internal/hub/room.go
```

## 核心文档

- [协作入口](AGENTS.md) · [规则索引](docs/rules/rule-index.md) · [测试规范](docs/rules/test-standards.md)
- [架构不变量](docs/architecture/invariants.md) · [子系统索引](docs/architecture/subsystems/README.md) · [开源选型](docs/architecture/oss-references.md)
- [同步协议](docs/architecture/subsystems/sync-server.md) · [插件 SDK](docs/architecture/subsystems/plugin-sdk.md) · [客户端播放与同步](docs/architecture/subsystems/player-sync-client.md) · [界面设计](docs/architecture/subsystems/ui-design.md)
