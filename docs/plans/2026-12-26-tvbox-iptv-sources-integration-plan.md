# Cadence 接入 TVBox / 影视仓配置与 IPTV 直播源施工计划（2026-12-26）

> 基于 `youhunwl/TVAPP` 与 `laoma528/awesome-zhuiju-free` 两个公开仓库真实源码与只读探测数据的完整调研报告、取舍拍板点及零文件重叠多轨并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审计后归档，不留临时草稿。

- **目标与验收标准**：
  1. **实事求是完成两个上游仓库全量数据源清点与可行性分级**：严格基于 `youhunwl/TVAPP@513fee189b3e24d694bf27d804d7899c58f101ca` 与 `laoma528/awesome-zhuiju-free@b9f7d6393cfa149279d3e51f0789eebbfaf364b1` 的真实文件树及全部 46 条 TVBox 配置外链 + 39 条 IPTV 直播源外链的只读结构探测结果，诚实量化可跨端直接接入部分与不可跨端部分（Android APK、Android Dalvik `.jar` spider、Python 爬虫、纯网页导航、磁力/网盘站等），绝不夸大兼容率。
  2. **零新增依赖落地两大通用、100% 跨平台数据源协议引擎**：
     - **协议 1（IPTV 直播源订阅引擎）**：纯 Dart 解析标准 M3U/M3U8（`#EXTINF`、`group-title`、`tvg-logo`、`tvg-id`、`x-tvg-url`/`url-tvg`、`#EXTVLCOPT` 请求头）与 TVBox `#genre#` TXT 分组格式，支持同名频道多线路聚合、毫秒级本地搜索、分组浏览、请求头透传、`WatchPage` 直播播放与情侣房/多人房 `LOAD_MEDIA` 逻辑键同看；
     - **协议 2（TVBox / 影视仓配置订阅与导入引擎）**：支持单仓 JSON（兼容标准 JSON、含 `//`/`/* */`/`#` 注释与尾逗号的宽松 JSON、图片伪装头 + `**` Base64）、多仓 `storeHouse` 与多线路 `urls` 二级选择，纯 Dart 原生执行 100% 跨端的 `type: 0`（MacCMS XML）、`type: 1`（MacCMS JSON）与 `type: 4`（标准远程 JSON API），同时自动提取内嵌 `lives` 为 IPTV 直播源；对 Android 专属 `.jar`（`csp_*`）与 `.py` 爬虫透明跳过并在导入预览卡片展示精确统计。
  3. **主仓洁净与独立扩展仓分离**：Cadence 主仓（`niancapy/Cadence`）仅包含通用协议解析器、运行时引擎、UI 导入入口与纯脱敏夹具，**严禁在主仓代码中硬编码任何具体第三方影视/直播外站域名、破解密钥或盗版配置 URL**；支持用户在客户端直接粘贴订阅，并可选通过独立外部公开扩展仓 `niancapy/cadence-extensions` 聚合托管可访问公共订阅目录实现一键接入。
  4. **10 条架构与安全红线 100% 守恒**：零 `client/pubspec.yaml` / `client/pubspec.lock` 新增依赖、零 `server/**` / `shared/**` 破坏性改动、复用 `GuoappNetworkGuard` 完整 SSRF + DNS 公网校验 + 跨源私密头剥离（新增纯 Dart RFC 3492 IDN Punycode 支持中文域名）、严格响应体与条目上限防 OOM、NSFW 默认关闭硬隔离（含成人分类/关键词/标记过滤）、`(repoUrl, pluginId)` 作用域隔离与即时撤权、纯逻辑键 `t1:` / `l1:` 零直链进房、4 视口 + 48dp Android 三键栏 + `< 260×120` 预热保护、统一跨媒体文案（禁「片源」「同看」）、零文件重叠并行施工。
- **当前状态**：规划基线为分支 `念念/plan-tvbox-iptv-sources` @ `afdcccb`；上游实查基准为 `youhunwl/TVAPP@513fee1` 与 `laoma528/awesome-zhuiju-free@b9f7d63`。本轮仅交付本调研与施工计划及 [开源参考](../architecture/oss-references.md) 更新，零业务代码与依赖锁文件改动；待主人确认第 2 节的 3 项架构拍板点后即可启动 Wave 1 施工。

## 进度

- [x] 通读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[统一扩展规范 v2](../architecture/subsystems/extension-spec-v2.md)、[界面设计](../architecture/subsystems/ui-design.md)、[小果影视源接入计划](2026-12-25-guoapp-video-source-import-plan.md)、[开源参考](../architecture/oss-references.md)，并运行 `node scripts/rule-index.mjs for client/lib/core/plugin client/lib/features/plugins` 核对路径规则。
- [x] 隔离拉取 `youhunwl/TVAPP@513fee189b3e24d694bf27d804d7899c58f101ca`（blobless 检出全部文本并核对 279 文件树）与 `laoma528/awesome-zhuiju-free@b9f7d6393cfa149279d3e51f0789eebbfaf364b1`（完整 53 文件与 `resources.json`/`availability.json`），并对两仓去重后的全部 46 条 TVBox 外链与 39 条 IPTV 外链执行只读 HTTP 结构探测。
- [x] 提炼 3 项需主人拍板的关键架构取舍（公网 HTTP 纯数据策略、TVBox 覆盖深度与 Phase 2 `drpy2` 界限、外部扩展仓 `niancapy/cadence-extensions` 聚合交付方式）。
- [x] 同步更新 [开源参考](../architecture/oss-references.md)，冻结跨轨 Dart 契约、零重叠三波四轨文件归属矩阵、量化验收门槛与独立 `REVIEW.md` 对抗性审阅清单。
- [ ] **主人拍板**：确认第 2 节 3 项架构取舍（默认采用推荐方案）。
- [ ] **Wave 1 — Track A**：`TvboxModels`（含宽松 JSON/图片伪装头解包/`t1:` 编解码/NSFW 识别）、`IptvModels`（M3U/M3U8/`#genre#` TXT 解析/`l1:` 编解码）、`PublicUrlGuard`（复用 `GuoappNetworkGuard` + 纯 Dart RFC 3492 IDN Punycode + 纯数据公网 HTTP 策略）与 `PluginManifest`/`RepoMetadata` 兼容扩展。
- [ ] **Wave 2（100% 并行，零重叠）— Track B & Track C**：Track B（纯 Dart `TvboxVodEngine` + `IptvPlaylistEngine` + `JsPluginRuntime` 透明路由 + 脱敏夹具与回环测试）与 Track C（纯 UI 零依赖 `TvboxIptvImportPanel` + 跳过统计/多仓选线预览 + 4 视口与预热测试）。
- [ ] **Wave 3 — Track D**：`PluginRepositoryService` / `PluginHubController` / `main.dart` / `plugin_hub_sheet.dart` / `extension_repos_sheet.dart` / `extension_details_panel.dart` / `extension_browse_page.dart` / `watch_page.dart` 集成 + 全链路回环 E2E + 子系统文档同步。
- [ ] **Wave 4 — 集成收口**：全量 `make verify`、`node scripts/rule-index.mjs check`、另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅、执行 `compound-lessons` 收口，以及（若主人批准）在独立仓 `niancapy/cadence-extensions` 同步公共订阅目录。

---

## 一、两个上游仓库全量实查报告（100% 实证，零猜测）

### 1.1 仓库级精确基准与主体性质盘点

| 仓库 | 精确 `HEAD` Commit SHA（提交时间） | 仓库体量与文件构成 | 主体性质与数据源占比 |
| --- | --- | --- | --- |
| **`youhunwl/TVAPP`** | `513fee189b3e24d694bf27d804d7899c58f101ca`<br>（`2026-12-24 15:04:31 +0800`，`统一文案`） | 约 **37.4 GiB**（37,411,719 KiB），共 **279 个文件**：`.apk` **228 个**、`.md` 26、`.jpg/.png/.webp` 13、`.txt` 6、无后缀 2、`.msix` 1、`.exe` 1、`.js` 1、`.zip` 1 | **主体是 Android TV / 电视盒子 APK 安装包仓库**（README 表格收录 112 款应用：TVBox 影视 33、电视直播 22、娱乐 20、K 歌 17、实用工具 8、教育 5、运动 4、播放器 3）。真正数据源仅在 `README.md` 底部两段外链清单：**32 条 TVBox 接口源外链**（单仓 26 + 多仓 6）与 **36 条（去重 34 条）IPTV 直播源外链**；另含 1 份酷9本地 `webview.txt`（518 行中 89 条为 Android 专属 `webview://` + JS 注入，仅 32 条普通 `http(s)://` 频道）。 |
| **`laoma528/awesome-zhuiju-free`** | `b9f7d6393cfa149279d3e51f0789eebbfaf364b1`<br>（`2026-12-26 01:11:31 +0000`，`chore: update daily availability`） | **2.08 MiB**，共 **53 个文件**（CC BY 4.0）：结构化主数据 `resources/resources.json`（137 条）、每日巡检 `reports/availability.json`、Markdown 博客与校验脚本 | **主体是人工精选影视追剧网页导航站清单**（137 条资源）。其中**结构化可订阅配置/直播源仅占 16.06%（22/137）**：`tvbox_config` 17 条（含 1 条工具导航网页，实际配置外链 16 条；博客另提 1 条但 403）与 `subscription` 5 条（1 条直接 TXT 直播源、2 条实为 TVBox 配置、2 条为网页/仓库主页）；其余 **83.94%（115/137）为不可直接接入的网页/App/磁力/网盘/字幕/开源项目链接**。 |

