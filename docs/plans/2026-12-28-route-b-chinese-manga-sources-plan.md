# 路线 B 宿主底座升级 + 去除非中文源 + 完整接入 Mihon 全部中文漫画源施工计划（2026-12-28）

> **任务属性**：Wave 0 深度调研、全量 100% 中文漫画源盘点与零重叠多波次施工计划（仅落盘计划文档，未修改任何业务代码与 `pubspec.*`）。
> **依据基线**：Cadence 主仓 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md)、[Extension Spec v2](../architecture/subsystems/extension-spec-v2.md)、[界面设计与交互](../architecture/subsystems/ui-design.md)；实测审计报告 `E:\WorkSpace\tmp\mihon-manga-audit\REPORT.md`；真实上游快照 `keiyoushi/extensions-source`（旧转换基线 `216ab6d473dc` 与最新 HEAD `b7e8d357b1ed`）及扩展仓库 `niancapy/cadence-extensions@4f73c852d3f8`。

- **目标与验收标准**：
  1. **客户端宿主升级（Spec v2.1 / v2.2 兼容演进）**：零破坏兼容现网 v1/v2 插件与 Go 服务端 `protocol.v1.json`，新增按 `(repoUrl, pluginId)` 隔离的持久化 RFC 6265 `CookieJar`、统一浏览器级默认请求头、按主机令牌桶限流、跨平台原生内嵌 WebView 交互验证/登录（`cadence/site_webview` MethodChannel，零新增 `pub.dev` 依赖）、按页懒解析 `resolvePageUrl`、`PluginHtml` `:has()` / `:not()` / `*-of-type` 补全、加密与图像变换原语补全、结构化错误分级、单卡容错与 Apple HIG 每源偏好设置界面；
  2. **扩展仓聚焦中文精品生态**：从 `niancapy/cadence-extensions` 彻底清除全部 1,131 个非中文漫画源（**100% 完整保留全部 33 个中文影视源**与 `video-index.v2.json`），将 Mihon / Keiyoushi 全部 **139 包 / 157 个中文漫画源**纳入分层维护体系（核心手写 JS + 模板升级 + 转换器 v2.1 + 合规 DRM 提示），并接入真实宿主首图解码验收与验证元数据；
  3. **严守硬红线**：不修改 Go 服务端协议与 `LOAD_MEDIA` 逻辑键契约，绝不将直链/Cookie/Token/请求头写入同步消息或日志，严禁绕过商业付费 DRM 与自动破解验证码/PoW 反爬，确保 `make verify`、`flutter build apk --release`、`flutter build windows --release` 与 GitHub Actions CI 全绿；
  4. **不碰范围**：不改动视频播放器内核与房间同步协议，不引入 JVM/Suwayomi 外部服务，不接入非中文漫画源，不破坏 `guoapp` 小果影视源与现有 33 个中文影视源。
- **当前状态**：分支 `plan-route-b-zh-manga`（Wave 0 规划完成，仅新增本计划文档，业务代码与 `pubspec.*` 零改动）。

## 总进度
- [x] Wave 0：全量 100% 盘点 Mihon 中文漫画源（139 包 / 157 源）、审查 `cadence-extensions` 现状、完成路线 B 宿主架构与跨端 WebView 选型、输出零重叠多波次计划
- [ ] Wave 1：Spec v2.1 宿主引擎底座与跨端原生能力（4 条零重叠并行 Track：1A 网络/CookieJar/限流、1B 跨端原生 WebView、1C CSS4/加密/图像原语、1D 协议 Schema/每源设置存储）
- [ ] Wave 2：运行时桥接、按页懒解析管线、Apple HIG 图源设置/验证 UI 与中文源构建验收框架（4 条零重叠并行 Track：2A 运行时/仓服务、2B 懒解析预加载管线、2C 设置/WebView/徽标 UI、2D 转换器升级与手写源工程框架）
- [ ] Wave 3：全量 157 中文漫画源高质量适配、`cadence-extensions` 去非中文源发布、全量真实宿主验收与独立 Review（4 条零重叠并行 Track：3A 核心中文源批次 1、3B 核心中文源批次 2、3C 跨语言中文变体、3D 扩展仓重构发布与 `REVIEW.md` 独立终审）

## 已排除的死路 / 关键发现
- **不要引入 `flutter_inappwebview` / `webview_windows` / `webview_flutter`**：`webview_flutter` 不支持 Windows 且缺完整 `HttpOnly` Cookie 导出；`webview_windows` 依赖纹理合成，在 Cloudflare Turnstile/IME/弹窗交互和 Flutter 3.50+ 升级中极易断裂；`flutter_inappwebview` 体量庞大且强耦合引擎内部接口，连参考项目 Venera 都被迫自己 fork 维护 `flutter_inappwebview` 与 `desktop_webview_window`。沿用 Cadence 已被验证成功的 `cadence/window_chrome` 与 `cadence/external_url` 范式，自研极薄 `MethodChannel('cadence/site_webview')`（Android 原生 `WebView` + `CookieManager`、Windows 独立 Win32 窗口 + 固定版本 SHA-256 校验官方 `WebView2LoaderStatic.lib`、macOS `WKWebView`）是 CI 100% 可编译且能完整导出 `HttpOnly` Cookie 的最优解。
- **单靠转换器「语法通过」严重高估可读性**：旧版 `cadence-extensions` 对 112 个中文源均通过了加载校验，但真实宿主抽测 16 个中文源仅 5 个走通首图解码；失败主因不仅限于 403，更包含按页懒解析缺失（`mangabz` 33 次请求触发 30 秒超时、`terrahistoricus` 页表发 62 次请求）、Nuxt/DOM 改版（`kuaikanmanhua`、`guazimanhua`、`manben`、`dm5`）、单卡空标题拖垮整页（`dongmanmanhua`）、锁章被折叠为通用解析错误（`iqiyi`）、以及图片请求默认 UA 退化为 `Dart/3.14 (dart:io)`。
- **多个热门中文原包并非缺少图像原语，而是被转换器静态规则误杀**：经逐行核查上游 Kotlin 源码，`jinmantiantang`（禁漫天堂 MD5 切条倒序）与 `hanabimanga`（花火漫画 AES-GCM + ChaCha8 网格重排）所需像素算子（`reverseVerticalStrips`、`tileGrid`）和 `AES-ECB`/`AES-GCM`/`MD5` 在 [plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart) 与 [plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart) 中**已经完全具备**，真正缺失的仅是 `sha512`、`rsaEncrypt`、`shuffledStrips`（按固定条高自适应切片重排）与 `stripMap.outputHeight`。
- **上游 `build.gradle.kts` 循环声明漏扫问题**：现有 [source-scanner.mjs](../../tools/keiyoushi-converter/lib/source-scanner.mjs) 的 `parseGradle` 仅匹配字面 `listOf(...).forEach`，未能展开 `val languages = listOf(...)`、`oldIds = listOf(...)`、`mapOf(...)` 与双 `source {}` 块，导致单独扫源码时漏掉 `hentaihand`、`mangadotnet`、`nhentaicom`、`toomics`、`saymanhwa` 的部分 `zh*` 变体；Wave 2 转换器升级须一并补齐。
- **严守法律与安全边界**：商业付费电子书 DRM（如 `bookwalkertw` Publus、`dlsite` Play RSA 付费鉴权、`galleryepic` 私有解码器）以及各站付费 VIP 锁章（如 `bilibilimanga`、`iqiyi`、`tencentcomics`、`renta`、`mojoin`）**严禁绕过**；验证码（如 `bilimanga` 搜索验证码）与反爬挑战（如 `baozimanhua`、`akuma`、`baozimhorg`）**严禁自动破解/静默绕过**，统一暂停重试并引导用户在内置 WebView 中合法交互完成。

---

## 一、全量 100% 盘点：Mihon / Keiyoushi 全部中文漫画源

### 1.1 精确盘点汇总（双快照对账）

经逐目录扫描 `E:\WorkSpace\tmp\mihon-manga-audit\extensions-source`（最新 HEAD `b7e8d357b1ed`）与 `upstream`（`cadence-extensions` 转换基线 `216ab6d473dc`），并逐行核对 `cadence-extensions/index.v2.json`、`conversion-report.json` 及 `lib-multisrc/**` 继承关系，精确总数如下：

| 统计维度 | 旧转换基线（`216ab6d473dc`） | 最新上游 HEAD（`b7e8d357b1ed`） | 增量与说明 |
| --- | ---: | ---: | --- |
| **中文漫画扩展包总数** | **127 包** | **139 包** | **+12 包**（`src/zh` 新增 10 包 + `src/all` 新增 2 包，无删除） |
| ├─ `src/zh/**` 专属中文包 | 84 包 | **94 包** | 新增 `aymry`、`dingmanhua`、`guoman8`、`laimanhua`、`manmanapp`、`mkzhan`、`mojoin`、`renta`、`wmanhua`、`yibenmanhua` |
| └─ `src/all/**` 含中文变体包 | 43 包 | **45 包** | 新增 `bomtoon`（`bomtoon.tw`）、`coda`（`coda-cj.jp`）；已验证 `lunaranime` 等 7 个仅源码注释/映射提及 `zh` 但未注册中文源的包不计入 |
| **中文漫画源 ID 总数（`zh*`）** | **144 源** | **157 源** | **+13 源**（上述 12 新包 + `src/zh/mhkami` 新增第 2 源「野蛮漫画」） |
| ├─ 来自 `src/zh/**` | 85 源 | **96 源** | 其中 `kutoon` 含 2 源（`zh` + `zh-Hant`）、`mhkami` 含 2 源（漫神 + 野蛮漫画） |
| └─ 来自 `src/all/**` | 59 源 | **61 源** | 覆盖 `zh`、`zh-Hans`、`zh-Hant`、`zh-TW`、`zh-CN`、`zh-HK`、`zh-tw` 全量变体 |

**157 个中文漫画源按语言标签、分级、现状态与路线 B 落地策略分布**：

| 维度 | 分类明细与计数（总计 157 源） |
| --- | --- |
| **语言标签** | `zh` 119、`zh-Hant` 14、`zh-Hans` 11、`zh-TW` 1、`zh-CN` 1、`zh-HK` 1、`zh-tw` 1（其中仅 `zh-TW`/`zh-CN`/`zh-HK`/`zh-tw` 保留上游原大小写以便与旧 ID 对齐） |
| **18+ / 内容分级** | `safe` 42（26.8%）、`mixed` 59（37.6%）、`nsfw`（18+）47（29.9%）——注：按 `build.gradle.kts` `ContentWarning` 统计（部分旧包未标 `mixed` 归入 `safe`），全部 47 个 `nsfw` 源在冷启 `showNsfw == false` 时默认严格隐藏 |
| **当前现状态** | **已发布 112**（实测首图可用 5、实测定位损坏 6、实测受限[锁章/403] 3、实测服务端异常[502/400] 2、已发布待全量首图验收 96） · **此前被阻断 24** · **此前需人工 8** · **上游 HEAD 新增 13** |
| **主题模板分布（139 包）** | 自定义独立源码 111 包；`lib-multisrc` 主题 28 包（`mccms` 7、`galleryadults` 5、`sinmh` 3、`dm5` 2、`goda` 2、`hentaihand` 2、`mmlook` 2、`qtcms` 2、`balcony` 1、`madara` 1、`manga18` 1） |
| **路线 B 落地归类** | **手写核心维护 JS：68 源（59 包）** · **转换器 v2.1 自动升级：58 源** · **多源主题模板升级：22 源** · **特殊渲染降级手写：5 源** · **商业付费 DRM 受限（绝不绕过）：4 源** |

---

### 1.2 上游 Kotlin 源码技术诉求全量解剖（基于真实源码）

以下每一项均来自对 139 个中文源包（含其继承的 `lib-multisrc/**`）真实 Kotlin 源码的逐文件核查：

#### A. 网络与会话诉求

