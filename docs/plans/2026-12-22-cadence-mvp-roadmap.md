# Cadence 版本路线图

截至 2026 年 12 月 23 日，Wave 1–6 已交付视频播放、漫画共读与房内双向切换。独看时进度保存在本机，加入房间后通过中转服同步逻辑坐标，各设备独立取流、取图。使用入口见[项目首页](../../README.md)。

## 已交付

| 阶段 | 功能与验证 |
| --- | --- |
| Wave 1 · 工程基础 | 按[子系统](../architecture/subsystems/README.md)划分中转服、插件、客户端同步和界面，建立 Go、Flutter、协议与插件、脚手架四项 CI。 |
| Wave 2 · 视频播放 | 搭建 Android、iOS、Windows、macOS 工程，接入 QuickJS、本地取流和独看历史。服务端将配对和凭证写入同一事务，落盘后销票。 |
| Wave 3 · 房间联调 | 从首页选集、建房、恢复双人凭证。双人房拒绝第三人，服务重启后恢复到 45,678 ms。多人房实测房主与三名成员，覆盖锁房、后台免等、就绪开播及迟到追平。 |
| Wave 4 · 部署与打包 | [部署指南](../../server/deploy/README.md)覆盖 Compose、systemd 及 Caddy / Nginx 反代。隔离环境重启后保留 `spaces.json`，临时证书下健康检查、建房和 WSS 握手分别返回 200、200、101。[发布工作流](../../.github/workflows/release.yml)生成五个包及 SHA256 清单。 |
| Wave 5 · 漫画共读 | [漫画插件与阅读器](../architecture/subsystems/comic-reader-sync.md)接入书架、收藏、逐话进度、条漫、单页和双页。双人停稳后可接管领读，多人可跟随领读者、同话自由翻页和归队，支持在分镜上发气泡。 |
| Wave 6 · 房间与播放体验 | [发现、房间、扩展、设置](../architecture/subsystems/ui-design.md)统一入口。视频与漫画可在原房间双向切换，保留连接，回到视频后按已确认的片源线路继续选集和连播。 |

### Wave 6 操作与同步

- **情侣房**配对后永久锁房。双方可发戳一戳、比心、贴贴、催一下、笑哭及悄悄话，可单独关闭互动动效。
- **多人房**支持共同操作或房主控场。房主离线且主持人空缺时按在线加入顺序接任，房主与当前主持人均可移交主持权。房主重连恢复主持权。两类房间最后一个连接离开时，服务端暂停播放或缓冲中的视频并保存进度，重连后手动续播。见[同步协议](../architecture/subsystems/sync-server.md)。
- **播放器**复用 `media_kit_video` 原生全屏通道，零新增依赖。参考 Kazumi 和 PiliPlus，支持长按 2×、三区双击、横滑预览后定位、竖滑调亮度和音量、桌面滚轮调音量、五档画幅与锁屏。首次返回先退出全屏。见[播放器与切换方案](2026-12-23-cross-media-switch-and-player-plan.md)。
- **设置**分为外观与显示、视频播放设置、漫画阅读设置、房间与连接、关于与数据。播放倍速、跳转步长与连播偏好独立于漫画的阅读模式、翻页方向和纸色。见[房间与设置方案](2026-12-23-cadence-rooms-and-settings-plan.md)。

## 验收记录

| 环境 | 2026 年 12 月 23 日的结果 |
| --- | --- |
| 公网子路径 | 复测 `GET /cadence/healthz` 返回 HTTP 200、`ok: true`。`POST /cadence/api/v1/space/summaries` 传入 `{"spaces":[]}`，返回 HTTP 200、`{"items":[]}`。 |
| Android API 36 x86_64 模拟器 | `7b10447` 实测 Sintel 视频出帧、原生横屏全屏和返回竖屏继续播放，飞行模式下可打开并翻阅离线漫画。`c315008` 连续 10 次冷启动，全部、影视、漫画和搜索共 60 个阶段均通过。 |
| 首页与阅读器 | `bdcee46` 在 Widget 测试中覆盖 `0×0`、`10×10` 预热后恢复，独立复审扫描三种密度共 7,683 组网格宽度。隐藏控制栏后，横竖屏四组页码底边均高于三键导航栏 12dp。见[首页回归](../../client/test/features/home/home_hub_page_test.dart)与[漫画回归](../../client/test/features/comic/comic_ui_test.dart)。 |
| 真实中转服回环 | [七组冒烟](../../scripts/e2e-server-smoke.mjs)覆盖情侣房和多人房的视频、漫画、互动、主持人顺延与移交、全员离线暂停，以及视频 → 漫画 → 视频后重启恢复进度。 |
| GitHub Actions | [Release 手动预演 #51278410689](https://github.com/niancapy/Cadence/actions/runs/51278410689)在 `7b10447` 通过。Linux amd64、Linux arm64、Windows amd64 三个服务端包，以及 Windows x64 客户端和 Android 通用 APK 均通过 SHA256 校验。手动预演将文件保存在 `cadence-release` 工作流产物中。 |

## 待验与后续方向

- [ ] 在同一版本上用 Android 实体机与 Windows 客户端经公网 WSS 验证入房、跨媒体互切和重启恢复。补测 iOS、macOS，以及 3 人和 10 人弱网、后台与重连场景。
- [ ] 验证正式签名 APK 覆盖升级和 Windows 发布包解压启动。
- [ ] V2 · 音频：`audio` 插件与 `audio_service` 支持音乐、播客和锁屏播放，单人管理本地歌单，双人共享歌单与同步歌词，多人按点歌队列轮播。
- [ ] V3 · 小说阅读与漫画扩展。接入 `novel`，验证多人点击页边头像跳到好友所在页。
- [ ] V4 · 语音：独看隐藏语音，双人用 `flutter_webrtc` 直连、`coturn` 中继，4 人及以上按需接入自建 LiveKit SFU。三人路由待定，拒绝麦克风授权或挂断后视频继续。

## 复验入口

- 在根目录使用 Node.js 26 执行 `make verify`。可分跑 `make test-server`、`make test-plugins`、`make e2e-smoke`、`make test-client`、`node scripts/rule-index.mjs check`。禁用 Go 测试缓存时执行 `go -C server test -race -count=1 ./...`。
- Windows 构建时，`JAVA_HOME` 须指向包含 `javac` 的完整 JDK。本机使用 JDK 21，Pub 缓存与工程分居 C、E 盘，Kotlin 增量缓存报 `this and base files have different roots`。在当前 PowerShell 进程设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'` 后构建。
- 在 `client/` 执行 `flutter build apk --debug`。用 `flutter devices` 选设备，执行 `flutter run -d <设备ID> --dart-define=CADENCE_SERVER_URL=<设备可达地址>`。