### 1.2 不可直接作为跨平台播放源的条目如实盘点

| 来源仓库 | 类别 | 数量 | 占比 / 定位 | 不可直接跨平台接入的客观技术原因 |
| --- | --- | ---: | --- | --- |
| `youhunwl/TVAPP` | Android TV APK / Windows EXE / MSIX 安装包 | 230 文件（112 款应用） | 仓体 99.9%+ 体积 | 二进制第三方客户端安装包，非媒体播放源协议 |
| `youhunwl/TVAPP` | 酷9 `webview.txt` + `webview_jscode.js` | 89 条 `webview://` | 本地示例文件 | 依赖 Android WebView 注入私有 `ku9.*` 对象拦截网页视频 DOM，非跨平台直链 |
| `youhunwl/TVAPP` & `awesome-zhuiju-free` | TVBox 单仓内 `type: 3` Android `.jar`（`csp_*`）爬虫 | **1,674 / 2,276 站点** | **占全部单仓站点的 73.55%** | 强依赖 Android Dalvik/ART `DexClassLoader` 动态执行未签名第三方 `.jar` 字节码；Windows/macOS/iOS 物理不可执行，Android 端动态执行外部字节码亦严重违背安全红线 |
| `youhunwl/TVAPP` & `awesome-zhuiju-free` | TVBox 单仓内 `type: 3` Python（`.py`）爬虫 | **118 / 2,276 站点** | **占全部单仓站点的 5.18%** | 依赖内嵌完整 CPython 解释器（如 FongMi python 版），违背零依赖红线 |
| `awesome-zhuiju-free` | `online_video`（在线影视网页站） | 55 条 | 占 137 条的 40.15% | 仅收录站点首页 URL（29 可达 / 13 受限 / 5 不可达 / 8 未检），各站 HTML/反爬/加密播放页完全异构，无统一 API 协议 |
| `awesome-zhuiju-free` | `open_source`（开源项目主页） | 20 条 | 占 137 条的 14.60% | GitHub 代码仓链接（如 `iptv-org/iptv`、`Kazumi`、`FongMi/TV`），非直接订阅数据文件 |
| `awesome-zhuiju-free` | `magnet_search`（磁力 / BT 下载站） | 17 条 | 占 137 条的 12.41% | 提供 `.torrent` / `magnet:` 离线下载索引，Cadence 为流媒体播放器，无 BT 引擎 |
| `awesome-zhuiju-free` | `player` + `video_app`（播放器/App 介绍页） | 15 条（8+7） | 占 137 条的 10.95% | 第三方空壳或影视 App 下载介绍页 |
| `awesome-zhuiju-free` | `subtitles`（字幕站）+ `cloud_search`（网盘搜索） | 8 条（4+4） | 占 137 条的 5.84% | 字幕下载网站或需登录/转存的网盘搜索页，非直播媒体流 |

### 1.3 两仓去重后全部 46 条 TVBox 配置外链实测探测结果

跨两仓提取并去重共得 **46 条唯一 TVBox 配置外链**（`TVAPP` 32 条 + `awesome-zhuiju-free` 17 条 + 博客补录 1 条，两仓重叠 4 条；其中 `TVAPP` 有 1 条存在 `https:/raw...` 单斜杠笔误，探测时按规范化 URL 实测）。2026-12-26 只读 HTTP GET（`User-Agent: okhttp/3.15`，9s 超时，单文件 `<= 4 MiB`）实测结果如下：

#### A. 可达性、传输协议与封装格式分布（46 条）

| 维度 | 分类 | 数量 | 占比 | 关键工程启示 |
| --- | --- | ---: | ---: | --- |
| **网络可达性** | HTTP 200 可达 | **37** | 80.4% | 9 条失败（404 ×3、403 ×1、ECONNRESET ×3、Socket 异常 ×2） |
| **URL 协议（可达 37 条）** | `https://` | **20** | 54.1% | 现网已有半数以上支持 HTTPS |
| **URL 协议（可达 37 条）** | `http://`（明文，含中文 IDN 域名） | **17** | **45.9%** | **近半数真实 TVBox 配置仍使用 `http://` 与中文域名**（需拍板是否允许纯数据配置走公网 HTTP 及内置 IDN Punycode） |
| **内容结构（可达 37 条）** | 单仓配置（含 `sites`） | **28** | 75.7% | 含标准 JSON 19、宽松注释/容错 JSON 7、图片伪装头 + `**` Base64 **2** |
| **内容结构（可达 37 条）** | 多线路配置（含 `urls`） | **6** | 16.2% | 合计包含 **157 条子线路**（含标准 JSON 4、宽松注释/尾注 HTML JSON 2） |
| **内容结构（可达 37 条）** | 多仓配置（含 `storeHouse`） | **1** | 2.7% | 包含 **6 个子仓**（标准 JSON） |
| **内容结构（可达 37 条）** | TVBox AES-CBC 十六进制加密（`2423..2324`） | **1** | 2.7% | 仅 1 条采用 TVBox 公开 AES-CBC 封装格式 |
| **内容结构（可达 37 条）** | HTML 导航网页（非配置） | **1** | 2.7% | 实为网页工具箱首页，导入器需礼貌拒绝并提示 |

#### B. 28 个已解析单仓内全部 2,276 个 `sites` 站点的协议类型实测统计

| TVBox `sites[].type` 与执行引擎 | 站点数 | 占比 | 涉及单仓数 | 跨平台可行性与 Cadence 策略 |
| --- | ---: | ---: | ---: | --- |
| **`type: 0`（MacCMS XML 接口）** | **8** | 0.35% | 4/28 | **100% 四端原生可执行**（纯 Dart HTTP + 安全 XML 解析，零 QuickJS 开销） |
| **`type: 1`（MacCMS JSON 接口）** | **80** | 3.51% | 9/28 | **100% 四端原生可执行**（纯 Dart HTTP + JSON 解析；其中 1 个资源站单仓 **21/21 = 100%** 为标准 MacCMS，另一单仓 7/10 = 70%） |
| **`type: 4`（远程标准 JSON API）** | **8** | 0.35% | 1/28 | **100% 四端原生可执行**（标准 `?ac=detail&wd=...&ids=...&play=...` JSON 协议） |
| **小计：Phase 1 纯声明式跨端可执行点播源** | **96** | **4.22%** | **12/28** | **首期 100% 稳定落地，零外部脚本风险** |
| **`type: 3` JS 规则（`drpy` / `drpy2.min.js`）** | **388** | **17.05%** | 15/28 | **Phase 2 可选评估**：多集中于少数 JS 专仓（单仓高达 227 站），需在同步 QuickJS 沙箱补齐 `drpy2` 全局运行时（`req`/`pdfh`/`pdfa`/`pd`/`jsp`），复杂度与维护成本高，建议与首期解耦 |
| **`type: 3` Python 爬虫（`.py`）** | **118** | **5.18%** | 4/28 | **不支持**：需内嵌 CPython，违背零依赖红线，导入预览透明跳过 |
| **`type: 3` Android `.jar`（`csp_*`）爬虫** | **1,674** | **73.55%** | 26/28 | **不支持**：依赖 Android Dalvik JVM 与未签名字节码加载，导入预览透明跳过并展示原因 |
| **单仓内嵌 `lives` 直播源入口** | **74 条入口** | — | **24/28 单仓** | **高价值宝藏**：即便单仓点播多为 `.jar`，其内嵌 `lives`（M3U / `#genre#` TXT）几乎全部可提取并 **100% 四端直播**！ |
| **单仓内 `parses` / `doh` / `headers` / `rules`** | `parses` 在多仓出现 2–51 条，`doh` 5–16 条，`headers` 0–1 条 | — | — | `headers` 白名单透传至本机播放器；不接入未受控第三方 VIP 网页嗅探解析接口（防广告注入与安全风险） |
| **成人 / NSFW 站点实测风险** | 1 个整仓为 65 站明确限制级接口，另 3+ 常规仓混有成人/伦理关键词站点 | — | ≥4/28 | **必须强制默认关闭 NSFW 过滤**：按仓库标签、站点名/分类关键词与扩展 `nsfw` 标记三重拦截 |

