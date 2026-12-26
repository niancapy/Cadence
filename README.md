# Cadence

Cadence 是本地优先的视频播放器和漫画阅读器。你可以独自看剧、读漫画，也可以邀请另一台设备或一群好友加入。房内可直接在视频和漫画之间切换，保留同一个房间和连接。各设备通过 QuickJS 插件自行取流、取图，Go 中转服管理成员、同步信令和共享进度。

## 从哪里开始

| 入口 | 可以做什么 |
| --- | --- |
| 发现 | 无需账号或中转服即可看剧、读漫画。按影视、漫画或收藏筛选，从本机历史继续播放或阅读。 |
| 房间 | 创建、加入或返回已保存的情侣房和多人房。独看时也能邀请好友，房内点「切换内容」换片或共读。 |
| 扩展 | 分「图源」与「扩展」双工作区管理 1,243+ 源，支持置顶、最近使用、多语种筛选、桌面 Master-Detail 详情、批量更新与跨源全局搜索。成人内容默认隐藏。 |
| 设置 | 分为外观与显示、视频播放设置、漫画阅读设置、房间与连接、关于与数据。 |

**情侣房**绑定两台设备后永久锁房。双方都能播控、接管领读，在分镜上发气泡，也能戳一戳、发心意和悄悄话。**多人房**支持共同操作或房主控场。房主离线且主持人空缺时，在线成员按加入顺序接任。房主或主持人可以移交主持权，房主重连后恢复主持权。两类房间全员离线时视频自动暂停并保存进度，回来后手动续播。

**视频**沿用 `media_kit_video` 实现原生全屏，零新增依赖。借鉴 Kazumi 和 PiliPlus 的操作方式，支持长按 2×、三区双击、横滑定位、左右竖滑调亮度和音量、桌面滚轮调音量、锁屏与五档画幅。进度条显示已缓冲区间，连续卡顿 5 秒后可原位重试，临近片尾可提前解析下一集。共看借鉴 Syncplay，短暂卡顿时保留房间播放状态，恢复后微调倍速追平。

**漫画**支持条漫、单页和双页，可跟随领读者，也可在同一话自由翻页后归队。借鉴 Mihon 的预加载策略，优先加载可见页，翻页时取消超出预载范围的请求，接近话末时可提前加载下一话前两页。视频和漫画的预加载选项可在设置中分别调整。

## Wave 1–6 验收

