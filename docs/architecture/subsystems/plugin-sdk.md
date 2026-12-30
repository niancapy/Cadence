---
title: QuickJS 插件 SDK
paths:
  - "client/lib/core/plugin/**"
  - "plugins-repo/**"
---

# QuickJS 插件 SDK

> **读取时机**：更改插件导出、宿主能力、仓库订阅或媒体坐标时

## 宿主与沙箱
[JsPluginRuntime](../../../client/lib/core/plugin/js_plugin_runtime.dart) 每次加载单文件脚本时重建 QuickJS 上下文，禁用内置 XHR，将 `cadence_host` 封装在 `globalThis.sdk` 内。宿主和仓库服务接受可选的 `dio` 与 `storage`（`SharedPreferencesAsync`）适配器。注入的 Dio 专供插件使用，调用者负责释放。插件只负责本地媒体解析，房间与成员由[同步会话](player-sync-client.md)管理。

| 能力 | 接口与结果 |
| --- | --- |
| HTTP | `sdk.http.request` 接受 `url`、`method`、`headers`、`query`、`body`，返回 `status`、`body`、`headers`。`get(url, headers)`、`post(url, body, headers)` 为简写。 |
| HTML | `sdk.html.xpath(html, expr)` 返回匹配的属性字符串列表。 |
| 编码与摘要 | `sdk.crypto.md5(text)`、`base64Encode(text)`、`base64Decode(text)`。 |
| 本地存储 | `sdk.storage.get(key)`、`set(key, value)` 读写字符串。宿主按登记的仓库地址和插件 ID 隔离。缺键返回空字符串，写入成功返回 `ok`。 |

`loadPluginScript` 接受可选的宿主清单 `registration`。仓库服务传入订阅或导入时登记的身份，运行时先核对脚本声明的 ID、名称、版本、类型，再开放 SDK。清单不一致时抛出 `FormatException` 并关闭上下文。直接加载且省略 `registration` 的独立脚本使用单独的存储空间，从空值开始。已登记插件沿用原存储键。

SDK 调用失败会拒绝 Promise。加载失败清空当前清单。宿主校验视频导出、逻辑集 ID、HTTP(S) 地址与字符串请求头。非法数据抛出 `FormatException`。异步导出等待上限为 30 秒，QuickJS 内存上限为 64 MiB。同步脚本执行仍须信任仓库，异步超时无法中断同步死循环。

## 视频插件导出
[索引](../../../plugins-repo/index.json)中的 `script_url` 相对索引地址解析。脚本在 `globalThis` 上声明 `manifest`（`id`、`name`、`version`、`type`），一期类型为 `video`，后续扩展 `audio`、`comic`、`novel`。异步函数与 [Dart 模型](../../../client/lib/core/plugin/plugin_models.dart) 对齐。

| 函数 | 结果 |
| --- | --- |
| `search(keyword, page = 1)` | 条目列表，每项含 `mediaId`、`title`、`cover`、`remark`。 |
| `getDetail(mediaId)` | `title`、`cover`、`desc` 和 `lines`。每条线路含 `name` 和 `episodes`，每集有稳定的 `epId` 与 `title`。 |
| `getPlayUrl(epId)` | `url`、`format`、`headers`。只交给本机播放器，原样传递 `Referer`、`User-Agent` 等请求头。 |

## 插件管理
[应用入口的 createPluginHub](../../../client/lib/main.dart) 将插件中心、独看和共看接入同一份仓库服务。片源的搜索和详情通过 `ensureInstalled` 获取运行时，用完立即释放。插件中心从本地脚本的 `manifest.version` 字符串字面量读取版本，由仓库服务校验脚本声明与登记信息。本地导入或新增订阅后若界面清单保存失败，先撤销核心登记再回滚列表。已有订阅刷新成功后若界面保存失败，保留生效索引与脚本缓存并提示错误。启动时按核心授权索引、登记脚本和启停记录恢复清单，保留已知的订阅和导入时间。移除、退订、启停在核心提交后遇到偏好写入失败，立即重新读取核心并提示重试。回写偏好失败时仍展示核心清单并提示保存错误。订阅清单损坏时暂停仓库授权，保留原文并禁止写入。显式重置会撤销所有旧仓库并清理对应脚本缓存。

