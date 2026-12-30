---
title: 客户端播放与同步
paths:
  - "client/lib/core/player/**"
  - "client/lib/core/sync/**"
---

# 客户端播放与同步

> **读取时机**：修改播放器生命周期、会话切换、对时或进度校正时

## 播放器与会话
- [LocalPlayerController](../../../client/lib/core/player/local_player_controller.dart) 复用调用方持有并最终释放的 `media_kit` 播放器。独看通过 `openAndPlaySolo` 使用原有 `ResolveStreamCallback`，或通过 `playResolvedMedia(descriptor, repository: repository)` 调用本机[插件服务](plugin-sdk.md)，将地址和原始请求头交给 `Media`。插件播放成功后立即保存逻辑坐标，包括零进度首播。首次从零播放允许时长未知，续播定位和同步准备需要可用时长。
- [LocalHistoryStore](../../../client/lib/core/player/local_history_store.dart) 沿用 `SharedPreferences` 的单键 `cadence_solo_last_media`，通过单次原子 `setString` 在同一 JSON 记录中保存最近一集的逻辑坐标、毫秒进度与显式布尔分级 `is_adult`（`true`/`false`），不再写入或删除独立布尔键。每 8 秒、播放状态切换、手动定位、换片及停播/释放时经控制器实例串行队列落盘，退出播放页刷新历史及续播起播前等待该队尾及在途最近历史 IO 完成（`flushPendingHistoryPersist` 与页面 `_historyIoQueue`），起播跨等待后复核代次、路由、可见性与带所有权/目标签名的单飞请求（仅合并仍有效的同目标连点，过期请求或显式新意图递增代次接管），避免旧进度覆写新进度、撤权后迟到起播、路由叠加或丢弃有效新点击；起播前门控与流解析阶段零历史写入副作用，仅在独看媒体实际装载打开并提交播放时（`onSoloMediaOpened`）经 `_historyIoQueue` 串行写入观看历史并单调标记受限影片，同播放页直接切集时在旧流实际交出播放器的瞬间捕获上一集真实最终坐标（保真前后定位）与受限分级并一并串行合并，解析中途退出或失败绝不覆盖既有进度或挤掉旧记录；`LocalHistoryStore`、`SoloHistoryController` 与 `RecentActivityStore` 按 `SharedPreferences` 实例维护永不删除的状态协调器（含不可复用的单调 `writeSeq`、`commitEpoch`、在途写集合 `inFlightWriteIds`、交叠重写标志 `needsOverlapRewrite`、跨列表与活动两键冷读水合且冻结的持久化时钟下界 `persistedFloorMs`、已确认落盘标记 `hasConfirmed`/`lastConfirmedEncoded`、最新目标快照、待补写脏态与永久单调受限集），所有视频与漫画活动写路径（`recordWatch`、`ComicHubController` 阅读保存、`RecentActivityStore.record`、`syncSingle` 与 `syncBatchOrdered`）在首次 `await` 前统一同步预留连续单调票据（`wallMs` + `seq`）并严格共用同一公式 `max(wallMs, persistedFloorMs) + seq`（漫画控制器不再把已含 `seq` 的时间戳回传为 `minTimestampMs`，彻底杜绝二次膨胀与刷新/混排倒挂，既抗设备时钟回退且缺少单键场景，又严格保持跨调用先后序与首页全部/收藏跨媒体混排顺序），随后在零 `await` 同步临界区内基于权威条目按剧集逻辑键增量合并并保序截断至 10 条（避免并发不同集互抹或迟到旧调用反压更新提交），显式校验 `setString` 返回值与异常，失败时输出不含标题/URL 的脱敏诊断并保留待写状态，跨 `await` 写入、自愈写或交叠收敛确认写前均以 `identical(await SharedPreferences.getInstance(), boundPrefs)` 校验实例身份（平台单例替换后立即中止、对新后端 0 写入）；`LocalHistoryStore`、`SoloHistoryController`、`RecentActivityStore` 与同偏好实例上的 `LocalComicStore`、`VideoPreferencesStore`、`RoomPreferencesStore` 共用按 `SharedPreferences` 实例绑定的协调器 `SharedPrefsSyncCoord`（维护跨全储键共享提交纪元 `anyStoreCommitEpoch`、历史与辅助存储分离的提交纪元及在途写计数 `historyInFlightWrites`/`otherStoreInFlightWrites`、配对历史双键后端存在标记 `recentListHadNonNull`/`recentActivityHadNonNull`、漫画/视频偏好/房间偏好的按令牌有序在途列表 `AuxStoreInFlightTracker` 与已确认权威快照、写后缓存自愈标记 `needsPostWriteCacheSync` 与重试耗尽漂移标记 `cacheDriftedByExhaustedReload`）：独看单键/列表/活动读写入口在存在既往后端态或跨键提交且无在途写入时均走有界可线性化的 `syncWithBackend`（核验 `prefs.reload()` 后单例身份且 `anyStoreCommitEpoch` 未被期间任何独看/活动/漫画/视频偏好/房间偏好新提交或协调清空推进、且 `activeInFlightWrites == 0`，否则丢弃旧快照重查或在途让位），漫画、视频偏好、房间偏好（含 `LocalComicStore.reset()` 失败）及协调清空部分失败的恢复统一经 `reloadAfterKeyFailure`（按存储键分别维护 `activeComicFailureRecoveries`/`activeVideoPrefsFailureRecoveries`/`activeRoomPrefsFailureRecoveries` 防止本键并发读取误消费尚未恢复的脏缓存且不掩盖其他键或已落盘在途写；他键在途时重载恢复失败键缓存并置 `needsPostWriteCacheSync` 待末笔写入排空整表自愈，全部 4 处协调器 `prefs.reload()` 返回当即（`await isBoundPrefsActive(prefs)` 之前）只要跨键提交纪元已推进或仍有在途写入、以及异步身份核验返回后观察到纪元推进准备重查或进入二次 `syncWithBackend` 前均同步补齐 `activeStaleReloadRetries` 并在 `finally` 配对释放，使保护全程无缝覆盖从首次重载交回共享缓存经异步身份核验直至二次同步或移交 `needsPostWriteCacheSync` 完成，无在途时走可线性化 `syncWithBackend`），且无论最后一笔历史或辅助写入成功还是失败（含 `LocalHistoryStore.saveWithAdult` 返回 `false` 或抛 `StateError`），只要全部在途写入归零且存在排队的 `needsPostWriteCacheSync`，均在异常向外传播前经 `drainPostWriteCacheSync` 完成延迟整表同步与 `_notifyPostSyncListeners` 通知（保留原始异常与失败语义），全仓 `client/lib` 在 `SharedPrefsSyncCoord` 外零裸 `prefs.reload()` 调用；三个辅助存储的重叠写入均按单调令牌登记进有序在途列表，仅当在途尾令牌严格大于最新已提交令牌（`inFlight.last.token > _latestCommittedToken`）时视为存在更新的未确认在途写（其中 `LocalComicStore` 始终优先经跨键 `anyStoreCommitEpoch` 可线性化循环的 `probeComicBackendRaw` 实查底层真实已落盘态并在写前复核 `latestStartedToken`/`latestCommittedToken` 防止多库并发覆盖中间进度，晚返回时同步收敛整表缓存；仅在无未确认漫画写且 `activeComicFailureRecoveries > 0` 时直接采用 `lastConfirmedComicRaw`），若较新写入或 `LocalComicStore.reset()` 已提交成功则优先读取已确认快照（含 `reset()` 确认空态），任一写失败时精确摘除对应令牌立即回落到剩余有效在途值或已确认快照（绝不残留被拒值污染后续读取或无关保存），若同键发生并发重叠且旧令牌后提交成功，在在途列表排空并核验单例身份后立即经 `syncWithBackend` 收敛使同实例与冷读完全一致；已加载的 `LocalComicStore` 每次 `load()` 与读改写前均按协调器当前有效快照（含 `reset()` 确认空态）刷新内存书架与偏好，迟到旧令牌回执绝不用旧快照覆写实例状态；`RoomPreferencesController.update` 与 `VideoPreferencesController.update` 维护单调更新序号、在途计数与批内重叠标记，迟到旧回执绝不回写旧值，重叠批排空时无论最新写入成功或失败（失败路径在保留原异常的同时）均经 `_store.load()` 发布最终收敛值，并订阅 `SharedPrefsSyncCoord` 延迟整表同步回调（`dispose` 时注销）在跨键推迟同步完成后立即收敛通知；`RoomPreferencesStore.save` 与 `load` 共用 `_readEffectiveRaw` 有效基线判定字段差异，避免旧重载回滚缓存时改回原值被误跳过；当 `historyInFlightWrites > 0` 时 `syncWithBackend` 不触发重载并直接返回 `deferredToInFlight`，而当仅辅助存储存在在途写入（`historyInFlightWrites == 0 && otherStoreInFlightWrites > 0`）且历史键缓存出现可疑空值（`hadNonNullOnBackend && raw == null`）时，通过 `_verifyAmbiguousHistoryAgainstBackend` 实查底层平台真实状态并标记 `needsPostWriteCacheSync`（既精准识别真实外部 `prefs.clear()`/`remove()` 以 0 次复活写入淘汰旧态，又彻底免疫陈旧空快照误删已提交进度或降级成人保护；在途辅助存储读取按 `hasNewerInFlight` / `lastConfirmed` 顺序取值，提交完成后自动整表自愈缓存）；当 `syncWithBackend` 返回 `deferredToInFlight` 时，历史三键按 `inFlight`/`dirtyPending`/`hasConfirmed`（含确认空态 `hasConfirmed == true, lastConfirmedEncoded == null`）优先序、辅助存储按 `hasNewerInFlight`/`lastConfirmed` 读取并在空闲时自动自愈缓存；当 `syncWithBackend` 收敛且配对历史双键真实后端均为空且任一键曾有后端数据（或本键 `hadNonNullOnBackend && refreshedRaw == null`），联动淘汰双键旧确认、待补写脏态与受限缓存并记为确认空态；协调清空入口 `SoloHistoryController.clearHistory` 在每次 `prefs.remove` 前复核单例身份（平台切换后立即中止、对新后端严格 0 删除），仅将返回 `true` 的键置为确认空态（`hasConfirmed = true, lastConfirmedEncoded = null`，使交错挂起的旧 `getAll()` 即使伴随辅助写在途也绝不复活已清空历史），任一键返回 `false` 时保留未删键内存态、经 `reloadAfterKeyFailure` 恢复缓存并抛出 `StateError`；平台边界说明：在操作开始前已完成的外部 `prefs.clear()`/`remove()` 及协调清空 `clearHistory`/`persistEntries([])` 均保证绝不复活历史，但 Flutter 非事务性 `SharedPreferencesStorePlatform` 缺少 CAS，无法观测恰好在最后一次 `getAll()` 挂起窗口内并发执行的未通知原生 `prefs.clear()`/`remove()`（应用 `client/lib` 自身除协调清空入口外不直接清空历史三键）；播放器及单键写盘查询同片受限标记（`isMarkedAdultInRecentHistory`）均经 `SharedPrefsSyncCoord.syncWithBackend` 并按统一权威基线查询 `SoloHistoryController` 的有效待补写分级与已确认状态（含清空后的确认空态），既防止拒写未补盘前被整表重载抹掉而触发受限自动续播，也确保成功清空后重存的普通记录不被旧列表缓存误拦；每次 `await` 返回后、任何写盘前均以 `identical(await SharedPreferences.getInstance(), boundPrefs)` 强制复核单例身份（`resetStatic()` 换平台后立即中止，对新平台严格 0 次 `setValue` 写入）；旧写交叠或写前重载漂移时发起受上限保护的收敛/缓存自愈确认写（失败保持脏态待重试）。读取 `loadRecord()` 时，若 JSON 内嵌布尔 `is_adult` 则直接以此为准（免疫残留旧键），缺失或非布尔值时回退读取历史遗留布尔键 `cadence_solo_last_media_adult`；同影片（`repo_url` + `plugin_id` + `media_id`）切集或结合 `cadence_solo_recent_history_v1` 时单调继承 `is_adult: true`。独看非重试起播优先使用显式正数起点；隐式续播入口（`allowAutoResume: true`）起点为 0 且 `rememberSoloProgress` 开启时按完整坐标匹配自动续播，播放页选集抽屉明确选集/重选当前集传 `allowAutoResume: false` 直接从 0ms 起播并持久化 0ms（含无仓库本地解析分支，且解析/开流失败后点击重试沿用原起播意图）；但 `showNsfw == false` 且该记录或同片最近历史标为 `is_adult: true` 时归零并跳过受限续播。损坏记录会输出不含原文的诊断并允许从头播放；底层写入返回 `false` 时，直接调用 `save` / `saveWithAdult` 抛出 `StateError`（零部分落盘），播放层 `_persistLocalProgress` 捕获 `StateError` 记录诊断而不中断播放。共看起点由房间指定。
- [SyncSessionController](../../../client/lib/core/sync/sync_session_controller.dart) 管理可选的房间连接、成员、暂离和屏障状态。创建与加入由 [SpaceApiClient](../../../client/lib/core/sync/space_api_client.dart) 处理，心跳与重连由 [WsClient](../../../client/lib/core/sync/ws_client.dart) 处理。共享续播取自[服务端快照](sync-server.md)。
- 创建会话时将提供播放器 `resolveStream` 的同一插件中心传给 `videoCatalog`。房间换片与独看转房间共用[发包授权检查](plugin-sdk.md)，在异步授权结束和同步监听器返回后复核来源，失效时提示检查订阅或启用扩展。