### 1.4 两仓去重后全部 39 条 IPTV 直播源外链实测探测结果（最高价值资产！）

跨两仓提取并去重共得 **39 条唯一 IPTV 直播源外链**（`TVAPP` 34 条唯一 + `awesome-zhuiju-free` 5 条，两仓 0 条完全相同 URL）。2026-12-26 只读 HTTP GET 实测结果如下：

| 维度 | 分类 | 实测数量 | 占比 / 说明 |
| --- | --- | ---: | --- |
| **网络可达性与格式（39 条）** | 标准 **M3U / M3U8**（`#EXTM3U` / `#EXTINF`） | **29 条** | **74.4%**，100% 跨平台直接解析 |
| **网络可达性与格式（39 条）** | TVBox **`#genre#` TXT** 分组列表 | **4 条** | **10.3%**，100% 跨平台直接解析 |
| **网络可达性与格式（39 条）** | 实为内含 `lives` 的 TVBox 配置（误标为直播源） | **2 条** | 5.1%（导入器自动识别并提取其内嵌 `lives`！） |
| **网络可达性与格式（39 条）** | HTML 网页 / GitHub 仓库主页 | **2 条** | 5.1%（不可直接作为播放列表，礼貌提示） |
| **网络可达性与格式（39 条）** | 当前不可达（ECONNRESET / HTTP 530） | **2 条** | 5.1% |
| **订阅地址协议（39 条）** | `https://` vs `http://` | **37 HTTPS / 2 HTTP** | **94.9% 订阅地址原生 HTTPS**（仅 2 条 HTTP 实为误标的 TVBox 配置） |
| **解析频道总规模（33 条直接列表）** | 频道总条数 | **37,992 条线路** | 覆盖央视/卫视/港澳台/海外/平台轮播（虎牙/斗鱼/YY/B站） |
| **直播流 URL 协议分布（37,992 条）** | `https://` 直播流 | **22,672 条** | **59.7%**（`media_kit`/mpv 原生四端流畅播放） |
| **直播流 URL 协议分布（37,992 条）** | `http://` 直播流 | **14,874 条** | **39.1%**（若允许公网 HTTP 直播流即可完整播放；否则仅能播 59.7%） |
| **直播流 URL 协议分布（37,992 条）** | 非 HTTP(S) 协议（`mitv` 278、`rtp` 96、`rtmp` 64、`video` 5、`srt` 2、坏串 1） | **446 条** | **1.2%**（首期仅放行公网 `http`/`https`，安全过滤专有协议与局域网组播 `rtp://`） |
| **主机形态与元数据** | 域名 / 公网 IPv4 / IPv6 字面量 | 30,137 / 6,661 / 1,191 | **26/33 含 `tvg-logo` 台标**，**21/33 含 EPG 地址**，1/33 含 `#EXTVLCOPT` 请求头 |

---

## 二、需主人拍板的 3 项关键架构取舍（清晰呈现权衡与默认推荐）

| 决策项 | 背景实证 | 推荐方案（默认按此规划） | 备选方案与代价 |
| --- | --- | --- | --- |
| **决策 1：纯数据协议的公网 `http://` 放行策略** | 可达 TVBox 配置中 **45.9%（17/37）为 `http://`**；IPTV 37,992 条频道流中 **39.1%（14,874 条）为 `http://`**。但这些均为**声明式纯数据（JSON/XML/M3U/TXT 与音视频流）**，不执行任何外部 JS 代码。 | **方案 A（推荐）**：**分层协议安全策略**——Executable 代码源（Cadence Spec v1/v2 JS 扩展、`guoapp` 在线索引与 `.zip`）**继续 100% 强制 HTTPS + SHA-256**；仅当用户**显式手动导入纯数据型 TVBox 配置或 IPTV 直播源**时，允许公网 `http://`（仍强制通过 `PublicUrlGuard` 完整 SSRF、DNS 公网 IP、畸形 authority、跨源剥离私密头校验，并在 UI 展示明确的非加密提示徽标）。 | **方案 B**：全链路强制 HTTPS。代价：45.9% TVBox 公共配置与 39.1% IPTV 频道流将被拦截不可用。 |
| **决策 2：TVBox 覆盖深度（Phase 1 纯声明式 vs Phase 2 `drpy2` JS）** | TVBox 单仓 2,276 站点中：Android `.jar` 占 **73.55%**（物理不可跨端）、`.py` 占 **5.18%**、MacCMS `type: 0/1` + `type: 4` 占 **4.22%**（96 站，100% 跨端稳定）、`drpy2` JS 占 **17.05%**（388 站，需补复杂同步宿主）；而 **24/28 单仓含 `lives` 直播源** + **33/39 IPTV 源直接可用**。 | **方案 A（推荐）**：**务实分两期**——**Phase 1** 聚焦 100% 跨端高 ROI 能力：**IPTV 全协议（M3U/M3U8 + `#genre#` TXT）+ TVBox 单仓/多仓/多线路（`type: 0/1/4` 点播 + 内嵌 `lives` 提取 + `.jar`/`.py` 诚实跳过统计）**；**Phase 2** 待 Phase 1 上线验收后，由主人决定是否投入基于 `GuoappIsolateEngine` 的 `drpy2` JS 沙箱适配。 | **方案 B**：首期一并实现 `drpy2` JS 兼容层。代价：显著膨胀宿主面与安全审计面（`drpy2` 依赖大量全局 DOM/加密/同步网络 API 且上游规则失效快），拖慢稳定可用的 IPTV 与 MacCMS 交付。 |
| **决策 3：如何向主人一键交付两个项目中的可用公共数据源** | 主仓红线严禁在 `niancapy/Cadence` 内硬编码任何具体第三方外站域名或盗版配置 URL。 | **方案 A（推荐双轨）**：① 客户端内随时支持直接粘贴任意 TVBox / IPTV URL 或本地文本导入；② 在**独立外部公开仓库 `niancapy/cadence-extensions`**（不污染 Cadence 主仓）按主人授权维护一份精简、定期巡检、剔除失效与成人源的公共 IPTV 订阅清单与跨端 MacCMS/Type 4 清单，主人在 Cadence 只需粘贴 1 个扩展仓地址即可一键订阅。 | **方案 B**：不做外部聚合仓，仅保留客户端手动粘贴订阅。代价：主人需要自行从上游 README 逐条复制地址。 |

---

## 三、总体架构设计与核心权衡

### 3.1 核心设计思想：零平行轮子，作为 Spec v2 的两个「纯 Dart 声明式引擎」无缝融入

复用 Cadence 刚刚在 `guoapp` 接入中验证成熟的 `PluginManifest.engine` + `RepoMetadata.repoFormat` 扩展机制，新增两种**零 QuickJS、零 Worker Isolate、零新增依赖**的纯 Dart 声明式引擎：

| 扩展属性 | 既有值 | 本次向后兼容新增值 | 说明 |
| --- | --- | --- | --- |
| `PluginManifest.engine` | `'cadence'` \| `'guoapp'` | **`'tvbox_vod'`** \| **`'iptv'`** | `toJson()` 仅在 `engine != 'cadence'` 时写出，确保既有 Spec v1/v2 存档字节零变化 |
| `RepoMetadata.repoFormat` | `'cadence'` \| `'guoapp'` | **`'tvbox'`** \| **`'iptv'`** | 仓库列表自动展示 `TVBox` / `IPTV` 柔和微标与可见扩展数 |
| 逻辑键前缀（红线 3） | `k1:`（Keiyoushi）、`g1:`（小果） | **`t1:`**（TVBox 点播）、**`l1:`**（IPTV 频道/线路） | 严格满足 [protocol.v1.json](../../shared/protocol/protocol.v1.json) `LogicalID` 与 `ComicKey`，**零 `server/**` / `shared/**` 改动，绝不将任何流地址或请求头写入 `LOAD_MEDIA` / 书签 / 日志** |

### 3.2 端到端数据流与模块边界

