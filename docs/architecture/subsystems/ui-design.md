# 界面设计与交互

> **读取时机**：调整首页、三模式播放浮层、邀请流程或跨端布局时
> **适用路径**：`client/lib/features/**, docs/design/**`

## 设计入口
- [设计系统](../../design/DESIGN.md)规定色彩、字号、组件与跨端适配。
- [交互流程与线框图](../../design/flows-and-wireframes.md)定义首页、配对和观影状态切换。
- [交互原型](../../design/preview.html)用于浏览器预览与交互核对。

## 页面边界
[HomeHubPage](../../../client/lib/features/home/home_hub_page.dart) 提供三种入口。[WatchPage](../../../client/lib/features/watch_room/watch_page.dart) 在同一播放器上切换浮层，所有播放和房间操作交给[客户端控制器](player-sync-client.md)。

| 模式 | 首页与播放交互目标 |
| --- | --- |
| 独看 | 本地最近观看与选源，播放时保留「拉人同看」，无需先填写服务地址。 |
| 私密双人 | 配对卡、伴侣在线或缓冲状态、共享续播、戳一戳与轻气泡。 |
| 好友多人 | 头像簇、署名气泡、控场和锁房开关、等待名单与先开播。暂离成员可一键追平。 |

触屏与键盘均应能操作，核对窄屏和桌面布局。退出共看后视频继续播放。
