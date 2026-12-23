# Cadence Extension Spec v2 与 Keiyoushi/Mihon 通用批量转换器施工计划（2026-12-23）

> 架构调研结论、Spec v2 规范落点与 3 轨零重叠并行施工交接文档；三轨合入并完成全量 `make verify` 与独立审阅后归档或清理。

- **目标与验收标准**：
  1. 落地 **Cadence Extension Spec v2** 统一插件格式与 QuickJS 宿主运行时 SDK（`cadence.http`、`cadence.html` Jsoup 风格 CSS 选择器引擎、`cadence.crypto`、`cadence.storage`、统一 `index.v2.json`、强制 `sha256` 校验与按需懒安装模型），**100% 向后兼容**现网 v1 视频/漫画插件与既有测试；
  2. 落地通用批量转换器 **`tools/keiyoushi-converter/`**（`index.pb` 官方索引解析 + `lib-multisrc` 高频通用主题运行时模板引擎 + 声明式 `KeiSource`/`ParsedHttpSource` Kotlin→JS 通用转译器 + 自动化契约校验与 `dist/cadence-keiyoushi-repo/` 仓库生成器），基于真实上游仓一次性全自动批量转换绝大多数可移植扩展，并对强依赖 Android `Bitmap`/DRM/WebView 的源输出精确诊断清单而非产出坏插件；
  3. 升级客户端「扩展」商店 UI（对标 Mihon 扩展商店体验）：支持百/千级扩展高性能虚拟化列表、语言筛选（`中文 / 英文 / 日文 / 全部`）、按需「安装 / 更新 / 卸载」与启停切换、以及「热门 / 最新」浏览入口，并 100% 守住 Wave 4/5 撤权对账与四尺寸 UI 回归；
  4. **零新增 Dart 外部依赖**（复用既有 `package:html`、`package:crypto`、`dio`、`quickjs_engine`），**零 Go 服务端协议破坏**（`index.v2.json` 与 `k1:` 逻辑键完全满足现网 [protocol.v1.json](../../shared/protocol/protocol.v1.json)）。
- **当前状态**：规划基线为分支 `念念/plan-plugin-v2-converter`，工作树干净。本轮仅交付[统一扩展规范（Spec v2）](../architecture/subsystems/extension-spec-v2.md)、更新[子系统设计索引](../architecture/subsystems/README.md)与规则索引、以及本施工计划，**零代码文件修改**。

## 进度