2026 年 12 月 23 日，公网 `/cadence` 子路径的健康检查和空列表房间摘要查询均返回 HTTP 200。Android API 36 模拟器实测视频出帧、原生全屏返回和离线漫画翻页，发现页修复后连续 10 次冷启动的 60 个检查阶段均通过。[五个发布包的工作流预演](https://github.com/niancapy/Cadence/actions/runs/51278410689)通过构建和 SHA256 校验。各阶段版本与待验项目见[路线图](docs/plans/2026-12-22-cadence-mvp-roadmap.md)。

## 仓库结构

| 目录 | 内容 |
| --- | --- |
| [client/](client/) | `cadence_client`，播放器、插件宿主、同步会话与页面 |
| [server/](server/) | `cadence-server`，含[启动入口](server/cmd/cadence-server/)与[部署配置](server/deploy/) |
| [shared/protocol/](shared/protocol/) | [WebSocket 消息结构](shared/protocol/protocol.v1.json)与[跨端元数据样例](shared/protocol/media-examples.json) |
| [plugins-repo/](plugins-repo/) · [plugins/](plugins/) | [影视索引](plugins-repo/index.json)、[漫画索引](plugins/repo/comic-index.json)、示例与模板 |
| [docs/](docs/) · [scripts/](scripts/) | 架构、设计、计划、工程规则与索引生成脚本 |

## 订阅扩展与转换插件

在「扩展」顶栏的「仓库管理」或「添加仓库」中粘贴[独立扩展仓](https://github.com/niancapy/cadence-extensions)的索引地址，已订阅仓库支持单仓或全仓刷新。订阅时只下载索引，安装时校验脚本 SHA-256，支持批量检查更新、失败回滚与跨源并发全局搜索；不同仓库的同 ID 插件可独立启停。

图源、扩展、搜索结果和视频详情用 Mihon 风格的徽标显示语言。开启「显示 18+」后，成人源会带有 `18+` 标记。开关仅在本次运行生效，关闭后立即隐藏相关源和收藏。仅支持搜索的视频源打开后直接进入源内搜索，外部和小果视频也可加入收藏。

```text
https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json
```

[Extension Spec v2.2](docs/architecture/subsystems/extension-spec-v2.md) 沿用 `schemaVersion: 2`，兼容 v1 插件。QuickJS 插件可用 `cadence.crypto` 处理文本和二进制数据，通过 `imageTransform` 和 `coverTransform` 声明漫画页与封面的解密、分块重排等本机操作。

**原生兼容 `Xanerix/guoapp` 影视源（`api: 1` / `api: 2`）**：无需新增第三方依赖或改动服务端，在「扩展 → 仓库管理 / 导入小果影视源」中支持四入口直导——HTTPS `index.json`（`format: 1`）懒安装仓库（双文件 SHA-256 校验）、HTTPS `.zip` 模块包直导（纯 Dart ZIP 解析与 SSRF 防护）、桌面端本机 `.zip` 路径导入，以及粘贴 `manifest.json` + `main.js`。未修改的同步 CommonJS 影视源运行于独立 QuickJS Worker Isolate，通过 256-bit 随机口令回环 RPC、域名白名单与播放直链公网校验接入发现与共看房间，详见 [Spec v2.2 第六节](docs/architecture/subsystems/extension-spec-v2.md)。

[通用视频源转换器](tools/vod-converter/README.md) 可从 TVBox 多仓配置中提取 MacCMS、Type 4 和声明式 drpy2 点播源，生成 Spec v2.2 视频插件。用 `--probe-live` 按主机去重并验证播放直链，用 `--merge-into` 将视频插件追加到已有扩展仓并生成独立的 `video-index.v2.json`。

[Keiyoushi 通用转换器 v1.2](tools/keiyoushi-converter/README.md) 支持主题转换、静态提取 Kotlin 请求和混合解析 HTML 与 JSON。本批 1,243 个源中，[38 个中文站点模板](tools/keiyoushi-converter/engines/zh-templates/index.mjs)生成 39 个源，其中咕咚漫画（`kutoon`）分别提供简体和繁体入口。

在仓库根目录用 Node.js 26 和 Git 运行。第一条命令下载上游索引和源码，在工作树外的新目录生成仓库。已有产物可直接运行第二条命令复核。

```powershell
node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo"
node tools/keiyoushi-converter/cli.mjs --verify-only --out-dir "$env:TEMP/cadence-keiyoushi-repo"
```

将 `index.v2.json` 和 `plugins/` 按原目录结构托管到同一 HTTPS 站点，在「扩展」中订阅索引 URL。查看 `conversion-report.md` 可了解哪些源需要手工适配。

## 本地运行与验证

使用 Go 1.23、Flutter stable（Dart `>=3.5.0 <4.0.0`）和 Node.js 26。CI 使用 Node.js 24 跑插件契约、26 跑服务端和 Flutter 联调。以下各组命令从仓库根目录开始。

**服务端**使用独立数据目录。[systemd 服务](server/deploy/cadence.service)从 `/opt/cadence/data` 读取空间记录，迁移已有部署时需同步迁入 `spaces.json`。启动后访问 `http://127.0.0.1:8080/healthz` 验活。

```sh
cd server
go mod verify
go vet ./...
go build ./...
go test -race ./...
go run ./cmd/cadence-server -addr 127.0.0.1:8080 -data ./data
```

**客户端**支持 Android、iOS、Windows 和 macOS 工程。示例视频依赖网络。另开终端，用 `flutter devices` 查看设备。下例在同机 Windows 运行，真机共看时改用设备可达的 HTTPS 基址。

```sh
cd client
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run -d windows --dart-define=CADENCE_SERVER_URL=http://127.0.0.1:8080
```

**全仓验证**运行 `make verify`，覆盖 Go 竞态检测、协议与插件契约、真实服务端联调、Flutter 静态分析和测试、规则索引。修改规则头后先运行 `node scripts/rule-index.mjs write`。也可以单独运行以下检查。

```sh
make test-plugins
make e2e-smoke
node scripts/rule-index.mjs check
node scripts/rule-index.mjs for server/internal/hub/room.go
```

## 发版与打包

在 GitHub Actions 的 [Release 工作流](.github/workflows/release.yml) 选择 **Run workflow** 预演，可选填 `version` 覆盖版本号。下载 `cadence-release` 并解压，用 `sha256sum -c SHA256SUMS.txt` 校验五个包。手动运行即使选中标签也只生成工作流产物。推送 `v*` 标签才会创建 GitHub Release，重跑该标签任务会替换同名附件。

所有发布安装包与归档统一采用五段命名 `<安装包名称>-<版本号>-<系统平台>-<架构>.<尾缀>`，由 [release-naming.mjs](scripts/release-naming.mjs) 统一解析与校验。`<版本号>` 统一带 `v` 前缀（例如 `v0.3.0`）：推送 `v*` 标签或基于标签手动运行时使用标签名；在分支上手动预演且未填 `version` 时，自动读取 `client/pubspec.yaml` 的语义化版本号并加 `v` 前缀。

| 产物 | 本地构建入口 |
| --- | --- |
| `cadence-server-<version>-linux-{amd64,arm64}.tar.gz`、`cadence-server-<version>-windows-amd64.zip` | 在根目录运行 `make server-build-linux` 生成 Linux amd64 归档，或在 `server/` 运行 `go build ./cmd/cadence-server`，交叉编译参数见工作流 |
| `cadence-<version>-windows-x64.zip` | 在 `client/` 运行 `flutter build windows --release`，打包 `build/windows/x64/runner/Release/` 全部内容 |
| `cadence-<version>-android-universal.apk` | 在 `client/` 运行 `flutter build apk --release`，输出 `build/app/outputs/flutter-apk/app-release.apk` |

Android 正式签名需在仓库 Actions Secrets 同时配置 `ANDROID_KEYSTORE_BASE64`（密钥库文件的 Base64）、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS` 和 `ANDROID_KEY_PASSWORD`。工作流用 `apksigner` 重新签名并验签。四项全空时保留 [Gradle 的 debug 签名](client/android/app/build.gradle.kts) 并告警，标签构建也适用，此类 APK 仅供测试，跨构建可能无法覆盖安装。部分配置会终止构建。

## 公网部署

按[一页部署指南](server/deploy/README.md)选择 Docker Compose 或 systemd，使用 Caddy 或 Nginx 提供 HTTPS 和 WSS。发版前将仓库 Actions 变量 `CADENCE_SERVER_URL` 设为 `https://sync.example.com` 这样的服务基址，Windows 与 Android 将编入该地址。留空时使用 `http://127.0.0.1:8080`。

## 核心文档

- [协作入口](AGENTS.md) · [规则索引](docs/rules/rule-index.md) · [测试规范](docs/rules/test-standards.md)
- [架构不变量](docs/architecture/invariants.md) · [子系统索引](docs/architecture/subsystems/README.md) · [开源选型](docs/architecture/oss-references.md)
- [同步协议](docs/architecture/subsystems/sync-server.md) · [插件 SDK](docs/architecture/subsystems/plugin-sdk.md) · [客户端播放与同步](docs/architecture/subsystems/player-sync-client.md) · [漫画共读](docs/architecture/subsystems/comic-reader-sync.md) · [界面设计](docs/architecture/subsystems/ui-design.md)

## 许可证

本项目采用 [MIT + No Capture License (MITNC-1.1)](LICENSE)（`SPDX-License-Identifier: LicenseRef-MITNC-1.1`），详见根目录 [LICENSE](LICENSE)。
