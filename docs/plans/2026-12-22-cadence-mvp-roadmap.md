# Cadence 视频 MVP 与版本路线图（2026-12-22）

> 仅用于需要落盘的大方案或跨窗口/跨 Agent 交接；完成后删除或归档，避免误提交临时草稿。

- **目标与验收标准**：三周打通 Android、iOS、Windows、macOS 视频闭环。独看无需中转服，双人配对后跨重启续看，3～10 人弱网下只有一个时间基准。切换模式复用 Player，房间只传逻辑坐标。V2～V4 分期验收。
- **当前状态**：Wave 3 已合入，首页接入播放与双人恢复，CI 覆盖插件契约和真实服务端。Wave 4 已补齐发版工作流和公网部署模板，云端预演、跨设备播放和弱网验收待联调。

## 进度
- [x] Wave 1：按[子系统索引](../architecture/subsystems/README.md)划分 A 服务端、B 插件、C 播放与同步、D 页面，建立 Go、Flutter、协议与插件、脚手架四项 CI。
- [x] Wave 2：服务端绑定成员凭证，配对落盘后销票，覆盖失败回滚。插件用逻辑集 ID 本地取流，补齐 4 项 Node 契约测试。Flutter 补齐四端工程、依赖锁、QuickJS、独看与同步测试，落地响应式首页和三模式播放页。
- [x] Wave 3 · 服务端闭环：每次推送和 PR 运行插件契约与 REST + WebSocket 冒烟。双人房拒绝第三人，重启后双方凭原凭证恢复“正片全集”至 45,678 ms。多人房实测房主与 3 名成员，覆盖控场、戳一戳、锁房、暂离与后台免等、两人就绪开播和单播追平。
- [x] Wave 3 · Android 构建：Windows 本机生成 199.63 MiB 的 Debug APK，签名校验通过。确认 arm64-v8a、armeabi-v7a、x86_64 均包含 Flutter、libmpv 和 QuickJS 原生库，设备播放待验。
- [x] Wave 3 · 客户端接线：首页接入本地插件选集与双人凭证恢复，创建多人房透传初始控场模式。补齐空房选片、响应式布局和亮暗主题切换。
- [x] Wave 4 · 发版与部署配置：[Release 工作流](../../.github/workflows/release.yml) 构建三个服务端包、Windows 客户端和 Android 通用 APK，汇总 SHA256。手动预演仅留产物，推送 `v*` 标签发布。[部署指南](../../server/deploy/README.md) 覆盖 Compose、systemd 和 Caddy / Nginx 反代。
- [x] Wave 4 · 本机验证：五个包通过 SHA256 校验，APK 通过 debug 和临时密钥验签。Compose 在隔离端口重启后健康且保留 `spaces.json`。Caddy 和 Nginx 用临时证书实测健康检查、建房、带凭证的 WSS 握手，分别返回 200、200、101。
- [ ] Wave 4 · 上线验收：云端手动预演并校验五个包，验证正式签名升级、Windows 解压运行、公网 WSS 双设备入房和重启恢复。
- [ ] 第 1 周 · 独看：第 1～2 天搭四端工程，完成请求头透传、倍速、快捷键、手势和本地续播。第 3～5 天接入 QuickJS、索引订阅与插件切换。第 6～7 天串通两种视频源、选集与历史，分别验收无中转服播放和断网本地样片续播。
- [ ] 第 2 周 · 双人：第 8～9 天部署 WSS 反代，验证并发配对、销票锁房、进度落盘及多人发码。第 10～11 天接入首页、热升级、退回独看与缺源安装。第 12～14 天验证 ClockSync、伴侣卡、重启续看和戳一戳的触觉、涟漪与轻气泡。
- [ ] 第 3 周 · 多人：第 15～16 天联调唯一 Timekeeper、单向同步和三区间校正。第 17～18 天验证房主控场、锁房、等待名单、后台免等、强开、晚到追平与暂离归队。第 19～21 天在四端压测 3 人和 10 人布局、弱网、切后台和重连。
- [ ] V2 · 音频：`audio` 插件与 `audio_service` 支持音乐、播客和锁屏播放，单人管理本地歌单，双人共享歌单与同步歌词，多人按点歌队列轮播。
- [ ] V3 · 阅读：`comic`、`novel` 提供书架、条漫与翻页。双人可跟随视口或同章自由翻页，在分镜上用 0～1 归一化坐标发气泡。多人点页边头像跳到好友所在页。
- [ ] V4 · 语音：独看隐藏语音，双人用 `flutter_webrtc` 直连、`coturn` 中继，4 人及以上按需接入自建 LiveKit SFU。三人路由待定，拒绝麦克风授权或挂断后视频继续。

## 已排除的死路 / 关键发现
- [服务端](../architecture/subsystems/sync-server.md)在暂停和末人离线时均会写盘。冒烟在双方仍在线时终止进程，单独验证暂停落盘。多人上限仍需统一。
- [插件](../architecture/subsystems/plugin-sdk.md)演示流依赖公网。示例首集为 `bbb_demo_ep1`，首页仍写入 `bbb_hls_1080p`，需对齐选集坐标。
- [客户端](../architecture/subsystems/player-sync-client.md)启动时重建设备 ID，已保存的双人凭证含配对时的设备 ID。需实测重开应用后能用原凭证续播。
- Windows 构建时，`JAVA_HOME` 须指向包含 `javac` 的完整 JDK。本机使用 JDK 21，Pub 缓存与工程分居 C、E 盘，Kotlin 增量缓存报 `this and base files have different roots`。在当前 PowerShell 进程设置 `$env:GRADLE_OPTS += ' -Dorg.gradle.project.kotlin.incremental=false'` 后构建。

## 下一步与验证命令
- 下一步：联调真实选集、缺源安装与重开应用续播，按平台记录人数、位置、弱网和恢复结果。
- 在根目录用 Node 26 执行 `make verify`，可分跑 `make test-server`、`make test-plugins`、`make e2e-smoke`、`make test-client`。CI 另在 `server/` 运行 `go test -race ./...`。
- 单独复现可执行 `node --test plugins-repo/test/*.test.js`、`node scripts/e2e-server-smoke.mjs`、`node scripts/rule-index.mjs check` 和 `actionlint .github/workflows/ci.yml .github/workflows/release.yml`。
- 在 `client/` 执行 `flutter build apk --debug`。用 `flutter devices` 选设备，执行 `flutter run -d <设备ID> --dart-define=CADENCE_SERVER_URL=<设备可达地址>`。