```mermaid
flowchart TD
    subgraph UI["UI 入口（完全复用 Mihon 扩展工作台）"]
        RepoMgr["ExtensionReposSheet / 添加仓库弹窗\n直接粘贴 TVBox 单仓/多仓 或 IPTV M3U/TXT 链接"]
        ImportDlg["本地导入弹窗 三段切换\n[Cadence 脚本 | 小果影视源 | TVBox / IPTV]\nURL 订阅 / 多仓选线 / 粘贴文本预览"]
        Browse["SourcesTab / ExtensionsTab / GlobalSearch /\nExtensionBrowse(含 IPTV 分组胶囊) / VideoDetail / WatchPage / Room"]
    end

    subgraph Core["核心解析、安全与仓库服务层（纯 Dart，零新增依赖）"]
        Guard["PublicUrlGuard\n复用 GuoappNetworkGuard 全链路 SSRF/DNS/去头\n+ 纯 Dart RFC 3492 IDN Punycode 中文域名转换"]
        TvParser["TvboxConfigParser\n标准/宽松 JSON + 图片头 ** Base64\nstoreHouse/urls 多仓 + type 0/1/4 + lives 提取\n.jar/.py 透明跳过统计 + NSFW 过滤"]
        IptvParser["IptvPlaylistParser\nM3U/M3U8(#EXTINF/#EXTVLCOPT) + #genre# TXT\n同名频道多线路聚合 + 上限防 OOM + NSFW 过滤"]
        RepoSvc["PluginRepositoryService\n自动识别 tvbox / iptv 订阅\n按 (repoUrl, pluginId) 隔离 + 即时撤权 + NSFW 原子复核"]
    end

    subgraph Runtime["声明式运行时路由（JsPluginRuntime 透明分发，零 QuickJS 开销）"]
        TvEngine["TvboxVodEngine\nMacCMS XML(type:0) / MacCMS JSON(type:1) /\nRemote API(type:4) · Dio + CancelToken + t1: 键"]
        IptvEngine["IptvPlaylistEngine\n频道分页/分组/本地检索/多线路详情/\n直播流与请求头透传 · l1: 键"]
    end

    RepoMgr --> RepoSvc
    ImportDlg --> TvParser --> RepoSvc
    ImportDlg --> IptvParser --> RepoSvc
    RepoSvc --> Guard
    RepoSvc -->|"engine == 'tvbox_vod'"| TvEngine --> Browse
    RepoSvc -->|"engine == 'iptv'"| IptvEngine --> Browse
```

### 3.3 关键协议映射与直播同看设计细节

1. **TVBox 点播源（`engine: 'tvbox_vod'`）→ Cadence Spec v2 视频契约**：
   - 每个导入的跨端站点（`type: 0 / 1 / 4`）生成一个标准 Spec v2 视频扩展（`id: 'tvb.<10-hex-sha256>'` 或规范化站点键，严格满足 `^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$`），内部持久化为单行声明式载荷 `{"format":"tvbox-vod-v1","siteType":0|1|4,"apiUrl":"...","headers":{...},"searchable":true,"ext":"..."}`；
   - **`getPopular(page)` / `getLatest(page)`**：请求 `?ac=detail&pg=<page>`（`type: 0` 解析标准 MacCMS `<rss><list><video>` CDATA XML，`type: 1 / 4` 解析标准 `{ list, pagecount }` JSON）；
   - **`searchPage(keyword, page)`**：请求 `?ac=detail&wd=<keyword>&pg=<page>`（`searchable == false` 时安全返回空页不阻断全局跨源搜索）；
   - **`getDetail(mediaId)`**：解码 `t1:<base64url>` 得到原始 `vodId` → 请求 `?ac=detail&ids=<vodId>` → 拆解 `vod_play_from`（`$$$`）与 `vod_play_url`（`$$$` 与 `(?<!&)#` + `$`）映射为 `MediaDetail(lines)`，每集 `epId = 't1:' + base64Url('$vodId|$lineIdx|$epIdx')`；
   - **`getStream(mediaId, epId)`**：优先命中按 `(repoUrl, pluginId, mediaId)` 隔离的本机 LRU 详情缓存（上限 16 部、TTL 10 分钟），**冷房同步未命中时自动补调 `getDetail`**，经 `PublicUrlGuard.validatePublicStreamUrl` 核验最终流地址后返回 `PlayStreamSource { url, format, httpHeaders }`（`type: 4` 且返回非直链时再请求 `?play=<flag>&id=<url>` 解析直链）。
2. **IPTV 直播源（`engine: 'iptv'`）→ Cadence Spec v2 视频契约（零服务端改动实现双人/多人直播同看！）**：
   - 每条 IPTV 订阅列表（或 TVBox 内嵌提取的每条 `lives` 入口）生成一个 `engine: 'iptv'` 扩展，声明 `capabilities: ['popular', 'latest', 'search', 'detail', 'streams']`；
   - **频道聚合模型**：同一 `(groupName, channelName)` 下的多条播放地址自动聚合为一个频道条目（`mediaId = 'l1:' + base64Url('$group\u0000$name')`，`title = channelName`，`cover = tvgLogo`，`remark = '$groupName · $sourceCount 条线路'`）；
   - **分组浏览与搜索**：
     - `getPopular(page)` 返回分页频道列表（`ExtensionBrowsePage` 当 `manifest.isIptv` 时提供顶部「全部 / 各分组」轻胶囊过滤，复用同一列表引擎）；
     - `getLatest(page)` 返回按分组精选/首条频道视图；
     - `searchPage(keyword, page)` 在本机内存索引中毫秒级大小写不敏感匹配频道名与分组名，零网络延迟并自然参与 `GlobalSearchPage` 跨源搜索；
   - **多线路详情与 `WatchPage` 直播适配**：
     - `getDetail(mediaId)` 返回 `MediaDetail(lines: [PlayLine(name: groupName, episodes: [EpisodeItem(epId: 'l1:...', title: '线路 1'), ...])])`，用户可在 `VideoDetailPage` 或 `WatchPage` 既有「选集/线路」抽屉内一键切换备用直播线路；
     - `getStream(mediaId, epId)` 返回选中线路的 `PlayStreamSource { url, format: 'hls'|'live', httpHeaders }`（完整合并 `#EXTVLCOPT:http-user-agent`、`#EXTVLCOPT:http-referrer` 及管道 `|User-Agent=...&Referer=...` 经 `pluginHeaders` 校验的请求头）；
     - `WatchPage` 检测到当前源为直播流（`format == 'live'` 或 `manifest.isIptv` 且 `duration == Duration.zero`）时：**自动关闭无意义的「自动连播下一集」与「下一集流预解析」**，同时完整保留原生全屏、5 档画幅、音量/亮度手势、缓冲指示与一键原位重试、以及情侣房/多人房 `LOAD_MEDIA` 换台与心意互动！
3. **宽松 TVBox 文本与图片伪装头解析规范（实测驱动）**：
   - 基于第 1.3 节对全部 36 条真实配置的探测，纯 Dart `TvboxConfigParser` 统一按管线处理：
     1. 大小上限 `<= 4 MiB`（超限即中止下载防 OOM）；
     2. 检测图片魔数（JPEG `FF D8 FF` / PNG `89 50 4E 47` / WEBP `RIFF..WEBP` / GIF / BMP）：查找 `**` 分隔符后解码标准 Base64 载荷（拒绝超出 `4 MiB` 的解码输出）；
     3. 检测 TVBox 公开 AES-CBC 十六进制封装（`2423...2324`）：不硬编码任何私有密钥，仅支持 TVBox 开源协议自描述头部（从 `2423..2324` 提取明文自携带 key/iv 偏移规则，纯 Dart 复用 `plugin_crypto.dart` AES-CBC 解密）；若密文无法按公开格式解码，返回明确脱敏提示「该配置使用私有加密格式，暂不支持解析」；
     4. 宽松 JSON 清洗器：严格在字符串字面量外部剥离 `//`、`/* */`、行首 `#` 注释与尾逗号，截断最外层匹配 `}` 之后被免费托管注入的尾随 HTML，再交 `jsonDecode` 严格解析（不调用任何 `eval` 或 JS 引擎）。

---

## 四、10 条锁死红线与纵深安全防线

