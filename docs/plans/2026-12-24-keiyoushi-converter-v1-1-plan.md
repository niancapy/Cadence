# Keiyoushi 通用批量转换器 v1.1 与 `cadence.crypto` / 高频中文源模板升级施工计划（2026-12-24）

> 面向 `codex` 多 Worker 零冲突并行的完整架构调研与施工交接文档；三轨合入并完成全量实跑、`make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审阅后归档或清理。

- **目标与验收标准**：
  1. **路线 1（Track A · 零依赖 `cadence.crypto` v2.1 宿主原语）**：在**零改动 `client/pubspec.yaml` / `client/pubspec.lock`** 且 100% 向后兼容 Spec v2 的前提下，向 [JsPluginRuntime](../../client/lib/core/plugin/js_plugin_runtime.dart) 新增纯 Dart + 既有 `package:crypto` / `dart:io` 实现的轻量加密/编码/解压原语（`aesDecrypt`、`aesEncrypt`、`pbkdf2`、`sha1`、`hmacSha1`、`hexEncode`、`hexDecode`、`xorBytes`、`gunzip`），设严格输入长度与防 Zip Bomb 安全上限，绝不引入 `eval`；同步更新 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 与 QuickJS 沙箱单测。
  2. **路线 2（Track B1 · 通用转换器 v1.1 核心升级）**：严守通用化铁律（零单站硬编码），系统性升级 `tools/keiyoushi-converter/` 的静态 `HttpUrl.Builder`/表达式求值器、HTML+JSON 混合提取管线、`FormBody`/JSON POST 构造器、14+ 个高 ROI `lib-multisrc` 通用主题与 6 个加密主题模板、主题安全覆写白名单、安全 Header/Hint 拦截器分级，以及零 `eval` 纯 JS 确定性解码库（`Unpacker` / `LZString` / `Nuxt IIFE`）。
  3. **路线 3（Track B2 · 高频中文源协议/站点模板补齐）**：在独立目录 `tools/keiyoushi-converter/engines/zh-templates/` 为通用转译器确实无法自动覆盖的高频中文漫画源（如拷贝漫画 `kaobeimanhua`、漫画柜 `manhuagui`、再漫画 `zaimanhua`、Komiic `komiic`、快看漫画 `kuaikanmanhua`、MangaBZ `mangabz`、绅士漫画 `wnacg`、漫蛙 Me `manwame`、如漫画镜像 `rumanhuaunoriginal`、爱奇艺漫画 `iqiyi`、看漫 `kanman` 等）提供可复用模板与离线夹具，经同一 `verifier.mjs` 门禁合流输出进同一份 `index.v2.json`。对原生 Bitmap 反混淆、二进制图片流解密、PoW 反爬挑战、动态 `eval` 与强制账号登录源诚实标注阻塞/暂缓，**零坏插件混入索引**。
  4. **验收门禁**：原有 **705** 个插件零倒退（或记录合理原因）；`--verify-only` 100% 通过；每个新增通用模式与中文模板均配离线回归夹具，且在真实 Flutter QuickJS 引擎下完成端到端回环验证；`make verify` 全绿并通过独立 `REVIEW.md` 审阅。
- **当前状态**：规划基线为分支 `念念/plan-converter-v1-1`（基于 `2503b48`），本轮仅新增本施工计划文档，**0 代码文件修改，`client/pubspec.lock` 零差异**。

## 进度

- [x] 通读 [LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[测试规范](../rules/test-standards.md)、[统一扩展规范（Spec v2）](../architecture/subsystems/extension-spec-v2.md)、[v1.0 施工计划](2026-12-23-extension-spec-v2-and-keiyoushi-converter-plan.md) 及 `tools/keiyoushi-converter/**` 全部源码。
- [x] 核对现存全量转换基线（`conversion-report.json` / `.md`，上游 `216ab6d4`），并在隔离临时目录浅克隆 `keiyoushi/extensions-source @ 216ab6d473dc983c386965e5124ccc1d61b777c2` 完成全仓 2,844 源与全部 68 个未通过 `src/zh/*` 源的真实 Kotlin 模式聚类与逐站可行性核查（提交前已清理临时克隆目录）。
- [ ] Wave 1（三轨文件 100% 零重叠并行）：
  - Track A（`codex`）：`cadence.crypto` v2.1 宿主原语（纯 Dart AES/PBKDF2/XOR/Hex/SHA1/Gunzip）+ Spec v2 文档更新 + NIST/RFC 向量与 QuickJS 沙箱单测。
  - Track B1（`codex`）：`tools/keiyoushi-converter/` 通用静态求值器、HTML+JSON 混合管线、14+ 新主题与 6 加密主题、覆写白名单、安全拦截器分级与 `codecs.mjs`。
  - Track B2（`codex`）：`tools/keiyoushi-converter/engines/zh-templates/` 高频中文源模板库与离线夹具单测。
- [ ] Wave 2（集成与端到端验真）：合入 Track A + B1 + B2，补充真实 Flutter QuickJS 端到端回环测试（覆盖 `cadence.crypto` AES/PBKDF2/XOR、通用 `HttpUrl.Builder`/混合 JSON+HTML、新主题与高频中文模板），全量实跑上游 `index.pb` + `extensions-source` 并执行 `--verify-only`、`make verify` 与独立 `REVIEW.md` 审阅。

---

## 一、数据驱动的根因聚类（上游 `216ab6d4` 全量实测）

> 统计真源：现有 v1.0 全量实跑报告（`216ab6d473dc983c386965e5124ccc1d61b777c2`，扫描 **1,743** 包 / **2,844** 源）与对应同 commit 真实 Kotlin 源码全量扫描。

### 1.1 基线总览（v1.0）

| 维度 | 通过（源 / 总源） | 通过率 | 未通过：`manual` | 未通过：`blocked` | 说明 |
| --- | ---: | ---: | ---: | ---: | --- |
| **全语种（Global）** | **705 / 2,844** | **24.8%** | 1,501（52.8%） | 638（22.4%） | 覆盖 421 / 1,743 包（Tier 1: 439，Tier 2: 266） |
| **`zh` 精确** | **20 / 110** | **18.2%** | 67（60.9%） | 23（20.9%） | 含 `src/zh/*` 与 `src/all/*` 下 `lang=zh` |
| **`zh*`（含变体）** | **29 / 144** | **20.1%** | 79（54.9%） | 36（25.0%） | 含 `zh`、`zh-Hans`、`zh-Hant`、`zh-CN`、`zh-TW`、`zh-HK` |
| **`src/zh/*`（中文包）** | **17 / 85 源（17 / 84 包）** | **20.0% / 20.2%** | 49 源（49 包） | 19 源（18 包） | `kutoon` 单包含 `zh` + `zh-Hant` 两源 |

### 1.2 全仓与中文未通过原因分布总表

| 分类 | 诊断原因（`reason`） | 全球源数（包数） | 占全仓 | `zh` 精确 | `zh*`（含变体） | `src/zh/*` | v1.1 核心策略 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| `manual` | `unresolved_search_request` | **726** (529) | 25.5% | 31 | **37** | **22** | **B1 通用路由求值器**（最大头）+ B2 兜底 |
| `blocked` | `native_bitmap_descramble` | 265 (150) | 9.3% | 7 | 12 | 4 | 诚实阻塞（需像素级图像反混淆） |
| `manual` | `custom_interceptor_or_protocol` | **247** (140) | 8.7% | 17 | **21** | **13** | **B1 安全头/提示拦截器放行** + B2 协议模板 |
| `blocked` | `binary_crypto` | **237** (82) | 8.3% | 14 | **19** | **14** | **A `cadence.crypto` + B1/B2** 解放纯文本加密；图片流诚实阻塞 |
| `manual` | `unsupported_theme` | **182** (113) | 6.4% | 2 | 2 | 0 | **B1 新增 14+ 高 ROI 通用主题**（含 `hentaihand` 53 源） |
| `manual` | `custom_kotlin_override` | **137** (108) | 4.8% | 7 | **7** | **4** | **B1 主题安全覆写白名单** + B2 兜底 |
| `blocked` | `blocked_webview` | 102 (49) | 3.6% | 0 | 2 | 0 | 诚实阻塞（依赖 WebView 渲染/Cookie） |
| `manual` | `custom_post_body` | **102** (20) | 3.6% | 2 | **3** | **1** | **B1 增强 FormBody + JSON POST** |
| `manual` | `unresolved_selectors` | **83** (78) | 2.9% | 6 | **7** | **7** | **B1 扩展/助手函数跟踪 + 属性回退** |
| `blocked` | `blocked_bitmap_drm` | 34 (29) | 1.2% | 2 | 3 | 1 | 诚实阻塞（Publus / ImageDecoder DRM） |
| `manual` | `unresolved_json_mapping` | **23** (23) | 0.8% | 2 | **2** | **2** | **B1 解耦 HTML/JSON 混合管线** |
| `manual` | `custom_page_logic` | 1 (1) | <0.1% | 0 | 0 | 0 | 维持 manual |

### 1.3 各失败集群真实 Kotlin 模式深度统计

#### （1）`unresolved_search_request`（全球 726 源 / 529 包，`zh*` 37 源，`src/zh/*` 22 源）

> **核心发现**：726 源中 **100.0%（726/726）** 均为 Keiyoushi v1.6 `KeiSource`（0 个旧版 `ParsedHttpSource`）。v1.0 [declarative-transpiler.mjs](../../tools/keiyoushi-converter/engines/declarative-transpiler.mjs) 的 `route()` 仅匹配单行字面量 `"$baseUrl/..."` 与裸 `addQueryParameter("k", query|page)`，几乎与 v1.6 真实写法全面错配。

| 真实 Kotlin 模式 | 全球源数（占比） | 全球包数 | `zh*` 源数（占比） | `src/zh/*` 源数 | 典型源码示例 |
| --- | ---: | ---: | ---: | ---: | --- |
| `toHttpUrl().newBuilder()` 链式构造 | **577 (79.5%)** | 399 | **32 (86.5%)** | 18 (81.8%) | `baseUrl.toHttpUrl().newBuilder().apply { addPathSegment("search") ... }` |
| `add(Encoded)QueryParameter(...)` | **574 (79.1%)** | 397 | **29 (78.4%)** | 16 (72.7%) | `.addQueryParameter("page", "$page")` / `page.toString()` |
| 字符串模板表达式 `${...}` | **564 (77.7%)** | 398 | **25 (67.6%)** | 12 (54.5%) | `"$apiUrl/v1/search?q=$query&since=${(page - 1) * 10}"` |
| `parseAs<T>()` JSON 解析（纯 JSON 或混合） | **522 (71.9%)** | 373 | **29 (78.4%)** | 16 (72.7%) | `client.get(url, Fetch.XHR).parseAs<SearchDto>()` |
| `asJsoup()` HTML 解析（纯 HTML 或混合） | **493 (67.9%)** | 366 | **27 (73.0%)** | 16 (72.7%) | `client.get(url, Fetch.DOCUMENT).asJsoup()` |
| `if (query.isNotBlank() / isEmpty())` 分支 | **411 (56.6%)** | 302 | **23 (62.2%)** | 15 (68.2%) | 有词走搜索，无词走默认分类或 `getPopularMangaList` |
| `addPathSegment` / `addPathSegments` | **276 (38.0%)** | 204 | **17 (45.9%)** | 9 (40.9%) | `.addPathSegment("search").addPathSegment(query)` |
| 非 `$baseUrl` 常量（`apiUrl` / `comicHomepage` 等） | **177 (24.4%)** | 134 | **11 (29.7%)** | 5 (22.7%) | `comicHomepage.toHttpUrl()`、`baseUrlWithLang.toHttpUrl()` |
| `buildString { ... }` 拼路径 | 169 (23.3%) | 97 | 2 (5.4%) | 0 | `buildString { append(baseUrl); ... }` |
| 页码算术表达式（`page - 1` / offset） | 122 (16.8%) | 102 | 5 (13.5%) | 3 (13.6%) | `((page - 1) * DEFAULT_PAGE_SIZE).toString()` |
| `baseUrl + ...` 字符串拼接 | 116 (16.0%) | 97 | 8 (21.6%) | 4 (18.2%) | `client.get(baseUrl + manga.url)` |

#### （2）`custom_interceptor_or_protocol`（全球 247 源 / 140 包，`zh*` 21 源，`src/zh/*` 13 源）

| 模式分类 | 全球源数（包数） | `zh*` 源数 | 代表站点 | v1.1 处理策略 |
| --- | ---: | ---: | --- | --- |
| 仅增删固定 Header/Cookie、错误提示、可选评论/文字图拦截器 | **~90 (54)** | **6** | `myreadingmanga`（去 `X-Requested-With`）、`wnacg`（登录提示）、`manhuagui`（加 `Cookie: isAdult=1`）、`zaimanhua`（`CommentsInterceptor`）、`webtoons`（`TextInterceptor` + 重试） | **B1 静态识别为安全无副作用拦截器**，提取静态头至 `config.headers`，不再一刀切拒转 |
| 强制鉴权/会话刷新/请求签名 | ~117 (63) | 10 | `picacomic`、`noyacg`、`vomic` | 需账号登录者诚实暂缓；匿名可用者（`zaimanhua`、`komiic`）由 B2 跳过可选登录态 |
| 二进制响应体改写 / 图片流加密 / 反爬 PoW | ~55 (30) | 6 | `manwamanhua`、 `hikarinagi`（图片流加密）、`baozimanhua`（PoW）、`akuma`（DDosGuard） | **严禁绕过 PoW/反爬**；图片字节流解密归入 `blocked_image_crypto` |
| `GraphQL` / `parseAsProto` | 15 (7) | 1 (`komiic`) | `komiic`（公开匿名 GraphQL） | `parseAsProto` 维持 manual；高频匿名 GraphQL 由 B2 承接 |

#### （3）`unsupported_theme`（全球 182 源 / 113 包，`zh*` 2 源）— 全球 Top 15 未内置主题

| 排名 | 主题（`theme`） | 源数 | 包数 | 中文源 | 架构与拦截器 | v1.1 建议 |
| ---: | --- | ---: | ---: | ---: | --- | --- |
| 1 | **`hentaihand`** | **53** | 2 | **2** | 纯 JSON REST（`/api/comics`），`authIntercept` 默认空账号可匿名跳过 | **B1 首批内置（极高 ROI）** |
| 2 | **`mangaverse`** | **15** | 2 | 0 | WP `admin-ajax.php` JSON + HTML，无拦截器 | **B1 首批内置** |
| 3 | **`guya`** | **6** | 4 | 0 | 纯 JSON API，无拦截器 | **B1 首批内置** |
| 4 | `iken` | 6 | 6 | 0 | JSON+HTML，含自定义拦截器与鉴权 | v1.2 评估 |
| 5 | **`solomanga`** | **6** | 6 | 0 | 纯 HTML（仅 98 行 Kotlin），无拦截器 | **B1 首批内置** |
| 6 | `grouple` | 6 | 6 | 0 | 含 SSO 登录拦截器（834 行） | 暂缓 |
| 7 | **`zmanga`** | **5** | 5 | 0 | HTML+JSON，无拦截器无鉴权 | **B1 首批内置** |
| 8 | `mangataro` | 4 | 2 | 0 | JSON+HTML（626 行），含 token | v1.2 评估 |
| 9 | `zing` | 4 | 4 | 0 | 含自定义 TLS TrustManager | 暂缓 |
| 10 | `kemono` | 3 | 3 | 0 | 1,236 行复杂多媒体 API | 暂缓 |
| 11–15 | **`mangareader`(3)、`vercomics`(3)、`rawspa`(3)、`gattsu`(3)、`multichan`(3)** + `fansubscat`(2)/`mangadventure`(2)/`monochrome`(2)/`bakkin`(2) | **23** | 22 | 0 | 均无拦截器、无鉴权、纯 HTML/JSON（147–376 行） | **B1 首批内置** |

> 首批新增 **14 个**纯净高 ROI 主题（总覆盖 **108 源 / 41 包**，含 **2 zh**），叠加加密原语后同时解放 **6 个**既有/已阻塞主题（`mmlook` 2、`mccms encryptedPageList` 2、`mangahub` 11、`koi` 5、`aurora` 4、`mangotheme` 1 = **25 源 / 25 包**，含 **4 zh**），合计单靠主题扩容即覆盖 **133 源（含 6 zh）**！

#### （4）`custom_kotlin_override`（全球 137 源 / 108 包，`zh*` 7 源，`src/zh/*` 4 源）

- **按主题分布**：`madara` **61**、`galleryadults` **33**、`mangathemesia` **13**、`wpcomics` **7**、`zeistmanga` **7**、`fmreader` 4、`mangacatalog` 3、其余 7 主题合计 9。
- **按触发符号分布**：`addInterceptor` **40**、`override suspend fun getSearchMangaList` **37**、`override fun pageListParse` **12**、`override fun parseChapterList` **11**、`override fun parsePages` **8**、`override suspend fun getPageList` **7**、其余 22。
- **可纳入安全覆写白名单的四大通用模式（预计直接释放 35–48 源，含 2–3 zh）**：
  1. `addInterceptor(acceptHeaderInterceptor())` 或仅增删固定头的简单拦截器（如 `komikdewasa`、`komikindo`）→ 自动提取头并放行；
  2. 单行 CSS 选择器覆写 `parsePageList` / `pageListParse`（如 `doctruyen3q`、`toptruyen` 的 `response.asJsoup().select("...").mapIndexed`）→ 覆盖 `config.pages` 并放行；
  3. 仅包装 `super.getSearchMangaList(...)`、覆写 `searchQueryParameter`、或仅处理可选 `filters` 而关键字搜索沿用主题基类路径（如 `hentai20ink`、`aquamanga`、`allporncomic`、`hentaiclap`）→ 提取参数后沿用主题基类；
  4. 仅调用 `super.parseChapterList(document, url.replace(...))` 或纯排序/过滤（如 `nhentaiwebsite`、`manhwaclubnet`）→ 支持可选 `chapterUrlReplace` / 列表过滤规则。

#### （5）`unresolved_selectors`（83 源，`zh*` 7）+ `unresolved_json_mapping`（23 源，`zh*` 2）+ `custom_post_body`（102 源，`zh*` 3）

- **`unresolved_selectors` 精确缺口**：缺 `chapters` **68 源**（其中 17 源因调用 `document.toSChapters()` 等扩展助手函数未被追踪，如 `src/zh/dogemanga`）、缺 `items` **44 源**、缺 `pageAttr` **36 源**（含 `absUrl("data-original").ifEmpty { absUrl("src") }` 与 `imgAttr()`，如 `src/zh/mangaxiaosi`）、缺 `searchSelector` **35 源**、缺 `pages` **27 源**。
- **`unresolved_json_mapping` 精确缺口**：23 包中 **14 包（60.9%）**为「**JSON 搜索列表 + HTML 详情/页表**」混合架构（包括全部 2 个中文源 `src/zh/cmanhua`、`src/zh/mhkami`），因 v1.0 `parseJson()` 强制要求三个方法全部含 `parseAs<` 而被误杀！
- **`custom_post_body` 精确缺口**：`buildJsonObject` / `toJsonRequestBody()` 占 **86 / 102 源**（6 包，含 `xcomic` 77 源、`webcomics` 5 源）；另有 `FormBody.Builder` 中含 `query.trim()`、`"$page"`、算术表达式（如 `cutiecomics`、`hypercomic`）被 v1.0 过严正则拒绝。

#### （6）`binary_crypto` 专项评估（全球 237 源 / 82 包，`zh*` 19 源 / 16 包，`src/zh/*` 14 源 / 13 包）

实测全仓 82 包的加密算法与**加密目标**分布如下：

| 加密目标分类 | 全球源数（包数） | `zh*` 源数（包数） | 实际使用算法 | v1.1 可行性结论 |
| --- | ---: | ---: | --- | --- |
| **A. 非 AES 纯文本解包/编码（误标为 `binary_crypto`）** | **9 (9)** | **2 (2)** | `Unpacker(p,a,c,k,e,d)` + `Base64` + `XOR`（`mmlook`：`dumanwu`、`rumanhua`；`aurora` 4 源） | **立即可解**：零 AES、纯 JS/基础 `xorBytes` 即可彻底解锁 |
| **B. 纯文本 / JSON / 页面 URL 的 AES / PBKDF2 加解密** | **68 (30)** | **5 (5)** | `AES-CBC`（`mccms encryptedPageList`: `qimanwu`/`sixmh`；`kaobeimanhua`、`manwame`、`rumanhuaunoriginal`、`mangahub` 11、`mangotheme` 1）、`PBKDF2+AES-CBC`（`koi` 5）、`AES-GCM`（`aesir` 2） | **极高 ROI，纳入 v1.1 Track A**：仅需纯 Dart 无新依赖 `cadence.crypto` 原语，即可一次性解锁 ~25 主题源 + 全部 5 个中文文本加密源！ |
| **C. 二进制图片响应字节流解密（OkHttp `Interceptor` 改写 JPEG/PNG 字节）** | **160 (43)** | **11 (8)** | `response.aesDecrypt` / `aesDecryptWithPrependedIv` / `ImageCipher` / `Bitmap` 切片（`manwa`、`kutoon`、`creativecomic`、`bilibilimanga`、`jinmantiantang`、`mangamillion`、`yaoime`；另 `manwamanhua`/`hikarinagi` 在 `custom_interceptor` 中亦属此类） | **诚实阻塞（v1.2+ 规划）**：Cadence Spec v2 插件只向 Flutter 图片加载器返回 `url + httpHeaders`，无二进制响应体解密管线，绝不强行生成坏插件 |
| **D. RSA 非对称设备注册（无图片加密）** | 1 (1) | 1 (`manhuaren`) | `RSA/ECB/PKCS1Padding` + `MD5` 签名 | 暂缓至后续迭代（不阻塞 v1.1） |

> **关键架构取舍结论**：将 **纯数据加解密（类别 A + B）** 拆为独立零重叠的 **Track A（零 `pubspec.lock` 改动扩展 `cadence.crypto`）** 收益远大于风险——仅增加 ~280 行零依赖纯 Dart 密码原语与 NIST 向量单测，既永久补齐 Spec v2 平台基础设施，又在 v1.1 同步解锁 `qimanwu`、`sixmh`、`kaobeimanhua`、`manwame`、`rumanhuaunoriginal` 等高频中文源及 `mangahub`/`koi`/`aurora`/`mangotheme` 等全球主题，且与 Track B1/B2 零文件冲突。

---

## 二、v1.1 三轨零重叠架构方案

```mermaid
flowchart LR
    subgraph Wave1["Wave 1（三轨 100% 零文件重叠并行）"]
        TA["Track A (codex)<br/>client/lib/core/plugin/plugin_crypto.dart<br/>js_plugin_runtime.dart + extension-spec-v2.md<br/>零 pubspec.lock 改动"]
        TB1["Track B1 (codex)<br/>tools/keiyoushi-converter/lib/* & engines/*<br/>通用求值器 + 混合管线 + 14+6 主题<br/>+ 覆写白名单 + codecs.mjs"]
        TB2["Track B2 (codex)<br/>tools/keiyoushi-converter/engines/zh-templates/*<br/>高频中文源模板库 + 离线夹具"]
    end
    subgraph Wave2["Wave 2（集成 + 真实 QuickJS 回环验真）"]
        INT["cli.mjs 统一输出 index.v2.json<br/>verifier.mjs 全量门禁 (--verify-only)<br/>Flutter QuickJS E2E 回环测试 + make verify + REVIEW.md"]
    end
    TA --> INT
    TB1 --> INT
    TB2 --> INT
```

### 2.1 全局安全与架构红线（三轨共同遵守）

1. **严禁改动 `client/pubspec.yaml` 与 `client/pubspec.lock`**；严禁改动 `server/**` 与 `shared/protocol/protocol.v1.json`。
2. **严禁 `eval` / `Function` / 动态代码执行**：所有生成脚本与 `codecs.mjs` 必须 100% 通过 [verifier.mjs](../../tools/keiyoushi-converter/lib/verifier.mjs) 的禁用 API 检查及 `codeGeneration: { strings: false, wasm: false }` VM 门禁。
3. **严禁绕过反爬 / CAPTCHA / Proof-of-Work 挑战**：不得移植任何 PoW 求解器（如 `baozimanhua` 的 `GatekeeperInterceptor`）、Cloudflare/DDosGuard/Sucuri 挑战脚本。
4. **严守 Spec v2 契约与红线 3/6**：所有作品/章节 ID 严格使用 `k1:<base64url>`（拒绝跨源、路径穿越、控制字符与签名参数），图片与封面请求头逐项独立创建、不跨源泄漏，NSFW/`contentWarning` 与上游 `index.pb` 100% 一致，脚本字节流强制计算并核对 `sha256`。
5. **严禁单站硬编码混入通用模块**：Track B1 全部增强仅依赖通用 Kotlin AST/模式特征与 `lib-multisrc` 主题契约；任何针对单一中文站点的专属协议适配必须严格隔离在 Track B2 的 `engines/zh-templates/` 内。

---

### 2.2 路线 1 · Track A（`codex`）：Spec v2.1 `cadence.crypto` 宿主原语（零依赖）

#### 输入输出契约（向后兼容扩展 `globalThis.cadence.crypto`）

保留现有 7 个方法（`md5`、`sha256`、`hmacSha256`、`base64Encode`、`base64Decode`、`base64UrlEncode`、`base64UrlDecode`）零改动，新增以下异步方法（全部返回 `Promise<string>`）：

| 方法名 | 参数对象 / 签名 | 返回值 | 底层实现（零新依赖） | 安全硬上限 |
| --- | --- | --- | --- | --- |
| `sha1(text)` | `text: string` | 40 位小写 Hex | 既有 `package:crypto` `sha1` | 输入 ≤ 2 MiB |
| `hmacSha1(key, text)` | `key: string, text: string` | 40 位小写 Hex | 既有 `package:crypto` `Hmac(sha1, ...)` | 输入 ≤ 2 MiB |
| `hexEncode(text)` | `text: string` | 小写 Hex | `dart:convert` UTF-8 逐字节编解码 | 输入 ≤ 2 MiB |
| `hexDecode(hex)` | `hex: string` | UTF-8 字符串 | 同上（奇数长或非十六进制抛 `FormatException`） | 输入 ≤ 4 MiB Hex |
| `aesDecrypt(opts)` | `{ cipher: "CBC"\|"ECB"\|"CTR"\|"GCM", ciphertext, inputEncoding?: "base64"\|"hex", key, keyEncoding?: "utf8"\|"hex"\|"base64", iv?, ivEncoding?: "utf8"\|"hex"\|"base64", padding?: "pkcs7"\|"none", tag?, aad?, outputEncoding?: "utf8"\|"hex"\|"base64" }` | 解密后字符串（默认 UTF-8） | 纯 Dart FIPS-197 AES-128/192/256 + CBC/ECB/CTR/GCM（GHASH GF(2^128)） | 密文 ≤ 2 MiB；校验 key ∈ {16,24,32}B、IV 长度（CBC/CTR 16B，GCM 12B）、PKCS#7 填充与 GCM Tag 完整性；异常信息**绝不回显 key/ciphertext** |
| `aesEncrypt(opts)` | 同上对称参数（`plaintext`、`inputEncoding`、`outputEncoding`） | 密文（默认 Base64） | 同上 | 明文 ≤ 2 MiB；CTR/GCM 必须由调用方显式传 IV |
| `pbkdf2(opts)` | `{ password: string, salt: string, saltEncoding?: "utf8"\|"hex"\|"base64", iterations: number, keyLength: number, hash?: "sha256"\|"sha1" }` | 小写 Hex 派生密钥 | RFC 2898 PBKDF2-HMAC（复用 `package:crypto` `Hmac`） | `1 <= iterations <= 200000`；`1 <= keyLength <= 64`；salt ≤ 1 KiB |
| `xorBytes(opts)` | `{ data: string, dataEncoding?: "base64"\|"hex"\|"utf8", key: string, keyEncoding?: "utf8"\|"hex"\|"base64", outputEncoding?: "utf8"\|"base64"\|"hex" }` | 按循环密钥逐字节 XOR 结果 | 纯 Dart `Uint8List` | 输入 ≤ 2 MiB；key 非空 |
| `gunzip(opts)` | `{ data: string, inputEncoding?: "base64"\|"hex", rawDeflate?: boolean, outputEncoding?: "utf8"\|"base64" }` | 解压后文本或 Base64 | `dart:io` `gzip` / `ZLibDecoder(raw: true)` 流式分块限额读取 | 压缩输入 ≤ 2 MiB；**解压输出硬上限 4 MiB（超限立即中止防 Zip Bomb）** |

#### Track A 独占改造文件清单

- **新增** `client/lib/core/plugin/plugin_crypto.dart`：上述原语全部纯 Dart 实现与参数/长度/防炸弹校验。
- **修改** `client/lib/core/plugin/js_plugin_runtime.dart`：在 `_handle` 注册 `crypto.sha1`、`crypto.hmacSha1`、`crypto.hexEncode`、`crypto.hexDecode`、`crypto.aesDecrypt`、`crypto.aesEncrypt`、`crypto.pbkdf2`、`crypto.xorBytes`、`crypto.gunzip`，并在注入 JS 胶水 `_sdk` 中挂载到 `globalThis.cadence.crypto`。
- **新增** `client/test/core/plugin/plugin_crypto_test.dart`：
  - 硬编码 NIST FIPS-197 / SP 800-38A / SP 800-38D 官方向量校验 AES-128/192/256 CBC/ECB/CTR/GCM；
  - 硬编码 RFC 6070 / RFC 7914 向量校验 PBKDF2-HMAC-SHA1/SHA256；
  - 校验真实 `mccms`（16B IV + AES-CBC）、`koi`（PBKDF2 + AES-CBC）、`mmlook`（Base64 + XOR + Base64）解包链路；
  - 校验安全反例：超 2 MiB 输入、超 200,000 迭代、4 MiB+ 高压缩率 Zip Bomb、篡改 GCM Tag、非法 PKCS#7 填充、非法密钥长度全部拒绝且异常不泄漏密文/密钥。
- **修改** `client/test/core/plugin/extension_spec_v2_runtime_test.dart`：追加 QuickJS 真机调用 `cadence.crypto.*` 端到端测试。
- **修改** `docs/architecture/subsystems/extension-spec-v2.md`：更新第 4.3 节 `cadence.crypto` 契约表与安全上限。
- **严禁触碰**：`tools/**`、`client/pubspec.yaml`、`client/pubspec.lock`、`client/lib/features/**`、`server/**`、`shared/protocol/**`。

---

### 2.3 路线 2 · Track B1（`codex`）：通用转换器 v1.1 核心升级

#### 5 个通用增强模块设计

1. **M1 · `KeiSource` 通用路由与 POST 表达式求值器（`engines/declarative-transpiler.mjs` + `engines/runtime.mjs`）**
   - **常量环境收集器 `collectConstants(code, source)`**：扫描类级/伴生对象 `val` / `const val` 字符串常量（如 `apiUrl`、`API_URL`、`comicHomepage`、`baseUrlWithLang`、`requestUrl`、`DEFAULT_PAGE_SIZE`）与语言映射表，递归展开 `$baseUrl` 与简单字符串拼接，最多展开 3 层防循环。
   - **结构化 URL 构建解析器 `extractRoute(body, env)`**：
     - 识别 `X.toHttpUrl().newBuilder()`（含 `.apply { ... }`、`val builder = ...`、`val url = ...`），顺序收集 `.addPathSegment(e)` / `.addPathSegments(e)` / `.addQueryParameter(k, v)` / `.addEncodedQueryParameter(k, v)`；
     - 识别 `if (query.isNotBlank()) { ... } else { ... }` 与 `if (query.isBlank()) return ...` 顶层分支：提取搜索分支作为 `search`，无词默认分支作为 `popular` 候选；自动跳过 `filters.forEach` / `filters.firstInstance*` 可选过滤逻辑；
     - 识别局部变量别名（`val q = query.trim()`、`val keyword = ...`）与页码算术表达式（`page - 1` → `{page0}`、`(page - 1) * N` → `{offset:N}`、`(page - 1) * N + 1` → `{offset1:N}`、`if (page > 1)` 条件分页段 → `{paged:...}`）；
     - 同时兼容 `baseUrl + "/..."`、`buildString { append(...) }` 与单行 `GET(...)` / `client.get(...)`。
   - **增强 POST 构造（`FormBody` + JSON Body）**：
     - `FormBody.Builder` 支持 `.add(k, query.trim())`、`"$page"`、算术页码、常量折叠及跳过可选过滤器 `if` 块；
     - 新增识别 `buildJsonObject { put(k, v) }`、`JSONObject().put(...)` 与简单 `SearchBody(query, page, N).toJsonRequestBody()`，生成 `config.jsonBodies[mode]`，`runtime.mjs` 的 `request()` 根据是否存在 `jsonBody` 自动设 `Content-Type: application/json` 并序列化请求体。
   - **严格失败关闭（Fail-Closed）**：若展开后仍含未解析 `$` 变量、无法确定 `query` 注入点、或依赖动态签名/外部状态，立即返回原诊断原因，绝不猜测。

2. **M2 · HTML/JSON 混合提取管线与助手函数跟踪（`engines/declarative-transpiler.mjs` + `engines/runtime.mjs`）**
   - **三阶段独立引擎解耦**：在 `runtime.mjs` 允许 `config.listMode` / `config.detailMode` / `config.pagesMode` 各自独立为 `'html' | 'json'`（默认 `'html'`，100% 兼容现有脚本）；彻底解决「JSON 列表 + HTML 详情/页表」（如 `cmanhua`、`mhkami` 及全球 14+ 混合源）与「HTML 列表 + JSON 页表」无法转换的问题。
   - **跨方法与扩展函数跟踪**：除既有 `popularMangaParse` 外，扩展 `resolveHelper(methods, expr)` 支持跟踪 Kotlin 扩展函数（`fun Document.toSManga()`、`fun Document.toSChapters()`、`fun Element.toSManga()`）与私有调用（`getCards(...)`、`getMangaList(...)`、`parseSearchCards(...)`、`mangaFromElement(...)`），深度上限 2 层。
   - **增强属性与 JSON 映射**：
     - 页面图片支持多属性回退链（`absUrl("data-original").ifEmpty { absUrl("src") }`、`imgAttr()` → `runtime.mjs` 已有 `image()` 多属性回退，只需将提取出的首选属性传入 `pageAttr` 即可）；
     - JSON 列表支持顶层数组 `parseAs<List<Dto>>()`（`rows: ""`）、多级嵌套字段（`data.hit` / `data.list`）与 `urlPrefix` 拼接（如 `"/comic/" + it.slug`）。

3. **M3 · `lib-multisrc` 主题库扩容 + 安全覆写白名单（`engines/multisrc/index.mjs` + `html.mjs` + `api.mjs`）**
   - **新增 14 个纯净高 ROI 主题模板**（预计覆盖 ~95–108 源，含 2 zh）：
     - `hentaihand`（53 源 / 2 zh，纯 JSON REST `/api/comics`，默认跳过可选登录）、`mangaverse`（15 源，WP AJAX JSON + HTML）、`guya`（6，纯 JSON）、`solomanga`（6，纯 HTML）、`zmanga`（5，HTML）、`mangareader`（3，HTML）、`vercomics`（3，HTML）、`rawspa`（3，JSON）、`gattsu`（3，HTML）、`multichan`（3，HTML）、`fansubscat`（2，JSON）、`mangadventure`（2，JSON）、`monochrome`（2，JSON）、`bakkin`（2，JSON）。
   - **新增/升级 6 个加密/解包主题模板**（消费 `codecs.mjs` 与 Track A `cadence.crypto`，预计覆盖 25 源 / 4 zh）：
     - `mmlook`（2 zh：`dumanwu`、`rumanhua` — `unpackPackedJs` + `base64Decode` + `xorBytes`）；
     - `mccms` 支持 `encryptedPageList = true`（2 zh：`qimanwu`、`sixmh` — `base64Decode` 16B IV + `cadence.crypto.aesDecrypt(CBC)` 解密 `params`）；
     - `mangahub`（11 源 — GraphQL/JSON + `aesDecrypt` 页面列表）；
     - `koi`（5 源 — `pbkdf2` + `aesDecrypt` HTML 片段）；
     - `aurora`（4 源 — `base64UrlDecode` + `xorBytes`）；
     - `mangotheme`（1 源 — `aesDecrypt(CBC)` JSON 响应）。
   - **主题安全覆写白名单**（改造 `multisrc/index.mjs` 第 172 行一刀切正则）：
     - 提取 `isSafeThemeOverride(theme, code, symbol)` 判定器：
       1. `addInterceptor` 仅调用 `acceptHeaderInterceptor()`、仅 `addHeader`/`header`/`removeHeader` 常量头、或仅 `rateLimit(...)` → 提取头进 `config.headers` 后放行；
       2. `parsePageList` / `pageListParse` / `parsePages` 为单表达式/单选择器的 `asJsoup().select("...").mapIndexed`（无 `script`/`Regex`/`decrypt`）→ 提取新选择器覆盖 `config.pages` 与 `config.pageAttr` 后放行；
       3. `getSearchMangaList` 仅调用 `super.getSearchMangaList(...)` 后缀过滤，或覆写 `searchQueryParameter` / `basicSearchUrl` 静态路径且无自定义 `POST`/`parseAs` → 提取配置后放行；
       4. `parseChapterList` / `fetchChapters` 仅调用 `super.*` 并做纯路径前缀替换或排序/去重 → 提取 `chapterUrlReplace` 后放行。
     - 其余深度覆写继续精准返回 `custom_kotlin_override`。

4. **M4 · `source-scanner.mjs` 精确阻塞分级与安全拦截器放行**
   - 细化 `blockers` 分类：
     - 新增 `blocked_antibot_pow`：识别反机器人 PoW 挑战（如 `GatekeeperInterceptor` / `x-gatekeeper-challenge` / `DDosGuardInterceptor` / `sucuriInterceptor`），明确拒绝生成；
     - 拆分 `binary_crypto` 为 **`blocked_image_crypto`**（匹配 `response.aesDecrypt`、`aesDecryptWithPrependedIv`、`ImageDecryptInterceptor`、`ImageCipher`、`decryptImage`、`response.body.bytes()` 后接 `aesDecrypt`）与 **`binary_crypto`（纯数据加密）**；对已支持的文本加密主题（`mmlook`、`mccms`、`mangahub`、`koi`、`aurora`、`mangotheme`）及受 Track A 支持的文本加密源放行进入引擎路由，引擎无法安全转换时退回 `manual:unsupported_crypto_flow`。
   - 在 `declarative-transpiler.mjs` 中，将 `custom_interceptor_or_protocol` 改为先用 `classifyInterceptors(code)` 检查：若模块仅含固定 Header/Cookie 增删（如 `removeHeader("X-Requested-With")`、`AddCookieHeaderInterceptor`）、纯登录提示（`loginHintInterceptor`）或已豁免可选评论图（`CommentsInterceptor` / `TextInterceptor`），则提取静态头并继续转译；含鉴权刷新、响应体重写、未知复杂拦截器则照旧返回 `custom_interceptor_or_protocol`。

5. **M5 · 零 `eval` 纯 JS 确定性解码库（`engines/codecs.mjs`）与 Track B2 冻结接口**
   - `engines/codecs.mjs` 导出三个纯函数（通过 `render()` 仅在 `profile.codecs` 声明时按需内联进目标插件，绝不膨胀普通插件体积）：
     - `unpackPackedJs(source)`：解析标准 `eval(function(p,a,c,k,e,d){...}(...))` 文本参数并执行纯查表替换（源码自身与运行期**完全不含 `eval` 或 `Function`**，词法正则匹配函数名拆分为拼接或参数提取，确保 100% 通过 `verifyPlugin` 禁用词扫描！）；
     - `lzDecompressBase64(input)`：标准 LZString Base64 字典解压（纯位运算 + 数组字典）；
     - `parseNuxtIife(scriptText)`：确定性 Nuxt `window.__NUXT__ = (function(a,b,...){return {...}}(v1,v2,...))` 词法器 + 递归下降对象字面量解析器（将形参标识符映射到末尾实参字面量表，零 `eval`）。
   - **冻结 `cli.mjs` 与 Track B2 跨轨挂钩契约**：
     - `cli.mjs` 静态导入 `import { zhTemplate } from './engines/zh-templates/index.mjs'`（若 B1 先于 B2 合并，B1 在 `cli.mjs` 中使用动态可选加载 `const zhMod = existsSync(...) ? await import('./engines/zh-templates/index.mjs') : null`，**彻底消除 B1 与 B2 的任何合并顺序依赖与文件冲突**！）；
     - 路由顺序：`site.theme ? multisrc(site, source) : transpile(site, source)`；仅当通用引擎返回 `{ reason }`（未能通用覆盖）且站点未命中硬阻塞时，再尝试 `zhTemplate(site, source)`；若仍未命中，保留原始通用诊断原因。
     - 契约签名：`zhTemplate(site, source)` 返回 `null` 或 `{ config, adapter, codecs?: string[], tier: 'zh-template' }`，与 `render(manifest, profile)` 100% 兼容。

#### Track B1 独占改造文件清单

- `tools/keiyoushi-converter/lib/source-scanner.mjs`
- `tools/keiyoushi-converter/cli.mjs`（增加 `zh-templates` 可选挂钩与新统计字段 `tierZh`、`blocked_image_crypto`、`blocked_antibot_pow`）
- `tools/keiyoushi-converter/engines/runtime.mjs`（支持 JSON POST、HTML/JSON 混合阶段、`codecs` 按需注入、新分页占位符 `{page0}`/`{offset:N}`/`{offset1:N}`）
- `tools/keiyoushi-converter/engines/codecs.mjs`（新增：`unpackPackedJs`、`lzDecompressBase64`、`parseNuxtIife`）
- `tools/keiyoushi-converter/engines/declarative-transpiler.mjs`
- `tools/keiyoushi-converter/engines/rest.mjs`
- `tools/keiyoushi-converter/engines/multisrc/index.mjs`
- `tools/keiyoushi-converter/engines/multisrc/html.mjs`
- `tools/keiyoushi-converter/engines/multisrc/api.mjs`
- `tools/keiyoushi-converter/test/fixtures/host.mjs`（基于 Node 内置 `node:crypto` + `node:zlib` 完整实现 `cadence.crypto` v2.1 模拟宿主，与 Track A 契约 100% 对齐）
- `tools/keiyoushi-converter/test/converter.test.mjs`（为 M1–M5 每个新增通用模式补充离线正反例夹具单测）
- **严禁触碰**：`client/**`、`server/**`、`shared/protocol/**`、`docs/architecture/**`、`tools/keiyoushi-converter/engines/zh-templates/**`、`tools/keiyoushi-converter/test/zh-templates.test.mjs`。

---

### 2.4 路线 3 · Track B2（`codex`）：高频中文源协议/站点模板库

#### 全部 68 个未通过 `src/zh/*` 源的精确去向矩阵（零遗漏、零虚标）

| 去向分类 | 源数（包数） | 具体站点清单与技术依据 |
| --- | ---: | --- |
| **已由 v1.0 通过** | **17 (17)** | `dm5`、`jisumanhua`、`manhuawu`、`bikamanhua`、`manhuamanga`、`tibiucomics`、`manhuadui`、`jiuermanhua`、`eighteenmanhua`、`hanman18` 等既有 17 包（零倒退） |
| **路线 1+2（Track A + B1）通用解锁目标** | **14–21** | **主题/加密主题 4 站**：`dumanwu`/`rumanhua`（`mmlook`）、`qimanwu`/`sixmh`（`mccms encryptedPageList`）；<br>**通用 HTML/混合转译 & 覆写白名单 10–17 站**：`dogemanga`、`mangaxiaosi`、`cartoon18`、`dongmanmanhua`、`hanime1`、`ikanmh`、`zerobyw`、`cmanhua`、`mhkami`、`mikagogo`、`mycomic`、`budingmanhua`、`jiulingmanhua`、`bakamh`、`xsnvshen`、`acgn`、`huakacomic`（其中未被 B1 通用命中的少量源可平滑回退至 B2） |
| **路线 3（Track B2）P0 高频中文模板（12 站）** | **12 (12)** | 1. **纯文本 AES 组（依赖 Track A `aesDecrypt`）**：`kaobeimanhua`（拷贝漫画）、`manwame`（漫蛙 Me）、`rumanhuaunoriginal`（如漫画镜像）；<br>2. **经典解包 / Nuxt / GraphQL / JSON 协议组（零 `eval`、零强制登录）**：`manhuagui`（漫画柜，`Cookie: isAdult=1` + `LZString` + `Unpacker`）、`zaimanhua`（再漫画，匿名 JSON API）、`komiic`（Komiic，匿名 GraphQL）、`kuaikanmanhua`（快看漫画，JSON 搜索 + `parseNuxtIife`）、`mangabz`（MangaBZ，`chapterimage.ashx` + `Unpacker`）、`wnacg`（绅士漫画，`-gallery-` 正则）、`iqiyi`（爱奇艺漫画，JSON + MD5）、`kanman`（看漫，JSON 分页 + 章节）、`relamanhua`（热辣漫画，JSON REST） |
| **路线 3（Track B2）P1 增量模板（6–8 站）** | **6–8** | `baozimhorg`（GoDa v2 JSON API）、`manben`（POST + `Unpacker`）、`mh1234`、`mh160`、`toptoon`、`hcomic`（SvelteKit `__data.json`）、`xipimanhua`（Base64/XOR ID + JSON）、`terrahistoricus` / `utifa` / `jcomic` / `rehanman` / `ikmmh` / `miaoqu`（按 B1 实跑后剩余未覆盖缺口择优补齐） |
| **诚实阻塞：原生 Bitmap 拼图 / DRM** | **5 (5)** | `bilimanga`、`boylove`、`hanabimanga`、`roumanwu`（像素重排）、`bookwalkertw`（Publus DRM） |
| **诚实阻塞：二进制图片字节流解密** | **8 (7)** | `manwa`、`manwamanhua`、`hikarinagi`、`kutoon`（2 源）、`creativecomic`、`bilibilimanga`（兼 RSA-ECE）、`jinmantiantang`（兼 Bitmap 切片 + AES-ECB） |
| **诚实排除：反爬 PoW / 动态 `eval` / 强制登录 / 无搜索** | **8 (8)** | **PoW 反爬合规红线**：`baozimanhua`（`GatekeeperInterceptor`）；<br>**零 `eval` 红线**：`tencentcomics`、`comicabc`；<br>**强制账号登录 / 复杂设备注册**：`picacomic`、`noyacg`、`vomic`、`tongli`、`manhuaren`；<br>**无搜索能力**：`bh3` |

> **合算校验**：`17 (v1.0) + 21 (硬阻塞与合规排除) = 38`，剩余 **46 包（46 源）** 为全部合法可跨端转译的 `src/zh/*` 空间；三轨合流后目标拿下其中 **28–41 包**，使 `src/zh/*` 总通过数达到 **45–58 / 84 包（53.6%–69.0%）**！

#### Track B2 独占改造文件清单

- `tools/keiyoushi-converter/engines/zh-templates/index.mjs`（导出 `zhTemplate(site, source)` 路由器与匹配注册表）
- `tools/keiyoushi-converter/engines/zh-templates/crypto-sites.mjs`（`kaobeimanhua`、`manwame`、`rumanhuaunoriginal`）
- `tools/keiyoushi-converter/engines/zh-templates/api-sites.mjs`（`zaimanhua`、`komiic`、`iqiyi`、`kanman`、`relamanhua`、`baozimhorg`、`hcomic`、`xipimanhua` 等）
- `tools/keiyoushi-converter/engines/zh-templates/html-sites.mjs`（`manhuagui`、`kuaikanmanhua`、`mangabz`、`wnacg`、`manben`、`mh1234`、`mh160`、`toptoon` 等）
- `tools/keiyoushi-converter/test/zh-templates.test.mjs` 与 `tools/keiyoushi-converter/test/fixtures/zh/**`（逐模板离线 HTML/JSON/密文快照回环单测，全部通过 `verifyPlugin` 与 `k1:` / `coverHeaders` / 防 SSRF 断言）
- **严禁触碰**：`client/**`、`server/**`、`shared/protocol/**`、`docs/architecture/**`、`tools/keiyoushi-converter/lib/**`、`tools/keiyoushi-converter/engines/multisrc/**`、`tools/keiyoushi-converter/engines/declarative-transpiler.mjs`、`tools/keiyoushi-converter/engines/runtime.mjs`、`tools/keiyoushi-converter/cli.mjs`。
- **并行协调说明**：B2 模板若需使用 `codecs.mjs`（`unpackPackedJs` / `lzDecompressBase64` / `parseNuxtIife`），只需在返回对象的 `codecs: ['unpackPackedJs', ...]` 字段声明名称（由 B1 的 `runtime.mjs` 负责注入），并在 B2 单测内对 `codecs` 行为与冻结契约对齐测试，无需改动 B1 任何文件，实现 **三轨 100% 零文件冲突并行**！

---

## 三、三档可量化预期收益目标（诚实保守估算）

> 所有区间均基于 2026-12-24 对 `216ab6d4` 全量 2,844 源源码的实测模拟结果，并按真实工程落地折损（通用静态提取器 40%–55% 实收率、覆写白名单 50%–70%、新增主题 85%–95%）扣除虚高预期。

| 里程碑档位 | 全语种通过（/ 2,844 源） | `zh` 精确（/ 110） | `zh*` 含变体（/ 144） | `src/zh/*`（/ 84 包） | 主要增量来源 |
| --- | --- | --- | --- | --- | --- |
| **v1.0 基线（实测）** | **705 (24.8%)** | **20 (18.2%)** | **29 (20.1%)** | **17 (20.2%)** | 24 主题 + 基础声明式 + 5 REST |
| **档位 1：路线 2（仅 Track B1 通用升级）** | **1,125 – 1,325**<br>(39.6% – 46.6%) | **34 – 42**<br>(30.9% – 38.2%) | **46 – 55**<br>(31.9% – 38.2%) | **29 – 36**<br>(34.5% – 42.9%) | `HttpUrl.Builder` 通用求值 + HTML/JSON 混合管线 + 14 新主题（含 `hentaihand` 53 源）+ `mmlook` + 覆写白名单 + 安全头拦截器 |
| **档位 2：路线 1 + 2（叠加 Track A `cadence.crypto`）** | **1,155 – 1,380**<br>(40.6% – 48.5%) | **36 – 47**<br>(32.7% – 42.7%) | **48 – 60**<br>(33.3% – 41.7%) | **31 – 41**<br>(36.9% – 48.8%) | 在档位 1 基础上解锁 `mccms(encryptedPageList)`（`qimanwu`/`sixmh`）、`mangahub`(11)、`koi`(5)、`aurora`(4)、`mangotheme`(1) 及纯文本 AES 独立源 |
| **档位 3：三路全齐（Track A + B1 + B2）** | **1,170 – 1,400**<br>(41.1% – 49.2%) | **50 – 65**<br>(45.5% – 59.1%) | **62 – 78**<br>(43.1% – 54.2%) | **45 – 58**<br>(53.6% – 69.0%) | 在档位 2 基础上叠加 12 P0 + 4–6 P1 高频中文协议/站点模板，覆盖全部可跨端 `src/zh/*` 天花板（~63 包）的 **71%–92%** |

> **诚实边界说明**：全语种通过率上限受限于 638 个既有阻塞源（265 Bitmap 反混淆 + 160 图片流解密 + 102 WebView + 34 DRM）及大量非标准多文件自定义 Kotlin 独立源；中文源通过率上限受限于上述 21 个硬阻塞/合规排除包。**绝不为追求数字虚高而放松 `verifyPlugin` 校验、引入 `eval` 或绕过反爬挑战**。

---

## 四、验证与质量门禁方案

### 4.1 分轨必跑单测（遵循 [test-standards.md](../rules/test-standards.md)：revert 改动测试必挂）

1. **Track A 门禁**：
   - 核实 `git diff client/pubspec.yaml client/pubspec.lock` 为空；
   - `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/plugin_crypto_test.dart test/core/plugin/extension_spec_v2_runtime_test.dart`；
   - `node scripts/rule-index.mjs check`（若修改了 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md)）。
2. **Track B1 门禁**：
   - `node --test tools/keiyoushi-converter/test/converter.test.mjs`：覆盖 `HttpUrl.Builder`、`FormBody`/JSON POST、HTML+JSON 混合提取、扩展助手函数、`hentaihand`/`mangaverse`/`mmlook`/`mccms(encryptedPageList)`/`mangahub`/`koi` 主题、安全覆写白名单、安全头拦截器、`unpackPackedJs`/`lzDecompressBase64`/`parseNuxtIife` 零 `eval` 验证与反例拒绝。
3. **Track B2 门禁**：
   - `node --test tools/keiyoushi-converter/test/zh-templates.test.mjs`：逐一验证每个新增高频中文模板的 `getPopular` / `getLatest` / `search` / `getDetail` / `getChapterPages`、`k1:` 逻辑键、独立 `httpHeaders`、`verifyPlugin` 零 `eval` 与防 SSRF 断言。

### 4.2 Wave 2 集成与真实 Flutter QuickJS 端到端回环验证

1. **扩展 [e2e_extension_v2_converter_wiring_test.dart](../../client/test/e2e_extension_v2_converter_wiring_test.dart) 与 [wiring.mjs](../../tools/keiyoushi-converter/test/fixtures/wiring.mjs)**：
   - 在现有 5 个转换夹具基础上，新增 **至少 4 类 v1.1 真实转换产物**进入真实 Flutter QuickJS + `PluginRepositoryService` + `PluginHubController` 回环联调：
     1. `kei.en.httpurl_hybrid`（Track B1 `HttpUrl.Builder` + JSON 搜索 + HTML 详情/页表混合转译产物）；
     2. `kei.zh.mccms_enc`（Track A `cadence.crypto.aesDecrypt` + Track B1 `mccms encryptedPageList` 产物，真实密文在 QuickJS 内通过 Dart 宿主解密为真实页表）；
     3. `kei.zh.mmlook`（Track A `xorBytes` + Track B1 `unpackPackedJs` 零 `eval` 解包产物）；
     4. `kei.zh.manhuagui` 或 `kei.zh.kaobeimanhua` + `kei.zh.komiic`（Track B2 高频中文模板产物，验证 `LZString`/AES/GraphQL + `coverHeaders` + `sha256` 篡改拒装 + 撤权失效）。
2. **全量上游实跑与零倒退复核**（输出至 `%TEMP%\cadence-keiyoushi-repo-v11`，严禁提交进 Git）：
   - 跑 `node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo-v11"`；
   - 跑 `node tools/keiyoushi-converter/cli.mjs --verify-only --out-dir "$env:TEMP/cadence-keiyoushi-repo-v11"`，断言 **100% 通过**；
   - 用基线 `conversion-report.json` 逐 `sourceId` 对拍：核验原有 **705** 个通过插件 **零倒退**（若有个别因新增 `blocked_antibot_pow` / `blocked_image_crypto` 精准纠偏而下架，须在报告中逐条列出理由）；
   - 记录实际达成的全语种 / `zh` / `zh*` / `src/zh/*` 统计表并与本计划第三节目标对照。
3. **全仓门禁与独立审阅**：
   - 运行完整 `make verify`（含 Go、Dart、`validate-json`、`test-plugins`、`rule-index check`）；
   - 另起干净上下文按 [REVIEW.md](../../REVIEW.md) 执行独立代码审阅，重点核查：
     - `plugin_crypto.dart` 是否存在内存放大 / Zip Bomb / 异常泄漏密钥 / Padding Oracle 或无效边界吞错；
     - `codecs.mjs` 与全部生成脚本是否存在任何隐式代码执行、`ReDoS` 正则回溯或绕过 `k1:` SSRF 校验的路径；
     - `client/pubspec.lock` 是否零改动、原有 v1/v2 插件与授权/隐私回归是否 100% 绿灯；
   - 完成后按需将新踩坑写入 [LESSONS.md](../../LESSONS.md)。

---

## 五、已排除的死路与关键防坑备忘

1. **不要为 AES / PBKDF2 引入 `pointycastle` 或 `encrypt` 等新 Pub 依赖**：会改动 `client/pubspec.lock` 且引入庞大的非必要传递依赖；纯 Dart FIPS-197 AES + 既有 `package:crypto` PBKDF2 仅 ~280 行，零依赖且可直接对照 NIST 官方向量验真。
2. **不要把「图片字节流加密」与「文本/JSON 加密」混为一谈**：全仓 237 个 `binary_crypto` 源中有 160 个（含中文 `manwa`、`kutoon`、`creativecomic`、`bilibilimanga`、`manwamanhua`、`hikarinagi`）是在 OkHttp `Interceptor` 中解密二进制图片字节流，无法靠 `cadence.crypto` 单独解决；v1.1 明确将其归类为 `blocked_image_crypto`，不产出假通过插件。
3. **不要为了支持 `tencentcomics` / `comicabc` / `kuaikanmanhua` 而放开 `eval` 或 `Function`**：`kuaikanmanhua` 的 `__NUXT__` 必须用确定性零 `eval` 词法解析器 `parseNuxtIife`；真正依赖动态 JS 探测浏览器环境的 `tencentcomics` 与 `comicabc` 诚实排除。
4. **不要移植 `baozimanhua` 的 `GatekeeperInterceptor`（PoW 挑战）或 `DDosGuard`/`Sucuri` 挑战求解器**：严守安全与反反爬合规红线，显式归入 `blocked_antibot_pow`。
5. **不要在 `unpackPackedJs` 源码中写出字面量 `eval(` 触发自身禁用词扫描**：[verifier.mjs](../../tools/keiyoushi-converter/lib/verifier.mjs) 对注释/字符串剥离后的代码扫描 `\beval\b` 与 `['"]eval['"]`，解析 `p,a,c,k,e,d` 时应直接定位 `function(p,a,c,k,e,` 签名而非匹配 `eval` 标识符。
6. **不要把 Track B1 与 Track B2 耦合在同一文件**：B1 在 `cli.mjs` 通过可选挂钩调用 `engines/zh-templates/index.mjs`，保证三轨可 100% 零冲突并行开发与独立测试。

## 下一步与验证命令

- **下一步**：协调者确认后，Wave 1 零冲突并行派发 **Track A（`codex`）**、**Track B1（`codex`）** 与 **Track B2（`codex`）**；Wave 2 集成三轨并补齐真实 Flutter QuickJS 回环联调、全量上游实跑与独立 `REVIEW.md` 审阅。
- **验证命令**：
  - Track A：`cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/`
  - Track B1：`node --test tools/keiyoushi-converter/test/converter.test.mjs`
  - Track B2：`node --test tools/keiyoushi-converter/test/zh-templates.test.mjs`
  - 全量集成：`make verify` + `node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo-v11"` + `node tools/keiyoushi-converter/cli.mjs --verify-only --out-dir "$env:TEMP/cadence-keiyoushi-repo-v11"`
