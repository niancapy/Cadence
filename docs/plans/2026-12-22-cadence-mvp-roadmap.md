# Cadence 视频 MVP 与版本路线图（2026-12-22）

> 仅用于需要落盘的大方案或跨窗口/跨 Agent 交接；完成后删除或归档，避免误提交临时草稿。

- **目标与验收标准**：三周打通 Android、iOS、Windows、macOS 视频闭环。独看无需中转服，双人配对后跨重启续看，3～10 人弱网下只有一个时间基准。切换模式复用 Player，房间只传逻辑坐标。V2～V4 分期验收。
- **当前状态**：`念念/bootstrap-align` 基于 `3f53e6b`，起点工作树干净。Go 服务、Flutter 源码、插件样例、设计稿和 CI 已入库，四端工程、依赖锁定与行为测试待补。

## 进度
- [x] Wave 1：按[子系统索引](../architecture/subsystems/README.md)划分 A 服务端、B 插件、C 播放与同步、D 页面，建立 Go、Flutter、协议与插件、脚手架四项 CI。
- [ ] 第 1 周 · 独看：第 1～2 天搭四端工程，完成请求头透传、倍速、快捷键、手势和本地续播。第 3～5 天接入 QuickJS、索引订阅与插件切换。第 6～7 天串通两种视频源、选集与历史，分别验收无中转服播放和断网本地样片续播。
- [ ] 第 2 周 · 双人：第 8～9 天部署 WSS 反代，验证并发配对、销票锁房、进度落盘及多人发码。第 10～11 天接入首页、热升级、退回独看与缺源安装。第 12～14 天验证 ClockSync、伴侣卡、重启续看和戳一戳的触觉、涟漪与轻气泡。
- [ ] 第 3 周 · 多人：第 15～16 天联调唯一 Timekeeper、单向同步和三区间校正。第 17～18 天验证房主控场、锁房、等待名单、后台免等、强开、晚到追平与暂离归队。第 19～21 天在四端压测 3 人和 10 人布局、弱网、切后台和重连。
- [ ] V2 · 音频：`audio` 插件与 `audio_service` 支持音乐、播客和锁屏播放，单人管理本地歌单，双人共享歌单与同步歌词，多人按点歌队列轮播。
- [ ] V3 · 阅读：`comic`、`novel` 提供书架、条漫与翻页。双人可跟随视口或同章自由翻页，在分镜上用 0～1 归一化坐标发气泡。多人点页边头像跳到好友所在页。
- [ ] V4 · 语音：独看隐藏语音，双人用 `flutter_webrtc` 直连、`coturn` 中继，4 人及以上按需接入自建 LiveKit SFU。三人路由待定，拒绝麦克风授权或挂断后视频继续。

## 已排除的死路 / 关键发现
- [服务端](../architecture/subsystems/sync-server.md)须补写盘失败、重启恢复、设备凭证与多票据回归，统一多人上限，验证全员暂离时没有基准端。
- [插件](../architecture/subsystems/plugin-sdk.md)演示流依赖公网。示例首集为 `bbb_demo_ep1`，页面写入 `bbb_hls_1080p`，默认首集会掩盖错误。模板直链须换为稳定 ID。
- [客户端](../architecture/subsystems/player-sync-client.md)每次启动重建设备 ID，须持久化身份与配对凭证。回归跨源同名集、旧会话回调、准备超时与 300 ms 边界。

## 下一步与验证命令
- 下一步：A 补隔离存储测试，B 用固定响应验证搜索到取流，C 负责四端工程、依赖锁定和 `SharedMediaDescriptor`、`ResolveStreamCallback` 接线，D 按[交互稿](../architecture/subsystems/ui-design.md)实现选集、续播与异常重试。各轨先约定样例再并行，集成后记录平台、人数、位置与恢复结果。
- 验证：按 [README](../../README.md) 执行基础检查。测试落地后在 `server/` 执行 `go test -race ./...`，在 `client/` 执行 `flutter test --no-pub`，在根目录执行 `node --test plugins-repo/test/*.test.js`。原生工程就绪后用 `flutter devices` 选设备，执行 `flutter run -d <设备ID> --dart-define=CADENCE_SERVER_URL=<设备可达地址>`。