## 内存缓冲和下一集

- [VideoBufferConfig](../../../client/lib/core/player/video_buffer_config.dart) 按移动端与桌面端配置 mpv。省流、均衡、流畅三档的前向与后向总预算依次为移动 24、48、88 MiB，桌面 36、96、176 MiB。启动按均衡档创建唯一播放器，偏好恢复、切档和 Android 后台切换串行写入原生属性。禁用磁盘缓存，网络超时 15 秒，lavf 对断流和连接失败重连，单次重连延迟上限 5 秒。Android 暂停时两个预读时长置零，恢复时取最新档位。
- [视频偏好](../../../client/lib/core/storage/video_preferences_store.dart) 沿用 `cadence_video_preferences_v1`。缺失 `buffer_profile` 时用 `standard`，缺失 `preload_next_episode` 时开启。播放页监听 `bufferedPosition`、`isBuffering`、`bufferingPercentage` 和连续播中缓冲 5 秒后的 `isStalled`。锁屏时仅显示只读提示。解锁后可用 `retryCurrentStream` 在原播放器重新解析、定位并保持实际倍速。重试复用开流代次，退出页面、显式定位和换片会作废待完成的重试。同集远端播控接管重试时，保留已成功重开且仍获授权的流，按房间最新位置与播停状态执行。
- 播放页从同一影片和线路提供下一集逻辑坐标，调用 `prefetchNextEpisode`。时长至少 60 秒且进入最后 60 秒或达到 85% 时，[单槽预解析](../../../client/lib/core/player/video_stream_prefetcher.dart) 保留直链与请求头 90 秒。共看发起方保留匹配的槽，收到服务端 `LOAD_MEDIA` 后消费。消费前复核仓库、插件、影片、线路、集、登记代次、可见性与 `checkPlaybackAuthorization`。失败按未命中处理，直链和请求头只在本机内存中传递。
- 换片、切漫画、退房、退出播放页、停用预解析、撤权与到期时清槽，取消该槽专属的 `CancelToken` 并释放运行时。`getPlayUrl` 和 `getStream` 将令牌传至脚本发起的 HTTP 请求，共享 Dio 的其他请求继续执行。
- 在平台 `open(play: false)` 前绑定流授权并监听仓库和来源变化。旧版空 `repo_url` 绑定实际选中的仓库、插件 ID、启停状态与登记代次。更换首选来源、停用、卸载、退订或隐藏成人源立即撤权，普通源切换 NSFW 可见性时仍可播放。
- 撤权或装载未能提交时，控制器拒播并用 `player.stop()` 清空平台播放列表。迟到的失败只清理本次装载。播放按钮、双击、空格键与房间起播统一通过 `LocalPlayerController.play` 复核当前流。失权后本地提示重新选集。同 ID 重装后须重新解析。
- 已提交的当前房间视频撤权时，`onStreamRevoked` 通知会话记录 `MediaFailure.resolutionFailed`，上报一次 `DETACHED` 并保持连接。服务端可立即改选时间基准端，接收其进度并向其余连接广播 `SYNC_TICK`。准备中的装载由当前代次的准备失败路径负责上报。