[PluginRepositoryService](../../../client/lib/core/plugin/plugin_repository_service.dart) 的下列方法均异步执行。仓库地址和插件 ID 共同确定脚本来源，调用方应保留搜索命中的 `plugin.repoUrl` 和 `plugin.id`。

| 方法 | 行为 |
| --- | --- |
| `listPlugins()` | 返回已订阅索引内的所有清单和本地导入清单，包含禁用和待下载的插件。 |
| `setPluginEnabled(pluginId, enabled, repoUrl: ...)`、`isPluginEnabled(pluginId, repoUrl: ...)` | 界面和运行时按仓库地址与 ID 区分授权。旧版按 ID 保存的布尔值作为未单独配置仓库的默认值。省略 `repoUrl` 写入时统一设置该 ID，读取时同 ID 的已知来源（含空仓库键的内置源、本地导入和订阅源）须全部启用。禁用后聚合搜索跳过该来源，共看解析抛出 `PluginDisabledError`。v2 用户主动卸载后重装，验证登记成功仅恢复当前仓库的授权。 |
| `importLocalPlugin(id:, name:, version:, sourceCode:)` | 在 QuickJS 校验可信脚本。ID 允许字母、数字、下划线、短横线和分段用的点，禁止媒体直链标识。脚本可省略清单，已有清单须与输入匹配。通过后一次写入清单和脚本，返回 `isLocalCustom == true` 的清单。同 ID 再导入可替换本地版本，校验失败保留原件。 |
| `unsubscribe(repoUrl)` | 先撤销仓库授权，再清理该仓库各版本的脚本缓存。清理失败时片源中心按核心登记移除仓库并提示错误。重新登记前串行抹除该仓库所有残留脚本，空值按缓存缺失处理，抹除失败则中止登记。后续安装和共看解析抛出 `RepositoryNotSubscribedError`。 |
| `removeLocalPlugin(pluginId)` | 删除本地清单和脚本，后续点播提示重新导入。两种移除操作均保留 SDK 用户数据和按仓库与 ID 记录的启停偏好。 |
| `checkForUpdates()` | 只读检查当前快照已有缓存且已启用的插件，按仓库重取 HTTPS 索引，按点分数字逐段比较版本。发布前复核仓库、版本、登记代次和启停，片源中心丢弃目录变更前启动的过期检查。返回 `List<PluginUpdateInfo>`，含 `current`、`latest` 两份清单。索引请求或校验失败向调用方报错。 |
| `updatePlugin(pluginId, repoUrl: ...)` | 同 ID 出现在多个订阅时需指定仓库。每次升级重新下载脚本，通过 QuickJS 和清单校验后写入独立版本缓存，再一次写回索引切换所选条目。远端版本不再高于当前版本时拒绝升级。成功返回实际安装的清单。批量操作仅持久化成功项的实际版本。远端回退、插件消失或升级期间本地版本变化时抛出 `ObsoletePluginUpdateError`，移除过期候选并提示重新检查。其他失败保留候选供重试。 |
| `searchAcrossEnabledPlugins(keyword)` | 并行搜索已启用的订阅插件和本地插件。返回 `PluginSearchResult`，`items` 中每项含 `plugin` 和 `item`，`failures` 中每个 `PluginSearchFailure` 含 `plugin` 和 `error`。单源脚本下载和异步搜索分别限时 30 秒，失败保留其他源的结果。 |

本地插件使用独立的 `local://custom` 命名空间。共看时各端须自行导入相同 ID 的可信脚本，缺失时提示本机导入。脚本和 SDK 存储只在本机使用。