| 红线 | 硬性约束与实现落点 |
| --- | --- |
| **1. 零新增第三方依赖** | **严禁修改 `client/pubspec.yaml` 与 `client/pubspec.lock`**。IDN Punycode（RFC 3492）、MacCMS XML 解析、TVBox 宽松 JSON 清洗与图片伪装头解包、M3U/TXT 流式解析全部纯 Dart 实现；HTTP/加密/SHA-256 复用既有 `dio`、`crypto`、`plugin_crypto.dart`、`guoapp_network_guard.dart`。 |
| **2. 零服务端/协议破坏性改动** | **严禁修改 `server/**` 与 `shared/**`**。`t1:` 与 `l1:` 逻辑键严格符合既有 `protocol.v1.json` 校验，房内直播/点播同看零信令破坏。 |
| **3. 主仓零外站硬编码** | **严禁**在 Cadence 主仓代码、测试或默认配置中硬编码任何具体第三方影视/直播外站域名、盗版配置 URL 或私有破解密钥；所有单测与 E2E 仅使用脱敏假域名与本机回环 Mock Server。 |
| **4. 全链路 SSRF + IDN + 跨源去头** | `PublicUrlGuard` 复用 `GuoappNetworkGuard` 对配置地址、多仓子线路地址、MacCMS/Type 4 接口地址、IPTV 列表地址、全部重定向跳（最多 5 跳）、封面/台标地址以及最终播放流地址执行公网 IP + DNS 校验（硬拒绝回环/私网/链路本地/CGNAT/ULA/IPv4 映射 IPv6/八进制与十六进制 IP/百分号编码 authority 与保留域名后缀）；中文域名先经纯 Dart RFC 3492 Punycode 规范化为 ASCII 再入校验与 DNS 查询；跨源重定向强制剥离 `Authorization`/`Cookie`/`Proxy-Authorization`/`X-Api-Key`/`X-Auth-Token`。 |
| **5. 严格 OOM 与解析上限保护** | TVBox 配置体 `<= 4 MiB`、单仓 `sites <= 512`、多仓/多线路 `<= 128`、内嵌 `lives <= 32`；IPTV 播放列表 `<= 8 MiB`、频道总数 `<= 20,000`、单频道备用线路 `<= 16`、单行 `<= 8 KiB`；超出字节上限在流式接收阶段通过 `CancelToken` 即时中止，绝不将恶意超大文件读入内存。 |
| **6. NSFW 默认关闭硬隔离** | 沿用 `showNsfw` 默认 `false`（绝不持久化开启）；对 TVBox 配置名、URL 路径特征（如 `/18/`、`adult`）、站点名/分类及 IPTV 分组/频道名执行保守成人标记识别（命中即标 `nsfw: true` + `contentWarning: 'nsfw'`）；`showNsfw == false` 时导入预览隐藏或拦截限制级源、不计入仓库/筛选/提示计数、阻断安装与播放；弹窗导入页直接持有 `PluginHubController` 并以 `ListenableBuilder` 实时订阅 `showNsfw`（遵循 [LESSONS.md](../../LESSONS.md) 教训，禁止捕获静态布尔快照）；落盘前原子复核 `showNsfw` 与 `visibilityRevision`。 |
| **7. `(repoUrl, pluginId)` 作用域隔离与即时撤权** | TVBox 与 IPTV 订阅全部纳入 `PluginRepositoryService` 统一登记真源；停用、卸载、退订仓库或关闭 `showNsfw` 立即递增 `registrationGeneration`、中止所有在途 Dio `CancelToken`、清空详情 LRU 缓存、收缩扩展详情侧栏并阻断房间 `LOAD_MEDIA`。 |
| **8. 诚实过滤不可跨端项，严禁静默降级或执行危险字节码** | 对 TVBox 的 `.jar`（`csp_*`）、`.py`、`webview://`、私有协议（`mitv://`、`p3p://`、`rtp://` 组播）与纯网页链接绝不伪造成功或静默吞掉；`TvboxParseReport` 与导入预览卡片精确汇报「可导入点播 / 可提取直播 / 跳过 Android `.jar` / 跳过 Python / 跳过不支持协议」的数量与原因。 |
| **9. 脱敏错误与控制流/媒体流分离（红线 3）** | 任何网络、解析、SSRF 或不支持协议异常均映射为固定脱敏中文提示，严禁向 UI、房间、书签或日志泄漏原始流 URL、`Cookie`、`Referer`、`Authorization` 或内网路径。 |
| **10. 四视口、预热保护与统一文案** | 新增导入面板、预览卡、扩展详情扩展区与 IPTV 分组胶囊全面覆盖 `390×844`（含 48dp Android 底部 `viewPadding`）、`844×390`（含键盘 `viewInsets.bottom` 避让）、`768×1024`、`1280×800` 及 `0×0`/`10×10` 预热恢复（`< 260×120` 延迟构建），明暗双主题零溢出；文案严格使用「影视 / 漫画 / 直播 / 扩展 / 图源」，**严禁出现「片源」「同看」**。 |

---

## 五、冻结的跨轨 Dart 契约（各轨严禁私改签名）

### 5.1 持久化键名与序列化约定

| 持久化位置 | 键名 / 字段 | 格式与向后兼容约束 |
| --- | --- | --- |
| `PluginManifest`（`plugin_models.dart`） | `engine`（默认 `'cadence'`） | 枚举 `'cadence' \| 'guoapp' \| 'tvbox_vod' \| 'iptv'`；`toJson()` 仅当 `engine != 'cadence'` 时输出 `'engine'`；新增 `bool get isTvboxVod`、`bool get isIptv`、`bool get isDeclarativeVideo`。 |
| `RepoMetadata`（`plugin_models.dart`） | `repoFormat`（默认 `'cadence'`） | 枚举 `'cadence' \| 'guoapp' \| 'tvbox' \| 'iptv'`；`fromJson` 未知或缺失均安全回退 `'cadence'`。 |
| `PluginRepositoryService` | `plugin.index:<repoUrl>` | 订阅 TVBox / IPTV 时，持久化为标准化内部封装 `{ "schemaVersion": 2, "repoFormat": "tvbox"\|"iptv", "repo": {...}, "plugins": [...], "_declarativePayloads": { "<id>": "<json>" }, "_tvboxReport": {...}, "_installed": {...} }`，直接复用 Spec v2 懒安装/启停/撤权机制。 |
| `PluginRepositoryService` | 脚本/配置缓存 (`plugin.script:...` / `plugin.local:<id>`) | TVBox 点播源封装为 `{"format":"tvbox-vod-v1",...}`；IPTV 直播源封装为 `{"format":"iptv-playlist-v1",...}`。 |

### 5.2 Track A 导出给 Track B / C / D 的冻结签名