## Android 视频输出

播放页沿用 `media_kit_video` 1.3.1 的默认 `VideoController`。Android 使用 `vo=gpu`，模拟器即使设置了 `hwdec=no`，视频输出仍需创建 EGL 上下文。初始化失败时 mpv 可能关闭视频轨（`vid=no`），播放时间仍会推进。

仅在 Android 原生播放器上，`LocalPlayerController` 从 `stream.log` 捕获首条 `vo/gpu` 或其子模块的 `EGL_BAD_ATTRIBUTE`、`Could not create EGL context` 或 `Failed initializing any suitable GPU context`。此时开始观察 mpv 的 `vo`。首次通知和 Surface 重挂后插件写回 `gpu` 时，依次设置 `vo=mediacodec_embed`、`hwdec=mediacodec`、`vid=1`，在原 `Player` 上重新启用视频轨。Surface 分离时的 `null` 和降级自身产生的通知均跳过。控制器释放时注销监听。

若首次降级前已完成续播或同步定位，视频轨失效可能让进度归零。降级时先记下当前进度，进度已归零时使用本集起点。等待 `vo-configured=yes` 期间，同集新定位优先。用户拖动直接更新目标，包括显式跳回零点。远端显式 `SEEK` 与用户拖动都通过 `seekTo` 更新待恢复目标，即使原始进度为零也会执行跳转。其他远端操作中，控制器利用 `media_kit` 1.2.6 每次定位发出的 `completed=false` 区分定位与单纯暂停或调速，优先记录操作完成时的新进度。若位置通知晚到，输出就绪时再读一次。远端命令仍在执行或新进度尚未上报时，交由该命令完成定位，跳过旧目标。