## 逻辑坐标与缺源对齐
- 独看按搜索、详情、选集、解析顺序执行。共看时 `LOAD_MEDIA` 只传 `plugin_id`、`repo_url`、`media_id`、`line_index`、`ep_id`、`title`、`start_position_ms` 和可选展示字段 `episode_title`。解析和热升级发送前均按[服务端规则](sync-server.md)检查三个逻辑标识，拦截空值和直链。
- 旧视频坐标省略 `repo_url` 时，播放、房间换片和独看转房间按内置源、本地导入、插件中心订阅列表的顺序选取首个同 ID 来源。每个会话的 `videoCatalog` 绑定到该播放器使用的插件中心。共用仓库服务的其他中心各自维护来源顺序。单独使用仓库服务且缺少插件中心的订阅顺序时，多个同名订阅需显式指定仓库。
- 接入仓库服务的插件中心通过空仓库键 `repoUrl: ''` 读写内置源启停记录，省略启停回调时直接写入该服务。解析时按与发包授权相同的键复核并同步本地开关。另一服务实例共用存储时，房间回送与同集复用都能读到已提交的变更。同 ID 远端源使用各自的仓库键。
- 内置源优先采用空仓库键的显式启停记录，其次采用旧版按 ID 保存的开关。两者都缺失时，房间发包和解析保留旧界面的停用选择。启动恢复或延迟创建仓库服务后首次解析时，在串行区核对并迁入旧停用项，保留其他服务已提交的选择。
- 仓库服务在启停写入成功后同步通知共用它的插件中心，各中心更新对应来源并丢弃旧代次的读取结果。发包时由当前中心决定选源顺序，`checkPlaybackAuthorization` 在串行区内选源，以核心启停记录和登记状态判定授权。来源缺失、停用或已卸载时拦截发送，禁止跳到同名来源。发送 `LOAD_MEDIA` 前同步复核旧坐标的目录代次和首选来源，以及所有坐标的来源登记代次。等待期间启停发生变化即取消本次发送。
- [仓库服务](../../../client/lib/core/plugin/plugin_repository_service.dart)的 `subscribe(repoUrl)` 由本机显式订阅或刷新 HTTPS 索引。同一规范化仓库地址只接受最新订阅请求的响应，退订立即作废在途请求，写盘前在串行区内复核请求代数。脚本须同源，下载禁用重定向。索引包含重复 ID、缺失字段或无效地址时保留上次有效订阅。
- `ensureInstalled(repoUrl: ..., pluginId: ...)` 统一检查启用状态。`local://custom` 核对本机登记 ID，远端仓库按订阅快照、插件 ID、版本与脚本地址复用本机缓存，缺失时下载。安装和升级在下载前记录登记代次，在串行区内、执行脚本及写缓存前复核授权和代次。同版本退订重订也会使旧下载失效。漫画解析返回前再次复核。调用方负责对返回的运行时执行 `dispose()`。
- [播放与同步](player-sync-client.md)通过 `PluginRepositoryService.resolve(SharedMediaDescriptor)` 自动安装已订阅的缺失插件、调用 `getPlayUrl` 并释放上下文。未订阅时抛出 `RepositoryNotSubscribedError`（兼容 `StateError`），订阅须由本机明确发起。安装或解析失败时会话上报暂离，只有成功定位和暂停后才可发送 `CLIENT_READY`。注入方负责释放仓库服务。
- [演示源](../../../plugins-repo/examples/mock_vod_demo.js) 1.2.0 保留 `bbb_demo_ep1`、`sintel_demo_ep1` 首集坐标。Big Buck Bunny 主线 3 集、备用线 2 集，Sintel 正片与制作花絮共 2 集，Tears of Steel 1 集。8 个逻辑集号各自解析到独立的公网流，播放格式以 `getPlayUrl` 返回的 `format` 为准。未知影片与集号会报错。已订阅的客户端需刷新仓库索引以获取新版本。
- [MacCMS 模板](../../../plugins-repo/templates/maccms_v10_template.js) 2.1.0 需配置站点与 Referer。集号格式为 `vod_id:原始线路下标:原始集下标`，下标从 0 起，在过滤无效条目前确定。界面的 `line_index` 可能与原始下标不同。线路以地址组为准，缺名时按原序号补名，空封面返回空字符串。每端取流时重新请求详情并查找该集，旧直链集号须重新选集。接口失败、缺失影片或分集均报错。

## 离线验证
在根目录执行 `node --test plugins-repo/test/*.test.js`。在 `client/` 执行 `flutter test test/core/plugin`。测试用 CMake 和本机 C/C++ 工具链（Windows 用 Ninja）从已安装的 quickjs_engine 构建原生桥，或通过 `LIBQUICKJSC_TEST_PATH` 指定预构建库。测试向真实脚本注入固定响应和内存存储。