| 技术能力 | 命中包数 | 真实上游代表源与实现要点 |
| --- | ---: | --- |
| **持久化 `CookieJar`（含跨子域/匿名会话）** | **14 包** | `jinmantiantang`（`AVS` 登录会话 Cookie）、`noyacg`（`SessionCookieJar` 将 `api.*` 复用主站 Cookie）、`manhuagui`、`dm5`、`jisumanhua`（`isAdult=1` 等 Cookie）、`komiic`、`jcomic`、`hanabimanga`、`aymry`、`bakamh`、`bookwalkertw`、`akuma`、`dlsite`、`globalcomix` |
| **Cloudflare / Turnstile / WAF 交互 WebView** | **38 包** | `baozimanhua`（Gatekeeper 挑战页）、`baozimhorg`（实测图片 403 `cf-mitigated`）、`jiulingmanhua`（实测 403 挑战页）、`bilimanga`（搜索验证码 + 章节页顺序 WebView）、`bookwalkertw`（AWS WAF 202 `x-amzn-waf-action`）、`bilibilimanga`（已购章需 WebView 登录）、`renta`（`請先在 WebView 登入`）、`hikarinagi`（401 提示 WebView 登录）、`noyacg`（401 支持 WebView 登录）、`dm5`/`jisumanhua`、`mccms` 族（7 包）、`galleryadults` 族（5 包）、`namicomi`、`pixiv`、`akuma`、`xcomic`、`yellownote`、`myreadingmanga`、`wnacg` 等 |
| **站点账号登录态 / Token 刷新** | **15 包** | `picacomic`（`POST /auth/sign-in` + Bearer Token 自动刷新）、`jinmantiantang`（账号密码登录 + `jwttoken`）、`zaimanhua`（`authIntercept` 自动登录刷新）、`noyacg`（`/api/login` + Session Cookie）、`manhuaren`（匿名设备 RSA 注册 + `userId`/`token`）、`vomic`（邮箱密码登录换 Token）、`tongli`（Firebase `verifyPassword` 换 ID Token + 匿名会话）、`hanabimanga`、`creativecomic`、`manmanapp`（`deviceId` + 默认 Token）、`renta`、`bomtoon`、`namicomi`、`xcomic`、`comicfury` |
| **按主机速率限制（`rateLimit` / `rateLimitHost`）** | **42 包** | `kaobeimanhua`（API 限速）、`manhuagui`（主站与图片 CDN 分开配置限速）、`jinmantiantang`（API 节点 `3 req / 2s`）、`bilibilimanga`（`2 req/s`）、`bilimanga`（主站 `10/10s`、图站 `10/15s`）、`baozimanhua`（`2 req/s`）、`guoman8`（`2 req/s` + 403 自动 Cookie 重试）、`mangabz`、`zaimanhua`、`wnacg`、`xipimanhua`、`mccms` 族、`sinmh` 族、`mangadex`、`globalcomix`、`webtoons`、`comicomoe`、`saymanhwa`、`namicomi` 等 |
| **多域名 / 镜像自动与手动切换（`mirrors`）** | **26 包** | `kaobeimanhua`（4 镜像）、`jinmantiantang`（多 API 节点自动故障转移 `handleApiHostFailure`）、`picacomic`（分流频道 `ChannelDns`）、`baozimanhua`（网页/App 镜像）、`baozimhorg`、`manhuagui`、`mangabz`、`dm5`、`komiic`、`boylove`、`manwamanhua`、`noyacg`、`wnacg`、`xipimanhua`、`zerobyw`、`relamanhua`、`mhkami`、`budingmanhua`、`ikanmh`、`longjinman`、`mangaxiaosi`、`manhuashe`、`mangaball`、`mangadotnet`、`xcomic`、`nhentaiwebsite` |

#### B. 协议、解析与加密签名诉求

| 技术能力 | 命中包数 | 真实上游代表源与精确算法/语法 |
| --- | ---: | --- |
| **按页懒解析 `getImageUrl()`** | **15 包** | **核心止痛点**：`mangabz`（逐页 `chapterimage.ashx`）、`dm5` & `jisumanhua`（`chapterfun.ashx` 逐页）、`terrahistoricus`（单章 61 页逐页 XHR 取短效图链）、`jiulingmanhua`（每页独立 HTML）、`mhkami`（逐页取图 + 互斥锁）、`bilibilimanga`（每页请求 `ImageToken` 换分钟级短效签名）、`creativecomic`、`dlsite`、`dragonballmultiverse`、以及 `galleryadults` 族 5 包（`asmhentai`、`hentaifox`、`nhentaito`、`nhentaiwebsite`、`nhentaixxx`） |
| **Jsoup CSS4 扩展选择器** | **20 包 + 3 实测故障** | `:has(...)` / `:not(:has(...))`：`guoman8`（`.detail-list span:has(> strong:contains(...))`）、`bakamh`（`a:not(:has(img))`）、`bilimanga`、`cartoon18`、`jiulingmanhua`、`mangaxiaosi`、`manwame`、`mh1234`、`mikagogo`、`qimanwu`、`woaimanhua`、`xsnvshen`、`asmhentai`、`comicfury`、`digimonweb`、`mangalotus`、`mangatoon`、`toomics`、`yaoimangaonline`、`yaoime`、`yellownote`；实测新增缺口：`acgn` 使用 `:last-of-type`，`myreadingmanga` 使用复杂否定 `:not(a img)` |
| **GraphQL / SSR 状态** | **7 包** | GraphQL：`komiic`（`/api/query`）、`rehanman`、`luscious`；SSR 数据块：`kuaikanmanhua`（`__NUXT__`）、`wnacg`、`pixiv`（`__NEXT_DATA__`）、`renta`（`<astro-island>` 属性 JSON 解包） |
| **加密 API 签名与编码算法** | **41+ 包** | **MD5**（7 包：`jinmantiantang` `Token` 头、`manhuaren` `gsn` 签名、`iqiyi`、`roumanwu`、`zaimanhua`、`yibenmanhua`、`mangatoon`）；**SHA-256**（8 包：`picacomic`、`hanabimanga`、`baozimanhua`、`toonlook`、`yaoime`、`dlsite`、`swarm`、`bakamh`）；**SHA-512**（2 包：`mojoin` `"freereadingcomicstar".sha512()`、`creativecomic`）；**HMAC-SHA256**（3 包：`picacomic` API 签名、`hanabimanga`、`yaoime`）；**AES-CBC/ECB/CTR/GCM**（24 包：`kaobeimanhua`/`relamanhua`、`jinmantiantang` AES-ECB、`manwa`/`manwamanhua`/`kutoon`/`mojoin`/`mangamillion` AES-CBC、`hanabimanga`/`hikarinagi`/`yaoime` AES-GCM、`bilibilimanga` AES-192-CBC + AES-CTR/CBC、`manwame`/`rumanhuaunoriginal`/`miaoqu`/`mccms`）；**RSA**（2 包：`manhuaren` `RSA/ECB/PKCS1Padding`、`dlsite` `RSA/ECB/OAEPWithSHA-256AndMGF1Padding`）；**ECDH P-256**（1 包：`bilibilimanga` `ImageCipher`）；**自定义算法**（`bilibilimanga` `UltraSign` 魔改 RC4+Hash、`vomic` `SignInterceptor` rotateLeft-XOR、`hanabimanga` `ChaCha8Rng`、`toonlook` `Mulberry32`）；**解包压缩**（`manhuagui` `LZString` + `Unpacker`、`dm5`/`jisumanhua`/`mangabz`/`manben`/`guoman8`/`dumanwu`/`rumanhua` Packer、`jinmantiantang`/`zaimanhua` Gzip）；**受限表达式解析（无 `eval`）**：`kuaikanmanhua`、`tencentcomics`、`comicabc` |

#### C. 图片反混淆 / 解密全量核对（23 个中文源包 vs 当前宿主原语）

| 中文源包 | 上游精确算法（已核查 Kotlin 源码） | 当前宿主支持度 | 路线 B 补齐需求 / 合规处理 |
| --- | --- | --- | --- |
| `src/zh/jinmantiantang` | `aid >= 220980` 时 `rows = 2*(md5LastCharCode(aid+imgIndex) % (aid>=421926?8:10)) + 2`，竖向等高切条（余数并入底条）后倒序拼接，GIF 透传 | **已完全支持**（`reverseVerticalStrips` + `skipGif`） | 零新增图像原语；手写 JS 计算 `count` 即可解锁 |
| `src/zh/roumanwu` | MD5 计算切片数，竖向切条余数归底条后倒序 | **已完全支持**（`reverseVerticalStrips`） | 维持并完善回归 |
| `src/zh/boylove` | 按 URL 参数 `scrambled_parts_count` 切条重排 | **已完全支持**（`reverseVerticalStrips` / `stripMap`） | 维持并完善回归 |
| `src/zh/manwa` | URL 含 `?v=20220724` 时 `AES-128-CBC`（`key=iv="my2ecret782ecret"`, `padding=none`）输出 WebP | **已完全支持**（`aesDecrypt`） | 补齐每源图源域名设置项 |
| `src/zh/manwamanhua` | 响应头前 16 字节为 IV 的 `AES-256-CBC`（`IMAGE_KEY`） | **已完全支持**（`aesDecrypt` + `prependedIvLength: 16`） | 维持并补齐源设置项 |
| `src/zh/kutoon` | 先用 `WRAP_KEY` 解出页密钥，再前 16 字节 IV 的 `AES-CBC` 解密页图 | **已完全支持**（`cadence.crypto.aesDecrypt` + `imageTransform.aesDecrypt`） | 维持并补齐付费章过滤设置 |
| `src/zh/creativecomic` | `SHA-512` 派生密钥 + `AES-CBC` 解密页图 | 缺 `cadence.crypto.sha512`（旧模板构建期预计算了固定免费密钥） | 补齐 `cadence.crypto.sha512`，支持动态会话密钥 |
| `src/zh/hanabimanga` | `AES-256-GCM` 解密 `ticket` → `ChaCha8Rng(sha256(seed))` 洗牌 → `cols×rows` 网格重排（`tileRect`） | **已完全支持**（`cadence.crypto.aesDecrypt(GCM)` + `tileGrid`） | JS 侧 30 行实现 `ChaCha8Rng` 生成 `mapping` 即可解锁 |
| `src/all/comicomoe` | `CuuTruyenDescrambler` 按 `drmData` 全宽竖条重排 | **已完全支持**（`stripMap`） | 维持并验证首图 |
| `src/all/mangamillion` | `AES-CBC`（hex `key` + `iv`）解密页图 | **已完全支持**（`aesDecrypt`） | 手写轻量 JS Protobuf 解码器即可解锁 |
| `src/zh/mojoin` | `"freereadingcomicstar".sha512()` 解密 `image.key`，再 `AES-CBC` 解密出 `data:image/*;base64,...` | 图像 `aesDecrypt(outputFormat: "dataUri")` 已支持；缺 `cadence.crypto.sha512` | Track 1C 补齐 `sha512` 即可解锁（严格尊重 `isFree != 1` 锁章） |
| `src/zh/hikarinagi` | **POST** JSON `{p: token}` 取图 + 12 字节前置 IV + `AES-256-GCM`（带 `aad="manga:page:..."`） | `aesDecrypt(GCM, prependedIvLength: 12, aad)` 已支持；图片通道仅支持 GET | Track 1A 为 `pluginImageBytes` 增加受控可选 `method: "POST"` + `body`（仅限同源/受控头，禁落盘） |
| `src/all/toonlook` | 固定 `stripHeight` 切条（余数留底），用 `Mulberry32(sha256(key))` 洗牌完整条 | **缺原语**：JS 无法预知图片高度与条数 | Track 1C 新增 `shuffledStrips`（`stripHeight` + `prng: "mulberry32"` + `seed`） |
| `src/all/bomtoon` | `Balcony` 竖条重排且画布裁剪到 `layout.first()` 目标高度（去除填充黑边） | `stripMap` 目前固定输出源图原尺寸 | Track 1C 为 `stripMap` 增加可选 `outputHeight` / `outputWidth` |
| `src/zh/bilibilimanga` | P-256 `ECDH` + 模式字节剥离标记位 + 仅头部前 `25600/21520` 字节 `AES-CTR/CBC` 解密 | **缺原语**：无 `ECDH P-256` 与 `partialAesDecrypt` | **合规分级处理**：仅针对公开免费章与用户自主 WebView 登录后已购章，评估在 Wave 3 补齐 `ecdhP256` + `partialAesDecrypt`；付费锁章严格报错 `lockedChapter`，绝不绕过 |
| `src/zh/baozimanhua` | `BaoziBannerInterceptor` 仅裁剪站点广告横幅（非阅读必需）；真正阻断是 `GatekeeperInterceptor` 反爬挑战 | 无需裁剪即可正常阅读 | **不移植 PoW 自动求解**；通过内嵌 WebView 合法完成站点验证并回流 Cookie |
| `src/zh/bilimanga` | `SearchCaptcha.kt` 用 Bitmap 模板匹配识别搜索验证码 | 无需求 | **严禁自动识别验证码**；搜索触发验证时返回 `challengeRequired` 引导用户内置 WebView 手动验证 |
| `src/zh/dm5` / `jisumanhua` / `zaimanhua` | `CommentsInterceptor` 用 `Canvas` 把章末吐槽文字画成 PNG 附加页 | 非核心阅读能力 | 忽略吐槽画图附加页，聚焦 100% 稳定漫画正文页图 |
| `src/all/cloudinsect` / `dragonballmultiverse` / `luscious` / `xkcd` | 分别是：文本+底图合成、译文气泡贴图、动态 WebP 视频抽帧、Alt 文本渲染图 | 特殊非标准合成 | 路线 B 采取**降级直出原图**（如 DBM/CloudInsect/Luscious 原图，xkcd 保留说明文本），不引入重型原生画字引擎 |
| `src/zh/bookwalkertw` / `src/all/dlsite` / `galleryepic` | Publus 商业电子书 DRM / DLsite Play RSA 付费鉴权 + 128px 瓦片 / 私有 `ImageDecoder` | 商业付费 DRM | **硬合规红线：绝不绕过付费 DRM**；明确标记受限，仅支持合法试阅或在内置浏览器打开官网 |

#### D. 每源偏好设置（`ConfigurableSource` / 52 包全量归纳）