输出就绪后，恢复定位最多执行一次，沿用播放器当前的播放或暂停状态。内部定位经过 `runRemoteAction`，在执行期间及最后一个重叠操作结束后 350 ms 内抑制回发，只有用户主动定位才调用 `onUserSeek`。换片或后续 Surface 重挂时跳过旧起点。模拟器上首次定位可能落在目标之后的关键帧。

此策略依赖 Android MediaCodec 能解码当前片源。API 36 x86_64 模拟器上，Sintel MP4 和 Big Buck Bunny 720p HLS 可出帧，Big Buck Bunny 1080p HLS 冷启动仍可能阻塞在模拟器 H.264 解码器等待输出缓冲区的调用中。

## 空间凭证与共享续播

- 中转服基地址可包含多级路径。客户端去掉首尾空白和末尾斜杠，再追加 `/api/v1/space/create`、`/api/v1/space/join`、`/api/v1/space/summaries`、`/api/v1/space/leave` 或 `/ws`。例如 `https://relay.example/a/b/` 对应 `wss://relay.example/a/b/ws`。凭证读写、查询和删除沿用相同规则，旧记录可直接重连，同一主机的不同路径分别保存。
- 将同一个 [SpaceCredentialsStore](../../../client/lib/core/sync/space_credentials_store.dart) 通过 `credentialsStore` 注入 `SpaceApiClient` 和 `SyncSessionController`。默认用 `SharedPreferences` 明文保存，可用 `preferences` 注入内存实现。每个中转服地址与空间 ID 组合保留最近一次身份，`save` 更新后排在最前。`load` 和 `delete` 需要 `serverBaseUrl`、`spaceId`。删除最后一条时移除存储键。读旧凭证时仅净化房间名、描述、主持人昵称与媒体展示文本，保留各房间身份和最近活动顺序。
- 创建或加入成功后，HTTP 客户端在返回前保存原始凭证、空间类型与名称、昵称、邀请码和更新时间。写入失败时从 `SpaceSaveException.credentials` 取回已签发身份，重试保存。会话也在 `attachSpace` 异步保存，失败时保留连接，通过 `credentialsSaveError` 和 `latestNotice` 提示。禁止记录令牌、邀请码和含凭证的 WebSocket URL。
- 房间列表按同一中转服基址每批最多 32 间拉取摘要。鉴权成功的摘要通过 `updateMetadata(touchActivity: false)` 原位更新，保留列表顺序和 `updatedAtMs`。主动进入房间或交互时刷新活动时间并置顶。
- 退出仅接受 HTTP 200、`ok: true` 和布尔值 `removed`。成功后清理本机记录，`removed: true` 表示同时注销多人房席位。负响应、缺字段、代理 401、旧服缺少接口及网络失败均保留凭证，用户可重试或明确选择「仅从本机移除」。
- 冷切空房后暂停旧视频并隐藏原画面，保留播放器实例。选片前屏蔽本机播控、进度上报和下行时间轴事件。显式热建房按当前独看进度发起换片。发起续播或换片时立即清除本机 `ALL_OFFLINE` 提示并通知监听者。若同步监听期间授权失效导致本地取消换片，同一房间的同一播放代次恢复原暂停原因并提示来源不可用。已发包后遭拒控时按服务端快照恢复。
- `loadLatestDuo(serverBaseUrl: ...)` 返回最近双人的 `SavedSpace`，可省略地址跨服查询。`lastMedia` 以逻辑坐标及 `startPositionMs` 提供预览，来自加入响应、房间快照、换片、定时起播和双方的播放控制。`reconnectLatestDuo` 直接用原中转服、空间、设备和令牌挂载 WebSocket，跳过邀请码。返回 `true` 表示已启动连接，缺少记录、未配置存储或读取期间会话已切换时返回 `false`。实际播放等待服务端快照。