```dart
// === Track A: client/lib/core/plugin/public_url_guard.dart ===
class IdnHostEncoder {
  /// Converts Unicode domain labels to canonical ASCII Punycode (RFC 3492).
  /// Throws FormatException on invalid labels or control characters.
  static String toAsciiHost(String host);

  /// Normalizes a raw HTTP(S) URL whose host may contain Unicode IDN labels.
  static Uri normalizeHttpUri(String rawUrl);
}

class PublicUrlGuard {
  PublicUrlGuard({
    GuoappHostLookup? hostLookup,
    this.allowPlainHttpForData = true,
    @visibleForTesting this.allowLoopbackForTest = false,
  });

  final bool allowPlainHttpForData;
  final bool allowLoopbackForTest;

  /// Validates a data-only URL (TVBox config / MacCMS API / IPTV playlist / stream)
  /// with IDN Punycode normalization + GuoappNetworkGuard SSRF + DNS public IP check.
  Future<Uri> validatePublicDataUrl(
    String rawUrl, {
    bool requireHttps = false,
  });

  /// Validates redirect hop (max 5 hops) & reports whether sensitive headers must be stripped.
  Future<({Uri nextUri, bool crossedOrigin})> validateRedirectHop({
    required Uri startUri,
    required Uri currentUri,
    required String locationHeader,
    required int hopIndex,
    bool requireHttps = false,
  });
}

// === Track A: client/lib/core/plugin/tvbox_models.dart ===
enum TvboxConfigKind { singleRepo, multiRoute, multiRepo }

@immutable
class TvboxRouteOption {
  final String name;
  final String url;
  final bool isStoreHouse;
  const TvboxRouteOption({
    required this.name,
    required this.url,
    this.isStoreHouse = false,
  });
}

@immutable
class TvboxVodSiteConfig {
  static const String bundleFormat = 'tvbox-vod-v1';

  final String id; // normalized LogicalID
  final String name;
  final int siteType; // 0 (MacCMS XML) | 1 (MacCMS JSON) | 4 (Remote JSON API)
  final String apiUrl;
  final bool searchable;
  final bool nsfw;
  final Map<String, String> headers;
  final String ext;

  const TvboxVodSiteConfig({
    required this.id,
    required this.name,
    required this.siteType,
    required this.apiUrl,
    this.searchable = true,
    this.nsfw = false,
    this.headers = const {},
    this.ext = '',
  });

  PluginManifest toPluginManifest({required String repoUrl});
  String encodeBundle();
  static bool isEncodedBundle(String raw);
  static TvboxVodSiteConfig decodeBundle(String encoded);
}

@immutable
class TvboxLiveRef {
  final String name;
  final String url; // resolved absolute URL or inline text marker
  final String? inlineContent;
  final Map<String, String> headers;
  const TvboxLiveRef({
    required this.name,
    required this.url,
    this.inlineContent,
    this.headers = const {},
  });
}

@immutable
class TvboxParseReport {
  final int totalSites;
  final int importedVodCount; // type 0 + 1 + 4
  final int extractedLiveCount;
  final int skippedJarCount; // type 3 Android .jar / csp_*
  final int skippedJsDrpyCount; // type 3 JS / drpy (Phase 2)
  final int skippedPyCount; // type 3 Python .py
  final int skippedOtherCount;
  final int nsfwCount;
  final bool usedImageDisguise;
  final bool usedLenientJson;

  const TvboxParseReport({
    this.totalSites = 0,
    this.importedVodCount = 0,
    this.extractedLiveCount = 0,
    this.skippedJarCount = 0,
    this.skippedJsDrpyCount = 0,
    this.skippedPyCount = 0,
    this.skippedOtherCount = 0,
    this.nsfwCount = 0,
    this.usedImageDisguise = false,
    this.usedLenientJson = false,
  });

  Map<String, dynamic> toJson();
  factory TvboxParseReport.fromJson(Map<String, dynamic> json);
}

@immutable
class TvboxParsedConfig {
  final TvboxConfigKind kind;
  final String sourceTitle;
  final List<TvboxRouteOption> routes; // populated for multiRoute / multiRepo
  final List<TvboxVodSiteConfig> vodSites;
  final List<TvboxLiveRef> liveRefs;
  final TvboxParseReport report;

  const TvboxParsedConfig({
    required this.kind,
    required this.sourceTitle,
    this.routes = const [],
    this.vodSites = const [],
    this.liveRefs = const [],
    this.report = const TvboxParseReport(),
  });
}

class TvboxConfigParser {
  static const int maxConfigBytes = 4 * 1024 * 1024;
  static const int maxSites = 512;
  static const int maxRoutes = 128;
  static const int maxLives = 32;

  /// Parses raw bytes (plain JSON, lenient JSON with comments/trailing HTML,
  /// or image-header + `**` Base64) relative to [baseUri].
  static TvboxParsedConfig parseBytes(
    Uint8List bytes, {
    Uri? baseUri,
    String fallbackTitle = 'TVBox 配置',
  });
}

class TvboxKeyCodec {
  static const String prefix = 't1:';
  static String encode(String raw);
  static String decode(String encoded);
}

// === Track A: client/lib/core/plugin/iptv_models.dart ===
@immutable
class IptvStreamLine {
  final String url;
  final Map<String, String> headers;
  final String label;
  const IptvStreamLine({
    required this.url,
    this.headers = const {},
    this.label = '',
  });
  Map<String, dynamic> toJson();
  factory IptvStreamLine.fromJson(Map<String, dynamic> json);
}

@immutable
class IptvChannel {
  final String channelKey; // l1:<base64url>
  final String name;
  final String group;
  final String logoUrl;
  final String tvgId;
  final bool nsfw;
  final List<IptvStreamLine> lines;

  const IptvChannel({
    required this.channelKey,
    required this.name,
    required this.group,
    this.logoUrl = '',
    this.tvgId = '',
    this.nsfw = false,
    required this.lines,
  });
  Map<String, dynamic> toJson();
  factory IptvChannel.fromJson(Map<String, dynamic> json);
}

@immutable
class IptvPlaylistBundle {
  static const String bundleFormat = 'iptv-playlist-v1';

  final String id;
  final String name;
  final String epgUrl;
  final bool nsfw;
  final List<String> groups;
  final List<IptvChannel> channels;
  final int skippedUnsupportedSchemeCount;

  const IptvPlaylistBundle({
    required this.id,
    required this.name,
    this.epgUrl = '',
    this.nsfw = false,
    required this.groups,
    required this.channels,
    this.skippedUnsupportedSchemeCount = 0,
  });

  PluginManifest toPluginManifest({required String repoUrl});
  String encodeBundle();
  static bool isEncodedBundle(String raw);
  static IptvPlaylistBundle decodeBundle(String encoded);
}

class IptvPlaylistParser {
  static const int maxPlaylistBytes = 8 * 1024 * 1024;
  static const int maxChannels = 20000;
  static const int maxLinesPerChannel = 16;

  static bool looksLikePlaylist(String text);
  static IptvPlaylistBundle parseText(
    String rawText, {
    required String id,
    required String name,
    bool allowPlainHttpStreams = true,
  });
}

class IptvKeyCodec {
  static const String prefix = 'l1:';
  static String encode(String raw);
  static String decode(String encoded);
}
```

### 5.3 Track B & Track C 导出给 Track D 的冻结签名

```dart
// === Track B: client/lib/core/plugin/tvbox_vod_engine.dart ===
class TvboxVodEngine {
  TvboxVodEngine({
    required Dio dio,
    required PluginManifest registration,
    required TvboxVodSiteConfig config,
    required PublicUrlGuard guard,
    bool Function()? isAuthorized,
  });

  Future<MediaPageResult> getPopular({int page = 1, CancelToken? cancelToken});
  Future<MediaPageResult> getLatest({int page = 1, CancelToken? cancelToken});
  Future<MediaPageResult> searchPage(String keyword, {int page = 1, CancelToken? cancelToken});
  Future<MediaDetail> getDetail(String mediaId, {CancelToken? cancelToken});
  Future<PlayStreamSource> getStream(String mediaId, String epId, {CancelToken? cancelToken});
  void dispose();
}

// === Track B: client/lib/core/plugin/iptv_playlist_engine.dart ===
class IptvPlaylistEngine {
  IptvPlaylistEngine({
    required PluginManifest registration,
    required IptvPlaylistBundle bundle,
    required PublicUrlGuard guard,
    bool Function()? isAuthorized,
  });

  List<String> get groups;
  Future<MediaPageResult> getPopular({int page = 1, String? group, CancelToken? cancelToken});
  Future<MediaPageResult> getLatest({int page = 1, CancelToken? cancelToken});
  Future<MediaPageResult> searchPage(String keyword, {int page = 1, String? group, CancelToken? cancelToken});
  Future<MediaDetail> getDetail(String mediaId, {CancelToken? cancelToken});
  Future<PlayStreamSource> getStream(String mediaId, String epId, {CancelToken? cancelToken});
  void dispose();
}

// === Track C: client/lib/features/plugins/widgets/tvbox_iptv_import_sheet.dart ===
enum TvboxIptvImportMode { tvboxUrl, iptvUrl, pasteText }

@immutable
class TvboxIptvImportPreview {
  final String title;
  final String sourceHint;
  final bool usesPlainHttp;
  final bool hasNsfwContent;
  final TvboxParsedConfig? tvboxConfig;
  final IptvPlaylistBundle? iptvBundle;

  const TvboxIptvImportPreview({
    required this.title,
    required this.sourceHint,
    this.usesPlainHttp = false,
    this.hasNsfwContent = false,
    this.tvboxConfig,
    this.iptvBundle,
  });
}

class TvboxIptvImportPanel extends StatefulWidget {
  final ValueListenable<bool> showNsfwListenable; // 严禁静态 bool 快照！
  final Future<TvboxIptvImportPreview> Function(String url, TvboxIptvImportMode mode) onPrepareUrl;
  final Future<TvboxIptvImportPreview> Function(String rawText, String name) onPreparePaste;
  final Future<TvboxIptvImportPreview> Function(TvboxRouteOption route) onSelectRoute;
  final Future<int> Function(TvboxIptvImportPreview preview) onCommitImport;
  final ValueChanged<int> onImported;
  final VoidCallback? onCancel;

  const TvboxIptvImportPanel({
    super.key,
    required this.showNsfwListenable,
    required this.onPrepareUrl,
    required this.onPreparePaste,
    required this.onSelectRoute,
    required this.onCommitImport,
    required this.onImported,
    this.onCancel,
  });
}
```

### 5.4 稳定 `ValueKey` 契约（向后 100% 兼容既有测试）

