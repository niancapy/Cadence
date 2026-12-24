# 剩余中文扩展源全量补齐施工计划（转换器 v1.2 + 中文模板二期 + Spec v2.2 零依赖 `imageTransform`，2026-12-24）

> 面向 `codex` 三轨零冲突并行的完整架构调研与施工交接文档；三轨合入并完成全量上游实跑、`make verify`、真实 Flutter QuickJS + `dart:ui` 图像还原回环验收及独立 [REVIEW.md](../../REVIEW.md) 审阅后归档或清理。

- **目标与验收标准**：
  1. **路线 1（Track A · 零新增依赖 Spec v2.2 声明式 `imageTransform` / `coverTransform`）**：在**零改动 `client/pubspec.yaml` / `client/pubspec.lock`**、零改动 `server/**` 与 `shared/protocol/protocol.v1.json` 且 100% 向后兼容 Spec v2.0 / v2.1 的前提下，为本机图片加载管线（[ComicImagePreloader](../../client/lib/core/comic/comic_image_preloader.dart) 与 [PluginNetworkImage](../../client/lib/features/plugins/widgets/plugin_network_image.dart)）新增纯声明式图像解密/拼图还原能力——字节级解密复用既有 [plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart)（`Isolate.run` 离主线程执行），像素级拼图复原直接基于 Flutter 内置 `dart:ui`（`ImageDescriptor` + `PictureRecorder` + `Canvas.drawImageRect`），实施严格的像素/字节/切片数上限防 DoS、跨源去头隔离与资源释放，绝不把 `imageTransform` 写入同步消息或日志；同步更新 [extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) 与逐像素 RGBA 单测。
  2. **路线 2（Track B1 · 通用转换器 v1.2 + 多语协议适配器）**：严守通用化与零单站硬编码原则，升级 `tools/keiyoushi-converter/` 通用声明式转译器（`MAP[lang]` 可空映射、`?.let` 链、按 host 分支公有头拦截器、`data-total` 分页、`chapters.ifEmpty` 单话回退）、主题覆写白名单（`madara` `MadaraNoAjax` 覆写与 `galleryadults` 常量/连续页码/只读回退拦截器）、`codecs.mjs`（零 `eval` 的 `parseQwikState`），并在 [rest.mjs](../../tools/keiyoushi-converter/engines/rest.mjs) 补齐高 ROI 多语协议适配器，一次性吃掉 `src/all/*` 剩余可落地中文源及数百个全球多语源；同步扩展 [runtime.mjs](../../tools/keiyoushi-converter/engines/runtime.mjs)、[cli.mjs](../../tools/keiyoushi-converter/cli.mjs)、[verifier.mjs](../../tools/keiyoushi-converter/lib/verifier.mjs) 冻结跨轨接口，支持声明式 `imageTransform`/`coverTransform` 产物校验与 `ownsHeaders` 显式声明。
  3. **路线 3（Track B2 · 中文模板二期 `engines/zh-templates/**`）**：在独立目录内零文件重叠补齐全部剩余可高质量落地的 `src/zh/*` 源——涵盖 **14 个剩余 `manual` 站点**（`bakamh` 由 B1 通用 `madara` 吃掉，合计 15/19 个剩余 `manual` 包）与 **8 个消费 Spec v2.2 `imageTransform` 的高频中文站（9 源）**（禁漫天堂 `jinmantiantang`、漫蛙 `manwa`、漫蛙漫画 `manwamanhua`、肉漫屋 `roumanwu`、BoyLove `boylove`、库漫 `kutoon` ×2、CCC 追漫台 `creativecomic`、花火漫画 `hanabimanga`）。对强制账号登录、反爬 PoW、WebView/CAPTCHA、动态 `eval`、专有 DRM/ECDH 源诚实保持排除/阻塞，**零坏插件混入索引**。
  4. **验收门禁**：原有 **929** 个已通过插件零倒退；`--verify-only` 100% 通过；严守零 `eval` 与零无条件成人 Cookie 红线；每个新增通用规则、多语协议、中文模板与 6 类 `imageTransform` 均配离线回归测试，并在真实 Flutter QuickJS + 真实回环 HTTP + `dart:ui` 逐像素 RGBA 校验下完成端到端联调；`make verify` 全绿并通过独立 [REVIEW.md](../../REVIEW.md) 审阅。
- **当前状态**：规划基线为分支 `念念/plan-zh-v1-2`（基于 `ace229a`），本轮仅新增本施工计划文档，**0 代码文件修改，`client/pubspec.yaml` 与 `client/pubspec.lock` 零差异**。

## 进度