## 热升级与热卸载
1. `attachSpace` 按需创建双人或多人连接。热升级发起端收到首个 `ROOM_SNAPSHOT` 时，以当前集和此刻的播放位置构造 `LOAD_MEDIA.start_position_ms`。可选展示字段 `episode_title` 为空时省略。普通加入采用快照的 `position_ms`，暂停态定位后保持暂停。
2. [SharedMediaDescriptor.sameEpisode](../../../client/lib/core/protocol/ws_models.dart) 同时比较仓库、插件、媒体、线路和集 ID。相同坐标复用原流前，仓库服务复核插件开关和订阅索引中的登记，或本地脚本是否仍存在。撤权时上报暂离，跳过 `CLIENT_READY`。其余坐标重新解析。换片或加入正在播放的房间时，定位暂停成功才发 `CLIENT_READY`，等待 `PLAY_AT` 定时起播。等待时长超过 15 秒或解析异常时提示重试并上报暂离。
3. `SPEED` 只更新实际倍速，定时起播时采用最新倍速。活动屏障在收到 `PLAY_AT` 前继续等待。迟到成员就绪后若收到同一装载代次、同集且已结束缓冲的暂停快照，直接定位已准备的流并结束等待，随后的 `PLAY` 可立即启播。已排定起播时，`PLAY`、`PAUSE` 或 `SEEK` 可取代定时器，同时结束等待并清空屏障进度。
4. `HOST_ONLY` 下普通成员暂停时进入 `DETACHED`，只影响本机。`RESYNC_ME` 请求单播追平。暂时断线走重连，主动退出走 `detachToSoloMode`，取消订阅、连接和播放定时器，恢复基速并继续独看。退出、新快照或换片会使旧的异步准备结果失效。
5. 返回首页时，播放页在路由弹出的当帧调用 `stopPlayback`，使在途开流失效，暂停、静音、清空播放列表并恢复音量。首页保留保存失败的重连凭证，静默断开同步并等待停播完成。同路由切漫画仍挂起视频，切回同集可复用。应用进入后台时通过 `pauseForAppBackground` 暂停本机，避免向房间误发 `PAUSE` 或 `DETACHED`。
6. 替换路由时，新播放页在首帧接管共享播放器。旧页仅在仍持有播放权时执行断连和停播。退出时清除后台挂起，原生开流晚于停播返回且尚无新流接管时再次卸载。跨媒体静音完成后恢复原音量，重入页的静音按钮按用户音量显示。[路由与生命周期回归](../../../client/test/features/watch_room/watch_exit_audio_regression_test.dart)和[原生时序回归](../../../client/test/core/player/player_exit_audio_stop_test.dart)覆盖这些交错顺序。