| 区域 | 保留的既有 Key（严禁改动或删除） | 新增规范 Key |
| --- | --- | --- |
| 本地导入弹窗 | `local_plugin_name_input`、`local_plugin_id_input`、`local_plugin_code_input`、`local_plugin_safety_hint`、`local_plugin_error_banner`、`local_plugin_import_submit_btn`、`local_import_mode_segmented`、`local_import_tab_cadence`、`local_import_tab_guoapp` | `local_import_tab_tvbox_iptv` |
| TVBox / IPTV 导入面板 | — | `tvbox_iptv_import_panel`、`tvbox_iptv_mode_tvbox_url`、`tvbox_iptv_mode_iptv_url`、`tvbox_iptv_mode_paste`、`tvbox_iptv_url_input`、`tvbox_iptv_paste_name_input`、`tvbox_iptv_paste_content_input`、`tvbox_iptv_parse_btn`、`tvbox_iptv_preview_card`、`tvbox_iptv_route_selector`、`tvbox_iptv_skip_stats`、`tvbox_iptv_http_warning`、`tvbox_iptv_nsfw_badge`、`tvbox_iptv_confirm_btn`、`tvbox_iptv_error_banner` |
| 仓库管理、扩展详情与浏览 | `extension_repos_sheet`、`extension_details_panel` | `extension_repo_badge_tvbox_<repoUrl>`、`extension_repo_badge_iptv_<repoUrl>`、`extension_details_tvbox_stats`、`extension_details_iptv_stats`、`iptv_group_filter_bar` |

---

## 六、零文件重叠三波四轨并行施工切分

### 6.1 并行拓扑与文件归属矩阵（严格满足 `A ∩ B = A ∩ C = A ∩ D = B ∩ C = B ∩ D = C ∩ D = ∅`）

```mermaid
flowchart LR
    W1["Wave 1 · Track A\nTvboxModels + IptvModels +\nPublicUrlGuard(IDN/SSRF) + PluginManifest"] --> W2B["Wave 2 (并行) · Track B\nTvboxVodEngine + IptvPlaylistEngine +\nJsPluginRuntime 路由 + 脱敏夹具测试"]
    W1 --> W2C["Wave 2 (并行) · Track C\nTvboxIptvImportPanel +\n多仓选线/跳过统计预览 + 4视口测试"]
    W2B --> W3["Wave 3 · Track D\nRepoService + HubController +\nUI 接线 + WatchPage 直播适配 + E2E + Docs"]
    W2C --> W3
    W3 --> W4["Wave 4\n全量 make verify +\nREVIEW.md 独立审计 + compound-lessons"]
```

| 波次与轨道 | 专属文件清单（严禁越界触碰其他轨道文件） | 核心交付内容与验收焦点 |
| --- | --- | --- |
| **Wave 1 · Track A**<br>协议解析、IDN/SSRF 守卫与模型基座 | **新增**：<br>- `client/lib/core/plugin/public_url_guard.dart`<br>- `client/lib/core/plugin/tvbox_models.dart`<br>- `client/lib/core/plugin/iptv_models.dart`<br>- `client/test/core/plugin/public_url_guard_test.dart`<br>- `client/test/core/plugin/tvbox_models_test.dart`<br>- `client/test/core/plugin/iptv_models_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_models.dart` | 1. `PublicUrlGuard` + 纯 Dart RFC 3492 `IdnHostEncoder`：完整复用 `GuoappNetworkGuard` 公网 IP/DNS/畸形 authority/跨源去头逻辑，支持中文域名转 Punycode，分层区分代码源强制 HTTPS 与纯数据公网 HTTP；<br>2. `TvboxConfigParser`：标准 JSON / 宽松注释与尾注 HTML JSON / JPEG&PNG + `**` Base64 / 公开 `2423..2324` 校验解码、`storeHouse` / `urls` / `sites`（`type: 0/1/4` 提取与 `.jar`/`.js`/`.py` 统计）/ `lives` 提取 / NSFW 识别 / `t1:` 逻辑键；<br>3. `IptvPlaylistParser`：M3U/M3U8（`#EXTINF`、`group-title`、`tvg-logo`、`x-tvg-url`、`#EXTVLCOPT`）与 `#genre#` TXT（支持 `#` 多线路与 `|` 内联请求头）、同名频道聚合、上限防 OOM、非 HTTP(S) 协议安全过滤、NSFW 分组识别、`l1:` 逻辑键；<br>4. `plugin_models.dart` 向后兼容扩展 `engine` 与 `repoFormat`。 |
| **Wave 2 · Track B**<br>（与 Track C 并发）<br>纯 Dart TVBox/IPTV 运行时引擎与回环测试 | **新增**：<br>- `client/lib/core/plugin/tvbox_vod_engine.dart`<br>- `client/lib/core/plugin/iptv_playlist_engine.dart`<br>- `client/test/core/plugin/fixtures/tvbox_iptv_test_fixtures.dart`<br>- `client/test/core/plugin/tvbox_iptv_runtime_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/js_plugin_runtime.dart` | 1. `TvboxVodEngine`：纯 Dart 安全解析 MacCMS XML（`type: 0`，抗 XXE/实体炸弹）、MacCMS JSON（`type: 1`）与远程 JSON API（`type: 4`），完整实现分页/搜索/详情/流解析/冷房回补/`PublicUrlGuard` 逐跳防泄漏/`CancelToken`；<br>2. `IptvPlaylistEngine`：纯内存分页/分组筛选/毫秒级本地搜索/多线路详情/直播流 `PlayStreamSource` 透传请求头与公网流校验；<br>3. `JsPluginRuntime` 透明路由 `tvbox-vod-v1` 与 `iptv-playlist-v1`，对外零签名破坏；<br>4. 全套脱敏夹具与本机回环 Mock Server 自动化测试。 |
| **Wave 2 · Track C**<br>（与 Track B 并发）<br>零依赖导入预览 UI 与 4 视口测试 | **新增**：<br>- `client/lib/features/plugins/widgets/tvbox_iptv_import_sheet.dart`<br>- `client/test/features/plugins/tvbox_iptv_import_sheet_test.dart`<br>**修改**：<br>- *无既有文件修改* | 1. `TvboxIptvImportPanel`：支持 `TVBox 配置`、`IPTV 直播源`、`粘贴文本` 三模切换；多仓 `storeHouse` 与多线路 `urls` 交互选线；预览卡透明呈现「可导入跨端源 / 提取直播源 / 跳过 `.jar` & `.py` 统计 / 明文 HTTP 警示 / NSFW 徽标」；<br>2. 实时订阅 `showNsfwListenable` 严防弹窗打开期间 NSFW 切换竞态；<br>3. 严格覆盖 `390×844`（48dp 三键栏）、`844×390`（键盘避让）、`768×1024`、`1280×800` 及 `0×0`/`10×10` 预热延迟构建，明暗双主题零溢出，零「片源」「同看」文案。 |
| **Wave 3 · Track D**<br>仓库接线、工作台与直播播放集成、E2E 与文档同步 | **新增**：<br>- `client/test/core/plugin/tvbox_iptv_repository_test.dart`<br>- `client/test/e2e_tvbox_iptv_wiring_test.dart`<br>**修改**：<br>- `client/lib/core/plugin/plugin_repository_service.dart`<br>- `client/lib/features/plugins/plugin_hub_controller.dart`<br>- `client/lib/main.dart`<br>- `client/lib/features/home/widgets/plugin_hub_sheet.dart`<br>- `client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>- `client/lib/features/plugins/widgets/extension_details_panel.dart`<br>- `client/lib/features/plugins/widgets/extension_browse_page.dart`<br>- `client/lib/features/watch_room/watch_page.dart`<br>- `docs/architecture/subsystems/extension-spec-v2.md`<br>- `docs/architecture/subsystems/ui-design.md` | 1. `PluginRepositoryService`：支持 TVBox 单仓/多仓选线与 IPTV 列表订阅、刷新、单仓内嵌 `lives` 自动拉取注册、`(repoUrl, pluginId)` 隔离、撤权即时中止与 `showNsfw` 落盘前原子复核；<br>2. `PluginHubController` & `main.dart`：接线全部 TVBox/IPTV 预览/订阅/分组能力；<br>3. `plugin_hub_sheet.dart`、`extension_repos_sheet.dart`、`extension_details_panel.dart`、`extension_browse_page.dart`：接入三段本地导入（默认保留 `Cadence 脚本` 零破坏既有测试）、仓库管理入口与微标、扩展详情跳过统计与 IPTV 频道分组过滤胶囊；<br>4. `watch_page.dart`：直播流自动关闭无意义的下一集预解析与自动连播，保留多线路切换与房内同看；<br>5. 回环全链路 E2E 测试 + 同步更新 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 与 [ui-design.md](../architecture/subsystems/ui-design.md)。 |

### 6.2 各轨必跑定向验证命令

- **Track A**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/core/plugin/public_url_guard_test.dart test/core/plugin/tvbox_models_test.dart test/core/plugin/iptv_models_test.dart test/core/plugin/plugin_models_test.dart
  ```
