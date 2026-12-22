# Cadence

Cadence 是一款本地优先的跨平台影音与阅读应用，基于 DuoSync 全模式同步架构演进。用户可以先独自播放，再邀请一位伙伴进入私密双人空间，或和朋友组成多人放映厅。Flutter 客户端在本机解析和播放媒体，Go 服务端负责房间、成员和时间线同步。

[GitHub 仓库](https://github.com/niancapy/Cadence) · [项目计划](docs/01-PROJECT_PLAN.md) · [开源项目参考](docs/02-OSS_REFERENCE_GUIDE.md)

## 开发入口

- 了解系统边界时，先读[六条架构红线](docs/architecture/invariants.md)和[子系统分工](docs/architecture/subsystems/README.md)。
- 修改房间或播放同步时，对照[同步协议](docs/03-SYNC_PROTOCOL_SPEC.md)与 [WebSocket 消息结构](protocol/ws_messages.schema.json)。
- 开发媒体插件时，参考 [QuickJS SDK](docs/04-PLUGIN_SDK_SPEC.md) 和[示例插件索引](plugins-repo/index.json)。
- 参与协作时，查阅[环境和验证命令](AGENTS.md)、[规则索引](docs/rules/rule-index.md)、[测试规范](docs/rules/test-standards.md)与[审阅标准](REVIEW.md)。

## DuoSync 启动包原文

以下保留原工程说明和 Bash 示例，目录树顶层对应本仓库根目录。客户端目前提供 Flutter 源码与依赖清单，平台工程需另行生成。原文中的多人规模为产品场景描述，当前服务端接受的容量范围为 2 至 24 人，默认 8 人。

---

# DuoSync — 全模式跨端影音阅读同步工程包（单人本地 + 私密双人 + 好友多人）

面向 **Android / iOS / Windows / macOS** 的全平台开源插件化「单人看 + 情侣双人私密同看 + 好友多人放映厅」初始化工程包。

核心采用 **「Local-First 本地优先播放底座 + 可热插拔 Go 状态同步层」** 架构：
- **单人自己用（Solo Mode，默认）**：**零服务器依赖**。完全离线/单机运行本地 QuickJS 插件搜片、看剧、自动保存本地观看历史进度；观影中途可随时点击「拉人一起看」，**不断流热升级**为双人或多人房间。
- **私密双人房（Private Duo Space）**：专为情侣/挚友设计，**严格锁定 2 人席位**（第 2 人绑定后邀请码立即销毁并永久锁房，杜绝第 3 人误入）；服务端自动持久化双人上次看到的剧集与毫秒级进度，下次打开一键续播；默认平等协同控制 + 专属「戳一戳」亲密互动。
- **好友多人房（Party Room，3~16 人）**：多席位可复用 6 位房间码 + 房主随时一键**「锁房/解锁」**；支持 **自由协同 / 房主控场** 双模式切换、单一 `Timekeeper` 权威时间线防拔河、智能缓冲点名屏障（后台免等 + 房主强开 + 慢网晚到自动空降追帧）以及普通成员**本地暂离独看 / 一键追上大部队**。

## 三层解耦架构图

```text
┌───────────────────────────────────────────────────────────────────────────┐
│                   Flutter 客户端 (Android / iOS / Win / macOS)            │
│                                                                           │
│  ┌───────────────────────────────────┐   ┌─────────────────────────────┐  │
│  │  Base: LocalPlayerController      │   │ Overlay: SyncSessionCtrl    │  │
│  │  (100% 单机可用，零服务端依赖)    │◄─►│ (可选挂载 / 随时热插拔)     │  │
│  │  • QuickJS-NG 本地插件解析        │   │ • SOLO: 未挂载 (纯本地播放) │  │
│  │  • Dio 防盗链 Headers 透传        │   │ • DUO_PRIVATE: 1v1锁死+续播 │  │
│  │  • media_kit 硬解 + 本地历史进度  │   │ • PARTY_ROOM: 多人控场+追帧 │  │
│  └─────────────────┬─────────────────┘   └──────────────┬──────────────┘  │
└────────────────────┼────────────────────────────────────┼─────────────────┘
                     │ 本地直连源站 (住宅/移动IP)          │ 仅同步时建立 WSS 信令
                     ▼                                    ▼
           [第三方开源插件目标源站]               [Go 轻量状态中转服 (<25MB)]
```

## 目录结构

```text
duosync-all-modes-starter-kit/
├── README.md                                  # 快速上手与三模式联调指南
├── AGENTS.md                                  # AI 编码助手 / 多智能体协作架构红线
├── Makefile                                   # 一键运行、交叉编译与契约校验
├── docs/
│   ├── 01-PROJECT_PLAN.md                     # 三模式完整产品与研发计划书（MVP 三周冲刺 + V2~V4）
│   ├── 02-OSS_REFERENCE_GUIDE.md              # 同类开源项目拆解（Kazumi/guoapp/Duoscene/SyncTV等）
│   ├── 03-SYNC_PROTOCOL_SPEC.md               # 单人热升级、双人永久锁房续播、多人权威时钟协议规范
│   └── 04-PLUGIN_SDK_SPEC.md                  # QuickJS-NG 插件 SDK 规范（影视 V1 + 音频/漫画/小说预留）
├── protocol/
│   └── ws_messages.schema.json                # WebSocket 信令契约（覆盖 DUO_PRIVATE 与 PARTY_ROOM）
├── server/                                    # Go 轻量状态中转服（单机模式可不启动）
│   ├── go.mod
│   ├── cmd/duosync-server/main.go
│   ├── internal/hub/                          # 双人自动锁房+共享续播存储、多人 Timekeeper 与缓冲屏障
│   └── deploy/                                # Dockerfile、docker-compose.yml、systemd 服务配置
├── client/                                    # Flutter 客户端核心骨架
│   ├── pubspec.yaml
│   └── lib/
│       ├── core/config/                       # 服务端地址配置（支持运行时修改或置空纯单机使用）
│       ├── core/plugin/                       # QuickJS-NG 沙箱 + Dart Dio/XPath/Crypto/Storage 桥接
│       ├── core/player/                       # LocalPlayerController（纯单机播放与本地进度持久化）
│       ├── core/protocol/                     # 信令与房间模型（SessionMode: solo / duoPrivate / partyRoom）
│       ├── core/sync/                         # SpaceApiClient、ClockSync、WsClient、SyncSessionController
│       └── features/
│           ├── home/home_hub_page.dart        # 三模式入口主页（单人直看 / 私密双人空间 / 好友多人房）
│           └── watch_room/watch_page.dart     # 自适应播放器页（按单人/双人/多人动态切换 HUD 与热升级弹窗）
└── plugins-repo/                              # 示例插件仓库
    ├── index.json
    ├── examples/mock_vod_demo.js              # 内置公开 HLS 测试流（免找源测试单人播放与多端热升级同步）
    └── templates/maccms_v10_template.js       # 苹果 CMS V10 通用影视站源模板
```

## 5 分钟三模式本地验证指南

### 模式 A：纯单人模式（无需启动 Go 服务端）
直接初始化并运行 Flutter 客户端，点击首页「单人直接看」，即使不填服务器地址或断网（局域网测试流）也能完整播放并记录本地进度：

```bash
flutter create --platforms=android,ios,windows,macos duosync_app
cp -r client/pubspec.yaml client/lib duosync_app/
cd duosync_app
flutter pub get
flutter run -d windows
```

### 模式 B：私密双人空间（严格 2 人锁房 + 共享进度续播）
```bash
# 1. 启动 Go 服务端
cd server && go mod tidy && go run ./cmd/duosync-server -addr :8080 -data ./data

# 2. 创建私密双人空间 (kind = DUO_PRIVATE，固定2人，绑定即永久锁死)
curl -X POST http://127.0.0.1:8080/api/v1/space/create \
  -H "Content-Type: application/json" \
  -d '{"kind":"DUO_PRIVATE","device_id":"dev_a","nickname":"念念","space_name":"我们的二人影院"}'

# 3. 伴侣输入 6 位 code 绑定（绑定成功后该 code 立即失效，第 3 人尝试加入会被直接拒绝）
curl -X POST http://127.0.0.1:8080/api/v1/space/join \
  -H "Content-Type: application/json" \
  -d '{"code":"123456","device_id":"dev_b","nickname":"小葵"}'
```

### 模式 C：好友多人放映厅（3~16 人可复用房间码 + 房主控场/锁房）
```bash
# 创建最多 8 人的好友多人房 (kind = PARTY_ROOM)
curl -X POST http://127.0.0.1:8080/api/v1/space/create \
  -H "Content-Type: application/json" \
  -d '{"kind":"PARTY_ROOM","device_id":"dev_host","nickname":"阿杰","space_name":"周末开黑看番房","max_members":8,"ttl_minutes":120}'
```