房间视频因进入后台而暂停时，恢复前台后发送一次 `ONLINE` 和 `RESYNC_ME`。等待服务端定向 `PLAY_AT` 起播或暂停态 `SEEK` 定位期间，播放按钮不会回发旧进度。手动暂停与暂离仍由用户恢复，等待起播屏障的成员走原有的 `CLIENT_READY` 流程。

房内换片和换漫画提交时复核扩展授权及控场权。切换请求保留当前暂离状态，收到有效 `LOAD_MEDIA` 后由 `_resetPlaybackSync` 清理上一代同步状态。视频回传服务端装载代次，发送计数与接收序号分开维护。长按快放只改变 `temporarySpeed`，同步校正采用实际倍速，失权时立即恢复 `baseSpeed`，由服务端通知其余成员。

他人发起视频换视频时，服务端保留原有 `DETACHED`。暂离端在当前代次准备成功、授权仍有效后，通过原连接先发 `PEER_STATUS(ONLINE)` 归队，再发 `CLIENT_READY`。屏障已结束时，服务端向迟到端单播 `PLAY_AT`，成员状态仍为 `READY`，客户端在定时起播时回报 `ONLINE`。本人发起换片或从漫画切回视频时，服务端已重置视频屏障成员状态。

视频准备成功后，客户端保留本集和 `media_seq`，直到收到有效的 `PLAY_AT`。在后台完成装载的成员回到前台后点击追平归队。已发送 `CLIENT_READY` 的成员在等待期间切入后台，可能错过屏障起播。播放页合并连续的后台状态，每次进入 `resumed` 时自动复核代次、当前集和授权，再按上述流程归队并补报就绪。屏障仍活动时服务端将该成员计入已就绪集合，屏障已结束时只触发一次定向追平。收到当前集的起播指令时立即清除记录，定时起播前再切换前后台也不会重复请求。装载失败、撤权报错、换片、快照或退出同样清除记录。