- [x] 通读 [LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[QuickJS 插件 SDK](../architecture/subsystems/plugin-sdk.md)、[漫画阅读与同步](../architecture/subsystems/comic-reader-sync.md)、[界面设计](../architecture/subsystems/ui-design.md) 及现有插件核心与 UI 源码。
- [x] 完成真实上游数据调研：下载解析 `keiyoushi/extensions/raw/repo/index.pb` 与浅克隆 `keiyoushi/extensions-source`（`@ 216ab6d4`），完成全量 1,743 扩展 / 2,844 源 / 88 主题精确统计并清理临时调研目录。
- [x] 发布正式规范 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 与冻结 3 轨零重叠接口契约。
- [ ] Wave 1（并行启动 Track A `codex` + Track B `codex`）：
  - Track A：Spec v2 Schema + QuickJS `cadence.*` 宿主 SDK + `sha256` 校验 + 按需懒安装仓库服务升级（100% 兼容 v1）。
  - Track B：`tools/keiyoushi-converter/` 通用批量转换器（`index.pb` 解析 + 20+ 高频/中文主题引擎 + 通用声明式 Kotlin→JS 转译器 + 批量契约校验 CLI + 真实全量转换实跑报告）。
- [ ] Wave 2（基于 Track A 契约启动 Track C `antigravity`）：对标 Mihon 的「扩展」商店 UI 升级（百/千级高性能列表、语言筛选、按需安装/更新/卸载、热门/最新浏览入口）与四尺寸 + Wave 4/5 撤权回归。
- [ ] 集成收口：合入 Track A + B + C，用 Track B 转换产物在真实 Flutter + QuickJS 端到端实测至少 3 个代表性转换夹具，执行全量 `make verify`，另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，执行 `compound-lessons` 更新 [LESSONS.md](../../LESSONS.md)。

---

## 一、真实上游数据调研（2026-12-23 实测）

> 调研数据源（临时目录已清理）：
> - 官方商店索引：`https://github.com/keiyoushi/extensions/raw/repo/index.pb`（实测下载大小 **129,135 bytes**，外层为 GZIP 压缩，解压后 Protobuf 原始体 **877,682 bytes**）
> - 官方源码仓库：`https://github.com/keiyoushi/extensions-source`（浅克隆 `HEAD = 216ab6d473dc983c386965e5124ccc1d61b777c2`，提交时间 `2026-12-23 10:55:23 +0500`）

### 1.1 `index.pb` 真实线格式与全局分布

1. **真实二进制格式发现**：`index.pb` 并非裸 Protobuf，而是 **GZIP 压缩的 Protobuf 消息**（魔数 `1f 8b 08`）：
   - 根消息：`f1 = "Keiyoushi"`（仓库名）、`f2 = "KEI"`（简称）、`f3 = "9add655a...75d4da2"`（签名指纹）、`f4`（官网与 Discord 链接子消息）、`f5`（仓库图标 URL）、`f101`（扩展列表容器，内含 repeated `f1` 扩展条目）。
   - 单条扩展：`f1 = name`、`f2 = pkg`（如 `eu.kanade.tachiyomi.extension.zh.manhuawu`）、`f3 = Assets`（`f1 = apkUrl`, `f2 = iconUrl`, `f501 = jarUrl`）、`f4 = libVersion`（`"1.6"`）、`f5 = versionCode`、`f6 = versionName`、`f7 = contentWarning`（与 `build.gradle.kts` 100% 对齐：`1 = SAFE`, `2 = MIXED`, `3 = NSFW`）、repeated `f8 = Source`（`f1 = id`, `f2 = name`, `f3 = lang`, `f4 = baseUrl`）。
2. **全量规模与语言分布**：
   - 总扩展包数：**1,743 个**（覆盖 **22** 个包语言目录，其中 **125** 个为多源扩展包）；
   - 总漫画源数：**2,844 个**（覆盖 **150** 个源语言标签）；
   - 分级分布（`f7`）：`SAFE(1)` **625**（35.9%）、`MIXED(2)` **622**（35.7%）、`NSFW(3)` **496**（28.5%）。

| 排名 | 扩展包语言（`pkg`） | 扩展数 | 占比 | 对应源数（`sources.lang`，含 `all` 拆分） |
| --- | --- | ---: | ---: | ---: |
| 1 | `en`（英文） | 478 | 27.4% | 590 |
| 2 | `all`（多语言） | 198 | 11.4% | 125（另拆分至各语种，其中 **42** 个含 `zh` 源） |
| 3 | `ja`（日文） | 159 | 9.1% | 210 |
| 4 | `es`（西班牙文） | 135 | 7.7% | 216 |
| 5 | `pt`（葡萄牙文） | 135 | 7.7% | 172（`pt-BR`） |
| 6 | `tr`（土耳其文） | 98 | 5.6% | 119 |
| 7 | `id`（印尼文） | 97 | 5.6% | 126 |
| 8 | `vi`（越南文） | 86 | 4.9% | 107 |
| 9 | **`zh`（中文）** | **84** | **4.8%** | **110**（含 `all` 内 MangaDex/Webtoons 等中文源） |
| 10 | `fr`（法文） | 65 | 3.7% | 120 |
| 11–22 | `ar`(62) / `th`(56) / `ru`(34) / `it`(20) / `ko`(19) / 其余 7 语种(37) | 228 | 13.1% | — |

### 1.2 `keiyoushi/extensions-source` 真实代码架构与关键发现

> **重要实测发现**：上游源码已全面演进至 **Keiyoushi Extension SDK v1.6**（Gradle Kotlin DSL `build.gradle.kts`）：
> - 模块清单使用 `keiyoushi { name = ...; versionCode = ...; contentWarning = ContentWarning.*; theme = "..."; source { lang; name; baseUrl / mirrors; id } }`，而非旧版 Groovy `ext { themePkg = ...; isNsfw = ... }`；
> - 源码基类已从旧版 `ParsedHttpSource` / `HttpSource` 统一演进为 **`@Source abstract class ... : KeiSource()`**（配套 `keiyoushi.network.Fetch` / `get` / `post`、`keiyoushi.utils.asJsoup`、`keiyoushi.utils.parseAs<T>`），核心方法为 `getPopularMangaList`、`getLatestMangaList`、`getSearchMangaList`、`getMangaUpdate`、`getPageList`。
> - 通用转换器 **必须直接面向 v1.6 `build.gradle.kts` + `KeiSource` AST/模式解析**（同时兼容读取少量仍保留 `ParsedHttpSource` 风格选择器命名的源码），这正是调研阶段避免返工的关键收益。

全仓 **1,743** 个模块（0 读取失败）精确结构分布：

| 类别 | 扩展数 | 占全仓 | 对应源数（约） | 纯 HTTP/HTML/JSON 可直转 | 需 JS/摘要辅助可转 | 可选 Bitmap 可降级 | 硬阻塞：Bitmap/DRM | 硬阻塞：WebView |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`lib-multisrc` 主题源**（88 个主题全活跃） | **753** | **43.2%** | ~901 | 610 | 39 | 0 | 93 | 11 |
| **独立源（Standalone）** | **990** | **56.8%** | ~1,836 | 848 | 20 | 4 | 72 | 46 |
| **全仓合计** | **1,743** | **100.0%** | **2,844** | **1,458 (83.6%)** | **59 (3.4%)** | **4 (0.2%)** | **165 (9.5%)** | **57 (3.3%)** |

> **关键精细核查**：
> - `lib-multisrc/madara`（224 个扩展）的 `MadaraBase.kt` 虽定义了 `protected suspend fun renderChapterDocument`（内部调 `runWebView`），但默认 `fetchChapterDocument` 是**纯 HTTP + Jsoup**；全仓 224 个 Madara 站点中**仅 2 个**实际覆写调用了 `renderChapterDocument`，**6 个**使用 Bitmap，其余 **216 个（96.4%）均为纯 HTTP/HTML/AJAX 可移植源**！
> - `lib-multisrc` 753 个模块中，**524 个（69.6%）**站点文件不超过 30 行 Kotlin（近乎纯配置声明，如 `Manhuawu.kt` 仅 5 行），**149 个（19.8%）**为 31–100 行轻量覆写，仅 **80 个（10.6%）**为 >100 行深度覆写。
> - 独立源 990 个模块的解析风格分布：纯 HTML/Jsoup **90 个（9.1%）**、纯 JSON API **271 个（27.4%）**、HTML+JSON 混合（如 HTML 嵌状态脚本或 HTML 列表 + JSON 章节）**626 个（63.2%）**、其余 **3 个（0.3%）**；其中 **283 个**自定义 OkHttp `Interceptor`，**87 个**使用 GraphQL，**265 个**含自定义偏好项。

### 1.3 `lib-multisrc` Top 20 主题精确排行与可移植性

Top 20 主题合计覆盖 **566 / 1,743 扩展（全仓 32.5%、全部 multisrc 的 75.2%）**，其中 **497 / 566（87.8%）**无硬原生阻塞：

| 排名 | 主题（`theme`） | 扩展数 | 累计占全仓 | 可移植数 | 硬阻塞（BMP/WV） | 转换器处理策略 |
| ---: | --- | ---: | ---: | ---: | ---: | --- |
| 1 | `madara` | 224 | 12.9% | **216** | 6 / 2 | **Engine 1 首批内置**（覆盖 WP Manga AJAX/HTML 列表+详情+章节） |
| 2 | `mangathemesia` | 107 | 19.0% | **105** | 2 / 0 | **Engine 1 首批内置**（覆盖 TS-Reader / MangaThemesia 标准结构） |
| 3 | `zeistmanga` | 34 | 20.9% | **34** | 0 / 0 | **Engine 1 首批内置**（Blogger Feed JSON + HTML 章节） |
| 4 | `comiciviewer` | 29 | 22.6% | 0 | 29 / 0 | **诚实标记阻塞**（`native_bitmap_descramble` 瓦片拼接） |
| 5 | `gigaviewer` | 19 | 23.7% | 0 | 19 / 0 | **诚实标记阻塞**（`native_bitmap_descramble` 4×4 网格还原） |
| 6 | `mangacatalog` | 18 | 24.7% | **18** | 0 / 0 | **Engine 1 首批内置** |
| 7 | `keyoapp` | 16 | 25.6% | **16** | 0 / 0 | **Engine 1 首批内置**（纯 JS 内联脚本解析，QuickJS 原生擅长） |
| 8 | `galleryadults` | 12（65 源） | 26.3% | **12** | 0 / 0 | **Engine 1 首批内置** |
| 9 | `yiimanga` | 12 | 27.0% | **12** | 0 / 0 | **Engine 1 首批内置** |
| 10 | `initmanga` | 11 | 27.7% | 0 | 11 / 0 | **诚实标记阻塞**（`native_bitmap_descramble`） |
| 11 | `mangahub` | 11 | 28.3% | **11** | 0 / 0 | **Engine 1 首批内置**（GraphQL/JSON + 摘要头） |
| 12 | `foolslide` | 10 | 28.9% | **10** | 0 / 0 | **Engine 1 首批内置** |
| 13 | `pizzareader` | 10 | 29.4% | **10** | 0 / 0 | **Engine 1 首批内置**（JSON API） |
| 14 | `wpcomics` | 10 | 30.0% | **10** | 0 / 0 | **Engine 1 首批内置** |
| 15 | `zinmangaart` | 8 | 30.5% | **8** | 0 / 0 | **Engine 1 首批内置** |
| 16 | `masonry` | 7 | 30.9% | **7** | 0 / 0 | **Engine 1 首批内置** |
| 17 | `yiimadara` | 7 | 31.3% | **7** | 0 / 0 | **Engine 1 首批内置**（复用 Madara 基模板） |
| 18 | `crunchyscanst` | 7 | 31.7% | **7** | 0 / 0 | **Engine 1 首批内置** |
| 19 | `uzaymanga` | 7 | 32.1% | **7** | 0 / 0 | **Engine 1 首批内置** |
| 20 | `mccms`（中文主力） | 7 | 32.5% | **7** | 0 / 0 | **Engine 1 首批内置**（中文 MCCMSWeb 模板） |

### 1.4 中文源（`src/zh/*`，84 扩展 + `src/all/*` 42 含中文扩展）精确画像

- **`src/zh/*` 84 个模块**：
  - **18 个 `lib-multisrc`（7 个主题）**：`mccms`（7：`manhuawu`、`sixmh`、`qimanwu`、`miaoqu`、`bikamanhua`、`manhuamanga`、`tibiucomics`）、`sinmh`（3：`manhuadui`、`jiuermanhua`、`jiulingmanhua`）、`goda`（2：`eighteenmanhua`、`baozimhorg`）、`dm5`（2：`dm5`、`jisumanhua`；其 `Bitmap` 仅用于可选评论转图，核心看图走 HTTP + JS 解包，可干净剥离评论图后转换）、`mmlook`（2：`dumanwu`、`rumanhua`，JS 解包）、`madara`（1：`bakamh`）、`manga18`（1：`hanman18`）。**上述 7 个中文主题全部纳入 Engine 1 首批支持**。
  - **66 个独立源**：3 个纯 HTML(Jsoup)、18 个纯 JSON API、45 个 HTML+JSON 混合。
  - **真实可移植性**：**68** 纯净可转 + **6** 仅需 JS/摘要（`bilibilimanga`、`comicabc`、`hikarinagi`、`kuaikanmanhua`、`manhuaren`、`tencentcomics`）+ **2** 可选 Bitmap 降级（`baozimanhua` 去广告条、`zaimanhua` 评论图）= **76 / 84（90.5%）无硬原生阻塞**；仅 **8 / 84（9.5%）**属硬阻塞（`bilimanga`、`boylove`、`hanabimanga`、`jinmantiantang`、`roumanwu` 的像素重排/验证码 Bitmap，以及 `bookwalkertw` 等 DRM/WebView）。

---

## 二、为什么必须采用「编译期源码转换」而非直接运行 `.apk`（与实事求是的覆盖率目标）

### 2.1 技术根因：为何不能直接执行 Mihon `.apk`
1. **跨端指令集硬隔离**：Mihon 扩展 `.apk` 内封装的是编译后的 Android **DEX 字节码**，且直接链接 `android.content.Context`、`android.graphics.Bitmap`/`Canvas`、`android.webkit.WebView`、`okhttp3`、`org.jsoup` 与 Android `SharedPreferences`。Windows / macOS / Linux / iOS 均无 Dalvik/ART 虚拟机，也无法在 Flutter 跨端进程内安全加载第三方任意 DEX 原生代码。
2. **安全与红线约束**：Cadence 架构要求所有扩展运行在 64 MiB 受限 QuickJS 沙箱内，仅通过受审计的 `cadence.*` 宿主机桥访问网络与隔离存储，禁止任意文件系统/原生系统调用。
3. **为什么「`index.pb` 元数据 + `extensions-source` 源码双引擎批量转换」是最优解**：
   - 借助 `index.pb` 一次性获取 1,743 个扩展的权威 `name`、`pkg`、`iconUrl`、`version`、`contentWarning`、`sources(id, lang, baseUrl)` 元数据；
   - 借助 `extensions-source` 的 `lib-multisrc` 模板架构，**写一套模板即可一键批量生成几十到两百余个同架构站点**；
   - 借助 `KeiSource` / `ParsedHttpSource` 声明式提取转译器，自动覆盖大量标准 HTML/CSS 与轻量 JSON 独立源；
   - 对 222 个（12.7%）强依赖 Android `Bitmap` 瓦片反混淆、DRM 阅读器或 `runWebView` 的站点，以及超出 V1 自动转译器边界的复杂多文件自定义 Kotlin 拦截器/状态机，**明确拒绝生成坏插件并输出结构化诊断报告**，保证产出仓库内每一个插件均通过语法与 QuickJS 契约校验。

### 2.2 实事求是、可量化的分阶段覆盖率目标

| 指标维度 | 数量 / 占比 | 说明 |
| --- | --- | --- |
| **理论跨端无硬原生阻塞上限** | **1,521 / 1,743（87.3%）** | 排除 165 个 Bitmap/DRM 源与 57 个硬 WebView 源后的理论上限（中文 `src/zh/*` 为 76/84 = 90.5%）。 |
| **V1 首批交付（Track B）：Engine 1（20+ 高频 & 全中文主题）** | **~480–540 扩展**（全仓 28%–31%，可移植 multisrc 74%–83%） | 覆盖 Top 17 无阻塞主题（含 `madara`、`mangathemesia`、`zeistmanga`、`mangacatalog`、`keyoapp`、`galleryadults`、`yiimanga`、`mangahub`、`foolslide`、`pizzareader`、`wpcomics`、`zinmangaart`、`masonry`、`yiimadara`、`crunchyscanst`、`uzaymanga`、`mccms`）+ 其余 5 个中文主题（`sinmh`、`goda`、`dm5`、`mmlook`、`manga18`），自动读取 `build.gradle.kts` 及轻量站点覆写配置（如 `dateFormat`、`mangaSubString`、`useNewChapterEndpoint`、`mirrors`）。 |
| **V1 首批交付（Track B）：Engine 2（通用声明式 Kotlin→JS 转译器）** | **~180–260 扩展**（全仓 10%–15%） | 自动提取标准声明式 `KeiSource` / `ParsedHttpSource`（`asJsoup()` CSS 选择器链、`GET/POST` 请求、简单 `parseAs<T>()` JSON 字段映射），严格以语法+契约验证通过为输出准入门槛。 |
| **V1 首批合并全自动交付目标** | **~660–800 个已验真扩展（全仓 38%–46%，中文 `zh` 50%–65%）** | 全部通过 `node --check`、Spec v2 JSON Schema 与 QuickJS 宿主契约自检；其余未覆盖模块均在 `conversion-report.json` / `.md` 中逐条归类原因（`blocked_bitmap_drm` / `blocked_webview` / `unsupported_theme` / `complex_custom_kotlin`），**零坏插件混入索引**。 |
| **Phase 2 演进目标（后续迭代）** | **~1,130–1,310 扩展（65%–75%+）** | 补齐剩余 ~40 个可移植 `lib-multisrc` 主题 + 增强 Engine 2 对 GraphQL / 嵌套 DTO / `cadence.crypto` 签名模式的支持。 |

---

## 三、通用批量转换器架构（`tools/keiyoushi-converter/`）

采用 **Node.js ESM（零重型构建工具，复用仓内已装 Node 24/26）** 实现独立 CLI 工具，支持本地源目录或自动拉取：

```mermaid
flowchart LR
    A["index.pb (GZIP Protobuf)"] --> P1["index-pb-decoder.mjs"]
    B["extensions-source (Git/本地目录)"] --> P2["gradle-kts-parser.mjs & capability-scanner.mjs"]
    P1 --> M["Metadata Merger (pkg/lang/nsfw/icon/sources)"]
    P2 --> M
    M --> C{"能力门禁与路由"}
    C -->|"硬阻塞 Bitmap/DRM/WebView"| R["Diagnostic Collector"]
    C -->|"命中已支持 lib-multisrc 主题"| E1["Engine 1: Multisrc Theme Emitter"]
    C -->|"声明式 KeiSource / ParsedHttpSource"| E2["Engine 2: Declarative Kotlin→JS Transpiler"]
    C -->|"复杂自定义 Kotlin / 未收录主题"| R
    E1 --> E3["Engine 3: Contract Verifier & Repo Builder"]
    E2 --> E3
    E3 -->|"通过语法+Schema+导出校验"| OUT["dist/cadence-keiyoushi-repo/<br/>index.v2.json + plugins/*.js (含 sha256)"]
    E3 -->|"自检失败降级剔除"| R
    R --> REP["conversion-report.json & conversion-report.md"]
```

### 3.1 模块划分

| 模块路径 | 职责 |
| --- | --- |
| `tools/keiyoushi-converter/cli.mjs` | CLI 入口：支持 `--index-pb <path\|url>`、`--source-dir <path>`（支持自动 `git clone --depth 1 -c core.longpaths=true` 到临时短路径以规避 Windows 260 字符 MAX_PATH 坑）、`--out-dir <path>`（默认 `dist/cadence-keiyoushi-repo`）、`--langs zh,en,ja` 可选过滤、`--verify-only`。 |
| `tools/keiyoushi-converter/lib/index-pb.mjs` | 零外部依赖 GZIP + Protobuf wire decoder，解析根信息与全部 1,743 条扩展及 2,844 条源元数据（严格处理 `f7` `SAFE/MIXED/NSFW`、`f3.f2` `iconUrl`、`f8` 多源映射）。 |
| `tools/keiyoushi-converter/lib/source-scanner.mjs` | 解析 `build.gradle.kts` 的 `keiyoushi { ... }` DSL（`name`、`versionCode`、`contentWarning`、`theme`、`source { lang, name, baseUrl, mirrors, id }`）并静态扫描 `.kt` 与 `lib-multisrc/<theme>` 能力标签，精确区分**硬阻塞**（`android.graphics.Bitmap` 像素重排、`imagedecoder`/`speedbinb`/`publus`/`clipstudioreader`、实际调用 `runWebView`/`renderChapterDocument`/`WebViewClient`）与**可忽略字符串提示**（如错误提示 `"Open in WebView"`）或**可降级可选功能**（如 `CommentsInterceptor`、`BaoziBannerInterceptor`）。 |
| `tools/keiyoushi-converter/lib/key-codec.mjs` | 共享内联到生成脚本的 `k1:` `base64url` 确定性逻辑键编解码与防 SSRF 相对路径校验片段（确保生成插件 100% 符合红线 3 与 `ComicKey`）。 |
| `tools/keiyoushi-converter/engines/multisrc/` | **Engine 1 通用主题运行时模板库**：每种主题拆分为「可复用 JS 运行时模板 + 站点覆写参数提取器」（提取 `baseUrl`、`mirrors`、`mangaSubString`、`useNewChapterEndpoint`、`dateFormat`、`headers`、自定义 CSS 选择器覆写等）。首批内置 Top 17 无阻塞高频主题 + 全 7 个中文主题（含去重共 22 套主题模板）。支持多源扩展按 `(pkg, source.lang)` 拆分为独立 `kei.<lang>.<slug>` 插件或按单语言输出。 |
| `tools/keiyoushi-converter/engines/declarative-transpiler.mjs` | **Engine 2 通用声明式 Kotlin→JS 转译器**：针对非 multisrc 独立源，基于结构化 Kotlin 词法/代码块分析器提取：① `baseUrl` / `headersBuilder` / `rateLimit`；② `getPopularMangaList` / `getLatestMangaList` / `getSearchMangaList` / `getMangaUpdate` / `getPageList`（兼容 `popularMangaSelector` / `chapterListSelector` / `pageListParse` 旧式命名）中的 HTTP 请求 URL 构造、`.asJsoup().select(...)` CSS 选择器链与属性提取（`.attr()`/`.absUrl()`/`.text()`/`.ownText()`）、以及简单 JSON `parseAs<T>()` 路径映射；输出标准 Spec v2 自包含 JS 脚本。遇到无法确定语义的自定义 `Interceptor`、复杂控制流或不支持的 Kotlin API 时直接返回 `skipped(reason)`，**绝不猜译产出坏脚本**。 |
| `tools/keiyoushi-converter/lib/verifier.mjs` | **Engine 3 自动化契约校验与仓库构建器**：对每一个生成脚本执行四道自动门禁——① `node --check` 语法检查；② 在隔离 `node:vm` 模拟 `cadence.*` 宿主沙箱中实际加载并核对 `globalThis.manifest` 字段、类型与 `capabilities` 对应异步函数导出；③ 验证生成的 ID 与模拟输出符合 `ComicKey` / 红线 3；④ 计算 UTF-8 字节流 `sha256`，写入 `outDir/plugins/<id>.js`、`outDir/index.v2.json` 以及详尽的 `outDir/conversion-report.json` / `.md`。 |
| `tools/keiyoushi-converter/test/` | 仓内精炼夹具与自动化单测（不提交数百站点脚本）：含最小合成 `index.pb` 夹具、代表性 `madara` / `mangathemesia` / `mccms` / 声明式独立源 / Bitmap 阻塞源 / WebView 阻塞源源码夹具，验证完整端到端转换、校验、报告统计与错误拦截；并纳入 `make verify` 的 `test-plugins` 门禁。 |

> **Windows 避坑备忘**（本次实测踩坑）：上游 `src/en/` 下存在 6 个极长目录名（如 `readattackontitanshingekinokyojinmanga`），克隆在深目录时易触发 Windows 260 字符 `MAX_PATH` 导致 PowerShell 读取或删除失败。CLI 自动克隆须传入 `-c core.longpaths=true` 并使用短临时路径，清理使用 Node `fs.rmSync(..., { recursive: true, force: true })`。

---

## 四、核心契约冻结（三轨跨轨接口边界）

为保证 Track A、Track B、Track C **文件零重叠、接口 100% 对齐**，冻结以下核心契约：

### 4.1 Spec v2 模型与仓储接口（Track A 定义，Track C 消费）

1. **`PluginManifest`（`client/lib/core/plugin/plugin_models.dart`）新增只读可选元数据（全量带默认值，100% 兼容现有构造调用）**：
   - `final int schemaVersion`（默认 `1`）
   - `final String lang`（默认 `'all'`）
   - `final bool nsfw`（默认 `false`）
   - `final String contentWarning`（`'safe' | 'mixed' | 'nsfw'`，默认 `'safe'`）
   - `final String baseUrl`（默认 `''`）
   - `final String iconUrl`（默认 `''`）
   - `final List<String> capabilities`（默认按类型推导 `['search', 'detail', type == 'comic' ? 'pages' : 'streams']`）
   - `final String sha256`（默认 `''`）
   - `final Map<String, Object?>? origin`（默认 `null`）
   - `final String description`（默认 `''`）
   - 兼容 getter：`String get mediaType => type;`、`bool get supportsPopular => capabilities.contains('popular');`、`bool get supportsLatest => capabilities.contains('latest');`
2. **`MediaPageResult`（`client/lib/core/plugin/plugin_models.dart`）**：
   - `class MediaPageResult { final List<MediaSearchItem> items; final bool hasNextPage; }`
   - `MediaSearchItem` 新增可选 `final Map<String, String> coverHeaders`（默认 `const {}`，仅供本机封面渲染，**不参与房间协议**）。
3. **`JsPluginRuntime`（`client/lib/core/plugin/js_plugin_runtime.dart`）新增方法**：
   - `Future<MediaPageResult> getPopular({int page = 1})`
   - `Future<MediaPageResult> getLatest({int page = 1})`
   - `Future<MediaPageResult> searchPage(String keyword, {int page = 1, Map<String, Object?> filters = const {}})`（现有 `search(keyword, {int page = 1})` 保留签名并委托至 `searchPage` 返回 `.items`）
   - `getPlayUrl(String epId, {String? mediaId})` 内部优先调用 v2 `getStream(mediaId, epId)`（若脚本导出），否则回退 v1 `getPlayUrl(epId)`。
4. **`PluginRepositoryService`（`client/lib/core/plugin/plugin_repository_service.dart`）新增按需懒安装与浏览 API**：
   - `Future<List<PluginManifest>> listCatalogPlugins()`：返回所有已订阅仓库（含 v1 与 v2）目录内的全部扩展条目 + 本地导入条目（供「扩展商店」浏览与筛选）。
   - `Future<List<PluginManifest>> listInstalledPlugins()`：返回已安装扩展（本地导入 + 已订阅 v1 仓库全部条目 + 已订阅 v2 仓库中显式安装过的条目）。现有 `listPlugins()` 保持对 v1 语义完全兼容；`searchAcrossEnabledPlugins` / `searchComicsAcrossEnabledPlugins` / `checkForUpdates` 对 v2 仓库**仅遍历已安装且启用的条目**。
   - `Future<bool> isPluginInstalled(String repoUrl, String pluginId)`
   - `Future<PluginManifest> installPlugin({required String repoUrl, required String pluginId})`：针对 v2 目录条目执行同源 HTTPS 下载、强制 `sha256` 校验、QuickJS 清单与导出校验、串行区代次复核后写入缓存并标记已安装；对 v1 条目等价于下载校验并缓存。
   - `Future<void> uninstallPlugin({required String repoUrl, required String pluginId})`：立即撤销安装记录、递增 `registrationGeneration`、清理对应脚本缓存并通知监听者（严守 Wave 4/5 撤权红线）。
   - `Future<MediaPageResult> browsePopular({required String repoUrl, required String pluginId, int page = 1})`
   - `Future<MediaPageResult> browseLatest({required String repoUrl, required String pluginId, int page = 1})`

### 4.2 Spec v2 索引与转换器接口（Track A 与 Track B 共用）

- `shared/protocol/extension-index.v2.schema.json` 由 Track A 定义为唯一规范 Schema；Track B 的 `tools/keiyoushi-converter/lib/verifier.mjs` 产出完全遵循 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 第五节定义，两轨合入后在 `make verify` 中用同一套 Schema 校验转换器夹具输出。

---

## 五、3 轨零重叠并行施工计划

> **并行调度建议**：
> - **Wave 1**：**Track A（`codex`）** 与 **Track B（`codex`）** 文件集合 **100% 零重叠**，可立即完全并行派发！
> - **Wave 2**：Track A 合入（或切出基于 Track A 的分支）后，立即派发 **Track C（`antigravity`）** 接入 Track A 的懒安装/浏览 API 完成 Mihon 级扩展商店 UI 升级，免去手写 stub 与接口合并冲突。

### Track A（`codex`）：Spec v2 Schema + QuickJS `cadence.*` 宿主 SDK + 懒安装与 `sha256` 校验仓库服务

- **独占修改文件清单**：
  - `shared/protocol/extension-index.v2.schema.json`（新增：Spec v2 索引与清单正式 JSON Schema）
  - `scripts/extension-v2-schema.test.mjs`（新增：用正反例校验 v2 索引 Schema、v1 索引兼容、`sha256` 格式与 `k1:` 逻辑键）
  - `Makefile`（仅在 `validate-json` 与 `test-plugins` 追加 `extension-index.v2.schema.json` 与 `extension-v2-schema.test.mjs`）
  - `client/lib/core/plugin/plugin_models.dart`（扩展 `PluginManifest` v2 字段、`MediaPageResult`、`coverHeaders`、`capabilities`、v1/v2 `mediaType`/`type` 兼容校验）
  - `client/lib/core/plugin/js_plugin_runtime.dart`（新增 `globalThis.cadence` 宿主 SDK：防跨源头泄漏重定向 `cadence.http`、基于既有 `package:html` 的 Jsoup 风格 `cadence.html` 文档池 + `select`/`selectFirst`/`extract` + `:contains` 支持、`cadence.crypto` 含 `sha256`/`hmacSha256`/`base64Url*`、`cadence.storage`；保留 `globalThis.sdk` 完整兼容；新增 `getPopular`/`getLatest`/`searchPage`/`getStream`）
  - `client/lib/core/plugin/plugin_repository_service.dart`（支持解析 v1 与 v2 索引、v2 订阅仅缓存目录不自动拉脚本、`sha256` 强制校验、`listCatalogPlugins`/`listInstalledPlugins`/`isPluginInstalled`/`installPlugin`/`uninstallPlugin`/`browsePopular`/`browseLatest`，严守串行区登记代次与撤权红线）
  - `client/test/core/plugin/extension_spec_v2_runtime_test.dart`（新增：QuickJS 真实引擎测试 `cadence.html` CSS 选择器与 `extract`、跨源重定向剥离私有头、`cadence.crypto`、`k1:` 逻辑键、v2 `getPopular`/`getLatest`/`search`/`getStream` 与 v1 脚本零回归）
  - `client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart`（新增：v2 订阅零脚本下载、`sha256` 篡改拒装、`installPlugin`/`uninstallPlugin` 登记代次撤权、百条级目录搜索仅访问已安装源、共看缺源对齐测试）
- **严禁触碰**：`tools/**`、`client/lib/features/**`、`client/test/features/**`、`server/**`、`client/pubspec.yaml`。
- **Track A 必跑验证**：
  - `node --test scripts/extension-v2-schema.test.mjs plugins-repo/test/*.test.js plugins/test/*.test.js`
  - `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/ test/e2e_comic_sync_wiring_test.dart`

### Track B（`codex`）：`tools/keiyoushi-converter/` 通用批量转换器与真实全量实跑报告

- **独占修改文件清单**：
  - `tools/keiyoushi-converter/package.json`（零第三方运行时依赖声明 `"type": "module"`）
  - `tools/keiyoushi-converter/cli.mjs`（CLI 主入口：支持 `--index-pb`、`--source-dir`、`--out-dir`、`--langs`、Windows `core.longpaths=true` 安全拉取）
  - `tools/keiyoushi-converter/lib/index-pb.mjs`（GZIP + Protobuf wire 解码器，完整解析 `Repo` / `Extension` / `Assets` / `Source` / `ContentWarning`）
  - `tools/keiyoushi-converter/lib/source-scanner.mjs`（`build.gradle.kts` `keiyoushi {}` DSL 解析 + 精确能力/阻塞分类器）
  - `tools/keiyoushi-converter/lib/key-codec.mjs`（`k1:` `base64url` 确定性逻辑键编解码 + 防 SSRF 校验）
  - `tools/keiyoushi-converter/engines/multisrc/*.mjs`（**Engine 1**：20+ 高频与全中文 `lib-multisrc` 通用主题模板库 + 站点覆写参数提取器，至少覆盖 `madara`、`mangathemesia`、`zeistmanga`、`mangacatalog`、`keyoapp`、`galleryadults`、`yiimanga`、`mangahub`、`foolslide`、`pizzareader`、`wpcomics`、`zinmangaart`、`masonry`、`yiimadara`、`crunchyscanst`、`uzaymanga`、`mccms`、`sinmh`、`goda`、`dm5`、`mmlook`、`manga18`）
  - `tools/keiyoushi-converter/engines/declarative-transpiler.mjs`（**Engine 2**：通用声明式 `KeiSource`/`ParsedHttpSource` Kotlin→JS 转译器，自动处理标准 HTML/CSS 选择器链与简单 JSON API 源，不可确信时安全降级为诊断记录）
  - `tools/keiyoushi-converter/lib/verifier.mjs`（**Engine 3**：`node --check` + `node:vm` 模拟 `cadence.*` 契约自检 + `sha256` 计算 + `index.v2.json` 与 `conversion-report.json`/`.md` 输出器）
  - `tools/keiyoushi-converter/test/converter.test.mjs` 及 `tools/keiyoushi-converter/test/fixtures/**`（仓内精炼代表性夹具与端到端转换测试，覆盖多主题、声明式独立源、多源拆分、Bitmap/WebView 阻塞诊断、`sha256` 与 `k1:` 校验）
  - `.gitignore`（确保 `dist/` 或 `dist/cadence-keiyoushi-repo/` 不会被误提交进 Git）
- **严禁触碰**：`client/**`、`server/**`、`shared/protocol/**`、`plugins-repo/**`、`plugins/**`。
- **Track B 必跑验证**：
  - `node --test tools/keiyoushi-converter/test/*.test.mjs`
  - **真实全量实跑验证**：拉取真实 `index.pb` 与 `keiyoushi/extensions-source` 运行一次全量批量转换输出到 `dist/cadence-keiyoushi-repo/`，在交付汇报中贴出真实 `conversion-report.md` 摘要（成功转换数、按主题/引擎分布、中文源覆盖数、阻塞与跳过分类明细、全部生成脚本语法与契约通过率 100%），并确认未将 `dist/` 提交进 Git。

### Track C（`antigravity`）：对标 Mihon 的「扩展」商店 UI 升级与「热门 / 最新」浏览入口

- **独占修改文件清单**：
  - `client/lib/features/plugins/plugin_hub_controller.dart`（升级对接 Track A 的目录/已安装分离状态：`catalogPlugins`、`installedPlugins`、`installingPluginKeys`、`installPlugin`、`uninstallPlugin`、`browsePopular`、`browseLatest`；同步维护 Wave 4/5 撤权与持久化对账、`catalogRevision` 变更作废规则，保持 v1 仓库行为零回归）
  - `client/lib/main.dart`（仅接线 `createPluginHub` 新增的 `onInstallPlugin` / `onUninstallPlugin` / `onBrowsePopular` / `onBrowseLatest` 桥接回调，保持零破坏）
  - `client/lib/features/home/widgets/plugin_hub_sheet.dart`（及可拆分独立子组件 `client/lib/features/plugins/widgets/extension_store_list.dart`、`extension_browse_page.dart`）：
    - 分段升级为清晰的 Mihon 体验：**`已安装` | `扩展商店` | `聚合搜索`**（兼容既有 Widget Key `plugin_tab_installed` / `plugin_tab_search` 避免破坏既有测试，或平稳映射并更新对应测试）；
    - **高性能百/千级扩展列表**：使用 `CustomScrollView` + `SliverList.builder`（严禁把 800 条扩展塞进 `SingleChildScrollView + Column` 造成掉帧！），支持顶部实时本地名称/ID 筛选输入框 + **语言筛选胶囊**（`全部 / 中文 / 英文 / 日文 / 多语言 / 其他`，默认支持高亮中文与多语言）+ 媒体类型筛选（`全部 / 影视 / 漫画`）+ NSFW 默认折叠开关（尊重 `contentWarning` / `nsfw`）；
    - **按需「安装 / 更新 / 卸载」与启停交互**：每行展示扩展图标（安全加载失败回退图标）、名称、语言标签、媒体徽标、版本号；未安装条目显示轻量 tonal「安装」按钮（安装中显示精确进度环）；已安装条目提供启停 `Switch`、「更新」角标（有新版时）、「热门/最新」快捷浏览入口与「卸载」确认操作；
    - **「热门 / 最新」浏览页（`ExtensionBrowsePage`）**：针对声明了 `"popular"` 或 `"latest"` 能力的已安装扩展，提供 `热门 | 最新` 分段 + 复用既有 `MihonPosterCard`（`2:3` 封面墙、支持加载下一页分页、`coverHeaders` 透传），点击漫画直达既有 `ComicDetailPage`、点击影视直达既有 `VideoDetailPage`（零重复造轮子，完整保留独看/热邀共看/书架收藏链路）；
    - 严格遵守 `LESSONS.md` 与 [ui-design.md](../architecture/subsystems/ui-design.md) 全部视觉与安全区规范（去硬框 Material 3 Tonal、`SafeArea(top: false)` + `cadenceExtraBottomClearance` 避让 48dp 三键栏、四尺寸零溢出）。
  - `client/test/features/plugins/extension_store_v2_ui_test.dart`（新增：模拟 500+ 条 v2 扩展目录流畅渲染、语言筛选 `中文/英文/日文/全部`、按需安装/更新/卸载与撤权后立即清除旧命中、热门/最新分页浏览进详情页、以及四尺寸 `1280×800 / 844×390 / 390×844 / 320×700` + 48dp 安全区零溢出回归）
  - 既有 UI 回归测试守护：`client/test/features/home/uiux_skeleton_v2_test.dart`、`client/test/features/home/mihon_r2_review_regressions_test.dart`、`client/test/features/home/mihon_r3_review_regressions_test.dart`（仅在需要适配新增 UI 结构时最小同步，严禁删减或弱化任何 Wave 4/5 撤权与隐私断言）。
- **严禁触碰**：`client/lib/core/**`、`server/**`、`shared/protocol/**`、`tools/**`、`client/pubspec.yaml`。
- **Track C 必跑验证**：
  - `cd client && flutter analyze --no-pub && flutter test --no-pub`
  - 全仓合入后运行 `make verify`。

---

## 六、已排除的死路与关键防坑备忘

1. **不要试图在客户端解析或执行 `.apk`/DEX**：跨端不可行且违背 QuickJS 安全沙箱与红线；统一采用「编译期源码转换 → `index.v2.json` + 自包含 Spec v2 JS → 端上按需下载 + `sha256` 校验 + QuickJS 执行」。
2. **不要把数百个转换后的第三方站点 JS 提交进 Cadence 主仓库**：主仓仅保留转换器源码、规范 Schema 与精炼测试夹具；批量产出的仓库目录放 `dist/cadence-keiyoushi-repo/`（独立部署到 GitHub Pages / R2 / 自建 HTTPS 托管）。
3. **不要沿用旧版「订阅即全量参与搜索」语义处理 v2 大仓库**：800 扩展仓库必须在核心层严格区分 `Catalog` 与 `Installed`，否则首次搜索即触发全量下载与并发 QuickJS 内存雪崩。
4. **不要让 Mihon 站点相对路径（如 `/manga/123`）直接作为 `mediaId` / `chapter_id`**：会直接触发 `ComicKey` 和红线 3 拦截；统一用 `k1:<base64url>` 确定性逻辑键编解码，并在解码端严防 `//` 与 `..` SSRF。
5. **不要在 `PluginHubSheet` 中用 `SingleChildScrollView + Column` 渲染百/千级扩展列表**：必须切换为 `CustomScrollView` + `SliverList.builder` 懒构建，防止移动端卡顿。
6. **不要把 Kotlin 里的 `"Open in WebView"` 提示字符串误判为硬 WebView 阻塞，也不要把 `MadaraBase` 的可选 `renderChapterDocument` 误判为全部 224 个 Madara 站点都不可转**：转换器能力扫描器必须精确识别实际调用点。
7. **不要忘记 Windows 长路径（`MAX_PATH`）与跨盘构建坑**：转换器拉取上游仓库须启用 `-c core.longpaths=true`；Android 构建继续遵循 [LESSONS.md](../../LESSONS.md) 的 JDK 21 + `kotlin.incremental=false` 约定。

## 下一步与验证命令

- **下一步**：协调者确认后，Wave 1 并行派发 Track A（`codex`）与 Track B（`codex`）；Track A 合入后派发 Track C（`antigravity`）；三轨合入后补齐端到端真实 QuickJS 夹具联调并执行独立审阅与错题复盘。
- **全量验收命令**：`make verify` + `node --test tools/keiyoushi-converter/test/*.test.mjs`。
