# 开源参考与选型

> **读取时机**：评估播放器、插件宿主、空间模型或互动方案时
> **适用路径**：按主题

| 主题 | 参考项目 | Cadence 的选择与理由 |
| --- | --- | --- |
| 独看与插件 | `Xanerix/guoapp`、`miru-project/miru-app`、`Predidit/Kazumi` | [播放器](subsystems/player-sync-client.md)从本机历史恢复，用户自行订阅源。用 [QuickJS 单文件插件](subsystems/plugin-sdk.md)复用 Dart 的 Dio 与 XPath，减少四端原生网络库的编译工作。 |
| 播控手势与原生全屏 | `Predidit/Kazumi`、`PiliPlus`、`media_kit_video` | 复用已内置的 `media_kit_video` 原生全屏通道（`defaultEnterNativeFullscreen` / `defaultExitNativeFullscreen`）封装可测 `PlayerFullscreenAdapter`，零新增依赖覆盖四端且原地保活 `Video`（不走会重建 `Video` 的默认全屏路由）；吸收长按 2.0×（按控场权限门控）、三区双击、横滑预览、左亮右音竖滑、5 档画幅与锁屏防误触，见[跨媒体互切与播放器升级计划](../plans/2026-12-23-cross-media-switch-and-player-plan.md)。 |
| 双人陪伴 | `haigepor/Duoscene`、`Predidit/Kazumi` | 两台设备一次绑定后永久锁房，服务端保存集数和进度，免去重复发码。[双人浮层](subsystems/ui-design.md)只显示伴侣状态、戳一戳和短暂气泡。 |
| 多人控场 | `synctv-org/synctv`、`synctv-app` | [同步服务](subsystems/sync-server.md)提供房主控场、手动锁房、成员状态与主动追平。设备直连媒体源，中转服只承担信令和房间状态，降低带宽需求。 |