屏障起播消息仍在传输时，补报就绪可能带来第二条 `PLAY_AT`。客户端在本次装载排定首次起播后忽略后续起播指令，即使期间调速或锁房推高了房间序号。用户主动发送 `RESYNC_ME` 后可再接受一次序号等于或高于上次起播的定向追平。等待期间收到的 `SPEED` 只更新倍速，保留追平请求。新的本地播控、远端 `PLAY`、`PAUSE`、`SEEK`、撤权或换片会取消这次追平等待，播放、暂停和跳转也会取消已排定的追平。

应用启动时，`SpaceApiClient` 与会话共用一份凭证存储，插件中心与会话共用一份 `PluginRepositoryService`。独看首播、切集与远端换片都在本机解析。新装客户端默认片库为空，通过扩展中心安装或导入片源。

准备失败时会话上报 `DETACHED`，`mediaError` 提供逻辑坐标、原因类型和 `MediaFailure` 分类（未订阅、解析或加载失败、超时）。此时点击重试会以原身份重新挂载，按最新房间快照准备媒体，避免向全房间广播换片。普通暂离追平仍使用 `RESYNC_ME`。下一次准备或退出时清除错误。

## 防回环与时钟校正
- 所有远端播放、暂停、跳转和调速经过 `runRemoteAction`。执行期间和最后一个重叠操作结束后 350 ms 内，`inRemoteGuard` 抑制播放事件回发和定时进度上报。
- [ClockSync](../../../client/lib/core/sync/clock_sync.dart) 以发送、接收时刻的中点估算偏移，丢弃负往返时间及超过 30 秒的样本。保留最近 5 次有效采样，满 3 次起排除往返时间最长的一次，取余下偏移的中位数，偶数个取中间两项的均值。
- 原生播放器在屏障定位后等待已缓冲位置达到起点后 1500 ms，再发 `CLIENT_READY`。额外等待最多 3 秒，准备累计达到 9 秒时结束额外等待，按服务端 `PLAY_AT` 定时起播。暂停快照直接恢复位置。
- 仅时间基准端发送 `PROGRESS_TICK`，缓冲期间停发。播中连续卡顿 1200 ms 上报一次 `PEER_STATUS(BUFFERING)`，恢复后回报 `ONLINE`。缓冲期间忽略平台被动播放状态变化，用户显式播控经 `onUserPlayPause` 单次传递。有控场权时手动暂停发送 `PAUSE`，普通跟随者手动暂停转为 `DETACHED`。
- 跟随端按 `SYNC_TICK` 的锚点和实际倍速估算目标。偏差达到 300 ms 时落后用 1.05 倍、超前用 0.95 倍，同向偏差回到 200 ms 内恢复实际倍速。落后达到 2000 ms 用 1.08 倍，持续 3 秒、落后超过 4500 ms 或超前超过 2000 ms 时硬跳。缓冲中及恢复后 1500 ms 暂缓硬跳，已上报的连续卡顿落后超过 6000 ms 时允许一次紧急追平。显式播控与定时起播优先。