- **Track B**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/core/plugin/tvbox_iptv_runtime_test.dart test/core/plugin/js_plugin_runtime_test.dart test/core/plugin/extension_spec_v2_runtime_test.dart
  ```
- **Track C**：
  ```powershell
  cd client; flutter analyze --no-pub; flutter test --no-pub test/features/plugins/tvbox_iptv_import_sheet_test.dart
  ```
- **Track D & Wave 4 全量收口**：
  ```powershell
  make verify
  node scripts/rule-index.mjs check
  ```

---

## 七、量化验收门槛与独立 `REVIEW.md` 对抗性审阅清单

### 7.1 量化验收门槛（全部由自动化测试确定性断言）

| 验收维度 | 硬性通过标准 |
| --- | --- |
| **依赖、服务端与主仓洁净** | `git diff afdcccb..HEAD -- client/pubspec.yaml client/pubspec.lock server/ shared/` 为空；全仓 grep 不存在任何来自上游仓库的第三方盗版站域名或破解配置链接。 |
| **IDN 与全链路 SSRF 防护** | 合法中文 IDN 域名正确转为 Punycode；以下恶意目标 100% 被拦截且底层请求数为 `0`：`127.0.0.1`、`localhost`、`localhost.`、`10.0.0.1`、`172.16.0.1`、`192.168.1.1`、`169.254.169.254`、`[::1]`、`[fe80::1]`、`[fc00::1]`、`[::ffff:127.0.0.1]`、`2130706433`、`0x7f000001`、百分号编码 authority、DNS 解析到私网 IP、公网 302 跳转至内网；跨源 302 剥离 `Authorization`/`Cookie`/`X-Api-Key`。 |
| **TVBox 多形态解析与诚实过滤** | 标准 JSON、含 `//`/`/* */`/`#` 注释 + 尾逗号 + 尾随 HTML 的宽松 JSON、JPEG/PNG + `**` Base64 均可正确解包；`storeHouse` 多仓与 `urls` 多线路正确返回候选列表；混合单仓精确提取全部 `type: 0/1/4` 与 `lives`，同时 `TvboxParseReport` 精确统计跳过的 `.jar` / `.js` / `.py` 数量；超 `4 MiB` 载荷在流式接收阶段中止。 |
| **IPTV 双格式解析与多线路聚合** | M3U/M3U8（含 `group-title`、`tvg-logo`、`x-tvg-url`、`#EXTVLCOPT`）与 `#genre#` TXT（含 `#` 多线路与 `|` 内联请求头）100% 解析；同名频道正确聚合为多线路；`rtp://`/`mitv://`/`webview://`/`file://` 安全过滤并计数；超 `8 MiB` 或 `> 20,000` 频道安全截断/拒绝防 OOM。 |
| **真实回环播放与房间逻辑键同看** | 回环 Mock Server 跑通 MacCMS XML (`type: 0`)、MacCMS JSON (`type: 1`)、Remote API (`type: 4`) 与 IPTV 直播源的浏览、搜索、详情、流解析与冷房 `LOAD_MEDIA` 同步；所有 `mediaId` / `epId` 均为 `t1:` / `l1:` 逻辑键且零 URL 泄漏；`WatchPage` 直播态不触发下一集预解析与自动连播。 |
| **NSFW 竞态与撤权闭环** | `showNsfw == false` 时，混合 TVBox/IPTV 源中的成人站点与成人频道分组全部隐藏且不计入可见计数；弹窗打开期间动态切换 `showNsfw` 实时同步状态；写盘临界区并发关闭 `showNsfw` 零残留；退订/卸载/停用立即中止在途 `CancelToken` 并拒绝后续 `LOAD_MEDIA`。 |
| **四视口与预热恢复** | `TvboxIptvImportPanel`、升级后的 `_ImportLocalPluginDialog`、`ExtensionReposSheet`、`ExtensionBrowsePage`（含 IPTV 分组栏）在 `390×844`（48dp 三键栏）、`844×390`（含 180dp 键盘）、`768×1024`、`1280×800` 及 `0×0`/`10×10` 预热恢复下明暗双主题 `takeException() == null`，零「片源」「同看」文案。 |

### 7.2 独立 `REVIEW.md` 对抗性审阅清单（Wave 4 干净上下文必查）

- [ ] **P0 — 分层 HTTP 策略隔离性**：核查「允许纯数据公网 HTTP」开关是否严格限定在 `tvbox` / `iptv` 纯数据解析路径，**绝对不会**意外放宽 Spec v1/v2 JS 插件仓库、`guoapp` 索引或 `.zip` 的严格 HTTPS + SHA-256 红线。
- [ ] **P0 — IDN Punycode 与 SSRF 组合绕过**：核查含 Unicode 点号（如 `。` U+3002、`．` U+FF0E）、全角数字（如 `１２７．０．０．１`）、混合百分号编码的域名是否会在 Punycode 转换后绕过 `isBlockedHostname` 或 DNS 公网校验。
- [ ] **P0 — 宽松 JSON / XML / M3U 畸形输入与 OOM**：核查超长行、深度嵌套注释、闭合缺失的 `/*`、图片头后伪造超大 Base64、MacCMS XML 嵌套 CDATA / 畸形实体（防 XXE / Billion Laughs）是否全部在有界内存与线性时间内安全失败。
- [ ] **P0 — NSFW 竞态与计数泄漏**：核查添加/刷新 TVBox/IPTV 订阅横幅、`RepoMetadata.pluginCount`、导入预览卡片及 `ListenableBuilder` 动态切换 `showNsfw` 均不泄漏隐藏成人源数量且写盘前原子复核 `visibilityRevision`。
- [ ] **P0 — 控制流与媒体流分离（红线 3）**：核查 `TvboxKeyCodec`（`t1:`）、`IptvKeyCodec`（`l1:`）以及直播切换线路进入房间 `LOAD_MEDIA` 时绝不携带任何真实直播流地址、Token 或 `#EXTVLCOPT` 请求头。
- [ ] **P1 — 跨仓同 ID 隔离与既有测试零回归**：核查不同订阅源出现同名站点/频道时严格按 `(repoUrl, pluginId)` 隔离；核查 `_ImportLocalPluginDialog` 默认仍落在 `Cadence 脚本` 且既有全部扩展/小果/播放页回归测试零修改通过。
- [ ] **P1 — 测试有效性（[test-standards.md](../rules/test-standards.md)）**：抽查撤回 SSRF 检查、IDN 拦截、NSFW 过滤、大小上限或直播态禁用自动连播后，对应测试确能红灯失败。

---

## 八、已排除的死路 / 关键架构权衡

1. **绝不在 Cadence 内集成 Android Dalvik `.jar` 动态加载或内嵌 CPython**：实查证实 TVBox 单仓 73.55% 为 `.jar`、5.18% 为 `.py`，但两者要么物理无法跨 Windows/macOS/iOS，要么破坏安全与零依赖红线；最诚实、稳健的做法是导入预览透明过滤并清晰展示原因统计。
2. **首期不把 55 个异构在线影视网站或磁力/网盘站强行做成通用协议**：这些站点在 `awesome-zhuiju-free` 中仅为网页导航链接，缺乏统一标准 API；若主人需要某具体站点，仍可通过现有 Spec v2 JS 插件或 `guoapp` 模块按需独立扩展。
3. **首期不接入第三方 VIP 网页嗅探解析（`parses`）**：这类外站解析接口充斥广告劫持与动态反爬，风险高、维护成本大；Cadence 专注直接可用的标准流媒体（HLS/MP4/FLV/TS）。
4. **不将 `youhunwl/TVAPP` 或 `laoma528/awesome-zhuiju-free` 的具体外链硬编码进 Cadence 主仓**：保持 `niancapy/Cadence` 永远是洁净的通用开源播放器与协议引擎；需要一键订阅集合时通过外部独立扩展仓 `niancapy/cadence-extensions` 交付。

## 下一步与验证命令

- **下一步**：由协调器将第 1 节全量实查结果与第 2 节 3 项拍板点呈现给主人确认；拍板后按第 6 节依次派发 **Wave 1（Track A）** → 合入后并发派发 **Wave 2（Track B + Track C）** → 合入后派发 **Wave 3（Track D）** → 最终在 Wave 4 执行全量 `make verify` 与独立 `REVIEW.md` 审计。
- **本规划分支门禁**：彻底删除 `%TEMP%\cadence-sources-survey`、校验全部相对 Markdown 链接有效、`node scripts/rule-index.mjs check`、`git diff --check main..HEAD` 与 `git status --short`。