- [x] 通读 [LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[REVIEW.md](../../REVIEW.md)、[统一扩展规范（Spec v2）](../architecture/subsystems/extension-spec-v2.md)、[v1.1 施工计划](2026-12-24-keiyoushi-converter-v1-1-plan.md)、客户端图片管线（[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart)、[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)、[plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart)、[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart)、[plugin_network_image.dart](../../client/lib/features/plugins/widgets/plugin_network_image.dart)）及 `tools/keiyoushi-converter/**` 源码。
- [x] 核对 v1.1 全量实跑基线（上游 `216ab6d473dc983c386965e5124ccc1d61b777c2`：全语种 **929/2844**，`zh` **55/110**，`zh*` **67/144**，`src/zh/*` **50/84 包**），并在临时目录浅克隆同 commit 真实上游源码，**逐包通读全部 77 个未过中文源（34 个 `src/zh/*` 包 / 35 源 + 32 个 `src/all/*` 包 / 42 源）的真实 Kotlin 实现**（提交前已清理临时目录）。
- [ ] Wave 1（三轨 100% 零文件重叠并行）：
  - Track A（`codex`）：Spec v2.2 零依赖 `PluginImageTransform`（复用 `plugin_crypto.dart` + `dart:ui`）接入 `ComicImagePreloader` 与 `PluginNetworkImage` + Spec v2 文档更新 + `dart:ui` 逐像素 RGBA 单测。
  - Track B1（`codex`）：通用转换器 v1.2（转译器/主题覆写/安全拦截器/`parseQwikState`/`rest.mjs` 多语协议适配器 + `imageTransform` 运行时与校验器支持）。
  - Track B2（`codex`）：`engines/zh-templates/**` 中文模板二期（14 个剩余 `manual` 站 + 8 个 `imageTransform` 中文站 + 全量离线夹具单测）。
- [ ] Wave 2（集成与端到端验真）：合入 Track A + B1 + B2，补充真实 Flutter QuickJS + 真实回环 HTTP 图像解密/拼图还原（`dart:ui` 像素断言）E2E 联调，全量实跑上游 `216ab6d4` 复核零倒退与 `--verify-only`，执行 `make verify` 与独立 `REVIEW.md` 审阅。

---

## 一、全部 77 个未通过中文源真实源码盘点与可行性分级

> **统计真源**：v1.1 转换报告（上游 `216ab6d473dc983c386965e5124ccc1d61b777c2`），未过中文源总计 **77 源**（`src/zh/*` 34 包 / 35 源 + `src/all/*` 32 包 / 42 源），其中 `manual` 44 源、`blocked_image_crypto` 12 源、`native_bitmap_descramble` 11 源、其余硬阻塞 10 源（`44 + 12 + 11 + 10 = 77`，零遗漏）。

### 1.1 `src/zh/*` 剩余 19 个 `manual` 包（19 源）全量盘点

| # | 包路径 | 语言 | 评级 | v1.1 原因 | 真实上游源码根因与技术细节 | 可行性分级 | v1.2 落点 |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| 1 | `src/zh/bakamh` | `zh` | safe | `custom_kotlin_override` (`madara`) | 继承 `MadaraNoAjax`，自定义 CSS（`article.mkjp-sr__item`、`h1.mkjp-mh__title`、`ul.version-chap > li`）+ `parsePages` 检查 `.mkjp-ea-lock__title` 登录锁提示；免费章节 100% 匿名可读 | **P0 可高质量落地** | **Track B1**（`madara` 通用覆写白名单） |
| 2 | `src/zh/mycomic` | `zh` | mixed | `unresolved_search_request` | 全匿名纯 HTML；列表/详情/页图（`img[x-ref]`）均为标准 CSS，章节藏于 `div[x-data]` 属性 JSON 数组（正则 `chapters: \[\{.*?\}\]`） | **P0 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 3 | `src/zh/hanime1` | `zh` | **nsfw** | `custom_page_logic` | 全匿名纯 HTML；`getPageList` 需先抓画廊详情页映射各页 `jpg`/`webp` 实际后缀，再按 `data-prefix` + 页号拼装 | **P0 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 4 | `src/zh/huakacomic` | `zh` | mixed | `unresolved_search_request` | 全匿名 BFF JSON REST（`/api/bff/comics`、`/comic-search`、`/comics/{id}`、`/episodes`、`/comic-pages`），游标分页 `nextPageToken`（本机内存/`storage` 缓存查询游标） | **P0 可高质量落地** | **Track B2**（`api-sites.mjs`） |
| 5 | `src/zh/ikmmh` | `zh` | safe | `unresolved_selectors` | 全匿名；须设 Mobile UA（桌面 UA 返回 404）；HTML 列表/详情 + JSON 章节（修复非法转义 `\,`）+ 先 GET 章节页取响应头 `x-mk-ctok`，再循环 POST `/api/comic/read/pics` | **P0 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 6 | `src/zh/miaoqu` | `zh` | safe | `custom_kotlin_override` (`mccms`) | 全匿名 `MCCMSWeb` 变体；章节页（HTTP 500 响应体仍含完整页面，[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart) `validateStatus: (_) => true` 原生支持读取正文）提取 `var DATA='...'`，经 `Base64 → XOR(key[cid % 10]) → Base64 → JSON` 解码（复用 `cadence.crypto.xorBytes`） | **P0 可高质量落地** | **Track B2**（`crypto-sites.mjs`） |
| 7 | `src/zh/rehanman` | `zh` | **nsfw** | `custom_interceptor_or_protocol` | 全匿名 GraphQL（`https://api.rehanman.com/manga-graphql`），免费前两话直读、VIP 话标 `🔒`，与 `komiic` 同构 | **P0 可高质量落地** | **Track B2**（`api-sites.mjs`） |
| 8 | `src/zh/utifa` | `zh` | mixed | `custom_interceptor_or_protocol` | 全匿名 JSON REST（POST `/api/manga/common/list`，GET `/get`、`/getChapterList`）；页图签发 30 分钟有效，开章实时拉取即有效 | **P0 可高质量落地** | **Track B2**（`api-sites.mjs`） |
| 9 | `src/zh/xipimanhua` | `zh` | safe | `unresolved_selectors` | 全匿名 JSON REST（`hipapi1.s3file.top`）；页表经固定字符表分块反转置换 `decodeImages` + `BigInt` 计算并移除 1 个诱饵页 `decoyIndex`（QuickJS 原生支持 ES2020 `BigInt`） | **P0 可高质量落地** | **Track B2**（`api-sites.mjs`） |
| 10 | `src/zh/jcomic` | `zh` | **nsfw** | `custom_interceptor_or_protocol` | 上游 `ContentWarning.NSFW`（商店默认隐藏）；纯 HTML + 固定访问 Cookie `jcomic_access=verified_user`（非 MIXED 成人开关）+ `data-locked` 去 `JCOMIC_TRAP_` 反转 Base64；图链 1 分钟有效，开章即拉 | **P0 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 11 | `src/zh/xsnvshen` | `zh` | **nsfw** | `unresolved_search_request` | 全匿名纯 HTML 图集分页；`getPageList` 拉取全部分页 `#arcbox img[datafull]`，并按每页 `pageUrl` 独立传 `Referer: pageUrl`（`readerPages` 原生支持） | **P1 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 12 | `src/zh/tongli` | `zh` | safe | `custom_interceptor_or_protocol` | **实测无需账号登录**：未填邮箱时调用 Firebase `signupNewUser` 匿名拿免费 `idToken`/`refreshToken`（缓存于 `cadence.storage` 并每小时自动刷新）；`multipart/form-data` 搜索，免费话直接看、付费标 `🔒` | **P1 可高质量落地** | **Track B2**（`api-sites.mjs`） |
| 13 | `src/zh/toptoon` | `zh` | **mixed** | `unresolved_search_request` | 页面抓 `jsonFileUrl` 静态 JSON 索引 + HTML 详情/页图。**红线约束**：上游 `addCookie("adultStatus" to "1")` 属 18+ 开关，因本站 `nsfw: false (mixed)`，仅当 `cadence.storage.get('showR18Default') === true` 时才附带 `adultStatus=1`，默认仅拉非成人榜单/条目 | **P1 可高质量落地（须守条件头红线）** | **Track B2**（`html-sites.mjs`） |
| 14 | `src/zh/acgn` | `zh` | safe | `unresolved_search_request` | 全匿名纯 HTML 浏览/详情/页图 + Google Programmable Search JSONP（`cse.google.com/cse.js` + `cse/element/v1`）搜索（注：搜索依赖连通 Google CSE） | **P1 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 15 | `src/zh/bh3` | `zh` | safe | `unresolved_search_request` | 官方小规模全匿名 HTML + `/get_chapter` JSON；上游 `getSearchMangaList` 抛 `No search`，Cadence 在 `search` 中拉 `/book` 全列表做本机标题子串过滤即可完整支持 | **P1 可高质量落地** | **Track B2**（`html-sites.mjs`） |
| 16 | `src/zh/manhuaren` | `zh` | safe | `unsupported_crypto_flow` | 匿名注册须 2048-bit `RSA/ECB/PKCS1Padding` 加密伪造 IMEI/AndroidID/UUID，且上游 `ErrorResponseInterceptor` 注释直言风控严苛常需从官方 APP 拷 Token | **诚实暂缓** | 排除（RSA + 高风控） |
| 17 | `src/zh/noyacg` | `zh-Hant` | **nsfw** | `custom_interceptor_or_protocol` | 全站返回 `status: "login"` 强制账号密码 `/api/login` | **诚实跳过** | 排除（强制登录） |
| 18 | `src/zh/picacomic` | `zh` | **nsfw** | `custom_interceptor_or_protocol` | 强制账号密码 `/auth/sign-in` + 自定义 `ChannelDns` 向裸 IP `http://68.183.234.72/init` 覆写 DNS | **诚实跳过** | 排除（强制登录 + 自定义 DNS） |
| 19 | `src/zh/vomic` | `zh` | mixed | `custom_interceptor_or_protocol` | 页表接口 `/c/getChapterInfo` 返回 401 强制邮箱密码登录，匿名无法阅读任何章节 | **诚实跳过** | 排除（强制登录） |

> **小结（`src/zh/*` manual 19 包）**：**15 包可高质量落地**（P0 10 包 + P1 5 包），**4 包诚实排除**。

---

### 1.2 `src/zh/*` 剩余 15 个 `blocked` 包（16 源，含全部图像加密/拼图源）全量盘点

| # | 包路径 | 语言 | 评级 | v1.1 阻塞原因 | 真实上游源码图像/协议算法拆解 | 可行性分级 | v1.2 落点 |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| 20 | `src/zh/jinmantiantang` | `zh` | **nsfw** | `blocked_image_crypto`（实兼拼图） | **B 类纵向倒序拼图**：API 为匿名 JSON + `AES-ECB` + `MD5(ts + secret)`（`cadence.crypto` 已有！登录仅用于收藏/签到）。图片：`aid >= 220980` 且非 GIF 时按 `rows = getRows(aid, imgIndex)`（JS 用 `md5` 算好）纵向等分倒序、末块含余数置顶（`reverseVerticalStrips` + `skipGif: true`） | **P0 极高频必解锁** | **Track A + B2**（`image-sites.mjs`） |
| 21 | `src/zh/manwa` | `zh` | mixed | `blocked_image_crypto` | **A 类字节级 AES-CBC**：全匿名 HTML+JSON；仅 URL 以 `?v=20220724` 结尾的图用 `AES-128-CBC(key=iv="my2ecret782ecret", padding="none")` 解密即标准 WebP | **P0 极高频必解锁** | **Track A + B2**（`image-sites.mjs`） |
| 22 | `src/zh/manwamanhua` | `zh` | mixed | `blocked_image_crypto` | **A 类前置 IV AES-CBC**：全匿名 JSON REST（`/api/search`、`/api/cate`、`/api/comic/{id}`、`/api/comic/image/{id}`，`Cookie: typeId=0`）；仅 `/en_images/` 路径图片经前置 16B IV + `AES-256-CBC(pkcs7, key="0B6666A0-BB59-1381-B746-a0E4C9AC")` 解密 | **P0 极高频必解锁** | **Track A + B2**（`image-sites.mjs`） |
| 23 | `src/zh/roumanwu` | `zh` | **nsfw** | `blocked_image_crypto`（实为拼图） | **B 类纵向倒序拼图（与禁漫 100% 像素级同构！）**：全匿名 HTML + Next.js/TanStack 提取 `imagePaths`；URL 含 `sr:1` 时 JS 用 `md5(base64Decode(stem))` 算出 `blocks = lastByte % 10 + 5`，直接复用 `reverseVerticalStrips` | **P0 高频必解锁** | **Track A + B2**（`image-sites.mjs`） |
| 24 | `src/zh/boylove` | `zh` | **nsfw** | `native_bitmap_descramble` | **B 类横向倒序拼图**：全匿名 MACCMS JSON + HTML（免费话开放）；JS 从 `<script>` 提取 `randomClass` 得到 `parts`，输出 `reverseHorizontalStrips(count: parts, maxHeight: 4000)` | **P0 高频必解锁** | **Track A + B2**（`image-sites.mjs`） |
| 25 | `src/zh/kutoon`（**2 源**） | `zh`、`zh-Hant` | mixed | `blocked_image_crypto` | **A 类前置 IV AES-CBC（含封面！）**：全匿名 HTML（过滤 `.mark.coin` 付费话，按次生成随机 `viewId` Cookie）；封面用静态 16B key，章节页 JS 用 `cadence.crypto.aesDecrypt` 解包 `data-k` 得 16B hex key，均走 `aesDecrypt(CBC, pkcs7, prependedIvLength: 16)`（需 `coverTransform` 同步解密封面） | **P0 必解锁（2 源）** | **Track A + B2**（`image-sites.mjs`） |
| 26 | `src/zh/creativecomic` | `zh-Hant` | safe | `blocked_image_crypto` | **A 类 AES-CBC + DataURI**：免费话全匿名（默认 token `"freeforccc2020reading"` 的 SHA-512 前 32B / 15..30B 为确定常量）；JS 拉每页加密 key 解出 `keyHex:ivHex`，输出 `aesDecrypt(CBC, pkcs7, outputFormat: "dataUri")` 解码 `data:image/...;base64,...`（限并发批次请求防超时） | **P1 可解锁** | **Track A + B2**（`image-sites.mjs`） |
| 27 | `src/zh/hanabimanga` | `zh` | mixed | `native_bitmap_descramble` | **B 类 2D 网格瓦片置换**：匿名 `ANONYMOUS_TOKEN` + `HMAC-SHA256` 签名拉 `/functions/v1/sd-image-url`（超额才需登录）；JS 用 `cadence.crypto.aesDecrypt(GCM)` + `sha256` + 纯 JS 35 行 ChaCha8 算出 `mapping` 置换表，输出纯声明式 `tileGrid(cols, rows, mapping)` | **P1 可解锁** | **Track A + B2**（`image-sites.mjs`） |
| 28 | `src/zh/bilimanga` | `zh` | safe | `native_bitmap_descramble` | **重大核查发现：并非拼图！** `getPageList` 调用 `runWebView` 执行站点 `.js` 脚本重排 DOM，且搜索强依赖图形验证码（`checkcode.php` + `SearchCaptcha.kt`） | **诚实阻塞** | 排除（WebView JS + CAPTCHA 红线） |
| 29 | `src/zh/bilibilimanga` | `zh` | safe | `blocked_image_crypto` | 依赖 **ECDH P-256** 密钥协商（`KeyAgreement("ECDH")`）+ 69 字节 LCG 标记反交错 + 头部 AES-CTR/CBC + `UltraSign` + `M2` 浏览器指纹伪造 + 付费锁 | **诚实阻塞** | 排除（专有 ECDH 与防爬指纹） |
| 30 | `src/zh/hikarinagi` | `zh` | mixed | `blocked_image_crypto` | 页表与取图均检查 `401 -> "请先在 WebView 中登录"`，且每页图片须发自定义 **POST JSON `{ "p": token }`** 换取 `12B iv || AES-256-GCM(AAD)` | **诚实阻塞** | 排除（强制登录 + POST 加密取图） |
| 31 | `src/zh/baozimanhua` | `zh` | safe | `blocked_antibot_pow` | `GatekeeperInterceptor` 浏览器 PoW 挑战（`x-gatekeeper-challenge`） | **诚实阻塞** | 排除（反爬 PoW 合规红线） |
| 32 | `src/zh/bookwalkertw` | `zh-Hant` | mixed | `blocked_bitmap_drm` | 专有 Publus 商业 DRM（`PublusInterceptor`）+ 购买/登录校验 | **诚实阻塞** | 排除（商业 DRM） |
| 33 | `src/zh/comicabc` | `zh` | safe | `blocked_dynamic_js` | `QuickJs.evaluate(scriptToExecute)` 动态执行站点下发 JS | **诚实阻塞** | 排除（零 `eval` 红线） |
| 34 | `src/zh/tencentcomics` | `zh-Hans` | safe | `blocked_dynamic_js` | `QuickJs.evaluate(decodePrefix + jsDecodeFunction)` 动态执行站点解码 JS | **诚实阻塞** | 排除（零 `eval` 红线） |

> **小结（`src/zh/*` blocked 15 包 / 16 源）**：通过零依赖 Spec v2.2 `imageTransform` 可优雅解锁 **8 包 / 9 源**（P0 6 包 / 7 源 + P1 2 包 / 2 源），剩余 **7 包 / 7 源** 100% 属硬边界诚实保持阻塞。

---

### 1.3 `src/all/*` 剩余 25 个 `manual` 中文源（21 包，共 265 全球源）全量盘点

| # | 包路径 | 全球源 | 中文源（语言） | 评级 | v1.1 原因 | 真实上游源码根因与通用化机会 | 可行性分级 | v1.2 落点 |
| ---: | --- | ---: | --- | --- | --- | --- | --- | --- |
| 35 | `src/all/mangalotus` | 5 | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 纯 HTML WordPress；仅因 `LANGUAGE_TAGS[lang]` 可空查表 + `?.let { addPathSegments / addQueryParameter }` 与 `chapters.ifEmpty` 单话回退未被识别 | **P0 通用直解** | **Track B1**（通用转译器） |
| 36 | `src/all/yaoimangaonline` | 6 | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 与 `mangalotus` 同构；`LANGUAGE_TAGS[lang]` + `buildList { languageTag?.let(::add) }` + `tags.joinToString("+")` | **P0 通用直解** | **Track B1**（通用转译器） |
| 37 | `src/all/yellownote` | 5 | 2 (`zh-Hans`,`zh-Hant`) | **nsfw** | `custom_interceptor_or_protocol` | 纯 HTML；唯一拦截器仅在非主域请求加公有头 `Accept: image/avif,image/webp,...`，章节为 `form[data-page-jump][data-total]` 分页 | **P0 通用直解** | **Track B1**（通用拦截器 + 转译器） |
| 38 | `src/all/nhentaiwebsite` | 3 | 1 (`zh`) | **nsfw** | `custom_kotlin_override` (`galleryadults`) | 87 行极简子类；使用 `LANGUAGE_CHINESE` 常量 + `pageListParse` 从 `#cover img` 目录拼 `$imagesUrl/$it.webp` | **P0 通用直解** | **Track B1**（`galleryadults` 主题升级） |
| 39 | `src/all/nhentaito` | 5 | 1 (`zh`) | **nsfw** | `custom_kotlin_override` (`galleryadults`) | 使用 `LANGUAGE_CHINESE` 常量 + `basicSearchUrl(page, query, filters).addPageUri(page)` + 仅 404 时切 `#fallback` 的只读拦截器 | **P0 通用直解** | **Track B1**（`galleryadults` 主题升级） |
| 40 | `src/all/xcomic` | **77** | 2 (`zh`,`zh-Hant`) | mixed | `custom_interceptor_or_protocol` | **超高全球 ROI（77 源）**：全匿名 GraphQL（`/query/`）+ `script[type=qwik/state]` 确定性解码（零 `eval`，约 90 行纯 JS `parseQwikState`） | **P0 多语协议必解** | **Track B1**（`rest.mjs` + `codecs.mjs`） |
| 41 | `src/all/mangaball` | **42** | 1 (`zh`) | **mixed** | `unresolved_search_request` | **高全球 ROI（42 源）**：全匿名 JSON REST（`/api/v1/title/search-advanced`、`/detail`、POST `/chapter-listing-by-title-id`、`/chapter-detail`）；须守条件头红线：默认 `adult_mode=no_18`，仅 `showR18Default===true` 发 `all` | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 42 | `src/all/ahrigallery` | **16** | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 全匿名 HTML + 内联 `<script>` JSON（`comic_data`/`Image_List`/`IMAGE_SERVER`）+ 语言 Cookie `lang_filter=Chinese` | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 43 | `src/all/toonspace` | **13** | 1 (`zh`) | mixed | `unresolved_search_request` | 全匿名 Strapi JSON REST（`master.toonspace.io/api/toons`、`/episodes`），跳过 `🔒` 付费话 | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 44 | `src/all/swarm` | **13** | 1 (`zh`) | **mixed** | `unsupported_crypto_flow` | 全匿名 JSON REST + Next.js RSC 详情 + `POST /api/sp` 经 `AES-256-CBC(sha256(secret), random16B_IV)` 加密请求体（`cadence.crypto.aesEncrypt` 已有！）；默认 `nsfw=false&suggestive=false`，仅 `showR18Default===true` 开启 | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 45 | `src/all/simplyhentai` | **10** | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 全匿名 JSON REST（`api.simply-hentai.com/v3/tag/{langName}`、`/search/complex`、`/manga/{slug}`、`/pages`） | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 46 | `src/all/mangatoon` | 8 | 1 (`zh`) | safe | `unresolved_search_request` | 全匿名 HTML 浏览/搜索 + MD5 签名 JSON API（`sg.mangatoon.mobi/api/content/*`，过滤付费话 `!isFee`） | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 47 | `src/all/pornpics` | 8 | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 全匿名 JSON API（`/popular/api/galleries/list/`、`/search/srch.php`）+ HTML 详情/页图 + `Cookie: pp_lang=` | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 48 | `src/all/webtoons` | 7 | 1 (`zh-Hant`) | safe | `custom_interceptor_or_protocol` | 全匿名 HTML + 移动端 JSON 章节接口（`m.webtoons.com/api/v1/{type}/{id}/episodes`）+ 静态年龄/区域 Cookie；可选作者笔记 `TextInterceptor`（默认关）与 BGM 可安全省略 | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 49 | `src/all/cinblue` | 4 | 1 (`zh`) | **nsfw** | `unresolved_search_request` | 85 行极简匿名 JSON REST（`same.yui.pw/api/v6/search/...`、`/book/{id}`）+ 图片请求附 `Origin` 头 | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 50 | `src/all/digimonweb` | 3 | 1 (`zh`) | safe | `unresolved_search_request` | 官方静态 HTML 列表（中文为 `/digimondreamers/cn/`）+ 本机标题搜索过滤 | **P0 多语协议必解** | **Track B1**（`rest.mjs`） |
| 51 | `src/all/toomics` | 11 | 2 (`zh-Hans`,`zh-Hant`) | **nsfw** | `unresolved_search_request` | 桌面 UA HTML + `/webtoon/get_search_data_v2` JSON 搜索；免费话开放；因无跨请求 CookieJar，需显式透传 `/index/set_display/?display=A` 返回的 `Set-Cookie`（本站已标 `nsfw: true`） | **P1 可落地** | **Track B1**（`rest.mjs`） |
| 52 | `src/all/comicfury` | 14 | 1 (`zh`) | mixed | `custom_interceptor_or_protocol` | 纯 HTML；`ContentWarningInterceptor` 遇插页自动 POST 表单 token（跳过外部自定义子域 `*.webcomic.ws` 与默认关闭的 `TextInterceptor`） | **P1 可落地** | **Track B1**（`rest.mjs`） |
| 53 | `src/all/pandachaika` | 5 | 1 (`zh`) | **nsfw** | `custom_interceptor_or_protocol` | **实测隐藏硬阻塞**：`getPageList` 通过 HTTP `Range` 请求解析远端 **`.zip` 中央目录**并借 `https://127.0.0.1/#...` 拦截器逐项流式解压图片 | **诚实跳过** | 排除（远端 ZIP Range 解包） |
| 54 | `src/all/pixiv` | 5 | 2 (`zh`,`zh-tw`) | mixed | `unresolved_search_request` | 强依赖 `PHPSESSID` 登录 Cookie 才能稳定搜索与拉取多页/成人图，且依赖跨页有状态 `PagedBuffer` | **诚实暂缓** | 排除（登录态受限 + 有状态缓冲） |
| 55 | `src/all/xkcd` | 5 | 1 (`zh`) | safe | `custom_interceptor_or_protocol` | 每话第 2 页依赖 `TextInterceptor` 渲染鼠标悬停文本图 + APK 本地资源缩略图 `https://thumbnail/xkcd.png` | **诚实暂缓** | 排除（原生文本绘页 + APK 静态资源） |

---

### 1.4 `src/all/*` 剩余 17 个 `blocked` 中文源（11 包，共 316 全球源）全量盘点

| # | 包路径 | 全球源 | 中文源（语言） | v1.1 阻塞原因 | 真实上游源码核查结论 | 可行性分级 | v1.2 落点 |
| ---: | --- | ---: | --- | --- | --- | --- | --- |
| 56 | `src/all/comicomoe` | **40** | 2 (`zh-Hans`,`zh-Hant`) | `native_bitmap_descramble` | 全匿名 JSON REST（`/api/manga`、`/api/reader/access`、`/open`）；仅 `CuuTruyen` 源含 `drmData`（`Base64 → XOR("3141592653589793") → "#v4\|dstY-h\|..."`），JS 解码为声明式 `stripMap` 即可一次性解锁 **40 全球 / 2 中文源**！（会话过期重试章即可） | **P1 可解锁（高全球 ROI）** | **Track A + B1**（`rest.mjs` 消费 `stripMap`） |
| 57 | `src/all/mangamillion` | 108 | 3 (`zh-TW`,`zh-CN`,`zh-HK`) | `blocked_image_crypto` | 虽图片仅用 `AES-CBC(key, iv)`，但**全部业务接口均使用二进制 Protobuf（`parseAsProto`）**，超出 UTF-8 文本 `cadence.http` 边界 | **诚实阻塞** | 排除（全链路 Protobuf 二进制协议） |
| 58 | `src/all/cloudinsect` | 10 | 2 (`zh`,`zh-Hant`) | `native_bitmap_descramble` | 使用 Android `StaticLayout` + `Canvas` 将多语言对白文字排版绘在图片下方或生成纯文字卡，非拼图反混淆 | **诚实阻塞** | 排除（原生文本排版合成） |
| 59 | `src/all/dragonballmultiverse` | 37 | 1 (`zh`) | `native_bitmap_descramble` | 使用 Android `StaticLayout` + `Canvas` 按 CSS 坐标向空白气泡内绘制多语言对白文字 | **诚实阻塞** | 排除（原生气泡文字绘制） |
| 60 | `src/all/dlsite` | 11 | 2 (`zh-Hans`,`zh-Hant`) | `native_bitmap_descramble` | 商业付费阅读器（`PlayInterceptor` + `Mt19937` + `ViewerKeys` + `ArchiveInterceptor` ZIP 解包） | **诚实阻塞** | 排除（商业 DRM + ZIP） |
| 61 | `src/all/luscious` | 12 | 1 (`zh`) | `native_bitmap_descramble` | `MediaMetadataRetriever` 视频逐帧转动态 WebP，且大量画廊需 WebView 登录 | **诚实阻塞** | 排除（视频转码 + 登录受限） |
| 62 | `src/all/akuma` | 27 | 1 (`zh`) | `blocked_antibot_pow` | `DDosGuardInterceptor` 反爬挑战 | **诚实阻塞** | 排除（反爬红线） |
| 63 | `src/all/galleryepic` | 2 | 1 (`zh`) | `blocked_bitmap_drm` | 依赖 `keiyoushi.lib.imagedecoder.ImageDecoder` 原生解密转码 | **诚实阻塞** | 排除（原生解码库） |
| 64 | `src/all/toonlook` | 3 | 1 (`zh`) | `blocked_bitmap_drm` | 依赖 `ImageDecoder` + `#scramble` 私有反混淆 | **诚实阻塞** | 排除（原生解码库） |
| 65 | `src/all/namicomi` | 28 | 2 (`zh-Hans`,`zh-Hant`) | `blocked_webview` | `runWebView` + `getLocalStorage` 读取 Keycloak 登录态 | **诚实阻塞** | 排除（WebView 登录） |
| 66 | `src/all/yaoime` | 23 | 1 (`zh`) | `blocked_signed_reader` | 专有签名头 + `unseal` 密封能力校验 | **诚实阻塞** | 排除（签名阅读器 DRM） |

> **77 源盘点合算验证（零遗漏、零重叠）**：
> - `src/zh/*`（34 包 / 35 源）：`15 manual 可落地 + 8 (9 源) imageTransform 可解锁 + 11 硬阻塞/排除 = 34 包 / 35 源`。
> - `src/all/*`（32 包 / 42 源）：`16 (18 源) P0 可落地 + 3 (5 源) P1 可落地 + 13 (19 源) 硬阻塞/排除 = 32 包 / 42 源`。
> - **总计**：`35 + 42 = 77` 源，其中 **47 源（P0 35 + P1 12）可安全合法解锁**，**30 源诚实保持排除/阻塞**。

---

## 二、核心架构决策：纳入零新增依赖 Spec v2.2 声明式 `imageTransform`

### 2.1 决策结论与理由

**强烈建议在 v1.2 纳入 Track A（Spec v2.2 声明式 `imageTransform` + `coverTransform`）**，理由如下：
1. **高频中文生态决定性突破**：一口气解锁 **禁漫天堂（`jinmantiantang`）、漫蛙（`manwa`）、漫蛙漫画（`manwamanhua`）、肉漫屋（`roumanwu`）、BoyLove（`boylove`）、库漫（`kutoon` ×2）、CCC 追漫台（`creativecomic`）、花火漫画（`hanabimanga`）** 共 8 个高频中文站（9 源），并顺带以同一极简原语解锁 `src/all/comicomoe`（40 全球 / 2 中文源）。
2. **严格零新增 Pub 依赖（`client/pubspec.yaml` & `pubspec.lock` 零差异）**：
   - **字节级解密（Stage 1）**：直接复用 Track A v1.1 已通过 NIST 向量验证的纯 Dart [plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart)（`Isolate.run` 离主线程执行，零 UI 掉帧）；
   - **像素级重排（Stage 2）**：直接基于 Flutter 原生 `dart:ui`（`ui.ImmutableBuffer` → `ui.ImageDescriptor.encoded` → `ui.PictureRecorder` + `ui.Canvas.drawImageRect` → `picture.toImage(w, h)`），零第三方图像库、硬件加速且跨 Android/iOS/Windows/macOS/Linux 全端一致；
   - **宿主零站点业务逻辑**：MD5 算切片数（禁漫/肉漫屋）、`data-k` 解包（库漫）、ChaCha8 瓦片置换表（花火）、XOR 条带映射（`comicomoe`）**全部由 JS 插件在 `getChapterPages` 阶段计算为纯数值参数**，Flutter 宿主只执行 6 个通用数学原语。
3. **100% 向后兼容与零协议外泄**：`schemaVersion` 保持 `2`，`imageTransform` / `coverTransform` 均可选，缺省时走原有零开销路径；与 `url`、`httpHeaders` 同级，**仅驻本机内存模型，严禁写入 `LOAD_MEDIA`、`spaces.json`、书签或日志**。

### 2.2 冻结的 Spec v2.2 `imageTransform` / `coverTransform` 数据契约

`getChapterPages` 返回的每个页对象可附带可选字段 `imageTransform`；`search` / `getPopular` / `getLatest` 的每个 `MediaListItem` 与 `getDetail` 返回的 `ComicDetail` 可附带可选字段 `coverTransform`（供 `kutoon` 等封面加密站使用，结构与 `imageTransform` 完全相同）。

| `type` | 阶段 | 必填/可选字段与校验范围 | 适用站点与精确语义 |
| --- | --- | --- | --- |
| `"aesDecrypt"` | Stage 1（字节） | `cipher`: `"CBC"\|"ECB"\|"CTR"\|"GCM"`；`key`: string，`keyEncoding?`: `"utf8"\|"hex"\|"base64"`（默认 `"utf8"`，解码后须 16/24/32B）；`iv?` + `ivEncoding?` **与** `prependedIvLength?`（`16` 用于 CBC/CTR，`12` 用于 GCM）二者对非 ECB 模式**互斥且必选其一**，ECB 两者均禁传；`padding?`: `"pkcs7"\|"none"`；`aad?` + `aadEncoding?`（仅 GCM）；`outputFormat?`: `"raw"\|"dataUri"`（默认 `"raw"`） | `manwa`（CBC/`none`/固定 IV）、`manwamanhua`（CBC/`pkcs7`/`prependedIvLength: 16`）、`kutoon`（同上，封面+页图）、`creativecomic`（CBC/`pkcs7`/`outputFormat: "dataUri"` 解码 `^data:image/(jpeg\|jpg\|png\|webp\|gif\|avif\|bmp);base64,`） |
| `"xorBytes"` | Stage 1（字节） | `key`: string（解码非空，≤ 4 KiB），`keyEncoding?`: `"utf8"\|"hex"\|"base64"`；`maxBytes?`: 正整数（仅异或前 N 字节，省略表示全缓冲） | 通用 XOR 图片流保护 |
| `"reverseVerticalStrips"` | Stage 2（像素） | `count`: int（`2 <= count <= 256`）；`remainderMode?`: `"firstDest"`（默认，唯一支持值）；`skipGif?`: bool（默认 `true`） | **`jinmantiantang` & `roumanwu`（像素级 100% 同构）**：`baseH = h ~/ count`，`rem = h % count`；对 `i = 0..count-1`：`srcY = baseH * (count - 1 - i)`，`stripH = i == 0 ? baseH + rem : baseH`，`dstY = i == 0 ? 0 : baseH * i + rem`；若 `h < count` 原样返回 |
| `"reverseHorizontalStrips"` | Stage 2（像素） | `count`: int（`2 <= count <= 256`）；`maxHeight?`: int > 0（图像高 `>= maxHeight` 时原样返回）；`skipGif?`: bool（默认 `true`） | **`boylove`**：`baseW = w ~/ count`；`p = 1..count-1` 取 `srcX = w - baseW * p` 放 `dstX = baseW * (p - 1)`（宽 `baseW`）；末条 `lastW = w - baseW * (count - 1)` 取 `srcX = 0` 放 `dstX = w - lastW`；若 `w < count` 原样返回 |
| `"tileGrid"` | Stage 2（像素） | `cols`: int（`1..64`），`rows`: int（`1..64`），`2 <= cols * rows <= 256`；`mapping`: `int[]`（长度等于 `cols * rows`，须为 `0..(n-1)` 的无重复双射排列，`mapping[dest] = src`）；`skipGif?`: bool（默认 `true`） | **`hanabimanga`**：按 `x0 = col * w ~/ cols`、`x1 = (col + 1) * w ~/ cols`、`y0 = row * h ~/ rows`、`y1 = (row + 1) * h ~/ rows` 计算源/目标瓦片矩形，取 `min(srcW, dstW)` × `min(srcH, dstH)` 逐块绘制 |
| `"stripMap"` | Stage 2（像素） | `axis`: `"vertical"\|"horizontal"`；`strips`: `Array<[srcPos, dstPos, size]>`（`1 <= length <= 256`，每项为 3 元非负整数且 `size > 0`）；`skipGif?`: bool（默认 `true`） | **`comicomoe`（CuuTruyen）**：运行期校验每条带 `srcPos + size <= dim` 且 `dstPos + size <= dim`，越界立即拒绝；按指定轴逐条绘制 |

### 2.3 安全、内存、像素与跨源护栏（硬红线）

1. **防 DoS 与内存上限**：
   - 图片网络响应体上限统一为 **16 MiB**（[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart) `pluginImageBytes` 新增可选 `CancelToken? cancelToken`，使 [ComicImagePreloader](../../client/lib/core/comic/comic_image_preloader.dart) 与 [PluginNetworkImage](../../client/lib/features/plugins/widgets/plugin_network_image.dart) 共用同一条 5 跳重定向 + 跨源去私有头 + 16 MiB 限额通道）；普通 HTML/JSON 接口 `pluginRequest` 继续维持 8 MiB 上限。
   - `outputFormat: "dataUri"` 解码后同样强制 ≤ 16 MiB 且白名单限制为 `image/(jpeg|jpg|png|webp|gif|avif|bmp)`，拒绝 `svg+xml` / `text/html`。
   - 像素级重排前置校验：`1 <= width <= 8192`、`1 <= height <= 32768`（兼容条漫长图）且 `width * height <= 16 * 1024 * 1024`（16 MiP），输出画布尺寸恒等于输入 `(width, height)`，杜绝任意画布放大 OOM。
   - 像素绘制统一使用 `Paint()..filterQuality = FilterQuality.none..isAntiAlias = false`，确保整数矩形像素无插值模糊与接缝黑线。
2. **原生图形资源零泄漏**：
   - 所有 `ui.ImmutableBuffer`、`ui.ImageDescriptor`、`ui.Codec`、中间 `ui.Image`、`ui.Picture` 必须在 `try/finally` 中显式 `dispose()`；`ComicImagePreloader` 窗口滑出后对迟到完成的变换后 `ui.Image` 立即 `dispose()`。
3. **GIF 魔数旁路**：
   - 当 `skipGif == true`（像素级变换默认值）且原始字节前 3 字节为 `0x47 0x49 0x46`（`"GIF"`）时，跳过像素重排直接解码，保留动图且兼容禁漫 GIF 章节页。
4. **跨源隔离与缓存键完整性（遵循 [LESSONS.md](../../LESSONS.md)）**：
   - `PluginNetworkImage` 的 `==` 与 `hashCode` 必须包含 `(url, headers, transform)`（`PluginImageTransform` 实现深度值相等）；解码或变换失败时按完整键从 `PaintingBinding.instance.imageCache` 驱逐，允许原键重试。
   - 详情覆盖封面 URL 时调用 `inheritedCoverTransform(originalUrl, replacementUrl, transform)`：与 `inheritedCoverHeaders` 一致，仅在同源时继承列表 `coverTransform`，跨源替换自动清空。
5. **脱敏失败语义与零同步外泄**：
   - `PluginImageTransform.fromJson` 与执行器任何校验/解密失败均抛出脱敏 `FormatException('Invalid image transform')` 或 `FormatException('Image transform failed')`，**严禁回显 key、IV、密文或 URL**。
   - 严禁修改 [ComicMedia](../../client/lib/core/comic/comic_models.dart)、`LOAD_MEDIA`、`LocalComicStore` 或任何服务端结构。

---

## 三、三轨 100% 零文件重叠并行施工方案

```mermaid
flowchart LR
    subgraph Wave1["Wave 1（三轨 100% 零文件重叠并行）"]
        TA["Track A (codex)<br/>Flutter Spec v2.2 imageTransform<br/>client/** + extension-spec-v2.md<br/>零 pubspec 改动"]
        TB1["Track B1 (codex)<br/>通用转换器 v1.2 + 多语协议适配器<br/>tools/.../lib/*, cli.mjs, codecs/runtime/multisrc/rest"]
        TB2["Track B2 (codex)<br/>中文模板二期 (14 manual + 8 imageTransform)<br/>tools/.../engines/zh-templates/* & test/zh-templates*"]
    end
    subgraph Wave2["Wave 2（集成 + 真实 QuickJS & dart:ui 像素回环验收）"]
        INT["合入 A + B1 + B2<br/>全量实跑 216ab6d4 + --verify-only<br/>QuickJS + 回环图像解密/拼图 RGBA 像素断言<br/>make verify + REVIEW.md 独立审阅"]
    end
    TA --> INT
    TB1 --> INT
    TB2 --> INT
```

### 3.1 冻结的跨轨接口契约（消除并行合并依赖）

1. **B1 `cli.mjs` / `source-scanner.mjs` ↔ B2 `zh-templates/index.mjs` 图像阻塞认领契约**：
   - `source-scanner.mjs` 维持对所有原生图像加密/拼图站标注 `problem.reason` 为 `'blocked_image_crypto'` 或 `'native_bitmap_descramble'`，继续硬拦 `blocked_antibot_pow`、`blocked_bitmap_drm`、`blocked_webview`、`blocked_dynamic_js`、`blocked_signed_reader`、`native_jni`。
   - `cli.mjs` 仅当 `problem.reason === 'blocked_image_crypto' || problem.reason === 'native_bitmap_descramble'` 时，允许尝试 `restProfile` / `tryConvertZhTemplate`（仅带显式标记 `imageTransform: true` 的模板可认领）；未被认领者**原样保留原 `blocked` 诊断**，绝不漏放任何不支持的图像阻塞站。
2. **B1 `cli.mjs` `ownsHeaders` 显式头契约**：
   - 移除 `cli.mjs` 中单站硬编码 `slug !== 'manhuagui'`；改为支持 `profile.ownsHeaders === true`（由已完整审核头/条件 Cookie 策略的 `zh-template` 或 `rest.mjs` 协议适配器显式返回），避免 `jcomic`、`toptoon`、`ikmmh`、`manwamanhua`、`kutoon`、`hanabimanga`、`ahrigallery`、`webtoons`、`pornpics` 被 `extractHeaders` 误拦。
   - **安全审计护栏**：`verifier.mjs` 与对应单测对所有 `ownsHeaders: true` 源强制核验：
     - 凡 `manifest.nsfw === false`（`safe` / `mixed`）源（如 `toptoon`、`mangaball`、`swarm`、`manwa`、`manwamanhua`、`kutoon`、`hanabimanga`），默认请求**绝对不得携带成人 Cookie/参数**，仅当 `cadence.storage.get('showR18Default') === true` 时才启用成人开关！
3. **B1 `runtime.mjs` ↔ B2 `zh-templates` 页面与封面变换输出契约（100% 向后兼容）**：
   - `custom.pages(chapter, comic)` 返回数组元素支持：
     - `string`（既有格式）；或
     - `{ url: string, httpHeaders?: Record<string, string>, imageTransform?: ImageTransform }`（v1.2 格式）。
   - `runtime.mjs` 对每项校验 `absolute(url)`、经 `headersFor` 隔离跨源敏感头后，原样透传可选 `imageTransform`。
   - `custom.list` / `custom.detail` 返回项支持可选 `coverTransform?: ImageTransform`；仅当 `cover` 非空时透传到 `MediaSearchItem.coverTransform` / `ComicDetail.coverTransform`。
4. **B1 `verifier.mjs` 静态校验扩展**：
   - 校验导出脚本中的 `imageTransform` / `coverTransform`（若夹具或运行期自检返回）符合 Spec v2.2 白名单 `type`、数值上下界与零 `eval` 约束。

---

### 3.2 Track A（`codex`）· Flutter Spec v2.2 `imageTransform` 宿主管线

#### 独占改造文件清单
- **新增** `client/lib/core/plugin/plugin_image_transform.dart`：
  - `PluginImageTransform` 不可变值类型（深相等 `==` / `hashCode`、`fromJson` 严格校验与脱敏异常）；
  - `transformPluginImageBytes(Uint8List raw, PluginImageTransform? transform)`：Stage 1 字节解密（`Isolate.run` 调 `plugin_crypto.dart` 纯 Dart AES/XOR + 白名单 `dataUri` Base64 解码，16 MiB 上限）；
  - `decodeAndTransformPluginImage(Uint8List raw, {PluginImageTransform? transform})`：完整 Stage 1 → `ImageDescriptor` 尺寸/16 MiP 校验 → GIF 魔数旁路 → Stage 2 `PictureRecorder` + `Canvas.drawImageRect`（`FilterQuality.none`）→ 输出 `ui.Image` 并在 `try/finally` 释放全部中间原生资源。
- **修改** `client/lib/core/plugin/plugin_crypto.dart`：新增包内辅助函数 `decryptRawAes(...)` 与 `xorRawBytes(...)`（复用现有 `_expandKey` / `_blocks` / `_ctr` / `_gcm` 实现，不改任何既有 `pluginCrypto` 字符串签名）。
- **修改** `client/lib/core/plugin/plugin_http.dart`：`pluginImageBytes(String url, Map<String, String> headers, {CancelToken? cancelToken})` 支持取消转发与 16 MiB 图片上限（维持 5 跳重定向 + 跨源剥离敏感头）。
- **修改** `client/lib/core/plugin/plugin_models.dart`：`ComicPage` 新增可选 `imageTransform`；`MediaSearchItem`、`ComicDetail` 新增可选 `coverTransform`；新增 `inheritedCoverTransform(...)`。
- **修改** `client/lib/core/comic/comic_models.dart`：`ComicPageSource` 新增可选 `imageTransform`（仅内存对象，不改 `ComicMedia` 序列化）。
- **修改** `client/lib/core/comic/comic_image_preloader.dart`：`_decode` 改用 `pluginImageBytes(..., cancelToken: _requests)` + `decodeAndTransformPluginImage(bytes, transform: page.imageTransform)`。
- **修改** `client/lib/features/plugins/widgets/plugin_network_image.dart`：支持可选 `this.transform`（`const PluginNetworkImage(this.url, this.headers, {this.transform})`）；`==` 与 `hashCode` 纳入 `transform`；若含像素级变换，用 `OneFrameImageStreamCompleter` 返回转换后的 `ImageInfo(image: ..., scale: scale)`（失败按完整键驱逐缓存）。
- **修改**（仅透传 `imageTransform` / `coverTransform`，不改布局与交互）：
  - `client/lib/features/comic/comic_ui_models.dart`（`ComicShelfEntry.coverTransform`、`ComicPageImage.imageTransform`）
  - `client/lib/features/comic/comic_library.dart`
  - `client/lib/features/comic/connected_comic_reader.dart`
  - `client/lib/features/comic/comic_reader_page.dart`（第 1261 行传 `transform: page.imageTransform`）
  - `client/lib/features/comic/widgets/comic_cover_art.dart`（传 `transform: comic.coverTransform`）
  - `client/lib/features/home/widgets/mihon_poster_card.dart`（新增可选 `coverTransform`）
  - `client/lib/features/plugins/widgets/extension_browse_page.dart`（透传 `item.coverTransform` 与 `inheritedCoverTransform`）
- **新增** `client/test/core/plugin/plugin_image_transform_test.dart`：覆盖全部 6 种变换的 **`dart:ui` 真实编码 PNG → 加密/打乱 → 还原 → `toByteData(format: ImageByteFormat.rawRgba)` 逐像素 RGBA 精确断言**，以及 GIF 魔数旁路、超 16 MiP 拒绝、非法排列/越界 `stripMap` 拒绝、异常不泄漏密钥、跨源替换不继承 `coverTransform`。
- **修改** `client/test/features/plugins/extension_cover_test.dart`：覆盖 `PluginNetworkImage` 加密封面解密、`transform` 不同时缓存键隔离、失败驱逐与重试。
- **修改** `docs/architecture/subsystems/extension-spec-v2.md`：新增 Spec v2.2 节定义 `imageTransform` / `coverTransform` 契约与安全护栏。
- **严禁触碰**：`tools/**`、`client/pubspec.yaml`、`client/pubspec.lock`、`server/**`、`shared/protocol/**`。

---

### 3.3 Track B1（`codex`）· 通用转换器 v1.2 + 多语协议适配器

#### 5 项核心升级
1. **通用转译器增强（`engines/declarative-transpiler.mjs`）**：
   - `collectConstants` 支持 `MAP[lang]` 可空映射（`mapOf(...)` 与 `when (lang)`）并追踪 `varName?.let { addPathSegments(...) / addQueryParameter(...) }` 与 `buildList { varName?.let(::add) }` 静态折叠（直接解锁 `mangalotus`、`yaoimangaonline` 及全球同类源）；
   - `classifyInterceptors` 支持按 `request.url.host` 分支且仅增设公有头（如 `Accept: image/...`）的只读拦截器，自动将非主域公有头提取至 `config.imageHeaders`（直接解锁 `yellownote` 及全球同类源）；
   - 支持 `form[data-page-jump][data-total]` 分页章节与 `chapters.ifEmpty { single }` 单话回退。
2. **主题覆写白名单升级（`engines/multisrc/index.mjs`）**：
   - `madara`：放行 `MadaraNoAjax` 仅含锁提示检查的 `parsePages`、仅做 `url.lowercase()` 透传的 `getMangaUpdate` 及纯过滤器参数 `getSearchMangaList`（直接解锁 `src/zh/bakamh` 与全球同类 `madara` 站）；
   - `galleryadults`：解析 `LANGUAGE_ENGLISH`/`LANGUAGE_JAPANESE`/`LANGUAGE_CHINESE`/`LANGUAGE_KOREAN`/`LANGUAGE_MULTI` 常量，支持基于封面 URL 的连续页码 `pageListParse`（`$imagesUrl/$it.webp`）与只读 `#fallback` 降级拦截器（直接解锁 `nhentaiwebsite`、`nhentaito` 及全球同类站）。
3. **零 `eval` 确定性解码库扩容（`engines/codecs.mjs`）**：
   - 新增 `parseQwikState(jsonArray)`：纯 JS 确定性实现 Qwik 2 扁平状态图反序列化（内联深路径引用 `inlineDeepRefs` + 防环 `resolving` 守卫 + `_constants` 查找表），零 `eval`、零 `Function`。
4. **多语协议适配器扩容（`engines/rest.mjs`）**：
   - 按路由/DTO 协议特征（零单站包名硬编码）新增 11 个 P0 + 3 个 P1 多语协议适配器：
     - **P0（11 协议 / 201 全球 / 12 `zh*`）**：`xcomic`（77 源，消费 `parseQwikState`）、`mangaball`（42 源，`MIXED` 默认 `adult_mode=no_18`）、`ahrigallery`（16 源）、`toonspace`（13 源）、`swarm`（13 源，消费 `cadence.crypto.aesEncrypt`，`MIXED` 默认 `nsfw=false`）、`simplyhentai`（10 源）、`mangatoon`（8 源，MD5 签名）、`pornpics`（8 源）、`webtoons`（7 源）、`cinblue`（4 源）、`digimonweb`（3 源）；
     - **P1（3 协议 / 65 全球 / 5 `zh*`）**：`comicomoe`（40 源，消费 Spec v2.2 `stripMap`）、`toomics`（11 源，`Set-Cookie` 转发）、`comicfury`（14 源，主域 `ContentWarning` 表单确认）。
5. **Spec v2.2 基础设施接线（`cli.mjs`、`lib/source-scanner.mjs`、`engines/runtime.mjs`、`lib/verifier.mjs`）**：
   - 实现第 3.1 节全部冻结跨轨契约：`imageTransform` 候选认领、`ownsHeaders`、`runtime.mjs` 页对象与 `coverTransform` 透传、`verifier.mjs` 对 `imageTransform` 白名单与边界静态检验、报告新增 `imageTransform` 统计计数。

#### Track B1 独占改造文件清单
- `tools/keiyoushi-converter/cli.mjs`
- `tools/keiyoushi-converter/lib/source-scanner.mjs`
- `tools/keiyoushi-converter/lib/verifier.mjs`
- `tools/keiyoushi-converter/engines/runtime.mjs`
- `tools/keiyoushi-converter/engines/codecs.mjs`
- `tools/keiyoushi-converter/engines/declarative-transpiler.mjs`
- `tools/keiyoushi-converter/engines/multisrc/index.mjs`
- `tools/keiyoushi-converter/engines/multisrc/html.mjs`（仅在 `galleryadults` 连续页码需要时微调）
- `tools/keiyoushi-converter/engines/rest.mjs`
- `tools/keiyoushi-converter/test/fixtures/host.mjs`
- `tools/keiyoushi-converter/test/converter.test.mjs`
- **严禁触碰**：`client/**`、`server/**`、`shared/protocol/**`、`docs/architecture/**`、`tools/keiyoushi-converter/engines/zh-templates/**`、`tools/keiyoushi-converter/test/zh-templates.test.mjs`、`tools/keiyoushi-converter/test/fixtures/zh/**`。

---

### 3.4 Track B2（`codex`）· 中文模板二期（14 `manual` + 8 `imageTransform`）

#### 分批实现清单
- **A 组 · 新增纯文本/API/HTML 中文站（14 包，全部 `ownsHeaders: true`）**：
  - `api-sites.mjs`（5 包）：`huakacomic`（BFF 游标分页）、`rehanman`（匿名 GraphQL）、`utifa`（POST+GET REST）、`xipimanhua`（`decodeImages` + `BigInt` `decoyIndex`）、`tongli`（Firebase 匿名 `signupNewUser` + `storage` 1h 刷新 + `multipart/form-data` 搜索）；
  - `html-sites.mjs`（8 包）：`mycomic`（`div[x-data]` 章节 JSON）、`hanime1`（画廊后缀映射）、`ikmmh`（Mobile UA + `\,` 修复 + `x-mk-ctok` POST）、`jcomic`（`nsfw: true` + 固定访问 Cookie + `JCOMIC_TRAP_` 反转 Base64）、`xsnvshen`（分页图集 + 逐页 `Referer`）、`toptoon`（静态 JSON + **条件 `adultStatus=1` 仅当 `showR18Default===true`**）、`acgn`（HTML + Google CSE JSONP 搜索）、`bh3`（HTML + `/get_chapter` + 本机标题过滤）；
  - `crypto-sites.mjs`（1 包）：`miaoqu`（HTTP 500 正文 `var DATA` + `Base64 → XOR → Base64`）。
- **B 组 · 新增声明式 `imageTransform` 中文站（`image-sites.mjs`，8 包 / 9 源，全部标注 `imageTransform: true` 与 `ownsHeaders: true`）**：
  1. `jinmantiantang`（P0）：`AES-ECB` + `MD5(ts + secret)` 解密 API + 备用服务器回退；页图当 `aid >= 220980` 时 JS 计算 `rows` 输出 `{ url, imageTransform: { type: 'reverseVerticalStrips', count: rows, remainderMode: 'firstDest', skipGif: true } }`；
  2. `manwa`（P0）：HTML 排行/搜索/分页章 + JSON 最新；URL 以 `?v=20220724` 结尾时输出 `{ url, imageTransform: { type: 'aesDecrypt', cipher: 'CBC', padding: 'none', key: 'my2ecret782ecret', iv: 'my2ecret782ecret' } }`；
  3. `manwamanhua`（P0）：JSON REST（`Cookie: typeId=0`）；`/en_images/` 页图输出 `{ url, imageTransform: { type: 'aesDecrypt', cipher: 'CBC', padding: 'pkcs7', key: '0B6666A0-BB59-1381-B746-a0E4C9AC', prependedIvLength: 16 } }`；
  4. `roumanwu`（P0）：HTML + Next.js/TanStack `imagePaths`；URL 含 `sr:1` 时 JS 算 `blocks` 输出 `{ url, imageTransform: { type: 'reverseVerticalStrips', count: blocks, remainderMode: 'firstDest', skipGif: true } }`；
  5. `boylove`（P0）：JSON 列表/章 + HTML 页图提取 `randomClass` 得到 `parts`，输出 `{ url, imageTransform: { type: 'reverseHorizontalStrips', count: parts, maxHeight: 4000, skipGif: true } }`；
  6. `kutoon`（P0，**覆盖 `zh` 与 `zh-Hant` 2 源**，注意 `langUrl` 区分繁体路径 `/zh-hant`！）：封面附静态 key `coverTransform`，章节页用 `cadence.crypto.aesDecrypt` 解包 `data-k` 输出逐章 `imageTransform(CBC, pkcs7, prependedIvLength: 16)`；过滤 `.mark.coin` 付费话；
  7. `creativecomic`（P1，`zh-Hant`）：免费匿名常量派生的 32B key/16B iv 解出每页 `keyHex:ivHex`，输出 `imageTransform(CBC, pkcs7, keyEncoding: 'hex', ivEncoding: 'hex', outputFormat: 'dataUri')`（每页 key 请求按小批次并发 ≤ 6 防超时）；
  8. `hanabimanga`（P1）：匿名 `ANONYMOUS_TOKEN` + `HMAC-SHA256` 签名请求 `/functions/v1/sd-image-url`；JS 内用 `cadence.crypto.aesDecrypt(GCM)` + `sha256` + 纯 JS ChaCha8 计算 `mapping` 置换表，输出 `{ url, imageTransform: { type: 'tileGrid', cols, rows, mapping, skipGif: true } }`。

#### Track B2 独占改造文件清单
- `tools/keiyoushi-converter/engines/zh-templates/index.mjs`（支持 `imageTransform: true` 认领与 `ownsHeaders: true`；支持 `kutoon` 的 `zh` + `zh-Hant`、`creativecomic` 的 `zh-Hant`）
- `tools/keiyoushi-converter/engines/zh-templates/api-sites.mjs`
- `tools/keiyoushi-converter/engines/zh-templates/html-sites.mjs`
- `tools/keiyoushi-converter/engines/zh-templates/crypto-sites.mjs`
- **新增** `tools/keiyoushi-converter/engines/zh-templates/image-sites.mjs`
- `tools/keiyoushi-converter/test/zh-templates.test.mjs`
- `tools/keiyoushi-converter/test/fixtures/zh/**`（逐站离线 HTML/JSON/密文快照回环单测，全部校验 `k1:`、`httpHeaders`、`imageTransform`/`coverTransform` 参数与防 SSRF）
- **严禁触碰**：`client/**`、`server/**`、`shared/protocol/**`、`docs/architecture/**`、`tools/keiyoushi-converter/lib/**`、`tools/keiyoushi-converter/cli.mjs`、`tools/keiyoushi-converter/engines/runtime.mjs`、`tools/keiyoushi-converter/engines/codecs.mjs`、`tools/keiyoushi-converter/engines/declarative-transpiler.mjs`、`tools/keiyoushi-converter/engines/multisrc/**`、`tools/keiyoushi-converter/engines/rest.mjs`。

---

## 四、诚实可量化的覆盖率跃升预期（基于 `216ab6d4` 精确核算）

> 下表全部数字由 `conversion-report.json` 逐 `sourceId` 精确核对，不虚标、不重叠；非中文通用附带增量单独列为保守区间。

| 里程碑 | 全语种（/ 2,844 源） | `zh` 精确（/ 110） | `zh*` 含变体（/ 144） | `src/zh/*`（/ 84 包） | 主要增量构成 |
| --- | ---: | ---: | ---: | ---: | --- |
| **v1.1 基线（实测 `ace229a`）** | **929 (32.7%)** | **55 (50.0%)** | **67 (46.5%)** | **50 (59.5%)** | Multisrc 561 + Transpiled 350 + zh-template 18 |
| **档位 1：P0 核心落地** | **1,171 – 1,200**<br>(41.2% – 42.2%) | **85**<br>(77.3%) | **102**<br>(70.8%) | **66**<br>(78.6%) | +10 `src/zh` manual P0（含 B1 `bakamh`）+ 6 包/7 源 `src/zh` `imageTransform` P0（禁漫/漫蛙/漫蛙漫画/肉漫屋/BoyLove/库漫×2）+ 16 包 `src/all` P0（含 `xcomic` 77、`mangaball` 42 等共 225 源）+ 非中文通用规则附带 +0–29 源 |
| **档位 2：P0 + P1 全量落地（目标）** | **1,243 – 1,288**<br>(43.7% – 45.3%) | **92**<br>(83.6%) | **114**<br>(79.2%) | **73**<br>(86.9%) | 在档位 1 基础上叠加 +5 `src/zh` manual P1（`xsnvshen`/`tongli`/`toptoon`/`acgn`/`bh3`）+ 2 `src/zh` `imageTransform` P1（`creativecomic`/`hanabimanga`）+ 3 `src/all` P1（`comicomoe` 40 / `toomics` 11 / `comicfury` 14）+ 非中文通用附带 +0–45 源 |
| **诚实排除/不可逾越边界** | 剩余 30 中文源 | 18 源 | 30 源 | 11 包 (11 源) | 强制登录（4）、反爬 PoW（2）、动态 `eval`（2）、WebView/CAPTCHA（3）、专有 DRM/ECDH/签名阅读器（6）、原生文字气泡绘页/视频转 WebP（5）、全链路 Protobuf（3）、远端 ZIP Range 解包（1）、登录态受限/悬停文本图（4） |

> **关键亮点**：在严守零 `eval`、零反爬绕过、零强制登录、零新增 Pub 依赖四大铁律下，`src/zh/*` 覆盖率将从 **59.5%（50/84）跃升至 78.6%–86.9%（66–73/84 包，即覆盖全部 73 个合法可跨端中文包的 90%–100%）**；`zh` 精确从 **50.0% 跃升至 77.3%–83.6%**；全语种从 **929 跃升至 1,171–1,288（+242–359 源）**！

---

## 五、端到端验证方案与 `REVIEW.md` 独立审计要点

### 5.1 分轨必跑单测（遵循 [test-standards.md](../rules/test-standards.md)：撤回改动测试必红）

1. **Track A 门禁**：
   - 确认 `git diff client/pubspec.yaml client/pubspec.lock` 为空；
   - `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/plugin_image_transform_test.dart test/features/plugins/extension_cover_test.dart test/core/comic/local_comic_test.dart`；
   - **`dart:ui` 逐像素 RGBA 断言覆盖**：构造带 4–16 色块标记的真实 PNG，在测试内分别执行：
     - AES-CBC 无填充（`manwa`）、前置 16B IV AES-256-CBC（`manwamanhua` / `kutoon`）、AES-CBC + `dataUri`（`creativecomic`）、XOR；
     - `reverseVerticalStrips`（含不能整除高度如 `h=103, count=10` 验证余数置顶，与禁漫/肉漫屋逐像素对齐）；
     - `reverseHorizontalStrips`（含 `h < 4000` 还原与 `h >= 4000` 恒等透传，与 BoyLove 对齐）；
     - `tileGrid`（4×4 非整除宽高 + 确定性置换表，与花火对齐）；
     - `stripMap`（不等高条带映射，与 `comicomoe` 对齐）；
     - 安全反例：超 16 MiP 拒绝、越界 `stripMap` 拒绝、非法排列 `tileGrid` 拒绝、`data:image/svg+xml` 拒绝、GIF 魔数旁路不破坏动图、失败后 `PluginNetworkImage` 驱逐可重试、跨源替换封面不继承 `coverTransform`。
2. **Track B1 门禁**：
   - `node --test tools/keiyoushi-converter/test/converter.test.mjs`：覆盖 `MAP[lang]` 可空路径、按 host 分支 `Accept` 拦截器、`madara` `MadaraNoAjax` 覆写、`galleryadults` 常量/连续页码、`parseQwikState` 零 `eval`、`rest.mjs` 多语协议（含 `mangaball`/`swarm` 默认不发成人参数断言）、`verifier.mjs` 拒绝非法 `imageTransform`（如 `count=1`、`count=500`、ECB 传 `iv`、缺 `key`、非法 `mapping`）。
3. **Track B2 门禁**：
   - `node --test tools/keiyoushi-converter/test/zh-templates.test.mjs`：逐站离线快照断言 `getPopular`/`getLatest`/`search`/`getDetail`/`getChapterPages`、`k1:` 逻辑键、防 SSRF、`toptoon` 默认不发 `adultStatus=1` 仅开启 `showR18Default` 时发送、`jinmantiantang` MD5 切片数、`hanabimanga` ChaCha8 置换表、`kutoon` 封面与正文双变换。

### 5.2 Wave 2 真实 Flutter QuickJS + 回环图像解密/拼图还原 E2E 验收

1. **新增真实回环端到端测试 `client/test/e2e_converter_v12_image_transform_test.dart`**（集成 Wave 2 落地）：
   - 起本机 `HttpServer` 回环服务，同时托管 `index.v2.json`、转换器真实生成的插件脚本、模拟站点 API/HTML，以及**真实加密/打乱的 PNG 字节流**；
   - 经真实 `PluginRepositoryService`（订阅 → 懒安装 + `sha256` 校验 → 真实 `JsPluginRuntime` QuickJS 执行 `search`/`getDetail`/`getChapterPages`）→ `LocalComicController` / `ComicImagePreloader` 与 `PluginNetworkImage` 全链路跑通至少 5 类真实转换产物：
     1. **`kei.zh.manwa`（或 `kei.zh.manwamanhua`）**：真实 AES-CBC 密文图片经回环下载 → `ComicImagePreloader` 解密解码 → `toByteData(rawRgba)` 断言还原后四个象限像素与原图 100% 一致；
     2. **`kei.zh.jinmantiantang`（及 `kei.zh.boylove`）**：真实纵向/横向打乱 PNG（非整除尺寸）经 QuickJS 计算 `rows`/`parts` 输出 `imageTransform` → `ComicImagePreloader` 拼图还原 → `toByteData(rawRgba)` 逐条带像素 100% 匹配原图，且 GIF 魔数页原样放行；
     3. **`kei.zh.kutoon`**：验证加密封面经 `PluginNetworkImage(..., transform: coverTransform)` 正确解码 + 章节页 `data-k` 解包后 `imageTransform` 正确还原；
     4. **`kei.zh.hanabimanga`**：验证 QuickJS 内纯 JS ChaCha8 输出 `tileGrid` 置换表 → `dart:ui` 逐瓦片像素 100% 匹配原图；
     5. **`kei.zh.toptoon` & `kei.zh.xcomic`**：验证 `MIXED` 条件成人头默认不发、`parseQwikState` 在真实 QuickJS 零 `eval` 通过、撤权后旧页表与在途图片立即作废。
2. **全量上游实跑与零倒退复核**（输出至临时目录，绝不提交进 Git）：
   - 执行 `node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo-v12"` 与 `--verify-only`，断言 100% 通过；
   - 与 v1.1 基线（929 源）逐 `sourceId` 对拍，断言 **929/929 零倒退**；
   - 运行完整 `make verify` 与 `node scripts/rule-index.mjs check`。

### 5.3 独立 `REVIEW.md` 审计要点

合入 `main` 前另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅，重点核查：
1. **P0 内存与 DoS 安全**：`plugin_image_transform.dart` 是否在解包前校验 16 MiB 字节上限、在 `PictureRecorder` 前校验 16 MiP 与 `8192×32768` 尺寸上限、全部 `ui.Image`/`ui.Picture`/`ui.Codec`/`ui.ImmutableBuffer` 是否 100% `try/finally` 释放、异常消息是否绝对不含密钥/IV/URL。
2. **P0 跨源与隐私隔离**：`ComicImagePreloader` 改走 `pluginImageBytes` 后，跨源 302 重定向是否剥离私有头；`imageTransform` / `coverTransform` 是否绝对未写入 `ComicMedia.toJson()`、`spaces.json` 或任何房间广播；`toptoon`/`mangaball`/`swarm` 等 `MIXED` 源默认态是否零成人 Cookie/参数外发。
3. **P0 零依赖与向后兼容**：`git diff client/pubspec.yaml client/pubspec.lock` 为空；v1 与 v2.0/v2.1 既有插件与全部回归测试零破坏；所有新增脚本 100% 通过 `codeGeneration: { strings: false, wasm: false }` 门禁。
4. **P1 像素精确性与边界**：`reverseVerticalStrips` / `reverseHorizontalStrips` / `tileGrid` / `stripMap` 对非整除宽高是否与上游 Kotlin 逐像素一致（无 ±1 px 偏移、无双线性模糊黑线）；`PluginNetworkImage` 缓存键是否纳入 `transform` 且失败后可重试。
5. **收口复盘**：三轨合入收口后统一执行 `.agents/skills/compound-lessons/SKILL.md` 更新 [LESSONS.md](../../LESSONS.md)。

---

## 六、已排除的死路与防坑备忘

1. **勿把 `bilimanga` 误当拼图站**：实测 `BiliManga.kt` 的 `native_bitmap_descramble` 源自 `SearchCaptcha.kt` 验证码识别，且读图依赖 `runWebView` 执行站点 JS，必须保持阻塞。
2. **勿把 `bilibilimanga`、`hikarinagi`、`mangamillion`、`pandachaika` 强塞进 `imageTransform`**：分别涉及 ECDH P-256 + 浏览器指纹、强制登录 + POST 加密取图、全链路二进制 Protobuf、远端 ZIP HTTP Range 解包，强上会破坏 Spec v2 简洁边界与零依赖铁律。
3. **勿让 Flutter 宿主内嵌站点特定 PRNG 或哈希规则**：禁漫 MD5 算 `rows`、肉漫屋 Base64+MD5 算 `blocks`、花火 ChaCha8 算 `mapping`、库漫解包 `data-k` 全部留在 JS 侧完成，Flutter 仅执行 6 个通用纯数学变换，永久避免宿主因单站改参数发版。
4. **勿绕过 `MIXED` 条件成人 Cookie 门禁**：`toptoon`、`mangaball`、`swarm` 均属 `ContentWarning.MIXED`（`nsfw: false`），必须受 `cadence.storage.get('showR18Default') === true` 门控，严禁把 `adultStatus=1` / `adult_mode=all` 写死为默认头或默认查询参数。
5. **勿在 `cli.mjs` 为单站继续叠加 `slug !== '...'` 特判**：用通用 `profile.ownsHeaders === true` 与 `imageTransform: true` 契约替代，避免 `jcomic`、`ikmmh`、`kutoon` 等站被 `extractHeaders` 误拦截。

## 下一步与验证命令

- **下一步**：按 Wave 1 派发 Track A、Track B1、Track B2 三个独立工作区 Worker 零冲突并行开发；Wave 1 全部绿灯后进入 Wave 2 合流集成、真实 QuickJS + `dart:ui` 像素回环联调与独立 `REVIEW.md` 审阅。
- **本轮规划交付检查命令**：
  - 校验链接与规则索引：`node scripts/rule-index.mjs check`
  - 校验零代码与零依赖改动：`git status -sb`、`git diff --stat ace229a..HEAD`、`git diff --check ace229a..HEAD`