对上游全部 52 个实现 `ConfigurableSource` 的中文源包归类，其用户可见配置项高度收敛为 **6 种通用控件类型**，完全可用统一声明式 `preferences` 契约承载：
1. **镜像/域名/分流线路选择（`select`）**：`baozimanhua`、`jinmantiantang`、`kaobeimanhua`、`manwa`（动态图源 `IMG_HOST`）、`picacomic`（分流频道）、`xipimanhua`（线路）、`manhuagui`（主站与图片 CDN 限速）、`noyacg`、`mycomic`（首选语言）；
2. **画质 / 省流模式（`select` / `switch`）**：`bilibilimanga`（标准 1100px / 原图）、`globalcomix`（省流）、`namicomi`（封面质量 + 省流）、`pixiv`（原图/中图）、`webtoons`（最高画质）、`yellownote`（图片质量）、`hanabimanga`（AI 超分开关）；
3. **繁简 / 标题 / 榜单显示（`select` / `switch`）**：`cartoon18`（繁体）、`mangabz`（繁体）、`bilimanga`（热门榜单）、`hanabimanga`（热门显示）、`akuma`/`hentai3`/`galleryadults`（短标题）、`xcomic`（去标题版本后缀与正则）；
4. **章节筛选 / 排序 / 去重 / 锁章显示（`select` / `switch`）**：`komiic`（仅卷/仅话/全部）、`manwamanhua`（内容类型 + 隐藏重复台版章）、`baozimanhua`（章节顺序修复）、`dm5`/`jisumanhua`（按上传时间排序）、`bilibilimanga`/`renta`/`kutoon`/`toomics`/`bomtoon`/`globalcomix`（显示付费/锁定章节开关）、`yaoime`（章节去重）；
5. **账号 / 密码 / Token / 屏蔽词（`text` / `secret`）**：`picacomic`（用户名/密码/屏蔽分类）、`jinmantiantang`（用户名/密码/屏蔽标签/签到）、`zaimanhua`（用户名/密码）、`noyacg`（用户名/密码）、`manhuaren`（用户 ID/Token）、`tongli`（邮箱/密码）、`vomic`（邮箱/密码）、`hanabimanga`（账号）、`hentaihand`/`nhentaicom`（账号）、`wnacg`（标题屏蔽词）、`simplyhentai`（黑名单）、`swarm`（优先汉化组）；
6. **内置浏览器与会话操作（`action`，宿主统一自动附带）**：所有源均内置「在内置浏览器中打开（过盾/登录）」与「清除站点 Cookie 与缓存」。

---

### 1.3 全量 157 个中文漫画源完整清册（100% 覆盖 `src/zh/**` + `src/all/**`）

> 说明：序号 `1–96` 为 `src/zh/**`（94 包 / 96 源），序号 `97–157` 为 `src/all/**` 中含中文变体的全部源（45 包 / 61 源）。源 ID 列中 `kei.*` 为当前 `cadence-extensions` 已发布 ID，`up:*` 为上游 Keiyoushi Source ID，`new:*` 为 `extensions-source` HEAD（`b7e8d357b1ed`）新增源。

| # | 包路径 | 源 ID | 中文名 / 源名 | 语言 | 18+ 标记 | 现状态 | 上游关键技术诉求 | 路线 B 落地策略 |
| ---: | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `src/zh/acgn` | `kei.zh.acgn` | ACGN | `zh` | 安全 (`safe`) | 已发布待验(zh-template) | 限流、无最新 | 转换器升级(v2.1) |
| 2 | `src/zh/aymry` | `new:zh/aymry` | 艾米漫画 | `zh` | 混合 (`mixed`) | 上游新增(可接入) | Cookie | 转换器升级(v2.1) |
| 3 | `src/zh/bakamh` | `kei.zh.bakamh` | 巴卡漫画 | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | Cookie、WebView/CF、限流、:has | 模板升级(madara) |
| 4 | `src/zh/baozimanhua` | `up:5724751873601868259` | 包子漫画 | `zh` | 安全 (`safe`) | 此前被阻断(blocked_antibot_pow) | WebView/CF、限流、多域名、图变换、源设置 | 手写核心维护 JS |
| 5 | `src/zh/baozimhorg` | `kei.zh.baozimhorg` | GoDa漫画 | `zh` | 安全 (`safe`) | 已发布受限(图片403 CF挑战) | 多域名、图变换 | 手写核心维护 JS |
| 6 | `src/zh/bh3` | `kei.zh.bh3` | 《崩坏3》IP站 | `zh` | 安全 (`safe`) | 已发布可用(实测首图通过) | 无最新 | 手写核心维护 JS |
| 7 | `src/zh/bikamanhua` | `kei.zh.bikamanhua` | 哔咔漫画 (unoriginal) | `zh` | 安全 (`safe`) | 已发布待验(multisrc) | WebView/CF、限流 | 模板升级(mccms) |
| 8 | `src/zh/bilibilimanga` | `up:3561131545129718586` | 哔哩哔哩漫画 | `zh` | 安全 (`safe`) | 此前被阻断(blocked_image_crypto) | WebView/CF、限流、懒页图、源设置 | 手写核心维护 JS |
| 9 | `src/zh/bilimanga` | `up:7289707411592168382` | 嗶哩漫畫 | `zh` | 混合 (`mixed`) | 此前被阻断(native_bitmap_descramble) | WebView/CF、限流、:has、图变换、源设置 | 手写核心维护 JS |
| 10 | `src/zh/bookwalkertw` | `up:4168719360034135465` | BookWalker Taiwan | `zh-Hant` | 混合 (`mixed`) | 此前被阻断(blocked_bitmap_drm) | Cookie、WebView/CF、限流、图变换 | DRM/商业受限(仅试阅或内置浏览器) |
| 11 | `src/zh/boylove` | `kei.zh.boylove` | 香香腐宅 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | WebView/CF、限流、多域名、图变换 | 手写核心维护 JS |
| 12 | `src/zh/budingmanhua` | `kei.zh.budingmanhua` | 布丁漫画 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 多域名、无最新 | 转换器升级(v2.1) |
| 13 | `src/zh/cartoon18` | `kei.zh.cartoon18` | Cartoon18 | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 限流、:has、源设置 | 转换器升级(v2.1) |
| 14 | `src/zh/cmanhua` | `kei.zh.cmanhua` | CManhua | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 标准 | 转换器升级(v2.1) |
| 15 | `src/zh/comicabc` | `up:8110122805257580230` | 無限動漫 | `zh` | 安全 (`safe`) | 此前被阻断(blocked_dynamic_js) | 解包/动态JS | 手写核心维护 JS |
| 16 | `src/zh/creativecomic` | `kei.zh-hant.creativecomic` | CCC追漫台 | `zh-Hant` | 安全 (`safe`) | 已发布待验(zh-template) | WebView/CF、登录、懒页图、图变换 | 手写核心维护 JS |
| 17 | `src/zh/dingmanhua` | `new:zh/dingmanhua` | 顶漫画 | `zh` | 混合 (`mixed`) | 上游新增(可接入) | 标准 | 转换器升级(v2.1) |
| 18 | `src/zh/dm5` | `kei.zh.dm5` | 动漫屋 | `zh` | 混合 (`mixed`) | 已发布损坏(详情警告栏+缺懒解析) | Cookie、WebView/CF、多域名、懒页图、解包/动态JS、图变换、源设置 | 手写核心维护 JS |
| 19 | `src/zh/dogemanga` | `kei.zh.dogemanga` | 漫畫狗 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | WebView/CF、限流 | 转换器升级(v2.1) |
| 20 | `src/zh/dongmanmanhua` | `kei.zh-hans.dongmanmanhua` | Dongman Manhua | `zh-Hans` | 安全 (`safe`) | 已发布损坏(单卡空标题拖垮整页) | 标准 | 手写核心维护 JS |
| 21 | `src/zh/dumanwu` | `kei.zh.dumanwu` | 读漫屋 | `zh` | 安全 (`safe`) | 已发布待验(multisrc) | 解包/动态JS | 模板升级(mmlook) |
| 22 | `src/zh/eighteenmanhua` | `kei.zh.eighteenmanhua` | 18漫画 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | 标准 | 模板升级(goda) |
| 23 | `src/zh/guazimanhua` | `kei.zh.guazimanhua` | 瓜子漫画 | `zh` | 安全 (`safe`) | 已发布损坏(详情标题选择器失效) | 标准 | 手写核心维护 JS |
| 24 | `src/zh/guoman8` | `new:zh/guoman8` | 国漫吧 | `zh` | 混合 (`mixed`) | 上游新增(可接入) | 限流、:has、解包/动态JS | 手写核心维护 JS |
| 25 | `src/zh/hanabimanga` | `up:6689953277839268159` | 花火漫画 | `zh` | 混合 (`mixed`) | 此前被阻断(native_bitmap_descramble) | Cookie、登录、图变换、源设置 | 手写核心维护 JS |
| 26 | `src/zh/hanime1` | `kei.zh.hanime1` | Hanime1.me | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 27 | `src/zh/hanman18` | `kei.zh.hanman18` | HANMAN18 | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | 标准 | 模板升级(manga18) |
| 28 | `src/zh/hcomic` | `kei.zh.hcomic` | H-Comic | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 29 | `src/zh/hentaiclub` | `kei.zh.hentaiclub` | 绅士会所 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流、无最新 | 转换器升级(v2.1) |
| 30 | `src/zh/hikarinagi` | `up:3266193817034354049` | Hikarinagi | `zh` | 混合 (`mixed`) | 此前被阻断(blocked_image_crypto) | WebView/CF | 手写核心维护 JS |
| 31 | `src/zh/huakacomic` | `kei.zh.huakacomic` | 花咔漫畫 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 32 | `src/zh/ikanmh` | `kei.zh.ikanmh` | 漫小肆韓漫 | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 多域名 | 转换器升级(v2.1) |
| 33 | `src/zh/ikmmh` | `kei.zh.ikmmh` | 爱看漫 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | 限流 | 转换器升级(v2.1) |
| 34 | `src/zh/iqiyi` | `kei.zh-hans.iqiyi` | 爱奇艺叭嗒 | `zh-Hans` | 安全 (`safe`) | 已发布受限(锁章缺错误分级) | 无最新 | 手写核心维护 JS |
| 35 | `src/zh/jcomic` | `kei.zh.jcomic` | JComic | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | Cookie | 转换器升级(v2.1) |
| 36 | `src/zh/jinmantiantang` | `up:6286738698187452081` | 禁漫天堂 | `zh` | 18+ (`nsfw`) | 此前被阻断(blocked_image_crypto) | Cookie、登录、限流、多域名、图变换、源设置 | 手写核心维护 JS |
| 37 | `src/zh/jisumanhua` | `kei.zh.jisumanhua` | 极速漫画 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | Cookie、WebView/CF、懒页图、解包/动态JS、图变换、源设置 | 手写核心维护 JS |
| 38 | `src/zh/jiuermanhua` | `kei.zh.jiuermanhua` | 92漫画 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | 限流 | 模板升级(sinmh) |
| 39 | `src/zh/jiulingmanhua` | `kei.zh.jiulingmanhua` | 90漫画网 | `zh` | 混合 (`mixed`) | 已发布受限(热门403挑战页) | 限流、懒页图、:has | 手写核心维护 JS |
| 40 | `src/zh/kanman` | `kei.zh.kanman` | 看漫画 | `zh` | 安全 (`safe`) | 已发布异常(实测502) | 标准 | 手写核心维护 JS |
| 41 | `src/zh/kaobeimanhua` | `kei.zh.kaobeimanhua` | 拷貝漫畫 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 限流、多域名 | 手写核心维护 JS |
| 42 | `src/zh/komiic` | `kei.zh.komiic` | Komiic | `zh` | 混合 (`mixed`) | 已发布可用(实测首图通过) | Cookie、多域名、GraphQL、源设置 | 手写核心维护 JS |
| 43 | `src/zh/kuaikanmanhua` | `kei.zh-hans.kuaikanmanhua` | 快看漫画 | `zh-Hans` | 安全 (`safe`) | 已发布损坏(Nuxt解析失败) | Nuxt/Next、解包/动态JS | 手写核心维护 JS |
| 44 | `src/zh/kutoon` | `kei.zh.kutoon.8188863535950556752` | 咕咚漫画 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 图变换、源设置 | 手写核心维护 JS |
| 45 | `src/zh/kutoon` | `kei.zh-hant.kutoon.3874256377332050007` | 咕咚漫畫 | `zh-Hant` | 混合 (`mixed`) | 已发布待验(zh-template) | 图变换、源设置 | 手写核心维护 JS |
| 46 | `src/zh/laimanhua` | `new:zh/laimanhua` | 来漫画 | `zh` | 安全 (`safe`) | 上游新增(可接入) | 标准 | 模板升级(qtcms) |
| 47 | `src/zh/longjinman` | `kei.zh.longjinman` | 龙禁漫 | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 多域名 | 转换器升级(v2.1) |
| 48 | `src/zh/manben` | `kei.zh.manben` | 漫本 | `zh` | 安全 (`safe`) | 已发布损坏(详情标题/章节选择器失效) | 解包/动态JS | 手写核心维护 JS |
| 49 | `src/zh/mangabz` | `kei.zh.mangabz` | Mangabz | `zh` | 安全 (`safe`) | 已发布损坏(页表33请求30s超时) | 限流、多域名、懒页图、解包/动态JS、源设置 | 手写核心维护 JS |
| 50 | `src/zh/mangaxiaosi` | `kei.zh.mangaxiaosi` | Manga Xiao Si | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 多域名、:has | 转换器升级(v2.1) |
| 51 | `src/zh/manhuadui` | `kei.zh.manhuadui` | 优酷漫画 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | 限流 | 模板升级(sinmh) |
| 52 | `src/zh/manhuagui` | `kei.zh.manhuagui` | 漫画柜 | `zh` | 混合 (`mixed`) | 已发布可用(实测首图通过) | Cookie、限流、多域名、解包/动态JS、源设置 | 手写核心维护 JS |
| 53 | `src/zh/manhuamanga` | `kei.zh.manhuamanga` | 漫画manga | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | WebView/CF、限流 | 模板升级(mccms) |
| 54 | `src/zh/manhuaren` | `up:3616827811449702173` | 漫画人 | `zh` | 混合 (`mixed`) | 此前需人工(unsupported_crypto_flow) | 登录、源设置 | 手写核心维护 JS |
| 55 | `src/zh/manhuashe` | `kei.zh.manhuashe` | 漫画社 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 多域名 | 转换器升级(v2.1) |
| 56 | `src/zh/manhuawu` | `kei.zh.manhuawu` | 漫画屋 | `zh` | 安全 (`safe`) | 已发布待验(multisrc) | WebView/CF、限流 | 模板升级(mccms) |
| 57 | `src/zh/manmanapp` | `new:zh/manmanapp` | 漫漫漫画 | `zh` | 安全 (`safe`) | 上游新增(可接入) | 登录 | 手写核心维护 JS |
| 58 | `src/zh/manwa` | `kei.zh.manwa` | 漫蛙 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 图变换、源设置 | 手写核心维护 JS |
| 59 | `src/zh/manwamanhua` | `kei.zh.manwamanhua` | 漫蛙漫画 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 限流、多域名、图变换、源设置 | 手写核心维护 JS |
| 60 | `src/zh/manwame` | `kei.zh.manwame` | Manwame | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 限流、:has | 转换器升级(v2.1) |
| 61 | `src/zh/mh1234` | `kei.zh.mh1234` | 漫画1234 | `zh` | 安全 (`safe`) | 已发布待验(zh-template) | :has | 转换器升级(v2.1) |
| 62 | `src/zh/mh160` | `kei.zh.mh160` | 漫画160 | `zh` | 安全 (`safe`) | 已发布待验(zh-template) | 标准 | 模板升级(qtcms) |
| 63 | `src/zh/mhkami` | `kei.zh.mhkami` | 漫神 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 多域名、懒页图 | 手写核心维护 JS |
| 64 | `src/zh/mhkami` | `new:zh/mhkami` | 野蛮漫画 | `zh` | 混合 (`mixed`) | 上游新增(可接入) | 多域名、懒页图 | 手写核心维护 JS |
| 65 | `src/zh/miaoqu` | `kei.zh.miaoqu` | 喵趣漫画 | `zh` | 安全 (`safe`) | 已发布待验(zh-template) | WebView/CF、限流 | 手写核心维护 JS |
| 66 | `src/zh/mikagogo` | `kei.zh.mikagogo` | 米卡插画 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | :has | 转换器升级(v2.1) |
| 67 | `src/zh/mkzhan` | `new:zh/mkzhan` | 漫客栈 | `zh` | 安全 (`safe`) | 上游新增(可接入) | 标准 | 手写核心维护 JS |
| 68 | `src/zh/mojoin` | `new:zh/mojoin` | MOJOIN | `zh` | 混合 (`mixed`) | 上游新增(blocked_image_crypto) | 标准 | 手写核心维护 JS |
| 69 | `src/zh/mycomic` | `kei.zh.mycomic` | MyComic | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 源设置 | 手写核心维护 JS |
| 70 | `src/zh/nnhanman` | `kei.zh.nnhanman` | 鸟鸟韩漫 | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 标准 | 转换器升级(v2.1) |
| 71 | `src/zh/noyacg` | `up:6492346234228542735` | NoyAcg | `zh-Hant` | 混合 (`mixed`) | 此前需人工(custom_interceptor_or_protocol) | Cookie、WebView/CF、登录、多域名、源设置 | 手写核心维护 JS |
| 72 | `src/zh/picacomic` | `up:5768337869316468367` | 哔咔漫画 | `zh` | 18+ (`nsfw`) | 此前需人工(custom_interceptor_or_protocol) | 登录、多域名、源设置 | 手写核心维护 JS |
| 73 | `src/zh/qimanwu` | `kei.zh.qimanwu` | 奇漫屋 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | WebView/CF、限流、:has | 模板升级(mccms) |
| 74 | `src/zh/rehanman` | `kei.zh.rehanman` | Rehanman | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | GraphQL、无最新 | 转换器升级(v2.1) |
| 75 | `src/zh/relamanhua` | `kei.zh.relamanhua` | 熱辣漫畫 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 多域名 | 手写核心维护 JS |
| 76 | `src/zh/renta` | `new:zh/renta` | Renta! | `zh-Hant` | 混合 (`mixed`) | 上游新增(可接入) | WebView/CF、登录、源设置 | 手写核心维护 JS |
| 77 | `src/zh/roumanwu` | `kei.zh.roumanwu` | 肉漫屋 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | 图变换 | 手写核心维护 JS |
| 78 | `src/zh/rumanhua` | `kei.zh.rumanhua` | 如漫画 | `zh` | 安全 (`safe`) | 已发布待验(multisrc) | 解包/动态JS | 模板升级(mmlook) |
| 79 | `src/zh/rumanhuaunoriginal` | `kei.zh.rumanhuaunoriginal` | 如漫画 (unoriginal) | `zh` | 安全 (`safe`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 80 | `src/zh/sixmh` | `kei.zh.sixmh` | 六漫画 | `zh` | 混合 (`mixed`) | 已发布待验(multisrc) | WebView/CF、限流 | 模板升级(mccms) |
| 81 | `src/zh/tencentcomics` | `up:6353436350537369479` | 腾讯动漫 | `zh-Hans` | 混合 (`mixed`) | 此前被阻断(blocked_dynamic_js) | 解包/动态JS | 手写核心维护 JS |
| 82 | `src/zh/terrahistoricus` | `kei.zh.terrahistoricus` | 泰拉记事社 | `zh` | 安全 (`safe`) | 已发布可用(实测通过,需懒解析) | 懒页图 | 手写核心维护 JS |
| 83 | `src/zh/tibiucomics` | `kei.zh.tibiucomics` | TIBIU漫画 | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、限流 | 模板升级(mccms) |
| 84 | `src/zh/tongli` | `kei.zh.tongli` | 東立 | `zh` | 混合 (`mixed`) | 已发布异常(页表400 JSON) | 登录、源设置 | 手写核心维护 JS |
| 85 | `src/zh/toptoon` | `kei.zh.toptoon` | TOPTOON頂通 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 86 | `src/zh/utifa` | `kei.zh.utifa` | Utifa | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 标准 | 转换器升级(v2.1) |
| 87 | `src/zh/vomic` | `up:5428862423208834108` | vomic | `zh` | 安全 (`safe`) | 此前需人工(custom_interceptor_or_protocol) | 登录、源设置 | 手写核心维护 JS |
| 88 | `src/zh/wmanhua` | `new:zh/wmanhua` | W漫画 | `zh` | 混合 (`mixed`) | 上游新增(可接入) | 标准 | 转换器升级(v2.1) |
| 89 | `src/zh/wnacg` | `kei.zh.wnacg` | 紳士漫畫 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | WebView/CF、限流、多域名、源设置 | 手写核心维护 JS |
| 90 | `src/zh/woaimanhua` | `kei.zh.woaimanhua` | 我爱漫画 | `zh` | 安全 (`safe`) | 已发布待验(transpiled) | :has | 转换器升级(v2.1) |
| 91 | `src/zh/xipimanhua` | `kei.zh.xipimanhua` | 嬉皮漫畫 | `zh` | 混合 (`mixed`) | 已发布待验(zh-template) | 限流、多域名、源设置 | 手写核心维护 JS |
| 92 | `src/zh/xsnvshen` | `kei.zh.xsnvshen` | 秀色女神 | `zh` | 18+ (`nsfw`) | 已发布待验(zh-template) | :has | 转换器升级(v2.1) |
| 93 | `src/zh/yibenmanhua` | `new:zh/yibenmanhua` | 一本漫画 | `zh` | 18+ (`nsfw`) | 上游新增(可接入) | 标准 | 转换器升级(v2.1) |
| 94 | `src/zh/yiqiqimanhua` | `kei.zh.yiqiqimanhua` | 177漫畫 | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 无最新 | 转换器升级(v2.1) |
| 95 | `src/zh/zaimanhua` | `kei.zh.zaimanhua` | 再漫画 | `zh` | 安全 (`safe`) | 已发布可用(实测首图通过) | 登录、限流、图变换、源设置 | 手写核心维护 JS |
| 96 | `src/zh/zerobyw` | `kei.zh.zerobyw` | zero搬运网 | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 多域名、无最新 | 手写核心维护 JS |
| 97 | `src/all/ahrigallery` | `kei.zh.ahrigallery.1372423715108515770` | Ahri Gallery | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 标准 | 转换器升级(v2.1) |
| 98 | `src/all/akuma` | `up:7558912456429140642` | Akuma | `zh` | 18+ (`nsfw`) | 此前被阻断(blocked_antibot_pow) | Cookie、WebView/CF、限流、源设置、无最新 | 转换器升级(v2.1) |
| 99 | `src/all/asmhentai` | `kei.zh.asmhentai.2819783147032745073` | AsmHentai | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、懒页图、:has、源设置 | 模板升级(galleryadults) |
| 100 | `src/all/bomtoon` | `new:all/bomtoon` | Bomtoon | `zh` | 18+ (`nsfw`) | 上游新增(native_bitmap_descramble) | WebView/CF、登录、限流、图变换、源设置 | 手写核心维护 JS |
| 101 | `src/all/cinblue` | `kei.zh.cinblue.7995694354716275847` | Cin.blue | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 标准 | 转换器升级(v2.1) |
| 102 | `src/all/cloudinsect` | `up:2427108159055219287` | CloudInsect | `zh` | 安全 (`safe`) | 此前被阻断(native_bitmap_descramble) | 图变换、无最新 | 特殊渲染(手写降级纯图/说明) |
| 103 | `src/all/cloudinsect` | `up:7128684306696478048` | CloudInsect | `zh-Hant` | 安全 (`safe`) | 此前被阻断(native_bitmap_descramble) | 图变换、无最新 | 特殊渲染(手写降级纯图/说明) |
| 104 | `src/all/coda` | `new:all/coda` | CODA | `zh` | 安全 (`safe`) | 上游新增(可接入) | 无最新 | 转换器升级(v2.1) |
| 105 | `src/all/comicfury` | `kei.zh.comicfury.6187036261988654925` | Comic Fury | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 登录、:has、源设置 | 转换器升级(v2.1) |
| 106 | `src/all/comicomoe` | `kei.zh-hans.comicomoe.3362126562887981589` | Comico.moe | `zh-Hans` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流、图变换、源设置 | 手写核心维护 JS |
| 107 | `src/all/comicomoe` | `kei.zh-hant.comicomoe.4802499564814580209` | Comico.moe | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流、图变换、源设置 | 手写核心维护 JS |
| 108 | `src/all/digimonweb` | `kei.zh.digimonweb.3133590428988410706` | Digimon Web | `zh` | 安全 (`safe`) | 已发布待验(transpiled) | :has、无最新 | 转换器升级(v2.1) |
| 109 | `src/all/dlsite` | `up:4143192473289983105` | DLsite | `zh-Hans` | 18+ (`nsfw`) | 此前被阻断(native_bitmap_descramble) | Cookie、WebView/CF、限流、懒页图、图变换 | DRM/商业受限(仅试阅或内置浏览器) |
| 110 | `src/all/dlsite` | `up:5622609959542190251` | DLsite | `zh-Hant` | 18+ (`nsfw`) | 此前被阻断(native_bitmap_descramble) | Cookie、WebView/CF、限流、懒页图、图变换 | DRM/商业受限(仅试阅或内置浏览器) |
| 111 | `src/all/dragonballmultiverse` | `up:4903395296014438593` | Dragon Ball Multiverse | `zh` | 安全 (`safe`) | 此前被阻断(native_bitmap_descramble) | 懒页图、图变换、无最新 | 特殊渲染(手写降级纯图/说明) |
| 112 | `src/all/galleryepic` | `up:4370512651306488776` | Gallery Epic | `zh` | 18+ (`nsfw`) | 此前被阻断(blocked_bitmap_drm) | 图变换 | DRM/商业受限(仅试阅或内置浏览器) |
| 113 | `src/all/globalcomix` | `kei.zh-hans.globalcomix.7151191693036508367` | GlobalComix | `zh-Hans` | 混合 (`mixed`) | 已发布待验(transpiled) | Cookie、限流、源设置 | 手写核心维护 JS |
| 114 | `src/all/hentai3` | `kei.zh.hentai3.6260479722543828095` | 3Hentai | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | WebView/CF、源设置 | 转换器升级(v2.1) |
| 115 | `src/all/hentaifox` | `kei.zh.hentaifox.3252050349835097844` | HentaiFox | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、懒页图、源设置 | 模板升级(galleryadults) |
| 116 | `src/all/hentaihand` | `kei.zh.hentaihand.866133291730804205` | HentaiHand | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | 登录、源设置 | 模板升级(hentaihand) |
| 117 | `src/all/luscious` | `up:5200417794129414472` | Luscious | `zh` | 18+ (`nsfw`) | 此前被阻断(native_bitmap_descramble) | WebView/CF、限流、多域名、GraphQL、图变换、源设置 | 特殊渲染(手写降级纯图/说明) |
| 118 | `src/all/mangaball` | `kei.zh.mangaball.1555837267200004397` | Manga Ball | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 多域名、源设置 | 转换器升级(v2.1) |
| 119 | `src/all/mangadex` | `kei.zh-hans.mangadex.5148895169070562838` | MangaDex | `zh-Hans` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流、源设置 | 手写核心维护 JS |
| 120 | `src/all/mangadex` | `kei.zh-hant.mangadex.1493666528525752601` | MangaDex | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流、源设置 | 手写核心维护 JS |
| 121 | `src/all/mangadotnet` | `kei.zh.mangadotnet.4593442970144109426` | MangaDot | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | Cookie、WebView/CF、多域名、源设置 | 转换器升级(v2.1) |
| 122 | `src/all/mangadotnet` | `kei.zh-hant.mangadotnet.2076066796458496830` | MangaDot | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | Cookie、WebView/CF、多域名、源设置 | 转换器升级(v2.1) |
| 123 | `src/all/mangadotnet` | `kei.zh-tw.mangadotnet.7865090004429530491` | MangaDot | `zh-tw` | 混合 (`mixed`) | 已发布待验(transpiled) | Cookie、WebView/CF、多域名、源设置 | 转换器升级(v2.1) |
| 124 | `src/all/mangalotus` | `kei.zh.mangalotus.2267928987067042626` | Manga Lotus (unoriginal) | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | :has、无最新 | 转换器升级(v2.1) |
| 125 | `src/all/mangamillion` | `up:5892305961700928875` | Manga Million | `zh-TW` | 安全 (`safe`) | 此前被阻断(blocked_image_crypto) | 图变换 | 手写核心维护 JS |
| 126 | `src/all/mangamillion` | `up:1593100200301948195` | Manga Million | `zh-CN` | 安全 (`safe`) | 此前被阻断(blocked_image_crypto) | 图变换 | 手写核心维护 JS |
| 127 | `src/all/mangamillion` | `up:4931345632004567033` | Manga Million | `zh-HK` | 安全 (`safe`) | 此前被阻断(blocked_image_crypto) | 图变换 | 手写核心维护 JS |
| 128 | `src/all/mangatoon` | `kei.zh.mangatoon.5676233752760414531` | MangaToon (Limited) | `zh` | 安全 (`safe`) | 已发布待验(transpiled) | 限流、:has | 转换器升级(v2.1) |
| 129 | `src/all/myreadingmanga` | `kei.zh.myreadingmanga.8339625080404115366` | MyReadingManga | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | WebView/CF | 转换器升级(v2.1) |
| 130 | `src/all/namicomi` | `up:1163192659786040070` | NamiComi | `zh-Hans` | 安全 (`safe`) | 此前被阻断(blocked_webview) | WebView/CF、登录、限流、源设置 | 手写核心维护 JS |
| 131 | `src/all/namicomi` | `up:7859611418350123856` | NamiComi | `zh-Hant` | 安全 (`safe`) | 此前被阻断(blocked_webview) | WebView/CF、登录、限流、源设置 | 手写核心维护 JS |
| 132 | `src/all/nhentaicom` | `kei.zh.nhentaicom.8504927104562262528` | nHentai.com (unoriginal) | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | 登录、源设置 | 模板升级(hentaihand) |
| 133 | `src/all/nhentaito` | `kei.zh.nhentaito.79691962210322609` | NHentai.to | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、懒页图、源设置 | 模板升级(galleryadults) |
| 134 | `src/all/nhentaiwebsite` | `kei.zh.nhentaiwebsite.3013250050770943786` | NHentai.website | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、多域名、懒页图、源设置、无最新 | 模板升级(galleryadults) |
| 135 | `src/all/nhentaixxx` | `kei.zh.nhentaixxx.560822675588930101` | NHentai.xxx | `zh` | 18+ (`nsfw`) | 已发布待验(multisrc) | WebView/CF、懒页图、源设置 | 模板升级(galleryadults) |
| 136 | `src/all/pandachaika` | `up:7139811400769884559` | PandaChaika | `zh` | 18+ (`nsfw`) | 此前需人工(custom_interceptor_or_protocol) | 标准 | 转换器升级(v2.1) |
| 137 | `src/all/pixiv` | `up:6934645150441404855` | Pixiv | `zh` | 混合 (`mixed`) | 此前需人工(unresolved_search_request) | WebView/CF、Nuxt/Next、源设置 | 手写核心维护 JS |
| 138 | `src/all/pixiv` | `up:7732030561788182970` | Pixiv | `zh-tw` | 混合 (`mixed`) | 此前需人工(unresolved_search_request) | WebView/CF、Nuxt/Next、源设置 | 手写核心维护 JS |
| 139 | `src/all/pornpics` | `kei.zh.pornpics.7079014519404224786` | PornPics | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 源设置 | 转换器升级(v2.1) |
| 140 | `src/all/saymanhwa` | `kei.zh-hans.saymanhwa.6326978194357900073` | SayManhwa | `zh-Hans` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流 | 转换器升级(v2.1) |
| 141 | `src/all/saymanhwa` | `kei.zh-hans.saymanhwa.6142980169750450846` | Say Comics | `zh-Hans` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流 | 转换器升级(v2.1) |
| 142 | `src/all/saymanhwa` | `kei.zh-hant.saymanhwa.9161706686520081002` | SayManhwa | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流 | 转换器升级(v2.1) |
| 143 | `src/all/saymanhwa` | `kei.zh-hant.saymanhwa.2965005857105803235` | Say Comics | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | 限流 | 转换器升级(v2.1) |
| 144 | `src/all/simplyhentai` | `kei.zh.simplyhentai.6411097384584116028` | Simply Hentai | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 源设置 | 转换器升级(v2.1) |
| 145 | `src/all/swarm` | `kei.zh.swarm.4054994833878525767` | Swarm | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | 源设置 | 转换器升级(v2.1) |
| 146 | `src/all/toomics` | `kei.zh-hans.toomics.2191753978421234924` | Toomics | `zh-Hans` | 18+ (`nsfw`) | 已发布待验(transpiled) | 限流、:has、源设置 | 手写核心维护 JS |
| 147 | `src/all/toomics` | `kei.zh-hant.toomics.371640888113435809` | Toomics | `zh-Hant` | 18+ (`nsfw`) | 已发布待验(transpiled) | 限流、:has、源设置 | 手写核心维护 JS |
| 148 | `src/all/toonlook` | `up:5303680762449162883` | ToonLook | `zh` | 18+ (`nsfw`) | 此前被阻断(blocked_bitmap_drm) | 图变换 | 手写核心维护 JS |
| 149 | `src/all/toonspace` | `kei.zh.toonspace.8326536148744976349` | ToonSpace | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | 标准 | 转换器升级(v2.1) |
| 150 | `src/all/webtoons` | `kei.zh-hant.webtoons.2959982438613576472` | Webtoons.com | `zh-Hant` | 安全 (`safe`) | 已发布待验(transpiled) | 限流、源设置 | 手写核心维护 JS |
| 151 | `src/all/xcomic` | `kei.zh.xcomic.2745995474917358674` | XCOMIC | `zh` | 混合 (`mixed`) | 已发布待验(transpiled) | WebView/CF、登录、多域名、源设置 | 转换器升级(v2.1) |
| 152 | `src/all/xcomic` | `kei.zh-hant.xcomic.7613068814739763778` | XCOMIC | `zh-Hant` | 混合 (`mixed`) | 已发布待验(transpiled) | WebView/CF、登录、多域名、源设置 | 转换器升级(v2.1) |
| 153 | `src/all/xkcd` | `up:8162821425156695837` | xkcd | `zh` | 安全 (`safe`) | 此前需人工(custom_interceptor_or_protocol) | WebView/CF、源设置、无最新 | 特殊渲染(手写降级纯图/说明) |
| 154 | `src/all/yaoimangaonline` | `kei.zh.yaoimangaonline.5333366346732866061` | Yaoi Manga Online | `zh` | 18+ (`nsfw`) | 已发布待验(transpiled) | WebView/CF、:has、无最新 | 转换器升级(v2.1) |
| 155 | `src/all/yaoime` | `up:5795748004620209296` | Yaoi.me | `zh` | 18+ (`nsfw`) | 此前被阻断(blocked_signed_reader) | :has、源设置 | 手写核心维护 JS |
| 156 | `src/all/yellownote` | `kei.zh-hans.yellownote.170542391855030753` | 小黄书 | `zh-Hans` | 18+ (`nsfw`) | 已发布待验(transpiled) | WebView/CF、:has、源设置 | 转换器升级(v2.1) |
| 157 | `src/all/yellownote` | `kei.zh-hant.yellownote.4899554363948814001` | 小黄书 | `zh-Hant` | 18+ (`nsfw`) | 已发布待验(transpiled) | WebView/CF、:has、源设置 | 转换器升级(v2.1) |

### 1.4 `niancapy/cadence-extensions` 仓库现状与去非中文源重构方案

**现状核查（`4f73c852d3f8`）**：
- `index.v2.json`（948 KB）：包含 **1,276 项**扩展 = **1,243 个漫画源**（涵盖 100+ 语种，其中 **1,131 个为非中文漫画源**，仅 112 个为中文漫画源）+ **33 个中文影视源**（`lang: "zh"`，其中 1 项 `nsfw: true`）；
- `video-index.v2.json`（18.6 KB）：纯视频子索引，完整收录全部 **33 个中文影视源**（注意其 `repo.name` 当前复用旧值 `Cadence Keiyoushi Converted Repo`，客户端已在 [default_extension_repos.dart](../../client/lib/core/plugin/default_extension_repos.dart) 做显示名消歧，本次重构可同步修正仓库 `repo.name` 为规范中文名）；
- `plugins/`：1,276 个独立 JS 脚本文件（`kei.<lang>.*.js` + `vod.zh.*.js`）；
- `conversion-report.json` / `conversion-report.md` / `README.md`：记录 1,743 包 / 2,844 源的全语言转换诊断。

**彻底清除非中文漫画源 + 完整保留 33 中文影视源的重构方案**：
1. **目录与源码分层（主仓维护，独立扩展仓发布）**：
   - Cadence 主仓保留两套协同引擎，**严禁把第三方站点生成产物混入 Cadence 主仓 Git**：
     - [tools/keiyoushi-converter/](../../tools/keiyoushi-converter/cli.mjs)：升级支持 `--langs zh,zh-Hans,zh-Hant,zh-TW,zh-HK,zh-CN,zh-tw` 全量中文过滤与 `build.gradle.kts` 变量循环解析，负责生成中长尾 80 个模板/声明式中文源；
     - `tools/zh-manga-sources/`（新增）：手写高质量核心中文漫画源工程目录，包含 `sources/<slug>.js`（68 个核心中文源 + 5 个降级特殊源 + 4 个 DRM 合规提示源）、`fixtures/<slug>.json`（脱敏 HTML/JSON 离线单测夹具）、`build.mjs`（合并打包器）与 `verify-live.mjs`（真实宿主验收协调器）；
     - [tools/vod-converter/](../../tools/vod-converter/README.md)：**原样保留**，`build.mjs` 从现有 `cadence-extensions/video-index.v2.json` 及 `plugins/vod.zh.*.js` 100% 无损继承全部 **33 个中文影视源**（校验 SHA-256 与清单零变化）。
2. **构建与覆盖优先级（单一真源发布到 `niancapy/cadence-extensions`）**：
   - 第 1 步：`keiyoushi-converter` 仅针对 `zh*` 语种输出至临时目录，**彻底不再生成任何非中文漫画源**；
   - 第 2 步：`tools/zh-manga-sources/build.mjs` 加载手写核心源，按 `manifest.id` **覆盖**转换器同名产物（同时保持既有 `kei.zh.*` ID 100% 稳定，老用户已收藏漫画与房间书签零失效！）；
   - 第 3 步：合并保留全部 33 个中文影视源，同步生成：
     - `index.v2.json`（预计 **~185–190 项** = ~153–157 中文漫画源 + 33 中文影视源，索引体量从 948 KB 瘦身至 **~145 KB**、gzip 后 `< 25 KB`，彻底移除全部 1,131 个非中文漫画脚本）；
     - `video-index.v2.json`（完整保留 33 项中文影视源，零改动兼容老用户）；
     - `verification-report.json` / `verification-report.md`（按真实宿主验收分级写入各源的 `verified: { at, stage, region }` 元数据）；
   - 第 4 步：执行 `keiyoushi-converter --verify-only` + `vod-converter --verify-only` 双重 Schema、SHA-256 与 QuickJS 装载门禁，清零历史残留的非中文 `plugins/kei.<non-zh>.*.js` 文件。

---

## 二、Cadence 客户端路线 B 宿主底座架构（Spec v2.1 / v2.2 零盲区、CI 安全）

本架构 100% 遵守 [架构不变量](../architecture/invariants.md) 与 [Extension Spec v2](../architecture/subsystems/extension-spec-v2.md) 六条红线：**`schemaVersion` 保持 `2`（仅新增可选向后兼容字段）、Go 服务端 `protocol.v1.json` 零修改、v1/v2 老脚本与 `guoapp` 小果影视源零破坏**。

```mermaid
flowchart TD
    UI["Apple HIG UI<br/>图源设置页 / 挑战横幅 / 已验证徽标 / 阅读器"] --> HUB["PluginHubController & LocalComicController"]
    HUB --> REPO["PluginRepositoryService<br/>授权代次 / 懒安装 / 源设置 / 会话管理"]
    REPO --> WV["SiteWebViewBridge<br/>MethodChannel cadence/site_webview<br/>Android WebView · Win WebView2 · macOS WKWebView"]
    REPO --> RT["JsPluginRuntime (QuickJS 64MiB)<br/>cadence.http / html / crypto / prefs / error / resolvePageUrl"]
    REPO --> PRE["ComicImagePreloader<br/>按页懒解析 + 3 级缓存 + imageTransform"]
    RT --> NET["统一受控网络层 (PluginHttp + PluginCookieJar + PluginHostRateLimiter)<br/>按 (repoUrl, pluginId) 隔离 · 统一浏览器 UA/Accept · 跨源去私有头"]
    PRE --> NET
    WV -. "用户手动过盾/登录后回流目标域 Cookie + UA" .-> NET
```

### 2.1 统一网络层、持久化 `CookieJar` 与按主机令牌桶限流

1. **按 `(repoUrl, pluginId)` 隔离的持久化 RFC 6265 `PluginCookieJar`**（新增 `client/lib/core/plugin/plugin_cookie_jar.dart`）：
   - **存储与隔离**：复用现有 `SharedPreferencesAsync`（零新增数据库依赖），按 `plugin.cookies:<sha256([repoUrl, pluginId])>` 分区存储 JSON 序列化 Cookie 表；不同仓库、不同插件间严格隔离，杜绝跨源会话串读；
   - **RFC 6265 精确匹配**：实现完整的 `domain`（精确匹配与尾域 `.example.com` 后缀匹配，拒绝公共后缀误匹配）、`path` 前缀边界匹配、`secure`（仅 HTTPS 发送）、`httpOnly`（仅宿主网络层发送，**严禁暴露给 QuickJS 任意读取非授权域 Cookie**）、`expires` / `max-age` 过期清理与单分区上限保护（每源最多 128 条、总字节 ≤ 64 KiB，超限按 LRU 淘汰）；
   - **生命周期与安全清理**：
     - 暴露 `clearSiteCookies(repoUrl, pluginId, {Iterable<String>? domains})`（供设置页「清除站点 Cookie」与 WebView 面板调用）；
     - 卸载、退订或 `showNsfw: true -> false` 关闭成人模式时，立即同步清理对应成人源分区 Cookie 并递增 `registrationGeneration`。
2. **元数据、封面、阅读页图与预取器全链路统一 HTTP 策略**（升级 [plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)）：
   - **彻底消除 `Dart/3.14 (dart:io)`**：`pluginRequest`、`pluginImageBytes` 与封面 `PluginNetworkImage` 共用同一默认请求头装配函数：
     - 默认现代桌面浏览器 `User-Agent`（若该源在 WebView 验证后回流了真实 `userAgent` 或在源偏好中设置了自定义 UA，优先使用同源绑定 UA）；
     - 统一补充标准 `Accept`（文档/API 默认 `text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8` 或 XHR `*/*`；图片通道默认 `image/avif,image/webp,image/apng,image/*,*/*;q=0.8`）与 `Accept-Language: zh-CN,zh;q=0.9,en;q=0.8`；
   - **共享 CookieJar 与严格跨源边界**：
     - 所有同源及显式授权子域请求自动读写当前 `(repoUrl, pluginId)` 的 `PluginCookieJar`；
     - **严守红线 6（跨源重定向剥离）**：手动 5 跳重定向中一旦 `nextUri.origin != currentUri.origin`，依然强制剥离 `Cookie`、`Authorization`、`Referer`、`X-Api-Key`、`X-Auth-Token` 及带鉴权语义的头，且重定向落地页写回 `Set-Cookie` 时严格绑定 `current.host`；图片链遇到 `Set-Cookie` 或 `Cache-Control: private/no-store` 继续触发 `onUncacheable()` 禁止写盘；
   - **受控图片 POST 扩展**：为覆盖 `hikarinagi` 等密文 POST 取图源，`ComicPage` / `pluginImageBytes` 支持可选 `requestMethod: "POST"` + `requestBody`（上限 16 KiB，同样严禁落盘与跨源转发）。
3. **按主机令牌桶限流（`PluginHostRateLimiter`）**（新增 `client/lib/core/plugin/plugin_rate_limiter.dart`）：
   - 按 `(sourceScope, host)` 维护令牌桶（默认保守兜底策略 + 支持清单 `manifest.rateLimit` 或 JS `cadence.http.setRateLimit({host, permits, periodMs})` 声明，例如 `jinmantiantang` 3 次/2 秒、`bilibilimanga` 2 次/秒、`manhuagui` 主站与图站分轨）；
   - 等待令牌期间全程响应 `CancelToken`，切页/取消/撤权毫秒级唤醒中止，不阻塞线程池；
   - 响应返回 `429` / `503` 且带标准 `Retry-After`（秒数或 HTTP-date）时自动更新该主机冷却截止时间（上限夹紧 60 秒）并上报结构化错误 `PluginFailure.rateLimited`。

---

### 2.2 跨平台内嵌 WebView 交互验证 / 登录与 Cookie 回流（重点技术选型）

#### 方案对比与最终选型

| 评估维度 | 方案 A：`webview_flutter` + `webview_windows` | 方案 B：`flutter_inappwebview` 6.x | **方案 C（最终推荐）：自研极薄原生 `MethodChannel('cadence/site_webview')`** |
| --- | --- | --- | --- |
| **Android + Windows 覆盖** | `webview_flutter` 不支持 Windows；需拼装两个异构插件 | 支持四端，但依赖链极重 | **原生覆盖 Android + Windows + macOS（iOS 同构接口预留）** |
| **CI 编译稳定性（`flutter build apk/windows --release`）** | 中低：`webview_windows` 在 Flutter 3.40+/3.50+ 频繁出现纹理/C++20/NuGet 断链 | 中低：强耦合 Flutter Engine 内部接口，参考项目 Venera 都被迫自己 fork 维护 | **极高**：Dart 零新增 `pub.dev` 依赖；Android/macOS 零新增原生依赖；Windows 仅固定版本 SHA-256 校验静态链接微软官方 `WebView2LoaderStatic.lib` |
| **`HttpOnly` Cookie 导出（如 `cf_clearance`、登录态）** | `webview_flutter` 无法直接枚举 `HttpOnly` Cookie；`webview_windows` 缺稳定原生 CookieManager 封装 | 支持，但各端行为不一致 | **100% 原生完整读取**：Android `CookieManager.getCookie(url)`、Windows `ICoreWebView2CookieManager::GetCookies`、macOS `WKHTTPCookieStore.getAllCookies` |
| **Cloudflare Turnstile / 登录交互体验** | `webview_windows` 纹理渲染易丢焦点、中文 IME 与弹窗异常 | 需调优混合合成 | **原生顶层窗口/Activity 满血渲染**：鼠标、触摸、Turnstile、IME、OAuth 弹窗与原生浏览器一致 |
| **APK / 安装包体积与维护成本** | 增加 2 套第三方插件维护负担 | APK 显著膨胀 + 几十个原生类 | **增量极小**（Android ~200 行 Kotlin、Windows ~320 行 C++、macOS ~160 行 Swift），与现有 `cadence/window_chrome`、`cadence/external_url` 风格 100% 统一 |

**最终选型结论**：**采用方案 C（自研原生 `MethodChannel('cadence/site_webview')`）**，Dart 侧零新增第三方依赖（`client/pubspec.yaml` 保持零变动）。

#### 各端原生实现与 CI 100% 可编译保障

1. **Dart 统一抽象层（`client/lib/core/platform/site_webview_bridge.dart`）**：
   - `openSiteSession(SiteWebViewRequest)`：传入 `url`（严格 `https://` 且复用三端一致的非法字符/控制字符/BOM 校验，对齐 [LESSONS.md](../../LESSONS.md)）、`title`、`userAgent`、`initialHeaders`、`targetDomains`、`partitionKey`、`initialCookies`；返回 `SiteWebViewResult(status: completed | cancelled | unavailable | error, cookies: List<SiteCookieRecord>, userAgent: String?)`；
   - `clearSiteWebViewCookies({required List<String> domains, required String partitionKey})`；
   - 支持测试注入 `SiteWebViewDelegate`，确保 Ubuntu `flutter test --no-pub` 零原生依赖全覆盖。
2. **Android 端（[MainActivity.kt](../../client/android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt) + 新增 `SiteWebViewActivity.kt`）**：
   - 使用系统内置 `android.webkit.WebView` + `android.webkit.CookieManager`，**零新增 Gradle 依赖**，`flutter build apk --release` 在 GitHub Actions `ubuntu-latest` + JDK 21 100% 稳定编译；
   - 独立 `SiteWebViewActivity` 顶部原生工具栏提供：标题与当前域名、刷新、清除本域 Cookie、「完成并返回」主按钮；严格限制只导航 `http(s)://`（拦截 `intent://`/`file://`/`javascript:` 提权风险）；
   - 点击「完成并返回」后调用 `CookieManager.getInstance().flush()` 并遍历 `targetDomains` 读取 `getCookie(origin)` + 同步回传 `webView.settings.userAgentString`。
3. **Windows 端（[flutter_window.cpp](../../client/windows/runner/flutter_window.cpp) + [CMakeLists.txt](../../client/windows/runner/CMakeLists.txt) + 新增 `site_webview_window.h/.cpp`）**：
   - 在 `client/windows/CMakeLists.txt` 中通过固定版本号 + **SHA-256 强校验**的 `file(DOWNLOAD ...)` 拉取微软官方 `Microsoft.Web.WebView2` NuGet 包至 `CMAKE_BINARY_DIR`（支持环境变量 `CADENCE_WEBVIEW2_SDK_DIR` 指向离线缓存），静态链接 `WebView2LoaderStatic.lib`（不额外分发 `WebView2Loader.dll`）；
   - 打开原生 Win32 拥有窗口（带顶部简洁栏：刷新 / 清 Cookie / 完成验证），按 `partitionKey` 创建隔离目录 `%LOCALAPPDATA%\Cadence\WebView2\<hash>`（遵守微软独立用户数据目录规范，互不污染）；
   - 用户关闭或点「完成验证」时，通过 `ICoreWebView2CookieManager::GetCookies` 同步读取目标域全部 Cookie（含 `HttpOnly`、`Secure`、`SameSite`、`Expires`）与真实 `User-Agent` 回流 Dart；若目标机器未安装 Edge WebView2 Runtime，优雅返回 `unavailable` 并自动降级引导系统浏览器。
4. **macOS / iOS 端（[MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift) + 新增 `SiteWebViewPanel.swift`）**：
   - 零外部依赖复用 Apple `WebKit`（`WKWebView` + `WKHTTPCookieStore`），实现完全一致的 `cadence/site_webview` 协议；不支持平台（Linux/无头测试）返回 `unavailable`。

#### 挑战识别与交互回流状态机

1. **精准识别**：`plugin_http.dart` 检测响应头 `cf-mitigated: challenge`、`x-gatekeeper-challenge: required`、`x-amzn-waf-action: challenge`，或 `403/503` HTML 命中挑战特征（如 `Just a moment...` / `cf-turnstile`），立刻归类为 `PluginFailure.challengeRequired`；检测到 `401` 或脚本显式抛出 `cadence.error('loginRequired', ...)` 归类为 `PluginFailure.loginRequired`；
2. **立即暂停重试**：阅读器预取器与列表加载器遇到 `challengeRequired` / `loginRequired` / `lockedChapter` 时**立刻停止自动重试**（绝不对 403/401 做无意义重试循环）；
3. **Apple HIG 引导交互**：在单源浏览页、漫画详情页、阅读器错误态统一呈现 `SiteChallengeBanner` / 弹窗，提供「在内置浏览器中打开（过盾/登录）」「清除站点 Cookie」「打开源设置」三项清晰操作；
4. **Cookie 回流与自动续试**：用户完成验证/登录并关闭内置浏览器后，宿主仅将命中该源 `baseUrl` / `mirrors` / 声明关联域的 Cookie 写入该 `(repoUrl, pluginId)` 的 `PluginCookieJar`（同时记录匹配的 UA），随后自动重试当前失败请求；若用户在任意时刻取消、退订或关闭 `showNsfw`，立即丢弃结果并拒绝写盘。

---

### 2.3 协议 v2.1：按页懒解析 + CSS4 补全 + 加密与反混淆 + 精细错误分级

#### 1. 按页懒解析 `resolvePageUrl`（彻底根治 30s 超时与短效签名过期）

- **向后兼容协议设计**：
  - `getChapterPages(comicId, chapterId)` 继续返回 `{ pages: PageDescriptor[] }`；
  - 既有静态页格式 `{ index, url, httpHeaders?, imageTransform?, width?, height? }` **100% 保持不变**；
  - 新增**懒解析页格式**：当某页尚未获取最终图片 URL 时，可返回：
    ```json
    {
      "index": 0,
      "lazy": true,
      "pageToken": "k1:L20xMjM0NS9jaGFwdGVyL3Ax",
      "httpHeaders": { "Referer": "https://www.mangabz.com/m12345/" }
    }
    ```
    （`url` 可省略或为空；`pageToken` 长度 ≤ 2048 且禁控制字符，仅驻本机内存，**绝不进入 `LOAD_MEDIA`、历史或书签**）；
  - 声明懒解析能力的插件导出可选异步方法 `resolvePageUrl(comicId, chapterId, pageToken)`（在 `manifest.capabilities` 中可选声明 `"lazyPages"`），返回单个已解析页对象 `{ url, httpHeaders?, imageTransform?, requestMethod?, requestBody? }`，宿主复用 `pluginHttpUri` 与 `PluginImageTransform.fromJson` 强校验；
- **客户端阅读管线接入**（[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart)、[local_comic_controller.dart](../../client/lib/core/comic/local_comic_controller.dart)、[comic_library.dart](../../client/lib/features/comic/comic_library.dart)）：
  - `ComicPage` 与 `ComicPageSource` 新增 `bool isLazy` 与 `String? pageToken`；
  - `ComicImagePreloader._decode` 在下载前若 `page.isLazy && resolvedUrl == null`，按需调用注入的 `resolvePage(page, token)`（并发上限 `2`，严格仅解析可见页与前瞻窗口页，翻出窗口立即 `CancelToken.cancel()`）；
  - 单页重试（`retry(page)`）或遇到 403/410 过期签名时，若 `page.isLazy`，自动清除内存中已解析的旧 URL 并重调 `resolvePage`，一并根治 `mangabz` 30 秒超时与 `terrahistoricus` / `bilibilimanga` 短效图片签名过期！

#### 2. `PluginHtml` CSS4 选择器补全（[plugin_html.dart](../../client/lib/core/plugin/plugin_html.dart)）

复用现有 `package:html`（零新增依赖），在 `_select` 标记器中扩展支持：
- `:has(<relative-selector-list>)`（支持直接子代 `> strong:contains(...)`、后代 `img`、嵌套属性与 Jsoup 伪类组合，覆盖全部 20 个上游 `:has()` 包）；
- `:not(<complex-selector-list>)`（支持 `:not(:has(img))` 与 `img:not(a img)` 等复合/复杂否定，覆盖 `bakamh`、`myreadingmanga`）；
- `:first-of-type`、`:last-of-type`、`:nth-of-type(An+B)`、`:nth-last-of-type(An+B)`（复用既有严格 `_nth` 解析器，覆盖 `acgn` 的 `.gameshows dd:last-of-type`）。
- 防护约束：嵌套 `:has` / `:not` 递归深度上限 `4`，拒绝畸形括号或非法参数抛出 `FormatException`，保证无 ReDoS 与无栈溢出。

#### 3. 加密与图像变换原语补全（[plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart) + [plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart)）

| 模块 | 新增原语 | 覆盖的真实中文源 | 安全与合规边界 |
| --- | --- | --- | --- |
| `cadence.crypto` | `sha512(text)`、`hmacSha512(key, text)` | `mojoin`、`creativecomic` | 复用既有 `package:crypto`，零新增依赖 |
| `cadence.crypto` | `rsaEncrypt({publicKeyBase64, padding: "pkcs1" \| "oaep-sha256", plaintext, inputEncoding?, outputEncoding?})` | `manhuaren`（匿名设备注册） | 纯 Dart `BigInt.modPow` 实现（零新增依赖），仅限公钥加密，密钥上限 4096 bit |
| `imageTransform` | `shuffledStrips`（`{ stripHeight, prng: "mulberry32", seed, skipGif? }`） | `toonlook` | 按固定条高自动计算完整条数与尾部余数条，受 16 MiB 与像素上限约束 |
| `imageTransform` | `stripMap` 新增可选 `outputWidth` / `outputHeight` | `bomtoon`（`balcony` 去底部填充） | 严格校验 `1 <= outputWidth <= 8192`、`1 <= outputHeight <= 32768` |
| `imageTransform` | `aesDecrypt` 新增可选 `maxBytes`（仅解密前 `maxBytes` 头部，其余字节原样拼接） | `bilibilimanga`（公开免费章/已购章传输流，若 Wave 3 启用） | **严禁绕过商业付费 DRM 与付费锁章**；付费章严格返回 `lockedChapter` |

#### 4. 结构化错误分级、单卡容错、按能力展示与已验证状态

1. **结构化错误枚举（扩展 `PluginFailure` 与 JS `cadence.error(code, message?)`）**：
   - 新增明确分类：`lockedChapter`（「该章节需站点付费/权限解锁，暂不支持跳过锁章」）、`loginRequired`（「该图源需要登录站点账号，请前往源设置或内置浏览器登录」）、`challengeRequired`（「站点触发安全验证，请在内置浏览器中完成验证后重试」）、`rateLimited`（「请求过于频繁被站点限流，请稍后再试」）、`emptyCatalog`（「当前列表暂无内容或未找到匹配作品」）、`networkError`（细分 `dns`/`tls`/`connect`/`timeout`）、`parseError`（细分 `decode`/`selector`/`script`）；
   - QuickJS `_call` 桥接支持捕获脚本主动抛出的结构化错误码 `cadence.error(code)`，不再把锁章/需登录/需过盾统一压成模糊的「站点页面解析失败」。
2. **单卡容错**：
   - `JsPluginRuntime` 与转换器 `runtime.mjs` 解析列表/搜索卡片时，对单条异常卡片（如 `dongmanmanhua` 清洗后标题为空、单条缺 URL）隔离跳过并统计 `skippedCount`，只要本页仍有合法条目即正常返回，避免 1 张坏卡拖垮整页。
3. **按源能力展示与未安装提示**：
   - `ExtensionBrowsePage` 与 `SourcesTabView` 严格按 `plugin.capabilities` 展示标签：无 `popular` 能力的源（如 `bh3`、`acgn`、`iqiyi`、`budingmanhua` 等）不强求热门，自动直达 `最新` 或 `搜索`；
   - 扩展库未安装条目明确标注「安装后加入搜索」，减少用户订阅后搜不到的困惑。
4. **已验证状态展示**：
   - 索引条目新增可选元数据 `verified: { at: "2026-12-28", stage: "first_image" | "pages" | "detail" | "catalog", region?: "CN" | "GLOBAL" }`；UI 在扩展详情与列表展示克制的 Apple 绿色「已验证 · MM-DD」微标与最后通过阶段说明。

---

### 2.4 每源偏好设置（`ConfigurableSource` / `sourceSettings`）与 Apple HIG 界面

1. **声明式 `preferences` 契约（向后兼容 `PluginManifest` 与 `index.v2.json`）**：
   - 清单或脚本可声明可选 `preferences: PluginPreferenceSpec[]`（最多 16 项），支持 5 种控件：
     - `select`（下拉单选：镜像域名、CDN 图源、清晰度、卷/话筛选、热门榜）—— 当 `manifest.mirrors` 非空时宿主**自动合成「站点镜像域名」下拉项**（键名 `_mirror`，脚本无需重复声明）；
     - `switch`（布尔开关：显示付费章、繁体中文、省流模式、隐藏重复章、按时间排序）；
     - `text`（单行文本：用户名、邮箱、用户 ID、屏蔽关键词）；
     - `secret`（密文输入：密码、Token，界面默认 `••••••` 掩码 + 显隐切换，日志与诊断摘要严禁打印值）；
     - `action`（宿主内置动作行，无需脚本声明自动附带在底部：「在内置浏览器中打开（过盾/登录）」「清除站点 Cookie」「清除该源图片缓存」「恢复默认设置」）。
2. **持久化存储与 QuickJS 注入**：
   - 新增 `PluginSourceSettingsStore`（按 `(repoUrl, pluginId)` 隔离存储于 `plugin.prefs:<sha256([repoUrl, pluginId])>`，遵循 `SharedPrefsSyncCoord` 秩序）；
   - QuickJS 注入：
     - `cadence.prefs.get(key)` / `cadence.prefs.set(key, value)` / `cadence.prefs.getAll()`（同时兼容动态选项写入，如 `manwa` 打开章节后动态刷新可选 `IMG_HOST` 列表）；
     - `cadence.source.baseUrl`（只读 getter：若用户选择了合法 `mirrors` 镜像则自动返回所选镜像，否则回退 `manifest.baseUrl`，全程经 `pluginHttpUri` 校验防 SSRF）。
3. **Apple HIG 界面规范（`SourceSettingsSheet` / `SourceSettingsPage`）**：
   - 严格沿用 [apple_hig_widgets.dart](../../client/lib/theme/apple_hig_widgets.dart) 原语：**`AppleSheetHeader` + `AppleGroupedSection` + `AppleGroupedRow` + `AppleGroupedTextField`**（严禁在圆角分组卡片内使用 Material 3 浮动标签 `OutlineInputBorder`，遵守 [LESSONS.md](../../LESSONS.md) 分组表单红线）；
   - 桌面宽屏（`>= 840dp`）采用右侧 Apple Inspector / 居中 `AlertDialog`；移动端与横屏推入 `SourceSettingsPage`（`SafeArea(top: false)` + 48dp 三键栏安全区 + `< 260×120` 预热保护）；
   - **三处一键直达入口**：`ExtensionDetailsPanel`（「源设置」主操作行）、`ExtensionBrowsePage` 顶栏齿轮钮、`SiteChallengeBanner` 报错横幅按钮；且在 `showNsfw == false` 时关闭一切成人源设置页并立即收敛。

---

## 三、零重叠多波次施工计划（Wave 1 / Wave 2 / Wave 3）

> **并行并发约束**：每波次严格不超过 **4 条并行 Track**（符合主模型 + 4 子模型并发上限），同波次内各 Track **文件归属 100% 零重叠**，每波次合流后统一执行全量验证门禁再开启下一波次。
> **分工原则**：UI/UX 与 Flutter 交互前端优先 `antigravity`；引擎、网络、原生桥接、转换器、脚本适配与自动化验收优先 `codex`。

### 3.1 Wave 1：Spec v2.1 宿主引擎底座与跨端原生能力（4 条零重叠 Track）

| Track | 推荐 Agent | 核心职责 | 严格独占文件归属矩阵 | 红绿单测与验收门槛 |
| --- | --- | --- | --- | --- |
| **1A** | `codex` | 统一网络层、RFC 6265 持久化 `PluginCookieJar`、按主机令牌桶限流、结构化错误分级与受控 POST 图片通道 | `client/lib/core/plugin/plugin_cookie_jar.dart`（新增）<br>`client/lib/core/plugin/plugin_rate_limiter.dart`（新增）<br>[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)<br>`client/test/core/plugin/plugin_cookie_jar_test.dart`（新增）<br>`client/test/core/plugin/plugin_rate_limiter_test.dart`（新增）<br>`client/test/core/plugin/plugin_http_v21_test.dart`（新增） | 回环双端口实测：同源 Cookie 持久读写与隔离、图片/API 均携带浏览器 UA+Accept（零 `Dart/3.14`）、跨源重定向剥离 Cookie/Auth/Referer、令牌桶限速与 `Retry-After`、`cf-mitigated` 识别为 `challengeRequired`、`CancelToken` 中止等待 |
| **1B** | `codex` | 跨平台原生内嵌 WebView 通道（`cadence/site_webview`）：Android `SiteWebViewActivity`、Windows 独立 Win32 WebView2 窗口（固定版 SHA-256 静态库）、macOS `WKWebView` 与 Dart 抽象桥 | `client/lib/core/platform/site_webview_bridge.dart`（新增）<br>[MainActivity.kt](../../client/android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt)<br>`client/android/app/src/main/kotlin/dev/cadence/cadence_client/SiteWebViewActivity.kt`（新增）<br>`client/android/app/src/main/AndroidManifest.xml`<br>`client/windows/CMakeLists.txt`<br>[client/windows/runner/CMakeLists.txt](../../client/windows/runner/CMakeLists.txt)<br>[flutter_window.cpp](../../client/windows/runner/flutter_window.cpp)<br>`client/windows/runner/flutter_window.h`<br>`client/windows/runner/site_webview_window.h`（新增）<br>`client/windows/runner/site_webview_window.cpp`（新增）<br>[MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift)<br>`client/macos/Runner/SiteWebViewPanel.swift`（新增）<br>`client/test/core/platform/site_webview_bridge_test.dart`（新增） | 单测验证 URL 拒绝表（控制字符/BOM/非 HTTPS/userinfo，与三端对齐）、Cookie 回流过滤（仅接收 `targetDomains`）、`unavailable` 优雅降级；**必须实跑** `flutter test --no-pub`、`flutter build apk --release`（JDK 21 + 关闭 Kotlin 增量编译）与 `flutter build windows --release` 验证 100% 绿灯编译 |
| **1C** | `codex` | `PluginHtml` CSS4 选择器补全（`:has` / `:not(<complex>)` / `*-of-type`）+ `plugin_crypto.dart`（`sha512`/`hmacSha512`/`rsaEncrypt`）+ `plugin_image_transform.dart`（`shuffledStrips`、`stripMap.outputHeight`、`aesDecrypt.maxBytes`） | [plugin_html.dart](../../client/lib/core/plugin/plugin_html.dart)<br>[plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart)<br>[plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart)<br>`client/test/core/plugin/plugin_html_test.dart`<br>`client/test/core/plugin/plugin_crypto_test.dart`<br>`client/test/core/plugin/plugin_image_transform_test.dart` | 覆盖全部 3 条中文源失败选择器（`a:not(:has(img))`、`.gameshows dd:last-of-type`、`img:not(a img)`）及 `guoman8` `:has(> strong:contains(...))`、嵌套深度上限反例；SHA-512 / RSA PKCS1+OAEP 标准测试向量；`shuffledStrips` 与 `stripMap.outputHeight` 逐像素校验及 16 MiB/尺寸边界反例 |
| **1D** | `codex` | Spec v2.1 Schema 与数据模型扩展（`rateLimit`、`preferences`、`verified`、懒页 `ComicPage.lazy`）、`PluginSourceSettingsStore` 按源持久化存储及 Wave 2 接口冻结 | [extension-index.v2.schema.json](../../shared/protocol/extension-index.v2.schema.json)<br>[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart)<br>`client/lib/core/plugin/plugin_source_settings_store.dart`（新增）<br>[comic_models.dart](../../client/lib/core/comic/comic_models.dart)<br>`client/test/core/plugin/plugin_source_settings_store_test.dart`（新增）<br>`scripts/extension-spec-v2-schema.test.mjs`<br>[extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) | Schema 正反例覆盖 v2 老索引零破坏 + 新可选字段校验；`ComicPage` 静态页与懒页双态校验（拒绝同时无 `url` 与 `lazy`）；每源偏好隔离存储、密文脱敏、镜像校验防 SSRF；同步冻结 Wave 2 `PageUrlResolver` 与 `SiteSessionActions` 抽象接口 |

> **Wave 1 合流门禁**：合并 1A–1D 后在根目录实跑 `make verify` + `flutter build apk --release` + `flutter build windows --release`，确认零回归、零新增 `pub.dev` 依赖。

---

### 3.2 Wave 2：运行时桥接、按页懒解析管线、Apple HIG 界面与中文源工程框架（4 条零重叠 Track）

> **并行解耦保障**：Wave 2 依赖 Wave 1 已合流的抽象契约（`PluginCookieJar`、`PluginHostRateLimiter`、`SiteWebViewBridge`、`PluginSourceSettingsStore`、`ComicPage.lazy`、`PluginFailure`），各 Track 通过明确定义的 Dart 接口解耦，文件归属零重叠。

| Track | 推荐 Agent | 核心职责 | 严格独占文件归属矩阵 | 红绿单测与验收门槛 |
| --- | --- | --- | --- | --- |
| **2A** | `codex` | `JsPluginRuntime` 与 `PluginRepositoryService` Spec v2.1 集成：`cadence.prefs`、`cadence.source.baseUrl`、`cadence.error`、`resolvePageUrl`、单卡容错、挂载 `CookieJar`+`RateLimiter`、WebView 会话回流与撤权级联清理 | [js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart)<br>[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart)<br>[default_extension_repos.dart](../../client/lib/core/plugin/default_extension_repos.dart)<br>`client/test/core/plugin/extension_spec_v2_runtime_test.dart`<br>`client/test/core/plugin/plugin_repository_v2_lazy_install_test.dart` | QuickJS 真机运行时单测覆盖：`cadence.prefs` 读写与镜像切换、`resolvePageUrl` 懒解析与代次撤权、单卡损坏跳过不拖垮整页、`cadence.error('lockedChapter')` 精准分级、卸载/关 NSFW 原子清空成人源 Cookie 与密文偏好、v1/v2/`guoapp` 零回归 |
| **2B** | `codex` | 漫画按页懒解析预加载与阅读器管线：`ComicImagePreloader` 按可见/窗口页触发 `resolvePageUrl`（并发 ≤ 2）、过期签名自动重解析、结构化错误卡片透传至 `LocalComicController` / `ComicReaderAdapter` | [comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart)<br>[local_comic_controller.dart](../../client/lib/core/comic/local_comic_controller.dart)<br>[comic_library.dart](../../client/lib/features/comic/comic_library.dart)<br>[comic_reader_adapter.dart](../../client/lib/features/comic/comic_reader_adapter.dart)<br>`client/lib/features/comic/connected_comic_reader.dart`<br>`client/test/core/comic/comic_lazy_page_resolution_test.dart`（新增） | 模拟 200 页懒解析章节：断言首屏仅触发可见页 + 窗口页解析（绝不全章并发），翻页取消窗口外解析，单页 403/重试强制刷新 `resolvePageUrl`，锁章/需过盾/需登录展示精确分类与操作按钮，不破坏现有共读与气泡同步测试 |
| **2C** | `antigravity` | Apple HIG 图源设置页（`SourceSettingsSheet`）、挑战/登录引导横幅（`SiteChallengeBanner`）、已验证徽标、未安装源「安装后加入搜索」提示、按能力显示标签及全入口接线 | [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart)<br>`client/lib/features/plugins/widgets/source_settings_sheet.dart`（新增）<br>`client/lib/features/plugins/widgets/site_challenge_banner.dart`（新增）<br>[extension_details_panel.dart](../../client/lib/features/plugins/widgets/extension_details_panel.dart)<br>[extension_browse_page.dart](../../client/lib/features/plugins/widgets/extension_browse_page.dart)<br>`client/lib/features/plugins/widgets/extension_meta_badges.dart`<br>`client/lib/features/plugins/widgets/extensions_tab_view.dart`<br>`client/lib/features/plugins/widgets/sources_tab_view.dart`<br>`client/lib/main.dart`<br>`client/test/features/plugins/source_settings_and_webview_ui_test.dart`（新增） | Widget 回归覆盖：分组表单零浮标裁切（使用 `AppleGroupedTextField`）、密文项掩码、三入口直达设置、过盾/登录关闭后自动重试、无热门能力源自动落最新/搜索、已验证微标渲染、`showNsfw == false` 关停成人源设置页、48dp 三键栏与 `< 260×120` 预热视口零溢出 |
| **2D** | `codex` | 转换器升级（中文过滤 + 修复 Gradle 变量循环 + Spec v2.1 产物生成 + 单卡容错）+ 建立 `tools/zh-manga-sources/` 手写中文源工程体系与真实宿主首图验收流水线 | [tools/keiyoushi-converter/cli.mjs](../../tools/keiyoushi-converter/cli.mjs)<br>[tools/keiyoushi-converter/lib/source-scanner.mjs](../../tools/keiyoushi-converter/lib/source-scanner.mjs)<br>`tools/keiyoushi-converter/lib/verifier.mjs`<br>[tools/keiyoushi-converter/engines/runtime.mjs](../../tools/keiyoushi-converter/engines/runtime.mjs)<br>`tools/keiyoushi-converter/engines/multisrc/index.mjs`<br>`tools/keiyoushi-converter/engines/multisrc/html.mjs`<br>`tools/keiyoushi-converter/engines/multisrc/api.mjs`<br>`tools/keiyoushi-converter/engines/declarative-transpiler.mjs`<br>`tools/keiyoushi-converter/test/converter.test.mjs`<br>`tools/zh-manga-sources/README.md`（新增）<br>`tools/zh-manga-sources/build.mjs`（新增）<br>`tools/zh-manga-sources/verify-live.mjs`（新增）<br>`tools/zh-manga-sources/test/zh-sources.test.mjs`（新增）<br>`client/test/tools/live_zh_manga_audit_test.dart`（新增，受环境变量开关门控，平时 CI 离线跳过零外网依赖） | `node --test tools/keiyoushi-converter/test/*.test.mjs tools/zh-manga-sources/test/*.test.mjs` 全绿；验证 `--langs zh*` 对 `extensions-source` HEAD 精确扫出全部 139 包 / 157 源（0 非中文源混入）；验证 `build.mjs` 手写覆盖 + 无损保留 33 影视源 + 双 `--verify-only` 通过 |

> **Wave 2 合流门禁**：合并 2A–2D 后实跑 `make verify`（含 QuickJS 回环联调与 Widget 回归），确保完整路线 B 宿主与构建验收流水线端到端打通。

---

### 3.3 Wave 3：全量 157 中文漫画源高质量适配、去非中文源发布与终审（4 条零重叠 Track）

> **执行节奏**：Track 3A / 3B / 3C 三路并行攻克全部 157 个中文漫画源（每个手写源必须附脱敏离线夹具与单测，且不改变既有 `kei.zh.*` ID）；三路合流后启动 Track 3D 完成 `niancapy/cadence-extensions` 去非中文源重构发布、全量 157 源真实宿主首图验收、主仓联调回归与独立 `REVIEW.md` 终审。

| Track | 推荐 Agent | 覆盖范围与核心职责 | 严格独占文件归属矩阵 | 验收门槛 |
| --- | --- | --- | --- | --- |
| **3A** | `codex` | **核心中文源批次 1（29 源）**：100% 修复实测审计全部损坏/受限源 + 解锁顶级中文原包（`kuaikanmanhua`、`dm5`、`jisumanhua`、`mangabz`、`dongmanmanhua`、`guazimanhua`、`manben`、`iqiyi`、`baozimhorg`、`jiulingmanhua`、`kanman`、`tongli`、`terrahistoricus`、`baozimanhua`、`jinmantiantang`、`picacomic`、`zaimanhua`、`manhuagui`、`kaobeimanhua`、`relamanhua`、`komiic`、`manwa`、`manwamanhua`、`boylove`、`roumanwu`、`kutoon` ×2、`bh3`、`zerobyw`） | `tools/zh-manga-sources/sources/batch1-*.js`（新增）<br>`tools/zh-manga-sources/fixtures/batch1-*.json`（新增）<br>`tools/keiyoushi-converter/engines/zh-templates/html-sites.mjs` | 全部 29 源离线夹具 + 真实 QuickJS 装载/列表/详情/懒解析/图像变换单测 100% 通过；审计 16 个中文源中除站点 502/付费锁章外全部打通首图或精准呈现 WebView/锁章引导 |
| **3B** | `codex` | **核心中文源批次 2（25 源）**：解锁全部剩余阻断/人工/HEAD 新增中文专包（`bilibilimanga`[仅公开免费章+锁章提示]、`bilimanga`、`comicabc`、`tencentcomics`、`hanabimanga`、`hikarinagi`、`manhuaren`、`noyacg`、`vomic`、`mojoin`、`renta`、`guoman8`、`manmanapp`、`mkzhan`、`mhkami` ×2、`mycomic`、`wnacg`、`xipimanhua`、`miaoqu`、`creativecomic`、`aymry`、`dingmanhua`、`laimanhua`、`wmanhua`、`yibenmanhua`） | `tools/zh-manga-sources/sources/batch2-*.js`（新增）<br>`tools/zh-manga-sources/fixtures/batch2-*.json`（新增）<br>`tools/keiyoushi-converter/engines/zh-templates/api-sites.mjs`<br>`tools/keiyoushi-converter/engines/zh-templates/crypto-sites.mjs`<br>`tools/keiyoushi-converter/engines/zh-templates/image-sites.mjs` | 全部 25 源离线夹具 + QuickJS 回归全绿；无任何 `eval` / 验证码破解 / 商业 DRM 绕过；`tencentcomics` / `comicabc` 纯受限数据解析通过 |
| **3C** | `codex` | **跨语言多源中文变体（`src/all/**` 61 源）+ 中长尾自动/模板源核验（42 源）**：修复 `mangadex` ×2、`globalcomix`（补全上游客户端头）、`webtoons`、`comicomoe` ×2、`toomics` ×2、`saymanhwa` ×4、`mangadotnet` ×3、`mangaball`、`xcomic` ×2、`yellownote` ×2；解锁 `mangamillion` ×3、`namicomi` ×2、`pixiv` ×2、`bomtoon`、`toonlook`、`yaoime`、`pandachaika`、`akuma`、`coda`；更新 `galleryadults` ×5 / `hentaihand` ×2；特殊渲染降级 5 源与商业 DRM 合规标注 4 源 | `tools/zh-manga-sources/sources/batch3-*.js`（新增）<br>`tools/zh-manga-sources/fixtures/batch3-*.json`（新增）<br>[tools/keiyoushi-converter/engines/zh-templates/index.mjs](../../tools/keiyoushi-converter/engines/zh-templates/index.mjs)<br>`tools/keiyoushi-converter/test/zh-templates.test.mjs` | 全量 157 中文漫画源 100% 完成入库归档（无遗漏、无重复 ID、全部通过 Schema + SHA-256 + QuickJS 装载校验） |
| **3D** | `antigravity` + `codex` | **仓库去非中文源重构、全量首图自动化验收与独立 Review 收口**：(1) 在 `niancapy/cadence-extensions` 独立工作树清除全部 1,131 个非中文漫画源、100% 保留 33 个中文影视源、合并写入新中文全量 `index.v2.json` 与 `verification-report.md`；(2) 在 Windows + Android 实跑全量中文源真机/运行时首图验收并回填 `verified` 元数据；(3) 补齐主仓端到端集成测试、更新 [ui-design.md](../architecture/subsystems/ui-design.md) 与 [LESSONS.md](../../LESSONS.md)；(4) 另起干净上下文按 [REVIEW.md](../../REVIEW.md) 独立审阅 | `niancapy/cadence-extensions`（独立仓库工作树）<br>`client/test/e2e_route_b_zh_manga_wiring_test.dart`（新增）<br>[ui-design.md](../architecture/subsystems/ui-design.md)<br>[LESSONS.md](../../LESSONS.md) | (1) `cadence-extensions` 非中文漫画源计数严格为 `0`，中文影视源严格为 `33`；<br>(2) `make verify` 全绿；<br>(3) `flutter build apk --release` & `flutter build windows --release` 成功且通过真实订阅→安装→浏览→搜书→懒解析→首图解码验收；<br>(4) 独立 Review 零未解 P0/P1 |

---

## 四、需开工前确认的边界项（按 AGENTS.md 停下确认规则）

在进入 Wave 1 写代码前，以下 2 项设计决策已在计划中给出默认推荐，开工前请协调方/用户一眼确认即可按 Wave 1 立即开工：

1. **Spec v2.1 选填字段扩展**：沿用 `schemaVersion: 2`，在 [extension-index.v2.schema.json](../../shared/protocol/extension-index.v2.schema.json) 中仅追加向后兼容可选字段（`rateLimit`、`preferences`、`verified`、`capabilities` 新增 `"lazyPages"`），不改变 Go 服务端 `protocol.v1.json`，老客户端零破坏。
2. **Windows 原生 WebView2 编译获取方式**：推荐在 `client/windows/CMakeLists.txt` 中通过固定版本号 + SHA-256 校验拉取官方 `Microsoft.Web.WebView2` NuGet 并静态链接 `WebView2LoaderStatic.lib`（支持 `CADENCE_WEBVIEW2_SDK_DIR` 离线缓存、Dart `pubspec.yaml` 零新增依赖），确保 GitHub Actions [release.yml](../../.github/workflows/release.yml) 的 `windows-latest` 构建 100% 稳定且无需额外分发 DLL。

## 下一步与验证命令

- **下一步**：审批确认本计划后，按 Wave 1 启动 Track 1A / 1B / 1C / 1D 四路并行施工；每波次合流后通过验收门禁再推进 Wave 2 与 Wave 3。
- **全仓验证命令（各波次合流必跑）**：
  - 全量门禁：`make verify`
  - 规则索引检查：`node scripts/rule-index.mjs check`
  - 转换器与中文手写源离线验证：`node --test tools/keiyoushi-converter/test/*.test.mjs tools/zh-manga-sources/test/*.test.mjs`
  - 客户端分析与单测（`client/` 目录）：`flutter analyze --no-pub` 与 `flutter test --no-pub`
  - Android Release 构包验证（Windows 跨盘需 JDK 21）：`$env:GRADLE_OPTS='-Dorg.gradle.project.kotlin.incremental=false'; flutter build apk --release`
  - Windows Release 构包验证：`flutter build windows --release`
  - 扩展仓发布前双重验证：`node tools/keiyoushi-converter/cli.mjs --verify-only <ext-dir>` 与 `node tools/vod-converter/cli.mjs --verify-only <ext-dir>`
